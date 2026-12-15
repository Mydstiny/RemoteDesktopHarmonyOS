#pragma once

#include "common/endpoint_address_policy.h"
#include <algorithm>
#include <cctype>
#include <string>

namespace remotedesk::rustdesk_transport {
inline constexpr std::size_t kMaxInputLength = 2048;

inline bool IsWebSocket(const std::string& value) {
    const auto separator = value.find("://");
    if (separator == std::string::npos || separator > 3) { return false; }
    std::string scheme = value.substr(0, separator);
    std::transform(scheme.begin(), scheme.end(), scheme.begin(),
        [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return scheme == "ws" || scheme == "wss";
}

// This is a RustDesk-specific NAPI boundary, not an exception to the shared
// TCP parser used by RDP/SSH/VNC. URL defaults/ports override TCP form defaults.
inline bool NormalizeEndpoint(std::string& value, int& port, bool direct) {
    if (!direct && IsWebSocket(value)) {
        if (value.size() > kMaxInputLength || value.find_first_of("?#\\") != std::string::npos) { return false; }
        for (std::size_t i = 0; i < value.size(); ++i) {
            const auto c = static_cast<unsigned char>(value[i]);
            if (c <= 0x20 || c == 0x7f) { return false; }
            if (c == '%' && (i + 2 >= value.size() ||
                !std::isxdigit(static_cast<unsigned char>(value[i + 1])) ||
                !std::isxdigit(static_cast<unsigned char>(value[i + 2])))) { return false; }
        }
        const auto separator = value.find("://");
        std::string scheme = value.substr(0, separator);
        std::transform(scheme.begin(), scheme.end(), scheme.begin(),
            [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        const auto slash = value.find('/', separator + 3);
        const auto authority = value.substr(separator + 3, slash == std::string::npos ? std::string::npos : slash - separator - 3);
        if (authority.find('@') != std::string::npos) { return false; }
        const auto parsed = endpoint::ParseAuthority(authority, scheme == "wss" ? 443 : 80);
        if (!parsed.ok || !parsed.endpoint.scope().empty()) { return false; }
        value = scheme + "://" + endpoint::FormatHostPort(parsed.endpoint) +
            (slash == std::string::npos ? "/" : value.substr(slash));
        port = parsed.endpoint.port();
        return true;
    }
    if (port <= 0 || port > 65535) { return false; }
    const auto parsed = endpoint::ParseFields(value, static_cast<std::uint16_t>(port));
    if (!parsed.ok || !parsed.endpoint.scope().empty()) { return false; }
    value = endpoint::TransportHost(parsed.endpoint);
    port = parsed.endpoint.port();
    return true;
}

inline bool NormalizeRelayOverride(std::string& value, int& port) {
    if (value.empty()) { return true; }
    if (IsWebSocket(value)) { return NormalizeEndpoint(value, port, false); }
    if (port <= 0 || port > 65535) { return false; }
    const auto parsed = endpoint::ParseAuthority(value, static_cast<std::uint16_t>(port));
    if (!parsed.ok || !parsed.endpoint.scope().empty()) { return false; }
    value = endpoint::FormatHostPort(parsed.endpoint);
    port = parsed.endpoint.port();
    return true;
}
} // namespace remotedesk::rustdesk_transport
