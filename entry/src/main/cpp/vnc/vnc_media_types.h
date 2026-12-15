/** Owned protocol-neutral VNC media; does not change the legacy VideoFrame ABI. */
#ifndef VNC_MEDIA_TYPES_H
#define VNC_MEDIA_TYPES_H
#include "vnc_engine_types.h"
#include "render/video_perf_counters.h"
#include <atomic>
#include <array>
#include <memory>
#include <vector>

namespace VncMedia {
constexpr size_t kMaxRawFrameBytes = 64U * 1024U * 1024U;
constexpr size_t kMaxAccessUnitBytes = 32U * 1024U * 1024U;
constexpr size_t kMaxAudioPacketBytes = 256U * 1024U;
struct Scope {
    uint32_t schema = 1;
    VncEngineKind engine = VncEngineKind::StandardRfb;
    Render::DecoderSessionIdentity owner;
    uint64_t connection = 0, network = 0, stream = 0, display = 0, decoder = 0, presentation = 0;
    bool valid() const;
    bool matches(const Scope& other) const;
    bool sameConnection(const Scope& other) const;
};
enum class ClockDomain : uint8_t { LocalMonotonic, RemoteUncalibrated, Rtp };
struct Clock {
    ClockDomain domain = ClockDomain::LocalMonotonic;
    uint64_t ticks = 0;
    uint32_t numerator = 1, denominator = 1000;
    bool valid() const { return (domain == ClockDomain::LocalMonotonic || domain == ClockDomain::RemoteUncalibrated ||
            domain == ClockDomain::Rtp) && numerator > 0 && denominator > 0 && denominator <= 1000000000U; }
};
enum class Chroma : uint8_t { Unknown, Rgb, Yuv420, Yuv444 };
enum class ColorMatrix : uint8_t { Unknown, Identity, Bt601, Bt709, Bt2020 };
enum class ColorRange : uint8_t { Unknown, Full, Limited };
enum class Primaries : uint8_t { Unknown, Bt709, DisplayP3, Bt2020 };
enum class Transfer : uint8_t { Unknown, Srgb, Bt709, Pq, Hlg };
struct VideoFormat {
    uint32_t schema = 1;
    CodecType codec = CodecType::AUTO;
    uint32_t profile = 0, level = 0;
    uint8_t bitDepth = 0;
    Chroma chroma = Chroma::Unknown;
    ColorMatrix matrix = ColorMatrix::Unknown;
    ColorRange range = ColorRange::Unknown;
    Primaries primaries = Primaries::Unknown;
    Transfer transfer = Transfer::Unknown;
    int width = 0, height = 0;
};
enum class PixelLayout : uint8_t { Bgra8, I4208, I4448, I42010Le, I44410Le, P010 };
struct PlaneLayout {
    size_t offset = 0, stride = 0;
};
// Layout validation only; a valid descriptor is not evidence of a real decode.
bool validatePlanes(const VideoFormat& format, PixelLayout layout,
                    const std::array<PlaneLayout, 3>& planes, size_t planeCount,
                    size_t bufferSize, std::string& error);
enum class RandomAccess : uint8_t { None, CodecRandomAccess, RecoveryPoint };
enum class PacketFraming : uint8_t { AnnexB, LengthPrefixed, CodecNative };

class OwnedBytes final {
public:
    static std::shared_ptr<const OwnedBytes> copy(const uint8_t* data, size_t size,
                                                 size_t limit, std::string& error);
    const uint8_t* data() const { return bytes_.data(); }
    size_t size() const { return bytes_.size(); }
private:
    OwnedBytes(const uint8_t* data, size_t size) : bytes_(data, data + size) {}
    const std::vector<uint8_t> bytes_;
};

class RawFrameLease final {
public:
    ~RawFrameLease();
    RawFrameLease(const RawFrameLease&) = delete;
    RawFrameLease& operator=(const RawFrameLease&) = delete;
    static std::shared_ptr<const RawFrameLease> copyBorrowed(const VideoFrame& frame,
                                                             Scope scope, std::string& error);
    const Scope& scope() const { return scope_; }
    const VideoFormat& format() const { return format_; }
    Clock clock() const { return clock_; }
    // Borrowed view is valid only while this lease is retained by the caller.
    VideoFrame borrowedView() const;
    size_t size() const { return bytes_->size(); }
private:
    friend class RawFrameQueue;
    RawFrameLease() = default;
    static size_t requiredBytes(const VideoFrame& frame, const Scope& scope, std::string& error);
    static std::shared_ptr<const RawFrameLease> fromBuffer(const VideoFrame& frame, Scope scope,
        std::shared_ptr<const std::vector<uint8_t>> bytes, std::string& error,
        const std::shared_ptr<std::atomic<bool>>& slotWritable = {});
    Scope scope_;
    VideoFormat format_;
    Clock clock_;
    VideoFrame frame_;
    std::shared_ptr<const std::vector<uint8_t>> bytes_;
    std::shared_ptr<std::atomic<bool>> slotWritable_;
};
class EncodedAccessUnit final {
public:
    static std::shared_ptr<const EncodedAccessUnit> copy(const uint8_t* data, size_t size,
        Scope scope, VideoFormat format, Clock clock, PacketFraming framing,
        RandomAccess randomAccess, std::string& error);
    const Scope& scope() const { return scope_; }
    const VideoFormat& format() const { return format_; }
    const OwnedBytes& bytes() const { return *bytes_; }
    Clock clock() const { return clock_; }
    PacketFraming framing() const { return framing_; }
    RandomAccess randomAccess() const { return randomAccess_; }
private:
    EncodedAccessUnit() = default;
    Scope scope_;
    VideoFormat format_;
    Clock clock_;
    PacketFraming framing_ = PacketFraming::CodecNative;
    RandomAccess randomAccess_ = RandomAccess::None;
    std::shared_ptr<const OwnedBytes> bytes_;
};
enum class AudioCodec : uint8_t { Opus, AacEld };
class CompressedAudioPacket final {
public:
    static std::shared_ptr<const CompressedAudioPacket> copy(const uint8_t* data, size_t size,
        Scope scope, AudioCodec codec, int sourceRate, int channels, Clock clock, std::string& error);
    const Scope& scope() const { return scope_; }
    const OwnedBytes& bytes() const { return *bytes_; }
    AudioCodec codec() const { return codec_; }
    int sourceRate() const { return sourceRate_; }
    int channels() const { return channels_; }
    Clock clock() const { return clock_; }
    // Deliberately no AudioData conversion: compressed bytes are never PCM.
private:
    CompressedAudioPacket() = default;
    Scope scope_;
    AudioCodec codec_ = AudioCodec::Opus;
    int sourceRate_ = 0, channels_ = 0;
    Clock clock_;
    std::shared_ptr<const OwnedBytes> bytes_;
};
class PcmAudioFrame final {
public:
    // Playback boundary is signed S16LE interleaved, 48 kHz mono/stereo.
    // Other source rates/layouts require real conversion before calling this.
    static std::shared_ptr<const PcmAudioFrame> copyS16Le(const uint8_t* data, size_t size,
        Scope scope, int sampleRate, int channels, Clock clock, std::string& error);
    const Scope& scope() const { return scope_; }
    const OwnedBytes& bytes() const { return *bytes_; }
    Clock clock() const { return clock_; }
    int channels() const { return channels_; }
private:
    PcmAudioFrame() = default;
    Scope scope_;
    int channels_ = 0;
    Clock clock_;
    std::shared_ptr<const OwnedBytes> bytes_;
};
} // namespace VncMedia
#endif
