// channel.rs — the shared connection layer for RustDesk port-forward tunnels
// (SSH over RustDesk) and native terminals.
//
// Both are "a second RustDesk connection to the same device": rendezvous or a
// direct listener, the key exchange, a login whose LoginRequest names the
// purpose, then a purpose-specific stream. This module owns everything up to
// and including the login:
//
//   ChannelRequest ──► static gate ──► registry slot ──► dial ──► outcome gate
//        (what)        (no network)     (≤4/device,     (rendezvous  (verified?
//                                        ≤8 total)       or direct)   pin ok?)
//        ──► CryptoChannel (strict for a terminal) ──► login ──► EstablishedChannel
//
// The desktop and file-transfer paths are not touched and do not call in here.
//
// Security requirements are decided here and nowhere downstream:
//   * `RequireVerified` (terminal): the channel must be encrypted with a key
//     exchange whose peer identity the ID server vouched for. A direct address,
//     a shared access key, an unsigned or badly signed route all fail, and they
//     fail before the Hash is answered, before any LoginRequest, and (for the
//     direct and shared-key cases) before any network I/O. There is no
//     "continue anyway".
//   * `AllowUnverified` (port forward): the inner SSH protects the data, so an
//     unencrypted channel is allowed, but no credential is sent over one until
//     the caller has acknowledged it (`allow_unverified_login`, or an
//     interactive acknowledgement).
//
// Consumers (the port-forward pump, the terminal loop) arrive with the T and N
// work packages; they take an `EstablishedChannel` and `into_*` it.

#![allow(dead_code)]

pub mod auth;
pub mod error;
pub mod login;
pub mod registry;
pub mod terminal;
pub mod tunnel;

use crate::connector::{ConnState, RustDeskConnectionStrategy, RustDeskConnector, VerifiedPeer};
use crate::crypto_channel::{CryptoChannel, RawChannelParts};
use crate::peer_stream::PeerStream;
use crate::protocol::rendezvous_proto::ConnType as RendezvousConnType;
use auth::{AuthChallenge, Secret};
use error::{channel_error_of, gate_reason, ChannelError, ChannelErrorCode};
use registry::{ChannelRegistry, ChannelSlot};
use std::ffi::{c_char, c_void};
use std::io;
use std::sync::Arc;

// ---------------------------------------------------------------------------
// Request
// ---------------------------------------------------------------------------

/// An OS account for the terminal (Windows only uses it). Kept in memory for
/// the one login, never logged, overwritten on drop.
pub struct OsLogin {
    pub username: String,
    pub password: Secret,
}

impl std::fmt::Debug for OsLogin {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("OsLogin(<redacted>)")
    }
}

#[derive(Debug)]
pub enum ChannelPurpose {
    PortForward { host: String, port: u16 },
    Terminal { service_id: Option<String>, os_login: Option<OsLogin> },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChannelPurposeKind {
    PortForward,
    Terminal,
}

impl ChannelPurpose {
    pub fn kind(&self) -> ChannelPurposeKind {
        match self {
            Self::PortForward { .. } => ChannelPurposeKind::PortForward,
            Self::Terminal { .. } => ChannelPurposeKind::Terminal,
        }
    }

    fn rendezvous_conn_type(&self) -> RendezvousConnType {
        match self {
            Self::PortForward { .. } => RendezvousConnType::PORT_FORWARD,
            Self::Terminal { .. } => RendezvousConnType::TERMINAL,
        }
    }

    fn validate(&self) -> Result<(), ChannelError> {
        let invalid = |detail: &str| ChannelError::with_detail(ChannelErrorCode::InvalidArgument, detail);
        match self {
            Self::PortForward { host, port } => {
                if host.is_empty()
                    || host.len() > 253
                    || host.chars().any(|c| c.is_control() || c.is_whitespace())
                {
                    return Err(invalid("tunnel target host"));
                }
                // "RDP" with port 0 is a special request on the controlled
                // side; the tunnel never asks for it.
                if *port == 0 || host == "RDP" {
                    return Err(invalid("tunnel target port"));
                }
            }
            Self::Terminal { service_id, os_login } => {
                if let Some(id) = service_id {
                    if id.is_empty() || id.len() > 64 || id.chars().any(|c| c.is_control()) {
                        return Err(invalid("terminal service id"));
                    }
                }
                if let Some(os) = os_login {
                    if os.username.is_empty()
                        || os.username.len() > 256
                        || os.username.chars().any(|c| c.is_control())
                        || os.password.as_str().len() > 1024
                    {
                        return Err(invalid("terminal os account"));
                    }
                }
            }
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChannelSecurity {
    /// The data is protected by something inside the channel (SSH).
    AllowUnverified,
    /// The channel must be encrypted and the peer identity vouched for.
    RequireVerified,
}

/// What the app knows about the peer's identity key (terminal pin).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PeerPin {
    /// Not used (port forward).
    NotApplicable,
    /// No record yet: accept and report the key so the caller can record it.
    FirstUse,
    /// A record exists; the key must equal it.
    Expected([u8; 32]),
    /// The record could not be read. Never treated as first use.
    Unavailable,
}

#[derive(Debug)]
pub struct RendezvousRoute {
    pub host: String,
    pub port: u16,
    pub relay_fallback_port: u16,
    pub relay_override_host: Option<String>,
    /// hbbs/hbbr `-k` text: a signing public key, or (with
    /// `shared_access_key`) an arbitrary shared credential.
    pub server_key: Secret,
    pub api_token: Secret,
    pub peer_id: String,
    pub shared_access_key: bool,
    /// `ForceRelay` or `Auto` (TCP only; UDP/KCP is never offered here).
    pub strategy: RustDeskConnectionStrategy,
}

#[derive(Debug)]
pub enum ChannelRoute {
    Rendezvous(RendezvousRoute),
    /// The peer's direct listener: plain, no identity verification possible.
    Direct { host: String, port: u16 },
}

#[derive(Debug)]
pub struct ChannelCredentials {
    pub password: Secret,
    /// Log in by asking the peer's user to accept, with no password.
    pub request_approval: bool,
}

#[derive(Debug, Clone, Copy, Default)]
pub struct ChannelOptions {
    /// The caller can show questions (password, 2FA, approval, plain notice).
    pub allow_interactive_auth: bool,
    /// The caller already accepted sending credentials over an unencrypted
    /// channel (D17 `plainack`).
    pub allow_unverified_login: bool,
}

#[derive(Debug)]
pub struct ChannelRequest {
    pub connection_id: u64,
    pub purpose: ChannelPurpose,
    pub security: ChannelSecurity,
    pub route: ChannelRoute,
    pub credentials: ChannelCredentials,
    pub options: ChannelOptions,
    pub pin: PeerPin,
    /// Waiting limits of the login. Production uses the defaults; tests
    /// shorten them.
    pub(crate) timeouts: login::LoginTimeouts,
}

impl ChannelRequest {
    pub fn validate(&self) -> Result<(), ChannelError> {
        let invalid = |detail: &str| ChannelError::with_detail(ChannelErrorCode::InvalidArgument, detail);
        if self.connection_id == 0 {
            return Err(invalid("connection id"));
        }
        self.purpose.validate()?;
        // A terminal is never allowed to run on an unverified channel: the
        // shell's input and the OS password would travel over it.
        if self.purpose.kind() == ChannelPurposeKind::Terminal
            && self.security != ChannelSecurity::RequireVerified
        {
            return Err(invalid("a terminal requires a verified channel"));
        }
        match &self.route {
            ChannelRoute::Rendezvous(route) => {
                if route.host.trim().is_empty()
                    || route.port == 0
                    || route.peer_id.is_empty()
                    || route.peer_id.len() > 64
                    || route.peer_id.chars().any(|c| c.is_control() || c.is_whitespace())
                    || route.server_key.as_str().len() > 4096
                    || route.api_token.as_str().len() > 4096
                {
                    return Err(invalid("rendezvous route"));
                }
                if !matches!(
                    route.strategy,
                    RustDeskConnectionStrategy::ForceRelay | RustDeskConnectionStrategy::Auto
                ) {
                    return Err(invalid("route strategy"));
                }
            }
            ChannelRoute::Direct { host, port } => {
                if host.trim().is_empty() || *port == 0 || host.chars().any(|c| c.is_control()) {
                    return Err(invalid("direct route"));
                }
            }
        }
        if self.credentials.password.as_str().len() > 4096 {
            return Err(invalid("password length"));
        }
        Ok(())
    }

    /// Groups connections to the same device for the per-device limit. Never
    /// logged or returned.
    fn peer_key(&self) -> String {
        match &self.route {
            ChannelRoute::Rendezvous(route) => format!("id:{}", route.peer_id),
            ChannelRoute::Direct { host, port } => {
                format!("direct:{}:{}", host.trim().to_ascii_lowercase(), port)
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Events and results
// ---------------------------------------------------------------------------

/// Progress of one connection. The numbers are part of the FFI contract.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum ChannelStage {
    Rendezvous = 1,
    RouteRequested = 2,
    PeerConnecting = 3,
    KeyExchange = 4,
    ChannelReady = 5,
    LoggingIn = 6,
    WaitingApproval = 7,
    LoggedIn = 8,
}

/// What the key exchange established.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChannelSecurityOutcome {
    pub encrypted: bool,
    /// The ID server vouched for the peer's identity key.
    pub verified: bool,
    /// The peer's Ed25519 identity key (what a pin records). `Some` iff
    /// `verified`.
    pub identity_pk: Option<[u8; 32]>,
}

/// Callbacks a connection attempt makes while it blocks. Called on the thread
/// that runs `establish`.
pub trait ChannelEvents {
    fn progress(&self, _stage: ChannelStage) {}
    /// A question for the user. Answer with `ChannelRegistry::submit_auth`.
    fn auth_challenge(&self, _challenge: &AuthChallenge) {}
    /// The security outcome, reported before any pin check so a caller that
    /// is about to be refused (`peer_identity_changed`) still learns the key
    /// it saw, and before any credential is sent.
    fn channel_security(&self, _outcome: &ChannelSecurityOutcome) {}
}

pub struct NoEvents;
impl ChannelEvents for NoEvents {}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ChannelPeerSummary {
    pub peer_info_present: bool,
    pub platform: String,
    pub version: String,
    /// `PeerInfo.features.terminal`. False for a peer that says nothing.
    pub terminal_supported: bool,
    pub privacy_mode_supported: bool,
}

pub struct EstablishedChannel {
    crypto: CryptoChannel,
    pub security: ChannelSecurityOutcome,
    pub peer: ChannelPeerSummary,
    pub purpose_kind: ChannelPurposeKind,
    slot: ChannelSlot,
}

impl EstablishedChannel {
    pub fn connection_id(&self) -> u64 {
        self.slot.connection_id()
    }

    /// Port forward: leave the framed protocol. The returned parts carry the
    /// transport and the bytes already read past the LoginResponse; the slot
    /// stays with the caller for as long as the tunnel lives.
    pub fn into_port_forward_raw(self) -> io::Result<(RawChannelParts, ChannelSlot)> {
        if self.purpose_kind != ChannelPurposeKind::PortForward {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "only a port-forward channel switches to raw mode",
            ));
        }
        let parts = self.crypto.into_raw_parts()?;
        Ok((parts, self.slot))
    }

    /// Terminal: the strict encrypted channel, ready for terminal messages.
    pub fn into_terminal(self) -> io::Result<(CryptoChannel, ChannelPeerSummary, ChannelSlot)> {
        if self.purpose_kind != ChannelPurposeKind::Terminal {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "only a terminal channel carries terminal messages",
            ));
        }
        Ok((self.crypto, self.peer, self.slot))
    }

    #[cfg(test)]
    pub(crate) fn crypto_for_test(&mut self) -> &mut CryptoChannel {
        &mut self.crypto
    }

    /// A terminal channel put together by hand, so the terminal loop's own refusals can be tested against
    /// constructions `establish` would never produce.
    #[cfg(test)]
    pub(crate) fn terminal_for_test(
        crypto: CryptoChannel,
        security: ChannelSecurityOutcome,
        peer: ChannelPeerSummary,
        slot: ChannelSlot,
    ) -> Self {
        Self { crypto, security, peer, purpose_kind: ChannelPurposeKind::Terminal, slot }
    }
}

// ---------------------------------------------------------------------------
// Gates
// ---------------------------------------------------------------------------

fn requires_verified_error(reason: &str) -> ChannelError {
    ChannelError::with_detail(ChannelErrorCode::RequiresVerifiedChannel, reason)
}

/// Gate 1, before any network I/O and before a place is taken: routes that
/// can never yield a verified channel are refused for a purpose that needs one.
pub(crate) fn static_gate(request: &ChannelRequest) -> Result<(), ChannelError> {
    if request.security != ChannelSecurity::RequireVerified {
        return Ok(());
    }
    match &request.route {
        ChannelRoute::Direct { .. } => Err(requires_verified_error(gate_reason::DIRECT)),
        ChannelRoute::Rendezvous(route) if route.shared_access_key => {
            Err(requires_verified_error(gate_reason::SHARED_ACCESS_KEY))
        }
        ChannelRoute::Rendezvous(_) => Ok(()),
    }
}

/// Gate 2, after the route answer and before the peer is contacted: the ID
/// server must have signed the peer's key.
pub(crate) fn route_gate(
    security: ChannelSecurity,
    server_key_available: bool,
    signed_pk: &[u8],
) -> Result<(), ChannelError> {
    if security == ChannelSecurity::RequireVerified && (!server_key_available || signed_pk.is_empty()) {
        return Err(requires_verified_error(gate_reason::UNSIGNED));
    }
    Ok(())
}

/// Gate 3, after the key exchange and before the Hash is answered: whatever
/// the earlier gates did, the outcome itself must satisfy the requirement, and
/// the peer identity must match the recorded one.
pub(crate) fn outcome_gate(
    security: ChannelSecurity,
    pin: &PeerPin,
    verified: Option<&VerifiedPeer>,
) -> Result<ChannelSecurityOutcome, ChannelError> {
    match (security, verified) {
        (ChannelSecurity::RequireVerified, None) => Err(requires_verified_error(gate_reason::PLAIN)),
        (ChannelSecurity::AllowUnverified, None) => Ok(ChannelSecurityOutcome {
            encrypted: false,
            verified: false,
            identity_pk: None,
        }),
        (security, Some(peer)) => {
            if security == ChannelSecurity::RequireVerified {
                match pin {
                    PeerPin::Unavailable => {
                        return Err(ChannelError::new(ChannelErrorCode::PeerPinUnavailable))
                    }
                    PeerPin::Expected(expected) if *expected != peer.identity_pk => {
                        return Err(ChannelError::new(ChannelErrorCode::PeerIdentityChanged))
                    }
                    PeerPin::Expected(_) | PeerPin::FirstUse | PeerPin::NotApplicable => {}
                }
            }
            Ok(ChannelSecurityOutcome {
                encrypted: true,
                verified: true,
                identity_pk: Some(peer.identity_pk),
            })
        }
    }
}

// ---------------------------------------------------------------------------
// Dial
// ---------------------------------------------------------------------------

/// The transport the dial produced, with the key exchange already done.
pub(crate) struct DialedPeer {
    pub stream: PeerStream,
    /// `Some` when the peer's signed identity was verified and a channel key
    /// agreed.
    pub verified: Option<VerifiedPeer>,
    /// `LoginRequest.username`.
    pub login_username: String,
}

pub(crate) type Dialer<'a> =
    &'a mut dyn FnMut(&mut RustDeskConnector, &ChannelRequest, RendezvousConnType) -> io::Result<DialedPeer>;

/// The production dialer: rendezvous/relay or a direct TCP connect.
pub(crate) fn real_dial(
    connector: &mut RustDeskConnector,
    request: &ChannelRequest,
    conn_type: RendezvousConnType,
) -> io::Result<DialedPeer> {
    match &request.route {
        ChannelRoute::Rendezvous(route) => {
            let (stream, verified) = connector.dial_channel_rendezvous(
                &crate::connector::ChannelRendezvousRoute {
                    host: &route.host,
                    port: route.port,
                    relay_fallback_port: route.relay_fallback_port,
                    relay_override_host: route.relay_override_host.as_deref(),
                    server_key: route.server_key.as_str(),
                    api_token: route.api_token.as_str(),
                    peer_id: &route.peer_id,
                    shared_access_key: route.shared_access_key,
                    strategy: route.strategy,
                },
                conn_type,
                request.security,
            )?;
            Ok(DialedPeer { stream, verified, login_username: route.peer_id.clone() })
        }
        ChannelRoute::Direct { host, port } => {
            let (stream, login_username) = connector.dial_channel_direct(host, *port)?;
            Ok(DialedPeer { stream, verified: None, login_username })
        }
    }
}

/// Map a dial failure to a code. `state` is where the connector stopped.
fn classify_dial_error(error: &io::Error, state: &ConnState) -> ChannelError {
    if let Some(inner) = channel_error_of(error) {
        return inner.clone();
    }
    match state {
        ConnState::KeyExchanging => {
            if error.kind() == io::ErrorKind::InvalidData {
                ChannelError::with_detail(ChannelErrorCode::PeerVerificationFailed, "peer identity")
            } else {
                let mut mapped = ChannelError::from_io(error, ChannelErrorCode::PeerChannelFailed);
                if mapped.detail.is_empty() {
                    mapped.detail = "key exchange".to_string();
                }
                mapped
            }
        }
        other => {
            let stage = match other {
                ConnState::RendezvousConnecting => "rendezvous",
                ConnState::RegisteringPeer | ConnState::RegisteringPk => "rendezvous",
                ConnState::RequestingRelay => "route request",
                ConnState::ConnectingToPeer => "peer connect",
                _ => "connect",
            };
            let mut mapped = ChannelError::from_io(error, ChannelErrorCode::RouteFailed);
            if mapped.code == ChannelErrorCode::RouteFailed {
                if error.kind() == io::ErrorKind::NotFound
                    && error.to_string().to_ascii_lowercase().contains("punch hole refused")
                {
                    mapped.code = ChannelErrorCode::PeerUnavailable;
                    mapped.detail = "peer unavailable".to_string();
                } else if let Some(reason) = crate::route_refusal_text(error) {
                    mapped.detail = error::sanitize_text(&format!("{stage}: server refused: {reason}"), 120);
                } else {
                    mapped.detail = format!("{stage}: {:?}", error.kind());
                }
            } else if mapped.detail.is_empty() {
                mapped.detail = stage.to_string();
            }
            mapped
        }
    }
}

/// A rendezvous that never answered the specific connection type may belong
/// to an older hbbs that only knows the default one. Retry once with it, for
/// route-level failures only (never for identity, authentication, permission
/// or cancellation): the LoginRequest still names the real purpose.
fn retry_with_default_conn_type(error: &ChannelError, state: &ConnState) -> bool {
    matches!(state, ConnState::RequestingRelay | ConnState::ConnectingToPeer)
        && matches!(
            error.code,
            ChannelErrorCode::RouteFailed | ChannelErrorCode::Timeout
        )
}

struct ProgressSink<'a> {
    events: &'a dyn ChannelEvents,
}

extern "C" fn progress_trampoline(stage: i32, _message: *const c_char, user_data: *mut c_void) {
    if user_data.is_null() {
        return;
    }
    // SAFETY: `user_data` is the address of a `ProgressSink` that outlives the
    // connector holding this callback (see `establish_with`).
    let sink = unsafe { &*(user_data as *const ProgressSink<'_>) };
    let mapped = match stage {
        0 => ChannelStage::Rendezvous,
        1 => ChannelStage::RouteRequested,
        2 => ChannelStage::PeerConnecting,
        3 => ChannelStage::KeyExchange,
        _ => return,
    };
    sink.events.progress(mapped);
}

// ---------------------------------------------------------------------------
// Establish
// ---------------------------------------------------------------------------

pub fn establish(
    registry: &Arc<ChannelRegistry>,
    request: ChannelRequest,
    events: &dyn ChannelEvents,
) -> Result<EstablishedChannel, ChannelError> {
    let mut dial = real_dial;
    establish_with(registry, request, events, &mut dial)
}

pub(crate) fn establish_with(
    registry: &Arc<ChannelRegistry>,
    request: ChannelRequest,
    events: &dyn ChannelEvents,
    dial: Dialer<'_>,
) -> Result<EstablishedChannel, ChannelError> {
    request.validate()?;
    static_gate(&request)?;
    let slot = registry.admit(request.connection_id, &request.peer_key())?;
    let reservation = crate::ConnectEpochReservation::new(request.connection_id);
    let epoch = reservation.epoch();
    if crate::connect_cancelled(epoch) {
        return Err(ChannelError::new(ChannelErrorCode::Cancelled));
    }

    // Dial. A rendezvous route tries its specific connection type first.
    let conn_types: Vec<RendezvousConnType> = match &request.route {
        ChannelRoute::Rendezvous(_) => {
            vec![request.purpose.rendezvous_conn_type(), RendezvousConnType::DEFAULT_CONN]
        }
        ChannelRoute::Direct { .. } => vec![RendezvousConnType::DEFAULT_CONN],
    };
    let sink = ProgressSink { events };
    let mut dialed: Option<DialedPeer> = None;
    let mut failure: Option<ChannelError> = None;
    for (index, conn_type) in conn_types.iter().enumerate() {
        let mut connector =
            RustDeskConnector::new_with_connection_id(request.connection_id, epoch);
        connector.set_progress_callback(
            Some(progress_trampoline),
            &sink as *const ProgressSink<'_> as *mut c_void,
        );
        let attempt = dial(&mut connector, &request, *conn_type);
        let state = connector.state().clone();
        drop(connector);
        match attempt {
            Ok(peer) => {
                dialed = Some(peer);
                failure = None;
                break;
            }
            Err(error) => {
                let mapped = classify_dial_error(&error, &state);
                let retry = index + 1 < conn_types.len()
                    && !crate::connect_cancelled(epoch)
                    && retry_with_default_conn_type(&mapped, &state);
                failure = Some(mapped);
                if !retry {
                    break;
                }
            }
        }
    }
    let Some(dialed) = dialed else {
        return Err(failure.unwrap_or_else(|| ChannelError::new(ChannelErrorCode::Internal)));
    };
    if crate::connect_cancelled(epoch) {
        return Err(ChannelError::new(ChannelErrorCode::Cancelled));
    }

    // Gate 3, then tell the caller what it is dealing with.
    let observed = dialed.verified.as_ref().map(|peer| ChannelSecurityOutcome {
        encrypted: true,
        verified: true,
        identity_pk: Some(peer.identity_pk),
    });
    if let Some(observed) = observed {
        events.channel_security(&observed);
    }
    let outcome = outcome_gate(request.security, &request.pin, dialed.verified.as_ref())?;
    if observed.is_none() {
        events.channel_security(&outcome);
    }
    events.progress(ChannelStage::ChannelReady);

    let DialedPeer { stream, verified, login_username } = dialed;
    let mut crypto = match (&verified, request.purpose.kind()) {
        (Some(peer), ChannelPurposeKind::Terminal) => {
            CryptoChannel::new_strict(stream, &peer.key, &peer.key)
        }
        (Some(peer), ChannelPurposeKind::PortForward) => CryptoChannel::new(stream, &peer.key, &peer.key),
        (None, _) => CryptoChannel::new_plain(stream),
    };
    drop(verified);

    let summary = login::run_login(
        &mut crypto,
        &login::LoginInput {
            purpose: &request.purpose,
            login_username: &login_username,
            password: &request.credentials.password,
            request_approval: request.credentials.request_approval,
            encrypted: outcome.encrypted,
            allow_interactive_auth: request.options.allow_interactive_auth,
            allow_unverified_login: request.options.allow_unverified_login,
            connect_epoch: epoch,
            timeouts: request.timeouts,
        },
        slot.auth(),
        events,
    )?;

    let purpose_kind = request.purpose.kind();
    drop(reservation);
    Ok(EstablishedChannel { crypto, security: outcome, peer: summary, purpose_kind, slot })
}
