#include "vnc_engine_factory.h"
#include "vnc_rfb_engine.h"
#include "common/network_generation_fence.h"
#include <utility>
VncEngineCreation VncEngineFactory::create(VncEngineKind kind, const ConnectionConfig& config,
                                           VncEngineCallbacks callbacks, uint64_t networkGeneration) {
    if (kind != VncEngineKind::StandardRfb) {
        return {nullptr, {VncOperationStatus::Unsupported, "E-VNC-ENGINE-UNAVAILABLE"}};
    }
    if (callbacks.encodedVideo || callbacks.compressedAudio || callbacks.pcmAudio) {
        return {nullptr, {VncOperationStatus::Unsupported, "E-VNC-MEDIA-SINK-UNAVAILABLE"}};
    }
    const auto generation = networkGeneration ? networkGeneration :
        remotedesk::net::ProcessNetworkGenerationFence().snapshot().generation;
    if (callbacks.ownedRawVideo && (!callbacks.rawScope.valid() ||
        callbacks.rawScope.engine != kind || callbacks.rawScope.network != generation || callbacks.borrowedVideo)) {
        return {nullptr, {VncOperationStatus::InvalidRequest, "E-VNC-MEDIA-SCOPE"}};
    }
    return {std::make_shared<VncRfbEngine>(config, std::move(callbacks), generation),
        {VncOperationStatus::Accepted, "VNC-ENGINE-CREATED"}};
}
