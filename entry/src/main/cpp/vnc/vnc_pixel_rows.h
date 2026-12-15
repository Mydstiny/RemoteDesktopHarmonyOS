/** Bounded whole-row conversion; wire parsing and stream dictionaries stay ordered. */
#ifndef VNC_PIXEL_ROWS_H
#define VNC_PIXEL_ROWS_H
#include "vnc_rfb_protocol.h"
#include <array>
#include <cstddef>
#include <cstdint>
#if defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#endif
namespace VncPixels {
class RowConverter final {
public:
    // false is an independent scalar path for measurements and negative controls.
    RowConverter(const VncRfbProtocol::PixelFormat& format, bool compact,
                 bool blueFirst, bool optimize = true)
        : format_(format), blueFirst_(blueFirst) {
        // The protocol validator also checks component shift bounds before use.
        if (!VncRfbProtocol::compactPixelBytes(format)) return;
        bytes_ = compact ? VncRfbProtocol::compactPixelBytes(format) : format.bitsPerPixel/8;
        high_ = compact && bytes_ == 3 && format.redShift >= 8 &&
            format.greenShift >= 8 && format.blueShift >= 8;
        if (!optimize) return;
        if (format.bitsPerPixel==32 && format.redMax==255 && format.greenMax==255 && format.blueMax==255 &&
            format.redShift%8==0 && format.greenShift%8==0 && format.blueShift%8==0) {
            red_=offset(format.redShift); green_=offset(format.greenShift); blue_=offset(format.blueShift);
            if (red_<bytes_ && green_<bytes_ && blue_<bytes_ && red_!=green_ && red_!=blue_ && green_!=blue_)
                mode_=Mode::Bytes;
        } else if (format.bitsPerPixel==16 && format.redMax==31 && format.greenMax==63 && format.blueMax==31 &&
            format.greenShift==5 && ((format.redShift==11 && format.blueShift==0) ||
            (format.redShift==0 && format.blueShift==11))) mode_=Mode::Rgb565;
        else if (format.bitsPerPixel==8 && format.redMax==7 && format.greenMax==7 && format.blueMax==3 &&
            format.redShift==5 && format.greenShift==2 && format.blueShift==0) mode_=Mode::Rgb332;
    }
    size_t bytesPerPixel() const { return bytes_; }
    bool isByteLayout() const { return mode_==Mode::Bytes; }
    bool convert(const uint8_t* source, size_t sourceSize, uint8_t* destination,
                 size_t destinationSize, size_t count) const {
        if (!bytes_ || !source || !destination || !count || count>8192 ||
            sourceSize<count*bytes_ || destinationSize<count*4) return false;
        // Public helpers reject overlap instead of depending on loop direction.
        const auto s=reinterpret_cast<uintptr_t>(source),d=reinterpret_cast<uintptr_t>(destination);
        if (s<d ? d-s<count*bytes_ : s-d<count*4) return false;
        size_t done=0;
#if defined(__aarch64__) && defined(__ARM_NEON)
        if (mode_==Mode::Bytes) {
            const auto first=blueFirst_?blue_:red_,third=blueFirst_?red_:blue_;
            for(;count-done>=16;done+=16) {
                uint8x16x4_t output;
                if(bytes_==3) {
                    const auto input=vld3q_u8(source+done*3);
                    output.val[0]=input.val[first];output.val[1]=input.val[green_];output.val[2]=input.val[third];
                } else {
                    const auto input=vld4q_u8(source+done*4);
                    output.val[0]=input.val[first];output.val[1]=input.val[green_];output.val[2]=input.val[third];
                }
                output.val[3]=vdupq_n_u8(255);vst4q_u8(destination+done*4,output);
            }
        }
#endif
        for(;done<count;++done) {
            const auto* p=source+done*bytes_;uint8_t r,g,b;
            if(mode_==Mode::Bytes) {r=p[red_];g=p[green_];b=p[blue_];}
            else if(mode_==Mode::Rgb565) {
                const unsigned v=format_.bigEndian ? (unsigned(p[0])<<8)|p[1] : unsigned(p[0])|(unsigned(p[1])<<8);
                r=scale5[(v>>format_.redShift)&31];g=scale6[(v>>5)&63];b=scale5[(v>>format_.blueShift)&31];
            } else if(mode_==Mode::Rgb332) {r=scale3[p[0]>>5];g=scale3[(p[0]>>2)&7];b=scale2[p[0]&3];}
            else {
                uint32_t value=0;
                if(format_.bigEndian)for(size_t n=0;n<bytes_;++n)value=(value<<8)|p[n];
                else for(size_t n=0;n<bytes_;++n)value|=uint32_t(p[n])<<(8*n);
                if(high_)value<<=8;
                r=uint8_t(((value>>format_.redShift)&format_.redMax)*255U/format_.redMax);
                g=uint8_t(((value>>format_.greenShift)&format_.greenMax)*255U/format_.greenMax);
                b=uint8_t(((value>>format_.blueShift)&format_.blueMax)*255U/format_.blueMax);
            }
            auto* out=destination+done*4;out[0]=blueFirst_?b:r;out[1]=g;out[2]=blueFirst_?r:b;out[3]=255;
        }
        return true;
    }
private:
    enum class Mode { Generic, Bytes, Rgb565, Rgb332 };
    size_t offset(uint8_t shift) const {
        const auto byte=static_cast<size_t>(shift/8)-(high_?1U:0U);
        return format_.bigEndian ? bytes_-1-byte : byte;
    }
    inline static constexpr std::array<uint8_t,4> scale2{{0,85,170,255}};
    inline static constexpr std::array<uint8_t,8> scale3{{0,36,72,109,145,182,218,255}};
    inline static constexpr std::array<uint8_t,32> scale5 = []{
        std::array<uint8_t,32> out{};for(size_t n=0;n<out.size();++n)out[n]=uint8_t(n*255/31);return out;
    }();
    inline static constexpr std::array<uint8_t,64> scale6 = []{
        std::array<uint8_t,64> out{};for(size_t n=0;n<out.size();++n)out[n]=uint8_t(n*255/63);return out;
    }();
    VncRfbProtocol::PixelFormat format_;
    bool blueFirst_,high_=false;
    size_t bytes_=0,red_=0,green_=0,blue_=0;
    Mode mode_=Mode::Generic;
};
} // namespace VncPixels
#endif
