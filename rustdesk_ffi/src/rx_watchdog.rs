//! Receive watchdog for an established RustDesk streaming session.
//!
//! A RustDesk peer (or the hbbr relay in front of it) is never silent for
//! long while a session is live: the controlled side sends `TestDelay`
//! roughly every second or two (we echo each one), plus video, cursor and
//! audio traffic. Upstream RustDesk clients end a session after 30 s without
//! any inbound message. A half-open TCP connection, a relay that lost the
//! peer, or a network path that died while HarmonyOS froze the process all
//! look identical from the reader: reads keep timing out and the session
//! appears "connected" forever.
//!
//! The watchdog measures silence in *awake* time, not wall-clock time:
//!
//! * Every loop pass calls [`RxWatchdog::observe`] with the current monotonic
//!   time and the channel's running count of received bytes.
//! * Any byte progress (even a partial frame of a large keyframe) resets the
//!   silence counter.
//! * The elapsed time since the previous pass is added to the counter only
//!   when it is a normal loop gap. A gap longer than [`RX_SUSPEND_GAP`] means
//!   the thread did not run (the OS froze the process, or one pass blocked):
//!   that interval is not charged, because the peer cannot be blamed for data
//!   we were not reading. Such a pass also never declares a timeout, so the
//!   first tick after a thaw always gets to read whatever is already queued.
//!
//! The consequence is that a frozen-then-thawed process gets a full
//! [`RX_SILENCE_LIMIT`] of running time to receive anything, while repeated
//! brief thaws with no data still add up and eventually end the session. A
//! socket that the kernel declared dead during the freeze (keepalive /
//! TCP_USER_TIMEOUT, see `net::apply_session_keepalive`) fails its next read
//! immediately and does not need the watchdog at all.

use std::time::{Duration, Instant};

/// Running time without a single inbound byte after which the session is
/// considered dead. 45 s is 1.5x the upstream client's 30 s receive timeout
/// and well over ten TestDelay periods even on a slow relay, so a merely slow
/// link is never cut, while a dead one ends well before a user gives up.
pub(crate) const RX_SILENCE_LIMIT: Duration = Duration::from_secs(45);

/// A gap between two loop passes larger than this is treated as time the
/// thread did not run. A normal pass is bounded by the 20 ms read timeout
/// plus message handling, so 5 s is far outside normal scheduling.
pub(crate) const RX_SUSPEND_GAP: Duration = Duration::from_secs(5);

/// Stable marker carried by the error that ends a silent session. The bridge
/// classifies the text by its lowercase "timeout" substring as a transport
/// timeout, which keeps the existing reconnect/ERROR handling.
pub(crate) const RX_TIMEOUT_MARKER: &str = "[E-RUSTDESK-RX-TIMEOUT]";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum RxVerdict {
    Alive,
    /// The thread was not running for a while; the gap was not charged.
    Resumed { gap: Duration },
    TimedOut { silent: Duration },
}

#[derive(Debug)]
pub(crate) struct RxWatchdog {
    limit: Duration,
    suspend_gap: Duration,
    last_tick: Instant,
    last_bytes: u64,
    silent: Duration,
}

impl RxWatchdog {
    pub(crate) fn new(now: Instant, received_bytes: u64) -> Self {
        Self::with_limits(now, received_bytes, RX_SILENCE_LIMIT, RX_SUSPEND_GAP)
    }

    pub(crate) fn with_limits(
        now: Instant,
        received_bytes: u64,
        limit: Duration,
        suspend_gap: Duration,
    ) -> Self {
        Self {
            limit,
            suspend_gap,
            last_tick: now,
            last_bytes: received_bytes,
            silent: Duration::ZERO,
        }
    }

    pub(crate) fn observe(&mut self, now: Instant, received_bytes: u64) -> RxVerdict {
        let gap = now.saturating_duration_since(self.last_tick);
        self.last_tick = now;
        if received_bytes != self.last_bytes {
            self.last_bytes = received_bytes;
            self.silent = Duration::ZERO;
            return RxVerdict::Alive;
        }
        if gap > self.suspend_gap {
            return RxVerdict::Resumed { gap };
        }
        self.silent = self.silent.saturating_add(gap);
        if self.silent >= self.limit {
            RxVerdict::TimedOut { silent: self.silent }
        } else {
            RxVerdict::Alive
        }
    }
}

pub(crate) fn rx_timeout_message(silent: Duration) -> String {
    rx_timeout_message_with_limit(silent, RX_SILENCE_LIMIT)
}

pub(crate) fn rx_timeout_message_with_limit(silent: Duration, limit: Duration) -> String {
    format!(
        "{} no inbound data for {}s of running time (limit {}s)",
        RX_TIMEOUT_MARKER,
        silent.as_secs(),
        limit.as_secs()
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    const LIMIT: Duration = Duration::from_secs(45);
    const GAP: Duration = Duration::from_secs(5);

    fn step(dog: &mut RxWatchdog, now: &mut Instant, by: Duration, bytes: u64) -> RxVerdict {
        *now += by;
        dog.observe(*now, bytes)
    }

    #[test]
    fn steady_silence_times_out_at_the_limit() {
        let mut now = Instant::now();
        let mut dog = RxWatchdog::with_limits(now, 0, LIMIT, GAP);
        for _ in 0..44 {
            assert_eq!(step(&mut dog, &mut now, Duration::from_secs(1), 0), RxVerdict::Alive);
        }
        assert!(matches!(
            step(&mut dog, &mut now, Duration::from_secs(1), 0),
            RxVerdict::TimedOut { silent } if silent == LIMIT
        ));
    }

    #[test]
    fn any_byte_progress_resets_silence() {
        let mut now = Instant::now();
        let mut dog = RxWatchdog::with_limits(now, 10, LIMIT, GAP);
        for _ in 0..40 {
            step(&mut dog, &mut now, Duration::from_secs(1), 10);
        }
        assert_eq!(step(&mut dog, &mut now, Duration::from_secs(1), 11), RxVerdict::Alive);
        for _ in 0..44 {
            assert_eq!(step(&mut dog, &mut now, Duration::from_secs(1), 11), RxVerdict::Alive);
        }
        assert!(matches!(
            step(&mut dog, &mut now, Duration::from_secs(1), 11),
            RxVerdict::TimedOut { .. }
        ));
    }

    #[test]
    fn long_freeze_is_not_charged_and_first_thaw_tick_never_times_out() {
        let mut now = Instant::now();
        let mut dog = RxWatchdog::with_limits(now, 0, LIMIT, GAP);
        for _ in 0..40 {
            step(&mut dog, &mut now, Duration::from_secs(1), 0);
        }
        // Ten minutes frozen: the first pass after the thaw is a grace tick.
        assert_eq!(
            step(&mut dog, &mut now, Duration::from_secs(600), 0),
            RxVerdict::Resumed { gap: Duration::from_secs(600) }
        );
        // Queued data read right after the thaw clears everything.
        assert_eq!(step(&mut dog, &mut now, Duration::from_millis(20), 5), RxVerdict::Alive);
        for _ in 0..44 {
            assert_eq!(step(&mut dog, &mut now, Duration::from_secs(1), 5), RxVerdict::Alive);
        }
    }

    #[test]
    fn repeated_brief_thaws_without_data_still_add_up() {
        let mut now = Instant::now();
        let mut dog = RxWatchdog::with_limits(now, 0, LIMIT, GAP);
        let mut timed_out = false;
        // Thawed for 3 s every minute, never any byte.
        for _cycle in 0..30 {
            assert!(matches!(
                step(&mut dog, &mut now, Duration::from_secs(60), 0),
                RxVerdict::Resumed { .. }
            ));
            for _ in 0..3 {
                if let RxVerdict::TimedOut { .. } = step(&mut dog, &mut now, Duration::from_secs(1), 0) {
                    timed_out = true;
                }
            }
            if timed_out {
                break;
            }
        }
        assert!(timed_out, "awake-time silence must accumulate across thaws");
    }

    #[test]
    fn gap_at_the_threshold_is_still_charged() {
        let mut now = Instant::now();
        let mut dog = RxWatchdog::with_limits(now, 0, LIMIT, GAP);
        for _ in 0..8 {
            assert_eq!(step(&mut dog, &mut now, GAP, 0), RxVerdict::Alive);
        }
        assert!(matches!(step(&mut dog, &mut now, GAP, 0), RxVerdict::TimedOut { .. }));
    }

    #[test]
    fn timeout_message_carries_stable_marker_and_classifies_as_timeout() {
        let message = rx_timeout_message(Duration::from_secs(45));
        assert!(message.starts_with(RX_TIMEOUT_MARKER));
        let lower = message.to_ascii_lowercase();
        assert!(lower.contains("timeout"));
        // The native bridge checks these words before "timeout" and would
        // treat the failure as non-retryable.
        for word in [
            "2fa", "two-factor", "approval", "approve", "consent", "auth", "password",
            "credential", "license", "key", "protocol", "handshake", "crypto", "decrypt",
            "encrypt", "reset", "aborted", "broken pipe", "lan:", "strict channel",
        ] {
            assert!(!lower.contains(word), "message must not contain {word:?}: {message}");
        }
    }
}
