#pragma once

// The byte channel a proxy handshake runs on (NET-15). The SOCKS5 and HTTP CONNECT exchanges in socks5_client and
// proxy_transport are written once against this interface; FdChannel is the plain socket with a deadline and a
// cancellation token, and a caller with its own I/O rules can supply its own channel instead of its own handshake.
// Header-only and free of platform logging so every host lab links it without another source file.

#include <cerrno>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <poll.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <utility>

namespace remotedesk::proxy {

enum class Io {
    Done,
    Timeout,    // the deadline passed
    Closed,     // the peer closed the connection or the socket failed
    Cancelled,  // the caller's cancellation token fired
};

class Channel {
public:
    virtual ~Channel() = default;
    // Writes every byte or fails.
    virtual Io Send(const uint8_t* data, size_t size) = 0;
    // Reads exactly `size` bytes or fails. A handshake reads replies in pieces it knows the size of, so nothing that
    // follows the reply (the first bytes of the tunnelled protocol) is consumed here.
    virtual Io Receive(uint8_t* data, size_t size) = 0;
};

// A connected TCP fd, blocking or not; the fd's mode is left as it was. Waits are bounded by the deadline and, when a
// cancellation token is given, polled in short slices so a cancel ends the wait within kCancelSliceMs.
class FdChannel final : public Channel {
public:
    static constexpr int kCancelSliceMs = 50;

    FdChannel(int fd, std::chrono::steady_clock::time_point deadline,
        std::function<bool()> cancelled = std::function<bool()>())
        : fd_(fd), deadline_(deadline), cancelled_(std::move(cancelled)) {}

    Io Send(const uint8_t* data, size_t size) override {
        size_t sent = 0;
        while (sent < size) {
            const Io waited = Wait(POLLOUT);
            if (waited != Io::Done) return waited;
            int flags = 0;
#ifdef MSG_NOSIGNAL
            flags = MSG_NOSIGNAL;
#endif
            const ssize_t count = ::send(fd_, data + sent, size - sent, flags);
            if (count > 0) {
                sent += static_cast<size_t>(count);
            } else if (count < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) {
                continue;
            } else {
                return Io::Closed;
            }
        }
        return Io::Done;
    }

    Io Receive(uint8_t* data, size_t size) override {
        size_t received = 0;
        while (received < size) {
            const Io waited = Wait(POLLIN);
            if (waited != Io::Done) return waited;
            const ssize_t count = ::recv(fd_, data + received, size - received, 0);
            if (count > 0) {
                received += static_cast<size_t>(count);
            } else if (count < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) {
                continue;
            } else {
                return Io::Closed;
            }
        }
        return Io::Done;
    }

private:
    bool Cancelled() const { return cancelled_ && cancelled_(); }

    int RemainingMs() const {
        const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(
            deadline_ - std::chrono::steady_clock::now()).count();
        if (left <= 0) return 0;
        const long long cap = cancelled_ ? kCancelSliceMs : 60000;
        return static_cast<int>(left > cap ? cap : left);
    }

    Io Wait(short events) {
        for (;;) {
            if (Cancelled()) return Io::Cancelled;
            const int timeoutMs = RemainingMs();
            if (timeoutMs == 0) return Io::Timeout;
            pollfd item{fd_, events, 0};
            const int ready = ::poll(&item, 1, timeoutMs);
            if (ready > 0) return Io::Done;
            if (ready == 0) continue;
            if (errno != EINTR) return Io::Closed;
        }
    }

    int fd_;
    std::chrono::steady_clock::time_point deadline_;
    std::function<bool()> cancelled_;
};

} // namespace remotedesk::proxy
