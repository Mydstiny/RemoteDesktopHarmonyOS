#include "test_runner.h"
#include "vnc/vnc_raw_frame_queue.h"
#include "vnc/vnc_rfb_engine.h"
#include "vnc/vnc_engine_factory.h"
#include "vnc/vnc_engine_lifecycle.h"
#include "common/network_generation_fence.h"
#include <cstring>
#include <future>
#include <thread>
using namespace std::chrono_literals;
namespace {
VncMedia::Scope queueScope() {
    VncMedia::Scope s; s.owner = {501, 9, 63}; s.connection = 7;
    s.network = remotedesk::net::ProcessNetworkGenerationFence().snapshot().generation;
    s.stream = s.display = s.decoder = s.presentation = 1;
    return s;
}
struct Pixels {
    std::vector<uint8_t> bytes = std::vector<uint8_t>(16, 0x31);
    VideoFrame frame;
    Pixels() {
        frame.codec = CodecType::RAW_BGRA; frame.data = bytes.data(); frame.size = bytes.size();
        frame.width = frame.height = 2; frame.stride = 8;
        frame.dirtyX = frame.dirtyY = 0; frame.dirtyWidth = frame.dirtyHeight = 1;
    }
};
struct ReleaseOnExit {
    std::promise<void> promise;
    bool released = false;
    void release() { if (!released) { released = true; promise.set_value(); } }
    ~ReleaseOnExit() { release(); }
};
struct ReleaseBeforeEngine {
    ReleaseOnExit& release;
    ~ReleaseBeforeEngine() { release.release(); }
};
bool queueIdle(VncRfbEngine& engine) {
    const auto deadline = std::chrono::steady_clock::now() + 1s;
    while (std::chrono::steady_clock::now() < deadline) {
        const auto s = engine.rawFrameQueueStatisticsForTesting();
        if (!s.pendingBytes && !s.inFlightBytes) return true;
        std::this_thread::yield();
    }
    return false;
}
}
RDP_TEST_CASE(vnc_queue_owns_snapshot_and_initial_upload_is_complete) {
    auto scope = queueScope(); VncMedia::RawFrameQueue queue(scope); Pixels pixels; std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); pixels.bytes[0] = 0x99;
    auto frame = queue.tryTake(); RDP_ASSERT(frame);
    const auto view = frame->borrowedView();
    RDP_ASSERT_EQ(view.data[0], 0x31); RDP_ASSERT(view.isKeyFrame && view.dirtyX == -1);
    RDP_ASSERT_EQ(view.dirtyWidth, 2); RDP_ASSERT(!queue.tryTake());
    frame.reset(); queue.complete(); RDP_ASSERT_EQ(queue.statistics().inFlightBytes, 0U);
}
RDP_TEST_CASE(vnc_queue_keeps_dirty_uploads_until_a_pending_frame_is_superseded) {
    auto scope = queueScope(); VncMedia::RawFrameQueue queue(scope); Pixels pixels; std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); auto first = queue.tryTake(); first.reset(); queue.complete();
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); auto dirty = queue.tryTake();
    RDP_ASSERT_EQ(dirty->borrowedView().dirtyWidth, 1);
    pixels.bytes[0] = 0x51; RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    pixels.bytes[8] = 0x72; pixels.frame.dirtyY = 1;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    dirty.reset(); queue.complete(); auto latest = queue.tryTake(); RDP_ASSERT(latest);
    auto view = latest->borrowedView();
    RDP_ASSERT(view.isKeyFrame && view.dirtyX == -1 && view.dirtyHeight == 2);
    RDP_ASSERT_EQ(view.data[0], 0x51); RDP_ASSERT_EQ(view.data[8], 0x72);
    auto stats = queue.statistics(); RDP_ASSERT_EQ(stats.superseded, 1U);
    RDP_ASSERT_EQ(stats.peakOwnedBytes, 32U); RDP_ASSERT_EQ(stats.copiedBytes, 40U);
    latest.reset(); queue.complete();
}
RDP_TEST_CASE(vnc_queue_reuses_4k_buffers_and_copies_only_the_dirty_region) {
    constexpr int width = 3840, height = 2160, patch = 64, frames = 1000;
    const auto scope = queueScope();
    std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4, 0x29);
    VideoFrame frame;
    frame.codec = CodecType::RAW_BGRA;
    frame.width = width;
    frame.height = height;
    frame.stride = width * 4;
    frame.data = pixels.data();
    frame.size = pixels.size();
    frame.dirtyWidth = frame.dirtyHeight = patch;
    VncMedia::RawFrameQueue queue(scope);
    std::string error;
    RDP_ASSERT(queue.submit(frame, scope, error));
    auto initial = queue.tryTake();
    RDP_ASSERT(initial);
    const auto* storage = initial->borrowedView().data;
    initial.reset();
    queue.complete();
    for (int i = 0; i < frames; ++i) {
        frame.dirtyX = (i * 127) % (width - patch);
        frame.dirtyY = (i * 43) % (height - patch);
        for (int row = 0; row < patch; ++row) {
            std::memset(pixels.data() + size_t(frame.dirtyY + row) * frame.stride + frame.dirtyX * 4,
                static_cast<uint8_t>(i), patch * 4);
        }
        RDP_ASSERT(queue.submit(frame, scope, error));
        auto updated = queue.tryTake();
        RDP_ASSERT(updated && updated->borrowedView().data == storage);
        if (i == frames - 1) {
            RDP_ASSERT(std::memcmp(updated->borrowedView().data, pixels.data(), pixels.size()) == 0);
        }
        updated.reset();
        queue.complete();
    }
    RDP_ASSERT_EQ(queue.statistics().copiedBytes, pixels.size() + size_t(frames) * patch * patch * 4);
    RDP_ASSERT_EQ(queue.statistics().peakOwnedBytes, pixels.size());
}

RDP_TEST_CASE(vnc_queue_reused_slot_copies_disjoint_damage_before_falling_back_to_bounds) {
    const auto scope = queueScope();
    for (const int patchCount : {3, 18}) {
        VncMedia::RawFrameQueue queue(scope);
        std::vector<uint8_t> pixels(64 * 64 * 4, 0x21);
        VideoFrame frame;
        frame.codec = CodecType::RAW_BGRA;
        frame.data = pixels.data();
        frame.size = pixels.size();
        frame.width = frame.height = 64;
        frame.stride = 64 * 4;
        frame.dirtyWidth = frame.dirtyHeight = 1;
        std::string error;
        RDP_ASSERT(queue.submit(frame, scope, error));
        auto retained = queue.tryTake();
        RDP_ASSERT(retained);
        const auto* originalSlot = retained->borrowedView().data;
        queue.complete();

        for (int i = 0; i < patchCount; ++i) {
            const int x = i * 3, y = i * 3;
            frame.dirtyX = x;
            frame.dirtyY = y;
            pixels[static_cast<size_t>(y) * frame.stride + x * 4] = 0x77;
            if (i == patchCount - 1) retained.reset();
            const auto before = queue.statistics().copiedBytes;
            RDP_ASSERT(queue.submit(frame, scope, error));
            auto ready = queue.tryTake();
            RDP_ASSERT(ready);
            if (i == patchCount - 1) {
                const auto view = ready->borrowedView();
                RDP_ASSERT(view.data == originalSlot);
                RDP_ASSERT(std::memcmp(view.data, pixels.data(), pixels.size()) == 0);
                const size_t copied = queue.statistics().copiedBytes - before;
                const size_t extent = static_cast<size_t>(x + 1);
                RDP_ASSERT_EQ(copied, patchCount == 3 ? 12U : extent * extent * 4U);
            }
            ready.reset();
            queue.complete();
        }
    }
}

RDP_TEST_CASE(vnc_queue_cannot_reuse_pixels_retained_after_consumption) {
    const auto scope = queueScope();
    VncMedia::RawFrameQueue queue(scope);
    Pixels pixels;
    std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    const auto first = queue.tryTake();
    RDP_ASSERT(first);
    queue.complete();
    pixels.bytes[0] = 0x42;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    auto second = queue.tryTake();
    RDP_ASSERT(second);
    queue.complete();
    pixels.bytes[0] = 0x53;
    RDP_ASSERT(!queue.submit(pixels.frame, scope, error));
    RDP_ASSERT_EQ(first->borrowedView().data[0], 0x31);
    RDP_ASSERT_EQ(second->borrowedView().data[0], 0x42);
    second.reset();
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    RDP_ASSERT_EQ(queue.tryTake()->borrowedView().data[0], 0x53);
    queue.complete();
}

RDP_TEST_CASE(vnc_queue_reuses_a_slot_only_after_a_retained_reader_releases_it) {
    const auto scope = queueScope();
    VncMedia::RawFrameQueue queue(scope);
    Pixels pixels;
    std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    auto first = queue.tryTake();
    RDP_ASSERT(first);
    queue.complete();

    pixels.bytes[0] = 0x42;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    auto second = queue.tryTake();
    RDP_ASSERT(second);
    queue.complete();

    std::promise<void> release;
    auto barrier = release.get_future();
    auto reader = std::async(std::launch::async, [lease = std::move(first), signal = std::move(barrier)]() mutable {
        signal.wait();
        const auto original = lease->borrowedView().data[0];
        lease.reset();
        return original;
    });
    pixels.bytes[0] = 0x53;
    const bool unavailable = !queue.submit(pixels.frame, scope, error);
    release.set_value();
    bool submitted = false;
    const auto deadline = std::chrono::steady_clock::now() + 1s;
    while (!(submitted = queue.submit(pixels.frame, scope, error)) &&
        std::chrono::steady_clock::now() < deadline) {
        std::this_thread::yield();
    }
    RDP_ASSERT(unavailable && submitted);
    const auto current = queue.tryTake();
    RDP_ASSERT(current && current->borrowedView().data[0] == 0x53);
    RDP_ASSERT_EQ(second->borrowedView().data[0], 0x42);
    RDP_ASSERT_EQ(reader.get(), 0x31);
}

RDP_TEST_CASE(vnc_queue_recovers_skipped_damage_after_inflight_budget_pressure) {
    auto scope = queueScope();
    Pixels pixels;
    VncMedia::RawFrameQueue queue(scope, pixels.bytes.size());
    std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    auto first = queue.tryTake();
    pixels.bytes[0] = 0x42;
    RDP_ASSERT(!queue.submit(pixels.frame, scope, error));
    first.reset();
    queue.complete();
    pixels.frame.dirtyY = 1;
    pixels.bytes[8] = 0x53;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    auto recovered = queue.tryTake();
    RDP_ASSERT(recovered);
    const auto view = recovered->borrowedView();
    RDP_ASSERT(view.isKeyFrame && view.dirtyX == -1);
    RDP_ASSERT(std::memcmp(view.data, pixels.bytes.data(), pixels.bytes.size()) == 0);
}

RDP_TEST_CASE(vnc_queue_checks_inflight_budget_before_replacing_pending_pixels) {
    auto scope = queueScope(); VncMedia::RawFrameQueue queue(scope, 32); Pixels pixels; std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); auto first = queue.tryTake();
    RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    auto tooLarge = pixels.frame; tooLarge.size = 33;
    RDP_ASSERT(!queue.submit(tooLarge, scope, error)); RDP_ASSERT(error == "E-VNC-QUEUE-BUDGET");
    RDP_ASSERT_EQ(queue.statistics().pendingBytes, 16U); RDP_ASSERT_EQ(queue.statistics().peakOwnedBytes, 32U);
    first.reset(); queue.complete(); auto next = queue.tryTake(); RDP_ASSERT(next); next.reset(); queue.complete();
}
RDP_TEST_CASE(vnc_queue_rejects_stale_scope_and_starts_new_geometry_with_a_full_upload) {
    auto scope = queueScope(); VncMedia::RawFrameQueue queue(scope); Pixels pixels; std::string error;
    for (int i = 0; i < 7; ++i) {
        auto stale = scope;
        switch (i) {
            case 0: ++stale.owner.ownerToken; break; case 1: ++stale.connection; break;
            case 2: ++stale.network; break; case 3: ++stale.stream; break;
            case 4: ++stale.decoder; break; case 5: ++stale.display; break;
            case 6: ++stale.presentation; break;
        }
        RDP_ASSERT(!queue.submit(pixels.frame, stale, error));
    }
    auto next = scope; ++next.display; ++next.presentation;
    RDP_ASSERT(queue.submit(pixels.frame, next, error));
    RDP_ASSERT(!queue.submit(pixels.frame, scope, error));
    auto frame = queue.tryTake(); RDP_ASSERT(frame && frame->scope().matches(next));
    RDP_ASSERT(frame->borrowedView().dirtyX == -1); frame.reset(); queue.complete();
}
RDP_TEST_CASE(vnc_queue_stop_drops_pending_but_preserves_live_consumer_ownership) {
    auto scope = queueScope(); VncMedia::RawFrameQueue queue(scope); Pixels pixels; std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); auto live = queue.tryTake();
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); queue.stop();
    RDP_ASSERT(!queue.tryTake()); RDP_ASSERT(!queue.waitTake());
    RDP_ASSERT(!queue.submit(pixels.frame, scope, error));
    RDP_ASSERT_EQ(queue.statistics().pendingBytes, 0U); RDP_ASSERT_EQ(queue.statistics().inFlightBytes, 16U);
    RDP_ASSERT_EQ(live->borrowedView().data[0], 0x31); live.reset(); queue.complete();
}
RDP_TEST_CASE(vnc_queue_requires_a_new_geometry_generation_before_changing_dimensions) {
    auto scope = queueScope(); VncMedia::RawFrameQueue queue(scope); Pixels pixels; std::string error;
    RDP_ASSERT(queue.submit(pixels.frame, scope, error)); auto frame = queue.tryTake(); frame.reset(); queue.complete();
    pixels.frame.width = 1; pixels.frame.height = 4; pixels.frame.stride = 4;
    RDP_ASSERT(!queue.submit(pixels.frame, scope, error)); RDP_ASSERT(error == "E-VNC-QUEUE-GEOMETRY-SCOPE");
    ++scope.display; ++scope.presentation; RDP_ASSERT(queue.submit(pixels.frame, scope, error));
    frame = queue.tryTake(); RDP_ASSERT(frame && frame->borrowedView().dirtyX == -1);
    frame.reset(); queue.complete();
}
RDP_TEST_CASE(vnc_queue_stop_wakes_an_idle_presenter) {
    VncMedia::RawFrameQueue queue(queueScope());
    auto waiting = std::async(std::launch::async, [&] { return queue.waitTake(); });
    queue.stop(); RDP_ASSERT(waiting.wait_for(500ms) == std::future_status::ready); RDP_ASSERT(!waiting.get());
}
RDP_TEST_CASE(vnc_owned_engine_decouples_slow_consumer_and_coalesces_complete_snapshots) {
    ReleaseOnExit release; auto gate = release.promise.get_future().share();
    std::promise<void> entered; auto started = entered.get_future();
    std::vector<VideoFrame> metadata; std::vector<std::vector<uint8_t>> snapshots;
    VncEngineCallbacks callbacks; callbacks.rawScope = queueScope();
    callbacks.ownedRawVideo = [&](std::shared_ptr<const VncMedia::RawFrameLease> lease) {
        auto frame = lease->borrowedView(); metadata.push_back(frame);
        snapshots.emplace_back(frame.data, frame.data + frame.size);
        if (metadata.size() == 1) { entered.set_value(); gate.wait(); }
        return VncOperationResult {VncOperationStatus::Accepted, "TEST"};
    };
    VncRfbEngine engine({}, std::move(callbacks)); Pixels pixels;
    ReleaseBeforeEngine releaseBeforeEngine {release};
    RDP_ASSERT(engine.invokeFrameCallbackForTesting(pixels.frame, false));
    const bool enteredInTime = started.wait_for(500ms) == std::future_status::ready;
    if (!enteredInTime) release.release(); RDP_ASSERT(enteredInTime);
    pixels.bytes[0] = 0x62; RDP_ASSERT(engine.invokeFrameCallbackForTesting(pixels.frame, false));
    pixels.bytes[8] = 0x73; pixels.frame.dirtyY = 1;
    RDP_ASSERT(engine.invokeFrameCallbackForTesting(pixels.frame, false));
    auto stats = engine.rawFrameQueueStatisticsForTesting();
    release.release(); RDP_ASSERT(queueIdle(engine)); RDP_ASSERT(engine.stopWithin(500ms));
    RDP_ASSERT_EQ(stats.submitted, 3U); RDP_ASSERT_EQ(stats.superseded, 1U); RDP_ASSERT_EQ(stats.peakOwnedBytes, 32U);
    RDP_ASSERT_EQ(metadata.size(), 2U); RDP_ASSERT_EQ(snapshots[0][0], 0x31);
    RDP_ASSERT_EQ(snapshots[1][0], 0x62); RDP_ASSERT_EQ(snapshots[1][8], 0x73);
    RDP_ASSERT(metadata[1].isKeyFrame && metadata[1].dirtyX == -1);
}
RDP_TEST_CASE(vnc_owned_engine_defers_destruction_until_its_inflight_presenter_returns) {
    ReleaseOnExit release; auto gate = release.promise.get_future().share();
    std::promise<void> entered; auto started = entered.get_future();
    VncEngineCallbacks callbacks; callbacks.rawScope = queueScope();
    callbacks.ownedRawVideo = [&](std::shared_ptr<const VncMedia::RawFrameLease>) {
        entered.set_value(); gate.wait(); return VncOperationResult {VncOperationStatus::Accepted, "TEST"};
    };
    auto engine = std::make_shared<VncRfbEngine>(ConnectionConfig{}, std::move(callbacks));
    ReleaseBeforeEngine releaseBeforeEngine {release};
    Pixels pixels; RDP_ASSERT(engine->invokeFrameCallbackForTesting(pixels.frame, false));
    const bool enteredInTime = started.wait_for(500ms) == std::future_status::ready;
    if (!enteredInTime) release.release(); RDP_ASSERT(enteredInTime);
    const bool stopped = engine->stopWithin(1ms);
    std::weak_ptr<VncRfbEngine> weak = engine;
    VncEngineLifecycle::deferStopAndJoin(std::move(engine));
    const bool retained = !weak.expired(); release.release();
    RDP_ASSERT(!stopped && retained);
    RDP_ASSERT(VncEngineLifecycle::drainDeferredJoinsWithin(1s)); RDP_ASSERT(weak.expired());
}
RDP_TEST_CASE(vnc_owned_engine_handles_presenter_self_stop_without_joining_itself) {
    std::weak_ptr<VncRfbEngine> weak; std::promise<bool> result; auto called = result.get_future();
    VncEngineCallbacks callbacks; callbacks.rawScope = queueScope();
    callbacks.ownedRawVideo = [&](std::shared_ptr<const VncMedia::RawFrameLease>) {
        auto engine = weak.lock(); result.set_value(engine && engine->isWorkerThread() && !engine->stopWithin(100ms));
        return VncOperationResult {VncOperationStatus::Accepted, "TEST"};
    };
    auto engine = std::make_shared<VncRfbEngine>(ConnectionConfig{}, std::move(callbacks)); weak = engine;
    Pixels pixels; RDP_ASSERT(engine->invokeFrameCallbackForTesting(pixels.frame, false));
    RDP_ASSERT(called.wait_for(1s) == std::future_status::ready); RDP_ASSERT(called.get());
    RDP_ASSERT(engine->stopWithin(500ms));
}
RDP_TEST_CASE(vnc_owned_engine_isolates_a_throwing_presenter_and_closes_admission) {
    VncEngineCallbacks callbacks; callbacks.rawScope = queueScope();
    callbacks.ownedRawVideo = [](std::shared_ptr<const VncMedia::RawFrameLease>) -> VncOperationResult {
        throw std::runtime_error("fixture");
    };
    VncRfbEngine engine({}, std::move(callbacks)); Pixels pixels;
    RDP_ASSERT(engine.invokeFrameCallbackForTesting(pixels.frame)); RDP_ASSERT(queueIdle(engine));
    RDP_ASSERT(engine.state() == ConnectionState::ERROR); RDP_ASSERT(engine.stopWithin(500ms));
    RDP_ASSERT(engine.state() == ConnectionState::ERROR);
    RDP_ASSERT(engine.lastStateMessage().find("E-VNC-PRESENT]") != std::string::npos);
}
RDP_TEST_CASE(vnc_owned_consumer_failure_and_stale_owner_have_distinct_stable_terminal_states) {
    for (auto status : {VncOperationStatus::Failed, VncOperationStatus::StaleGeneration}) {
        VncEngineCallbacks callbacks; callbacks.rawScope = queueScope();
        callbacks.ownedRawVideo = [status](std::shared_ptr<const VncMedia::RawFrameLease>) {
            return VncOperationResult {status, "TEST"};
        };
        VncRfbEngine engine({}, std::move(callbacks)); Pixels pixels;
        RDP_ASSERT(engine.invokeFrameCallbackForTesting(pixels.frame));
        RDP_ASSERT(engine.stopWithin(500ms));
        const auto expected = status == VncOperationStatus::Failed ? ConnectionState::ERROR : ConnectionState::DISCONNECTED;
        RDP_ASSERT(engine.state() == expected);
        RDP_ASSERT(engine.lastStateMessage().find(status == VncOperationStatus::Failed ?
            "E-VNC-PRESENT-CONSUMER" : "E-VNC-PRESENT-STALE") != std::string::npos);
    }
}
RDP_TEST_CASE(vnc_raw_queue_fence_waits_for_pending_and_inflight_consumers_and_rejects_closed_queue) {
    Pixels pixels;std::string error;VncMedia::RawFrameQueue queue(queueScope());
    RDP_ASSERT(queue.waitIdleWithin(1ms));RDP_ASSERT(queue.submit(pixels.frame,queueScope(),error));
    RDP_ASSERT(!queue.waitIdleWithin(1ms));auto frame=queue.tryTake();RDP_ASSERT(frame!=nullptr);
    RDP_ASSERT(!queue.waitIdleWithin(1ms));frame.reset();queue.complete();
    RDP_ASSERT(queue.waitIdleWithin(1ms));queue.stop();RDP_ASSERT(!queue.waitIdleWithin(1ms));
}
