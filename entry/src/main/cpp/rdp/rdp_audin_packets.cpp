/**
 * rdp_audin_packets.cpp — see rdp_audin_packets.h.
 */
#include "rdp/rdp_audin_packets.h"

#include <algorithm>
#include <cstring>

namespace RdpAudin {

size_t PacketBytes(uint16_t channels, uint16_t bitsPerSample, uint32_t sampleRate, uint32_t framesPerPacket) {
    const size_t frameBytes = static_cast<size_t>(channels) * (bitsPerSample / 8);
    if (frameBytes == 0 || sampleRate == 0) {
        return 0;
    }
    const size_t frames = framesPerPacket > 0 ? framesPerPacket : sampleRate / 50;
    return frames * frameBytes;
}

PcmPacketAssembler::PcmPacketAssembler(size_t packetBytes) : partial_(packetBytes) {}

void PcmPacketAssembler::reset() {
    filled_ = 0;
}

size_t PcmPacketAssembler::packetBytes() const {
    return partial_.size();
}

const uint8_t* PcmPacketAssembler::next(const uint8_t*& data, size_t& size) {
    const size_t packetSize = packetBytes();
    if (data == nullptr || size == 0 || packetSize == 0) { return nullptr; }
    if (filled_ == 0 && size >= packetSize) {
        const uint8_t* packet = data;
        data += packetSize;
        size -= packetSize;
        return packet;
    }
    const size_t append = std::min(size, packetSize - filled_);
    std::memcpy(partial_.data() + filled_, data, append);
    data += append;
    size -= append;
    filled_ += append;
    if (filled_ != packetSize) { return nullptr; }
    filled_ = 0;
    return partial_.data();
}

} // namespace RdpAudin
