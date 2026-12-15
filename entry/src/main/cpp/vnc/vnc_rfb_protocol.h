/**
 * vnc_rfb_protocol.h - pure byte-level contracts shared by the VNC runtime
 * and the host-side native tests.
 */
#ifndef VNC_RFB_PROTOCOL_H
#define VNC_RFB_PROTOCOL_H

#include "vnc_pixel_format.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace VncRfbProtocol {

constexpr size_t kProtocolVersionBytes = 12;
constexpr size_t kUltraVncRepeaterFieldBytes = 250;
constexpr int kDesktopSizeEncoding = -223;
constexpr int kExtendedDesktopSizeEncoding = -308;
constexpr int kQemuExtendedKeyEncoding = -258;
constexpr int kLastRectEncoding = -224;
constexpr int kRawEncoding = 0;
constexpr int kCopyRectEncoding = 1;
constexpr int kHextileEncoding = 5;
constexpr int kTightEncoding = 7;
constexpr int kZrleEncoding = 16;
constexpr uint8_t kUltraVncMonitorInfoMessage = 252;
constexpr uint8_t kUltraVncSetMonitorMessage = 254;
constexpr int kUltraVncMonitorInfoEncoding = -32763;
/**
 * ExtendedMouseButtons pseudo-encoding (rfbproto, TigerVNC). Once the server acknowledges it with an empty rectangle
 * of this encoding, a PointerEvent whose first mask byte has bit 7 set carries one more byte with buttons 8 (Back,
 * bit 0) and 9 (Forward, bit 1).
 */
constexpr int kExtendedMouseButtonsEncoding = -316;
/** Logical pointer mask bits beyond the 8-bit RFB mask: bit 7 = button 8 (Back), bit 8 = button 9 (Forward). */
constexpr int kPointerBackBit = 0x80;
constexpr int kPointerForwardBit = 0x100;
constexpr size_t kMaxTextInputCodepoints = 4096;
using KeyEvent = std::array<uint8_t, 8>;
uint32_t keySymForHarmonyCode(uint32_t keyCode);
KeyEvent buildKeyEvent(uint32_t keysym, bool pressed);

struct PhysicalKeyEvent {
    std::array<uint8_t, 12> bytes{};
    size_t length = 0;
};
PhysicalKeyEvent buildPhysicalKeyEvent(uint32_t keyCode, bool pressed, bool qemuExtended);
// UI-normalized VNC wheel input can emit up to 80 clicks after the device-
// accepted 10x gain. Keep a bounded margin for direct native callers without
// truncating the supported ArkTS path.
constexpr int kMaxWheelBurstSteps = 128;

/** Accept only the RFB 3.x banner versions supported by the engine. */
bool protocolBannerIsSupported(const uint8_t* data, size_t size);
/** The RFB ClientInit shared flag. A viewer always sends one byte. */
uint8_t clientInitSharedFlag();

/** macOS Screen Sharing / Apple Remote Desktop advertise "RFB 003.889". */
constexpr int kAppleRfbMinor = 889;
constexpr uint8_t kSecurityTypeNone = 1;
constexpr uint8_t kSecurityTypeVncAuth = 2;
constexpr uint8_t kSecurityTypeAppleRemoteDesktop = 30;
/** Bounded ARD Diffie-Hellman key length (Apple uses 128 bytes). */
constexpr size_t kArdMaxKeyBytes = 1024;
constexpr size_t kArdCredentialBlockBytes = 128;

/**
 * Normalize an advertised RFB 3.x minor version to a published wire
 * dialect. RFC 6143 defines 3.3, 3.7 and 3.8. Apple's 3.889 is a 3.8
 * superset (noVNC and libvncclient answer "RFB 003.008"); every other 3.x
 * value is handled as 3.3 rather than being silently upgraded.
 */
int normalizeRfbMinor(int advertisedMinor);

/** Whether the server banner is Apple's RFB 3.889 dialect. */
bool isAppleRfbMinor(int advertisedMinor);

/** RSA-AES (RA2 family, RealVNC). 13/133 (RA2r two-step) are not implemented. */
constexpr uint8_t kSecurityTypeRa2 = 5;
constexpr uint8_t kSecurityTypeRa2ne = 6;
constexpr uint8_t kSecurityTypeRa2_256 = 129;
constexpr uint8_t kSecurityTypeRa2ne_256 = 130;

/**
 * Pick the security type for an RFB 3.7/3.8 security list. Apple Remote
 * Desktop (30) is chosen only when a username and password are configured;
 * with a password the RSA-AES types come next (129, 5, then the
 * handshake-only 130, 6), all ahead of VNC Authentication (2); None (1)
 * needs allowNone. Returns 0 when nothing offered is usable. With
 * requireRsaAes (the server's RSA key is pinned) only the RSA-AES types are
 * eligible, so a tampered list cannot downgrade a pinned host to 2, 30 or 1.
 */
uint8_t selectSecurityType(const std::vector<uint8_t>& offered, bool hasUsername,
                           bool hasPassword, bool allowNone, bool requireRsaAes = false);

/** secure_only ("仅加密") without TLS: only RSA-AES types that encrypt the whole session qualify. */
bool securityPolicyRequiresRsaAesSession(const std::string& policy, bool tls);

/** Whether a type number is registered to RealVNC (3-15 and 128-255) in rfbproto. */
bool isRealVncSecurityType(uint8_t type);

/** Comma-separated decimal list of offered security types, e.g. "30,33,36". */
std::string securityTypeList(const std::vector<uint8_t>& offered);

/**
 * Build the 128-byte ARD credential block: username NUL-terminated (at most
 * 63 bytes) in the first 64 bytes, password NUL-terminated (at most 63
 * bytes) in the last 64; remaining bytes are taken from filler (random in
 * production). filler must hold kArdCredentialBlockBytes bytes.
 */
std::array<uint8_t, kArdCredentialBlockBytes> buildArdCredentialBlock(
    const std::string& username, const std::string& password,
    const uint8_t* filler);

/**
 * Apple Remote Desktop (security type 30) Diffie-Hellman response, as in
 * noVNC _negotiateARDAuth and libvncclient HandleARDAuth: shared secret =
 * peerKey^private mod prime padded to keyLen, AES-128-ECB key = MD5(secret),
 * output = AES(credential block) (128 bytes) followed by the client public
 * key (keyLen bytes). testPrivateKey/testFiller make the output
 * deterministic for host tests; production passes nullptr.
 */
bool buildArdAuthResponse(uint16_t generator, const uint8_t* prime,
                          const uint8_t* peerPublicKey, size_t keyLen,
                          const std::string& username, const std::string& password,
                          std::vector<uint8_t>& response, std::string& error,
                          const uint8_t* testPrivateKey = nullptr,
                          size_t testPrivateKeyLen = 0,
                          const uint8_t* testFiller = nullptr);

/**
 * Legacy RFB 3.3 peers include macOS Screen Sharing, which can defer its
 * first Cursor pseudo-rectangle. Keep a local pointer during that bootstrap;
 * modern peers without a Cursor rectangle are treated as framebuffer-cursor
 * servers (for example UltraVNC with cursor-shape updates disabled).
 */
bool keepsLocalCursorDuringBootstrap(int negotiatedMinor);

/**
 * Whether the negotiated security type is followed by SecurityResult.
 * RFB 3.3/3.7 None proceed directly to ClientInit; RFB 3.8 None and VNC
 * Authentication use SecurityResult.
 */
bool securityResultExpected(int negotiatedMinor, uint8_t selectedSecurityType);

/**
 * Build an RFB FramebufferUpdateRequest. The wire message is exactly
 * message-type, incremental, x, y, width and height (10 bytes total); unlike
 * SetPixelFormat and SetEncodings it has no padding byte.
 */
std::vector<uint8_t> buildFramebufferUpdateRequest(bool incremental,
                                                   uint16_t width,
                                                   uint16_t height);

/**
 * Build a bounded RFB PointerEvent wheel burst. Each logical step is one
 * button-4/5 down/up pair, preserving held primary buttons and clamping the
 * coordinates to the negotiated framebuffer.
 */
std::vector<uint8_t> buildPointerWheelBurst(int buttonMask, int x, int y,
                                            int delta, int framebufferWidth,
                                            int framebufferHeight);

/**
 * Build one PointerEvent from a logical mask (bits 0..2 = L/M/R, kPointerBackBit, kPointerForwardBit). With the
 * server's ExtendedMouseButtons acknowledgement and a side button held, the message is the 7-byte extended form;
 * otherwise the classic 6-byte form, where Back stays on bit 7 (button 8) and Forward cannot be expressed.
 */
std::vector<uint8_t> buildPointerEvent(int buttonMask, int x, int y, bool extendedMouseButtons);

/** Horizontal counterpart: button 6 (left) for a negative delta, button 7 (right) for a positive one. */
std::vector<uint8_t> buildPointerHorizontalWheelBurst(int buttonMask, int x, int y,
                                                      int delta, int framebufferWidth,
                                                      int framebufferHeight);

/**
 * Resolve the requested true-colour depth. Explicit 8/16/32-bit choices win;
 * auto uses 8-bit for the speed preset or Retina-sized desktops and 32-bit
 * otherwise. RFB 3.3 is conservatively clamped to 16-bit because macOS Screen
 * Sharing closes the connection immediately after an RGB332 request. The
 * quality preset keeps 32-bit unless depth is explicit.
 */
int effectiveTrueColorDepth(const std::string& requestedDepth,
                            const std::string& qualityPreset,
                            uint64_t desktopPixels,
                            int negotiatedMinor = 8, bool tightJpeg = false);

/** Build the exact 20-byte SetPixelFormat packet for 8/16/32-bit true colour. */
std::vector<uint8_t> buildSetPixelFormat(int colorDepth);

/**
 * Build the SetEncodings packet. Auto/zrle prefer ZRLE then Hextile; an
 * explicit hextile request reverses that order. Tight explicitly requests the
 * Tight decoder before ZRLE/Hextile. JPEG quality is explicitly optional;
 * the no-zlib pseudo-encoding is not sent. Raw remains the mandatory fallback. Cursor,
 * DesktopSize and LastRect are always advertised. Unknown requests are rejected.
 */
// jpegQuality=-1 preserves lossless Tight; 0..9 emits exactly -32+quality.
std::vector<uint8_t> buildSetEncodings(const std::string& preferredEncoding, int jpegQuality = -1,
                                      bool flowExtensions = false, bool desktopExtensions = false,
                                      bool extendedClipboard = false);

namespace Clipboard {
constexpr int32_t kEncoding = -1063131698; // 0xc0a1e5ce
constexpr uint32_t kText = 1;
constexpr uint32_t kFormatMask = 0xffff;
constexpr uint32_t kCaps = 1U << 24;
constexpr uint32_t kRequest = 1U << 25;
constexpr uint32_t kPeek = 1U << 26;
constexpr uint32_t kNotify = 1U << 27;
constexpr uint32_t kProvide = 1U << 28;
constexpr uint32_t kActionMask = 0xff000000;
constexpr size_t kMaxTextBytes = 1024 * 1024;
constexpr size_t kMaxMessageBytes = kMaxTextBytes + 4096; // zlib overhead, text length and flags
struct Message {
    uint32_t flags = 0;
    uint32_t unsolicitedTextBytes = 0;
};

// Bodies begin with the 32-bit flags after ServerCutText's negated length.
bool parseMessage(const std::vector<uint8_t>& body, Message& message);
std::vector<uint8_t> buildControl(uint32_t flags);
// RFB transports Unicode text with CRLF line endings and a terminating NUL.
bool makeWireText(std::string_view text, std::string& wire);
std::vector<uint8_t> buildProvide(const std::string& wireText);
bool decodeProvide(const std::vector<uint8_t>& body, std::string& text);
} // namespace Clipboard

/** Build UltraVNC's monitor-selection client message (type, monitor, padding). */
std::vector<uint8_t> buildUltraVncSetMonitor(uint8_t monitor);

/** Parse the three bytes following an UltraVNC monitor-info server message. */
bool parseUltraVncMonitorInfo(const uint8_t* data, size_t size,
                              uint8_t& monitorCount);

/**
 * Whether soft-keyboard text may be sent for the current session. Clipboard
 * policy is intentionally not an input gate: text uses RFB KeyEvent while
 * clipboard synchronization uses ClientCutText.
 */
bool canSendTextInput(bool viewOnly, bool clipboardEnabled, bool connected);

/**
 * Strictly decode UTF-8 and build one RFB KeyEvent down/up pair per Unicode
 * code point. Latin-1 uses its legacy X11 keysym; other printable Unicode
 * values use the X11 0x01000000 Unicode keysym namespace.
 */
bool buildTextKeyEvents(const std::string& text, std::vector<uint8_t>& packet,
                        std::string& error);

/** Normalize the only supported VNC frame-rate limits. Zero means unbounded. */
int normalizeFrameRateLimit(int frameRateLimit);

/** Minimum interval between framebuffer update requests for the rate limit. */
uint64_t framebufferRequestIntervalMs(int frameRateLimit);

/** UltraVNC mode12 sends this exact repeater banner to a viewer. */
bool isUltraVncRepeaterBanner(const uint8_t* data, size_t size);

/**
 * Build the fixed-width display/proxy field consumed by the official
 * UltraVNC repeater listeners. The field is "ID:<target>" followed by NUL
 * padding and is exactly 250 bytes; it does not contain a newline.
 */
bool buildRepeaterTargetField(const std::string& target,
                              std::array<uint8_t, kUltraVncRepeaterFieldBytes>& field,
                              std::string& error);

/** Parse the same fixed-width field and return the target without the ID:. */
bool parseRepeaterTargetField(const uint8_t* data, size_t size, std::string& target,
                              std::string& error);

/** Number of bytes in a ZRLE CPIXEL for the negotiated true-colour format. */
size_t compactPixelBytes(const PixelFormat& format);

/** Maximum valid decompressed byte count for one bounded ZRLE rectangle. */
bool maxZrleDecodedBytes(int width, int height, const PixelFormat& format,
                         size_t& maxBytes);

/**
 * Decode the uncompressed tile stream for one ZRLE rectangle into tightly
 * packed RGBA bytes. The output contains exactly width*height*4 bytes.
 */
bool decodeZrleTiles(const PixelFormat& format, int width, int height,
                     const uint8_t* data, size_t size,
                     std::vector<uint8_t>& rgba, std::string& error);

/**
 * Decode one uncompressed ZRLE rectangle directly into a BGRA framebuffer.
 * destinationStride may be wider than the rectangle, allowing the decoder to
 * write a dirty rectangle in-place without allocating an intermediate frame.
 * On failure the destination may contain partial pixels but no bytes outside
 * the validated rectangle are written; callers must not present the frame.
 */
bool decodeZrleTilesToBgra(const PixelFormat& format, int width, int height,
                           const uint8_t* data, size_t size,
                           uint8_t* destination, size_t destinationSize,
                           size_t destinationStride, std::string& error);

/** Connection-scoped ZRLE pixel conversion, reusable scratch and bounded workers.
 * Decode calls for a connection remain serialized by its RFB receive loop.
 */
class ZrleBgraDecoder {
public:
    ZrleBgraDecoder();
    ~ZrleBgraDecoder();
    bool decode(const PixelFormat& format, int width, int height,
                const uint8_t* data, size_t size, uint8_t* destination,
                size_t destinationSize, size_t destinationStride, std::string& error);
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

/**
 * Connection-scoped RFC 6143 ZRLE inflater. One instance must be retained for
 * the entire RFB connection because successive rectangles share one zlib
 * stream.
 */
class ZrleInflater {
public:
    ZrleInflater();
    ~ZrleInflater();
    ZrleInflater(const ZrleInflater&) = delete;
    ZrleInflater& operator=(const ZrleInflater&) = delete;

    bool inflateChunk(const uint8_t* compressed, size_t compressedSize,
                      size_t maxOutputBytes, std::vector<uint8_t>& output,
                      std::string& error);

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace VncRfbProtocol

#endif // VNC_RFB_PROTOCOL_H
