#ifndef RUSTDESK_TRANSPORT_ROLLOUT_POLICY_H
#define RUSTDESK_TRANSPORT_ROLLOUT_POLICY_H

// RustDesk route rollout (RDK-01). The Rust core publishes a base release
// (force relay, direct IP) plus three gradable features it
// implements but only publishes when this build turns them on:
//   AUTO_TCP_FIRST  NAT probe, direct TCP race (1.8 s when a relay can take
//                   over) and relay fallback; publishes strategy AUTO
//   UDP_KCP         UDP mapping and the UDP/KCP candidate inside AUTO
//   NAT_IPV6        IPv6 candidate advertisement on top of the UDP mapping
// None of them has passed the cross-NAT device matrix, so the build default is
// 0: AUTO is refused exactly as before (-42, auto_unavailable). A build or a
// staged rollout opts in with -DRUSTDESK_TRANSPORT_ROLLOUT_MASK=<bits>.
//
// Pure header: the bridge and scripts/tests/rustdesk_backend_proto_policy_test.cpp
// share it.

#include <cstdint>
#include <string>

#ifndef RUSTDESK_TRANSPORT_ROLLOUT_MASK
#define RUSTDESK_TRANSPORT_ROLLOUT_MASK 0u
#endif

namespace RustDeskTransportRollout {

constexpr uint32_t kAbiVersion = 1;
constexpr uint32_t kStrategyForceRelay = 1U << 0;
constexpr uint32_t kStrategyDirectIp = 1U << 1;
constexpr uint32_t kStrategyAuto = 1U << 2;
constexpr uint32_t kBaseStrategyMask = kStrategyForceRelay | kStrategyDirectIp;
constexpr uint32_t kPeerTransportTcp = 1U << 0;
constexpr uint32_t kPeerTransportUdpKcp = 1U << 1;
constexpr uint32_t kNatUdpMapping = 1U << 0;
constexpr uint32_t kNatIpv6Candidate = 1U << 1;
constexpr uint32_t kRolloutAutoTcpFirst = 1U << 0;
constexpr uint32_t kRolloutUdpKcp = 1U << 1;
constexpr uint32_t kRolloutNatIpv6 = 1U << 2;
constexpr uint32_t kRolloutSupported = kRolloutAutoTcpFirst | kRolloutUdpKcp | kRolloutNatIpv6;

/** Same rule as the Rust core: only known bits, UDP/KCP needs AUTO, IPv6 needs UDP/KCP. */
constexpr bool RolloutValid(uint32_t rollout) {
    return (rollout & ~kRolloutSupported) == 0 &&
        ((rollout & kRolloutUdpKcp) == 0 || (rollout & kRolloutAutoTcpFirst) != 0) &&
        ((rollout & kRolloutNatIpv6) == 0 || (rollout & kRolloutUdpKcp) != 0);
}

constexpr uint32_t kBuildRollout = RUSTDESK_TRANSPORT_ROLLOUT_MASK;
static_assert(RolloutValid(kBuildRollout), "RUSTDESK_TRANSPORT_ROLLOUT_MASK is not a valid rollout");

/** The capability record as the Rust core returns it (RustDeskTransportCapabilitiesV1). */
struct Published {
    uint32_t abiVersion = 0;
    uint32_t structSize = 0;
    uint32_t connectionStrategyMask = 0;
    uint32_t peerCandidateTransportMask = 0;
    uint32_t natTraversalFlags = 0;
    uint32_t rolloutSupportedMask = 0;
    uint32_t rolloutEnabledMask = 0;
    uint32_t reserved = 0;
};

constexpr uint32_t ExpectedStrategyMask(uint32_t rollout) {
    return kBaseStrategyMask | ((rollout & kRolloutAutoTcpFirst) != 0 ? kStrategyAuto : 0U);
}

constexpr uint32_t ExpectedPeerMask(uint32_t rollout) {
    return kPeerTransportTcp | ((rollout & kRolloutUdpKcp) != 0 ? kPeerTransportUdpKcp : 0U);
}

constexpr uint32_t ExpectedNatFlags(uint32_t rollout) {
    return ((rollout & kRolloutUdpKcp) != 0 ? kNatUdpMapping : 0U) |
        ((rollout & kRolloutNatIpv6) != 0 ? kNatIpv6Candidate : 0U);
}

/**
 * The record must be exactly what the rollout this build asked for produces:
 * the library implements every requested bit, publishes the requested rollout,
 * and each mask matches it. Anything else is a Rust/native drift (-45).
 */
inline bool Consistent(const Published& caps, uint32_t expectedStructSize, uint32_t requestedRollout) {
    return caps.abiVersion == kAbiVersion &&
        caps.structSize == expectedStructSize &&
        caps.reserved == 0 &&
        RolloutValid(requestedRollout) &&
        (caps.rolloutSupportedMask & ~kRolloutSupported) == 0 &&
        (requestedRollout & ~caps.rolloutSupportedMask) == 0 &&
        caps.rolloutEnabledMask == requestedRollout &&
        caps.connectionStrategyMask == ExpectedStrategyMask(requestedRollout) &&
        caps.peerCandidateTransportMask == ExpectedPeerMask(requestedRollout) &&
        caps.natTraversalFlags == ExpectedNatFlags(requestedRollout);
}

/** Admission of one RustDesk route request against the published record. */
struct Admission {
    bool allowed = false;
    int errorCode = 0;          // 0 when allowed; -42 strategy not published, -43 invalid name
    const char* code = "";      // RDERR code
    uint32_t strategyBit = 0;
    int ffiStrategy = 0;        // V6 connection_strategy: 0 relay, 1 direct, 2 AUTO
    uint32_t natFlags = 0;      // V6 nat_traversal_flags: only under AUTO, only published bits
};

inline Admission Admit(const std::string& strategy, const Published& caps) {
    Admission result;
    if (strategy == "force_relay") {
        result.strategyBit = kStrategyForceRelay;
        result.ffiStrategy = 0;
    } else if (strategy == "direct_ip") {
        result.strategyBit = kStrategyDirectIp;
        result.ffiStrategy = 1;
    } else if (strategy == "auto") {
        result.strategyBit = kStrategyAuto;
        result.ffiStrategy = 2;
    } else {
        result.errorCode = -43;
        result.code = "invalid_strategy";
        return result;
    }
    if ((caps.connectionStrategyMask & result.strategyBit) == 0) {
        result.errorCode = -42;
        result.code = result.strategyBit == kStrategyAuto ? "auto_unavailable" : "strategy_unavailable";
        return result;
    }
    if (result.strategyBit == kStrategyAuto) {
        result.natFlags = caps.natTraversalFlags & (kNatUdpMapping | kNatIpv6Candidate);
    }
    result.allowed = true;
    result.code = "ready";
    return result;
}

} // namespace RustDeskTransportRollout

#endif // RUSTDESK_TRANSPORT_ROLLOUT_POLICY_H
