/** Project engine/capability vocabulary. No wire protocol or runtime proof is implied. */
#ifndef VNC_ENGINE_TYPES_H
#define VNC_ENGINE_TYPES_H
#include "extensions/protocol_adapter.h"
#include <cstdint>
#include <string>
#include <vector>

enum class VncEngineKind : uint8_t { StandardRfb = 0, AppleScreenSharing = 1, Companion = 2 };
enum class VncAudioPolicy : uint8_t { Off = 0, SystemAudio = 1 };
enum class VncOperationStatus : uint8_t {
    Accepted = 0, Unsupported, NotReady, Denied, StaleGeneration, InvalidRequest, Failed
};
struct VncOperationResult {
    VncOperationStatus status = VncOperationStatus::Unsupported;
    std::string code;
    // Accepted means admitted, never remote delivery/acknowledgement.
    bool accepted() const { return status == VncOperationStatus::Accepted; }
};
enum class VncCapabilityState : uint8_t { Unknown, Probing, Supported, Unsupported, Failed, Stale };
enum class VncCapabilityEvidence : uint8_t { None, Build, PlatformDeclaration, Initialized, Decoded, Presented, Peer };
struct VncCapability {
    VncCapabilityState state = VncCapabilityState::Unknown;
    VncCapabilityEvidence evidence = VncCapabilityEvidence::None;
    std::string reason;
};
struct VncEngineCapabilities {
    uint32_t schema = 1;
    VncEngineKind engine = VncEngineKind::StandardRfb;
    // Declared outputs only. These never prove server negotiation or decoding.
    std::vector<CodecType> declaredVideoOutputs;
    bool producesOwnedRawFrames = false;
    bool producesEncodedAccessUnits = false;
    bool producesOwnedPlanarFrames = false;
    VncCapability audio;
    VncCapability liveVideoReconfigure;
    VncCapability remoteResolution;
    VncCapability virtualDisplay;
    VncCapability privacy;
    bool declaresVideoOutput(CodecType codec) const {
        for (const auto value : declaredVideoOutputs) if (value == codec) return true;
        return false;
    }
};
inline VncEngineCapabilities standardRfbBuildCapabilities() {
    VncEngineCapabilities result;
    result.declaredVideoOutputs = {CodecType::RAW_BGRA};
    result.producesOwnedRawFrames = true;
    const VncCapability unsupported {VncCapabilityState::Unsupported,
        VncCapabilityEvidence::Build, "E-VNC-STANDARD-UNSUPPORTED"};
    result.audio = result.liveVideoReconfigure = result.remoteResolution =
        result.virtualDisplay = result.privacy = unsupported;
    return result;
}
static_assert(static_cast<int>(CodecType::AUTO) == -1 && static_cast<int>(CodecType::H264) == 0 &&
    static_cast<int>(CodecType::H265) == 1 && static_cast<int>(CodecType::VP8) == 2 &&
    static_cast<int>(CodecType::VP9) == 3 && static_cast<int>(CodecType::AV1) == 4 &&
    static_cast<int>(CodecType::RAW_BGRA) == 5, "Existing video codec ABI must not be renumbered");
#endif
