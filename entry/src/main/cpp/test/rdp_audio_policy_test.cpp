#include "test_runner.h"
#include "rdp/rdp_audio_policy.h"

RDP_TEST_CASE(rdp_audio_policy_accepts_only_s16_pcm) {
    RdpAudioPcmDecision ok = evaluateRdpAudioPcm(48000, 2, 16, 4096);
    RDP_ASSERT(ok.accepted);
    RDP_ASSERT(ok.bytesToSubmit == 4096);

    RdpAudioPcmDecision rejected = evaluateRdpAudioPcm(48000, 2, 8, 4096);
    RDP_ASSERT(!rejected.accepted);
    RDP_ASSERT(rejected.bytesToSubmit == 0);
}

RDP_TEST_CASE(rdp_audio_policy_rejects_invalid_rate_or_channels) {
    RDP_ASSERT(!evaluateRdpAudioPcm(0, 2, 16, 4096).accepted);
    RDP_ASSERT(!evaluateRdpAudioPcm(48000, 0, 16, 4096).accepted);
    RDP_ASSERT(!evaluateRdpAudioPcm(48000, 9, 16, 4096).accepted);
}

RDP_TEST_CASE(rdp_audio_policy_trims_to_complete_s16_frames) {
    RdpAudioPcmDecision decision = evaluateRdpAudioPcm(44100, 2, 16, 4097);
    RDP_ASSERT(decision.accepted);
    RDP_ASSERT(decision.bytesToSubmit == 4096);
}

RDP_TEST_CASE(rdp_audio_policy_rejects_zero_or_too_small_pcm) {
    RDP_ASSERT(!evaluateRdpAudioPcm(44100, 2, 16, 0).accepted);
    RDP_ASSERT(!evaluateRdpAudioPcm(44100, 2, 16, 3).accepted);
}

RDP_TEST_CASE(rdp_audio_volume_full_keeps_every_sample) {
    int16_t samples[] = {32767, -32768, 1, -1};
    applyRdpAudioVolume(samples, 4, 2, kRdpAudioFullVolume);
    RDP_ASSERT(samples[0] == 32767);
    RDP_ASSERT(samples[1] == -32768);
    RDP_ASSERT(samples[2] == 1);
    RDP_ASSERT(samples[3] == -1);
}

RDP_TEST_CASE(rdp_audio_volume_zero_is_silence) {
    int16_t samples[] = {32767, -32768};
    applyRdpAudioVolume(samples, 2, 2, 0);
    RDP_ASSERT(samples[0] == 0);
    RDP_ASSERT(samples[1] == 0);
}

RDP_TEST_CASE(rdp_audio_volume_scales_stereo_channels_separately) {
    // Low word left at full, high word right at half: the square gives a quarter of the amplitude.
    int16_t samples[] = {16000, 16000};
    applyRdpAudioVolume(samples, 2, 2, 0x8000FFFFu);
    RDP_ASSERT(samples[0] == 16000);
    RDP_ASSERT(samples[1] >= 3999 && samples[1] <= 4001);
}

RDP_TEST_CASE(rdp_audio_volume_mono_uses_the_louder_word) {
    int16_t samples[] = {16000, 16000};
    applyRdpAudioVolume(samples, 2, 1, 0x0000FFFFu);
    RDP_ASSERT(samples[0] == 16000);
    RDP_ASSERT(samples[1] == 16000);
}
