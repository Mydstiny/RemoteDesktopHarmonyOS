/**
 * rdp_audin_device.h — the "ohos" audin subsystem: RDP microphone redirection (MS-RDPEAI) on OHAudio.
 *
 * FreeRDP's audin channel loads its capture backend by name. The adapter's static addin provider answers
 * ("audin", "ohos") with RdpAudinOhosEntry, so no FreeRDP patch is needed. The device offers 16-bit PCM only
 * (mono or stereo, 8–48 kHz); audin itself converts to whatever the server picked. PCM leaves in packets of the
 * server's FramesPerPacket, on the capturer's thread.
 */
#ifndef RDP_AUDIN_DEVICE_H
#define RDP_AUDIN_DEVICE_H

#include <cstddef>
#include <cstdint>

#include <freerdp/client/audin.h>

namespace RdpAudin {

struct SessionIdentity {
    uint64_t sessionId = 0;
    uint64_t connectionGeneration = 0;
};
/** Resolves the physical owner of this RDP context. Set once by the adapter. */
using SessionResolver = SessionIdentity (*)(rdpContext* context);
void SetSessionResolver(SessionResolver resolver);

/** Pure: whether the device opens this format. */
bool FormatSupported(const AUDIO_FORMAT* format);

/** Bytes in one packet for the format (rdp_audin_packets.h); FramesPerPacket 0 falls back to 20 ms. */
size_t PacketBytes(const AUDIO_FORMAT& format, uint32_t framesPerPacket);

} // namespace RdpAudin

extern "C" UINT VCAPITYPE RdpAudinOhosEntry(PFREERDP_AUDIN_DEVICE_ENTRY_POINTS entryPoints);

#endif // RDP_AUDIN_DEVICE_H
