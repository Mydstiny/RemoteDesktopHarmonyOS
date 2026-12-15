#include "test_runner.h"
#include "audio/audio_queue_policy.h"

RDP_TEST_CASE(audio_queue_policy_converts_ms_to_frame_aligned_bytes) {
    RDP_ASSERT(AudioBytesForDurationMs(48000, 2, 120) == 23040);
    RDP_ASSERT(AudioBytesForDurationMs(44100, 2, 120) == 21168);
    RDP_ASSERT(AudioBytesForDurationMs(48000, 1, 5) == 480);
}

RDP_TEST_CASE(audio_queue_policy_requires_prebuffer_before_playback) {
    AudioQueuePolicyConfig cfg;
    cfg.sampleRate = 48000;
    cfg.channels = 2;
    cfg.prebufferMs = 120;

    RDP_ASSERT(!ShouldReleaseAudioFromPrebuffer(cfg, 0));
    RDP_ASSERT(!ShouldReleaseAudioFromPrebuffer(cfg, 23039));
    RDP_ASSERT(ShouldReleaseAudioFromPrebuffer(cfg, 23040));
}

RDP_TEST_CASE(audio_queue_policy_limits_buffer_by_latency_budget) {
    AudioQueuePolicyConfig cfg;
    cfg.sampleRate = 48000;
    cfg.channels = 2;
    cfg.maxBufferMs = 500;

    RDP_ASSERT(MaxAudioQueueBytes(cfg) == 96000);
    RDP_ASSERT(AudioDropBytesForOverflow(cfg, 90000, 1920) == 0);
    RDP_ASSERT(AudioDropBytesForOverflow(cfg, 96000, 1920) == 1920);
    RDP_ASSERT(AudioDropBytesForOverflow(cfg, 95000, 4000) == 3000);
}

RDP_TEST_CASE(audio_queue_policy_keeps_small_packets_low_latency) {
    RDP_ASSERT(AudioDurationMsForBytes(48000, 2, 3840) == 20);
    RDP_ASSERT(RecommendedPrebufferMsForIncomingChunk(48000, 2, 3840) == 120);
    RDP_ASSERT(RecommendedMaxBufferMsForPrebuffer(120) == 500);
}

RDP_TEST_CASE(audio_queue_policy_expands_prebuffer_for_rdp_sized_packets) {
    RDP_ASSERT(AudioDurationMsForBytes(44100, 2, 32768) == 185);
    RDP_ASSERT(RecommendedPrebufferMsForIncomingChunk(44100, 2, 32768) == 300);

    const AudioQueuePolicyConfig cfg = AudioQueuePolicyForIncomingPcm(44100, 2, 32768);
    RDP_ASSERT(cfg.sampleRate == 44100);
    RDP_ASSERT(cfg.channels == 2);
    RDP_ASSERT(cfg.prebufferMs == 300);
    RDP_ASSERT(cfg.maxBufferMs == 800);
}

RDP_TEST_CASE(audio_queue_policy_keeps_interactive_streams_near_the_picture) {
    // Mac 高性能: 10 ms packets get a 40 ms start and a 150 ms ceiling whatever their size.
    const AudioQueuePolicyConfig interactive =
        AudioQueuePolicyFor(AudioLatencyProfile::Interactive, 48000, 2, 1920);
    RDP_ASSERT(interactive.prebufferMs == 40);
    RDP_ASSERT(interactive.maxBufferMs == 150);
    RDP_ASSERT(MaxAudioQueueBytes(interactive) == 28800);
    RDP_ASSERT(ShouldReleaseAudioFromPrebuffer(interactive, 7680));
    RDP_ASSERT(!ShouldReleaseAudioFromPrebuffer(interactive, 7679));
    // Buffered keeps the chunk-sized policy.
    const AudioQueuePolicyConfig buffered =
        AudioQueuePolicyFor(AudioLatencyProfile::Buffered, 44100, 2, 32768);
    RDP_ASSERT(buffered.prebufferMs == RecommendedPrebufferMsForIncomingChunk(44100, 2, 32768));
    RDP_ASSERT(buffered.maxBufferMs == RecommendedMaxBufferMsForPrebuffer(buffered.prebufferMs));
}

RDP_TEST_CASE(audio_queue_policy_trims_interactive_backlog_gently) {
    const AudioQueuePolicyConfig cfg = AudioQueuePolicyFor(AudioLatencyProfile::Interactive, 48000, 2, 1920);
    // 40 ms target, 20 ms slack: 60 ms of floor stays, more is trimmed 10 ms at a time.
    RDP_ASSERT(InteractiveAudioTrimBytes(cfg, 0) == 0);
    RDP_ASSERT(InteractiveAudioTrimBytes(cfg, AudioBytesForDurationMs(48000, 2, 60)) == 0);
    RDP_ASSERT(InteractiveAudioTrimBytes(cfg, AudioBytesForDurationMs(48000, 2, 120)) == 1920);
    RDP_ASSERT(InteractiveAudioTrimBytes(cfg, AudioBytesForDurationMs(48000, 2, 60) + 4) == 1920);
    // Just above the target with no slack configured would trim only the frame-aligned excess.
    AudioQueuePolicyConfig tight = cfg;
    tight.prebufferMs = 100;
    RDP_ASSERT(InteractiveAudioTrimBytes(tight, AudioBytesForDurationMs(48000, 2, 100)) == 0);
}
