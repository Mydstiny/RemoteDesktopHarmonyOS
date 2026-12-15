/**
 * video_backpressure_controller.h — 视频过载/关键帧恢复策略
 *
 * 纯 C++ 策略类, 不依赖 OH_AVCodec/GL, 便于单元测试。
 */

#ifndef VIDEO_BACKPRESSURE_CONTROLLER_H
#define VIDEO_BACKPRESSURE_CONTROLLER_H

#include <cstdint>
#include <cstddef>
#include <mutex>

namespace Render {

/**
 * While dropping dependent frames for a keyframe, ask the peer again this often. A RustDesk host only
 * sends a keyframe on request, so one lost request used to freeze the picture until the host happened
 * to send one on its own (tens of seconds). The Rust side still coalesces recovery refreshes.
 */
constexpr uint64_t kWaitKeyframeRefreshIntervalMs = 1000;

enum class VideoFrameAdmission {
    Accept,
    AcceptAfterSoftDrop,
    DropAndWaitForKeyframe,
    DropWaitingKeyframe,
    AcceptRecoveryKeyframe,
};

class VideoBackpressureController {
public:
    explicit VideoBackpressureController(size_t maxQueuedFrames = 12);

    VideoFrameAdmission admitFrame(size_t queuedFrames, bool isKeyFrame);
    void enterHardWaitForKeyframe();
    void onKeyframeRequested();
    /**
     * Whether a frame dropped while waiting for a keyframe should ask the peer for one now: the first drop
     * of each wait does, then one every kWaitKeyframeRefreshIntervalMs until a keyframe arrives.
     */
    bool takeWaitKeyframeRefresh(uint64_t nowMs);
    void reset();

    bool isWaitingForKeyframe() const;
    bool shouldRequestKeyframe() const;
    uint64_t droppedFrames() const;
    uint64_t waitKeyframeDrops() const;
    uint64_t keyframeRequests() const;

private:
    size_t maxQueuedFrames_;
    bool waitingForKeyframe_;
    bool keyframeRequestPending_;
    uint64_t droppedFrames_;
    uint64_t waitKeyframeDrops_;
    uint64_t keyframeRequests_;
    bool waitRefreshSent_ = false;
    uint64_t lastWaitRefreshAtMs_ = 0;
    mutable std::mutex mutex_;
};

} // namespace Render

#endif // VIDEO_BACKPRESSURE_CONTROLLER_H
