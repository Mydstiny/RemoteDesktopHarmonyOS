#ifndef RUSTDESK_IMAGE_QUALITY_POLICY_H
#define RUSTDESK_IMAGE_QUALITY_POLICY_H

namespace RustDeskImageQualityPolicy {
inline constexpr int kMaxQuality = 2000 * 256;
// The official wire encoding: Low/Balanced/Best, or custom percent << 8.
inline bool IsValid(int quality) {
    return (quality >= 0 && quality <= 2) ||
        (quality >= 10 * 256 && quality <= kMaxQuality && (quality & 0xFF) == 0);
}
inline int Normalize(int quality) { return IsValid(quality) ? quality : 1; }
// Keep the default codec/profile aligned with rustdesk_ffi::profile_for_image_quality.
inline int Profile(int quality) {
    if (quality >= 256 && IsValid(quality)) {
        const int percent = quality / 256;
        return percent >= 75 ? 2 : percent >= 33 ? 1 : 0;
    }
    return quality == 0 ? 0 : quality == 2 ? 2 : 1;
}
}
#endif
