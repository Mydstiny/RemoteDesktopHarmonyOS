/** Bounded streaming Hextile decoder, implemented from RFC 6143 section 7.7.4. */
#ifndef VNC_HEXTILE_DECODER_H
#define VNC_HEXTILE_DECODER_H

#include "vnc_pixel_format.h"
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <limits>
#include <string>
#include <utility>

namespace VncHextile {

using ReadExact = std::function<bool(uint8_t*, size_t, std::string&)>;
struct Statistics {
    uint64_t wireBytes = 0;
    uint64_t tiles = 0;
    uint64_t paintedPixels = 0;
};

// The reader consumes exactly one rectangle without looking ahead into the
// next RFB header. It inherits transport cancellation/deadlines from the caller.
// On failure pixels may be partially written; the caller MUST NOT present them.
// Background/foreground state is scoped to this call, never the connection.
inline bool decodeToBgra(const VncRfbProtocol::PixelFormat& format,
                         int width, int height, const ReadExact& read,
                         uint8_t* destination, size_t destinationSize,
                         size_t stride, Statistics& statistics,
                         std::string& error) {
    statistics = {};
    error.clear();
    auto fail = [&error](const char* reason) {
        error = std::string("VNC Hextile ") + reason + " [E-VNC-HEXTILE]";
        return false;
    };
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192 ||
        static_cast<uint64_t>(width) * height > 8ULL * 1024ULL * 1024ULL ||
        !read || !destination) return fail("rectangle exceeds the safe limit");
    const size_t rowBytes = static_cast<size_t>(width) * 4;
    if (stride < rowBytes || destinationSize < rowBytes ||
        (height > 1 && stride > (destinationSize - rowBytes) / (height - 1))) {
        return fail("destination is too small");
    }
    if (!format.trueColor || (format.bitsPerPixel != 8 &&
        format.bitsPerPixel != 16 && format.bitsPerPixel != 32) ||
        format.depth == 0 || format.depth > format.bitsPerPixel) {
        return fail("pixel format is unsupported");
    }
    uint64_t occupied = 0;
    for (const auto& channel : std::array<std::pair<uint16_t, uint8_t>, 3>{{
        {format.redMax, format.redShift}, {format.greenMax, format.greenShift},
        {format.blueMax, format.blueShift}}}) {
        const uint64_t maximum = channel.first;
        if (maximum == 0 || (maximum & (maximum + 1)) != 0 ||
            channel.second >= format.bitsPerPixel) return fail("pixel format is invalid");
        const uint64_t mask = maximum << channel.second;
        if ((mask >> format.bitsPerPixel) != 0 || (mask & occupied) != 0) {
            return fail("pixel channel exceeds the format");
        }
        occupied |= mask;
    }
    const size_t pixelBytes = format.bitsPerPixel / 8;
    // Bound both input and paint work: tiny overlapping subrectangles cannot
    // turn a small advertised rectangle into unbounded reads or pixel writes.
    const uint64_t paintLimit = std::max<uint64_t>(4096,
        static_cast<uint64_t>(width) * height * 16);
    auto consume = [&](uint8_t* bytes, size_t size) {
        if (size > 64ULL * 1024ULL * 1024ULL - statistics.wireBytes) {
            return fail("wire budget exceeded");
        }
        if (!read(bytes, size, error)) {
            if (error.empty()) fail("payload is truncated");
            return false;
        }
        statistics.wireBytes += size;
        return true;
    };
    auto pixel = [&](const uint8_t* bytes) {
        uint32_t value = 0;
        for (size_t i = 0; i < pixelBytes; ++i) {
            if (format.bigEndian) value = (value << 8) | bytes[i];
            else value |= static_cast<uint32_t>(bytes[i]) << (i * 8);
        }
        return std::array<uint8_t, 4>{{
            static_cast<uint8_t>(((value >> format.blueShift) & format.blueMax) * 255 / format.blueMax),
            static_cast<uint8_t>(((value >> format.greenShift) & format.greenMax) * 255 / format.greenMax),
            static_cast<uint8_t>(((value >> format.redShift) & format.redMax) * 255 / format.redMax), 255}};
    };
    auto paint = [&](int x, int y, int w, int h, const std::array<uint8_t, 4>& color) {
        const uint64_t count = static_cast<uint64_t>(w) * h;
        if (count > paintLimit - statistics.paintedPixels) return fail("paint budget exceeded");
        statistics.paintedPixels += count;
        for (int row = y; row < y + h; ++row) {
            uint8_t* out = destination + static_cast<size_t>(row) * stride + x * 4;
            for (int col = 0; col < w; ++col, out += 4) std::copy(color.begin(), color.end(), out);
        }
        return true;
    };
    std::array<uint8_t, 4> background{}, foreground{};
    bool hasBackground = false, hasForeground = false;
    // Largest colored-subrect list: 255 * (4-byte PIXEL + 2-byte geometry).
    std::array<uint8_t, 1530> buffer{};
    for (int ty = 0; ty < height; ty += 16) {
        const int th = std::min(16, height - ty);
        for (int tx = 0; tx < width; tx += 16) {
            const int tw = std::min(16, width - tx);
            uint8_t flags = 0;
            if (!consume(&flags, 1)) return false;
            ++statistics.tiles;
            if (flags & 1) { // Raw: all remaining flags are irrelevant (RFC 6143).
                const size_t count = static_cast<size_t>(tw) * th;
                if (!consume(buffer.data(), count * pixelBytes)) return false;
                for (int y = 0; y < th; ++y) for (int x = 0; x < tw; ++x) {
                    if (!paint(tx + x, ty + y, 1, 1,
                        pixel(buffer.data() + (static_cast<size_t>(y) * tw + x) * pixelBytes))) return false;
                }
                hasBackground = hasForeground = false;
                continue;
            }
            if ((flags & 0xE0) || ((flags & 4) && (flags & 16))) {
                return fail("subencoding flags are invalid");
            }
            if (flags & 2) {
                if (!consume(buffer.data(), pixelBytes)) return false;
                background = pixel(buffer.data()); hasBackground = true;
            }
            if (!hasBackground) return fail("background is not initialized");
            if (flags & 4) {
                if (!consume(buffer.data(), pixelBytes)) return false;
                foreground = pixel(buffer.data()); hasForeground = true;
            }
            if (!paint(tx, ty, tw, th, background)) return false;
            if (flags & 8) {
                uint8_t count = 0;
                if (!consume(&count, 1)) return false;
                const bool colored = (flags & 16) != 0;
                if (count && !colored && !hasForeground) return fail("foreground is not initialized");
                const size_t itemBytes = 2 + (colored ? pixelBytes : 0);
                if (!consume(buffer.data(), count * itemBytes)) return false;
                for (size_t i = 0; i < count; ++i) {
                    const uint8_t* item = buffer.data() + i * itemBytes;
                    const auto color = colored ? pixel(item) : foreground;
                    const size_t p = colored ? pixelBytes : 0;
                    const int x = item[p] >> 4, y = item[p] & 15;
                    const int w = (item[p + 1] >> 4) + 1, h = (item[p + 1] & 15) + 1;
                    if (x + w > tw || y + h > th) return fail("subrectangle is outside its tile");
                    if (!paint(tx + x, ty + y, w, h, color)) return false;
                }
            }
            if (flags & 16) hasForeground = false;
        }
    }
    return true;
}
} // namespace VncHextile
#endif
