#include "test_runner.h"
#include "vnc/vnc_media_probe_contract.h"
#include <thread>
#include <vector>
using namespace VncMediaProbe;

RDP_TEST_CASE(vnc_media_probe_output_range_checks_signed_and_exact_capacity_bounds) {
    RDP_ASSERT(readableRange(0,1,1));RDP_ASSERT(readableRange(7,9,16));
    RDP_ASSERT(readableRange(kMaxOutputBytes-1,1,kMaxOutputBytes));
    for(auto bad:std::vector<std::vector<int64_t>>{{-1,1,16},{0,-1,16},{0,0,16},{17,1,16},
        {7,10,16},{0,1,-1},{0,1,kMaxOutputBytes+1},{INT64_MAX,INT64_MAX,16}})
        RDP_ASSERT(!readableRange(bad[0],bad[1],bad[2]));
}
RDP_TEST_CASE(vnc_media_probe_uses_one_absolute_case_budget_for_all_queries) {
    Budget b(1000);RDP_ASSERT_EQ(b.queryWaitUs(1000),25000);RDP_ASSERT_EQ(b.queryWaitUs(2999),1000);
    RDP_ASSERT(b.expired(3000));RDP_ASSERT_EQ(b.queryWaitUs(3001),0);
    Budget saturated(UINT64_MAX-1);RDP_ASSERT_EQ(saturated.queryWaitUs(UINT64_MAX-1),1000);
    RDP_ASSERT(saturated.expired(UINT64_MAX));
}
RDP_TEST_CASE(vnc_media_probe_busy_and_delayed_completion_do_not_release_successor) {
    Admission admission;auto first=admission.reserve();RDP_ASSERT(first!=0);RDP_ASSERT_EQ(admission.reserve(),0U);
    RDP_ASSERT(admission.release(first));auto next=admission.reserve();RDP_ASSERT(next>first);
    RDP_ASSERT(!admission.release(first));RDP_ASSERT_EQ(admission.reserve(),0U);RDP_ASSERT(admission.release(next));
    RDP_ASSERT(!admission.release(0));
}
RDP_TEST_CASE(vnc_media_probe_concurrent_admission_has_one_owner) {
    Admission admission;std::atomic<unsigned> entered{0},inside{0},peak{0};std::atomic<bool> go{false};
    std::vector<std::thread> workers;
    for(int n=0;n<12;++n)workers.emplace_back([&]{
        while(!go.load())std::this_thread::yield();auto token=admission.reserve();
        if(!token)return;auto active=++inside;auto previous=peak.load();
        while(previous<active&&!peak.compare_exchange_weak(previous,active)){}
        ++entered;for(int i=0;i<20;++i)std::this_thread::yield();--inside;admission.release(token);
    });
    go=true;for(auto& worker:workers)worker.join();RDP_ASSERT(entered.load()>0);RDP_ASSERT_EQ(peak.load(),1U);
}
RDP_TEST_CASE(vnc_media_probe_detects_known_downconversion_without_promising_preservation) {
    RDP_ASSERT(assessPrecision(10,Chroma::Yuv444,8,Chroma::Yuv420)==Precision::KnownReduction);
    RDP_ASSERT(assessPrecision(8,Chroma::Yuv444,8,Chroma::Yuv420)==Precision::KnownReduction);
    RDP_ASSERT(assessPrecision(10,Chroma::Yuv420,8,Chroma::Rgb)==Precision::KnownReduction);
    RDP_ASSERT(assessPrecision(8,Chroma::Yuv420,8,Chroma::Yuv420)==Precision::NoDescriptorReductionKnown);
    RDP_ASSERT(assessPrecision(10,Chroma::Yuv444,0,Chroma::Unknown)==Precision::Unknown);
}
RDP_TEST_CASE(vnc_media_probe_keeps_conflicting_nv12_and_p010_descriptors_unknown) {
    RDP_ASSERT(descriptorsConflict(8,Chroma::Yuv420,10,Chroma::Yuv420));
    RDP_ASSERT(assessOutputDescriptors(10,Chroma::Yuv420,8,Chroma::Yuv420,10,Chroma::Yuv420)==Precision::Unknown);
    RDP_ASSERT(assessOutputDescriptors(10,Chroma::Yuv444,8,Chroma::Yuv420,10,Chroma::Yuv420)==Precision::Unknown);
    RDP_ASSERT(assessOutputDescriptors(10,Chroma::Yuv420,8,Chroma::Yuv420,8,Chroma::Yuv420)==Precision::KnownReduction);
    RDP_ASSERT(assessOutputDescriptors(10,Chroma::Yuv420,0,Chroma::Unknown,10,Chroma::Yuv420)==Precision::NoDescriptorReductionKnown);
    RDP_ASSERT(assessOutputDescriptors(8,Chroma::Yuv420,0,Chroma::Unknown,0,Chroma::Unknown)==Precision::Unknown);
    RDP_ASSERT(descriptorsConflict(8,Chroma::Rgb,8,Chroma::Yuv420));
}
