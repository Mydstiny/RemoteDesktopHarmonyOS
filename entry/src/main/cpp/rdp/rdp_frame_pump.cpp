/**
 * rdp_frame_pump.cpp - owned latest-frame render worker for FreeRDP GDI frames
 */

#include "rdp_frame_pump.h"
#include "rdp_frame_scheduler.h"
#include "render/gl_renderer.h"
#include "rdp_transform_refresh_policy.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <condition_variable>
#include <exception>
#include <hilog/log.h>
#include <list>
#include <mutex>
#include <thread>
#include <utility>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0004
#define LOG_TAG "RDP_FRAME_PUMP"

namespace {

int64_t SteadyNowUs() {
    return std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

} // namespace

struct RdpFramePump::PumpState {
    void requestStopLocked() {
        if (!running_) {
            return;
        }
        running_ = false;
        ++pumpGeneration_;
        hasFrame_ = false;
        sourceSizePending_ = false;
        transformRefreshRequested_ = false;
        transformRefreshSequence_ = 0;
        owner_ = {};
        frame_ = {};
        cv_.notify_all();
    }

    void workerJoined(uint64_t run) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            requestStopLocked();
            joinedRun_ = run;
        }
        cv_.notify_all();
    }

    bool isCurrent(uint64_t generation) const {
        std::lock_guard<std::mutex> lock(mutex_);
        return running_ && pumpGeneration_ == generation;
    }

    bool submitLatest(RdpFrameSubmission&& submission);
    bool requestSourceSize(const RdpRendererGeometryRequest& size);
    void requestTransformRefresh();
    void invalidatePending();
    void loop();
    /** Emits a completed one-second window from either source or retained redraws. */
    void emitPresentationMetricsWindow();
    void maybeBeginPboExperiment(const RdpFrameSubmission& frame,
                                 const RdpGlUploadGateSnapshot& uploadGate);
    void recordPboExperiment(const RdpPresentMetrics& present,
                             const RdpFrameSubmission& frame);
    void abortPboExperiment(const RdpFrameSubmission& frame, const char* reason,
                            int64_t experimentP95Us = 0);

    mutable std::mutex mutex_;
    std::condition_variable cv_;
    std::thread::id workerId_;
    bool running_ = false;
    uint64_t workerRun_ = 0;
    uint64_t joinedRun_ = 0;
    std::atomic<bool> deferred_ {false};
    bool hasFrame_ = false;
    RdpRendererGeometryRequest sourceSize_;
    uint64_t sourceSizeSequence_ = 0;
    int64_t sourceSizeRetryAtUs_ = 0;
    bool sourceSizePending_ = false;
    bool transformRefreshRequested_ = false;
    uint64_t transformRefreshSequence_ = 0;
    uint64_t pumpGeneration_ = 0;
    Render::DecoderSessionIdentity owner_;
    RdpFrameSubmission frame_;
    RdpPresentationMetrics metrics_;
    RdpFrameScheduler scheduler_;
    RdpGlUploadGate glUploadGate_;
    std::atomic<uint64_t> submitted_ {0};
    std::atomic<uint64_t> rendered_ {0};
    std::atomic<uint64_t> replaced_ {0};
    std::atomic<uint64_t> rejected_ {0};
    std::atomic<int64_t> lastWorkerCostUs_ {0};
    std::atomic<bool> fullResyncRequired_ {true};
    bool pboExperimentEnabled_ = false;
    bool pboExperimentComplete_ = false;
    int64_t pboBaselineWorkerP95Us_ = 0;
    size_t pboTrialSampleCount_ = 0;
    std::array<int64_t, RdpGlUploadGate::kDecisionSamples> pboTrialWorkerSamples_ {};
};

// Own the joinable handle before the worker can run. A timed-out facade only
// marks its record as deferred. The reaper joins completed workers independently
// so an in-flight renderer call can't delay reclamation of other pumps.
class RdpFramePump::Reaper {
public:
    bool start(const std::shared_ptr<PumpState>& state, uint64_t run) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopping_) {
            if (completedCycle_ != cycle_) {
                return false;
            }
            joinReaper();
        }
        if (!worker_.joinable()) {
            worker_ = std::thread([this]() { reap(); });
            ++cycle_;
        }
        auto entry = workers_.emplace(workers_.end(), state, run);
        try {
            entry->worker = std::thread([state, run]() {
                // Damage snapshots are owned storage. The renderer resolves an
                // owner lease and a strong renderer reference for each call.
                // The worker never reaches back into the pump facade or adapter.
                state->loop();
                reaper().complete(*state, run);
            });
            state->workerId_ = entry->worker.get_id();
        } catch (...) {
            workers_.erase(entry);
            throw;
        }
        return true;
    }

    void defer(const PumpState& state, uint64_t run) {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto entry = find(state, run);
        if (entry != workers_.end()) {
            entry->deferred = true;
        }
    }

    bool drainWithin(std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(mutex_);
        return cv_.wait_for(lock, timeout, [this]() {
            return remainingLocked() == 0;
        });
    }

    std::size_t remaining() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return remainingLocked();
    }

    bool shutdownWithin(std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(mutex_);
        if (!worker_.joinable()) {
            return true;
        }
        const uint64_t cycle = cycle_;
        stopping_ = true;
        cv_.notify_all();
        if (!cv_.wait_for(lock, timeout, [this, cycle]() {
                return completedCycle_ >= cycle;
            })) {
            return false;
        }
        if (cycle == cycle_) {
            joinReaper();
        }
        return true;
    }

private:
    struct Entry {
        Entry(const std::shared_ptr<PumpState>& workerState, uint64_t workerRun)
            : state(workerState), run(workerRun) {}

        std::shared_ptr<PumpState> state;
        uint64_t run;
        std::thread worker;
        bool complete = false;
        bool deferred = false;
    };

    std::list<Entry>::iterator find(const PumpState& state, uint64_t run) {
        return std::find_if(workers_.begin(), workers_.end(), [&](const Entry& entry) {
            return entry.state.get() == &state && entry.run == run;
        });
    }

    std::size_t remainingLocked() const {
        return static_cast<std::size_t>(std::count_if(workers_.begin(), workers_.end(),
            [](const Entry& entry) { return entry.deferred; }));
    }

    void complete(const PumpState& state, uint64_t run) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            const auto entry = find(state, run);
            if (entry != workers_.end()) {
                entry->complete = true;
            }
        }
        cv_.notify_all();
    }

    void joinReaper() {
        if (worker_.joinable()) {
            worker_.join();
        }
        stopping_ = false;
    }

    void reap() {
        std::unique_lock<std::mutex> lock(mutex_);
        for (;;) {
            auto completed = workers_.end();
            cv_.wait(lock, [&]() {
                completed = std::find_if(workers_.begin(), workers_.end(),
                    [](const Entry& entry) { return entry.complete; });
                return completed != workers_.end() || (stopping_ && workers_.empty());
            });
            if (completed == workers_.end()) {
                completedCycle_ = cycle_;
                cv_.notify_all();
                return;
            }
            auto state = completed->state;
            std::thread worker = std::move(completed->worker);
            const uint64_t run = completed->run;
            lock.unlock();
            worker.join();
            state->workerJoined(run);
            lock.lock();
            completed->state.reset();
            lock.unlock();
            state.reset();
            lock.lock();
            workers_.erase(completed);
            cv_.notify_all();
        }
    }

    mutable std::mutex mutex_;
    std::condition_variable cv_;
    std::list<Entry> workers_;
    std::thread worker_;
    uint64_t cycle_ = 0;
    uint64_t completedCycle_ = 0;
    bool stopping_ = false;
};

RdpFramePump::Reaper& RdpFramePump::reaper() {
    // Process scope. Explicit shutdown has a deadline and joins the owner
    // after its last record; a static destructor cannot safely do that.
    static auto* const owner = new Reaper();
    return *owner;
}

RdpFramePump::RdpFramePump() : state_(std::make_shared<PumpState>()) {}

RdpFramePump::~RdpFramePump() {
    stop();
}

bool RdpFramePump::start(Render::DecoderSessionIdentity owner) {
    auto& state = *state_;
    std::lock_guard<std::mutex> lock(state.mutex_);
    if (state.running_) {
        return true;
    }
    if (state.joinedRun_ != state.workerRun_) {
        return false;
    }
    const uint64_t run = ++state.workerRun_;
    ++state.pumpGeneration_;
    state.running_ = true;
    state.hasFrame_ = false;
    state.sourceSize_ = {};
    state.sourceSizeSequence_ = 0;
    state.sourceSizeRetryAtUs_ = 0;
    state.sourceSizePending_ = false;
    state.transformRefreshRequested_ = false;
    state.transformRefreshSequence_ = 0;
    state.owner_ = owner;
    state.frame_ = {};
    state.deferred_.store(false, std::memory_order_release);
    state.fullResyncRequired_.store(true, std::memory_order_release);
    state.metrics_.reset(SteadyNowUs());
    state.scheduler_.reset();
    state.glUploadGate_.reset();
    state.pboExperimentEnabled_ = false;
    state.pboExperimentComplete_ = false;
    state.pboBaselineWorkerP95Us_ = 0;
    state.pboTrialSampleCount_ = 0;
    state.pboTrialWorkerSamples_.fill(0);
    state.submitted_.store(0, std::memory_order_relaxed);
    state.rendered_.store(0, std::memory_order_relaxed);
    state.replaced_.store(0, std::memory_order_relaxed);
    state.rejected_.store(0, std::memory_order_relaxed);
    state.lastWorkerCostUs_.store(0, std::memory_order_relaxed);
    try {
        if (reaper().start(state_, run)) {
            return true;
        }
        OH_LOG_WARN(LOG_APP, "[RDP-PUMP] start rejected while the reaper is shutting down");
    } catch (const std::exception& e) {
        OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] start failed: %{public}s", e.what());
    } catch (...) {
        OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] start failed: unknown exception");
    }
    state.requestStopLocked();
    state.joinedRun_ = run;
    return false;
}

void RdpFramePump::requestStop() {
    std::lock_guard<std::mutex> lock(state_->mutex_);
    state_->requestStopLocked();
}

void RdpFramePump::stop() {
    if (!state_->deferred_.load(std::memory_order_acquire)) {
        (void)stopWithin(std::chrono::milliseconds(500));
    }
}

bool RdpFramePump::stopWithin(std::chrono::milliseconds timeout) {
    auto& state = *state_;
    std::unique_lock<std::mutex> lock(state.mutex_);
    state.requestStopLocked();
    const uint64_t run = state.workerRun_;
    if (state.joinedRun_ >= run) {
        return true;
    }
    if (state.workerId_ != std::this_thread::get_id() &&
        state.cv_.wait_for(lock, timeout, [&]() { return state.joinedRun_ >= run; })) {
        return true;
    }
    // The record was admitted at start, so the timeout path cannot lose a
    // joinable thread even if the last facade is destructing.
    state.deferred_.store(true, std::memory_order_release);
    lock.unlock();
    reaper().defer(state, run);
    return false;
}

bool RdpFramePump::drainDeferredJoinsWithin(std::chrono::milliseconds timeout) {
    return reaper().drainWithin(timeout);
}

bool RdpFramePump::shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout) {
    return reaper().shutdownWithin(timeout);
}

std::size_t RdpFramePump::deferredJoinRemaining() {
    return reaper().remaining();
}

bool RdpFramePump::PumpState::submitLatest(RdpFrameSubmission&& submission) {
    if (!submission.damageSource) {
        return false;
    }

    const int64_t enqueuedAtUs = submission.enqueuedAtUs;
    const int64_t callbackUs = submission.callbackUs;
    bool replaced = false;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!running_) {
            return false;
        }
        replaced = hasFrame_;
        if (replaced) {
            replaced_.fetch_add(1, std::memory_order_relaxed);
        }
        submission.pumpGeneration = pumpGeneration_;
        if (submission.owner.valid()) {
            owner_ = submission.owner;
        }
        frame_ = std::move(submission);
        hasFrame_ = true;
        submitted_.fetch_add(1, std::memory_order_relaxed);
        metrics_.recordSubmission(enqueuedAtUs, 0, 0, callbackUs, replaced);
    }
    // Wake even when this submission replaced an already pending frame. The
    // worker may be sleeping until the old pacing deadline; without a wake it
    // cannot apply the latest-frame queue-age bound promptly.
    cv_.notify_one();
    return true;
}

bool RdpFramePump::PumpState::requestSourceSize(const RdpRendererGeometryRequest& size) {
    if (!size.valid()) {
        return false;
    }
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!running_ || size.olderThan(sourceSize_)) {
            return false;
        }
        sourceSize_ = size;
        ++sourceSizeSequence_;
        sourceSizePending_ = true;
    }
    cv_.notify_one();
    return true;
}

void RdpFramePump::PumpState::requestTransformRefresh() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!running_) {
            return;
        }
        transformRefreshRequested_ = true;
        ++transformRefreshSequence_;
    }
    cv_.notify_one();
}

void RdpFramePump::PumpState::invalidatePending() {
    bool rejectedPending = false;
    uint64_t rendererGeneration = 0;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        ++pumpGeneration_;
        rejectedPending = hasFrame_;
        hasFrame_ = false;
        transformRefreshRequested_ = false;
        transformRefreshSequence_ = 0;
        frame_ = RdpFrameSubmission();
        fullResyncRequired_.store(true, std::memory_order_release);
    }
    if (rejectedPending) {
        rejected_.fetch_add(1, std::memory_order_relaxed);
        RdpPresentMetrics rejected;
        rejected.result = RdpPresentResult::GenerationMismatch;
        rejected.generation = rendererGeneration;
        metrics_.recordPresent(SteadyNowUs(), rejected);
    }
    cv_.notify_all();
}

void RdpFramePump::PumpState::loop() {
    try {
    OH_LOG_INFO(LOG_APP, "[RDP-PUMP] render worker started");
    int64_t nextPresentAtUs = 0;
    int64_t nextTransformPresentAtUs = 0;
    while (true) {
        RdpFrameSubmission frame;
        RdpRendererGeometryRequest sourceSize;
        uint64_t selectedSourceSizeSequence = 0;
        bool renderRetainedTransform = false;
        uint64_t selectedPumpGeneration = 0;
        Render::DecoderSessionIdentity selectedOwner;
        uint64_t transformSequenceAtSourceSelection = 0;
        {
            std::unique_lock<std::mutex> lock(mutex_);
            while (running_) {
                const int64_t nowUs = SteadyNowUs();
                if (sourceSizePending_) {
                    if (nowUs < sourceSizeRetryAtUs_) {
                        cv_.wait_for(lock, std::chrono::microseconds(sourceSizeRetryAtUs_ - nowUs));
                        continue;
                    }
                    sourceSize = sourceSize_;
                    selectedSourceSizeSequence = sourceSizeSequence_;
                    selectedPumpGeneration = pumpGeneration_;
                    selectedOwner = owner_;
                    break;
                }
                const RdpTransformRefreshDecision decision = DecideRdpTransformRefresh(
                    hasFrame_, transformRefreshRequested_, nowUs,
                    nextPresentAtUs, nextTransformPresentAtUs,
                    hasFrame_ ? frame_.enqueuedAtUs : 0);
                if (decision.action == RdpTransformRefreshAction::PresentSourceFrame) {
                    frame = std::move(frame_);
                    frame_ = RdpFrameSubmission();
                    hasFrame_ = false;
                    if (frame.pumpGeneration == pumpGeneration_) {
                        selectedPumpGeneration = pumpGeneration_;
                        selectedOwner = frame.owner;
                        transformSequenceAtSourceSelection = transformRefreshSequence_;
                        break;
                    }
                    frame = RdpFrameSubmission();
                    continue;
                }
                if (decision.action == RdpTransformRefreshAction::PresentRetainedFrame) {
                    transformRefreshRequested_ = false;
                    selectedPumpGeneration = pumpGeneration_;
                    selectedOwner = owner_;
                    renderRetainedTransform = true;
                    break;
                }

                if (decision.waitUntilUs == 0) {
                    cv_.wait(lock, [this]() {
                        return !running_ || sourceSizePending_ || hasFrame_ || transformRefreshRequested_;
                    });
                    continue;
                }
                const int64_t waitUs = std::max<int64_t>(1, decision.waitUntilUs - nowUs);
                cv_.wait_for(lock, std::chrono::microseconds(waitUs));
            }
            if (!running_) {
                break;
            }
        }

        if (sourceSize.valid()) {
            if (!isCurrent(selectedPumpGeneration)) {
                continue;
            }
            const auto result = RendererNapi::TrySetActiveRdpSourceSize(selectedOwner, sourceSize);
            std::lock_guard<std::mutex> lock(mutex_);
            if (running_ && selectedPumpGeneration == pumpGeneration_) {
                const bool busy = result == RdpSourceSizeResult::Busy;
                sourceSizeRetryAtUs_ = busy ? NextRdpTransformRefreshDeadlineUs(SteadyNowUs()) : 0;
                if (selectedSourceSizeSequence == sourceSizeSequence_ && !busy) {
                    sourceSizePending_ = false;
                }
            }
            continue;
        }

        if (renderRetainedTransform) {
            RdpPresentMetrics present;
            present.retainedFrame = true;
            const RdpPresentationTarget target = selectedOwner.valid() ?
                RendererNapi::GetActivePresentationTarget(selectedOwner) :
                RendererNapi::GetActivePresentationTarget();
            if (!isCurrent(selectedPumpGeneration)) {
                continue;
            }
            try {
                present.generation = target.generation;
                present = target.ready() ?
                    (selectedOwner.valid() ?
                        RendererNapi::PresentRetainedActive(selectedOwner, target.generation) :
                        RendererNapi::PresentRetainedActive(target.generation)) : RdpPresentMetrics();
                if (!target.ready()) {
                    present.result = target.rejection;
                    present.generation = target.generation;
                    present.retainedFrame = true;
                }
            } catch (const std::exception& e) {
                present.result = RdpPresentResult::Exception;
                OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] retained transform exception: %{public}s", e.what());
            } catch (...) {
                present.result = RdpPresentResult::Exception;
                OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] retained transform exception: unknown");
            }
            if (present.presented()) {
                rendered_.fetch_add(1, std::memory_order_relaxed);
                lastWorkerCostUs_.store(present.workerUs(), std::memory_order_release);
            } else {
                rejected_.fetch_add(1, std::memory_order_relaxed);
            }
            metrics_.recordPresent(SteadyNowUs(), present);
            nextTransformPresentAtUs = NextRdpTransformRefreshDeadlineUs(SteadyNowUs());
            emitPresentationMetricsWindow();
            continue;
        }
        if (!frame.damageSource) {
            continue;
        }

        const int64_t queueWaitUs =
            frame.enqueuedAtUs > 0 ? SteadyNowUs() - frame.enqueuedAtUs : 0;
        const int64_t snapshotBeginUs = SteadyNowUs();
        RdpDamageSnapshot snapshot = frame.damageSource->takeSnapshot();
        const int64_t snapshotCopyUs = SteadyNowUs() - snapshotBeginUs;
        if (snapshot.deferred) {
            const int64_t retryNowUs = SteadyNowUs();
            const int64_t retryAtUs = snapshot.retryAtUs > retryNowUs ?
                snapshot.retryAtUs : retryNowUs + 1000;
            metrics_.recordDeferred(retryNowUs);
            if (retryAtUs > nextPresentAtUs) {
                nextPresentAtUs = retryAtUs;
            }
            std::lock_guard<std::mutex> lock(mutex_);
            if (running_ && !hasFrame_ && frame.pumpGeneration == pumpGeneration_) {
                frame_ = std::move(frame);
                hasFrame_ = true;
            }
            continue;
        }
        if (snapshot.valid) {
            metrics_.recordCopy(SteadyNowUs(), snapshot.snapshotCopiedBytes, snapshotCopyUs);
        } else {
            // Allocation/buffer-pressure failures must not spin the render
            // worker while the producer still owns the pending frame.  Keep
            // the latest submission and retry after a short bounded backoff;
            // the next GDI callback or snapshot recycle will wake progress.
            if (!frame.damageSource->hasPending()) {
                continue;
            }
            nextPresentAtUs = std::max(nextPresentAtUs, SteadyNowUs() + 1000);
            std::lock_guard<std::mutex> lock(mutex_);
            if (running_ && !hasFrame_ && frame.pumpGeneration == pumpGeneration_) {
                frame_ = std::move(frame);
                hasFrame_ = true;
            }
            continue;
        }

        if (!isCurrent(selectedPumpGeneration)) {
            frame.damageSource->recycleSnapshot(std::move(snapshot));
            continue;
        }
        RdpPresentMetrics present;
        present.generation = snapshot.rendererGeneration;
        present.fullFrame = snapshot.fullFrame;
        try {
            if (!snapshot.valid || snapshot.pixels.empty()) {
                present.result = RdpPresentResult::InvalidFrame;
            } else {
                present = !snapshot.fullFrame ?
                (frame.owner.valid() ? RendererNapi::PresentRawBgraRectCompactActive(
                    frame.owner, snapshot.pixels.data(), snapshot.pixels.size(), snapshot.width,
                    snapshot.height, snapshot.stride, snapshot.damage.x, snapshot.damage.y,
                    snapshot.damage.width, snapshot.damage.height, snapshot.rendererGeneration) :
                 RendererNapi::PresentRawBgraRectCompactActive(
                    snapshot.pixels.data(), snapshot.pixels.size(), snapshot.width, snapshot.height,
                    snapshot.stride, snapshot.damage.x, snapshot.damage.y, snapshot.damage.width,
                    snapshot.damage.height, snapshot.rendererGeneration)) :
                (frame.owner.valid() ? RendererNapi::PresentRawBgraActive(
                    frame.owner, snapshot.pixels.data(), snapshot.pixels.size(), snapshot.width,
                    snapshot.height, snapshot.stride, snapshot.rendererGeneration) :
                 RendererNapi::PresentRawBgraActive(
                    snapshot.pixels.data(), snapshot.pixels.size(), snapshot.width, snapshot.height,
                    snapshot.stride, snapshot.rendererGeneration));
            }
            present.queueWaitUs = queueWaitUs;
        } catch (const std::exception& e) {
            present.result = RdpPresentResult::Exception;
            OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] render exception: %{public}s", e.what());
        } catch (...) {
            present.result = RdpPresentResult::Exception;
            OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] render exception: unknown");
        }

        if (present.presented()) {
            rendered_.fetch_add(1, std::memory_order_relaxed);
            lastWorkerCostUs_.store(present.workerUs(), std::memory_order_release);
            // The source frame sampled the newest transform. Clear only the
            // request that existed before it began so a newer UI update still
            // receives its own retained redraw.
            std::lock_guard<std::mutex> lock(mutex_);
            if (running_ && selectedPumpGeneration == pumpGeneration_ &&
                transformRefreshRequested_ &&
                transformRefreshSequence_ == transformSequenceAtSourceSelection) {
                transformRefreshRequested_ = false;
            }
        } else {
            rejected_.fetch_add(1, std::memory_order_relaxed);
            if (present.result == RdpPresentResult::SurfaceDetached ||
                present.result == RdpPresentResult::GenerationMismatch ||
                present.result == RdpPresentResult::RendererNotReady ||
                present.result == RdpPresentResult::InvalidFrame) {
                fullResyncRequired_.store(true, std::memory_order_release);
            }
        }
        scheduler_.recordPresent(present);
        glUploadGate_.recordPresent(present);
        if (isCurrent(selectedPumpGeneration)) {
            recordPboExperiment(present, frame);
            maybeBeginPboExperiment(frame, glUploadGate_.snapshot());
        }
        metrics_.recordPresent(SteadyNowUs(), present);
        // Return the immutable snapshot storage after the renderer has
        // finished reading it.  Full-frame snapshots are recycled by the
        // accumulator only when no newer producer version arrived; dirty
        // snapshots return their bounded scratch buffer unconditionally.
        frame.damageSource->recycleSnapshot(std::move(snapshot));
        // A frame that arrived while the renderer was busy is already the
        // newest source state. Do not add another pacing interval before it;
        // pacing only applies when the source queue is empty.
        bool sourcePending = false;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            sourcePending = running_ && hasFrame_;
        }
        nextPresentAtUs = sourcePending ? SteadyNowUs() :
            scheduler_.nextDeadlineUs(SteadyNowUs());
        nextTransformPresentAtUs = NextRdpTransformRefreshDeadlineUs(SteadyNowUs());
        emitPresentationMetricsWindow();
    }
    } catch (const std::exception& e) {
        OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] worker exception: %{public}s", e.what());
    } catch (...) {
        OH_LOG_ERROR(LOG_APP, "[RDP-PUMP] worker exception: unknown");
    }
    OH_LOG_INFO(LOG_APP, "[RDP-PUMP] render worker stopped");
}

void RdpFramePump::PumpState::maybeBeginPboExperiment(
    const RdpFrameSubmission& frame, const RdpGlUploadGateSnapshot& uploadGate) {
    if (pboExperimentEnabled_ || pboExperimentComplete_ ||
        uploadGate.decision != RdpGlUploadDecision::PboExperimentEligible) {
        return;
    }
    if (uploadGate.workerP95Us <= 0 || !glUploadGate_.beginPboExperiment()) {
        return;
    }

    const bool enabled = frame.owner.valid() ?
        RendererNapi::SetActivePboUpload(frame.owner, true) :
        RendererNapi::SetActivePboUpload(true);
    if (!enabled) {
        glUploadGate_.finishPboExperiment(false, 0);
        pboExperimentComplete_ = true;
        OH_LOG_WARN(LOG_APP,
                    "[RDP-PUMP] PBO experiment unavailable; keeping direct upload");
        return;
    }

    pboExperimentEnabled_ = true;
    pboExperimentComplete_ = false;
    pboBaselineWorkerP95Us_ = uploadGate.workerP95Us;
    pboTrialSampleCount_ = 0;
    pboTrialWorkerSamples_.fill(0);
    OH_LOG_INFO(LOG_APP,
                "[RDP-PUMP] enabling GLES3 PBO upload after baseline"
                " uploadSwapP95=%{public}lldus workerP95=%{public}lldus",
                static_cast<long long>(uploadGate.uploadSwapP95Us),
                static_cast<long long>(uploadGate.workerP95Us));
}

void RdpFramePump::PumpState::abortPboExperiment(const RdpFrameSubmission& frame,
                                      const char* reason, int64_t experimentP95Us) {
    if (frame.owner.valid()) {
        (void)RendererNapi::SetActivePboUpload(frame.owner, false);
    } else {
        (void)RendererNapi::SetActivePboUpload(false);
    }
    pboExperimentEnabled_ = false;
    pboExperimentComplete_ = true;
    pboTrialSampleCount_ = 0;
    glUploadGate_.finishPboExperiment(false, experimentP95Us);
    OH_LOG_WARN(LOG_APP,
                "[RDP-PUMP] PBO experiment rejected; direct upload restored"
                " reason=%{public}s baselineP95=%{public}lldus trialP95=%{public}lldus",
                reason ? reason : "unknown",
                static_cast<long long>(pboBaselineWorkerP95Us_),
                static_cast<long long>(experimentP95Us));
}

void RdpFramePump::PumpState::recordPboExperiment(const RdpPresentMetrics& present,
                                       const RdpFrameSubmission& frame) {
    if (!pboExperimentEnabled_) {
        return;
    }
    if (pboExperimentComplete_) {
        // A retained PBO can still be invalidated by a later EGL/context
        // transition. If the renderer silently fell back to direct upload,
        // close the retained decision instead of reporting stale state.
        const RdpGlUploadGateSnapshot uploadGate = glUploadGate_.snapshot();
        if (uploadGate.pboRetained && present.presented() && !present.pboUpload) {
            abortPboExperiment(frame, "pbo-retained-path-lost");
        }
        return;
    }
    // A map/unmap failure disables the renderer's PBO flag and falls back to
    // direct upload in the same present. Never count that fallback as a PBO
    // sample, otherwise a broken experiment could appear successful.
    if (!present.presented() || !present.pboUpload) {
        abortPboExperiment(frame, "pbo-path-not-used");
        return;
    }
    if (pboTrialSampleCount_ >= RdpGlUploadGate::kDecisionSamples) {
        return;
    }
    pboTrialWorkerSamples_[pboTrialSampleCount_++] =
        std::max<int64_t>(0, present.workerUs());
    if (pboTrialSampleCount_ < RdpGlUploadGate::kDecisionSamples) {
        return;
    }

    std::array<int64_t, RdpGlUploadGate::kDecisionSamples> sorted =
        pboTrialWorkerSamples_;
    std::sort(sorted.begin(), sorted.end());
    constexpr size_t kP95Index =
        (RdpGlUploadGate::kDecisionSamples * 95 + 99) / 100 - 1;
    const int64_t experimentP95Us = sorted[kP95Index];
    const bool retain = RdpGlUploadGate::ShouldRetainPbo(
        pboBaselineWorkerP95Us_, experimentP95Us, false, true, true);
    if (retain) {
        pboExperimentComplete_ = true;
        pboTrialSampleCount_ = 0;
        glUploadGate_.finishPboExperiment(true, experimentP95Us);
        OH_LOG_INFO(LOG_APP,
                    "[RDP-PUMP] PBO retained after trial"
                    " baselineP95=%{public}lldus trialP95=%{public}lldus",
                    static_cast<long long>(pboBaselineWorkerP95Us_),
                    static_cast<long long>(experimentP95Us));
        return;
    }
    abortPboExperiment(frame, "insufficient-improvement", experimentP95Us);
}

void RdpFramePump::PumpState::emitPresentationMetricsWindow() {
    RdpPresentationMetricsSnapshot window;
    if (!metrics_.takeCompletedWindow(window)) {
        return;
    }
    const RdpGlUploadGateSnapshot uploadGate = glUploadGate_.snapshot();
    OH_LOG_INFO(LOG_APP,
        "[RDP-PRESENT] submitted=%{public}llu presented=%{public}llu replaced=%{public}llu"
        " rejected=%{public}llu detached=%{public}llu copied=%{public}llu"
        " full=%{public}llu dirty=%{public}llu transform=%{public}llu deferred=%{public}llu"
        " callbackP95=%{public}lldus queueP95=%{public}lldus uploadP95=%{public}lldus"
        " drawP95=%{public}lldus swapP95=%{public}lldus workerP95=%{public}lldus"
        " targetFps=%{public}d schedulerP95=%{public}lldus adaptations=%{public}llu"
        " uploadGate=%{public}s uploadSwapP95=%{public}lldus"
        " uploadShare=%{public}dpermille gateSamples=%{public}llu",
        static_cast<unsigned long long>(window.submittedFrames),
        static_cast<unsigned long long>(window.presentedFrames),
        static_cast<unsigned long long>(window.replacedFrames),
        static_cast<unsigned long long>(window.rejectedFrames),
        static_cast<unsigned long long>(window.surfaceDetachedRejections),
        static_cast<unsigned long long>(window.copiedBytes),
        static_cast<unsigned long long>(window.fullFramePresents),
        static_cast<unsigned long long>(window.dirtyRectPresents),
        static_cast<unsigned long long>(window.retainedFramePresents),
        static_cast<unsigned long long>(window.deferredSnapshots),
        static_cast<long long>(window.callbackUs.p95),
        static_cast<long long>(window.queueWaitUs.p95),
        static_cast<long long>(window.uploadUs.p95),
        static_cast<long long>(window.drawUs.p95),
        static_cast<long long>(window.swapUs.p95),
        static_cast<long long>(window.workerUs.p95),
        scheduler_.targetFps(),
        static_cast<long long>(scheduler_.lastP95Us()),
        static_cast<unsigned long long>(scheduler_.adaptationCount()),
        RdpGlUploadGate::DecisionName(uploadGate.decision),
        static_cast<long long>(uploadGate.uploadSwapP95Us),
        uploadGate.uploadSwapSharePermille,
        static_cast<unsigned long long>(uploadGate.evaluatedSamples));
}

bool RdpFramePump::submitLatest(RdpFrameSubmission&& submission) {
    return state_->submitLatest(std::move(submission));
}

bool RdpFramePump::requestSourceSize(const RdpRendererGeometryRequest& size) {
    return state_->requestSourceSize(size);
}

void RdpFramePump::requestTransformRefresh() {
    state_->requestTransformRefresh();
}

void RdpFramePump::invalidatePending() {
    state_->invalidatePending();
}

void RdpFramePump::recordInvalid(uint64_t pixels, int64_t callbackUs, int64_t nowUs) {
    state_->metrics_.recordInvalid(nowUs, pixels, callbackUs);
}

void RdpFramePump::recordCopy(uint64_t copiedBytes, int64_t copyUs, int64_t nowUs) {
    state_->metrics_.recordCopy(nowUs, copiedBytes, copyUs);
}

RdpPresentationMetricsSnapshot RdpFramePump::metricsSnapshot(int64_t nowUs) {
    return state_->metrics_.snapshot(nowUs);
}

int64_t RdpFramePump::lastWorkerCostUs() const {
    return state_->lastWorkerCostUs_.load(std::memory_order_acquire);
}

int RdpFramePump::targetFps() const {
    return state_->scheduler_.targetFps();
}

int64_t RdpFramePump::targetIntervalUs() const {
    return state_->scheduler_.targetIntervalUs();
}

uint64_t RdpFramePump::adaptationCount() const {
    return state_->scheduler_.adaptationCount();
}

RdpGlUploadGateSnapshot RdpFramePump::glUploadGateSnapshot() const {
    return state_->glUploadGate_.snapshot();
}

bool RdpFramePump::consumeFullResyncRequired() {
    return state_->fullResyncRequired_.exchange(false, std::memory_order_acq_rel);
}

uint64_t RdpFramePump::submitted() const {
    return state_->submitted_.load(std::memory_order_relaxed);
}

uint64_t RdpFramePump::rendered() const {
    return state_->rendered_.load(std::memory_order_relaxed);
}

uint64_t RdpFramePump::replaced() const {
    return state_->replaced_.load(std::memory_order_relaxed);
}

uint64_t RdpFramePump::rejected() const {
    return state_->rejected_.load(std::memory_order_relaxed);
}

bool RdpFramePump::isRunning() const {
    std::lock_guard<std::mutex> lock(state_->mutex_);
    return state_->running_;
}
