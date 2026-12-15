//! Bounded synchronous byte view over RustDesk's binary WebSocket messages.
//! WS carries payloads without BytesCodec headers. This adapter adds/removes
//! only those internal headers so encryption and session code stay shared.
use crate::{net, protocol::wire};
use futures_util::{SinkExt, StreamExt};
use std::borrow::Cow;
use std::collections::VecDeque;
use std::io::{self, Read, Write};
use std::net::{Shutdown, SocketAddr};
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    mpsc as sync_mpsc, Arc, Condvar, Mutex,
};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};
use tokio::sync::mpsc;
use tokio_tungstenite::{
    client_async_tls_with_config,
    tungstenite::{self, client::IntoClientRequest, protocol::WebSocketConfig, Message},
};
const INBOUND_LIMIT: usize = 32 * 1024 * 1024;
const WRITE_CHUNK: usize = 32 * 1024;
const SLICE: Duration = Duration::from_millis(20);

/// URI schemes are case insensitive. Server-advertised relay URLs bypass the
/// ArkTS/NAPI normalizers, so every Rust transport selection uses this rule.
pub(crate) fn is_websocket_endpoint(value: &str) -> bool {
    value
        .get(..5)
        .is_some_and(|scheme| scheme.eq_ignore_ascii_case("ws://"))
        || value
            .get(..6)
            .is_some_and(|scheme| scheme.eq_ignore_ascii_case("wss://"))
}

pub(crate) fn normalized_websocket_scheme(value: &str) -> Option<Cow<'_, str>> {
    let (length, scheme) = if value
        .get(..5)
        .is_some_and(|s| s.eq_ignore_ascii_case("ws://"))
    {
        (5, "ws://")
    } else if value
        .get(..6)
        .is_some_and(|s| s.eq_ignore_ascii_case("wss://"))
    {
        (6, "wss://")
    } else {
        return None;
    };
    Some(if value.starts_with(scheme) {
        Cow::Borrowed(value)
    } else {
        Cow::Owned(format!("{}{}", scheme, &value[length..]))
    })
}
#[derive(Clone)]
struct Failure {
    kind: io::ErrorKind,
    message: String,
}
impl Failure {
    fn of(e: &io::Error) -> Self {
        Self {
            kind: e.kind(),
            message: e.to_string(),
        }
    }
    fn error(&self) -> io::Error {
        io::Error::new(self.kind, self.message.clone())
    }
}
struct Incoming {
    frames: VecDeque<Vec<u8>>,
    offset: usize,
    bytes: usize,
    ended: bool,
    error: Option<Failure>,
}
struct Shared {
    incoming: Mutex<Incoming>,
    readable: Condvar,
    stop: AtomicBool,
    received: AtomicU64,
    sent: AtomicU64,
    epoch: Option<u64>,
}
impl Shared {
    fn cancelled(&self) -> bool {
        self.stop.load(Ordering::Acquire) || self.epoch.is_some_and(crate::connect_cancelled)
    }
    fn check(&self) -> io::Result<()> {
        if self.cancelled() {
            Err(io::Error::new(
                io::ErrorKind::Interrupted,
                "WebSocket operation cancelled",
            ))
        } else {
            Ok(())
        }
    }
    fn finish(&self, error: Option<Failure>) {
        if let Ok(mut incoming) = self.incoming.lock() {
            incoming.ended = true;
            incoming.error = error;
        }
        self.readable.notify_all();
    }
}
enum Command {
    Bytes(Vec<u8>),
    Flush(sync_mpsc::SyncSender<Result<(), Failure>>),
}
struct Owner {
    shared: Arc<Shared>,
    outbound: mpsc::Sender<Command>,
    worker: Mutex<Option<JoinHandle<()>>>,
    local: SocketAddr,
    peer: SocketAddr,
}
impl Drop for Owner {
    fn drop(&mut self) {
        self.shared.stop.store(true, Ordering::Release);
        self.shared.readable.notify_all();
        if let Ok(mut worker) = self.worker.lock() {
            if let Some(worker) = worker.take() {
                let _ = worker.join();
            }
        }
    }
}
#[derive(Clone, Copy, Default)]
struct Timeouts {
    read: Option<Duration>,
    write: Option<Duration>,
}
pub struct WsPeerStream {
    owner: Arc<Owner>,
    timeouts: Mutex<Timeouts>,
}
fn invalid(message: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, message)
}
fn ws_error(e: tungstenite::Error) -> io::Error {
    // Do not include URLs, authorization headers or arbitrary response bodies.
    match e {
        tungstenite::Error::Tls(_) => io::Error::new(
            io::ErrorKind::PermissionDenied,
            "WebSocket TLS or certificate validation failed",
        ),
        tungstenite::Error::Http(response) => io::Error::new(
            io::ErrorKind::ConnectionRefused,
            format!(
                "WebSocket upgrade refused (HTTP {})",
                response.status().as_u16()
            ),
        ),
        tungstenite::Error::Io(error) => {
            if error
                .get_ref()
                .is_some_and(|cause| cause.is::<rustls::Error>())
            {
                io::Error::new(
                    io::ErrorKind::PermissionDenied,
                    "WebSocket TLS or certificate validation failed",
                )
            } else {
                io::Error::new(error.kind(), "WebSocket socket I/O failed")
            }
        }
        tungstenite::Error::Capacity(_) => io::Error::new(
            io::ErrorKind::InvalidData,
            "WebSocket message exceeds allowed size",
        ),
        _ => io::Error::new(io::ErrorKind::InvalidData, "WebSocket protocol failed"),
    }
}
impl WsPeerStream {
    pub(crate) fn read_ready(&self) -> io::Result<bool> {
        let state = &self.owner.shared;
        state.check()?;
        let incoming = state.incoming.lock().map_err(|_| io::Error::other("WebSocket receive state poisoned"))?;
        Ok(incoming.bytes != 0 || incoming.ended)
    }


    pub fn connect(url: &str, timeout: Duration, epoch: Option<u64>) -> io::Result<Self> {
        Self::connect_with_tls(url, timeout, epoch, None)
    }

    fn connect_with_tls(
        url: &str,
        timeout: Duration,
        epoch: Option<u64>,
        connector: Option<tokio_tungstenite::Connector>,
    ) -> io::Result<Self> {
        if timeout.is_zero() {
            return Err(invalid("WebSocket timeout must be positive"));
        }
        if url.len() > 2048
            || url.contains(['?', '#', '\\'])
            || url.chars().any(char::is_whitespace)
        {
            return Err(invalid(
                "WebSocket endpoint cannot contain credentials, query or fragments",
            ));
        }
        let canonical = normalized_websocket_scheme(url)
            .ok_or_else(|| invalid("WebSocket endpoint requires ws/wss"))?;
        let url = canonical.as_ref();
        let deadline = Instant::now()
            .checked_add(timeout)
            .ok_or_else(|| invalid("WebSocket timeout overflow"))?;
        let request = url
            .into_client_request()
            .map_err(|_| invalid("invalid WebSocket URL"))?;
        let uri = request.uri();
        if !matches!(uri.scheme_str(), Some("ws" | "wss"))
            || uri.authority().is_none_or(|v| v.as_str().contains('@'))
        {
            return Err(invalid(
                "WebSocket URL requires ws/wss and no embedded credentials",
            ));
        }
        let host = uri
            .host()
            .ok_or_else(|| invalid("WebSocket host missing"))?
            .trim_matches(['[', ']']);
        let port = uri
            .port_u16()
            .unwrap_or(if uri.scheme_str() == Some("wss") {
                443
            } else {
                80
            });
        let socket = match epoch {
            Some(epoch) => {
                net::connect_tcp_host_cancellable(host, port, "websocket", timeout, epoch)?
            }
            None => net::connect_tcp_host(host, port, "websocket", timeout)?,
        };
        let local = socket.local_addr()?;
        let peer = socket.peer_addr()?;
        socket.set_nonblocking(true)?;
        let shared = Arc::new(Shared {
            incoming: Mutex::new(Incoming {
                frames: VecDeque::new(),
                offset: 0,
                bytes: 0,
                ended: false,
                error: None,
            }),
            readable: Condvar::new(),
            stop: AtomicBool::new(false),
            received: AtomicU64::new(0),
            sent: AtomicU64::new(0),
            epoch,
        });
        let (outbound, receiver) = mpsc::channel(16);
        let (ready_tx, ready_rx) = sync_mpsc::sync_channel(1);
        let state = Arc::clone(&shared);
        let worker = thread::Builder::new()
            .name("rustdesk-websocket".into())
            .spawn(move || {
                let result = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .map_err(io::Error::other)
                    .and_then(|runtime| {
                        runtime.block_on(async {
                            let guard = async {
                                loop {
                                    state.check()?;
                                    tokio::time::sleep(SLICE).await;
                                }
                                #[allow(unreachable_code)]
                                Ok::<(), io::Error>(())
                            };
                            let io = async {
                                let socket = tokio::net::TcpStream::from_std(socket)?;
                                let config = WebSocketConfig::default()
                                    .max_frame_size(Some(wire::MAX_FRAME_SIZE))
                                    .max_message_size(Some(wire::MAX_FRAME_SIZE));
                                let remaining = deadline
                                    .checked_duration_since(Instant::now())
                                    .ok_or_else(|| {
                                        io::Error::new(
                                            io::ErrorKind::TimedOut,
                                            "WebSocket connection deadline exceeded",
                                        )
                                    })?;
                                let (stream, _) = tokio::time::timeout(
                                    remaining,
                                    client_async_tls_with_config(
                                        request,
                                        socket,
                                        Some(config),
                                        connector,
                                    ),
                                )
                                .await
                                .map_err(|_| {
                                    io::Error::new(
                                        io::ErrorKind::TimedOut,
                                        "WebSocket TLS/upgrade deadline exceeded",
                                    )
                                })?
                                .map_err(ws_error)?;
                                ready_tx.send(Ok(())).map_err(|_| {
                                    io::Error::new(
                                        io::ErrorKind::Interrupted,
                                        "WebSocket owner cancelled",
                                    )
                                })?;
                                run_stream(stream, receiver, Arc::clone(&state)).await
                            };
                            tokio::select! { result = io => result, result = guard => result }
                        })
                    });
                match result {
                    Ok(()) => state.finish(None),
                    Err(error) => {
                        let failure = Failure::of(&error);
                        let _ = ready_tx.try_send(Err(failure.clone()));
                        state.finish(Some(failure));
                    }
                }
            })?;
        match ready_rx.recv_timeout(
            deadline
                .saturating_duration_since(Instant::now())
                .saturating_add(Duration::from_millis(100)),
        ) {
            Ok(Ok(())) if !shared.cancelled() => Ok(Self {
                owner: Arc::new(Owner {
                    shared,
                    outbound,
                    worker: Mutex::new(Some(worker)),
                    local,
                    peer,
                }),
                timeouts: Mutex::new(Timeouts::default()),
            }),
            Ok(Ok(())) => {
                shared.stop.store(true, Ordering::Release);
                let _ = worker.join();
                Err(io::Error::new(
                    io::ErrorKind::Interrupted,
                    "WebSocket operation cancelled",
                ))
            }
            result => {
                shared.stop.store(true, Ordering::Release);
                let _ = worker.join();
                Err(match result {
                    Ok(Err(error)) => error.error(),
                    _ => io::Error::new(
                        io::ErrorKind::TimedOut,
                        "WebSocket connection did not complete",
                    ),
                })
            }
        }
    }
    pub fn try_clone(&self) -> io::Result<Self> {
        Ok(Self {
            owner: Arc::clone(&self.owner),
            timeouts: Mutex::new(
                *self
                    .timeouts
                    .lock()
                    .map_err(|_| io::Error::other("WebSocket timeouts poisoned"))?,
            ),
        })
    }
    pub fn local_addr(&self) -> io::Result<SocketAddr> {
        Ok(self.owner.local)
    }
    pub fn peer_addr(&self) -> io::Result<SocketAddr> {
        Ok(self.owner.peer)
    }
    pub fn set_read_timeout(&self, timeout: Option<Duration>) -> io::Result<()> {
        validate_timeout(timeout)?;
        self.timeouts
            .lock()
            .map_err(|_| io::Error::other("WebSocket timeouts poisoned"))?
            .read = timeout;
        Ok(())
    }
    pub fn set_write_timeout(&self, timeout: Option<Duration>) -> io::Result<()> {
        validate_timeout(timeout)?;
        self.timeouts
            .lock()
            .map_err(|_| io::Error::other("WebSocket timeouts poisoned"))?
            .write = timeout;
        Ok(())
    }
    pub fn read_timeout(&self) -> io::Result<Option<Duration>> {
        Ok(self
            .timeouts
            .lock()
            .map_err(|_| io::Error::other("WebSocket timeouts poisoned"))?
            .read)
    }
    pub fn write_timeout(&self) -> io::Result<Option<Duration>> {
        Ok(self
            .timeouts
            .lock()
            .map_err(|_| io::Error::other("WebSocket timeouts poisoned"))?
            .write)
    }
    pub fn shutdown(&self, _how: Shutdown) -> io::Result<()> {
        self.owner.shared.stop.store(true, Ordering::Release);
        self.owner.shared.readable.notify_all();
        Ok(())
    }
    pub fn traffic_snapshot(&self) -> (u64, u64, u32) {
        (
            self.owner.shared.received.load(Ordering::Relaxed),
            self.owner.shared.sent.load(Ordering::Relaxed),
            3,
        )
    }
    fn enqueue(&self, command: Command, deadline: Option<Instant>) -> io::Result<()> {
        let mut pending = command;
        loop {
            self.owner.shared.check()?;
            match self.owner.outbound.try_send(pending) {
                Ok(()) => return Ok(()),
                Err(mpsc::error::TrySendError::Closed(_)) => {
                    return Err(io::Error::new(
                        io::ErrorKind::BrokenPipe,
                        "WebSocket worker ended",
                    ))
                }
                Err(mpsc::error::TrySendError::Full(command)) => pending = command,
            }
            if deadline.is_some_and(|v| Instant::now() >= v) {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "WebSocket write deadline exceeded",
                ));
            }
            thread::sleep(Duration::from_millis(2));
        }
    }
}
fn validate_timeout(timeout: Option<Duration>) -> io::Result<()> {
    if timeout.is_some_and(|t| t.is_zero()) {
        Err(invalid("zero WebSocket timeout"))
    } else {
        Ok(())
    }
}
impl Read for WsPeerStream {
    fn read(&mut self, output: &mut [u8]) -> io::Result<usize> {
        if output.is_empty() {
            return Ok(0);
        }
        let deadline = self
            .read_timeout()?
            .and_then(|d| Instant::now().checked_add(d));
        let state = &self.owner.shared;
        let mut incoming = state
            .incoming
            .lock()
            .map_err(|_| io::Error::other("WebSocket receive state poisoned"))?;
        loop {
            state.check()?;
            if let Some(front) = incoming.frames.front() {
                let count = output.len().min(front.len() - incoming.offset);
                output[..count].copy_from_slice(&front[incoming.offset..incoming.offset + count]);
                incoming.offset += count;
                incoming.bytes -= count;
                if incoming
                    .frames
                    .front()
                    .is_some_and(|v| incoming.offset == v.len())
                {
                    incoming.frames.pop_front();
                    incoming.offset = 0;
                }
                return Ok(count);
            }
            if incoming.ended {
                return match &incoming.error {
                    Some(error) => Err(error.error()),
                    None => Ok(0),
                };
            }
            let wait = match deadline {
                Some(deadline) => deadline
                    .checked_duration_since(Instant::now())
                    .ok_or_else(|| {
                        io::Error::new(io::ErrorKind::TimedOut, "WebSocket read deadline exceeded")
                    })?
                    .min(SLICE),
                None => SLICE,
            };
            incoming = state
                .readable
                .wait_timeout(incoming, wait)
                .map_err(|_| io::Error::other("WebSocket receive state poisoned"))?
                .0;
        }
    }
}
impl Write for WsPeerStream {
    fn write(&mut self, input: &[u8]) -> io::Result<usize> {
        if input.is_empty() {
            return Ok(0);
        }
        let count = input.len().min(WRITE_CHUNK);
        let deadline = self
            .write_timeout()?
            .and_then(|d| Instant::now().checked_add(d));
        self.enqueue(Command::Bytes(input[..count].to_vec()), deadline)?;
        Ok(count)
    }
    fn flush(&mut self) -> io::Result<()> {
        let deadline = Instant::now()
            .checked_add(self.write_timeout()?.unwrap_or(Duration::from_secs(30)))
            .ok_or_else(|| invalid("WebSocket timeout overflow"))?;
        let (tx, rx) = sync_mpsc::sync_channel(1);
        self.enqueue(Command::Flush(tx), Some(deadline))?;
        loop {
            self.owner.shared.check()?;
            let remaining = deadline
                .checked_duration_since(Instant::now())
                .ok_or_else(|| {
                    io::Error::new(io::ErrorKind::TimedOut, "WebSocket flush deadline exceeded")
                })?;
            match rx.recv_timeout(remaining.min(SLICE)) {
                Ok(result) => return result.map_err(|e| e.error()),
                Err(sync_mpsc::RecvTimeoutError::Timeout) => {}
                Err(_) => {
                    return Err(io::Error::new(
                        io::ErrorKind::BrokenPipe,
                        "WebSocket flush cancelled",
                    ))
                }
            }
        }
    }
}
async fn run_stream<S>(
    stream: tokio_tungstenite::WebSocketStream<S>,
    mut outbound: mpsc::Receiver<Command>,
    shared: Arc<Shared>,
) -> io::Result<()>
where
    S: tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin,
{
    let (mut sink, mut source) = stream.split();
    // Poll both directions independently. A large clipboard/file write can be
    // flow-controlled while the peer is sending video; awaiting that write in
    // the receive select arm would deadlock both peers' TCP windows.
    let receive = async {
        loop {
            shared.check()?;
            let can_receive = shared
                .incoming
                .lock()
                .map_err(|_| io::Error::other("WebSocket receive state poisoned"))?
                .bytes
                <= INBOUND_LIMIT - wire::MAX_FRAME_SIZE - 4;
            if !can_receive {
                tokio::time::sleep(SLICE).await;
                continue;
            }
            match source.next().await {
                Some(Ok(Message::Binary(payload))) => {
                    let mut frame = Vec::new();
                    wire::write_frame(&mut frame, &payload)?;
                    {
                        let mut incoming = shared
                            .incoming
                            .lock()
                            .map_err(|_| io::Error::other("WebSocket receive state poisoned"))?;
                        incoming.bytes += frame.len();
                        incoming.frames.push_back(frame);
                    }
                    shared
                        .received
                        .fetch_add(payload.len() as u64, Ordering::Relaxed);
                    shared.readable.notify_all();
                }
                Some(Ok(Message::Close(_))) | None => return Ok(()),
                Some(Ok(Message::Text(_))) => {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "RustDesk WebSocket requires binary messages",
                    ))
                }
                Some(Ok(_)) => {}
                Some(Err(error)) => return Err(ws_error(error)),
            }
        }
    };
    let send = async {
        let mut bytes = Vec::new();
        let mut ping = tokio::time::interval(Duration::from_secs(30));
        ping.tick().await;
        loop {
            tokio::select! {
                command = outbound.recv() => match command {
                    Some(Command::Bytes(part)) => {
                        bytes.extend_from_slice(&part);
                        if bytes.len() > wire::MAX_FRAME_SIZE + 4 { return Err(io::Error::new(io::ErrorKind::InvalidData, "WebSocket outbound frame exceeds limit")); }
                        loop {
                            let Some(first) = bytes.first() else { break; }; let header_len = ((first & 3) + 1) as usize;
                            if bytes.len() < header_len { break; } let mut header = [0u8; 4]; header[..header_len].copy_from_slice(&bytes[..header_len]);
                            let len = (u32::from_le_bytes(header) >> 2) as usize;
                            if len > wire::MAX_FRAME_SIZE { return Err(io::Error::new(io::ErrorKind::InvalidData, "WebSocket outbound frame exceeds limit")); }
                            if bytes.len() < len + header_len { break; }
                            sink.send(Message::Binary(bytes[header_len..header_len + len].to_vec().into())).await.map_err(ws_error)?;
                            shared.sent.fetch_add(len as u64, Ordering::Relaxed); bytes.drain(..header_len + len);
                        }
                    },
                    Some(Command::Flush(ack)) => {
                        if !bytes.is_empty() { let error = io::Error::new(io::ErrorKind::InvalidData, "incomplete RustDesk frame at WebSocket flush"); let _ = ack.send(Err(Failure::of(&error))); return Err(error); }
                        match sink.flush().await.map_err(ws_error) { Ok(()) => { let _ = ack.send(Ok(())); }, Err(error) => { let _ = ack.send(Err(Failure::of(&error))); return Err(error); } }
                    },
                    None => return Ok(()),
                },
                _ = ping.tick() => { sink.send(Message::Ping(Vec::new().into())).await.map_err(ws_error)?; }
            }
        }
    };
    tokio::select! { result = receive => result, result = send => result }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;
    fn fixture<F>(run: F) -> (String, JoinHandle<()>)
    where
        F: FnOnce(tungstenite::WebSocket<std::net::TcpStream>) + Send + 'static,
    {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let worker = thread::spawn(move || {
            let (socket, _) = listener.accept().unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(3)))
                .unwrap();
            socket
                .set_write_timeout(Some(Duration::from_secs(3)))
                .unwrap();
            run(tungstenite::accept(socket).unwrap());
        });
        (format!("ws://{address}/ws/relay"), worker)
    }
    #[test]
    fn websocket_scheme_is_case_insensitive_and_path_identity_is_preserved() {
        for scheme in ["ws://", "WS://", "Ws://", "wss://", "WSS://", "wSs://"] {
            let url = format!("{scheme}relay.example/Case/Sensitive");
            assert!(is_websocket_endpoint(&url));
            let normalized = normalized_websocket_scheme(&url).unwrap();
            assert!(normalized.ends_with("/Case/Sensitive"));
            assert_ne!(
                normalized,
                normalized_websocket_scheme(&url.replace("Sensitive", "sensitive")).unwrap()
            );
        }
        assert!(!is_websocket_endpoint("https://relay.example/ws"));
        assert_eq!(
            normalized_websocket_scheme("WS://relay.example/Relay"),
            normalized_websocket_scheme("ws://relay.example/Relay")
        );
    }
    #[test]
    fn websocket_binary_messages_translate_without_tcp_headers() {
        let (url, server) = fixture(|mut ws| {
            assert_eq!(ws.read().unwrap().into_data().as_ref(), b"request");
            ws.send(Message::Binary(b"response".to_vec().into()))
                .unwrap();
        });
        let mut stream = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        assert!(!stream.read_ready().unwrap());
        wire::write_frame(&mut stream, b"request").unwrap();
        let deadline = Instant::now() + Duration::from_secs(2);
        while !stream.read_ready().unwrap() {
            assert!(Instant::now() < deadline, "WebSocket response was never reported readable");
            thread::sleep(Duration::from_millis(1));
        }
        assert_eq!(wire::read_frame(&mut stream).unwrap(), b"response");
        server.join().unwrap();
    }
    #[test]
    fn full_duplex_backpressure_never_blocks_the_receive_future() {
        let (start_tx, start_rx) = sync_mpsc::sync_channel::<()>(1);
        let (done_tx, done_rx) = sync_mpsc::sync_channel::<()>(1);
        let (url, server) = fixture(move |mut ws| {
            ws.get_mut()
                .set_read_timeout(Some(Duration::from_secs(8)))
                .unwrap();
            ws.get_mut()
                .set_write_timeout(Some(Duration::from_secs(8)))
                .unwrap();
            start_rx.recv_timeout(Duration::from_secs(2)).unwrap();
            ws.send(Message::Binary(vec![0x44; wire::MAX_FRAME_SIZE].into()))
                .unwrap();
            let request = ws.read().unwrap().into_data();
            assert_eq!(request.len(), wire::MAX_FRAME_SIZE);
            assert!(request.iter().all(|byte| *byte == 0x33));
            done_rx.recv_timeout(Duration::from_secs(2)).unwrap();
        });
        let mut reader = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        reader
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let mut writer = reader.try_clone().unwrap();
        writer
            .set_write_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let send = thread::spawn(move || {
            wire::write_frame(&mut writer, &vec![0x33; wire::MAX_FRAME_SIZE])
        });
        // Fill the send window while the server deliberately does not read it.
        thread::sleep(Duration::from_millis(100));
        start_tx.send(()).unwrap();
        let response = wire::read_frame(&mut reader).unwrap();
        assert_eq!(response.len(), wire::MAX_FRAME_SIZE);
        assert!(response.iter().all(|byte| *byte == 0x44));
        send.join().unwrap().unwrap();
        done_tx.send(()).unwrap();
        server.join().unwrap();
        assert_eq!(
            reader.traffic_snapshot(),
            (wire::MAX_FRAME_SIZE as u64, wire::MAX_FRAME_SIZE as u64, 3)
        );
    }
    #[test]
    fn large_binary_frames_survive_queue_chunking_and_partial_reads() {
        let payload = vec![0x63; 512 * 1024];
        let expected = payload.clone();
        let (url, server) = fixture(move |mut ws| {
            let data = ws.read().unwrap().into_data();
            assert_eq!(data.as_ref(), expected);
            ws.send(Message::Binary(data)).unwrap();
        });
        let mut stream = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        wire::write_frame(&mut stream, &payload).unwrap();
        assert_eq!(wire::read_frame(&mut stream).unwrap(), payload);
        server.join().unwrap();
    }
    #[test]
    fn idle_reader_does_not_block_a_cloned_input_writer() {
        let (url, server) = fixture(|mut ws| {
            ws.send(Message::Ping(b"keepalive".to_vec().into()))
                .unwrap();
            loop {
                let message = ws.read().unwrap();
                if let Message::Binary(data) = message {
                    assert_eq!(data.as_ref(), b"input");
                    break;
                }
            }
            ws.send(Message::Binary(b"video".to_vec().into())).unwrap();
        });
        let mut reader = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        reader
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        let mut writer = reader.try_clone().unwrap();
        let input = thread::spawn(move || {
            thread::sleep(Duration::from_millis(80));
            wire::write_frame(&mut writer, b"input").unwrap();
        });
        assert_eq!(wire::read_frame(&mut reader).unwrap(), b"video");
        input.join().unwrap();
        server.join().unwrap();
    }
    #[test]
    fn shutdown_wakes_a_blocked_reader() {
        let (url, server) = fixture(|_ws| thread::sleep(Duration::from_millis(250)));
        let mut stream = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        let owner = stream.try_clone().unwrap();
        let reader = thread::spawn(move || {
            let mut byte = [0];
            stream.read(&mut byte).unwrap_err().kind()
        });
        thread::sleep(Duration::from_millis(20));
        let start = Instant::now();
        owner.shutdown(Shutdown::Both).unwrap();
        assert_eq!(reader.join().unwrap(), io::ErrorKind::Interrupted);
        assert!(start.elapsed() < Duration::from_millis(200));
        server.join().unwrap();
    }
    #[test]
    fn text_frames_are_rejected_as_protocol_errors() {
        let (url, server) =
            fixture(|mut ws| ws.send(Message::Text("portal error".into())).unwrap());
        let mut stream = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        assert_eq!(
            wire::read_frame(&mut stream).unwrap_err().kind(),
            io::ErrorKind::InvalidData
        );
        server.join().unwrap();
    }
    #[test]
    fn incomplete_internal_frame_never_reports_successful_flush() {
        let (url, server) = fixture(|_ws| thread::sleep(Duration::from_millis(100)));
        let mut stream = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        stream.write_all(&[40]).unwrap();
        assert_eq!(
            stream.flush().unwrap_err().kind(),
            io::ErrorKind::InvalidData
        );
        server.join().unwrap();
    }
    #[test]
    fn websocket_upgrade_timeout_is_bounded() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (_socket, _) = listener.accept().unwrap();
            thread::sleep(Duration::from_millis(250));
        });
        let start = Instant::now();
        let error = match WsPeerStream::connect(
            &format!("ws://{address}/"),
            Duration::from_millis(70),
            None,
        ) {
            Ok(_) => panic!("unexpected handshake"),
            Err(e) => e,
        };
        assert_eq!(error.kind(), io::ErrorKind::TimedOut);
        assert!(start.elapsed() < Duration::from_millis(220));
        server.join().unwrap();
    }
    #[test]
    fn credentials_in_websocket_url_are_rejected_before_connect() {
        assert!(WsPeerStream::connect(
            "ws://name:password@127.0.0.1:1/",
            Duration::from_millis(50),
            None
        )
        .is_err());
    }
    #[test]
    fn wss_verifies_certificate_and_hostname_without_insecure_fallback() {
        use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
        use std::process::Command;
        let directory = std::env::temp_dir().join(format!(
            "rd-wss-fixture-{}-{}",
            std::process::id(),
            rand::random::<u64>()
        ));
        std::fs::create_dir(&directory).unwrap();
        struct Cleanup(std::path::PathBuf);
        impl Drop for Cleanup {
            fn drop(&mut self) {
                let _ = std::fs::remove_dir_all(&self.0);
            }
        }
        let _cleanup = Cleanup(directory.clone());
        std::fs::write(directory.join("extensions.cnf"), "basicConstraints=critical,CA:FALSE\nsubjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\nkeyUsage=digitalSignature,keyEncipherment\n").unwrap();
        for args in [
            vec![
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-keyout",
                "ca-key.pem",
                "-out",
                "ca.pem",
                "-days",
                "1",
                "-subj",
                "/CN=Fixture CA",
            ],
            vec![
                "req",
                "-new",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-keyout",
                "key.pem",
                "-out",
                "leaf.csr",
                "-subj",
                "/CN=localhost",
            ],
            vec![
                "x509",
                "-req",
                "-in",
                "leaf.csr",
                "-CA",
                "ca.pem",
                "-CAkey",
                "ca-key.pem",
                "-CAcreateserial",
                "-days",
                "1",
                "-extfile",
                "extensions.cnf",
                "-out",
                "cert.pem",
            ],
            vec![
                "x509", "-in", "cert.pem", "-outform", "DER", "-out", "cert.der",
            ],
            vec!["x509", "-in", "ca.pem", "-outform", "DER", "-out", "ca.der"],
            vec![
                "pkcs8", "-topk8", "-nocrypt", "-in", "key.pem", "-outform", "DER", "-out",
                "key.der",
            ],
        ] {
            let output = Command::new("openssl")
                .args(args)
                .current_dir(&directory)
                .output()
                .unwrap();
            assert!(
                output.status.success(),
                "ephemeral certificate generation failed"
            );
        }
        let cert = CertificateDer::from(std::fs::read(directory.join("cert.der")).unwrap());
        let key = std::fs::read(directory.join("key.der")).unwrap();
        for mode in ["untrusted", "hostname_mismatch", "trusted"] {
            let config = rustls::ServerConfig::builder()
                .with_no_client_auth()
                .with_single_cert(
                    vec![cert.clone()],
                    PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key.clone())),
                )
                .unwrap();
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let port = listener.local_addr().unwrap().port();
            let server = thread::spawn(move || {
                let (socket, _) = listener.accept().unwrap();
                socket
                    .set_read_timeout(Some(Duration::from_secs(3)))
                    .unwrap();
                let tls = rustls::StreamOwned::new(
                    rustls::ServerConnection::new(Arc::new(config)).unwrap(),
                    socket,
                );
                if let Ok(mut ws) = tungstenite::accept(tls) {
                    let message = ws.read().unwrap();
                    assert_eq!(message.into_data().as_ref(), b"encrypted request");
                    ws.send(Message::Binary(b"encrypted response".to_vec().into()))
                        .unwrap();
                }
            });
            let connector = if mode == "untrusted" {
                None
            } else {
                let mut roots = rustls::RootCertStore::empty();
                roots
                    .add(CertificateDer::from(
                        std::fs::read(directory.join("ca.der")).unwrap(),
                    ))
                    .unwrap();
                Some(tokio_tungstenite::Connector::Rustls(Arc::new(
                    rustls::ClientConfig::builder()
                        .with_root_certificates(roots)
                        .with_no_client_auth(),
                )))
            };
            let host = if mode == "hostname_mismatch" {
                "127.0.0.1"
            } else {
                "localhost"
            };
            let result = WsPeerStream::connect_with_tls(
                &format!("WsS://{host}:{port}/id"),
                Duration::from_secs(3),
                None,
                connector,
            );
            if mode == "trusted" {
                let mut stream = result.unwrap();
                stream
                    .set_read_timeout(Some(Duration::from_secs(2)))
                    .unwrap();
                wire::write_frame(&mut stream, b"encrypted request").unwrap();
                assert_eq!(
                    wire::read_frame(&mut stream).unwrap(),
                    b"encrypted response"
                );
            } else {
                let error = result.err().expect("invalid certificate must fail closed");
                assert_eq!(
                    error.kind(),
                    io::ErrorKind::PermissionDenied,
                    "{mode}: {error}"
                );
                assert!(error.to_string().contains("TLS"));
            }
            server.join().unwrap();
        }
    }
    #[test]
    fn fragmented_binary_message_and_control_ping_preserve_one_frame() {
        use tungstenite::protocol::frame::{
            coding::{Data, OpCode},
            Frame,
        };
        let (url, server) = fixture(|mut ws| {
            ws.send(Message::Frame(Frame::message(
                b"part-one".to_vec(),
                OpCode::Data(Data::Binary),
                false,
            )))
            .unwrap();
            ws.send(Message::Ping(b"ping".to_vec().into())).unwrap();
            ws.send(Message::Frame(Frame::message(
                b"-two".to_vec(),
                OpCode::Data(Data::Continue),
                true,
            )))
            .unwrap();
        });
        let mut stream = WsPeerStream::connect(&url, Duration::from_secs(2), None).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        assert_eq!(wire::read_frame(&mut stream).unwrap(), b"part-one-two");
        server.join().unwrap();
    }
}
