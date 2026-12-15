#ifndef DECODER_RECOVERY_POLICY_H
#define DECODER_RECOVERY_POLICY_H

#include <cstdint>

namespace Render {

constexpr uint32_t kMaxDecoderRecoveryAttemptsPerBinding = 2;

// A hardware codec can keep taking input after a keyframe yet never produce
// another picture, with no error callback. Both limits must pass, so a quiet
// screen that sends few frames is not mistaken for a stall.
constexpr uint64_t kDecoderStallInputFrames = 60;
constexpr uint64_t kDecoderStallMs = 1500;
// A rebuilt decoder that has shown this many pictures earned its budget back.
constexpr uint64_t kDecoderRecoveryProvenOutputs = 600;

class DecoderOutputStallDetector final {
  public:
    // Call after each accepted frame with running totals. Returns true once
    // per stall; the caller then rebuilds the decoder.
    bool observe(uint64_t inputs, uint64_t outputs, uint64_t nowMs) {
        if (!seeded_ || outputs != outputs_ || inputs < inputsAtOutput_ || nowMs < outputAtMs_) {
            seeded_ = true;
            outputs_ = outputs;
            inputsAtOutput_ = inputs;
            outputAtMs_ = nowMs;
            return false;
        }
        if (inputs - inputsAtOutput_ < kDecoderStallInputFrames ||
            nowMs - outputAtMs_ < kDecoderStallMs) {
            return false;
        }
        seeded_ = false;
        return true;
    }
    void reset() { seeded_ = false; }

  private:
    bool seeded_ = false;
    uint64_t outputs_ = 0;
    uint64_t inputsAtOutput_ = 0;
    uint64_t outputAtMs_ = 0;
};

inline bool ShouldRequestDecoderRecoveryAfterForegroundRestore(bool foregroundRestore,
                                                               int64_t decoderHandle,
                                                               int64_t rendererHandle) {
    return foregroundRestore && decoderHandle > 0 && rendererHandle > 0;
}

inline bool ShouldDecodeFrameTriggerRecovery(bool recoveryRequested, bool frameIsKeyframe) {
    return recoveryRequested && frameIsKeyframe;
}

inline bool ShouldDropFrameWhileWaitingRecoveryKeyframe(bool recoveryRequested, bool frameIsKeyframe) {
    return recoveryRequested && !frameIsKeyframe;
}

inline bool ShouldArmDecoderRecovery(bool alreadyRequested, bool terminal) {
    return !alreadyRequested && !terminal;
}

inline bool CanStartDecoderRecovery(uint32_t attempts, bool terminal) {
    return !terminal && attempts < kMaxDecoderRecoveryAttemptsPerBinding;
}

inline bool ShouldEnterTerminalDecoderRecovery(bool recreated, uint32_t attempts) {
    return !recreated || attempts >= kMaxDecoderRecoveryAttemptsPerBinding;
}

/** A platform decoder and its NativeImage surface have fixed output geometry. */
inline bool ShouldRecreateDecoderForFrameGeometry(int currentWidth,
                                                  int currentHeight,
                                                  int frameWidth,
                                                  int frameHeight) {
    return frameWidth > 0 && frameHeight > 0 &&
        currentWidth > 0 && currentHeight > 0 &&
        (currentWidth != frameWidth || currentHeight != frameHeight);
}

} // namespace Render

#endif // DECODER_RECOVERY_POLICY_H
