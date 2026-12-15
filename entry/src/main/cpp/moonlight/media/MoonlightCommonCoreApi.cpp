#include "moonlight/media/MoonlightCommonCoreApi.h"

#if defined(RDP_TESTS_ONLY) && defined(RDP_NATIVE_CALLBACK_TESTING) && !defined(__OHOS__)
#include <atomic>
#endif

#if !defined(REMOTEDESK_MOONLIGHT_SECONDARY_MODULE) && defined(__OHOS__)
#include <dlfcn.h>
#endif

#if !defined(RDP_TESTS_ONLY)
extern "C" STREAM_CONFIGURATION StreamConfig;
// Connection globals of the pinned common-c (Connection.c, declared in Limelight-internal.h). They are written by the
// connection thread during the RTSP handshake, before that stage's completion callback runs on the same thread.
extern "C" uint32_t EncryptionFeaturesEnabled;
extern "C" uint16_t RtspPortNumber;
extern "C" uint16_t ControlPortNumber;
extern "C" uint16_t AudioPortNumber;
extern "C" uint16_t VideoPortNumber;
#endif

namespace remotedesk::moonlight {
namespace {

constexpr std::uint32_t kApiVersion = 1U;

#if defined(RDP_TESTS_ONLY) && defined(RDP_NATIVE_CALLBACK_TESTING) && !defined(__OHOS__)
std::atomic<const MoonlightCommonCoreApi*> hostSecondaryCore{nullptr};
#endif

#if !defined(RDP_TESTS_ONLY)
void clearRemoteInputSecrets() noexcept {
    for (volatile auto& byte : StreamConfig.remoteInputAesKey) {
        byte = 0;
    }
    for (volatile auto& byte : StreamConfig.remoteInputAesIv) {
        byte = 0;
    }
}

void negotiatedTransport(std::uint32_t* encryptionFeatures, std::uint16_t* rtspPort, std::uint16_t* controlPort,
    std::uint16_t* videoPort, std::uint16_t* audioPort) noexcept {
    if (encryptionFeatures != nullptr) { *encryptionFeatures = EncryptionFeaturesEnabled; }
    if (rtspPort != nullptr) { *rtspPort = RtspPortNumber; }
    if (controlPort != nullptr) { *controlPort = ControlPortNumber; }
    if (videoPort != nullptr) { *videoPort = VideoPortNumber; }
    if (audioPort != nullptr) { *audioPort = AudioPortNumber; }
}
#endif

const MoonlightCommonCoreApi& localApi() noexcept {
    static const MoonlightCommonCoreApi api {
        kApiVersion, sizeof(MoonlightCommonCoreApi),
#if defined(RDP_TESTS_ONLY)
        nullptr, nullptr, nullptr, nullptr, nullptr,
#else
        &LiStartConnection, &LiInterruptConnection, &LiStopConnection,
        &LiRequestIdrFrame, &clearRemoteInputSecrets,
#endif
        &LiGetHostFeatureFlags,
        &LiSendTouchEvent, &LiSendKeyboardEvent2, &LiSendMouseButtonEvent,
        &LiSendMouseMoveEvent, &LiSendMousePositionEvent, &LiSendHighResHScrollEvent,
        &LiSendHighResScrollEvent, &LiSendUtf8TextEvent, &LiSendControllerArrivalEvent,
        &LiSendMultiControllerEvent,
#if defined(RDP_TESTS_ONLY)
        nullptr,
#else
        &negotiatedTransport,
#endif
    };
    return api;
}

#if !defined(REMOTEDESK_MOONLIGHT_SECONDARY_MODULE) && defined(__OHOS__)
const MoonlightCommonCoreApi* loadSecondary() noexcept {
    using GetApi = const MoonlightCommonCoreApi* (*)() noexcept;
    void* module = dlopen("libremotedesk_moonlight_secondary.so", RTLD_NOW | RTLD_LOCAL);
    if (module == nullptr) {
        return nullptr;
    }
    auto getApi = reinterpret_cast<GetApi>(dlsym(module, "RemoteDeskMoonlightSecondaryCoreApi"));
    const auto* api = getApi == nullptr ? nullptr : getApi();
    if (api == nullptr || api->version != kApiVersion || api->size != sizeof(*api) ||
        api->startConnection == nullptr || api->startConnection == localApi().startConnection ||
        api->interruptConnection == nullptr || api->stopConnection == nullptr ||
        api->requestIdrFrame == nullptr || api->clearRemoteInputSecrets == nullptr ||
        api->getHostFeatureFlags == nullptr || api->sendTouchEvent == nullptr ||
        api->sendKeyboardEvent == nullptr || api->sendMouseButtonEvent == nullptr ||
        api->sendMouseMoveEvent == nullptr || api->sendMousePositionEvent == nullptr ||
        api->sendHorizontalScrollEvent == nullptr || api->sendVerticalScrollEvent == nullptr ||
        api->sendUtf8TextEvent == nullptr || api->sendControllerArrivalEvent == nullptr ||
        api->sendMultiControllerEvent == nullptr || api->negotiatedTransport == nullptr) {
        dlclose(module);
        return nullptr;
    }
    // Worker callbacks and function pointers stay valid through final native
    // drain, including during app teardown. Keep the accepted module loaded.
    return api;
}
#endif

} // namespace

#if defined(REMOTEDESK_MOONLIGHT_SECONDARY_MODULE)
extern "C" __attribute__((visibility("default"))) const MoonlightCommonCoreApi*
RemoteDeskMoonlightSecondaryCoreApi() noexcept {
    return &localApi();
}
#else
#if defined(RDP_TESTS_ONLY) && defined(RDP_NATIVE_CALLBACK_TESTING) && !defined(__OHOS__)
void setHostMoonlightSecondaryCoreForTesting(const MoonlightCommonCoreApi* api) noexcept {
    hostSecondaryCore.store(api, std::memory_order_release);
}
#endif

const MoonlightCommonCoreApi* moonlightCommonCoreApi(MoonlightCoreSlot slot) noexcept {
    if (slot == MoonlightCoreSlot::Primary) {
        return &localApi();
    }
#if defined(__OHOS__)
    static const MoonlightCommonCoreApi* secondary = loadSecondary();
    return secondary;
#elif defined(RDP_TESTS_ONLY) && defined(RDP_NATIVE_CALLBACK_TESTING)
    return hostSecondaryCore.load(std::memory_order_acquire);
#else
    return nullptr;
#endif
}
#endif

} // namespace remotedesk::moonlight
