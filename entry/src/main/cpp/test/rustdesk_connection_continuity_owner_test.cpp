#include "rustdesk/rustdesk_connection_continuity_owner.h"
#include "test_runner.h"

RDP_TEST_CASE(rustdesk_continuity_transport_loss_is_event_driven_and_fast_quiesces) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(7, 42, 1000);
    const auto action = owner.onTransportEvent({true, RustDeskTransportErrorClass::Reset,
                                                 42, false, true, 1200});
    RDP_ASSERT(action.visibleTransportLost);
    RDP_ASSERT(action.fastQuiesce);
    RDP_ASSERT(action.startAttempt);
    RDP_ASSERT_EQ(action.attempt, 1);
    RDP_ASSERT_EQ(owner.networkGeneration(), 42);
    RDP_ASSERT(owner.fastQuiesced());
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::RetryPending);
}

RDP_TEST_CASE(rustdesk_continuity_network_unavailable_waits_without_budget_consumption) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(8, 80, 0);
    const auto lost = owner.onTransportEvent({true, RustDeskTransportErrorClass::Timeout,
                                               80, false, false, 100});
    RDP_ASSERT(lost.visibleTransportLost);
    RDP_ASSERT(!lost.startAttempt);
    RDP_ASSERT_EQ(owner.attempts(), 0);
    const auto duplicate = owner.onNetworkChanged(false, 80, 200);
    RDP_ASSERT(!duplicate.startAttempt);
    RDP_ASSERT(!duplicate.cancelAttempt);
    const auto available = owner.onNetworkChanged(true, 80, 300);
    RDP_ASSERT(available.startAttempt);
    RDP_ASSERT_EQ(available.attempt, 1);
}

RDP_TEST_CASE(rustdesk_continuity_network_loss_cancels_candidates_before_waiting) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(81, 800, 0);
    const auto unavailable = owner.onNetworkChanged(false, 40, 100);
    RDP_ASSERT(unavailable.visibleTransportLost);
    RDP_ASSERT(unavailable.fastQuiesce);
    RDP_ASSERT(unavailable.cancelAttempt);
    RDP_ASSERT(!unavailable.startAttempt);
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::TransportLost);

    const auto restored = owner.onNetworkChanged(true, 40, 200);
    RDP_ASSERT(!restored.cancelAttempt);
    RDP_ASSERT(restored.startAttempt);
    RDP_ASSERT_EQ(restored.attempt, static_cast<uint32_t>(1));
}

RDP_TEST_CASE(rustdesk_continuity_new_network_generation_restarts_connected_resolution) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(82, 801, 0);
    RDP_ASSERT(!owner.onNetworkChanged(true, 50, 10).cancelAttempt);

    const auto changed = owner.onNetworkChanged(true, 51, 20);
    RDP_ASSERT(changed.visibleTransportLost);
    RDP_ASSERT(changed.fastQuiesce);
    RDP_ASSERT(changed.cancelAttempt);
    RDP_ASSERT(changed.startAttempt);
    RDP_ASSERT_EQ(changed.attempt, static_cast<uint32_t>(1));
    RDP_ASSERT_EQ(owner.networkGeneration(), static_cast<uint64_t>(51));

    const auto duplicate = owner.onNetworkChanged(true, 51, 30);
    RDP_ASSERT(!duplicate.cancelAttempt);
    RDP_ASSERT(!duplicate.startAttempt);
    const auto stale = owner.onNetworkChanged(true, 50, 40);
    RDP_ASSERT(!stale.cancelAttempt);
    RDP_ASSERT_EQ(owner.networkGeneration(), static_cast<uint64_t>(51));
}

RDP_TEST_CASE(rustdesk_continuity_duplicate_network_generation_keeps_retry_budget) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(9, 90, 0);
    RDP_ASSERT(owner.onTransportEvent({true, RustDeskTransportErrorClass::BrokenPipe,
                                       90, false, true, 1}).startAttempt);
    RDP_ASSERT_EQ(owner.attempts(), 1);
    RDP_ASSERT(!owner.onNetworkChanged(true, 90, 2).startAttempt);
    RDP_ASSERT_EQ(owner.attempts(), 1);
    RDP_ASSERT(!owner.onNetworkChanged(true, 89, 3).startAttempt);
    RDP_ASSERT_EQ(owner.networkGeneration(), 90);
}

RDP_TEST_CASE(rustdesk_continuity_nonrecoverable_requires_reauth_or_terminal) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(10, 100, 0);
    const auto auth = owner.onTransportEvent({true, RustDeskTransportErrorClass::TwoFactor,
                                               100, false, true, 1});
    RDP_ASSERT(auth.terminal);
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::ReauthRequired);
    RDP_ASSERT(!owner.poll(100000).startAttempt);

    owner.begin(10, 101, 0);
    const auto user = owner.onTransportEvent({true, RustDeskTransportErrorClass::Reset,
                                               101, true, true, 1});
    RDP_ASSERT(user.terminal);
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::Terminal);
}

RDP_TEST_CASE(rustdesk_continuity_retry_schedule_is_bounded_and_cancelable) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(11, 110, 0);
    RDP_ASSERT(owner.onTransportEvent({true, RustDeskTransportErrorClass::NetworkDown,
                                       110, false, true, 0}).startAttempt);
    uint64_t now = 0;
    for (int i = 0; i < 4; ++i) {
        owner.recordAttemptResult(false, now + 100);
        const auto action = owner.poll(owner.nextRetryMs());
        RDP_ASSERT(action.startAttempt);
        now = owner.nextRetryMs();
    }
    owner.recordAttemptResult(false, now + 100);
    RDP_ASSERT_EQ(owner.attempts(), 5);
    // The fast budget is spent: recovery continues slowly instead of stopping (30 s, 60 s, then 120 s).
    const uint64_t slowFirst = owner.nextRetryMs();
    RDP_ASSERT_EQ(slowFirst, now + 100 + RustDeskConnectionContinuityOwner::kSlowRetryBaseMs);
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::RetryPending);
    RDP_ASSERT(!owner.poll(slowFirst - 1).startAttempt);
    RDP_ASSERT(owner.poll(slowFirst).startAttempt);
    owner.recordAttemptResult(false, slowFirst + 100);
    if (owner.attempts() >= RustDeskConnectionContinuityOwner::kMaxAttemptsPerWindow) {
        RDP_ASSERT_EQ(owner.nextRetryMs(), slowFirst + 100 + 2 * RustDeskConnectionContinuityOwner::kSlowRetryBaseMs);
    } else {
        // The 60 s window had passed: a fresh fast attempt is scheduled instead.
        RDP_ASSERT(owner.nextRetryMs() < slowFirst + 100 + RustDeskConnectionContinuityOwner::kSlowRetryBaseMs);
    }
    owner.cancel();
    RDP_ASSERT(!owner.poll(now + 900000).startAttempt);
}

RDP_TEST_CASE(rustdesk_continuity_slow_retry_caps_and_resets_on_success) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(12, 120, 0);
    RDP_ASSERT(owner.onTransportEvent({true, RustDeskTransportErrorClass::NetworkDown,
                                       120, false, true, 0}).startAttempt);
    // Fail every attempt within one window (all at t=0) to spend the budget.
    for (uint32_t i = 0; i < RustDeskConnectionContinuityOwner::kMaxAttemptsPerWindow; ++i) {
        owner.recordAttemptResult(false, 0);
        if (i + 1 < RustDeskConnectionContinuityOwner::kMaxAttemptsPerWindow) {
            RDP_ASSERT(owner.poll(owner.nextRetryMs()).startAttempt);
        }
    }
    RDP_ASSERT_EQ(owner.nextRetryMs(), RustDeskConnectionContinuityOwner::kSlowRetryBaseMs);
    // A transport event while the slow retry waits does not lose it.
    owner.onTransportEvent({true, RustDeskTransportErrorClass::NetworkDown, 120, false, true, 10});
    RDP_ASSERT_EQ(owner.nextRetryMs(), RustDeskConnectionContinuityOwner::kSlowRetryBaseMs);
    RDP_ASSERT(owner.poll(RustDeskConnectionContinuityOwner::kSlowRetryBaseMs).startAttempt);
    owner.recordAttemptResult(true, RustDeskConnectionContinuityOwner::kSlowRetryBaseMs + 1);
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::Connected);
    RDP_ASSERT_EQ(owner.attempts(), 0);
}

RDP_TEST_CASE(rustdesk_continuity_slow_phase_ends_for_an_unreachable_peer) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(13, 130, 0);
    RDP_ASSERT(owner.onTransportEvent({true, RustDeskTransportErrorClass::NetworkDown,
                                       130, false, true, 0}).startAttempt);
    uint64_t now = 0;
    uint32_t attempts = 1;
    for (int step = 0; step < 1000 && owner.state() != RustDeskContinuityState::TransportLost; ++step) {
        owner.recordAttemptResult(false, now);
        if (owner.state() == RustDeskContinuityState::TransportLost) {
            break;
        }
        now = owner.nextRetryMs();
        if (owner.poll(now).startAttempt) {
            ++attempts;
        }
    }
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::TransportLost);
    // Six slow rounds, each followed by a fresh window, end within about twelve minutes.
    RDP_ASSERT(now >= 9 * 60 * 1000ULL && now <= 13 * 60 * 1000ULL);
    RDP_ASSERT(attempts > RustDeskConnectionContinuityOwner::kMaxAttemptsPerWindow *
                              RustDeskConnectionContinuityOwner::kSlowRetryMaxRounds);
    RDP_ASSERT(!owner.poll(now + 600000).startAttempt);
}

RDP_TEST_CASE(rustdesk_continuity_network_return_after_the_slow_phase_fails_visibly) {
    RustDeskConnectionContinuityOwner owner;
    owner.begin(14, 140, 0);
    RDP_ASSERT(owner.onTransportEvent({true, RustDeskTransportErrorClass::NetworkDown,
                                       140, false, true, 0}).startAttempt);
    uint64_t now = 0;
    for (int step = 0; step < 1000 && owner.state() != RustDeskContinuityState::TransportLost; ++step) {
        owner.recordAttemptResult(false, now);
        if (owner.state() == RustDeskContinuityState::TransportLost) {
            break;
        }
        now = owner.nextRetryMs();
        (void)owner.poll(now);
    }
    RDP_ASSERT_EQ(owner.state(), RustDeskContinuityState::TransportLost);
    // Same generation: the network drops and comes back within the spent window.
    (void)owner.onNetworkChanged(false, 0, now + 1000);
    const RustDeskContinuityAction back = owner.onNetworkChanged(true, 0, now + 2000);
    RDP_ASSERT(back.terminal);
    RDP_ASSERT(back.visibleTransportLost);
    RDP_ASSERT(!back.startAttempt);
}
