/**
 * mic_capture_stream.cpp — see mic_capture_stream.h.
 *
 * The platform callbacks carry a raw pointer. Every live stream is listed in one set under one mutex, and a
 * callback only touches a stream it finds there while it holds that mutex; Close() removes the stream under the
 * same mutex before it releases the capturer. A late callback for a closed (or freed) stream finds nothing.
 */
#include "audio/mic_capture_stream.h"

#include <hilog/log.h>
#include <unordered_map>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0011
#define LOG_TAG "MIC_UPLINK"

namespace {
std::mutex g_liveMutex;
std::unordered_map<const MicCaptureStream*, std::weak_ptr<MicCaptureStream>>& liveStreams() {
    static std::unordered_map<const MicCaptureStream*, std::weak_ptr<MicCaptureStream>> streams;
    return streams;
}
} // namespace

bool MicCaptureStream::SupportsFormat(uint32_t sampleRate, uint16_t channels, uint16_t bitsPerSample) {
    if (bitsPerSample != 16 || channels < 1 || channels > 2) {
        return false;
    }
    switch (sampleRate) {
        case 8000: case 11025: case 16000: case 22050: case 24000: case 32000: case 44100: case 48000:
            return true;
        default:
            return false;
    }
}

std::shared_ptr<MicCaptureStream> MicCaptureStream::Create(uint32_t sampleRate, uint16_t channels, Sink sink) {
    if (!SupportsFormat(sampleRate, channels, 16) || !sink) {
        OH_LOG_WARN(LOG_APP, "[Mic] rejected format rate=%{public}u channels=%{public}u", sampleRate, channels);
        return nullptr;
    }
    std::shared_ptr<MicCaptureStream> stream(new MicCaptureStream(sampleRate, channels, std::move(sink)));
    if (!stream->Build()) {  // Build() lists the stream as live, so it needs the shared owner first
        return nullptr;
    }
    return stream;
}

MicCaptureStream::MicCaptureStream(uint32_t sampleRate, uint16_t channels, Sink sink)
    : sampleRate_(sampleRate), channels_(channels), sink_(std::move(sink)) {}

MicCaptureStream::~MicCaptureStream() { Close(); }

bool MicCaptureStream::Build() {
    OH_AudioStreamBuilder* builder = nullptr;
    if (OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_CAPTURER) != AUDIOSTREAM_SUCCESS || !builder) {
        OH_LOG_ERROR(LOG_APP, "[Mic] builder create failed");
        return false;
    }
    OH_AudioStreamBuilder_SetSamplingRate(builder, static_cast<int32_t>(sampleRate_));
    OH_AudioStreamBuilder_SetChannelCount(builder, channels_);
    OH_AudioStreamBuilder_SetSampleFormat(builder, AUDIOSTREAM_SAMPLE_S16LE);
    OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW);
    OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_NORMAL);
    // Voice communication: the system applies echo cancellation and noise suppression to this source.
    OH_AudioStreamBuilder_SetCapturerInfo(builder, AUDIOSTREAM_SOURCE_TYPE_VOICE_COMMUNICATION);
    if (OH_AudioStreamBuilder_SetCapturerReadDataCallback(builder, &MicCaptureStream::OnReadData, this) !=
        AUDIOSTREAM_SUCCESS) {
        OH_LOG_ERROR(LOG_APP, "[Mic] read callback registration failed");
        OH_AudioStreamBuilder_Destroy(builder);
        return false;
    }
    (void)OH_AudioStreamBuilder_SetCapturerInterruptCallback(builder, &MicCaptureStream::OnInterrupt, this);
    OH_AudioCapturer* capturer = nullptr;
    const OH_AudioStream_Result ret = OH_AudioStreamBuilder_GenerateCapturer(builder, &capturer);
    if (ret != AUDIOSTREAM_SUCCESS || !capturer) {
        OH_LOG_ERROR(LOG_APP, "[Mic] GenerateCapturer failed: %{public}d (microphone permission?)", ret);
        OH_AudioStreamBuilder_Destroy(builder);
        return false;
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        builder_ = builder;
        capturer_ = capturer;
        state_ = State::Idle;
    }
    std::lock_guard<std::mutex> live(g_liveMutex);
    liveStreams()[this] = weak_from_this();
    OH_LOG_INFO(LOG_APP, "[Mic] capturer ready rate=%{public}u channels=%{public}u", sampleRate_, channels_);
    return true;
}

int MicCaptureStream::Start() {
    std::lock_guard<std::mutex> lock(mutex_);
    return StartLocked();
}

int MicCaptureStream::StartLocked() {
    if (!capturer_ || state_ == State::Closed) {
        return -1;
    }
    if (state_ == State::Running) {
        return 0;
    }
    const OH_AudioStream_Result ret = OH_AudioCapturer_Start(capturer_);
    if (ret != AUDIOSTREAM_SUCCESS) {
        OH_LOG_ERROR(LOG_APP, "[Mic] start failed: %{public}d", ret);
        state_ = State::Failed;
        return -2;
    }
    state_ = State::Running;
    OH_LOG_INFO(LOG_APP, "[Mic] capture started");
    return 0;
}

void MicCaptureStream::Stop() {
    std::lock_guard<std::mutex> lock(mutex_);
    interrupted_ = false;  // a stop by the user wins over a pending system resume
    if (!capturer_ || state_ == State::Closed || state_ == State::Stopped || state_ == State::Idle) {
        return;
    }
    (void)OH_AudioCapturer_Stop(capturer_);
    (void)OH_AudioCapturer_Flush(capturer_);
    state_ = State::Stopped;
    OH_LOG_INFO(LOG_APP, "[Mic] capture stopped");
}

void MicCaptureStream::Close() {
    {
        // After this no callback reaches the sink: a running one finishes first (it holds g_liveMutex).
        std::lock_guard<std::mutex> live(g_liveMutex);
        liveStreams().erase(this);
    }
    OH_AudioCapturer* capturer = nullptr;
    OH_AudioStreamBuilder* builder = nullptr;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (state_ == State::Closed) {
            return;
        }
        capturer = capturer_;
        builder = builder_;
        capturer_ = nullptr;
        builder_ = nullptr;
        state_ = State::Closed;
    }
    if (capturer) {
        (void)OH_AudioCapturer_Stop(capturer);
        (void)OH_AudioCapturer_Release(capturer);
    }
    if (builder) {
        (void)OH_AudioStreamBuilder_Destroy(builder);
    }
    OH_LOG_INFO(LOG_APP, "[Mic] capturer released");
}

MicCaptureStream::State MicCaptureStream::state() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return state_;
}

void MicCaptureStream::OnReadData(OH_AudioCapturer* /*capturer*/, void* userData, void* buffer, int32_t length) {
    if (buffer == nullptr || length <= 0) {
        return;
    }
    std::lock_guard<std::mutex> live(g_liveMutex);
    const auto* stream = static_cast<const MicCaptureStream*>(userData);
    if (liveStreams().count(stream) == 0) {
        return;
    }
    stream->sink_(static_cast<const uint8_t*>(buffer), static_cast<size_t>(length));
}

void MicCaptureStream::OnInterrupt(OH_AudioCapturer* /*capturer*/, void* userData,
                                   OH_AudioInterrupt_ForceType /*type*/, OH_AudioInterrupt_Hint hint) {
    // Take an owner under the live mutex, act after releasing it: Start/Stop never run inside g_liveMutex.
    std::shared_ptr<MicCaptureStream> stream;
    {
        std::lock_guard<std::mutex> live(g_liveMutex);
        const auto it = liveStreams().find(static_cast<const MicCaptureStream*>(userData));
        if (it != liveStreams().end()) {
            stream = it->second.lock();
        }
    }
    if (!stream) {
        return;
    }
    OH_LOG_INFO(LOG_APP, "[Mic] interrupt hint=%{public}d", static_cast<int>(hint));
    if (hint == AUDIOSTREAM_INTERRUPT_HINT_PAUSE || hint == AUDIOSTREAM_INTERRUPT_HINT_STOP) {
        std::lock_guard<std::mutex> lock(stream->mutex_);
        if (stream->state_ == State::Running) {
            stream->state_ = State::Interrupted;
            stream->interrupted_ = true;
        }
        return;
    }
    if (hint == AUDIOSTREAM_INTERRUPT_HINT_RESUME) {
        std::lock_guard<std::mutex> lock(stream->mutex_);
        const bool resume = stream->interrupted_ && stream->state_ == State::Interrupted;
        stream->interrupted_ = false;
        if (resume) {
            stream->state_ = State::Stopped;
            (void)stream->StartLocked();
        }
    }
}
