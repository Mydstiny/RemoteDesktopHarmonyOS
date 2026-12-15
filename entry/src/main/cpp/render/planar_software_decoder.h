#pragma once
#include "planar_video_frame.h"
#include <atomic>
#include <memory>

namespace Render {
enum class PlanarDecodeStatus : uint8_t {
    Accepted,Frame,NeedInput,NeedDrain,Backpressure,End,Cancelled,Closed,Rejected,NeedsRebuild,BackendMissing
};
struct PlanarDecodeResult {
    PlanarDecodeStatus status=PlanarDecodeStatus::Rejected;
    bool inputConsumed=false;
    int nativeCode=0;
    std::string error;
    std::shared_ptr<const PlanarVideoFrame> frame;
    // concealLoss only: the picture predicts, directly or not, from a lost reference.
    bool damaged=false;
};
enum class PlanarStartupMode { CodecKeyFrame, H264NonIdrIntra };
struct PlanarDecoderConfig {
    MediaFrameIdentity identity;
    PlanarVideoFormat format;
    PlanarClock clock;
    size_t maxPacketBytes=8U*1024U*1024U;
    size_t maxPixels=8U*1024U*1024U;
    size_t internalBytes=192U*1024U*1024U,internalSurfaces=32;
    size_t outputBytes=128U*1024U*1024U,outputFrames=3;
    // H264NonIdrIntra requires the caller to validate every startup slice.
    PlanarStartupMode startupMode = PlanarStartupMode::CodecKeyFrame;
    // FFmpeg worker threads (1-8). Frame threads add threadCount-1 pictures of latency.
    int threadCount = 1;
    bool frameThreads = false;
    // After the first picture, keep decoding across lost references. FFmpeg
    // skips a picture whose references are missing or damaged; a picture with
    // concealed slice errors is output and flagged damaged.
    bool concealLoss = false;
};
struct PlanarDecoderMemory {
    VideoMemoryStats internalSurfaces,outputFrames;
    // FFmpeg's other metadata allocations are not charged by get_buffer2.
    bool entireProcessMemoryBounded=false;
};
// Synchronous, serialized codec owner. cancel() only sets an atomic flag;
// close() waits for synchronous calls to retire before freeing native objects.
// No callback, renderer, NAPI, network or protocol selector is invoked here.
class PlanarSoftwareDecoder final {
public:
    static std::shared_ptr<PlanarSoftwareDecoder> create(PlanarDecoderConfig config,std::string& error);
    ~PlanarSoftwareDecoder();
    PlanarSoftwareDecoder(const PlanarSoftwareDecoder&)=delete;
    PlanarSoftwareDecoder& operator=(const PlanarSoftwareDecoder&)=delete;
    PlanarDecodeResult push(const uint8_t* data,size_t size,const MediaFrameIdentity& identity,
                            PlanarClock clock,bool randomAccessAnnounced);
    PlanarDecodeResult receive();
    PlanarDecodeResult finish();
    void cancel();
    void close();
    PlanarDecoderMemory memory() const;
    static bool available(CodecType codec);
private:
    struct Impl;
    explicit PlanarSoftwareDecoder(std::unique_ptr<Impl> impl);
    std::unique_ptr<Impl> impl_;
};
} // namespace Render
