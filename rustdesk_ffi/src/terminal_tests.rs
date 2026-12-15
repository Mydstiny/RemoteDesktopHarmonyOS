// terminal_tests.rs — the native terminal loop (N-1) against a fake controlled device.
//
// The device side is written independently of the client: it decodes the client's TerminalAction messages itself and
// builds its TerminalResponse messages by hand. The security claims are asserted from the device's point of view:
// nothing reaches the shell before the gates hold ("no OpenTerminal"), input is never compressed, a hostile output
// block ends the connection instead of growing memory, and a replayed or skipped frame ends it for good.

use crate::channel::auth::Secret;
use crate::channel::error::{ChannelError, ChannelErrorCode};
use crate::channel::registry::{ChannelRegistry, ChannelSlot};
use crate::channel::terminal::{
    decode_output_block, open_terminal, open_terminal_with_timeout, TerminalEnd, TerminalOutput, TerminalSink,
    MAX_INPUT_PENDING, MAX_INPUT_SEND, MAX_OUTPUT_BLOCK, TERMINAL_MAX_FRAME, ZSTD_WINDOW_LOG_MAX,
};
use crate::channel::{
    establish_with, ChannelCredentials, ChannelOptions, ChannelPeerSummary, ChannelPurpose, ChannelRequest,
    ChannelRoute, ChannelSecurity, ChannelSecurityOutcome, DialedPeer, EstablishedChannel, NoEvents, PeerPin,
    RendezvousRoute,
};
use crate::channel_ffi::{ChannelHandle, ConsumerOutput};
use crate::channel_test_support::*;
use crate::connector::{RustDeskConnectionStrategy, RustDeskConnector};
use crate::crypto_channel::CryptoChannel;
use crate::peer_stream::PeerStream;
use crate::protocol::message_proto::{
    Message, Message_oneof_union, TerminalAction_oneof_union, TerminalClosed, TerminalData, TerminalError,
    TerminalOpened, TerminalResponse, TerminalResponse_oneof_union,
};
use crate::protocol::rendezvous_proto::ConnType;
use ed25519_dalek::SigningKey;
use std::io;
use std::net::{SocketAddr, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

const PEER_ID: &str = "733445566";
const OPEN_WAIT: Duration = Duration::from_secs(5);

fn terminal_request(id: u64, pin: PeerPin) -> ChannelRequest {
    ChannelRequest {
        connection_id: id,
        purpose: ChannelPurpose::Terminal { service_id: None, os_login: None },
        security: ChannelSecurity::RequireVerified,
        route: ChannelRoute::Rendezvous(RendezvousRoute {
            host: "127.0.0.1".to_string(),
            port: 21116,
            relay_fallback_port: 21117,
            relay_override_host: None,
            server_key: Secret::new(""),
            api_token: Secret::new(""),
            peer_id: PEER_ID.to_string(),
            shared_access_key: false,
            strategy: RustDeskConnectionStrategy::ForceRelay,
        }),
        credentials: ChannelCredentials { password: Secret::new("term-pass"), request_approval: false },
        options: ChannelOptions::default(),
        pin,
        timeouts: crate::channel::login::LoginTimeouts::default(),
    }
}

fn dialer(
    address: SocketAddr,
    signed_pk: Vec<u8>,
    server_key_b64: String,
) -> impl FnMut(&mut RustDeskConnector, &ChannelRequest, ConnType) -> io::Result<DialedPeer> {
    move |connector, _request, _conn_type| {
        let stream = TcpStream::connect(address)?;
        stream.set_write_timeout(Some(Duration::from_secs(5)))?;
        let mut peer_stream = PeerStream::from(stream);
        connector.set_connect_state(crate::connector::ConnState::KeyExchanging);
        let verified =
            connector.secure_peer_verified(&mut peer_stream, PEER_ID, &signed_pk, Some(&server_key_b64))?;
        Ok(DialedPeer { stream: peer_stream, verified, login_username: PEER_ID.to_string() })
    }
}

/// Everything the sink saw, in order, and a way to wait for it.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Seen {
    Output(Vec<u8>),
    Notice(String),
    Ended(TerminalEnd),
}

#[derive(Default)]
struct RecordingSink {
    events: Mutex<Vec<Seen>>,
    changed: Condvar,
}

impl RecordingSink {
    fn push(&self, event: Seen) {
        self.events.lock().unwrap().push(event);
        self.changed.notify_all();
    }

    fn wait_for<F: Fn(&[Seen]) -> bool>(&self, what: &str, done: F) -> Vec<Seen> {
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut events = self.events.lock().unwrap();
        loop {
            if done(&events) {
                return events.clone();
            }
            let now = Instant::now();
            assert!(now < deadline, "timed out waiting for {what}; saw {events:?}");
            events = self.changed.wait_timeout(events, deadline - now).unwrap().0;
        }
    }

    fn output_bytes(events: &[Seen]) -> Vec<u8> {
        events
            .iter()
            .filter_map(|e| if let Seen::Output(b) = e { Some(b.clone()) } else { None })
            .flatten()
            .collect()
    }

    fn ended(events: &[Seen]) -> Option<TerminalEnd> {
        events.iter().find_map(|e| if let Seen::Ended(end) = e { Some(end.clone()) } else { None })
    }
}

impl TerminalSink for RecordingSink {
    fn output(&self, bytes: &[u8]) -> TerminalOutput {
        self.push(Seen::Output(bytes.to_vec()));
        TerminalOutput::Accepted(bytes.len())
    }
    fn notice(&self, message: &str) {
        self.push(Seen::Notice(message.to_string()));
    }
    fn ended(&self, end: &TerminalEnd) {
        self.push(Seen::Ended(end.clone()));
    }
}

struct CreditSink {
    available: AtomicUsize,
    reported_full: AtomicBool,
    full: mpsc::Sender<()>,
    recorded: RecordingSink,
}

impl TerminalSink for CreditSink {
    fn output(&self, bytes: &[u8]) -> TerminalOutput {
        let count = bytes.len().min(self.available.load(Ordering::Acquire));
        if count == 0 {
            if !self.reported_full.swap(true, Ordering::AcqRel) {
                let _ = self.full.send(());
            }
        } else {
            self.available.fetch_sub(count, Ordering::AcqRel);
            self.recorded.output(&bytes[..count]);
        }
        TerminalOutput::Accepted(count)
    }

    fn notice(&self, message: &str) {
        self.recorded.notice(message);
    }

    fn ended(&self, end: &TerminalEnd) {
        self.recorded.ended(end);
    }
}

struct Rig {
    server_key: SigningKey,
    identity: SigningKey,
}

impl Rig {
    fn new() -> Self {
        Self { server_key: new_signing_key(), identity: new_signing_key() }
    }
    fn signed_pk(&self) -> Vec<u8> {
        server_signed_pk(&self.server_key, PEER_ID, &self.identity)
    }
    fn server_key_b64(&self) -> String {
        public_key_base64(&self.server_key)
    }
}

fn opened_message(success: bool, text: &str) -> Message {
    let mut opened = TerminalOpened::new();
    opened.set_terminal_id(0);
    opened.set_success(success);
    opened.set_message(text.to_string());
    let mut response = TerminalResponse::new();
    response.union = Some(TerminalResponse_oneof_union::opened(opened));
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::terminal_response(response));
    message
}

fn data_message(id: i32, bytes: &[u8], compressed: bool) -> Message {
    let mut data = TerminalData::new();
    data.set_terminal_id(id);
    data.set_data(bytes.to_vec());
    data.set_compressed(compressed);
    let mut response = TerminalResponse::new();
    response.union = Some(TerminalResponse_oneof_union::data(data));
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::terminal_response(response));
    message
}

fn closed_message(exit_code: i32) -> Message {
    let mut closed = TerminalClosed::new();
    closed.set_terminal_id(0);
    closed.set_exit_code(exit_code);
    let mut response = TerminalResponse::new();
    response.union = Some(TerminalResponse_oneof_union::closed(closed));
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::terminal_response(response));
    message
}

fn error_message(text: &str) -> Message {
    let mut error = TerminalError::new();
    error.set_terminal_id(0);
    error.set_message(text.to_string());
    let mut response = TerminalResponse::new();
    response.union = Some(TerminalResponse_oneof_union::error(error));
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::terminal_response(response));
    message
}

/// What the device saw the client do, decoded.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Action {
    Open { id: i32, rows: u32, cols: u32 },
    Data { id: i32, bytes: Vec<u8>, compressed: bool },
    Resize { rows: u32, cols: u32 },
    Close,
}

fn decode_action(message: &Message) -> Option<Action> {
    let Some(Message_oneof_union::terminal_action(action)) = &message.union else { return None };
    match action.union.as_ref()? {
        TerminalAction_oneof_union::open(o) => {
            Some(Action::Open { id: o.get_terminal_id(), rows: o.get_rows(), cols: o.get_cols() })
        }
        TerminalAction_oneof_union::data(d) => Some(Action::Data {
            id: d.get_terminal_id(),
            bytes: d.get_data().to_vec(),
            compressed: d.get_compressed(),
        }),
        TerminalAction_oneof_union::resize(r) => Some(Action::Resize { rows: r.get_rows(), cols: r.get_cols() }),
        TerminalAction_oneof_union::close(_) => Some(Action::Close),
    }
}

/// Key exchange, Hash, one terminal LoginRequest, accepted with `features.terminal = terminal`.
fn serve_login(mut io: PeerIo, identity: &SigningKey, terminal: bool) -> PeerIo {
    io.key_exchange(PEER_ID, identity).expect("key exchange");
    io.send(&hash_message("s", "c"));
    let login = io.recv_login();
    assert!(login.has_terminal(), "the login names the terminal purpose");
    assert!(!login.has_option(), "a terminal login carries no stream options");
    io.send(&login_ok_message("Linux", "1.5.1", terminal));
    io
}

/// The next terminal action from the client, answering nothing; `None` after `wait` of silence.
fn next_action(io: &mut PeerIo, wait: Duration) -> Option<Action> {
    let deadline = Instant::now() + wait;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return None;
        }
        match io.recv_within(left.min(Duration::from_millis(200))) {
            Ok(Some(message)) => {
                if let Some(action) = decode_action(&message) {
                    return Some(action);
                }
            }
            Ok(None) => {}
            Err(_) => return None,
        }
    }
}

fn establish_terminal(
    registry: &Arc<ChannelRegistry>,
    id: u64,
    address: SocketAddr,
    rig: &Rig,
) -> Result<EstablishedChannel, ChannelError> {
    let mut dial = dialer(address, rig.signed_pk(), rig.server_key_b64());
    establish_with(registry, terminal_request(id, PeerPin::FirstUse), &NoEvents, &mut dial)
}

fn open<S: TerminalSink + 'static>(
    registry: &Arc<ChannelRegistry>,
    id: u64,
    address: SocketAddr,
    rig: &Rig,
    sink: &Arc<S>,
) -> Result<ConsumerOutput, ChannelError> {
    let established = establish_terminal(registry, id, address, rig)?;
    open_terminal(established, 24, 80, sink.clone() as Arc<dyn TerminalSink>)
}

fn zstd_of(data: &[u8]) -> Vec<u8> {
    zstd::bulk::compress(data, 3).unwrap()
}

// ===========================================================================
// Bounded decoding (unit)
// ===========================================================================

#[test]
fn an_uncompressed_block_is_passed_through_and_the_limit_is_exact() {
    assert_eq!(decode_output_block(b"abc", false).unwrap(), b"abc");
    assert_eq!(decode_output_block(&[], false).unwrap(), Vec::<u8>::new());
    assert_eq!(decode_output_block(&vec![7u8; MAX_OUTPUT_BLOCK], false).unwrap().len(), MAX_OUTPUT_BLOCK);
    let error = decode_output_block(&vec![7u8; MAX_OUTPUT_BLOCK + 1], false).unwrap_err();
    assert_eq!(error.code, ChannelErrorCode::TerminalDataInvalid);
}

#[test]
fn a_compressed_block_expands_up_to_the_limit_and_not_one_byte_beyond() {
    let plain = b"hello terminal ".repeat(100);
    assert_eq!(decode_output_block(&zstd_of(&plain), true).unwrap(), plain);
    let at_limit = vec![b'x'; MAX_OUTPUT_BLOCK];
    assert_eq!(decode_output_block(&zstd_of(&at_limit), true).unwrap().len(), MAX_OUTPUT_BLOCK);
    let over = vec![b'x'; MAX_OUTPUT_BLOCK + 1];
    let error = decode_output_block(&zstd_of(&over), true).unwrap_err();
    assert_eq!(error.code, ChannelErrorCode::TerminalDataInvalid, "one byte over the limit is refused");
}

#[test]
fn a_decompression_bomb_is_refused_without_allocating_its_expansion() {
    // 256 MiB of zeros is a few KiB compressed. The decoder may produce one byte past the limit, no more.
    let bomb = zstd_of(&vec![0u8; 256 * 1024 * 1024]);
    assert!(bomb.len() < 64 * 1024, "the bomb is small on the wire ({} bytes)", bomb.len());
    let started = Instant::now();
    let error = decode_output_block(&bomb, true).unwrap_err();
    assert_eq!(error.code, ChannelErrorCode::TerminalDataInvalid);
    assert!(started.elapsed() < Duration::from_secs(5), "and it was refused early, not after decoding all of it");
}

#[test]
fn corrupt_and_truncated_compressed_data_is_an_error_never_an_empty_block() {
    assert_eq!(decode_output_block(b"not zstd at all", true).unwrap_err().code, ChannelErrorCode::TerminalDataInvalid);
    let good = zstd_of(&b"some terminal output ".repeat(200));
    let truncated = &good[..good.len() / 2];
    assert_eq!(decode_output_block(truncated, true).unwrap_err().code, ChannelErrorCode::TerminalDataInvalid);
    assert_eq!(decode_output_block(&[], true).unwrap_err().code, ChannelErrorCode::TerminalDataInvalid, "a compressed block with no data is not a block");
}

#[test]
fn a_frame_asking_for_a_window_beyond_the_limit_is_refused() {
    // A streaming encoder with a 128 MiB window declares it in the frame header; the decoder allows 2^22.
    use std::io::Write;
    let mut encoder = zstd::stream::write::Encoder::new(Vec::new(), 3).unwrap();
    encoder.window_log(27).unwrap();
    encoder.write_all(&b"windowed ".repeat(1000)).unwrap();
    let frame = encoder.finish().unwrap();
    assert!(ZSTD_WINDOW_LOG_MAX < 27);
    assert_eq!(decode_output_block(&frame, true).unwrap_err().code, ChannelErrorCode::TerminalDataInvalid);
}

// ===========================================================================
// The loop
// ===========================================================================

#[test]
fn a_terminal_opens_runs_and_ends_when_the_shell_exits() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            // The first thing after the login is the open, with the size the app asked for.
            assert_eq!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { id: 0, rows: 24, cols: 80 }));
            io.send(&opened_message(true, ""));
            io.send(&data_message(0, b"hello $ ", false));
            io.send(&data_message(0, &zstd_of(&b"compressed output\r\n".repeat(50)), true));
            // A keep-alive from the device is echoed.
            io.send(&test_delay_message(77));
            let mut echoed = false;
            let mut typed = Vec::new();
            let mut resized = None;
            let deadline = Instant::now() + Duration::from_secs(5);
            // The resize is debounced and the two requests come a moment apart: under load the first can go out alone, so wait
            // for the last one, not for the first.
            while Instant::now() < deadline && (typed.len() < 5 || resized != Some((50, 120)) || !echoed) {
                match io.recv_within(Duration::from_millis(200)) {
                    Ok(Some(message)) => {
                        if matches!(message.union, Some(Message_oneof_union::test_delay(_))) {
                            echoed = true;
                        }
                        match decode_action(&message) {
                            Some(Action::Data { id, bytes, compressed }) => {
                                assert_eq!(id, 0);
                                assert!(!compressed, "input is never compressed");
                                typed.extend(bytes);
                            }
                            Some(Action::Resize { rows, cols }) => resized = Some((rows, cols)),
                            _ => {}
                        }
                    }
                    Ok(None) => {}
                    Err(e) => panic!("client connection broke: {e}"),
                }
            }
            io.send(&closed_message(3));
            (typed, resized, echoed)
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let output = open(&registry, 910_001, address, &rig, &sink).expect("terminal opens");
    assert_eq!(output.fd, -1, "a terminal has no descriptor");
    let mut handle = output.handle;
    assert_eq!(registry.len(), 1, "the place is held while the shell runs");
    handle.terminal_send(b"ls -l").unwrap();
    handle.terminal_resize(40, 100).unwrap();
    handle.terminal_resize(50, 120).unwrap(); // debounced: only the latest goes out

    let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
    assert_eq!(RecordingSink::ended(&events), Some(TerminalEnd::ShellExited { exit_code: 3 }));
    let mut expected = b"hello $ ".to_vec();
    expected.extend(b"compressed output\r\n".repeat(50));
    assert_eq!(RecordingSink::output_bytes(&events), expected);
    let (typed, resized, echoed) = device.join().unwrap();
    assert_eq!(typed, b"ls -l");
    assert_eq!(resized, Some((50, 120)));
    assert!(echoed, "the device's TestDelay was answered");
    handle.close();
    assert_eq!(registry.len(), 0, "the place was given back");
    // Nothing is accepted any more.
    assert!(handle.terminal_send(b"x").is_err());
}

fn credit_sink(initial_credit: usize) -> (Arc<CreditSink>, mpsc::Receiver<()>) {
    let (full, stalled) = mpsc::channel();
    (Arc::new(CreditSink {
        available: AtomicUsize::new(initial_credit),
        reported_full: AtomicBool::new(false),
        full,
        recorded: RecordingSink::default(),
    }), stalled)
}

#[test]
fn slow_terminal_consumer_keeps_the_output_suffix_then_receives_the_natural_end() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let first = b"first output block".repeat(13);
    let second = b"next output block".repeat(20_000);
    let mut expected = first.clone();
    expected.extend_from_slice(&second);
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
            io.send(&opened_message(true, ""));
            io.send(&data_message(0, &first, false));
            io.send(&data_message(0, &zstd_of(&second), true));
            io.send(&closed_message(7));
        }
    });
    let (sink, stalled) = credit_sink(11);
    let mut handle = open(&registry, 910_101, address, &rig, &sink).unwrap().handle;
    stalled.recv_timeout(OPEN_WAIT).expect("the first block must remain partially held");
    {
        let events = sink.recorded.events.lock().unwrap();
        assert_eq!(RecordingSink::output_bytes(&events), expected[..11]);
        assert!(RecordingSink::ended(&events).is_none());
    }
    sink.available.fetch_add(expected.len(), Ordering::Release);
    let events = sink.recorded.wait_for("complete ordered output and end", |events| {
        RecordingSink::ended(events).is_some()
    });
    assert_eq!(RecordingSink::output_bytes(&events), expected);
    assert_eq!(events.last(), Some(&Seen::Ended(TerminalEnd::ShellExited { exit_code: 7 })));
    handle.close();
    peer.join().unwrap();
    assert_eq!(registry.len(), 0);
}

#[test]
fn terminal_close_joins_the_reader_even_without_any_output_credit() {
    for request_stop_first in [false, true] {
        let rig = Rig::new();
        let registry = ChannelRegistry::new(4, 8);
        let (address, peer) = spawn_peer({
            let identity = rig.identity.clone();
            move |io| {
                let mut io = serve_login(io, &identity, true);
                assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
                io.send(&opened_message(true, ""));
                io.send(&data_message(0, b"output waiting for a local view", false));
                next_action(&mut io, OPEN_WAIT)
            }
        });
        let id = if request_stop_first { 910_104 } else { 910_102 };
        let (sink, stalled) = credit_sink(0);
        let mut handle = open(&registry, id, address, &rig, &sink).unwrap().handle;
        stalled.recv_timeout(OPEN_WAIT).expect("the writer did not reach backpressure");
        if request_stop_first {
            handle.terminal_request_stop().unwrap();
            let events = sink.recorded.wait_for("stop before join", |e| RecordingSink::ended(e).is_some());
            assert_eq!(events, [Seen::Ended(TerminalEnd::Closed)]);
        }
        handle.close();
        assert_eq!(peer.join().unwrap(), Some(Action::Close));
        assert_eq!(*sink.recorded.events.lock().unwrap(), [Seen::Ended(TerminalEnd::Closed)]);
        assert_eq!(registry.len(), 0);
    }
}

#[test]
fn closing_while_the_shell_runs_sends_close_terminal_and_stops_all_callbacks() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
            io.send(&opened_message(true, ""));
            io.send(&data_message(0, b"$ ", false));
            let action = next_action(&mut io, OPEN_WAIT);
            // After the close the device keeps talking; none of it may reach the sink.
            io.try_send(&data_message(0, b"after close", false));
            action
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let mut handle = open(&registry, 910_002, address, &rig, &sink).expect("opens").handle;
    sink.wait_for("the prompt", |e| !RecordingSink::output_bytes(e).is_empty());
    handle.close();
    assert_eq!(device.join().unwrap(), Some(Action::Close), "the shell is killed on the device");
    let events = sink.events.lock().unwrap().clone();
    assert_eq!(RecordingSink::ended(&events), Some(TerminalEnd::Closed));
    assert_eq!(events.last(), Some(&Seen::Ended(TerminalEnd::Closed)), "ended is last");
    assert_eq!(RecordingSink::output_bytes(&events), b"$ ", "nothing after the close was delivered");
    assert_eq!(registry.len(), 0);
}

#[test]
fn a_device_without_terminal_support_is_refused_before_anything_is_sent_to_the_shell() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, false);
            // The client must not ask for a shell. It hangs up.
            let action = next_action(&mut io, Duration::from_millis(800));
            io.assert_client_closes(Duration::from_secs(3));
            action
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let error = open(&registry, 910_003, address, &rig, &sink).err().expect("refused");
    assert_eq!(error.code, ChannelErrorCode::TerminalUnsupported);
    assert_eq!(device.join().unwrap(), None, "no OpenTerminal was sent");
    assert_eq!(registry.len(), 0, "and the place is free again");
}

#[test]
fn a_failed_open_carries_the_device_text_bounded_and_a_terminal_error_before_open_fails_it_too() {
    for (case, id) in [("opened-false", 910_004u64), ("error", 910_005)] {
        let rig = Rig::new();
        let registry = ChannelRegistry::new(4, 8);
        let (address, device) = spawn_peer({
            let identity = rig.identity.clone();
            move |io| {
                let mut io = serve_login(io, &identity, true);
                assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
                let text = format!("no shell available\n{}", "x".repeat(400));
                if case == "opened-false" {
                    io.send(&opened_message(false, &text));
                } else {
                    io.send(&error_message(&text));
                }
                io.assert_client_closes(Duration::from_secs(3));
            }
        });
        let sink = Arc::new(RecordingSink::default());
        let error = open(&registry, id, address, &rig, &sink).err().expect("open fails");
        assert_eq!(error.code, ChannelErrorCode::TerminalOpenFailed, "{case}");
        assert!(error.detail.starts_with("no shell available"), "{case}: {}", error.detail);
        assert!(error.detail.chars().count() <= 120 && !error.detail.contains('\n'), "{case}: bounded, one line");
        device.join().unwrap();
        assert_eq!(registry.len(), 0);
    }
}

#[test]
fn output_before_the_open_is_a_protocol_error() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
            io.send(&data_message(0, b"early", false));
            io.assert_client_closes(Duration::from_secs(3));
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let error = open(&registry, 910_006, address, &rig, &sink).err().expect("refused");
    assert_eq!(error.code, ChannelErrorCode::ProtocolError);
    device.join().unwrap();
}

#[test]
fn an_open_that_the_device_never_answers_times_out_and_the_connection_is_dropped() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
            io.assert_client_closes(Duration::from_secs(5));
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let established = establish_terminal(&registry, 910_007, address, &rig).expect("login");
    let error = open_terminal_with_timeout(established, 24, 80, sink as Arc<dyn TerminalSink>, Duration::from_millis(400))
        .err()
        .expect("times out");
    assert_eq!(error.code, ChannelErrorCode::Timeout);
    device.join().unwrap();
    assert_eq!(registry.len(), 0);
}

#[test]
fn cancellation_before_terminal_open_keeps_open_terminal_off_the_wire() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert_eq!(next_action(&mut io, OPEN_WAIT), None);
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let id = 910_103;
    let established = establish_terminal(&registry, id, address, &rig).expect("login");
    assert!(registry.cancel(id));
    let error = open_terminal(established, 24, 80, sink as Arc<dyn TerminalSink>)
        .err()
        .expect("cancelled before sending the open");
    // Dropping the established channel releases its slot and cancellation mark.
    assert!(!crate::forget_cancelled_connect_session(id));
    assert_eq!(error.code, ChannelErrorCode::Cancelled);
    device.join().unwrap();
    assert_eq!(registry.len(), 0);
}

#[test]
fn a_cancel_during_the_open_ends_the_wait() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
            io.assert_client_closes(Duration::from_secs(6));
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let established = establish_terminal(&registry, 910_008, address, &rig).expect("login");
    let canceller = {
        let registry = Arc::clone(&registry);
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(300));
            assert!(registry.cancel(910_008));
        })
    };
    let error = open_terminal(established, 24, 80, sink as Arc<dyn TerminalSink>).err().expect("cancelled");
    assert_eq!(error.code, ChannelErrorCode::Cancelled);
    canceller.join().unwrap();
    device.join().unwrap();
}

// ===========================================================================
// Hostile devices
// ===========================================================================

fn open_then<R: Send + 'static>(
    id: u64,
    after_open: impl FnOnce(PeerIo) -> R + Send + 'static,
) -> (Arc<RecordingSink>, Box<dyn ChannelHandle>, std::thread::JoinHandle<R>, Arc<ChannelRegistry>) {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(4, 8);
    let (address, device) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let mut io = serve_login(io, &identity, true);
            assert!(matches!(next_action(&mut io, OPEN_WAIT), Some(Action::Open { .. })));
            io.send(&opened_message(true, ""));
            after_open(io)
        }
    });
    let sink = Arc::new(RecordingSink::default());
    let handle = open(&registry, id, address, &rig, &sink).expect("opens").handle;
    (sink, handle, device, registry)
}

#[test]
fn a_compression_bomb_ends_the_connection_and_delivers_nothing() {
    let (sink, mut handle, device, registry) = open_then(910_010, |mut io| {
        io.send(&data_message(0, b"fine\r\n", false));
        // 256 MiB of zeros, a few KiB on the wire: the block header says it is compressed.
        io.send(&data_message(0, &zstd_of(&vec![0u8; 256 * 1024 * 1024]), true));
        io.assert_client_closes(Duration::from_secs(5));
    });
    let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
    assert_eq!(
        RecordingSink::ended(&events),
        Some(TerminalEnd::Failed(ChannelError::with_detail(
            ChannelErrorCode::TerminalDataInvalid,
            "compressed block expands too far"
        )))
    );
    assert_eq!(RecordingSink::output_bytes(&events), b"fine\r\n", "not one byte of the bomb was delivered");
    device.join().unwrap();
    handle.close();
    assert_eq!(registry.len(), 0);
}

#[test]
fn corrupt_compressed_output_ends_the_connection() {
    let (sink, _handle, device, _registry) = open_then(910_011, |mut io| {
        io.send(&data_message(0, b"this is not zstd", true));
        io.assert_client_closes(Duration::from_secs(5));
    });
    let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
    assert!(matches!(
        RecordingSink::ended(&events),
        Some(TerminalEnd::Failed(e)) if e.code == ChannelErrorCode::TerminalDataInvalid
    ));
    assert!(RecordingSink::output_bytes(&events).is_empty());
    device.join().unwrap();
}

#[test]
fn an_oversized_frame_ends_the_connection_before_it_is_buffered() {
    let (sink, _handle, device, _registry) = open_then(910_012, |mut io| {
        // One frame larger than the terminal's frame limit. (A real device never sends one.)
        let big = vec![b'z'; TERMINAL_MAX_FRAME + 4096];
        io.try_send(&data_message(0, &big, false));
        io.assert_client_closes(Duration::from_secs(5));
    });
    let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
    assert!(matches!(
        RecordingSink::ended(&events),
        Some(TerminalEnd::Failed(e)) if e.code == ChannelErrorCode::ProtocolError
    ));
    assert!(RecordingSink::output_bytes(&events).is_empty(), "the oversized frame delivered nothing");
    device.join().unwrap();
}

#[test]
fn a_replayed_skipped_or_corrupt_frame_ends_the_terminal_for_good() {
    for (case, id) in [("replay", 910_013u64), ("jump", 910_014), ("corrupt", 910_015)] {
        let (sink, mut handle, device, registry) = open_then(id, move |mut io| {
            io.send(&data_message(0, b"before", false));
            match case {
                "replay" => io.replay_last(),
                "jump" => io.send_with_nonce(&data_message(0, b"skipped", false), 99),
                _ => io.send_corrupt(64),
            }
            io.assert_client_closes(Duration::from_secs(5));
        });
        let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
        assert!(
            matches!(RecordingSink::ended(&events), Some(TerminalEnd::Failed(e)) if e.code == ChannelErrorCode::ProtocolError),
            "{case}: {events:?}"
        );
        assert_eq!(RecordingSink::output_bytes(&events), b"before", "{case}: nothing from the bad frame");
        assert!(handle.terminal_send(b"x").is_err(), "{case}: and no input is taken afterwards");
        device.join().unwrap();
        handle.close();
        assert_eq!(registry.len(), 0, "{case}");
    }
}

#[test]
fn output_for_another_terminal_id_is_not_delivered_and_a_terminal_error_is_a_bounded_notice() {
    let (sink, mut handle, device, _registry) = open_then(910_016, |mut io| {
        io.send(&data_message(5, b"someone else's shell", false));
        io.send(&error_message(&format!("write failed\n{}", "y".repeat(500))));
        io.send(&data_message(0, b"mine", false));
        io.send(&closed_message(0));
    });
    let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
    assert_eq!(RecordingSink::output_bytes(&events), b"mine");
    let notices: Vec<&Seen> = events.iter().filter(|e| matches!(e, Seen::Notice(_))).collect();
    assert_eq!(notices.len(), 1);
    if let Seen::Notice(text) = notices[0] {
        assert!(text.starts_with("write failed") && text.chars().count() <= 200 && !text.contains('\n'));
    }
    device.join().unwrap();
    handle.close();
}

#[test]
fn a_close_reason_from_the_device_ends_the_terminal_with_its_classification() {
    let (sink, _handle, device, _registry) = open_then(910_017, |mut io| {
        io.send(&close_reason_message("Connection not allowed"));
        io.assert_client_closes(Duration::from_secs(5));
    });
    let events = sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
    assert!(matches!(
        RecordingSink::ended(&events),
        Some(TerminalEnd::Failed(e)) if e.code == ChannelErrorCode::ConnectionNotAllowed
    ));
    device.join().unwrap();
}

// ===========================================================================
// Input bounds
// ===========================================================================

#[test]
fn input_is_bounded_per_send_and_in_total_and_a_long_paste_arrives_in_order_uncompressed() {
    let (sink, mut handle, device, _registry) = open_then(910_020, |mut io| {
        let mut got = Vec::new();
        let deadline = Instant::now() + Duration::from_secs(8);
        while got.len() < MAX_INPUT_SEND && Instant::now() < deadline {
            if let Ok(Some(message)) = io.recv_within(Duration::from_millis(200)) {
                if let Some(Action::Data { bytes, compressed, id }) = decode_action(&message) {
                    assert!(!compressed && id == 0);
                    assert!(bytes.len() <= 16 * 1024, "one TerminalData never exceeds 16 KiB");
                    got.extend(bytes);
                }
            }
        }
        io.send(&closed_message(0));
        got
    });
    // More than one send is too large.
    assert_eq!(handle.terminal_send(&vec![0u8; MAX_INPUT_SEND + 1]).unwrap_err().code, ChannelErrorCode::InvalidArgument);
    // A full-size paste goes through and arrives intact.
    let paste: Vec<u8> = (0..MAX_INPUT_SEND).map(|i| (i % 251) as u8).collect();
    handle.terminal_send(&paste).unwrap();
    let got = device.join().unwrap();
    assert_eq!(got, paste);
    sink.wait_for("the end", |e| RecordingSink::ended(e).is_some());
}

#[test]
fn the_input_queue_refuses_beyond_its_budget_instead_of_growing() {
    use crate::channel::terminal::__test_enqueue_budget;
    // 512 KiB fit, the next byte does not; nothing is dropped silently.
    let result = __test_enqueue_budget(MAX_INPUT_SEND, MAX_INPUT_PENDING / MAX_INPUT_SEND + 1);
    assert_eq!(result.accepted, MAX_INPUT_PENDING / MAX_INPUT_SEND);
    assert_eq!(result.refusal, Some(ChannelErrorCode::TerminalInputOverflow));
}

// ===========================================================================
// The loop's own gates (a channel `establish` would never build)
// ===========================================================================

fn hand_built(
    stream: TcpStream,
    strict: bool,
    security: ChannelSecurityOutcome,
    terminal_supported: bool,
    registry: &Arc<ChannelRegistry>,
    id: u64,
) -> EstablishedChannel {
    let key = [9u8; 32];
    let peer_stream = PeerStream::from(stream);
    let crypto = if strict {
        CryptoChannel::new_strict(peer_stream, &key, &key)
    } else {
        CryptoChannel::new(peer_stream, &key, &key)
    };
    let slot: ChannelSlot = registry.admit(id, "id:hand-built").unwrap();
    let peer = ChannelPeerSummary { terminal_supported, ..ChannelPeerSummary::default() };
    EstablishedChannel::terminal_for_test(crypto, security, peer, slot)
}

fn loopback_pair() -> (TcpStream, TcpStream) {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let client = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
    let (server, _) = listener.accept().unwrap();
    (client, server)
}

#[test]
fn the_loop_refuses_an_unverified_plain_or_lenient_channel_and_sends_nothing() {
    let verified = ChannelSecurityOutcome { encrypted: true, verified: true, identity_pk: Some([1; 32]) };
    let cases = [
        ("unverified", true, ChannelSecurityOutcome { encrypted: true, verified: false, identity_pk: None }, true),
        ("plain", true, ChannelSecurityOutcome { encrypted: false, verified: false, identity_pk: None }, true),
        ("lenient framing", false, verified, true),
    ];
    for (index, (case, strict, security, supported)) in cases.into_iter().enumerate() {
        let registry = ChannelRegistry::new(4, 8);
        let (client, mut server) = loopback_pair();
        let established = hand_built(client, strict, security, supported, &registry, 920_000 + index as u64);
        let sink = Arc::new(RecordingSink::default());
        let error = open_terminal(established, 24, 80, sink as Arc<dyn TerminalSink>).err().expect(case);
        assert_eq!(error.code, ChannelErrorCode::RequiresVerifiedChannel, "{case}");
        // The client's side is gone and not one byte was written to the device.
        use std::io::Read;
        server.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let mut buf = [0u8; 16];
        assert_eq!(server.read(&mut buf).unwrap_or(0), 0, "{case}: nothing was sent");
        assert_eq!(registry.len(), 0, "{case}");
    }
}
