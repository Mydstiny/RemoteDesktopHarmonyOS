#ifndef REMOTEDESK_RENDER_FRAME_MOTION_POLICY_H
#define REMOTEDESK_RENDER_FRAME_MOTION_POLICY_H

#include <cstdint>

namespace Render {

/**
 * Picture transitions drawn by the renderer over the presented frame:
 * - Hold: black over the picture while a new session connects.
 * - FirstFrame: a dot at a chosen point, then the first picture opens from it in a soft circle.
 * - Resolution: the picture before a remote resolution change is kept; the new picture opens over it from a point.
 *
 * Pure state, no GL: the presenting thread asks for each frame what to draw, and every motion ends by a deadline so
 * the overlay can never keep covering a live picture.
 */
enum class FrameMotionKind : uint8_t {
    None = 0,
    Hold = 1,
    FirstFrame = 2,
    Resolution = 3,
    Crossfade = 4,
};

struct FrameMotionTiming {
    // A connect that never reports success stops being covered.
    static constexpr int64_t kHoldMaxUs = 120000000;
    // From the reveal request to the first picture.
    static constexpr int64_t kFirstFrameWaitUs = 3000000;
    static constexpr int64_t kDotUs = 170000;
    static constexpr int64_t kFirstRevealUs = 680000;
    // From the arm to the snapshot, and from the snapshot to the first picture of the new size. Mac 高性能 takes
    // 1.5-3 s for one display change (re-offer, stream rebuild, first IDR); live frames keep showing meanwhile.
    static constexpr int64_t kSnapshotWaitUs = 5000000;
    static constexpr int64_t kResolutionRevealUs = 560000;
    // Smooth -> Sharp lossless frame crossfade (hmlink W21).
    static constexpr int64_t kCrossfadeUs = 120000;
};

struct FrameMotionFrame {
    bool overlay = false;          // draw the overlay pass on this present
    bool outsideSnapshot = false;  // outside the circle shows the kept picture instead of black
    bool captureSnapshot = false;  // copy this present's picture into the snapshot before the overlay
    bool releaseSnapshot = false;  // no motion needs the snapshot or blur buffers any more
    bool wantsFrames = false;      // keep presenting every vsync until the motion ends
    float centerX = 0.0f;          // surface pixels, top-left origin
    float centerY = 0.0f;
    float radius = 0.0f;           // opened circle; 0 keeps the whole surface covered
    float feather = 1.0f;
    float ringAlpha = 0.0f;
    float dotRadius = 0.0f;
    float dotAlpha = 0.0f;
    float blur = 0.0f;             // 0..1 blurred picture mixed inside the circle
    float depthScale = 1.0f;       // visual-only viewport scale around the centre
    float crossfadeAlpha = 0.0f;   // 0..1 snapshot blend alpha for FrameMotionKind::Crossfade
    // Crossfade only: the window changed size after the snapshot. The kept picture is drawn into the new viewport
    // (FrameMotionSnapshotMapFor) for the rest of the fade instead of the fade being cut off.
    bool remapSnapshot = false;
};

/** A rectangle in surface pixels, top-left origin (the renderer's published viewport). */
struct FrameMotionRect {
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
};

/**
 * Maps a fragment of the current surface (gl_FragCoord, bottom-left origin) to a texture coordinate of the snapshot:
 * snapshotUv = fragCoord * scale + offset. The snapshot's picture viewport lands on the current picture viewport, so
 * the kept picture follows a rotation or split-screen resize; fragments outside it fall outside [0, 1].
 * Invalid input returns valid = false and the identity mapping for the current surface.
 */
struct FrameMotionSnapshotMap {
    bool valid = false;
    float scaleX = 0.0f;
    float scaleY = 0.0f;
    float offsetX = 0.0f;
    float offsetY = 0.0f;
};

FrameMotionSnapshotMap FrameMotionSnapshotMapFor(int snapshotSurfaceWidth, int snapshotSurfaceHeight,
                                                 const FrameMotionRect& snapshotViewport,
                                                 int surfaceWidth, int surfaceHeight,
                                                 const FrameMotionRect& viewport);

float FrameMotionEaseOutCubic(float t);
float FrameMotionEaseInOutCubic(float t);
/** Distance from a point to the farthest surface corner. */
float FrameMotionCoverRadius(float x, float y, int width, int height);
float FrameMotionFirstFeather(int width, int height);
float FrameMotionResolutionFeather(int width, int height);
float FrameMotionDotRadius(int width, int height);
/** Clamps a requested origin fraction into the surface; non-finite values become the centre. */
float FrameMotionOriginFraction(float value);

class FrameMotionState {
public:
    /** Covers the picture until StartFirstFrame or Cancel. Replaces any other motion. */
    void Hold(int64_t nowUs);
    /** Opens the first picture from the origin (fractions of the surface). Accepted only while held. */
    bool StartFirstFrame(float originX, float originY, bool depth, int64_t nowUs);
    /** Keeps the current picture and opens the next one of a different size over it. Refused during the first reveal. */
    bool ArmResolution(float originX, float originY, int64_t nowUs);
    /** Captures current frame and linearly crossfades to the next picture over 120 ms (hmlink smooth -> sharp). */
    bool ArmCrossfade(int64_t nowUs);
    void Cancel();

    /**
     * Called once per present, before drawing. `contentWidth/Height` are the pixel size of the picture about to be
     * drawn (texture or decoder output), `surfaceWidth/Height` the window surface.
     */
    FrameMotionFrame OnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                               int contentWidth, int contentHeight);
    void OnSnapshotCaptured(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                            int contentWidth, int contentHeight);
    void OnSnapshotFailed();
    /** True while a running motion needs a present every vsync. */
    bool WantsFrames(int64_t nowUs) const;

    FrameMotionKind kind() const { return kind_; }
    bool snapshotCaptured() const { return snapshotCaptured_; }

private:
    void Reset();
    FrameMotionFrame FirstFrameOnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight);
    FrameMotionFrame ResolutionOnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                                         int contentWidth, int contentHeight);
    FrameMotionFrame CrossfadeOnPresent(int64_t nowUs, int surfaceWidth, int surfaceHeight,
                                        int contentWidth, int contentHeight);

    FrameMotionKind kind_ = FrameMotionKind::None;
    float originX_ = 0.5f;
    float originY_ = 0.5f;
    bool depth_ = false;
    int64_t requestedAtUs_ = 0;
    int64_t clockStartUs_ = 0;  // 0 until the motion's first drawn picture
    bool snapshotRequested_ = false;
    bool snapshotCaptured_ = false;
    int64_t snapshotAtUs_ = 0;
    int snapshotSurfaceWidth_ = 0;
    int snapshotSurfaceHeight_ = 0;
    int snapshotContentWidth_ = 0;
    int snapshotContentHeight_ = 0;
};

}  // namespace Render

#endif  // REMOTEDESK_RENDER_FRAME_MOTION_POLICY_H
