#pragma once

// The shared proxy transport (NET-15, CONTRACT-10; the part of NET-31 that NET-15 needs): SOCKS5 and HTTP CONNECT
// handshakes, the proxy's own dial, the 由代理解析域名 switch (remoteDns), a short list of destinations that skip the
// proxy, an entitlement switch and a cancellation token. SSH's own proxy settings dial through here (without the
// entitlement). A caller with its own socket rules can bring its own Channel to Handshake. No password is ever logged
// here; buffers that held one are wiped.
// Free of NAPI and platform logging so the host labs run it.

#include "common/proxy_channel.h"
#include "common/socks5_client.h"

#include <chrono>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace remotedesk::proxy {

enum class Scheme {
    Socks5,
    Http,   // HTTP CONNECT to a plain-TCP proxy
    Https,  // HTTP CONNECT to a proxy reached over TLS: recognised, refused with SchemeUnsupported in this build
};

// "socks5", "http" (SSH's "http_connect" too) or "https"; false for anything else, `scheme` left as it was.
bool ParseScheme(const std::string& text, Scheme* scheme);
const char* SchemeName(Scheme scheme);

enum class Outcome {
    Ok,
    Timeout,            // the deadline passed
    Cancelled,          // the cancellation token fired
    ProxyUnreachable,   // no TCP connection to the proxy itself
    ProtocolError,      // not the expected proxy protocol, a malformed or oversized reply, or the proxy hung up
    AuthRequired,       // the proxy wants a login and none was given
    AuthFailed,         // the proxy refused the login
    MethodUnsupported,  // SOCKS5: none of the offered methods
    Denied,             // SOCKS5 REP 2, HTTP 403
    TargetUnreachable,  // SOCKS5 REP 1/3/4/6, HTTP 502/503/504, or a target name this device could not resolve
    TargetRefused,      // SOCKS5 REP 5
    CommandUnsupported, // SOCKS5 REP 7/8, HTTP 405/501
    InvalidRequest,     // a host or credential does not fit the protocol; nothing was sent
    SchemeUnsupported,  // https: TLS to the proxy is not built in
    NotEntitled,        // the call needs pro.proxy and it is not entitled now
};

Outcome FromSocks5(socks5::Outcome outcome);

struct Credentials {
    std::string username;  // '' with an empty password: no login
    std::string password;
};

struct Target {
    std::string host;       // as it goes to the proxy; a bracketed IPv6 literal is accepted
    uint16_t port = 0;
    std::string authority;  // HTTP request-target; '' means HttpAuthority(host, port)
};

// ---- HTTP CONNECT wire format ----

// "host:port", an IPv6 literal in brackets.
std::string HttpAuthority(const std::string& host, uint16_t port);
// CONNECT authority HTTP/1.1, Host, Proxy-Connection: Keep-Alive and, with credentials, Basic Proxy-Authorization.
// False (out empty) when the authority or a credential holds CR, LF or NUL, or is empty/too long. `out` holds the
// password when credentials are given: the caller wipes it (Wipe below).
bool BuildHttpConnect(const std::string& authority, const Credentials& credentials, std::string& out);
// The status code of "HTTP/1.x NNN reason\r\n…", -1 when the status line is not one.
int ParseHttpStatus(const std::string& response);
Outcome HttpStatusOutcome(int status, bool withCredentials);
// A response head longer than this is a protocol error.
inline constexpr size_t kMaxHttpResponseBytes = 16 * 1024;

void Wipe(std::string& secret);

// ---- the handshake on a connected channel ----

struct Trace {
    Scheme scheme = Scheme::Socks5;
    socks5::Step socksStep = socks5::Step::None;  // SOCKS5: where it stopped
    bool httpSent = false;                        // HTTP: the request went out (a failure was then on the response)
    bool io = false;                              // the failure was on the channel, not in what the proxy said
    Io ioResult = Io::Done;
    uint8_t reply = 0;                            // SOCKS5 REP or method byte; 0 when none
    int httpStatus = 0;                           // HTTP status received; 0 when none
};

// SOCKS5 or HTTP CONNECT to target over `channel`. HTTP reads the response head a byte at a time, so the first bytes
// of the tunnelled protocol stay in the socket.
Outcome Handshake(Channel& channel, Scheme scheme, const Credentials& credentials, const Target& target,
    Trace* trace = nullptr);

// ---- the whole dial ----

// The entitlement switch for callers that require it. false at start.
void SetEntitled(bool entitled);
bool Entitled();

// The 直连 list: destinations dialed without the proxy. Rules are a host name ("nas.lan"), a suffix ("*.lan" or
// ".lan"), an IP literal or a CIDR ("10.0.0.0/8", "fd00::/8"). Separators: comma, semicolon, space, newline. At most
// kMaxDirectRules rules of up to 253 bytes; the rest is ignored. Names compare case-insensitively without a final dot.
inline constexpr size_t kMaxDirectRules = 64;
std::vector<std::string> ParseDirectRules(const std::string& text);
bool MatchesDirectRule(const std::vector<std::string>& rules, const std::string& host);

struct Endpoint {
    Scheme scheme = Scheme::Socks5;
    std::string host;
    uint16_t port = 0;
    Credentials credentials;
    bool remoteDns = true;                 // false: the target name is resolved here and an address goes to the proxy
    std::vector<std::string> directHosts;  // ParseDirectRules
};

struct ConnectOptions {
    std::chrono::steady_clock::time_point deadline;
    std::function<bool()> cancelled;
    bool restoreBlocking = true;     // false leaves the fd non-blocking
    bool requireEntitlement = true;  // SSH's own proxy settings predate pro.proxy and pass false
    bool honourDirectRules = true;
};

struct ConnectResult {
    int fd = -1;           // the caller owns it on Ok
    Outcome outcome = Outcome::ProxyUnreachable;
    uint8_t detail = 0;    // SOCKS5 REP / method byte, for diagnostics
    int httpStatus = 0;
    int64_t proxyMs = -1;  // the TCP connect to the proxy (到代理), -1 when there was none
    bool direct = false;   // a 直连 rule matched: fd goes straight to the target
};

// A connected TCP fd to targetHost:targetPort through the endpoint, everything within options.deadline. With
// remoteDns off the target's addresses are tried in turn (up to four) while the proxy says that one is unreachable.
void Connect(const Endpoint& endpoint, const std::string& targetHost, uint16_t targetPort,
    const ConnectOptions& options, ConnectResult* result);

// SOCKS5 only: connects and logs in without a command (the profile test, before UDP ASSOCIATE). HTTP has no login
// without a CONNECT: the TCP connect alone is checked. https: SchemeUnsupported.
void Login(const Endpoint& endpoint, const ConnectOptions& options, ConnectResult* result);

} // namespace remotedesk::proxy
