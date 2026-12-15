#include "test_runner.h"
#include "rdp/rdp_damage_accumulator.h"
#include "rdp/rdp_visual_commit_policy.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <future>
#include <limits>
#include <thread>
#include <utility>
#include <vector>

namespace {

std::vector<uint8_t> MakeFrame(int width, int height, int stride, uint8_t seed) {
    std::vector<uint8_t> frame(static_cast<size_t>(stride) * static_cast<size_t>(height), 0xEE);
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            const size_t offset = static_cast<size_t>(y) * static_cast<size_t>(stride) +
                static_cast<size_t>(x) * 4U;
            frame[offset] = static_cast<uint8_t>(seed + y * width + x);
            frame[offset + 1] = static_cast<uint8_t>(x);
            frame[offset + 2] = static_cast<uint8_t>(y);
            frame[offset + 3] = 0xFF;
        }
    }
    return frame;
}

void PaintRect(std::vector<uint8_t>& frame, int stride, const RdpDamageRect& rect, uint8_t color) {
    for (int y = rect.y; y < rect.y + rect.height; ++y) {
        for (int x = rect.x; x < rect.x + rect.width; ++x) {
            const size_t offset = static_cast<size_t>(y) * static_cast<size_t>(stride) +
                static_cast<size_t>(x) * 4U;
            frame[offset] = color;
            frame[offset + 1] = color;
            frame[offset + 2] = color;
            frame[offset + 3] = 0xFF;
        }
    }
}

RdpDamageSnapshot TakeCommittedSnapshot(RdpDamageAccumulator& accumulator) {
    for (int attempt = 0; attempt < 250; ++attempt) {
        RdpDamageSnapshot snapshot = accumulator.takeSnapshot();
        if (snapshot.valid) {
            return snapshot;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return {};
}

bool TakeFullAndRecycle(RdpDamageAccumulator& accumulator) {
    RdpDamageSnapshot snapshot = TakeCommittedSnapshot(accumulator);
    const bool full = snapshot.valid && snapshot.fullFrame;
    accumulator.recycleSnapshot(std::move(snapshot));
    return full;
}

void RecycleCommitted(RdpDamageAccumulator& accumulator) {
    RdpDamageSnapshot snapshot = TakeCommittedSnapshot(accumulator);
    accumulator.recycleSnapshot(std::move(snapshot));
}

} // namespace

RDP_TEST_CASE(rdp_damage_accumulator_clips_rect_to_frame) {
    const RdpDamageRect clipped = RdpDamageAccumulator::ClipRect(10, 8, -2, 6, 6, 5);
    RDP_ASSERT(clipped.valid);
    RDP_ASSERT_EQ(clipped.x, 0);
    RDP_ASSERT_EQ(clipped.y, 6);
    RDP_ASSERT_EQ(clipped.width, 4);
    RDP_ASSERT_EQ(clipped.height, 2);
}

RDP_TEST_CASE(rdp_damage_accumulator_unions_replacements_from_latest_staging) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(4, 3, 16, 10);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), 4, 3, 16,
                                  0, 0, 4, 3, 1, false).accepted);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));

    frame = MakeFrame(4, 3, 16, 40);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), 4, 3, 16,
                                  1, 1, 2, 1, 1, false).accepted);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), 4, 3, 16,
                                  0, 2, 1, 1, 1, false).accepted);
    RdpDamageSnapshot snapshot = TakeCommittedSnapshot(accumulator);

    RDP_ASSERT(snapshot.valid);
    RDP_ASSERT(!snapshot.fullFrame);
    RDP_ASSERT_EQ(snapshot.damage.x, 0);
    RDP_ASSERT_EQ(snapshot.damage.y, 1);
    RDP_ASSERT_EQ(snapshot.damage.width, 3);
    RDP_ASSERT_EQ(snapshot.damage.height, 2);
    RDP_ASSERT_EQ(snapshot.stride, 12);
    RDP_ASSERT_EQ(snapshot.pixels[4], static_cast<uint8_t>(45));
    RDP_ASSERT_EQ(snapshot.pixels[8], static_cast<uint8_t>(46));
    RDP_ASSERT_EQ(snapshot.pixels[12], static_cast<uint8_t>(48));
    accumulator.recycleSnapshot(std::move(snapshot));
}

RDP_TEST_CASE(rdp_damage_accumulator_stages_two_4k_corners_with_exact_source_copies) {
    constexpr int width = 3840;
    constexpr int height = 2160;
    constexpr int stride = width * 4;
    constexpr std::array<RdpDamageRect, 2> corners{{
        {0, 0, 16, 16, true},
        {width - 16, height - 16, 16, 16, true},
    }};
    constexpr std::array<uint64_t, 2> expectedStagingBytes{{33'177'600, 2048}};
    for (size_t i = 0; i < expectedStagingBytes.size(); ++i) {
        RdpDamageAccumulator accumulator;
        auto frame = MakeFrame(width, height, stride, 10);
        RDP_ASSERT(accumulator.update(frame.data(), frame.size(), width, height, stride,
                                      0, 0, width, height, 1, false).accepted);
        RDP_ASSERT(TakeFullAndRecycle(accumulator));
        PaintRect(frame, stride, corners[0], 120);
        PaintRect(frame, stride, corners[1], 200);

        const RdpDamageUpdateResult update = accumulator.update(
            frame.data(), frame.size(), width, height, stride, 0, 0, width, height, 1, false,
            corners.data(), i == 0 ? 0 : corners.size());
        RDP_ASSERT(update.accepted);
        RDP_ASSERT_EQ(update.copiedBytes, expectedStagingBytes[i]);

        const auto snapshot = accumulator.takeSnapshot();
        RDP_ASSERT(snapshot.valid);
        RDP_ASSERT(snapshot.fullFrame);
        RDP_ASSERT_EQ(snapshot.snapshotCopiedBytes, 0U);
        RDP_ASSERT(snapshot.pixels == frame);
        std::printf("[%s staging=%llu B, worker snapshot=%llu B] ",
                    i == 0 ? "bounds" : "exact",
                    static_cast<unsigned long long>(update.copiedBytes),
                    static_cast<unsigned long long>(snapshot.snapshotCopiedBytes));
    }
}

RDP_TEST_CASE(rdp_damage_accumulator_exact_regions_bootstrap_and_recover_during_worker_delay) {
    constexpr int width = 12;
    constexpr int height = 8;
    constexpr int stride = width * 4;
    constexpr std::array<RdpDamageRect, 2> corners{{
        {0, 0, 1, 1, true},
        {width - 1, height - 1, 1, 1, true},
    }};
    RdpDamageAccumulator accumulator;
    auto frame = MakeFrame(width, height, stride, 10);
    const auto first = accumulator.update(frame.data(), frame.size(), width, height, stride,
        0, 0, width, height, 1, false, corners.data(), corners.size());
    RDP_ASSERT(first.accepted && first.fullResync);
    RDP_ASSERT_EQ(first.copiedBytes, frame.size());
    auto initial = accumulator.takeSnapshot();
    RDP_ASSERT(initial.valid && initial.fullFrame);
    RDP_ASSERT(initial.pixels == frame);
    accumulator.recycleSnapshot(std::move(initial));

    PaintRect(frame, stride, corners[0], 175);
    PaintRect(frame, stride, corners[1], 230);
    const auto sparse = accumulator.update(frame.data(), frame.size(), width, height, stride,
        0, 0, width, height, 1, false, corners.data(), corners.size());
    RDP_ASSERT(sparse.accepted);
    RDP_ASSERT_EQ(sparse.copiedBytes, 8U);
    auto inFlight = accumulator.takeSnapshot();
    RDP_ASSERT(inFlight.valid && inFlight.fullFrame);
    const auto oldFrame = frame;

    // The worker still owns the previous complete frame when the next paint arrives.
    PaintRect(frame, stride, {5, 4, 1, 1, true}, 199);
    const auto later = accumulator.update(frame.data(), frame.size(), width, height, stride,
                                           5, 4, 1, 1, 1, false);
    RDP_ASSERT(later.accepted && later.fullResync);
    RDP_ASSERT_EQ(later.copiedBytes, frame.size());
    RDP_ASSERT(inFlight.pixels == oldFrame);
    accumulator.recycleSnapshot(std::move(inFlight));
    auto latest = accumulator.takeSnapshot();
    RDP_ASSERT(latest.valid && latest.fullFrame);
    RDP_ASSERT(latest.pixels == frame);
    accumulator.recycleSnapshot(std::move(latest));

    const auto resizedFrame = MakeFrame(width + 1, height, stride + 4, 78);
    const auto resized = accumulator.update(resizedFrame.data(), resizedFrame.size(),
        width + 1, height, stride + 4, 0, 0, width, height, 2, false, corners.data(), corners.size());
    RDP_ASSERT(resized.accepted && resized.fullResync);
    RDP_ASSERT_EQ(resized.copiedBytes, resizedFrame.size());
    const auto resizedSnapshot = accumulator.takeSnapshot();
    RDP_ASSERT(resizedSnapshot.valid && resizedSnapshot.fullFrame);
    RDP_ASSERT_EQ(resizedSnapshot.rendererGeneration, 2U);
    RDP_ASSERT(resizedSnapshot.pixels == resizedFrame);
}

RDP_TEST_CASE(rdp_damage_accumulator_stages_exact_regions_after_retained_refresh) {
    constexpr int width = 12;
    constexpr int height = 8;
    constexpr int stride = width * 4;
    constexpr std::array<RdpDamageRect, 2> regions{{
        {-2, 1, 3, 1, true},
        {4, 3, 2, 1, true},
    }};
    RdpDamageAccumulator accumulator;
    auto frame = MakeFrame(width, height, stride, 10);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), width, height, stride,
                                  0, 0, width, height, 1, false).accepted);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));
    RDP_ASSERT(accumulator.requestFullSnapshot(1));
    RDP_ASSERT(TakeFullAndRecycle(accumulator));
    RDP_ASSERT(accumulator.requestFullSnapshot(2));
    auto retained = accumulator.takeSnapshot();
    RDP_ASSERT(retained.valid && retained.fullFrame && retained.fromRetainedFrame);
    RDP_ASSERT(retained.pixels == frame);
    accumulator.recycleSnapshot(std::move(retained));

    PaintRect(frame, stride, {0, 1, 1, 1, true}, 120);
    PaintRect(frame, stride, regions[1], 200);
    const auto sparse = accumulator.update(frame.data(), frame.size(), width, height, stride,
                                           0, 1, 6, 3, 2, false, regions.data(), regions.size());
    RDP_ASSERT(sparse.accepted && !sparse.fullResync);
    RDP_ASSERT_EQ(sparse.copiedBytes, 12U);

    PaintRect(frame, stride, {3, 2, 1, 1, true}, 154);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), width, height, stride,
                                  3, 2, 1, 1, 2, false).accepted);
    auto partial = accumulator.takeSnapshot();
    RDP_ASSERT(partial.valid && !partial.fullFrame);
    RDP_ASSERT_EQ(partial.damage.x, 0);
    RDP_ASSERT_EQ(partial.damage.y, 1);
    RDP_ASSERT_EQ(partial.damage.width, 6);
    RDP_ASSERT_EQ(partial.damage.height, 3);
    RDP_ASSERT_EQ(partial.snapshotCopiedBytes, 72U);
    for (int row = 0; row < partial.damage.height; ++row) {
        const auto from = frame.begin() + (partial.damage.y + row) * stride;
        RDP_ASSERT(std::equal(from, from + partial.stride,
                              partial.pixels.begin() + row * partial.stride));
    }
    accumulator.recycleSnapshot(std::move(partial));

    // Rebuild the complete image from staging after the FreeRDP source is gone.
    const auto expected = frame;
    frame.assign(frame.size(), 0xEE);
    RDP_ASSERT(accumulator.requestFullSnapshot(2));
    const auto complete = accumulator.takeSnapshot();
    RDP_ASSERT(complete.valid && complete.fullFrame);
    RDP_ASSERT_EQ(complete.snapshotCopiedBytes, 0U);
    RDP_ASSERT(complete.pixels == expected);
}

RDP_TEST_CASE(rdp_damage_accumulator_uses_bounds_for_unmatched_or_oversized_exact_list) {
    constexpr int width = 40;
    constexpr int height = 8;
    constexpr int stride = width * 4;
    constexpr RdpDamageRect bounds{0, 1, 36, 3, true};
    RdpDamageAccumulator accumulator;
    auto frame = MakeFrame(width, height, stride, 10);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), width, height, stride,
                                  0, 0, width, height, 1, false).accepted);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));

    std::array<RdpDamageRect, RdpDamageAccumulator::kMaxExactDamageRects + 1> regions{};
    for (size_t i = 0; i + 1 < regions.size(); ++i) {
        regions[i] = {static_cast<int>(i), 1, 1, 1, true};
    }
    regions.back() = {35, 3, 1, 1, true};
    for (const size_t count : {size_t{2}, regions.size()}) {
        PaintRect(frame, stride, bounds, static_cast<uint8_t>(100 + count));
        const auto update = accumulator.update(frame.data(), frame.size(), width, height, stride,
            bounds.x, bounds.y, bounds.width, bounds.height, 1, false, regions.data(), count);
        RDP_ASSERT(update.accepted && !update.fullResync);
        RDP_ASSERT_EQ(update.copiedBytes, 432U);
        auto snapshot = accumulator.takeSnapshot();
        RDP_ASSERT(snapshot.valid && !snapshot.fullFrame);
        RDP_ASSERT_EQ(snapshot.snapshotCopiedBytes, 432U);
        RDP_ASSERT_EQ(snapshot.pixels.back(), 0xFFu);
        accumulator.recycleSnapshot(std::move(snapshot));
    }
    RDP_ASSERT(accumulator.requestFullSnapshot(1));
    const auto snapshot = accumulator.takeSnapshot();
    RDP_ASSERT(snapshot.valid && snapshot.fullFrame);
    RDP_ASSERT(snapshot.pixels == frame);
}

RDP_TEST_CASE(rdp_damage_accumulator_retire_releases_storage_and_rejects_late_recycling) {
    constexpr int width = 8;
    constexpr int height = 6;
    constexpr int stride = width * 4;
    RdpDamageAccumulator accumulator;
    auto frame = MakeFrame(width, height, stride, 10);
    const auto stage = [&]() {
        return accumulator.update(frame.data(), frame.size(), width, height, stride,
                                  0, 0, width, height, 1, false);
    };
    RDP_ASSERT(stage().accepted);
    accumulator.clear();
    RDP_ASSERT(!accumulator.hasPending());
    RDP_ASSERT(stage().accepted);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));

    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), width, height, stride,
                                  2, 3, 1, 1, 1, false).accepted);
    auto inFlight = accumulator.takeSnapshot();
    RDP_ASSERT(inFlight.valid && !inFlight.fullFrame);
    // The worker releases this snapshot after a different thread stops the pump.
    const auto oldPixels = inFlight.pixels;
    RDP_ASSERT(accumulator.allocatedFrameBytesForTest() >= frame.size());
    RDP_ASSERT(accumulator.requestFullSnapshot(1));
    std::thread closer([&]() { accumulator.retire(); });
    closer.join();

    RDP_ASSERT(accumulator.allocatedFrameBytesForTest() == 0U);
    RDP_ASSERT(inFlight.pixels == oldPixels);
    accumulator.recycleSnapshot(std::move(inFlight));
    RDP_ASSERT(!stage().accepted);
    RDP_ASSERT(!accumulator.requestFullSnapshot(1));
    RDP_ASSERT(!accumulator.hasPending());
    RDP_ASSERT(!accumulator.takeSnapshot().valid);
    RDP_ASSERT(accumulator.allocatedFrameBytesForTest() == 0U);
}

RDP_TEST_CASE(rdp_damage_accumulator_retire_does_not_wait_for_frame_storage_lock) {
    constexpr int width = 8;
    constexpr int height = 6;
    constexpr int stride = width * 4;
    RdpDamageAccumulator accumulator;
    const auto frame = MakeFrame(width, height, stride, 10);
    const auto stage = [&]() {
        return accumulator.update(frame.data(), frame.size(), width, height, stride,
                                  0, 0, width, height, 1, false);
    };
    RDP_ASSERT(stage().accepted);
    auto inFlight = accumulator.takeSnapshot();
    RDP_ASSERT(inFlight.valid && inFlight.fullFrame);
    RDP_ASSERT(inFlight.pixels == frame);

    std::promise<void> accessEntered;
    auto entered = accessEntered.get_future();
    std::promise<void> releaseAccess;
    auto release = releaseAccess.get_future();
    std::optional<size_t> borrowedBytes;
    std::thread holder([&]() {
        borrowedBytes = accumulator.allocatedFrameBytesForTest([&]() {
            accessEntered.set_value();
            release.wait();
        });
    });
    const bool held = entered.wait_for(std::chrono::seconds(2)) == std::future_status::ready;

    std::promise<bool> retirementFinished;
    auto finished = retirementFinished.get_future();
    std::thread disconnect([&]() {
        accumulator.retire();
        // These late calls must also finish while the admitted access is blocked.
        const bool reclaimedByHolder = !accumulator.allocatedFrameBytesForTest().has_value();
        const bool rejected = !stage().accepted && !accumulator.hasPending() &&
            !accumulator.requestFullSnapshot(2) && !accumulator.takeSnapshot().valid;
        accumulator.recycleSnapshot(std::move(inFlight));
        retirementFinished.set_value(reclaimedByHolder && rejected);
    });

    const bool returnedWhileHeld =
        finished.wait_for(std::chrono::milliseconds(500)) == std::future_status::ready;
    releaseAccess.set_value();
    holder.join();
    disconnect.join();

    RDP_ASSERT(held && returnedWhileHeld && finished.get());
    RDP_ASSERT(borrowedBytes && *borrowedBytes >= frame.size());
    RDP_ASSERT(inFlight.pixels == frame);
    RDP_ASSERT(accumulator.allocatedFrameBytesForTest() == 0U);
    RDP_ASSERT(!stage().accepted);
}

RDP_TEST_CASE(rdp_damage_accumulator_refresh_waits_for_current_complete_frame) {
    constexpr int width = 8;
    constexpr int height = 6;
    constexpr int stride = width * 4;
    for (const bool withOlderCompleteFrame : {false, true}) {
        RdpDamageAccumulator accumulator;
        auto frame = MakeFrame(width, height, stride, 10);
        const auto stage = [&]() {
            return accumulator.update(frame.data(), frame.size(), width, height, stride,
                                      0, 0, width, height, 1, false);
        };
        RDP_ASSERT(stage().accepted);
        auto inFlight = accumulator.takeSnapshot();
        RDP_ASSERT(inFlight.valid && inFlight.fullFrame);

        if (withOlderCompleteFrame) {
            frame = MakeFrame(width, height, stride, 60);
            RDP_ASSERT(stage().accepted);
            accumulator.recycleSnapshot(std::move(inFlight));
            inFlight = accumulator.takeSnapshot();
            RDP_ASSERT(inFlight.valid && inFlight.fullFrame);
        }
        RDP_ASSERT(inFlight.pixels == frame);
        RDP_ASSERT_EQ(inFlight.rendererGeneration, 1U);
        RDP_ASSERT(!accumulator.requestFullSnapshot(2));
        RDP_ASSERT(!accumulator.takeSnapshot().valid);
        RDP_ASSERT(inFlight.pixels == frame);

        accumulator.recycleSnapshot(std::move(inFlight));
        RDP_ASSERT(accumulator.requestFullSnapshot(2));
        const auto refreshed = accumulator.takeSnapshot();
        RDP_ASSERT(refreshed.valid && refreshed.fullFrame);
        RDP_ASSERT_EQ(refreshed.rendererGeneration, 2U);
        RDP_ASSERT(refreshed.pixels == frame);
    }
}

RDP_TEST_CASE(rdp_damage_accumulator_discards_full_frame_from_equal_byte_old_geometry) {
    RdpDamageAccumulator accumulator;
    const auto original = MakeFrame(4, 3, 16, 10);
    RDP_ASSERT(accumulator.update(original.data(), original.size(), 4, 3, 16,
                                  0, 0, 4, 3, 1, false).accepted);
    auto old = accumulator.takeSnapshot();
    RDP_ASSERT(old.valid && old.fullFrame);

    const auto resized = MakeFrame(6, 2, 24, 50);
    RDP_ASSERT_EQ(resized.size(), original.size());
    RDP_ASSERT(accumulator.update(resized.data(), resized.size(), 6, 2, 24,
                                  0, 0, 6, 2, 1, false).accepted);
    accumulator.recycleSnapshot(std::move(old));
    RDP_ASSERT(old.pixels == original);

    auto current = accumulator.takeSnapshot();
    RDP_ASSERT(current.valid && current.fullFrame);
    RDP_ASSERT(current.pixels == resized);
    RDP_ASSERT(!accumulator.requestFullSnapshot(2));
    accumulator.recycleSnapshot(std::move(current));
    RDP_ASSERT(accumulator.requestFullSnapshot(2));
    const auto refreshed = accumulator.takeSnapshot();
    RDP_ASSERT(refreshed.valid && refreshed.fullFrame);
    RDP_ASSERT_EQ(refreshed.width, 6);
    RDP_ASSERT_EQ(refreshed.height, 2);
    RDP_ASSERT(refreshed.pixels == resized);
}

RDP_TEST_CASE(rdp_damage_accumulator_generation_change_forces_full_resync) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(4, 4, 16, 1);
    accumulator.update(frame.data(), frame.size(), 4, 4, 16, 0, 0, 4, 4, 1, false);
    RecycleCommitted(accumulator);

    const RdpDamageUpdateResult update = accumulator.update(
        frame.data(), frame.size(), 4, 4, 16, 1, 1, 1, 1, 2, false);
    RDP_ASSERT(update.accepted);
    RDP_ASSERT(update.fullResync);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));
}

RDP_TEST_CASE(rdp_damage_accumulator_invalid_rect_recovers_current_full_frame) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(4, 3, 16, 1);
    accumulator.update(frame.data(), frame.size(), 4, 3, 16, 0, 0, 4, 3, 1, false);
    RecycleCommitted(accumulator);

    frame = MakeFrame(4, 3, 16, 30);
    const RdpDamageUpdateResult update = accumulator.update(
        frame.data(), frame.size(), 4, 3, 16, 8, 8, 2, 2, 1, false);
    RDP_ASSERT(update.accepted);
    RDP_ASSERT(update.fullResync);
    RdpDamageSnapshot snapshot = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT(snapshot.fullFrame);
    RDP_ASSERT_EQ(snapshot.pixels[0], static_cast<uint8_t>(30));
    accumulator.recycleSnapshot(std::move(snapshot));
}

RDP_TEST_CASE(rdp_damage_accumulator_refresh_uses_owned_staging) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(3, 2, 12, 9);
    accumulator.update(frame.data(), frame.size(), 3, 2, 12, 0, 0, 3, 2, 1, false);
    RecycleCommitted(accumulator);

    frame.assign(frame.size(), 0xFE);
    RDP_ASSERT(accumulator.requestFullSnapshot(2));
    RdpDamageSnapshot snapshot = accumulator.takeSnapshot();
    RDP_ASSERT(snapshot.valid);
    RDP_ASSERT(snapshot.fullFrame);
    RDP_ASSERT_EQ(snapshot.rendererGeneration, static_cast<uint64_t>(2));
    RDP_ASSERT_EQ(snapshot.pixels[0], static_cast<uint8_t>(9));
    RDP_ASSERT_EQ(snapshot.pixels[12], static_cast<uint8_t>(12));
    accumulator.recycleSnapshot(std::move(snapshot));
}

RDP_TEST_CASE(rdp_damage_accumulator_reuses_retained_full_frame_for_refresh) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(3, 2, 12, 9);
    RDP_ASSERT(accumulator.update(frame.data(), frame.size(), 3, 2, 12,
                                  0, 0, 3, 2, 1, false).accepted);

    RdpDamageSnapshot first = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT(first.valid);
    accumulator.recycleSnapshot(std::move(first));

    RDP_ASSERT(accumulator.requestFullSnapshot(1));
    RdpDamageSnapshot second = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT(second.valid);
    RDP_ASSERT(second.fullFrame);
    accumulator.recycleSnapshot(std::move(second));

    // The producer has been quiet and the staging buffer was handed to the
    // renderer, so the next refresh must come from retained storage.
    RDP_ASSERT(accumulator.requestFullSnapshot(2));
    RdpDamageSnapshot retained = accumulator.takeSnapshot();
    RDP_ASSERT(retained.valid);
    RDP_ASSERT(retained.fullFrame);
    RDP_ASSERT_EQ(retained.rendererGeneration, static_cast<uint64_t>(2));
    RDP_ASSERT_EQ(retained.pixels[0], static_cast<uint8_t>(9));
    accumulator.recycleSnapshot(std::move(retained));

    // A new dirty callback after a retained-only refresh promotes the
    // complete retained frame back to staging and updates only its dirty
    // rectangle. The old implementation copied the entire source frame here.
    frame = MakeFrame(3, 2, 12, 40);
    const RdpDamageUpdateResult update = accumulator.update(
        frame.data(), frame.size(), 3, 2, 12, 1, 0, 1, 1, 2, false);
    RDP_ASSERT(update.accepted);
    RDP_ASSERT(!update.fullResync);
    RdpDamageSnapshot dirty = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT(dirty.valid);
    RDP_ASSERT(!dirty.fullFrame);
    RDP_ASSERT_EQ(dirty.damage.x, 1);
    RDP_ASSERT_EQ(dirty.damage.y, 0);
    RDP_ASSERT_EQ(dirty.damage.width, 1);
    RDP_ASSERT_EQ(dirty.damage.height, 1);
    RDP_ASSERT_EQ(dirty.pixels[0], static_cast<uint8_t>(41));
    accumulator.recycleSnapshot(std::move(dirty));

    // The retained pixels outside the dirty rectangle remain intact, while
    // the changed pixel is now part of the current full staging frame.
    RDP_ASSERT(accumulator.requestFullSnapshot(2));
    RdpDamageSnapshot rebuilt = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT(rebuilt.valid);
    RDP_ASSERT(rebuilt.fullFrame);
    RDP_ASSERT_EQ(rebuilt.pixels[0], static_cast<uint8_t>(9));
    RDP_ASSERT_EQ(rebuilt.pixels[4], static_cast<uint8_t>(41));
    RDP_ASSERT_EQ(rebuilt.pixels[8], static_cast<uint8_t>(11));
    accumulator.recycleSnapshot(std::move(rebuilt));
}

RDP_TEST_CASE(rdp_damage_accumulator_resize_copies_tight_rows_without_padding) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> first = MakeFrame(2, 2, 12, 1);
    accumulator.update(first.data(), first.size(), 2, 2, 12, 0, 0, 2, 2, 1, false);
    RdpDamageSnapshot snapshot = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT_EQ(snapshot.stride, 8);
    RDP_ASSERT_EQ(snapshot.pixels.size(), static_cast<size_t>(16));
    accumulator.recycleSnapshot(std::move(snapshot));

    std::vector<uint8_t> resized = MakeFrame(3, 2, 16, 20);
    const RdpDamageUpdateResult update = accumulator.update(
        resized.data(), resized.size(), 3, 2, 16, 2, 1, 1, 1, 1, false);
    RDP_ASSERT(update.fullResync);
    snapshot = TakeCommittedSnapshot(accumulator);
    RDP_ASSERT(snapshot.fullFrame);
    RDP_ASSERT_EQ(snapshot.stride, 12);
    RDP_ASSERT_EQ(snapshot.pixels.size(), static_cast<size_t>(24));
    RDP_ASSERT_EQ(snapshot.pixels[12], static_cast<uint8_t>(23));
    accumulator.recycleSnapshot(std::move(snapshot));
}

RDP_TEST_CASE(rdp_damage_accumulator_escalates_union_at_seventy_percent) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(10, 10, 40, 1);
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 0, 10, 10, 1, false);
    RecycleCommitted(accumulator);
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 0, 8, 9, 1, false);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));
}

RDP_TEST_CASE(rdp_damage_accumulator_commits_broad_refresh_bands_without_waiting) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(10, 10, 40, 1);
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 0, 10, 10, 1, false);
    RecycleCommitted(accumulator);

    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 0, 10, 2, 1, false);
    RdpDamageSnapshot snapshot = accumulator.takeSnapshot();
    RDP_ASSERT(snapshot.valid);
    RDP_ASSERT(!snapshot.fullFrame);
    accumulator.recycleSnapshot(std::move(snapshot));
}

RDP_TEST_CASE(rdp_damage_accumulator_commits_medium_refresh_bands_and_cursor_updates) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(10, 10, 40, 1);
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 0, 10, 10, 1, false);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));

    // Bands that cover 20% to 70% of the width use the low-latency dirty path.
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 2, 5, 2, 1, false);
    RdpDamageSnapshot band = accumulator.takeSnapshot();
    RDP_ASSERT(band.valid);
    accumulator.recycleSnapshot(std::move(band));

    // A small cursor/toolbar update inside the continuation tail stays
    // dirty-only and does not reopen a costly full-frame fence.
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 1, 8, 1, 1, 1, false);
    RdpDamageSnapshot cursor = accumulator.takeSnapshot();
    RDP_ASSERT(cursor.valid);
    RDP_ASSERT(!cursor.fullFrame);
    accumulator.recycleSnapshot(std::move(cursor));
}

RDP_TEST_CASE(rdp_damage_accumulator_commits_one_row_burst_and_tail_updates) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(10, 10, 40, 1);
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 0, 10, 10, 1, false);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));

    // FreeRDP may report a page repaint as one full-width row at a time.
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 0, 3, 10, 1, 1, false);
    RdpDamageSnapshot row = accumulator.takeSnapshot();
    RDP_ASSERT(row.valid);
    accumulator.recycleSnapshot(std::move(row));

    // A strip arriving immediately after the row is also presented as a
    // dirty rect instead of waiting behind a burst fence.
    accumulator.update(frame.data(), frame.size(), 10, 10, 40, 2, 4, 5, 2, 1, false);
    RdpDamageSnapshot tail = accumulator.takeSnapshot();
    RDP_ASSERT(tail.valid);
    accumulator.recycleSnapshot(std::move(tail));
}

RDP_TEST_CASE(rdp_damage_accumulator_keeps_narrow_bands_low_latency) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(100, 100, 400, 1);
    accumulator.update(frame.data(), frame.size(), 100, 100, 400,
                       0, 0, 100, 100, 1, false);
    RDP_ASSERT(TakeFullAndRecycle(accumulator));

    // A later page-repaint strip can be narrower than the first broad band;
    // it is committed immediately as a dirty rect.
    accumulator.update(frame.data(), frame.size(), 100, 100, 400,
                       8, 20, 8, 2, 1, false);
    RdpDamageSnapshot initialNarrow = accumulator.takeSnapshot();
    RDP_ASSERT(initialNarrow.valid);
    RDP_ASSERT(!initialNarrow.fullFrame);
    accumulator.recycleSnapshot(std::move(initialNarrow));

    // A broad repaint does not establish a blocking burst fence.
    accumulator.update(frame.data(), frame.size(), 100, 100, 400,
                       0, 0, 80, 2, 1, false);
    RdpDamageSnapshot broad = accumulator.takeSnapshot();
    RDP_ASSERT(broad.valid);
    accumulator.recycleSnapshot(std::move(broad));

    // A later narrow strip remains on the low-latency path.
    accumulator.update(frame.data(), frame.size(), 100, 100, 400,
                       8, 20, 8, 2, 1, false);
    RdpDamageSnapshot laterNarrow = accumulator.takeSnapshot();
    RDP_ASSERT(laterNarrow.valid);
    accumulator.recycleSnapshot(std::move(laterNarrow));

    // A square whose thickness exceeds 12% in both directions is not a
    // continuation strip and remains dirty-only.
    accumulator.update(frame.data(), frame.size(), 100, 100, 400,
                       8, 20, 13, 13, 1, false);
    RdpDamageSnapshot thickStrip = accumulator.takeSnapshot();
    RDP_ASSERT(thickStrip.valid);
    RDP_ASSERT(!thickStrip.fullFrame);
    accumulator.recycleSnapshot(std::move(thickStrip));

    // A single-pixel cursor update must not reopen the full-frame fence.
    accumulator.update(frame.data(), frame.size(), 100, 100, 400,
                       40, 40, 1, 1, 1, false);
    RdpDamageSnapshot cursor = accumulator.takeSnapshot();
    RDP_ASSERT(cursor.valid);
    RDP_ASSERT(!cursor.fullFrame);
    accumulator.recycleSnapshot(std::move(cursor));
}

RDP_TEST_CASE(rdp_damage_accumulator_snapshot_failure_keeps_pending_damage) {
    RdpDamageAccumulator accumulator;
    std::vector<uint8_t> frame = MakeFrame(4, 4, 16, 1);
    accumulator.update(frame.data(), frame.size(), 4, 4, 16, 0, 0, 4, 4, 1, false);
    RecycleCommitted(accumulator);
    accumulator.update(frame.data(), frame.size(), 4, 4, 16, 1, 1, 1, 1, 1, false);

    accumulator.setSnapshotAllocationLimitForTest(1);
    RDP_ASSERT(!accumulator.takeSnapshot().valid);
    RDP_ASSERT(accumulator.hasPending());
    accumulator.setSnapshotAllocationLimitForTest(std::numeric_limits<size_t>::max());
    RDP_ASSERT(accumulator.takeSnapshot().valid);
    RDP_ASSERT(!accumulator.hasPending());
}

RDP_TEST_CASE(rdp_visual_commit_policy_waits_for_quiet_period_but_has_a_deadline) {
    const RdpVisualCommitDecision active = RdpVisualCommitPolicy::Evaluate(
        120000, 100000, 110000);
    RDP_ASSERT(active.defer);
    RDP_ASSERT_EQ(active.retryAtUs, 150000);

    const RdpVisualCommitDecision quiet = RdpVisualCommitPolicy::Evaluate(
        150000, 100000, 110000);
    RDP_ASSERT(!quiet.defer);

    const RdpVisualCommitDecision deadline = RdpVisualCommitPolicy::Evaluate(
        260000, 100000, 250000);
    RDP_ASSERT(!deadline.defer);

    RDP_ASSERT(RdpVisualCommitPolicy::InBurstContinuation(300000, 200000));
    RDP_ASSERT(!RdpVisualCommitPolicy::InBurstContinuation(950000, 200000));

    const RdpVisualCommitDecision continuation = RdpVisualCommitPolicy::Evaluate(
        350000, 100000, 300000,
        RdpVisualCommitPolicy::kBurstContinuationQuietPeriodUs,
        RdpVisualCommitPolicy::kBurstContinuationMaximumWindowUs);
    RDP_ASSERT(continuation.defer);
    RDP_ASSERT_EQ(continuation.retryAtUs, 500000);

    const RdpVisualCommitDecision continuationQuiet = RdpVisualCommitPolicy::Evaluate(
        520000, 100000, 300000,
        RdpVisualCommitPolicy::kBurstContinuationQuietPeriodUs,
        RdpVisualCommitPolicy::kBurstContinuationMaximumWindowUs);
    RDP_ASSERT(!continuationQuiet.defer);
}
