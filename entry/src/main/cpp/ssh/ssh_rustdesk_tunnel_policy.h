#pragma once

// SSH over a RustDesk device connection: the native-side rules that do not need libssh2 or the Rust library, so
// scripts/tests/ssh_rustdesk_tunnel_policy_test.cpp can check them on the host.
//
// The one rule that must never break (plan 4.5): an SSH connection whose route is "rustdesk_port_forward" is
// never turned into a direct TCP connection. It travels as SshRouteKind::RustDeskPortForward through a
// placeholder host (`rustdesk-tunnel.invalid`, RFC 6761) that cannot resolve, the real target lives only in the
// route's rustdesk part, and every check here fails closed:
//   * CheckRoute() runs before any other work in connectThroughRustDesk(); anything but Ok refuses the
//     connection;
//   * a mapped channel error never becomes an error that makes the caller retry on its own;
//   * helper operations (host key refresh, test authentication, key installation) pass allowInteractive = false,
//     so a question the user would have to answer ends the operation with ERR_SSH_RD_NEEDS_INTERACTION.

#include "rustdesk/rustdesk_channel_ffi.h"
#include "rustdesk/rustdesk_channel_policy.h"
#include "ssh/ssh_error.h"
#include "ssh/ssh_route_policy.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <string>

namespace remotedesk::ssh::rustdesk_tunnel {

inline constexpr char kPlaceholderHost[] = "rustdesk-tunnel.invalid";
inline constexpr char kRouteType[] = "rustdesk_port_forward";
inline constexpr char kDefaultTargetHost[] = "127.0.0.1";
inline constexpr int kDefaultTargetPort = 22;

// Plan 4.6: dialling and the device login are bounded by the Rust layer (30 s per peer response, 120 s for a
// person); once the tunnel is up the SSH route gets a fresh 30 s, and the first SSH identification line must
// arrive within 15 s.
inline constexpr int kPostTunnelRouteDeadlineMs = 30000;
inline constexpr int kBannerWaitMs = 15000;

enum class RouteCheck : uint8_t {
    Ok = 0,
    NotATunnelRoute,
    HostNotPlaceholder,
    EndpointNotPlaceholder,
    PortMismatch,
    HasJumpHops,
    MissingPeer,
    BadServer,
    BadTarget,
    BadKeyMode,
};

inline bool IsPlaceholderHost(const std::string& host) {
    return host == kPlaceholderHost;
}

inline bool TextIsPlain(const std::string& text, size_t maxLen) {
    if (text.empty() || text.size() > maxLen) { return false; }
    for (unsigned char c : text) {
        if (c < 0x21 || c == 0x7f) { return false; }
    }
    return true;
}

inline bool TargetHostValid(const std::string& host) {
    return TextIsPlain(host, 253) && host != "RDP" && !IsPlaceholderHost(host);
}

/**
 * Everything a tunnel route has to satisfy before any work starts. `configHost`/`configPort` are the
 * ConnectionConfig fields the rest of the SSH code treats as "the SSH server": they must be the placeholder and
 * the target port, so that no code path that reads them as an address can reach a real machine.
 */
inline RouteCheck CheckRoute(const SshRoute& route, const std::string& configHost, int configPort) {
    if (route.kind != SshRouteKind::RustDeskPortForward) { return RouteCheck::NotATunnelRoute; }
    if (!IsPlaceholderHost(configHost)) { return RouteCheck::HostNotPlaceholder; }
    if (!IsPlaceholderHost(route.endpointHost)) { return RouteCheck::EndpointNotPlaceholder; }
    const SshRustDeskRoute& rd = route.rustdesk;
    if (!TargetHostValid(rd.targetHost) || rd.targetPort <= 0 || rd.targetPort > 65535) {
        return RouteCheck::BadTarget;
    }
    if (configPort != rd.targetPort || route.endpointPort != rd.targetPort) { return RouteCheck::PortMismatch; }
    if (!route.hops.empty()) { return RouteCheck::HasJumpHops; }
    if (rd.serverKeyMode < 0 || rd.serverKeyMode > 2) { return RouteCheck::BadKeyMode; }
    if (!rd.direct && !TextIsPlain(rd.peerId, 64)) { return RouteCheck::MissingPeer; }
    if (rd.direct && rd.serverKeyMode == 2) { return RouteCheck::BadKeyMode; }
    if (!TextIsPlain(rd.serverHost, 255) || rd.serverPort <= 0 || rd.serverPort > 65535 ||
        rd.relayPort < 0 || rd.relayPort > 65535 || rd.relayHost.size() > 255) {
        return RouteCheck::BadServer;
    }
    return RouteCheck::Ok;
}

/** Channel flags for one connection attempt. `interactiveModeAllowed` is false for helper operations and recovery. */
inline uint32_t ChannelFlags(const SshRustDeskRoute& rd, bool interactiveModeAllowed) {
    uint32_t flags = 0;
    if (rd.requestApproval) { flags |= kRustDeskChannelFlagRequestApproval; }
    if (rd.allowInteractive && interactiveModeAllowed) { flags |= kRustDeskChannelFlagAllowInteractiveAuth; }
    if (rd.allowUnverifiedLogin) { flags |= kRustDeskChannelFlagAllowUnverifiedLogin; }
    if (rd.serverKeyMode == 2) { flags |= kRustDeskChannelFlagSharedAccessKey; }
    return flags;
}

/**
 * T3: a request-approval device pops an accept box on every attempt, whether or not a person is at this end. Only an
 * attempt that may ask a person (the user's own first connect) may send it.
 */
inline bool RequestApprovalNeedsInteraction(const SshRustDeskRoute& rd, bool interactiveModeAllowed) {
    return rd.requestApproval && !interactiveModeAllowed;
}

/**
 * T4 / R1: the route deadline after the tunnel is up, i.e. for the banner wait and the SSH steps that follow.
 *  - A helper operation or a recovery (not interactive) keeps its caller's deadline exactly, capped by `graceMs`: a
 *    short deadline is never stretched, and a long one never exceeds the grace.
 *  - A user-started connect (interactive) has spent its caller deadline on things that are not SSH: the dial, the
 *    device's questions and, for a request-approval device, up to 120 seconds waiting for someone to click "accept"
 *    on the other machine. The tunnel is up, so SSH gets the full grace from now. (Counting only the time this end
 *    spent on prompts missed the wait for the device's user and a slow dial.)
 */
inline std::chrono::steady_clock::time_point PostTunnelRouteDeadline(
    std::chrono::steady_clock::time_point callerDeadline, std::chrono::steady_clock::time_point now,
    int64_t graceMs, bool interactive) {
    const auto grace = now + std::chrono::milliseconds(graceMs);
    if (interactive || callerDeadline == std::chrono::steady_clock::time_point::max()) { return grace; }
    return std::min(callerDeadline, grace);
}

/** Channel route kind: 1 direct listener, 0 rendezvous with the relay forced. Never AUTO (release-gated). */
inline uint32_t ChannelRouteKind(const SshRustDeskRoute& rd) {
    return rd.direct ? 1U : 0U;
}

/** Map one channel-layer error code (rustdesk_channel_policy.h) to the SSH error contract. */
inline int MapChannelError(int code) {
    using namespace RustDeskChannel;
    switch (code) {
        case kErrCancelled: return ERR_SSH_CONNECT_CANCELLED;
        case kErrTimeout: return ERR_SSH_CONNECT_TIMEOUT;
        case kErrPeerUnavailable: return ERR_SSH_RD_PEER_UNAVAILABLE;
        case kErrAuthFailed: return ERR_SSH_RD_AUTH_FAILED;
        case kErrAuthExpired:
        case kErrLoginRefused: return ERR_SSH_RD_APPROVAL_FAILED;
        case kErrNoPermissionTunnel: return ERR_SSH_RD_NO_TUNNEL_PERMISSION;
        case kErrTargetUnreachable: return ERR_SSH_RD_TARGET_UNREACHABLE;
        case kErrConnectionNotAllowed: return ERR_SSH_RD_CONNECTION_REFUSED;
        case kErrTooManyConnections: return ERR_SSH_RD_TOO_MANY_CONNECTIONS;
        case kErrNeedsInteraction: return ERR_SSH_RD_NEEDS_INTERACTION;
        case kErrPlainNotAcknowledged: return ERR_SSH_RD_PLAIN_NOT_ACKNOWLEDGED;
        case kErrUnavailable:
        case kErrNotImplemented: return ERR_SSH_RD_UNAVAILABLE;
        case kErrLoginLocked: return ERR_SSH_RD_LOGIN_LOCKED;
        case kErrInvalidArgument: return ERR_SSH_RD_ROUTE_INVALID;
        default: return ERR_SSH_RD_FAILED;  // route, key exchange, protocol, internal, identity (terminal only)
    }
}

/** True for a code this policy produced (the -7x..-8x group). */
constexpr bool IsRustDeskTunnelError(int sshError) {
    return sshError <= ERR_SSH_RD_FAILED && sshError >= ERR_SSH_RD_NO_BANNER;
}

/**
 * May the adapter's own recovery try again without a person? Only failures that are about reaching the device and
 * that cannot prompt it: a wrong password, a refused approval, a missing permission or a question that needs an
 * answer must go back to the user (and never repeat a credential).
 */
constexpr bool RecoveryMayRetry(int sshError) {
    switch (sshError) {
        case ERR_SSH_RD_FAILED:
        case ERR_SSH_RD_PEER_UNAVAILABLE:
        case ERR_SSH_CONNECT_TIMEOUT:
        case ERR_SSH_CONNECT_REFUSED:
        case ERR_SSH_CONNECT_NO_ROUTE:
            return true;
        default:
            return false;
    }
}

/** The prompt `kind` ArkTS sees for a channel question, or empty for an unknown one. */
inline const char* PromptKindName(uint32_t channelKind) {
    switch (channelKind) {
        case 1: return "rustdesk_password";
        case 2: return "rustdesk_2fa";
        case 3: return "rustdesk_approval";
        case 4: return "rustdesk_security_notice";
        default: return "";
    }
}

/**
 * A device answer that must not be replayed into a second session: a one-time code, a typed second factor, an
 * approval, or a notice acknowledgement. A typed device password is also user-supplied for this attempt only.
 */
constexpr bool PromptAnswerIsNonReplayable(uint32_t channelKind) {
    return channelKind >= 1 && channelKind <= 4;
}

}  // namespace remotedesk::ssh::rustdesk_tunnel
