#ifndef REMOTEDESK_VNC_VENCRYPT_H
#define REMOTEDESK_VNC_VENCRYPT_H

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <string>
#include <sys/socket.h>

#include <openssl/err.h>
#include <openssl/ssl.h>

namespace VncVeNCrypt {

inline constexpr uint8_t kSecurityType = 19;
inline constexpr uint32_t kX509None = 260;
inline constexpr uint32_t kX509Vnc = 261;
inline constexpr uint32_t kX509Plain = 262;
inline constexpr auto kGreetingWait = std::chrono::milliseconds(300);

inline std::chrono::steady_clock::time_point GreetingDeadline(std::chrono::steady_clock::time_point deadline) {
    using Clock = std::chrono::steady_clock;
    const auto now = Clock::now();
    return now + std::min(std::chrono::duration_cast<Clock::duration>(kGreetingWait),
        (deadline - now) / 4);
}

inline bool HasRfbGreetingPrefix(int fd) {
    constexpr char prefix[] = "RFB ";
    std::array<char, sizeof(prefix) - 1> bytes{};
    const auto size = recv(fd, bytes.data(), bytes.size(), MSG_PEEK);
    return size > 0 && std::memcmp(bytes.data(), prefix, static_cast<size_t>(size)) == 0;
}

inline bool UnexpectedTlsFraming(unsigned long error) {
    return error != 0 && ERR_GET_LIB(error) == ERR_LIB_SSL &&
        ERR_GET_REASON(error) == SSL_R_WRONG_VERSION_NUMBER;
}

enum class Credentials { None, Password, UsernameAndPassword, Probe };

/// Called after both sides selected security type 19. Only certificate-bearing options
/// are eligible because the caller binds TLS to a user-confirmed leaf fingerprint.
template <typename Read, typename Write>
bool Negotiate(Read read, Write write, Credentials credentials, uint32_t& subtype, std::string& error) {
    subtype = 0;
    std::array<uint8_t, 2> version{};
    if (!read(version.data(), version.size(), error)) return false;
    if (version[0] != 0 || version[1] < 2) {
        error = "unsupported VeNCrypt version [E-VNC-VENCRYPT-VERSION]";
        return false;
    }
    constexpr std::array<uint8_t, 2> clientVersion{0, 2};
    uint8_t versionAck = 0;
    if (!write(clientVersion.data(), clientVersion.size(), error) || !read(&versionAck, 1, error)) return false;
    if (versionAck != 0) {
        error = "server rejected VeNCrypt 0.2 [E-VNC-VENCRYPT-VERSION]";
        return false;
    }

    uint8_t count = 0;
    if (!read(&count, 1, error)) return false;
    std::array<uint8_t, 64 * 4> offers{};
    const auto bytes = static_cast<size_t>(count) * 4;
    if (count == 0 || bytes > offers.size()) {
        error = "invalid VeNCrypt subtype list [E-VNC-VENCRYPT-SUBTYPE]";
        return false;
    }
    if (!read(offers.data(), bytes, error)) return false;
    const auto offered = [&](uint32_t candidate) {
        for (size_t i = 0; i < bytes; i += 4) {
            const uint32_t value = (uint32_t{offers[i]} << 24) | (uint32_t{offers[i + 1]} << 16) |
                (uint32_t{offers[i + 2]} << 8) | uint32_t{offers[i + 3]};
            if (value == candidate) return true;
        }
        return false;
    };
    if (credentials == Credentials::Probe) {
        if (offered(kX509None)) subtype = kX509None;
        else if (offered(kX509Vnc)) subtype = kX509Vnc;
        else if (offered(kX509Plain)) subtype = kX509Plain;
    } else if (credentials == Credentials::UsernameAndPassword && offered(kX509Plain)) {
        subtype = kX509Plain;
    } else if (credentials != Credentials::None && offered(kX509Vnc)) {
        subtype = kX509Vnc;
    } else if (credentials == Credentials::None && offered(kX509None)) {
        subtype = kX509None;
    }
    if (subtype == 0) {
        error = "no VeNCrypt certificate subtype for the selected authentication [E-VNC-VENCRYPT-SUBTYPE]";
        return false;
    }
    const std::array<uint8_t, 4> choice{
        static_cast<uint8_t>(subtype >> 24), static_cast<uint8_t>(subtype >> 16),
        static_cast<uint8_t>(subtype >> 8), static_cast<uint8_t>(subtype),
    };
    uint8_t subtypeAck = 0;
    if (!write(choice.data(), choice.size(), error) || !read(&subtypeAck, 1, error)) return false;
    if (subtypeAck != 1) {
        error = "server rejected the VeNCrypt subtype [E-VNC-VENCRYPT-SUBTYPE]";
        return false;
    }
    return true;
}

template <typename Read, typename Write>
bool PrepareCertificateProbe(Read read, Write write, std::string& error) {
    std::array<uint8_t, 12> banner{};
    if (!read(banner.data(), banner.size(), error)) return false;
    if (std::memcmp(banner.data(), "RFB 003.", 8) != 0 || banner[11] != '\n' ||
        !std::all_of(banner.begin() + 8, banner.begin() + 11, [](uint8_t byte) {
            return byte >= '0' && byte <= '9';
        }) || std::memcmp(banner.data() + 8, "008", 3) < 0) {
        error = "VeNCrypt certificate probe requires RFB 3.8 [E-VNC-VENCRYPT-VERSION]";
        return false;
    }
    constexpr char clientBanner[] = "RFB 003.008\n";
    uint8_t count = 0;
    if (!write(reinterpret_cast<const uint8_t*>(clientBanner), sizeof(clientBanner) - 1, error) ||
        !read(&count, 1, error)) return false;
    std::array<uint8_t, 64> types{};
    if (count == 0 || count > types.size()) {
        error = "invalid VNC security type list [E-VNC-VENCRYPT-REQUIRED]";
        return false;
    }
    if (!read(types.data(), count, error)) return false;
    if (std::find(types.begin(), types.begin() + count, kSecurityType) == types.begin() + count) {
        error = "server does not offer VeNCrypt [E-VNC-VENCRYPT-REQUIRED]";
        return false;
    }
    uint32_t ignored = 0;
    return write(&kSecurityType, 1, error) && Negotiate(read, write, Credentials::Probe, ignored, error);
}

} // namespace VncVeNCrypt

#endif
