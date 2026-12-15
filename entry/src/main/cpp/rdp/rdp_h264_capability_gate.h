#ifndef RDP_H264_CAPABILITY_GATE_H
#define RDP_H264_CAPABILITY_GATE_H

#include <cstdint>

constexpr int kRdpH264RequiredPerformanceGainPermille = 300;

enum class RdpH264GateReason {
    Ready,
    StatsUnavailable,
    GraphicsModeDisabled,
    GraphicsFallbackActive,
    GraphicsUnavailable,
    H264NotBuilt,
    GfxResetMatrixPending,
    Avc420LifecyclePending,
    Avc420CompositionPending,
    DeviceProfileUnsupported,
    PerformanceEvidenceMissing,
    PerformanceGainInsufficient,
    StabilityMatrixPending,
    PolicyDisabled,
    Avc444LifecyclePending,
    Avc444CompositionPending,
    DirectTextureLifecyclePending,
    CrossSurfaceZeroCopyPending,
};

struct RdpH264CapabilityEvidence {
    bool requestedApplied = false;
    bool automaticGraphicsMode = false;
    bool scopedFallbackActive = false;
    bool graphicsAvailable = false;
    bool compiledH264 = false;
    bool negotiationAllowed = false;

    // These values require verified device results. Neither requested flags nor observed wire
    // codecs establish compositing, stability, or a comparable end-to-end p95 measurement.
    bool gfxResetMatrixPassed = false;
    bool avc420LifecyclePassed = false;
    bool avc420CompositionSupported = false;
    bool deviceProfileSupported = false;
    uint32_t gdiDamageP95Us = 0;
    uint32_t hardwareP95Us = 0;
    bool stabilityMatrixPassed = false;
    bool avc444LifecyclePassed = false;
    bool avc444CompositionSupported = false;
    bool directTextureLifecyclePassed = false;
    bool crossSurfaceZeroCopyPassed = false;
};

struct RdpH264CapabilitySnapshot {
    bool avc420Enabled = false;
    bool avc444Enabled = false;
    bool directTextureEnabled = false;
    bool performanceEvidenceAvailable = false;
    int performanceGainPermille = 0;
    RdpH264GateReason avc420Reason = RdpH264GateReason::StatsUnavailable;
    RdpH264GateReason avc444Reason = RdpH264GateReason::StatsUnavailable;
    RdpH264GateReason directTextureReason = RdpH264GateReason::StatsUnavailable;
};

inline RdpH264GateReason RdpH264Avc420Reason(const RdpH264CapabilityEvidence& evidence,
                                           const RdpH264CapabilitySnapshot& snapshot) {
    if (!evidence.requestedApplied) return RdpH264GateReason::StatsUnavailable;
    if (!evidence.automaticGraphicsMode) return RdpH264GateReason::GraphicsModeDisabled;
    if (evidence.scopedFallbackActive) return RdpH264GateReason::GraphicsFallbackActive;
    if (!evidence.graphicsAvailable) return RdpH264GateReason::GraphicsUnavailable;
    if (!evidence.compiledH264) return RdpH264GateReason::H264NotBuilt;
    if (!evidence.gfxResetMatrixPassed) return RdpH264GateReason::GfxResetMatrixPending;
    if (!evidence.avc420LifecyclePassed) return RdpH264GateReason::Avc420LifecyclePending;
    if (!evidence.avc420CompositionSupported) return RdpH264GateReason::Avc420CompositionPending;
    if (!evidence.deviceProfileSupported) return RdpH264GateReason::DeviceProfileUnsupported;
    if (!snapshot.performanceEvidenceAvailable) return RdpH264GateReason::PerformanceEvidenceMissing;
    if (snapshot.performanceGainPermille < kRdpH264RequiredPerformanceGainPermille) {
        return RdpH264GateReason::PerformanceGainInsufficient;
    }
    if (!evidence.stabilityMatrixPassed) return RdpH264GateReason::StabilityMatrixPending;
    if (!evidence.negotiationAllowed) return RdpH264GateReason::PolicyDisabled;
    return RdpH264GateReason::Ready;
}

inline RdpH264CapabilitySnapshot EvaluateRdpH264Capabilities(const RdpH264CapabilityEvidence& evidence) {
    RdpH264CapabilitySnapshot snapshot;
    snapshot.performanceEvidenceAvailable = evidence.gdiDamageP95Us > 0 && evidence.hardwareP95Us > 0;
    if (snapshot.performanceEvidenceAvailable && evidence.hardwareP95Us < evidence.gdiDamageP95Us) {
        const uint64_t improvementUs = evidence.gdiDamageP95Us - evidence.hardwareP95Us;
        snapshot.performanceGainPermille = static_cast<int>(improvementUs * 1000 / evidence.gdiDamageP95Us);
    }
    snapshot.avc420Reason = RdpH264Avc420Reason(evidence, snapshot);
    snapshot.avc420Enabled = snapshot.avc420Reason == RdpH264GateReason::Ready;
    if (!snapshot.avc420Enabled) {
        snapshot.avc444Reason = snapshot.avc420Reason;
        snapshot.directTextureReason = snapshot.avc420Reason;
        return snapshot;
    }

    if (!evidence.avc444LifecyclePassed) {
        snapshot.avc444Reason = RdpH264GateReason::Avc444LifecyclePending;
    } else if (!evidence.avc444CompositionSupported) {
        snapshot.avc444Reason = RdpH264GateReason::Avc444CompositionPending;
    } else {
        snapshot.avc444Reason = RdpH264GateReason::Ready;
        snapshot.avc444Enabled = true;
    }
    if (!evidence.directTextureLifecyclePassed) {
        snapshot.directTextureReason = RdpH264GateReason::DirectTextureLifecyclePending;
    } else if (!evidence.crossSurfaceZeroCopyPassed) {
        snapshot.directTextureReason = RdpH264GateReason::CrossSurfaceZeroCopyPending;
    } else {
        snapshot.directTextureReason = RdpH264GateReason::Ready;
        snapshot.directTextureEnabled = true;
    }
    return snapshot;
}

inline const char* RdpH264GateReasonName(RdpH264GateReason reason) {
    switch (reason) {
        case RdpH264GateReason::Ready: return "ready";
        case RdpH264GateReason::StatsUnavailable: return "stats-unavailable";
        case RdpH264GateReason::GraphicsModeDisabled: return "graphics-mode-disabled";
        case RdpH264GateReason::GraphicsFallbackActive: return "graphics-fallback-active";
        case RdpH264GateReason::GraphicsUnavailable: return "rdpgfx-unavailable";
        case RdpH264GateReason::H264NotBuilt: return "h264-not-built";
        case RdpH264GateReason::GfxResetMatrixPending: return "gfx-reset-matrix-pending";
        case RdpH264GateReason::Avc420LifecyclePending: return "avc420-lifecycle-pending";
        case RdpH264GateReason::Avc420CompositionPending: return "avc420-composition-pending";
        case RdpH264GateReason::DeviceProfileUnsupported: return "device-profile-unsupported";
        case RdpH264GateReason::PerformanceEvidenceMissing: return "performance-evidence-missing";
        case RdpH264GateReason::PerformanceGainInsufficient: return "performance-gain-insufficient";
        case RdpH264GateReason::StabilityMatrixPending: return "stability-matrix-pending";
        case RdpH264GateReason::PolicyDisabled: return "h264-policy-disabled";
        case RdpH264GateReason::Avc444LifecyclePending: return "avc444-lifecycle-pending";
        case RdpH264GateReason::Avc444CompositionPending: return "avc444-composition-pending";
        case RdpH264GateReason::DirectTextureLifecyclePending: return "direct-texture-lifecycle-pending";
        case RdpH264GateReason::CrossSurfaceZeroCopyPending: return "cross-surface-zero-copy-pending";
    }
    return "unknown";
}

#endif
