#include "frame_motion_policy.h"

#include <algorithm>
#include <cmath>

namespace Render {
namespace {

constexpr float kOriginMin = 0.0f;
constexpr float kOriginMax = 1.0f;
struct FrameMotionTuning {
    int surfaceJitterPixels;
    float dotPeakScale;
    float depthStartScale;
    float ringFadeExponent;
};

constexpr FrameMotionTuning kMotion {2, 1.25f, 1.06f, 1.6f};

float Clamp01(float value) {
    return std::min(1.0f, std::max(0.0f, value));
}

float Progress(int64_t elapsedUs, int64_t durationUs) {
    if (durationUs <= 0) {
        return 1.0f;
    }
    return Clamp01(static_cast<float>(elapsedUs) / static_cast<float>(durationUs));
}

bool ValidSize(int width, int height) {
    return width > 0 && height > 0;
}

bool DimensionsWithinJitter(int width, int height, int capturedWidth, int capturedHeight) {
    return ValidSize(width, height) &&
        std::abs(static_cast<int64_t>(width) - capturedWidth) <= kMotion.surfaceJitterPixels &&
        std::abs(static_cast<int64_t>(height) - capturedHeight) <= kMotion.surfaceJitterPixels;
}

}  // namespace

float FrameMotionEaseOutCubic(float t) {
    const float inverse = 1.0f - Clamp01(t);
    return 1.0f - inverse * inverse * inverse;
}

float FrameMotionEaseInOutCubic(float t) {
    const float x = Clamp01(t);
    if (x < 0.5f) {
        return 4.0f * x * x * x;
    }
    const float tail = -2.0f * x + 2.0f;
    return 1.0f - tail * tail * tail / 2.0f;
}

float FrameMotionCoverRadius(float x, float y, int width, int height) {
    const float w = static_cast<float>(std::max(0, width));
    const float h = static_cast<float>(std::max(0, height));
    const float left = x;
    const float right = w - x;
    const float top = y;
    const float bottom = h - y;
    return std::max(std::max(std::hypot(left, top), std::hypot(right, top)),
                    std::max(std::hypot(left, bottom), std::hypot(right, bottom)));
}

float FrameMotionFirstFeather(int width, int height) {
    return std::max(0.07f * static_cast<float>(std::max(0, width)),
                    0.045f * static_cast<float>(std::max(0, height)));
}

float FrameMotionResolutionFeather(int width, int height) {
    return std::max(0.06f * static_cast<float>(std::max(0, width)),
                    0.04f * static_cast<float>(std::max(0, height)));
}

float FrameMotionDotRadius(int width, int height) {
    return std::max(5.0f, 0.011f * static_cast<float>(std::max(0, std::min(width, height))));
}

FrameMotionSnapshotMap FrameMotionSnapshotMapFor(int snapshotSurfaceWidth, int snapshotSurfaceHeight,
                                                 const FrameMotionRect& snapshotViewport,
                                                 int surfaceWidth, int surfaceHeight,
                                                 const FrameMotionRect& viewport) {
    FrameMotionSnapshotMap map;
    if (ValidSize(surfaceWidth, surfaceHeight)) {
        map.scaleX = 1.0f / static_cast<float>(surfaceWidth);
        map.scaleY = 1.0f / static_cast<float>(surfaceHeight);
    }
    if (!ValidSize(snapshotSurfaceWidth, snapshotSurfaceHeight) || !ValidSize(surfaceWidth, surfaceHeight) ||
        !ValidSize(snapshotViewport.width, snapshotViewport.height) || !ValidSize(viewport.width, viewport.height)) {
        return map;
    }
    // Bottom-left origin of both viewports, as gl_FragCoord and the framebuffer blit see them.
    const double oldX = snapshotViewport.x;
    const double oldY = static_cast<double>(snapshotSurfaceHeight) - snapshotViewport.y - snapshotViewport.height;
    const double newX = viewport.x;
    const double newY = static_cast<double>(surfaceHeight) - viewport.y - viewport.height;
    const double ratioX = static_cast<double>(snapshotViewport.width) / viewport.width;
    const double ratioY = static_cast<double>(snapshotViewport.height) / viewport.height;
    const double scaleX = ratioX / snapshotSurfaceWidth;
    const double scaleY = ratioY / snapshotSurfaceHeight;
    const double offsetX = (oldX - newX * ratioX) / snapshotSurfaceWidth;
    const double offsetY = (oldY - newY * ratioY) / snapshotSurfaceHeight;
    if (!std::isfinite(scaleX) || !std::isfinite(scaleY) || !std::isfinite(offsetX) || !std::isfinite(offsetY)) {
        return map;
    }
    map.valid = true;
    map.scaleX = static_cast<float>(scaleX);
    map.scaleY = static_cast<float>(scaleY);
    map.offsetX = static_cast<float>(offsetX);
    map.offsetY = static_cast<float>(offsetY);
    return map;
}

float FrameMotionOriginFraction(float value) {
    if (!std::isfinite(value)) {
        return 0.5f;
    }
    return std::min(kOriginMax, std::max(kOriginMin, value));
}

void FrameMotionState::Reset() {
    kind_ = FrameMotionKind::None;
    originX_ = 0.5f;
    originY_ = 0.5f;
    depth_ = false;
    requestedAtUs_ = 0;
    clockStartUs_ = 0;
    snapshotRequested_ = false;
    snapshotCaptured_ = false;
    snapshotAtUs_ = 0;
    snapshotSurfaceWidth_ = 0;
    snapshotSurfaceHeight_ = 0;
    snapshotContentWidth_ = 0;
    snapshotContentHeight_ = 0;
}

void FrameMotionState::Hold(int64_t nowUs) {
    Reset();
    kind_ = FrameMotionKind::Hold;
    requestedAtUs_ = nowUs;
}

bool FrameMotionState::StartFirstFrame(float originX, float originY, bool depth, int64_t nowUs) {
    // Only a held (still black) surface may reveal: after the hold expired the live picture is already showing, and
    // the dot phase would cover it with black again.
    if (kind_ != FrameMotionKind::Hold) {
        return false;
    }
    Reset();
    kind_ = FrameMotionKind::FirstFrame;
    originX_ = FrameMotionOriginFraction(originX);
    originY_ = FrameMotionOriginFraction(originY);
    depth_ = depth;
    requestedAtUs_ = nowUs;
    return true;
}

bool FrameMotionState::ArmResolution(float originX, float originY, int64_t nowUs) {
    if (kind_ == FrameMotionKind::FirstFrame || kind_ == FrameMotionKind::Hold) {
        return false;
    }
    Reset();
    kind_ = FrameMotionKind::Resolution;
    originX_ = FrameMotionOriginFraction(originX);
    originY_ = FrameMotionOriginFraction(originY);
    requestedAtUs_ = nowUs;
    return true;
}

bool FrameMotionState::ArmCrossfade(int64_t nowUs) {
    if (kind_ == FrameMotionKind::FirstFrame || kind_ == FrameMotionKind::Hold) {
        return false;
    }
    Reset();
    kind_ = FrameMotionKind::Crossfade;
    requestedAtUs_ = nowUs;
    return true;
}

void FrameMotionState::Cancel() {
    Reset();
}

void FrameMotionState::OnSnapshotCaptured(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                                          int contentWidth, int contentHeight) {
    if ((kind_ != FrameMotionKind::Resolution && kind_ != FrameMotionKind::Crossfade) ||
        !snapshotRequested_ || snapshotCaptured_) {
        return;
    }
    snapshotCaptured_ = true;
    snapshotAtUs_ = nowUs;
    snapshotSurfaceWidth_ = surfaceWidth;
    snapshotSurfaceHeight_ = surfaceHeight;
    snapshotContentWidth_ = contentWidth;
    snapshotContentHeight_ = contentHeight;
}

void FrameMotionState::OnSnapshotFailed() {
    if ((kind_ == FrameMotionKind::Resolution || kind_ == FrameMotionKind::Crossfade) && !snapshotCaptured_) {
        Reset();
    }
}

bool FrameMotionState::WantsFrames(int64_t nowUs) const {
    if (clockStartUs_ == 0) {
        return false;
    }
    const int64_t elapsed = nowUs - clockStartUs_;
    if (kind_ == FrameMotionKind::FirstFrame) {
        return elapsed < FrameMotionTiming::kDotUs + FrameMotionTiming::kFirstRevealUs;
    }
    if (kind_ == FrameMotionKind::Resolution) {
        return elapsed < FrameMotionTiming::kResolutionRevealUs;
    }
    if (kind_ == FrameMotionKind::Crossfade) {
        return elapsed < FrameMotionTiming::kCrossfadeUs;
    }
    return false;
}

FrameMotionFrame FrameMotionState::OnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                                             int contentWidth, int contentHeight) {
    switch (kind_) {
        case FrameMotionKind::Hold: {
            FrameMotionFrame frame;
            if (nowUs - requestedAtUs_ > FrameMotionTiming::kHoldMaxUs || !ValidSize(surfaceWidth, surfaceHeight)) {
                if (nowUs - requestedAtUs_ > FrameMotionTiming::kHoldMaxUs) {
                    Reset();
                    frame.releaseSnapshot = true;
                }
                return frame;
            }
            frame.overlay = true;
            frame.centerX = static_cast<float>(surfaceWidth) * 0.5f;
            frame.centerY = static_cast<float>(surfaceHeight) * 0.5f;
            return frame;
        }
        case FrameMotionKind::FirstFrame:
            return FirstFrameOnPresent(nowUs, surfaceWidth, surfaceHeight);
        case FrameMotionKind::Resolution:
            return ResolutionOnPresent(nowUs, surfaceWidth, surfaceHeight, contentWidth, contentHeight);
        case FrameMotionKind::Crossfade:
            return CrossfadeOnPresent(nowUs, surfaceWidth, surfaceHeight, contentWidth, contentHeight);
        case FrameMotionKind::None:
        default: {
            FrameMotionFrame frame;
            frame.releaseSnapshot = true;
            return frame;
        }
    }
}

FrameMotionFrame FrameMotionState::FirstFrameOnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight) {
    FrameMotionFrame frame;
    if (!ValidSize(surfaceWidth, surfaceHeight)) {
        return frame;
    }
    if (clockStartUs_ == 0) {
        if (nowUs - requestedAtUs_ > FrameMotionTiming::kFirstFrameWaitUs) {
            Reset();
            frame.releaseSnapshot = true;
            return frame;
        }
        // This present carries the first picture; the motion is timed from it.
        clockStartUs_ = nowUs;
    }
    const int64_t elapsed = nowUs - clockStartUs_;
    const int64_t total = FrameMotionTiming::kDotUs + FrameMotionTiming::kFirstRevealUs;
    if (elapsed >= total) {
        Reset();
        frame.releaseSnapshot = true;
        return frame;
    }
    frame.overlay = true;
    frame.wantsFrames = true;
    frame.centerX = originX_ * static_cast<float>(surfaceWidth);
    frame.centerY = originY_ * static_cast<float>(surfaceHeight);
    const float dot = FrameMotionDotRadius(surfaceWidth, surfaceHeight);
    if (elapsed < FrameMotionTiming::kDotUs) {
        const float p = Progress(elapsed, FrameMotionTiming::kDotUs);
        frame.dotRadius = dot * kMotion.dotPeakScale * FrameMotionEaseOutCubic(p);
        frame.dotAlpha = 1.0f;
        frame.depthScale = depth_ ? kMotion.depthStartScale : 1.0f;
        return frame;
    }
    const float p = Progress(elapsed - FrameMotionTiming::kDotUs, FrameMotionTiming::kFirstRevealUs);
    frame.feather = FrameMotionFirstFeather(surfaceWidth, surfaceHeight);
    const float cover = FrameMotionCoverRadius(frame.centerX, frame.centerY, surfaceWidth, surfaceHeight);
    frame.radius = FrameMotionEaseInOutCubic(p) * (cover + frame.feather);
    frame.dotAlpha = Clamp01(1.0f - p * 3.0f);
    frame.dotRadius = dot * std::max(0.0f, kMotion.dotPeakScale - p);
    frame.ringAlpha = Clamp01(1.0f - std::pow(p, kMotion.ringFadeExponent));
    if (depth_) {
        const float settle = FrameMotionEaseOutCubic(p);
        frame.depthScale = kMotion.depthStartScale - (kMotion.depthStartScale - 1.0f) * settle;
        frame.blur = 1.0f - settle;
    }
    return frame;
}

FrameMotionFrame FrameMotionState::ResolutionOnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                                                       int contentWidth, int contentHeight) {
    FrameMotionFrame frame;
    if (!snapshotCaptured_) {
        if (nowUs - requestedAtUs_ > FrameMotionTiming::kSnapshotWaitUs) {
            Reset();
            frame.releaseSnapshot = true;
            return frame;
        }
        if (ValidSize(surfaceWidth, surfaceHeight) && ValidSize(contentWidth, contentHeight)) {
            snapshotRequested_ = true;
            frame.captureSnapshot = true;
        }
        return frame;
    }
    if (!DimensionsWithinJitter(surfaceWidth, surfaceHeight, snapshotSurfaceWidth_, snapshotSurfaceHeight_)) {
        // The kept picture no longer lines up with the window.
        Reset();
        frame.releaseSnapshot = true;
        return frame;
    }
    if (clockStartUs_ == 0) {
        if (DimensionsWithinJitter(contentWidth, contentHeight, snapshotContentWidth_, snapshotContentHeight_)) {
            if (nowUs - snapshotAtUs_ > FrameMotionTiming::kSnapshotWaitUs) {
                Reset();
                frame.releaseSnapshot = true;
            }
            return frame;
        }
        clockStartUs_ = nowUs;
    }
    const int64_t elapsed = nowUs - clockStartUs_;
    if (elapsed >= FrameMotionTiming::kResolutionRevealUs) {
        Reset();
        frame.releaseSnapshot = true;
        return frame;
    }
    const float p = Progress(elapsed, FrameMotionTiming::kResolutionRevealUs);
    frame.overlay = true;
    frame.outsideSnapshot = true;
    frame.wantsFrames = true;
    frame.centerX = originX_ * static_cast<float>(surfaceWidth);
    frame.centerY = originY_ * static_cast<float>(surfaceHeight);
    frame.feather = FrameMotionResolutionFeather(surfaceWidth, surfaceHeight);
    const float cover = FrameMotionCoverRadius(frame.centerX, frame.centerY, surfaceWidth, surfaceHeight);
    frame.radius = FrameMotionEaseInOutCubic(p) * (cover + frame.feather);
    frame.ringAlpha = Clamp01(1.0f - std::pow(p, kMotion.ringFadeExponent));
    return frame;
}

FrameMotionFrame FrameMotionState::CrossfadeOnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                                                      int contentWidth, int contentHeight) {
    FrameMotionFrame frame;
    if (!snapshotCaptured_) {
        if (nowUs - requestedAtUs_ > FrameMotionTiming::kSnapshotWaitUs) {
            Reset();
            frame.releaseSnapshot = true;
            return frame;
        }
        if (ValidSize(surfaceWidth, surfaceHeight) && ValidSize(contentWidth, contentHeight)) {
            snapshotRequested_ = true;
            frame.captureSnapshot = true;
        }
        return frame;
    }
    if (!ValidSize(surfaceWidth, surfaceHeight)) {
        Reset();
        frame.releaseSnapshot = true;
        return frame;
    }
    // A rotation or split-screen resize during the 120 ms fade: finish the remaining fade with the kept picture
    // fitted into the new viewport rather than cutting to the new picture.
    frame.remapSnapshot =
        !DimensionsWithinJitter(surfaceWidth, surfaceHeight, snapshotSurfaceWidth_, snapshotSurfaceHeight_);
    if (clockStartUs_ == 0) {
        clockStartUs_ = nowUs;
    }
    const int64_t elapsed = nowUs - clockStartUs_;
    if (elapsed >= FrameMotionTiming::kCrossfadeUs) {
        Reset();
        frame.releaseSnapshot = true;
        return frame;
    }
    const float p = Progress(elapsed, FrameMotionTiming::kCrossfadeUs);
    frame.overlay = true;
    frame.outsideSnapshot = true;
    frame.wantsFrames = true;
    frame.crossfadeAlpha = Clamp01(1.0f - FrameMotionEaseOutCubic(p));
    return frame;
}

}  // namespace Render
