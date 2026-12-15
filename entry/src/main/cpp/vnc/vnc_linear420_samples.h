// Bounded linear-buffer sample packing for the fixed synthetic platform probe.
#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace VncBufferSamples {
enum class Storage { Nv12, Nv21, Msb10Uv, Msb10Vu, Lsb10Uv, Lsb10Vu };
struct View {
    const uint8_t* data=nullptr;
    int64_t capacity=0,offset=0,bytes=0;
    int32_t width=0,height=0,stride=0,sliceHeight=0;
};
struct Packed {
    std::vector<uint8_t> bytes;
    unsigned bits=0;
    uint64_t readEnd=0;
    unsigned minimum=0,maximum=0;
    std::array<uint64_t,4> lowTwoBits{};
};
const char* storageName(Storage storage);
// The caller retains the buffer for the complete call. Output is published
// only on success. Capacity and active output range both bound every read.
bool pack(const View& view,Storage storage,Packed& output,std::string& error);
}
