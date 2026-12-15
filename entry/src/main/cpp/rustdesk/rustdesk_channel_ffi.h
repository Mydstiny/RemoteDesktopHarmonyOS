#pragma once

// C++ mirror of the Rust shared-connection-layer FFI (rustdesk_ffi/src/channel_ffi.rs) and the build policy
// that decides whether a build offers it (rustdesk_channel_policy.h).
//
// Every struct here is checked against the Rust layout by static_assert and by
// scripts/tests/test_rustdesk_channel_native_contract.cjs. The symbols are required at ARM64 link time by
// scripts/build_rustdesk_ffi_ohos.sh. Nothing in this header opens a connection: the port-forward pump (T) and
// the terminal loop (N, rustdesk_terminal_session.cpp) use it.

#include "rustdesk/rustdesk_channel_policy.h"

#include <cstddef>
#include <cstdint>

struct RustDeskFfiChannelCapabilitiesV1 {
    uint32_t abiVersion;
    uint32_t structSize;
    uint32_t offeredMask;      // purposes this build allows (0 in release)
    uint32_t implementedMask;  // purposes the library can serve
    uint32_t maxPerPeer;
    uint32_t maxTotal;
    uint32_t reserved[2];
};
static_assert(sizeof(RustDeskFfiChannelCapabilitiesV1) == 32, "RustDeskChannelCapabilitiesV1 ABI");
static_assert(offsetof(RustDeskFfiChannelCapabilitiesV1, offeredMask) == 8, "RustDeskChannelCapabilitiesV1 ABI");

static_assert(sizeof(void*) == 8, "the channel structs are laid out for 64-bit (ARM64) only");

struct RustDeskFfiChannelConfigV1 {
    uint32_t structSize;
    uint32_t flags;
    uint64_t connectionId;
    uint32_t routeKind;  // 0 force relay, 1 direct, 2 auto (release-gated)
    int32_t port;
    int32_t relayFallbackPort;
    uint32_t reserved0;
    const char* host;
    const char* key;
    const char* token;
    const char* relayOverrideHost;
    const char* peerId;
    const char* password;
    uint64_t reserved[4];
};
static_assert(sizeof(RustDeskFfiChannelConfigV1) == 112, "RustDeskChannelConfigV1 ABI");
static_assert(offsetof(RustDeskFfiChannelConfigV1, connectionId) == 8, "RustDeskChannelConfigV1 ABI");
static_assert(offsetof(RustDeskFfiChannelConfigV1, host) == 32, "RustDeskChannelConfigV1 ABI");
static_assert(offsetof(RustDeskFfiChannelConfigV1, password) == 72, "RustDeskChannelConfigV1 ABI");
static_assert(offsetof(RustDeskFfiChannelConfigV1, reserved) == 80, "RustDeskChannelConfigV1 ABI");

inline constexpr uint32_t kRustDeskChannelFlagRequestApproval = 1U << 0;
inline constexpr uint32_t kRustDeskChannelFlagAllowInteractiveAuth = 1U << 1;
inline constexpr uint32_t kRustDeskChannelFlagAllowUnverifiedLogin = 1U << 2;
inline constexpr uint32_t kRustDeskChannelFlagSharedAccessKey = 1U << 3;

struct RustDeskFfiChannelCallbacksV1 {
    uint32_t structSize;
    uint32_t reserved;
    void (*onProgress)(void* userData, uint64_t connectionId, uint32_t stage);
    void (*onAuthChallenge)(void* userData, uint64_t connectionId, uint64_t challengeId, uint32_t kind,
                            uint32_t attemptsRemaining, uint32_t expiresInMs);
    void (*onChannelSecurity)(void* userData, uint64_t connectionId, uint32_t flags, const uint8_t* identityPk,
                              uint32_t len);
};
static_assert(sizeof(RustDeskFfiChannelCallbacksV1) == 32, "RustDeskChannelCallbacksV1 ABI");

// What a native terminal delivers (N-1). One userData serves this struct and the one above. Called on the terminal's
// own thread, one call at a time, never after rustdesk_terminal_close_v1 returned; they must not call back into the
// library.
struct RustDeskFfiTerminalCallbacksV1 {
    uint32_t structSize;
    uint32_t reserved;
    void (*onOutput)(void* userData, const uint8_t* bytes, uint32_t len);
    void (*onNotice)(void* userData, const char* message);
    // kind: 1 shell exited (value = exit code), 2 closed by the caller, 3 failed (value = negative channel code)
    void (*onEnded)(void* userData, uint32_t kind, int32_t value);
};
static_assert(sizeof(RustDeskFfiTerminalCallbacksV1) == 32, "RustDeskTerminalCallbacksV1 ABI");

// Same thread and lifetime as V1. Output returns its accepted prefix, 0 when full, or negative on close.
// Only the non-joining channel cancel and terminal request-stop may be called to signal teardown from callbacks.
struct RustDeskFfiTerminalCallbacksV2 {
    uint32_t structSize;
    uint32_t reserved;
    int32_t (*onOutput)(void* userData, const uint8_t* bytes, uint32_t len);
    void (*onNotice)(void* userData, const char* message);
    void (*onEnded)(void* userData, uint32_t kind, int32_t value);
};
static_assert(sizeof(RustDeskFfiTerminalCallbacksV2) == 32, "RustDeskTerminalCallbacksV2 ABI");

struct RustDeskFfiOsLoginV1 {
    uint32_t structSize;
    uint32_t reserved;
    const char* username;
    const char* password;
};
static_assert(sizeof(RustDeskFfiOsLoginV1) == 24, "RustDeskOsLoginV1 ABI");

struct RustDeskFfiPeerPinV1 {
    uint32_t structSize;
    uint32_t state;  // 0 first use, 1 expected, 2 unavailable
    uint8_t identityPk[32];
};
static_assert(sizeof(RustDeskFfiPeerPinV1) == 40, "RustDeskPeerPinV1 ABI");
static_assert(offsetof(RustDeskFfiPeerPinV1, identityPk) == 8, "RustDeskPeerPinV1 ABI");

#ifdef RUSTDESK_USE_REAL_CORE
extern "C" {
bool rustdesk_channel_capabilities_v1(RustDeskFfiChannelCapabilitiesV1* out);
void rustdesk_channel_set_offered(uint32_t purposeMask);
bool rustdesk_channel_submit_auth_v1(uint64_t connectionId, uint64_t challengeId, uint32_t kind, const char* value);
bool rustdesk_channel_cancel_v1(uint64_t connectionId);
// Drops the sticky session-level cancellation of an id that never reached (or already left) the registry. The
// native layer calls it for every connection id it allocated and cancelled but whose open failed.
bool rustdesk_forget_cancelled_connect_session(uint64_t sessionId);
int32_t rustdesk_port_forward_open_v1(const RustDeskFfiChannelConfigV1* config, const char* targetHost,
                                      uint32_t targetPort, const RustDeskFfiChannelCallbacksV1* callbacks,
                                      void* userData, uint64_t* outHandle, int32_t* outFd, char* errBuf,
                                      size_t errLen);
int32_t rustdesk_port_forward_close_v1(uint64_t handle);
int32_t rustdesk_terminal_open_v1(const RustDeskFfiChannelConfigV1* config, uint32_t rows, uint32_t cols,
                                  const RustDeskFfiOsLoginV1* osLogin, const RustDeskFfiPeerPinV1* pin,
                                  const RustDeskFfiChannelCallbacksV1* callbacks,
                                  const RustDeskFfiTerminalCallbacksV1* terminalCallbacks, void* userData,
                                  uint64_t* outHandle, char* errBuf, size_t errLen);
int32_t rustdesk_terminal_open_v2(const RustDeskFfiChannelConfigV1* config, uint32_t rows, uint32_t cols,
                                  const RustDeskFfiOsLoginV1* osLogin, const RustDeskFfiPeerPinV1* pin,
                                  const RustDeskFfiChannelCallbacksV1* callbacks,
                                  const RustDeskFfiTerminalCallbacksV2* terminalCallbacks, void* userData,
                                  uint64_t* outHandle, char* errBuf, size_t errLen);
int32_t rustdesk_terminal_send_v1(uint64_t handle, const uint8_t* bytes, uint32_t len);
int32_t rustdesk_terminal_resize_v1(uint64_t handle, uint32_t rows, uint32_t cols);
int32_t rustdesk_terminal_request_stop_v2(uint64_t handle);
int32_t rustdesk_terminal_close_v1(uint64_t handle);
}
#endif

namespace RustDeskChannel {

struct Capabilities {
    uint32_t abiVersion = 0;
    uint32_t offeredMask = 0;      // allowed by this build (0 in release)
    uint32_t implementedMask = 0;  // served by the library
    uint32_t effectiveMask = 0;    // the app may use these purposes
    uint32_t maxPerPeer = 0;
    uint32_t maxTotal = 0;
};

#ifdef RUSTDESK_USE_REAL_CORE
// Hand this build's decision to the library (idempotent) and read back what is usable. A release build passes
// 0, so the library keeps every open closed whatever the app asks for.
inline Capabilities QueryCapabilities() {
    rustdesk_channel_set_offered(BuildOfferedMask());
    RustDeskFfiChannelCapabilitiesV1 raw = {};
    Capabilities out;
    if (!rustdesk_channel_capabilities_v1(&raw) || raw.abiVersion != kAbiVersion ||
        raw.structSize != sizeof(RustDeskFfiChannelCapabilitiesV1)) {
        return out;  // unknown library: nothing is usable
    }
    out.abiVersion = raw.abiVersion;
    out.offeredMask = raw.offeredMask;
    out.implementedMask = raw.implementedMask;
    out.effectiveMask = EffectiveMask(raw.offeredMask, raw.implementedMask);
    out.maxPerPeer = raw.maxPerPeer;
    out.maxTotal = raw.maxTotal;
    return out;
}
#else
inline Capabilities QueryCapabilities() {
    return Capabilities{};
}
#endif

}  // namespace RustDeskChannel
