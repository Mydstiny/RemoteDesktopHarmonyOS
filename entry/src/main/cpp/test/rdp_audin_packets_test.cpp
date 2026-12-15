#include "test_runner.h"
#include "rdp/rdp_audin_packets.h"

#include <cstdint>
#include <array>
#include <cstring>

RDP_TEST_CASE(rdp_audin_packet_bytes_follow_server_frames) {
    RDP_ASSERT(RdpAudin::PacketBytes(2, 16, 44100, 4410) == 17640);
    RDP_ASSERT(RdpAudin::PacketBytes(1, 16, 16000, 320) == 640);
    // FramesPerPacket 0: 20 ms.
    RDP_ASSERT(RdpAudin::PacketBytes(1, 16, 48000, 0) == 1920);
    RDP_ASSERT(RdpAudin::PacketBytes(0, 16, 48000, 0) == 0);
    RDP_ASSERT(RdpAudin::PacketBytes(2, 16, 0, 100) == 0);
}

RDP_TEST_CASE(rdp_audin_packet_assembler_borrows_whole_packets_and_joins_fragments) {
    RdpAudin::PcmPacketAssembler assembler(4);
    const uint8_t first[] = {1, 2, 3, 4, 5};
    const uint8_t* data = first;
    size_t size = sizeof(first);
    RDP_ASSERT(assembler.next(data, size) == first);
    RDP_ASSERT(size == 1);
    RDP_ASSERT(assembler.next(data, size) == nullptr && size == 0);

    const uint8_t second[] = {6, 7, 8, 9, 10, 11, 12};
    const std::array<uint8_t, 4> expected = {5, 6, 7, 8};
    data = second;
    size = sizeof(second);
    const uint8_t* joined = assembler.next(data, size);
    RDP_ASSERT(joined != nullptr && std::memcmp(joined, expected.data(), expected.size()) == 0);
    RDP_ASSERT(assembler.next(data, size) == second + 3 && size == 0);
}

RDP_TEST_CASE(rdp_audin_packet_assembler_reset_never_mixes_old_and_new_fragments) {
    RdpAudin::PcmPacketAssembler assembler(4);
    const uint8_t old[] = {1, 2};
    const uint8_t* data = old;
    size_t size = sizeof(old);
    RDP_ASSERT(assembler.next(data, size) == nullptr && size == 0);
    assembler.reset();
    const uint8_t fresh[] = {3, 4, 5, 6};
    data = fresh;
    size = sizeof(fresh);
    RDP_ASSERT(assembler.next(data, size) == fresh && size == 0);

    RdpAudin::PcmPacketAssembler invalid(0);
    data = fresh;
    size = sizeof(fresh);
    RDP_ASSERT(invalid.next(data, size) == nullptr && size == sizeof(fresh));
}
