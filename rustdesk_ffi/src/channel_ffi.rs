// channel_ffi.rs — the C surface of the shared connection layer.
//
// Nothing here is reachable in a release build: the library keeps the channel
// layer OFF until the native layer opts in with `rustdesk_channel_set_offered`,
// and the native layer opts in only for builds that offer it (Debug, or the
// explicit REMOTEDESK_RUSTDESK_CHANNEL_RELEASE switch, default OFF; see
// entry/src/main/cpp/rustdesk/rustdesk_channel_policy.h). The check is the
// first thing every open does, before any pointer is read beyond the struct
// size and before any network work, so a release build answers
// `channel_unavailable` whatever else is wrong with the request.
//
// Contract (plan section 4.2 and D11/D12):
//   * new symbols only; `rustdesk_connect_v6/v7/v8` and the transport
//     capabilities struct are untouched;
//   * every struct starts with `struct_size`; unknown trailing/reserved fields
//     must be zero;
//   * a failure is reported per call: the return value is a negative
//     `ChannelErrorCode`, and `err_buf` receives a single `RDERR|stage=channel|
//     code=<name>|attempt=<connection id>|detail=<text>` line. `LAST_ERROR` is
//     never written or read;
//   * answers to the callbacks' questions go to `rustdesk_channel_submit_auth_v1`
//     with the challenge id the callback delivered; cancellation is
//     `rustdesk_channel_cancel_v1(connection_id)`;
//   * the connection id must be unique among all native RustDesk sessions: it
//     is the key of the session-level connect cancellation shared with the
//     desktop path.
//
// The port-forward pump and the terminal loop are separate work packages (T,
// N). They plug in by installing a consumer (`install_*_consumer`); until one
// is installed the purpose reports `channel_not_implemented` without touching
// the network.

#![allow(dead_code)]

use crate::channel::auth::Secret;
use crate::channel::error::{sanitize_text, ChannelError, ChannelErrorCode};
use crate::channel::registry::{ChannelRegistry, MAX_CHANNELS_PER_PEER, MAX_CHANNELS_TOTAL};
use crate::channel::{
    establish, ChannelCredentials, ChannelEvents, ChannelOptions, ChannelPurpose,
    ChannelPurposeKind, ChannelRequest, ChannelRoute, ChannelSecurity, ChannelSecurityOutcome,
    ChannelStage, EstablishedChannel, OsLogin, PeerPin, RendezvousRoute,
};
use crate::channel::auth::AuthChallenge;
use crate::channel::terminal::{TerminalEnd, TerminalOutput, TerminalSink};
use std::sync::Arc;
use crate::connector::RustDeskConnectionStrategy;
use std::collections::HashMap;
use std::ffi::{c_char, c_void, CStr};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};

pub const RUSTDESK_CHANNEL_ABI_V1: u32 = 1;
pub const RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD: u32 = 1 << 0;
pub const RUSTDESK_CHANNEL_PURPOSE_TERMINAL: u32 = 1 << 1;
const KNOWN_PURPOSES: u32 = RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD | RUSTDESK_CHANNEL_PURPOSE_TERMINAL;

pub const RUSTDESK_CHANNEL_FLAG_REQUEST_APPROVAL: u32 = 1 << 0;
pub const RUSTDESK_CHANNEL_FLAG_ALLOW_INTERACTIVE_AUTH: u32 = 1 << 1;
pub const RUSTDESK_CHANNEL_FLAG_ALLOW_UNVERIFIED_LOGIN: u32 = 1 << 2;
pub const RUSTDESK_CHANNEL_FLAG_SHARED_ACCESS_KEY: u32 = 1 << 3;
const KNOWN_FLAGS: u32 = 0b1111;

pub const RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY: u32 = 0;
pub const RUSTDESK_CHANNEL_ROUTE_DIRECT: u32 = 1;
pub const RUSTDESK_CHANNEL_ROUTE_AUTO: u32 = 2;

pub const RUSTDESK_CHANNEL_PIN_FIRST_USE: u32 = 0;
pub const RUSTDESK_CHANNEL_PIN_EXPECTED: u32 = 1;
pub const RUSTDESK_CHANNEL_PIN_UNAVAILABLE: u32 = 2;

/// Bounds of the C strings the layer accepts; longer input is invalid, not
/// truncated.
const MAX_FIELD_BYTES: usize = 4096;
const MAX_TERMINAL_DIMENSION: u32 = u16::MAX as u32;

// ---------------------------------------------------------------------------
// ABI structs
// ---------------------------------------------------------------------------

#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct RustDeskChannelCapabilitiesV1 {
    pub abi_version: u32,
    pub struct_size: u32,
    /// Purposes the native layer allowed in this build (0 in release).
    pub offered_mask: u32,
    /// Purposes this library can actually serve (a consumer is installed).
    pub implemented_mask: u32,
    pub max_per_peer: u32,
    pub max_total: u32,
    pub reserved: [u32; 2],
}

#[repr(C)]
pub struct RustDeskChannelConfigV1 {
    pub struct_size: u32,
    /// `RUSTDESK_CHANNEL_FLAG_*`; unknown bits are rejected.
    pub flags: u32,
    /// Unique among all native RustDesk sessions; non-zero.
    pub connection_id: u64,
    /// `RUSTDESK_CHANNEL_ROUTE_*`.
    pub route_kind: u32,
    /// Rendezvous server port, or the direct listener's port.
    pub port: i32,
    pub relay_fallback_port: i32,
    pub reserved0: u32,
    /// Rendezvous server host, or the direct listener's host.
    pub host: *const c_char,
    /// hbbs/hbbr `-k` text (public key, or a shared access key with the flag).
    pub key: *const c_char,
    /// Server Pro session token. Transient.
    pub token: *const c_char,
    pub relay_override_host: *const c_char,
    pub peer_id: *const c_char,
    pub password: *const c_char,
    /// Must be zero.
    pub reserved: [u64; 4],
}

#[repr(C)]
pub struct RustDeskChannelCallbacksV1 {
    pub struct_size: u32,
    pub reserved: u32,
    /// `ChannelStage` value.
    pub on_progress: Option<extern "C" fn(user_data: *mut c_void, connection_id: u64, stage: u32)>,
    /// A question for the user. Answer with `rustdesk_channel_submit_auth_v1`.
    pub on_auth_challenge: Option<
        extern "C" fn(
            user_data: *mut c_void,
            connection_id: u64,
            challenge_id: u64,
            kind: u32,
            attempts_remaining: u32,
            expires_in_ms: u32,
        ),
    >,
    /// The key exchange result, before any credential is sent. `flags`: bit0
    /// encrypted, bit1 identity verified. `identity_pk` points at `len` bytes
    /// (32, or null/0 when not verified) valid only during the call.
    pub on_channel_security: Option<
        extern "C" fn(
            user_data: *mut c_void,
            connection_id: u64,
            flags: u32,
            identity_pk: *const u8,
            len: u32,
        ),
    >,
}

#[repr(C)]
pub struct RustDeskOsLoginV1 {
    pub struct_size: u32,
    pub reserved: u32,
    pub username: *const c_char,
    pub password: *const c_char,
}

/// What a native terminal delivers after `rustdesk_terminal_open_v1` returned success (and, for output, possibly
/// just before it returns: the shell is already running). All three are called on the terminal's own thread, one at a
/// time, and never after `rustdesk_terminal_close_v1` returned. They must not call back into this library.
#[repr(C)]
pub struct RustDeskTerminalCallbacksV1 {
    pub struct_size: u32,
    pub reserved: u32,
    /// Shell output bytes (valid only during the call). UTF-8 can span two calls.
    pub on_output: Option<extern "C" fn(user_data: *mut c_void, bytes: *const u8, len: u32)>,
    /// A `TerminalError` text from the device while the shell runs: NUL-terminated, bounded, printable.
    pub on_notice: Option<extern "C" fn(user_data: *mut c_void, message: *const c_char)>,
    /// Exactly once, last. `kind`: 1 the shell exited (`value` is its exit code), 2 closed by the caller,
    /// 3 the connection failed (`value` is a negative `ChannelErrorCode`).
    pub on_ended: Option<extern "C" fn(user_data: *mut c_void, kind: u32, value: i32)>,
}

/// Same callback lifetime as V1. Output returns its accepted prefix, 0 when full, or a negative value on close.
/// Callbacks may signal teardown using the non-joining channel cancel and terminal request-stop functions.
#[repr(C)]
pub struct RustDeskTerminalCallbacksV2 {
    pub struct_size: u32,
    pub reserved: u32,
    pub on_output: Option<extern "C" fn(user_data: *mut c_void, bytes: *const u8, len: u32) -> i32>,
    pub on_notice: Option<extern "C" fn(user_data: *mut c_void, message: *const c_char)>,
    pub on_ended: Option<extern "C" fn(user_data: *mut c_void, kind: u32, value: i32)>,
}

pub const RUSTDESK_TERMINAL_ENDED_SHELL_EXITED: u32 = 1;
pub const RUSTDESK_TERMINAL_ENDED_CLOSED: u32 = 2;
pub const RUSTDESK_TERMINAL_ENDED_FAILED: u32 = 3;

#[repr(C)]
pub struct RustDeskPeerPinV1 {
    pub struct_size: u32,
    /// `RUSTDESK_CHANNEL_PIN_*`.
    pub state: u32,
    /// The recorded Ed25519 identity key; read only for `EXPECTED`.
    pub identity_pk: [u8; 32],
}

// ---------------------------------------------------------------------------
// Switches and consumers
// ---------------------------------------------------------------------------

/// Which purposes the native layer allows. Zero until the native layer opts in;
/// a release build never does.
pub(crate) const DEFAULT_OFFERED_MASK: u32 = 0;
static OFFERED_MASK: AtomicU32 = AtomicU32::new(DEFAULT_OFFERED_MASK);

#[no_mangle]
pub extern "C" fn rustdesk_channel_set_offered(purpose_mask: u32) {
    crate::ffi_guard::guard_isolated((), || {
        OFFERED_MASK.store(purpose_mask & KNOWN_PURPOSES, Ordering::SeqCst);
    })
}

fn offered_mask() -> u32 {
    OFFERED_MASK.load(Ordering::SeqCst)
}

/// What a connected channel offers its owner after the open returned. The
/// consumer that produced it (the tunnel pump, the terminal loop) implements
/// the purpose-specific calls.
pub(crate) trait ChannelHandle: Send {
    fn purpose_kind(&self) -> ChannelPurposeKind;
    fn close(&mut self);
    fn terminal_request_stop(&mut self) -> Result<(), ChannelError> {
        Err(ChannelError::new(ChannelErrorCode::NotImplemented))
    }
    fn terminal_send(&mut self, _bytes: &[u8]) -> Result<(), ChannelError> {
        Err(ChannelError::new(ChannelErrorCode::NotImplemented))
    }
    fn terminal_resize(&mut self, _rows: u32, _cols: u32) -> Result<(), ChannelError> {
        Err(ChannelError::new(ChannelErrorCode::NotImplemented))
    }
}

pub(crate) struct ConsumerOutput {
    pub handle: Box<dyn ChannelHandle>,
    /// The local end of the tunnel for a port forward; -1 for a terminal.
    pub fd: i32,
}

/// Parameters the open passes on to a consumer besides the channel itself.
pub(crate) struct OpenContext {
    pub rows: u32,
    pub cols: u32,
    /// Where a terminal delivers (the terminal purpose only).
    pub terminal_sink: Option<Arc<dyn TerminalSink>>,
}

pub(crate) type Consumer =
    fn(EstablishedChannel, &OpenContext) -> Result<ConsumerOutput, ChannelError>;

struct Consumers {
    port_forward: Option<Consumer>,
    terminal: Option<Consumer>,
}

impl Default for Consumers {
    fn default() -> Self {
        Self {
            // T-1: the byte pump. Without a purpose in the offered mask (a
            // release build) it is still unreachable; `implementedMask` only
            // says this library can serve the purpose.
            port_forward: Some(crate::channel::tunnel::port_forward_consumer),
            // N-1: the terminal loop. Unreachable in a release build for the same reason as the pump.
            terminal: Some(crate::channel::terminal::terminal_consumer),
        }
    }
}

static CONSUMERS: LazyLock<Mutex<Consumers>> = LazyLock::new(|| Mutex::new(Consumers::default()));

pub(crate) fn install_consumer(kind: ChannelPurposeKind, consumer: Option<Consumer>) {
    if let Ok(mut consumers) = CONSUMERS.lock() {
        match kind {
            ChannelPurposeKind::PortForward => consumers.port_forward = consumer,
            ChannelPurposeKind::Terminal => consumers.terminal = consumer,
        }
    }
}

fn consumer_for(kind: ChannelPurposeKind) -> Option<Consumer> {
    let consumers = CONSUMERS.lock().ok()?;
    match kind {
        ChannelPurposeKind::PortForward => consumers.port_forward,
        ChannelPurposeKind::Terminal => consumers.terminal,
    }
}

fn implemented_mask() -> u32 {
    let mut mask = 0;
    if consumer_for(ChannelPurposeKind::PortForward).is_some() {
        mask |= RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD;
    }
    if consumer_for(ChannelPurposeKind::Terminal).is_some() {
        mask |= RUSTDESK_CHANNEL_PURPOSE_TERMINAL;
    }
    mask
}

fn purpose_bit(kind: ChannelPurposeKind) -> u32 {
    match kind {
        ChannelPurposeKind::PortForward => RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD,
        ChannelPurposeKind::Terminal => RUSTDESK_CHANNEL_PURPOSE_TERMINAL,
    }
}

static HANDLES: LazyLock<Mutex<HashMap<u64, Box<dyn ChannelHandle>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1 << 32);

// ---------------------------------------------------------------------------
// Capabilities, auth, cancel
// ---------------------------------------------------------------------------

#[no_mangle]
pub extern "C" fn rustdesk_channel_capabilities_v1(out: *mut RustDeskChannelCapabilitiesV1) -> bool {
    crate::ffi_guard::guard_isolated_with(|| {
        unsafe {
            crate::ffi_guard::clear(out);
        }
        false
    }, || {
        if out.is_null() {
            return false;
        }
        // SAFETY: non-null, caller-owned, written once.
        unsafe {
            *out = RustDeskChannelCapabilitiesV1 {
                abi_version: RUSTDESK_CHANNEL_ABI_V1,
                struct_size: std::mem::size_of::<RustDeskChannelCapabilitiesV1>() as u32,
                offered_mask: offered_mask(),
                implemented_mask: implemented_mask(),
                max_per_peer: MAX_CHANNELS_PER_PEER as u32,
                max_total: MAX_CHANNELS_TOTAL as u32,
                reserved: [0; 2],
            };
        }
        true
    })
}

/// Answer the question `challenge_id` of connection `connection_id`. `value`
/// is the password / code, or null/empty for an acknowledgement. `false` when
/// it matches no open question (stale id, wrong connection, malformed value).
#[no_mangle]
pub extern "C" fn rustdesk_channel_submit_auth_v1(
    connection_id: u64,
    challenge_id: u64,
    kind: u32,
    value: *const c_char,
) -> bool {
    crate::ffi_guard::guard_isolated(false, || {
        // The answer can be a password or a TOTP: it is read into a Secret, not a String.
        let Ok(value) = read_secret(value, "answer") else {
            return false;
        };
        ChannelRegistry::global().submit_auth(connection_id, challenge_id, kind, value.as_str())
    })
}

#[no_mangle]
pub extern "C" fn rustdesk_channel_cancel_v1(connection_id: u64) -> bool {
    crate::ffi_guard::guard_isolated(false, || {
        ChannelRegistry::global().cancel(connection_id)
    })
}

// ---------------------------------------------------------------------------
// Argument reading
// ---------------------------------------------------------------------------

fn invalid(detail: &str) -> ChannelError {
    ChannelError::with_detail(ChannelErrorCode::InvalidArgument, detail)
}

/// A NUL-terminated string, bounded. `None` for over-long or non-UTF-8 input.
/// A null pointer reads as the empty string.
fn read_optional_string(ptr: *const c_char, max_bytes: usize) -> Option<String> {
    if ptr.is_null() {
        return Some(String::new());
    }
    // SAFETY: the caller promises a NUL-terminated string.
    let bytes = unsafe { CStr::from_ptr(ptr) }.to_bytes();
    if bytes.len() > max_bytes {
        return None;
    }
    String::from_utf8(bytes.to_vec()).ok()
}

fn read_string(ptr: *const c_char, what: &str) -> Result<String, ChannelError> {
    read_optional_string(ptr, MAX_FIELD_BYTES).ok_or_else(|| invalid(what))
}

/// A NUL-terminated secret (device password, TOTP, relay key, token, OS password) straight into a `Secret`. The bytes
/// are validated in place and copied once, into the buffer that is overwritten on drop; no ordinary `String` ever
/// holds them. A null pointer is the empty secret.
pub(crate) fn read_secret(ptr: *const c_char, what: &str) -> Result<Secret, ChannelError> {
    if ptr.is_null() {
        return Ok(Secret::new(""));
    }
    // SAFETY: the caller promises a NUL-terminated string.
    let bytes = unsafe { CStr::from_ptr(ptr) }.to_bytes();
    if bytes.len() > MAX_FIELD_BYTES {
        return Err(invalid(what));
    }
    let text = std::str::from_utf8(bytes).map_err(|_| invalid(what))?;
    Ok(Secret::new(text))
}

/// Whether an optional, secret-bearing field is absent or empty and well-formed, without copying it anywhere.
fn secret_field_is_blank(ptr: *const c_char) -> bool {
    if ptr.is_null() {
        return true;
    }
    // SAFETY: the caller promises a NUL-terminated string.
    let bytes = unsafe { CStr::from_ptr(ptr) }.to_bytes();
    bytes.is_empty()
}

fn route_strategy(kind: u32) -> Option<RustDeskConnectionStrategy> {
    match kind {
        RUSTDESK_CHANNEL_ROUTE_FORCE_RELAY => Some(RustDeskConnectionStrategy::ForceRelay),
        RUSTDESK_CHANNEL_ROUTE_AUTO => Some(RustDeskConnectionStrategy::Auto),
        _ => None,
    }
}

/// Every channel input struct starts with its readable u32 ABI size.
unsafe fn read_v1<'a, T>(ptr: *const T, field: &str) -> Result<&'a T, ChannelError> {
    if ptr.is_null() || !ptr.is_aligned()
        || ptr.cast::<u32>().read() as usize != std::mem::size_of::<T>()
    {
        return Err(invalid(field));
    }
    Ok(&*ptr)
}

/// Turn the C config into a request for `purpose`. Everything is checked
/// before any network work; the strategy is additionally subject to the same
/// release capability list as the desktop path.
unsafe fn build_request(
    config: *const RustDeskChannelConfigV1,
    purpose: ChannelPurpose,
    security: ChannelSecurity,
    pin: PeerPin,
) -> Result<ChannelRequest, ChannelError> {
    let config = read_v1(config, "config size")?;
    if config.flags & !KNOWN_FLAGS != 0
        || config.reserved0 != 0
        || config.reserved.iter().any(|value| *value != 0)
    {
        return Err(invalid("config reserved fields"));
    }
    let port = u16::try_from(config.port).map_err(|_| invalid("port"))?;
    let host = read_string(config.host, "host")?;
    let route = match config.route_kind {
        RUSTDESK_CHANNEL_ROUTE_DIRECT => {
            // A direct listener has no rendezvous parameters.
            // A relay key or token passed here is refused without being copied into a String.
            let stray = [config.key, config.token, config.relay_override_host, config.peer_id]
                .iter()
                .any(|ptr| !secret_field_is_blank(*ptr));
            if stray
                || config.flags & RUSTDESK_CHANNEL_FLAG_SHARED_ACCESS_KEY != 0
                || config.relay_fallback_port != 0
            {
                return Err(invalid("direct route with rendezvous fields"));
            }
            ChannelRoute::Direct { host, port }
        }
        other => {
            let strategy = route_strategy(other).ok_or_else(|| invalid("route kind"))?;
            // The same release list the desktop strategies go through.
            crate::validate_release_connection_strategy(strategy)
                .map_err(|_| ChannelError::new(ChannelErrorCode::Unavailable))?;
            let relay_fallback_port =
                u16::try_from(config.relay_fallback_port).map_err(|_| invalid("relay port"))?;
            let relay_override = read_string(config.relay_override_host, "relay override")?;
            ChannelRoute::Rendezvous(RendezvousRoute {
                host,
                port,
                relay_fallback_port,
                relay_override_host: if relay_override.trim().is_empty() {
                    None
                } else {
                    Some(relay_override)
                },
                server_key: read_secret(config.key, "key")?,
                api_token: read_secret(config.token, "token")?,
                peer_id: read_string(config.peer_id, "peer id")?,
                shared_access_key: config.flags & RUSTDESK_CHANNEL_FLAG_SHARED_ACCESS_KEY != 0,
                strategy,
            })
        }
    };
    let password = read_secret(config.password, "password")?;
    Ok(ChannelRequest {
        connection_id: config.connection_id,
        purpose,
        security,
        route,
        credentials: ChannelCredentials {
            password,
            request_approval: config.flags & RUSTDESK_CHANNEL_FLAG_REQUEST_APPROVAL != 0,
        },
        options: ChannelOptions {
            allow_interactive_auth: config.flags & RUSTDESK_CHANNEL_FLAG_ALLOW_INTERACTIVE_AUTH != 0,
            allow_unverified_login: config.flags & RUSTDESK_CHANNEL_FLAG_ALLOW_UNVERIFIED_LOGIN != 0,
        },
        pin,
        timeouts: crate::channel::login::LoginTimeouts::default(),
    })
}

unsafe fn read_callbacks(
    callbacks: *const RustDeskChannelCallbacksV1,
) -> Result<Option<&'static RustDeskChannelCallbacksV1>, ChannelError> {
    if callbacks.is_null() {
        return Ok(None);
    }
    let callbacks = read_v1(callbacks, "callbacks size")?;
    if callbacks.reserved != 0 {
        return Err(invalid("callbacks"));
    }
    Ok(Some(callbacks))
}

/// The terminal's sink. A terminal without somewhere to deliver is refused here, before any network work.
unsafe fn read_terminal_callbacks(
    callbacks: *const RustDeskTerminalCallbacksV1,
    user_data: usize,
) -> Result<Option<Arc<dyn TerminalSink>>, ChannelError> {
    if callbacks.is_null() {
        return Err(invalid("terminal callbacks"));
    }
    let callbacks = read_v1(callbacks, "terminal callbacks size")?;
    if callbacks.reserved != 0
        || callbacks.on_output.is_none()
        || callbacks.on_ended.is_none()
    {
        return Err(invalid("terminal callbacks"));
    }
    Ok(Some(Arc::new(FfiTerminalSink {
        output_callback: FfiTerminalOutput::V1(callbacks.on_output.expect("checked")),
        on_notice: callbacks.on_notice,
        on_ended: callbacks.on_ended,
        user_data,
    })))
}

unsafe fn read_terminal_callbacks_v2(
    callbacks: *const RustDeskTerminalCallbacksV2,
    user_data: usize,
) -> Result<Option<Arc<dyn TerminalSink>>, ChannelError> {
    let callbacks = read_v1(callbacks, "terminal callbacks size")?;
    if callbacks.reserved != 0 || callbacks.on_ended.is_none() {
        return Err(invalid("terminal callbacks"));
    }
    let output = callbacks.on_output.ok_or_else(|| invalid("terminal callbacks"))?;
    Ok(Some(Arc::new(FfiTerminalSink {
        output_callback: FfiTerminalOutput::V2(output),
        on_notice: callbacks.on_notice,
        on_ended: callbacks.on_ended,
        user_data,
    })))
}

enum FfiTerminalOutput {
    V1(extern "C" fn(*mut c_void, *const u8, u32)),
    V2(extern "C" fn(*mut c_void, *const u8, u32) -> i32),
}

/// The C callbacks behind the terminal loop. The callbacks are plain function pointers copied out of the caller's
/// struct, so nothing here borrows the caller's memory after the open call.
struct FfiTerminalSink {
    output_callback: FfiTerminalOutput,
    on_notice: Option<extern "C" fn(*mut c_void, *const c_char)>,
    on_ended: Option<extern "C" fn(*mut c_void, u32, i32)>,
    user_data: usize,
}

impl TerminalSink for FfiTerminalSink {
    fn output(&self, bytes: &[u8]) -> TerminalOutput {
        let user_data = self.user_data as *mut c_void;
        // A block is at most 4 MiB, far below u32::MAX.
        let len = bytes.len() as u32;
        match self.output_callback {
            FfiTerminalOutput::V1(callback) => {
                callback(user_data, bytes.as_ptr(), len);
                TerminalOutput::Accepted(bytes.len())
            }
            FfiTerminalOutput::V2(callback) => {
                let accepted = callback(user_data, bytes.as_ptr(), len);
                if accepted < 0 {
                    TerminalOutput::Closed
                } else {
                    TerminalOutput::Accepted(accepted as usize)
                }
            }
        }
    }

    fn notice(&self, message: &str) {
        if let Some(callback) = self.on_notice {
            if let Ok(text) = std::ffi::CString::new(message.replace('\0', " ")) {
                callback(self.user_data as *mut c_void, text.as_ptr());
            }
        }
    }

    fn ended(&self, end: &TerminalEnd) {
        if let Some(callback) = self.on_ended {
            let (kind, value) = match end {
                TerminalEnd::ShellExited { exit_code } => (RUSTDESK_TERMINAL_ENDED_SHELL_EXITED, *exit_code),
                TerminalEnd::Closed => (RUSTDESK_TERMINAL_ENDED_CLOSED, 0),
                TerminalEnd::Failed(error) => (RUSTDESK_TERMINAL_ENDED_FAILED, error.code.value()),
            };
            callback(self.user_data as *mut c_void, kind, value);
        }
    }
}

// ---------------------------------------------------------------------------
// Events to C
// ---------------------------------------------------------------------------

struct FfiEvents<'a> {
    callbacks: Option<&'a RustDeskChannelCallbacksV1>,
    user_data: usize,
    connection_id: u64,
}

impl ChannelEvents for FfiEvents<'_> {
    fn progress(&self, stage: ChannelStage) {
        if let Some(callback) = self.callbacks.and_then(|c| c.on_progress) {
            callback(self.user_data as *mut c_void, self.connection_id, stage as u32);
        }
    }

    fn auth_challenge(&self, challenge: &AuthChallenge) {
        if let Some(callback) = self.callbacks.and_then(|c| c.on_auth_challenge) {
            callback(
                self.user_data as *mut c_void,
                self.connection_id,
                challenge.challenge_id,
                challenge.kind,
                challenge.attempts_remaining,
                challenge.expires_in_ms,
            );
        }
    }

    fn channel_security(&self, outcome: &ChannelSecurityOutcome) {
        if let Some(callback) = self.callbacks.and_then(|c| c.on_channel_security) {
            let flags = (outcome.encrypted as u32) | ((outcome.verified as u32) << 1);
            match outcome.identity_pk.as_ref() {
                Some(pk) => callback(
                    self.user_data as *mut c_void,
                    self.connection_id,
                    flags,
                    pk.as_ptr(),
                    pk.len() as u32,
                ),
                None => callback(
                    self.user_data as *mut c_void,
                    self.connection_id,
                    flags,
                    std::ptr::null(),
                    0,
                ),
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Error reporting
// ---------------------------------------------------------------------------

fn write_error(err_buf: *mut c_char, err_len: usize, connection_id: u64, error: &ChannelError) {
    if err_buf.is_null() || err_len == 0 {
        return;
    }
    let detail = if error.retry_after_seconds > 0 {
        format!("{} retry_after={}", error.detail, error.retry_after_seconds)
    } else {
        error.detail.clone()
    };
    let text = crate::structured_error(
        "channel",
        error.code.name(),
        sanitize_text(&detail, 160),
        connection_id,
    );
    let bytes = text.as_bytes();
    let count = bytes.len().min(err_len - 1);
    // SAFETY: the caller owns `err_len` writable bytes at `err_buf`.
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), err_buf as *mut u8, count);
        *err_buf.add(count) = 0;
    }
}

fn finish(
    result: Result<(u64, i32), ChannelError>,
    connection_id: u64,
    out_handle: *mut u64,
    out_fd: *mut i32,
    err_buf: *mut c_char,
    err_len: usize,
) -> i32 {
    match result {
        Ok((handle, fd)) => {
            // SAFETY: checked non-null by the caller before the open began.
            unsafe {
                *out_handle = handle;
                if !out_fd.is_null() {
                    *out_fd = fd;
                }
            }
            if !err_buf.is_null() && err_len > 0 {
                // SAFETY: as above.
                unsafe { *err_buf = 0 };
            }
            0
        }
        Err(error) => {
            write_error(err_buf, err_len, connection_id, &error);
            error.code.value()
        }
    }
}

// ---------------------------------------------------------------------------
// Open
// ---------------------------------------------------------------------------

/// The part both opens share, after the arguments were read.
fn open_channel(
    request: ChannelRequest,
    callbacks: Option<&RustDeskChannelCallbacksV1>,
    user_data: usize,
    context: OpenContext,
) -> Result<(u64, i32), ChannelError> {
    let kind = request.purpose.kind();
    let connection_id = request.connection_id;
    // The release gate was applied by the entry point before any argument was
    // trusted. Here: nothing to serve the purpose yet means still no network.
    let Some(consumer) = consumer_for(kind) else {
        return Err(ChannelError::new(ChannelErrorCode::NotImplemented));
    };
    let events = FfiEvents { callbacks, user_data, connection_id };
    let established = establish(&ChannelRegistry::global(), request, &events)?;
    let output = consumer(established, &context)?;
    let handle_id = NEXT_HANDLE.fetch_add(1, Ordering::SeqCst);
    HANDLES
        .lock()
        .map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?
        .insert(handle_id, output.handle);
    Ok((handle_id, output.fd))
}

/// Open an SSH-over-RustDesk tunnel to `target_host:target_port` on the
/// device. On success `out_handle` is the tunnel handle and `out_fd` the local
/// end of the byte pipe.
#[no_mangle]
pub extern "C" fn rustdesk_port_forward_open_v1(
    config: *const RustDeskChannelConfigV1,
    target_host: *const c_char,
    target_port: u32,
    callbacks: *const RustDeskChannelCallbacksV1,
    user_data: *mut c_void,
    out_handle: *mut u64,
    out_fd: *mut i32,
    err_buf: *mut c_char,
    err_len: usize,
) -> i32 {
    crate::ffi_guard::guard_isolated_with(|| {
        unsafe {
            crate::ffi_guard::clear(out_handle);
            if !out_fd.is_null() { out_fd.write(-1); }
        }
        let error = ChannelError::new(ChannelErrorCode::Internal);
        write_error(err_buf, err_len, 0, &error);
        error.code.value()
    }, || {
        unsafe {
            crate::ffi_guard::clear(out_handle);
            if !out_fd.is_null() { out_fd.write(-1); }
            crate::ffi_guard::clear_buffer(err_buf, err_len);
        }
        let connection_id = if offered_mask() & RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD == 0 { 0 } else {
            unsafe { read_v1(config, "config size") }.map_or(0, |config| config.connection_id)
        };
        if out_handle.is_null() {
            return ChannelErrorCode::InvalidArgument.value();
        }
        let user_data = user_data as usize;
        let outcome = catch_unwind(AssertUnwindSafe(|| -> Result<(u64, i32), ChannelError> {
            // Offered check before any argument is trusted further.
            if offered_mask() & RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD == 0 {
                return Err(ChannelError::new(ChannelErrorCode::Unavailable));
            }
            if out_fd.is_null() {
                return Err(invalid("output file descriptor"));
            }
            let host = read_string(target_host, "target host")?;
            let port = u16::try_from(target_port).map_err(|_| invalid("target port"))?;
            // SAFETY: pointers are validated inside; the structs are borrowed for
            // this call only.
            let (request, callbacks) = unsafe {
                (
                    build_request(
                        config,
                        ChannelPurpose::PortForward { host, port },
                        ChannelSecurity::AllowUnverified,
                        PeerPin::NotApplicable,
                    )?,
                    read_callbacks(callbacks)?,
                )
            };
            open_channel(request, callbacks, user_data, OpenContext { rows: 0, cols: 0, terminal_sink: None })
        }))
        .unwrap_or_else(|_| Err(ChannelError::new(ChannelErrorCode::Internal)));
        finish(outcome, connection_id, out_handle, out_fd, err_buf, err_len)
    })
}

#[no_mangle]
pub extern "C" fn rustdesk_port_forward_close_v1(handle: u64) -> i32 {
    crate::ffi_guard::guard_isolated(ChannelErrorCode::Internal.value(), || {
        close_handle(handle, ChannelPurposeKind::PortForward)
    })
}

/// Open a native terminal. The channel must be encrypted with a verified peer
/// identity; `pin` states what the app has recorded for that identity (required).
#[no_mangle]
pub extern "C" fn rustdesk_terminal_open_v1(
    config: *const RustDeskChannelConfigV1,
    rows: u32,
    cols: u32,
    os_login: *const RustDeskOsLoginV1,
    pin: *const RustDeskPeerPinV1,
    callbacks: *const RustDeskChannelCallbacksV1,
    terminal_callbacks: *const RustDeskTerminalCallbacksV1,
    user_data: *mut c_void,
    out_handle: *mut u64,
    err_buf: *mut c_char,
    err_len: usize,
) -> i32 {
    terminal_open(
        config, rows, cols, os_login, pin, callbacks, user_data,
        out_handle, err_buf, err_len,
        |user_data| unsafe { read_terminal_callbacks(terminal_callbacks, user_data) },
    )
}

/// Open a native terminal whose consumer can return output credits.
#[no_mangle]
pub extern "C" fn rustdesk_terminal_open_v2(
    config: *const RustDeskChannelConfigV1,
    rows: u32,
    cols: u32,
    os_login: *const RustDeskOsLoginV1,
    pin: *const RustDeskPeerPinV1,
    callbacks: *const RustDeskChannelCallbacksV1,
    terminal_callbacks: *const RustDeskTerminalCallbacksV2,
    user_data: *mut c_void,
    out_handle: *mut u64,
    err_buf: *mut c_char,
    err_len: usize,
) -> i32 {
    terminal_open(
        config, rows, cols, os_login, pin, callbacks, user_data,
        out_handle, err_buf, err_len,
        |user_data| unsafe { read_terminal_callbacks_v2(terminal_callbacks, user_data) },
    )
}

fn terminal_open(
    config: *const RustDeskChannelConfigV1,
    rows: u32,
    cols: u32,
    os_login: *const RustDeskOsLoginV1,
    pin: *const RustDeskPeerPinV1,
    callbacks: *const RustDeskChannelCallbacksV1,
    user_data: *mut c_void,
    out_handle: *mut u64,
    err_buf: *mut c_char,
    err_len: usize,
    read_sink: impl FnOnce(usize) -> Result<Option<Arc<dyn TerminalSink>>, ChannelError>,
) -> i32 {
    crate::ffi_guard::guard_isolated_with(|| {
        unsafe {
            crate::ffi_guard::clear(out_handle);
        }
        let error = ChannelError::new(ChannelErrorCode::Internal);
        write_error(err_buf, err_len, 0, &error);
        error.code.value()
    }, || {
        unsafe {
            crate::ffi_guard::clear(out_handle);
            crate::ffi_guard::clear_buffer(err_buf, err_len);
        }
        let connection_id = if offered_mask() & RUSTDESK_CHANNEL_PURPOSE_TERMINAL == 0 { 0 } else {
            unsafe { read_v1(config, "config size") }.map_or(0, |config| config.connection_id)
        };
        if out_handle.is_null() {
            return ChannelErrorCode::InvalidArgument.value();
        }
        let user_data = user_data as usize;
        let outcome = catch_unwind(AssertUnwindSafe(|| -> Result<(u64, i32), ChannelError> {
            if offered_mask() & RUSTDESK_CHANNEL_PURPOSE_TERMINAL == 0 {
                return Err(ChannelError::new(ChannelErrorCode::Unavailable));
            }
            if rows == 0 || cols == 0 || rows > MAX_TERMINAL_DIMENSION || cols > MAX_TERMINAL_DIMENSION {
                return Err(invalid("terminal size"));
            }
            // SAFETY: pointers validated inside; borrowed for this call only.
            let (request, callbacks, terminal_sink) = unsafe {
                let terminal_sink = read_sink(user_data)?;
                let os = if os_login.is_null() {
                    None
                } else {
                    let os = read_v1(os_login, "OS login size")?;
                    if os.reserved != 0 {
                        return Err(invalid("os login"));
                    }
                    Some(OsLogin {
                        username: read_string(os.username, "os username")?,
                        password: read_secret(os.password, "os password")?,
                    })
                };
                let pin = read_v1(pin, "peer pin size")?;
                let pin = match pin.state {
                    RUSTDESK_CHANNEL_PIN_FIRST_USE => PeerPin::FirstUse,
                    RUSTDESK_CHANNEL_PIN_EXPECTED => PeerPin::Expected(pin.identity_pk),
                    RUSTDESK_CHANNEL_PIN_UNAVAILABLE => PeerPin::Unavailable,
                    _ => return Err(invalid("peer pin state")),
                };
                (
                    build_request(
                        config,
                        ChannelPurpose::Terminal { service_id: None, os_login: os },
                        ChannelSecurity::RequireVerified,
                        pin,
                    )?,
                    read_callbacks(callbacks)?,
                    terminal_sink,
                )
            };
            open_channel(request, callbacks, user_data, OpenContext { rows, cols, terminal_sink })
        }))
        .unwrap_or_else(|_| Err(ChannelError::new(ChannelErrorCode::Internal)));
        finish(outcome, connection_id, out_handle, std::ptr::null_mut(), err_buf, err_len)
    })
}

fn with_handle<R>(
    handle: u64,
    kind: ChannelPurposeKind,
    action: impl FnOnce(&mut dyn ChannelHandle) -> Result<R, ChannelError>,
) -> Result<R, ChannelError> {
    let mut handles = HANDLES
        .lock()
        .map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?;
    let entry = handles
        .get_mut(&handle)
        .ok_or_else(|| invalid("unknown handle"))?;
    if entry.purpose_kind() != kind {
        return Err(invalid("handle purpose"));
    }
    action(entry.as_mut())
}

#[no_mangle]
pub extern "C" fn rustdesk_terminal_send_v1(handle: u64, bytes: *const u8, len: u32) -> i32 {
    crate::ffi_guard::guard_isolated(ChannelErrorCode::Internal.value(), || {
        if bytes.is_null() && len != 0 {
            return ChannelErrorCode::InvalidArgument.value();
        }
        // SAFETY: `bytes` points at `len` readable bytes (checked non-null above).
        let data = if len == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(bytes, len as usize) } };
        let result = catch_unwind(AssertUnwindSafe(|| {
            with_handle(handle, ChannelPurposeKind::Terminal, |entry| entry.terminal_send(data))
        }))
        .unwrap_or_else(|_| Err(ChannelError::new(ChannelErrorCode::Internal)));
        match result {
            Ok(()) => 0,
            Err(error) => error.code.value(),
        }
    })
}

#[no_mangle]
pub extern "C" fn rustdesk_terminal_resize_v1(handle: u64, rows: u32, cols: u32) -> i32 {
    crate::ffi_guard::guard_isolated(ChannelErrorCode::Internal.value(), || {
        if rows == 0 || cols == 0 || rows > MAX_TERMINAL_DIMENSION || cols > MAX_TERMINAL_DIMENSION {
            return ChannelErrorCode::InvalidArgument.value();
        }
        let result = catch_unwind(AssertUnwindSafe(|| {
            with_handle(handle, ChannelPurposeKind::Terminal, |entry| entry.terminal_resize(rows, cols))
        }))
        .unwrap_or_else(|_| Err(ChannelError::new(ChannelErrorCode::Internal)));
        match result {
            Ok(()) => 0,
            Err(error) => error.code.value(),
        }
    })
}

/// Signal the terminal reader without removing its handle or joining the worker.
#[no_mangle]
pub extern "C" fn rustdesk_terminal_request_stop_v2(handle: u64) -> i32 {
    crate::ffi_guard::guard_isolated(ChannelErrorCode::Internal.value(), || {
        with_handle(handle, ChannelPurposeKind::Terminal, |entry| entry.terminal_request_stop())
            .map_or_else(|error| error.code.value(), |()| 0)
    })
}

#[no_mangle]
pub extern "C" fn rustdesk_terminal_close_v1(handle: u64) -> i32 {
    crate::ffi_guard::guard_isolated(ChannelErrorCode::Internal.value(), || {
        close_handle(handle, ChannelPurposeKind::Terminal)
    })
}

fn close_handle(handle: u64, kind: ChannelPurposeKind) -> i32 {
    let removed = {
        let Ok(mut handles) = HANDLES.lock() else {
            return ChannelErrorCode::Internal.value();
        };
        match handles.get(&handle) {
            Some(entry) if entry.purpose_kind() == kind => handles.remove(&handle),
            Some(_) => return ChannelErrorCode::InvalidArgument.value(),
            None => return ChannelErrorCode::InvalidArgument.value(),
        }
    };
    if let Some(mut entry) = removed {
        // Outside the table lock: closing may block on the consumer's threads.
        let _ = catch_unwind(AssertUnwindSafe(|| entry.close()));
    }
    0
}

#[cfg(test)]
pub(crate) fn default_implemented_mask_for_test() -> u32 {
    let defaults = Consumers::default();
    let mut mask = 0;
    if defaults.port_forward.is_some() {
        mask |= RUSTDESK_CHANNEL_PURPOSE_PORT_FORWARD;
    }
    if defaults.terminal.is_some() {
        mask |= RUSTDESK_CHANNEL_PURPOSE_TERMINAL;
    }
    mask
}

#[cfg(test)]
pub(crate) fn live_handle_count_for_test() -> usize {
    HANDLES.lock().map(|handles| handles.len()).unwrap_or(0)
}
