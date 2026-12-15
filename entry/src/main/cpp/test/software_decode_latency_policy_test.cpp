/**
 * software_decode_latency_policy_test.cpp — 软件解码积压展示策略测试
 */

#include "test_runner.h"
#include "render/software_decode_latency_policy.h"

using Render::shouldPresentSoftwareDecodedFrame;
using Render::SoftwareDecodeQueueAction;
using Render::SoftwareDecodeQueueRecoveryPolicy;

RDP_TEST_CASE(software_decode_presents_when_queue_is_caught_up) {
    RDP_ASSERT(shouldPresentSoftwareDecodedFrame(0));
    RDP_ASSERT(shouldPresentSoftwareDecodedFrame(1));
}

RDP_TEST_CASE(software_decode_skips_expensive_present_for_stale_backlog) {
    RDP_ASSERT(!shouldPresentSoftwareDecodedFrame(2));
    RDP_ASSERT(!shouldPresentSoftwareDecodedFrame(14));
}

RDP_TEST_CASE(software_decode_overflow_requests_one_keyframe_until_recovery) {
    SoftwareDecodeQueueRecoveryPolicy recovery;

    RDP_ASSERT(recovery.classify(false, false) == SoftwareDecodeQueueAction::Queue);
    RDP_ASSERT(recovery.classify(true, false) ==
               SoftwareDecodeQueueAction::DropAndRequestKeyframe);
    RDP_ASSERT(recovery.waitingForKeyframe());
    RDP_ASSERT(recovery.classify(false, false) ==
               SoftwareDecodeQueueAction::DropWaitingKeyframe);
    RDP_ASSERT(recovery.classify(true, false) ==
               SoftwareDecodeQueueAction::DropWaitingKeyframe);
    RDP_ASSERT(recovery.classify(false, true) ==
               SoftwareDecodeQueueAction::QueueAfterReset);
    RDP_ASSERT(!recovery.waitingForKeyframe());
    RDP_ASSERT(recovery.classify(false, false) == SoftwareDecodeQueueAction::Queue);
}

RDP_TEST_CASE(software_decode_full_queue_accepts_keyframe_as_fresh_restart) {
    SoftwareDecodeQueueRecoveryPolicy recovery;

    RDP_ASSERT(recovery.classify(true, true) ==
               SoftwareDecodeQueueAction::QueueAfterReset);
    RDP_ASSERT(!recovery.waitingForKeyframe());
}

RDP_TEST_CASE(software_decode_recovery_reset_allows_new_overflow_request) {
    SoftwareDecodeQueueRecoveryPolicy recovery;

    RDP_ASSERT(recovery.classify(true, false) ==
               SoftwareDecodeQueueAction::DropAndRequestKeyframe);
    recovery.reset();
    RDP_ASSERT(!recovery.waitingForKeyframe());
    RDP_ASSERT(recovery.classify(true, false) ==
               SoftwareDecodeQueueAction::DropAndRequestKeyframe);
}

RDP_TEST_CASE(software_decode_native_1080p_preserves_landscape_and_portrait) {
    int width = 0, height = 0;
    Render::computeSoftwareDecodeOutputSize(1920, 1080, true, width, height);
    RDP_ASSERT_EQ(width, 1920);
    RDP_ASSERT_EQ(height, 1080);
    Render::computeSoftwareDecodeOutputSize(1080, 1920, true, width, height);
    RDP_ASSERT_EQ(width, 1080);
    RDP_ASSERT_EQ(height, 1920);
    Render::computeSoftwareDecodeOutputSize(1919, 1079, true, width, height);
    RDP_ASSERT_EQ(width, 1919);
    RDP_ASSERT_EQ(height, 1079);
}

RDP_TEST_CASE(software_decode_output_keeps_existing_bounds_for_other_frames) {
    int width = 0, height = 0;
    Render::computeSoftwareDecodeOutputSize(1920, 1080, false, width, height);
    RDP_ASSERT_EQ(width, 1600);
    RDP_ASSERT_EQ(height, 900);
    Render::computeSoftwareDecodeOutputSize(2560, 1440, true, width, height);
    RDP_ASSERT_EQ(width, 1600);
    RDP_ASSERT_EQ(height, 900);
    Render::computeSoftwareDecodeOutputSize(1280, 720, false, width, height);
    RDP_ASSERT_EQ(width, 1280);
    RDP_ASSERT_EQ(height, 720);
}

RDP_TEST_CASE(software_decode_output_only_changes_after_sustained_pressure_or_recovery) {
    using namespace std::chrono_literals;
    Render::SoftwareDecodeOutputPolicy policy;
    Render::SoftwareDecodeOutputPolicy::Clock::time_point now;
    for (int burst = 0; burst < 10; ++burst) {
        RDP_ASSERT(policy.allowNative1080p(true, 2, now));
        now += 33ms;
        RDP_ASSERT(policy.allowNative1080p(true, 0, now));
        now += 33ms;
    }
    for (int sample = 0; sample < 5; ++sample) {
        RDP_ASSERT(policy.allowNative1080p(true, 1, now));
        now += 33ms;
    }
    RDP_ASSERT(!policy.allowNative1080p(true, 2, now));
    now += 2999ms;
    RDP_ASSERT(!policy.allowNative1080p(true, 0, now));
    now += 1ms;
    RDP_ASSERT(policy.allowNative1080p(true, 0, now)); // Quiet desktop, no intervening frames.
    for (int sample = 0; sample < 6; ++sample) {
        policy.allowNative1080p(true, 1, now);
        now += 33ms;
    }
    RDP_ASSERT(!policy.allowNative1080p(true, 1, now));
    now += 3s;
    RDP_ASSERT(policy.allowNative1080p(true, 1, now)); // A new two-frame burst after idle.
    RDP_ASSERT(policy.allowNative1080p(true, 0, now + 33ms));
    RDP_ASSERT(!policy.allowNative1080p(false, 0, now + 66ms));
    RDP_ASSERT(policy.allowNative1080p(true, 0, now + 99ms));
}
