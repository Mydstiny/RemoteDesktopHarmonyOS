#ifndef REMOTEDESK_RENDER_RETAINED_PRESENT_POLICY_H
#define REMOTEDESK_RENDER_RETAINED_PRESENT_POLICY_H

#include "presentation_geometry_policy.h"

namespace Render {

/** What a retained redraw (no new decoded frame: resize, transform, motion tick) draws. */
enum class RetainedPresentRoute : uint8_t {
    NotReady = 0,  // nothing to redraw on the active path; leave every renderer state untouched
    Raw = 1,       // the retained BGRA texture
    Oes = 2,       // the last hardware-decoder external texture with its transform
};

/**
 * A retained redraw follows the path that presented last. While a hardware decoder (OES) owns the picture, the raw
 * texture is stale: drawing it would show an old frame and switching the path to RAW would drop the OES staging size
 * the next decoded frame relies on. So an OES path redraws its own texture or nothing.
 */
inline RetainedPresentRoute RetainedPresentRouteFor(PresentationPathKind path, bool rawReady, bool oesRetained) {
    if (path == PresentationPathKind::Oes) {
        return oesRetained ? RetainedPresentRoute::Oes : RetainedPresentRoute::NotReady;
    }
    return rawReady ? RetainedPresentRoute::Raw : RetainedPresentRoute::NotReady;
}

}  // namespace Render

#endif  // REMOTEDESK_RENDER_RETAINED_PRESENT_POLICY_H
