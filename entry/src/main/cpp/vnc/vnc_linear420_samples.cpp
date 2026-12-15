#include "vnc_linear420_samples.h"
#include <algorithm>
#include <new>
#include <utility>

namespace VncBufferSamples {
const char* storageName(Storage storage) {
    switch(storage) {
        case Storage::Nv12:return "NV12";case Storage::Nv21:return "NV21";
        case Storage::Msb10Uv:return "LE16_MSB10_UV";case Storage::Msb10Vu:return "LE16_MSB10_VU";
        case Storage::Lsb10Uv:return "LE16_LSB10_UV";case Storage::Lsb10Vu:return "LE16_LSB10_VU";
    }
    return "UNKNOWN";
}
bool pack(const View& v,Storage storage,Packed& output,std::string& error) {
    output=Packed{};error.clear();
    constexpr int64_t maxBytes=64LL*1024*1024;
    if(!v.data||v.capacity<=0||v.capacity>maxBytes||v.offset<0||v.offset>v.capacity||
       v.bytes<=0||v.bytes>v.capacity-v.offset) {error="INVALID_RANGE";return false;}
    if(v.width<=0||v.height<=0||v.width>4096||v.height>4096||
       static_cast<uint64_t>(v.width)*v.height>1024U*1024U||v.stride<=0||
       v.stride>maxBytes||v.sliceHeight<v.height||v.sliceHeight>8192) {error="GEOMETRY_OR_BUDGET";return false;}
    unsigned sampleBytes=1;bool vu=false,msb=false;
    switch(storage) {
        case Storage::Nv12:break;case Storage::Nv21:vu=true;break;
        case Storage::Msb10Uv:sampleBytes=2;msb=true;break;
        case Storage::Msb10Vu:sampleBytes=2;msb=true;vu=true;break;
        case Storage::Lsb10Uv:sampleBytes=2;break;
        case Storage::Lsb10Vu:sampleBytes=2;vu=true;break;
        default:error="UNKNOWN_STORAGE";return false;
    }
    const uint64_t width=v.width,height=v.height,stride=v.stride;
    const uint64_t cw=(width+1)/2,ch=(height+1)/2;
    if(width*sampleBytes>stride||cw*2*sampleBytes>stride) {error="ROW_TOO_SHORT";return false;}
    const uint64_t uvOffset=stride*static_cast<uint64_t>(v.sliceHeight);
    const uint64_t yEnd=(height-1)*stride+width*sampleBytes;
    const uint64_t uvEnd=uvOffset+(ch-1)*stride+cw*2*sampleBytes;
    if(yEnd>static_cast<uint64_t>(v.bytes)||uvEnd>static_cast<uint64_t>(v.bytes)) {error="PLANE_OUTSIDE_ACTIVE_RANGE";return false;}
    const uint64_t samples=width*height+2*cw*ch,total=samples*sampleBytes;
    if(total>static_cast<uint64_t>(maxBytes)) {error="OUTPUT_BUDGET";return false;}
    Packed packed;packed.bits=sampleBytes==1?8:10;packed.minimum=sampleBytes==1?255:1023;
    packed.readEnd=std::max(yEnd,uvEnd);
    try {packed.bytes.resize(static_cast<size_t>(total));}catch(const std::bad_alloc&){error="ALLOCATION";return false;}
    const auto* base=v.data+static_cast<size_t>(v.offset);
    const auto sample=[&](uint64_t position,uint64_t destination) {
        unsigned value=base[position];
        if(sampleBytes==2) {
            value|=static_cast<unsigned>(base[position+1])<<8;
            if((msb&&(value&63U))||(!msb&&value>1023U))return false;
            if(msb)value>>=6;
        }
        packed.bytes[destination*sampleBytes]=static_cast<uint8_t>(value);
        if(sampleBytes==2)packed.bytes[destination*sampleBytes+1]=static_cast<uint8_t>(value>>8);
        packed.minimum=std::min(packed.minimum,value);packed.maximum=std::max(packed.maximum,value);
        ++packed.lowTwoBits[value&3U];return true;
    };
    for(uint64_t row=0;row<height;++row)for(uint64_t col=0;col<width;++col)
        if(!sample(row*stride+col*sampleBytes,row*width+col)){error="NONZERO_RESERVED_BITS";return false;}
    for(uint64_t row=0;row<ch;++row)for(uint64_t col=0;col<cw;++col) {
        const uint64_t position=uvOffset+row*stride+col*2*sampleBytes,index=row*cw+col;
        if(!sample(position+(vu?sampleBytes:0),width*height+index)||
           !sample(position+(vu?0:sampleBytes),width*height+cw*ch+index)) {error="NONZERO_RESERVED_BITS";return false;}
    }
    output=std::move(packed);return true;
}
}
