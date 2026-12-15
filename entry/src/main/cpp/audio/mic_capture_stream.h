/**
 * mic_capture_stream.h — the local microphone for one remote session's uplink (RDP audin, RustDesk voice call).
 *
 * One OHAudio capturer in the voice-communication source, so the system's echo cancellation keeps the remote
 * audio we play from going back to the remote. S16LE interleaved PCM at the rate and channel count the protocol
 * asked for reaches the sink on the capturer's own thread.
 *
 * Teardown is synchronous: once Close() returns no sink call is running and none will start, so the owner may
 * free whatever the sink touches. The sink must not call Close() or Stop() itself.
 */
#ifndef MIC_CAPTURE_STREAM_H
#define MIC_CAPTURE_STREAM_H

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <ohaudio/native_audiocapturer.h>
#include <ohaudio/native_audiostreambuilder.h>

class MicCaptureStream : public std::enable_shared_from_this<MicCaptureStream> {
public:
    using Sink = std::function<void(const uint8_t* data, size_t size)>;

    enum class State { Idle, Running, Stopped, Interrupted, Failed, Closed };

    /** Builds the capturer without starting it; nullptr when the platform refuses (no permission, no device). */
    static std::shared_ptr<MicCaptureStream> Create(uint32_t sampleRate, uint16_t channels, Sink sink);
    ~MicCaptureStream();

    MicCaptureStream(const MicCaptureStream&) = delete;
    MicCaptureStream& operator=(const MicCaptureStream&) = delete;

    /** 0 on success. Starting a running stream is a no-op. */
    int Start();
    /** Stops capturing (the system privacy indicator goes off); the stream can start again. */
    void Stop();
    /** Unpublishes the sink, waits for a running sink call, then releases the capturer. Idempotent. */
    void Close();

    State state() const;
    uint32_t sampleRate() const { return sampleRate_; }
    uint16_t channels() const { return channels_; }

    /** Pure validation shared with the protocol backends: the PCM formats this stream can open. */
    static bool SupportsFormat(uint32_t sampleRate, uint16_t channels, uint16_t bitsPerSample);

    // Platform callbacks (C ABI); public only so the .cpp can take their address.
    static void OnReadData(OH_AudioCapturer* capturer, void* userData, void* buffer, int32_t length);
    static void OnInterrupt(OH_AudioCapturer* capturer, void* userData, OH_AudioInterrupt_ForceType type,
                            OH_AudioInterrupt_Hint hint);

private:
    MicCaptureStream(uint32_t sampleRate, uint16_t channels, Sink sink);
    bool Build();
    int StartLocked(); // Requires mutex_.

    const uint32_t sampleRate_;
    const uint16_t channels_;
    Sink sink_;
    mutable std::mutex mutex_;
    OH_AudioCapturer* capturer_ = nullptr;
    OH_AudioStreamBuilder* builder_ = nullptr;
    State state_ = State::Idle;
    bool interrupted_ = false;
};

#endif // MIC_CAPTURE_STREAM_H
