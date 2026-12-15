#include "moonlight/input/MoonlightControllerIdentity.h"
#include "moonlight/input/MoonlightControllerTuning.h"
#include "moonlight/input/MoonlightGameControllerListener.h"
#include "test/test_runner.h"

#include <cstdint>

namespace {

using namespace remotedesk::moonlight;

class NoopSink final : public MoonlightGameControllerListener::Sink {
  public:
    void onPhysicalControllerConnected(
        std::uint64_t, std::uint64_t, std::uint64_t, std::uint64_t,
        const MoonlightControllerProfile&) noexcept override {}
    void onPhysicalControllerSample(
        std::uint64_t, std::uint64_t, std::uint64_t, std::uint64_t,
        const MoonlightControllerSample&) noexcept override {}
    void onPhysicalControllerDisconnected(
        std::uint64_t, std::uint64_t, std::uint64_t,
        std::uint64_t) noexcept override {}
};

RDP_TEST_CASE(moonlight_game_controller_listener_stable_device_id_is_bounded) {
    RDP_ASSERT_EQ(MoonlightGameControllerListener::stableDeviceIdForTesting(nullptr), 0U);
    RDP_ASSERT_EQ(MoonlightGameControllerListener::stableDeviceIdForTesting(""), 0U);
    const auto first = MoonlightGameControllerListener::stableDeviceIdForTesting(
        "gamepad-001");
    RDP_ASSERT(first != 0U);
    RDP_ASSERT_EQ(first,
                  MoonlightGameControllerListener::stableDeviceIdForTesting(
                      "gamepad-001"));
    RDP_ASSERT(first != MoonlightGameControllerListener::stableDeviceIdForTesting(
        "gamepad-002"));
}

RDP_TEST_CASE(moonlight_game_controller_listener_ignores_text_after_bound) {
    char first[257] = {};
    char second[257] = {};
    for (std::size_t index = 0U; index < 256U; ++index) {
        first[index] = 'a';
        second[index] = 'a';
    }
    first[256] = 'x';
    second[256] = 'y';
    RDP_ASSERT_EQ(MoonlightGameControllerListener::stableDeviceIdForTesting(first),
                  MoonlightGameControllerListener::stableDeviceIdForTesting(second));
}

RDP_TEST_CASE(moonlight_game_controller_listener_host_is_fail_closed) {
    NoopSink sink;
    MoonlightGameControllerListener listener(sink);
    RDP_ASSERT(!listener.start());
    RDP_ASSERT(!listener.started());
    RDP_ASSERT_EQ(listener.onlineDeviceCount(), 0U);
    listener.stop();
    listener.stop();
}

RDP_TEST_CASE(moonlight_game_controller_listener_maps_registered_controls_without_names) {
    MoonlightControllerSample sample;
    sample.hasHatAxes = true;
    sample.hatX = 1.0;
    sample.hatY = -1.0;

    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::FaceA, true, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonA) != 0U);
    RDP_ASSERT(sample.hasHatAxes);

    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::DpadLeft, true, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonLeft) != 0U);
    RDP_ASSERT(!sample.hasHatAxes);

    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::Menu, true, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonPlay) != 0U);
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::LeftShoulder, true, sample));
    RDP_ASSERT((sample.buttonFlags &
                kMoonlightControllerButtonLeftShoulder) != 0U);
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::LeftStick, true, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonLeftStick) != 0U);
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::Home, true, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonBack) != 0U);
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonSpecial) == 0U);
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::Guide, true, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonSpecial) != 0U);

    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::FaceA, false, sample));
    RDP_ASSERT((sample.buttonFlags & kMoonlightControllerButtonA) == 0U);
}

RDP_TEST_CASE(moonlight_game_controller_listener_button_mapping_preserves_axis_triggers) {
    MoonlightControllerSample sample;
    sample.leftTrigger = 0.4;
    sample.rightTrigger = 0.7;
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::FaceB, true, sample));
    RDP_ASSERT_EQ(sample.leftTrigger, 0.4);
    RDP_ASSERT_EQ(sample.rightTrigger, 0.7);
}

RDP_TEST_CASE(moonlight_game_controller_listener_maps_digital_trigger_fallback) {
    MoonlightControllerSample sample;
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::LeftTrigger, true, sample));
    RDP_ASSERT_EQ(sample.leftTrigger, 1.0);
    RDP_ASSERT_EQ(sample.rightTrigger, 0.0);
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::RightTrigger, true, sample));
    RDP_ASSERT_EQ(sample.rightTrigger, 1.0);
    RDP_ASSERT(applyMoonlightGameControllerButtonInput(
        MoonlightGameControllerButtonInput::LeftTrigger, false, sample));
    RDP_ASSERT_EQ(sample.leftTrigger, 0.0);
    RDP_ASSERT_EQ(sample.rightTrigger, 1.0);
}

RDP_TEST_CASE(moonlight_game_controller_listener_reads_each_control_from_its_own_axes) {
    MoonlightGameControllerAxisValues values;
    values.x = 0.1;
    values.y = 0.2;
    values.z = 0.3;
    values.rz = 0.4;
    values.brake = 0.5;
    values.gas = 0.6;
    MoonlightControllerSample sample;
    RDP_ASSERT(!applyMoonlightGameControllerAxisInput(
        MoonlightGameControllerAxisSource::LeftStick, values, sample));
    RDP_ASSERT_EQ(sample.leftStickX, 0.1);
    RDP_ASSERT_EQ(sample.leftStickY, 0.2);
    RDP_ASSERT_EQ(sample.rightStickX, 0.0);
    RDP_ASSERT(!applyMoonlightGameControllerAxisInput(
        MoonlightGameControllerAxisSource::RightStick, values, sample));
    RDP_ASSERT_EQ(sample.rightStickX, 0.3);
    RDP_ASSERT_EQ(sample.rightStickY, 0.4);
    RDP_ASSERT_EQ(sample.leftTrigger, 0.0);
    // A right stick pushed over must not bleed into the triggers.
    values.z = 1.0;
    values.rz = 1.0;
    RDP_ASSERT(applyMoonlightGameControllerAxisInput(
        MoonlightGameControllerAxisSource::LeftTrigger, values, sample));
    RDP_ASSERT_EQ(sample.leftTrigger, 0.5);
    RDP_ASSERT(applyMoonlightGameControllerAxisInput(
        MoonlightGameControllerAxisSource::RightTrigger, values, sample));
    RDP_ASSERT_EQ(sample.rightTrigger, 0.6);
    // A pad that only ever reports zero keeps its digital trigger.
    values.brake = 0.0;
    RDP_ASSERT(!applyMoonlightGameControllerAxisInput(
        MoonlightGameControllerAxisSource::LeftTrigger, values, sample));
}

RDP_TEST_CASE(moonlight_controller_tuning_swaps_faces_and_stretches_dead_zones) {
    MoonlightControllerSample sample;
    sample.buttonFlags = kMoonlightControllerButtonA | kMoonlightControllerButtonY;
    sample.leftStickX = 0.15;
    sample.rightStickY = -1.0;
    sample.leftTrigger = 0.6;
    MoonlightControllerTuning tuning;
    auto result = tuneMoonlightControllerSample(sample, tuning);
    RDP_ASSERT_EQ(result.buttonFlags, sample.buttonFlags);
    RDP_ASSERT_EQ(result.leftStickX, 0.15);
    tuning.swapFaceAB = true;
    tuning.stickDeadzone = 0.2;
    tuning.triggerDeadzone = 0.2;
    result = tuneMoonlightControllerSample(sample, tuning);
    RDP_ASSERT_EQ(result.buttonFlags,
        kMoonlightControllerButtonB | kMoonlightControllerButtonY);
    RDP_ASSERT_EQ(result.leftStickX, 0.0);
    RDP_ASSERT_EQ(result.rightStickY, -1.0);
    RDP_ASSERT(result.leftTrigger > 0.499 && result.leftTrigger < 0.501);
    tuning.swapFaceXY = true;
    result = tuneMoonlightControllerSample(sample, tuning);
    RDP_ASSERT_EQ(result.buttonFlags,
        kMoonlightControllerButtonB | kMoonlightControllerButtonX);
}

RDP_TEST_CASE(moonlight_controller_identity_classifies_mainstream_pads) {
    const auto type = [](std::uint32_t vendor, const char* name) {
        return static_cast<int>(classifyMoonlightController(vendor, name));
    };
    const int unknown = static_cast<int>(MoonlightControllerType::Unknown);
    const int xbox = static_cast<int>(MoonlightControllerType::Xbox);
    const int playStation = static_cast<int>(MoonlightControllerType::PlayStation);
    const int nintendo = static_cast<int>(MoonlightControllerType::Nintendo);
    RDP_ASSERT_EQ(type(0x045eU, "Xbox Wireless Controller"), xbox);
    RDP_ASSERT_EQ(type(0x054cU, "Wireless Controller"), playStation);
    RDP_ASSERT_EQ(type(0x057eU, "8BitDo Pro 2"), nintendo);
    RDP_ASSERT_EQ(type(0x2dc8U, "8BitDo Ultimate"), xbox);
    RDP_ASSERT_EQ(type(0x3537U, "GameSir X2s"), xbox);
    RDP_ASSERT_EQ(type(0U, "DualSense Wireless Controller"), playStation);
    RDP_ASSERT_EQ(type(0U, "Nintendo Switch Pro Controller"), nintendo);
    RDP_ASSERT_EQ(type(0U, "Wireless Controller"), unknown);
    RDP_ASSERT_EQ(type(0x1234U, ""), unknown);
}

} // namespace
