#include "test_runner.h"
#include "video/video_activity_state.h"

#include <thread>

RDP_TEST_CASE(video_activity_starts_inactive_until_frame_arrives) {
    VideoActivityState state;
    RDP_ASSERT(!state.hasReceivedFrame());
    state.recordFrame(1920 * 1080 * 4, 1920, 1080);
    RDP_ASSERT(state.hasReceivedFrame());
    RDP_ASSERT(state.frameCount() == 1);
}

RDP_TEST_CASE(video_activity_ignores_invalid_frames) {
    VideoActivityState state;
    state.recordFrame(0, 1920, 1080);
    state.recordFrame(32, 0, 1080);
    state.recordFrame(32, 1920, 0);
    RDP_ASSERT(!state.hasReceivedFrame());
    RDP_ASSERT(state.frameCount() == 0);
}

RDP_TEST_CASE(video_activity_reset_clears_frame_state) {
    VideoActivityState state;
    state.recordFrame(4096, 64, 64);
    state.reset();
    RDP_ASSERT(!state.hasReceivedFrame());
    RDP_ASSERT(state.frameCount() == 0);
}

RDP_TEST_CASE(video_activity_stays_with_each_live_session_during_parallel_draws) {
    VideoActivityState first;
    VideoActivityState second;
    first.recordFrame(4096, 64, 64);
    RDP_ASSERT(first.hasReceivedFrame());
    RDP_ASSERT(!second.hasReceivedFrame());

    std::thread firstReceiver([&first]() {
        for (int i = 0; i < 200; ++i) { first.recordFrame(4096, 64, 64); }
    });
    std::thread secondReceiver([&second]() {
        for (int i = 0; i < 500; ++i) { second.recordFrame(4096, 64, 64); }
    });
    firstReceiver.join();
    secondReceiver.join();
    RDP_ASSERT_EQ(first.frameCount(), 201u);
    first.reset();
    RDP_ASSERT(!first.hasReceivedFrame());
    RDP_ASSERT(second.hasReceivedFrame());
    RDP_ASSERT_EQ(second.frameCount(), 500u);
}
