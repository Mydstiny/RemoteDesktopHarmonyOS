/** App-scope deferred ownership for every VNC engine implementation. */
#include "vnc_engine_lifecycle.h"
#include <condition_variable>
#include <cstdlib>
#include <deque>
#include <mutex>
#include <thread>
#include <utility>

namespace {
class VncDeferredJoiner {
public:
    // Start only after every member has been initialized.
    VncDeferredJoiner() { worker_ = std::thread([this]() { run(); }); }
    ~VncDeferredJoiner() {
        // The registry releases an owner only after its done fence. Method
        // callers retain shared ownership until concurrent joins have ended.
        if (worker_.joinable()) {
            {
                std::lock_guard<std::mutex> lock(mutex_);
                if (!workerDone_) std::abort();
            }
            worker_.join();
        }
    }
    bool enqueue(const std::shared_ptr<VncEngine>& engine) {
        if (!engine) return true;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (workerDone_) return false;
            pending_.push_back(engine);
        }
        condition_.notify_one();
        return true;
    }
    bool drainWithin(std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(mutex_);
        return condition_.wait_for(lock, timeout, [this]() {
            return pending_.empty() && active_ == 0;
        });
    }
    bool shutdownWithin(std::chrono::milliseconds timeout) {
        const auto deadline = std::chrono::steady_clock::now() + timeout;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            stopping_ = true;
        }
        condition_.notify_all();
        std::unique_lock<std::mutex> lock(mutex_);
        const bool done = condition_.wait_until(lock, deadline, [this]() { return workerDone_; });
        lock.unlock();
        if (!done) return false;
        std::unique_lock<std::timed_mutex> joinLock(joinMutex_, std::defer_lock);
        if (!joinLock.try_lock_until(deadline)) return false;
        if (!worker_.joinable()) return true;
        if (worker_.get_id() == std::this_thread::get_id()) return false;
        worker_.join();
        return true;
    }
    std::size_t remaining() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return pending_.size() + active_;
    }
private:
    void run() {
        for (;;) {
            std::shared_ptr<VncEngine> engine;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                condition_.wait(lock, [this]() { return stopping_ || !pending_.empty(); });
                if (pending_.empty() && stopping_) {
                    workerDone_ = true;
                    condition_.notify_all();
                    return;
                }
                engine = std::move(pending_.front());
                pending_.pop_front();
                ++active_;
            }
            engine->requestStop();
            if (!engine->workerDoneForDeferredJoin()) {
                {
                    std::lock_guard<std::mutex> lock(mutex_);
                    pending_.push_back(std::move(engine));
                    --active_;
                }
                condition_.notify_all();
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
                continue;
            }
            engine->joinAfterWorkerDone();
            engine.reset(); // Release the completed engine before publishing an empty drain fence.
            {
                std::lock_guard<std::mutex> lock(mutex_);
                --active_;
            }
            condition_.notify_all();
        }
    }
    mutable std::mutex mutex_;
    std::condition_variable condition_;
    std::deque<std::shared_ptr<VncEngine>> pending_;
    bool stopping_ = false;
    bool workerDone_ = false;
    std::size_t active_ = 0;
    std::timed_mutex joinMutex_;
    std::thread worker_;
};
struct Registry {
    std::mutex mutex;
    std::shared_ptr<VncDeferredJoiner> owner;
};
Registry& registry() {
    // Explicit app-scope shutdown, not static destruction of a joinable idle
    // thread. Completed owners are reclaimed; only this small registry persists.
    static auto* value = new Registry();
    return *value;
}
std::shared_ptr<VncDeferredJoiner> owner(bool create) {
    auto& r = registry();
    std::lock_guard<std::mutex> lock(r.mutex);
    if (!r.owner && create) r.owner = std::make_shared<VncDeferredJoiner>();
    return r.owner;
}
} // namespace

void VncEngineLifecycle::deferStopAndJoin(std::shared_ptr<VncEngine> engine) {
    if (!engine) return;
    engine->requestStop();
    for (;;) {
        auto target = owner(true);
        if (target->enqueue(engine)) return;
        auto& r = registry();
        std::lock_guard<std::mutex> lock(r.mutex);
        if (r.owner == target) r.owner = std::make_shared<VncDeferredJoiner>();
    }
}
bool VncEngineLifecycle::drainDeferredJoinsWithin(std::chrono::milliseconds timeout) {
    auto target = owner(false);
    return !target || target->drainWithin(timeout);
}
bool VncEngineLifecycle::shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout) {
    auto target = owner(false);
    if (!target) return true;
    if (!target->shutdownWithin(timeout)) return false;
    auto& r = registry();
    std::lock_guard<std::mutex> lock(r.mutex);
    if (r.owner == target) r.owner.reset();
    return true;
}
std::size_t VncEngineLifecycle::deferredJoinRemaining() {
    auto target = owner(false);
    return target ? target->remaining() : 0;
}
