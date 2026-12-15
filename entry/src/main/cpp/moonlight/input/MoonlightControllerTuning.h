#ifndef REMOTEDESK_MOONLIGHT_CONTROLLER_TUNING_H
#define REMOTEDESK_MOONLIGHT_CONTROLLER_TUNING_H

#include "moonlight/input/MoonlightControllerMapper.h"

#include <cstdint>

namespace remotedesk::moonlight {

#define REMOTEDESK_MOONLIGHT_TUNING_HIDDEN __attribute__((visibility("hidden")))

// The user's choices for the pad in use. The app sets them; they apply to the
// one physical pad a process streams with.
struct REMOTEDESK_MOONLIGHT_TUNING_HIDDEN MoonlightControllerTuning final {
    // Unknown leaves the type to what the pad was recognised as.
    MoonlightControllerType type = MoonlightControllerType::Unknown;
    bool swapFaceAB = false;
    bool swapFaceXY = false;
    // Shares of the full travel. What is left beyond one is stretched back to
    // the full range, so a larger dead zone does not cost top speed.
    double stickDeadzone = 0.0;
    double triggerDeadzone = 0.0;
};

// What the pad last reported and what the host last asked it to do.
struct REMOTEDESK_MOONLIGHT_TUNING_HIDDEN MoonlightControllerLiveState final {
    bool connected = false;
    MoonlightControllerSample sample{};
    std::uint16_t lowRumble = 0U;
    std::uint16_t highRumble = 0U;
    std::uint16_t leftTriggerRumble = 0U;
    std::uint16_t rightTriggerRumble = 0U;
};

REMOTEDESK_MOONLIGHT_TUNING_HIDDEN MoonlightControllerSample
tuneMoonlightControllerSample(const MoonlightControllerSample& sample,
                              const MoonlightControllerTuning& tuning) noexcept;

REMOTEDESK_MOONLIGHT_TUNING_HIDDEN void setMoonlightControllerTuning(
    const MoonlightControllerTuning& tuning) noexcept;
REMOTEDESK_MOONLIGHT_TUNING_HIDDEN MoonlightControllerTuning
moonlightControllerTuning() noexcept;

REMOTEDESK_MOONLIGHT_TUNING_HIDDEN void publishMoonlightControllerSample(
    const MoonlightControllerSample& sample) noexcept;
REMOTEDESK_MOONLIGHT_TUNING_HIDDEN void publishMoonlightControllerGone() noexcept;
REMOTEDESK_MOONLIGHT_TUNING_HIDDEN void publishMoonlightControllerRumble(
    std::uint16_t low, std::uint16_t high) noexcept;
REMOTEDESK_MOONLIGHT_TUNING_HIDDEN void publishMoonlightTriggerRumble(
    std::uint16_t left, std::uint16_t right) noexcept;
REMOTEDESK_MOONLIGHT_TUNING_HIDDEN MoonlightControllerLiveState
moonlightControllerLiveState() noexcept;

#undef REMOTEDESK_MOONLIGHT_TUNING_HIDDEN

} // namespace remotedesk::moonlight

#endif // REMOTEDESK_MOONLIGHT_CONTROLLER_TUNING_H
