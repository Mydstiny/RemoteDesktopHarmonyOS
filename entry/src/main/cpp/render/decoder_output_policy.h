#ifndef REMOTEDESK_DECODER_OUTPUT_POLICY_H
#define REMOTEDESK_DECODER_OUTPUT_POLICY_H

#include "presentation_geometry_policy.h"

namespace Render {

inline bool IsDecoderPictureSize(PresentationGeometrySize picture) {
    constexpr int kMaxPictureSide = 16384;
    return IsValidPresentationSize(picture.width, picture.height) &&
        picture.width <= kMaxPictureSide && picture.height <= kMaxPictureSide;
}

inline PresentationGeometrySize ResolveDecoderPicture(
    PresentationGeometrySize picture, PresentationGeometrySize configured,
    int cropLeft, int cropTop, int cropRight, int cropBottom) {
    if (IsDecoderPictureSize(picture)) {
        return picture;
    }
    // The platform crop coordinates are inclusive, and are not strides.
    if (cropLeft >= 0 && cropTop >= 0 && cropRight >= cropLeft && cropBottom >= cropTop) {
        const int64_t width = static_cast<int64_t>(cropRight) - cropLeft + 1;
        const int64_t height = static_cast<int64_t>(cropBottom) - cropTop + 1;
        if (width <= INT32_MAX && height <= INT32_MAX &&
            IsDecoderPictureSize({static_cast<int>(width), static_cast<int>(height)})) {
            return {static_cast<int>(width), static_cast<int>(height)};
        }
    }
    return IsDecoderPictureSize(configured) ? configured : PresentationGeometrySize {0, 0};
}

inline int DecoderInputCapacityHint(PresentationGeometrySize picture) {
    if (!IsDecoderPictureSize(picture)) {
        return 0;
    }
    constexpr int kMiB = 1024 * 1024;
    const int pixels = picture.width * picture.height;
    if (pixels >= 3840 * 2160) {
        return 8 * kMiB;
    }
    return pixels >= 2560 * 1440 ? 4 * kMiB : 0;
}

class DecoderInputTruncationRun {
public:
    bool RecordTruncation() {
        if (consecutive_ == 3) {
            return false;
        }
        return ++consecutive_ == 3;
    }
    void RecordAcceptedInput() {
        consecutive_ = 0;
    }
private:
    int consecutive_ = 0;
};

} // namespace Render

#endif
