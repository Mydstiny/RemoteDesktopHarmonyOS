/**
 * vnc_redraw_pump.h - off-UI-thread retained-frame redraw for VNC sessions.
 *
 * RFB is demand-driven: a still desktop sends no framebuffer update, so a
 * canvas transform (pinch, pan, rotate) must not wait for the next VNC frame.
 * The renderer's session redraw callback only calls notify(), which never
 * blocks on EGL. A dedicated worker coalesces bursts and invokes the supplied
 * present function (the NAPI layer presents the retained texture for the
 * exact session owner/generation). Header-only and renderer-agnostic so host
 * tests can exercise it without the OHOS renderer.
 */
#ifndef VNC_REDRAW_PUMP_H
#define VNC_REDRAW_PUMP_H

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <utility>

class VncRedrawPump : public std::enable_shared_from_this<VncRedrawPump> {
public:
    using PresentFunction = std::function<void()>;

    explicit VncRedrawPump(PresentFunction present,
                           std::chrono::milliseconds minInterval = std::chrono::milliseconds(4))
        : present_(std::move(present)), minInterval_(minInterval) {}

    ~VncRedrawPump() { stop(); }

    VncRedrawPump(const VncRedrawPump&) = delete;
    VncRedrawPump& operator=(const VncRedrawPump&) = delete;

    /**
     * Start the worker. The pump must be shared-owned: the worker retains it
     * until run() returns, so a present that drops the last external owner
     * can never destroy the pump under its own thread.
     */
    bool start() {
        std::shared_ptr<VncRedrawPump> self;
        try {
            self = shared_from_this();
        } catch (const std::bad_weak_ptr&) {
            return false;
        }
        std::lock_guard<std::mutex> lock(mutex_);
        if (worker_.joinable() || stopped_ || !present_) return false;
        try {
            worker_ = std::thread([self]() { self->run(); });
        } catch (...) {
            return false;
        }
        return true;
    }

    /** Request one retained redraw. Safe from the UI thread; never blocks on EGL. */
    void notify() {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (stopped_) return;
            pending_ = true;
        }
        cv_.notify_one();
    }

    /** Non-blocking stop request; safe while the caller holds renderer leases. */
    void requestStop() {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            stopped_ = true;
            pending_ = false;
        }
        cv_.notify_all();
    }

    /**
     * Stop and join. From the pump thread itself (its present released the
     * last session owner) the worker is detached instead of self-joined.
     */
    void stop() {
        std::thread worker;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            stopped_ = true;
            pending_ = false;
            if (worker_.joinable()) {
                if (worker_.get_id() == std::this_thread::get_id()) {
                    worker_.detach();
                } else {
                    worker = std::move(worker_);
                }
            }
        }
        cv_.notify_all();
        if (worker.joinable()) worker.join();
    }

    uint64_t presentedCount() const { return presented_.load(std::memory_order_relaxed); }
    uint64_t requestedCount() const { return requested_.load(std::memory_order_relaxed); }

private:
    void run() {
        auto lastPresent = std::chrono::steady_clock::time_point {};
        for (;;) {
            {
                std::unique_lock<std::mutex> lock(mutex_);
                cv_.wait(lock, [this]() { return stopped_ || pending_; });
                if (stopped_) return;
                // Coalesce: a burst of transform publications becomes one
                // redraw at most every minInterval_.
                const auto due = lastPresent + minInterval_;
                if (std::chrono::steady_clock::now() < due) {
                    cv_.wait_until(lock, due, [this]() { return stopped_; });
                    if (stopped_) return;
                }
                pending_ = false;
            }
            requested_.fetch_add(1, std::memory_order_relaxed);
            try {
                present_();
            } catch (...) {
                // A failed retained redraw is skipped; the next VNC frame or
                // transform publication presents again.
            }
            presented_.fetch_add(1, std::memory_order_relaxed);
            lastPresent = std::chrono::steady_clock::now();
        }
    }

    PresentFunction present_;
    const std::chrono::milliseconds minInterval_;
    std::mutex mutex_;
    std::condition_variable cv_;
    bool pending_ = false;
    bool stopped_ = false;
    std::thread worker_;
    std::atomic<uint64_t> presented_ {0};
    std::atomic<uint64_t> requested_ {0};
};

#endif // VNC_REDRAW_PUMP_H
