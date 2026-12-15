#ifndef RDP_AUDIO_POLICY_H
#define RDP_AUDIO_POLICY_H

#include <cstddef>
#include <cstdint>

struct RdpAudioPcmDecision {
    bool accepted;
    size_t bytesToSubmit;
    const char* reason;
};

RdpAudioPcmDecision evaluateRdpAudioPcm(uint32_t sampleRate, uint16_t channels,
                                        uint16_t bitsPerSample, size_t byteCount);

// MS-RDPEA volume: low word left, high word right; 0xFFFF is full, 0 is silence.
constexpr uint32_t kRdpAudioFullVolume = 0xFFFFFFFFu;

// Applies a remote session volume to interleaved S16 PCM in place. Stereo uses each channel's word; other
// layouts use the louder word, as the protocol has no volume for them. The protocol's value is logarithmic
// (equal steps sound equal), so the amplitude is the squared fraction: half the slider is about -12 dB.
void applyRdpAudioVolume(int16_t* samples, size_t sampleCount, uint16_t channels, uint32_t volume);

#endif // RDP_AUDIO_POLICY_H
