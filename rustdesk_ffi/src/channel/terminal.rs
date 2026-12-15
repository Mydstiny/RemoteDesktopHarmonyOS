// channel/terminal.rs — the native terminal (N-1): RustDesk's own shell channel.
//
// What arrives here is an `EstablishedChannel` of the Terminal purpose: encrypted, the peer's identity vouched for
// by the ID server and compared with the recorded one, and framed by a *strict* `CryptoChannel` (a skipped, replayed
// or unauthenticated frame ends the connection; there is no recovery). Those facts are checked again here, because
// shell input and an OS password travel over this channel and a wrong construction must not become a quiet
// downgrade:
//   * the outcome must be `verified`, the channel must be strict, and the peer must advertise `features.terminal`;
//   * nothing is sent (no OpenTerminal) before all of that holds.
//
// The loop (one thread owns the channel, so frames and nonces cannot interleave):
//
//   open:   OpenTerminal ─► wait for TerminalOpened (30 s, cancellable; TestDelay answered meanwhile)
//   run:    every 15 ms slice: send queued input (≤ 16 KiB per TerminalData, never compressed) and a debounced
//           resize, then read one frame: TerminalData ─► sink.output, TerminalClosed ─► ended(shell exited),
//           TestDelay ─► echoed, anything else ignored
//   close:  CloseTerminal (kills the process on the device) when the caller closes while the shell still runs
//
// Bounds (plan 4.8, P11; a hostile device must not be able to make us allocate without limit):
//   * a frame is at most 1 MiB (`TERMINAL_MAX_FRAME`);
//   * a compressed block expands to at most 4 MiB (`MAX_OUTPUT_BLOCK`) under a 4 MiB zstd window; more, or a corrupt
//     stream, ends the connection with `terminal_data_invalid` (the upstream's "failure returns empty" is NOT copied);
//   * input waits in a queue of at most 512 KiB (one send at most 256 KiB); beyond that `terminal_input_overflow`;
//   * a slow sink can accept a prefix of one decoded block. The remaining bytes wait before the next read,
//     in the same bounded block. Only the terminal worker may wait, outside the sink callback.
//
// Nothing the shell prints or the user types, no OS account and no peer text beyond a bounded notice is ever logged.

use super::registry::ChannelSlot;
use super::EstablishedChannel;
use crate::channel::error::{sanitize_text, ChannelError, ChannelErrorCode};
use crate::channel::login::classify_refusal;
use crate::channel_ffi::{ChannelHandle, ConsumerOutput, OpenContext};
use crate::crypto_channel::CryptoChannel;
use crate::protocol::message_proto::{
    CloseTerminal, Message, Message_oneof_union, Misc_oneof_union, OpenTerminal, ResizeTerminal,
    TerminalAction, TerminalAction_oneof_union, TerminalData, TerminalResponse_oneof_union,
};
use crate::channel::ChannelPurposeKind;
use protobuf::Message as ProtoMessage;
use std::collections::VecDeque;
use std::io::{self, Read};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

/// Largest frame the terminal channel accepts after the login.
pub(crate) const TERMINAL_MAX_FRAME: usize = 1024 * 1024;
/// A block of shell output (after decompression) never exceeds this.
pub(crate) const MAX_OUTPUT_BLOCK: usize = 4 * 1024 * 1024;
/// zstd window the decoder may allocate (2^22 = 4 MiB). A frame asking for more is refused.
pub(crate) const ZSTD_WINDOW_LOG_MAX: u32 = 22;
/// One `terminal_send` carries at most this many bytes (a large paste is 256 KiB).
pub(crate) const MAX_INPUT_SEND: usize = 256 * 1024;
/// Input waiting for the loop never exceeds this.
pub(crate) const MAX_INPUT_PENDING: usize = 512 * 1024;
/// Bytes per TerminalData message to the device.
const INPUT_CHUNK: usize = 16 * 1024;
/// Input sent per loop turn, so reading is never starved by a long paste.
const INPUT_PER_TURN: usize = 64 * 1024;
const READ_SLICE: Duration = Duration::from_millis(15);
const WRITE_TIMEOUT: Duration = Duration::from_secs(5);
const RESIZE_DEBOUNCE: Duration = Duration::from_millis(50);
/// The device answers OpenTerminal this fast or the open fails.
pub(crate) const OPEN_TIMEOUT: Duration = Duration::from_secs(30);
/// Notices from the device are shown, not trusted: cut to this many characters.
const NOTICE_CHARS: usize = 200;

// ---------------------------------------------------------------------------
// Sink and end
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TerminalEnd {
    /// The shell exited on the device (`TerminalClosed`).
    ShellExited { exit_code: i32 },
    /// The caller closed the terminal.
    Closed,
    /// The connection ended abnormally.
    Failed(ChannelError),
}

pub enum TerminalOutput {
    /// Bytes accepted at the head of this slice. Zero asks the worker to wait.
    Accepted(usize),
    Closed,
}

/// Where the loop delivers. Called only from the loop thread, one call at a time; never after `close` returned.
pub trait TerminalSink: Send + Sync {
    /// Shell output, already decompressed and bounded. This callback must return without waiting.
    fn output(&self, bytes: &[u8]) -> TerminalOutput;
    /// A `TerminalError` the device sent while the shell runs (bounded text).
    fn notice(&self, message: &str);
    /// Exactly once, last.
    fn ended(&self, end: &TerminalEnd);
}

// ---------------------------------------------------------------------------
// Bounded decoding
// ---------------------------------------------------------------------------

/// The bytes of one TerminalData block. A compressed block is expanded under a hard limit; a corrupt stream, a window
/// beyond the limit or an expansion past it is an error, never an empty result.
pub(crate) fn decode_output_block(data: &[u8], compressed: bool) -> Result<Vec<u8>, ChannelError> {
    let invalid = |detail: &str| ChannelError::with_detail(ChannelErrorCode::TerminalDataInvalid, detail);
    if !compressed {
        if data.len() > MAX_OUTPUT_BLOCK {
            return Err(invalid("output block too large"));
        }
        return Ok(data.to_vec());
    }
    let mut decoder =
        zstd::stream::read::Decoder::new(data).map_err(|_| invalid("compressed block"))?;
    decoder
        .window_log_max(ZSTD_WINDOW_LOG_MAX)
        .map_err(|_| invalid("compressed block window"))?;
    // The output is checked before every append, so it can never hold more than the limit however the stream is built;
    // the decoder is only ever asked for one small chunk at a time.
    let mut out: Vec<u8> = Vec::new();
    let mut chunk = vec![0u8; 64 * 1024];
    loop {
        let count = decoder.read(&mut chunk).map_err(|_| invalid("compressed block"))?;
        if count == 0 {
            return Ok(out);
        }
        if out.len() + count > MAX_OUTPUT_BLOCK {
            return Err(invalid("compressed block expands too far"));
        }
        out.extend_from_slice(&chunk[..count]);
    }
}

// ---------------------------------------------------------------------------
// Shared state between the handle and the loop
// ---------------------------------------------------------------------------

struct InputState {
    chunks: VecDeque<Vec<u8>>,
    bytes: usize,
    /// The latest requested size and when it was requested (debounced).
    resize: Option<(u32, u32, Instant)>,
    /// The loop is gone: no more input is accepted.
    dead: bool,
}

struct Shared {
    stop: AtomicBool,
    input: Mutex<InputState>,
}

impl Shared {
    fn new() -> Self {
        Self {
            stop: AtomicBool::new(false),
            input: Mutex::new(InputState { chunks: VecDeque::new(), bytes: 0, resize: None, dead: false }),
        }
    }

    fn enqueue(&self, data: &[u8]) -> Result<(), ChannelError> {
        if data.is_empty() {
            return Ok(());
        }
        if data.len() > MAX_INPUT_SEND {
            return Err(ChannelError::with_detail(ChannelErrorCode::InvalidArgument, "terminal input too large"));
        }
        let mut input = self.input.lock().map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?;
        if input.dead || self.stop.load(Ordering::SeqCst) {
            return Err(ChannelError::new(ChannelErrorCode::PeerClosed));
        }
        if input.bytes + data.len() > MAX_INPUT_PENDING {
            return Err(ChannelError::new(ChannelErrorCode::TerminalInputOverflow));
        }
        input.bytes += data.len();
        input.chunks.push_back(data.to_vec());
        Ok(())
    }

    fn request_resize(&self, rows: u32, cols: u32) -> Result<(), ChannelError> {
        let mut input = self.input.lock().map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?;
        if input.dead || self.stop.load(Ordering::SeqCst) {
            return Err(ChannelError::new(ChannelErrorCode::PeerClosed));
        }
        input.resize = Some((rows, cols, Instant::now()));
        Ok(())
    }

    fn mark_dead(&self) {
        if let Ok(mut input) = self.input.lock() {
            input.dead = true;
            input.chunks.clear();
            input.bytes = 0;
            input.resize = None;
        }
    }
}

/// What the loop took from the queue for one turn.
struct Pending {
    chunks: Vec<Vec<u8>>,
    resize: Option<(u32, u32)>,
}

impl Shared {
    fn take_pending(&self) -> Pending {
        let mut pending = Pending { chunks: Vec::new(), resize: None };
        let Ok(mut input) = self.input.lock() else { return pending };
        let mut budget = INPUT_PER_TURN;
        while budget > 0 {
            let Some(front) = input.chunks.pop_front() else { break };
            if front.len() > budget {
                let rest = front[budget..].to_vec();
                let head = front[..budget].to_vec();
                input.bytes -= head.len();
                input.chunks.push_front(rest);
                pending.chunks.push(head);
                break;
            }
            budget -= front.len();
            input.bytes -= front.len();
            pending.chunks.push(front);
        }
        if let Some((rows, cols, at)) = input.resize {
            if at.elapsed() >= RESIZE_DEBOUNCE {
                input.resize = None;
                pending.resize = Some((rows, cols));
            }
        }
        pending
    }
}

// ---------------------------------------------------------------------------
// Messages
// ---------------------------------------------------------------------------

fn action_message(action: TerminalAction_oneof_union) -> Message {
    let mut inner = TerminalAction::new();
    inner.union = Some(action);
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::terminal_action(inner));
    message
}

fn send_message(channel: &mut CryptoChannel, message: &Message) -> Result<(), ChannelError> {
    let bytes = message.write_to_bytes().map_err(|_| ChannelError::new(ChannelErrorCode::Internal))?;
    channel.send(&bytes).map_err(|e| ChannelError::from_io(&e, ChannelErrorCode::PeerClosed))
}

fn send_open(channel: &mut CryptoChannel, rows: u32, cols: u32) -> Result<(), ChannelError> {
    let mut open = OpenTerminal::new();
    open.set_terminal_id(0);
    open.set_rows(rows);
    open.set_cols(cols);
    send_message(channel, &action_message(TerminalAction_oneof_union::open(open)))
}

fn send_input(channel: &mut CryptoChannel, data: &[u8]) -> Result<(), ChannelError> {
    for chunk in data.chunks(INPUT_CHUNK) {
        let mut block = TerminalData::new();
        block.set_terminal_id(0);
        block.set_data(chunk.to_vec());
        // Input is never compressed: the device does not look at the flag.
        block.set_compressed(false);
        send_message(channel, &action_message(TerminalAction_oneof_union::data(block)))?;
    }
    Ok(())
}

fn send_resize(channel: &mut CryptoChannel, rows: u32, cols: u32) -> Result<(), ChannelError> {
    let mut resize = ResizeTerminal::new();
    resize.set_terminal_id(0);
    resize.set_rows(rows);
    resize.set_cols(cols);
    send_message(channel, &action_message(TerminalAction_oneof_union::resize(resize)))
}

fn send_close(channel: &mut CryptoChannel) -> Result<(), ChannelError> {
    let mut close = CloseTerminal::new();
    close.set_terminal_id(0);
    send_message(channel, &action_message(TerminalAction_oneof_union::close(close)))
}

fn echo_test_delay(channel: &mut CryptoChannel, delay: crate::protocol::message_proto::TestDelay) -> Result<(), ChannelError> {
    let mut echo = Message::new();
    echo.union = Some(Message_oneof_union::test_delay(delay));
    send_message(channel, &echo)
}

/// One bounded read. `Ok(None)` is a quiet slice.
fn read_message(channel: &mut CryptoChannel) -> Result<Option<Message>, ChannelError> {
    let payload = match channel.recv() {
        Ok(payload) => payload,
        Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => return Ok(None),
        // A frame that is too large, replayed, skipped or does not authenticate: the strict channel ended itself.
        Err(e) if e.kind() == io::ErrorKind::InvalidData => {
            return Err(ChannelError::with_detail(ChannelErrorCode::ProtocolError, "invalid frame"))
        }
        Err(e) => return Err(ChannelError::from_io(&e, ChannelErrorCode::PeerClosed)),
    };
    protobuf::parse_from_bytes::<Message>(&payload)
        .map(Some)
        .map_err(|_| ChannelError::with_detail(ChannelErrorCode::ProtocolError, "undecodable frame"))
}

// ---------------------------------------------------------------------------
// Open
// ---------------------------------------------------------------------------

fn check_open_cancelled(epoch: u64) -> Result<(), ChannelError> {
    if crate::connect_cancelled(epoch) {
        return Err(ChannelError::new(ChannelErrorCode::Cancelled));
    }
    Ok(())
}

fn wait_opened(
    channel: &mut CryptoChannel,
    epoch: u64,
    timeout: Duration,
) -> Result<(), ChannelError> {
    let deadline = Instant::now() + timeout;
    loop {
        check_open_cancelled(epoch)?;
        if Instant::now() >= deadline {
            return Err(ChannelError::with_detail(ChannelErrorCode::Timeout, "terminal open"));
        }
        let Some(message) = read_message(channel)? else { continue };
        match message.union {
            Some(Message_oneof_union::terminal_response(response)) => match response.union {
                Some(TerminalResponse_oneof_union::opened(opened)) => {
                    if opened.get_success() {
                        return Ok(());
                    }
                    return Err(ChannelError::with_detail(
                        ChannelErrorCode::TerminalOpenFailed,
                        sanitize_text(opened.get_message(), NOTICE_CHARS),
                    ));
                }
                Some(TerminalResponse_oneof_union::error(error)) => {
                    return Err(ChannelError::with_detail(
                        ChannelErrorCode::TerminalOpenFailed,
                        sanitize_text(error.get_message(), NOTICE_CHARS),
                    ));
                }
                // Output or a close before the shell was announced is not how the device behaves.
                Some(TerminalResponse_oneof_union::data(_)) | Some(TerminalResponse_oneof_union::closed(_)) => {
                    return Err(ChannelError::with_detail(
                        ChannelErrorCode::ProtocolError,
                        "terminal output before open",
                    ));
                }
                None => {}
            },
            Some(Message_oneof_union::test_delay(delay)) => echo_test_delay(channel, delay)?,
            Some(Message_oneof_union::misc(misc)) => {
                if let Some(Misc_oneof_union::close_reason(reason)) = misc.union {
                    let mut error = classify_refusal(&reason);
                    if error.code == ChannelErrorCode::LoginRefused {
                        error.code = ChannelErrorCode::PeerClosed;
                    }
                    return Err(error);
                }
            }
            _ => {}
        }
    }
}

/// Open the shell on an established terminal channel and start the loop. Returns once the device announced the shell.
pub(crate) fn open_terminal(
    established: EstablishedChannel,
    rows: u32,
    cols: u32,
    sink: Arc<dyn TerminalSink>,
) -> Result<ConsumerOutput, ChannelError> {
    open_terminal_with_timeout(established, rows, cols, sink, OPEN_TIMEOUT)
}

pub(crate) fn open_terminal_with_timeout(
    established: EstablishedChannel,
    rows: u32,
    cols: u32,
    sink: Arc<dyn TerminalSink>,
    open_timeout: Duration,
) -> Result<ConsumerOutput, ChannelError> {
    // Second line of defence behind the three gates of `establish`: whatever built this channel, the shell only runs
    // over an encrypted, verified, strict one.
    if !established.security.encrypted || !established.security.verified {
        return Err(ChannelError::with_detail(
            ChannelErrorCode::RequiresVerifiedChannel,
            "terminal needs a verified channel",
        ));
    }
    let connection_id = established.connection_id();
    let (mut channel, peer, slot) = established
        .into_terminal()
        .map_err(|e| ChannelError::from_io(&e, ChannelErrorCode::Internal))?;
    if !channel.is_strict() {
        return Err(ChannelError::with_detail(
            ChannelErrorCode::RequiresVerifiedChannel,
            "terminal needs strict framing",
        ));
    }
    if !peer.terminal_supported {
        return Err(ChannelError::new(ChannelErrorCode::TerminalUnsupported));
    }
    channel.set_max_frame_len(TERMINAL_MAX_FRAME);
    channel
        .set_read_timeout(Some(READ_SLICE))
        .and_then(|_| channel.set_write_timeout(Some(WRITE_TIMEOUT)))
        .map_err(|e| ChannelError::from_io(&e, ChannelErrorCode::PeerChannelFailed))?;

    // The open phase is cancellable like the connect before it: a cancel that arrives now ends the wait.
    let reservation = crate::ConnectEpochReservation::new(connection_id);
    let epoch = reservation.epoch();
    check_open_cancelled(epoch)?;
    send_open(&mut channel, rows, cols)?;
    wait_opened(&mut channel, epoch, open_timeout)?;
    drop(reservation);

    let shared = Arc::new(Shared::new());
    let loop_shared = Arc::clone(&shared);
    let join = thread::Builder::new()
        .name("rd-terminal".to_string())
        .spawn(move || run_loop(channel, slot, loop_shared, sink))
        .map_err(|_| ChannelError::with_detail(ChannelErrorCode::Internal, "terminal thread"))?;
    Ok(ConsumerOutput { handle: Box::new(TerminalHandle { shared, join: Some(join) }), fd: -1 })
}

// ---------------------------------------------------------------------------
// The loop
// ---------------------------------------------------------------------------

fn run_loop(
    mut channel: CryptoChannel,
    slot: ChannelSlot,
    shared: Arc<Shared>,
    sink: Arc<dyn TerminalSink>,
) {
    let end = catch_unwind(AssertUnwindSafe(|| drive(&mut channel, &shared, sink.as_ref())))
        .unwrap_or_else(|_| TerminalEnd::Failed(ChannelError::new(ChannelErrorCode::Internal)));
    shared.mark_dead();
    // The transport goes down and the place is given back before the owner is told, so a new open can be admitted
    // at once.
    drop(channel);
    drop(slot);
    let _ = catch_unwind(AssertUnwindSafe(|| sink.ended(&end)));
}

fn drive(channel: &mut CryptoChannel, shared: &Shared, sink: &dyn TerminalSink) -> TerminalEnd {
    let mut pending_output: Option<(Vec<u8>, usize)> = None;
    loop {
        if shared.stop.load(Ordering::SeqCst) {
            // Best effort: the shell and what runs in it end on the device. (A shell that already exited ended the
            // loop through `TerminalClosed`, so it is alive here.)
            let _ = send_close(channel);
            return TerminalEnd::Closed;
        }
        let pending = shared.take_pending();
        if let Some((rows, cols)) = pending.resize {
            if let Err(error) = send_resize(channel, rows, cols) {
                return TerminalEnd::Failed(error);
            }
        }
        for chunk in &pending.chunks {
            if let Err(error) = send_input(channel, chunk) {
                return TerminalEnd::Failed(error);
            }
        }
        if pending_output.is_none() {
            let message = match read_message(channel) {
                Ok(Some(message)) => message,
                Ok(None) => continue,
                Err(error) => return TerminalEnd::Failed(error),
            };
            match message.union {
                Some(Message_oneof_union::terminal_response(response)) => match response.union {
                    Some(TerminalResponse_oneof_union::data(block)) => {
                        // The only terminal is id 0; output for another id is not ours.
                        if block.get_terminal_id() != 0 {
                            continue;
                        }
                        match decode_output_block(block.get_data(), block.get_compressed()) {
                            Ok(bytes) if !bytes.is_empty() => pending_output = Some((bytes, 0)),
                            Ok(_) => {}
                            Err(error) => return TerminalEnd::Failed(error),
                        }
                    }
                    Some(TerminalResponse_oneof_union::closed(closed)) => {
                        return TerminalEnd::ShellExited { exit_code: closed.get_exit_code() };
                    }
                    Some(TerminalResponse_oneof_union::error(error)) => {
                        sink.notice(&sanitize_text(error.get_message(), NOTICE_CHARS));
                    }
                    Some(TerminalResponse_oneof_union::opened(_)) | None => {}
                },
                Some(Message_oneof_union::test_delay(delay)) => {
                    if let Err(error) = echo_test_delay(channel, delay) {
                        return TerminalEnd::Failed(error);
                    }
                }
                Some(Message_oneof_union::misc(misc)) => {
                    if let Some(Misc_oneof_union::close_reason(reason)) = misc.union {
                        let mut error = classify_refusal(&reason);
                        if error.code == ChannelErrorCode::LoginRefused {
                            error.code = ChannelErrorCode::PeerClosed;
                        }
                        return TerminalEnd::Failed(error);
                    }
                }
                _ => {}
            }
        }
        if let Some((bytes, offset)) = pending_output.as_mut() {
            let remaining = &bytes[*offset..];
            match sink.output(remaining) {
                TerminalOutput::Accepted(count) if count <= remaining.len() => {
                    *offset += count;
                    if *offset == bytes.len() {
                        pending_output = None;
                    } else if count == 0 && !shared.stop.load(Ordering::SeqCst) {
                        // Wait away from all callbacks. Close unparks this thread before joining.
                        thread::park_timeout(READ_SLICE);
                    }
                }
                TerminalOutput::Accepted(_) => {
                    return TerminalEnd::Failed(ChannelError::with_detail(
                        ChannelErrorCode::Internal,
                        "terminal output acceptance",
                    ));
                }
                TerminalOutput::Closed => {
                    let _ = send_close(channel);
                    return TerminalEnd::Closed;
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Handle
// ---------------------------------------------------------------------------

struct TerminalHandle {
    shared: Arc<Shared>,
    join: Option<JoinHandle<()>>,
}

impl TerminalHandle {
    fn request_stop(&self) {
        self.shared.stop.store(true, Ordering::SeqCst);
        if let Some(join) = &self.join {
            join.thread().unpark();
        }
    }
}

impl ChannelHandle for TerminalHandle {
    fn purpose_kind(&self) -> ChannelPurposeKind {
        ChannelPurposeKind::Terminal
    }

    fn close(&mut self) {
        self.request_stop();
        if let Some(join) = self.join.take() {
            // After this returns the sink is never called again.
            let _ = join.join();
        }
    }

    fn terminal_request_stop(&mut self) -> Result<(), ChannelError> {
        self.request_stop();
        Ok(())
    }

    fn terminal_send(&mut self, bytes: &[u8]) -> Result<(), ChannelError> {
        self.shared.enqueue(bytes)
    }

    fn terminal_resize(&mut self, rows: u32, cols: u32) -> Result<(), ChannelError> {
        self.shared.request_resize(rows, cols)
    }
}

impl Drop for TerminalHandle {
    fn drop(&mut self) {
        self.close();
    }
}

// ---------------------------------------------------------------------------
// FFI consumer
// ---------------------------------------------------------------------------

/// The consumer `channel_ffi` installs for the Terminal purpose.
pub(crate) fn terminal_consumer(
    established: EstablishedChannel,
    context: &OpenContext,
) -> Result<ConsumerOutput, ChannelError> {
    let Some(sink) = context.terminal_sink.clone() else {
        return Err(ChannelError::with_detail(ChannelErrorCode::InvalidArgument, "terminal callbacks"));
    };
    open_terminal(established, context.rows, context.cols, sink)
}

#[cfg(test)]
pub(crate) struct BudgetResult {
    pub accepted: usize,
    pub refusal: Option<ChannelErrorCode>,
}

/// Offer `attempts` sends of `send_len` bytes to a fresh input queue; how many it took and why it stopped.
#[cfg(test)]
pub(crate) fn __test_enqueue_budget(send_len: usize, attempts: usize) -> BudgetResult {
    let shared = Shared::new();
    let data = vec![1u8; send_len];
    let mut accepted = 0;
    for _ in 0..attempts {
        match shared.enqueue(&data) {
            Ok(()) => accepted += 1,
            Err(error) => return BudgetResult { accepted, refusal: Some(error.code) },
        }
    }
    BudgetResult { accepted, refusal: None }
}
