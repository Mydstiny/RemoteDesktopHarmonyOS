#include "vnc_software_probe.h"
#include "vnc_media_probe_contract.h"
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE) && defined(USE_FFMPEG_SOFTWARE_DECODER)
#include "vnc_media_probe_fixtures.h"
#include "vnc_software_probe_goldens.h"
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
}
#include <openssl/sha.h>
#include <array>
#include <chrono>
#include <cstring>
#include <iomanip>
#include <sstream>
#include <vector>

namespace {
using namespace VncMediaProbe;
uint64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
std::string quoted(const char* text) {
    std::string value="\"";
    if(text)for(size_t n=0;n<200&&text[n];++n) {
        const auto c=static_cast<unsigned char>(text[n]);
        if(c=='"'||c=='\\'){value+='\\';value+=static_cast<char>(c);}
        else if(c>=32&&c<127)value+=static_cast<char>(c);else value+='?';
    }
    return value+'"';
}
bool sha256(const std::vector<uint8_t>& bytes,std::string& hash) {
    hash.clear();unsigned char digest[SHA256_DIGEST_LENGTH]{};
    if(!SHA256(bytes.data(),bytes.size(),digest))return false;
    std::ostringstream out;out<<std::hex<<std::setfill('0');
    for(auto value:digest)out<<std::setw(2)<<static_cast<unsigned>(value);
    hash=out.str();return true;
}
struct Owner {
    AVCodecContext* context=nullptr;AVPacket* packet=nullptr;AVFrame* frame=nullptr;
    ~Owner(){av_frame_free(&frame);av_packet_free(&packet);avcodec_free_context(&context);}
};
struct Plane {
    int rows=0,rowBytes=0,stride=0;size_t span=0,bufferSize=0;
};
struct Result {
    const char* stage="NOT_STARTED";int code=0,width=0,height=0,bits=0,chroma=0,profile=-1,level=-1;
    int matrix=-1,range=-1,primaries=-1,transfer=-1;
    std::string decoder,format,hash;
    bool opened=false,output=false,planesValid=false,matchesGolden=false,expired=false;
    std::array<Plane,3> planes{};std::array<uint64_t,4> lowTwoBits{};
    size_t bytes=0;uint64_t elapsedMs=0,dataAtMs=0;
};
bool describePlanes(AVFrame* frame,Result& result) {
    const auto format=static_cast<AVPixelFormat>(frame->format);
    switch(format) {
        case AV_PIX_FMT_YUV420P:result.bits=8;result.chroma=420;break;
        case AV_PIX_FMT_YUV444P:result.bits=8;result.chroma=444;break;
        case AV_PIX_FMT_YUV420P10LE:result.bits=10;result.chroma=420;break;
        case AV_PIX_FMT_YUV444P10LE:result.bits=10;result.chroma=444;break;
        default:return false;
    }
    for(int index=0;index<3;++index) {
        auto& p=result.planes[index];const int divide=index&&result.chroma==420?2:1;
        p.rows=(frame->height+divide-1)/divide;
        p.rowBytes=((frame->width+divide-1)/divide)*(result.bits==10?2:1);p.stride=frame->linesize[index];
        if(!frame->data[index]||p.rows<=0||p.rowBytes<=0||p.stride<p.rowBytes)return false;
        p.span=static_cast<size_t>(p.rows-1)*p.stride+p.rowBytes;
        AVBufferRef* buffer=av_frame_get_plane_buffer(frame,index);
        if(!buffer||!buffer->data||buffer->size>static_cast<size_t>(kMaxOutputBytes))return false;
        p.bufferSize=buffer->size;
        const auto base=reinterpret_cast<uintptr_t>(buffer->data),data=reinterpret_cast<uintptr_t>(frame->data[index]);
        if(data<base||data-base>buffer->size||p.span>buffer->size-(data-base))return false;
    }
    return true;
}
Result decode(const VncMediaProbeFixtures::Fixture& fixture,const VncSoftwareProbeGoldens::Golden& golden,
              const std::atomic<bool>& cancelled) {
    Result r;const auto start=nowMs();Budget budget(start);
    {
        Owner owner;
        const auto execute=[&] {
            if(cancelled.load()){r.stage="CANCELLED";return;}
            if(std::strcmp(fixture.id,golden.id)||std::strcmp(fixture.sha256,golden.encodedSha256)) {
                r.stage="REFERENCE_BINDING_MISMATCH";return;
            }
            const auto id=std::strcmp(fixture.codec,"h264")==0?AV_CODEC_ID_H264:AV_CODEC_ID_HEVC;
            const AVCodec* decoder=avcodec_find_decoder(id);
            if(!decoder){r.stage="NO_SOFTWARE_DECODER";return;}
            r.decoder=decoder->name?decoder->name:"unknown";r.stage="ALLOCATE";
            owner.context=avcodec_alloc_context3(decoder);owner.frame=av_frame_alloc();owner.packet=av_packet_alloc();
            if(!owner.context||!owner.frame||!owner.packet){r.code=AVERROR(ENOMEM);return;}
            // This is a fixed 128x128 probe, not an untrusted production decoder.
            owner.context->max_pixels=128*128;owner.context->thread_count=1;
            r.stage="OPEN";r.code=avcodec_open2(owner.context,decoder,nullptr);r.opened=r.code>=0;if(!r.opened)return;
            if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
            r.stage="PACKET";
            if(!fixture.size||fixture.size>65536){r.code=AVERROR(EINVAL);return;}
            r.code=av_new_packet(owner.packet,static_cast<int>(fixture.size));if(r.code<0)return;
            std::memcpy(owner.packet->data,fixture.bytes,fixture.size);owner.packet->flags=AV_PKT_FLAG_KEY;
            r.stage="SEND";r.code=avcodec_send_packet(owner.context,owner.packet);if(r.code<0)return;
            bool eos=false;
            for(int attempts=0;attempts<4;++attempts) {
                if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
                r.stage="RECEIVE";r.code=avcodec_receive_frame(owner.context,owner.frame);
                if(r.code==AVERROR(EAGAIN)&&!eos) {
                    r.stage="SEND_EOS";r.code=avcodec_send_packet(owner.context,nullptr);eos=true;
                    if(r.code<0)return;continue;
                }
                if(r.code<0)return;
                r.output=true;auto* frame=owner.frame;r.width=frame->width;r.height=frame->height;
                r.profile=owner.context->profile;r.level=owner.context->level;
                const char* name=av_get_pix_fmt_name(static_cast<AVPixelFormat>(frame->format));r.format=name?name:"unknown";
                r.matrix=frame->colorspace;r.range=frame->color_range;r.primaries=frame->color_primaries;r.transfer=frame->color_trc;
                if(r.width!=128||r.height!=128){r.stage="UNEXPECTED_GEOMETRY";return;}
                r.planesValid=describePlanes(frame,r);if(!r.planesValid){r.stage="INVALID_OR_UNHANDLED_PLANES";return;}
                const auto format=static_cast<AVPixelFormat>(frame->format);
                const int size=av_image_get_buffer_size(format,r.width,r.height,1);
                if(size<=0||size>kMaxOutputBytes){r.stage="OUTPUT_SIZE";return;}
                std::vector<uint8_t> packed(static_cast<size_t>(size));
                r.stage="PACK_PLANES";r.code=av_image_copy_to_buffer(packed.data(),size,frame->data,frame->linesize,
                    format,r.width,r.height,1);if(r.code!=size)return;
                if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
                r.bytes=packed.size();
                if(!sha256(packed,r.hash)){r.stage="HASH_FAILED";r.code=AVERROR(EIO);return;}
                if(r.bits==10)for(size_t n=0;n+1<packed.size();n+=2) {
                    const unsigned sample=static_cast<unsigned>(packed[n])|(static_cast<unsigned>(packed[n+1])<<8);
                    if(sample>1023){r.stage="TEN_BIT_SAMPLE_OUT_OF_RANGE";return;}
                    ++r.lowTwoBits[sample&3];
                }
                r.dataAtMs=nowMs()-start;
                if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
                r.matchesGolden=r.bits==fixture.bits&&r.chroma==fixture.chroma&&r.bytes==golden.bytes&&r.hash==golden.decodedSha256;
                r.code=0;r.stage=r.matchesGolden?"REFERENCE_PIXELS_MATCH":"REFERENCE_PIXELS_DIFFER";return;
            }
            r.stage="NO_OUTPUT_WITHIN_BOUNDED_ATTEMPTS";
        };
        try{execute();}catch(...){r.stage="NATIVE_EXCEPTION";r.code=AVERROR(ENOMEM);}
    } // Frame/packet/context are retired on this worker, before admission ends.
    r.elapsedMs=nowMs()-start;r.expired=budget.expired(nowMs());return r;
}
}
#endif

std::string runVncSoftwareFormatProbe(const std::atomic<bool>& cancelled) {
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE) && defined(USE_FFMPEG_SOFTWARE_DECODER)
    static_assert(sizeof(VncSoftwareProbeGoldens::kGoldens)/sizeof(VncSoftwareProbeGoldens::kGoldens[0])==
        sizeof(VncMediaProbeFixtures::kFixtures)/sizeof(VncMediaProbeFixtures::kFixtures[0]),"reference count");
    std::ostringstream out;out<<std::boolalpha<<"{\"schema\":1,\"fixtureVersion\":\"v1\",\"mode\":\"ffmpeg_native_software\",\"ffmpegVersion\":"
        <<quoted(av_version_info())<<",\"avcodecVersion\":"<<avcodec_version()<<",\"license\":"<<quoted(avcodec_license())
        <<",\"goldenManifestSha256\":"<<quoted(VncSoftwareProbeGoldens::kManifestSha256)<<",\"cases\":[";
    for(size_t n=0;n<sizeof(VncMediaProbeFixtures::kFixtures)/sizeof(VncMediaProbeFixtures::kFixtures[0]);++n) {
        const auto& fixture=VncMediaProbeFixtures::kFixtures[n];const auto& golden=VncSoftwareProbeGoldens::kGoldens[n];
        const auto r=decode(fixture,golden,cancelled);if(n)out<<',';
        out<<"{\"fixture\":"<<quoted(fixture.id)<<",\"encodedSha256\":"<<quoted(fixture.sha256)
            <<",\"referenceSha256\":"<<quoted(golden.decodedSha256)<<",\"decoder\":"<<quoted(r.decoder.c_str())
            <<",\"stage\":"<<quoted(r.stage)<<",\"code\":"<<r.code<<",\"opened\":"<<r.opened<<",\"outputSeen\":"<<r.output
            <<",\"format\":"<<quoted(r.format.c_str())<<",\"width\":"<<r.width<<",\"height\":"<<r.height<<",\"bits\":"<<r.bits
            <<",\"chroma\":"<<r.chroma<<",\"profile\":"<<r.profile<<",\"level\":"<<r.level<<",\"matrix\":"<<r.matrix
            <<",\"range\":"<<r.range<<",\"primaries\":"<<r.primaries<<",\"transfer\":"<<r.transfer<<",\"planesValidated\":"<<r.planesValid
            <<",\"planes\":[";
        for(size_t p=0;p<3;++p){if(p)out<<',';const auto& plane=r.planes[p];out<<"{\"rows\":"<<plane.rows<<",\"rowBytes\":"<<plane.rowBytes
            <<",\"stride\":"<<plane.stride<<",\"span\":"<<plane.span<<",\"bufferBytes\":"<<plane.bufferSize<<'}';}
        out<<"],\"bytes\":"<<r.bytes<<",\"sha256\":"<<quoted(r.hash.c_str())<<",\"lowTwoBitCounts\":[";
        for(size_t p=0;p<4;++p){if(p)out<<',';out<<r.lowTwoBits[p];}
        out<<"],\"referencePixelsMatch\":"<<r.matchesGolden<<",\"dataAtMs\":"<<r.dataAtMs<<",\"elapsedMs\":"<<r.elapsedMs
            <<",\"budgetExpired\":"<<r.expired<<",\"renderingVerified\":false}";
    }
    out<<"],\"productionCapabilityChanged\":false,\"productionDecoderAccepted\":false,\"hdrVerified\":false}";return out.str();
#else
    (void)cancelled;return "{\"schema\":1,\"error\":\"E-VNC-SOFTWARE-PROBE-DISABLED\"}";
#endif
}
