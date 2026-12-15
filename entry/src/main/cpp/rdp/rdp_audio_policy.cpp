#include "rdp_audio_policy.h"

namespace {
constexpr uint16_t kSupportedBitsPerSample = 16;
constexpr uint16_t kMaxChannels = 8;
constexpr size_t kBytesPerSample = 2;

RdpAudioPcmDecision reject(const char* reason) {
    return {false, 0, reason};
}

constexpr int64_t kFullGain = 0xFFFF;

int64_t gainForVolumeWord(uint32_t word) {
    return (static_cast<int64_t>(word) * word) / kFullGain;
}
}

RdpAudioPcmDecision evaluateRdpAudioPcm(uint32_t sampleRate, uint16_t channels,
                                        uint16_t bitsPerSample, size_t byteCount) {
    if (sampleRate == 0) {
        return reject("invalid_sample_rate");
    }
    if (channels == 0 || channels > kMaxChannels) {
        return reject("invalid_channels");
    }
    if (bitsPerSample != kSupportedBitsPerSample) {
        return reject("unsupported_bits_per_sample");
    }

    const size_t frameBytes = static_cast<size_t>(channels) * kBytesPerSample;
    const size_t alignedBytes = byteCount - (byteCount % frameBytes);
    if (alignedBytes == 0) {
        return reject("empty_or_incomplete_frame");
    }
    return {true, alignedBytes, "accepted"};
}

void applyRdpAudioVolume(int16_t* samples, size_t sampleCount, uint16_t channels, uint32_t volume) {
    if (samples == nullptr || channels == 0) {
        return;
    }
    const uint32_t left = volume & 0xFFFFu;
    const uint32_t right = volume >> 16;
    const int64_t leftGain = gainForVolumeWord(channels == 2 ? left : (left > right ? left : right));
    const int64_t rightGain = channels == 2 ? gainForVolumeWord(right) : leftGain;
    for (size_t index = 0; index < sampleCount; index++) {
        const int64_t gain = (index % 2 == 0) ? leftGain : rightGain;
        samples[index] = static_cast<int16_t>(samples[index] * gain / kFullGain);
    }
}
