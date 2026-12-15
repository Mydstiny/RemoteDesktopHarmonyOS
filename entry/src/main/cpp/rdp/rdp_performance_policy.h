/**
 * rdp_performance_policy.h - RDP transport and graphics performance settings
 *
 * The scoped GFX fallback (a failed graphics pipeline turns GFX and RemoteFX
 * off for the next connection to that endpoint) is applied by the caller: it
 * lowers gfxAvailable only when the user mode is Auto, so an explicit Classic
 * or Compat choice neither follows nor consumes a pending fallback.
 */

#ifndef RDP_PERFORMANCE_POLICY_H
#define RDP_PERFORMANCE_POLICY_H

#include <cstdint>
#include <string>

namespace RdpPerformancePolicy {

enum class GraphicsMode {
    GdiFallback = 0,
    Gfx = 1,
    GfxH264 = 2,
    /** RDPGFX off, classic RemoteFX (MS-RDPRFX over SurfaceBits) on. */
    ClassicRemoteFx = 3,
};

/**
 * The graphics mode the user asked for on one host. Auto keeps the negotiated
 * default (including the one-shot scoped GFX fallback); Classic and Compat are
 * explicit and are never overridden by that fallback.
 */
enum class UserGraphicsMode {
    Auto = 0,
    Classic = 1,
    Compat = 2,
};

/**
 * Whether this build honours the non-auto user modes. Debug builds always do
 * (REMOTEDESK_EXPERIMENTAL_RDP_GRAPHICS_MODE). A release build does only when
 * it was configured with -DREMOTEDESK_RDP_GRAPHICS_MODE_RELEASE=ON, which
 * stays off until a real Windows server was checked on a device. While this is
 * false the UI hides every graphics-mode entry and a stored non-auto value
 * connects as Auto.
 */
constexpr bool ExperimentalGraphicsModeAllowed() {
#if defined(REMOTEDESK_EXPERIMENTAL_RDP_GRAPHICS_MODE) || defined(REMOTEDESK_RDP_GRAPHICS_MODE_RELEASE)
    return true;
#else
    return false;
#endif
}

/** True only for the closed set "auto", "classic", "compat". */
inline bool IsKnownUserGraphicsModeName(const std::string& name) {
    return name == "auto" || name == "classic" || name == "compat";
}

/** Unknown names fall back to Auto; callers that must reject check IsKnown first. */
inline UserGraphicsMode ParseUserGraphicsMode(const std::string& name) {
    if (name == "classic") {
        return UserGraphicsMode::Classic;
    }
    if (name == "compat") {
        return UserGraphicsMode::Compat;
    }
    return UserGraphicsMode::Auto;
}

inline const char* UserGraphicsModeName(UserGraphicsMode mode) {
    switch (mode) {
        case UserGraphicsMode::Classic:
            return "classic";
        case UserGraphicsMode::Compat:
            return "compat";
        case UserGraphicsMode::Auto:
        default:
            return "auto";
    }
}

/**
 * A pending scoped GFX fallback is for the next Auto connection to that
 * endpoint only. Classic and Compat follow the user and leave it armed.
 */
inline bool ShouldConsumeScopedGfxFallback(UserGraphicsMode mode) {
    return mode == UserGraphicsMode::Auto;
}

/** The mode this build honours: everything but Auto needs the experiment flag. */
inline UserGraphicsMode EffectiveUserGraphicsMode(UserGraphicsMode requested,
                                                  bool experimentalAllowed) {
    return experimentalAllowed ? requested : UserGraphicsMode::Auto;
}

struct Settings {
    bool networkAutoDetect = true;
    std::uint32_t connectionType = 6;
    bool supportGraphicsPipeline = true;
    bool supportDynamicChannels = true;
    bool remoteFxCodec = true;
    bool gfxH264 = true;
    bool nsCodec = false;
    bool nsCodecAllowSubsampling = true;
    bool nsCodecAllowDynamicColorFidelity = true;
    std::uint32_t nsCodecColorLossLevel = 3;
    std::uint32_t frameAcknowledge = 2;
};

inline Settings RecommendedLanSettings(bool gfxAvailable,
                                       bool h264Available,
                                       bool gfxConsumerAvailable = true,
                                       bool gfxResetPathSafe = true,
                                       bool h264PathSafe = true,
                                       UserGraphicsMode userMode = UserGraphicsMode::Auto) {
    Settings settings;
    if (userMode != UserGraphicsMode::Auto) {
        // The user's choice replaces the negotiated default: no RDPGFX and no
        // H.264 (rdpGfxH264PathSafe stays a gate of Auto only). Classic keeps
        // the RemoteFX codec on; Compat turns every codec off.
        settings.supportGraphicsPipeline = false;
        settings.remoteFxCodec = userMode == UserGraphicsMode::Classic;
        settings.gfxH264 = false;
        return settings;
    }
    const bool effectiveGfxAvailable = gfxAvailable && gfxConsumerAvailable && gfxResetPathSafe;
    settings.supportGraphicsPipeline = effectiveGfxAvailable;
    settings.remoteFxCodec = effectiveGfxAvailable;
    settings.gfxH264 = effectiveGfxAvailable && h264Available && h264PathSafe;
    return settings;
}

inline GraphicsMode SelectGraphicsMode(bool gfxAvailable,
                                       bool h264Available,
                                       bool gfxConsumerAvailable = true,
                                       bool gfxResetPathSafe = true,
                                       bool h264PathSafe = true,
                                       UserGraphicsMode userMode = UserGraphicsMode::Auto) {
    if (userMode == UserGraphicsMode::Classic) {
        return GraphicsMode::ClassicRemoteFx;
    }
    if (userMode == UserGraphicsMode::Compat) {
        return GraphicsMode::GdiFallback;
    }
    const bool effectiveGfxAvailable = gfxAvailable && gfxConsumerAvailable && gfxResetPathSafe;
    if (effectiveGfxAvailable && h264Available && h264PathSafe) {
        return GraphicsMode::GfxH264;
    }
    if (effectiveGfxAvailable) {
        return GraphicsMode::Gfx;
    }
    return GraphicsMode::GdiFallback;
}

inline const char* GraphicsModeName(GraphicsMode mode) {
    switch (mode) {
        case GraphicsMode::GfxH264:
            return "gfx-h264";
        case GraphicsMode::Gfx:
            return "gfx";
        case GraphicsMode::ClassicRemoteFx:
            return "classic-remotefx";
        case GraphicsMode::GdiFallback:
        default:
            return "gdi";
    }
}

} // namespace RdpPerformancePolicy

#endif // RDP_PERFORMANCE_POLICY_H
