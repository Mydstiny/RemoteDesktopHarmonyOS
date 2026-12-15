#include "common/socks5_client.h"

#include <arpa/inet.h>
#include <cstring>
#include <netinet/in.h>
#include <sys/socket.h>

namespace remotedesk::socks5 {
namespace {

constexpr uint8_t kVersion = 0x05;
constexpr uint8_t kMethodNoAuth = 0x00;
constexpr uint8_t kMethodUserPass = 0x02;
constexpr uint8_t kUserPassVersion = 0x01;
constexpr uint8_t kCommandConnect = 0x01;
constexpr uint8_t kCommandUdpAssociate = 0x03;
constexpr uint8_t kAddressIpv4 = 0x01;
constexpr uint8_t kAddressDomain = 0x03;
constexpr uint8_t kAddressIpv6 = 0x04;

void Wipe(std::vector<uint8_t>& bytes) {
    volatile uint8_t* data = bytes.data();
    for (size_t index = 0; index < bytes.size(); ++index) data[index] = 0;
    bytes.clear();
}

using proxy::Io;

Outcome IoFailure(Io io) {
    switch (io) {
        case Io::Timeout: return Outcome::Timeout;
        case Io::Cancelled: return Outcome::Cancelled;
        default: return Outcome::ProtocolError;
    }
}

// Records a failed channel step and gives the outcome it means.
Outcome Failed(Trace& trace, Step step, Io io) {
    trace.step = step;
    trace.io = true;
    trace.ioResult = io;
    return IoFailure(io);
}

Outcome ReplyFailure(uint8_t reply) {
    switch (reply) {
        case 0x02: return Outcome::Denied;
        case 0x01:
        case 0x03:
        case 0x04:
        case 0x06: return Outcome::TargetUnreachable;
        case 0x05: return Outcome::TargetRefused;
        case 0x07:
        case 0x08: return Outcome::CommandUnsupported;
        default: return Outcome::ProtocolError;
    }
}

// ATYP, address and port as both a request and a UDP header carry them.
bool AppendDestination(const std::string& rawHost, uint16_t port, std::vector<uint8_t>& out) {
    in_addr ipv4{};
    in6_addr ipv6{};
    // "[::1]" as a URL or a configuration writes it: the address inside the brackets, never a domain name.
    std::string host = rawHost;
    if (host.size() > 2 && host.front() == '[' && host.back() == ']') {
        const std::string inner = host.substr(1, host.size() - 2);
        if (inet_pton(AF_INET6, inner.c_str(), &ipv6) != 1) {
            out.clear();
            return false;
        }
        host = inner;
    }
    if (inet_pton(AF_INET, host.c_str(), &ipv4) == 1) {
        out.push_back(kAddressIpv4);
        const auto* raw = reinterpret_cast<const uint8_t*>(&ipv4);
        out.insert(out.end(), raw, raw + sizeof(ipv4));
    } else if (inet_pton(AF_INET6, host.c_str(), &ipv6) == 1) {
        out.push_back(kAddressIpv6);
        const auto* raw = reinterpret_cast<const uint8_t*>(&ipv6);
        out.insert(out.end(), raw, raw + sizeof(ipv6));
    } else {
        if (host.empty() || host.size() > 255) {
            out.clear();
            return false;
        }
        out.push_back(kAddressDomain);
        out.push_back(static_cast<uint8_t>(host.size()));
        out.insert(out.end(), host.begin(), host.end());
    }
    out.push_back(static_cast<uint8_t>(port >> 8));
    out.push_back(static_cast<uint8_t>(port & 0xFF));
    return true;
}

// Sends a request and reads the whole reply, the bound address included.
Outcome Command(proxy::Channel& channel, const std::vector<uint8_t>& request, Trace& trace, BoundAddress* bound) {
    Io io = channel.Send(request.data(), request.size());
    if (io != Io::Done) return Failed(trace, Step::SendCommand, io);
    uint8_t head[4] = {0, 0, 0, 0};
    io = channel.Receive(head, sizeof(head));
    if (io != Io::Done) return Failed(trace, Step::ReadReplyHead, io);
    trace.step = Step::ReadReplyHead;
    switch (ParseReplyHead(head)) {
        case ReplyHead::NotSocks5:
        case ReplyHead::BadAddressType: return Outcome::ProtocolError;
        case ReplyHead::Failed:
            trace.reply = head[1];
            return ReplyFailure(head[1]);
        case ReplyHead::Succeeded: break;
    }
    size_t tail = BoundAddressTailSize(head[3]);
    if (head[3] == kAddressDomain) {
        uint8_t length = 0;
        io = channel.Receive(&length, 1);
        if (io != Io::Done) return Failed(trace, Step::ReadReplyTail, io);
        tail = DomainTailSize(length);
    }
    std::vector<uint8_t> raw(tail);
    io = channel.Receive(raw.data(), raw.size());
    if (io != Io::Done) return Failed(trace, Step::ReadReplyTail, io);
    trace.step = Step::None;
    if (bound != nullptr) {
        char text[INET6_ADDRSTRLEN] = {0};
        if (head[3] == kAddressDomain) {
            bound->host.assign(raw.begin(), raw.end() - 2);
        } else {
            inet_ntop(head[3] == kAddressIpv6 ? AF_INET6 : AF_INET, raw.data(), text, sizeof(text));
            bound->host = text;
        }
        bound->port = static_cast<uint16_t>(raw[tail - 2] << 8 | raw[tail - 1]);
    }
    return Outcome::Ok;
}

} // namespace

std::vector<uint8_t> BuildGreeting(bool offerUserPass) {
    if (offerUserPass) return {kVersion, 0x02, kMethodNoAuth, kMethodUserPass};
    return {kVersion, 0x01, kMethodNoAuth};
}

Method ParseMethodReply(const uint8_t reply[2], bool offeredUserPass) {
    if (reply[0] != kVersion) return Method::NotSocks5;
    if (reply[1] == kMethodNoAuth) return Method::NoAuth;
    if (reply[1] == kMethodUserPass && offeredUserPass) return Method::UserPass;
    return Method::Rejected;
}

bool BuildUserPassAuth(const std::string& username, const std::string& password, std::vector<uint8_t>& out) {
    out.clear();
    if (username.size() > 255 || password.size() > 255) return false;
    out.reserve(3 + username.size() + password.size());
    out.push_back(kUserPassVersion);
    out.push_back(static_cast<uint8_t>(username.size()));
    out.insert(out.end(), username.begin(), username.end());
    out.push_back(static_cast<uint8_t>(password.size()));
    out.insert(out.end(), password.begin(), password.end());
    return true;
}

bool UserPassAccepted(const uint8_t reply[2]) {
    return reply[0] == kUserPassVersion && reply[1] == 0x00;
}

bool BuildConnect(const std::string& host, uint16_t port, std::vector<uint8_t>& out) {
    out = {kVersion, kCommandConnect, 0x00};
    return AppendDestination(host, port, out);
}

bool BuildUdpHeader(const std::string& host, uint16_t port, std::vector<uint8_t>& out) {
    out = {0x00, 0x00, 0x00};
    return AppendDestination(host, port, out);
}

bool ParseUdpDatagram(const uint8_t* data, size_t size, size_t* payloadOffset, uint16_t* port) {
    if (!data || !payloadOffset || !port || size < 5 || data[0] != 0 || data[1] != 0 || data[2] != 0) {
        return false;
    }
    size_t end = 4;
    switch (data[3]) {
        case kAddressIpv4:
        case kAddressIpv6: end += BoundAddressTailSize(data[3]); break;
        case kAddressDomain:
            if (data[4] == 0) return false;
            end += 1 + DomainTailSize(data[4]);
            break;
        default: return false;
    }
    if (size < end) return false;
    *payloadOffset = end;
    *port = static_cast<uint16_t>(data[end - 2] << 8 | data[end - 1]);
    return true;
}

namespace {

struct NumericUdpPeer {
    uint8_t bytes[16] {};
    size_t length = 0;
};

NumericUdpPeer ReadNumericPeer(const uint8_t* address) {
    NumericUdpPeer peer;
    if (address[3] == kAddressIpv4 || address[3] == kAddressIpv6) {
        peer.length = address[3] == kAddressIpv4 ? 4 : 16;
        std::memcpy(peer.bytes, address + 4, peer.length);
    } else if (address[3] == kAddressDomain) {
        char text[256] {};
        const size_t length = address[4];
        if (std::memchr(address + 5, 0, length) != nullptr) { return peer; }
        std::memcpy(text, address + 5, length);
        if (inet_pton(AF_INET, text, peer.bytes) == 1) { peer.length = 4; }
        else if (inet_pton(AF_INET6, text, peer.bytes) == 1) { peer.length = 16; }
    }

    static constexpr uint8_t mapped[12] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff};
    if (peer.length == 16 && std::memcmp(peer.bytes, mapped, sizeof(mapped)) == 0) {
        std::memmove(peer.bytes, peer.bytes + sizeof(mapped), 4);
        peer.length = 4;
    }
    return peer;
}

uint8_t LowerAscii(uint8_t value) {
    return value >= 'A' && value <= 'Z' ? value + ('a' - 'A') : value;
}

bool SameDnsName(const uint8_t* left, const uint8_t* right) {
    size_t leftSize = left[4];
    size_t rightSize = right[4];
    left += 5;
    right += 5;
    if (left[leftSize - 1] == '.') --leftSize;
    if (right[rightSize - 1] == '.') --rightSize;
    if (leftSize == 0 || leftSize != rightSize) return false;
    for (size_t i = 0; i < leftSize; ++i) {
        if (left[i] == 0 || LowerAscii(left[i]) != LowerAscii(right[i])) return false;
    }
    return true;
}

} // namespace

bool ParseUdpReplyForTarget(const uint8_t* data, size_t size, const std::vector<uint8_t>& targetHeader,
    size_t* payloadOffset) {
    size_t targetOffset = 0;
    size_t datagramOffset = 0;
    uint16_t expectedPort = 0;
    uint16_t receivedPort = 0;
    if (!payloadOffset || !ParseUdpDatagram(targetHeader.data(), targetHeader.size(), &targetOffset, &expectedPort) ||
        targetOffset != targetHeader.size() || !ParseUdpDatagram(data, size, &datagramOffset, &receivedPort) ||
        receivedPort != expectedPort) {
        return false;
    }

    const NumericUdpPeer expected = ReadNumericPeer(targetHeader.data());
    const NumericUdpPeer received = ReadNumericPeer(data);
    if (expected.length != 0) {
        if (expected.length != received.length || std::memcmp(expected.bytes, received.bytes, expected.length) != 0) {
            return false;
        }
    } else if (data[3] == kAddressDomain && received.length == 0 &&
        !SameDnsName(targetHeader.data(), data)) {
        return false;
    }
    // With remote DNS the trusted, connected SOCKS relay may report a numeric
    // sender. The protocol does not return its DNS answer to the client.
    *payloadOffset = datagramOffset;
    return true;
}

ReplyHead ParseReplyHead(const uint8_t head[4]) {
    if (head[0] != kVersion) return ReplyHead::NotSocks5;
    if (head[1] != 0x00) return ReplyHead::Failed;
    if (head[3] != kAddressIpv4 && head[3] != kAddressIpv6 && head[3] != kAddressDomain) {
        return ReplyHead::BadAddressType;
    }
    return ReplyHead::Succeeded;
}

size_t BoundAddressTailSize(uint8_t addressType) {
    return addressType == kAddressIpv6 ? 18 : 6;
}

size_t DomainTailSize(uint8_t domainLength) {
    return static_cast<size_t>(domainLength) + 2;
}

Outcome Handshake(int fd, const Request& request, std::chrono::steady_clock::time_point deadline, uint8_t* reply) {
    proxy::FdChannel channel(fd, deadline);
    Trace trace;
    const Outcome outcome = Handshake(channel, request, &trace);
    if (reply != nullptr) *reply = trace.reply;
    return outcome;
}

Outcome Handshake(proxy::Channel& channel, const Request& request, Trace* trace) {
    Trace ignored;
    Trace& at = trace != nullptr ? *trace : ignored;
    at = Trace{};
    const bool withCredentials = !request.username.empty() || !request.password.empty();
    std::vector<uint8_t> connect;
    if (request.connect && !BuildConnect(request.host, request.port, connect)) return Outcome::InvalidRequest;
    std::vector<uint8_t> auth;
    if (withCredentials && !BuildUserPassAuth(request.username, request.password, auth)) {
        return Outcome::InvalidRequest;
    }

    const std::vector<uint8_t> greeting = BuildGreeting(withCredentials);
    Io io = channel.Send(greeting.data(), greeting.size());
    if (io != Io::Done) {
        Wipe(auth);
        return Failed(at, Step::SendGreeting, io);
    }
    uint8_t methodReply[2] = {0, 0};
    io = channel.Receive(methodReply, sizeof(methodReply));
    if (io != Io::Done) {
        Wipe(auth);
        return Failed(at, Step::ReadMethod, io);
    }
    at.step = Step::ReadMethod;
    switch (ParseMethodReply(methodReply, withCredentials)) {
        case Method::NotSocks5:
            Wipe(auth);
            return Outcome::ProtocolError;
        case Method::Rejected:
            Wipe(auth);
            at.reply = methodReply[1];
            // Without credentials only no-auth was offered: a refusal, or a demand for username/password, means
            // the proxy needs a login.
            if (!withCredentials && (methodReply[1] == 0xFF || methodReply[1] == kMethodUserPass)) {
                return Outcome::AuthRequired;
            }
            return methodReply[1] == 0xFF ? Outcome::MethodUnsupported : Outcome::ProtocolError;
        case Method::UserPass: {
            io = channel.Send(auth.data(), auth.size());
            Wipe(auth);
            if (io != Io::Done) return Failed(at, Step::SendAuth, io);
            uint8_t authReply[2] = {0, 0};
            io = channel.Receive(authReply, sizeof(authReply));
            if (io != Io::Done) return Failed(at, Step::ReadAuth, io);
            at.step = Step::ReadAuth;
            if (!UserPassAccepted(authReply)) {
                return authReply[0] == kUserPassVersion ? Outcome::AuthFailed : Outcome::ProtocolError;
            }
            break;
        }
        case Method::NoAuth:
            Wipe(auth);
            break;
    }
    at.step = Step::None;
    if (!request.connect) return Outcome::Ok;

    return Command(channel, connect, at, nullptr);
}

Outcome UdpAssociate(int fd, std::chrono::steady_clock::time_point deadline, BoundAddress* bound, uint8_t* reply) {
    sockaddr_storage local{};
    socklen_t length = sizeof(local);
    bool ipv6 = false;
    if (getsockname(fd, reinterpret_cast<sockaddr*>(&local), &length) == 0 && local.ss_family == AF_INET6) {
        // An IPv4-mapped control connection still reached the proxy over IPv4.
        const auto* address = reinterpret_cast<const sockaddr_in6*>(&local);
        ipv6 = !IN6_IS_ADDR_V4MAPPED(&address->sin6_addr);
    }
    proxy::FdChannel channel(fd, deadline);
    return UdpAssociate(channel, ipv6, bound, reply);
}

Outcome UdpAssociate(proxy::Channel& channel, bool ipv6, BoundAddress* bound, uint8_t* reply) {
    Trace trace;
    std::vector<uint8_t> request = {kVersion, kCommandUdpAssociate, 0x00};
    AppendDestination(ipv6 ? "::" : "0.0.0.0", 0, request);
    const Outcome outcome = Command(channel, request, trace, bound);
    if (reply != nullptr) *reply = trace.reply;
    return outcome;
}

} // namespace remotedesk::socks5
