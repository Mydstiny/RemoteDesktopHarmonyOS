#pragma once

#include <chrono>
#include <mutex>
#include <string>

class RustDeskDecoderProbeCache {
public:
    using Clock = std::chrono::steady_clock;

    template<class Probe>
    bool verify(const char* component, Clock::time_point now, Probe probe) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (component_ == component && now < expires_) return true;
        if (!probe()) {
            component_.clear();
            return false;
        }
        component_ = component;
        expires_ = now + std::chrono::seconds(5);
        return true;
    }

    void invalidate(const char* component) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (component && component_ == component) component_.clear();
    }

private:
    std::mutex mutex_;
    std::string component_;
    Clock::time_point expires_{};
};
