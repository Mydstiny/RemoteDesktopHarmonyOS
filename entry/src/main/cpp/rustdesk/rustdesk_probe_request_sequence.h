#ifndef REMOTEDESK_RUSTDESK_PROBE_REQUEST_SEQUENCE_H
#define REMOTEDESK_RUSTDESK_PROBE_REQUEST_SEQUENCE_H

#include <atomic>
#include <cstdint>

namespace remotedesk::rustdesk_transport {

// RustDesk probes expose a cancellable Rust registry to ArkTS.
// Request IDs therefore share a process-local sequence of exact JS numbers.
class ProbeRequestSequence final {
public:
    static constexpr uint64_t kMaxExactId = (uint64_t{1} << 53) - 1;

    explicit ProbeRequestSequence(uint64_t first = 1) : next_(first) {}

    uint64_t next() {
        uint64_t id = next_.load(std::memory_order_relaxed);
        while (id > 0 && id <= kMaxExactId) {
            if (next_.compare_exchange_weak(id, id + 1, std::memory_order_relaxed)) {
                return id;
            }
        }
        // Exhaustion is terminal. Wrapping would let a late cancellation reach new work.
        return 0;
    }

private:
    std::atomic<uint64_t> next_;
};

}  // namespace remotedesk::rustdesk_transport

#endif
