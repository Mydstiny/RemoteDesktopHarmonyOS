// channel/error.rs — stable error codes of the shared connection layer.
//
// Every failure of `channel::establish` and of the channel FFI carries one of
// these codes. The integer values and the snake_case names are a contract with
// the native layer and the app (ArkTS classifies on the name); append only,
// never renumber. The detail text is bounded, single-line and never contains a
// password, a token, a fingerprint, an address or a peer id: a refusal text
// the controlled device itself sent is the only free text, and it is cut down
// to printable characters first.

use std::fmt;
use std::io;

#[repr(i32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChannelErrorCode {
    InvalidArgument = -1,
    /// This build does not offer the channel layer (release gate), or the
    /// purpose has no consumer yet.
    Unavailable = -2,
    NotImplemented = -3,
    TooManyConnections = -4,
    DuplicateConnection = -5,
    Cancelled = -6,
    Timeout = -7,
    /// Rendezvous, relay or the TCP connect to the peer failed.
    RouteFailed = -8,
    /// The key exchange could not be completed (transport level).
    PeerChannelFailed = -9,
    /// The peer's signed identity did not verify (bad signature, wrong id,
    /// wrong key length).
    PeerVerificationFailed = -10,
    /// The purpose needs an encrypted channel whose peer identity was
    /// verified, and this connection cannot offer one.
    RequiresVerifiedChannel = -11,
    /// The verified peer identity differs from the recorded one.
    PeerIdentityChanged = -12,
    /// The recorded identity could not be read; never treated as first use.
    PeerPinUnavailable = -13,
    /// The step needs the user (password, 2FA, approval) and the caller did
    /// not allow interaction.
    NeedsInteraction = -14,
    /// The channel is not encrypted and the caller has not acknowledged that.
    PlainNotAcknowledged = -15,
    AuthFailed = -16,
    /// The user did not answer in time, or the attempt budget is spent.
    AuthExpired = -17,
    LoginRefused = -18,
    NoPermissionTunnel = -19,
    NoPermissionTerminal = -20,
    TargetUnreachable = -21,
    ConnectionNotAllowed = -22,
    LoginLocked = -23,
    OsLoginRequired = -24,
    OsLoginRejected = -25,
    ProtocolError = -26,
    PeerClosed = -27,
    /// The route ended on a transport the channel layer does not carry (KCP).
    UnsupportedTransport = -28,
    Internal = -29,
    /// hbbs does not know the device (ID unknown or offline).
    PeerUnavailable = -30,
    /// The device logged the terminal in but does not offer a terminal (`features.terminal` false: a phone, an old
    /// version).
    TerminalUnsupported = -31,
    /// `TerminalOpened.success` was false, or the device answered the open with a `TerminalError`.
    TerminalOpenFailed = -32,
    /// A block of shell output could not be accepted: corrupt or oversized compressed data, an oversized block.
    TerminalDataInvalid = -33,
    /// More input is waiting than the terminal queue holds.
    TerminalInputOverflow = -34,
}

impl ChannelErrorCode {
    pub fn value(self) -> i32 {
        self as i32
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::InvalidArgument => "invalid_argument",
            Self::Unavailable => "channel_unavailable",
            Self::NotImplemented => "channel_not_implemented",
            Self::TooManyConnections => "too_many_connections",
            Self::DuplicateConnection => "duplicate_connection",
            Self::Cancelled => "cancelled",
            Self::Timeout => "timeout",
            Self::RouteFailed => "route_failed",
            Self::PeerChannelFailed => "peer_channel_failed",
            Self::PeerVerificationFailed => "peer_verification_failed",
            Self::RequiresVerifiedChannel => "requires_verified_channel",
            Self::PeerIdentityChanged => "peer_identity_changed",
            Self::PeerPinUnavailable => "peer_pin_unavailable",
            Self::NeedsInteraction => "needs_interaction",
            Self::PlainNotAcknowledged => "plain_not_acknowledged",
            Self::AuthFailed => "auth_failed",
            Self::AuthExpired => "auth_expired",
            Self::LoginRefused => "login_refused",
            Self::NoPermissionTunnel => "no_permission_tunnel",
            Self::NoPermissionTerminal => "no_permission_terminal",
            Self::TargetUnreachable => "target_unreachable",
            Self::ConnectionNotAllowed => "connection_not_allowed",
            Self::LoginLocked => "login_locked",
            Self::OsLoginRequired => "os_login_required",
            Self::OsLoginRejected => "os_login_rejected",
            Self::ProtocolError => "protocol_error",
            Self::PeerClosed => "peer_closed",
            Self::UnsupportedTransport => "unsupported_transport",
            Self::Internal => "internal",
            Self::PeerUnavailable => "peer_unavailable",
            Self::TerminalUnsupported => "terminal_unsupported",
            Self::TerminalOpenFailed => "terminal_open_failed",
            Self::TerminalDataInvalid => "terminal_data_invalid",
            Self::TerminalInputOverflow => "terminal_input_overflow",
        }
    }

    fn io_kind(self) -> io::ErrorKind {
        match self {
            Self::Cancelled => io::ErrorKind::Interrupted,
            Self::Timeout | Self::AuthExpired => io::ErrorKind::TimedOut,
            Self::InvalidArgument => io::ErrorKind::InvalidInput,
            Self::Unavailable | Self::NotImplemented | Self::UnsupportedTransport => {
                io::ErrorKind::Unsupported
            }
            Self::PeerClosed => io::ErrorKind::UnexpectedEof,
            Self::ProtocolError | Self::PeerVerificationFailed | Self::TerminalDataInvalid => {
                io::ErrorKind::InvalidData
            }
            Self::RouteFailed | Self::PeerChannelFailed => io::ErrorKind::ConnectionRefused,
            _ => io::ErrorKind::PermissionDenied,
        }
    }
}

/// Why a purpose that needs a verified channel was refused.
pub mod gate_reason {
    pub const DIRECT: &str = "direct";
    pub const SHARED_ACCESS_KEY: &str = "shared_access_key";
    pub const UNSIGNED: &str = "unsigned";
    pub const PLAIN: &str = "plain";
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChannelError {
    pub code: ChannelErrorCode,
    /// Bounded single-line text; see the module comment for what it may hold.
    pub detail: String,
    /// Seconds the peer asked us to wait before another login attempt.
    pub retry_after_seconds: u32,
}

impl ChannelError {
    pub fn new(code: ChannelErrorCode) -> Self {
        Self { code, detail: String::new(), retry_after_seconds: 0 }
    }

    pub fn with_detail(code: ChannelErrorCode, detail: impl AsRef<str>) -> Self {
        Self { code, detail: sanitize_text(detail.as_ref(), 120), retry_after_seconds: 0 }
    }

    /// Embed in an `io::Error` so it can travel through the connector, whose
    /// signatures are `io::Result`.
    pub fn into_io(self) -> io::Error {
        io::Error::new(self.code.io_kind(), self)
    }

    /// Recover the error carried by an `io::Error`, or classify a plain I/O
    /// failure. `fallback` names what the failing stage means when the I/O
    /// error says nothing more specific than "the socket failed".
    pub fn from_io(error: &io::Error, fallback: ChannelErrorCode) -> Self {
        if let Some(inner) = channel_error_of(error) {
            return inner.clone();
        }
        let code = match error.kind() {
            io::ErrorKind::Interrupted => ChannelErrorCode::Cancelled,
            io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock => ChannelErrorCode::Timeout,
            io::ErrorKind::UnexpectedEof
            | io::ErrorKind::ConnectionReset
            | io::ErrorKind::ConnectionAborted
            | io::ErrorKind::BrokenPipe
            | io::ErrorKind::NotConnected
                if fallback == ChannelErrorCode::ProtocolError
                    || fallback == ChannelErrorCode::PeerClosed =>
            {
                ChannelErrorCode::PeerClosed
            }
            io::ErrorKind::InvalidData if fallback == ChannelErrorCode::PeerChannelFailed => {
                ChannelErrorCode::PeerChannelFailed
            }
            io::ErrorKind::InvalidInput => ChannelErrorCode::InvalidArgument,
            _ => fallback,
        };
        Self::new(code)
    }
}

impl fmt::Display for ChannelError {
    /// The code name only: the text travels inside `io::Error`, whose
    /// `Display` ends up in logs.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "channel:{}", self.code.name())
    }
}

impl std::error::Error for ChannelError {}

/// The `ChannelError` inside an `io::Error`, if it came from this layer.
pub fn channel_error_of(error: &io::Error) -> Option<&ChannelError> {
    error.get_ref().and_then(|inner| inner.downcast_ref::<ChannelError>())
}

/// Printable, single-line, bounded text. Peer-supplied strings go through this
/// before they reach an error, a log line or the caller's buffer.
pub fn sanitize_text(text: &str, max_chars: usize) -> String {
    let cleaned: String = text
        .chars()
        .map(|c| if c.is_control() || c == '|' { ' ' } else { c })
        .collect();
    cleaned.trim().chars().take(max_chars).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codes_are_unique_negative_and_named() {
        let all = [
            ChannelErrorCode::InvalidArgument, ChannelErrorCode::Unavailable,
            ChannelErrorCode::NotImplemented, ChannelErrorCode::TooManyConnections,
            ChannelErrorCode::DuplicateConnection, ChannelErrorCode::Cancelled,
            ChannelErrorCode::Timeout, ChannelErrorCode::RouteFailed,
            ChannelErrorCode::PeerChannelFailed, ChannelErrorCode::PeerVerificationFailed,
            ChannelErrorCode::RequiresVerifiedChannel, ChannelErrorCode::PeerIdentityChanged,
            ChannelErrorCode::PeerPinUnavailable, ChannelErrorCode::NeedsInteraction,
            ChannelErrorCode::PlainNotAcknowledged, ChannelErrorCode::AuthFailed,
            ChannelErrorCode::AuthExpired, ChannelErrorCode::LoginRefused,
            ChannelErrorCode::NoPermissionTunnel, ChannelErrorCode::NoPermissionTerminal,
            ChannelErrorCode::TargetUnreachable, ChannelErrorCode::ConnectionNotAllowed,
            ChannelErrorCode::LoginLocked, ChannelErrorCode::OsLoginRequired,
            ChannelErrorCode::OsLoginRejected, ChannelErrorCode::ProtocolError,
            ChannelErrorCode::PeerClosed, ChannelErrorCode::UnsupportedTransport,
            ChannelErrorCode::Internal, ChannelErrorCode::PeerUnavailable,
            ChannelErrorCode::TerminalUnsupported, ChannelErrorCode::TerminalOpenFailed,
            ChannelErrorCode::TerminalDataInvalid, ChannelErrorCode::TerminalInputOverflow,
        ];
        let mut values = std::collections::HashSet::new();
        let mut names = std::collections::HashSet::new();
        for code in all {
            assert!(code.value() < 0);
            assert!(values.insert(code.value()), "duplicate value {}", code.value());
            assert!(names.insert(code.name()), "duplicate name {}", code.name());
            assert!(!code.name().contains(' ') && !code.name().contains('|'));
        }
        // The numbers are an ABI promise; spot-check the ends and the ones
        // the app reacts to individually.
        assert_eq!(ChannelErrorCode::InvalidArgument.value(), -1);
        assert_eq!(ChannelErrorCode::RequiresVerifiedChannel.value(), -11);
        assert_eq!(ChannelErrorCode::Internal.value(), -29);
        assert_eq!(ChannelErrorCode::PeerUnavailable.value(), -30);
        assert_eq!(ChannelErrorCode::TerminalUnsupported.value(), -31);
        assert_eq!(ChannelErrorCode::TerminalInputOverflow.value(), -34);
        assert_eq!(all.len(), 34);
    }

    #[test]
    fn an_embedded_error_survives_the_io_round_trip_and_display_hides_the_detail() {
        let error = ChannelError::with_detail(ChannelErrorCode::LoginRefused, "secret-looking\ntext | x");
        let io_error = error.clone().into_io();
        assert_eq!(channel_error_of(&io_error), Some(&error));
        assert_eq!(io_error.to_string(), "channel:login_refused");
        assert!(!error.detail.contains('\n') && !error.detail.contains('|'));
        assert_eq!(
            ChannelError::from_io(&io_error, ChannelErrorCode::RouteFailed).code,
            ChannelErrorCode::LoginRefused
        );
    }

    #[test]
    fn plain_io_errors_are_classified_by_kind_and_stage() {
        let eof = io::Error::new(io::ErrorKind::UnexpectedEof, "x");
        assert_eq!(
            ChannelError::from_io(&eof, ChannelErrorCode::PeerClosed).code,
            ChannelErrorCode::PeerClosed
        );
        let timed_out = io::Error::new(io::ErrorKind::TimedOut, "x");
        assert_eq!(
            ChannelError::from_io(&timed_out, ChannelErrorCode::RouteFailed).code,
            ChannelErrorCode::Timeout
        );
        let cancelled = io::Error::new(io::ErrorKind::Interrupted, "x");
        assert_eq!(
            ChannelError::from_io(&cancelled, ChannelErrorCode::RouteFailed).code,
            ChannelErrorCode::Cancelled
        );
        let refused = io::Error::new(io::ErrorKind::ConnectionRefused, "x");
        assert_eq!(
            ChannelError::from_io(&refused, ChannelErrorCode::RouteFailed).code,
            ChannelErrorCode::RouteFailed
        );
    }

    #[test]
    fn sanitized_text_is_bounded_single_line_and_pipe_free() {
        let long = "a".repeat(500);
        assert_eq!(sanitize_text(&long, 120).chars().count(), 120);
        assert_eq!(sanitize_text("a\u{0}b\nc|d", 20), "a b c d");
    }
}
