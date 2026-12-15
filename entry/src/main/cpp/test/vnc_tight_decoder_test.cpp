#include "test_runner.h"
#include "vnc/vnc_tight_decoder.h"
#include "vnc/vnc_rfb_protocol.h"
#include <zlib.h>
#include <algorithm>
#include <array>
#include <limits>
#include <vector>

namespace {
using Bytes = std::vector<uint8_t>;
void compact(Bytes& out, size_t size) {
    out.push_back(static_cast<uint8_t>((size & 127) | (size > 127 ? 128 : 0)));
    if (size > 127) out.push_back(static_cast<uint8_t>(((size >> 7) & 127) | (size > 16383 ? 128 : 0)));
    if (size > 16383) out.push_back(static_cast<uint8_t>(size >> 14));
}
class Compressor {
public:
    Compressor() { RDP_ASSERT(deflateInit(&stream_, 6) == Z_OK); }
    ~Compressor() { deflateEnd(&stream_); }
    void reset() { RDP_ASSERT(deflateReset(&stream_) == Z_OK); }
    Bytes chunk(const Bytes& input, int flush = Z_SYNC_FLUSH) {
        Bytes out(compressBound(input.size()) + 64);
        stream_.next_in = const_cast<Bytef*>(input.data());
        stream_.avail_in = static_cast<uInt>(input.size());
        stream_.next_out = out.data(); stream_.avail_out = static_cast<uInt>(out.size());
        const int result = deflate(&stream_, flush);
        RDP_ASSERT(result == (flush == Z_FINISH ? Z_STREAM_END : Z_OK));
        RDP_ASSERT(stream_.avail_in == 0 && stream_.avail_out > 0);
        out.resize(out.size() - stream_.avail_out);
        return out;
    }
private:
    z_stream stream_ {};
};
Bytes compressedPacket(uint8_t control, const Bytes& compressed, Bytes filter = {}) {
    Bytes out {control}; out.insert(out.end(), filter.begin(), filter.end());
    compact(out, compressed.size()); out.insert(out.end(), compressed.begin(), compressed.end());
    return out;
}
struct Fixture {
    VncTight::Decoder decoder;
    VncTight::Statistics statistics;
    std::string error;
    Bytes output;
    size_t consumed = 0;
    size_t rowStride = 0;
    bool decode(const Bytes& payload, int width = 2, int height = 1,
                VncRfbProtocol::PixelFormat format = {}, size_t stride = 0) {
        rowStride = stride ? stride : static_cast<size_t>(std::max(1, width)) * 4;
        const size_t size = rowStride * static_cast<size_t>(std::max(1, height));
        output.assign(size + 32, 0xCD); consumed = 0;
        const bool ok = decoder.decodeToBgra(format, width, height,
            [&](uint8_t* bytes, size_t count, std::string&) {
                if (count > payload.size() - consumed) return false;
                std::copy_n(payload.data() + consumed, count, bytes);
                consumed += count; return true;
            }, output.data() + 16, size, rowStride, statistics, error);
        RDP_ASSERT(std::all_of(output.begin(), output.begin() + 16, [](uint8_t b) { return b == 0xCD; }));
        RDP_ASSERT(std::all_of(output.end() - 16, output.end(), [](uint8_t b) { return b == 0xCD; }));
        return ok;
    }
    Bytes pixel(int x, int y = 0) const {
        const auto begin = output.begin() + 16 + static_cast<size_t>(y) * rowStride + x * 4;
        return {begin, begin + 4};
    }
};
VncRfbProtocol::PixelFormat rgb565(bool big = false) {
    VncRfbProtocol::PixelFormat f;
    f.bitsPerPixel = 16; f.depth = 16; f.bigEndian = big;
    f.redMax = f.blueMax = 31; f.greenMax = 63;
    f.redShift = 11; f.greenShift = 5; f.blueShift = 0;
    return f;
}
} // namespace

RDP_TEST_CASE(tight_fill_rgb24_ignores_wire_endianness_and_preserves_destination_padding) {
    for (bool big : {false, true}) {
        Fixture f; VncRfbProtocol::PixelFormat format; format.bigEndian = big;
        RDP_ASSERT(f.decode({0x8F, 0x11, 0x22, 0x33, 0xAA}, 2, 2, format, 12));
        RDP_ASSERT(f.consumed == 4 && f.statistics.control == 0x8F);
        RDP_ASSERT(f.pixel(0) == Bytes({0x33, 0x22, 0x11, 255}));
        RDP_ASSERT(f.pixel(1, 1) == f.pixel(0));
        RDP_ASSERT(f.output[24] == 0xCD && f.output[25] == 0xCD && f.output[36] == 0xCD);
    }
}
RDP_TEST_CASE(tight_copy_below_twelve_bytes_consumes_no_compact_length_or_next_header) {
    Fixture f;
    RDP_ASSERT(f.decode({0, 10, 20, 30, 40, 50, 60, 0xAA}));
    RDP_ASSERT(f.consumed == 7 && f.statistics.filteredBytes == 6);
    RDP_ASSERT(f.pixel(0) == Bytes({30, 20, 10, 255}));
    RDP_ASSERT(f.pixel(1) == Bytes({60, 50, 40, 255}));
}
RDP_TEST_CASE(tight_rgb332_and_rgb565_pixels_are_scaled_using_the_negotiated_channels) {
    Fixture eight; VncRfbProtocol::PixelFormat format;
    format.bitsPerPixel = format.depth = 8; format.redMax = format.greenMax = 7;
    format.blueMax = 3; format.redShift = 5; format.greenShift = 2; format.blueShift = 0;
    RDP_ASSERT(eight.decode({0x80, 0xE3}, 1, 1, format));
    RDP_ASSERT(eight.pixel(0) == Bytes({255, 0, 255, 255}));
    for (bool big : {false, true}) {
        Fixture f;
        RDP_ASSERT(f.decode(big ? Bytes{0, 0xF8, 0, 0, 0x1F} : Bytes{0, 0, 0xF8, 0x1F, 0}, 2, 1, rgb565(big)));
        RDP_ASSERT(f.pixel(0) == Bytes({0, 0, 255, 255}));
        RDP_ASSERT(f.pixel(1) == Bytes({255, 0, 0, 255}));
    }
}
RDP_TEST_CASE(tight_two_color_palette_bits_restart_at_each_padded_row) {
    Fixture f;
    RDP_ASSERT(f.decode({0x40, 1, 1, 255, 0, 0, 0, 255, 0, 0x80, 0x80, 0x40, 0}, 9, 2));
    RDP_ASSERT(f.pixel(0) == Bytes({0, 255, 0, 255}));
    RDP_ASSERT(f.pixel(8) == f.pixel(0));
    RDP_ASSERT(f.pixel(0, 1) == Bytes({0, 0, 255, 255}));
    RDP_ASSERT(f.pixel(1, 1) == f.pixel(0));
}
RDP_TEST_CASE(tight_indexed_palette_accepts_256_colors_and_rejects_invalid_indices) {
    Fixture f; Bytes packet {0x40, 1, 255};
    for (unsigned i = 0; i < 256; ++i) packet.insert(packet.end(), {static_cast<uint8_t>(i), 0, 0});
    packet.insert(packet.end(), {0, 255});
    RDP_ASSERT(f.decode(packet));
    RDP_ASSERT(f.pixel(1) == Bytes({0, 0, 255, 255}));
    Fixture bad;
    RDP_ASSERT(!bad.decode({0x40, 1, 2, 1, 2, 3, 4, 5, 6, 7, 8, 9, 3}, 1));
    RDP_ASSERT(bad.error.find("index is out of range") != std::string::npos);
    Fixture one;
    RDP_ASSERT(!one.decode({0x40, 1, 0}));
}
RDP_TEST_CASE(tight_four_zlib_streams_keep_independent_dictionaries_across_rectangles) {
    std::array<Compressor, 4> compressors; Fixture f;
    for (unsigned round = 0; round < 3; ++round) for (unsigned s = 0; s < 4; ++s) {
        Bytes plain(64 * 3);
        for (size_t i = 0; i < plain.size(); ++i) plain[i] = static_cast<uint8_t>(i * 73 + s * 31);
        const Bytes chunk = compressors[s].chunk(plain);
        RDP_ASSERT(f.decode(compressedPacket(static_cast<uint8_t>(s << 4), chunk), 64));
        RDP_ASSERT(f.consumed == f.statistics.wireBytes && f.statistics.stream == s);
        RDP_ASSERT(f.pixel(63) == Bytes({plain[191], plain[190], plain[189], 255}));
    }
}
RDP_TEST_CASE(tight_fill_reset_bits_reset_streams_other_than_the_next_basic_stream) {
    Fixture f; Compressor compressor; const Bytes plain(12, 33);
    RDP_ASSERT(f.decode(compressedPacket(0x30, compressor.chunk(plain)), 4));
    RDP_ASSERT(f.decode({0x88, 1, 2, 3})); // Fill resets stream 3
    compressor.reset();
    RDP_ASSERT(f.decode(compressedPacket(0x30, compressor.chunk(plain)), 4));
    RDP_ASSERT(f.pixel(0) == Bytes({33, 33, 33, 255}));
}
RDP_TEST_CASE(tight_twelve_byte_threshold_uses_compression_and_resets_the_selected_stream) {
    Fixture f; Compressor compressor;
    RDP_ASSERT(f.decode(compressedPacket(1, compressor.chunk(Bytes(12, 12))), 4));
    compressor.reset();
    RDP_ASSERT(f.decode(compressedPacket(1, compressor.chunk(Bytes(12, 34))), 4));
    RDP_ASSERT(f.pixel(0) == Bytes({34, 34, 34, 255}));
}
RDP_TEST_CASE(tight_gradient_clamps_prediction_and_wraps_each_channel_independently) {
    for (bool low : {false, true}) {
        // Red intensities are 250,10 / 10,255 (negative prediction at last
        // pixel), or 10,250 / 250,10 (prediction above 255 at last pixel).
        const Bytes residual = low ? Bytes{250, 0, 0, 16, 0, 0, 16, 0, 0, 255, 0, 0} :
            Bytes{10, 0, 0, 240, 0, 0, 240, 0, 0, 11, 0, 0};
        Compressor compressor; Fixture f;
        RDP_ASSERT(f.decode(compressedPacket(0x40, compressor.chunk(residual), {2}), 2, 2));
        RDP_ASSERT(f.pixel(0)[2] == (low ? 250 : 10));
        RDP_ASSERT(f.pixel(1, 1)[2] == (low ? 255 : 10));
    }
    for (bool big : {false, true}) {
        Fixture f;
        RDP_ASSERT(f.decode(big ? Bytes{0x40, 2, 255, 255, 8, 33} : Bytes{0x40, 2, 255, 255, 33, 8}, 2, 1, rgb565(big)));
        RDP_ASSERT(f.pixel(0) == Bytes({255, 255, 255, 255}));
        RDP_ASSERT(f.pixel(1) == Bytes({0, 0, 0, 255}));
    }
}
RDP_TEST_CASE(tight_gradient_supports_non_rgb24_32bit_true_color) {
    VncRfbProtocol::PixelFormat format; format.depth = 30;
    format.redMax = format.greenMax = format.blueMax = 1023;
    format.redShift = 20; format.greenShift = 10; format.blueShift = 0;
    Fixture f;
    RDP_ASSERT(f.decode({0x40, 2, 255, 255, 255, 63, 1, 4, 16, 0}, 2, 1, format));
    RDP_ASSERT(f.pixel(0) == Bytes({255, 255, 255, 255}));
    RDP_ASSERT(f.pixel(1) == Bytes({0, 0, 0, 255}));
}
RDP_TEST_CASE(tight_three_byte_compact_lengths_consume_exactly_one_incompressible_rectangle) {
    Bytes plain(2048 * 4 * 3); uint32_t state = 0x12345678;
    for (auto& b : plain) { state ^= state << 13; state ^= state >> 17; state ^= state << 5; b = state; }
    Compressor compressor; const Bytes chunk = compressor.chunk(plain);
    RDP_ASSERT(chunk.size() > 16383); Bytes payload = compressedPacket(0, chunk); payload.push_back(0xAA);
    Fixture f; RDP_ASSERT(f.decode(payload, 2048, 4));
    RDP_ASSERT(f.consumed == chunk.size() + 4);
    RDP_ASSERT(f.pixel(2047, 3) == Bytes({plain.back(), plain[plain.size() - 2], plain[plain.size() - 3], 255}));
}
RDP_TEST_CASE(tight_compressed_payload_requires_exact_output_and_complete_declared_bytes) {
    for (size_t count : {size_t{11}, size_t{13}}) {
        Compressor compressor; Fixture f;
        RDP_ASSERT(!f.decode(compressedPacket(0, compressor.chunk(Bytes(count, 4))), 4));
        RDP_ASSERT(f.error.find(count == 11 ? "shorter" : "exceeds") != std::string::npos);
    }
    Compressor compressor; Bytes payload = compressedPacket(0, compressor.chunk(Bytes(12, 4)));
    payload.pop_back(); // Compact length still declares the original full size.
    Fixture truncated;
    RDP_ASSERT(!truncated.decode(payload, 4));
    RDP_ASSERT(truncated.error.find("payload is truncated") != std::string::npos);
}
RDP_TEST_CASE(tight_accepts_partial_sync_and_full_flush_without_requiring_a_fixed_byte_suffix) {
    for (int flush : {Z_PARTIAL_FLUSH, Z_SYNC_FLUSH, Z_FULL_FLUSH}) {
        Fixture f; std::array<Compressor, 4> compressors;
        for (unsigned round = 0; round < 3; ++round) for (unsigned s = 0; s < 4; ++s) {
            const Bytes plain(12, static_cast<uint8_t>(s + round + 1));
            RDP_ASSERT(f.decode(compressedPacket(static_cast<uint8_t>(s << 4), compressors[s].chunk(plain, flush)), 4));
            RDP_ASSERT(f.pixel(0) == Bytes({plain[0], plain[0], plain[0], 255}));
        }
    }
}
RDP_TEST_CASE(tight_completed_stream_allows_small_raw_basic_but_needs_reset_before_compressed_reuse) {
    const Bytes plain(12, 77); Compressor compressor; Fixture f;
    RDP_ASSERT(f.decode(compressedPacket(0, compressor.chunk(plain, Z_FINISH)), 4));
    RDP_ASSERT(f.pixel(0) == Bytes({77, 77, 77, 255}));
    RDP_ASSERT(f.decode({0, 1, 2, 3, 4, 5, 6})); // No zlib for <12 filtered bytes.
    RDP_ASSERT(f.decode({0x80, 1, 2, 3})); // Fill without reset is also valid.
    compressor.reset();
    RDP_ASSERT(f.decode(compressedPacket(1, compressor.chunk(plain)), 4));
    Compressor finished, replacement; Fixture noReset;
    RDP_ASSERT(noReset.decode(compressedPacket(0, finished.chunk(plain, Z_FINISH)), 4));
    RDP_ASSERT(!noReset.decode(compressedPacket(0, replacement.chunk(plain)), 4));
    RDP_ASSERT(noReset.error.find("requires reset") != std::string::npos);
    Compressor trailing; Fixture extra; Bytes bytes = trailing.chunk(plain, Z_FINISH); bytes.push_back(0);
    RDP_ASSERT(!extra.decode(compressedPacket(0, bytes), 4));
    RDP_ASSERT(extra.error.find("trailing bytes") != std::string::npos);
    Compressor fillReset; Fixture fill;
    RDP_ASSERT(fill.decode(compressedPacket(0x30, fillReset.chunk(plain, Z_FINISH)), 4));
    RDP_ASSERT(fill.decode({0x88, 1, 2, 3})); // Fill reset applies to ended stream 3.
    fillReset.reset();
    RDP_ASSERT(fill.decode(compressedPacket(0x30, fillReset.chunk(plain)), 4));
}
RDP_TEST_CASE(tight_compressed_palette_rows_and_malformed_zlib_are_checked) {
    Compressor compressor; Fixture f;
    const Bytes bits {0x80, 0x01, 0x40, 0x02, 0x20, 0x04, 0x10, 0x08, 0x08, 0x10, 0x04, 0x20};
    const Bytes palette {1, 1, 255, 0, 0, 0, 255, 0};
    RDP_ASSERT(f.decode(compressedPacket(0x40, compressor.chunk(bits), palette), 16, 6));
    RDP_ASSERT(f.pixel(0) == Bytes({0, 255, 0, 255}));
    RDP_ASSERT(f.pixel(15) == f.pixel(0));
    RDP_ASSERT(f.pixel(1, 1) == f.pixel(0));
    Fixture malformed;
    RDP_ASSERT(!malformed.decode(compressedPacket(0, {1, 2, 3, 0, 0, 255, 255}), 4));
    RDP_ASSERT(malformed.error.find("malformed") != std::string::npos);
}
RDP_TEST_CASE(tight_rejects_unnegotiated_jpeg_no_zlib_unknown_methods_and_filters) {
    for (uint8_t control : {0x90, 0xA0, 0xB0, 0xC0, 0xD0, 0xE0, 0xF0}) {
        Fixture f; RDP_ASSERT(!f.decode({control, 1, 2, 3})); RDP_ASSERT(f.consumed == 1);
    }
    Fixture filter; RDP_ASSERT(!filter.decode({0x40, 3}));
    auto eight = rgb565(); eight.bitsPerPixel = eight.depth = 8;
    eight.redMax = eight.greenMax = 7; eight.blueMax = 3; eight.redShift = 5; eight.greenShift = 2;
    Fixture gradient; RDP_ASSERT(!gradient.decode({0x40, 2}, 2, 1, eight));
}
RDP_TEST_CASE(tight_rejects_unsafe_geometry_destination_and_overlapping_channels_before_read) {
    Fixture wide; RDP_ASSERT(!wide.decode({0x80, 1, 2, 3}, 2049)); RDP_ASSERT(wide.consumed == 0);
    VncTight::Decoder decoder; VncTight::Statistics stats; std::string error; uint8_t buffer[16] {};
    int reads = 0; auto read = [&](uint8_t*, size_t, std::string&) { ++reads; return true; };
    RDP_ASSERT(!decoder.decodeToBgra({}, 2, 2, read, buffer, sizeof(buffer), std::numeric_limits<size_t>::max(), stats, error));
    RDP_ASSERT(reads == 0);
    Fixture invalid; auto format = rgb565(); format.redShift = 5;
    RDP_ASSERT(!invalid.decode({0x80, 0, 0}, 1, 1, format)); RDP_ASSERT(invalid.consumed == 0);
}
RDP_TEST_CASE(tight_any_payload_failure_invalidates_the_connection_decoder) {
    Fixture f; RDP_ASSERT(!f.decode({0}));
    RDP_ASSERT(!f.decode({0x80, 1, 2, 3})); RDP_ASSERT(f.consumed == 0);
    Fixture replacement; RDP_ASSERT(replacement.decode({0x80, 1, 2, 3}));
}
RDP_TEST_CASE(tight_truncation_at_every_payload_boundary_cannot_overread_or_corrupt_guards) {
    Compressor compressor;
    const Bytes complete = compressedPacket(0x40, compressor.chunk(Bytes(12, 1)), {0});
    for (size_t count = 0; count < complete.size(); ++count) {
        Fixture f; RDP_ASSERT(!f.decode(Bytes(complete.begin(), complete.begin() + count), 4));
    }
    for (const Bytes& payload : {Bytes{0, 0}, Bytes{0, 128}, Bytes{0, 128, 128}, Bytes{0, 255, 255, 255}}) {
        Fixture f; RDP_ASSERT(!f.decode(payload, 4));
    }
}
RDP_TEST_CASE(tight_lossless_negotiation_preserves_existing_defaults_and_omits_jpeg_quality) {
    const Bytes packet = VncRfbProtocol::buildSetEncodings("tight");
    RDP_ASSERT(packet.size() == 44 && packet[3] == 10 && packet[7] == 7 && packet[11] == 16 && packet[15] == 5);
    for (size_t pos = 4; pos < packet.size(); pos += 4) {
        const uint32_t value = (static_cast<uint32_t>(packet[pos]) << 24) |
            (static_cast<uint32_t>(packet[pos + 1]) << 16) | (static_cast<uint32_t>(packet[pos + 2]) << 8) | packet[pos + 3];
        RDP_ASSERT(value < 0xFFFFFFE0U || value > 0xFFFFFFE9U); // JPEG quality -32..-23
        RDP_ASSERT(value != static_cast<uint32_t>(-317));
    }
    const Bytes automatic = VncRfbProtocol::buildSetEncodings("auto");
    RDP_ASSERT(automatic.size() == 40 && automatic[7] == 16 && automatic[11] == 5);
}
