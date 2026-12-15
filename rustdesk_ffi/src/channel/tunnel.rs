// channel/tunnel.rs — the byte pump of an SSH-over-RustDesk tunnel (T-1).
//
// After the login the controlled device has connected the target (usually its
// own sshd) and both sides left the framed protocol: what travels now is the
// raw byte stream of the SSH connection, with no RustDesk encryption at all
// (hbb_common `set_raw`). The pump joins that stream to one end of a
// `socketpair`; the other end is handed to the SSH adapter, which runs libssh2
// on it as it would on any socket.
//
//     libssh2 ◄── fd ──► [pair] ◄── down ◄── peer (residual first, then reads)
//                              ──► up   ──► peer (writes)
//
// Rules that matter (plan §4.3, Q04, Q06):
//   * the bytes already read past the LoginResponse (`residual`, typically the
//     start of the SSH banner) are written to the local end BEFORE anything
//     else, and nothing is ever written to the peer by the pump itself;
//   * as soon as either direction ends, for whatever reason, both transports
//     are shut down, so the other side learns about it at once instead of
//     waiting for an SSH keepalive (30 s x 3);
//   * user-space buffering is one chunk (32 KiB) per direction; the socketpair
//     buffers are capped, so a slow side applies back-pressure instead of
//     growing memory;
//   * the channel slot (the per-device and total connection limit) stays held
//     until both pump threads are gone, however the tunnel ended.
//
// The pump never looks at the bytes, never logs them, and counts only totals.

use super::registry::ChannelSlot;
use super::EstablishedChannel;
use crate::channel::error::{ChannelError, ChannelErrorCode};
use crate::channel_ffi::{ChannelHandle, ConsumerOutput, OpenContext};
use crate::peer_stream::PeerStream;
use std::io::{self, Read, Write};
use std::net::Shutdown;
use std::os::fd::{AsRawFd, IntoRawFd};
use std::os::unix::net::UnixStream;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicU8, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::Duration;

/// Bytes moved per read/write; the only user-space buffer of a direction.
pub(crate) const PUMP_CHUNK: usize = 32 * 1024;
/// Send and receive buffer of both socketpair ends. With the chunk above, one
/// direction holds well under 256 KiB in flight.
pub(crate) const SOCKET_BUFFER_BYTES: libc::c_int = 64 * 1024;
/// How often a blocked read looks at the stop flag. Shutdown normally wakes it
/// first; this is the backstop for a transport whose shutdown cannot.
const POLL_SLICE: Duration = Duration::from_millis(500);
/// A peer that accepts no byte for this long is treated as dead.
const PEER_WRITE_STALL: Duration = Duration::from_secs(60);

/// Why a tunnel ended. The first reason recorded wins.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub(crate) enum TunnelEnd {
    Running = 0,
    /// The owner closed the handle.
    Closed = 1,
    /// The controlled device (or its target) closed the stream.
    PeerEnded = 2,
    /// A read or write on the RustDesk transport failed.
    PeerError = 3,
    /// The local end (the SSH adapter) closed its descriptor.
    LocalEnded = 4,
    /// A read or write on the local end failed.
    LocalError = 5,
}

impl TunnelEnd {
    fn from_u8(value: u8) -> Self {
        match value {
            1 => Self::Closed,
            2 => Self::PeerEnded,
            3 => Self::PeerError,
            4 => Self::LocalEnded,
            5 => Self::LocalError,
            _ => Self::Running,
        }
    }
}

#[derive(Default)]
struct Counters {
    to_peer: AtomicU64,
    from_peer: AtomicU64,
}

struct Shared {
    stop: AtomicBool,
    end: AtomicU8,
    /// Used only to shut the transport down; the pump threads own clones.
    peer_control: Mutex<PeerStream>,
    local_control: UnixStream,
    /// Pump threads still running; the slot is released when it reaches zero.
    live_threads: AtomicUsize,
    slot: Mutex<Option<ChannelSlot>>,
    counters: Counters,
}

impl Shared {
    /// Record the reason (first one wins) and shut both transports down so
    /// every blocked read and write on either side returns at once.
    fn finish(&self, reason: TunnelEnd) {
        let _ = self
            .end
            .compare_exchange(TunnelEnd::Running as u8, reason as u8, Ordering::SeqCst, Ordering::SeqCst);
        self.stop.store(true, Ordering::SeqCst);
        if let Ok(peer) = self.peer_control.lock() {
            let _ = peer.shutdown(Shutdown::Both);
        }
        let _ = self.local_control.shutdown(Shutdown::Both);
    }

    fn thread_done(&self) {
        if self.live_threads.fetch_sub(1, Ordering::SeqCst) == 1 {
            if let Ok(mut slot) = self.slot.lock() {
                // Dropping the slot gives the connection place back.
                slot.take();
            }
        }
    }
}

fn is_retry(error: &io::Error) -> bool {
    matches!(
        error.kind(),
        io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut | io::ErrorKind::Interrupted
    )
}

/// Peer to local end: the residual bytes first, then whatever the peer sends.
fn pump_down(shared: &Shared, mut peer: PeerStream, mut local: UnixStream, residual: Vec<u8>) {
    if !residual.is_empty() {
        if local.write_all(&residual).is_err() {
            shared.finish(TunnelEnd::LocalError);
            return;
        }
        shared.counters.from_peer.fetch_add(residual.len() as u64, Ordering::Relaxed);
    }
    let mut buffer = vec![0u8; PUMP_CHUNK];
    loop {
        if shared.stop.load(Ordering::SeqCst) {
            return;
        }
        match peer.read(&mut buffer) {
            Ok(0) => return shared.finish(TunnelEnd::PeerEnded),
            Ok(count) => {
                if local.write_all(&buffer[..count]).is_err() {
                    return shared.finish(TunnelEnd::LocalError);
                }
                shared.counters.from_peer.fetch_add(count as u64, Ordering::Relaxed);
            }
            Err(error) if is_retry(&error) => continue,
            Err(_) => return shared.finish(TunnelEnd::PeerError),
        }
    }
}

/// Local end to peer.
fn pump_up(shared: &Shared, mut local: UnixStream, mut peer: PeerStream) {
    let mut buffer = vec![0u8; PUMP_CHUNK];
    loop {
        if shared.stop.load(Ordering::SeqCst) {
            return;
        }
        match local.read(&mut buffer) {
            Ok(0) => return shared.finish(TunnelEnd::LocalEnded),
            Ok(count) => {
                if peer.write_all(&buffer[..count]).and_then(|_| peer.flush()).is_err() {
                    return shared.finish(TunnelEnd::PeerError);
                }
                shared.counters.to_peer.fetch_add(count as u64, Ordering::Relaxed);
            }
            Err(error) if is_retry(&error) => continue,
            Err(_) => return shared.finish(TunnelEnd::LocalError),
        }
    }
}

fn set_buffer(socket: &UnixStream, option: libc::c_int) -> io::Result<()> {
    let value = SOCKET_BUFFER_BYTES;
    // SAFETY: a valid descriptor and a pointer to a c_int of the size given.
    let result = unsafe {
        libc::setsockopt(
            socket.as_raw_fd(),
            libc::SOL_SOCKET,
            option,
            &value as *const libc::c_int as *const libc::c_void,
            std::mem::size_of::<libc::c_int>() as libc::socklen_t,
        )
    };
    if result == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

/// The running tunnel. Closing (or dropping) it ends both directions.
pub(crate) struct TunnelHandle {
    shared: Arc<Shared>,
    threads: Vec<JoinHandle<()>>,
}

impl TunnelHandle {
    #[cfg(test)]
    pub(crate) fn end_reason(&self) -> TunnelEnd {
        TunnelEnd::from_u8(self.shared.end.load(Ordering::SeqCst))
    }

    #[cfg(test)]
    pub(crate) fn totals(&self) -> (u64, u64) {
        (
            self.shared.counters.to_peer.load(Ordering::Relaxed),
            self.shared.counters.from_peer.load(Ordering::Relaxed),
        )
    }

    #[cfg(test)]
    pub(crate) fn finished(&self) -> bool {
        self.shared.live_threads.load(Ordering::SeqCst) == 0
    }
}

impl ChannelHandle for TunnelHandle {
    fn purpose_kind(&self) -> super::ChannelPurposeKind {
        super::ChannelPurposeKind::PortForward
    }

    fn close(&mut self) {
        self.shared.finish(TunnelEnd::Closed);
        for thread in self.threads.drain(..) {
            let _ = thread.join();
        }
    }
}

impl Drop for TunnelHandle {
    fn drop(&mut self) {
        // The threads exit on their own once the transports are shut down.
        self.shared.finish(TunnelEnd::Closed);
    }
}

fn internal(detail: &str) -> ChannelError {
    ChannelError::with_detail(ChannelErrorCode::Internal, detail)
}

/// Switch an established port-forward channel to the pump. Returns the handle
/// and the local end of the byte pipe (the caller owns it).
pub(crate) fn start(channel: EstablishedChannel) -> Result<(TunnelHandle, UnixStream), ChannelError> {
    let (parts, slot) = channel
        .into_port_forward_raw()
        .map_err(|_| internal("raw hand-off"))?;
    let (owner_end, pump_end) = UnixStream::pair().map_err(|_| internal("socketpair"))?;
    for end in [&owner_end, &pump_end] {
        set_buffer(end, libc::SO_SNDBUF).map_err(|_| internal("socket buffer"))?;
        set_buffer(end, libc::SO_RCVBUF).map_err(|_| internal("socket buffer"))?;
    }
    pump_end
        .set_read_timeout(Some(POLL_SLICE))
        .map_err(|_| internal("socket timeout"))?;

    let residual = parts.residual;
    let peer = parts.stream;
    peer.set_read_timeout(Some(POLL_SLICE)).map_err(|_| internal("transport timeout"))?;
    peer.set_write_timeout(Some(PEER_WRITE_STALL)).map_err(|_| internal("transport timeout"))?;
    let peer_read = peer.try_clone().map_err(|_| internal("transport clone"))?;
    let peer_write = peer.try_clone().map_err(|_| internal("transport clone"))?;
    let local_read = pump_end.try_clone().map_err(|_| internal("socket clone"))?;
    let local_write = pump_end.try_clone().map_err(|_| internal("socket clone"))?;

    let shared = Arc::new(Shared {
        stop: AtomicBool::new(false),
        end: AtomicU8::new(TunnelEnd::Running as u8),
        peer_control: Mutex::new(peer),
        local_control: pump_end,
        live_threads: AtomicUsize::new(2),
        slot: Mutex::new(Some(slot)),
        counters: Counters::default(),
    });

    let down = {
        let shared = Arc::clone(&shared);
        thread::Builder::new().name("rd-tunnel-down".to_string()).spawn(move || {
            let outcome = catch_unwind(AssertUnwindSafe(|| pump_down(&shared, peer_read, local_write, residual)));
            if outcome.is_err() {
                shared.finish(TunnelEnd::PeerError);
            }
            shared.thread_done();
        })
    };
    let down = match down {
        Ok(handle) => handle,
        Err(_) => {
            // Neither thread runs: shut down and let the slot go with `shared`.
            shared.finish(TunnelEnd::PeerError);
            return Err(internal("pump thread"));
        }
    };
    let up = {
        let shared = Arc::clone(&shared);
        thread::Builder::new().name("rd-tunnel-up".to_string()).spawn(move || {
            let outcome = catch_unwind(AssertUnwindSafe(|| pump_up(&shared, local_read, peer_write)));
            if outcome.is_err() {
                shared.finish(TunnelEnd::LocalError);
            }
            shared.thread_done();
        })
    };
    let up = match up {
        Ok(handle) => handle,
        Err(_) => {
            // The down thread is running: stop it, wait for it, report.
            shared.finish(TunnelEnd::PeerError);
            let _ = down.join();
            // `thread_done` of the missing thread never runs.
            if let Ok(mut slot) = shared.slot.lock() {
                slot.take();
            }
            return Err(internal("pump thread"));
        }
    };
    Ok((TunnelHandle { shared, threads: vec![down, up] }, owner_end))
}

/// The consumer `rustdesk_port_forward_open_v1` uses: it makes the offered
/// purpose real (`implementedMask` bit 0).
pub(crate) fn port_forward_consumer(
    channel: EstablishedChannel,
    _context: &OpenContext,
) -> Result<ConsumerOutput, ChannelError> {
    let (handle, owner_end) = start(channel)?;
    Ok(ConsumerOutput { handle: Box::new(handle), fd: owner_end.into_raw_fd() })
}
