/**
 * vnc_rfb_protocol.cpp - pure RFB/UltraVNC wire-contract helpers.
 */
#include "vnc_rfb_protocol.h"
#include "vnc_pixel_rows.h"
#include "vnc_update_flow.h"
#include "vnc_cursor_protocol.h"
#include "rdp/rdp_keymap.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <condition_variable>
#include <cstring>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <tuple>
#include <thread>
#include <utility>
#include <zlib.h>

#include <openssl/bn.h>
#include <openssl/evp.h>
#include <openssl/rand.h>

namespace {

bool isPrintableTargetByte(uint8_t value) {
    return value >= 0x21 && value <= 0x7e;
}

bool decodeNextUtf8Codepoint(std::string_view text, size_t& offset,
                             uint32_t& codepoint) {
    if (offset >= text.size()) {
        return false;
    }
    const uint8_t first = static_cast<uint8_t>(text[offset]);
    if (first <= 0x7F) {
        codepoint = first;
        ++offset;
        return true;
    }

    size_t continuationCount = 0;
    uint32_t value = 0;
    uint32_t minimum = 0;
    if (first >= 0xC2 && first <= 0xDF) {
        continuationCount = 1;
        value = first & 0x1FU;
        minimum = 0x80;
    } else if (first >= 0xE0 && first <= 0xEF) {
        continuationCount = 2;
        value = first & 0x0FU;
        minimum = 0x800;
    } else if (first >= 0xF0 && first <= 0xF4) {
        continuationCount = 3;
        value = first & 0x07U;
        minimum = 0x10000;
    } else {
        return false;
    }
    if (continuationCount > text.size() - offset - 1U) {
        return false;
    }
    for (size_t index = 1; index <= continuationCount; ++index) {
        const uint8_t continuation = static_cast<uint8_t>(text[offset + index]);
        if ((continuation & 0xC0U) != 0x80U) {
            return false;
        }
        value = (value << 6U) | (continuation & 0x3FU);
    }
    if (value < minimum || value > 0x10FFFFU ||
        (value >= 0xD800U && value <= 0xDFFFU)) {
        return false;
    }
    offset += continuationCount + 1U;
    codepoint = value;
    return true;
}

bool codepointToKeysym(uint32_t codepoint, uint32_t& keysym) {
    switch (codepoint) {
        case 0x08: keysym = 0xFF08; return true; // BackSpace
        case 0x09: keysym = 0xFF09; return true; // Tab
        case 0x0A:
        case 0x0D: keysym = 0xFF0D; return true; // Return
        case 0x1B: keysym = 0xFF1B; return true; // Escape
        case 0x7F: keysym = 0xFFFF; return true; // Delete
        default: break;
    }
    if (codepoint < 0x20U) {
        return false;
    }
    if (codepoint <= 0xFFU) {
        keysym = codepoint;
        return true;
    }
    if (codepoint <= 0x10FFFFU) {
        keysym = 0x01000000U | codepoint;
        return true;
    }
    return false;
}

void appendKeyEvent(std::vector<uint8_t>& packet, uint32_t keysym, bool pressed) {
    const auto key = VncRfbProtocol::buildKeyEvent(keysym, pressed);
    packet.insert(packet.end(), key.begin(), key.end());
}

bool checkedMultiply(size_t left, size_t right, size_t& result) {
    if (left != 0 && right > std::numeric_limits<size_t>::max() / left) {
        return false;
    }
    result = left * right;
    return true;
}

bool checkedAdd(size_t left, size_t right, size_t& result) {
    if (right > std::numeric_limits<size_t>::max() - left) {
        return false;
    }
    result = left + right;
    return true;
}

unsigned valueBits(uint16_t value) {
    unsigned bits = 0;
    while (value != 0) {
        ++bits;
        value = static_cast<uint16_t>(value >> 1);
    }
    return bits;
}

bool validPixelFormat(const VncRfbProtocol::PixelFormat& format) {
    if (!format.trueColor ||
        (format.bitsPerPixel != 8 && format.bitsPerPixel != 16 &&
         format.bitsPerPixel != 32) ||
        format.redMax == 0 || format.greenMax == 0 || format.blueMax == 0) {
        return false;
    }
    const unsigned redEnd = static_cast<unsigned>(format.redShift) + valueBits(format.redMax);
    const unsigned greenEnd =
        static_cast<unsigned>(format.greenShift) + valueBits(format.greenMax);
    const unsigned blueEnd = static_cast<unsigned>(format.blueShift) + valueBits(format.blueMax);
    return redEnd <= format.bitsPerPixel && greenEnd <= format.bitsPerPixel &&
        blueEnd <= format.bitsPerPixel;
}

bool compactUsesHighBytes(const VncRfbProtocol::PixelFormat& format) {
    return format.bitsPerPixel == 32 && format.depth <= 24 &&
        format.redShift >= 8 && format.greenShift >= 8 && format.blueShift >= 8;
}

[[maybe_unused]] bool decodePixel(const VncRfbProtocol::PixelFormat& format, const uint8_t* data,
                 size_t available, bool compact, std::array<uint8_t, 4>& rgba) {
    if (!validPixelFormat(format) || data == nullptr) {
        return false;
    }
    const size_t pixelBytes = compact ? VncRfbProtocol::compactPixelBytes(format) :
        static_cast<size_t>(format.bitsPerPixel / 8);
    if (pixelBytes == 0 || available < pixelBytes) {
        return false;
    }
    uint32_t value = 0;
    if (format.bigEndian) {
        for (size_t index = 0; index < pixelBytes; ++index) {
            value = (value << 8) | data[index];
        }
    } else {
        for (size_t index = 0; index < pixelBytes; ++index) {
            value |= static_cast<uint32_t>(data[index]) << (index * 8);
        }
    }
    if (compact && pixelBytes == 3 && compactUsesHighBytes(format)) {
        value <<= 8;
    }
    const uint32_t red = (value >> format.redShift) & format.redMax;
    const uint32_t green = (value >> format.greenShift) & format.greenMax;
    const uint32_t blue = (value >> format.blueShift) & format.blueMax;
    rgba[0] = static_cast<uint8_t>(red * 255U / format.redMax);
    rgba[1] = static_cast<uint8_t>(green * 255U / format.greenMax);
    rgba[2] = static_cast<uint8_t>(blue * 255U / format.blueMax);
    rgba[3] = 255;
    return true;
}

class ByteReader {
public:
    ByteReader(const uint8_t* data, size_t size) : data_(data), size_(size) {}

    bool readU8(uint8_t& value) {
        if (offset_ >= size_ || data_ == nullptr) {
            return false;
        }
        value = data_[offset_++];
        return true;
    }

    bool readBytes(size_t count, const uint8_t*& value) {
        if (data_ == nullptr || count > size_ - offset_) {
            return false;
        }
        value = data_ + offset_;
        offset_ += count;
        return true;
    }

    size_t remaining() const {
        return size_ - offset_;
    }

    size_t position() const {
        return offset_;
    }

    bool skip(size_t count) {
        const uint8_t* ignored = nullptr;
        return readBytes(count, ignored);
    }

private:
    const uint8_t* data_ = nullptr;
    size_t size_ = 0;
    size_t offset_ = 0;
};

inline void writePixel(uint8_t*& destination, uint32_t pixel) {
    destination[0] = static_cast<uint8_t>(pixel & 0xFFU);
    destination[1] = static_cast<uint8_t>((pixel >> 8U) & 0xFFU);
    destination[2] = static_cast<uint8_t>((pixel >> 16U) & 0xFFU);
    destination[3] = static_cast<uint8_t>((pixel >> 24U) & 0xFFU);
    destination += 4U;
}

/**
 * Decode compact pixels without repeating a component division for every
 * pixel.  Large VNC desktops negotiate 16-bit 565 pixels; the old path did
 * three integer divisions and several iterator operations for each pixel,
 * which made a full-screen ZRLE rectangle spend seconds in decodeZrleTiles on
 * API 23 hardware.  A compact-pixel lookup table turns the common 16-bit path
 * into one table load plus four stores while keeping the wire parser unchanged.
 */
class CompactPixelDecoder {
public:
    explicit CompactPixelDecoder(const VncRfbProtocol::PixelFormat& format,
                                 bool blueFirst = false)
        : format_(format), bytes_(VncRfbProtocol::compactPixelBytes(format)),
          blueFirst_(blueFirst), rowConverter_(format, true, blueFirst) {
        if (bytes_ <= 2) {
            const size_t tableSize = static_cast<size_t>(1U) << (bytes_ * 8U);
            try {
                packedPixels_.resize(tableSize);
            } catch (const std::bad_alloc&) {
                allocationFailed_ = true;
                return;
            }
            for (size_t value = 0; value < tableSize; ++value) {
                const uint32_t numericValue = static_cast<uint32_t>(value);
                const uint32_t red = (numericValue >> format_.redShift) & format_.redMax;
                const uint32_t green = (numericValue >> format_.greenShift) & format_.greenMax;
                const uint32_t blue = (numericValue >> format_.blueShift) & format_.blueMax;
                packedPixels_[value] = pack(red, green, blue);
            }
        }
    }

    bool readRaw(ByteReader& reader, size_t count, uint8_t* output) const {
        if (rowConverter_.isByteLayout()) {
            const uint8_t* bytes = nullptr;
            return reader.readBytes(count * bytes_, bytes) &&
                rowConverter_.convert(bytes, count * bytes_, output, count * 4, count);
        }
        // Keep the existing packed lookup for 8/16-bit ZRLE tiles.
        for (size_t n = 0; n < count; ++n) {
            uint32_t pixel = 0;
            if (!readPacked(reader, pixel)) return false;
            writePixel(output, pixel);
        }
        return true;
    }

    bool ready() const {
        return !allocationFailed_;
    }

    bool matches(const VncRfbProtocol::PixelFormat& format) const {
        const auto fields = [](const auto& value) {
            return std::tie(value.bitsPerPixel, value.depth, value.bigEndian, value.trueColor,
                value.redMax, value.greenMax, value.blueMax, value.redShift, value.greenShift, value.blueShift);
        };
        return fields(format_) == fields(format);
    }

    bool readPacked(ByteReader& reader, uint32_t& pixel) const {
        const uint8_t* source = nullptr;
        if (bytes_ == 0 || !reader.readBytes(bytes_, source)) {
            return false;
        }
        if (bytes_ == 2) {
            const uint32_t value = format_.bigEndian ?
                (static_cast<uint32_t>(source[0]) << 8U) | source[1] :
                static_cast<uint32_t>(source[0]) |
                    (static_cast<uint32_t>(source[1]) << 8U);
            pixel = packedPixels_[value];
            return true;
        }
        uint32_t value = 0;
        if (format_.bigEndian) {
            for (size_t index = 0; index < bytes_; ++index) {
                value = (value << 8U) | source[index];
            }
        } else {
            for (size_t index = 0; index < bytes_; ++index) {
                value |= static_cast<uint32_t>(source[index]) << (index * 8U);
            }
        }
        if (bytes_ == 3 && compactUsesHighBytes(format_)) {
            value <<= 8U;
        }
        if (bytes_ <= 2) {
            pixel = packedPixels_[value];
            return true;
        }
        const uint32_t red = (value >> format_.redShift) & format_.redMax;
        const uint32_t green = (value >> format_.greenShift) & format_.greenMax;
        const uint32_t blue = (value >> format_.blueShift) & format_.blueMax;
        pixel = pack(red, green, blue);
        return true;
    }

private:
    static uint32_t scale(uint32_t value, uint16_t maximum) {
        return static_cast<uint32_t>(value * 255U / maximum);
    }

    uint32_t pack(uint32_t red, uint32_t green, uint32_t blue) const {
        const uint32_t r = scale(red, format_.redMax);
        const uint32_t g = scale(green, format_.greenMax);
        const uint32_t b = scale(blue, format_.blueMax);
        return blueFirst_ ? b | (g << 8U) | (r << 16U) | 0xFF000000U :
            r | (g << 8U) | (b << 16U) | 0xFF000000U;
    }

    const VncRfbProtocol::PixelFormat format_;
    size_t bytes_ = 0;
    std::vector<uint32_t> packedPixels_;
    bool allocationFailed_ = false;
    bool blueFirst_ = false;
    VncPixels::RowConverter rowConverter_;
};

bool readRunLength(ByteReader& reader, size_t remainingPixels, size_t& runLength) {
    runLength = 1;
    while (true) {
        uint8_t value = 0;
        if (!reader.readU8(value) ||
            static_cast<size_t>(value) > remainingPixels - runLength) {
            return false;
        }
        runLength += value;
        if (value != 255) {
            return true;
        }
    }
}

bool decodeZrleTile(ByteReader& reader, const CompactPixelDecoder& decoder,
                    int tileWidth, int tileHeight, std::vector<uint8_t>& tile,
                    std::string& error) {
    const size_t pixelCount = static_cast<size_t>(tileWidth) * static_cast<size_t>(tileHeight);
    // Every supported subencoding writes every output pixel. Reuse the tile
    // allocation across the 64x64 tiles instead of clearing/reallocating it
    // for each tile in a large full-screen update.
    tile.resize(pixelCount * 4U);
    uint8_t subencoding = 0;
    if (!reader.readU8(subencoding)) {
        error = "VNC ZRLE tile is missing its subencoding";
        return false;
    }
    if ((subencoding >= 17 && subencoding <= 127) || subencoding == 129) {
        error = "VNC ZRLE tile uses an invalid or palette-reuse subencoding";
        return false;
    }

    if (subencoding == 0) {
        if (!decoder.readRaw(reader, pixelCount, tile.data())) {
            error = "VNC ZRLE raw tile is truncated";
            return false;
        }
        return true;
    }

    if (subencoding == 1) {
        uint32_t pixel = 0;
        if (!decoder.readPacked(reader, pixel)) {
            error = "VNC ZRLE solid tile is truncated";
            return false;
        }
        uint8_t* output = tile.data();
        for (size_t index = 0; index < pixelCount; ++index) {
            writePixel(output, pixel);
        }
        return true;
    }

    if (subencoding >= 2 && subencoding <= 16) {
        const size_t paletteSize = subencoding;
        std::array<uint32_t, 16> palette;
        for (size_t index = 0; index < paletteSize; ++index) {
            if (!decoder.readPacked(reader, palette[index])) {
                error = "VNC ZRLE packed palette is truncated";
                return false;
            }
        }
        const unsigned bitsPerIndex = paletteSize == 2 ? 1U :
            (paletteSize <= 4 ? 2U : 4U);
        const size_t rowBytes =
            (static_cast<size_t>(tileWidth) * bitsPerIndex + 7U) / 8U;
        size_t outputIndex = 0;
        for (int row = 0; row < tileHeight; ++row) {
            const uint8_t* packed = nullptr;
            if (!reader.readBytes(rowBytes, packed)) {
                error = "VNC ZRLE packed palette indexes are truncated";
                return false;
            }
            uint8_t* output = tile.data() + outputIndex * 4U;
            for (int column = 0; column < tileWidth; ++column) {
                const size_t bitOffset = static_cast<size_t>(column) * bitsPerIndex;
                const unsigned shift = 8U - bitsPerIndex -
                    static_cast<unsigned>(bitOffset % 8U);
                const uint8_t mask = static_cast<uint8_t>((1U << bitsPerIndex) - 1U);
                const size_t paletteIndex =
                    static_cast<size_t>((packed[bitOffset / 8U] >> shift) & mask);
                if (paletteIndex >= paletteSize) {
                    error = "VNC ZRLE packed palette index is out of range";
                    return false;
                }
                writePixel(output, palette[paletteIndex]);
                ++outputIndex;
            }
        }
        return true;
    }

    if (subencoding == 128) {
        size_t outputIndex = 0;
        uint8_t* output = tile.data();
        while (outputIndex < pixelCount) {
            uint32_t pixel = 0;
            if (!decoder.readPacked(reader, pixel)) {
                error = "VNC ZRLE plain RLE pixel is truncated";
                return false;
            }
            size_t runLength = 0;
            if (!readRunLength(reader, pixelCount - outputIndex, runLength)) {
                error = "VNC ZRLE plain RLE length is invalid";
                return false;
            }
            for (size_t index = 0; index < runLength; ++index) {
                writePixel(output, pixel);
                ++outputIndex;
            }
        }
        return true;
    }

    const size_t paletteSize = static_cast<size_t>(subencoding - 128);
    if (paletteSize < 2 || paletteSize > 127) {
        error = "VNC ZRLE palette RLE size is invalid";
        return false;
    }
    std::array<uint32_t, 127> palette;
    for (size_t index = 0; index < paletteSize; ++index) {
        if (!decoder.readPacked(reader, palette[index])) {
            error = "VNC ZRLE palette RLE palette is truncated";
            return false;
        }
    }
    size_t outputIndex = 0;
    uint8_t* output = tile.data();
    while (outputIndex < pixelCount) {
        uint8_t encodedIndex = 0;
        if (!reader.readU8(encodedIndex)) {
            error = "VNC ZRLE palette RLE index is truncated";
            return false;
        }
        const size_t paletteIndex = encodedIndex & 0x7FU;
        if (paletteIndex >= paletteSize) {
            error = "VNC ZRLE palette RLE index is out of range";
            return false;
        }
        size_t runLength = 1;
        if ((encodedIndex & 0x80U) != 0 &&
            !readRunLength(reader, pixelCount - outputIndex, runLength)) {
            error = "VNC ZRLE palette RLE length is invalid";
            return false;
        }
        for (size_t index = 0; index < runLength; ++index) {
            writePixel(output, palette[paletteIndex]);
            ++outputIndex;
        }
    }
    return true;
}

struct ZrleTileJob {
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
    size_t offset = 0;
    size_t size = 0;
};

bool scanZrleTile(ByteReader& reader, size_t compactBytes,
                  int tileWidth, int tileHeight, std::string& error) {
    const size_t pixelCount = static_cast<size_t>(tileWidth) *
        static_cast<size_t>(tileHeight);
    uint8_t subencoding = 0;
    if (!reader.readU8(subencoding)) {
        error = "VNC ZRLE tile is missing its subencoding";
        return false;
    }
    if ((subencoding >= 17 && subencoding <= 127) || subencoding == 129) {
        error = "VNC ZRLE tile uses an invalid or palette-reuse subencoding";
        return false;
    }
    if (subencoding == 0) {
        size_t bytes = 0;
        if (!checkedMultiply(pixelCount, compactBytes, bytes) || !reader.skip(bytes)) {
            error = "VNC ZRLE raw tile is truncated";
            return false;
        }
        return true;
    }
    if (subencoding == 1) {
        if (!reader.skip(compactBytes)) {
            error = "VNC ZRLE solid tile is truncated";
            return false;
        }
        return true;
    }
    if (subencoding >= 2 && subencoding <= 16) {
        const size_t paletteSize = subencoding;
        size_t paletteBytes = 0;
        if (!checkedMultiply(paletteSize, compactBytes, paletteBytes) ||
            !reader.skip(paletteBytes)) {
            error = "VNC ZRLE packed palette is truncated";
            return false;
        }
        const unsigned bitsPerIndex = paletteSize == 2 ? 1U :
            (paletteSize <= 4 ? 2U : 4U);
        const size_t rowBytes =
            (static_cast<size_t>(tileWidth) * bitsPerIndex + 7U) / 8U;
        size_t packedBytes = 0;
        if (!checkedMultiply(rowBytes, static_cast<size_t>(tileHeight), packedBytes) ||
            !reader.skip(packedBytes)) {
            error = "VNC ZRLE packed palette indexes are truncated";
            return false;
        }
        return true;
    }
    if (subencoding == 128) {
        size_t outputIndex = 0;
        while (outputIndex < pixelCount) {
            if (!reader.skip(compactBytes)) {
                error = "VNC ZRLE plain RLE pixel is truncated";
                return false;
            }
            size_t runLength = 0;
            if (!readRunLength(reader, pixelCount - outputIndex, runLength)) {
                error = "VNC ZRLE plain RLE length is invalid";
                return false;
            }
            outputIndex += runLength;
        }
        return true;
    }

    const size_t paletteSize = static_cast<size_t>(subencoding - 128);
    if (paletteSize < 2 || paletteSize > 127) {
        error = "VNC ZRLE palette RLE size is invalid";
        return false;
    }
    size_t paletteBytes = 0;
    if (!checkedMultiply(paletteSize, compactBytes, paletteBytes) ||
        !reader.skip(paletteBytes)) {
        error = "VNC ZRLE palette RLE palette is truncated";
        return false;
    }
    size_t outputIndex = 0;
    while (outputIndex < pixelCount) {
        uint8_t encodedIndex = 0;
        if (!reader.readU8(encodedIndex)) {
            error = "VNC ZRLE palette RLE index is truncated";
            return false;
        }
        if (static_cast<size_t>(encodedIndex & 0x7FU) >= paletteSize) {
            error = "VNC ZRLE palette RLE index is out of range";
            return false;
        }
        size_t runLength = 1;
        if ((encodedIndex & 0x80U) != 0 &&
            !readRunLength(reader, pixelCount - outputIndex, runLength)) {
            error = "VNC ZRLE palette RLE length is invalid";
            return false;
        }
        outputIndex += runLength;
    }
    return true;
}

bool buildZrleTileJobs(int width, int height, size_t compactBytes,
                       const uint8_t* data, size_t size,
                       std::vector<ZrleTileJob>& jobs, std::string& error) {
    ByteReader reader(data, size);
    try {
        const size_t columns = (static_cast<size_t>(width) + 63U) / 64U;
        const size_t rows = (static_cast<size_t>(height) + 63U) / 64U;
        size_t tileCount = 0;
        if (!checkedMultiply(columns, rows, tileCount)) {
            error = "VNC ZRLE tile count overflows";
            return false;
        }
        jobs.reserve(tileCount);
        for (int tileY = 0; tileY < height; tileY += 64) {
            const int tileHeight = std::min(64, height - tileY);
            for (int tileX = 0; tileX < width; tileX += 64) {
                const int tileWidth = std::min(64, width - tileX);
                const size_t start = reader.position();
                if (!scanZrleTile(reader, compactBytes, tileWidth, tileHeight, error)) {
                    return false;
                }
                jobs.push_back({tileX, tileY, tileWidth, tileHeight,
                                start, reader.position() - start});
            }
        }
    } catch (const std::bad_alloc&) {
        error = "VNC ZRLE tile index allocation failed";
        return false;
    }
    if (reader.remaining() != 0) {
        error = "VNC ZRLE rectangle has trailing decompressed data";
        return false;
    }
    return true;
}

void copyZrleTile(const ZrleTileJob& job, const std::vector<uint8_t>& tile,
                  uint8_t* destination, size_t destinationStride) {
    const size_t copyBytes = static_cast<size_t>(job.width) * 4U;
    for (int row = 0; row < job.height; ++row) {
        const size_t offset = static_cast<size_t>(job.y + row) * destinationStride +
            static_cast<size_t>(job.x) * 4U;
        std::memcpy(destination + offset, tile.data() + static_cast<size_t>(row) * copyBytes, copyBytes);
    }
}

struct ZrleBatch {
    const CompactPixelDecoder& decoder;
    const std::vector<ZrleTileJob>& jobs;
    const uint8_t* data;
    uint8_t* destination;
    size_t stride;
    std::string error;
    std::atomic<size_t> next {0};
    std::atomic<bool> failed {false};

    void fail(std::string& detail) noexcept {
        if (!failed.exchange(true, std::memory_order_relaxed)) error.swap(detail);
    }

    void decode(std::vector<uint8_t>& tile) {
        try {
            std::string tileError;
            while (!failed.load(std::memory_order_relaxed)) {
                const size_t index = next.fetch_add(1, std::memory_order_relaxed);
                if (index >= jobs.size()) return;
                const ZrleTileJob& job = jobs[index];
                ByteReader reader(data + job.offset, job.size);
                if (!decodeZrleTile(reader, decoder, job.width, job.height, tile, tileError) ||
                    reader.remaining() != 0) {
                    if (tileError.empty()) tileError = "VNC ZRLE tile decoder did not consume its bounded input";
                    fail(tileError);
                    return;
                }
                copyZrleTile(job, tile, destination, stride);
            }
        } catch (const std::bad_alloc&) {
            failed.store(true, std::memory_order_relaxed);
        }
    }
};

// One synchronous rectangle at a time per connection. The calling thread
// participates and waits for every worker before the input and output can move.
class ZrleWorkers {
public:
    ~ZrleWorkers() {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            stopping_ = true;
        }
        ready_.notify_all();
        for (auto& worker : workers_) {
            if (worker.joinable()) worker.join();
        }
    }

    size_t start() {
        if (started_) return workerCount_;
        started_ = true;
        const auto hardware = std::thread::hardware_concurrency();
        const size_t count = std::min<size_t>(workers_.size(), hardware == 0 ? 1 : hardware - 1);
        try {
            for (; workerCount_ < count; ++workerCount_) {
                workers_[workerCount_] = std::thread(&ZrleWorkers::work, this);
            }
        } catch (const std::system_error&) {
            // The caller and any threads already created still consume the batch.
        }
        return workerCount_;
    }

    void run(ZrleBatch& batch, std::vector<uint8_t>& tile) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            batch_ = &batch;
            remaining_ = workerCount_;
            ++generation_;
        }
        ready_.notify_all();
        batch.decode(tile);
        std::unique_lock<std::mutex> lock(mutex_);
        done_.wait(lock, [&] { return remaining_ == 0; });
        batch_ = nullptr;
    }

private:
    void work() {
        std::vector<uint8_t> tile;
        size_t seen = 0;
        std::unique_lock<std::mutex> lock(mutex_);
        while (true) {
            ready_.wait(lock, [&] { return stopping_ || generation_ != seen; });
            if (stopping_) return;
            seen = generation_;
            auto& batch = *batch_;
            lock.unlock();
            batch.decode(tile);
            lock.lock();
            if (--remaining_ == 0) done_.notify_one();
        }
    }

    std::mutex mutex_;
    std::condition_variable ready_, done_;
    std::array<std::thread, 3> workers_;
    ZrleBatch* batch_ = nullptr;
    size_t workerCount_ = 0, remaining_ = 0, generation_ = 0;
    bool started_ = false, stopping_ = false;
};

struct ZrleScratch {
    std::vector<uint8_t> tile;
    std::vector<ZrleTileJob> jobs;
    ZrleWorkers workers;
};

bool decodeZrleSerial(int width, int height, const uint8_t* data, size_t size,
                      const CompactPixelDecoder& decoder, ZrleScratch& scratch,
                      uint8_t* destination, size_t stride, std::string& error) {
    ByteReader reader(data, size);
    try {
        for (int y = 0; y < height; y += 64) {
            for (int x = 0; x < width; x += 64) {
                const ZrleTileJob tile{x, y, std::min(64, width - x), std::min(64, height - y)};
                if (!decodeZrleTile(reader, decoder, tile.width, tile.height, scratch.tile, error)) return false;
                // Preserve single-tile validation before writing output. On multi-tile error,
                // the protocol requires retiring the frame, so earlier decoded tiles are harmless.
                if (tile.width == width && tile.height == height && reader.remaining() != 0) {
                    error = "VNC ZRLE tile decoder did not consume its bounded input";
                    return false;
                }
                copyZrleTile(tile, scratch.tile, destination, stride);
            }
        }
    } catch (const std::bad_alloc&) {
        error = "VNC ZRLE tile decode allocation failed";
        return false;
    }
    if (reader.remaining() == 0) return true;
    error = "VNC ZRLE rectangle has trailing decompressed data";
    return false;
}

bool decodeZrleTilesInto(const VncRfbProtocol::PixelFormat& format,
                         int width, int height, const uint8_t* data, size_t size,
                         uint8_t* destination, size_t destinationSize,
                         size_t destinationStride, bool blueFirst, std::string& error,
                         ZrleScratch& scratch, const CompactPixelDecoder* cached = nullptr) {
    if (width <= 0 || height <= 0 || data == nullptr || size == 0 ||
        destination == nullptr || !validPixelFormat(format)) {
        error = "VNC ZRLE rectangle input is invalid";
        return false;
    }
    const size_t compactBytes = VncRfbProtocol::compactPixelBytes(format);
    size_t rowBytes = 0;
    size_t lastRowOffset = 0;
    size_t requiredBytes = 0;
    if (compactBytes == 0 ||
        !checkedMultiply(static_cast<size_t>(width), 4U, rowBytes) ||
        destinationStride < rowBytes ||
        !checkedMultiply(static_cast<size_t>(height - 1), destinationStride,
                         lastRowOffset) ||
        !checkedAdd(lastRowOffset, rowBytes, requiredBytes) ||
        destinationSize < requiredBytes) {
        error = "VNC ZRLE destination is too small";
        return false;
    }

    std::optional<CompactPixelDecoder> localDecoder;
    if (cached == nullptr) cached = &localDecoder.emplace(format, blueFirst);
    const auto& decoder = *cached;
    if (!decoder.ready()) {
        error = "VNC ZRLE pixel lookup allocation failed";
        return false;
    }
    size_t pixelCount = 0;
    if (!checkedMultiply(static_cast<size_t>(width), static_cast<size_t>(height), pixelCount)) {
        error = "VNC ZRLE rectangle size overflows";
        return false;
    }
    const auto columns = (static_cast<size_t>(width) + 63U) / 64U;
    const auto rows = (static_cast<size_t>(height) + 63U) / 64U;
    if (pixelCount < 256U * 1024U || columns * rows < 8U || scratch.workers.start() == 0) {
        return decodeZrleSerial(width, height, data, size, decoder, scratch,
            destination, destinationStride, error);
    }

    scratch.jobs.clear();
    if (!buildZrleTileJobs(width, height, compactBytes, data, size, scratch.jobs, error)) return false;
    ZrleBatch batch{decoder, scratch.jobs, data, destination, destinationStride, {}};
    scratch.workers.run(batch, scratch.tile);
    if (!batch.failed.load(std::memory_order_relaxed)) return true;
    error = batch.error.empty() ? "VNC ZRLE tile decode allocation failed" : std::move(batch.error);
    return false;
}

} // namespace

namespace VncRfbProtocol {

bool protocolBannerIsSupported(const uint8_t* data, size_t size) {
    if (data == nullptr || size != kProtocolVersionBytes ||
        std::memcmp(data, "RFB ", 4) != 0 || data[11] != '\n' ||
        data[4] != '0' || data[5] != '0' || data[6] != '3' || data[7] != '.') {
        return false;
    }
    for (size_t i = 8; i < 11; ++i) {
        if (data[i] < '0' || data[i] > '9') { return false; }
    }
    const int minor = (data[8] - '0') * 100 + (data[9] - '0') * 10 + (data[10] - '0');
    return minor >= 3;
}

} // namespace VncRfbProtocol

namespace VncRfbProtocol {

uint32_t keySymForHarmonyCode(uint32_t keyCode) {
    // HarmonyOS KeyCode values used by RemoteDesktop.ets. The mapper lives in
    // native VNC code so RDP scancodes and RustDesk private codes never leak
    // into the VNC protocol.
    // Second media code set (KEYCODE_NEXT/PLAYPAUSE/PREVIOUS/STOPCD) → media keys.
    if (keyCode == 2629) keyCode = 12;
    else if (keyCode == 2630) keyCode = 10;
    else if (keyCode == 2631) keyCode = 13;
    else if (keyCode == 2632) keyCode = 11;
    if (keyCode >= 2000 && keyCode <= 2009) return '0' + (keyCode - 2000);
    if (keyCode >= 2017 && keyCode <= 2042) return 'a' + (keyCode - 2017);
    if (keyCode >= 2090 && keyCode <= 2101) return 0xFFBE + (keyCode - 2090);
    if (keyCode >= 2816 && keyCode <= 2827) return 0xFFCA + (keyCode - 2816);
    if (keyCode >= 2103 && keyCode <= 2112) return 0xFFB0 + (keyCode - 2103);
    switch (keyCode) {
        case 10: return 0x1008FF14; // XF86AudioPlay
        case 11: return 0x1008FF15; // XF86AudioStop
        case 22: return 0x1008FF12; // XF86AudioMute
        case 12: return 0x1008FF17; // XF86AudioNext
        case 13: return 0x1008FF16; // XF86AudioPrev
        case 16: return 0x1008FF13; // XF86AudioRaiseVolume
        case 17: return 0x1008FF11; // XF86AudioLowerVolume
        case 2045: return 0xFFE9; // Alt left
        case 2046: return 0xFFEA; // Alt right
        case 2047: return 0xFFE1; // Shift left
        case 2048: return 0xFFE2; // Shift right
        case 2049: return 0xFF09;
        case 2050: return 0x20;
        case 2054: return 0xFF0D;
        case 2055: return 0xFF08;
        case 2067: return 0xFF67;
        case 2068: return 0xFF55;
        case 2069: return 0xFF56;
        case 2070: return 0xFF1B;
        case 2071: return 0xFFFF;
        case 2072: return 0xFFE3;
        case 2073: return 0xFFE4;
        case 2074: return 0xFFE5;
        case 2075: return 0xFF14;
        case 2076: return 0xFFEB;
        case 2077: return 0xFFEC;
        case 2081: return 0xFF50;
        case 2082: return 0xFF57;
        case 2083: return 0xFF63;
        case 2102: return 0xFF7F;
        case 2079: return 0xFF61; // Print Screen / SysRq
        case 2080: return 0xFF13; // Pause / Break
        case 2113: return 0xFFAF; // Keypad divide
        case 2114: return 0xFFAA; // Keypad multiply
        case 2115: return 0xFFAD; // Keypad subtract
        case 2116: return 0xFFAB; // Keypad add
        case 2117: return 0xFFAE; // Keypad decimal
        case 2118: return 0xFFAC; // Keypad separator/comma
        case 2119: return 0xFF8D; // Keypad enter
        case 2120: return 0xFFBD; // Keypad equals
        case 2121: return '('; // Keypad left parenthesis (X11 has no KP_ keysym for it)
        case 2122: return ')'; // Keypad right parenthesis
        // ISO / JIS / Korean keys.
        case 2601: return 0xFF2A; // Zenkaku_Hankaku
        case 2602: return '<';    // ISO 102nd key (US-ISO less-than position)
        case 2603: return '\\';   // JIS Ro (backslash/underscore key)
        case 2606: return 0xFF23; // Henkan
        case 2607: return 0xFF27; // Hiragana_Katakana
        case 2608: return 0xFF22; // Muhenkan
        case 2613: return 0xFF31; // Hangul
        case 2614: return 0xFF34; // Hangul_Hanja
        case 2615: return '\\';  // Yen key: backslash in the X jp layout and on Japanese Windows
        case 2078: return 0;      // Fn is a local layer selector, not an RFB key
        case 2012: return 0xFF52;
        case 2013: return 0xFF54;
        case 2014: return 0xFF51;
        case 2015: return 0xFF53;
        case 2043: return ',';
        case 2044: return '.';
        case 2056: return '`';
        case 2057: return '-';
        case 2058: return '=';
        case 2059: return '[';
        case 2060: return ']';
        case 2061: return '\\';
        case 2062: return ';';
        case 2063: return '\'';
        case 2064: return '/';
        case 2065: return '@';
        case 2066: return '+';
        case 0x10039: return 0xFFE5;
        // Printable keysyms (ASCII/Latin-1/0x01000000+) arrive pre-resolved from ArkTS.
        // An unmapped Harmony key code (2000-2999) or a control character is not a
        // keysym: sending it typed private-use or Arabic characters on the remote.
        default:
            if (keyCode >= 2000 && keyCode < 3000) return 0;
            if (keyCode < 0x20) return 0;
            return keyCode <= 0x10FFFF || (keyCode >= 0x01000000 && keyCode <= 0x0110FFFF) ? keyCode : 0;
    }
}

KeyEvent buildKeyEvent(uint32_t keysym, bool pressed) {
    return {4, static_cast<uint8_t>(pressed), 0, 0,
        static_cast<uint8_t>(keysym >> 24), static_cast<uint8_t>(keysym >> 16),
        static_cast<uint8_t>(keysym >> 8), static_cast<uint8_t>(keysym)};
}

PhysicalKeyEvent buildPhysicalKeyEvent(uint32_t keyCode, bool pressed, bool qemuExtended) {
    PhysicalKeyEvent packet;
    const uint32_t keysym = keySymForHarmonyCode(keyCode);
    uint8_t xtCode = 0;
    // IME/soft-symbol keys remain keysyms. The shared physical table is XT
    // Set 1, with E0 extended bytes represented as a separate prefix.
    if (qemuExtended && rdpSymbolKeyText(keyCode) == 0 && keyCode != 2120) {
        const uint32_t scan = mapHarmonyKeyCodeToRdpScancode(keyCode);
        if (keyCode == 2079) xtCode = 0x54;
        else if (isHarmonyPauseKeyCode(keyCode)) xtCode = 0xc6;
        else if (scan != 0 && scan < 0x7f) xtCode = static_cast<uint8_t>(scan);
        else if ((scan & 0xff80U) == 0xe000U && (scan & 0x7fU) < 0x7fU) {
            xtCode = 0x80U | static_cast<uint8_t>(scan);
        }
    }
    if (xtCode != 0) {
        packet.bytes = {255, 0, 0, static_cast<uint8_t>(pressed),
            static_cast<uint8_t>(keysym >> 24), static_cast<uint8_t>(keysym >> 16),
            static_cast<uint8_t>(keysym >> 8), static_cast<uint8_t>(keysym), 0, 0, 0, xtCode};
        packet.length = packet.bytes.size();
    } else if (keysym != 0) {
        const auto standard = buildKeyEvent(keysym, pressed);
        std::copy(standard.begin(), standard.end(), packet.bytes.begin());
        packet.length = standard.size();
    }
    return packet;
}

uint8_t clientInitSharedFlag() {
    return 1;
}

int normalizeRfbMinor(int advertisedMinor) {
    if (advertisedMinor == 7) return 7;
    if (advertisedMinor == 8) return 8;
    if (advertisedMinor == kAppleRfbMinor) return 8;
    return 3;
}

bool isAppleRfbMinor(int advertisedMinor) {
    return advertisedMinor == kAppleRfbMinor;
}

uint8_t selectSecurityType(const std::vector<uint8_t>& offered, bool hasUsername,
                           bool hasPassword, bool allowNone, bool requireRsaAes) {
    const auto has = [&offered](uint8_t type) {
        return std::find(offered.begin(), offered.end(), type) != offered.end();
    };
    if (requireRsaAes) {
        if (!hasPassword) return 0;
        for (uint8_t type : {kSecurityTypeRa2_256, kSecurityTypeRa2, kSecurityTypeRa2ne_256,
                             kSecurityTypeRa2ne}) {
            if (has(type)) return type;
        }
        return 0;
    }
    if (hasUsername && hasPassword && has(kSecurityTypeAppleRemoteDesktop)) {
        return kSecurityTypeAppleRemoteDesktop;
    }
    if (hasPassword) {
        for (uint8_t type : {kSecurityTypeRa2_256, kSecurityTypeRa2, kSecurityTypeRa2ne_256,
                             kSecurityTypeRa2ne}) {
            if (has(type)) return type;
        }
    }
    if (hasPassword && has(kSecurityTypeVncAuth)) return kSecurityTypeVncAuth;
    if (allowNone && has(kSecurityTypeNone)) return kSecurityTypeNone;
    return 0;
}

bool securityPolicyRequiresRsaAesSession(const std::string& policy, bool tls) {
    return !tls && (policy.empty() || policy == "secure_only");
}

bool isRealVncSecurityType(uint8_t type) {
    return (type >= 3 && type <= 15) || type >= 128;
}

std::string securityTypeList(const std::vector<uint8_t>& offered) {
    std::string list;
    for (uint8_t type : offered) {
        if (!list.empty()) list += ',';
        list += std::to_string(static_cast<int>(type));
    }
    return list.empty() ? "none" : list;
}

std::array<uint8_t, kArdCredentialBlockBytes> buildArdCredentialBlock(
    const std::string& username, const std::string& password,
    const uint8_t* filler) {
    std::array<uint8_t, kArdCredentialBlockBytes> block {};
    if (filler != nullptr) {
        std::memcpy(block.data(), filler, block.size());
    }
    constexpr size_t kHalf = kArdCredentialBlockBytes / 2;
    const size_t userBytes = std::min<size_t>(username.size(), kHalf - 1);
    const size_t passBytes = std::min<size_t>(password.size(), kHalf - 1);
    std::memcpy(block.data(), username.data(), userBytes);
    block[userBytes] = 0;
    std::memcpy(block.data() + kHalf, password.data(), passBytes);
    block[kHalf + passBytes] = 0;
    return block;
}

namespace {

struct BnCtxDeleter { void operator()(BN_CTX* value) const { BN_CTX_free(value); } };
struct BnDeleter { void operator()(BIGNUM* value) const { BN_clear_free(value); } };
struct CipherDeleter {
    void operator()(EVP_CIPHER_CTX* value) const { EVP_CIPHER_CTX_free(value); }
};
struct DigestDeleter { void operator()(EVP_MD_CTX* value) const { EVP_MD_CTX_free(value); } };
using BnPtr = std::unique_ptr<BIGNUM, BnDeleter>;

void secureWipe(void* data, size_t size) {
    if (data != nullptr && size > 0) OPENSSL_cleanse(data, size);
}

} // namespace

bool buildArdAuthResponse(uint16_t generator, const uint8_t* prime,
                          const uint8_t* peerPublicKey, size_t keyLen,
                          const std::string& username, const std::string& password,
                          std::vector<uint8_t>& response, std::string& error,
                          const uint8_t* testPrivateKey, size_t testPrivateKeyLen,
                          const uint8_t* testFiller) {
    response.clear();
    if (prime == nullptr || peerPublicKey == nullptr || keyLen == 0 ||
        keyLen > kArdMaxKeyBytes || generator < 2) {
        error = "ARD Diffie-Hellman parameters are invalid";
        return false;
    }
    std::unique_ptr<BN_CTX, BnCtxDeleter> ctx(BN_CTX_new());
    BnPtr p(BN_bin2bn(prime, static_cast<int>(keyLen), nullptr));
    BnPtr peer(BN_bin2bn(peerPublicKey, static_cast<int>(keyLen), nullptr));
    BnPtr g(BN_new());
    BnPtr priv(BN_new());
    BnPtr pub(BN_new());
    BnPtr secret(BN_new());
    BnPtr pMinusOne(BN_new());
    if (!ctx || !p || !peer || !g || !priv || !pub || !secret || !pMinusOne ||
        BN_set_word(g.get(), generator) != 1) {
        error = "ARD Diffie-Hellman allocation failed";
        return false;
    }
    // Reject a degenerate group or peer key (0, 1, p-1, >= p), which would
    // make the shared secret predictable.
    if (BN_num_bits(p.get()) < 64 || !BN_is_odd(p.get()) ||
        BN_copy(pMinusOne.get(), p.get()) == nullptr ||
        BN_sub_word(pMinusOne.get(), 1) != 1 ||
        BN_cmp(g.get(), pMinusOne.get()) >= 0 ||
        BN_is_zero(peer.get()) || BN_is_one(peer.get()) ||
        BN_cmp(peer.get(), pMinusOne.get()) >= 0) {
        error = "ARD Diffie-Hellman group or server key is invalid";
        return false;
    }
    if (testPrivateKey != nullptr && testPrivateKeyLen > 0) {
        if (BN_bin2bn(testPrivateKey, static_cast<int>(testPrivateKeyLen), priv.get()) == nullptr) {
            error = "ARD Diffie-Hellman private key is invalid";
            return false;
        }
    } else if (BN_priv_rand_range(priv.get(), pMinusOne.get()) != 1) {
        error = "ARD Diffie-Hellman random key generation failed";
        return false;
    }
    if (BN_is_zero(priv.get()) || BN_is_one(priv.get())) {
        if (BN_set_word(priv.get(), 2) != 1) {
            error = "ARD Diffie-Hellman private key is invalid";
            return false;
        }
    }
    BN_set_flags(priv.get(), BN_FLG_CONSTTIME);
    if (BN_mod_exp(pub.get(), g.get(), priv.get(), p.get(), ctx.get()) != 1 ||
        BN_mod_exp(secret.get(), peer.get(), priv.get(), p.get(), ctx.get()) != 1) {
        error = "ARD Diffie-Hellman exponentiation failed";
        return false;
    }
    std::vector<uint8_t> secretBytes(keyLen, 0);
    std::vector<uint8_t> publicBytes(keyLen, 0);
    if (BN_bn2binpad(secret.get(), secretBytes.data(), static_cast<int>(keyLen)) < 0 ||
        BN_bn2binpad(pub.get(), publicBytes.data(), static_cast<int>(keyLen)) < 0) {
        secureWipe(secretBytes.data(), secretBytes.size());
        error = "ARD Diffie-Hellman key encoding failed";
        return false;
    }
    uint8_t key[EVP_MAX_MD_SIZE] = {0};
    unsigned int keyBytes = 0;
    {
        std::unique_ptr<EVP_MD_CTX, DigestDeleter> md(EVP_MD_CTX_new());
        const bool ok = md && EVP_DigestInit_ex(md.get(), EVP_md5(), nullptr) == 1 &&
            EVP_DigestUpdate(md.get(), secretBytes.data(), secretBytes.size()) == 1 &&
            EVP_DigestFinal_ex(md.get(), key, &keyBytes) == 1 && keyBytes == 16;
        secureWipe(secretBytes.data(), secretBytes.size());
        if (!ok) {
            secureWipe(key, sizeof(key));
            error = "ARD MD5 key derivation failed";
            return false;
        }
    }
    std::array<uint8_t, kArdCredentialBlockBytes> filler {};
    if (testFiller != nullptr) {
        std::memcpy(filler.data(), testFiller, filler.size());
    } else if (RAND_bytes(filler.data(), static_cast<int>(filler.size())) != 1) {
        secureWipe(key, sizeof(key));
        error = "ARD credential padding generation failed";
        return false;
    }
    std::array<uint8_t, kArdCredentialBlockBytes> block =
        buildArdCredentialBlock(username, password, filler.data());
    secureWipe(filler.data(), filler.size());
    std::vector<uint8_t> ciphertext(kArdCredentialBlockBytes + 16, 0);
    int written = 0;
    int finalWritten = 0;
    std::unique_ptr<EVP_CIPHER_CTX, CipherDeleter> cipher(EVP_CIPHER_CTX_new());
    const bool encrypted = cipher &&
        EVP_EncryptInit_ex(cipher.get(), EVP_aes_128_ecb(), nullptr, key, nullptr) == 1 &&
        EVP_CIPHER_CTX_set_padding(cipher.get(), 0) == 1 &&
        EVP_EncryptUpdate(cipher.get(), ciphertext.data(), &written, block.data(),
                          static_cast<int>(block.size())) == 1 &&
        EVP_EncryptFinal_ex(cipher.get(), ciphertext.data() + written, &finalWritten) == 1 &&
        written + finalWritten == static_cast<int>(kArdCredentialBlockBytes);
    secureWipe(key, sizeof(key));
    secureWipe(block.data(), block.size());
    if (!encrypted) {
        secureWipe(ciphertext.data(), ciphertext.size());
        error = "ARD AES credential encryption failed";
        return false;
    }
    ciphertext.resize(kArdCredentialBlockBytes);
    response = std::move(ciphertext);
    response.insert(response.end(), publicBytes.begin(), publicBytes.end());
    return true;
}

bool keepsLocalCursorDuringBootstrap(int negotiatedMinor) {
    return negotiatedMinor <= 3;
}

bool securityResultExpected(int negotiatedMinor, uint8_t selectedSecurityType) {
    if (selectedSecurityType != 1) return true;
    return negotiatedMinor == 8;
}

std::vector<uint8_t> buildFramebufferUpdateRequest(bool incremental,
                                                   uint16_t width,
                                                   uint16_t height) {
    return {
        3,
        static_cast<uint8_t>(incremental ? 1 : 0),
        0,
        0,
        0,
        0,
        static_cast<uint8_t>(width >> 8),
        static_cast<uint8_t>(width),
        static_cast<uint8_t>(height >> 8),
        static_cast<uint8_t>(height),
    };
}

namespace {
std::vector<uint8_t> buildPointerButtonBurst(int buttonMask, int x, int y, int delta,
                                             int positiveBit, int negativeBit,
                                             int framebufferWidth, int framebufferHeight) {
    if (delta == 0) {
        return {};
    }
    const int64_t magnitude = delta > 0 ? static_cast<int64_t>(delta) :
        -static_cast<int64_t>(delta);
    const int steps = static_cast<int>(std::min<int64_t>(kMaxWheelBurstSteps, magnitude));
    const int preservedButtons = buttonMask & 0x87;
    const int wheelBit = delta > 0 ? positiveBit : negativeBit;
    const int maxX = std::max(0, framebufferWidth - 1);
    const int maxY = std::max(0, framebufferHeight - 1);
    const int clampedX = std::max(0, std::min(x, maxX));
    const int clampedY = std::max(0, std::min(y, maxY));
    std::vector<uint8_t> packets(static_cast<size_t>(steps) * 12U, 0);
    for (int index = 0; index < steps; ++index) {
        const size_t offset = static_cast<size_t>(index) * 12U;
        packets[offset] = 5;
        packets[offset + 1] = static_cast<uint8_t>(preservedButtons | wheelBit);
        packets[offset + 2] = static_cast<uint8_t>(clampedX >> 8);
        packets[offset + 3] = static_cast<uint8_t>(clampedX);
        packets[offset + 4] = static_cast<uint8_t>(clampedY >> 8);
        packets[offset + 5] = static_cast<uint8_t>(clampedY);
        packets[offset + 6] = 5;
        packets[offset + 7] = static_cast<uint8_t>(preservedButtons);
        packets[offset + 8] = static_cast<uint8_t>(clampedX >> 8);
        packets[offset + 9] = static_cast<uint8_t>(clampedX);
        packets[offset + 10] = static_cast<uint8_t>(clampedY >> 8);
        packets[offset + 11] = static_cast<uint8_t>(clampedY);
    }
    return packets;
}
}  // namespace

std::vector<uint8_t> buildPointerWheelBurst(int buttonMask, int x, int y,
                                            int delta, int framebufferWidth,
                                            int framebufferHeight) {
    // Button 4 (bit 3) scrolls up for a positive delta, button 5 (bit 4) down.
    return buildPointerButtonBurst(buttonMask, x, y, delta, 8, 16, framebufferWidth, framebufferHeight);
}

std::vector<uint8_t> buildPointerEvent(int buttonMask, int x, int y, bool extendedMouseButtons) {
    const uint16_t px = static_cast<uint16_t>(std::max(0, std::min(x, 0xFFFF)));
    const uint16_t py = static_cast<uint16_t>(std::max(0, std::min(y, 0xFFFF)));
    const int sideButtons = buttonMask & (kPointerBackBit | kPointerForwardBit);
    if (extendedMouseButtons && sideButtons != 0) {
        return {5, static_cast<uint8_t>(0x80 | (buttonMask & 0x7F)),
                static_cast<uint8_t>(px >> 8), static_cast<uint8_t>(px),
                static_cast<uint8_t>(py >> 8), static_cast<uint8_t>(py),
                static_cast<uint8_t>(sideButtons >> 7)};
    }
    return {5, static_cast<uint8_t>(buttonMask & 0xFF),
            static_cast<uint8_t>(px >> 8), static_cast<uint8_t>(px),
            static_cast<uint8_t>(py >> 8), static_cast<uint8_t>(py)};
}

std::vector<uint8_t> buildPointerHorizontalWheelBurst(int buttonMask, int x, int y,
                                                      int delta, int framebufferWidth,
                                                      int framebufferHeight) {
    // Button 7 (bit 6) scrolls right for a positive delta, button 6 (bit 5) left.
    return buildPointerButtonBurst(buttonMask, x, y, delta, 64, 32, framebufferWidth, framebufferHeight);
}

int effectiveTrueColorDepth(const std::string& requestedDepth,
                            const std::string& qualityPreset,
                            uint64_t desktopPixels,
                            int negotiatedMinor, bool tightJpeg) {
    int requested = 32;
    if (requestedDepth == "8") {
        requested = 8;
    } else if (requestedDepth == "16") {
        requested = 16;
    } else if (requestedDepth == "32" || qualityPreset == "quality" || tightJpeg) {
        requested = 32;
    } else if (qualityPreset == "speed") {
        requested = 8;
    } else if (desktopPixels > 4ULL * 1024ULL * 1024ULL) {
        requested = 16;
    }
    // Apple Screen Sharing advertises RFB 3.3 but closes the socket immediately
    // after receiving RGB332 followed by the initial framebuffer request. RFB
    // offers no pixel-format capability probe, so keep legacy 3.3 peers on the
    // proven RGB565 path instead of making the session unusable.
    if (negotiatedMinor <= 3 && requested == 8) {
        return 16;
    }
    return requested;
}

std::vector<uint8_t> buildSetPixelFormat(int colorDepth) {
    if (colorDepth == 8) {
        return {
            0, 0, 0, 0,
            8, 8, 0, 1,
            0, 7, 0, 7, 0, 3,
            5, 2, 0,
            0, 0, 0,
        };
    }
    if (colorDepth == 16) {
        return {
            0, 0, 0, 0,
            16, 16, 0, 1,
            0, 31, 0, 63, 0, 31,
            11, 5, 0,
            0, 0, 0,
        };
    }
    return {
        0, 0, 0, 0,
        32, 24, 0, 1,
        0, 255, 0, 255, 0, 255,
        16, 8, 0,
        0, 0, 0,
    };
}

std::vector<uint8_t> buildSetEncodings(const std::string& preferredEncoding, int jpegQuality,
                                      bool flowExtensions, bool desktopExtensions, bool extendedClipboard) {
    if (jpegQuality < -1 || jpegQuality > 9 || (jpegQuality >= 0 && preferredEncoding != "tight")) return {};
    std::vector<int32_t> requested;
    if (preferredEncoding == "tight") {
        requested.push_back(kTightEncoding);
        requested.push_back(kZrleEncoding);
        requested.push_back(kHextileEncoding);
    } else if (preferredEncoding == "hextile") {
        requested.push_back(kHextileEncoding);
        requested.push_back(kZrleEncoding);
    } else if (preferredEncoding == "auto" || preferredEncoding == "zrle") {
        requested.push_back(kZrleEncoding);
        requested.push_back(kHextileEncoding);
    } else if (preferredEncoding != "raw") {
        return {};
    }
    requested.push_back(kCopyRectEncoding);
    requested.push_back(kRawEncoding);
    requested.push_back(VncCursorProtocol::kEncoding);
    requested.push_back(kDesktopSizeEncoding);
    if (desktopExtensions) {
        requested.push_back(kExtendedDesktopSizeEncoding);
        requested.push_back(kQemuExtendedKeyEncoding);
    }
    requested.push_back(kLastRectEncoding);
    // UltraVNC ignores unknown encodings; this pseudo-encoding is the
    // documented capability request for its monitor-info server message.
    requested.push_back(kUltraVncMonitorInfoEncoding);
    // Mouse side buttons 8/9; servers ignore unknown pseudo-encodings. Kept before the JPEG quality level.
    requested.push_back(kExtendedMouseButtonsEncoding);
    if (jpegQuality >= 0) requested.push_back(-32 + jpegQuality);
    if (flowExtensions) {
        requested.push_back(VncFlow::kFenceEncoding);
        requested.push_back(VncFlow::kContinuousEncoding);
    }
    if (extendedClipboard) requested.push_back(Clipboard::kEncoding);

    std::vector<uint8_t> packet;
    packet.reserve(4U + requested.size() * 4U);
    packet.push_back(2);
    packet.push_back(0);
    packet.push_back(static_cast<uint8_t>(requested.size() >> 8));
    packet.push_back(static_cast<uint8_t>(requested.size()));
    for (int32_t encoding : requested) {
        const uint32_t value = static_cast<uint32_t>(encoding);
        packet.push_back(static_cast<uint8_t>(value >> 24));
        packet.push_back(static_cast<uint8_t>(value >> 16));
        packet.push_back(static_cast<uint8_t>(value >> 8));
        packet.push_back(static_cast<uint8_t>(value));
    }
    return packet;
}

namespace Clipboard {
namespace {
uint32_t readU32(const uint8_t* bytes) {
    return (uint32_t{bytes[0]} << 24) | (uint32_t{bytes[1]} << 16) |
           (uint32_t{bytes[2]} << 8) | uint32_t{bytes[3]};
}

void appendU32(std::vector<uint8_t>& bytes, uint32_t word) {
    for (const auto shift : {24, 16, 8, 0}) bytes.push_back(static_cast<uint8_t>(word >> shift));
}

std::vector<uint8_t> header(uint32_t flags, size_t dataBytes) {
    std::vector<uint8_t> packet{6, 0, 0, 0};
    appendU32(packet, 0U - static_cast<uint32_t>(4 + dataBytes));
    appendU32(packet, flags);
    return packet;
}

bool validText(std::string_view text) {
    for (size_t offset = 0; offset < text.size();) {
        uint32_t codepoint = 0;
        if (!decodeNextUtf8Codepoint(text, offset, codepoint) || codepoint == 0) return false;
    }
    return true;
}

bool syncFlushed(const std::vector<uint8_t>& body) {
    // TigerVNC ends its per-message stream with Z_SYNC_FLUSH rather than
    // Z_FINISH. A truncated stream without this boundary is still invalid.
    constexpr std::array<uint8_t, 4> marker{0, 0, 255, 255};
    return body.size() >= 4 + marker.size() &&
        std::equal(marker.begin(), marker.end(), body.end() - marker.size());
}
} // namespace

bool parseMessage(const std::vector<uint8_t>& body, Message& message) {
    if (body.size() < 4) return false;
    const uint32_t flags = readU32(body.data());
    const uint32_t action = flags & kActionMask;
    message = {flags, 0};
    if ((action & kCaps) != 0) {
        size_t formats = 0;
        for (uint32_t bits = flags & kFormatMask; bits; bits &= bits - 1) ++formats;
        if (body.size() != 4 + formats * 4) return false;
        if (flags & kText) message.unsolicitedTextBytes = readU32(body.data() + 4);
        return true;
    }
    if (action == kProvide) return body.size() > 4;
    return body.size() == 4 && (action == kNotify || action == kRequest || action == kPeek);
}

std::vector<uint8_t> buildControl(uint32_t flags) {
    const bool advertiseText = (flags & (kCaps | kText)) == (kCaps | kText);
    auto packet = header(flags, advertiseText ? 4 : 0);
    if (advertiseText) appendU32(packet, 0); // Request text explicitly instead of receiving unsolicited bytes.
    return packet;
}

bool makeWireText(std::string_view text, std::string& wire) {
    if (text.size() >= kMaxTextBytes || !validText(text)) return false;
    wire.clear();
    wire.reserve(text.size() + 1);
    for (size_t offset = 0; offset < text.size(); ++offset) {
        if (text[offset] == '\r' || text[offset] == '\n') {
            if (text[offset] == '\r' && offset + 1 < text.size() && text[offset + 1] == '\n') ++offset;
            wire.append("\r\n");
        } else {
            wire.push_back(text[offset]);
        }
        if (wire.size() >= kMaxTextBytes) return false;
    }
    wire.push_back('\0');
    return true;
}

std::vector<uint8_t> buildProvide(const std::string& wireText) {
    if (wireText.empty() || wireText.size() > kMaxTextBytes || wireText.back() != '\0') return {};
    std::vector<uint8_t> plain;
    plain.reserve(4 + wireText.size());
    appendU32(plain, static_cast<uint32_t>(wireText.size()));
    plain.insert(plain.end(), wireText.begin(), wireText.end());
    uLongf compressedBytes = compressBound(static_cast<uLong>(plain.size()));
    std::vector<uint8_t> compressed(compressedBytes);
    if (compress2(compressed.data(), &compressedBytes, plain.data(),
                  static_cast<uLong>(plain.size()), Z_DEFAULT_COMPRESSION) != Z_OK) {
        return {};
    }
    auto packet = header(kText | kProvide, compressedBytes);
    packet.insert(packet.end(), compressed.begin(), compressed.begin() + compressedBytes);
    return packet;
}

bool decodeProvide(const std::vector<uint8_t>& body, std::string& text) {
    if (body.size() <= 4 || body.size() > kMaxMessageBytes ||
        readU32(body.data()) != (kText | kProvide)) {
        return false;
    }
    z_stream stream{};
    if (inflateInit(&stream) != Z_OK) return false;
    struct EndInflate {
        z_stream& stream;
        ~EndInflate() { inflateEnd(&stream); }
    } end{stream};
    stream.next_in = const_cast<Bytef*>(body.data() + 4);
    stream.avail_in = static_cast<uInt>(body.size() - 4);
    std::array<uint8_t, 4> sizeBytes{};
    stream.next_out = sizeBytes.data();
    stream.avail_out = static_cast<uInt>(sizeBytes.size());
    if (inflate(&stream, Z_SYNC_FLUSH) != Z_OK || stream.avail_out != 0) return false;
    const size_t textBytes = readU32(sizeBytes.data());
    if (textBytes == 0 || textBytes > kMaxTextBytes) return false;

    // One extra output byte catches undeclared decoded data without ever
    // inflating a multi-format or oversized clipboard into memory.
    std::string plain(textBytes + 1, '\0');
    stream.next_out = reinterpret_cast<Bytef*>(plain.data());
    stream.avail_out = static_cast<uInt>(plain.size());
    const int status = inflate(&stream, Z_SYNC_FLUSH);
    if (stream.avail_in != 0 || stream.avail_out != 1 || plain[textBytes - 1] != '\0' ||
        (status != Z_STREAM_END && (status != Z_OK || !syncFlushed(body)))) {
        return false;
    }
    const std::string_view wire(plain.data(), textBytes - 1);
    if (!validText(wire)) return false;
    text.clear();
    text.reserve(wire.size());
    for (size_t offset = 0; offset < wire.size(); ++offset) {
        if (wire[offset] == '\r') {
            if (offset + 1 < wire.size() && wire[offset + 1] == '\n') ++offset;
            text.push_back('\n');
        } else {
            text.push_back(wire[offset]);
        }
    }
    return true;
}
} // namespace Clipboard

std::vector<uint8_t> buildUltraVncSetMonitor(uint8_t monitor) {
    return {kUltraVncSetMonitorMessage, monitor, 0, 0};
}

bool parseUltraVncMonitorInfo(const uint8_t* data, size_t size,
                              uint8_t& monitorCount) {
    if (data == nullptr || size != 3U) {
        return false;
    }
    monitorCount = data[0];
    return true;
}

bool canSendTextInput(bool viewOnly, bool clipboardEnabled, bool connected) {
    (void)clipboardEnabled;
    return !viewOnly && connected;
}

bool buildTextKeyEvents(const std::string& text, std::vector<uint8_t>& packet,
                        std::string& error) {
    packet.clear();
    error.clear();
    if (text.empty()) {
        return true;
    }

    std::vector<uint8_t> candidate;
    try {
        candidate.reserve(std::min(
            text.size(), kMaxTextInputCodepoints) * static_cast<size_t>(16));
    } catch (const std::bad_alloc&) {
        error = "VNC text input allocation failed";
        return false;
    }

    size_t offset = 0;
    size_t codepointCount = 0;
    while (offset < text.size()) {
        if (++codepointCount > kMaxTextInputCodepoints) {
            error = "VNC text input exceeds the safe codepoint limit";
            return false;
        }
        uint32_t codepoint = 0;
        if (!decodeNextUtf8Codepoint(text, offset, codepoint)) {
            error = "VNC text input is not valid UTF-8";
            return false;
        }
        uint32_t keysym = 0;
        if (!codepointToKeysym(codepoint, keysym)) {
            error = "VNC text input contains an unsupported control character";
            return false;
        }
        try {
            appendKeyEvent(candidate, keysym, true);
            appendKeyEvent(candidate, keysym, false);
        } catch (const std::bad_alloc&) {
            error = "VNC text input allocation failed";
            return false;
        }
    }
    packet.swap(candidate);
    return true;
}

int normalizeFrameRateLimit(int frameRateLimit) {
    return frameRateLimit == 0 || frameRateLimit == 15 || frameRateLimit == 60 ?
        frameRateLimit : 30;
}

uint64_t framebufferRequestIntervalMs(int frameRateLimit) {
    const int normalized = normalizeFrameRateLimit(frameRateLimit);
    return normalized <= 0 ? 0 :
        static_cast<uint64_t>((1000 + normalized - 1) / normalized);
}

bool isUltraVncRepeaterBanner(const uint8_t* data, size_t size) {
    static constexpr char kBanner[] = "RFB 000.000\n";
    return data != nullptr && size == kProtocolVersionBytes &&
        std::memcmp(data, kBanner, kProtocolVersionBytes) == 0;
}

bool buildRepeaterTargetField(const std::string& target,
                              std::array<uint8_t, kUltraVncRepeaterFieldBytes>& field,
                              std::string& error) {
    field.fill(0);
    if (target.empty()) {
        error = "UltraVNC Repeater target ID is empty";
        return false;
    }
    const size_t prefixBytes = 3;
    if (target.size() > kUltraVncRepeaterFieldBytes - prefixBytes) {
        error = "UltraVNC Repeater target ID is too long";
        return false;
    }
    for (unsigned char value : target) {
        if (!isPrintableTargetByte(value)) {
            error = "UltraVNC Repeater target ID contains a non-printable character";
            return false;
        }
    }
    field[0] = 'I';
    field[1] = 'D';
    field[2] = ':';
    std::copy(target.begin(), target.end(), field.begin() + prefixBytes);
    return true;
}

bool parseRepeaterTargetField(const uint8_t* data, size_t size, std::string& target,
                              std::string& error) {
    target.clear();
    if (data == nullptr || size != kUltraVncRepeaterFieldBytes) {
        error = "UltraVNC Repeater display field must be exactly 250 bytes";
        return false;
    }
    size_t end = 0;
    while (end < size && data[end] != 0) {
        ++end;
    }
    for (size_t index = end; index < size; ++index) {
        if (data[index] != 0) {
            error = "UltraVNC Repeater display field has non-zero bytes after padding";
            return false;
        }
    }
    if (end < 3 || data[0] != 'I' || data[1] != 'D' || data[2] != ':') {
        error = "UltraVNC Repeater display field must start with ID:";
        return false;
    }
    if (end == 3) {
        error = "UltraVNC Repeater target ID is empty";
        return false;
    }
    for (size_t index = 3; index < end; ++index) {
        if (!isPrintableTargetByte(data[index])) {
            error = "UltraVNC Repeater target ID contains a non-printable character";
            return false;
        }
    }
    target.assign(reinterpret_cast<const char*>(data + 3), end - 3);
    return true;
}

size_t compactPixelBytes(const PixelFormat& format) {
    if (!validPixelFormat(format)) {
        return 0;
    }
    if (format.bitsPerPixel != 32 || format.depth > 24) {
        return static_cast<size_t>(format.bitsPerPixel / 8);
    }
    const unsigned redEnd = static_cast<unsigned>(format.redShift) + valueBits(format.redMax);
    const unsigned greenEnd =
        static_cast<unsigned>(format.greenShift) + valueBits(format.greenMax);
    const unsigned blueEnd = static_cast<unsigned>(format.blueShift) + valueBits(format.blueMax);
    const bool lowThree = redEnd <= 24 && greenEnd <= 24 && blueEnd <= 24;
    const bool highThree = format.redShift >= 8 && format.greenShift >= 8 &&
        format.blueShift >= 8 && redEnd <= 32 && greenEnd <= 32 && blueEnd <= 32;
    return lowThree || highThree ? 3U : 4U;
}

bool maxZrleDecodedBytes(int width, int height, const PixelFormat& format,
                         size_t& maxBytes) {
    maxBytes = 0;
    if (width <= 0 || height <= 0 || !validPixelFormat(format)) {
        return false;
    }
    size_t pixels = 0;
    if (!checkedMultiply(static_cast<size_t>(width), static_cast<size_t>(height), pixels)) {
        return false;
    }
    const size_t compactBytes = compactPixelBytes(format);
    size_t perPixelBytes = 0;
    size_t runBytes = 0;
    if (!checkedAdd(compactBytes, 1U, perPixelBytes) ||
        !checkedMultiply(pixels, perPixelBytes, runBytes)) {
        return false;
    }
    const size_t tileColumns = (static_cast<size_t>(width) + 63U) / 64U;
    const size_t tileRows = (static_cast<size_t>(height) + 63U) / 64U;
    size_t tileCount = 0;
    size_t paletteBytes = 0;
    size_t perTileBytes = 0;
    size_t overheadBytes = 0;
    if (!checkedMultiply(tileColumns, tileRows, tileCount) ||
        !checkedMultiply(127U, compactBytes, paletteBytes) ||
        !checkedAdd(1U, paletteBytes, perTileBytes) ||
        !checkedMultiply(tileCount, perTileBytes, overheadBytes) ||
        !checkedAdd(runBytes, overheadBytes, maxBytes)) {
        return false;
    }
    return true;
}

bool decodeZrleTiles(const PixelFormat& format, int width, int height,
                     const uint8_t* data, size_t size,
                     std::vector<uint8_t>& rgba, std::string& error) {
    rgba.clear();
    if (width <= 0 || height <= 0 || data == nullptr || size == 0 ||
        !validPixelFormat(format) || compactPixelBytes(format) == 0) {
        error = "VNC ZRLE rectangle input is invalid";
        return false;
    }
    size_t pixelCount = 0;
    size_t rgbaBytes = 0;
    if (!checkedMultiply(static_cast<size_t>(width), static_cast<size_t>(height), pixelCount) ||
        !checkedMultiply(pixelCount, 4U, rgbaBytes)) {
        error = "VNC ZRLE rectangle size overflows";
        return false;
    }
    try {
        rgba.assign(rgbaBytes, 0);
    } catch (const std::bad_alloc&) {
        error = "VNC ZRLE rectangle allocation failed";
        return false;
    }

    ZrleScratch scratch;
    if (!decodeZrleTilesInto(format, width, height, data, size,
                             rgba.data(), rgba.size(),
                             static_cast<size_t>(width) * 4U, false, error, scratch)) {
        rgba.clear();
        return false;
    }
    return true;
}

bool decodeZrleTilesToBgra(const PixelFormat& format, int width, int height,
                           const uint8_t* data, size_t size,
                           uint8_t* destination, size_t destinationSize,
                           size_t destinationStride, std::string& error) {
    ZrleScratch scratch;
    return decodeZrleTilesInto(format, width, height, data, size,
                               destination, destinationSize,
                               destinationStride, true, error, scratch);
}

struct ZrleBgraDecoder::Impl {
    std::optional<CompactPixelDecoder> pixels;
    ZrleScratch scratch;
};

ZrleBgraDecoder::ZrleBgraDecoder() : impl_(std::make_unique<Impl>()) {}
ZrleBgraDecoder::~ZrleBgraDecoder() = default;

bool ZrleBgraDecoder::decode(const PixelFormat& format, int width, int height,
    const uint8_t* data, size_t size, uint8_t* destination, size_t destinationSize,
    size_t destinationStride, std::string& error) {
    if (!validPixelFormat(format)) {
        error = "VNC ZRLE rectangle input is invalid";
        return false;
    }
    if (!impl_->pixels || !impl_->pixels->matches(format)) {
        impl_->pixels.emplace(format, true);
    }
    return decodeZrleTilesInto(format, width, height, data, size, destination, destinationSize,
        destinationStride, true, error, impl_->scratch, &*impl_->pixels);
}

struct ZrleInflater::Impl {
    z_stream stream {};
    bool initialized = false;

    ~Impl() {
        if (initialized) {
            inflateEnd(&stream);
        }
    }
};

ZrleInflater::ZrleInflater() : impl_(std::make_unique<Impl>()) {}

ZrleInflater::~ZrleInflater() = default;

bool ZrleInflater::inflateChunk(const uint8_t* compressed, size_t compressedSize,
                                size_t maxOutputBytes, std::vector<uint8_t>& output,
                                std::string& error) {
    output.clear();
    if (compressed == nullptr || compressedSize == 0 ||
        compressedSize > static_cast<size_t>(std::numeric_limits<uInt>::max()) ||
        maxOutputBytes == 0) {
        error = "VNC ZRLE compressed input is invalid";
        return false;
    }
    // RFC 6143 requires each rectangle to flush the connection-level stream
    // to a byte boundary. zlib's Z_SYNC_FLUSH marker is the interoperable RFB
    // representation and prevents a truncated rectangle from being mistaken
    // for a complete chunk merely because inflate consumed all available input.
    if (compressedSize < 4 ||
        compressed[compressedSize - 4] != 0 ||
        compressed[compressedSize - 3] != 0 ||
        compressed[compressedSize - 2] != 0xFF ||
        compressed[compressedSize - 1] != 0xFF) {
        error = "VNC ZRLE rectangle lacks the required zlib flush marker";
        return false;
    }
    if (!impl_->initialized) {
        if (inflateInit(&impl_->stream) != Z_OK) {
            error = "VNC ZRLE zlib initialization failed";
            return false;
        }
        impl_->initialized = true;
    }
    impl_->stream.next_in = const_cast<Bytef*>(
        reinterpret_cast<const Bytef*>(compressed));
    impl_->stream.avail_in = static_cast<uInt>(compressedSize);

    try {
        if (output.capacity() < maxOutputBytes) {
            output.reserve(maxOutputBytes);
        }
    } catch (const std::bad_alloc&) {
        error = "VNC ZRLE decompressed allocation failed";
        return false;
    }

    constexpr size_t kInflateChunkBytes = 64U * 1024U;
    std::array<uint8_t, kInflateChunkBytes> buffer = {0};
    while (true) {
        impl_->stream.next_out = reinterpret_cast<Bytef*>(buffer.data());
        impl_->stream.avail_out = static_cast<uInt>(buffer.size());
        const uInt beforeInput = impl_->stream.avail_in;
        const int result = inflate(&impl_->stream, Z_SYNC_FLUSH);
        const size_t produced = buffer.size() - impl_->stream.avail_out;
        if (produced > maxOutputBytes - output.size()) {
            output.clear();
            error = "VNC ZRLE decompressed output exceeds the safe limit";
            return false;
        }
        try {
            output.insert(output.end(), buffer.begin(),
                          buffer.begin() + static_cast<std::ptrdiff_t>(produced));
        } catch (const std::bad_alloc&) {
            output.clear();
            error = "VNC ZRLE decompressed allocation failed";
            return false;
        }
        if (result == Z_STREAM_END) {
            output.clear();
            error = "VNC ZRLE stream ended before the RFB connection";
            return false;
        }
        if (result != Z_OK && result != Z_BUF_ERROR) {
            output.clear();
            error = "VNC ZRLE compressed stream is malformed";
            return false;
        }
        const bool inputConsumed = impl_->stream.avail_in == 0;
        const bool outputRoom = impl_->stream.avail_out > 0;
        if (inputConsumed && (outputRoom || result == Z_BUF_ERROR)) {
            break;
        }
        if (beforeInput == impl_->stream.avail_in && produced == 0) {
            output.clear();
            error = "VNC ZRLE inflater made no progress";
            return false;
        }
        if (output.size() == maxOutputBytes && (!inputConsumed || !outputRoom)) {
            output.clear();
            error = "VNC ZRLE decompressed output reaches an unsafe boundary";
            return false;
        }
    }
    if (impl_->stream.avail_in != 0 || output.empty()) {
        output.clear();
        error = "VNC ZRLE compressed rectangle is truncated";
        return false;
    }
    return true;
}

} // namespace VncRfbProtocol
