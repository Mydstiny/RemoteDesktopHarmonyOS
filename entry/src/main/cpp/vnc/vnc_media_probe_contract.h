/** Portable bounds/admission for a Debug-only, synthetic media probe. */
#pragma once
#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <limits>

namespace VncMediaProbe {
constexpr int64_t kMaxOutputBytes=64LL*1024*1024;
constexpr uint64_t kCaseBudgetMs=2000;
constexpr size_t kMaxReportBytes=128U*1024U;

inline bool readableRange(int64_t offset,int64_t bytes,int64_t capacity) {
    return offset>=0 && bytes>0 && capacity>0 && capacity<=kMaxOutputBytes &&
        offset<=capacity && bytes<=capacity-offset;
}

class Budget final {
public:
    explicit Budget(uint64_t start) : deadline_(start>UINT64_MAX-kCaseBudgetMs ? UINT64_MAX : start+kCaseBudgetMs) {}
    int64_t queryWaitUs(uint64_t now) const {
        return now>=deadline_ ? 0 : static_cast<int64_t>(std::min<uint64_t>(25,deadline_-now))*1000;
    }
    bool expired(uint64_t now) const {return now>=deadline_;}
private:
    uint64_t deadline_;
};

// Completion can arrive after a successor has reserved a slot; a stale release
// never clears that successor's admission. Tokens do not wrap.
class Admission final {
public:
    uint64_t reserve() {
        uint64_t value=next_.load(std::memory_order_relaxed);
        do {if(value==UINT64_MAX)return 0;}
        while(!next_.compare_exchange_weak(value,value+1,std::memory_order_relaxed));
        uint64_t empty=0;
        return active_.compare_exchange_strong(empty,value+1,std::memory_order_acq_rel) ? value+1 : 0;
    }
    bool release(uint64_t token) {
        return token && active_.compare_exchange_strong(token,0,std::memory_order_acq_rel);
    }
private:
    std::atomic<uint64_t> next_{0},active_{0};
};

enum class Chroma {Unknown,Rgb,Yuv420,Yuv444};
enum class Precision {Unknown,KnownReduction,NoDescriptorReductionKnown};
inline Precision assessPrecision(int inputBits,Chroma inputChroma,int outputBits,Chroma outputChroma) {
    if((inputBits!=8 && inputBits!=10) || inputChroma==Chroma::Unknown ||
       (outputBits!=8 && outputBits!=10) || outputChroma==Chroma::Unknown)return Precision::Unknown;
    if(outputBits<inputBits || (inputChroma==Chroma::Yuv444 && outputChroma==Chroma::Yuv420))
        return Precision::KnownReduction;
    // This is a descriptor observation, never a colour/precision preservation proof.
    return Precision::NoDescriptorReductionKnown;
}

inline bool descriptorsConflict(int codecBits,Chroma codecChroma,int nativeBits,Chroma nativeChroma) {
    return codecBits>0 && nativeBits>0 && codecChroma!=Chroma::Unknown && nativeChroma!=Chroma::Unknown &&
        (codecBits!=nativeBits || codecChroma!=nativeChroma);
}
inline Precision assessOutputDescriptors(int inputBits,Chroma inputChroma,int codecBits,Chroma codecChroma,
                                        int nativeBits,Chroma nativeChroma) {
    // The observed HEVC Main10 decoder labels its codec description NV12 but
    // allocates a P010 native buffer. Keep that disagreement explicit; neither
    // label alone proves preserved samples or an actual precision reduction.
    if(descriptorsConflict(codecBits,codecChroma,nativeBits,nativeChroma))return Precision::Unknown;
    if(nativeBits>0 && nativeChroma!=Chroma::Unknown)
        return assessPrecision(inputBits,inputChroma,nativeBits,nativeChroma);
    return assessPrecision(inputBits,inputChroma,codecBits,codecChroma);
}
} // namespace VncMediaProbe
