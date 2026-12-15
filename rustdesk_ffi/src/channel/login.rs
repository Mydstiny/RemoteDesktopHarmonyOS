// channel/login.rs — the login of a port-forward or terminal connection.
//
// Differences from the desktop login (`Session::login_encrypted`) on purpose:
//   * the LoginRequest carries only what the purpose needs: no OptionMessage
//     (the peer records a violation for stream options on a tunnel), no
//     `video_ack_required`, no stream options afterwards (after a tunnel
//     login the stream switches to raw bytes, where a protobuf frame would be
//     written into the target's socket);
//   * every TestDelay the peer sends is answered, wherever it arrives: the
//     controlled side only switches a tunnel to raw once its keep-alive is
//     answered, and drops the connection after 30 seconds otherwise;
//   * nothing is sent until the Hash is in and, on an unencrypted channel,
//     until the caller has acknowledged that (plan D17): no hashed password,
//     no TOTP, no OS password crosses an unencrypted channel by surprise;
//   * the user is asked through this connection's own question box
//     (`ChannelAuthExchange`), never through the desktop's 2FA mailbox;
//   * errors are the closed `ChannelErrorCode` set, not free text.

use super::auth::{
    ChannelAuthExchange, Secret, KIND_APPROVAL, KIND_PASSWORD, KIND_SECURITY_NOTICE,
    KIND_TWO_FACTOR,
};
use super::error::{sanitize_text, ChannelError, ChannelErrorCode};
use super::{ChannelEvents, ChannelPeerSummary, ChannelPurpose, ChannelStage};
use crate::crypto_channel::CryptoChannel;
use crate::protocol::message_proto::{
    Auth2FA, Hash, LoginRequest, Message, Message_oneof_union, Misc_oneof_union, OSLogin,
    PeerInfo, PortForward, Terminal, LoginResponse_oneof_union,
};
use crate::protocol::session::Session;
use crate::protocol::wire;
use protobuf::Message as ProtoMessage;
use sha2::{Digest, Sha256};
use std::io;
use std::time::{Duration, Instant};

/// Frames before and during the login are far smaller than this; a larger one
/// is a protocol error, not a download.
pub const LOGIN_MAX_FRAME: usize = 1024 * 1024;
/// Poll slice: how often cancellation, the user's answer and the clock are
/// looked at while waiting for the peer.
const POLL_SLICE: Duration = Duration::from_millis(100);
/// Frames the login ignores (permission pushes, chat, ...) before it gives up.
const MAX_IGNORED_FRAMES: u32 = 256;

#[derive(Debug, Clone, Copy)]
pub struct LoginTimeouts {
    /// Hash after connect; peer's answer after each of our requests.
    pub peer_response: Duration,
    /// Waiting for the peer's user to click "accept".
    pub approval: Duration,
    /// Waiting for our caller to answer a question.
    pub user: Duration,
}

impl Default for LoginTimeouts {
    fn default() -> Self {
        Self {
            peer_response: Duration::from_secs(30),
            approval: Duration::from_secs(120),
            user: Duration::from_secs(120),
        }
    }
}

pub struct LoginInput<'a> {
    pub purpose: &'a ChannelPurpose,
    /// `LoginRequest.username`: the peer id, or the direct-listener address.
    pub login_username: &'a str,
    pub password: &'a Secret,
    pub request_approval: bool,
    /// False for a direct listener or an unsigned relay: no credential may
    /// cross it before `allow_unverified_login` or an acknowledgement.
    pub encrypted: bool,
    pub allow_interactive_auth: bool,
    pub allow_unverified_login: bool,
    pub connect_epoch: u64,
    pub timeouts: LoginTimeouts,
}

/// The double hash the controlled side expects:
/// `sha256(sha256(password + salt) + challenge)`.
pub fn hashed_password(password: &str, hash: &Hash) -> Vec<u8> {
    let mut hasher = Sha256::new();
    hasher.update(password.as_bytes());
    hasher.update(hash.get_salt().as_bytes());
    let first = hasher.finalize();
    let mut hasher = Sha256::new();
    hasher.update(&first[..]);
    hasher.update(hash.get_challenge().as_bytes());
    hasher.finalize()[..].to_vec()
}

/// The LoginRequest for a purpose. `password` is the already hashed value
/// (empty for an approval request).
pub fn build_login_request(
    purpose: &ChannelPurpose,
    login_username: &str,
    hashed_password: Vec<u8>,
) -> LoginRequest {
    let mut login = LoginRequest::new();
    login.set_username(login_username.to_string());
    login.set_password(hashed_password);
    login.set_my_id(Session::local_client_id(login_username));
    login.set_my_name("HarmonyOS-RemoteDesktop".to_string());
    login.set_session_id(0);
    login.set_version("2.0.0".to_string());
    login.set_my_platform("OHOS".to_string());
    match purpose {
        ChannelPurpose::PortForward { host, port } => {
            let mut forward = PortForward::new();
            forward.set_host(host.clone());
            forward.set_port(i32::from(*port));
            login.set_port_forward(forward);
        }
        ChannelPurpose::Terminal { service_id, os_login } => {
            let mut terminal = Terminal::new();
            if let Some(id) = service_id {
                terminal.set_service_id(id.clone());
            }
            login.set_terminal(terminal);
            if let Some(os) = os_login {
                let mut account = OSLogin::new();
                account.set_username(os.username.clone());
                account.set_password(os.password.as_str().to_string());
                login.set_os_login(account);
            }
        }
    }
    login
}

/// The peer's refusal text as a code. Matching is on the lower-cased text:
/// the controlled side's wording is the protocol.
pub fn classify_refusal(text: &str) -> ChannelError {
    let lower = text.trim().to_ascii_lowercase();
    let code = if lower.contains("wrong password") || lower.contains("empty password") {
        ChannelErrorCode::AuthFailed
    } else if lower.contains("ip tunneling") {
        ChannelErrorCode::NoPermissionTunnel
    } else if lower.contains("permission of terminal") {
        ChannelErrorCode::NoPermissionTerminal
    } else if lower.starts_with("failed to access remote") {
        ChannelErrorCode::TargetUnreachable
    } else if lower.contains("connection not allowed")
        || lower.contains("ip is blocked")
        || lower.contains("id is blocked")
    {
        ChannelErrorCode::ConnectionNotAllowed
    } else if lower.contains("try 1 minute later") || lower.contains("too many wrong attempts") {
        ChannelErrorCode::LoginLocked
    } else if lower.contains("no active console user") {
        ChannelErrorCode::OsLoginRequired
    } else if lower.contains("incorrect username or password") {
        ChannelErrorCode::OsLoginRejected
    } else {
        ChannelErrorCode::LoginRefused
    };
    let mut error = ChannelError::with_detail(code, text);
    if code == ChannelErrorCode::LoginLocked {
        error.retry_after_seconds = 60;
    }
    error
}

enum Incoming {
    Idle,
    NewHash,
    Accepted,
    Refused(String),
}

enum Asked {
    Answer(super::auth::AuthAnswer),
    /// The peer accepted while the question was open (approval clicked).
    Accepted,
}

struct Login<'a, 'b> {
    channel: &'a mut CryptoChannel,
    input: &'a LoginInput<'b>,
    auth: &'a ChannelAuthExchange,
    events: &'a dyn ChannelEvents,
    hash: Option<Hash>,
    peer_info: Option<PeerInfo>,
    ignored_frames: u32,
}

/// Run the login on an established channel. On success the channel is exactly
/// as the peer left it: for a tunnel, positioned right after the final
/// LoginResponse so `into_raw_parts` returns everything that followed it.
pub fn run_login(
    channel: &mut CryptoChannel,
    input: &LoginInput<'_>,
    auth: &ChannelAuthExchange,
    events: &dyn ChannelEvents,
) -> Result<ChannelPeerSummary, ChannelError> {
    channel.set_max_frame_len(LOGIN_MAX_FRAME);
    channel
        .set_read_timeout(Some(POLL_SLICE))
        .map_err(|e| ChannelError::from_io(&e, ChannelErrorCode::PeerChannelFailed))?;
    let mut login = Login {
        channel,
        input,
        auth,
        events,
        hash: None,
        peer_info: None,
        ignored_frames: 0,
    };
    let result = login.run();
    auth.withdraw();
    let _ = login.channel.set_read_timeout(None);
    login.channel.set_max_frame_len(wire::MAX_FRAME_SIZE);
    result
}

fn peer_summary(info: Option<&PeerInfo>) -> ChannelPeerSummary {
    match info {
        Some(info) => ChannelPeerSummary {
            peer_info_present: true,
            platform: sanitize_text(info.get_platform(), 32),
            version: sanitize_text(info.get_version(), 32),
            terminal_supported: info.has_features() && info.get_features().get_terminal(),
            privacy_mode_supported: info.has_features() && info.get_features().get_privacy_mode(),
        },
        None => ChannelPeerSummary::default(),
    }
}

impl<'a, 'b> Login<'a, 'b> {
    fn run(&mut self) -> Result<ChannelPeerSummary, ChannelError> {
        self.events.progress(ChannelStage::LoggingIn);
        // 1. The peer speaks first with a Hash challenge.
        self.wait_hash()?;

        // 2. An unencrypted channel needs the caller's acknowledgement before
        //    any credential is built, let alone sent.
        if !self.input.encrypted && !self.input.allow_unverified_login {
            if !self.input.allow_interactive_auth {
                return Err(ChannelError::new(ChannelErrorCode::PlainNotAcknowledged));
            }
            match self.ask(KIND_SECURITY_NOTICE, self.input.timeouts.user)? {
                Asked::Answer(_) => {}
                Asked::Accepted => return self.finish(),
            }
        }

        // 3. First credential.
        let mut approval = self.input.request_approval;
        let mut password = Secret::new(self.input.password.as_str());
        if !approval && password.is_empty() {
            if !self.input.allow_interactive_auth {
                return Err(ChannelError::new(ChannelErrorCode::NeedsInteraction));
            }
            match self.ask(KIND_PASSWORD, self.input.timeouts.user)? {
                Asked::Answer(answer) => password = answer.secret,
                Asked::Accepted => return self.finish(),
            }
        }
        self.send_login(&password, approval)?;
        let mut deadline = Instant::now()
            + if approval { self.input.timeouts.approval } else { self.input.timeouts.peer_response };
        if approval {
            self.events.progress(ChannelStage::WaitingApproval);
        }

        // 4. The peer's verdict.
        loop {
            if Instant::now() >= deadline {
                return Err(ChannelError::with_detail(ChannelErrorCode::Timeout, "login response"));
            }
            match self.poll()? {
                Incoming::Idle => {}
                Incoming::NewHash => {
                    // A repeated challenge during an approval wait is a
                    // retransmission: answer it with the same empty request.
                    if approval {
                        self.send_login(&password, true)?;
                    }
                }
                Incoming::Accepted => return self.finish(),
                Incoming::Refused(text) => {
                    let lower = text.to_ascii_lowercase();
                    if lower.contains("2fa required") || lower.contains("wrong 2fa code") {
                        if !self.input.allow_interactive_auth {
                            return Err(ChannelError::new(ChannelErrorCode::NeedsInteraction));
                        }
                        match self.ask(KIND_TWO_FACTOR, self.input.timeouts.user)? {
                            Asked::Answer(answer) => self.send_two_factor(answer.secret.as_str())?,
                            Asked::Accepted => return self.finish(),
                        }
                        deadline = Instant::now() + self.input.timeouts.peer_response;
                    } else if lower.contains("no password access") {
                        if approval {
                            // The peer's user has not clicked yet; keep waiting.
                            continue;
                        }
                        if !self.input.allow_interactive_auth {
                            return Err(ChannelError::new(ChannelErrorCode::NeedsInteraction));
                        }
                        match self.ask(KIND_APPROVAL, self.input.timeouts.user)? {
                            Asked::Answer(_) => {}
                            Asked::Accepted => return self.finish(),
                        }
                        approval = true;
                        password = Secret::new("");
                        self.send_login(&password, true)?;
                        self.events.progress(ChannelStage::WaitingApproval);
                        deadline = Instant::now() + self.input.timeouts.approval;
                    } else if !approval
                        && (lower.contains("wrong password") || lower.contains("empty password"))
                    {
                        if !self.input.allow_interactive_auth {
                            return Err(if lower.contains("empty password") {
                                ChannelError::new(ChannelErrorCode::NeedsInteraction)
                            } else {
                                ChannelError::new(ChannelErrorCode::AuthFailed)
                            });
                        }
                        match self.ask(KIND_PASSWORD, self.input.timeouts.user)? {
                            Asked::Answer(answer) => password = answer.secret,
                            Asked::Accepted => return self.finish(),
                        }
                        self.send_login(&password, false)?;
                        deadline = Instant::now() + self.input.timeouts.peer_response;
                    } else {
                        return Err(classify_refusal(&text));
                    }
                }
            }
        }
    }

    fn finish(&mut self) -> Result<ChannelPeerSummary, ChannelError> {
        self.events.progress(ChannelStage::LoggedIn);
        Ok(peer_summary(self.peer_info.as_ref()))
    }

    fn wait_hash(&mut self) -> Result<(), ChannelError> {
        let deadline = Instant::now() + self.input.timeouts.peer_response;
        loop {
            if Instant::now() >= deadline {
                return Err(ChannelError::with_detail(ChannelErrorCode::Timeout, "login challenge"));
            }
            match self.poll()? {
                Incoming::NewHash => return Ok(()),
                Incoming::Idle => {}
                Incoming::Refused(text) => return Err(classify_refusal(&text)),
                Incoming::Accepted => {
                    return Err(ChannelError::with_detail(
                        ChannelErrorCode::ProtocolError,
                        "login accepted before any request",
                    ))
                }
            }
        }
    }

    /// Ask the caller and wait for the answer, keeping the connection alive
    /// (TestDelay) while the user thinks.
    fn ask(&mut self, kind: u32, timeout: Duration) -> Result<Asked, ChannelError> {
        let challenge = self.auth.open(kind, timeout).map_err(|e| match e.kind() {
            io::ErrorKind::Interrupted => ChannelError::new(ChannelErrorCode::Cancelled),
            io::ErrorKind::PermissionDenied => ChannelError::with_detail(
                ChannelErrorCode::AuthFailed,
                "no attempts left",
            ),
            _ => ChannelError::new(ChannelErrorCode::Internal),
        })?;
        self.events.auth_challenge(&challenge);
        let deadline = Instant::now() + timeout;
        loop {
            match self.auth.take(challenge.challenge_id) {
                Ok(Some(answer)) => return Ok(Asked::Answer(answer)),
                Ok(None) => {}
                Err(e) if e.kind() == io::ErrorKind::TimedOut => {
                    return Err(ChannelError::with_detail(ChannelErrorCode::AuthExpired, "no answer"))
                }
                Err(_) => return Err(ChannelError::new(ChannelErrorCode::Cancelled)),
            }
            if Instant::now() >= deadline {
                self.auth.withdraw();
                return Err(ChannelError::with_detail(ChannelErrorCode::AuthExpired, "no answer"));
            }
            match self.poll() {
                Ok(Incoming::Accepted) => {
                    self.auth.withdraw();
                    return Ok(Asked::Accepted);
                }
                Ok(Incoming::Refused(text)) => {
                    self.auth.withdraw();
                    return Err(classify_refusal(&text));
                }
                Ok(Incoming::Idle) | Ok(Incoming::NewHash) => {}
                Err(e) => {
                    self.auth.withdraw();
                    return Err(e);
                }
            }
        }
    }

    /// One bounded step of reading: answer a TestDelay, remember a Hash or a
    /// PeerInfo, report a verdict, ignore the rest.
    fn poll(&mut self) -> Result<Incoming, ChannelError> {
        if crate::connect_cancelled(self.input.connect_epoch) {
            return Err(ChannelError::new(ChannelErrorCode::Cancelled));
        }
        let payload = match self.channel.recv() {
            Ok(payload) => payload,
            Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => {
                return Ok(Incoming::Idle)
            }
            // An oversized or malformed frame is a protocol violation, not a
            // closed socket.
            Err(e) if e.kind() == io::ErrorKind::InvalidData => {
                return Err(ChannelError::with_detail(ChannelErrorCode::ProtocolError, "invalid frame"))
            }
            Err(e) => return Err(ChannelError::from_io(&e, ChannelErrorCode::PeerClosed)),
        };
        let message: Message = protobuf::parse_from_bytes(&payload).map_err(|_| {
            ChannelError::with_detail(ChannelErrorCode::ProtocolError, "undecodable frame")
        })?;
        match message.union {
            Some(Message_oneof_union::hash(hash)) => {
                self.hash = Some(hash);
                Ok(Incoming::NewHash)
            }
            Some(Message_oneof_union::test_delay(delay)) => {
                let mut echo = Message::new();
                echo.union = Some(Message_oneof_union::test_delay(delay));
                self.send(&echo)?;
                Ok(Incoming::Idle)
            }
            Some(Message_oneof_union::peer_info(info)) => {
                self.peer_info = Some(info);
                Ok(Incoming::Idle)
            }
            Some(Message_oneof_union::login_response(response)) => {
                if response.has_error() {
                    return Ok(Incoming::Refused(response.get_error().to_string()));
                }
                if let Some(LoginResponse_oneof_union::peer_info(info)) = response.union {
                    self.peer_info = Some(info);
                }
                Ok(Incoming::Accepted)
            }
            Some(Message_oneof_union::misc(misc)) => {
                if let Some(Misc_oneof_union::close_reason(reason)) = misc.union {
                    let mut error = classify_refusal(&reason);
                    if error.code == ChannelErrorCode::LoginRefused {
                        error.code = ChannelErrorCode::PeerClosed;
                    }
                    return Err(error);
                }
                self.note_ignored()
            }
            _ => self.note_ignored(),
        }
    }

    fn note_ignored(&mut self) -> Result<Incoming, ChannelError> {
        self.ignored_frames += 1;
        if self.ignored_frames > MAX_IGNORED_FRAMES {
            return Err(ChannelError::with_detail(
                ChannelErrorCode::ProtocolError,
                "too many unexpected frames during login",
            ));
        }
        Ok(Incoming::Idle)
    }

    fn send(&mut self, message: &Message) -> Result<(), ChannelError> {
        let bytes = message
            .write_to_bytes()
            .map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?;
        self.channel
            .send(&bytes)
            .map_err(|e| ChannelError::from_io(&e, ChannelErrorCode::PeerClosed))
    }

    fn send_login(&mut self, password: &Secret, approval: bool) -> Result<(), ChannelError> {
        let hash = self
            .hash
            .clone()
            .ok_or_else(|| ChannelError::with_detail(ChannelErrorCode::ProtocolError, "no challenge"))?;
        let hashed = if approval || password.is_empty() {
            Vec::new()
        } else {
            hashed_password(password.as_str(), &hash)
        };
        let login = build_login_request(self.input.purpose, self.input.login_username, hashed);
        let mut message = Message::new();
        message.union = Some(Message_oneof_union::login_request(login));
        self.send(&message)
    }

    fn send_two_factor(&mut self, code: &str) -> Result<(), ChannelError> {
        let mut auth = Auth2FA::new();
        auth.set_code(code.to_string());
        auth.set_hwid(Vec::new());
        let mut message = Message::new();
        message.union = Some(Message_oneof_union::auth_2fa(auth));
        self.send(&message)
    }
}
