/** Connection-scoped Tight lossless decoder; see the project implementation plan. */
#ifndef VNC_TIGHT_DECODER_H
#define VNC_TIGHT_DECODER_H
#include "vnc_pixel_format.h"
#include "vnc_jpeg_decoder.h"
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

namespace VncTight {
using ReadExact = std::function<bool(uint8_t*, size_t, std::string&)>;
struct Statistics {
    uint64_t wireBytes = 0;
    uint64_t filteredBytes = 0;
    uint8_t control = 0;
    uint8_t filter = 0;
    uint8_t stream = 0;
    bool jpegDecoded = false;
};
struct Options {
    bool jpegNegotiated = false;
    VncJpeg::Cancelled cancelled;
};

// One decoder belongs to one RFB connection and its receive thread. All four
// dictionaries survive rectangles and DesktopSize, and die with the connection.
// Basic/Fill are lossless; JPEG additionally requires explicit negotiation.
// A failed rectangle poisons the decoder: the caller must terminate the stream.
// Destination writes are borrowed and MUST NOT be presented after a failure.
class Decoder {
public:
    Decoder();
    ~Decoder();
    Decoder(const Decoder&) = delete;
    Decoder& operator=(const Decoder&) = delete;
    bool decodeToBgra(const VncRfbProtocol::PixelFormat& format,
                      int width, int height, const ReadExact& read,
                      uint8_t* destination, size_t destinationSize, size_t stride,
                      Statistics& statistics, std::string& error,
                      const Options& options = {});
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
} // namespace VncTight
#endif
