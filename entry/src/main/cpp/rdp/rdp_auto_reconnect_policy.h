#ifndef RDP_AUTO_RECONNECT_POLICY_H
#define RDP_AUTO_RECONNECT_POLICY_H

#include <cstdint>

/**
 * RDP-20 ①: FreeRDP's own auto-reconnect (FreeRDP_AutoReconnectionEnabled, freerdp_reconnect on the same instance,
 * with the server's auto-reconnect cookie), for a session whose transport ended without the server saying why.
 *
 * Layering, first to last, so two layers never redial at once:
 * 1. Network-change recovery (RdpNetworkRecoveryPolicy) owns a default-network change: it sets stopRequested and
 *    aborts the transport before anything else runs. This layer then never starts, and stops at its next check.
 * 2. This layer: a plain transport loss on an unchanged network (Wi-Fi blip, NAT timeout, server-side reset). It
 *    publishes RECONNECTING and retries in place for a few seconds; the page and the background workspace already
 *    follow RECONNECTING without spending their own attempts.
 * 3. When this layer gives up it publishes the old terminal ERROR [E-RDP-TRANSPORT-LOST]; only then does the page's
 *    automatic reconnect (a new connection with the stored credentials) or the background reconnect machine act.
 *    The whole budget stays under the page's 25 s RECONNECTING ceiling (RDP_NATIVE_RECONNECTING_STALL_TIMEOUT_MS),
 *    which remains the backstop: when it fires first, its disconnect sets stopRequested and ends this layer.
 *
 * Not used for: a server ErrorInfo (logoff, admin disconnect, licensing), a UDP tunnel loss (the page retries
 * over TCP), Restricted Admin (credentials must be submitted again, as for network recovery), a user stop.
 */
class RdpAutoReconnectPolicy final {
public:
    static constexpr uint32_t kMaxAttempts = 3;
    // Each attempt dials with a short connect timeout instead of the 30 s first-connect one.
    static constexpr uint32_t kAttemptConnectTimeoutMs = 5000;
    // Total time this layer may own the session; below the page's 25 s RECONNECTING ceiling.
    static constexpr uint32_t kBudgetMs = 20000;
    static constexpr uint32_t kStopPollMs = 20;

    struct Facts {
        bool enabled = false;            // configured for this session (not Restricted Admin)
        bool stopRequested = false;      // user stop, network-change recovery or page backstop
        bool wasConnected = false;       // the session had reached CONNECTED
        bool serverErrorInfo = false;    // the server explained the disconnect
        bool udpTunnelLost = false;      // the UDP side channel ended the session
    };

    /** Whether a transport loss may be resumed in place at all. */
    static bool eligible(const Facts& facts) {
        return facts.enabled && !facts.stopRequested && facts.wasConnected && !facts.serverErrorInfo &&
            !facts.udpTunnelLost;
    }

    struct Next {
        bool attempt = false;
        uint32_t delayMs = 0;
    };

    /**
     * Before attempt `attemptIndex` (0-based): whether to try again and how long to wait first. Stops on a user or
     * network stop, on rejected credentials (retrying them only locks the account sooner), after kMaxAttempts, or
     * when the wait would leave the budget.
     */
    static Next next(uint32_t attemptIndex, uint64_t elapsedMs, bool stopRequested, bool credentialsRejected) {
        Next result;
        if (stopRequested || credentialsRejected || attemptIndex >= kMaxAttempts) {
            return result;
        }
        result.delayMs = delayBefore(attemptIndex);
        // An attempt needs its connect timeout inside the budget too.
        if (elapsedMs + result.delayMs + kAttemptConnectTimeoutMs > kBudgetMs) {
            return result;
        }
        result.attempt = true;
        return result;
    }

    static uint32_t delayBefore(uint32_t attemptIndex) {
        // The first redial at once (most blips are already over), then 1 s and 2 s.
        return attemptIndex == 0 ? 0 : 1000U << (attemptIndex - 1 > 4 ? 4 : attemptIndex - 1);
    }
};

#endif  // RDP_AUTO_RECONNECT_POLICY_H
