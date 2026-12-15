// Debug-only original single-stream probes. Release exports an inert Promise stub.
#include "vnc_media_probe_napi.h"
#include "vnc_media_probe_contract.h"
#include "vnc_software_probe.h"
#include "render/planar_software_probe.h"
#include "render/planar_gl_probe.h"
#include <new>
#include <string>
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
#include "vnc_media_probe_fixtures.h"
#include "vnc_software_probe_goldens.h"
#include "vnc_linear420_samples.h"
#include <openssl/sha.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <native_buffer/native_buffer.h>
#include <chrono>
#include <cstring>
#include <iomanip>
#include <sstream>
#include <vector>
#endif

namespace VncMediaProbeNapi {
namespace {
void Resolve(napi_env env,napi_deferred deferred,const char* text,size_t size) {
    napi_value value=nullptr;
    if(napi_create_string_utf8(env,text,size,&value)==napi_ok)
        (void)napi_resolve_deferred(env,deferred,value);
}
enum class ProbeMode {Platform,Software,OwnedPlanar,GlColor,PlatformSamples};
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
using namespace VncMediaProbe;
using Fixture=VncMediaProbeFixtures::Fixture;
uint64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
std::string quoted(const char* text) {
    std::string value="\"";
    if(text)for(size_t n=0;n<200&&text[n];++n) {
        const auto c=static_cast<unsigned char>(text[n]);
        if(c=='"'||c=='\\'){value+='\\';value+=static_cast<char>(c);}
        else if(c>=32&&c<127)value+=static_cast<char>(c);
        else value+='?';
    }
    return value+'"';
}
template<class T>void array(std::ostringstream& out,const std::vector<T>& values) {
    out<<'[';for(size_t n=0;n<values.size();++n){if(n)out<<',';out<<values[n];}out<<']';
}
struct Capability {
    OH_AVCapability* handle=nullptr;
    std::string name,mime;
    bool hardware=false,truncated=false,nameTruncated=false;
    int category=0,widthMin=0,widthMax=0,heightMin=0,heightMax=0;
    int profilesCode=-1,pixelsCode=-1,nativeFormatsCode=-1;
    std::vector<int32_t> profiles,pixels,nativeFormats;
    std::vector<std::vector<int32_t>> levels;
    std::vector<int> levelsCode;
};
Capability query(const char* mime,OH_AVCodecCategory category) {
    Capability c;c.mime=mime;c.category=category;
    c.handle=OH_AVCodec_GetCapabilityByCategory(mime,false,category);
    if(!c.handle)return c;
    c.hardware=OH_AVCapability_IsHardware(c.handle);
    const char* name=OH_AVCapability_GetName(c.handle);
    if(name)for(size_t n=0;n<200&&name[n];++n)c.name+=name[n];
    c.nameTruncated=name && c.name.size()==200 && name[200];
    c.truncated=c.nameTruncated;
    const int32_t* values=nullptr;uint32_t count=0;
    c.profilesCode=OH_AVCapability_GetSupportedProfiles(c.handle,&values,&count);
    if(c.profilesCode==AV_ERR_OK&&values) {
        c.truncated=c.truncated||count>32;c.profiles.assign(values,values+std::min<uint32_t>(32,count));
        for(auto profile:c.profiles) {
            values=nullptr;count=0;
            c.levelsCode.push_back(OH_AVCapability_GetSupportedLevelsForProfile(c.handle,profile,&values,&count));
            c.levels.emplace_back();
            if(c.levelsCode.back()==AV_ERR_OK&&values) {
                c.truncated=c.truncated||count>32;
                c.levels.back().assign(values,values+std::min<uint32_t>(32,count));
            }
        }
    }
    values=nullptr;count=0;c.pixelsCode=OH_AVCapability_GetVideoSupportedPixelFormats(c.handle,&values,&count);
    if(c.pixelsCode==AV_ERR_OK&&values){c.truncated=c.truncated||count>32;c.pixels.assign(values,values+std::min<uint32_t>(32,count));}
    const OH_NativeBuffer_Format* formats=nullptr;count=0;
    c.nativeFormatsCode=OH_AVCapability_GetVideoSupportedNativeBufferFormats(c.handle,&formats,&count);
    if(c.nativeFormatsCode==AV_ERR_OK&&formats) {
        c.truncated=c.truncated||count>32;
        for(uint32_t n=0;n<std::min<uint32_t>(32,count);++n)c.nativeFormats.push_back(static_cast<int>(formats[n]));
    }
    OH_AVRange width{},height{};
    if(OH_AVCapability_GetVideoWidthRange(c.handle,&width)==AV_ERR_OK){c.widthMin=width.minVal;c.widthMax=width.maxVal;}
    if(OH_AVCapability_GetVideoHeightRange(c.handle,&height)==AV_ERR_OK){c.heightMin=height.minVal;c.heightMax=height.maxVal;}
    return c;
}
struct Observation {
    const char* stage="NOT_STARTED";int code=0,stopCode=0,destroyCode=0,freeCode=0,unreferenceCode=0;
    bool created=false,configured=false,prepared=false,started=false,eosSent=false,readable=false;
    bool outputSeen=false,geometryOutsideDeclaration=false,expired=false;
    int inputPackets=0,outputBuffers=0,firstByte=-1;
    int width=0,height=0,stride=0,sliceHeight=0,pixelFormat=-1;
    int pictureWidth=0,pictureHeight=0;
    int cropTop=-1,cropBottom=-1,cropLeft=-1,cropRight=-1;
    int nativeWidth=0,nativeHeight=0,nativeStride=0,nativeFormat=-1;
    int64_t outputBytes=0,outputOffset=0,capacity=0,pts=0;
    uint32_t outputFlags=0;
    uint64_t elapsedMs=0,dataAtMs=0,cleanupMs=0;
    int codecDescriptorBits=0,nativeDescriptorBits=0;
    Chroma codecDescriptorChroma=Chroma::Unknown,nativeDescriptorChroma=Chroma::Unknown;
    bool descriptorConflict=false;
    Precision precision=Precision::Unknown;
    std::string samples;
};
std::string sampleOutput(const Fixture& fixture,const Observation& r,OH_AVBuffer* output,
                         const std::atomic<bool>& cancelled) {
    const VncSoftwareProbeGoldens::Golden* golden=nullptr;
    for(const auto& candidate:VncSoftwareProbeGoldens::kGoldens)
        if(!std::strcmp(candidate.id,fixture.id)&&!std::strcmp(candidate.encodedSha256,fixture.sha256))golden=&candidate;
    if(!golden)return "{\"error\":\"REFERENCE_BINDING_MISMATCH\",\"uniqueOriginalPixelsMatch\":false}";
    if(r.pictureWidth!=128||r.pictureHeight!=128)return "{\"error\":\"UNEXPECTED_PROBE_GEOMETRY\",\"uniqueOriginalPixelsMatch\":false}";
    const bool cropKnown=r.cropLeft>=0||r.cropTop>=0||r.cropRight>=0||r.cropBottom>=0;
    if(cropKnown&&(r.cropLeft!=0||r.cropTop!=0||r.cropRight!=127||r.cropBottom!=127))
        return "{\"error\":\"UNEXPECTED_PROBE_CROP\",\"uniqueOriginalPixelsMatch\":false}";
    VncBufferSamples::View view{OH_AVBuffer_GetAddr(output),r.capacity,r.outputOffset,r.outputBytes,
        r.pictureWidth,r.pictureHeight,r.stride,r.sliceHeight};
    std::ostringstream report;report<<std::boolalpha<<"{\"kind\":\"AVBUFFER_LINEAR_LAYOUT_HYPOTHESES\",\"candidates\":[";
    unsigned matches=0;const char* matched="";
    for(unsigned n=0;n<6;++n) {
        if(n)report<<',';
        const auto storage=static_cast<VncBufferSamples::Storage>(n);VncBufferSamples::Packed packed;
        std::string error,digest;bool valid=false;
        if(cancelled.load())error="CANCELLED";
        else valid=VncBufferSamples::pack(view,storage,packed,error);
        if(valid) {
            unsigned char hash[SHA256_DIGEST_LENGTH]{};
            if(!SHA256(packed.bytes.data(),packed.bytes.size(),hash)){valid=false;error="HASH_FAILED";}
            else {
                std::ostringstream text;text<<std::hex<<std::setfill('0');
                for(auto byte:hash)text<<std::setw(2)<<static_cast<unsigned>(byte);digest=text.str();
            }
        }
        const bool match=valid&&fixture.chroma==420&&packed.bits==static_cast<unsigned>(fixture.bits)&&
            packed.bytes.size()==golden->bytes&&digest==golden->decodedSha256;
        if(match){++matches;matched=VncBufferSamples::storageName(storage);}
        report<<"{\"storage\":"<<quoted(VncBufferSamples::storageName(storage))<<",\"valid\":"<<valid
              <<",\"error\":"<<quoted(error.c_str())<<",\"sha256\":"<<quoted(digest.c_str())
              <<",\"originalPixelsMatch\":"<<match<<",\"bits\":"<<packed.bits<<",\"bytes\":"<<packed.bytes.size()
              <<",\"readEndWithinOutput\":"<<packed.readEnd<<",\"minimum\":"<<packed.minimum<<",\"maximum\":"<<packed.maximum
              <<",\"lowTwoBitCounts\":";array(report,std::vector<uint64_t>(packed.lowTwoBits.begin(),packed.lowTwoBits.end()));report<<'}';
    }
    report<<"],\"matchingLayouts\":"<<matches<<",\"uniqueOriginalPixelsMatch\":"<<(matches==1)
          <<",\"matchedStorage\":"<<quoted(matches==1?matched:"")<<",\"referenceSha256\":"<<quoted(golden->decodedSha256)
          <<",\"nativeBufferMapped\":false,\"renderingVerified\":false}";return report.str();
}
struct OutputReturn {
    OH_AVCodec* codec;uint32_t index;int& result;bool held=true;
    void close(){if(held){held=false;result=OH_VideoDecoder_FreeOutputBuffer(codec,index);}}
    ~OutputReturn(){close();}
};
void outputDescription(OH_AVCodec* decoder,Observation& r) {
    OH_AVFormat* f=OH_VideoDecoder_GetOutputDescription(decoder);if(!f)return;
    r.pictureWidth=r.pictureHeight=0;
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_PIC_WIDTH,&r.pictureWidth);
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_PIC_HEIGHT,&r.pictureHeight);
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_WIDTH,&r.width);OH_AVFormat_GetIntValue(f,OH_MD_KEY_HEIGHT,&r.height);
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_PIXEL_FORMAT,&r.pixelFormat);OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_STRIDE,&r.stride);
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_SLICE_HEIGHT,&r.sliceHeight);
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_CROP_TOP,&r.cropTop);OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_CROP_BOTTOM,&r.cropBottom);
    OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_CROP_LEFT,&r.cropLeft);OH_AVFormat_GetIntValue(f,OH_MD_KEY_VIDEO_CROP_RIGHT,&r.cropRight);
    OH_AVFormat_Destroy(f);
}
Observation decode(const Fixture& fixture,const Capability& capability,const std::atomic<bool>& cancelled,bool samples) {
    Observation r;const auto start=nowMs();Budget budget(start);OH_AVCodec* codec=nullptr;
    const auto execute=[&] {
        if(cancelled.load()){r.stage="CANCELLED";return;}
        if(!capability.handle||capability.name.empty()){r.stage="NO_CAPABILITY";return;}
        if(capability.nameTruncated){r.stage="CAPABILITY_NAME_TOO_LONG";return;}
        r.geometryOutsideDeclaration=(capability.widthMin&&VncMediaProbeFixtures::kWidth<capability.widthMin)||
            (capability.widthMax&&VncMediaProbeFixtures::kWidth>capability.widthMax)||
            (capability.heightMin&&VncMediaProbeFixtures::kHeight<capability.heightMin)||
            (capability.heightMax&&VncMediaProbeFixtures::kHeight>capability.heightMax);
        r.stage="CREATE";codec=OH_VideoDecoder_CreateByName(capability.name.c_str());r.created=codec!=nullptr;
        if(!codec){r.code=-1;return;}
        if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
        OH_AVFormat* format=OH_AVFormat_Create();if(!format){r.code=-2;return;}
        const bool parameters=OH_AVFormat_SetIntValue(format,OH_MD_KEY_WIDTH,VncMediaProbeFixtures::kWidth)&&
            OH_AVFormat_SetIntValue(format,OH_MD_KEY_HEIGHT,VncMediaProbeFixtures::kHeight)&&
            OH_AVFormat_SetIntValue(format,OH_MD_KEY_ENABLE_SYNC_MODE,1);
        r.stage="CONFIGURE";r.code=parameters?OH_VideoDecoder_Configure(codec,format):AV_ERR_INVALID_VAL;
        OH_AVFormat_Destroy(format);r.configured=r.code==AV_ERR_OK;if(!r.configured)return;
        if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
        r.stage="PREPARE";r.code=OH_VideoDecoder_Prepare(codec);r.prepared=r.code==AV_ERR_OK;if(!r.prepared)return;
        if(cancelled.load()||budget.expired(nowMs())){r.stage="CANCELLED_OR_DEADLINE";return;}
        r.stage="START";r.code=OH_VideoDecoder_Start(codec);r.started=r.code==AV_ERR_OK;if(!r.started)return;
        unsigned iterations=0;
        while(!cancelled.load()&&!budget.expired(nowMs())&&++iterations<=4096) {
            if(r.inputPackets<2) {
                uint32_t index=0;const auto queried=OH_VideoDecoder_QueryInputBuffer(codec,&index,0);
                if(queried==AV_ERR_OK) {
                    r.stage="INPUT";OH_AVBuffer* input=OH_VideoDecoder_GetInputBuffer(codec,index);
                    if(!input){r.code=-3;return;}
                    OH_AVCodecBufferAttr attr{};
                    if(r.inputPackets==0) {
                        auto* bytes=OH_AVBuffer_GetAddr(input);const auto capacity=OH_AVBuffer_GetCapacity(input);
                        if(!bytes||fixture.size>65536||capacity<0||fixture.size>static_cast<size_t>(capacity)){r.code=-4;return;}
                        std::memcpy(bytes,fixture.bytes,fixture.size);attr.size=static_cast<int32_t>(fixture.size);
                        attr.flags=AVCODEC_BUFFER_FLAGS_SYNC_FRAME;
                    } else attr.flags=AVCODEC_BUFFER_FLAGS_EOS;
                    r.code=OH_AVBuffer_SetBufferAttr(input,&attr);if(r.code!=AV_ERR_OK)return;
                    r.code=OH_VideoDecoder_PushInputBuffer(codec,index);if(r.code!=AV_ERR_OK)return;
                    ++r.inputPackets;r.eosSent=r.inputPackets==2;
                } else if(queried!=AV_ERR_TRY_AGAIN_LATER){r.stage="QUERY_INPUT";r.code=queried;return;}
            }
            if(cancelled.load()||budget.expired(nowMs()))break;
            uint32_t index=0;r.stage="QUERY_OUTPUT";
            const auto queried=OH_VideoDecoder_QueryOutputBuffer(codec,&index,budget.queryWaitUs(nowMs()));
            if(queried==AV_ERR_STREAM_CHANGED){outputDescription(codec,r);continue;}
            if(queried==AV_ERR_TRY_AGAIN_LATER)continue;
            if(queried!=AV_ERR_OK){r.code=queried;return;}
            r.outputSeen=true;++r.outputBuffers;outputDescription(codec,r);
            OutputReturn outputReturn{codec,index,r.freeCode};
            OH_AVBuffer* output=OH_VideoDecoder_GetOutputBuffer(codec,index);OH_AVCodecBufferAttr attr{};
            bool eos=false;
            if(output&&OH_AVBuffer_GetBufferAttr(output,&attr)==AV_ERR_OK) {
                r.outputBytes=attr.size;r.outputOffset=attr.offset;r.pts=attr.pts;r.outputFlags=attr.flags;r.capacity=OH_AVBuffer_GetCapacity(output);
                eos=(attr.flags&AVCODEC_BUFFER_FLAGS_EOS)!=0;
                if(!cancelled.load() && !budget.expired(nowMs()) &&
                   !(attr.flags&AVCODEC_BUFFER_FLAGS_CODEC_DATA) && readableRange(attr.offset,attr.size,r.capacity)) {
                    auto* bytes=OH_AVBuffer_GetAddr(output);
                    if(bytes){r.firstByte=bytes[attr.offset];r.readable=true;r.dataAtMs=nowMs()-start;}
                }
                OH_NativeBuffer* native=OH_AVBuffer_GetNativeBuffer(output);
                if(native) {
                    OH_NativeBuffer_Config config{};OH_NativeBuffer_GetConfig(native,&config);
                    r.nativeWidth=config.width;r.nativeHeight=config.height;r.nativeStride=config.stride;r.nativeFormat=config.format;
                    r.unreferenceCode=OH_NativeBuffer_Unreference(native);
                }
                if(samples&&r.readable)r.samples=sampleOutput(fixture,r,output,cancelled);
            }
            outputReturn.close();
            if(r.freeCode!=AV_ERR_OK){r.code=r.freeCode;r.stage="RETURN_OUTPUT";return;}
            if(r.unreferenceCode!=0){r.code=r.unreferenceCode;r.stage="RETURN_NATIVE_BUFFER";return;}
            if(r.readable){r.stage="READABLE_OUTPUT_FORMAT_UNVERIFIED";return;}
            if(eos){r.stage="EOS_WITHOUT_READABLE_PIXELS";return;}
        }
        r.stage=cancelled.load()?"CANCELLED":"DEADLINE_OR_ITERATION_LIMIT";
    };
    try {execute();} catch(...) {
        // A native allocation failure still retires the codec on its owning worker.
        r.stage="NATIVE_EXCEPTION";r.code=-5;
    }
    const auto cleanup=nowMs();
    if(codec) {
        if(r.started)r.stopCode=OH_VideoDecoder_Stop(codec);
        r.destroyCode=OH_VideoDecoder_Destroy(codec);
    }
    r.cleanupMs=nowMs()-cleanup;r.elapsedMs=nowMs()-start;r.expired=budget.expired(nowMs());
    switch(r.pixelFormat) {
        case AV_PIXEL_FORMAT_YUVI420:case AV_PIXEL_FORMAT_NV12:case AV_PIXEL_FORMAT_NV21:
            r.codecDescriptorBits=8;r.codecDescriptorChroma=Chroma::Yuv420;break;
        case AV_PIXEL_FORMAT_RGBA:r.codecDescriptorBits=8;r.codecDescriptorChroma=Chroma::Rgb;break;
        case AV_PIXEL_FORMAT_RGBA1010102:r.codecDescriptorBits=10;r.codecDescriptorChroma=Chroma::Rgb;break;
        default:break;
    }
    switch(r.nativeFormat) {
        case NATIVEBUFFER_PIXEL_FMT_YCBCR_420_SP:case NATIVEBUFFER_PIXEL_FMT_YCRCB_420_SP:
        case NATIVEBUFFER_PIXEL_FMT_YCBCR_420_P:case NATIVEBUFFER_PIXEL_FMT_YCRCB_420_P:
            r.nativeDescriptorBits=8;r.nativeDescriptorChroma=Chroma::Yuv420;break;
        case NATIVEBUFFER_PIXEL_FMT_YCBCR_P010:case NATIVEBUFFER_PIXEL_FMT_YCRCB_P010:
            r.nativeDescriptorBits=10;r.nativeDescriptorChroma=Chroma::Yuv420;break;
        case NATIVEBUFFER_PIXEL_FMT_RGBA_8888:case NATIVEBUFFER_PIXEL_FMT_BGRA_8888:
            r.nativeDescriptorBits=8;r.nativeDescriptorChroma=Chroma::Rgb;break;
        case NATIVEBUFFER_PIXEL_FMT_RGBA_1010102:r.nativeDescriptorBits=10;r.nativeDescriptorChroma=Chroma::Rgb;break;
        default:break;
    }
    r.descriptorConflict=descriptorsConflict(r.codecDescriptorBits,r.codecDescriptorChroma,
                                           r.nativeDescriptorBits,r.nativeDescriptorChroma);
    r.precision=assessOutputDescriptors(fixture.bits,fixture.chroma==444?Chroma::Yuv444:Chroma::Yuv420,
        r.codecDescriptorBits,r.codecDescriptorChroma,r.nativeDescriptorBits,r.nativeDescriptorChroma);
    return r;
}
std::string run(const std::atomic<bool>& cancelled,bool samples=false) {
    std::vector<Capability> capabilities;
    for(const auto* mime:{OH_AVCODEC_MIMETYPE_VIDEO_AVC,OH_AVCODEC_MIMETYPE_VIDEO_HEVC})
        for(auto category:{HARDWARE,SOFTWARE}) {
            if(cancelled.load()){Capability c;c.mime=mime;c.category=category;capabilities.push_back(std::move(c));}
            else capabilities.push_back(query(mime,category));
        }
    std::ostringstream out;out<<std::boolalpha<<"{\"schema\":1,\"fixtureVersion\":\"v1\",\"mode\":"
        <<quoted(samples?"sync_default_buffer_samples":"sync_default_buffer")<<",\"capabilities\":[";
    for(size_t n=0;n<capabilities.size();++n) {
        const auto& c=capabilities[n];if(n)out<<',';
        out<<"{\"mime\":"<<quoted(c.mime.c_str())<<",\"category\":"<<c.category<<",\"available\":"<<(c.handle?"true":"false")
            <<",\"name\":"<<quoted(c.name.c_str())<<",\"declaredHardware\":"<<(c.hardware?"true":"false")
            <<",\"declarationTruncated\":"<<(c.truncated?"true":"false")<<",\"nameTruncated\":"<<c.nameTruncated<<",\"widthMin\":"<<c.widthMin<<",\"widthMax\":"<<c.widthMax
            <<",\"heightMin\":"<<c.heightMin<<",\"heightMax\":"<<c.heightMax<<",\"profileQueryCode\":"<<c.profilesCode<<",\"profiles\":";
        array(out,c.profiles);out<<",\"levels\":[";
        for(size_t p=0;p<c.levels.size();++p){if(p)out<<',';out<<"{\"code\":"<<c.levelsCode[p]<<",\"values\":";array(out,c.levels[p]);out<<'}';}
        out<<"],\"pixelQueryCode\":"<<c.pixelsCode<<",\"pixelFormats\":";array(out,c.pixels);
        out<<",\"nativeQueryCode\":"<<c.nativeFormatsCode<<",\"nativeFormats\":";array(out,c.nativeFormats);out<<'}';
    }
    out<<"],\"cases\":[";bool first=true;
    for(const auto& fixture:VncMediaProbeFixtures::kFixtures)for(size_t category=0;category<2;++category) {
        const size_t cap=(std::strcmp(fixture.codec,"h264")==0?0:2)+category;
        const auto r=decode(fixture,capabilities[cap],cancelled,samples);if(!first)out<<',';first=false;
        out<<"{\"fixture\":"<<quoted(fixture.id)<<",\"sha256\":"<<quoted(fixture.sha256)<<",\"inputBits\":"<<fixture.bits
            <<",\"inputChroma\":"<<fixture.chroma<<",\"inputProfileLabel\":"<<quoted(fixture.profile)<<",\"inputFfprobeLevel\":"<<fixture.level
            <<",\"capabilityIndex\":"<<cap<<",\"stage\":"<<quoted(r.stage)<<",\"code\":"<<r.code
            <<",\"created\":"<<r.created<<",\"configured\":"<<r.configured<<",\"prepared\":"<<r.prepared<<",\"started\":"<<r.started
            <<",\"inputPackets\":"<<r.inputPackets<<",\"eosSent\":"<<r.eosSent<<",\"outputBuffers\":"<<r.outputBuffers<<",\"outputSeen\":"<<r.outputSeen
            <<",\"readablePixels\":"<<r.readable<<",\"outputBytes\":"<<r.outputBytes<<",\"offset\":"<<r.outputOffset<<",\"capacity\":"<<r.capacity
            <<",\"firstSampleByte\":"<<r.firstByte<<",\"pts\":"<<r.pts<<",\"outputFlags\":"<<r.outputFlags<<",\"width\":"<<r.width<<",\"height\":"<<r.height
            <<",\"stride\":"<<r.stride<<",\"sliceHeight\":"<<r.sliceHeight<<",\"pixelFormat\":"<<r.pixelFormat
            <<",\"crop\":["<<r.cropLeft<<','<<r.cropTop<<','<<r.cropRight<<','<<r.cropBottom<<"]"
            <<",\"nativeWidth\":"<<r.nativeWidth<<",\"nativeHeight\":"<<r.nativeHeight<<",\"nativeStride\":"<<r.nativeStride<<",\"nativeFormat\":"<<r.nativeFormat
            <<",\"codecDescriptorBits\":"<<r.codecDescriptorBits<<",\"codecDescriptorChroma\":"<<static_cast<int>(r.codecDescriptorChroma)
            <<",\"nativeDescriptorBits\":"<<r.nativeDescriptorBits<<",\"nativeDescriptorChroma\":"<<static_cast<int>(r.nativeDescriptorChroma)
            <<",\"descriptorConflict\":"<<r.descriptorConflict
            <<",\"precisionAssessment\":"<<static_cast<int>(r.precision)<<",\"formatPreservationVerified\":false,\"renderingVerified\":false"
            <<",\"geometryOutsideDeclaration\":"<<r.geometryOutsideDeclaration<<",\"stopCode\":"<<r.stopCode<<",\"destroyCode\":"<<r.destroyCode
            <<",\"freeCode\":"<<r.freeCode<<",\"unreferenceCode\":"<<r.unreferenceCode<<",\"budgetExpired\":"<<r.expired
            <<",\"dataAtMs\":"<<r.dataAtMs<<",\"cleanupMs\":"<<r.cleanupMs<<",\"elapsedMs\":"<<r.elapsedMs;
        if(samples)out<<",\"pictureWidth\":"<<r.pictureWidth<<",\"pictureHeight\":"<<r.pictureHeight
                      <<",\"samples\":"<<(r.samples.empty()?"{\"error\":\"NO_READABLE_OUTPUT\",\"uniqueOriginalPixelsMatch\":false}":r.samples);
        out<<'}';
    }
    out<<"],\"productionCapabilityChanged\":false}";return out.str();
}

Admission admission;
struct Work {
    napi_async_work work=nullptr;napi_deferred deferred=nullptr;uint64_t token=0;
    ProbeMode mode=ProbeMode::Platform;
    std::atomic<bool> cancelled{false},closing{false};bool failed=false,hook=false;
    napi_async_cleanup_hook_handle cleanup=nullptr;
    std::string report;
};
// The async hook keeps the environment alive until its worker has retired the
// codec and Complete removes this handle. It never blocks the JS thread or
// destroys a decoder from the environment's cleanup thread.
void Closing(napi_async_cleanup_hook_handle,void* data){auto* w=static_cast<Work*>(data);w->closing=true;w->cancelled=true;}
void Execute(napi_env,void* data) {
    auto* w=static_cast<Work*>(data);
    struct Release {uint64_t token;~Release(){admission.release(token);}} release{w->token};
    try {w->report=w->mode==ProbeMode::GlColor?runPlanarGlColorProbe(w->cancelled):
            w->mode==ProbeMode::OwnedPlanar?runOwnedPlanarSoftwareProbe(w->cancelled):
            w->mode==ProbeMode::Software?runVncSoftwareFormatProbe(w->cancelled):run(w->cancelled,w->mode==ProbeMode::PlatformSamples);
        if(w->report.size()>kMaxReportBytes){w->report.clear();w->failed=true;}}
    catch(...){w->failed=true;}
}
void Complete(napi_env env,napi_status status,void* data) {
    auto* w=static_cast<Work*>(data);
    if(env&&!w->closing.load()) {
        if(status==napi_ok&&!w->failed)Resolve(env,w->deferred,w->report.data(),w->report.size());
        else {constexpr char error[]="{\"schema\":1,\"error\":\"E-VNC-MEDIA-PROBE-WORK\"}";Resolve(env,w->deferred,error,sizeof(error)-1);}
    }
    if(env)(void)napi_delete_async_work(env,w->work);
    admission.release(w->token);
    // No further env API use after removal: this may complete env teardown.
    if(w->hook)(void)napi_remove_async_cleanup_hook(w->cleanup);
    delete w;
}
#endif

napi_value QueueProbe(napi_env env,ProbeMode mode) {
    napi_value promise=nullptr;napi_deferred deferred=nullptr;
    if(napi_create_promise(env,&deferred,&promise)!=napi_ok)return nullptr;
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
    auto* w=new(std::nothrow) Work();
    if(!w){constexpr char e[]="{\"schema\":1,\"error\":\"E-VNC-MEDIA-PROBE-MEMORY\"}";Resolve(env,deferred,e,sizeof(e)-1);return promise;}
    w->mode=mode;w->deferred=deferred;w->token=admission.reserve();
    if(!w->token){delete w;constexpr char e[]="{\"schema\":1,\"error\":\"E-VNC-MEDIA-PROBE-BUSY\"}";Resolve(env,deferred,e,sizeof(e)-1);return promise;}
    napi_value resource=nullptr;
    w->hook=napi_add_async_cleanup_hook(env,Closing,w,&w->cleanup)==napi_ok;
    if(!w->hook||napi_create_string_utf8(env,"vncMediaProbe",NAPI_AUTO_LENGTH,&resource)!=napi_ok||
       napi_create_async_work(env,nullptr,resource,Execute,Complete,w,&w->work)!=napi_ok||
       napi_queue_async_work(env,w->work)!=napi_ok) {
        if(w->work)(void)napi_delete_async_work(env,w->work);
        constexpr char e[]="{\"schema\":1,\"error\":\"E-VNC-MEDIA-PROBE-QUEUE\"}";Resolve(env,deferred,e,sizeof(e)-1);
        admission.release(w->token);
        if(w->hook)(void)napi_remove_async_cleanup_hook(w->cleanup);
        delete w;
    }
#else
    (void)mode;
    constexpr char disabled[]="{\"schema\":1,\"error\":\"E-VNC-MEDIA-PROBE-DISABLED\"}";
    Resolve(env,deferred,disabled,sizeof(disabled)-1);
#endif
    return promise;
}
napi_value Probe(napi_env env,napi_callback_info){return QueueProbe(env,ProbeMode::Platform);}
napi_value SoftwareProbe(napi_env env,napi_callback_info){return QueueProbe(env,ProbeMode::Software);}
napi_value OwnedPlanarProbe(napi_env env,napi_callback_info){return QueueProbe(env,ProbeMode::OwnedPlanar);}
napi_value GlColorProbe(napi_env env,napi_callback_info){return QueueProbe(env,ProbeMode::GlColor);}
napi_value PlatformSamplesProbe(napi_env env,napi_callback_info){return QueueProbe(env,ProbeMode::PlatformSamples);}
} // namespace
void Init(napi_env env,napi_value exports) {
    napi_value function=nullptr;
    if(napi_create_function(env,"runVncMediaProbe",NAPI_AUTO_LENGTH,Probe,nullptr,&function)==napi_ok)
        (void)napi_set_named_property(env,exports,"runVncMediaProbe",function);
    if(napi_create_function(env,"runVncSoftwareProbe",NAPI_AUTO_LENGTH,SoftwareProbe,nullptr,&function)==napi_ok)
        (void)napi_set_named_property(env,exports,"runVncSoftwareProbe",function);
    if(napi_create_function(env,"runOwnedPlanarProbe",NAPI_AUTO_LENGTH,OwnedPlanarProbe,nullptr,&function)==napi_ok)
        (void)napi_set_named_property(env,exports,"runOwnedPlanarProbe",function);
    if(napi_create_function(env,"runPlanarGlColorProbe",NAPI_AUTO_LENGTH,GlColorProbe,nullptr,&function)==napi_ok)
        (void)napi_set_named_property(env,exports,"runPlanarGlColorProbe",function);
    if(napi_create_function(env,"runVncPlatformSamplesProbe",NAPI_AUTO_LENGTH,PlatformSamplesProbe,nullptr,&function)==napi_ok)
        (void)napi_set_named_property(env,exports,"runVncPlatformSamplesProbe",function);
}
} // namespace VncMediaProbeNapi
