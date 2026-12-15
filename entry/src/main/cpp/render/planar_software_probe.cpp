#include "planar_software_probe.h"
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
#include "planar_software_decoder.h"
#include "vnc/vnc_media_probe_contract.h"
#include "vnc/vnc_media_probe_fixtures.h"
#include "vnc/vnc_software_probe_goldens.h"
#include <openssl/sha.h>
#include <chrono>
#include <iomanip>
#include <sstream>
namespace {
uint64_t nowMs(){return std::chrono::duration_cast<std::chrono::milliseconds>(
    std::chrono::steady_clock::now().time_since_epoch()).count();}
std::string quote(const std::string& text) {
    std::string out="\"";
    for(unsigned char value:text) {
        if(value=='"'||value=='\\')out+='\\';
        out+=value>=32&&value<127?static_cast<char>(value):'?';
        if(out.size()>400)break;
    }return out+'"';
}
std::string hash(const Render::PlanarVideoFrame& frame) {
    unsigned char bytes[SHA256_DIGEST_LENGTH]{};
    if(!SHA256(frame.data(),frame.size(),bytes))return {};
    std::ostringstream out;out<<std::hex<<std::setfill('0');
    for(auto byte:bytes)out<<std::setw(2)<<static_cast<unsigned>(byte);return out.str();
}
void memory(std::ostringstream& out,const Render::VideoMemoryStats& s) {
    out<<"{\"bytes\":"<<s.currentBytes<<",\"peakBytes\":"<<s.peakBytes<<",\"slots\":"<<s.currentSlots
       <<",\"peakSlots\":"<<s.peakSlots<<",\"maxBytes\":"<<s.maxBytes<<",\"maxSlots\":"<<s.maxSlots<<'}';
}
}
#endif
std::string runOwnedPlanarSoftwareProbe(const std::atomic<bool>& cancelled) {
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
    using namespace Render;
    std::ostringstream out;out<<std::boolalpha<<"{\"schema\":1,\"mode\":\"common_owned_planar_software\",\"cases\":[";
    for(unsigned n=0;n<8;++n) {
        if(n)out<<',';
        const auto start=nowMs();VncMediaProbe::Budget budget(start);
        const auto& fixture=VncMediaProbeFixtures::kFixtures[n];const auto& golden=VncSoftwareProbeGoldens::kGoldens[n];
        PlanarDecoderConfig c;c.identity={{1,1,1},1,1,1,1,1,1};c.outputFrames=1;
        c.format.codec=std::string(fixture.codec)=="h264"?CodecType::H264:CodecType::H265;
        c.format.width=128;c.format.height=128;c.format.bitDepth=fixture.bits;
        c.format.chroma=fixture.chroma==444?VncMedia::Chroma::Yuv444:VncMedia::Chroma::Yuv420;
        std::string error,stage="NOT_STARTED",digest;
        std::shared_ptr<PlanarSoftwareDecoder> decoder;
        std::shared_ptr<const PlanarVideoFrame> frame;
        PlanarDecoderMemory before,afterClose,afterRelease;
        bool match=false,aliveAfterClose=false,backpressure=false,ptsMatch=false,identityMatch=false;
        size_t bytes=0;PlanarVideoFormat actual;PlanarClock clock;std::array<VncMedia::PlaneLayout,3> planes{};
        std::array<uint64_t,4> lowBits{};
        const auto execute=[&] {
            if(cancelled.load()){stage="CANCELLED";return;}
            decoder=PlanarSoftwareDecoder::create(c,error);if(!decoder){stage="CREATE_FAILED";return;}
            c.clock.ticks=12345;
            auto submitted=decoder->push(fixture.bytes,fixture.size,c.identity,c.clock,true);
            if(submitted.status!=PlanarDecodeStatus::Accepted){stage="SUBMIT_FAILED";error=submitted.error;return;}
            for(unsigned attempt=0;attempt<4;++attempt) {
                if(cancelled.load()||budget.expired(nowMs())){decoder->cancel();stage="CANCELLED_OR_DEADLINE";return;}
                auto received=decoder->receive();
                if(received.status==PlanarDecodeStatus::NeedInput) {
                    if(decoder->finish().status!=PlanarDecodeStatus::Accepted){stage="EOS_FAILED";return;}
                    continue;
                }
                if(received.status!=PlanarDecodeStatus::Frame){stage="RECEIVE_FAILED";error=received.error;return;}
                frame=std::move(received.frame);actual=frame->format();clock=frame->clock();bytes=frame->size();planes=frame->planes();
                backpressure=decoder->receive().status==PlanarDecodeStatus::Backpressure;
                before=decoder->memory();decoder->close();afterClose=decoder->memory();
                digest=hash(*frame);if(digest.empty()){stage="HASH_FAILED";return;}
                match=digest==golden.decodedSha256&&bytes==golden.bytes;
                ptsMatch=frame->timestampKnown()&&clock.ticks==12345;identityMatch=frame->identity().matches(c.identity);
                aliveAfterClose=match&&afterClose.internalSurfaces.currentBytes==0&&afterClose.outputFrames.currentSlots==1;
                if(actual.bitDepth==10)for(size_t i=0;i+1<bytes;i+=2) {
                    const unsigned sample=static_cast<unsigned>(frame->data()[i])|(static_cast<unsigned>(frame->data()[i+1])<<8);
                    ++lowBits[sample&3];
                }
                frame.reset();afterRelease=decoder->memory();
                stage=!match?"REFERENCE_PIXELS_DIFFER":!ptsMatch||!identityMatch||!aliveAfterClose||!backpressure||
                    afterRelease.outputFrames.currentBytes?"OWNERSHIP_OR_CLOCK_CHECK_FAILED":"REFERENCE_PIXELS_MATCH";return;
            }
            stage="BOUNDED_ATTEMPTS_EXHAUSTED";
        };
        try{execute();}catch(...){stage="NATIVE_EXCEPTION";}
        frame.reset();if(decoder){decoder->close();afterRelease=decoder->memory();}decoder.reset();
        out<<"{\"fixture\":"<<quote(fixture.id)<<",\"stage\":"<<quote(stage)<<",\"error\":"<<quote(error)
           <<",\"sha256\":"<<quote(digest)<<",\"referenceSha256\":"<<quote(golden.decodedSha256)
           <<",\"referencePixelsMatch\":"<<match<<",\"bytes\":"<<bytes<<",\"width\":"<<actual.width
           <<",\"height\":"<<actual.height<<",\"bits\":"<<static_cast<unsigned>(actual.bitDepth)
           <<",\"profile\":"<<actual.profile<<",\"level\":"<<actual.level
           <<",\"chroma\":"<<static_cast<unsigned>(actual.chroma)<<",\"matrix\":"<<static_cast<unsigned>(actual.matrix)
           <<",\"range\":"<<static_cast<unsigned>(actual.range)<<",\"primaries\":"<<static_cast<unsigned>(actual.primaries)
           <<",\"transfer\":"<<static_cast<unsigned>(actual.transfer)<<",\"pts\":"<<clock.ticks
           <<",\"ptsMatches\":"<<ptsMatch<<",\"identityMatches\":"<<identityMatch<<",\"planes\":[";
        for(unsigned p=0;p<3;++p){if(p)out<<',';out<<"{\"offset\":"<<planes[p].offset<<",\"stride\":"<<planes[p].stride<<'}';}
        out<<"],\"lowTwoBitCounts\":[";
        for(unsigned p=0;p<4;++p){if(p)out<<',';out<<lowBits[p];}
        out<<"],\"backpressureBeforeReceive\":"<<backpressure<<",\"leaseValidAfterClose\":"<<aliveAfterClose
           <<",\"internalBeforeClose\":";memory(out,before.internalSurfaces);
        out<<",\"internalAfterClose\":";memory(out,afterClose.internalSurfaces);
        out<<",\"outputAfterClose\":";memory(out,afterClose.outputFrames);
        out<<",\"outputAfterLastRelease\":";memory(out,afterRelease.outputFrames);
        out<<",\"elapsedMs\":"<<nowMs()-start<<",\"budgetExpired\":"<<budget.expired(nowMs())<<'}';
    }
    out<<"],\"productionClassUsed\":true,\"protocolSelectionChanged\":false,\"renderingVerified\":false,"
          "\"hdrVerified\":false,\"entireProcessMemoryBounded\":false}";return out.str();
#else
    (void)cancelled;return "{\"schema\":1,\"error\":\"E-OWNED-PLANAR-PROBE-DISABLED\"}";
#endif
}
