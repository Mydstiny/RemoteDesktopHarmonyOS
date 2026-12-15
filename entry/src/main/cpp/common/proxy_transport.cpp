#include "common/proxy_transport.h"

#include "common/happy_eyeballs_connector.h"

#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

#include <atomic>
#include <cctype>
#include <cstring>

namespace remotedesk::proxy {
namespace {

std::atomic<bool> gEntitled{false};

// Addresses a name resolved here is tried at, at most (remoteDns off).
constexpr size_t kMaxTargetAttempts = 4;

bool HasControl(const std::string& text) {
    for (const char c : text) {
        if (c == '\r' || c == '\n' || c == '\0') return true;
    }
    return false;
}

std::string Lower(std::string text) {
    for (char& c : text) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return text;
}

// "[::1]" → "::1", a final dot dropped from a name.
std::string Bare(const std::string& host) {
    std::string out = host;
    if (out.size() > 2 && out.front() == '[' && out.back() == ']') out = out.substr(1, out.size() - 2);
    while (!out.empty() && out.back() == '.') out.pop_back();
    return out;
}

bool IsAddressLiteral(const std::string& host) {
    in_addr v4{};
    in6_addr v6{};
    const std::string bare = Bare(host);
    return inet_pton(AF_INET, bare.c_str(), &v4) == 1 || inet_pton(AF_INET6, bare.c_str(), &v6) == 1;
}

void Base64(const std::string& input, std::string& out) {
    static const char kTable[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    out.clear();
    out.reserve((input.size() + 2) / 3 * 4);
    size_t index = 0;
    while (index + 3 <= input.size()) {
        const uint32_t n = static_cast<uint8_t>(input[index]) << 16 | static_cast<uint8_t>(input[index + 1]) << 8 |
            static_cast<uint8_t>(input[index + 2]);
        out.push_back(kTable[n >> 18 & 63]);
        out.push_back(kTable[n >> 12 & 63]);
        out.push_back(kTable[n >> 6 & 63]);
        out.push_back(kTable[n & 63]);
        index += 3;
    }
    const size_t rest = input.size() - index;
    if (rest == 1) {
        const uint32_t n = static_cast<uint8_t>(input[index]) << 16;
        out.push_back(kTable[n >> 18 & 63]);
        out.push_back(kTable[n >> 12 & 63]);
        out.append("==");
    } else if (rest == 2) {
        const uint32_t n = static_cast<uint8_t>(input[index]) << 16 | static_cast<uint8_t>(input[index + 1]) << 8;
        out.push_back(kTable[n >> 18 & 63]);
        out.push_back(kTable[n >> 12 & 63]);
        out.push_back(kTable[n >> 6 & 63]);
        out.push_back('=');
    }
}

Outcome IoOutcome(Io io) {
    switch (io) {
        case Io::Timeout: return Outcome::Timeout;
        case Io::Cancelled: return Outcome::Cancelled;
        default: return Outcome::ProtocolError;
    }
}

Outcome HttpHandshake(Channel& channel, const Credentials& credentials, const Target& target, Trace& trace) {
    const std::string authority = target.authority.empty() ? HttpAuthority(target.host, target.port) : target.authority;
    std::string request;
    if (target.port == 0 || !BuildHttpConnect(authority, credentials, request)) return Outcome::InvalidRequest;
    const Io sent = channel.Send(reinterpret_cast<const uint8_t*>(request.data()), request.size());
    Wipe(request);
    if (sent != Io::Done) {
        trace.io = true;
        trace.ioResult = sent;
        return IoOutcome(sent);
    }
    trace.httpSent = true;
    std::string response;
    while (response.size() < 4 || response.compare(response.size() - 4, 4, "\r\n\r\n") != 0) {
        if (response.size() >= kMaxHttpResponseBytes) return Outcome::ProtocolError;
        uint8_t byte = 0;
        const Io io = channel.Receive(&byte, 1);
        if (io != Io::Done) {
            trace.io = true;
            trace.ioResult = io;
            return IoOutcome(io);
        }
        response.push_back(static_cast<char>(byte));
    }
    const int status = ParseHttpStatus(response);
    trace.httpStatus = status < 0 ? 0 : status;
    return HttpStatusOutcome(status, !credentials.username.empty() || !credentials.password.empty());
}

// A blocking or non-blocking fd to the proxy itself; never through a route (it is reached the way a direct host is).
Outcome DialProxyHost(const Endpoint& endpoint, const ConnectOptions& options, int* fd, int64_t* proxyMs) {
    net::ConnectOptions connect;
    connect.deadline = options.deadline;
    connect.cancelled = options.cancelled;
    connect.restoreBlocking = options.restoreBlocking;
    net::ConnectResult connection;
    const auto started = std::chrono::steady_clock::now();
    net::ResolveAndConnectTcp(Bare(endpoint.host), std::to_string(endpoint.port), connect, connection);
    if (connection.status == net::ConnectStatus::Cancelled || (options.cancelled && options.cancelled())) {
        if (connection.descriptor >= 0) ::close(connection.descriptor);
        return Outcome::Cancelled;
    }
    if (connection.status != net::ConnectStatus::Connected || connection.descriptor < 0) {
        if (connection.descriptor >= 0) ::close(connection.descriptor);
        return Outcome::ProxyUnreachable;
    }
    *proxyMs = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - started).count();
    *fd = connection.descriptor;
    return Outcome::Ok;
}

void DialDirect(const std::string& host, uint16_t port, const ConnectOptions& options, ConnectResult* result) {
    net::ConnectOptions connect;
    connect.deadline = options.deadline;
    connect.cancelled = options.cancelled;
    connect.restoreBlocking = options.restoreBlocking;
    net::ConnectResult connection;
    net::ResolveAndConnectTcp(Bare(host), std::to_string(port), connect, connection);
    result->direct = true;
    if (connection.status == net::ConnectStatus::Connected && connection.descriptor >= 0) {
        result->fd = connection.descriptor;
        result->outcome = Outcome::Ok;
        return;
    }
    if (connection.descriptor >= 0) ::close(connection.descriptor);
    result->outcome = connection.status == net::ConnectStatus::Cancelled ? Outcome::Cancelled :
        (connection.status == net::ConnectStatus::TimedOut ? Outcome::Timeout : Outcome::TargetUnreachable);
}

// The numeric addresses of a target name, resolved on this device (remoteDns off).
Outcome ResolveTarget(const std::string& host, uint16_t port, const ConnectOptions& options,
    std::vector<std::string>* addresses) {
    const net::ResolveResult resolution =
        net::ResolveTcpAddresses(Bare(host), std::to_string(port), options.deadline, options.cancelled);
    if (resolution.status == net::ResolveStatus::Cancelled) return Outcome::Cancelled;
    if (resolution.status == net::ResolveStatus::TimedOut) return Outcome::Timeout;
    if (resolution.status != net::ResolveStatus::Ready) return Outcome::TargetUnreachable;
    for (const net::ResolvedAddress& address : resolution.addresses) {
        char text[NI_MAXHOST] = {0};
        if (getnameinfo(reinterpret_cast<const sockaddr*>(&address.storage), address.length, text, sizeof(text),
            nullptr, 0, NI_NUMERICHOST) != 0) {
            continue;
        }
        std::string value = text;
        bool seen = false;
        for (const std::string& known : *addresses) seen = seen || known == value;
        if (!seen) addresses->push_back(value);
        if (addresses->size() >= kMaxTargetAttempts) break;
    }
    return addresses->empty() ? Outcome::TargetUnreachable : Outcome::Ok;
}

bool ParseCidr(const std::string& rule, uint8_t network[16], size_t* length, int* prefix) {
    const size_t slash = rule.find('/');
    if (slash == std::string::npos) return false;
    const std::string address = rule.substr(0, slash);
    const std::string bits = rule.substr(slash + 1);
    if (bits.empty() || bits.size() > 3) return false;
    for (const char c : bits) {
        if (c < '0' || c > '9') return false;
    }
    *prefix = std::stoi(bits);
    if (inet_pton(AF_INET, address.c_str(), network) == 1) {
        *length = 4;
    } else if (inet_pton(AF_INET6, address.c_str(), network) == 1) {
        *length = 16;
    } else {
        return false;
    }
    return *prefix <= static_cast<int>(*length * 8);
}

bool AddressBytes(const std::string& host, uint8_t out[16], size_t* length) {
    if (inet_pton(AF_INET, host.c_str(), out) == 1) {
        *length = 4;
        return true;
    }
    if (inet_pton(AF_INET6, host.c_str(), out) == 1) {
        static const uint8_t kMapped[12] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff};
        if (std::memcmp(out, kMapped, sizeof(kMapped)) == 0) {
            std::memmove(out, out + 12, 4);
            *length = 4;
        } else {
            *length = 16;
        }
        return true;
    }
    return false;
}

bool PrefixMatches(const uint8_t* left, const uint8_t* right, int prefix) {
    const int whole = prefix / 8;
    if (std::memcmp(left, right, static_cast<size_t>(whole)) != 0) return false;
    const int rest = prefix % 8;
    if (rest == 0) return true;
    const uint8_t mask = static_cast<uint8_t>(0xFF << (8 - rest));
    return (left[whole] & mask) == (right[whole] & mask);
}

} // namespace

bool ParseScheme(const std::string& text, Scheme* scheme) {
    const std::string lower = Lower(text);
    if (lower == "socks5") {
        *scheme = Scheme::Socks5;
    } else if (lower == "http" || lower == "http_connect") {
        *scheme = Scheme::Http;
    } else if (lower == "https") {
        *scheme = Scheme::Https;
    } else {
        return false;
    }
    return true;
}

const char* SchemeName(Scheme scheme) {
    switch (scheme) {
        case Scheme::Socks5: return "socks5";
        case Scheme::Http: return "http";
        case Scheme::Https: return "https";
    }
    return "socks5";
}

Outcome FromSocks5(socks5::Outcome outcome) {
    switch (outcome) {
        case socks5::Outcome::Ok: return Outcome::Ok;
        case socks5::Outcome::Timeout: return Outcome::Timeout;
        case socks5::Outcome::ProtocolError: return Outcome::ProtocolError;
        case socks5::Outcome::AuthRequired: return Outcome::AuthRequired;
        case socks5::Outcome::AuthFailed: return Outcome::AuthFailed;
        case socks5::Outcome::MethodUnsupported: return Outcome::MethodUnsupported;
        case socks5::Outcome::Denied: return Outcome::Denied;
        case socks5::Outcome::TargetUnreachable: return Outcome::TargetUnreachable;
        case socks5::Outcome::TargetRefused: return Outcome::TargetRefused;
        case socks5::Outcome::CommandUnsupported: return Outcome::CommandUnsupported;
        case socks5::Outcome::InvalidRequest: return Outcome::InvalidRequest;
        case socks5::Outcome::Cancelled: return Outcome::Cancelled;
    }
    return Outcome::ProtocolError;
}

std::string HttpAuthority(const std::string& host, uint16_t port) {
    const std::string bare = host.size() > 2 && host.front() == '[' && host.back() == ']' ?
        host.substr(1, host.size() - 2) : host;
    const bool ipv6 = bare.find(':') != std::string::npos;
    return (ipv6 ? "[" + bare + "]" : bare) + ":" + std::to_string(port);
}

bool BuildHttpConnect(const std::string& authority, const Credentials& credentials, std::string& out) {
    out.clear();
    if (authority.empty() || authority.size() > 300 || HasControl(authority) ||
        authority.find(' ') != std::string::npos || HasControl(credentials.username) ||
        HasControl(credentials.password)) {
        return false;
    }
    out = "CONNECT " + authority + " HTTP/1.1\r\n";
    out += "Host: " + authority + "\r\n";
    out += "Proxy-Connection: Keep-Alive\r\n";
    if (!credentials.username.empty() || !credentials.password.empty()) {
        std::string pair;
        pair.reserve(credentials.username.size() + 1 + credentials.password.size());
        pair.append(credentials.username);
        pair.push_back(':');
        pair.append(credentials.password);
        std::string encoded;
        Base64(pair, encoded);
        Wipe(pair);
        // Reserve first so the buffer holding the secret is not reallocated (and left behind) while appending.
        out.reserve(out.size() + 27 + encoded.size() + 4);
        out += "Proxy-Authorization: Basic ";
        out += encoded;
        Wipe(encoded);
        out += "\r\n";
    }
    out += "\r\n";
    return true;
}

int ParseHttpStatus(const std::string& response) {
    if (response.compare(0, 5, "HTTP/") != 0) return -1;
    const size_t space = response.find(' ');
    const size_t lineEnd = response.find("\r\n");
    if (space == std::string::npos || lineEnd == std::string::npos || space > lineEnd || space + 4 > lineEnd) {
        return -1;
    }
    int status = 0;
    for (size_t index = space + 1; index < space + 4; ++index) {
        const char c = response[index];
        if (c < '0' || c > '9') return -1;
        status = status * 10 + (c - '0');
    }
    const size_t after = space + 4;
    if (after != lineEnd && response[after] != ' ') return -1;
    return status;
}

Outcome HttpStatusOutcome(int status, bool withCredentials) {
    if (status >= 200 && status < 300) return Outcome::Ok;
    switch (status) {
        case 407: return withCredentials ? Outcome::AuthFailed : Outcome::AuthRequired;
        case 403: return Outcome::Denied;
        case 405:
        case 501: return Outcome::CommandUnsupported;
        case 502:
        case 503:
        case 504: return Outcome::TargetUnreachable;
        default: return Outcome::ProtocolError;
    }
}

void Wipe(std::string& secret) {
    volatile char* data = secret.empty() ? nullptr : &secret[0];
    for (size_t index = 0; index < secret.size(); ++index) data[index] = 0;
    secret.clear();
}

Outcome Handshake(Channel& channel, Scheme scheme, const Credentials& credentials, const Target& target,
    Trace* trace) {
    Trace ignored;
    Trace& at = trace != nullptr ? *trace : ignored;
    at = Trace{};
    at.scheme = scheme;
    switch (scheme) {
        case Scheme::Https: return Outcome::SchemeUnsupported;
        case Scheme::Http: return HttpHandshake(channel, credentials, target, at);
        case Scheme::Socks5: break;
    }
    socks5::Request request;
    request.host = target.host;
    request.port = target.port;
    request.username = credentials.username;
    request.password = credentials.password;
    socks5::Trace socks;
    const Outcome outcome = FromSocks5(socks5::Handshake(channel, request, &socks));
    Wipe(request.password);
    at.socksStep = socks.step;
    at.io = socks.io;
    at.ioResult = socks.ioResult;
    at.reply = socks.reply;
    return outcome;
}

void SetEntitled(bool entitled) {
    gEntitled.store(entitled);
}

bool Entitled() {
    return gEntitled.load();
}

std::vector<std::string> ParseDirectRules(const std::string& text) {
    std::vector<std::string> rules;
    std::string current;
    auto flush = [&rules, &current]() {
        if (!current.empty() && current.size() <= 253 && rules.size() < kMaxDirectRules) {
            rules.push_back(Lower(Bare(current)));
            if (rules.back().empty()) rules.pop_back();
        }
        current.clear();
    };
    for (const char c : text) {
        if (c == ',' || c == ';' || c == ' ' || c == '\n' || c == '\r' || c == '\t') {
            flush();
        } else if (static_cast<unsigned char>(c) >= 0x20) {
            current.push_back(c);
        }
    }
    flush();
    return rules;
}

bool MatchesDirectRule(const std::vector<std::string>& rules, const std::string& host) {
    if (rules.empty()) return false;
    const std::string target = Lower(Bare(host));
    if (target.empty()) return false;
    uint8_t address[16] = {0};
    size_t addressLength = 0;
    const bool numeric = AddressBytes(target, address, &addressLength);
    for (const std::string& rule : rules) {
        if (rule.find('/') != std::string::npos) {
            uint8_t network[16] = {0};
            size_t networkLength = 0;
            int prefix = 0;
            if (numeric && ParseCidr(rule, network, &networkLength, &prefix) && networkLength == addressLength &&
                PrefixMatches(address, network, prefix)) {
                return true;
            }
            continue;
        }
        if (numeric) {
            uint8_t literal[16] = {0};
            size_t literalLength = 0;
            if (AddressBytes(rule, literal, &literalLength) && literalLength == addressLength &&
                std::memcmp(literal, address, addressLength) == 0) {
                return true;
            }
            continue;
        }
        std::string suffix;
        if (rule.compare(0, 2, "*.") == 0) suffix = rule.substr(1);
        else if (rule.size() > 1 && rule.front() == '.') suffix = rule;
        if (suffix.empty()) {
            if (target == rule) return true;
        } else if (target.size() > suffix.size() &&
            target.compare(target.size() - suffix.size(), suffix.size(), suffix) == 0) {
            return true;
        }
    }
    return false;
}

void Connect(const Endpoint& endpoint, const std::string& targetHost, uint16_t targetPort,
    const ConnectOptions& options, ConnectResult* result) {
    *result = ConnectResult{};
    if (options.requireEntitlement && !Entitled()) {
        result->outcome = Outcome::NotEntitled;
        return;
    }
    if (endpoint.scheme == Scheme::Https) {
        result->outcome = Outcome::SchemeUnsupported;
        return;
    }
    if (targetHost.empty() || targetPort == 0) {
        result->outcome = Outcome::InvalidRequest;
        return;
    }
    if (options.cancelled && options.cancelled()) {
        result->outcome = Outcome::Cancelled;
        return;
    }
    if (options.honourDirectRules && MatchesDirectRule(endpoint.directHosts, targetHost)) {
        DialDirect(targetHost, targetPort, options, result);
        return;
    }
    std::vector<std::string> attempts;
    if (!endpoint.remoteDns && !IsAddressLiteral(targetHost)) {
        const Outcome resolved = ResolveTarget(targetHost, targetPort, options, &attempts);
        if (resolved != Outcome::Ok) {
            result->outcome = resolved;
            return;
        }
    } else {
        attempts.push_back(targetHost);
    }
    for (size_t index = 0; index < attempts.size(); ++index) {
        int fd = -1;
        int64_t proxyMs = -1;
        const Outcome dialed = DialProxyHost(endpoint, options, &fd, &proxyMs);
        if (dialed != Outcome::Ok) {
            result->outcome = dialed;
            return;
        }
        result->proxyMs = proxyMs;
        FdChannel channel(fd, options.deadline, options.cancelled);
        Target target;
        target.host = attempts[index];
        target.port = targetPort;
        Trace trace;
        const Outcome outcome = Handshake(channel, endpoint.scheme, endpoint.credentials, target, &trace);
        result->outcome = outcome;
        result->detail = trace.reply;
        result->httpStatus = trace.httpStatus;
        if (outcome == Outcome::Ok) {
            result->fd = fd;
            return;
        }
        ::close(fd);
        const bool targetsOwn = outcome == Outcome::TargetUnreachable || outcome == Outcome::TargetRefused;
        if (!targetsOwn || std::chrono::steady_clock::now() >= options.deadline) return;
    }
}

void Login(const Endpoint& endpoint, const ConnectOptions& options, ConnectResult* result) {
    *result = ConnectResult{};
    if (options.requireEntitlement && !Entitled()) {
        result->outcome = Outcome::NotEntitled;
        return;
    }
    if (endpoint.scheme == Scheme::Https) {
        result->outcome = Outcome::SchemeUnsupported;
        return;
    }
    int fd = -1;
    int64_t proxyMs = -1;
    const Outcome dialed = DialProxyHost(endpoint, options, &fd, &proxyMs);
    if (dialed != Outcome::Ok) {
        result->outcome = dialed;
        return;
    }
    result->proxyMs = proxyMs;
    if (endpoint.scheme == Scheme::Http) {
        result->outcome = Outcome::Ok;
        result->fd = fd;
        return;
    }
    FdChannel channel(fd, options.deadline, options.cancelled);
    socks5::Request request;
    request.username = endpoint.credentials.username;
    request.password = endpoint.credentials.password;
    request.connect = false;
    socks5::Trace trace;
    result->outcome = FromSocks5(socks5::Handshake(channel, request, &trace));
    Wipe(request.password);
    result->detail = trace.reply;
    if (result->outcome != Outcome::Ok) {
        ::close(fd);
        return;
    }
    result->fd = fd;
}

} // namespace remotedesk::proxy
