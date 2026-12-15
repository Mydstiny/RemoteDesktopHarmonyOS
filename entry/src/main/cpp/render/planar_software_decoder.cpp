#include "planar_software_decoder.h"
#include <cstring>
#include <limits>
#include <new>
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/mem.h>
}
#endif

namespace Render {
namespace {
PlanarDecodeResult result(PlanarDecodeStatus status,const char* error="",int nativeCode=0,bool consumed=false) {
    PlanarDecodeResult value;value.status=status;value.error=error;value.nativeCode=nativeCode;
    value.inputConsumed=consumed;return value;
}
PlanarPixelLayout layoutFor(const PlanarVideoFormat& f) {
    if(f.chroma==VncMedia::Chroma::Yuv444)
        return f.bitDepth==10?PlanarPixelLayout::I44410Le:PlanarPixelLayout::I4448;
    return f.bitDepth==10?PlanarPixelLayout::I42010Le:PlanarPixelLayout::I4208;
}
const char* decoderName(CodecType codec) {
    return codec==CodecType::H264?"h264":codec==CodecType::H265?"hevc":nullptr;
}
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
AVPixelFormat pixelFormatFor(const PlanarVideoFormat& f) {
    if(f.chroma==VncMedia::Chroma::Yuv444)
        return f.bitDepth==10?AV_PIX_FMT_YUV444P10LE:AV_PIX_FMT_YUV444P;
    return f.bitDepth==10?AV_PIX_FMT_YUV420P10LE:AV_PIX_FMT_YUV420P;
}
// FFmpeg offers only the deprecated full-range (J) variant for 8-bit streams
// whose VUI signals full range. Its planes match the limited-range layout;
// the frame's color_range carries the difference to the converter.
AVPixelFormat fullRangeVariant(AVPixelFormat format) {
    return format==AV_PIX_FMT_YUV420P?AV_PIX_FMT_YUVJ420P:format==AV_PIX_FMT_YUV444P?AV_PIX_FMT_YUVJ444P:AV_PIX_FMT_NONE;
}
bool acceptsPixelFormat(const PlanarVideoFormat& f,int format) {
    const auto expected=pixelFormatFor(f);
    return format==expected||(format!=AV_PIX_FMT_NONE&&format==fullRangeVariant(expected));
}
// Released decoder surfaces kept for the next picture. A fresh zeroed
// multi-megabyte surface per picture costs page faults and a full clear.
// Shared with every live surface, so it outlives the codec context; FFmpeg
// frame threads release surfaces from their own threads.
class SurfacePool {
public:
    ~SurfacePool(){for(auto* bytes:spare_)av_free(bytes);}
    uint8_t* take(size_t size) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if(size==size_&&!spare_.empty()){auto* bytes=spare_.back();spare_.pop_back();return bytes;}
        }
        return static_cast<uint8_t*>(av_mallocz(size));
    }
    void keep(uint8_t* bytes,size_t size) {
        std::unique_lock<std::mutex> lock(mutex_);
        if(size!=size_) {
            for(auto* old:spare_)av_free(old);
            spare_.clear();size_=size;
        }
        if(spare_.size()<kSpare) {
            try{spare_.push_back(bytes);return;}catch(const std::bad_alloc&){}
        }
        lock.unlock();av_free(bytes);
    }
private:
    static constexpr size_t kSpare=4;
    std::mutex mutex_;
    std::vector<uint8_t*> spare_;
    size_t size_=0;
};
struct SurfaceAllocation {
    std::unique_ptr<VideoMemoryReservation> reservation;
    std::shared_ptr<SurfacePool> pool;
    size_t size=0;
};
void freeSurface(void* opaque,uint8_t* bytes) {
    auto* allocation=static_cast<SurfaceAllocation*>(opaque);
    allocation->pool->keep(bytes,allocation->size);delete allocation;
}
#endif
}
struct PlanarSoftwareDecoder::Impl {
    const PlanarDecoderConfig config;
    const PlanarPixelLayout layout;
    const PlanarImageGeometry geometry;
    VideoMemoryBudget internal,output;
    mutable std::mutex mutex;
    std::atomic<bool> cancelled{false},surfaceRejected{false};
    bool awaitDrain=false,ending=false,ended=false,failed=false,needRandomAccess=true,announcedRandomAccess=false;
    unsigned outputsSinceInput=0;
    int64_t startupPts = -1;
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    std::shared_ptr<SurfacePool> surfaces=std::make_shared<SurfacePool>();
    AVCodecContext* context=nullptr;AVFrame* frame=nullptr;AVPacket* packet=nullptr;
#endif
    Impl(PlanarDecoderConfig c,PlanarImageGeometry g):config(c),layout(layoutFor(c.format)),geometry(g),
        internal(c.internalBytes,c.internalSurfaces),output(c.outputBytes,c.outputFrames) {}
    ~Impl(){retire();}
    void retire() {
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
        av_frame_free(&frame);av_packet_free(&packet);avcodec_free_context(&context);
#endif
    }
    PlanarDecodeResult fatal(const char* reason,int code,bool consumed=false) {
        failed=true;retire();return result(PlanarDecodeStatus::NeedsRebuild,reason,code,consumed);
    }
    PlanarDecodeResult guard() const {
        if(ended)return result(PlanarDecodeStatus::End);
        if(failed)return result(PlanarDecodeStatus::NeedsRebuild,"E-MEDIA-DECODE-NEEDS-REBUILD");
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
        if(!context)return result(PlanarDecodeStatus::Closed,"E-MEDIA-DECODE-CLOSED");
#else
        return result(PlanarDecodeStatus::BackendMissing,"E-MEDIA-DECODE-BACKEND-MISSING");
#endif
        if(cancelled.load())return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED");
        return result(PlanarDecodeStatus::Accepted);
    }
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    static AVPixelFormat chooseFormat(AVCodecContext* context,const AVPixelFormat* formats) {
        auto* self=static_cast<Impl*>(context->opaque);
        if(!self||self->cancelled.load())return AV_PIX_FMT_NONE;
        const auto expected=pixelFormatFor(self->config.format);
        for(unsigned n=0;n<64&&formats[n]!=AV_PIX_FMT_NONE;++n)if(formats[n]==expected)return expected;
        for(unsigned n=0;n<64&&formats[n]!=AV_PIX_FMT_NONE;++n)
            if(acceptsPixelFormat(self->config.format,formats[n]))return formats[n];
        return AV_PIX_FMT_NONE;
    }
    static int allocateSurface(AVCodecContext* context,AVFrame* frame,int) noexcept {
        try {
            auto* self=static_cast<Impl*>(context->opaque);
            if(!self||self->cancelled.load())return AVERROR_EXIT;
            const auto reject=[&]{self->surfaceRejected=true;return AVERROR(ENOMEM);};
            if(!acceptsPixelFormat(self->config.format,frame->format)||frame->width<=0||frame->height<=0||
               frame->width>self->config.format.width+128||frame->height>self->config.format.height+128||
               frame->width>8192||frame->height>8192)return reject();
            int width=frame->width,height=frame->height;
            int alignment[AV_NUM_DATA_POINTERS]{};
            avcodec_align_dimensions2(context,&width,&height,alignment);
            if(width<=0||height<=0||width>8320||height>8320)return reject();
            int lines[4]{};ptrdiff_t wideLines[4]{};size_t sizes[4]{};
            const auto format=static_cast<AVPixelFormat>(frame->format);
            if(av_image_fill_linesizes(lines,format,width)<0)return reject();
            size_t total=AV_INPUT_BUFFER_PADDING_SIZE;
            for(unsigned p=0;p<4;++p) {
                const int align=alignment[p]>0?alignment[p]:32;
                if(align>4096||lines[p]<0||lines[p]>65536)return reject();
                lines[p]=(lines[p]+align-1)/align*align;wideLines[p]=lines[p];
            }
            if(av_image_fill_plane_sizes(sizes,format,height,wideLines)<0)return reject();
            for(size_t size:sizes) {
                if(size>VncMedia::kMaxRawFrameBytes-total)return reject();total+=size;
            }
            for(auto* buffer:frame->buf)if(buffer)return reject();
            auto reservation=self->internal.reserve(total);
            if(!reservation)return reject();
            auto allocation=std::unique_ptr<SurfaceAllocation>(
                new(std::nothrow) SurfaceAllocation{std::move(reservation),self->surfaces,total});
            if(!allocation)return reject();
            auto* bytes=self->surfaces->take(total);if(!bytes)return reject();
            AVBufferRef* reference=av_buffer_create(bytes,total,freeSurface,allocation.get(),0);
            if(!reference){av_free(bytes);return reject();}
            allocation.release();frame->buf[0]=reference;size_t offset=0;
            for(unsigned p=0;p<4;++p) {
                frame->data[p]=sizes[p]?bytes+offset:nullptr;frame->linesize[p]=lines[p];offset+=sizes[p];
            }
            frame->extended_data=frame->data;return 0;
        }catch(...){return AVERROR(ENOMEM);}
    }
    PlanarVideoFormat actualFormat() const {
        auto format=config.format;
        format.width=frame->width;format.height=frame->height;
        format.profile=context->profile>=0?static_cast<uint32_t>(context->profile):0;
        format.level=context->level>=0?static_cast<uint32_t>(context->level):0;
        switch(frame->colorspace) {
            case AVCOL_SPC_BT709:format.matrix=VncMedia::ColorMatrix::Bt709;break;
            case AVCOL_SPC_BT470BG:case AVCOL_SPC_SMPTE170M:format.matrix=VncMedia::ColorMatrix::Bt601;break;
            case AVCOL_SPC_BT2020_NCL:format.matrix=VncMedia::ColorMatrix::Bt2020;break;
            default:format.matrix=VncMedia::ColorMatrix::Unknown;break;
        }
        format.range=frame->color_range==AVCOL_RANGE_MPEG?VncMedia::ColorRange::Limited:
            frame->color_range==AVCOL_RANGE_JPEG?VncMedia::ColorRange::Full:VncMedia::ColorRange::Unknown;
        format.primaries=frame->color_primaries==AVCOL_PRI_BT709?VncMedia::Primaries::Bt709:
            frame->color_primaries==AVCOL_PRI_BT2020?VncMedia::Primaries::Bt2020:
            frame->color_primaries==AVCOL_PRI_SMPTE432?VncMedia::Primaries::DisplayP3:VncMedia::Primaries::Unknown;
        switch(frame->color_trc) {
            case AVCOL_TRC_BT709:format.transfer=VncMedia::Transfer::Bt709;break;
            case AVCOL_TRC_IEC61966_2_1:format.transfer=VncMedia::Transfer::Srgb;break;
            case AVCOL_TRC_SMPTE2084:format.transfer=VncMedia::Transfer::Pq;break;
            case AVCOL_TRC_ARIB_STD_B67:format.transfer=VncMedia::Transfer::Hlg;break;
            default:format.transfer=VncMedia::Transfer::Unknown;break;
        }
        return format;
    }
#endif
};
PlanarSoftwareDecoder::PlanarSoftwareDecoder(std::unique_ptr<Impl> impl):impl_(std::move(impl)) {}
PlanarSoftwareDecoder::~PlanarSoftwareDecoder(){close();}
bool PlanarSoftwareDecoder::available(CodecType codec) {
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    const auto* name=decoderName(codec);const auto* decoder=name?avcodec_find_decoder_by_name(name):nullptr;
    return decoder&&!(decoder->capabilities&AV_CODEC_CAP_HARDWARE)&&(decoder->capabilities&AV_CODEC_CAP_DR1);
#else
    (void)codec;return false;
#endif
}
std::shared_ptr<PlanarSoftwareDecoder> PlanarSoftwareDecoder::create(PlanarDecoderConfig config,std::string& error) {
    error.clear();PlanarImageGeometry geometry;
    if(!config.identity.valid()||!config.clock.valid()||!decoderName(config.format.codec)||
       (config.format.bitDepth!=8&&config.format.bitDepth!=10)||
       (config.format.chroma!=VncMedia::Chroma::Yuv420&&config.format.chroma!=VncMedia::Chroma::Yuv444)||
       (config.startupMode!=PlanarStartupMode::CodecKeyFrame&&
        (config.startupMode!=PlanarStartupMode::H264NonIdrIntra||config.format.codec!=CodecType::H264))||
       !config.maxPixels||config.maxPixels>8U*1024U*1024U||config.format.width<=0||config.format.height<=0||
       static_cast<uint64_t>(config.format.width)*config.format.height>config.maxPixels||
       !config.maxPacketBytes||config.maxPacketBytes>8U*1024U*1024U||
       !config.internalBytes||config.internalBytes>192U*1024U*1024U||!config.internalSurfaces||config.internalSurfaces>32||
       !config.outputBytes||config.outputBytes>128U*1024U*1024U||!config.outputFrames||config.outputFrames>16||
       config.threadCount<1||config.threadCount>8) {
        error="E-MEDIA-DECODE-CONFIG";return {};
    }
    if(!describePlanarImage(config.format,layoutFor(config.format),geometry,error))return {};
    if(geometry.bytes>config.outputBytes){error="E-MEDIA-DECODE-OUTPUT-BUDGET";return {};}
    if(!available(config.format.codec)){error="E-MEDIA-DECODE-BACKEND-MISSING";return {};}
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    try {
        auto impl=std::unique_ptr<Impl>(new Impl(config,geometry));
        const AVCodec* decoder=avcodec_find_decoder_by_name(decoderName(config.format.codec));
        impl->context=avcodec_alloc_context3(decoder);impl->frame=av_frame_alloc();impl->packet=av_packet_alloc();
        if(!impl->context||!impl->frame||!impl->packet){error="E-MEDIA-DECODE-ALLOCATE";return {};}
        auto* context=impl->context;context->opaque=impl.get();context->get_buffer2=Impl::allocateSurface;
        context->get_format=Impl::chooseFormat;context->max_pixels=static_cast<int64_t>(config.maxPixels);
        context->thread_count=config.threadCount;
        context->thread_type=config.frameThreads?FF_THREAD_FRAME:FF_THREAD_SLICE;
        context->err_recognition=config.concealLoss?AV_EF_BUFFER:AV_EF_BITSTREAM|AV_EF_BUFFER|AV_EF_EXPLODE;
        context->error_concealment=0;
        if (config.startupMode == PlanarStartupMode::H264NonIdrIntra) {
            context->flags |= AV_CODEC_FLAG_COPY_OPAQUE;
        }
        if(avcodec_open2(context,decoder,nullptr)<0){error="E-MEDIA-DECODE-OPEN";return {};}
        return std::shared_ptr<PlanarSoftwareDecoder>(new PlanarSoftwareDecoder(std::move(impl)));
    }catch(const std::bad_alloc&){error="E-MEDIA-DECODE-ALLOCATE";return {};}
#else
    return {};
#endif
}
PlanarDecodeResult PlanarSoftwareDecoder::push(const uint8_t* data,size_t size,const MediaFrameIdentity& identity,
                                              PlanarClock clock,bool randomAccessAnnounced) {
    auto& self=*impl_;std::lock_guard<std::mutex> lock(self.mutex);
    auto gate=self.guard();if(gate.status!=PlanarDecodeStatus::Accepted)return gate;
    if(!identity.matches(self.config.identity)||!clock.valid()||clock.domain!=self.config.clock.domain||
       clock.numerator!=self.config.clock.numerator||clock.denominator!=self.config.clock.denominator||
       clock.ticks>static_cast<uint64_t>(std::numeric_limits<int64_t>::max()))
        return result(PlanarDecodeStatus::Rejected,"E-MEDIA-DECODE-IDENTITY-OR-CLOCK");
    if(!data||size<4||size>self.config.maxPacketBytes||data[0]||data[1]||
       !(data[2]==1||(data[2]==0&&data[3]==1)))return result(PlanarDecodeStatus::Rejected,"E-MEDIA-DECODE-ANNEXB");
    if(self.ending)return result(PlanarDecodeStatus::Rejected,"E-MEDIA-DECODE-AFTER-EOS");
    if(self.awaitDrain)return result(PlanarDecodeStatus::NeedDrain);
    if(self.needRandomAccess&&!self.announcedRandomAccess&&!randomAccessAnnounced)
        return result(PlanarDecodeStatus::Rejected,"E-MEDIA-DECODE-RANDOM-ACCESS");
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    av_packet_unref(self.packet);int code=av_new_packet(self.packet,static_cast<int>(size));
    if(code<0)return self.fatal("E-MEDIA-DECODE-PACKET",code);
    std::memcpy(self.packet->data,data,size);self.packet->pts=static_cast<int64_t>(clock.ticks);
    self.packet->dts=AV_NOPTS_VALUE;
    if (self.needRandomAccess && !self.announcedRandomAccess &&
        self.config.startupMode == PlanarStartupMode::H264NonIdrIntra) {
        self.startupPts = self.packet->pts;
        // Tie the startup output to this packet even when a later access
        // unit reuses its timestamp. Other packets keep a null opaque value.
        self.packet->opaque = &self;
        self.context->flags2 |= AV_CODEC_FLAG2_SHOW_ALL;
    }
    code=avcodec_send_packet(self.context,self.packet);av_packet_unref(self.packet);
    if(code<0&&self.cancelled.load())return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED",code);
    if(code<0)return self.fatal(self.surfaceRejected.load()?"E-MEDIA-DECODE-SURFACE-LIMIT":"E-MEDIA-DECODE-SEND",code);
    self.awaitDrain=true;self.outputsSinceInput=0;self.announcedRandomAccess|=randomAccessAnnounced;
    if(self.cancelled.load())return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED",0,true);
    return result(PlanarDecodeStatus::Accepted,"",0,true);
#else
    return gate;
#endif
}
PlanarDecodeResult PlanarSoftwareDecoder::receive() {
    auto& self=*impl_;std::lock_guard<std::mutex> lock(self.mutex);
    auto gate=self.guard();if(gate.status!=PlanarDecodeStatus::Accepted)return gate;
    if(!self.awaitDrain)return result(PlanarDecodeStatus::NeedInput);
    const auto capacity=self.output.snapshot();
    if(capacity.currentSlots>=capacity.maxSlots||self.geometry.bytes>capacity.maxBytes-capacity.currentBytes)
        return result(PlanarDecodeStatus::Backpressure,"E-MEDIA-OUTPUT-BACKPRESSURE");
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    av_frame_unref(self.frame);const int code=avcodec_receive_frame(self.context,self.frame);
    if(self.cancelled.load()){av_frame_unref(self.frame);return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED",code);}
    if(code==AVERROR(EAGAIN)){self.awaitDrain=false;return result(PlanarDecodeStatus::NeedInput);}
    if(code==AVERROR_EOF){self.ended=true;self.retire();return result(PlanarDecodeStatus::End);}
    if(code<0)return self.fatal(self.surfaceRejected.load()?"E-MEDIA-DECODE-SURFACE-LIMIT":"E-MEDIA-DECODE-RECEIVE",code);
    if(self.cancelled.load()){av_frame_unref(self.frame);return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED");}
    const auto* frame=self.frame;
    const bool damaged=(frame->flags&AV_FRAME_FLAG_CORRUPT)!=0||frame->decode_error_flags!=0;
    // FFmpeg 8.1.2 marks an otherwise decoded H.264 picture CORRUPT when
    // SHOW_ALL exposes it before a coded recovery point. For the explicitly
    // validated intra startup, require the exact picture and zero decode
    // errors. All subsequent frames use the ordinary output checks.
    const bool intraStart = self.needRandomAccess &&
        self.config.startupMode == PlanarStartupMode::H264NonIdrIntra;
    const bool startupPicture = intraStart ?
        frame->opaque == &self && self.startupPts >= 0 && frame->pts == self.startupPts &&
            frame->pict_type == AV_PICTURE_TYPE_I && !(frame->flags & AV_FRAME_FLAG_DISCARD) :
        (frame->flags & AV_FRAME_FLAG_KEY) != 0;
    if(++self.outputsSinceInput>16||!acceptsPixelFormat(self.config.format,frame->format)||
       frame->width!=self.config.format.width||frame->height!=self.config.format.height||
       (!(self.config.concealLoss&&!self.needRandomAccess)&&
           (((frame->flags&AV_FRAME_FLAG_CORRUPT)&&!intraStart)||frame->decode_error_flags))||
       (self.needRandomAccess&&!startupPicture)||
       (self.config.format.profile&&static_cast<uint32_t>(self.context->profile)!=self.config.format.profile)||
       (self.config.format.level&&static_cast<uint32_t>(self.context->level)>self.config.format.level))
        return self.fatal("E-MEDIA-DECODE-OUTPUT-CONTRACT",0);
    std::array<BorrowedVideoPlane,3> planes{};
    for(unsigned p=0;p<3;++p) {
        AVBufferRef* buffer=av_frame_get_plane_buffer(self.frame,p);
        if(!buffer||!buffer->data||!frame->data[p]||buffer->size>VncMedia::kMaxRawFrameBytes||frame->linesize[p]<=0)
            return self.fatal("E-MEDIA-DECODE-PLANE-BUFFER",0);
        const auto base=reinterpret_cast<uintptr_t>(buffer->data),data=reinterpret_cast<uintptr_t>(frame->data[p]);
        if(data<base||data-base>buffer->size)return self.fatal("E-MEDIA-DECODE-PLANE-BUFFER",0);
        planes[p]={frame->data[p],buffer->size-(data-base),static_cast<size_t>(frame->linesize[p])};
    }
    auto clock=self.config.clock;const bool known=frame->pts!=AV_NOPTS_VALUE&&frame->pts>=0;
    clock.ticks=known?static_cast<uint64_t>(frame->pts):0;
    std::string error;
    auto owned=PlanarVideoFrame::copyPlanes(self.output,self.config.identity,self.actualFormat(),self.layout,
        planes,clock,known,error);
    av_frame_unref(self.frame);
    if(!owned)return self.fatal(error.c_str(),0);
    if (intraStart) {
        self.context->flags2 &= ~AV_CODEC_FLAG2_SHOW_ALL;
    }
    self.needRandomAccess=false;
    if(self.cancelled.load())return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED");
    auto output=result(PlanarDecodeStatus::Frame);output.frame=std::move(owned);
    output.damaged=self.config.concealLoss&&damaged;return output;
#else
    return gate;
#endif
}
PlanarDecodeResult PlanarSoftwareDecoder::finish() {
    auto& self=*impl_;std::lock_guard<std::mutex> lock(self.mutex);
    auto gate=self.guard();if(gate.status!=PlanarDecodeStatus::Accepted)return gate;
    if(self.awaitDrain||self.ending)return result(PlanarDecodeStatus::NeedDrain);
#if defined(USE_FFMPEG_SOFTWARE_DECODER)
    const int code=avcodec_send_packet(self.context,nullptr);
    if(self.cancelled.load())return result(PlanarDecodeStatus::Cancelled,"E-MEDIA-DECODE-CANCELLED",code);
    if(code<0)return self.fatal("E-MEDIA-DECODE-EOS",code);
    self.ending=true;self.awaitDrain=true;self.outputsSinceInput=0;return result(PlanarDecodeStatus::Accepted);
#else
    return gate;
#endif
}
void PlanarSoftwareDecoder::cancel(){impl_->cancelled=true;}
void PlanarSoftwareDecoder::close() {
    if(!impl_)return;
    impl_->cancelled=true;std::lock_guard<std::mutex> lock(impl_->mutex);impl_->retire();
}
PlanarDecoderMemory PlanarSoftwareDecoder::memory() const {
    return {impl_->internal.snapshot(),impl_->output.snapshot(),false};
}
} // namespace Render
