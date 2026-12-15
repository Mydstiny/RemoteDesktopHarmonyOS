#include "test_runner.h"
#include "audio/audio_activity_state.h"
#include <cmath>
#include <limits>

RDP_TEST_CASE(audio_activity_starts_inactive_until_pcm_arrives) {
    AudioActivityState state;
    RDP_ASSERT(!state.hasReceivedPcm());
    state.recordPcmFrame(480);
    RDP_ASSERT(state.hasReceivedPcm());
}

RDP_TEST_CASE(audio_activity_mute_drops_incoming_pcm_without_clearing_activity) {
    AudioActivityState state;
    state.recordPcmFrame(480);
    state.setMuted(true);
    RDP_ASSERT(state.hasReceivedPcm());
    RDP_ASSERT(state.isMuted());
    RDP_ASSERT(state.shouldDropIncomingPcm());
    state.setMuted(false);
    RDP_ASSERT(!state.isMuted());
    RDP_ASSERT(!state.shouldDropIncomingPcm());
}

RDP_TEST_CASE(audio_activity_reset_clears_activity_and_mute) {
    AudioActivityState state;
    state.recordPcmFrame(480);
    state.setMuted(true);
    state.reset();
    RDP_ASSERT(!state.hasReceivedPcm());
    RDP_ASSERT(!state.isMuted());
    RDP_ASSERT(!state.shouldDropIncomingPcm());
}

RDP_TEST_CASE(audio_activity_uses_monotonic_inactivity_and_one_shot_suspend) {
    AudioActivityState state;
    state.recordPcmFrame(480, 1000);
    RDP_ASSERT_EQ(state.lastPcmAtMs(), static_cast<uint64_t>(1000));
    RDP_ASSERT(!state.pollInactivity(2499));
    RDP_ASSERT(state.pollInactivity(2500));
    RDP_ASSERT(state.inactivitySuspended());
    RDP_ASSERT(!state.pollInactivity(5000));
    state.markResumed();
    RDP_ASSERT(!state.inactivitySuspended());
}

RDP_TEST_CASE(audio_activity_clock_rollback_does_not_suspend_early) {
    AudioActivityState state;
    state.recordPcmFrame(480, 5000);
    RDP_ASSERT(!state.pollInactivity(4999));
    RDP_ASSERT(!state.pollInactivity(6000));
    RDP_ASSERT(state.pollInactivity(6500));
}

RDP_TEST_CASE(audio_activity_volume_defaults_clamps_and_resets) {
    AudioActivityState state;
    RDP_ASSERT(std::fabs(state.volume() - 1.0f) < 1e-6f);
    state.setVolume(0.45f);
    RDP_ASSERT(std::fabs(state.volume() - 0.45f) < 1e-6f);
    state.setVolume(-0.25f);
    RDP_ASSERT(std::fabs(state.volume() - 0.0f) < 1e-6f);
    state.setVolume(1.8f);
    RDP_ASSERT(std::fabs(state.volume() - 1.0f) < 1e-6f);
    state.setVolume(std::numeric_limits<float>::quiet_NaN());
    RDP_ASSERT(std::fabs(state.volume() - 0.0f) < 1e-6f);
    state.setVolume(0.3f);
    state.reset();
    RDP_ASSERT(std::fabs(state.volume() - 1.0f) < 1e-6f);
}

RDP_TEST_CASE(audio_workspace_focus_rejects_pcm_until_selected) {
    RDP_ASSERT(!AudioFocusAllowsPlayback(false, true, false));
    RDP_ASSERT(!AudioFocusAllowsPlayback(false, true, true));
    RDP_ASSERT(AudioFocusAllowsPlayback(true, true, false));
    RDP_ASSERT(AudioFocusAllowsPlayback(true, true, true));
    RDP_ASSERT(AudioFocusAllowsPlayback(false, false, false));
    RDP_ASSERT(!AudioFocusAllowsPlayback(false, false, true));
}
