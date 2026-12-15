#ifndef REMOTEDESK_RENDER_PLANAR_GL_FORMAT_POLICY_H
#define REMOTEDESK_RENDER_PLANAR_GL_FORMAT_POLICY_H

#include "vnc/vnc_media_types.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace Render {

/**
 * What the GL planar shader (gl_renderer.cpp kPlanarFragmentShader) needs for one decoded YUV frame: 8-bit
 * I420/I444, 10-bit I420/I444 (16-bit little-endian words, value in the low 10 bits) and P010 (16-bit words, value in
 * the high 10 bits, interleaved Cb/Cr plane). BT.2020 PQ and HLG sources are tone-mapped to SDR in the same pass so
 * they show correctly on the SDR surface; native HDR presentation is not done here.
 *
 * Pure: no GL. PlanarToneMapReference mirrors the shader's HDR math for host tests.
 */
enum class PlanarGlTransfer : int { Sdr = 0, Pq = 1, Hlg = 2 };

struct PlanarGlParams {
    bool supported = false;
    bool sixteenBit = false;         // R16UI / RG16UI plane textures instead of R8UI
    bool interleavedChroma = false;  // P010: plane 1 is Cb,Cr pairs (RG16UI), there is no plane 2
    int planeCount = 3;
    int chromaDivisor = 1;           // 2 for 4:2:0
    int sampleShift = 0;             // P010 keeps its 10 bits in the high bits of each word
    // Code value -> normalized: (code - offset) * scale, as in the 8-bit shader.
    float yOffset = 0.0f, yScale = 0.0f, cOffset = 0.0f, cScale = 0.0f;
    // R = Y + rcr*Cr, G = Y + gcb*Cb + gcr*Cr, B = Y + bcb*Cb
    float rcr = 0.0f, gcb = 0.0f, gcr = 0.0f, bcb = 0.0f;
    PlanarGlTransfer transfer = PlanarGlTransfer::Sdr;
};

// SDR reference white (ITU-R BT.2408) and the peak the lightweight tone curve assumes for PQ/HLG masters.
constexpr float kPlanarHdrReferenceWhiteNits = 203.0f;
constexpr float kPlanarHdrPeakNits = 1000.0f;

inline PlanarGlParams PlanarGlParamsFor(const VncMedia::VideoFormat& format, VncMedia::PixelLayout layout) {
    using VncMedia::Chroma;
    using VncMedia::PixelLayout;
    PlanarGlParams params;
    const bool eight420 = layout == PixelLayout::I4208 && format.chroma == Chroma::Yuv420 && format.bitDepth == 8;
    const bool eight444 = layout == PixelLayout::I4448 && format.chroma == Chroma::Yuv444 && format.bitDepth == 8;
    const bool ten420 = layout == PixelLayout::I42010Le && format.chroma == Chroma::Yuv420 && format.bitDepth == 10;
    const bool ten444 = layout == PixelLayout::I44410Le && format.chroma == Chroma::Yuv444 && format.bitDepth == 10;
    const bool p010 = layout == PixelLayout::P010 && format.chroma == Chroma::Yuv420 && format.bitDepth == 10;
    const bool matrixKnown = format.matrix == VncMedia::ColorMatrix::Bt709 ||
        format.matrix == VncMedia::ColorMatrix::Bt601 || format.matrix == VncMedia::ColorMatrix::Bt2020 ||
        format.matrix == VncMedia::ColorMatrix::Unknown;
    if (!(eight420 || eight444 || ten420 || ten444 || p010) || !matrixKnown || format.width <= 0 ||
        format.height <= 0 || format.width > 8192 || format.height > 8192) {
        return params;
    }
    params.supported = true;
    const bool ten = ten420 || ten444 || p010;
    params.sixteenBit = ten;
    params.interleavedChroma = p010;
    params.planeCount = p010 ? 2 : 3;
    params.chromaDivisor = (eight420 || ten420 || p010) ? 2 : 1;
    params.sampleShift = p010 ? 6 : 0;
    // Unknown range is limited, as in the software converter.
    const bool full = format.range == VncMedia::ColorRange::Full;
    const float unit = ten ? 4.0f : 1.0f;              // 10-bit code values are the 8-bit ones times four
    const float maximum = ten ? 1023.0f : 255.0f;
    params.yOffset = full ? 0.0f : 16.0f * unit;
    params.yScale = full ? 1.0f / maximum : 1.0f / (219.0f * unit);
    params.cOffset = 128.0f * unit;
    params.cScale = full ? 1.0f / maximum : 1.0f / (224.0f * unit);
    // Unknown matrix is BT.601, as before. A PQ/HLG source without a matrix is BT.2020 by definition.
    double kr = 0.299;
    double kb = 0.114;
    const bool hdr = format.transfer == VncMedia::Transfer::Pq || format.transfer == VncMedia::Transfer::Hlg;
    if (format.matrix == VncMedia::ColorMatrix::Bt709) {
        kr = 0.2126;
        kb = 0.0722;
    } else if (format.matrix == VncMedia::ColorMatrix::Bt2020 ||
               (hdr && format.matrix == VncMedia::ColorMatrix::Unknown)) {
        kr = 0.2627;
        kb = 0.0593;
    }
    const double kg = 1 - kr - kb;
    params.rcr = static_cast<float>(2 * (1 - kr));
    params.gcb = static_cast<float>(-2 * kb * (1 - kb) / kg);
    params.gcr = static_cast<float>(-2 * kr * (1 - kr) / kg);
    params.bcb = static_cast<float>(2 * (1 - kb));
    params.transfer = format.transfer == VncMedia::Transfer::Pq ? PlanarGlTransfer::Pq :
        (format.transfer == VncMedia::Transfer::Hlg ? PlanarGlTransfer::Hlg : PlanarGlTransfer::Sdr);
    return params;
}

/** The 10-bit code value the shader reads from one stored 16-bit word. */
inline uint32_t PlanarGlSample(uint16_t word, int sampleShift) {
    return static_cast<uint32_t>(word) >> sampleShift;
}

namespace PlanarHdrDetail {
inline float Clamp01(float v) { return std::min(1.0f, std::max(0.0f, v)); }

// SMPTE ST 2084 EOTF: non-linear signal -> nits.
inline float PqToNits(float e) {
    constexpr float m1 = 2610.0f / 16384.0f;
    constexpr float m2 = 2523.0f / 4096.0f * 128.0f;
    constexpr float c1 = 3424.0f / 4096.0f;
    constexpr float c2 = 2413.0f / 4096.0f * 32.0f;
    constexpr float c3 = 2392.0f / 4096.0f * 32.0f;
    const float p = std::pow(Clamp01(e), 1.0f / m2);
    return 10000.0f * std::pow(std::max(p - c1, 0.0f) / (c2 - c3 * p), 1.0f / m1);
}

// ARIB STD-B67 inverse OETF: non-linear signal -> scene light 0..1.
inline float HlgToScene(float e) {
    constexpr float a = 0.17883277f;
    constexpr float b = 0.28466892f;
    constexpr float c = 0.55991073f;
    const float x = Clamp01(e);
    return x <= 0.5f ? x * x / 3.0f : (std::exp((x - c) / a) + b) / 12.0f;
}

inline float SrgbEncode(float linear) {
    const float x = Clamp01(linear);
    return x <= 0.0031308f ? 12.92f * x : 1.055f * std::pow(x, 1.0f / 2.4f) - 0.055f;
}
}  // namespace PlanarHdrDetail

/**
 * Host reference of the shader's HDR -> SDR step. Input: non-linear BT.2020 R'G'B' (0..1) after the YUV matrix.
 * PQ: ST 2084 to nits. HLG: inverse OETF and the BT.2100 OOTF for a 1000-nit display (system gamma 1.2). Then: nits
 * relative to 203-nit reference white, BT.2020 -> BT.709 primaries, an extended Reinhard curve on luminance whose
 * white point is the assumed 1000-nit peak (hue kept, the brightest channel bounded), and the sRGB encoding.
 * SDR input is returned unchanged.
 */
inline std::array<float, 3> PlanarToneMapReference(std::array<float, 3> rgb, PlanarGlTransfer transfer) {
    using namespace PlanarHdrDetail;
    if (transfer == PlanarGlTransfer::Sdr) {
        return rgb;
    }
    std::array<float, 3> nits {};
    if (transfer == PlanarGlTransfer::Pq) {
        for (size_t i = 0; i < 3; ++i) nits[i] = PqToNits(rgb[i]);
    } else {
        std::array<float, 3> scene {};
        for (size_t i = 0; i < 3; ++i) scene[i] = HlgToScene(rgb[i]);
        const float ys = 0.2627f * scene[0] + 0.6780f * scene[1] + 0.0593f * scene[2];
        const float gain = kPlanarHdrPeakNits * std::pow(std::max(ys, 1e-6f), 0.2f);
        for (size_t i = 0; i < 3; ++i) nits[i] = gain * scene[i];
    }
    std::array<float, 3> l {};
    for (size_t i = 0; i < 3; ++i) l[i] = nits[i] / kPlanarHdrReferenceWhiteNits;
    const std::array<float, 3> s {
        std::max(0.0f, 1.6605f * l[0] - 0.5876f * l[1] - 0.0728f * l[2]),
        std::max(0.0f, -0.1246f * l[0] + 1.1329f * l[1] - 0.0083f * l[2]),
        std::max(0.0f, -0.0182f * l[0] - 0.1006f * l[1] + 1.1187f * l[2]),
    };
    const float white = kPlanarHdrPeakNits / kPlanarHdrReferenceWhiteNits;
    const float y = 0.2126f * s[0] + 0.7152f * s[1] + 0.0722f * s[2];
    std::array<float, 3> mapped {0.0f, 0.0f, 0.0f};
    if (y > 1e-6f) {
        const float yMapped = y * (1.0f + y / (white * white)) / (1.0f + y);
        const float ratio = yMapped / y;
        float peak = 0.0f;
        for (size_t i = 0; i < 3; ++i) {
            mapped[i] = s[i] * ratio;
            peak = std::max(peak, mapped[i]);
        }
        if (peak > 1.0f) {
            for (size_t i = 0; i < 3; ++i) mapped[i] /= peak;
        }
    }
    return {SrgbEncode(mapped[0]), SrgbEncode(mapped[1]), SrgbEncode(mapped[2])};
}

}  // namespace Render

#endif  // REMOTEDESK_RENDER_PLANAR_GL_FORMAT_POLICY_H
