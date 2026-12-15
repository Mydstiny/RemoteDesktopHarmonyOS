#include "moonlight/input/MoonlightControllerTuning.h"

#include <algorithm>
#include <cmath>
#include <mutex>

namespace remotedesk::moonlight {
namespace {

// The most a dead zone may take, so a pad can never be tuned into silence.
constexpr double kMaximumDeadzone = 0.5;

struct Shared final {
    std::mutex mutex;
    MoonlightControllerTuning tuning{};
    MoonlightControllerLiveState live{};
};

Shared& shared() noexcept {
    static Shared value;
    return value;
}

double boundedDeadzone(double value) noexcept {
    return std::isfinite(value) ? std::clamp(value, 0.0, kMaximumDeadzone) : 0.0;
}

void tuneStick(double& x, double& y, double deadzone) noexcept {
    const double length = std::hypot(x, y);
    if (deadzone <= 0.0 || !std::isfinite(length)) {
        return;
    }
    if (length <= deadzone) {
        x = 0.0;
        y = 0.0;
        return;
    }
    const double scale = (length - deadzone) / (1.0 - deadzone) / length;
    x = std::clamp(x * scale, -1.0, 1.0);
    y = std::clamp(y * scale, -1.0, 1.0);
}

void tuneTrigger(double& value, double deadzone) noexcept {
    if (deadzone > 0.0 && std::isfinite(value)) {
        value = value <= deadzone ? 0.0 :
            std::clamp((value - deadzone) / (1.0 - deadzone), 0.0, 1.0);
    }
}

std::uint32_t swapBits(std::uint32_t flags, std::uint32_t first,
                       std::uint32_t second) noexcept {
    const std::uint32_t kept = flags & ~(first | second);
    return kept | ((flags & first) != 0U ? second : 0U) |
        ((flags & second) != 0U ? first : 0U);
}

} // namespace

MoonlightControllerSample tuneMoonlightControllerSample(
    const MoonlightControllerSample& sample,
    const MoonlightControllerTuning& tuning) noexcept {
    MoonlightControllerSample result = sample;
    if (tuning.swapFaceAB) {
        result.buttonFlags = swapBits(result.buttonFlags,
            kMoonlightControllerButtonA, kMoonlightControllerButtonB);
    }
    if (tuning.swapFaceXY) {
        result.buttonFlags = swapBits(result.buttonFlags,
            kMoonlightControllerButtonX, kMoonlightControllerButtonY);
    }
    const double stick = boundedDeadzone(tuning.stickDeadzone);
    tuneStick(result.leftStickX, result.leftStickY, stick);
    tuneStick(result.rightStickX, result.rightStickY, stick);
    const double trigger = boundedDeadzone(tuning.triggerDeadzone);
    tuneTrigger(result.leftTrigger, trigger);
    tuneTrigger(result.rightTrigger, trigger);
    return result;
}

void setMoonlightControllerTuning(const MoonlightControllerTuning& tuning) noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    shared().tuning = tuning;
}

MoonlightControllerTuning moonlightControllerTuning() noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    return shared().tuning;
}

void publishMoonlightControllerSample(const MoonlightControllerSample& sample) noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    shared().live.connected = true;
    shared().live.sample = sample;
}

void publishMoonlightControllerGone() noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    shared().live = {};
}

void publishMoonlightControllerRumble(std::uint16_t low, std::uint16_t high) noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    shared().live.lowRumble = low;
    shared().live.highRumble = high;
}

void publishMoonlightTriggerRumble(std::uint16_t left, std::uint16_t right) noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    shared().live.leftTriggerRumble = left;
    shared().live.rightTriggerRumble = right;
}

MoonlightControllerLiveState moonlightControllerLiveState() noexcept {
    std::lock_guard<std::mutex> lock(shared().mutex);
    return shared().live;
}

} // namespace remotedesk::moonlight
