#pragma once

// Native RustDesk terminal (N-2): the rules of the event path between the Rust terminal loop and the ArkTS page.
//
// Header only and free of platform types so scripts/tests/rustdesk_terminal_policy_test.cpp can compile and run it on
// the host. The session (rustdesk_terminal_session.cpp) owns the N-API plumbing; the numbers and the budget live here.
//
// The callback reports how much output fits in the event budget without waiting for the page.
// The Rust worker keeps any remainder and waits outside the callback before reading another frame.

#include "rustdesk/rustdesk_channel_policy.h"

#include <cstddef>
#include <cstdint>
#include <mutex>

namespace RustDeskTerminal {

// What the page receives, as `type` strings of the event object (the ArkTS side compares the same names).
inline constexpr const char* kEventProgress = "progress";
inline constexpr const char* kEventAuth = "auth";
inline constexpr const char* kEventSecurity = "security";
inline constexpr const char* kEventOpened = "opened";
inline constexpr const char* kEventFailed = "failed";
inline constexpr const char* kEventOutput = "output";
inline constexpr const char* kEventNotice = "notice";
inline constexpr const char* kEventEnded = "ended";

// `ended` kinds (rustdesk_ffi/src/channel_ffi.rs RUSTDESK_TERMINAL_ENDED_*).
inline constexpr uint32_t kEndedShellExited = 1;
inline constexpr uint32_t kEndedClosed = 2;
inline constexpr uint32_t kEndedFailed = 3;
// Reported to the page instead of the library's reason when the page fell behind.
inline constexpr int32_t kEndedValueOverflow = 1000;

// Output waiting for the page: events and bytes. A hostile or busy device cannot make the process hold more.
inline constexpr size_t kMaxPendingOutputEvents = 512;
inline constexpr size_t kMaxPendingOutputBytes = 8U * 1024U * 1024U;
// One output event carries at most this many bytes, so one page task stays short.
inline constexpr size_t kOutputEventMaxBytes = 64U * 1024U;
// Notices (a TerminalError text each) per session; a flood of them is dropped, never queued without limit.
inline constexpr size_t kMaxNoticesPerSession = 64;
// Largest text a page may write in one call (the library enforces the same bound).
inline constexpr size_t kMaxWriteBytes = 256U * 1024U;

/** Admission of output events. Thread safe; the producer reserves, the page-side task releases. */
class OutputBudget {
public:
    bool TryReserve(size_t bytes) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (events_ + 1 > kMaxPendingOutputEvents || bytes_ + bytes > kMaxPendingOutputBytes) {
            return false;
        }
        events_ += 1;
        bytes_ += bytes;
        return true;
    }

    void Release(size_t bytes) {
        std::lock_guard<std::mutex> lock(mutex_);
        events_ = events_ > 0 ? events_ - 1 : 0;
        bytes_ = bytes_ >= bytes ? bytes_ - bytes : 0;
    }

    size_t PendingEvents() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return events_;
    }

    size_t PendingBytes() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return bytes_;
    }

private:
    mutable std::mutex mutex_;
    size_t events_ = 0;
    size_t bytes_ = 0;
};

/** The snake_case name of a channel error code (the page classifies on it). "unknown" for anything else. */
constexpr const char* ErrorName(int code) {
    using namespace RustDeskChannel;
    switch (code) {
        case kErrInvalidArgument: return "invalid_argument";
        case kErrUnavailable: return "channel_unavailable";
        case kErrNotImplemented: return "channel_not_implemented";
        case kErrTooManyConnections: return "too_many_connections";
        case kErrDuplicateConnection: return "duplicate_connection";
        case kErrCancelled: return "cancelled";
        case kErrTimeout: return "timeout";
        case kErrRouteFailed: return "route_failed";
        case kErrPeerChannelFailed: return "peer_channel_failed";
        case kErrPeerVerificationFailed: return "peer_verification_failed";
        case kErrRequiresVerifiedChannel: return "requires_verified_channel";
        case kErrPeerIdentityChanged: return "peer_identity_changed";
        case kErrPeerPinUnavailable: return "peer_pin_unavailable";
        case kErrNeedsInteraction: return "needs_interaction";
        case kErrPlainNotAcknowledged: return "plain_not_acknowledged";
        case kErrAuthFailed: return "auth_failed";
        case kErrAuthExpired: return "auth_expired";
        case kErrLoginRefused: return "login_refused";
        case kErrNoPermissionTunnel: return "no_permission_tunnel";
        case kErrNoPermissionTerminal: return "no_permission_terminal";
        case kErrTargetUnreachable: return "target_unreachable";
        case kErrConnectionNotAllowed: return "connection_not_allowed";
        case kErrLoginLocked: return "login_locked";
        case kErrOsLoginRequired: return "os_login_required";
        case kErrOsLoginRejected: return "os_login_rejected";
        case kErrProtocolError: return "protocol_error";
        case kErrPeerClosed: return "peer_closed";
        case kErrUnsupportedTransport: return "unsupported_transport";
        case kErrInternal: return "internal";
        case kErrPeerUnavailable: return "peer_unavailable";
        case kErrTerminalUnsupported: return "terminal_unsupported";
        case kErrTerminalOpenFailed: return "terminal_open_failed";
        case kErrTerminalDataInvalid: return "terminal_data_invalid";
        case kErrTerminalInputOverflow: return "terminal_input_overflow";
        default: return "unknown";
    }
}

/** Lower-case hex of `len` bytes into `out` (2 * len + 1 bytes, NUL terminated). */
inline void HexEncode(const uint8_t* bytes, size_t len, char* out) {
    static const char kDigits[] = "0123456789abcdef";
    for (size_t i = 0; i < len; ++i) {
        out[2 * i] = kDigits[bytes[i] >> 4];
        out[2 * i + 1] = kDigits[bytes[i] & 0x0f];
    }
    out[2 * len] = '\0';
}

/** Decode `hex` (exactly 2 * len lower- or upper-case digits) into `out`. False for anything else. */
inline bool HexDecode(const char* hex, size_t hexLen, uint8_t* out, size_t len) {
    if (hex == nullptr || hexLen != 2 * len) {
        return false;
    }
    auto digit = [](char c) -> int {
        if (c >= '0' && c <= '9') { return c - '0'; }
        if (c >= 'a' && c <= 'f') { return c - 'a' + 10; }
        if (c >= 'A' && c <= 'F') { return c - 'A' + 10; }
        return -1;
    };
    for (size_t i = 0; i < len; ++i) {
        const int hi = digit(hex[2 * i]);
        const int lo = digit(hex[2 * i + 1]);
        if (hi < 0 || lo < 0) {
            return false;
        }
        out[i] = static_cast<uint8_t>((hi << 4) | lo);
    }
    return true;
}

/**
 * The detail text of the library's one-line error (`RDERR|stage=channel|code=..|attempt=..|detail=<text>`), and the
 * `retry_after=<n>` hint it may carry. Pure string handling over the caller's buffer.
 */
struct ParsedError {
    char detail[161] = {0};
    int32_t retryAfterSeconds = 0;
};

inline ParsedError ParseErrorLine(const char* line) {
    ParsedError parsed;
    if (line == nullptr) {
        return parsed;
    }
    const char* detail = nullptr;
    for (const char* p = line; *p != '\0'; ++p) {
        if (p[0] == 'd' && p[1] == 'e' && p[2] == 't' && p[3] == 'a' && p[4] == 'i' && p[5] == 'l' && p[6] == '=' &&
            (p == line || p[-1] == '|')) {
            detail = p + 7;
            break;
        }
    }
    if (detail == nullptr) {
        return parsed;
    }
    size_t count = 0;
    while (detail[count] != '\0' && count < sizeof(parsed.detail) - 1) {
        parsed.detail[count] = detail[count];
        ++count;
    }
    parsed.detail[count] = '\0';
    for (size_t i = 0; i + 12 <= count; ++i) {
        const char key[] = "retry_after=";
        bool match = true;
        for (size_t k = 0; k < 12; ++k) {
            if (parsed.detail[i + k] != key[k]) { match = false; break; }
        }
        if (match) {
            int32_t value = 0;
            for (size_t k = i + 12; k < count && parsed.detail[k] >= '0' && parsed.detail[k] <= '9' && value < 100000; ++k) {
                value = value * 10 + (parsed.detail[k] - '0');
            }
            parsed.retryAfterSeconds = value;
            break;
        }
    }
    return parsed;
}

}  // namespace RustDeskTerminal
