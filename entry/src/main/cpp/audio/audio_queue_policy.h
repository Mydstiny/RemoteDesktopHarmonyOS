#ifndef AUDIO_QUEUE_POLICY_H
#define AUDIO_QUEUE_POLICY_H

#include <cstddef>
#include <cstdint>

struct AudioQueuePolicyConfig {
    int sampleRate {48000};
    int channels {2};
    uint32_t prebufferMs {120};
    uint32_t maxBufferMs {500};
};

// Buffered: jitter-tolerant playback sized from each incoming chunk (RDP, RustDesk).
// Interactive: a steady 10 ms stream on a near network (Mac 高性能), kept close to the picture.
enum class AudioLatencyProfile { Buffered, Interactive };

constexpr uint32_t kInteractiveAudioPrebufferMs = 40;
constexpr uint32_t kInteractiveAudioMaxBufferMs = 150;
constexpr uint32_t kInteractiveAudioCallbackMs = 10;

size_t AudioBytesForDurationMs(int sampleRate, int channels, uint32_t durationMs);
uint32_t AudioDurationMsForBytes(int sampleRate, int channels, size_t bytes);
uint32_t RecommendedPrebufferMsForIncomingChunk(int sampleRate, int channels, size_t incomingBytes);
uint32_t RecommendedMaxBufferMsForPrebuffer(uint32_t prebufferMs);
AudioQueuePolicyConfig AudioQueuePolicyForIncomingPcm(int sampleRate, int channels,
                                                      size_t incomingBytes);
AudioQueuePolicyConfig AudioQueuePolicyFor(AudioLatencyProfile profile, int sampleRate, int channels,
                                           size_t incomingBytes);
// Interactive streams keep whatever backlog a burst left, since packets arrive as fast as they play. Given the
// smallest queue seen over a window of at least kInteractiveAudioTrimWindowMs, returns the bytes to drop now to
// move back toward the prebuffer target (at most kInteractiveAudioTrimStepMs at a time, frame aligned); 0 when
// the queue stayed within kInteractiveAudioTrimSlackMs of the target.
constexpr uint32_t kInteractiveAudioTrimWindowMs = 1000;
constexpr uint32_t kInteractiveAudioTrimSlackMs = 20;
constexpr uint32_t kInteractiveAudioTrimStepMs = 10;
size_t InteractiveAudioTrimBytes(const AudioQueuePolicyConfig& config, size_t windowMinimumQueuedBytes);
size_t MaxAudioQueueBytes(const AudioQueuePolicyConfig& config);
size_t AudioQueueCapacityBytes(AudioLatencyProfile profile, int sampleRate, int channels);
bool ShouldReleaseAudioFromPrebuffer(const AudioQueuePolicyConfig& config, size_t queuedBytes);
size_t AudioDropBytesForOverflow(const AudioQueuePolicyConfig& config, size_t queuedBytes,
                                 size_t incomingBytes);

#endif // AUDIO_QUEUE_POLICY_H
