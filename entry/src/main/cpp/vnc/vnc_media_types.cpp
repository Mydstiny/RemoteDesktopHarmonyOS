#include "vnc_media_types.h"
#include <limits>
#include <new>

namespace VncMedia {
namespace {
bool knownEngine(VncEngineKind engine) {
    return engine == VncEngineKind::StandardRfb || engine == VncEngineKind::AppleScreenSharing ||
        engine == VncEngineKind::Companion;
}
bool dimensions(int width, int height) {
    return width > 0 && height > 0 && width <= 8192 && height <= 8192 &&
        static_cast<uint64_t>(width) * height <= 16ULL * 1024ULL * 1024ULL;
}
bool fail(std::string& error, const char* reason) { error = reason; return false; }
bool validVideo(const VideoFormat& format) {
    return format.schema == 1 && dimensions(format.width, format.height) &&
        format.profile <= 65535 && format.level <= 65535 &&
        static_cast<unsigned>(format.matrix) <= static_cast<unsigned>(ColorMatrix::Bt2020) &&
        static_cast<unsigned>(format.range) <= static_cast<unsigned>(ColorRange::Limited) &&
        static_cast<unsigned>(format.primaries) <= static_cast<unsigned>(Primaries::Bt2020) &&
        static_cast<unsigned>(format.transfer) <= static_cast<unsigned>(Transfer::Hlg) &&
        (format.codec == CodecType::H264 || format.codec == CodecType::H265 ||
         format.codec == CodecType::VP8 || format.codec == CodecType::VP9 || format.codec == CodecType::AV1) &&
        (format.bitDepth == 8 || format.bitDepth == 10 || format.bitDepth == 12) &&
        (format.chroma == Chroma::Yuv420 || format.chroma == Chroma::Yuv444);
}
} // namespace
bool validatePlanes(const VideoFormat& format, PixelLayout layout,
                    const std::array<PlaneLayout, 3>& planes, size_t planeCount,
                    size_t bufferSize, std::string& error) {
    error.clear();
    if (format.schema != 1 || !dimensions(format.width, format.height) ||
        bufferSize == 0 || bufferSize > kMaxRawFrameBytes) return fail(error, "E-VNC-PLANES-FORMAT");
    const size_t w = static_cast<size_t>(format.width), h = static_cast<size_t>(format.height);
    std::array<size_t, 3> rowBytes{}, rows{};
    size_t expected = 3;
    switch (layout) {
        case PixelLayout::Bgra8:
            if (format.bitDepth != 8 || format.chroma != Chroma::Rgb) return fail(error, "E-VNC-PLANES-FORMAT");
            expected = 1; rowBytes = {w * 4, 0, 0}; rows = {h, 0, 0}; break;
        case PixelLayout::I4208:
        case PixelLayout::I42010Le: {
            const size_t bytes = layout == PixelLayout::I4208 ? 1 : 2;
            if (format.bitDepth != (bytes == 1 ? 8 : 10) || format.chroma != Chroma::Yuv420)
                return fail(error, "E-VNC-PLANES-FORMAT");
            rowBytes = {w * bytes, ((w + 1) / 2) * bytes, ((w + 1) / 2) * bytes};
            rows = {h, (h + 1) / 2, (h + 1) / 2}; break;
        }
        case PixelLayout::I4448:
        case PixelLayout::I44410Le: {
            const size_t bytes = layout == PixelLayout::I4448 ? 1 : 2;
            if (format.bitDepth != (bytes == 1 ? 8 : 10) || format.chroma != Chroma::Yuv444)
                return fail(error, "E-VNC-PLANES-FORMAT");
            rowBytes = {w * bytes, w * bytes, w * bytes}; rows = {h, h, h}; break;
        }
        case PixelLayout::P010:
            if (format.bitDepth != 10 || format.chroma != Chroma::Yuv420) return fail(error, "E-VNC-PLANES-FORMAT");
            expected = 2; rowBytes = {w * 2, ((w + 1) / 2) * 4, 0}; rows = {h, (h + 1) / 2, 0}; break;
        default: return fail(error, "E-VNC-PLANES-LAYOUT");
    }
    if (planeCount != expected) return fail(error, "E-VNC-PLANES-COUNT");
    std::array<size_t, 3> ends{};
    for (size_t i = 0; i < expected; ++i) {
        const auto& p = planes[i];
        if (p.offset > bufferSize || rowBytes[i] > bufferSize - p.offset || p.stride < rowBytes[i] ||
            (rows[i] > 1 && p.stride > (bufferSize - p.offset - rowBytes[i]) / (rows[i] - 1))) {
            return fail(error, "E-VNC-PLANES-BOUNDS");
        }
        ends[i] = p.offset + (rows[i] - 1) * p.stride + rowBytes[i];
        for (size_t j = 0; j < i; ++j) {
            if (p.offset < ends[j] && planes[j].offset < ends[i]) return fail(error, "E-VNC-PLANES-OVERLAP");
        }
    }
    return true;
}
bool Scope::valid() const {
    return schema == 1 && knownEngine(engine) && owner.valid() && connection && network && stream &&
        display && decoder && presentation;
}
bool Scope::sameConnection(const Scope& other) const {
    return valid() && other.valid() && engine == other.engine && owner == other.owner &&
        connection == other.connection && network == other.network;
}
bool Scope::matches(const Scope& other) const {
    return sameConnection(other) && stream == other.stream && display == other.display &&
        decoder == other.decoder && presentation == other.presentation;
}
std::shared_ptr<const OwnedBytes> OwnedBytes::copy(const uint8_t* data, size_t size,
                                                  size_t limit, std::string& error) {
    error.clear();
    if (!data || size == 0 || size > limit || limit > kMaxRawFrameBytes) {
        fail(error, "E-VNC-MEDIA-BUFFER-LIMIT"); return nullptr;
    }
    try { return std::shared_ptr<const OwnedBytes>(new OwnedBytes(data, size)); }
    catch (const std::bad_alloc&) { fail(error, "E-VNC-MEDIA-ALLOCATION"); return nullptr; }
}
size_t RawFrameLease::requiredBytes(const VideoFrame& f, const Scope& scope, std::string& error) {
    error.clear();
    if (!f.data || !scope.valid() || f.codec != CodecType::RAW_BGRA || !dimensions(f.width, f.height) ||
        f.stride <= 0 || f.stride % 4 != 0 || static_cast<uint64_t>(f.stride) < static_cast<uint64_t>(f.width) * 4 ||
        f.phoneStreamEpoch != 0 || f.phoneGeometryEpoch != 0 || f.phonePresentation) {
        fail(error, "E-VNC-RAW-FRAME-INVALID"); return 0;
    }
    // Legacy RAW consumer requires stride * height, including final-row padding.
    const uint64_t required = static_cast<uint64_t>(f.height) * static_cast<uint64_t>(f.stride);
    const bool full = f.dirtyX == -1 && f.dirtyY == -1;
    if (required > f.size || required > kMaxRawFrameBytes ||
        (!full && (f.dirtyX < 0 || f.dirtyY < 0 || f.dirtyWidth <= 0 || f.dirtyHeight <= 0 ||
          f.dirtyX > f.width || f.dirtyY > f.height || f.dirtyWidth > f.width - f.dirtyX ||
          f.dirtyHeight > f.height - f.dirtyY))) {
        fail(error, "E-VNC-RAW-FRAME-BOUNDS"); return 0;
    }
    return static_cast<size_t>(required);
}

std::shared_ptr<const RawFrameLease> RawFrameLease::copyBorrowed(const VideoFrame& f,
                                                               Scope scope, std::string& error) {
    const auto size = requiredBytes(f, scope, error);
    if (!size) return nullptr;
    try {
        return fromBuffer(f, scope, std::make_shared<std::vector<uint8_t>>(f.data, f.data + size), error);
    } catch (const std::bad_alloc&) {
        fail(error, "E-VNC-MEDIA-ALLOCATION");
        return nullptr;
    }
}

std::shared_ptr<const RawFrameLease> RawFrameLease::fromBuffer(const VideoFrame& f, Scope scope,
    std::shared_ptr<const std::vector<uint8_t>> bytes, std::string& error,
    const std::shared_ptr<std::atomic<bool>>& slotWritable) {
    try {
        auto result = std::shared_ptr<RawFrameLease>(new RawFrameLease());
        result->scope_ = scope; result->bytes_ = std::move(bytes); result->frame_ = f;
        result->frame_.data = result->bytes_->data(); result->frame_.size = result->bytes_->size();
        result->format_.codec = CodecType::RAW_BGRA; result->format_.width = f.width;
        result->format_.height = f.height; result->format_.bitDepth = 8;
        result->format_.chroma = Chroma::Rgb; result->format_.matrix = ColorMatrix::Identity;
        result->format_.range = ColorRange::Full; result->clock_.ticks = f.timestamp;
        result->slotWritable_ = slotWritable;
        if (slotWritable) slotWritable->store(false, std::memory_order_relaxed);
        return result;
    } catch (const std::bad_alloc&) { fail(error, "E-VNC-MEDIA-ALLOCATION"); return nullptr; }
}
RawFrameLease::~RawFrameLease() {
    if (slotWritable_) slotWritable_->store(true, std::memory_order_release);
}

VideoFrame RawFrameLease::borrowedView() const { return frame_; }
std::shared_ptr<const EncodedAccessUnit> EncodedAccessUnit::copy(const uint8_t* data, size_t size,
    Scope scope, VideoFormat format, Clock clock, PacketFraming framing,
    RandomAccess randomAccess, std::string& error) {
    error.clear();
    if (!scope.valid() || !validVideo(format) || !clock.valid() ||
        (framing != PacketFraming::AnnexB && framing != PacketFraming::LengthPrefixed && framing != PacketFraming::CodecNative) ||
        (randomAccess != RandomAccess::None && randomAccess != RandomAccess::CodecRandomAccess && randomAccess != RandomAccess::RecoveryPoint) ||
        ((format.codec == CodecType::H264 || format.codec == CodecType::H265) && framing == PacketFraming::CodecNative)) {
        fail(error, "E-VNC-ACCESS-UNIT-INVALID"); return nullptr;
    }
    auto bytes = OwnedBytes::copy(data, size, kMaxAccessUnitBytes, error); if (!bytes) return nullptr;
    try {
        auto result = std::shared_ptr<EncodedAccessUnit>(new EncodedAccessUnit());
        result->scope_ = scope; result->format_ = format; result->clock_ = clock;
        result->framing_ = framing; result->randomAccess_ = randomAccess; result->bytes_ = std::move(bytes);
        return result;
    } catch (const std::bad_alloc&) { fail(error, "E-VNC-MEDIA-ALLOCATION"); return nullptr; }
}
std::shared_ptr<const CompressedAudioPacket> CompressedAudioPacket::copy(const uint8_t* data, size_t size,
    Scope scope, AudioCodec codec, int sourceRate, int channels, Clock clock, std::string& error) {
    error.clear();
    if (!scope.valid() || !clock.valid() || (codec != AudioCodec::Opus && codec != AudioCodec::AacEld) ||
        sourceRate < 8000 || sourceRate > 192000 || channels < 1 || channels > 8) {
        fail(error, "E-VNC-COMPRESSED-AUDIO-INVALID"); return nullptr;
    }
    auto bytes = OwnedBytes::copy(data, size, kMaxAudioPacketBytes, error); if (!bytes) return nullptr;
    try {
        auto result = std::shared_ptr<CompressedAudioPacket>(new CompressedAudioPacket());
        result->scope_ = scope; result->codec_ = codec; result->sourceRate_ = sourceRate;
        result->channels_ = channels; result->clock_ = clock; result->bytes_ = std::move(bytes);
        return result;
    } catch (const std::bad_alloc&) { fail(error, "E-VNC-MEDIA-ALLOCATION"); return nullptr; }
}
std::shared_ptr<const PcmAudioFrame> PcmAudioFrame::copyS16Le(const uint8_t* data, size_t size,
    Scope scope, int sampleRate, int channels, Clock clock, std::string& error) {
    error.clear();
    if (!scope.valid() || !clock.valid() || sampleRate != 48000 || (channels != 1 && channels != 2) ||
        size % static_cast<size_t>(channels * 2) != 0 || size > static_cast<size_t>(48000 * channels * 2 * 120 / 1000)) {
        fail(error, "E-VNC-PCM-FORMAT-INVALID"); return nullptr;
    }
    auto bytes = OwnedBytes::copy(data, size, kMaxAudioPacketBytes, error); if (!bytes) return nullptr;
    try {
        auto result = std::shared_ptr<PcmAudioFrame>(new PcmAudioFrame());
        result->scope_ = scope; result->channels_ = channels; result->clock_ = clock;
        result->bytes_ = std::move(bytes); return result;
    } catch (const std::bad_alloc&) { fail(error, "E-VNC-MEDIA-ALLOCATION"); return nullptr; }
}
} // namespace VncMedia
