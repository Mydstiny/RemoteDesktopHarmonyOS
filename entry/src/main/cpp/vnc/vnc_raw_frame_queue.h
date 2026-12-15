/** Bounded snapshots between the RFB decoder and its single presentation worker. */
#ifndef VNC_RAW_FRAME_QUEUE_H
#define VNC_RAW_FRAME_QUEUE_H
#include "vnc_media_types.h"
#include <array>
#include <chrono>
#include <condition_variable>
#include <mutex>

namespace VncMedia {
class RawFrameQueue final {
public:
    struct Statistics {
        uint64_t submitted = 0, delivered = 0, superseded = 0, rejected = 0, copiedBytes = 0;
        size_t pendingBytes = 0, inFlightBytes = 0, peakOwnedBytes = 0;
    };
    // A complete framebuffer is at most64MiB. Keep only one pending and one
    // in-flight snapshot. The decoder's own framebuffer is a separate budget.
    static constexpr size_t kDefaultBudget = 2 * kMaxRawFrameBytes;
    explicit RawFrameQueue(Scope scope, size_t budget = kDefaultBudget);
    bool submit(const VideoFrame& frame, const Scope& scope, std::string& error);
    std::shared_ptr<const RawFrameLease> waitTake();
    std::shared_ptr<const RawFrameLease> tryTake();
    void complete();
    // A Fence BlockBefore may acknowledge only after earlier local consumers
    // return. No user callback executes under this queue's mutex.
    bool waitIdleWithin(std::chrono::milliseconds timeout);
    // Stop closes admission, drops pending pixels and wakes the presenter.
    // An in-flight callback retains its lease until it returns; no forced free.
    void stop();
    Statistics statistics() const;
private:
    struct Slot {
        std::shared_ptr<std::vector<uint8_t>> pixels;
        std::shared_ptr<std::atomic<bool>> available;
        bool writable() const { return !pixels || available->load(std::memory_order_acquire); }
        // Differences accumulated while the consumer owns this slot.
        struct Damage {
            int left, top, right, bottom;
        };
        std::array<Damage, 16> damage {};
        size_t damageCount = 0;
        bool mergedDamage = false;
        bool full = true;

        void includeDamage(const VideoFrame& frame, bool geometryChanged);
        size_t copyPixels(const VideoFrame& frame);
    };

    std::shared_ptr<const RawFrameLease> takeLocked();
    mutable std::mutex mutex_;
    std::condition_variable cv_;
    Scope scope_;
    const size_t budget_;
    bool stopped_ = false, fullNext_ = true;
    int width_ = 0, height_ = 0, stride_ = 0;
    std::array<Slot, 2> slots_;
    std::shared_ptr<const RawFrameLease> pending_;
    Statistics stats_;
};
} // namespace VncMedia
#endif
