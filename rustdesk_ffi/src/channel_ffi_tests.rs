// channel_ffi_tests.rs — the C surface of the shared connection layer (host
// `cargo test`): release gate, argument validation, error buffers, callbacks,
// answers, cancellation, handles. Network parts run against the fake
// rendezvous server, relay and controlled device of channel_test_support.rs.
//
// The library-wide switches (`rustdesk_channel_set_offered`, installed
// consumers) are process state: every test that touches them holds the
// `FfiScope` guard, which serializes the tests and resets the switches on exit.

use crate::channel::error::{ChannelError, ChannelErrorCode};
use crate::channel::{ChannelPurposeKind, EstablishedChannel};
use crate::channel_ffi::*;
use crate::channel_test_support::*;
use crate::protocol::rendezvous_proto::ConnType;
use std::ffi::{c_char, c_void, CStr, CString};
use std::net::SocketAddr;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

static SERIAL: Mutex<()> = Mutex::new(());

struct FfiScope {
    _guard: MutexGuard<'static, ()>,
}

impl FfiScope {
    fn new() -> Self {
        let guard = SERIAL.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        reset_switches();
        Self { _guard: guard }
    }
}

impl Drop for FfiScope {
    fn drop(&mut self) {
        reset_switches();
    }
}

fn reset_switches() {
    rustdesk_channel_set_offered(DEFAULT_OFFERED_MASK);
    install_consumer(ChannelPurposeKind::PortForward, None);
    install_consumer(ChannelPurposeKind::Terminal, None);
}

const PEER_ID: &str = "912345678";

// A consumer that keeps the established channel alive until the handle closes.
struct KeptChannel {
    kind: ChannelPurposeKind,
    channel: Option<EstablishedChannel>,
}

static CONSUMED: AtomicU32 = AtomicU32::new(0);
static LAST_CONTEXT: Mutex<Option<(u32, u32)>> = Mutex::new(None);
static SENT: Mutex<Vec<Vec<u8>>> = Mutex::new(Vec::new());
static RESIZED: Mutex<Vec<(u32, u32)>> = Mutex::new(Vec::new());

impl ChannelHandle for KeptChannel {
    fn purpose_kind(&self) -> ChannelPurposeKind {
        self.kind
    }
    fn close(&mut self) {
        self.channel = None;
    }
    fn terminal_send(&mut self, bytes: &[u8]) -> Result<(), ChannelError> {
        SENT.lock().unwrap().push(bytes.to_vec());
        Ok(())
    }
    fn terminal_resize(&mut self, rows: u32, cols: u32) -> Result<(), ChannelError> {
        RESIZED.lock().unwrap().push((rows, cols));
        Ok(())
    }
}

fn keep_channel(kind: ChannelPurposeKind) -> Consumer {
    match kind {
        ChannelPurposeKind::PortForward => |est, ctx| consume(ChannelPurposeKind::PortForward, est, ctx),
        ChannelPurposeKind::Terminal => |est, ctx| consume(ChannelPurposeKind::Terminal, est, ctx),
    }
}

fn consume(
    kind: ChannelPurposeKind,
    channel: EstablishedChannel,
    context: &OpenContext,
) -> Result<ConsumerOutput, ChannelError> {
    CONSUMED.fetch_add(1, Ordering::SeqCst);
    *LAST_CONTEXT.lock().unwrap() = Some((context.rows, context.cols));
    Ok(ConsumerOutput {
        handle: Box::new(KeptChannel { kind, channel: Some(channel) }),
        fd: if kind == ChannelPurposeKind::PortForward { 42 } else { -1 },
    })
}

// ----- C-side callbacks used by the tests -----

#[derive(Default)]
struct CallbackLog {
    stages: Mutex<Vec<u32>>,
    challenges: Mutex<Vec<(u64, u64, u32)>>,
    security: Mutex<Vec<(u32, Option<[u8; 32]>)>>,
    /// Answers to give, in order: (kind, value).
    answers: Mutex<Vec<(u32, CString)>>,
    cancel_on_first_challenge: AtomicU64,
}

extern "C" fn log_progress(user_data: *mut c_void, _connection_id: u64, stage: u32) {
    let log = unsafe { &*(user_data as *const CallbackLog) };
    log.stages.lock().unwrap().push(stage);
}

extern "C" fn log_challenge(
    user_data: *mut c_void,
    connection_id: u64,
    challenge_id: u64,
    kind: u32,
    _attempts: u32,
    _expires_ms: u32,
) {
    let log = unsafe { &*(user_data as *const CallbackLog) };
    log.challenges.lock().unwrap().push((connection_id, challenge_id, kind));
    let cancel = log.cancel_on_first_challenge.load(Ordering::SeqCst);
    if cancel != 0 {
        assert!(rustdesk_channel_cancel_v1(cancel));
        return;
    }
    let mut answers = log.answers.lock().unwrap();
    if !answers.is_empty() {
        let (answer_kind, value) = answers.remove(0);
        assert_eq!(answer_kind, kind);
        let accepted = rustdesk_channel_submit_auth_v1(connection_id, challenge_id, kind, value.as_ptr());
        assert!(accepted, "answer refused");
    }
}

extern "C" fn log_security(
    user_data: *mut c_void,
    _connection_id: u64,
    flags: u32,
    identity_pk: *const u8,
    len: u32,
) {
    let log = unsafe { &*(user_data as *const CallbackLog) };
    let pk = if identity_pk.is_null() || len != 32 {
        None
    } else {
        let mut key = [0u8; 32];
        key.copy_from_slice(unsafe { std::slice::from_raw_parts(identity_pk, 32) });
        Some(key)
    };
    log.security.lock().unwrap().push((flags, pk));
}

fn callbacks() -> RustDeskChannelCallbacksV1 {
    RustDeskChannelCallbacksV1 {
        struct_size: std::mem::size_of::<RustDeskChannelCallbacksV1>() as u32,
        reserved: 0,
        on_progress: Some(log_progress),
        on_auth_challenge: Some(log_challenge),
        on_channel_security: Some(log_security),
    }
}

struct Strings {
    host: CString,
    key: CString,
    token: CString,
    relay: CString,
    peer: CString,
    password: CString,
}

impl Strings {
    fn relay_route(hbbs: &FakeHbbs, key: &str, password: &str) -> Self {
        let _ = hbbs;
        Self {
            host: CString::new("127.0.0.1").unwrap(),
            key: CString::new(key).unwrap(),
            token: CString::new("").unwrap(),
            relay: CString::new("").unwrap(),
            peer: CString::new(PEER_ID).unwrap(),
            password: CString::new(password).unwrap(),
        }
    }

    fn config(&self, id: u64, route_kind: u32, port: u16, flags: u32) -> RustDeskChannelConfigV1 {
        RustDeskChannelConfigV1 {
            struct_size: std::mem::size_of::<RustDeskChannelConfigV1>() as u32,
            flags,
            connection_id: id,
            route_kind,
            port: i32::from(port),
            relay_fallback_port: if route_kind == RUSTDESK_CHANNEL_ROUTE_DIRECT { 0 } else { 21117 },
            reserved0: 0,
            host: self.host.as_ptr(),
            key: self.key.as_ptr(),
            token: self.token.as_ptr(),
            relay_override_host: self.relay.as_ptr(),
            peer_id: self.peer.as_ptr(),
            password: self.password.as_ptr(),
            reserved: [0; 4],
        }
    }
}

fn err_text(buf: &[u8]) -> String {
    let end = buf.iter().position(|b| *b == 0).unwrap_or(buf.len());
    String::from_utf8_lossy(&buf[..end]).to_string()
}

fn open_forward(
    config: &RustDeskChannelConfigV1,
    cbs: Option<&RustDeskChannelCallbacksV1>,
    log: &CallbackLog,
    buf: &mut [u8],
) -> (i32, u64, i32) {
    let target = CString::new("127.0.0.1").unwrap();
    let mut handle = 0u64;
    let mut fd = -7i32;
    let code = rustdesk_port_forward_open_v1(
        config,
        target.as_ptr(),
        22,
        cbs.map_or(std::ptr::null(), |c| c as *const _),
        log as *const CallbackLog as *mut c_void,
        &mut handle,
        &mut fd,
        buf.as_mut_ptr() as *mut c_char,
        buf.len(),
    );
    (code, handle, fd)
}

fn open_terminal(
    config: &RustDeskChannelConfigV1,
    pin: Option<&RustDeskPeerPinV1>,
    os: Option<&RustDeskOsLoginV1>,
    cbs: Option<&RustDeskChannelCallbacksV1>,
    log: &CallbackLog,
    buf: &mut [u8],
) -> (i32, u64) {
    let mut handle = 0u64;
    let code = rustdesk_terminal_open_v1(
        config,
        24,
        80,
        os.map_or(std::ptr::null(), |o| o as *const _),
        pin.map_or(std::ptr::null(), |p| p as *const _),
        cbs.map_or(std::ptr::null(), |c| c as *const _),
        &terminal_callbacks(),
        log as *const CallbackLog as *mut c_void,
        &mut handle,
        buf.as_mut_ptr() as *mut c_char,
        buf.len(),
    );
    (code, handle)
}

fn pin(state: u32, key: [u8; 32]) -> RustDeskPeerPinV1 {
    RustDeskPeerPinV1 {
        struct_size: std::mem::size_of::<RustDeskPeerPinV1>() as u32,
        state,
        identity_pk: key,
    }
}

struct World {
    server_key: ed25519_dalek::SigningKey,
    identity: ed25519_dalek::SigningKey,
    hbbs: FakeHbbs,
    relay_address: SocketAddr,
}

fn spawn_world<R, F>(serve: F) -> (World, thread::JoinHandle<R>)
where
    R: Send + 'static,
    F: FnOnce(PeerIo, SeenRelayRequest, ed25519_dalek::SigningKey) -> R + Send + 'static,
{
    let server_key = new_signing_key();
    let identity = new_signing_key();
    let identity_for_peer = identity.clone();
    let (relay_address, relay) = spawn_relay(move |io, seen| serve(io, seen, identity_for_peer));
    let signed = server_signed_pk(&server_key, PEER_ID, &identity);
    let relay_text = relay_address.to_string();
    let hbbs = FakeHbbs::start(move |_| HbbsAnswer::Relay {
        relay_server: relay_text.clone(),
        uuid: "ffi-ticket".to_string(),
        signed_pk: signed.clone(),
    });
    (World { server_key, identity, hbbs, relay_address }, relay)
}

fn login_peer(
    mut io: PeerIo,
    identity: &ed25519_dalek::SigningKey,
    password: &str,
    terminal: bool,
) -> crate::protocol::message_proto::LoginRequest {
    io.key_exchange(PEER_ID, identity).expect("key exchange");
    io.send(&hash_message("s", "c"));
    let login = io.recv_login();
    assert_eq!(login.get_password(), &expected_password_hash(password, "s", "c")[..]);
    io.send(&login_ok_message("Linux", "1.5.1", terminal));
    // Hold the connection until the client closes it.
    io.assert_client_closes(Duration::from_secs(5));
    login
}

// ===========================================================================

#[test]
fn abi_sizes_are_pinned_for_the_native_mirror() {
    // The C++ side static_asserts the same numbers (rustdesk_channel_ffi.h).
    assert_eq!(std::mem::size_of::<RustDeskChannelCapabilitiesV1>(), 32);
    assert_eq!(std::mem::size_of::<RustDeskChannelConfigV1>(), 112);
    assert_eq!(std::mem::size_of::<RustDeskChannelCallbacksV1>(), 32);
    assert_eq!(std::mem::size_of::<RustDeskOsLoginV1>(), 24);
    assert_eq!(std::mem::size_of::<RustDeskPeerPinV1>(), 40);
    assert_eq!(std::mem::size_of::<RustDeskTerminalCallbacksV1>(), 32);
    assert_eq!(std::mem::offset_of!(RustDeskTerminalCallbacksV1, on_output), 8);
    assert_eq!(std::mem::offset_of!(RustDeskTerminalCallbacksV1, on_ended), 24);
    assert_eq!(std::mem::offset_of!(RustDeskChannelConfigV1, connection_id), 8);
    assert_eq!(std::mem::offset_of!(RustDeskChannelConfigV1, host), 32);
    assert_eq!(std::mem::offset_of!(RustDeskChannelConfigV1, password), 72);
    assert_eq!(std::mem::offset_of!(RustDeskChannelConfigV1, reserved), 80);
    assert_eq!(std::mem::offset_of!(RustDeskPeerPinV1, identity_pk), 8);
    assert_eq!(std::mem::offset_of!(RustDeskChannelCapabilitiesV1, offered_mask), 8);
}

#[test]
fn the_library_offers_nothing_by_default_and_reports_what_the_native_layer_allowed() {
    // What the process starts with, before any native opt-in (the scope below resets to it).
    assert_eq!(DEFAULT_OFFERED_MASK, 0, "a library nobody opted in for offers nothing");
    let _scope = FfiScope::new();
    assert!(!rustdesk_channel_capabilities_v1(std::ptr::null_mut()));
    let mut caps = RustDeskChannelCapabilitiesV1::default();
    assert!(rustdesk_channel_capabilities_v1(&mut caps));
    assert_eq!(caps.abi_version, 1);
    assert_eq!(caps.struct_size, 32);
    assert_eq!(caps.offered_mask, 0, "no opt-in, no offer: this is what a release build reports");
    assert_eq!(caps.implemented_mask, 0, "no consumer yet (T and N install theirs)");
    assert_eq!((caps.max_per_peer, caps.max_total), (4, 8));

    rustdesk_channel_set_offered(0xff);
    assert!(rustdesk_channel_capabilities_v1(&mut caps));
    assert_eq!(caps.offered_mask, 0b11, "unknown purpose bits are dropped");
    install_consumer(ChannelPurposeKind::Terminal, Some(keep_channel(ChannelPurposeKind::Terminal)));
    assert!(rustdesk_channel_capabilities_v1(&mut caps));
    assert_eq!(caps.implemented_mask, RUSTDESK_CHANNEL_PURPOSE_TERMINAL);
}

#[test]
fn a_build_that_does_not_offer_the_layer_refuses_first_whatever_the_request_holds() {
    let _scope = FfiScope::new();
    let log = CallbackLog::default();
    let mut buf = [0u8; 256];
    // Garbage everywhere: null config, null callbacks. Still channel_unavailable.
    let mut handle = 0u64;
    let mut fd = 0;
    let code = rustdesk_port_forward_open_v1(
        std::ptr::null(),
        std::ptr::null(),
        0,
        std::ptr::null(),
        std::ptr::null_mut(),
        &mut handle,
        &mut fd,
        buf.as_mut_ptr() as *mut c_char,
        buf.len(),
    );
    assert_eq!(code, ChannelErrorCode::Unavailable.value());
    assert!(err_text(&buf).contains("code=channel_unavailable"), "{}", err_text(&buf));
    assert_eq!(handle, 0);

    // A well-formed request against a listener: unavailable, and the listener
    // never sees a connection.
    let watched = WatchedListener::start();
    let strings = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new("").unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new("").unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let config = strings.config(810_001, RUSTDESK_CHANNEL_ROUTE_DIRECT, watched.address.port(), 0);
    let (code, _, _) = open_forward(&config, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::Unavailable.value());
    let pin = pin(RUSTDESK_CHANNEL_PIN_FIRST_USE, [0; 32]);
    let (code, _) = open_terminal(&config, Some(&pin), None, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::Unavailable.value());
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0);

    // Offering only one purpose leaves the other closed.
    rustdesk_channel_set_offered(RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD);
    let (code, _) = open_terminal(&config, Some(&pin), None, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::Unavailable.value());
}

#[test]
fn an_offered_purpose_without_a_consumer_is_not_implemented_and_still_silent_on_the_network() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    let log = CallbackLog::default();
    let mut buf = [0u8; 256];
    let watched = WatchedListener::start();
    let strings = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new("").unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new("").unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let config = strings.config(810_002, RUSTDESK_CHANNEL_ROUTE_DIRECT, watched.address.port(), 0);
    let (code, handle, _) = open_forward(&config, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::NotImplemented.value());
    assert_eq!(handle, 0);
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0);
}

#[test]
fn malformed_arguments_are_refused_before_the_network_with_the_invalid_argument_code() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::PortForward, Some(keep_channel(ChannelPurposeKind::PortForward)));
    install_consumer(ChannelPurposeKind::Terminal, Some(keep_channel(ChannelPurposeKind::Terminal)));
    let consumed_before = CONSUMED.load(Ordering::SeqCst);
    let log = CallbackLog::default();
    let mut buf = [0u8; 256];
    let watched = WatchedListener::start();
    let strings = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new("").unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new("").unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let good = |id| strings.config(id, RUSTDESK_CHANNEL_ROUTE_DIRECT, watched.address.port(), 0);

    let mut cases: Vec<RustDeskChannelConfigV1> = Vec::new();
    let mut wrong_size = good(810_010);
    wrong_size.struct_size = 8;
    cases.push(wrong_size);
    let mut unknown_flag = good(810_011);
    unknown_flag.flags = 1 << 9;
    cases.push(unknown_flag);
    let mut reserved = good(810_012);
    reserved.reserved[2] = 1;
    cases.push(reserved);
    let mut bad_port = good(810_013);
    bad_port.port = 70_000;
    cases.push(bad_port);
    cases.push(good(0));
    let mut bad_route = good(810_014);
    bad_route.route_kind = 9;
    cases.push(bad_route);
    let mut strategy_lan = good(810_015);
    strategy_lan.route_kind = 3; // not a channel route kind
    cases.push(strategy_lan);
    let mut auto = good(810_016);
    auto.route_kind = RUSTDESK_CHANNEL_ROUTE_AUTO; // release-gated like the desktop path
    cases.push(auto);
    let mut direct_with_shared = good(810_017);
    direct_with_shared.flags = RUSTDESK_CHANNEL_FLAG_SHARED_ACCESS_KEY;
    cases.push(direct_with_shared);
    for config in &cases {
        let (code, handle, _) = open_forward(config, None, &log, &mut buf);
        assert!(
            code == ChannelErrorCode::InvalidArgument.value() || code == ChannelErrorCode::Unavailable.value(),
            "code {code} for {}",
            config.connection_id
        );
        assert_eq!(handle, 0);
    }
    // AUTO is release-gated exactly like the desktop strategies: a perfectly
    // valid AUTO request is refused as unavailable, not as malformed.
    let valid_auto = Strings { peer: CString::new(PEER_ID).unwrap(), ..Strings::relay_route_like(&strings) };
    let config = valid_auto.config(810_017, RUSTDESK_CHANNEL_ROUTE_AUTO, watched.address.port(), 0);
    let (code, _, _) = open_forward(&config, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::Unavailable.value(), "{}", err_text(&buf));
    // A direct route must not carry rendezvous fields.
    let stray_key = Strings { key: CString::new("some-key").unwrap(), ..Strings::relay_route_like(&strings) };
    let config = stray_key.config(810_018, RUSTDESK_CHANNEL_ROUTE_DIRECT, watched.address.port(), 0);
    let (code, _, _) = open_forward(&config, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());

    // Callback and tunnel-target validation.
    let bad_callbacks = RustDeskChannelCallbacksV1 { struct_size: 3, ..callbacks() };
    let (code, _, _) = open_forward(&good(810_019), Some(&bad_callbacks), &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());
    let mut handle = 0u64;
    let config = good(810_020);
    let code = rustdesk_port_forward_open_v1(
        &config,
        CString::new("a b").unwrap().as_ptr(),
        22,
        std::ptr::null(),
        std::ptr::null_mut(),
        &mut handle,
        std::ptr::null_mut(),
        buf.as_mut_ptr() as *mut c_char,
        buf.len(),
    );
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());
    let code = rustdesk_port_forward_open_v1(
        &config,
        CString::new("127.0.0.1").unwrap().as_ptr(),
        70_000,
        std::ptr::null(),
        std::ptr::null_mut(),
        &mut handle,
        std::ptr::null_mut(),
        buf.as_mut_ptr() as *mut c_char,
        buf.len(),
    );
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());
    // No out_handle.
    let code = rustdesk_port_forward_open_v1(
        &config,
        CString::new("127.0.0.1").unwrap().as_ptr(),
        22,
        std::ptr::null(),
        std::ptr::null_mut(),
        std::ptr::null_mut(),
        std::ptr::null_mut(),
        std::ptr::null_mut(),
        0,
    );
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());

    // Terminal: size, pin and OS login structs.
    let config = good(810_021);
    let first_use = pin(RUSTDESK_CHANNEL_PIN_FIRST_USE, [0; 32]);
    let (code, _) = open_terminal(&config, None, None, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value(), "the pin state is required");
    let bad_pin = RustDeskPeerPinV1 { state: 7, ..pin(0, [0; 32]) };
    let (code, _) = open_terminal(&config, Some(&bad_pin), None, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());
    let bad_os = RustDeskOsLoginV1 {
        struct_size: 1,
        reserved: 0,
        username: std::ptr::null(),
        password: std::ptr::null(),
    };
    let (code, _) = open_terminal(&config, Some(&first_use), Some(&bad_os), None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::InvalidArgument.value());
    let mut handle = 0u64;
    for (rows, cols) in [(0u32, 80u32), (24, 0), (70_000, 80)] {
        let code = rustdesk_terminal_open_v1(
            &config,
            rows,
            cols,
            std::ptr::null(),
            &first_use,
            std::ptr::null(),
            &terminal_callbacks(),
            std::ptr::null_mut(),
            &mut handle,
            buf.as_mut_ptr() as *mut c_char,
            buf.len(),
        );
        assert_eq!(code, ChannelErrorCode::InvalidArgument.value());
    }
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0, "none of these reached the network");
    assert_eq!(CONSUMED.load(Ordering::SeqCst), consumed_before, "no consumer was reached");
}

impl Strings {
    fn relay_route_like(other: &Strings) -> Strings {
        Strings {
            host: other.host.clone(),
            key: other.key.clone(),
            token: other.token.clone(),
            relay: other.relay.clone(),
            peer: other.peer.clone(),
            password: other.password.clone(),
        }
    }
}

#[test]
fn a_tunnel_opens_through_the_c_surface_with_callbacks_and_closes_by_handle() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::PortForward, Some(keep_channel(ChannelPurposeKind::PortForward)));
    let (world, relay) = spawn_world(|io, seen, identity| (seen, login_peer(io, &identity, "ffi-pass", false)));
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "ffi-pass");
    let config = strings.config(
        810_030,
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY,
        world.hbbs.address.port(),
        0,
    );
    let mut config = config;
    config.relay_fallback_port = world.relay_address.port() as i32;
    let cbs = callbacks();
    let log = CallbackLog::default();
    let mut buf = [1u8; 512];
    let before = live_handle_count_for_test();
    let (code, handle, fd) = open_forward(&config, Some(&cbs), &log, &mut buf);
    assert_eq!(code, 0, "{}", err_text(&buf));
    assert_eq!(err_text(&buf), "", "success clears the error buffer");
    assert_ne!(handle, 0);
    assert_eq!(fd, 42, "the consumer's descriptor is returned");
    assert_eq!(live_handle_count_for_test(), before + 1);
    assert_eq!(*LAST_CONTEXT.lock().unwrap(), Some((0, 0)));
    // Progress and the security outcome reached the C callbacks.
    let stages = log.stages.lock().unwrap().clone();
    assert!(stages.contains(&4) && stages.contains(&5) && stages.contains(&8), "{stages:?}");
    let security = log.security.lock().unwrap().clone();
    assert_eq!(security.len(), 1);
    assert_eq!(security[0].0, 0b11, "encrypted and verified");
    assert_eq!(security[0].1, Some(world.identity.verifying_key().to_bytes()));

    // Wrong purpose for the handle, then the right close; closing twice fails.
    assert_eq!(rustdesk_terminal_close_v1(handle), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(rustdesk_terminal_send_v1(handle, b"x".as_ptr(), 1), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(rustdesk_port_forward_close_v1(handle), 0);
    assert_eq!(rustdesk_port_forward_close_v1(handle), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(live_handle_count_for_test(), before);
    let (seen, login) = relay.join().unwrap();
    assert_eq!(seen.conn_type, ConnType::PORT_FORWARD);
    assert!(login.has_port_forward());
}

#[test]
fn a_terminal_opens_with_its_pin_state_and_serves_send_and_resize_through_the_handle() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::Terminal, Some(keep_channel(ChannelPurposeKind::Terminal)));
    let (world, relay) = spawn_world(|io, seen, identity| (seen, login_peer(io, &identity, "term-pass", true)));
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "term-pass");
    let mut config = strings.config(
        810_031,
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY,
        world.hbbs.address.port(),
        0,
    );
    config.relay_fallback_port = world.relay_address.port() as i32;
    let cbs = callbacks();
    let log = CallbackLog::default();
    let mut buf = [0u8; 512];
    let expected = pin(RUSTDESK_CHANNEL_PIN_EXPECTED, world.identity.verifying_key().to_bytes());
    let (code, handle) = open_terminal(&config, Some(&expected), None, Some(&cbs), &log, &mut buf);
    assert_eq!(code, 0, "{}", err_text(&buf));
    assert_eq!(*LAST_CONTEXT.lock().unwrap(), Some((24, 80)));

    assert_eq!(rustdesk_terminal_send_v1(handle, b"ls\n".as_ptr(), 3), 0);
    assert_eq!(rustdesk_terminal_send_v1(handle, std::ptr::null(), 1), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(rustdesk_terminal_resize_v1(handle, 40, 120), 0);
    assert_eq!(rustdesk_terminal_resize_v1(handle, 0, 120), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(SENT.lock().unwrap().last().cloned(), Some(b"ls\n".to_vec()));
    assert_eq!(RESIZED.lock().unwrap().last().cloned(), Some((40, 120)));
    // A tunnel close cannot close a terminal handle.
    assert_eq!(rustdesk_port_forward_close_v1(handle), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(rustdesk_terminal_close_v1(handle), 0);
    let (seen, login) = relay.join().unwrap();
    assert_eq!(seen.conn_type, ConnType::TERMINAL);
    assert!(login.has_terminal());
}

#[test]
fn terminal_refusals_surface_as_codes_and_the_new_identity_reaches_the_caller() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::Terminal, Some(keep_channel(ChannelPurposeKind::Terminal)));
    let log = CallbackLog::default();
    let mut buf = [0u8; 512];

    // Direct route: refused by the gate with no connection at all.
    let watched = WatchedListener::start();
    let strings = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new("").unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new("").unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let config = strings.config(810_032, RUSTDESK_CHANNEL_ROUTE_DIRECT, watched.address.port(), 0);
    let first_use = pin(RUSTDESK_CHANNEL_PIN_FIRST_USE, [0; 32]);
    let (code, _) = open_terminal(&config, Some(&first_use), None, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::RequiresVerifiedChannel.value());
    assert!(err_text(&buf).contains("code=requires_verified_channel"));
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0);

    // Changed identity: the code is -12 and the callback delivered the key it saw.
    let (world, relay) = spawn_world(|mut io, _seen, identity| {
        io.key_exchange(PEER_ID, &identity).unwrap();
        // A mismatched pin is rejected before the controlled side's Hash.
        io.assert_client_closes_without_sending(Duration::from_secs(3));
    });
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "pw");
    let mut config = strings.config(
        810_033,
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY,
        world.hbbs.address.port(),
        0,
    );
    config.relay_fallback_port = world.relay_address.port() as i32;
    let cbs = callbacks();
    let log = CallbackLog::default();
    let other = pin(RUSTDESK_CHANNEL_PIN_EXPECTED, [3; 32]);
    let (code, handle) = open_terminal(&config, Some(&other), None, Some(&cbs), &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::PeerIdentityChanged.value());
    assert_eq!(handle, 0);
    assert!(err_text(&buf).contains("code=peer_identity_changed"));
    let security = log.security.lock().unwrap().clone();
    assert_eq!(security.len(), 1);
    assert_eq!(security[0].1, Some(world.identity.verifying_key().to_bytes()));
    relay.join().unwrap();
}

#[test]
fn questions_are_answered_through_the_c_surface_and_errors_never_echo_secrets() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::PortForward, Some(keep_channel(ChannelPurposeKind::PortForward)));
    let (world, relay) = spawn_world(|mut io, _seen, identity| {
        io.key_exchange(PEER_ID, &identity).unwrap();
        io.send(&hash_message("s", "c"));
        let _ = io.recv_login();
        io.send(&login_error_message("Wrong Password"));
        let second = io.recv_login();
        assert_eq!(second.get_password(), &expected_password_hash("typed-right", "s", "c")[..]);
        io.send(&login_ok_message("Linux", "1.5.1", false));
        io.assert_client_closes(Duration::from_secs(5));
    });
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "stored-wrong");
    let mut config = strings.config(
        810_034,
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY,
        world.hbbs.address.port(),
        RUSTDESK_CHANNEL_FLAG_ALLOW_INTERACTIVE_AUTH,
    );
    config.relay_fallback_port = world.relay_address.port() as i32;
    let cbs = callbacks();
    let log = CallbackLog::default();
    log.answers.lock().unwrap().push((1, CString::new("typed-right").unwrap()));
    let mut buf = [0u8; 512];
    let (code, handle, _) = open_forward(&config, Some(&cbs), &log, &mut buf);
    assert_eq!(code, 0, "{}", err_text(&buf));
    let challenges = log.challenges.lock().unwrap().clone();
    assert_eq!(challenges.len(), 1);
    assert_eq!(challenges[0].0, 810_034);
    assert_eq!(challenges[0].2, 1);
    // The answered challenge id is dead; so is any other connection's.
    assert!(!rustdesk_channel_submit_auth_v1(810_034, challenges[0].1, 1, CString::new("again").unwrap().as_ptr()));
    assert!(!rustdesk_channel_submit_auth_v1(999_999, challenges[0].1, 1, CString::new("x").unwrap().as_ptr()));
    assert_eq!(rustdesk_port_forward_close_v1(handle), 0);
    relay.join().unwrap();

    // Non-interactive wrong password: code -16, text free of the secrets.
    let (world, relay) = spawn_world(|mut io, _seen, identity| {
        io.key_exchange(PEER_ID, &identity).unwrap();
        io.send(&hash_message("s", "c"));
        let _ = io.recv_login();
        io.send(&login_error_message("Wrong Password"));
    });
    let key_text = public_key_base64(&world.server_key);
    let strings = Strings::relay_route(&world.hbbs, &key_text, "hunter2-secret");
    let mut config =
        strings.config(810_035, RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY, world.hbbs.address.port(), 0);
    config.relay_fallback_port = world.relay_address.port() as i32;
    let log = CallbackLog::default();
    let (code, handle, _) = open_forward(&config, None, &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::AuthFailed.value());
    assert_eq!(handle, 0);
    let text = err_text(&buf);
    assert!(text.starts_with("RDERR|stage=channel|code=auth_failed|attempt=810035|"), "{text}");
    assert!(!text.contains("hunter2") && !text.contains(PEER_ID) && !text.contains(&key_text));
    assert_eq!(text.matches('\n').count(), 0);
    relay.join().unwrap();
}

#[test]
fn cancel_through_the_c_surface_ends_a_blocked_open() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::PortForward, Some(keep_channel(ChannelPurposeKind::PortForward)));
    let (world, relay) = spawn_world(|mut io, _seen, identity| {
        io.key_exchange(PEER_ID, &identity).unwrap();
        io.send(&hash_message("s", "c"));
        let _ = io.recv_login();
        io.send(&login_error_message("2FA Required"));
        io.assert_client_closes(Duration::from_secs(5));
    });
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "pw");
    let mut config = strings.config(
        810_036,
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY,
        world.hbbs.address.port(),
        RUSTDESK_CHANNEL_FLAG_ALLOW_INTERACTIVE_AUTH,
    );
    config.relay_fallback_port = world.relay_address.port() as i32;
    let cbs = callbacks();
    let log = CallbackLog::default();
    // The first question (2FA) is answered by cancelling the connection.
    log.cancel_on_first_challenge.store(810_036, Ordering::SeqCst);
    let mut buf = [0u8; 512];
    let started = Instant::now();
    let (code, handle, _) = open_forward(&config, Some(&cbs), &log, &mut buf);
    assert_eq!(code, ChannelErrorCode::Cancelled.value());
    assert_eq!(handle, 0);
    assert!(started.elapsed() < Duration::from_secs(3));
    relay.join().unwrap();
    // The id works again afterwards.
    assert!(!rustdesk_channel_cancel_v1(810_036), "nothing left to cancel");
    assert!(!rustdesk_channel_cancel_v1(0));
}

#[test]
fn undersized_config_is_rejected_before_reading_connection_data() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD);
    #[repr(C, align(8))]
    struct OldPrefix {
        struct_size: u32,
    }
    let prefix = OldPrefix { struct_size: 4 };
    let host = CString::new("127.0.0.1").unwrap();
    let mut handle = u64::MAX;
    let mut fd = 123;
    let mut error = [0u8; 256];
    let result = rustdesk_port_forward_open_v1(
        (&prefix as *const OldPrefix).cast(),
        host.as_ptr(),
        22,
        std::ptr::null(),
        std::ptr::null_mut(),
        &mut handle,
        &mut fd,
        error.as_mut_ptr().cast(),
        error.len(),
    );
    assert_eq!(result, ChannelErrorCode::InvalidArgument.value());
    assert_eq!((handle, fd), (0, -1));
    assert!(err_text(&error).contains("attempt=0"));
}

#[test]
fn error_text_is_truncated_to_the_callers_buffer_and_always_terminated() {
    let _scope = FfiScope::new();
    let log = CallbackLog::default();
    let mut tiny = [0x7fu8; 12];
    let mut handle = 0u64;
    let code = rustdesk_port_forward_open_v1(
        std::ptr::null(),
        std::ptr::null(),
        0,
        std::ptr::null(),
        std::ptr::null_mut(),
        &mut handle,
        std::ptr::null_mut(),
        tiny.as_mut_ptr() as *mut c_char,
        tiny.len(),
    );
    assert_eq!(code, ChannelErrorCode::Unavailable.value());
    assert_eq!(tiny[11], 0, "terminated inside the buffer");
    let text = unsafe { CStr::from_ptr(tiny.as_ptr() as *const c_char) }.to_str().unwrap().to_string();
    assert_eq!(text, "RDERR|stage");
    // A zero-length buffer is not written to.
    let sentinel = [0x55u8; 4];
    let mut zero = sentinel;
    let _ = rustdesk_port_forward_open_v1(
        std::ptr::null(),
        std::ptr::null(),
        0,
        std::ptr::null(),
        std::ptr::null_mut(),
        &mut handle,
        std::ptr::null_mut(),
        zero.as_mut_ptr() as *mut c_char,
        0,
    );
    assert_eq!(zero, sentinel);
    let _ = &log;
}

// ===========================================================================
// T-1: the real tunnel consumer through the C surface
// ===========================================================================

#[test]
fn the_library_serves_port_forward_and_the_terminal_by_default() {
    // What a process that never called install_consumer reports.
    assert_eq!(
        default_implemented_mask_for_test(),
        RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD | RUSTDESK_CHANNEL_PURPOSE_TERMINAL,
        "T installs the tunnel pump, N the terminal loop"
    );
}

#[test]
fn a_tunnel_carries_bytes_over_the_returned_descriptor_and_ends_when_the_handle_closes() {
    use std::io::{Read, Write};
    use std::os::fd::FromRawFd;
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::PortForward, Some(crate::channel::tunnel::port_forward_consumer));
    let mut caps = RustDeskChannelCapabilitiesV1::default();
    assert!(rustdesk_channel_capabilities_v1(&mut caps));
    assert_eq!(caps.implemented_mask & RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD, 1);

    let (world, relay) = spawn_world(|mut io, seen, identity| {
        io.key_exchange(PEER_ID, &identity).expect("key exchange");
        io.send(&hash_message("s", "c"));
        let login = io.recv_login();
        io.send_batch_then_raw(&[login_ok_message("Linux", "1.5.1", false)], b"SSH-2.0-ffi\r\n");
        let mut stream = io.stream;
        stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut got = [0u8; 4];
        stream.read_exact(&mut got).unwrap();
        stream.write_all(b"pong").unwrap();
        let mut rest = Vec::new();
        let _ = stream.read_to_end(&mut rest);
        (seen, login, got)
    });
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "ffi-pass");
    let mut config = strings.config(810_040, RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY, world.hbbs.address.port(), 0);
    config.relay_fallback_port = world.relay_address.port() as i32;
    let log = CallbackLog::default();
    let cbs = callbacks();
    let mut buf = [1u8; 512];
    let (code, handle, fd) = open_forward(&config, Some(&cbs), &log, &mut buf);
    assert_eq!(code, 0, "{}", err_text(&buf));
    assert!(fd >= 0, "a real descriptor");
    // SAFETY: the open returned ownership of this descriptor.
    let mut local = unsafe { std::os::unix::net::UnixStream::from_raw_fd(fd) };
    local.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
    let mut banner = [0u8; 13];
    local.read_exact(&mut banner).unwrap();
    assert_eq!(&banner, b"SSH-2.0-ffi\r\n");
    local.write_all(b"ping").unwrap();
    let mut pong = [0u8; 4];
    local.read_exact(&mut pong).unwrap();
    assert_eq!(&pong, b"pong");
    assert_eq!(rustdesk_port_forward_close_v1(handle), 0);
    // The close ended the local end too.
    let mut byte = [0u8; 1];
    assert_eq!(local.read(&mut byte).unwrap_or(0), 0);
    let (seen, login, got) = relay.join().unwrap();
    assert_eq!(&got, b"ping");
    assert_eq!(seen.conn_type, ConnType::PORT_FORWARD);
    assert!(login.has_port_forward() && !login.has_option());
    assert_eq!(
        crate::channel::registry::ChannelRegistry::global().peer_count(&format!("id:{PEER_ID}")),
        0,
        "the place was given back"
    );
}

// ===========================================================================
// N-1: the real terminal consumer through the C surface
// ===========================================================================

#[derive(Default)]
struct TerminalLog {
    output: Mutex<Vec<u8>>,
    notices: Mutex<Vec<String>>,
    ended: Mutex<Vec<(u32, i32)>>,
}

extern "C" fn term_output(user_data: *mut c_void, bytes: *const u8, len: u32) {
    let log = unsafe { &*(user_data as *const TerminalLog) };
    let slice = unsafe { std::slice::from_raw_parts(bytes, len as usize) };
    log.output.lock().unwrap().extend_from_slice(slice);
}

extern "C" fn term_notice(user_data: *mut c_void, message: *const c_char) {
    let log = unsafe { &*(user_data as *const TerminalLog) };
    let text = unsafe { std::ffi::CStr::from_ptr(message) }.to_string_lossy().to_string();
    log.notices.lock().unwrap().push(text);
}

extern "C" fn term_ended(user_data: *mut c_void, kind: u32, value: i32) {
    let log = unsafe { &*(user_data as *const TerminalLog) };
    log.ended.lock().unwrap().push((kind, value));
}

fn terminal_callbacks() -> RustDeskTerminalCallbacksV1 {
    RustDeskTerminalCallbacksV1 {
        struct_size: std::mem::size_of::<RustDeskTerminalCallbacksV1>() as u32,
        reserved: 0,
        on_output: Some(term_output),
        on_notice: Some(term_notice),
        on_ended: Some(term_ended),
    }
}

#[test]
fn a_terminal_opens_through_the_c_surface_delivers_output_and_closes_by_handle() {
    use crate::protocol::message_proto::{
        Message, Message_oneof_union, TerminalData, TerminalOpened, TerminalResponse, TerminalResponse_oneof_union,
    };
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    // The library's own consumer (what a process that never called install_consumer has).
    install_consumer(ChannelPurposeKind::Terminal, Some(crate::channel::terminal::terminal_consumer));
    let (world, relay) = spawn_world(|mut io, seen, identity| {
        io.key_exchange(PEER_ID, &identity).expect("key exchange");
        io.send(&hash_message("s", "c"));
        let login = io.recv_login();
        io.send(&login_ok_message("Linux", "1.5.1", true));
        // Open request, then the shell and a first line of output.
        let open = loop {
            let message = io.recv().expect("open");
            if let Some(Message_oneof_union::terminal_action(_)) = message.union {
                break message;
            }
        };
        let mut opened = TerminalOpened::new();
        opened.set_success(true);
        let mut response = TerminalResponse::new();
        response.union = Some(TerminalResponse_oneof_union::opened(opened));
        let mut message = Message::new();
        message.union = Some(Message_oneof_union::terminal_response(response));
        io.send(&message);
        let mut data = TerminalData::new();
        data.set_data(b"prompt$ ".to_vec());
        let mut response = TerminalResponse::new();
        response.union = Some(TerminalResponse_oneof_union::data(data));
        let mut message = Message::new();
        message.union = Some(Message_oneof_union::terminal_response(response));
        io.send(&message);
        io.assert_client_closes(Duration::from_secs(5));
        (seen, login, open)
    });
    let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "ffi-pass");
    let mut config = strings.config(810_050, RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY, world.hbbs.address.port(), 0);
    config.relay_fallback_port = world.relay_address.port() as i32;
    let first_use = pin(RUSTDESK_CHANNEL_PIN_FIRST_USE, [0; 32]);
    let log = CallbackLog::default();
    let terminal_log = TerminalLog::default();
    let terminal_cbs = terminal_callbacks();
    let mut handle = 0u64;
    let mut buf = [1u8; 512];
    let code = rustdesk_terminal_open_v1(
        &config,
        30,
        100,
        std::ptr::null(),
        &first_use,
        // One user_data serves both callback structs, so a caller that wants only terminal events passes no
        // progress callbacks (here the progress callbacks would read it as a different type).
        std::ptr::null(),
        &terminal_cbs,
        &terminal_log as *const TerminalLog as *mut c_void,
        &mut handle,
        buf.as_mut_ptr() as *mut c_char,
        buf.len(),
    );
    let _ = &log;
    assert_eq!(code, 0, "{}", err_text(&buf));
    assert!(handle != 0);
    let deadline = Instant::now() + Duration::from_secs(5);
    while terminal_log.output.lock().unwrap().is_empty() && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(20));
    }
    assert_eq!(terminal_log.output.lock().unwrap().as_slice(), b"prompt$ ");
    assert_eq!(rustdesk_terminal_send_v1(handle, b"ls".as_ptr(), 2), 0);
    assert_eq!(rustdesk_terminal_resize_v1(handle, 40, 120), 0);
    // A handle of another purpose is not accepted and a null buffer with a length is refused.
    assert!(rustdesk_terminal_send_v1(handle, std::ptr::null(), 3) < 0);
    assert_eq!(rustdesk_port_forward_close_v1(handle), ChannelErrorCode::InvalidArgument.value());
    assert_eq!(rustdesk_terminal_close_v1(handle), 0);
    assert_eq!(terminal_log.ended.lock().unwrap().as_slice(), &[(RUSTDESK_TERMINAL_ENDED_CLOSED, 0)]);
    assert!(rustdesk_terminal_send_v1(handle, b"x".as_ptr(), 1) < 0, "the handle is gone");
    let (seen, login, open) = relay.join().unwrap();
    assert_eq!(seen.conn_type, ConnType::TERMINAL);
    assert!(login.has_terminal() && !login.has_option());
    let _ = open;
    assert_eq!(
        crate::channel::registry::ChannelRegistry::global().peer_count(&format!("id:{PEER_ID}")),
        0,
        "the place was given back"
    );
}

#[test]
fn the_terminal_callbacks_struct_is_checked_and_a_terminal_without_a_sink_is_refused_before_any_network() {
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::Terminal, Some(crate::channel::terminal::terminal_consumer));
    let watched = WatchedListener::start();
    let strings = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new(public_key_base64(&new_signing_key())).unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new(PEER_ID).unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let config = strings.config(810_051, RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY, watched.address.port(), 0);
    let first_use = pin(RUSTDESK_CHANNEL_PIN_FIRST_USE, [0; 32]);
    let mut buf = [0u8; 256];
    let mut handle = 0u64;
    let bad_size = RustDeskTerminalCallbacksV1 { struct_size: 8, ..terminal_callbacks() };
    let no_output = RustDeskTerminalCallbacksV1 { on_output: None, ..terminal_callbacks() };
    let no_ended = RustDeskTerminalCallbacksV1 { on_ended: None, ..terminal_callbacks() };
    let reserved = RustDeskTerminalCallbacksV1 { reserved: 1, ..terminal_callbacks() };
    for (case, cbs) in [("size", Some(&bad_size)), ("no output", Some(&no_output)), ("no ended", Some(&no_ended)), ("reserved", Some(&reserved)), ("missing", None)] {
        let code = rustdesk_terminal_open_v1(
            &config,
            24,
            80,
            std::ptr::null(),
            &first_use,
            std::ptr::null(),
            cbs.map_or(std::ptr::null(), |c| c as *const _),
            std::ptr::null_mut(),
            &mut handle,
            buf.as_mut_ptr() as *mut c_char,
            buf.len(),
        );
        assert_eq!(code, ChannelErrorCode::InvalidArgument.value(), "{case}");
    }
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0, "none of these reached the network");
}

#[test]
fn the_real_terminal_loop_is_never_reached_by_a_route_that_cannot_prove_the_device() {
    // N-1, plan 4.7 / RN02 / RN03: through the C surface, with the library's own terminal consumer installed,
    // every route that cannot be verified is refused, and the device sees no Hash reply, no LoginRequest and no
    // OpenTerminal. (The three gates themselves are tested in channel_tests; this pins that the terminal path
    // cannot be entered around them.)
    let _scope = FfiScope::new();
    rustdesk_channel_set_offered(0b11);
    install_consumer(ChannelPurposeKind::Terminal, Some(crate::channel::terminal::terminal_consumer));
    let terminal_log = TerminalLog::default();
    let terminal_cbs = terminal_callbacks();
    let first_use = pin(RUSTDESK_CHANNEL_PIN_FIRST_USE, [0; 32]);
    let mut buf = [0u8; 512];
    let mut call = |config: &RustDeskChannelConfigV1, pin: &RustDeskPeerPinV1, buf: &mut [u8]| -> i32 {
        let mut handle = 0u64;
        let code = rustdesk_terminal_open_v1(
            config,
            24,
            80,
            std::ptr::null(),
            pin,
            std::ptr::null(),
            &terminal_cbs,
            &terminal_log as *const TerminalLog as *mut c_void,
            &mut handle,
            buf.as_mut_ptr() as *mut c_char,
            buf.len(),
        );
        assert_eq!(handle, 0, "no handle for a refused terminal");
        code
    };

    // 1. A direct address: no connection at all.
    let watched = WatchedListener::start();
    let direct = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new("").unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new("").unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let config = direct.config(810_060, RUSTDESK_CHANNEL_ROUTE_DIRECT, watched.address.port(), RUSTDESK_CHANNEL_FLAG_ALLOW_UNVERIFIED_LOGIN);
    assert_eq!(call(&config, &first_use, &mut buf), ChannelErrorCode::RequiresVerifiedChannel.value(), "direct");
    assert!(err_text(&buf).contains("detail=direct"));
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0, "direct: no connection");

    // 2. A shared access key (-k): refused before the network.
    let shared = Strings {
        host: CString::new("127.0.0.1").unwrap(),
        key: CString::new("shared-secret").unwrap(),
        token: CString::new("").unwrap(),
        relay: CString::new("").unwrap(),
        peer: CString::new(PEER_ID).unwrap(),
        password: CString::new("pw").unwrap(),
    };
    let config = shared.config(
        810_061,
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY,
        watched.address.port(),
        RUSTDESK_CHANNEL_FLAG_SHARED_ACCESS_KEY,
    );
    assert_eq!(call(&config, &first_use, &mut buf), ChannelErrorCode::RequiresVerifiedChannel.value(), "shared key");
    assert!(err_text(&buf).contains("detail=shared_access_key"));
    thread::sleep(Duration::from_millis(100));
    assert_eq!(watched.connections(), 0, "shared key: no connection");

    // 3. The ID server returns an empty signed_pk: the device is never contacted.
    let relay_watch = WatchedListener::start();
    let relay_text = relay_watch.address.to_string();
    let hbbs = FakeHbbs::start(move |_| HbbsAnswer::Relay {
        relay_server: relay_text.clone(),
        uuid: "unsigned-ticket".to_string(),
        signed_pk: Vec::new(),
    });
    let server_key = new_signing_key();
    let strings = Strings::relay_route(&hbbs, &public_key_base64(&server_key), "pw");
    let mut config = strings.config(810_062, RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY, hbbs.address.port(), 0);
    config.relay_fallback_port = relay_watch.address.port() as i32;
    assert_eq!(call(&config, &first_use, &mut buf), ChannelErrorCode::RequiresVerifiedChannel.value(), "unsigned");
    assert!(err_text(&buf).contains("detail=unsigned"));
    thread::sleep(Duration::from_millis(100));
    assert_eq!(relay_watch.connections(), 0, "unsigned: the relay was never contacted");

    // 4. A recorded identity that differs, and 5. a record that could not be read: after key exchange,
    //    the client closes before the controlled side starts login with its Hash.
    for (case, id, pin_state, expected) in [
        ("identity changed", 810_063u64, pin(RUSTDESK_CHANNEL_PIN_EXPECTED, [7; 32]), ChannelErrorCode::PeerIdentityChanged),
        ("pin unavailable", 810_064, pin(RUSTDESK_CHANNEL_PIN_UNAVAILABLE, [0; 32]), ChannelErrorCode::PeerPinUnavailable),
    ] {
        let (world, relay) = spawn_world(|mut io, _seen, identity| {
            io.key_exchange(PEER_ID, &identity).unwrap();
            io.assert_client_closes_without_sending(Duration::from_secs(3));
        });
        let strings = Strings::relay_route(&world.hbbs, &public_key_base64(&world.server_key), "pw");
        let mut config = strings.config(id, RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY, world.hbbs.address.port(), 0);
        config.relay_fallback_port = world.relay_address.port() as i32;
        assert_eq!(call(&config, &pin_state, &mut buf), expected.value(), "{case}");
        relay.join().unwrap();
    }
    assert!(terminal_log.output.lock().unwrap().is_empty() && terminal_log.ended.lock().unwrap().is_empty());
}

#[test]
fn secrets_are_read_straight_into_a_secret_and_bad_input_is_refused() {
    // T5: device password, TOTP, relay key, token and OS password never pass through an ordinary String of ours.
    use crate::channel::auth::Secret;
    let empty: Secret = read_secret(std::ptr::null(), "x").expect("null is the empty secret");
    assert!(empty.is_empty());
    let good = CString::new("pässword-1").unwrap();
    let secret = read_secret(good.as_ptr(), "x").expect("utf-8 text");
    assert_eq!(secret.as_str(), "pässword-1");
    // Not UTF-8: refused, and nothing is returned to leak.
    let bad = [0xffu8, 0xfe, 0x00];
    assert!(read_secret(bad.as_ptr() as *const c_char, "x").is_err());
    // Longer than a field may be.
    let long = CString::new(vec![b'a'; 1024 * 1024]).unwrap();
    assert!(read_secret(long.as_ptr(), "x").is_err());
    // The debug form never shows the value.
    assert!(!format!("{secret:?}").contains("pässword"));
}

#[test]
fn the_submit_entry_reads_the_answer_as_a_secret_and_still_refuses_a_stale_question() {
    // No open question for this id: false, whatever the value is (including a value that is not UTF-8).
    let value = CString::new("123456").unwrap();
    assert!(!rustdesk_channel_submit_auth_v1(999_001, 1, 2, value.as_ptr()));
    let bad = [0xffu8, 0x00];
    assert!(!rustdesk_channel_submit_auth_v1(999_001, 1, 2, bad.as_ptr() as *const c_char));
}
