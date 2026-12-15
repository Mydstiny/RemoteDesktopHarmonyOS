//! Voice call (语音对讲): the local microphone sent to the controlled peer.
//!
//! Official RustDesk flow, controlling side: send `VoiceCallRequest{is_connect: true, req_timestamp}`, wait for the
//! peer user's `VoiceCallResponse{accepted, req_timestamp}`, then send `Misc{audio_format}` once and a stream of Opus
//! `AudioFrame`s. Either side ends the call with `VoiceCallRequest{is_connect: false}`.
//!
//! The request/hang-up goes through the reliable control inbox. Audio never does: encoded frames wait in a small
//! drop-oldest queue that the streaming loop drains only while the single writer is shallow, so a congested link
//! loses voice instead of delaying keyboard and mouse input.

use crate::protocol::message_proto::{
    AudioFormat, AudioFrame, Message, Message_oneof_union, Misc, VoiceCallRequest, VoiceCallResponse,
};
use protobuf::Message as ProtoMessage;
use std::collections::VecDeque;
use std::sync::atomic::{AtomicI32, AtomicI64, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

pub(crate) const VOICE_CALL_IDLE: i32 = 0;
pub(crate) const VOICE_CALL_REQUESTING: i32 = 1;
pub(crate) const VOICE_CALL_ACTIVE: i32 = 2;
pub(crate) const VOICE_CALL_REJECTED: i32 = 3;
pub(crate) const VOICE_CALL_ENDED_BY_PEER: i32 = 4;
pub(crate) const VOICE_CALL_FAILED: i32 = 5;

/// A peer-initiated call the app is showing waits this long for the user's answer before it is refused.
pub(crate) const VOICE_INCOMING_ANSWER_TIMEOUT: Duration = Duration::from_secs(30);
/// A peer-initiated call nobody has looked at (no poll of the incoming request) is refused after this long, so a
/// build or page without an answer prompt never leaves the peer waiting.
pub(crate) const VOICE_INCOMING_UNSEEN_TIMEOUT: Duration = Duration::from_secs(5);

/// About 200 ms of 20 ms frames; the oldest frame goes first when the link cannot keep up.
pub(crate) const VOICE_QUEUE_CAPACITY: usize = 10;
/// Frames sent per streaming-loop pump at most.
pub(crate) const VOICE_SEND_BATCH: usize = 4;
/// Voice is only handed to the single writer while fewer than this many writes wait in it.
pub(crate) const VOICE_WRITER_DEPTH_LIMIT: usize = 8;
/// libopus recommends 4000 bytes as a safe upper bound for one packet.
const OPUS_MAX_PACKET_BYTES: usize = 4000;
const VALID_SAMPLE_RATES: [u32; 5] = [8000, 12000, 16000, 24000, 48000];

/// Encodes one 20 ms interleaved S16 frame into an Opus packet.
pub(crate) trait VoiceFrameEncoder: Send {
    fn encode(&mut self, pcm: &[i16], out: &mut [u8]) -> Result<usize, String>;
}

#[cfg(feature = "opus-audio")]
impl VoiceFrameEncoder for crate::opus_ffi::OpusEncoderHandle {
    fn encode(&mut self, pcm: &[i16], out: &mut [u8]) -> Result<usize, String> {
        crate::opus_ffi::OpusEncoderHandle::encode(self, pcm, out).map_err(|code| format!("opus_encode error {}", code))
    }
}

/// The production encoder: libopus, OPUS_APPLICATION_VOIP.
pub(crate) fn opus_voice_encoder(sample_rate: u32, channels: u16) -> Result<Box<dyn VoiceFrameEncoder>, String> {
    #[cfg(feature = "opus-audio")]
    {
        crate::opus_ffi::OpusEncoderHandle::new(
            sample_rate,
            u32::from(channels),
            crate::opus_ffi::OPUS_APPLICATION_VOIP,
        )
        .map(|encoder| Box::new(encoder) as Box<dyn VoiceFrameEncoder>)
        .map_err(|code| format!("opus_encoder_create error {}", code))
    }
    #[cfg(not(feature = "opus-audio"))]
    {
        let _ = (sample_rate, channels);
        Err("opus-audio feature disabled".to_string())
    }
}

/// Formats the peer's Opus decoder accepts for a voice call.
pub(crate) fn valid_voice_format(sample_rate: u32, channels: u16) -> bool {
    VALID_SAMPLE_RATES.contains(&sample_rate) && (channels == 1 || channels == 2)
}

pub(crate) fn voice_call_request_message(req_timestamp: i64, is_connect: bool) -> Message {
    let mut request = VoiceCallRequest::new();
    request.set_req_timestamp(req_timestamp);
    request.set_is_connect(is_connect);
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::voice_call_request(request));
    message
}

/// Our answer to a peer-initiated call: `accepted` with the peer's `req_timestamp`.
pub(crate) fn voice_call_response_message(req_timestamp: i64, accepted: bool, ack_timestamp: i64) -> Message {
    let mut response = VoiceCallResponse::new();
    response.set_accepted(accepted);
    response.set_req_timestamp(req_timestamp);
    response.set_ack_timestamp(ack_timestamp);
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::voice_call_response(response));
    message
}

pub(crate) fn voice_audio_format_message(sample_rate: u32, channels: u16) -> Message {
    let mut format = AudioFormat::new();
    format.set_sample_rate(sample_rate);
    format.set_channels(u32::from(channels));
    let mut misc = Misc::new();
    misc.set_audio_format(format);
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::misc(misc));
    message
}

pub(crate) fn voice_audio_frame_message(data: Vec<u8>) -> Message {
    let mut frame = AudioFrame::new();
    frame.set_data(data);
    let mut message = Message::new();
    message.union = Some(Message_oneof_union::audio_frame(frame));
    message
}

/// Milliseconds since the Unix epoch, as the official client stamps `req_timestamp`.
pub(crate) fn now_millis() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|elapsed| elapsed.as_millis() as i64)
        .unwrap_or(0)
}

/// Why `push_pcm` refused samples.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum VoicePcmError {
    NotActive,
    InvalidFormat,
    Encoder(String),
}

impl std::fmt::Display for VoicePcmError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            VoicePcmError::NotActive => write!(f, "voice call is not active"),
            VoicePcmError::InvalidFormat => write!(f, "invalid voice pcm format"),
            VoicePcmError::Encoder(error) => write!(f, "voice encoder failed: {}", error),
        }
    }
}

struct VoiceEncoderSlot {
    sample_rate: u32,
    channels: u16,
    encoder: Box<dyn VoiceFrameEncoder>,
    pcm: Vec<i16>,
}

impl VoiceEncoderSlot {
    fn frame_samples(&self) -> usize {
        (self.sample_rate / 50) as usize * usize::from(self.channels)
    }
}

/// Encoder side; every state change happens under this lock, so a push never races a hang-up.
struct VoiceEncoderState {
    closed: bool,
    slot: Option<VoiceEncoderSlot>,
}

#[derive(Default)]
struct VoiceOutbox {
    /// Serialized `Misc{audio_format}`, sent before any frame of a new encoder.
    format: Option<Vec<u8>>,
    frames: VecDeque<Vec<u8>>,
    dropped: u64,
}

/// A call the peer asked for that the user has not answered yet.
#[derive(Debug, Clone, Copy)]
struct IncomingVoiceRequest {
    req_timestamp: i64,
    received_at: Instant,
    seen: bool,
}

/// Voice call state shared by the FFI entry points, the microphone thread and the streaming loop.
/// Lock order: `encoder`, then `incoming`, then `outbox`.
pub(crate) struct VoiceCall {
    state: AtomicI32,
    req_timestamp: AtomicI64,
    encoder: Mutex<VoiceEncoderState>,
    incoming: Mutex<Option<IncomingVoiceRequest>>,
    outbox: Mutex<VoiceOutbox>,
}

impl Default for VoiceCall {
    fn default() -> Self {
        Self {
            state: AtomicI32::new(VOICE_CALL_IDLE),
            req_timestamp: AtomicI64::new(0),
            encoder: Mutex::new(VoiceEncoderState { closed: false, slot: None }),
            incoming: Mutex::new(None),
            outbox: Mutex::new(VoiceOutbox::default()),
        }
    }
}

impl VoiceCall {
    pub(crate) fn state(&self) -> i32 {
        self.state.load(Ordering::Acquire)
    }

    /// Start a call: returns the request timestamp to send, or None when the session is over. A call that is
    /// already requested or active is kept and its timestamp returned without resending.
    pub(crate) fn request(&self, now_ms: i64) -> Option<(i64, bool)> {
        let Ok(mut encoder) = self.encoder.lock() else { return None; };
        if encoder.closed {
            return None;
        }
        let current = self.state();
        if current == VOICE_CALL_REQUESTING || current == VOICE_CALL_ACTIVE {
            return Some((self.req_timestamp.load(Ordering::Acquire), false));
        }
        self.reset_media(&mut encoder);
        self.req_timestamp.store(now_ms, Ordering::Release);
        self.state.store(VOICE_CALL_REQUESTING, Ordering::Release);
        eprintln!("[RustDesk-FFI] voice call requested ts={}", now_ms);
        Some((now_ms, true))
    }

    /// Local hang-up: always back to IDLE. Returns the timestamp to send `is_connect=false` with when a call was
    /// requested or active.
    pub(crate) fn hang_up(&self) -> Option<i64> {
        let Ok(mut encoder) = self.encoder.lock() else { return None; };
        let previous = self.state.swap(VOICE_CALL_IDLE, Ordering::AcqRel);
        self.reset_media(&mut encoder);
        if previous == VOICE_CALL_REQUESTING || previous == VOICE_CALL_ACTIVE {
            eprintln!("[RustDesk-FFI] voice call hung up locally from state={}", previous);
            Some(self.req_timestamp.load(Ordering::Acquire))
        } else {
            None
        }
    }

    /// The request could not be handed to the session (not connected / send error).
    pub(crate) fn fail(&self) {
        let Ok(mut encoder) = self.encoder.lock() else { return; };
        self.state.store(VOICE_CALL_FAILED, Ordering::Release);
        self.reset_media(&mut encoder);
        eprintln!("[RustDesk-FFI] voice call failed");
    }

    /// The peer answered our request.
    pub(crate) fn on_response(&self, accepted: bool, req_timestamp: i64) {
        let Ok(mut encoder) = self.encoder.lock() else { return; };
        let current = self.state();
        if current != VOICE_CALL_REQUESTING {
            eprintln!(
                "[RustDesk-FFI] voice call response ignored accepted={} state={}",
                accepted, current
            );
            return;
        }
        let outstanding = self.req_timestamp.load(Ordering::Acquire);
        if req_timestamp != outstanding {
            eprintln!(
                "[RustDesk-FFI] voice call response ignored: req_timestamp={} outstanding={}",
                req_timestamp, outstanding
            );
            return;
        }
        if accepted {
            self.state.store(VOICE_CALL_ACTIVE, Ordering::Release);
            eprintln!("[RustDesk-FFI] voice call accepted by peer");
        } else {
            self.state.store(VOICE_CALL_REJECTED, Ordering::Release);
            self.reset_media(&mut encoder);
            eprintln!("[RustDesk-FFI] voice call rejected by peer");
        }
    }

    /// The peer sent a VoiceCallRequest. A hang-up ends our call (and withdraws an unanswered peer call). A call
    /// request is held for the user to answer (see `incoming_request` / `answer_incoming`); returns the timestamp to
    /// refuse at once when a call of ours is already requested or under way, or the session is closing.
    pub(crate) fn on_peer_request(&self, is_connect: bool, req_timestamp: i64, now: Instant) -> Option<i64> {
        let Ok(mut encoder) = self.encoder.lock() else { return None; };
        if is_connect {
            let current = self.state();
            if encoder.closed || current == VOICE_CALL_REQUESTING || current == VOICE_CALL_ACTIVE {
                eprintln!(
                    "[RustDesk-FFI] voice call request from peer refused: busy state={} closed={}",
                    current, encoder.closed
                );
                return Some(req_timestamp);
            }
            if let Ok(mut incoming) = self.incoming.lock() {
                // The peer has one outstanding request; a newer one supersedes it.
                *incoming = Some(IncomingVoiceRequest { req_timestamp, received_at: now, seen: false });
            }
            eprintln!("[RustDesk-FFI] voice call request from peer waiting for an answer ts={}", req_timestamp);
            return None;
        }
        if let Ok(mut incoming) = self.incoming.lock() {
            if incoming.take().is_some() {
                eprintln!("[RustDesk-FFI] voice call request withdrawn by peer");
            }
        }
        let current = self.state();
        if current == VOICE_CALL_REQUESTING || current == VOICE_CALL_ACTIVE {
            self.state.store(VOICE_CALL_ENDED_BY_PEER, Ordering::Release);
            self.reset_media(&mut encoder);
            eprintln!("[RustDesk-FFI] voice call ended by peer from state={}", current);
        } else {
            eprintln!("[RustDesk-FFI] voice call hang-up from peer ignored state={}", current);
        }
        None
    }

    /// The unanswered peer call, if any (its `req_timestamp`). Reading marks it seen, which gives the user the full
    /// answer timeout instead of the unseen one.
    pub(crate) fn incoming_request(&self) -> Option<i64> {
        let Ok(mut incoming) = self.incoming.lock() else { return None; };
        let pending = incoming.as_mut()?;
        pending.seen = true;
        Some(pending.req_timestamp)
    }

    /// Answer the unanswered peer call. `req_timestamp` 0 answers whichever is pending, otherwise it must match.
    /// Returns the timestamp and whether it is accepted (refused when the session is closing), or None when there
    /// is nothing to answer. Accepting makes our call ACTIVE with the peer's timestamp.
    pub(crate) fn answer_incoming(&self, accept: bool, req_timestamp: i64) -> Option<(i64, bool)> {
        let Ok(mut encoder) = self.encoder.lock() else { return None; };
        let pending = {
            let Ok(mut incoming) = self.incoming.lock() else { return None; };
            match *incoming {
                Some(request) if req_timestamp == 0 || request.req_timestamp == req_timestamp => incoming.take(),
                _ => None,
            }
        }?;
        let accepted = accept && !encoder.closed;
        if accepted {
            self.reset_media(&mut encoder);
            self.req_timestamp.store(pending.req_timestamp, Ordering::Release);
            self.state.store(VOICE_CALL_ACTIVE, Ordering::Release);
        }
        eprintln!(
            "[RustDesk-FFI] voice call request from peer answered accepted={} ts={}",
            accepted, pending.req_timestamp
        );
        Some((pending.req_timestamp, accepted))
    }

    /// An unanswered peer call past its timeout: removed, and its timestamp returned to refuse.
    pub(crate) fn expire_incoming(&self, now: Instant) -> Option<i64> {
        let Ok(mut incoming) = self.incoming.lock() else { return None; };
        let pending = (*incoming)?;
        let limit = if pending.seen { VOICE_INCOMING_ANSWER_TIMEOUT } else { VOICE_INCOMING_UNSEEN_TIMEOUT };
        if now.saturating_duration_since(pending.received_at) < limit {
            return None;
        }
        *incoming = None;
        eprintln!(
            "[RustDesk-FFI] voice call request from peer timed out seen={} ts={}",
            pending.seen, pending.req_timestamp
        );
        Some(pending.req_timestamp)
    }

    /// Session teardown: refuse further calls and PCM. A call in progress ends FAILED, anything else IDLE.
    pub(crate) fn end_session(&self) {
        let Ok(mut encoder) = self.encoder.lock() else { return; };
        if encoder.closed {
            return;
        }
        encoder.closed = true;
        if let Ok(mut incoming) = self.incoming.lock() {
            *incoming = None;
        }
        let current = self.state();
        let next = if current == VOICE_CALL_REQUESTING || current == VOICE_CALL_ACTIVE {
            VOICE_CALL_FAILED
        } else {
            VOICE_CALL_IDLE
        };
        self.state.store(next, Ordering::Release);
        let dropped = self.outbox.lock().map(|outbox| outbox.dropped).unwrap_or(0);
        self.reset_media(&mut encoder);
        if current != VOICE_CALL_IDLE || dropped > 0 {
            eprintln!(
                "[RustDesk-FFI] voice call session ended state={} -> {} dropped_frames={}",
                current, next, dropped
            );
        }
    }

    /// Microphone PCM (S16LE interleaved) with the production Opus encoder.
    pub(crate) fn push_pcm(&self, samples: &[i16], sample_rate: u32, channels: u16) -> Result<(), VoicePcmError> {
        self.push_pcm_with(samples, sample_rate, channels, opus_voice_encoder)
    }

    /// Accumulate to 20 ms frames, encode and queue them. The encoder is (re)created when the format changes; its
    /// first frame is preceded by `Misc{audio_format}`.
    pub(crate) fn push_pcm_with<F>(
        &self,
        samples: &[i16],
        sample_rate: u32,
        channels: u16,
        make_encoder: F,
    ) -> Result<(), VoicePcmError>
    where
        F: FnOnce(u32, u16) -> Result<Box<dyn VoiceFrameEncoder>, String>,
    {
        if !valid_voice_format(sample_rate, channels) || samples.len() % usize::from(channels.max(1)) != 0 {
            return Err(VoicePcmError::InvalidFormat);
        }
        let Ok(mut encoder) = self.encoder.lock() else { return Err(VoicePcmError::NotActive); };
        if encoder.closed || self.state() != VOICE_CALL_ACTIVE {
            return Err(VoicePcmError::NotActive);
        }
        let format_changed = encoder
            .slot
            .as_ref()
            .map_or(true, |slot| slot.sample_rate != sample_rate || slot.channels != channels);
        if format_changed {
            encoder.slot = None;
            let created = make_encoder(sample_rate, channels).map_err(|error| {
                eprintln!(
                    "[RustDesk-FFI] voice encoder create failed rate={} channels={} error={}",
                    sample_rate, channels, error
                );
                VoicePcmError::Encoder(error)
            })?;
            encoder.slot = Some(VoiceEncoderSlot {
                sample_rate,
                channels,
                encoder: created,
                pcm: Vec::new(),
            });
            // Frames of the previous format must not be decoded with the new one.
            if let Ok(mut outbox) = self.outbox.lock() {
                outbox.frames.clear();
                outbox.format = voice_audio_format_message(sample_rate, channels).write_to_bytes().ok();
            }
            eprintln!(
                "[RustDesk-FFI] voice encoder ready rate={} channels={}",
                sample_rate, channels
            );
        }
        let Some(slot) = encoder.slot.as_mut() else { return Err(VoicePcmError::NotActive); };
        slot.pcm.extend_from_slice(samples);
        let frame_samples = slot.frame_samples();
        let mut packet = [0u8; OPUS_MAX_PACKET_BYTES];
        let mut encoded = Vec::new();
        let mut consumed = 0usize;
        while slot.pcm.len() - consumed >= frame_samples {
            let frame = &slot.pcm[consumed..consumed + frame_samples];
            consumed += frame_samples;
            let size = match slot.encoder.encode(frame, &mut packet) {
                Ok(size) => size,
                Err(error) => {
                    // Drop attempted PCM, retaining only input that was never submitted.
                    slot.pcm.drain(..consumed);
                    return Err(VoicePcmError::Encoder(error));
                }
            };
            if size == 0 {
                continue;
            }
            if let Ok(bytes) = voice_audio_frame_message(packet[..size].to_vec()).write_to_bytes() {
                encoded.push(bytes);
            }
        }
        slot.pcm.drain(..consumed);
        if !encoded.is_empty() {
            if let Ok(mut outbox) = self.outbox.lock() {
                for bytes in encoded {
                    Self::queue_frame(&mut outbox, bytes);
                }
            }
        }
        Ok(())
    }

    /// Serialized messages to send now, at most `limit`: the pending audio format first, then the oldest frames.
    pub(crate) fn take_outgoing(&self, limit: usize) -> Vec<Vec<u8>> {
        let Ok(mut outbox) = self.outbox.lock() else { return Vec::new(); };
        if self.state() != VOICE_CALL_ACTIVE {
            outbox.format = None;
            outbox.frames.clear();
            return Vec::new();
        }
        let mut out = Vec::new();
        if limit == 0 {
            return out;
        }
        if let Some(format) = outbox.format.take() {
            out.push(format);
        }
        while out.len() < limit {
            let Some(frame) = outbox.frames.pop_front() else { break; };
            out.push(frame);
        }
        out
    }

    #[cfg(test)]
    pub(crate) fn queued_frames(&self) -> usize {
        self.outbox.lock().map(|outbox| outbox.frames.len()).unwrap_or(0)
    }

    #[cfg(test)]
    pub(crate) fn dropped_frames(&self) -> u64 {
        self.outbox.lock().map(|outbox| outbox.dropped).unwrap_or(0)
    }

    fn queue_frame(outbox: &mut VoiceOutbox, bytes: Vec<u8>) {
        if outbox.frames.len() >= VOICE_QUEUE_CAPACITY {
            outbox.frames.pop_front();
            outbox.dropped += 1;
            if outbox.dropped <= 5 || outbox.dropped % 100 == 0 {
                eprintln!("[RustDesk-FFI] voice queue full, dropped oldest total={}", outbox.dropped);
            }
        }
        outbox.frames.push_back(bytes);
    }

    /// Drop the encoder (and its partial frame) and everything not yet sent.
    fn reset_media(&self, encoder: &mut VoiceEncoderState) {
        encoder.slot = None;
        if let Ok(mut outbox) = self.outbox.lock() {
            outbox.format = None;
            outbox.frames.clear();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::message_proto::Misc_oneof_union;
    use std::sync::atomic::AtomicUsize;
    use std::sync::Arc;

    /// Emits the frame's sample count as a 4-byte little-endian packet.
    struct CountingEncoder {
        calls: Arc<AtomicUsize>,
    }

    impl VoiceFrameEncoder for CountingEncoder {
        fn encode(&mut self, pcm: &[i16], out: &mut [u8]) -> Result<usize, String> {
            self.calls.fetch_add(1, Ordering::Relaxed);
            out[..4].copy_from_slice(&(pcm.len() as u32).to_le_bytes());
            Ok(4)
        }
    }

    fn counting(calls: &Arc<AtomicUsize>) -> impl FnOnce(u32, u16) -> Result<Box<dyn VoiceFrameEncoder>, String> {
        let calls = Arc::clone(calls);
        move |_, _| Ok(Box::new(CountingEncoder { calls }) as Box<dyn VoiceFrameEncoder>)
    }

    fn active_call() -> VoiceCall {
        let call = VoiceCall::default();
        let (ts, send) = call.request(1_000).unwrap();
        assert!(send);
        call.on_response(true, ts);
        assert_eq!(call.state(), VOICE_CALL_ACTIVE);
        call
    }

    fn parse(bytes: &[u8]) -> Message {
        Message::parse_from_bytes(bytes).unwrap()
    }

    #[test]
    fn request_then_accept_becomes_active() {
        let call = VoiceCall::default();
        assert_eq!(call.state(), VOICE_CALL_IDLE);
        assert_eq!(call.request(42), Some((42, true)));
        assert_eq!(call.state(), VOICE_CALL_REQUESTING);
        // A second start while requesting keeps the outstanding timestamp and sends nothing.
        assert_eq!(call.request(99), Some((42, false)));
        call.on_response(true, 42);
        assert_eq!(call.state(), VOICE_CALL_ACTIVE);
        assert_eq!(call.state(), VOICE_CALL_ACTIVE, "reading does not change the state");
    }

    #[test]
    fn rejected_response_ends_the_request() {
        let call = VoiceCall::default();
        call.request(7);
        call.on_response(false, 7);
        assert_eq!(call.state(), VOICE_CALL_REJECTED);
        // A late accept no longer applies.
        call.on_response(true, 7);
        assert_eq!(call.state(), VOICE_CALL_REJECTED);
        // A new request starts over from a terminal state.
        assert_eq!(call.request(8), Some((8, true)));
        assert_eq!(call.state(), VOICE_CALL_REQUESTING);
    }

    #[test]
    fn mismatched_timestamp_response_is_ignored() {
        let call = VoiceCall::default();
        call.request(100);
        call.on_response(true, 99);
        assert_eq!(call.state(), VOICE_CALL_REQUESTING);
        call.on_response(false, 101);
        assert_eq!(call.state(), VOICE_CALL_REQUESTING);
        call.on_response(true, 100);
        assert_eq!(call.state(), VOICE_CALL_ACTIVE);
    }

    #[test]
    fn peer_hang_up_ends_requesting_and_active_calls() {
        let call = VoiceCall::default();
        call.request(1);
        call.on_peer_request(false, 0, Instant::now());
        assert_eq!(call.state(), VOICE_CALL_ENDED_BY_PEER);

        let call = active_call();
        let calls = Arc::new(AtomicUsize::new(0));
        call.push_pcm_with(&[0; 320], 16000, 1, counting(&calls)).unwrap();
        assert_eq!(call.queued_frames(), 1);
        call.on_peer_request(false, 0, Instant::now());
        assert_eq!(call.state(), VOICE_CALL_ENDED_BY_PEER);
        assert_eq!(call.queued_frames(), 0);
        assert!(call.take_outgoing(8).is_empty());

        // Idle: a stray hang-up changes nothing.
        let idle = VoiceCall::default();
        idle.on_peer_request(false, 0, Instant::now());
        assert_eq!(idle.state(), VOICE_CALL_IDLE);
    }

    #[test]
    fn peer_initiated_call_waits_for_an_answer_and_busy_calls_are_refused() {
        let now = Instant::now();
        let call = VoiceCall::default();
        assert_eq!(call.on_peer_request(true, 77, now), None);
        assert_eq!(call.state(), VOICE_CALL_IDLE, "nothing starts before the user answers");
        assert_eq!(call.incoming_request(), Some(77));
        let active = active_call();
        assert_eq!(active.on_peer_request(true, 78, now), Some(78), "a call of ours already runs");
        assert_eq!(active.state(), VOICE_CALL_ACTIVE);
        assert_eq!(active.incoming_request(), None);
        let requesting = VoiceCall::default();
        requesting.request(5);
        assert_eq!(requesting.on_peer_request(true, 79, now), Some(79));
        let closed = VoiceCall::default();
        closed.end_session();
        assert_eq!(closed.on_peer_request(true, 80, now), Some(80));
    }

    #[test]
    fn accepting_a_peer_call_makes_it_active_with_the_peer_timestamp() {
        let call = VoiceCall::default();
        call.on_peer_request(true, 4_242, Instant::now());
        assert_eq!(call.answer_incoming(true, 1), None, "a different timestamp answers nothing");
        assert_eq!(call.answer_incoming(true, 4_242), Some((4_242, true)));
        assert_eq!(call.state(), VOICE_CALL_ACTIVE);
        assert_eq!(call.incoming_request(), None);
        assert_eq!(call.answer_incoming(true, 0), None, "answered once");
        // Microphone audio now flows, and a local hang-up uses the peer's timestamp.
        let calls = Arc::new(AtomicUsize::new(0));
        call.push_pcm_with(&[0; 320], 16000, 1, counting(&calls)).unwrap();
        assert_eq!(call.queued_frames(), 1);
        assert_eq!(call.hang_up(), Some(4_242));
    }

    #[test]
    fn refusing_withdrawn_and_closed_peer_calls() {
        let call = VoiceCall::default();
        call.on_peer_request(true, 9, Instant::now());
        assert_eq!(call.answer_incoming(false, 0), Some((9, false)));
        assert_eq!(call.state(), VOICE_CALL_IDLE);

        let withdrawn = VoiceCall::default();
        withdrawn.on_peer_request(true, 10, Instant::now());
        withdrawn.on_peer_request(false, 10, Instant::now());
        assert_eq!(withdrawn.incoming_request(), None);
        assert_eq!(withdrawn.answer_incoming(true, 0), None);

        let closing = VoiceCall::default();
        closing.on_peer_request(true, 11, Instant::now());
        closing.end_session();
        assert_eq!(closing.incoming_request(), None, "session teardown drops the request");
    }

    #[test]
    fn unanswered_peer_calls_time_out_unseen_after_5s_and_seen_after_30s() {
        let start = Instant::now();
        let unseen = VoiceCall::default();
        unseen.on_peer_request(true, 21, start);
        assert_eq!(unseen.expire_incoming(start + Duration::from_millis(4_999)), None);
        assert_eq!(unseen.expire_incoming(start + VOICE_INCOMING_UNSEEN_TIMEOUT), Some(21));
        assert_eq!(unseen.expire_incoming(start + Duration::from_secs(60)), None, "refused once");

        let seen = VoiceCall::default();
        seen.on_peer_request(true, 22, start);
        assert_eq!(seen.incoming_request(), Some(22));
        assert_eq!(seen.expire_incoming(start + Duration::from_secs(29)), None);
        assert_eq!(seen.expire_incoming(start + VOICE_INCOMING_ANSWER_TIMEOUT), Some(22));
        assert_eq!(seen.answer_incoming(true, 22), None, "too late to accept");
        assert_eq!(seen.state(), VOICE_CALL_IDLE);
    }

    #[test]
    fn voice_call_response_carries_the_peer_timestamp() {
        let message = voice_call_response_message(55, false, 66);
        let Some(Message_oneof_union::voice_call_response(response)) = message.union else {
            panic!("not a voice call response");
        };
        assert!(!response.get_accepted());
        assert_eq!(response.get_req_timestamp(), 55);
        assert_eq!(response.get_ack_timestamp(), 66);
    }

    #[test]
    fn local_hang_up_from_requesting_and_active() {
        let call = VoiceCall::default();
        call.request(5);
        assert_eq!(call.hang_up(), Some(5));
        assert_eq!(call.state(), VOICE_CALL_IDLE);
        // Nothing outstanding: no hang-up message.
        assert_eq!(call.hang_up(), None);

        let call = active_call();
        let calls = Arc::new(AtomicUsize::new(0));
        call.push_pcm_with(&[0; 640], 16000, 1, counting(&calls)).unwrap();
        assert_eq!(call.hang_up(), Some(1_000));
        assert_eq!(call.state(), VOICE_CALL_IDLE);
        assert_eq!(call.queued_frames(), 0);
        assert_eq!(
            call.push_pcm_with(&[0; 320], 16000, 1, counting(&calls)),
            Err(VoicePcmError::NotActive)
        );

        // Acknowledging a terminal state returns to IDLE without a message.
        let rejected = VoiceCall::default();
        rejected.request(3);
        rejected.on_response(false, 3);
        assert_eq!(rejected.hang_up(), None);
        assert_eq!(rejected.state(), VOICE_CALL_IDLE);
    }

    #[test]
    fn pcm_is_refused_unless_active() {
        let call = VoiceCall::default();
        let calls = Arc::new(AtomicUsize::new(0));
        assert_eq!(
            call.push_pcm_with(&[0; 320], 16000, 1, counting(&calls)),
            Err(VoicePcmError::NotActive)
        );
        call.request(1);
        assert_eq!(
            call.push_pcm_with(&[0; 320], 16000, 1, counting(&calls)),
            Err(VoicePcmError::NotActive)
        );
        assert_eq!(calls.load(Ordering::Relaxed), 0);
        assert!(call.take_outgoing(8).is_empty());
    }

    #[test]
    fn session_end_leaves_a_consistent_state_and_refuses_new_calls() {
        let call = active_call();
        let calls = Arc::new(AtomicUsize::new(0));
        call.push_pcm_with(&[0; 960], 48000, 1, counting(&calls)).unwrap();
        call.end_session();
        assert_eq!(call.state(), VOICE_CALL_FAILED);
        assert_eq!(call.queued_frames(), 0);
        assert_eq!(call.request(9), None);
        assert_eq!(
            call.push_pcm_with(&[0; 960], 48000, 1, counting(&calls)),
            Err(VoicePcmError::NotActive)
        );

        let idle = VoiceCall::default();
        idle.request(1);
        idle.on_response(false, 1);
        idle.end_session();
        assert_eq!(idle.state(), VOICE_CALL_IDLE);

        let failed = VoiceCall::default();
        failed.request(2);
        failed.fail();
        assert_eq!(failed.state(), VOICE_CALL_FAILED);
    }

    #[test]
    fn format_validation() {
        for rate in [8000, 12000, 16000, 24000, 48000] {
            assert!(valid_voice_format(rate, 1));
            assert!(valid_voice_format(rate, 2));
        }
        assert!(!valid_voice_format(44100, 1));
        assert!(!valid_voice_format(0, 1));
        assert!(!valid_voice_format(16000, 0));
        assert!(!valid_voice_format(16000, 3));

        let call = active_call();
        let calls = Arc::new(AtomicUsize::new(0));
        assert_eq!(
            call.push_pcm_with(&[0; 441], 44100, 1, counting(&calls)),
            Err(VoicePcmError::InvalidFormat)
        );
        // Stereo needs whole sample pairs.
        assert_eq!(
            call.push_pcm_with(&[0; 3], 16000, 2, counting(&calls)),
            Err(VoicePcmError::InvalidFormat)
        );
        assert_eq!(calls.load(Ordering::Relaxed), 0);
    }

    #[test]
    fn pcm_accumulates_to_20ms_frames_and_announces_the_format_first() {
        let call = active_call();
        let calls = Arc::new(AtomicUsize::new(0));
        // 48 kHz stereo: 960 samples per channel per 20 ms = 1920 interleaved values.
        call.push_pcm_with(&[1; 1000], 48000, 2, counting(&calls)).unwrap();
        assert_eq!(calls.load(Ordering::Relaxed), 0);
        call.push_pcm_with(&[1; 3000], 48000, 2, counting(&calls)).unwrap();
        assert_eq!(calls.load(Ordering::Relaxed), 2);

        let out = call.take_outgoing(8);
        assert_eq!(out.len(), 3);
        match parse(&out[0]).union {
            Some(Message_oneof_union::misc(misc)) => match misc.union {
                Some(Misc_oneof_union::audio_format(format)) => {
                    assert_eq!(format.get_sample_rate(), 48000);
                    assert_eq!(format.get_channels(), 2);
                }
                other => panic!("audio_format expected, got {:?}", other.is_some()),
            },
            _ => panic!("misc expected"),
        }
        for frame in &out[1..] {
            match parse(frame).union {
                Some(Message_oneof_union::audio_frame(af)) => {
                    assert_eq!(af.get_data(), &1920u32.to_le_bytes());
                }
                _ => panic!("audio_frame expected"),
            }
        }
        // Same format: no second announcement; the 80 leftover values join the next frame.
        call.push_pcm_with(&[1; 1840], 48000, 2, counting(&calls)).unwrap();
        let out = call.take_outgoing(8);
        assert_eq!(out.len(), 1);
        assert!(matches!(parse(&out[0]).union, Some(Message_oneof_union::audio_frame(_))));
    }

    #[test]
    fn format_change_recreates_the_encoder_and_reannounces() {
        let call = active_call();
        let created = Arc::new(AtomicUsize::new(0));
        let calls = Arc::new(AtomicUsize::new(0));
        let make = |created: &Arc<AtomicUsize>| {
            let created = Arc::clone(created);
            let calls = Arc::clone(&calls);
            move |_: u32, _: u16| {
                created.fetch_add(1, Ordering::Relaxed);
                Ok(Box::new(CountingEncoder { calls }) as Box<dyn VoiceFrameEncoder>)
            }
        };
        call.push_pcm_with(&[0; 320], 16000, 1, make(&created)).unwrap();
        call.push_pcm_with(&[0; 320], 16000, 1, make(&created)).unwrap();
        assert_eq!(created.load(Ordering::Relaxed), 1);
        call.push_pcm_with(&[0; 160], 8000, 1, make(&created)).unwrap();
        assert_eq!(created.load(Ordering::Relaxed), 2);
        let out = call.take_outgoing(8);
        // The 16 kHz frames were discarded with the old encoder; 8 kHz format then its frame.
        assert_eq!(out.len(), 2);
        let Some(Message_oneof_union::misc(misc)) = parse(&out[0]).union else { panic!("misc expected") };
        let Some(Misc_oneof_union::audio_format(format)) = misc.union else { panic!("audio_format expected") };
        assert_eq!(format.get_sample_rate(), 8000);
        assert_eq!(format.get_channels(), 1);
    }

    #[test]
    fn encoder_creation_failure_is_reported() {
        let call = active_call();
        let result = call.push_pcm_with(&[0; 320], 16000, 1, |_, _| Err("nope".to_string()));
        assert_eq!(result, Err(VoicePcmError::Encoder("nope".to_string())));
        assert!(call.take_outgoing(8).is_empty());
        assert_eq!(call.state(), VOICE_CALL_ACTIVE);
    }

    #[test]
    fn failed_opus_input_is_not_submitted_again() {
        struct FailFirst(bool);
        impl VoiceFrameEncoder for FailFirst {
            fn encode(&mut self, pcm: &[i16], out: &mut [u8]) -> Result<usize, String> {
                if self.0 { self.0 = false; return Err("codec busy".into()); }
                assert_eq!(pcm[0], 2);
                out[0] = 1;
                Ok(1)
            }
        }
        let call = active_call();
        let first = call.push_pcm_with(&[1; 160], 8000, 1, |_, _| Ok(Box::new(FailFirst(true))));
        assert_eq!(first, Err(VoicePcmError::Encoder("codec busy".into())));
        call.push_pcm_with(&[2; 160], 8000, 1, |_, _| panic!("expected existing encoder")).unwrap();
    }

    #[test]
    fn bounded_queue_drops_the_oldest_frames() {
        let call = active_call();
        // 15 frames of 8 kHz mono (160 samples each), tagged by their first sample through the encoder below.
        struct TagEncoder;
        impl VoiceFrameEncoder for TagEncoder {
            fn encode(&mut self, pcm: &[i16], out: &mut [u8]) -> Result<usize, String> {
                out[..2].copy_from_slice(&pcm[0].to_le_bytes());
                Ok(2)
            }
        }
        let pcm: Vec<i16> = (0..15).flat_map(|tag| std::iter::repeat(tag as i16).take(160)).collect();
        call.push_pcm_with(&pcm, 8000, 1, |_, _| Ok(Box::new(TagEncoder) as Box<dyn VoiceFrameEncoder>))
            .unwrap();
        assert_eq!(call.queued_frames(), VOICE_QUEUE_CAPACITY);
        assert_eq!(call.dropped_frames(), 5);

        // The batch limit leaves the rest for the next pump; the format still goes first.
        let first = call.take_outgoing(4);
        assert_eq!(first.len(), 4);
        assert!(matches!(parse(&first[0]).union, Some(Message_oneof_union::misc(_))));
        let mut tags = Vec::new();
        for bytes in first[1..].iter().chain(call.take_outgoing(100).iter()) {
            let Some(Message_oneof_union::audio_frame(af)) = parse(bytes).union else { panic!("audio_frame") };
            tags.push(i16::from_le_bytes([af.get_data()[0], af.get_data()[1]]));
        }
        assert_eq!(tags, (5..15).collect::<Vec<i16>>());
        assert!(call.take_outgoing(0).is_empty());
    }

    #[test]
    fn message_builders_carry_the_protocol_fields() {
        let Some(Message_oneof_union::voice_call_request(request)) = voice_call_request_message(1234, true).union
        else {
            panic!("voice_call_request expected")
        };
        assert_eq!(request.get_req_timestamp(), 1234);
        assert!(request.get_is_connect());
        let Some(Message_oneof_union::voice_call_request(hang_up)) = voice_call_request_message(5, false).union
        else {
            panic!("voice_call_request expected")
        };
        assert!(!hang_up.get_is_connect());
        assert_eq!(hang_up.get_req_timestamp(), 5);

        let Some(Message_oneof_union::misc(misc)) = voice_audio_format_message(24000, 2).union else {
            panic!("misc expected")
        };
        let Some(Misc_oneof_union::audio_format(format)) = misc.union else { panic!("audio_format expected") };
        assert_eq!((format.get_sample_rate(), format.get_channels()), (24000, 2));

        let Some(Message_oneof_union::audio_frame(frame)) = voice_audio_frame_message(vec![9, 8, 7]).union else {
            panic!("audio_frame expected")
        };
        assert_eq!(frame.get_data(), &[9, 8, 7]);
        assert!(now_millis() > 1_600_000_000_000);
    }
}
