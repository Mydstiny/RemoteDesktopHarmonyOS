/** Bounded byte-only JPEG adapter. No JPEG library object crosses this interface. */
#ifndef VNC_JPEG_DECODER_H
#define VNC_JPEG_DECODER_H
#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>

namespace VncJpeg {
constexpr size_t kMaxCompressedBytes = (1U << 22) - 1;
constexpr size_t kMaxPixels = 8U * 1024U * 1024U;
constexpr int kMaxProgressiveScans = 64;
constexpr int kIntermediateMemoryMiB = 64;
using Cancelled = std::function<bool()>;
struct Limits {
    int intermediateMemoryMiB = kIntermediateMemoryMiB;
    int progressiveScans = kMaxProgressiveScans;
};
// Dimensions must match the Tight rectangle. Output is borrowed BGRA; on a
// failure it may be partially written and the caller MUST NOT present the FBU.
// Cancellation is checked at stage boundaries; the bounded synchronous codec
// call is not preemptible. MAXMEMORY controls intermediate arrays, not total RSS.
bool decodeToBgra(const uint8_t* encoded, size_t encodedSize, int width, int height,
                  uint8_t* destination, size_t destinationSize, size_t stride,
                  const Cancelled& cancelled, std::string& error, const Limits& limits = {});
} // namespace VncJpeg
#endif
