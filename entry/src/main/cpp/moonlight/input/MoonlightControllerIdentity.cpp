#include "moonlight/input/MoonlightControllerIdentity.h"

#include <cstddef>

namespace remotedesk::moonlight {
namespace {

char lowerAscii(char value) noexcept {
    return value >= 'A' && value <= 'Z' ? static_cast<char>(value - 'A' + 'a') : value;
}

// `needle` must already be lower case.
bool containsIgnoringCase(std::string_view text, std::string_view needle) noexcept {
    if (needle.size() > text.size()) {
        return false;
    }
    for (std::size_t start = 0U; start + needle.size() <= text.size(); ++start) {
        std::size_t index = 0U;
        while (index < needle.size() && lowerAscii(text[start + index]) == needle[index]) {
            ++index;
        }
        if (index == needle.size()) {
            return true;
        }
    }
    return false;
}

MoonlightControllerType typeFromName(std::string_view name) noexcept {
    for (const std::string_view key : {"xbox", "x-box", "xinput"}) {
        if (containsIgnoringCase(name, key)) { return MoonlightControllerType::Xbox; }
    }
    for (const std::string_view key : {"dualsense", "dualshock", "playstation"}) {
        if (containsIgnoringCase(name, key)) { return MoonlightControllerType::PlayStation; }
    }
    for (const std::string_view key : {"nintendo", "joy-con", "pro controller"}) {
        if (containsIgnoringCase(name, key)) { return MoonlightControllerType::Nintendo; }
    }
    return MoonlightControllerType::Unknown;
}

} // namespace

MoonlightControllerType classifyMoonlightController(
    std::uint32_t vendorId, std::string_view name) noexcept {
    switch (vendorId) {
        case 0x045EU: // Microsoft
            return MoonlightControllerType::Xbox;
        case 0x054CU: // Sony
            return MoonlightControllerType::PlayStation;
        case 0x057EU: // Nintendo, and the many pads that imitate a Pro Controller
            return MoonlightControllerType::Nintendo;
        default:
            break;
    }
    const auto named = typeFromName(name);
    if (named != MoonlightControllerType::Unknown) {
        return named;
    }
    switch (vendorId) {
        // Brands whose own-id modes use the Xbox layout and labels.
        case 0x2DC8U: // 8BitDo
        case 0x3537U: // GameSir
        case 0x2F24U: // GameSir (older)
        case 0x37D7U: // Flydigi
        case 0x358AU: // Backbone
            return MoonlightControllerType::Xbox;
        default:
            return MoonlightControllerType::Unknown;
    }
}

} // namespace remotedesk::moonlight
