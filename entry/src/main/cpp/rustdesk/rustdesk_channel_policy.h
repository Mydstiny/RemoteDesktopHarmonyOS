#pragma once

// RustDesk shared connection layer (SSH over RustDesk tunnels, native terminal):
// the native-side rules that decide whether a build offers it at all.
//
// Header only and free of platform types so scripts/tests/rustdesk_channel_policy_test.cpp can compile it on
// the host (scripts/tests/rustdesk_channel_policy_lab.sh builds it three ways).
//
//   * A release build does not offer the layer: BuildOfferedMask() is 0 unless one of
//       REMOTEDESK_EXPERIMENTAL_RUSTDESK_CHANNEL   (defined by CMake in the Debug block only), or
//       REMOTEDESK_RUSTDESK_CHANNEL_RELEASE        (CMake option, default OFF; to be turned on only after the
//                                                   real-peer acceptance and the owner's decision)
//     is defined. The Rust library is closed on its own until the native layer calls
//     rustdesk_channel_set_offered(mask), and the native layer calls it with this mask, so a release build
//     answers `channel_unavailable` from the library without any other check mattering.
//   * The purposes are separate bits: a build may offer one and not the other.

#include <cstdint>

namespace RustDeskChannel {

inline constexpr uint32_t kPurposePortForward = 1U << 0;
inline constexpr uint32_t kPurposeTerminal = 1U << 1;
inline constexpr uint32_t kAllPurposes = kPurposePortForward | kPurposeTerminal;
inline constexpr uint32_t kAbiVersion = 1;

constexpr bool BuildOffersChannel() {
#if defined(REMOTEDESK_EXPERIMENTAL_RUSTDESK_CHANNEL) || defined(REMOTEDESK_RUSTDESK_CHANNEL_RELEASE)
    return true;
#else
    return false;
#endif
}

constexpr uint32_t BuildOfferedMask() {
    return BuildOffersChannel() ? kAllPurposes : 0U;
}

// What the app may use: allowed by this build AND served by the library.
constexpr uint32_t EffectiveMask(uint32_t offered, uint32_t implemented) {
    return offered & implemented & kAllPurposes;
}

// Error codes of the Rust layer (rustdesk_ffi/src/channel/error.rs). The numbers are an ABI promise; the contract
// test compares this list with the Rust one.
inline constexpr int kErrInvalidArgument = -1;
inline constexpr int kErrUnavailable = -2;
inline constexpr int kErrNotImplemented = -3;
inline constexpr int kErrTooManyConnections = -4;
inline constexpr int kErrDuplicateConnection = -5;
inline constexpr int kErrCancelled = -6;
inline constexpr int kErrTimeout = -7;
inline constexpr int kErrRouteFailed = -8;
inline constexpr int kErrPeerChannelFailed = -9;
inline constexpr int kErrPeerVerificationFailed = -10;
inline constexpr int kErrRequiresVerifiedChannel = -11;
inline constexpr int kErrPeerIdentityChanged = -12;
inline constexpr int kErrPeerPinUnavailable = -13;
inline constexpr int kErrNeedsInteraction = -14;
inline constexpr int kErrPlainNotAcknowledged = -15;
inline constexpr int kErrAuthFailed = -16;
inline constexpr int kErrAuthExpired = -17;
inline constexpr int kErrLoginRefused = -18;
inline constexpr int kErrNoPermissionTunnel = -19;
inline constexpr int kErrNoPermissionTerminal = -20;
inline constexpr int kErrTargetUnreachable = -21;
inline constexpr int kErrConnectionNotAllowed = -22;
inline constexpr int kErrLoginLocked = -23;
inline constexpr int kErrOsLoginRequired = -24;
inline constexpr int kErrOsLoginRejected = -25;
inline constexpr int kErrProtocolError = -26;
inline constexpr int kErrPeerClosed = -27;
inline constexpr int kErrUnsupportedTransport = -28;
inline constexpr int kErrInternal = -29;
inline constexpr int kErrPeerUnavailable = -30;
inline constexpr int kErrTerminalUnsupported = -31;
inline constexpr int kErrTerminalOpenFailed = -32;
inline constexpr int kErrTerminalDataInvalid = -33;
inline constexpr int kErrTerminalInputOverflow = -34;

// Terminal states the app must not retry on its own: a retry would prompt the controlled device's user again
// or repeat a credential.
constexpr bool IsTerminalFailure(int code) {
    switch (code) {
        case kErrRequiresVerifiedChannel:
        case kErrPeerIdentityChanged:
        case kErrPeerPinUnavailable:
        case kErrAuthFailed:
        case kErrNoPermissionTunnel:
        case kErrNoPermissionTerminal:
        case kErrConnectionNotAllowed:
        case kErrLoginLocked:
        case kErrOsLoginRejected:
        case kErrPlainNotAcknowledged:
        case kErrTerminalUnsupported:
        case kErrTerminalDataInvalid:
            return true;
        default:
            return false;
    }
}

// Pure data the Rust layer must never put into a log line or an error: kept here so the log redaction of the
// native layer and the tests agree on one list of field names.
inline constexpr const char* kSecretFieldNames[] = {"password", "token", "key", "os_password", "service_id"};

}  // namespace RustDeskChannel
