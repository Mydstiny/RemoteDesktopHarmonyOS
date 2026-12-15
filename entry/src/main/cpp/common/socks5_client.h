#pragma once

// SOCKS5 client (RFC 1928, RFC 1929): the one implementation of the wire format. Handshake runs the exchange on a socket
// (the fd overload) or on any proxy::Channel; proxy_transport.h puts it together with HTTP CONNECT behind one entry
// point (NET-15). SSH's two proxy paths still call the builders and parsers with their own socket I/O and error codes.
// CONNECT and UDP ASSOCIATE, no-auth and username/password are implemented.

#include "common/proxy_channel.h"

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace remotedesk::socks5 {

// Version 5 greeting offering no-auth, and username/password as well when the caller has credentials.
std::vector<uint8_t> BuildGreeting(bool offerUserPass);

enum class Method {
    NoAuth,       // continue with the request
    UserPass,     // send BuildUserPassAuth
    Rejected,     // 0xFF, or a method the greeting did not offer
    NotSocks5,    // the reply is not version 5
};
Method ParseMethodReply(const uint8_t reply[2], bool offeredUserPass);

// RFC 1929 sub-negotiation. False when either field is longer than 255 bytes. The buffer holds the password: the
// caller wipes it.
bool BuildUserPassAuth(const std::string& username, const std::string& password, std::vector<uint8_t>& out);
bool UserPassAccepted(const uint8_t reply[2]);

// CONNECT to host:port: an IPv4 or IPv6 literal goes as an address (a bracketed one such as "[::1]" too), anything
// else as a domain name (1–255 bytes).
bool BuildConnect(const std::string& host, uint16_t port, std::vector<uint8_t>& out);

enum class ReplyHead {
    Succeeded,
    Failed,           // REP is not 0; read it from head[1]
    BadAddressType,
    NotSocks5,
};
ReplyHead ParseReplyHead(const uint8_t head[4]);
// Bytes that follow the 4-byte head for a valid address type, port included: IPv4 6, IPv6 18. A domain name has a
// length byte first; DomainTailSize gives what follows it.
size_t BoundAddressTailSize(uint8_t addressType);
size_t DomainTailSize(uint8_t domainLength);

// The header in front of every relayed UDP datagram (RFC 1928 7): RSV, FRAG 0, then the destination as in BuildConnect.
// False when the host fits neither an address nor a domain name.
bool BuildUdpHeader(const std::string& host, uint16_t port, std::vector<uint8_t>& out);
// Where the payload of a datagram from the relay starts. False for anything that is not a whole unfragmented datagram
// (this client never fragments and drops a FRAG other than 0). `port` gets the sender's port.
bool ParseUdpDatagram(const uint8_t* data, size_t size, size_t* payloadOffset, uint16_t* port);
// Verify the sender against the header already used for this association's target.
bool ParseUdpReplyForTarget(const uint8_t* data, size_t size, const std::vector<uint8_t>& targetHeader,
    size_t* payloadOffset);

enum class Outcome {
    Ok,
    Timeout,            // the deadline passed before the handshake finished
    ProtocolError,      // not a SOCKS5 server, a malformed reply, or the proxy closed the connection
    AuthRequired,       // the proxy wants a username and password and none were given
    AuthFailed,         // the proxy refused the username or password
    MethodUnsupported,  // the proxy accepts none of the offered methods
    Denied,             // REP 0x02: not allowed by the proxy's rules
    TargetUnreachable,  // REP 0x01, 0x03, 0x04, 0x06
    TargetRefused,      // REP 0x05
    CommandUnsupported, // REP 0x07, 0x08
    InvalidRequest,     // the host or a credential does not fit the protocol; nothing was sent
    Cancelled,          // the caller's cancellation token fired
};

// Where a handshake stopped, for callers whose own error codes depend on it (SSH keeps its historic mapping).
enum class Step : uint8_t {
    None,
    SendGreeting,
    ReadMethod,
    SendAuth,
    ReadAuth,
    SendCommand,
    ReadReplyHead,
    ReadReplyTail,   // the bound address after a successful head
};

struct Trace {
    Step step = Step::None;
    bool io = false;                       // the step failed on the channel, not on what the proxy said
    proxy::Io ioResult = proxy::Io::Done;  // when io: how
    uint8_t reply = 0;                     // REP, or the method byte, the outcome came from; 0 when there is none
};

struct Request {
    std::string host;      // the target exactly as it goes to the proxy
    uint16_t port = 0;
    std::string username;  // '' with an empty password: no authentication
    std::string password;
    bool connect = true;   // false: stop after the method and authentication exchange (the profile test, UdpAssociate)
};

// The whole handshake on a connected blocking or non-blocking TCP fd, bounded by deadline. The fd is left as it was
// and stays open on every outcome; the caller closes it. `reply`, when given, gets the byte the outcome came from
// (REP, or the method byte), 0 when there is none; it is only for diagnostics.
Outcome Handshake(int fd, const Request& request, std::chrono::steady_clock::time_point deadline,
    uint8_t* reply = nullptr);
// The same exchange on any channel; `trace`, when given, says where it stopped. A username with an empty password logs
// in with an empty PASSWD (PLEN 0); the caller decides whether an empty password is allowed at all.
Outcome Handshake(proxy::Channel& channel, const Request& request, Trace* trace = nullptr);

// BND.ADDR and BND.PORT of a successful reply; the host is an address or the domain name as received.
struct BoundAddress {
    std::string host;
    uint16_t port = 0;
};

// UDP ASSOCIATE on an fd whose Handshake with connect=false succeeded: where datagrams to the relay go. The association
// lasts as long as this connection, so the caller keeps the fd open. DST is the unspecified address of the control
// connection's family, 0.0.0.0:0 or [::]:0 — the sending address behind a NAT is not known, and a proxy reached over
// IPv6 may refuse an IPv4 DST.
Outcome UdpAssociate(int fd, std::chrono::steady_clock::time_point deadline, BoundAddress* bound,
    uint8_t* reply = nullptr);
Outcome UdpAssociate(proxy::Channel& channel, bool ipv6, BoundAddress* bound, uint8_t* reply = nullptr);

} // namespace remotedesk::socks5
