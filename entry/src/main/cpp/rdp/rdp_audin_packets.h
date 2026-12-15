/**
 * rdp_audin_packets.h — pure packet math for the RDP microphone (no FreeRDP or platform dependency).
 */
#ifndef RDP_AUDIN_PACKETS_H
#define RDP_AUDIN_PACKETS_H

#include <cstddef>
#include <cstdint>
#include <vector>

namespace RdpAudin {

/** Bytes in one packet; FramesPerPacket 0 falls back to 20 ms. 0 for an unusable format. */
size_t PacketBytes(uint16_t channels, uint16_t bitsPerSample, uint32_t sampleRate, uint32_t framesPerPacket);

/** Joins fragmented PCM in one preallocated packet and borrows complete input packets directly. */
class PcmPacketAssembler {
public:
    explicit PcmPacketAssembler(size_t packetBytes);
    void reset();
    size_t packetBytes() const;
    const uint8_t* next(const uint8_t*& data, size_t& size);

private:
    std::vector<uint8_t> partial_;
    size_t filled_ = 0;
};

} // namespace RdpAudin

#endif // RDP_AUDIN_PACKETS_H
