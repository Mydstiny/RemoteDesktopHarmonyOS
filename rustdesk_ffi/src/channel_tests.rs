// channel_tests.rs — the shared connection layer against fake controlled
// devices, rendezvous servers and relays (host `cargo test`).
//
// Layout: login behaviour (C-1), security gates and strict frames (C-2), then
// the registry/limits/cancel rules. What the controlled side *received* is
// asserted as often as what the client returned: "no Hash reply", "no
// LoginRequest", "nothing after the switch to raw" are the security claims.

use crate::channel::auth::{
    AuthChallenge, KIND_APPROVAL, KIND_PASSWORD, KIND_SECURITY_NOTICE, KIND_TWO_FACTOR,
};
use crate::channel::error::{channel_error_of, ChannelErrorCode};
use crate::channel::login::{classify_refusal, hashed_password, LoginTimeouts};
use crate::channel::registry::ChannelRegistry;
use crate::channel::error::ChannelError;
use crate::channel::{
    self, establish_with, ChannelCredentials, ChannelEvents, ChannelOptions,
    ChannelPurpose, ChannelRequest, ChannelRoute, ChannelSecurity, ChannelSecurityOutcome,
    ChannelStage, DialedPeer, EstablishedChannel, OsLogin, PeerPin, RendezvousRoute,
};
use crate::channel::auth::Secret;
use crate::channel_test_support::*;
use crate::connector::{RustDeskConnectionStrategy, RustDeskConnector};
use crate::peer_stream::PeerStream;
use crate::protocol::message_proto::{Auth2FA, Hash, Message, Message_oneof_union};
use crate::protocol::rendezvous_proto::ConnType;
use ed25519_dalek::SigningKey;
use std::collections::VecDeque;
use std::io;
use std::net::{SocketAddr, TcpStream};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const PEER_ID: &str = "812345678";
const SALT: &str = "salt-1";
const CHALLENGE: &str = "challenge-1";
const BANNER: &[u8] = b"SSH-2.0-OpenSSH_9.6p1 Test\r\n";

/// Short waits so the failure paths finish quickly.
fn quick() -> LoginTimeouts {
    LoginTimeouts {
        peer_response: Duration::from_millis(600),
        approval: Duration::from_millis(900),
        user: Duration::from_millis(700),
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

    fn server_key_b64(&self) -> String {
        public_key_base64(&self.server_key)
    }

    fn signed_pk(&self) -> Vec<u8> {
        server_signed_pk(&self.server_key, PEER_ID, &self.identity)
    }

    fn identity_pk(&self) -> [u8; 32] {
        self.identity.verifying_key().to_bytes()
    }
}

/// Dial a fake controlled device over loopback and run the real key
/// exchange against it.
fn kx_dialer(
    address: SocketAddr,
    signed_pk: Vec<u8>,
    server_key_b64: Option<String>,
) -> impl FnMut(&mut RustDeskConnector, &ChannelRequest, ConnType) -> io::Result<DialedPeer> {
    move |connector, _request, _conn_type| {
        let stream = TcpStream::connect(address)?;
        stream.set_write_timeout(Some(Duration::from_secs(5)))?;
        let mut peer_stream = PeerStream::from(stream);
        connector.set_connect_state(crate::connector::ConnState::KeyExchanging);
        let verified = connector.secure_peer_verified(
            &mut peer_stream,
            PEER_ID,
            &signed_pk,
            server_key_b64.as_deref(),
        )?;
        Ok(DialedPeer { stream: peer_stream, verified, login_username: PEER_ID.to_string() })
    }
}

/// A direct listener: plain, no key exchange.
fn plain_dialer(
    address: SocketAddr,
) -> impl FnMut(&mut RustDeskConnector, &ChannelRequest, ConnType) -> io::Result<DialedPeer> {
    move |_connector, _request, _conn_type| {
        let stream = TcpStream::connect(address)?;
        Ok(DialedPeer {
            stream: PeerStream::from(stream),
            verified: None,
            login_username: "127.0.0.1".to_string(),
        })
    }
}

fn dummy_route() -> ChannelRoute {
    ChannelRoute::Rendezvous(RendezvousRoute {
        host: "127.0.0.1".to_string(),
        port: 21116,
        relay_fallback_port: 21117,
        relay_override_host: None,
        server_key: Secret::new(""),
        api_token: Secret::new(""),
        peer_id: PEER_ID.to_string(),
        shared_access_key: false,
        strategy: RustDeskConnectionStrategy::ForceRelay,
    })
}

fn pf_request(id: u64, password: &str) -> ChannelRequest {
    ChannelRequest {
        connection_id: id,
        purpose: ChannelPurpose::PortForward { host: "127.0.0.1".to_string(), port: 22 },
        security: ChannelSecurity::AllowUnverified,
        route: dummy_route(),
        credentials: ChannelCredentials { password: Secret::new(password), request_approval: false },
        options: ChannelOptions::default(),
        pin: PeerPin::NotApplicable,
        timeouts: quick(),
    }
}

fn terminal_request(id: u64, password: &str, pin: PeerPin) -> ChannelRequest {
    ChannelRequest {
        connection_id: id,
        purpose: ChannelPurpose::Terminal { service_id: None, os_login: None },
        security: ChannelSecurity::RequireVerified,
        route: dummy_route(),
        credentials: ChannelCredentials { password: Secret::new(password), request_approval: false },
        options: ChannelOptions::default(),
        pin,
        timeouts: quick(),
    }
}

fn direct_route(address: SocketAddr) -> ChannelRoute {
    ChannelRoute::Direct { host: address.ip().to_string(), port: address.port() }
}

/// Records everything and answers questions from a script, synchronously
/// inside the callback (the login loop picks the answer up on its next turn).
struct Recorder {
    registry: Arc<ChannelRegistry>,
    connection_id: u64,
    answers: Mutex<VecDeque<(u32, String)>>,
    challenges: Mutex<Vec<AuthChallenge>>,
    stages: Mutex<Vec<ChannelStage>>,
    security: Mutex<Vec<ChannelSecurityOutcome>>,
}

impl Recorder {
    fn new(registry: &Arc<ChannelRegistry>, connection_id: u64, answers: &[(u32, &str)]) -> Self {
        Self {
            registry: Arc::clone(registry),
            connection_id,
            answers: Mutex::new(answers.iter().map(|(k, v)| (*k, v.to_string())).collect()),
            challenges: Mutex::new(Vec::new()),
            stages: Mutex::new(Vec::new()),
            security: Mutex::new(Vec::new()),
        }
    }

    fn kinds(&self) -> Vec<u32> {
        self.challenges.lock().unwrap().iter().map(|c| c.kind).collect()
    }
}

impl ChannelEvents for Recorder {
    fn progress(&self, stage: ChannelStage) {
        self.stages.lock().unwrap().push(stage);
    }

    fn auth_challenge(&self, challenge: &AuthChallenge) {
        self.challenges.lock().unwrap().push(*challenge);
        if let Some((kind, value)) = self.answers.lock().unwrap().pop_front() {
            assert_eq!(kind, challenge.kind, "scripted answer does not fit the question");
            assert!(
                self.registry.submit_auth(self.connection_id, challenge.challenge_id, kind, &value),
                "answer was refused"
            );
        }
    }

    fn channel_security(&self, outcome: &ChannelSecurityOutcome) {
        self.security.lock().unwrap().push(*outcome);
    }
}

fn run<D>(
    registry: &Arc<ChannelRegistry>,
    request: ChannelRequest,
    recorder: &Recorder,
    mut dial: D,
) -> Result<EstablishedChannel, ChannelError>
where
    D: FnMut(&mut RustDeskConnector, &ChannelRequest, ConnType) -> io::Result<DialedPeer>,
{
    establish_with(registry, request, recorder, &mut dial)
}

fn registry() -> Arc<ChannelRegistry> {
    ChannelRegistry::new(4, 8)
}

/// The usual encrypted peer: key exchange, Hash, one login that must carry the
/// right hashed password. Returns the LoginRequest it saw and the live IO.
fn serve_login(mut io: PeerIo, identity: &SigningKey, password: &str) -> (PeerIo, crate::protocol::message_proto::LoginRequest) {
    io.key_exchange(PEER_ID, identity).expect("key exchange");
    io.send(&hash_message(SALT, CHALLENGE));
    let login = io.recv_login();
    assert_eq!(
        login.get_password(),
        &expected_password_hash(password, SALT, CHALLENGE)[..],
        "hashed password"
    );
    (io, login)
}

// ===========================================================================
// C-1: purposes and login
// ===========================================================================

#[test]
fn hashing_and_request_layout_are_independent_of_the_session_code() {
    let mut hash = Hash::new();
    hash.set_salt("s".into());
    hash.set_challenge("c".into());
    assert_eq!(hashed_password("pw", &hash), expected_password_hash("pw", "s", "c"));
    assert_ne!(hashed_password("pw", &hash), hashed_password("pw2", &hash));
}

#[test]
fn a_port_forward_login_names_the_target_and_carries_no_stream_options() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, login) = serve_login(io, &identity, "devpass");
            io.send_batch_then_raw(&[login_ok_message("Mac OS", "1.4.8", false)], BANNER);
            // After the switch to raw the client must never write again.
            io.assert_client_silent(Duration::from_millis(300));
            login
        }
    });
    let recorder = Recorder::new(&registry, 710_001, &[]);
    let channel = run(
        &registry,
        pf_request(710_001, "devpass"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("login");
    assert!(channel.security.verified && channel.security.encrypted);
    assert_eq!(channel.security.identity_pk, Some(rig.identity_pk()));
    assert_eq!(channel.peer.platform, "Mac OS");

    let (mut parts, slot) = channel.into_port_forward_raw().expect("raw hand-off");
    let mut collected = parts.residual.clone();
    while collected.len() < BANNER.len() {
        use std::io::Read;
        let mut buf = [0u8; 64];
        parts.stream.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let n = parts.stream.read(&mut buf).expect("banner");
        assert!(n > 0, "peer closed before the banner");
        collected.extend_from_slice(&buf[..n]);
    }
    assert_eq!(collected, BANNER, "banner must arrive whole and in order");
    drop(slot);

    let login = peer.join().unwrap();
    assert_eq!(login.get_username(), PEER_ID);
    assert!(login.has_port_forward() && !login.has_terminal() && !login.has_file_transfer());
    assert_eq!(login.get_port_forward().get_host(), "127.0.0.1");
    assert_eq!(login.get_port_forward().get_port(), 22);
    assert!(!login.has_option(), "a tunnel login must not carry stream options");
    assert!(!login.get_video_ack_required());
    assert!(!login.has_os_login());
    assert_eq!(login.get_session_id(), 0);
    assert_eq!(login.get_my_platform(), "OHOS");
    assert_eq!(registry.len(), 0, "the slot is released with the channel");
}

#[test]
fn the_login_response_and_the_first_banner_bytes_in_one_segment_lose_nothing() {
    // RT06: the controlled side connects its target before it answers, so the
    // banner can share a TCP write with the LoginResponse (and a TestDelay).
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let _ = io.recv_login();
            io.send_batch_then_raw(
                &[test_delay_message(7001), login_ok_message("Linux", "1.5.1", true)],
                BANNER,
            );
            // The TestDelay in the same segment is answered before the hand-off.
            let echo = io.recv().expect("echo of the batched TestDelay");
            match echo.union {
                Some(Message_oneof_union::test_delay(delay)) => assert_eq!(delay.get_time(), 7001),
                other => panic!("expected an echoed TestDelay, got {other:?}"),
            }
            io.assert_client_silent(Duration::from_millis(250));
        }
    });
    let recorder = Recorder::new(&registry, 710_002, &[]);
    let channel = run(
        &registry,
        pf_request(710_002, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("login");
    let (parts, _slot) = channel.into_port_forward_raw().unwrap();
    assert_eq!(parts.residual, BANNER, "everything after the LoginResponse is handed over");
    peer.join().unwrap();
}

#[test]
fn every_test_delay_is_answered_wherever_it_arrives() {
    // RT07 / Q05: before the Hash, between request and response.
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&test_delay_message(11));
            io.send(&hash_message(SALT, CHALLENGE));
            io.send(&test_delay_message(12));
            let mut echoes = Vec::new();
            let mut login_seen = false;
            while echoes.len() < 2 || !login_seen {
                match io.recv().unwrap().union {
                    Some(Message_oneof_union::test_delay(delay)) => echoes.push(delay.get_time()),
                    Some(Message_oneof_union::login_request(_)) => {
                        login_seen = true;
                        io.send(&test_delay_message(13));
                    }
                    other => panic!("unexpected {other:?}"),
                }
            }
            // The one sent after the request is echoed too.
            match io.recv().unwrap().union {
                Some(Message_oneof_union::test_delay(delay)) => echoes.push(delay.get_time()),
                other => panic!("expected the third echo, got {other:?}"),
            }
            io.send(&login_ok_message("Windows", "1.4.8", false));
            echoes
        }
    });
    let recorder = Recorder::new(&registry, 710_003, &[]);
    run(
        &registry,
        pf_request(710_003, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("login");
    let mut echoes = peer.join().unwrap();
    echoes.sort();
    assert_eq!(echoes, vec![11, 12, 13]);
}

#[test]
fn a_terminal_login_carries_only_the_terminal_and_uses_a_strict_channel() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, login) = serve_login(io, &identity, "devpass");
            io.send(&login_ok_message("Windows", "1.5.1", true));
            io.assert_client_silent(Duration::from_millis(200));
            login
        }
    });
    let recorder = Recorder::new(&registry, 710_004, &[]);
    let mut channel = run(
        &registry,
        terminal_request(710_004, "devpass", PeerPin::FirstUse),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("terminal login");
    assert!(channel.crypto_for_test().is_strict(), "a terminal channel is strict (D8)");
    assert!(channel.peer.terminal_supported);
    assert!(channel.into_port_forward_raw().is_err(), "a terminal never switches to raw");
    let login = peer.join().unwrap();
    assert!(login.has_terminal() && !login.has_port_forward());
    assert!(login.get_terminal().get_service_id().is_empty(), "no persistent session in v1");
    assert!(!login.has_option(), "terminal_persistent is not requested either");
    assert!(!login.has_os_login(), "no OS account unless the caller supplies one");
    assert_eq!(registry.len(), 0);
}

#[test]
fn a_terminal_sends_the_os_account_only_when_given_and_never_to_a_port_forward() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, login) = serve_login(io, &identity, "pw");
            io.send(&login_ok_message("Windows", "1.5.1", true));
            login
        }
    });
    let mut request = terminal_request(710_005, "pw", PeerPin::FirstUse);
    request.purpose = ChannelPurpose::Terminal {
        service_id: None,
        os_login: Some(OsLogin { username: "admin".to_string(), password: Secret::new("os-secret") }),
    };
    let recorder = Recorder::new(&registry, 710_005, &[]);
    run(&registry, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .expect("login");
    let login = peer.join().unwrap();
    assert_eq!(login.get_os_login().get_username(), "admin");
    assert_eq!(login.get_os_login().get_password(), "os-secret");

    // The type system keeps an OS account out of a tunnel login.
    let forward = channel::login::build_login_request(
        &ChannelPurpose::PortForward { host: "h".to_string(), port: 1 },
        "peer",
        Vec::new(),
    );
    assert!(!forward.has_os_login());
    // And Debug output of a request never prints a secret.
    let debug = format!("{:?}", terminal_request(1, "very-secret-pw", PeerPin::FirstUse));
    assert!(!debug.contains("very-secret-pw") && !debug.contains("os-secret"));
}

#[test]
fn click_approval_login_sends_an_empty_password_and_waits_through_repeated_prompts() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let first = io.recv_login();
            io.send(&login_error_message("No Password Access"));
            thread::sleep(Duration::from_millis(250));
            io.send(&hash_message(SALT, CHALLENGE));
            let retransmitted = io.recv_login();
            io.send(&login_error_message("No Password Access"));
            io.send(&login_ok_message("Mac OS", "1.4.8", false));
            (first, retransmitted)
        }
    });
    // A stored password must not leak into an approval request.
    let mut request = pf_request(710_006, "stored-password");
    request.credentials.request_approval = true;
    let recorder = Recorder::new(&registry, 710_006, &[]);
    run(&registry, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .expect("approved");
    let (first, retransmitted) = peer.join().unwrap();
    assert!(first.get_password().is_empty() && retransmitted.get_password().is_empty());
    assert!(recorder.stages.lock().unwrap().contains(&ChannelStage::WaitingApproval));
    assert!(recorder.kinds().is_empty(), "approval by request needs no question");
}

#[test]
fn a_click_approval_peer_asked_with_a_password_needs_consent_before_waiting() {
    let rig = Rig::new();
    // Non-interactive callers get needs_interaction (RT30), nothing more is sent.
    let registry_a = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.send(&login_error_message("No Password Access"));
            io.assert_client_closes(Duration::from_secs(2));
        }
    });
    let recorder = Recorder::new(&registry_a, 710_007, &[]);
    let error = run(
        &registry_a,
        pf_request(710_007, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .expect("refused");
    assert_eq!(error.code, ChannelErrorCode::NeedsInteraction);
    peer.join().unwrap();

    // Interactive: ask once (approval), then re-send an empty-password request.
    let registry_b = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.send(&login_error_message("No Password Access"));
            let approval_request = io.recv_login();
            io.send(&login_ok_message("Mac OS", "1.4.8", false));
            approval_request
        }
    });
    let mut request = pf_request(710_008, "pw");
    request.options.allow_interactive_auth = true;
    let recorder = Recorder::new(&registry_b, 710_008, &[(KIND_APPROVAL, "")]);
    run(&registry_b, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .expect("approved after consent");
    assert_eq!(recorder.kinds(), vec![KIND_APPROVAL]);
    assert!(peer.join().unwrap().get_password().is_empty());
}

#[test]
fn a_wrong_password_is_re_asked_with_a_bounded_budget_and_new_answers_are_hashed() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let first = io.recv_login();
            io.send(&login_error_message("Wrong Password"));
            let second = io.recv_login();
            io.send(&login_error_message("Wrong Password"));
            let third = io.recv_login();
            io.send(&login_ok_message("Linux", "1.5.0", false));
            (first, second, third)
        }
    });
    let mut request = pf_request(710_009, "stored");
    request.options.allow_interactive_auth = true;
    let recorder = Recorder::new(
        &registry,
        710_009,
        &[(KIND_PASSWORD, "typed-1"), (KIND_PASSWORD, "typed-2")],
    );
    run(&registry, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .expect("accepted on the third request");
    let (first, second, third) = peer.join().unwrap();
    assert_eq!(first.get_password(), &expected_password_hash("stored", SALT, CHALLENGE)[..]);
    assert_eq!(second.get_password(), &expected_password_hash("typed-1", SALT, CHALLENGE)[..]);
    assert_eq!(third.get_password(), &expected_password_hash("typed-2", SALT, CHALLENGE)[..]);
    assert_eq!(recorder.kinds(), vec![KIND_PASSWORD, KIND_PASSWORD]);
}

#[test]
fn a_wrong_stored_password_fails_without_interaction_and_exhausts_after_three_answers() {
    let rig = Rig::new();
    // No interaction: auth_failed, one request only.
    let registry_a = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let _ = io.recv_login();
            io.send(&login_error_message("Wrong Password"));
            io.assert_client_closes(Duration::from_secs(2));
        }
    });
    let recorder = Recorder::new(&registry_a, 710_010, &[]);
    let error = run(
        &registry_a,
        pf_request(710_010, "stored"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::AuthFailed);
    peer.join().unwrap();

    // Interactive: three wrong answers, then the fourth question is refused.
    let registry_b = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let mut requests = 0;
            loop {
                if io.recv_within(Duration::from_secs(3)).ok().flatten().is_none() {
                    break;
                }
                requests += 1;
                io.send(&login_error_message("Wrong Password"));
            }
            requests
        }
    });
    let mut request = pf_request(710_011, "stored");
    request.options.allow_interactive_auth = true;
    request.timeouts.user = Duration::from_secs(1);
    let recorder = Recorder::new(
        &registry_b,
        710_011,
        &[(KIND_PASSWORD, "a"), (KIND_PASSWORD, "b"), (KIND_PASSWORD, "c")],
    );
    let error = run(&registry_b, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .err()
        .unwrap();
    assert_eq!(error.code, ChannelErrorCode::AuthFailed);
    assert_eq!(recorder.kinds().len(), 3, "exactly three questions");
    assert_eq!(peer.join().unwrap(), 4, "the stored password plus three answers");
}

#[test]
fn two_factor_is_asked_resubmitted_and_never_served_without_interaction() {
    let rig = Rig::new();
    let registry_a = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.send(&login_error_message("2FA Required"));
            io.assert_client_closes(Duration::from_secs(2));
        }
    });
    let recorder = Recorder::new(&registry_a, 710_012, &[]);
    let error = run(
        &registry_a,
        pf_request(710_012, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::NeedsInteraction);
    peer.join().unwrap();

    let registry_b = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.send(&login_error_message("2FA Required"));
            let first: Auth2FA = match io.recv().unwrap().union {
                Some(Message_oneof_union::auth_2fa(code)) => code,
                other => panic!("expected Auth2FA, got {other:?}"),
            };
            io.send(&login_error_message("Wrong 2FA Code"));
            let second: Auth2FA = match io.recv().unwrap().union {
                Some(Message_oneof_union::auth_2fa(code)) => code,
                other => panic!("expected Auth2FA, got {other:?}"),
            };
            io.send(&login_ok_message("Linux", "1.5.1", false));
            (first, second)
        }
    });
    let mut request = pf_request(710_013, "pw");
    request.options.allow_interactive_auth = true;
    let recorder = Recorder::new(
        &registry_b,
        710_013,
        &[(KIND_TWO_FACTOR, "111111"), (KIND_TWO_FACTOR, "222222")],
    );
    run(&registry_b, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .expect("accepted");
    let (first, second) = peer.join().unwrap();
    assert_eq!(first.get_code(), "111111");
    assert_eq!(second.get_code(), "222222");
    assert!(first.get_hwid().is_empty());
}

#[test]
fn peer_refusals_map_to_closed_codes() {
    let cases = [
        ("No permission of IP tunneling", ChannelErrorCode::NoPermissionTunnel),
        ("No permission of terminal", ChannelErrorCode::NoPermissionTerminal),
        (
            "Failed to access remote 127.0.0.1:22, please make sure if it is open",
            ChannelErrorCode::TargetUnreachable,
        ),
        ("Connection not allowed", ChannelErrorCode::ConnectionNotAllowed),
        ("Your ip is blocked by the peer", ChannelErrorCode::ConnectionNotAllowed),
        ("Please try 1 minute later", ChannelErrorCode::LoginLocked),
        (
            "No active console user logged on, please connect and logon first.",
            ChannelErrorCode::OsLoginRequired,
        ),
        ("Incorrect username or password.", ChannelErrorCode::OsLoginRejected),
        ("Wrong Password", ChannelErrorCode::AuthFailed),
        ("something nobody has seen\nbefore", ChannelErrorCode::LoginRefused),
    ];
    for (text, expected) in cases {
        let error = classify_refusal(text);
        assert_eq!(error.code, expected, "{text}");
        assert!(!error.detail.contains('\n'));
    }
    assert_eq!(classify_refusal("Please try 1 minute later").retry_after_seconds, 60);
    assert!(classify_refusal(&"x".repeat(1000)).detail.chars().count() <= 120);
}

#[test]
fn a_peer_refusal_ends_the_login_with_its_code_on_the_wire() {
    let rig = Rig::new();
    for (text, expected, id) in [
        ("No permission of IP tunneling", ChannelErrorCode::NoPermissionTunnel, 710_014u64),
        ("Failed to access remote 127.0.0.1:22", ChannelErrorCode::TargetUnreachable, 710_015),
    ] {
        let registry = registry();
        let (address, peer) = spawn_peer({
            let identity = rig.identity.clone();
            move |io| {
                let (mut io, _) = serve_login(io, &identity, "pw");
                io.send(&login_error_message(text));
            }
        });
        let recorder = Recorder::new(&registry, id, &[]);
        let error = run(
            &registry,
            pf_request(id, "pw"),
            &recorder,
            kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
        )
        .err()
        .unwrap();
        assert_eq!(error.code, expected);
        peer.join().unwrap();
        assert_eq!(registry.len(), 0);
    }
}

#[test]
fn silence_after_the_request_times_out_and_closing_after_the_hash_is_peer_closed() {
    let rig = Rig::new();
    let registry_a = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.assert_client_closes(Duration::from_secs(3));
        }
    });
    let recorder = Recorder::new(&registry_a, 710_016, &[]);
    let started = Instant::now();
    let error = run(
        &registry_a,
        pf_request(710_016, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::Timeout);
    assert!(started.elapsed() < Duration::from_secs(3));
    peer.join().unwrap();

    let registry_b = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            // Drop the connection instead of waiting for the request.
        }
    });
    let recorder = Recorder::new(&registry_b, 710_017, &[]);
    let error = run(
        &registry_b,
        pf_request(710_017, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::PeerClosed);
    peer.join().unwrap();
}

#[test]
fn oversize_frames_unexpected_acceptance_and_chatter_are_protocol_errors() {
    let rig = Rig::new();
    // A login response before any request.
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&login_ok_message("Linux", "1", false));
            io.assert_client_closes(Duration::from_secs(2));
        }
    });
    let recorder = Recorder::new(&registry, 710_018, &[]);
    let error = run(
        &registry,
        pf_request(710_018, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::ProtocolError);
    peer.join().unwrap();

    // Endless unrelated frames.
    let registry = self::registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let _ = io.recv_login();
            for _ in 0..400 {
                let mut message = Message::new();
                message.set_cursor_id(7);
                io.send(&message);
            }
        }
    });
    let recorder = Recorder::new(&registry, 710_019, &[]);
    let error = run(
        &registry,
        pf_request(710_019, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::ProtocolError);
    let _ = peer.join();
}

#[test]
fn an_unanswered_question_expires_and_a_cancel_ends_a_wait_promptly() {
    let rig = Rig::new();
    // Expiry.
    let registry_a = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let _ = io.recv_login();
            io.send(&login_error_message("2FA Required"));
            io.assert_client_closes(Duration::from_secs(3));
        }
    });
    let mut request = pf_request(710_020, "pw");
    request.options.allow_interactive_auth = true;
    request.timeouts.user = Duration::from_millis(400);
    let recorder = Recorder::new(&registry_a, 710_020, &[]);
    let error = run(&registry_a, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .err()
        .unwrap();
    assert_eq!(error.code, ChannelErrorCode::AuthExpired);
    assert_eq!(recorder.kinds(), vec![KIND_TWO_FACTOR]);
    peer.join().unwrap();

    // Cancel during an approval wait.
    let registry_b = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            let _ = io.recv_login();
            io.send(&login_error_message("No Password Access"));
            io.assert_client_closes(Duration::from_secs(5));
        }
    });
    let mut request = pf_request(710_021, "");
    request.credentials.request_approval = true;
    request.timeouts.approval = Duration::from_secs(60);
    let canceller = {
        let registry = Arc::clone(&registry_b);
        thread::spawn(move || {
            thread::sleep(Duration::from_millis(300));
            assert!(registry.cancel(710_021));
        })
    };
    let recorder = Recorder::new(&registry_b, 710_021, &[]);
    let started = Instant::now();
    let error = run(&registry_b, request, &recorder, kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())))
        .err()
        .unwrap();
    assert_eq!(error.code, ChannelErrorCode::Cancelled);
    assert!(started.elapsed() < Duration::from_secs(2), "cancel must not wait for the deadline");
    canceller.join().unwrap();
    peer.join().unwrap();
    assert_eq!(registry_b.len(), 0);
}

#[test]
fn a_cancel_that_arrives_before_the_connect_still_wins() {
    let registry = registry();
    assert!(!registry.cancel(710_022), "unknown id: nothing to close, but the cancel is remembered");
    let watched = WatchedListener::start();
    let recorder = Recorder::new(&registry, 710_022, &[]);
    let error = run(&registry, pf_request(710_022, "pw"), &recorder, plain_dialer(watched.address))
        .err()
        .unwrap();
    assert_eq!(error.code, ChannelErrorCode::Cancelled);
    assert_eq!(watched.connections(), 0, "no network after a cancel");
    assert_eq!(registry.len(), 0);
    // The id is usable again afterwards.
    let again = crate::ConnectEpochReservation::new(710_022);
    assert!(!crate::connect_cancelled(again.epoch()));
}

#[test]
fn request_validation_refuses_unusable_input_before_any_network_work() {
    let registry = registry();
    let watched = WatchedListener::start();
    let recorder = Recorder::new(&registry, 710_023, &[]);
    let mut cases: Vec<ChannelRequest> = Vec::new();
    cases.push(pf_request(0, "pw"));
    let mut zero_port = pf_request(710_023, "pw");
    zero_port.purpose = ChannelPurpose::PortForward { host: "127.0.0.1".to_string(), port: 0 };
    cases.push(zero_port);
    let mut rdp_special = pf_request(710_023, "pw");
    rdp_special.purpose = ChannelPurpose::PortForward { host: "RDP".to_string(), port: 22 };
    cases.push(rdp_special);
    let mut blank_host = pf_request(710_023, "pw");
    blank_host.purpose = ChannelPurpose::PortForward { host: "a b".to_string(), port: 22 };
    cases.push(blank_host);
    let mut terminal_unverified = terminal_request(710_023, "pw", PeerPin::FirstUse);
    terminal_unverified.security = ChannelSecurity::AllowUnverified;
    cases.push(terminal_unverified);
    for request in cases {
        let error = run(&registry, request, &recorder, plain_dialer(watched.address)).err().unwrap();
        assert_eq!(error.code, ChannelErrorCode::InvalidArgument);
    }
    assert_eq!(watched.connections(), 0);
    assert_eq!(registry.len(), 0);
}

// ===========================================================================
// C-2: security gates, strict frames
// ===========================================================================

#[test]
fn gate_helpers_decide_on_the_exact_conditions() {
    // Gate 1: direct and shared keys can never be verified.
    let mut direct_terminal = terminal_request(1, "", PeerPin::FirstUse);
    direct_terminal.route = ChannelRoute::Direct { host: "10.0.0.2".to_string(), port: 21118 };
    assert_eq!(
        channel::static_gate(&direct_terminal).err().unwrap().code,
        ChannelErrorCode::RequiresVerifiedChannel
    );
    let mut shared_terminal = terminal_request(1, "", PeerPin::FirstUse);
    if let ChannelRoute::Rendezvous(route) = &mut shared_terminal.route {
        route.shared_access_key = true;
    }
    assert_eq!(
        channel::static_gate(&shared_terminal).err().unwrap().code,
        ChannelErrorCode::RequiresVerifiedChannel
    );
    assert!(channel::static_gate(&terminal_request(1, "", PeerPin::FirstUse)).is_ok());
    let mut direct_forward = pf_request(1, "");
    direct_forward.route = ChannelRoute::Direct { host: "10.0.0.2".to_string(), port: 21118 };
    assert!(channel::static_gate(&direct_forward).is_ok(), "a tunnel may use a direct listener");

    // Gate 2: the ID server must have signed the peer, and a key must exist.
    assert!(channel::route_gate(ChannelSecurity::RequireVerified, true, &[1, 2, 3]).is_ok());
    assert!(channel::route_gate(ChannelSecurity::RequireVerified, true, &[]).is_err());
    assert!(channel::route_gate(ChannelSecurity::RequireVerified, false, &[1, 2, 3]).is_err());
    assert!(channel::route_gate(ChannelSecurity::AllowUnverified, false, &[]).is_ok());
}

#[test]
fn the_outcome_gate_refuses_plain_and_compares_the_pin_in_all_three_states() {
    use crate::connector::VerifiedPeer;
    let peer = VerifiedPeer { key: [7u8; 32], identity_pk: [9u8; 32] };
    assert_eq!(
        channel::outcome_gate(ChannelSecurity::RequireVerified, &PeerPin::FirstUse, None)
            .err()
            .unwrap()
            .code,
        ChannelErrorCode::RequiresVerifiedChannel
    );
    let plain = channel::outcome_gate(ChannelSecurity::AllowUnverified, &PeerPin::NotApplicable, None)
        .unwrap();
    assert!(!plain.encrypted && !plain.verified && plain.identity_pk.is_none());

    let first = channel::outcome_gate(ChannelSecurity::RequireVerified, &PeerPin::FirstUse, Some(&peer))
        .unwrap();
    assert_eq!(first.identity_pk, Some([9u8; 32]));
    assert!(channel::outcome_gate(
        ChannelSecurity::RequireVerified,
        &PeerPin::Expected([9u8; 32]),
        Some(&peer)
    )
    .is_ok());
    assert_eq!(
        channel::outcome_gate(ChannelSecurity::RequireVerified, &PeerPin::Expected([1u8; 32]), Some(&peer))
            .err()
            .unwrap()
            .code,
        ChannelErrorCode::PeerIdentityChanged
    );
    // An unreadable record is never first use (P15).
    assert_eq!(
        channel::outcome_gate(ChannelSecurity::RequireVerified, &PeerPin::Unavailable, Some(&peer))
            .err()
            .unwrap()
            .code,
        ChannelErrorCode::PeerPinUnavailable
    );
}

#[test]
fn a_terminal_on_a_direct_or_shared_key_route_never_touches_the_network() {
    let registry = registry();
    let watched = WatchedListener::start();

    let mut direct = terminal_request(720_001, "pw", PeerPin::FirstUse);
    direct.route = direct_route(watched.address);
    let recorder = Recorder::new(&registry, 720_001, &[]);
    let error = run(&registry, direct, &recorder, plain_dialer(watched.address)).err().unwrap();
    assert_eq!(error.code, ChannelErrorCode::RequiresVerifiedChannel);

    let mut shared = terminal_request(720_002, "pw", PeerPin::FirstUse);
    if let ChannelRoute::Rendezvous(route) = &mut shared.route {
        route.shared_access_key = true;
    }
    let recorder = Recorder::new(&registry, 720_002, &[]);
    let error = run(&registry, shared, &recorder, plain_dialer(watched.address)).err().unwrap();
    assert_eq!(error.code, ChannelErrorCode::RequiresVerifiedChannel);

    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0, "the gate comes before the dial");
    assert_eq!(registry.len(), 0, "and before a place is taken");
}

#[test]
fn a_dial_that_ends_plain_is_refused_for_a_terminal_before_the_hash_is_answered() {
    // RN02/RN03: even if every earlier gate were bypassed, the outcome gate
    // stops the login: the controlled side receives no frame at all.
    let registry = registry();
    let (address, peer) = spawn_peer(|mut io| {
        io.try_send(&hash_message(SALT, CHALLENGE));
        io.assert_client_silent(Duration::from_millis(500));
    });
    let recorder = Recorder::new(&registry, 720_003, &[]);
    let error = run(
        &registry,
        terminal_request(720_003, "pw", PeerPin::FirstUse),
        &recorder,
        plain_dialer(address),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::RequiresVerifiedChannel);
    assert_eq!(error.detail, "plain");
    peer.join().unwrap();
}

#[test]
fn a_changed_or_unreadable_peer_identity_stops_before_any_credential_and_reports_the_key_seen() {
    let rig = Rig::new();
    for (pin, expected, id) in [
        (PeerPin::Expected([5u8; 32]), ChannelErrorCode::PeerIdentityChanged, 720_004u64),
        (PeerPin::Unavailable, ChannelErrorCode::PeerPinUnavailable, 720_005),
    ] {
        let registry = registry();
        let (address, peer) = spawn_peer({
            let identity = rig.identity.clone();
            move |mut io| {
                io.key_exchange(PEER_ID, &identity).unwrap();
                io.assert_client_closes_without_sending(Duration::from_secs(2));
            }
        });
        let recorder = Recorder::new(&registry, id, &[]);
        let error = run(
            &registry,
            terminal_request(id, "pw", pin),
            &recorder,
            kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
        )
        .err()
        .unwrap();
        assert_eq!(error.code, expected);
        // The caller can show the new fingerprint even though the open failed.
        let seen = recorder.security.lock().unwrap().clone();
        assert_eq!(seen.len(), 1);
        assert_eq!(seen[0].identity_pk, Some(rig.identity_pk()));
        peer.join().unwrap();
    }
}

#[test]
fn a_first_use_pin_is_accepted_and_the_identity_key_is_reported_for_recording() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.send(&login_ok_message("Mac OS", "1.5.1", true));
        }
    });
    let recorder = Recorder::new(&registry, 720_006, &[]);
    let channel = run(
        &registry,
        terminal_request(720_006, "pw", PeerPin::Expected(rig.identity_pk())),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("matching pin");
    assert_eq!(channel.security.identity_pk, Some(rig.identity_pk()));
    peer.join().unwrap();
}

#[test]
fn a_signature_by_the_wrong_server_or_an_impostor_identity_never_reaches_login() {
    let rig = Rig::new();
    // 1. The route answer was signed by another server key.
    let other_server = new_signing_key();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            // The client refuses the route's pk before it reads our SignedId.
            let _ = io.key_exchange(PEER_ID, &identity);
        }
    });
    let recorder = Recorder::new(&registry, 720_007, &[]);
    let error = run(
        &registry,
        terminal_request(720_007, "pw", PeerPin::FirstUse),
        &recorder,
        kx_dialer(
            address,
            server_signed_pk(&other_server, PEER_ID, &rig.identity),
            Some(rig.server_key_b64()),
        ),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::PeerVerificationFailed);
    let _ = peer.join();

    // 2. The device answers with a SignedId from a key the server did not sign.
    let impostor = new_signing_key();
    let registry = self::registry();
    let (address, peer) = spawn_peer(move |mut io| {
        let _ = io.key_exchange(PEER_ID, &impostor);
        io.assert_client_closes(Duration::from_secs(2));
    });
    let recorder = Recorder::new(&registry, 720_008, &[]);
    let error = run(
        &registry,
        terminal_request(720_008, "pw", PeerPin::FirstUse),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::PeerVerificationFailed);
    let _ = peer.join();

    // 3. A SignedId for a different device id.
    let registry = self::registry();
    let identity = rig.identity.clone();
    let (address, peer) = spawn_peer(move |mut io| {
        let _ = io.key_exchange("999999999", &identity);
        io.assert_client_closes(Duration::from_secs(2));
    });
    let recorder = Recorder::new(&registry, 720_009, &[]);
    let error = run(
        &registry,
        terminal_request(720_009, "pw", PeerPin::FirstUse),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::PeerVerificationFailed);
    let _ = peer.join();
}

#[test]
fn a_terminal_channel_dies_on_a_skipped_nonce_during_login_but_a_tunnel_channel_recovers() {
    let rig = Rig::new();
    // Terminal: the Hash arrives under nonce 3 instead of 1.
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send_with_nonce(&hash_message(SALT, CHALLENGE), 3);
            io.assert_client_closes(Duration::from_secs(2));
        }
    });
    let recorder = Recorder::new(&registry, 720_010, &[]);
    let error = run(
        &registry,
        terminal_request(720_010, "pw", PeerPin::FirstUse),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::ProtocolError);
    peer.join().unwrap();

    // Tunnel: the established desktop-style channel resynchronizes (and the
    // difference is deliberate: only the terminal needs the strict rules).
    let registry = self::registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send_with_nonce(&hash_message(SALT, CHALLENGE), 3);
            let _ = io.recv_login();
            io.send_with_nonce(&login_ok_message("Linux", "1.5.1", false), 4);
        }
    });
    let recorder = Recorder::new(&registry, 720_011, &[]);
    run(
        &registry,
        pf_request(720_011, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("the lenient tunnel channel accepts a forward nonce skip");
    let _ = peer.join();
}

#[test]
fn a_replayed_or_corrupted_frame_after_the_terminal_login_terminates_the_channel() {
    let rig = Rig::new();
    for (case, id) in [("replay", 720_012u64), ("corrupt", 720_013), ("jump", 720_014)] {
        let registry = registry();
        let (address, peer) = spawn_peer({
            let identity = rig.identity.clone();
            move |io| {
                let (mut io, _) = serve_login(io, &identity, "pw");
                io.send(&login_ok_message("Linux", "1.5.1", true));
                match case {
                    "replay" => io.replay_last(),
                    "corrupt" => io.send_corrupt(64),
                    _ => io.send_with_nonce(&test_delay_message(1), 99),
                }
                io.assert_client_closes(Duration::from_secs(3));
            }
        });
        let recorder = Recorder::new(&registry, id, &[]);
        let channel = run(
            &registry,
            terminal_request(id, "pw", PeerPin::FirstUse),
            &recorder,
            kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
        )
        .expect("login");
        let (mut crypto, _, _slot) = channel.into_terminal().unwrap();
        crypto.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        assert!(crypto.recv().is_err(), "{case}: the bad frame must be refused");
        assert!(crypto.is_terminated(), "{case}: and the channel must not recover");
        assert!(crypto.send(b"x").is_err(), "{case}: nor accept more input");
        drop(crypto);
        peer.join().unwrap();
    }
}

#[test]
fn an_unencrypted_tunnel_sends_no_credential_until_the_caller_acknowledged_it() {
    // D17 / RT02: on a direct listener the Hash is read, then nothing is sent.
    let registry_a = registry();
    let (address, peer) = spawn_peer(|mut io| {
        io.send(&hash_message(SALT, CHALLENGE));
        io.assert_client_silent(Duration::from_millis(500));
        io.assert_client_closes(Duration::from_secs(2));
    });
    let recorder = Recorder::new(&registry_a, 730_001, &[]);
    let error = run(&registry_a, pf_request(730_001, "pw"), &recorder, plain_dialer(address))
        .err()
        .unwrap();
    assert_eq!(error.code, ChannelErrorCode::PlainNotAcknowledged);
    peer.join().unwrap();

    // Interactive: a security notice is asked first; the request follows only
    // after the answer, and it is the first frame the peer sees.
    let registry_b = registry();
    let (address, peer) = spawn_peer(|mut io| {
        io.send(&hash_message(SALT, CHALLENGE));
        let login = io.recv_login();
        assert_eq!(login.get_password(), &expected_password_hash("pw", SALT, CHALLENGE)[..]);
        assert_eq!(login.get_username(), "127.0.0.1");
        io.send(&login_ok_message("Linux", "1.4.8", false));
    });
    let mut request = pf_request(730_002, "pw");
    request.options.allow_interactive_auth = true;
    let recorder = Recorder::new(&registry_b, 730_002, &[(KIND_SECURITY_NOTICE, "")]);
    let channel = run(&registry_b, request, &recorder, plain_dialer(address)).expect("after consent");
    assert_eq!(recorder.kinds(), vec![KIND_SECURITY_NOTICE]);
    assert!(!channel.security.encrypted && !channel.security.verified);
    peer.join().unwrap();

    // Already acknowledged (plainack): no question.
    let registry_c = registry();
    let (address, peer) = spawn_peer(|mut io| {
        io.send(&hash_message(SALT, CHALLENGE));
        let _ = io.recv_login();
        io.send(&login_ok_message("Linux", "1.4.8", false));
    });
    let mut request = pf_request(730_003, "pw");
    request.options.allow_unverified_login = true;
    let recorder = Recorder::new(&registry_c, 730_003, &[]);
    run(&registry_c, request, &recorder, plain_dialer(address)).expect("acknowledged earlier");
    assert!(recorder.kinds().is_empty());
    peer.join().unwrap();
}

#[test]
fn an_unsigned_relay_is_plain_for_a_tunnel_and_the_notice_precedes_the_two_factor_code() {
    // Unsigned route: the client sends the empty setup message; the device
    // continues in plain frames. A 2FA prompt must not be answered before the
    // plain-channel acknowledgement.
    let registry = registry();
    let (address, peer) = spawn_peer(|mut io| {
        io.accept_plain_setup().expect("empty setup message");
        io.send(&hash_message(SALT, CHALLENGE));
        io.assert_client_silent(Duration::from_millis(400));
    });
    let recorder = Recorder::new(&registry, 730_004, &[]);
    let error = run(
        &registry,
        pf_request(730_004, "pw"),
        &recorder,
        kx_dialer(address, Vec::new(), Some("".to_string())),
    )
    .err()
    .unwrap();
    assert_eq!(error.code, ChannelErrorCode::PlainNotAcknowledged);
    peer.join().unwrap();
}

#[test]
fn the_registry_caps_concurrent_channels_per_device_and_refuses_before_dialing() {
    let rig = Rig::new();
    let registry = ChannelRegistry::new(1, 8);
    let hold = Arc::new(std::sync::Barrier::new(2));
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        let hold = Arc::clone(&hold);
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "pw");
            io.send(&login_ok_message("Linux", "1.4.8", false));
            hold.wait();
            io.assert_client_silent(Duration::from_millis(100));
        }
    });
    let recorder = Recorder::new(&registry, 740_001, &[]);
    let first = run(
        &registry,
        pf_request(740_001, "pw"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("first channel");

    let watched = WatchedListener::start();
    let recorder_two = Recorder::new(&registry, 740_002, &[]);
    let error = run(&registry, pf_request(740_002, "pw"), &recorder_two, plain_dialer(watched.address))
        .err()
        .unwrap();
    assert_eq!(error.code, ChannelErrorCode::TooManyConnections);
    thread::sleep(Duration::from_millis(80));
    assert_eq!(watched.connections(), 0);

    hold.wait();
    drop(first);
    peer.join().unwrap();
    assert_eq!(registry.len(), 0, "closing gives the place back");
}

#[test]
fn a_failed_attempt_releases_its_place_and_secrets_are_not_in_error_text() {
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |io| {
            let (mut io, _) = serve_login(io, &identity, "hunter2-password");
            io.send(&login_error_message("Wrong Password"));
        }
    });
    let recorder = Recorder::new(&registry, 740_003, &[]);
    let error = run(
        &registry,
        pf_request(740_003, "hunter2-password"),
        &recorder,
        kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .err()
    .unwrap();
    peer.join().unwrap();
    assert_eq!(registry.len(), 0);
    let io_text = format!("{:?} {}", error, error.clone().into_io());
    assert!(!io_text.contains("hunter2") && !io_text.contains(PEER_ID));
    assert!(channel_error_of(&error.clone().into_io()).is_some());
}

// ===========================================================================
// Full route: fake hbbs and hbbr, the real dial
// ===========================================================================

struct RelayRig {
    rig: Rig,
    hbbs: FakeHbbs,
    relay_address: SocketAddr,
}

fn rendezvous_route_to(hbbs: &FakeHbbs, relay: SocketAddr, server_key: &str) -> ChannelRoute {
    ChannelRoute::Rendezvous(RendezvousRoute {
        host: "127.0.0.1".to_string(),
        port: hbbs.address.port(),
        relay_fallback_port: relay.port(),
        relay_override_host: None,
        server_key: Secret::new(server_key),
        api_token: Secret::new(""),
        peer_id: PEER_ID.to_string(),
        shared_access_key: false,
        strategy: RustDeskConnectionStrategy::ForceRelay,
    })
}

fn relay_rig(
    rig: Rig,
    relay_address: SocketAddr,
    signed_pk: Vec<u8>,
) -> RelayRig {
    let relay_text = relay_address.to_string();
    let hbbs = FakeHbbs::start(move |_conn_type| HbbsAnswer::Relay {
        relay_server: relay_text.clone(),
        uuid: "ticket-uuid-1".to_string(),
        signed_pk: signed_pk.clone(),
    });
    RelayRig { rig, hbbs, relay_address }
}

#[test]
fn a_tunnel_connects_through_rendezvous_and_relay_with_the_port_forward_connection_type() {
    let rig = Rig::new();
    let (relay_address, relay) = spawn_relay({
        let identity = rig.identity.clone();
        move |io, seen| {
            let (mut io, login) = serve_login(io, &identity, "pw");
            io.send_batch_then_raw(&[login_ok_message("Linux", "1.5.1", false)], BANNER);
            io.assert_client_silent(Duration::from_millis(200));
            (seen, login)
        }
    });
    let signed = rig.signed_pk();
    let key_b64 = rig.server_key_b64();
    let rr = relay_rig(rig, relay_address, signed);
    let registry = registry();
    let mut request = pf_request(750_001, "pw");
    request.route = rendezvous_route_to(&rr.hbbs, rr.relay_address, &key_b64);
    let recorder = Recorder::new(&registry, 750_001, &[]);
    let channel = channel::establish(&registry, request, &recorder).expect("tunnel");
    let (parts, _slot) = channel.into_port_forward_raw().unwrap();
    assert_eq!(parts.residual, BANNER);

    let (seen_relay, login) = relay.join().unwrap();
    let punches = rr.hbbs.seen();
    assert_eq!(punches.len(), 1);
    assert_eq!(punches[0].conn_type, ConnType::PORT_FORWARD);
    assert_eq!(punches[0].peer_id, PEER_ID);
    assert_eq!(punches[0].licence_key, key_b64);
    assert_eq!(seen_relay.conn_type, ConnType::PORT_FORWARD);
    assert_eq!(seen_relay.uuid, "ticket-uuid-1");
    assert!(login.has_port_forward());
    let stages = recorder.stages.lock().unwrap().clone();
    assert!(stages.contains(&ChannelStage::KeyExchange) && stages.contains(&ChannelStage::LoggedIn));
    let _ = rr.rig.identity_pk();
}

#[test]
fn a_terminal_connects_with_the_terminal_connection_type_over_a_strict_verified_channel() {
    let rig = Rig::new();
    let (relay_address, relay) = spawn_relay({
        let identity = rig.identity.clone();
        move |io, seen| {
            let (mut io, login) = serve_login(io, &identity, "pw");
            io.send(&login_ok_message("Windows", "1.5.1", true));
            io.assert_client_silent(Duration::from_millis(200));
            (seen, login)
        }
    });
    let signed = rig.signed_pk();
    let key_b64 = rig.server_key_b64();
    let identity_pk = rig.identity_pk();
    let rr = relay_rig(rig, relay_address, signed);
    let registry = registry();
    let mut request = terminal_request(750_002, "pw", PeerPin::FirstUse);
    request.route = rendezvous_route_to(&rr.hbbs, rr.relay_address, &key_b64);
    let recorder = Recorder::new(&registry, 750_002, &[]);
    let mut channel = channel::establish(&registry, request, &recorder).expect("terminal");
    assert!(channel.crypto_for_test().is_strict());
    assert_eq!(channel.security.identity_pk, Some(identity_pk));
    let (seen_relay, login) = relay.join().unwrap();
    assert_eq!(rr.hbbs.seen()[0].conn_type, ConnType::TERMINAL);
    assert_eq!(seen_relay.conn_type, ConnType::TERMINAL);
    assert!(login.has_terminal());
}

#[test]
fn an_unsigned_route_is_refused_for_a_terminal_before_the_relay_or_the_peer_is_contacted() {
    // RN02: the hbbs answer carries no signed key. Nothing connects to the
    // relay (and so nothing is sent to the device), and the refusal is not
    // retried under another connection type.
    let rig = Rig::new();
    let watched_relay = WatchedListener::start();
    let key_b64 = rig.server_key_b64();
    let rr = relay_rig(rig, watched_relay.address, Vec::new());
    let registry = registry();
    let mut request = terminal_request(750_003, "pw", PeerPin::FirstUse);
    request.route = rendezvous_route_to(&rr.hbbs, rr.relay_address, &key_b64);
    let recorder = Recorder::new(&registry, 750_003, &[]);
    let error = channel::establish(&registry, request, &recorder).err().unwrap();
    assert_eq!(error.code, ChannelErrorCode::RequiresVerifiedChannel);
    assert_eq!(error.detail, "unsigned");
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched_relay.connections(), 0, "the relay was never contacted");
    assert_eq!(rr.hbbs.seen().len(), 1, "no retry with another connection type");
    assert_eq!(registry.len(), 0);
}

#[test]
fn a_rendezvous_that_rejects_the_specific_connection_type_is_retried_once_with_the_default() {
    let rig = Rig::new();
    let (relay_address, relay) = spawn_relay({
        let identity = rig.identity.clone();
        move |io, seen| {
            let (mut io, login) = serve_login(io, &identity, "pw");
            io.send(&login_ok_message("Linux", "1.4.8", false));
            (seen, login)
        }
    });
    let signed = rig.signed_pk();
    let key_b64 = rig.server_key_b64();
    let relay_text = relay_address.to_string();
    let hbbs = FakeHbbs::start(move |conn_type| {
        if conn_type == ConnType::PORT_FORWARD {
            HbbsAnswer::Refuse("unsupported connection type".to_string())
        } else {
            HbbsAnswer::Relay {
                relay_server: relay_text.clone(),
                uuid: "ticket-uuid-2".to_string(),
                signed_pk: signed.clone(),
            }
        }
    });
    let registry = registry();
    let mut request = pf_request(750_004, "pw");
    request.route = rendezvous_route_to(&hbbs, relay_address, &key_b64);
    let recorder = Recorder::new(&registry, 750_004, &[]);
    channel::establish(&registry, request, &recorder).expect("older hbbs path");
    let (seen_relay, login) = relay.join().unwrap();
    let kinds: Vec<ConnType> = hbbs.seen().iter().map(|p| p.conn_type).collect();
    assert_eq!(kinds, vec![ConnType::PORT_FORWARD, ConnType::DEFAULT_CONN]);
    assert_eq!(seen_relay.conn_type, ConnType::DEFAULT_CONN);
    assert!(login.has_port_forward(), "the LoginRequest still names the real purpose");
}

#[test]
fn an_unknown_device_is_peer_unavailable_and_is_not_retried() {
    let rig = Rig::new();
    let key_b64 = rig.server_key_b64();
    // ID_NOT_EXIST without text: NotFound kind.
    let hbbs = {
        // FakeHbbs only builds Refuse(text); emulate the plain failure code by
        // an empty refusal text, which leaves `failure` at its default
        // (ID_NOT_EXIST).
        FakeHbbs::start(|_| HbbsAnswer::Refuse(String::new()))
    };
    let registry = registry();
    let mut request = pf_request(750_005, "pw");
    request.route = rendezvous_route_to(&hbbs, hbbs.address, &key_b64);
    let recorder = Recorder::new(&registry, 750_005, &[]);
    let error = channel::establish(&registry, request, &recorder).err().unwrap();
    assert_eq!(error.code, ChannelErrorCode::PeerUnavailable);
    assert_eq!(hbbs.seen().len(), 1);
}

#[test]
fn a_direct_tunnel_logs_in_with_the_address_as_username_after_the_acknowledgement() {
    let registry = registry();
    let (address, peer) = spawn_peer(|mut io| {
        io.send(&hash_message(SALT, CHALLENGE));
        let login = io.recv_login();
        io.send(&login_ok_message("Linux", "1.4.8", false));
        login
    });
    let mut request = pf_request(750_006, "pw");
    request.route = direct_route(address);
    request.options.allow_unverified_login = true;
    let recorder = Recorder::new(&registry, 750_006, &[]);
    let channel = channel::establish(&registry, request, &recorder).expect("direct tunnel");
    assert!(!channel.security.encrypted);
    assert_eq!(recorder.security.lock().unwrap()[0].verified, false);
    let login = peer.join().unwrap();
    assert_eq!(login.get_username(), "127.0.0.1", "an IP is sent as is, as the listener expects");
    assert!(login.has_port_forward());
}

/// Answers a question from another thread after a delay, the way the app does (the person types, the UI thread
/// submits); the callback itself returns at once.
struct LateAnswer {
    registry: Arc<ChannelRegistry>,
    connection_id: u64,
    delay: Duration,
    value: &'static str,
    callback_returned_in: Mutex<Option<Duration>>,
}

impl ChannelEvents for LateAnswer {
    fn progress(&self, _stage: ChannelStage) {}

    fn auth_challenge(&self, challenge: &AuthChallenge) {
        let started = Instant::now();
        let registry = Arc::clone(&self.registry);
        let (id, kind, delay, value) = (self.connection_id, challenge.kind, self.delay, self.value);
        let challenge_id = challenge.challenge_id;
        thread::spawn(move || {
            thread::sleep(delay);
            assert!(registry.submit_auth(id, challenge_id, kind, value), "late answer refused");
        });
        *self.callback_returned_in.lock().unwrap() = Some(started.elapsed());
    }

    fn channel_security(&self, _outcome: &ChannelSecurityOutcome) {}
}

#[test]
fn test_delay_is_answered_while_the_person_is_still_typing() {
    // T2: the question's callback returns at once and the answer comes later from another thread; meanwhile the
    // controlled device keeps probing the link and every probe is echoed. (A callback that sleeps until the person
    // answers would stop these replies; the app's callback therefore only posts the question.)
    let rig = Rig::new();
    let registry = registry();
    let (address, peer) = spawn_peer({
        let identity = rig.identity.clone();
        move |mut io| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.send(&hash_message(SALT, CHALLENGE));
            // The client asks for a password first and sends no LoginRequest yet; probe it twice while it waits.
            for probe in [21_i64, 22] {
                io.send(&test_delay_message(probe));
                match io.recv().unwrap().union {
                    Some(Message_oneof_union::test_delay(delay)) => assert_eq!(delay.get_time(), probe),
                    other => panic!("expected the echo of probe {probe}, got {other:?}"),
                }
                thread::sleep(Duration::from_millis(150));
            }
            let _ = io.recv_login();
            io.send(&login_ok_message("Windows", "1.4.8", false));
        }
    });
    let mut request = pf_request(710_040, "");
    request.options.allow_interactive_auth = true;
    request.timeouts.user = Duration::from_secs(5);
    request.timeouts.peer_response = Duration::from_secs(5);
    let events = LateAnswer {
        registry: Arc::clone(&registry),
        connection_id: 710_040,
        delay: Duration::from_millis(600),
        value: "devpass",
        callback_returned_in: Mutex::new(None),
    };
    let started = Instant::now();
    channel::establish_with(
        &registry,
        request,
        &events,
        &mut kx_dialer(address, rig.signed_pk(), Some(rig.server_key_b64())),
    )
    .expect("login with a late answer");
    assert!(started.elapsed() >= Duration::from_millis(600), "the login really waited for the answer");
    let returned = events.callback_returned_in.lock().unwrap().expect("the question was asked");
    assert!(returned < Duration::from_millis(100), "the callback returns at once, it was {returned:?}");
    peer.join().unwrap();
}
