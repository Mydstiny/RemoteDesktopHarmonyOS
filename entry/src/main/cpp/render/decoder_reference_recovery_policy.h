#ifndef DECODER_REFERENCE_RECOVERY_POLICY_H
#define DECODER_REFERENCE_RECOVERY_POLICY_H

#include <atomic>
#include <cstdint>

namespace Render {

// A dropped inter frame breaks the HEVC/H.264 reference chain. RustDesk
// hosts only send an IDR on request, so the receiver must ask for one, but
// not once per dropped frame.
constexpr uint64_t kReferenceRecoveryCoalesceMs = 1000;

class ReferenceRecoveryThrottle final {
public:
    /** True for the caller that wins the request slot at nowMs. */
    bool tryAcquire(uint64_t nowMs) {
        uint64_t previous = lastRequestAtMs_.load(std::memory_order_acquire);
        while (previous == 0 || nowMs - previous >= kReferenceRecoveryCoalesceMs) {
            if (lastRequestAtMs_.compare_exchange_weak(
                    previous, nowMs == 0 ? 1 : nowMs,
                    std::memory_order_acq_rel, std::memory_order_acquire)) {
                return true;
            }
        }
        return false;
    }

private:
    std::atomic<uint64_t> lastRequestAtMs_ {0};
};

// The hardware decoder can keep accepting input while emitting nothing (the
// platform logs "Ref frame lost" for every frame). The submit result is then
// success, so pressure telemetry looks healthy while the picture is frozen.
// Watch accepted input against rendered output instead.
constexpr uint64_t kOutputStallMs = 1500;
constexpr uint64_t kOutputStallMinInputs = 15;

class DecoderOutputStallWatch final {
public:
    /**
     * Feed cumulative counters for one decoder generation. Returns true when
     * at least kOutputStallMinInputs frames were accepted and no output was
     * rendered for kOutputStallMs; the watch then re-arms from that point.
     */
    bool observe(uint64_t nowMs, uint64_t decoderGeneration,
                 uint64_t acceptedInputs, uint64_t renderedOutputs) {
        if (!armed_ || decoderGeneration != generation_ ||
            acceptedInputs < baselineInputs_ || renderedOutputs < lastOutputs_) {
            rearm(nowMs, decoderGeneration, acceptedInputs, renderedOutputs);
            return false;
        }
        if (renderedOutputs != lastOutputs_) {
            rearm(nowMs, decoderGeneration, acceptedInputs, renderedOutputs);
            return false;
        }
        if (acceptedInputs - baselineInputs_ < kOutputStallMinInputs ||
            nowMs - sinceMs_ < kOutputStallMs) {
            return false;
        }
        rearm(nowMs, decoderGeneration, acceptedInputs, renderedOutputs);
        return true;
    }

private:
    void rearm(uint64_t nowMs, uint64_t decoderGeneration,
               uint64_t acceptedInputs, uint64_t renderedOutputs) {
        armed_ = true;
        generation_ = decoderGeneration;
        baselineInputs_ = acceptedInputs;
        lastOutputs_ = renderedOutputs;
        sinceMs_ = nowMs;
    }

    bool armed_ = false;
    uint64_t generation_ = 0;
    uint64_t baselineInputs_ = 0;
    uint64_t lastOutputs_ = 0;
    uint64_t sinceMs_ = 0;
};

} // namespace Render

#endif // DECODER_REFERENCE_RECOVERY_POLICY_H
