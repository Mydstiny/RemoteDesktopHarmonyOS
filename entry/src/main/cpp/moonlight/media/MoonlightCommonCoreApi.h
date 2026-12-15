#ifndef REMOTEDESK_MOONLIGHT_COMMON_CORE_API_H
#define REMOTEDESK_MOONLIGHT_COMMON_CORE_API_H

#include "moonlight/core/MoonlightCoreSlot.h"
#include "moonlight/upstream/moonlight-common-c/src/Limelight.h"

#include <cstddef>
#include <cstdint>

namespace remotedesk::moonlight {

// Both modules use the same pinned Limelight ABI. Only this table crosses the
// library boundary; connection state and vendor exports remain private.
struct MoonlightCommonCoreApi final {
    std::uint32_t version;
    std::size_t size;
    decltype(&LiStartConnection) startConnection;
    decltype(&LiInterruptConnection) interruptConnection;
    decltype(&LiStopConnection) stopConnection;
    decltype(&LiRequestIdrFrame) requestIdrFrame;
    void (*clearRemoteInputSecrets)() noexcept;
    decltype(&LiGetHostFeatureFlags) getHostFeatureFlags;
    decltype(&LiSendTouchEvent) sendTouchEvent;
    decltype(&LiSendKeyboardEvent2) sendKeyboardEvent;
    decltype(&LiSendMouseButtonEvent) sendMouseButtonEvent;
    decltype(&LiSendMouseMoveEvent) sendMouseMoveEvent;
    decltype(&LiSendMousePositionEvent) sendMousePositionEvent;
    decltype(&LiSendHighResHScrollEvent) sendHorizontalScrollEvent;
    decltype(&LiSendHighResScrollEvent) sendVerticalScrollEvent;
    decltype(&LiSendUtf8TextEvent) sendUtf8TextEvent;
    decltype(&LiSendControllerArrivalEvent) sendControllerArrivalEvent;
    decltype(&LiSendMultiControllerEvent) sendMultiControllerEvent;
    // What common-c settled during the RTSP handshake of the running connection: the SS_ENC_* encryption features
    // the host enabled and the RTSP/control/video/audio ports it announced (a port is 0 before it is known). Only
    // meaningful from the RTSP handshake's stage-complete callback onward.
    void (*negotiatedTransport)(std::uint32_t* encryptionFeatures, std::uint16_t* rtspPort,
        std::uint16_t* controlPort, std::uint16_t* videoPort, std::uint16_t* audioPort) noexcept;
};

const MoonlightCommonCoreApi* moonlightCommonCoreApi(MoonlightCoreSlot slot) noexcept;

#if defined(RDP_TESTS_ONLY) && defined(RDP_NATIVE_CALLBACK_TESTING) && !defined(__OHOS__)
void setHostMoonlightSecondaryCoreForTesting(const MoonlightCommonCoreApi* api) noexcept;
#endif

} // namespace remotedesk::moonlight

#endif // REMOTEDESK_MOONLIGHT_COMMON_CORE_API_H
