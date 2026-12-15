// channel/registry.rs — who is connected, how many, and who may answer.
//
// Every channel connection (port forward or terminal) holds one `ChannelSlot`
// from before the first network byte until it is closed. The registry
//   * refuses a second live connection with the same id,
//   * counts connections per peer (at most 4) and in total (at most 8): a
//     tunnel or terminal is a full RustDesk login on the controlled device and
//     phones are small, so the limit is an explicit refusal, never a queue,
//   * routes an answer submitted for connection N to N's auth exchange only,
//   * and turns `cancel` into the session-level connect cancellation that
//     every blocking step of the dial and the login already polls.
// Dropping the slot gives the place back and forgets a sticky cancellation, so
// a connection id that was cancelled once does not poison its next use.

use super::auth::ChannelAuthExchange;
use super::error::{ChannelError, ChannelErrorCode};
use std::collections::HashMap;
use std::sync::{Arc, LazyLock, Mutex};

pub const MAX_CHANNELS_PER_PEER: usize = 4;
pub const MAX_CHANNELS_TOTAL: usize = 8;

struct Entry {
    peer_key: String,
    auth: Arc<ChannelAuthExchange>,
}

#[derive(Default)]
struct Inner {
    by_id: HashMap<u64, Entry>,
    per_peer: HashMap<String, usize>,
}

pub struct ChannelRegistry {
    max_per_peer: usize,
    max_total: usize,
    inner: Mutex<Inner>,
}

/// A place in the registry. Released on drop.
pub struct ChannelSlot {
    registry: Arc<ChannelRegistry>,
    connection_id: u64,
    peer_key: String,
    auth: Arc<ChannelAuthExchange>,
}

impl ChannelSlot {
    pub fn connection_id(&self) -> u64 {
        self.connection_id
    }

    pub fn auth(&self) -> &Arc<ChannelAuthExchange> {
        &self.auth
    }
}

impl Drop for ChannelSlot {
    fn drop(&mut self) {
        self.auth.close();
        self.registry.release(self.connection_id, &self.peer_key);
        crate::forget_cancelled_connect_session(self.connection_id);
    }
}

impl ChannelRegistry {
    pub fn new(max_per_peer: usize, max_total: usize) -> Arc<Self> {
        Arc::new(Self { max_per_peer, max_total, inner: Mutex::new(Inner::default()) })
    }

    pub fn global() -> Arc<Self> {
        static GLOBAL: LazyLock<Arc<ChannelRegistry>> =
            LazyLock::new(|| ChannelRegistry::new(MAX_CHANNELS_PER_PEER, MAX_CHANNELS_TOTAL));
        Arc::clone(&GLOBAL)
    }

    /// Take a place for `connection_id` talking to `peer_key`. The key only
    /// groups connections to the same device; it is never logged.
    pub fn admit(
        self: &Arc<Self>,
        connection_id: u64,
        peer_key: &str,
    ) -> Result<ChannelSlot, ChannelError> {
        if connection_id == 0 {
            return Err(ChannelError::with_detail(
                ChannelErrorCode::InvalidArgument,
                "connection id must not be zero",
            ));
        }
        let mut inner = self
            .inner
            .lock()
            .map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?;
        if inner.by_id.contains_key(&connection_id) {
            return Err(ChannelError::new(ChannelErrorCode::DuplicateConnection));
        }
        if inner.by_id.len() >= self.max_total {
            return Err(ChannelError::with_detail(ChannelErrorCode::TooManyConnections, "total limit"));
        }
        let on_peer = inner.per_peer.get(peer_key).copied().unwrap_or(0);
        if on_peer >= self.max_per_peer {
            return Err(ChannelError::with_detail(ChannelErrorCode::TooManyConnections, "per-device limit"));
        }
        let auth = Arc::new(ChannelAuthExchange::new(connection_id));
        inner.by_id.insert(
            connection_id,
            Entry { peer_key: peer_key.to_string(), auth: Arc::clone(&auth) },
        );
        *inner.per_peer.entry(peer_key.to_string()).or_insert(0) += 1;
        Ok(ChannelSlot {
            registry: Arc::clone(self),
            connection_id,
            peer_key: peer_key.to_string(),
            auth,
        })
    }

    fn release(&self, connection_id: u64, peer_key: &str) {
        let Ok(mut inner) = self.inner.lock() else { return };
        if inner.by_id.remove(&connection_id).is_some() {
            let empty = match inner.per_peer.get_mut(peer_key) {
                Some(count) => {
                    *count = count.saturating_sub(1);
                    *count == 0
                }
                None => false,
            };
            if empty {
                inner.per_peer.remove(peer_key);
            }
        }
    }

    pub fn len(&self) -> usize {
        self.inner.lock().map(|inner| inner.by_id.len()).unwrap_or(0)
    }

    pub fn peer_count(&self, peer_key: &str) -> usize {
        self.inner
            .lock()
            .map(|inner| inner.per_peer.get(peer_key).copied().unwrap_or(0))
            .unwrap_or(0)
    }

    /// Route an answer to the connection it was meant for.
    pub fn submit_auth(&self, connection_id: u64, challenge_id: u64, kind: u32, value: &str) -> bool {
        let auth = {
            let Ok(inner) = self.inner.lock() else { return false };
            match inner.by_id.get(&connection_id) {
                Some(entry) => Arc::clone(&entry.auth),
                None => return false,
            }
        };
        auth.submit(challenge_id, kind, value)
    }

    /// Cancel one connection: the epoch of every blocking step is cancelled
    /// (sticky for the session id, so a cancel that races ahead of the
    /// connect still wins) and the auth exchange closes.
    pub fn cancel(&self, connection_id: u64) -> bool {
        if connection_id == 0 {
            return false;
        }
        crate::cancel_pending_connect_for_session(connection_id);
        let auth = self
            .inner
            .lock()
            .ok()
            .and_then(|inner| inner.by_id.get(&connection_id).map(|entry| Arc::clone(&entry.auth)));
        match auth {
            Some(auth) => {
                auth.close();
                true
            }
            None => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn per_peer_and_total_limits_refuse_instead_of_queueing() {
        let registry = ChannelRegistry::new(2, 3);
        let a1 = registry.admit(1001, "peer-a").unwrap();
        let _a2 = registry.admit(1002, "peer-a").unwrap();
        let error = registry.admit(1003, "peer-a").err().unwrap();
        assert_eq!(error.code, ChannelErrorCode::TooManyConnections);
        let _b1 = registry.admit(1004, "peer-b").unwrap();
        // Total limit reached although peer-c has none.
        let error = registry.admit(1005, "peer-c").err().unwrap();
        assert_eq!(error.code, ChannelErrorCode::TooManyConnections);
        assert_eq!(registry.len(), 3);
        // Closing one gives the place back.
        drop(a1);
        assert_eq!(registry.peer_count("peer-a"), 1);
        assert!(registry.admit(1006, "peer-a").is_ok());
    }

    #[test]
    fn production_limits_are_four_per_device_and_eight_overall() {
        assert_eq!(MAX_CHANNELS_PER_PEER, 4);
        assert_eq!(MAX_CHANNELS_TOTAL, 8);
        let registry = ChannelRegistry::new(MAX_CHANNELS_PER_PEER, MAX_CHANNELS_TOTAL);
        let mut held = Vec::new();
        for index in 0..4u64 {
            held.push(registry.admit(2000 + index, "dev-1").unwrap());
        }
        assert_eq!(
            registry.admit(2010, "dev-1").err().unwrap().code,
            ChannelErrorCode::TooManyConnections
        );
        for index in 0..4u64 {
            held.push(registry.admit(2020 + index, &format!("dev-{}", 2 + index)).unwrap());
        }
        assert_eq!(
            registry.admit(2030, "dev-9").err().unwrap().code,
            ChannelErrorCode::TooManyConnections
        );
        assert_eq!(held.len(), 8);
    }

    #[test]
    fn a_live_connection_id_cannot_be_reused_and_zero_is_refused() {
        let registry = ChannelRegistry::new(4, 8);
        let slot = registry.admit(3001, "peer").unwrap();
        assert_eq!(
            registry.admit(3001, "other").err().unwrap().code,
            ChannelErrorCode::DuplicateConnection
        );
        assert_eq!(registry.admit(0, "peer").err().unwrap().code, ChannelErrorCode::InvalidArgument);
        drop(slot);
        assert!(registry.admit(3001, "peer").is_ok());
    }

    #[test]
    fn answers_reach_only_their_own_connection() {
        let registry = ChannelRegistry::new(4, 8);
        let one = registry.admit(4001, "peer").unwrap();
        let two = registry.admit(4002, "peer").unwrap();
        let challenge_one = one.auth().open(1, std::time::Duration::from_secs(60)).unwrap();
        let _challenge_two = two.auth().open(1, std::time::Duration::from_secs(60)).unwrap();
        assert!(!registry.submit_auth(4002, challenge_one.challenge_id, 1, "pw"));
        assert!(!registry.submit_auth(9999, challenge_one.challenge_id, 1, "pw"));
        assert!(registry.submit_auth(4001, challenge_one.challenge_id, 1, "pw"));
    }

    #[test]
    fn cancel_closes_the_exchange_and_marks_the_session_cancelled_until_the_slot_drops() {
        let registry = ChannelRegistry::new(4, 8);
        let slot = registry.admit(5001, "peer").unwrap();
        let reservation = crate::ConnectEpochReservation::new(5001);
        assert!(!crate::connect_cancelled(reservation.epoch()));
        assert!(registry.cancel(5001));
        assert!(crate::connect_cancelled(reservation.epoch()));
        assert!(slot.auth().open(1, std::time::Duration::from_secs(1)).is_err());
        drop(reservation);
        drop(slot);
        // The next use of the id starts clean.
        let _slot = registry.admit(5001, "peer").unwrap();
        let fresh = crate::ConnectEpochReservation::new(5001);
        assert!(!crate::connect_cancelled(fresh.epoch()));
        // Unknown ids and id 0 are not cancellable.
        assert!(!registry.cancel(0));
        assert!(!registry.cancel(424242));
        crate::forget_cancelled_connect_session(424242);
    }
}
