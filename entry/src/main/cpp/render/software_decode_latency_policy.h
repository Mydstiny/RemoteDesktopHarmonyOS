/**
 * software_decode_latency_policy.h — 软件视频解码低延迟展示策略
 */

#ifndef SOFTWARE_DECODE_LATENCY_POLICY_H
#define SOFTWARE_DECODE_LATENCY_POLICY_H

#include <chrono>
#include <cstddef>
#include <cstdint>

namespace Render {

// 压缩帧仍须全部解码以维护 VP8/VP9/AV1 参考链；积压时仅跳过昂贵的
// 色彩转换和纹理提交，追到队尾后立即恢复展示。
inline bool shouldPresentSoftwareDecodedFrame(size_t newerQueuedFrames) {
    return newerQueuedFrames <= 1;
}

inline constexpr int kSoftwareDecodeMaxOutputEdge = 1600;

inline void computeSoftwareDecodeOutputSize(int srcWidth, int srcHeight, bool allowNative1080p,
                                            int& outWidth, int& outHeight) {
    outWidth = srcWidth;
    outHeight = srcHeight;
    if (srcWidth <= 0 || srcHeight <= 0) {
        return;
    }
    if (allowNative1080p &&
        ((srcWidth <= 1920 && srcHeight <= 1080) || (srcWidth <= 1080 && srcHeight <= 1920))) {
        return;
    }
    const int maxEdge = srcWidth > srcHeight ? srcWidth : srcHeight;
    if (maxEdge <= kSoftwareDecodeMaxOutputEdge) {
        return;
    }
    outWidth = static_cast<int>((static_cast<int64_t>(srcWidth) * kSoftwareDecodeMaxOutputEdge) / maxEdge);
    outHeight = static_cast<int>((static_cast<int64_t>(srcHeight) * kSoftwareDecodeMaxOutputEdge) / maxEdge);
    outWidth = outWidth < 2 ? 2 : (outWidth & ~1);
    outHeight = outHeight < 2 ? 2 : (outHeight & ~1);
}

// Keep the resolution stable through isolated bursts. An idle desktop may
// send no frames for several seconds; allow the next caught-up frame to
// recover without waiting for a fixed number of empty-queue samples.
class SoftwareDecodeOutputPolicy {
public:
    using Clock = std::chrono::steady_clock;

    bool allowNative1080p(bool preferred, size_t newerQueuedFrames, Clock::time_point now) {
        if (!preferred) {
            *this = {};
            return false;
        }
        if (now - lastBacklogAt_ >= kRecoveryWindow) {
            pressureSamples_ = 0;
            limited_ = false;
        }
        if (newerQueuedFrames != 0) {
            lastBacklogAt_ = now;
            if (!limited_ && ++pressureSamples_ == kPressureSamplesBeforeLimit) {
                limited_ = true;
            }
        } else if (pressureSamples_ > 0) {
            --pressureSamples_;
        }
        return !limited_;
    }

private:
    static constexpr int kPressureSamplesBeforeLimit = 6;
    static constexpr auto kRecoveryWindow = std::chrono::seconds(3);
    Clock::time_point lastBacklogAt_ {};
    int pressureSamples_ = 0;
    bool limited_ = false;
};

enum class SoftwareDecodeQueueAction {
    Queue,
    QueueAfterReset,
    DropWaitingKeyframe,
    DropAndRequestKeyframe,
};

// Dropping any dependent VPx frame breaks the decoder reference chain. Keep
// the recovery state beside the queue and request exactly one keyframe until
// that keyframe arrives; repeated refresh requests can make the remote host
// recreate its encoder continuously and worsen latency.
class SoftwareDecodeQueueRecoveryPolicy {
public:
    SoftwareDecodeQueueAction classify(bool queueAtCapacity, bool isKeyframe) {
        if (waitingForKeyframe_) {
            if (!isKeyframe) {
                return SoftwareDecodeQueueAction::DropWaitingKeyframe;
            }
            waitingForKeyframe_ = false;
            return SoftwareDecodeQueueAction::QueueAfterReset;
        }
        if (!queueAtCapacity) {
            return SoftwareDecodeQueueAction::Queue;
        }
        if (isKeyframe) {
            return SoftwareDecodeQueueAction::QueueAfterReset;
        }
        waitingForKeyframe_ = true;
        return SoftwareDecodeQueueAction::DropAndRequestKeyframe;
    }

    bool waitingForKeyframe() const {
        return waitingForKeyframe_;
    }

    void reset() {
        waitingForKeyframe_ = false;
    }

private:
    bool waitingForKeyframe_ = false;
};

} // namespace Render

#endif // SOFTWARE_DECODE_LATENCY_POLICY_H
