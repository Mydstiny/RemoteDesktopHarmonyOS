#include "test_runner.h"
#include "vnc/vnc_update_flow.h"
#include <algorithm>
#include <limits>
namespace {
using VncFlow::Controller;
using VncFlow::Mode;
void confirmFence(Controller& flow, uint64_t now=10) {
    RDP_ASSERT(flow.noteFenceSeen()); flow.probeWasSent(now);
    const auto data=flow.probePayload();
    RDP_ASSERT(!flow.fenceResponse(3,data.data(),data.size(),now+1).failed);
}
Controller ready() {
    Controller flow(0,73); flow.advertised(); confirmFence(flow);
    RDP_ASSERT(!flow.continuousEnd(12).enable);
    RDP_ASSERT(flow.pixels(13).enable); return flow;
}
}
RDP_TEST_CASE(vnc_flow_packets_match_registered_wire_layout_and_reject_oversized_payloads) {
    std::vector<uint8_t> payload(64,0x51);
    auto packet=VncFlow::fencePacket(VncFlow::kRequest|3,payload.data(),payload.size());
    RDP_ASSERT_EQ(packet.size(),73U);
    const std::vector<uint8_t> prefix{248,0,0,0,0x80,0,0,3,64};
    RDP_ASSERT(std::equal(prefix.begin(),prefix.end(),packet.begin()));
    RDP_ASSERT(VncFlow::fencePacket(0,payload.data(),65).empty());
    RDP_ASSERT(VncFlow::fencePacket(0,nullptr,1).empty());
    RDP_ASSERT_EQ(VncFlow::fencePacket(0,nullptr,0).size(),9U);
    RDP_ASSERT(VncFlow::continuousPacket(true,1920,1080)==
        std::vector<uint8_t>({150,1,0,0,0,0,7,128,4,56}));
    RDP_ASSERT_EQ(VncFlow::continuousPacket(false,0,0).size(),10U);
    RDP_ASSERT(VncFlow::continuousPacket(true,0,1).empty());
    RDP_ASSERT(VncFlow::continuousPacket(true,65536,1).empty());
}
RDP_TEST_CASE(vnc_flow_never_activates_unadvertised_extensions) {
    Controller flow(0,1); RDP_ASSERT(!flow.noteFenceSeen()); flow.probeWasSent(1);
    RDP_ASSERT(!flow.probePending()); RDP_ASSERT(!flow.pixels(2).enable);
    RDP_ASSERT(flow.continuousEnd(3).failed); RDP_ASSERT(flow.mode()==Mode::Failed);
}
RDP_TEST_CASE(vnc_flow_preserves_finite_frame_rate_pull_even_with_all_peer_capabilities) {
    for(int fps:{15,30,60}) {
        Controller flow(fps,71);flow.advertised();confirmFence(flow);
        RDP_ASSERT(!flow.pixels(15).enable);RDP_ASSERT(!flow.continuousEnd(16).enable);
        RDP_ASSERT(flow.canPull()); RDP_ASSERT(!flow.resume(17).enable);
    }
}
RDP_TEST_CASE(vnc_flow_all_capability_pixel_orderings_enable_once_after_real_matching_response) {
    std::array<int,3> order{{0,1,2}};
    do {
        Controller flow(0,88);flow.advertised();int enables=0;uint64_t now=10;
        for(int step:order) {
            if(step==0) enables+=flow.pixels(now).enable;
            else if(step==1) enables+=flow.continuousEnd(now).enable;
            else {
                RDP_ASSERT(flow.noteFenceSeen());flow.probeWasSent(now);
                const auto data=flow.probePayload(); enables+=flow.fenceResponse(3,data.data(),data.size(),now+1).enable;
            }
            now+=2;
        }
        RDP_ASSERT_EQ(enables,1);RDP_ASSERT(flow.mode()==Mode::Continuous);
        RDP_ASSERT(!flow.pixels(now).enable && !flow.tick(now).enable && !flow.canPull());
    } while(std::next_permutation(order.begin(),order.end()));
}
RDP_TEST_CASE(vnc_flow_does_not_accept_echo_before_probe_write_wrong_nonce_request_or_length) {
    Controller flow(0,99);flow.advertised();RDP_ASSERT(flow.noteFenceSeen());auto data=flow.probePayload();
    RDP_ASSERT(!flow.fenceResponse(3,data.data(),data.size(),1).enable);RDP_ASSERT(!flow.fenceConfirmed());
    flow.probeWasSent(2);auto wrong=data;wrong.back()^=1;
    flow.fenceResponse(3,wrong.data(),wrong.size(),3);
    flow.fenceResponse(VncFlow::kRequest|3,data.data(),data.size(),4);
    flow.fenceResponse(3,data.data(),data.size()-1,5);
    RDP_ASSERT(flow.probePending() && !flow.fenceConfirmed());
    flow.fenceResponse(3,data.data(),data.size(),6);RDP_ASSERT(flow.fenceConfirmed());
}
RDP_TEST_CASE(vnc_flow_missing_or_unrequested_fence_flags_do_not_open_continuous_mode) {
    for(uint32_t flags:{0U,1U,2U,7U,0x40000003U}) {
        Controller flow(0,7);flow.advertised();RDP_ASSERT(flow.noteFenceSeen());flow.probeWasSent(1);
        auto data=flow.probePayload();flow.fenceResponse(flags,data.data(),data.size(),2);
        RDP_ASSERT(!flow.fenceConfirmed()); RDP_ASSERT(!flow.pixels(3).enable && !flow.continuousEnd(4).enable);
    }
}
RDP_TEST_CASE(vnc_flow_capability_probe_timeout_keeps_one_pull_source_and_rejects_late_response) {
    Controller flow(0,77);flow.advertised();RDP_ASSERT(flow.noteFenceSeen());flow.probeWasSent(10);
    auto data=flow.probePayload();RDP_ASSERT(!flow.tick(2010).failed);RDP_ASSERT(!flow.probePending());
    flow.fenceResponse(3,data.data(),data.size(),2011);flow.pixels(2012);flow.continuousEnd(2013);
    RDP_ASSERT(!flow.fenceConfirmed() && flow.canPull() && !flow.noteFenceSeen());
}
RDP_TEST_CASE(vnc_flow_stop_needs_both_end_marker_and_fresh_fence_barrier_before_pull) {
    auto flow=ready();auto old=flow.probePayload();auto action=flow.pause(20);
    RDP_ASSERT(action.disable && action.probe && !action.pull && flow.mode()==Mode::Stopping);
    auto current=flow.probePayload();RDP_ASSERT(current!=old);flow.probeWasSent(21);
    RDP_ASSERT(!flow.continuousEnd(22).pull);
    RDP_ASSERT(!flow.fenceResponse(3,old.data(),old.size(),23).pull);RDP_ASSERT(!flow.canPull());
    RDP_ASSERT(flow.fenceResponse(3,current.data(),current.size(),24).pull);RDP_ASSERT(flow.canPull());
}
RDP_TEST_CASE(vnc_flow_stop_also_handles_barrier_before_end_marker_without_early_pull) {
    auto flow=ready();flow.pause(20);flow.probeWasSent(21);auto data=flow.probePayload();
    RDP_ASSERT(!flow.fenceResponse(3,data.data(),data.size(),22).pull);RDP_ASSERT(!flow.canPull());
    RDP_ASSERT(flow.continuousEnd(23).pull);RDP_ASSERT(flow.canPull());
}
RDP_TEST_CASE(vnc_flow_duplicate_advertisement_stops_then_waits_barrier_instead_of_dual_sources) {
    auto flow=ready();RDP_ASSERT(flow.continuousEnd(20).disable);RDP_ASSERT(flow.mode()==Mode::Stopping);
    flow.probeWasSent(21);auto data=flow.probePayload();
    RDP_ASSERT(!flow.continuousEnd(22).pull);RDP_ASSERT(!flow.canPull());
    RDP_ASSERT(flow.fenceResponse(3,data.data(),data.size(),23).pull);
    RDP_ASSERT(!flow.continuousEnd(24).enable && flow.canPull());
}
RDP_TEST_CASE(vnc_flow_stop_missing_end_or_barrier_has_an_absolute_deadline) {
    for(bool gotEnd:{false,true}) {
        auto flow=ready();flow.pause(20);flow.probeWasSent(21);auto data=flow.probePayload();
        if(gotEnd)flow.continuousEnd(22);else flow.fenceResponse(3,data.data(),data.size(),22);
        RDP_ASSERT(!flow.tick(2019).failed);RDP_ASSERT(flow.tick(2020).failed);
        RDP_ASSERT(flow.mode()==Mode::Failed && !flow.canPull() && !flow.resume(2021).enable);
    }
}
RDP_TEST_CASE(vnc_flow_bad_stop_barrier_flags_fail_without_restarting_pull) {
    auto flow=ready();flow.pause(20);flow.probeWasSent(21);auto data=flow.probePayload();
    flow.continuousEnd(22);RDP_ASSERT(flow.fenceResponse(1,data.data(),data.size(),23).failed);
    RDP_ASSERT(!flow.canPull());
}
RDP_TEST_CASE(vnc_flow_reconfigure_resume_uses_a_new_probe_for_each_later_stop) {
    auto flow=ready();flow.pause(20);flow.probeWasSent(21);auto first=flow.probePayload();
    flow.continuousEnd(22);flow.fenceResponse(3,first.data(),first.size(),23);
    RDP_ASSERT(flow.resume(24).enable);flow.pause(25);flow.probeWasSent(26);auto second=flow.probePayload();
    RDP_ASSERT(second!=first);flow.continuousEnd(27);
    RDP_ASSERT(!flow.fenceResponse(3,first.data(),first.size(),28).pull);
    RDP_ASSERT(flow.fenceResponse(3,second.data(),second.size(),29).pull);
}
RDP_TEST_CASE(vnc_flow_deadline_addition_cannot_wrap_to_an_early_time) {
    auto flow=ready();auto max=std::numeric_limits<uint64_t>::max();flow.pause(max-10);
    RDP_ASSERT(flow.stopDeadline()==max);RDP_ASSERT(!flow.tick(max-1).failed);RDP_ASSERT(flow.tick(max).failed);
}
RDP_TEST_CASE(vnc_flow_pull_reconfiguration_suspends_activation_until_explicit_resume) {
    Controller flow(0,7);flow.advertised();confirmFence(flow);flow.pause(12);
    RDP_ASSERT(!flow.continuousEnd(13).enable && !flow.pixels(14).enable);
    RDP_ASSERT(flow.canPull());RDP_ASSERT(flow.resume(15).enable);
}
