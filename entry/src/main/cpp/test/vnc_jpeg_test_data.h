#ifndef VNC_JPEG_TEST_DATA_H
#define VNC_JPEG_TEST_DATA_H
#include "test_runner.h"
#include <turbojpeg.h>
#include <memory>
#include <vector>
namespace VncJpegTest {
using Bytes = std::vector<uint8_t>;
inline Bytes encode(int width = 16, int height = 16, bool progressive = false,
                    int pixelFormat = TJPF_RGB, int colorSpace = TJCS_YCbCr,
                    bool arithmetic = false, int quality = 95) {
    std::unique_ptr<void, decltype(&tj3Destroy)> codec(tj3Init(TJINIT_COMPRESS), tj3Destroy);
    RDP_ASSERT(codec);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_QUALITY, quality) == 0);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_SUBSAMP, pixelFormat == TJPF_GRAY ? TJSAMP_GRAY : TJSAMP_444) == 0);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_COLORSPACE, colorSpace) == 0);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_PROGRESSIVE, progressive ? 1 : 0) == 0);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_ARITHMETIC, arithmetic ? 1 : 0) == 0);
    const size_t channels = pixelFormat == TJPF_GRAY ? 1 : (pixelFormat == TJPF_CMYK ? 4 : 3);
    Bytes raw(static_cast<size_t>(width) * height * channels);
    for (size_t i = 0; i < raw.size(); ++i) raw[i] = channels == 1 ? 115 : static_cast<uint8_t>(40 + (i % channels) * 40);
    unsigned char* encoded = nullptr; size_t size = 0;
    RDP_ASSERT(tj3Compress8(codec.get(), raw.data(), width, 0, height, pixelFormat, &encoded, &size) == 0);
    Bytes result(encoded, encoded + size); tj3Free(encoded); return result;
}
inline Bytes encode12() {
    std::unique_ptr<void, decltype(&tj3Destroy)> codec(tj3Init(TJINIT_COMPRESS), tj3Destroy);
    RDP_ASSERT(codec);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_QUALITY, 95) == 0);
    RDP_ASSERT(tj3Set(codec.get(), TJPARAM_SUBSAMP, TJSAMP_444) == 0);
    std::vector<short> raw(16 * 16 * 3, 2048);
    unsigned char* encoded = nullptr; size_t size = 0;
    RDP_ASSERT(tj3Compress12(codec.get(), raw.data(), 16, 0, 16, TJPF_RGB, &encoded, &size) == 0);
    Bytes result(encoded, encoded + size); tj3Free(encoded); return result;
}
} // namespace VncJpegTest
#endif
