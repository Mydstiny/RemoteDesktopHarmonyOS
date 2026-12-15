#pragma once

#include <string>
#include "rdp_gateway_policy.h"

namespace Rdp {

/**
 * Whether this build lets the user turn reliable UDP on. Debug builds always do (REMOTEDESK_EXPERIMENTAL_RDP_UDP).
 * A release build does only when it was configured with -DREMOTEDESK_RDP_UDP_RELEASE=ON, which stays off until the
 * real-Windows acceptance passes and the owner decides to open it. The UI hides every UDP entry and the native side
 * refuses a saved "auto" (reason 2) while this is false.
 */
constexpr bool ExperimentalUdpAllowed() {
#if defined(REMOTEDESK_EXPERIMENTAL_RDP_UDP) || defined(REMOTEDESK_RDP_UDP_RELEASE)
    return true;
#else
    return false;
#endif
}

struct UdpPolicyDecision {
    bool requested = false;
    bool eligible = false;
    bool enabled = false;
    int reason = 1; // 1 TCP policy; 2 build/release; 3 route; 4 TLS policy
};

// meshRoute: the connection runs on a 虚拟组网 route, whose TCP socket is a loopback relay; UDP to that peer address
// would go to loopback, so the route is ineligible (backend plan 3).
inline UdpPolicyDecision ResolveUdpPolicy(const std::string& policy,
                                         bool experimentalAllowed,
                                         const RdpEndpointRoute& route,
                                         bool legacyTls, bool standardSecurity,
                                         bool meshRoute = false) {
    UdpPolicyDecision result;
    result.requested = policy == "auto";
    result.eligible = route.endpointMode == RdpEndpointMode::DirectRdp &&
        route.gatewayHost.empty() && !legacyTls && !standardSecurity && !meshRoute;
    if (!result.requested) return result;
    if (!experimentalAllowed) { result.reason = 2; return result; }
    if (route.endpointMode != RdpEndpointMode::DirectRdp || !route.gatewayHost.empty() || meshRoute) {
        result.reason = 3;
        return result;
    }
    if (legacyTls || standardSecurity) { result.reason = 4; return result; }
    result.enabled = true;
    result.reason = 0;
    return result;
}

/**
 * What the native side knows about a failed freerdp_connect. The tunnel's own end reason comes from FreeRDP's
 * FreeRDP_MultitransportStats::lastEndReason, which a failed connection's reset does not clear: serverOffered,
 * fallbackReason, failedAfterReady and the tunnel state are all zero again by the time freerdp_connect returns, so
 * none of them can say what happened.
 */
struct UdpConnectFailureFacts {
    bool enabled = false;          // UDP was asked for, allowed and eligible for this connection
    int tunnelEndReason = 0;       // 0 none; 6 the tunnel ended the connection while being set up; 7 after it was ready
    bool transportFailed = false;  // the connect error is FreeRDP's generic transport failure
    bool serverErrorInfo = false;  // the server named its own reason
};

constexpr int kUdpTunnelEndedInSetup = 6;
constexpr int kUdpTunnelEndedWhenReady = 7;

/**
 * True when the reliable UDP tunnel, not TCP or the server, ended the connection during connect. The page then
 * reconnects over TCP at once (or shows the error screen for a password that is not stored). A tunnel that never
 * came up but did not end the connection is not a loss, and neither is a failure of TCP, of the credentials or the
 * server's refusal after such a tunnel failed: those carry no end reason.
 */
inline bool UdpTunnelEndedConnect(const UdpConnectFailureFacts& facts) {
    if (!facts.enabled || !facts.transportFailed || facts.serverErrorInfo) return false;
    return facts.tunnelEndReason == kUdpTunnelEndedInSetup || facts.tunnelEndReason == kUdpTunnelEndedWhenReady;
}

/**
 * The connect error the page recognises by its markers. Both carry E-RDP-UDP-TUNNEL-LOST (reconnect over TCP); a
 * tunnel that never got ready adds E-RDP-UDP-TUNNEL-SETUP, which the page counts as a failed setup for the
 * circuit breaker and not as a lost ready tunnel.
 */
inline std::string UdpTunnelEndedConnectMessage(const UdpConnectFailureFacts& facts) {
    if (facts.tunnelEndReason == kUdpTunnelEndedInSetup) {
        return "RDP UDP tunnel failed while being set up; reconnect with TCP [E-RDP-UDP-TUNNEL-LOST] [E-RDP-UDP-TUNNEL-SETUP]";
    }
    return "RDP UDP tunnel ended while connecting; reconnect with TCP [E-RDP-UDP-TUNNEL-LOST]";
}

} // namespace Rdp
