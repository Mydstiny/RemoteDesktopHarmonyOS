// channel/auth.rs — one connection's question-and-answer box.
//
// The login loop asks the caller something (a password, a 2FA code, consent to
// wait for the peer's approval, consent to continue on an unencrypted
// channel) by opening a challenge; the caller answers it through
// `rustdesk_channel_submit_auth_v1` with the challenge id it was given. The
// box is modelled on `file_auth::FileAuthExchange` (a challenge id binds an
// answer to exactly one question, answers are validated, attempts are
// bounded) but belongs to exactly one channel connection: it is not the
// desktop's 2FA mailbox (`PENDING_2FA`) and not a file job's exchange, so an
// answer meant for one connection can never reach another (plan D12).

use std::io;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

static NEXT_CHALLENGE: AtomicU64 = AtomicU64::new(1);

/// What the caller is asked. The numbers are part of the FFI contract.
pub const KIND_PASSWORD: u32 = 1;
pub const KIND_TWO_FACTOR: u32 = 2;
/// The peer wants its user to click "accept". The answer (empty) means: go
/// ahead and wait for that, without a password.
pub const KIND_APPROVAL: u32 = 3;
/// The channel is not encrypted. The answer (empty) means: send the
/// credentials anyway.
pub const KIND_SECURITY_NOTICE: u32 = 4;

/// Most answers accepted per kind in one login; the next question fails the
/// login instead of asking again.
pub const MAX_PASSWORD_ANSWERS: u32 = 3;
pub const MAX_TWO_FACTOR_ANSWERS: u32 = 3;

/// A device password, a TOTP or an OS password held only as long as it is
/// needed. The bytes are overwritten on drop. The FFI entry points read these
/// values straight into a `Secret` (`channel_ffi::read_secret`), so no ordinary
/// `String` of ours holds them. What remains outside our control, and is NOT
/// wiped: the hashing buffers of the SHA-256 that builds the login hash, and the
/// protobuf message / encoded frame that carries a 2FA code or an OS password
/// (`Auth2FA::set_code` and the terminal login take an owned `String`, and the
/// encoder keeps its own byte buffer). Those copies live for one send.
pub struct Secret(Vec<u8>);

impl Secret {
    pub fn new(value: &str) -> Self {
        Self(value.as_bytes().to_vec())
    }

    pub fn as_str(&self) -> &str {
        std::str::from_utf8(&self.0).unwrap_or("")
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

impl Drop for Secret {
    fn drop(&mut self) {
        for byte in &mut self.0 {
            // SAFETY: exclusive, valid reference.
            unsafe { std::ptr::write_volatile(byte, 0) };
        }
        std::sync::atomic::compiler_fence(Ordering::SeqCst);
    }
}

impl std::fmt::Debug for Secret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Secret(<redacted>)")
    }
}

/// What `open` tells the caller about the question just asked.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AuthChallenge {
    pub challenge_id: u64,
    pub kind: u32,
    pub attempts_remaining: u32,
    pub expires_in_ms: u32,
}

pub struct AuthAnswer {
    pub kind: u32,
    pub secret: Secret,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Phase {
    Idle,
    Asked,
    Answered,
    Closed,
}

struct State {
    phase: Phase,
    challenge_id: u64,
    kind: u32,
    deadline: Option<Instant>,
    pending: Option<AuthAnswer>,
    password_answers: u32,
    two_factor_answers: u32,
}

pub struct ChannelAuthExchange {
    connection_id: u64,
    state: Mutex<State>,
}

impl ChannelAuthExchange {
    pub fn new(connection_id: u64) -> Self {
        Self {
            connection_id,
            state: Mutex::new(State {
                phase: Phase::Idle,
                challenge_id: 0,
                kind: 0,
                deadline: None,
                pending: None,
                password_answers: 0,
                two_factor_answers: 0,
            }),
        }
    }

    pub fn connection_id(&self) -> u64 {
        self.connection_id
    }

    /// Ask a question. Replaces any unanswered one. Fails when the exchange is
    /// closed or the per-kind answer budget is already spent.
    pub fn open(&self, kind: u32, timeout: Duration) -> io::Result<AuthChallenge> {
        let mut state = self.state.lock().map_err(|_| io::Error::other("auth lock"))?;
        if state.phase == Phase::Closed {
            return Err(io::Error::new(io::ErrorKind::Interrupted, "channel authentication closed"));
        }
        let attempts_remaining = match kind {
            KIND_PASSWORD => MAX_PASSWORD_ANSWERS.saturating_sub(state.password_answers),
            KIND_TWO_FACTOR => MAX_TWO_FACTOR_ANSWERS.saturating_sub(state.two_factor_answers),
            KIND_APPROVAL | KIND_SECURITY_NOTICE => 1,
            _ => return Err(io::Error::new(io::ErrorKind::InvalidInput, "unknown challenge kind")),
        };
        if attempts_remaining == 0 {
            return Err(io::Error::new(io::ErrorKind::PermissionDenied, "channel authentication budget spent"));
        }
        state.pending = None;
        state.phase = Phase::Asked;
        state.kind = kind;
        state.challenge_id = NEXT_CHALLENGE.fetch_add(1, Ordering::Relaxed);
        state.deadline = Some(Instant::now() + timeout);
        Ok(AuthChallenge {
            challenge_id: state.challenge_id,
            kind,
            attempts_remaining,
            expires_in_ms: timeout.as_millis().min(u32::MAX as u128) as u32,
        })
    }

    /// The caller's answer. `false` for anything that does not match the open
    /// question exactly: wrong or stale challenge id, wrong kind, malformed
    /// value, already answered, expired, closed.
    pub fn submit(&self, challenge_id: u64, kind: u32, value: &str) -> bool {
        let Ok(mut state) = self.state.lock() else { return false };
        if state.phase != Phase::Asked
            || challenge_id == 0
            || state.challenge_id != challenge_id
            || state.kind != kind
            || state.deadline.is_some_and(|deadline| Instant::now() >= deadline)
        {
            return false;
        }
        let valid = match kind {
            KIND_PASSWORD => !value.is_empty() && value.len() <= 4096 && !value.contains('\0'),
            KIND_TWO_FACTOR => matches!(value.len(), 6 | 8) && value.bytes().all(|b| b.is_ascii_digit()),
            KIND_APPROVAL | KIND_SECURITY_NOTICE => value.is_empty(),
            _ => false,
        };
        if !valid {
            return false;
        }
        match kind {
            KIND_PASSWORD => state.password_answers += 1,
            KIND_TWO_FACTOR => state.two_factor_answers += 1,
            _ => {}
        }
        state.phase = Phase::Answered;
        state.pending = Some(AuthAnswer { kind, secret: Secret::new(value) });
        true
    }

    /// Take the answer to `challenge_id`, if one arrived. `Ok(None)` while the
    /// question is still open; an error once it expired or the exchange was
    /// closed.
    pub fn take(&self, challenge_id: u64) -> io::Result<Option<AuthAnswer>> {
        let mut state = self.state.lock().map_err(|_| io::Error::other("auth lock"))?;
        if state.phase == Phase::Closed {
            return Err(io::Error::new(io::ErrorKind::Interrupted, "channel authentication closed"));
        }
        if state.challenge_id != challenge_id {
            return Ok(None);
        }
        if state.phase == Phase::Answered {
            state.phase = Phase::Idle;
            return Ok(state.pending.take());
        }
        if state.phase == Phase::Asked
            && state.deadline.is_some_and(|deadline| Instant::now() >= deadline)
        {
            state.phase = Phase::Idle;
            return Err(io::Error::new(io::ErrorKind::TimedOut, "channel authentication expired"));
        }
        Ok(None)
    }

    /// Withdraw the open question (the login moved on without it).
    pub fn withdraw(&self) {
        if let Ok(mut state) = self.state.lock() {
            if state.phase != Phase::Closed {
                state.phase = Phase::Idle;
                state.pending = None;
            }
        }
    }

    /// End the exchange: pending answers are dropped (and wiped), every later
    /// call fails.
    pub fn close(&self) {
        if let Ok(mut state) = self.state.lock() {
            state.phase = Phase::Closed;
            state.pending = None;
        }
    }

    #[cfg(test)]
    pub fn set_deadline_for_test(&self, deadline: Instant) {
        self.state.lock().unwrap().deadline = Some(deadline);
    }

    #[cfg(test)]
    pub fn has_pending_answer_for_test(&self) -> bool {
        self.state.lock().unwrap().pending.is_some()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const LONG: Duration = Duration::from_secs(60);

    #[test]
    fn an_answer_binds_to_the_open_challenge_only() {
        let a = ChannelAuthExchange::new(1);
        let b = ChannelAuthExchange::new(2);
        let ca = a.open(KIND_PASSWORD, LONG).unwrap();
        let cb = b.open(KIND_PASSWORD, LONG).unwrap();
        assert_ne!(ca.challenge_id, cb.challenge_id);
        // Cross-connection and stale ids are refused.
        assert!(!a.submit(cb.challenge_id, KIND_PASSWORD, "pw"));
        assert!(!b.submit(ca.challenge_id, KIND_PASSWORD, "pw"));
        assert!(!a.submit(0, KIND_PASSWORD, "pw"));
        assert!(!a.submit(ca.challenge_id, KIND_TWO_FACTOR, "123456"));
        assert!(a.submit(ca.challenge_id, KIND_PASSWORD, "pw"));
        // One answer per question.
        assert!(!a.submit(ca.challenge_id, KIND_PASSWORD, "pw2"));
        let answer = a.take(ca.challenge_id).unwrap().expect("answer");
        assert_eq!(answer.secret.as_str(), "pw");
        assert!(a.take(ca.challenge_id).unwrap().is_none());
        // A second question gets a new id; the old one is dead.
        let second = a.open(KIND_PASSWORD, LONG).unwrap();
        assert_ne!(second.challenge_id, ca.challenge_id);
        assert!(!a.submit(ca.challenge_id, KIND_PASSWORD, "late"));
    }

    #[test]
    fn answers_are_validated_per_kind() {
        let exchange = ChannelAuthExchange::new(1);
        let password = exchange.open(KIND_PASSWORD, LONG).unwrap();
        assert!(!exchange.submit(password.challenge_id, KIND_PASSWORD, ""));
        assert!(!exchange.submit(password.challenge_id, KIND_PASSWORD, "a\0b"));
        assert!(!exchange.submit(password.challenge_id, KIND_PASSWORD, &"x".repeat(4097)));
        assert!(exchange.submit(password.challenge_id, KIND_PASSWORD, &"x".repeat(4096)));

        let code = exchange.open(KIND_TWO_FACTOR, LONG).unwrap();
        for bad in ["12345", "1234567", "12345a", "１２３４５６", ""] {
            assert!(!exchange.submit(code.challenge_id, KIND_TWO_FACTOR, bad), "{bad}");
        }
        assert!(exchange.submit(code.challenge_id, KIND_TWO_FACTOR, "12345678"));

        let consent = exchange.open(KIND_SECURITY_NOTICE, LONG).unwrap();
        assert!(!exchange.submit(consent.challenge_id, KIND_SECURITY_NOTICE, "yes"));
        assert!(exchange.submit(consent.challenge_id, KIND_SECURITY_NOTICE, ""));
        let approval = exchange.open(KIND_APPROVAL, LONG).unwrap();
        assert!(exchange.submit(approval.challenge_id, KIND_APPROVAL, ""));
        assert!(exchange.open(99, LONG).is_err());
    }

    #[test]
    fn the_attempt_budget_per_kind_is_enforced_and_never_extended_by_retries() {
        let exchange = ChannelAuthExchange::new(1);
        for round in 0..MAX_PASSWORD_ANSWERS {
            let challenge = exchange.open(KIND_PASSWORD, LONG).unwrap();
            assert_eq!(challenge.attempts_remaining, MAX_PASSWORD_ANSWERS - round);
            assert!(exchange.submit(challenge.challenge_id, KIND_PASSWORD, "pw"));
            exchange.take(challenge.challenge_id).unwrap();
        }
        assert!(exchange.open(KIND_PASSWORD, LONG).is_err());
        // Another kind keeps its own budget.
        assert!(exchange.open(KIND_TWO_FACTOR, LONG).is_ok());
    }

    #[test]
    fn an_expired_question_cannot_be_answered_and_reports_a_timeout() {
        let exchange = ChannelAuthExchange::new(1);
        let challenge = exchange.open(KIND_PASSWORD, LONG).unwrap();
        exchange.set_deadline_for_test(Instant::now() - Duration::from_secs(1));
        assert!(!exchange.submit(challenge.challenge_id, KIND_PASSWORD, "pw"));
        let error = exchange.take(challenge.challenge_id).err().expect("expired");
        assert_eq!(error.kind(), io::ErrorKind::TimedOut);
    }

    #[test]
    fn closing_wipes_the_pending_answer_and_stops_everything() {
        let exchange = ChannelAuthExchange::new(1);
        let challenge = exchange.open(KIND_PASSWORD, LONG).unwrap();
        assert!(exchange.submit(challenge.challenge_id, KIND_PASSWORD, "pw"));
        assert!(exchange.has_pending_answer_for_test());
        exchange.close();
        assert!(!exchange.has_pending_answer_for_test());
        assert!(exchange.take(challenge.challenge_id).is_err());
        assert!(exchange.open(KIND_PASSWORD, LONG).is_err());
        assert!(!exchange.submit(challenge.challenge_id, KIND_PASSWORD, "pw"));
    }

    #[test]
    fn secrets_are_redacted_in_debug_output() {
        assert_eq!(format!("{:?}", Secret::new("hunter2")), "Secret(<redacted>)");
    }
}
