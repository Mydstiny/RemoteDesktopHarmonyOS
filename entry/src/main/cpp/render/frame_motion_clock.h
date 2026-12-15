#ifndef REMOTEDESK_RENDER_FRAME_MOTION_CLOCK_H
#define REMOTEDESK_RENDER_FRAME_MOTION_CLOCK_H

#include <functional>
#include <memory>

namespace Render {

/**
 * Calls a tick once per display vsync while a picture transition runs. The tick returns false to stop. Only one
 * vsync request is outstanding at a time, and callbacks hold no strong reference, so a clock destroyed while a
 * request is pending is never touched by the late callback.
 */
class FrameMotionClock {
public:
    using Tick = std::function<bool()>;
    /** Called once, off any clock lock, when vsync stops delivering before the tick asked to stop. */
    using Stall = std::function<void()>;

    FrameMotionClock();
    ~FrameMotionClock();
    FrameMotionClock(const FrameMotionClock&) = delete;
    FrameMotionClock& operator=(const FrameMotionClock&) = delete;

    /** Starts ticking; a running clock keeps its tick. Returns false when vsync is unavailable. */
    bool Start(Tick tick, Stall stall);
    void Stop();

    struct Shared;

private:
    std::shared_ptr<Shared> shared_;
};

}  // namespace Render

#endif  // REMOTEDESK_RENDER_FRAME_MOTION_CLOCK_H
