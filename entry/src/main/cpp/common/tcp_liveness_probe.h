#pragma once
// BGW-13: an active liveness primitive for a live session's TCP socket.
//
// After the protocol sends one small message of its own (an SSH keepalive, for example), the peer's TCP stack must
// acknowledge it within a round trip. A half-open connection (the peer or the path vanished without a FIN or RST,
// typically while the process was frozen) never acknowledges: the bytes stay queued and the kernel retransmits.
// The probe samples the socket every interval for at most the budget (1.5-2 s):
//   Alive      everything sent has been acknowledged;
//   Dead       the socket is no longer ESTABLISHED or carries an error;
//   HalfOpen   at the deadline bytes are still unacknowledged AND the kernel has retransmitted them;
//   Unknown    bytes are only slow (no retransmission yet), or the platform has no TCP_INFO.
// A HalfOpen verdict can retire the socket with shutdown() so the protocol's own recovery takes over at once.
#include <chrono>
#include <cstdint>
#include <functional>

#if defined(__linux__) || defined(__MUSL__) || defined(__OHOS__)
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>
#ifndef SIOCOUTQ
#define SIOCOUTQ TIOCOUTQ
#endif
#define REMOTEDESK_TCP_INFO_AVAILABLE 1
#else
#include <unistd.h>
#define REMOTEDESK_TCP_INFO_AVAILABLE 0
#endif

namespace remotedesk::net {

enum class TcpLivenessVerdict : int { Alive = 1, Unknown = 0, HalfOpen = -1, Dead = -2, Unsupported = -3 };

constexpr std::chrono::milliseconds kTcpLivenessDefaultBudget {1800};
constexpr std::chrono::milliseconds kTcpLivenessMaxBudget {2000};
constexpr std::chrono::milliseconds kTcpLivenessInterval {50};

struct TcpAckSample {
    bool established = false;
    int socketError = 0;
    /** Bytes written but not yet acknowledged by the peer (sent or still queued). */
    uint32_t outstanding = 0;
    /** Retransmissions of the oldest unacknowledged segment, or the RTO backoff count. */
    uint32_t retransmits = 0;
};

using TcpAckSampler = std::function<bool(TcpAckSample&)>;
using TcpProbeClock = std::function<std::chrono::steady_clock::time_point()>;
using TcpProbeSleep = std::function<void(std::chrono::milliseconds)>;

inline TcpLivenessVerdict EvaluateTcpAckProbe(const TcpAckSampler& sample, std::chrono::milliseconds budget,
    const TcpProbeClock& now, const TcpProbeSleep& sleep,
    std::chrono::milliseconds interval = kTcpLivenessInterval) {
    if (!sample || !now || !sleep) {
        return TcpLivenessVerdict::Unsupported;
    }
    if (budget.count() <= 0) {
        budget = kTcpLivenessDefaultBudget;
    }
    if (budget > kTcpLivenessMaxBudget) {
        budget = kTcpLivenessMaxBudget;
    }
    const auto deadline = now() + budget;
    TcpAckSample last;
    while (true) {
        TcpAckSample current;
        if (!sample(current)) {
            return TcpLivenessVerdict::Unsupported;
        }
        if (current.socketError != 0 || !current.established) {
            return TcpLivenessVerdict::Dead;
        }
        if (current.outstanding == 0) {
            return TcpLivenessVerdict::Alive;
        }
        last = current;
        if (now() >= deadline) {
            break;
        }
        sleep(interval);
    }
    return last.retransmits > 0 ? TcpLivenessVerdict::HalfOpen : TcpLivenessVerdict::Unknown;
}

/** Reads one sample from a connected TCP socket. False when the platform cannot tell. */
inline bool ReadTcpAckSample(int fd, TcpAckSample& out) {
#if REMOTEDESK_TCP_INFO_AVAILABLE
    if (fd < 0) {
        return false;
    }
    int error = 0;
    socklen_t errorLength = sizeof(error);
    if (::getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &errorLength) != 0) {
        return false;
    }
    struct tcp_info info {};
    socklen_t infoLength = sizeof(info);
    if (::getsockopt(fd, IPPROTO_TCP, TCP_INFO, &info, &infoLength) != 0) {
        return false;
    }
    int queued = 0;
    // SIOCOUTQ counts every byte not yet acknowledged, including bytes not yet sent.
    if (::ioctl(fd, SIOCOUTQ, &queued) != 0 || queued < 0) {
        queued = static_cast<int>(info.tcpi_unacked);
    }
    out.socketError = error;
    out.established = info.tcpi_state == TCP_ESTABLISHED;
    out.outstanding = static_cast<uint32_t>(queued);
    out.retransmits = info.tcpi_retransmits > info.tcpi_backoff ? info.tcpi_retransmits : info.tcpi_backoff;
    return true;
#else
    (void)fd;
    (void)out;
    return false;
#endif
}

/**
 * Probes a duplicate of the session socket and always closes it. With retireHalfOpen, a half-open socket is shut down
 * (the duplicate shares the connection), so the owner's next read fails and its own recovery starts immediately.
 */
inline TcpLivenessVerdict ProbeTcpSocket(int duplicateFd, std::chrono::milliseconds budget, bool retireHalfOpen) {
    if (duplicateFd < 0) {
        return TcpLivenessVerdict::Unsupported;
    }
    const TcpLivenessVerdict verdict = EvaluateTcpAckProbe(
        [duplicateFd](TcpAckSample& sample) { return ReadTcpAckSample(duplicateFd, sample); }, budget,
        []() { return std::chrono::steady_clock::now(); },
        [](std::chrono::milliseconds wait) { ::usleep(static_cast<useconds_t>(wait.count() * 1000)); });
#if REMOTEDESK_TCP_INFO_AVAILABLE
    if (retireHalfOpen && verdict == TcpLivenessVerdict::HalfOpen) {
        (void)::shutdown(duplicateFd, SHUT_RDWR);
    }
#else
    (void)retireHalfOpen;
#endif
    ::close(duplicateFd);
    return verdict;
}

}  // namespace remotedesk::net
