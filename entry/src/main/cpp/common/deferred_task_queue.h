#pragma once

// Delayed work on one worker thread (NET-09): replaces a detached thread that sleeps for each network change. A task
// is filed under a key; filing the same key again either moves it (Replace: the newest task, the newest deadline — a
// debounce) or leaves the one already there (KeepFirst). The queue holds at most `capacity` tasks; Schedule returns
// false when it is full or the worker cannot start, and the caller then does the work at once as before. Free of
// platform logging so scripts/tests/mesh_net09_test.cpp runs it on the host under ASan and TSan.

#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <functional>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>

namespace remotedesk {

class DeferredTaskQueue {
public:
    enum class Merge { Replace, KeepFirst };
    using Clock = std::chrono::steady_clock;

    explicit DeferredTaskQueue(std::size_t capacity = 256) : capacity_(capacity) {}

    ~DeferredTaskQueue() { Shutdown(); }

    DeferredTaskQueue(const DeferredTaskQueue&) = delete;
    DeferredTaskQueue& operator=(const DeferredTaskQueue&) = delete;

    bool Schedule(const std::string& key, std::chrono::milliseconds delay, std::function<void()> task,
        Merge merge = Merge::Replace) {
        if (!task) return false;
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopping_) return false;
        auto found = tasks_.find(key);
        if (found != tasks_.end()) {
            if (merge == Merge::KeepFirst) return true;
            found->second.deadline = Clock::now() + delay;
            found->second.task = std::move(task);
            condition_.notify_all();
            return true;
        }
        if (tasks_.size() >= capacity_) return false;
        if (!worker_.joinable()) {
            try {
                worker_ = std::thread([this] { Run(); });
            } catch (...) {
                return false;
            }
        }
        try {
            tasks_.emplace(key, Item{Clock::now() + delay, std::move(task)});
        } catch (...) {
            return false;
        }
        condition_.notify_all();
        return true;
    }

    // Drops a task that has not started.
    bool Cancel(const std::string& key) {
        std::lock_guard<std::mutex> lock(mutex_);
        return tasks_.erase(key) > 0;
    }

    std::size_t Pending() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return tasks_.size();
    }

    // Tasks that have run (host tests).
    std::size_t Ran() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return ran_;
    }

    // Stops the worker; tasks that have not run are dropped. A process-wide queue is never shut down.
    void Shutdown() {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            stopping_ = true;
            tasks_.clear();
            condition_.notify_all();
        }
        if (worker_.joinable() && worker_.get_id() != std::this_thread::get_id()) worker_.join();
    }

private:
    struct Item {
        Clock::time_point deadline;
        std::function<void()> task;
    };

    void Run() {
        std::unique_lock<std::mutex> lock(mutex_);
        while (!stopping_) {
            if (tasks_.empty()) {
                condition_.wait(lock);
                continue;
            }
            auto next = tasks_.begin();
            for (auto it = tasks_.begin(); it != tasks_.end(); ++it) {
                if (it->second.deadline < next->second.deadline) next = it;
            }
            const auto now = Clock::now();
            if (next->second.deadline > now) {
                // A copy: Cancel or Replace may change the entry while this waits.
                const Clock::time_point deadline = next->second.deadline;
                condition_.wait_until(lock, deadline);
                continue;
            }
            std::function<void()> task = std::move(next->second.task);
            tasks_.erase(next);
            ++ran_;
            lock.unlock();
            try {
                task();
            } catch (...) {
                // A task's failure stays with it; the queue keeps running.
            }
            task = nullptr;
            lock.lock();
        }
    }

    const std::size_t capacity_;
    mutable std::mutex mutex_;
    std::condition_variable condition_;
    std::map<std::string, Item> tasks_;
    std::thread worker_;
    std::size_t ran_ = 0;
    bool stopping_ = false;
};

}  // namespace remotedesk
