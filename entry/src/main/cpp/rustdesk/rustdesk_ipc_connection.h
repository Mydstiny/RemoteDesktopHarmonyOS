#pragma once

#include <cerrno>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <poll.h>
#include <mutex>
#include <sys/socket.h>
#include <unistd.h>

// One accepted helper client. A slow connect worker keeps the reply descriptor alive,
// but cannot publish a TCP connection after that client disconnected or replaced its attempt.
class RustDeskIpcConnection final {
public:
    explicit RustDeskIpcConnection(int clientFd) : clientFd_(clientFd) {}
    ~RustDeskIpcConnection() {
        closePeer();
        close(clientFd_);
    }
    int clientFd() const { return clientFd_; }

    uint64_t beginAttempt() {
        std::lock_guard<std::mutex> lock(mutex_);
        return ++generation_;
    }
    // Send the legacy acknowledgement and adopt its TCP descriptor in the same
    // generation. A full socket waits outside the mutex so a new attempt can retire it.
    bool completeAttempt(uint64_t generation, int peerFd, const uint8_t* reply, size_t size) {
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        for (;;) {
            {
                std::lock_guard<std::mutex> lock(mutex_);
                if (generation != generation_) break;
                const ssize_t sent = send(clientFd_, reply, size, MSG_DONTWAIT | MSG_NOSIGNAL);
                if (sent >= 0 && static_cast<size_t>(sent) == size) {
                    if (peerFd >= 0) {
                        closePeer();
                        peerFd_ = peerFd;
                    }
                    return true;
                }
                // A truncated acknowledgement cannot be mixed with a newer frame.
                if (sent >= 0 || (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) {
                    shutdown(clientFd_, SHUT_RDWR);
                    break;
                }
            }
            const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(
                deadline - std::chrono::steady_clock::now()).count();
            pollfd writable{clientFd_, POLLOUT, 0};
            if (left > 0) {
                const int ready = poll(&writable, 1, static_cast<int>(left));
                if (ready > 0 || (ready < 0 && errno == EINTR)) continue;
            }
            std::lock_guard<std::mutex> lock(mutex_);
            if (generation == generation_) shutdown(clientFd_, SHUT_RDWR);
            break;
        }
        if (peerFd >= 0) close(peerFd);
        return false;
    }
    void disconnectPeer() {
        std::lock_guard<std::mutex> lock(mutex_);
        ++generation_;
        closePeer();
    }
    void retire() {
        disconnectPeer();
        shutdown(clientFd_, SHUT_RDWR);
    }

private:
    void closePeer() {
        if (peerFd_ >= 0) {
            close(peerFd_);
            peerFd_ = -1;
        }
    }

    const int clientFd_;
    std::mutex mutex_;
    uint64_t generation_ = 0;
    int peerFd_ = -1;
};
