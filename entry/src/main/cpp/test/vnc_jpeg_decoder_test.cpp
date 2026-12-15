#include "test_runner.h"
#include "vnc_jpeg_test_data.h"
#include "vnc/vnc_jpeg_decoder.h"
#include "vnc/vnc_tight_decoder.h"
#include "vnc/vnc_rfb_protocol.h"
#include <algorithm>
#include <fstream>
#include <iterator>
#include <limits>
#include <zlib.h>
using VncJpegTest::Bytes;
namespace {
struct Output {
    static constexpr size_t guard = 17; // Deliberately unaligned like a dirty framebuffer subrectangle.
    Bytes bytes;
    size_t stride;
    int width, height;
    std::string error;
    explicit Output(int w = 16, int h = 16) : stride(static_cast<size_t>(w) * 4 + 8), width(w), height(h) {
        bytes.assign(stride * h + guard * 2, 0xCD);
    }
    uint8_t* data() { return bytes.data() + guard; }
    size_t size() const { return bytes.size() - guard * 2; }
    bool decode(const Bytes& jpeg, const VncJpeg::Cancelled& cancel = {}, const VncJpeg::Limits& limits = {}) {
        const bool ok = VncJpeg::decodeToBgra(jpeg.data(), jpeg.size(), width, height, data(), size(), stride, cancel, error, limits);
        RDP_ASSERT(std::all_of(bytes.begin(), bytes.begin() + guard, [](uint8_t b) { return b == 0xCD; }));
        RDP_ASSERT(std::all_of(bytes.end() - guard, bytes.end(), [](uint8_t b) { return b == 0xCD; }));
        for (int row = 0; row < height; ++row) for (size_t i = width * 4; i < stride; ++i) {
            RDP_ASSERT(bytes[guard + row * stride + i] == 0xCD);
        }
        return ok;
    }
    void unmodified() const { RDP_ASSERT(std::all_of(bytes.begin(), bytes.end(), [](uint8_t b) { return b == 0xCD; })); }
};
void compact(Bytes& out, size_t size) {
    out.push_back(static_cast<uint8_t>((size & 127) | (size > 127 ? 128 : 0)));
    if (size > 127) out.push_back(static_cast<uint8_t>(((size >> 7) & 127) | (size > 16383 ? 128 : 0)));
    if (size > 16383) out.push_back(static_cast<uint8_t>(size >> 14));
}
Bytes tight(const Bytes& jpeg, uint8_t control = 0x90) {
    Bytes result {control}; compact(result, jpeg.size()); result.insert(result.end(), jpeg.begin(), jpeg.end()); return result;
}
} // namespace
RDP_TEST_CASE(vnc_jpeg_baseline_progressive_and_rgb_preserve_bgra_alpha_and_stride_guards) {
    for (int width : {1, 16, 17}) for (bool progressive : {false, true}) for (int color : {TJCS_RGB, TJCS_YCbCr}) {
        Output out(width, 9); RDP_ASSERT(out.decode(VncJpegTest::encode(width, 9, progressive, TJPF_RGB, color)));
        for (int y = 0; y < 9; ++y) for (int x = 0; x < width; ++x) {
            auto* p = out.data() + y * out.stride + x * 4;
            RDP_ASSERT(std::abs(static_cast<int>(p[0]) - 120) <= 3);
            RDP_ASSERT(std::abs(static_cast<int>(p[1]) - 80) <= 3);
            RDP_ASSERT(std::abs(static_cast<int>(p[2]) - 40) <= 3);
            RDP_ASSERT(p[3] == 255);
        }
    }
}
RDP_TEST_CASE(vnc_jpeg_gray_is_three_equal_channels_and_opaque) {
    Output out; RDP_ASSERT(out.decode(VncJpegTest::encode(16, 16, false, TJPF_GRAY, TJCS_GRAY)));
    for (int x = 0; x < 16; ++x) {
        auto* p = out.data() + x * 4; RDP_ASSERT(p[0] == p[1] && p[1] == p[2] && p[3] == 255);
        RDP_ASSERT(std::abs(static_cast<int>(p[0]) - 115) <= 2);
    }
}
RDP_TEST_CASE(vnc_jpeg_header_dimension_mismatch_does_not_scale_or_write_output) {
    Output out(8, 8); RDP_ASSERT(!out.decode(VncJpegTest::encode()));
    RDP_ASSERT(out.error.find("dimensions differ") != std::string::npos); out.unmodified();
}
RDP_TEST_CASE(vnc_jpeg_cmyk_high_precision_and_arithmetic_are_rejected_before_output_decoding) {
    for (const Bytes& jpeg : {VncJpegTest::encode(16, 16, false, TJPF_CMYK, TJCS_CMYK),
                              VncJpegTest::encode12(), VncJpegTest::encode(16, 16, false, TJPF_RGB, TJCS_YCbCr, true)}) {
        Output out; RDP_ASSERT(!out.decode(jpeg));
        RDP_ASSERT(out.error.find("format is unsupported") != std::string::npos); out.unmodified();
    }
}
RDP_TEST_CASE(vnc_jpeg_invalid_inputs_and_destination_overflow_are_rejected_before_access) {
    Output out; std::string error; const Bytes jpeg = VncJpegTest::encode();
    for (size_t size : {size_t{0}, VncJpeg::kMaxCompressedBytes + 1}) {
        RDP_ASSERT(!VncJpeg::decodeToBgra(jpeg.data(), size, 16, 16, out.data(), out.size(), out.stride, {}, error));
    }
    RDP_ASSERT(!VncJpeg::decodeToBgra(nullptr, jpeg.size(), 16, 16, out.data(), out.size(), out.stride, {}, error));
    RDP_ASSERT(!VncJpeg::decodeToBgra(jpeg.data(), jpeg.size(), 2049, 1, out.data(), out.size(), out.stride, {}, error));
    RDP_ASSERT(!VncJpeg::decodeToBgra(jpeg.data(), jpeg.size(), 2048, 8192, out.data(), out.size(), out.stride, {}, error));
    RDP_ASSERT(!VncJpeg::decodeToBgra(jpeg.data(), jpeg.size(), 16, 16, out.data(), out.size(), std::numeric_limits<size_t>::max(), {}, error));
    RDP_ASSERT(!VncJpeg::decodeToBgra(jpeg.data(), jpeg.size(), 16, 16, out.data(), 10, out.stride, {}, error));
    out.unmodified();
}
RDP_TEST_CASE(vnc_jpeg_all_truncated_prefixes_fail_and_fresh_decoder_recovers) {
    const Bytes jpeg = VncJpegTest::encode();
    for (size_t size = 0; size < jpeg.size(); ++size) {
        Output out; RDP_ASSERT(!out.decode(Bytes(jpeg.begin(), jpeg.begin() + size)));
    }
    Output bad; RDP_ASSERT(!bad.decode({0xFF, 0xD8, 1, 2, 3}));
    Output recovered; RDP_ASSERT(recovered.decode(jpeg));
}
RDP_TEST_CASE(vnc_jpeg_cancellation_at_each_stage_never_reports_success) {
    const Bytes jpeg = VncJpegTest::encode();
    for (int cancelAt = 1; cancelAt <= 4; ++cancelAt) {
        Output out; int calls = 0;
        RDP_ASSERT(!out.decode(jpeg, [&] { return ++calls == cancelAt; }));
        RDP_ASSERT(out.error.find("cancelled") != std::string::npos);
        if (cancelAt < 4) out.unmodified();
    }
}
RDP_TEST_CASE(vnc_jpeg_resource_policy_cannot_disable_or_raise_hard_ceilings) {
    const Bytes jpeg = VncJpegTest::encode();
    for (VncJpeg::Limits limits : {VncJpeg::Limits{0, 64}, {65, 64}, {64, 0}, {64, 65}}) {
        Output out; RDP_ASSERT(!out.decode(jpeg, {}, limits)); out.unmodified();
    }
    Output out(512, 512);
    const Bytes progressive = VncJpegTest::encode(512, 512, true);
    RDP_ASSERT(!out.decode(progressive, {}, {1, 64}));
    RDP_ASSERT(out.error.find("pixel decoding failed") != std::string::npos);
    Output normal(512, 512); RDP_ASSERT(normal.decode(progressive));
}
RDP_TEST_CASE(vnc_jpeg_progressive_scan_budget_rejects_valid_66_scan_image) {
    std::ifstream input(std::string(REMOTEDESK_VNC_JPEG_CORPUS) + "/progressive-66-scans.jpg", std::ios::binary);
    RDP_ASSERT(input.good()); const Bytes jpeg {std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
    std::unique_ptr<void, decltype(&tj3Destroy)> reference(tj3Init(TJINIT_DECOMPRESS), tj3Destroy);
    RDP_ASSERT(reference);
    RDP_ASSERT(tj3Set(reference.get(), TJPARAM_STOPONWARNING, 1) == 0);
    RDP_ASSERT(tj3Set(reference.get(), TJPARAM_SCANLIMIT, 66) == 0);
    Bytes referencePixels(16 * 16 * 4);
    RDP_ASSERT(tj3Decompress8(reference.get(), jpeg.data(), jpeg.size(), referencePixels.data(), 16 * 4, TJPF_BGRA) == 0);
    Output out; RDP_ASSERT(!out.decode(jpeg));
    RDP_ASSERT(out.error.find("pixel decoding failed") != std::string::npos);
}
RDP_TEST_CASE(vnc_tight_jpeg_requires_negotiation_and_consumes_one_complete_rectangle) {
    const Bytes jpeg = VncJpegTest::encode(); Bytes payload = tight(jpeg, 0x9F); payload.push_back(0xAA);
    for (bool allowed : {false, true}) {
        VncTight::Decoder decoder; VncTight::Statistics stats; Output out; size_t cursor = 0;
        const bool ok = decoder.decodeToBgra({}, 16, 16, [&](uint8_t* bytes, size_t count, std::string&) {
            if (count > payload.size() - cursor) return false;
            std::copy_n(payload.data() + cursor, count, bytes); cursor += count; return true;
        }, out.data(), out.size(), out.stride, stats, out.error, {allowed, {}});
        RDP_ASSERT(ok == allowed); RDP_ASSERT(stats.jpegDecoded == allowed);
        RDP_ASSERT(cursor == (allowed ? payload.size() - 1 : 1));
    }
}
RDP_TEST_CASE(vnc_tight_jpeg_is_rejected_in_eight_bit_color_even_if_requested) {
    VncTight::Decoder decoder; VncTight::Statistics stats; Output out;
    auto format = VncRfbProtocol::PixelFormat{};
    format.bitsPerPixel = format.depth = 8; format.redMax = format.greenMax = 7;
    format.blueMax = 3; format.redShift = 5; format.greenShift = 2; format.blueShift = 0;
    size_t readBytes = 0;
    RDP_ASSERT(!decoder.decodeToBgra(format, 16, 16, [&](uint8_t* p, size_t size, std::string&) {
        RDP_ASSERT(size == 1); p[0] = 0x90; readBytes += size; return true;
    }, out.data(), out.size(), out.stride, stats, out.error, {true, {}}));
    RDP_ASSERT(readBytes == 1 && !stats.jpegDecoded); out.unmodified();
}
RDP_TEST_CASE(vnc_tight_jpeg_failure_invalidates_stream_without_publishing_jpeg_success) {
    VncTight::Decoder decoder; VncTight::Statistics stats; Output out;
    Bytes payload = tight(VncJpegTest::encode(8, 8)); size_t cursor = 0;
    auto read = [&](uint8_t* bytes, size_t count, std::string&) {
        if (count > payload.size() - cursor) return false;
        std::copy_n(payload.data() + cursor, count, bytes); cursor += count; return true;
    };
    RDP_ASSERT(!decoder.decodeToBgra({}, 16, 16, read, out.data(), out.size(), out.stride, stats, out.error, {true, {}}));
    RDP_ASSERT(!stats.jpegDecoded); out.unmodified(); cursor = 0;
    RDP_ASSERT(!decoder.decodeToBgra({}, 16, 16, read, out.data(), out.size(), out.stride, stats, out.error, {true, {}}));
    RDP_ASSERT(cursor == 0 && out.error.find("invalidated") != std::string::npos);
}
RDP_TEST_CASE(vnc_tight_jpeg_reset_bits_apply_to_an_existing_ended_zlib_dictionary) {
    Bytes plain(16 * 16 * 3, 33), compressed(compressBound(plain.size()));
    uLongf size = compressed.size(); RDP_ASSERT(compress2(compressed.data(), &size, plain.data(), plain.size(), 6) == Z_OK);
    compressed.resize(size);
    Bytes basic {0}; compact(basic, size); basic.insert(basic.end(), compressed.begin(), compressed.end());
    Bytes payload = basic; const Bytes jpeg = tight(VncJpegTest::encode(), 0x91);
    payload.insert(payload.end(), jpeg.begin(), jpeg.end()); payload.insert(payload.end(), basic.begin(), basic.end());
    VncTight::Decoder decoder; Output out; size_t cursor = 0;
    for (int record = 0; record < 3; ++record) {
        VncTight::Statistics stats;
        RDP_ASSERT(decoder.decodeToBgra({}, 16, 16, [&](uint8_t* bytes, size_t count, std::string&) {
            if (count > payload.size() - cursor) return false;
            std::copy_n(payload.data() + cursor, count, bytes); cursor += count; return true;
        }, out.data(), out.size(), out.stride, stats, out.error, {true, {}}));
        RDP_ASSERT(stats.jpegDecoded == (record == 1));
    }
    RDP_ASSERT(cursor == payload.size() && out.data()[0] == 33 && out.data()[3] == 255);
}
RDP_TEST_CASE(vnc_jpeg_quality_wire_mapping_is_exact_and_lossless_defaults_are_unchanged) {
    const Bytes lossless = VncRfbProtocol::buildSetEncodings("tight");
    for (int quality = 0; quality <= 9; ++quality) {
        const Bytes packet = VncRfbProtocol::buildSetEncodings("tight", quality);
        RDP_ASSERT(packet.size() == lossless.size() + 4 && packet[3] == lossless[3] + 1);
        const size_t n = packet.size(); const uint32_t code = (static_cast<uint32_t>(packet[n - 4]) << 24) |
            (static_cast<uint32_t>(packet[n - 3]) << 16) | (static_cast<uint32_t>(packet[n - 2]) << 8) | packet[n - 1];
        RDP_ASSERT(code == static_cast<uint32_t>(-32 + quality));
    }
    RDP_ASSERT(VncRfbProtocol::buildSetEncodings("auto", 6).empty());
    RDP_ASSERT(VncRfbProtocol::buildSetEncodings("tight", 10).empty());
    RDP_ASSERT(VncRfbProtocol::buildSetEncodings("tight", -2).empty());
}
