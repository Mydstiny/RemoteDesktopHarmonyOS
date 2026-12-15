#include "frame_motion_clock.h"
#include "frame_motion_vsync_registry.h"

#include <hilog/log.h>
#include <native_vsync/native_vsync.h>

#include <cstdint>
#include <mutex>
#include <string>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3200
#define LOG_TAG "RD_FrameMotion"

namespace Render {

struct FrameMotionClock::Shared {
    std::mutex mutex;
    OH_NativeVSync* vsync = nullptr;
    Tick tick;
    Stall stall;
    bool running = false;
    bool requestInFlight = false;
    // Registry token of the pending request (0 when none); dropped by the owner's destructor.
    uint64_t inFlightToken = 0;
    // Set by the owner's destructor, which destroys the vsync object itself: a late callback holding the last
    // reference must neither recreate it nor destroy it on the vsync thread.
    bool dead = false;
    // Bumped by every Start and Stop. A tick that ran while the clock was stopped or started again must not end the
    // newer run with its own answer.
    uint64_t serial = 0;
};

namespace {

using VsyncRegistry = FrameMotionVsyncRegistry<FrameMotionClock::Shared>;

// Never destroyed: a vsync callback may still arrive on the vsync thread during process exit.
VsyncRegistry& Registry() {
    static VsyncRegistry* registry = new VsyncRegistry();
    return *registry;
}

void OnVsync(long long /*timestamp*/, void* data);

// Caller holds shared->mutex.
bool RequestNextLocked(const std::shared_ptr<FrameMotionClock::Shared>& shared) {
    if (shared->requestInFlight) {
        return true;
    }
    if (shared->dead) {
        return false;
    }
    if (shared->vsync == nullptr) {
        static const std::string kName = "RemoteDeskFrameMotion";
        shared->vsync = OH_NativeVSync_Create(kName.c_str(), static_cast<unsigned int>(kName.size()));
        if (shared->vsync == nullptr) {
            OH_LOG_WARN(LOG_APP, "[FrameMotion] vsync unavailable");
            return false;
        }
    }
    const uint64_t token = Registry().Admit(shared);
    if (token == 0) {
        OH_LOG_WARN(LOG_APP, "[FrameMotion] vsync request could not be registered");
        return false;
    }
    const int rc = OH_NativeVSync_RequestFrame(shared->vsync, OnVsync, VsyncRegistry::TokenData(token));
    if (rc != 0) {
        Registry().Drop(token);
        OH_LOG_WARN(LOG_APP, "[FrameMotion] vsync request failed rc=%{public}d", rc);
        return false;
    }
    shared->requestInFlight = true;
    shared->inFlightToken = token;
    return true;
}

void OnVsync(long long /*timestamp*/, void* data) {
    const std::shared_ptr<FrameMotionClock::Shared> shared = Registry().Take(VsyncRegistry::TokenFromData(data));
    if (!shared) {
        return;
    }
    FrameMotionClock::Tick tick;
    uint64_t serial = 0;
    {
        std::lock_guard<std::mutex> lock(shared->mutex);
        shared->requestInFlight = false;
        shared->inFlightToken = 0;
        if (!shared->running) {
            return;
        }
        tick = shared->tick;
        serial = shared->serial;
    }
    const bool tickKeep = tick && tick();
    FrameMotionClock::Stall stall;
    {
        std::lock_guard<std::mutex> lock(shared->mutex);
        // Started again during the tick: the newer run decides, so keep it going whatever this tick answered.
        const bool keep = tickKeep || (shared->serial != serial && shared->running);
        if (!keep || !shared->running) {
            shared->running = false;
            shared->tick = nullptr;
            shared->stall = nullptr;
            return;
        }
        if (RequestNextLocked(shared)) {
            return;
        }
        shared->running = false;
        shared->tick = nullptr;
        if (!shared->dead) {
            stall = std::move(shared->stall);
        }
        shared->stall = nullptr;
    }
    if (stall) {
        stall();
    }
}

}  // namespace

FrameMotionClock::FrameMotionClock() : shared_(std::make_shared<Shared>()) {}

FrameMotionClock::~FrameMotionClock() {
    OH_NativeVSync* vsync = nullptr;
    uint64_t pendingToken = 0;
    {
        std::lock_guard<std::mutex> lock(shared_->mutex);
        pendingToken = shared_->inFlightToken;
        shared_->inFlightToken = 0;
        shared_->running = false;
        shared_->tick = nullptr;
        shared_->stall = nullptr;
        shared_->dead = true;
        vsync = shared_->vsync;
        shared_->vsync = nullptr;
    }
    // Destroyed here, on the owner's thread; a pending callback only holds a weak reference.
    if (vsync != nullptr) {
        OH_NativeVSync_Destroy(vsync);
    }
    // A request the destroyed vsync object will never answer: release its box here. A callback already running
    // took the token first and holds its own reference.
    if (pendingToken != 0) {
        Registry().Drop(pendingToken);
    }
}

bool FrameMotionClock::Start(Tick tick, Stall stall) {
    std::lock_guard<std::mutex> lock(shared_->mutex);
    ++shared_->serial;
    if (shared_->running) {
        return true;
    }
    shared_->tick = std::move(tick);
    shared_->stall = std::move(stall);
    shared_->running = true;
    if (!RequestNextLocked(shared_)) {
        shared_->running = false;
        shared_->tick = nullptr;
        shared_->stall = nullptr;
        return false;
    }
    return true;
}

void FrameMotionClock::Stop() {
    std::lock_guard<std::mutex> lock(shared_->mutex);
    ++shared_->serial;
    shared_->running = false;
    shared_->tick = nullptr;
    shared_->stall = nullptr;
}

}  // namespace Render
