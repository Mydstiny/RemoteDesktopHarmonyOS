#include "vnc_jpeg_decoder.h"
#include <turbojpeg.h>
#include <array>
#include <limits>
#include <memory>
#include <utility>

namespace VncJpeg {
bool decodeToBgra(const uint8_t* encoded, size_t encodedSize, int width, int height,
                  uint8_t* destination, size_t destinationSize, size_t stride,
                  const Cancelled& cancelled, std::string& error, const Limits& limits) {
    error.clear();
    auto fail = [&](const char* stage) {
        error = std::string("VNC JPEG ") + stage + " [E-VNC-JPEG]";
        return false;
    };
    if (limits.intermediateMemoryMiB < 1 || limits.intermediateMemoryMiB > kIntermediateMemoryMiB ||
        limits.progressiveScans < 1 || limits.progressiveScans > kMaxProgressiveScans) return fail("limits are invalid");
    if (!encoded || !encodedSize || encodedSize > kMaxCompressedBytes || !destination ||
        width <= 0 || height <= 0 || width > 2048 || height > 8192 ||
        static_cast<uint64_t>(width) * height > kMaxPixels) return fail("input exceeds the safe limit");
    const size_t rowBytes = static_cast<size_t>(width) * 4;
    if (stride < rowBytes || stride > static_cast<size_t>(std::numeric_limits<int>::max()) ||
        destinationSize < rowBytes ||
        (height > 1 && stride > (destinationSize - rowBytes) / (height - 1))) {
        return fail("destination is too small");
    }
    if (cancelled && cancelled()) return fail("cancelled before header");
    // TurboJPEG catches the JPEG C library's longjmp inside its C API. Our
    // RAII frame never installs a jump target or reuses an instance after error.
    std::unique_ptr<void, decltype(&tj3Destroy)> decoder(tj3Init(TJINIT_DECOMPRESS), tj3Destroy);
    if (!decoder) return fail("decoder allocation failed");
    for (const auto& parameter : std::array<std::pair<int, int>, 5>{{
        {TJPARAM_STOPONWARNING, 1}, {TJPARAM_SCANLIMIT, limits.progressiveScans},
        {TJPARAM_MAXMEMORY, limits.intermediateMemoryMiB}, {TJPARAM_MAXPIXELS, static_cast<int>(kMaxPixels)},
        {TJPARAM_SAVEMARKERS, 0}}}) {
        if (tj3Set(decoder.get(), parameter.first, parameter.second) != 0) return fail("safety parameter rejected");
    }
    if (tj3DecompressHeader(decoder.get(), encoded, encodedSize) != 0) return fail("header is malformed");
    if (cancelled && cancelled()) return fail("cancelled after header");
    if (tj3Get(decoder.get(), TJPARAM_JPEGWIDTH) != width ||
        tj3Get(decoder.get(), TJPARAM_JPEGHEIGHT) != height) return fail("dimensions differ from the rectangle");
    const int color = tj3Get(decoder.get(), TJPARAM_COLORSPACE);
    // These declarations establish one gray or three RGB/YCbCr components.
    // Reject CMYK/YCCK, high precision, arithmetic and lossless JPEG before
    // any output decoding. Tight pixel output remains 8-bit SDR BGRA.
    if (tj3Get(decoder.get(), TJPARAM_PRECISION) != 8 ||
        (color != TJCS_GRAY && color != TJCS_RGB && color != TJCS_YCbCr) ||
        tj3Get(decoder.get(), TJPARAM_LOSSLESS) != 0 ||
        tj3Get(decoder.get(), TJPARAM_ARITHMETIC) != 0) return fail("format is unsupported");
    if (cancelled && cancelled()) return fail("cancelled before decoding");
    if (tj3Decompress8(decoder.get(), encoded, encodedSize, destination,
                       static_cast<int>(stride), TJPF_BGRA) != 0) return fail("pixel decoding failed");
    if (cancelled && cancelled()) return fail("cancelled after decoding");
    return true;
}
} // namespace VncJpeg
