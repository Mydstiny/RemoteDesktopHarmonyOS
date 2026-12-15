#ifndef REMOTEDESK_MOONLIGHT_CONTROLLER_IDENTITY_H
#define REMOTEDESK_MOONLIGHT_CONTROLLER_IDENTITY_H

#include "moonlight/input/MoonlightControllerMapper.h"

#include <cstdint>
#include <string_view>

namespace remotedesk::moonlight {

// Picks the controller family reported to the host from the USB/Bluetooth
// vendor id, falling back to the device name. Zero means the id is unknown.
// A pad in a compatibility mode reports the id of the pad it imitates, which
// is also the family whose button layout it then follows.
__attribute__((visibility("hidden"))) MoonlightControllerType
classifyMoonlightController(std::uint32_t vendorId, std::string_view name) noexcept;

} // namespace remotedesk::moonlight

#endif // REMOTEDESK_MOONLIGHT_CONTROLLER_IDENTITY_H
