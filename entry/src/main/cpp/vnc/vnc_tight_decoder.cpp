#include "vnc_tight_decoder.h"
#include "vnc_pixel_rows.h"
#include <zlib.h>
#include <algorithm>
#include <array>
#include <new>
#include <vector>

namespace VncTight {
namespace {
constexpr size_t kMaxPixels = 8U * 1024U * 1024U;
constexpr size_t kMaxCompactLength = (1U << 22) - 1;
using Color = std::array<uint16_t, 3>; // red, green, blue, before BGRA scaling
struct Format {
    bool rgb24 = false;
    size_t bytes = 0;
    Color maxima {};
    std::array<uint8_t, 3> shifts {};
    bool bigEndian = false;
    bool initialize(const VncRfbProtocol::PixelFormat& f) {
        if (!f.trueColor || (f.bitsPerPixel != 8 && f.bitsPerPixel != 16 &&
            f.bitsPerPixel != 32) || !f.depth || f.depth > f.bitsPerPixel) return false;
        maxima = {f.redMax, f.greenMax, f.blueMax};
        shifts = {f.redShift, f.greenShift, f.blueShift};
        uint64_t occupied = 0;
        unsigned usedBits = 0;
        for (size_t i = 0; i < 3; ++i) {
            const uint64_t maximum = maxima[i];
            if (!maximum || (maximum & (maximum + 1)) || shifts[i] >= f.bitsPerPixel) return false;
            const uint64_t mask = maximum << shifts[i];
            if ((mask >> f.bitsPerPixel) || (occupied & mask)) return false;
            occupied |= mask;
            for (uint64_t n = maximum; n; n >>= 1) ++usedBits;
        }
        if (usedBits > f.depth) return false;
        rgb24 = f.bitsPerPixel == 32 && f.depth == 24 &&
            f.redMax == 255 && f.greenMax == 255 && f.blueMax == 255;
        bytes = rgb24 ? 3 : f.bitsPerPixel / 8;
        bigEndian = f.bigEndian;
        return true;
    }
    Color pixel(const uint8_t* p) const {
        if (rgb24) return {p[0], p[1], p[2]};
        uint32_t value = 0;
        for (size_t i = 0; i < bytes; ++i) {
            if (bigEndian) value = (value << 8) | p[i];
            else value |= static_cast<uint32_t>(p[i]) << (8 * i);
        }
        return {static_cast<uint16_t>((value >> shifts[0]) & maxima[0]),
                static_cast<uint16_t>((value >> shifts[1]) & maxima[1]),
                static_cast<uint16_t>((value >> shifts[2]) & maxima[2])};
    }
    void paint(uint8_t* out, const Color& color) const {
        if (rgb24) {
            out[0] = static_cast<uint8_t>(color[2]);
            out[1] = static_cast<uint8_t>(color[1]);
            out[2] = static_cast<uint8_t>(color[0]);
            out[3] = 255;
            return;
        }
        out[0] = static_cast<uint8_t>(static_cast<uint32_t>(color[2]) * 255 / maxima[2]);
        out[1] = static_cast<uint8_t>(static_cast<uint32_t>(color[1]) * 255 / maxima[1]);
        out[2] = static_cast<uint8_t>(static_cast<uint32_t>(color[0]) * 255 / maxima[0]);
        out[3] = 255;
    }
};
} // namespace

struct Decoder::Impl {
    std::array<z_stream, 4> streams {};
    std::array<bool, 4> initialized {};
    std::array<bool, 4> ended {};
    bool poisoned = false;
    std::vector<uint8_t> compressed;
    std::vector<uint8_t> filtered;
    ~Impl() {
        for (size_t i = 0; i < 4; ++i) if (initialized[i]) inflateEnd(&streams[i]);
    }
};
Decoder::Decoder() : impl_(std::make_unique<Impl>()) {}
Decoder::~Decoder() = default;

bool Decoder::decodeToBgra(const VncRfbProtocol::PixelFormat& format,
                           int width, int height, const ReadExact& read,
                           uint8_t* destination, size_t destinationSize, size_t stride,
                           Statistics& statistics, std::string& error, const Options& options) {
    statistics = {};
    error.clear();
    auto fail = [&](const char* reason) {
        impl_->poisoned = true;
        error = std::string("VNC Tight ") + reason + " [E-VNC-TIGHT]";
        return false;
    };
    if (impl_->poisoned) return fail("connection decoder is invalidated");
    if (!read || !destination || width <= 0 || height <= 0 || width > 2048 || height > 8192 ||
        static_cast<uint64_t>(width) * height > kMaxPixels) return fail("rectangle exceeds the safe limit");
    const size_t rowBytes = static_cast<size_t>(width) * 4;
    if (stride < rowBytes || destinationSize < rowBytes ||
        (height > 1 && stride > (destinationSize - rowBytes) / (height - 1))) {
        return fail("destination is too small");
    }
    Format pixels;
    if (!pixels.initialize(format)) return fail("pixel format is invalid");
    auto consume = [&](uint8_t* data, size_t size) {
        if (size > kMaxCompactLength + 2048 - statistics.wireBytes) return fail("wire budget exceeded");
        if (!read(data, size, error)) {
            impl_->poisoned = true;
            if (error.empty()) fail("payload is truncated");
            return false;
        }
        statistics.wireBytes += size;
        return true;
    };
    auto compactLength = [&](size_t& length) {
        uint8_t b = 0;
        if (!consume(&b, 1)) return false;
        length = b & 127;
        if (!(b & 128)) return true;
        if (!consume(&b, 1)) return false;
        length |= static_cast<size_t>(b & 127) << 7;
        if (!(b & 128)) return true;
        if (!consume(&b, 1)) return false;
        length |= static_cast<size_t>(b) << 14; // all eight bits in the third byte
        return true;
    };
    if (!consume(&statistics.control, 1)) return false;
    for (size_t i = 0; i < 4; ++i) {
        if (statistics.control & (1U << i)) {
            if (impl_->initialized[i] && inflateReset(&impl_->streams[i]) != Z_OK) {
                return fail("stream reset failed");
            }
            impl_->ended[i] = false;
        }
    }
    const uint8_t method = statistics.control >> 4;
    if (method == 8) {
        std::array<uint8_t, 4> value {};
        if (!consume(value.data(), pixels.bytes)) return false;
        const Color color = pixels.pixel(value.data());
        for (int y = 0; y < height; ++y) for (int x = 0; x < width; ++x) {
            pixels.paint(destination + static_cast<size_t>(y) * stride + x * 4, color);
        }
        return true;
    }
    if (method == 9) {
        if (!options.jpegNegotiated || format.bitsPerPixel == 8) {
            return fail("JPEG was not negotiated [E-VNC-TIGHT-JPEG-UNAVAILABLE]");
        }
        size_t length = 0;
        if (!compactLength(length)) return false;
        if (!length || length > VncJpeg::kMaxCompressedBytes) return fail("JPEG length is invalid");
        try { impl_->compressed.resize(length); }
        catch (const std::bad_alloc&) { return fail("JPEG input allocation failed"); }
        if (!consume(impl_->compressed.data(), length)) return false;
        if (!VncJpeg::decodeToBgra(impl_->compressed.data(), length, width, height,
                                  destination, destinationSize, stride, options.cancelled, error)) {
            impl_->poisoned = true;
            return false;
        }
        statistics.jpegDecoded = true;
        return true;
    }
    if (method > 7) return fail("compression method was not negotiated");
    statistics.stream = method & 3;
    if ((method & 4) && !consume(&statistics.filter, 1)) return false;
    if (statistics.filter > 2 || (statistics.filter == 2 && format.bitsPerPixel == 8)) {
        return fail("filter is invalid for the pixel format");
    }
    std::array<Color, 256> palette {};
    size_t paletteSize = 0;
    if (statistics.filter == 1) {
        uint8_t count = 0;
        if (!consume(&count, 1)) return false;
        paletteSize = static_cast<size_t>(count) + 1;
        if (paletteSize < 2) return fail("palette needs at least two colors");
        std::array<uint8_t, 1024> bytes {};
        if (!consume(bytes.data(), paletteSize * pixels.bytes)) return false;
        for (size_t i = 0; i < paletteSize; ++i) palette[i] = pixels.pixel(bytes.data() + i * pixels.bytes);
    }
    const size_t filteredRow = paletteSize == 2 ? (static_cast<size_t>(width) + 7) / 8 :
        static_cast<size_t>(width) * (paletteSize ? 1 : pixels.bytes);
    const size_t expected = filteredRow * static_cast<size_t>(height);
    statistics.filteredBytes = expected;
    try {
        // The extra byte detects a valid compressed stream that produces too
        // many pixels even when the destination ends exactly on the rectangle.
        impl_->filtered.resize(expected + 1);
        if (expected < 12) {
            if (!consume(impl_->filtered.data(), expected)) return false;
        } else {
            // Small Basic payloads above do not use zlib, even if their
            // selected stream has ended. A compressed reuse needs a reset.
            if (impl_->ended[statistics.stream]) return fail("compressed stream requires reset");
            size_t length = 0;
            if (!compactLength(length)) return false;
            if (!length || length > kMaxCompactLength) return fail("compressed length is invalid");
            impl_->compressed.resize(length);
            if (!consume(impl_->compressed.data(), length)) return false;
            auto& stream = impl_->streams[statistics.stream];
            if (!impl_->initialized[statistics.stream]) {
                if (inflateInit(&stream) != Z_OK) return fail("zlib initialization failed");
                impl_->initialized[statistics.stream] = true;
            }
            stream.next_in = impl_->compressed.data();
            stream.avail_in = static_cast<uInt>(length);
            stream.next_out = impl_->filtered.data();
            stream.avail_out = static_cast<uInt>(expected + 1);
            for (;;) {
                const uInt beforeIn = stream.avail_in, beforeOut = stream.avail_out;
                const int result = inflate(&stream, Z_SYNC_FLUSH);
                const size_t produced = expected + 1 - stream.avail_out;
                if (produced > expected) return fail("decompressed data exceeds rectangle");
                if (result == Z_STREAM_END) {
                    if (stream.avail_in) return fail("completed stream has trailing bytes");
                    if (produced != expected) return fail("decompressed data is shorter than rectangle");
                    impl_->ended[statistics.stream] = true;
                    break;
                }
                if (result != Z_OK && result != Z_BUF_ERROR) return fail("compressed stream is malformed");
                if (stream.avail_in == 0) {
                    if (produced != expected) return fail("decompressed data is shorter than rectangle");
                    break;
                }
                if (stream.avail_in == beforeIn && stream.avail_out == beforeOut) return fail("zlib made no progress");
            }
        }
        if (pixels.rgb24 && statistics.filter == 0) {
            // Tight TPIXEL is R,G,B regardless of the negotiated pixel shifts.
            auto rgb = format;
            rgb.bigEndian = false;
            rgb.redShift = 0; rgb.greenShift = 8; rgb.blueShift = 16;
            const VncPixels::RowConverter converter(rgb, true, true);
            for (int y = 0; y < height; ++y) {
                if (!converter.convert(impl_->filtered.data() + static_cast<size_t>(y) * filteredRow,
                    filteredRow, destination + static_cast<size_t>(y) * stride, rowBytes, static_cast<size_t>(width))) {
                    return fail("RGB24 row conversion failed");
                }
            }
            return true;
        }
        std::vector<Color> previous;
        if (statistics.filter == 2) previous.resize(static_cast<size_t>(width));
        for (int y = 0; y < height; ++y) {
            const uint8_t* row = impl_->filtered.data() + static_cast<size_t>(y) * filteredRow;
            Color left {}, upperLeft {};
            for (int x = 0; x < width; ++x) {
                Color color {};
                if (paletteSize) {
                    const size_t index = paletteSize == 2 ?
                        (row[x / 8] >> (7 - x % 8)) & 1 : row[x];
                    if (index >= paletteSize) return fail("palette index is out of range");
                    color = palette[index];
                } else {
                    color = pixels.pixel(row + static_cast<size_t>(x) * pixels.bytes);
                    if (statistics.filter == 2) {
                        const Color upper = previous[static_cast<size_t>(x)];
                        for (size_t c = 0; c < 3; ++c) {
                            const int prediction = std::max(0, std::min(static_cast<int>(pixels.maxima[c]),
                                static_cast<int>(upper[c]) + left[c] - upperLeft[c]));
                            color[c] = static_cast<uint16_t>((color[c] + prediction) & pixels.maxima[c]);
                        }
                        upperLeft = upper;
                        previous[static_cast<size_t>(x)] = left = color;
                    }
                }
                pixels.paint(destination + static_cast<size_t>(y) * stride + x * 4, color);
            }
        }
    } catch (const std::bad_alloc&) {
        return fail("bounded buffer allocation failed");
    }
    return true;
}
} // namespace VncTight
