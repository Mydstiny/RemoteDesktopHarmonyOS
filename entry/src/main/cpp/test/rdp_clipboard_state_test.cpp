#include "rdp/rdp_clipboard_state.h"
#include "test_runner.h"

namespace {
void SubmitRequest(RdpClipboardState& state) {
    const auto ticket = state.readyToSubmit().ticket;
    RDP_ASSERT(state.beginSubmission(ticket));
    RDP_ASSERT(state.finishSubmission(ticket, RdpClipboardFormatSubmission::Submitted));
}
} // namespace

RDP_TEST_CASE(rdp_clipboard_same_text_new_copy_has_new_sequence) {
    RdpClipboardState state;
    auto first = state.formatList(true, false, false);
    RDP_ASSERT(first > 0);
    RDP_ASSERT(!state.snapshot().ready);
    SubmitRequest(state);
    RDP_ASSERT_EQ(state.response(true, "A"), 0U);
    RDP_ASSERT(state.snapshot().ready);
    auto second = state.formatList(true, false, false);
    RDP_ASSERT(second > first);
    SubmitRequest(state);
    state.response(true, "A");
    RDP_ASSERT(state.snapshot().text == std::string("A"));
}
RDP_TEST_CASE(rdp_clipboard_new_file_offer_supersedes_pending_text) {
    RdpClipboardState state;
    state.formatList(true, false, false);
    SubmitRequest(state);
    RDP_ASSERT_EQ(state.formatList(true, true, false), 0U);
    RDP_ASSERT(state.snapshot().kind == std::string("files"));
    state.response(true, "stale");
    RDP_ASSERT(state.snapshot().text.empty());
    RDP_ASSERT(state.snapshot().kind == std::string("files"));
}
RDP_TEST_CASE(rdp_clipboard_drains_unidentified_response_before_latest_request) {
    RdpClipboardState state;
    state.formatList(true, false, false);
    SubmitRequest(state);
    RDP_ASSERT_EQ(state.formatList(true, false, false), 0U);
    const auto newest = state.snapshot().sequence;
    RDP_ASSERT_EQ(state.response(true, "old"), newest);
    RDP_ASSERT(!state.snapshot().ready);
    SubmitRequest(state);
    state.response(true, "new");
    RDP_ASSERT(state.snapshot().text == std::string("new"));
}
RDP_TEST_CASE(rdp_clipboard_disable_and_clear_are_distinct_events) {
    RdpClipboardState state;
    state.formatList(true, false, false);
    SubmitRequest(state);
    state.invalidate();
    RDP_ASSERT(!state.snapshot().ready);
    state.response(true, "stale");
    RDP_ASSERT(!state.snapshot().ready);
    state.formatList(false, false, true);
    RDP_ASSERT(state.snapshot().ready);
    RDP_ASSERT(state.snapshot().kind == std::string("none"));
}
RDP_TEST_CASE(rdp_clipboard_response_failure_does_not_fabricate_clear) {
    RdpClipboardState state;
    auto sequence = state.formatList(true, false, false);
    SubmitRequest(state);
    state.response(false, "");
    RDP_ASSERT(state.snapshot().kind == std::string("text"));
    RDP_ASSERT(!state.snapshot().ready);
    RDP_ASSERT(state.formatList(true, false, false) > sequence);
    state.invalidate(true);
    RDP_ASSERT(state.formatList(true, false, false) > sequence);
}

RDP_TEST_CASE(rdp_clipboard_descriptor_request_waits_for_previous_text_response) {
    RdpClipboardState state;
    state.formatList(true,false,false);
    SubmitRequest(state);
    state.formatList(false,true,false);
    const auto sequence=state.snapshot().sequence;
    RDP_ASSERT(state.requestFiles(sequence,101));
    RDP_ASSERT(!state.pendingRequest().files);
    RDP_ASSERT_EQ(state.response(true,"stale"),sequence);
    RDP_ASSERT(state.pendingRequest().files); RDP_ASSERT_EQ(state.pendingRequest().formatId,101U);
    SubmitRequest(state);
    RDP_ASSERT_EQ(state.response(false,""),0U);
    RDP_ASSERT(state.snapshot().kind=="files");
}
RDP_TEST_CASE(rdp_clipboard_expired_queued_descriptor_does_not_send_after_drain) {
    RdpClipboardState state;
    state.formatList(true,false,false);
    SubmitRequest(state);
    state.formatList(false,true,false);
    const auto sequence=state.snapshot().sequence;
    state.requestFiles(sequence,101); state.cancelQueuedFileRequest(sequence);
    RDP_ASSERT_EQ(state.response(true,"stale"),0U); RDP_ASSERT_EQ(state.pendingRequest().sequence,0U);
}

RDP_TEST_CASE(rdp_clipboard_known_unsent_releases_only_its_ticket) {
    RdpClipboardState state;
    state.formatList(false, false, false, true);
    const auto sequence = state.snapshot().sequence;
    RDP_ASSERT(state.requestRich(sequence, 901, 1));
    const auto rejected = state.readyToSubmit().ticket;
    RDP_ASSERT(state.beginSubmission(rejected));
    RDP_ASSERT(state.requestRich(sequence, 902, 2));
    RDP_ASSERT(state.finishSubmission(rejected, RdpClipboardFormatSubmission::NotSubmitted));

    const auto next = state.readyToSubmit();
    RDP_ASSERT_EQ(next.richRequestId, 2U);
    RDP_ASSERT(next.ticket != rejected);
    RDP_ASSERT_EQ(state.response(true, "before a send"), 0U);
    RDP_ASSERT_EQ(state.readyToSubmit().ticket, next.ticket);
    RDP_ASSERT(!state.finishSubmission(rejected, RdpClipboardFormatSubmission::Submitted));
    SubmitRequest(state);
    RDP_ASSERT_EQ(state.waitingForResponse().richRequestId, 2U);
    state.response(false, "");
    RDP_ASSERT_EQ(state.pendingRequest().ticket, 0U);
}

RDP_TEST_CASE(rdp_clipboard_response_before_native_return_cannot_overwrite_follow_up) {
    RdpClipboardState state;
    std::mutex mutex;
    uint64_t sent;
    uint64_t next;
    {
        std::lock_guard<std::mutex> lock(mutex);
        state.formatList(true, false, false);
        const auto sequence = state.snapshot().sequence;
        sent = state.readyToSubmit().ticket;
        RDP_ASSERT(state.beginSubmission(sent));
        RDP_ASSERT(state.requestRich(sequence, 902, 2));
    }
    const auto nativeSend = [&] {
        std::lock_guard<std::mutex> lock(mutex);
        RDP_ASSERT_EQ(state.waitingForResponse().ticket, sent);
        state.response(true, "current peer text");
        return RdpClipboardFormatSubmission::NotSubmitted;
    };
    const auto result = nativeSend();
    {
        std::lock_guard<std::mutex> lock(mutex);
        next = state.readyToSubmit().ticket;
        RDP_ASSERT(next && next != sent);
        RDP_ASSERT(!state.finishSubmission(sent, result));
        RDP_ASSERT(state.snapshot().text == "current peer text");
        RDP_ASSERT_EQ(state.readyToSubmit().richRequestId, 2U);
    }
}

RDP_TEST_CASE(rdp_clipboard_replacement_ignores_old_carrier_submission_results) {
    RdpClipboardState state;
    state.formatList(true, false, false);
    const auto oldTicket = state.readyToSubmit().ticket;
    RDP_ASSERT(state.beginSubmission(oldTicket));
    state.invalidate(true);
    state.formatList(true, false, false);
    const auto newTicket = state.readyToSubmit().ticket;
    RDP_ASSERT(newTicket && newTicket != oldTicket);
    RDP_ASSERT(!state.finishSubmission(oldTicket, RdpClipboardFormatSubmission::NotSubmitted));
    RDP_ASSERT(!state.finishSubmission(oldTicket, RdpClipboardFormatSubmission::Submitted));
    RDP_ASSERT_EQ(state.waitingForResponse().ticket, 0U);
    SubmitRequest(state);
    state.response(true, "replacement carrier");
    RDP_ASSERT(state.snapshot().text == "replacement carrier");
}

RDP_TEST_CASE(rdp_clipboard_only_armed_requests_drain_when_disabled_or_superseded) {
    RdpClipboardState state;
    state.formatList(true, false, false);
    const auto unsent = state.readyToSubmit().ticket;
    state.invalidate();
    RDP_ASSERT(!state.beginSubmission(unsent));

    state.formatList(true, false, false);
    const auto armed = state.readyToSubmit().ticket;
    RDP_ASSERT(state.beginSubmission(armed));
    state.invalidate();
    state.formatList(true, false, false);
    RDP_ASSERT_EQ(state.readyToSubmit().ticket, 0U);
    RDP_ASSERT_EQ(state.waitingForResponse().ticket, armed);
    state.response(true, "drained old text");
    RDP_ASSERT(!state.snapshot().ready);
    RDP_ASSERT(state.snapshot().text.empty());
    SubmitRequest(state);
    state.response(true, "new peer text");
    RDP_ASSERT(state.snapshot().text == "new peer text");
}

RDP_TEST_CASE(rdp_clipboard_failed_automatic_text_attempt_can_recover_on_next_offer) {
    RdpClipboardState state;
    state.formatList(true, false, false);
    const auto old = state.readyToSubmit().ticket;
    RDP_ASSERT(state.beginSubmission(old));
    RDP_ASSERT(state.finishSubmission(old, RdpClipboardFormatSubmission::NotSubmitted));
    RDP_ASSERT_EQ(state.readyToSubmit().ticket, 0U);
    RDP_ASSERT(!state.snapshot().ready);

    state.formatList(true, false, false);
    RDP_ASSERT(state.readyToSubmit().ticket != old);
    SubmitRequest(state);
    state.response(true, "current offer");
    RDP_ASSERT(state.snapshot().text == "current offer");
}
