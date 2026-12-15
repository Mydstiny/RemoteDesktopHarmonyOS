// channel_test_support.rs — fake RustDesk controlled device, rendezvous server
// and relay for host `cargo test` only.
//
// Written against the protocol as the controlled side speaks it, with its own
// nonce counters and framing code, so that a mistake shared with the client
// cannot hide in a common helper (only the NaCl primitives and the BytesCodec
// framing are shared). Every fault the shared-channel plan lists is injected by
// the test that wants it: wrong or missing signature, impostor identity,
// skipped / replayed / corrupted ciphertext, unanswered or interleaved
// TestDelay, trailing raw bytes in the login segment, silence, oversize frames.
//
// Nothing here is compiled into the shipped library.

use crate::crypto;
use crate::protocol::message_proto::{
    Features, Hash, IdPk, LoginRequest, LoginResponse, Message, Message_oneof_union, Misc,
    PeerInfo, PublicKey, SignedId, TestDelay,
};
use crate::protocol::rendezvous_proto::{
    ConnType, PunchHoleResponse, RelayResponse, RendezvousMessage, RendezvousMessage_oneof_union,
};
use crate::protocol::wire;
use base64::Engine;
use ed25519_dalek::{Signer, SigningKey};
use protobuf::Message as ProtoMessage;
use rand::rngs::OsRng;
use rand::RngCore;
use sha2::{Digest, Sha256};
use std::io::{self, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

pub fn new_signing_key() -> SigningKey {
    let mut seed = [0u8; 32];
    OsRng.fill_bytes(&mut seed);
    SigningKey::from_bytes(&seed)
}

pub fn public_key_base64(key: &SigningKey) -> String {
    base64::engine::general_purpose::STANDARD.encode(key.verifying_key().to_bytes())
}

/// `signature(server_key, IdPk{id, pk=identity}) || IdPk` — what hbbs returns
/// in `PunchHoleResponse.pk` / `RelayResponse.pk`.
pub fn server_signed_pk(server_key: &SigningKey, id: &str, identity: &SigningKey) -> Vec<u8> {
    sign_id_pk(server_key, id, &identity.verifying_key().to_bytes())
}

fn sign_id_pk(signer: &SigningKey, id: &str, pk: &[u8]) -> Vec<u8> {
    let mut id_pk = IdPk::new();
    id_pk.set_id(id.to_string());
    id_pk.set_pk(pk.to_vec());
    let bytes = id_pk.write_to_bytes().unwrap();
    let mut out = signer.sign(&bytes).to_bytes().to_vec();
    out.extend_from_slice(&bytes);
    out
}

// ---------------------------------------------------------------------------
// Message builders
// ---------------------------------------------------------------------------

pub fn hash_message(salt: &str, challenge: &str) -> Message {
    let mut hash = Hash::new();
    hash.set_salt(salt.to_string());
    hash.set_challenge(challenge.to_string());
    let mut message = Message::new();
    message.set_hash(hash);
    message
}

pub fn test_delay_message(time: i64) -> Message {
    let mut delay = TestDelay::new();
    delay.set_time(time);
    let mut message = Message::new();
    message.set_test_delay(delay);
    message
}

pub fn login_error_message(text: &str) -> Message {
    let mut response = LoginResponse::new();
    response.set_error(text.to_string());
    let mut message = Message::new();
    message.set_login_response(response);
    message
}

pub fn login_ok_message(platform: &str, version: &str, terminal: bool) -> Message {
    let mut info = PeerInfo::new();
    info.set_platform(platform.to_string());
    info.set_version(version.to_string());
    let mut features = Features::new();
    features.set_terminal(terminal);
    info.set_features(features);
    let mut response = LoginResponse::new();
    response.set_peer_info(info);
    let mut message = Message::new();
    message.set_login_response(response);
    message
}

pub fn close_reason_message(text: &str) -> Message {
    let mut misc = Misc::new();
    misc.set_close_reason(text.to_string());
    let mut message = Message::new();
    message.set_misc(misc);
    message
}

/// The double hash the controlled side computes, written out independently of
/// the client.
pub fn expected_password_hash(password: &str, salt: &str, challenge: &str) -> Vec<u8> {
    let first = Sha256::digest([password.as_bytes(), salt.as_bytes()].concat());
    Sha256::digest([&first[..], challenge.as_bytes()].concat()).to_vec()
}

// ---------------------------------------------------------------------------
// The controlled side of one connection
// ---------------------------------------------------------------------------

struct Keys {
    key: [u8; 32],
    tx: u64,
    rx: u64,
}

pub struct PeerIo {
    pub stream: TcpStream,
    keys: Option<Keys>,
    /// Plaintext of the last frame sent, for replay injection.
    last_sent: Option<Vec<u8>>,
}

impl PeerIo {
    pub fn plain(stream: TcpStream) -> Self {
        // A client that already hung up (it refused at once) can make these setsockopt
        // calls fail on some systems; the I/O that follows then reports the closed socket.
        let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
        let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
        let _ = stream.set_nodelay(true);
        Self { stream, keys: None, last_sent: None }
    }

    pub fn is_encrypted(&self) -> bool {
        self.keys.is_some()
    }

    /// Controlled-side key exchange: send SignedId (the per-connection box key
    /// signed by the identity key), read PublicKey, open the symmetric key.
    pub fn key_exchange(&mut self, id: &str, identity: &SigningKey) -> Result<(), String> {
        let box_pair = crypto::generate_keypair();
        let signed = sign_id_pk(identity, id, &box_pair.public_key);
        let mut signed_id = SignedId::new();
        signed_id.set_id(signed);
        let mut message = Message::new();
        message.set_signed_id(signed_id);
        wire::write_frame(&mut self.stream, &message.write_to_bytes().unwrap())
            .map_err(|e| e.to_string())?;
        let frame = wire::read_frame(&mut self.stream).map_err(|e| format!("public key frame: {e}"))?;
        let reply: Message = protobuf::parse_from_bytes(&frame).map_err(|e| e.to_string())?;
        let Some(Message_oneof_union::public_key(PublicKey { asymmetric_value, symmetric_value, .. })) =
            reply.union
        else {
            return Err("expected PublicKey".to_string());
        };
        let mut their_pk = [0u8; 32];
        if asymmetric_value.len() != 32 {
            return Err("bad asymmetric value".to_string());
        }
        their_pk.copy_from_slice(&asymmetric_value);
        let key_bytes = crypto::decrypt(&symmetric_value, &[0u8; 24], &their_pk, &box_pair.secret_key)
            .ok_or_else(|| "symmetric key does not open".to_string())?;
        let mut key = [0u8; 32];
        if key_bytes.len() != 32 {
            return Err("bad symmetric key length".to_string());
        }
        key.copy_from_slice(&key_bytes);
        self.keys = Some(Keys { key, tx: 0, rx: 0 });
        Ok(())
    }

    /// The unsigned fallback: the client sends one empty message and both
    /// sides continue in plain protobuf frames.
    pub fn accept_plain_setup(&mut self) -> Result<(), String> {
        let frame = wire::read_frame(&mut self.stream).map_err(|e| format!("setup frame: {e}"))?;
        if !frame.is_empty() {
            return Err(format!("expected an empty setup message, got {} bytes", frame.len()));
        }
        Ok(())
    }

    fn frame_bytes(&mut self, plaintext: &[u8], nonce_override: Option<u64>) -> Vec<u8> {
        match self.keys.as_mut() {
            None => plaintext.to_vec(),
            Some(keys) => {
                let nonce = match nonce_override {
                    Some(n) => n,
                    None => {
                        keys.tx += 1;
                        keys.tx
                    }
                };
                crypto::secretbox_encrypt(plaintext, &crypto::secretbox_nonce(nonce), &keys.key).unwrap()
            }
        }
    }

    pub fn send(&mut self, message: &Message) {
        let bytes = message.write_to_bytes().unwrap();
        self.last_sent = Some(bytes.clone());
        let framed = self.frame_bytes(&bytes, None);
        wire::write_frame(&mut self.stream, &framed).unwrap();
    }

    /// Like `send`, but a client that has already hung up is not a test
    /// failure (used where the client is expected to refuse at once).
    pub fn try_send(&mut self, message: &Message) {
        let bytes = message.write_to_bytes().unwrap();
        let framed = self.frame_bytes(&bytes, None);
        let _ = wire::write_frame(&mut self.stream, &framed);
    }

    /// Send with an explicit nonce (a jump or a repeat) without advancing the
    /// counter.
    pub fn send_with_nonce(&mut self, message: &Message, nonce: u64) {
        let bytes = message.write_to_bytes().unwrap();
        let framed = self.frame_bytes(&bytes, Some(nonce));
        wire::write_frame(&mut self.stream, &framed).unwrap();
    }

    /// Send the previous frame again under the nonce it used (a replay).
    pub fn replay_last(&mut self) {
        let bytes = self.last_sent.clone().expect("nothing sent yet");
        let nonce = self.keys.as_ref().expect("encrypted").tx;
        let framed = self.frame_bytes(&bytes, Some(nonce));
        wire::write_frame(&mut self.stream, &framed).unwrap();
    }

    /// A frame of the right size that does not authenticate.
    pub fn send_corrupt(&mut self, len: usize) {
        let mut garbage = vec![0u8; len];
        OsRng.fill_bytes(&mut garbage);
        wire::write_frame(&mut self.stream, &garbage).unwrap();
    }

    /// Several messages in one TCP write, followed by raw bytes. This is how
    /// a controlled side that already connected its target delivers the
    /// LoginResponse and the first target bytes together.
    pub fn send_batch_then_raw(&mut self, messages: &[Message], raw: &[u8]) {
        let mut wire_bytes = Vec::new();
        for message in messages {
            let bytes = message.write_to_bytes().unwrap();
            self.last_sent = Some(bytes.clone());
            let framed = self.frame_bytes(&bytes, None);
            wire::write_frame(&mut wire_bytes, &framed).unwrap();
        }
        wire_bytes.extend_from_slice(raw);
        self.stream.write_all(&wire_bytes).unwrap();
        self.stream.flush().unwrap();
    }

    /// Unframed bytes (the tunnel's raw phase).
    pub fn send_raw(&mut self, bytes: &[u8]) {
        self.stream.write_all(bytes).unwrap();
        self.stream.flush().unwrap();
    }

    /// Next message from the client. `Ok(None)` on timeout; `Err` on EOF or a
    /// frame that does not decrypt/parse.
    pub fn recv_within(&mut self, wait: Duration) -> Result<Option<Message>, String> {
        if self.stream.set_read_timeout(Some(wait)).is_err() {
            // setsockopt fails on a connection the client has already torn down.
            return Err("ConnectionReset".to_string());
        }
        let frame = match wire::read_frame(&mut self.stream) {
            Ok(frame) => frame,
            Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => {
                return Ok(None)
            }
            Err(e) => return Err(format!("{:?}", e.kind())),
        };
        let plaintext = match self.keys.as_mut() {
            None => frame,
            Some(keys) => {
                keys.rx += 1;
                crypto::secretbox_decrypt(&frame, &crypto::secretbox_nonce(keys.rx), &keys.key)
                    .ok_or_else(|| "client frame does not decrypt at the next nonce".to_string())?
            }
        };
        protobuf::parse_from_bytes::<Message>(&plaintext)
            .map(Some)
            .map_err(|e| e.to_string())
    }

    pub fn recv(&mut self) -> Result<Message, String> {
        match self.recv_within(Duration::from_secs(5))? {
            Some(message) => Ok(message),
            None => Err("timed out waiting for the client".to_string()),
        }
    }

    pub fn recv_login(&mut self) -> LoginRequest {
        loop {
            match self.recv().expect("login request") {
                Message { union: Some(Message_oneof_union::login_request(request)), .. } => {
                    return request
                }
                Message { union: Some(Message_oneof_union::test_delay(_)), .. } => continue,
                other => panic!("expected a LoginRequest, got {other:?}"),
            }
        }
    }

    /// No frame from the client for `wait`. The client closing its side counts
    /// as silence (a refused connection is dropped at once); a frame, or bytes
    /// that do not decrypt or parse, do not.
    pub fn assert_client_silent(&mut self, wait: Duration) {
        match self.recv_within(wait) {
            Ok(None) => {}
            Ok(Some(message)) => panic!("client sent {:?} but must have stayed silent", message.union),
            Err(e) if e == "UnexpectedEof" || e == "ConnectionReset" || e == "BrokenPipe" => {}
            Err(e) => panic!("client sent something unexpected instead of staying silent: {e}"),
        }
    }

    /// Assert the identity check closes after key exchange without further bytes.
    pub fn assert_client_closes_without_sending(&mut self, wait: Duration) {
        let result = self
            .stream
            .set_read_timeout(Some(wait))
            .and_then(|()| self.stream.read_exact(&mut [0u8; 1]));
        match result {
            Err(error)
                if matches!(
                    error.kind(),
                    io::ErrorKind::UnexpectedEof
                        | io::ErrorKind::ConnectionReset
                        | io::ErrorKind::ConnectionAborted
                        | io::ErrorKind::NotConnected
                        | io::ErrorKind::BrokenPipe
                ) => {}
            Ok(()) => panic!("client sent bytes after key exchange"),
            Err(error) => panic!("client did not close after key exchange: {error}"),
        }
    }

    /// Wait for the client to close its side (EOF or reset), draining any remaining bytes.
    pub fn assert_client_closes(&mut self, wait: Duration) {
        let deadline = Instant::now() + wait;
        if self.stream.set_read_timeout(Some(Duration::from_millis(100))).is_err() {
            return; // already torn down by the client
        }
        let mut sink = [0u8; 4096];
        loop {
            match self.stream.read(&mut sink) {
                Ok(0) => return,
                Ok(_) => continue,
                Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => {
                    if Instant::now() >= deadline {
                        panic!("client kept the socket open");
                    }
                }
                Err(_) => return,
            }
        }
    }
}

/// Run `serve` on the first connection to a fresh local listener.
pub fn spawn_peer<R, F>(serve: F) -> (SocketAddr, JoinHandle<R>)
where
    R: Send + 'static,
    F: FnOnce(PeerIo) -> R + Send + 'static,
{
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let handle = thread::spawn(move || {
        // A client that never connects (it refused earlier) must fail the test, not hang it.
        listener.set_nonblocking(true).unwrap();
        let deadline = Instant::now() + Duration::from_secs(10);
        let stream = loop {
            match listener.accept() {
                Ok((stream, _)) => break stream,
                Err(e) if e.kind() == io::ErrorKind::WouldBlock && Instant::now() < deadline => {
                    thread::sleep(Duration::from_millis(5));
                }
                Err(e) => panic!("the client never connected to the fake device: {e}"),
            }
        };
        stream.set_nonblocking(false).unwrap();
        serve(PeerIo::plain(stream))
    });
    (address, handle)
}

/// A listener nobody should connect to. `connections()` counts how many did.
pub struct WatchedListener {
    pub address: SocketAddr,
    count: Arc<AtomicUsize>,
    stop: Arc<AtomicBool>,
    handle: Option<JoinHandle<()>>,
}

impl WatchedListener {
    pub fn start() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        listener.set_nonblocking(true).unwrap();
        let address = listener.local_addr().unwrap();
        let count = Arc::new(AtomicUsize::new(0));
        let stop = Arc::new(AtomicBool::new(false));
        let (count_in, stop_in) = (Arc::clone(&count), Arc::clone(&stop));
        let handle = thread::spawn(move || {
            while !stop_in.load(Ordering::SeqCst) {
                match listener.accept() {
                    Ok(_) => {
                        count_in.fetch_add(1, Ordering::SeqCst);
                    }
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                        thread::sleep(Duration::from_millis(10));
                    }
                    Err(_) => break,
                }
            }
        });
        Self { address, count, stop, handle: Some(handle) }
    }

    pub fn connections(&self) -> usize {
        self.count.load(Ordering::SeqCst)
    }
}

impl Drop for WatchedListener {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
    }
}

// ---------------------------------------------------------------------------
// Fake hbbs (rendezvous) and hbbr (relay)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct SeenPunch {
    pub conn_type: ConnType,
    pub peer_id: String,
    pub licence_key: String,
    pub token_present: bool,
}

#[derive(Clone)]
pub enum HbbsAnswer {
    /// RelayResponse with a ticket: the client goes straight to the relay.
    Relay { relay_server: String, uuid: String, signed_pk: Vec<u8> },
    /// PunchHoleResponse with `other_failure` text.
    Refuse(String),
}

pub struct FakeHbbs {
    pub address: SocketAddr,
    pub seen: Arc<Mutex<Vec<SeenPunch>>>,
    stop: Arc<AtomicBool>,
    handle: Option<JoinHandle<()>>,
}

impl FakeHbbs {
    /// `answer(conn_type)` decides what each PunchHoleRequest receives.
    pub fn start(answer: impl Fn(ConnType) -> HbbsAnswer + Send + Sync + 'static) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        listener.set_nonblocking(true).unwrap();
        let address = listener.local_addr().unwrap();
        let seen = Arc::new(Mutex::new(Vec::new()));
        let stop = Arc::new(AtomicBool::new(false));
        let (seen_in, stop_in) = (Arc::clone(&seen), Arc::clone(&stop));
        let handle = thread::spawn(move || {
            let mut workers: Vec<JoinHandle<()>> = Vec::new();
            let answer = Arc::new(answer);
            while !stop_in.load(Ordering::SeqCst) {
                match listener.accept() {
                    Ok((mut stream, _)) => {
                        stream.set_nonblocking(false).unwrap();
                        stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
                        let (seen, answer) = (Arc::clone(&seen_in), Arc::clone(&answer));
                        workers.push(thread::spawn(move || {
                            let Ok(frame) = wire::read_frame(&mut stream) else { return };
                            let Ok(message) = RendezvousMessage::parse_from_bytes(&frame) else { return };
                            let Some(RendezvousMessage_oneof_union::punch_hole_request(request)) =
                                message.union
                            else {
                                return;
                            };
                            let conn_type = request.get_conn_type();
                            seen.lock().unwrap().push(SeenPunch {
                                conn_type,
                                peer_id: request.get_id().to_string(),
                                licence_key: request.get_licence_key().to_string(),
                                token_present: !request.get_token().is_empty(),
                            });
                            let mut reply = RendezvousMessage::new();
                            match answer(conn_type) {
                                HbbsAnswer::Relay { relay_server, uuid, signed_pk } => {
                                    let mut response = RelayResponse::new();
                                    response.set_relay_server(relay_server);
                                    response.set_uuid(uuid);
                                    response.set_pk(signed_pk);
                                    reply.set_relay_response(response);
                                }
                                HbbsAnswer::Refuse(text) => {
                                    let mut response = PunchHoleResponse::new();
                                    response.set_other_failure(text);
                                    reply.set_punch_hole_response(response);
                                }
                            }
                            let _ = wire::write_frame(&mut stream, &reply.write_to_bytes().unwrap());
                            // Keep the connection until the client is done with it.
                            let mut sink = [0u8; 64];
                            let _ = stream.read(&mut sink);
                        }));
                    }
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                        thread::sleep(Duration::from_millis(10));
                    }
                    Err(_) => break,
                }
            }
            for worker in workers {
                let _ = worker.join();
            }
        });
        Self { address, seen, stop, handle: Some(handle) }
    }

    pub fn seen(&self) -> Vec<SeenPunch> {
        self.seen.lock().unwrap().clone()
    }
}

impl Drop for FakeHbbs {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
    }
}

/// A relay that reads the RequestRelay frame and hands the connection to the
/// controlled-side script.
pub struct SeenRelayRequest {
    pub conn_type: ConnType,
    pub uuid: String,
    pub id: String,
}

pub fn spawn_relay<R, F>(serve: F) -> (SocketAddr, JoinHandle<R>)
where
    R: Send + 'static,
    F: FnOnce(PeerIo, SeenRelayRequest) -> R + Send + 'static,
{
    spawn_peer(move |mut io| {
        let frame = wire::read_frame(&mut io.stream).expect("relay request frame");
        let message = RendezvousMessage::parse_from_bytes(&frame).expect("relay request parse");
        let Some(RendezvousMessage_oneof_union::request_relay(request)) = message.union else {
            panic!("expected RequestRelay");
        };
        let seen = SeenRelayRequest {
            conn_type: request.get_conn_type(),
            uuid: request.get_uuid().to_string(),
            id: request.get_id().to_string(),
        };
        serve(io, seen)
    })
}
