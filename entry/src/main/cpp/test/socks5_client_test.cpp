#include "test_runner.h"
#include "common/socks5_client.h"

#include <sys/socket.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <string>
#include <thread>
#include <vector>

namespace {

using remotedesk::socks5::Outcome;
using Bytes = std::vector<uint8_t>;

// One exchange of the scripted proxy: read exactly `expect`, then write `reply` (empty: write nothing).
struct Step {
    Bytes expect;
    Bytes reply;
};

// A scripted SOCKS5 proxy on one end of a socketpair. `matched` is false when the client sent other bytes than a
// step expected; the proxy then stops answering and closes its end.
class ScriptedProxy {
public:
    explicit ScriptedProxy(std::vector<Step> steps, bool closeAfter = true) {
        int fds[2] = {-1, -1};
        ready_ = ::socketpair(AF_UNIX, SOCK_STREAM, 0, fds) == 0;
        client_ = fds[0];
        server_ = fds[1];
        thread_ = std::thread([this, steps = std::move(steps), closeAfter]() {
            for (const Step& step : steps) {
                Bytes got(step.expect.size());
                size_t received = 0;
                while (received < got.size()) {
                    const ssize_t count = ::recv(server_, got.data() + received, got.size() - received, 0);
                    if (count <= 0) break;
                    received += static_cast<size_t>(count);
                }
                if (received != got.size() || got != step.expect) {
                    matched_ = false;
                    break;
                }
                if (!step.reply.empty()) (void)::send(server_, step.reply.data(), step.reply.size(), 0);
            }
            if (closeAfter) ::shutdown(server_, SHUT_RDWR);
            else stayed_ = true;
        });
    }
    ~ScriptedProxy() {
        if (client_ >= 0) ::shutdown(client_, SHUT_RDWR);
        if (thread_.joinable()) thread_.join();
        if (client_ >= 0) ::close(client_);
        if (server_ >= 0) ::close(server_);
    }
    bool ready() const { return ready_; }
    int fd() const { return client_; }
    bool matched() {
        if (thread_.joinable() && !stayed_) thread_.join();
        return matched_;
    }

private:
    bool ready_ = false;
    int client_ = -1;
    int server_ = -1;
    std::atomic<bool> matched_{true};
    std::atomic<bool> stayed_{false};
    std::thread thread_;
};

std::chrono::steady_clock::time_point Soon(int ms = 2000) {
    return std::chrono::steady_clock::now() + std::chrono::milliseconds(ms);
}

remotedesk::socks5::Request Target(const std::string& host, uint16_t port) {
    remotedesk::socks5::Request request;
    request.host = host;
    request.port = port;
    return request;
}

const Bytes kGreetingNoAuth = {0x05, 0x01, 0x00};
const Bytes kGreetingUserPass = {0x05, 0x02, 0x00, 0x02};
const Bytes kConnectIpv4 = {0x05, 0x01, 0x00, 0x01, 192, 168, 31, 186, 0x08, 0xAE};
const Bytes kBoundIpv4 = {0x05, 0x00, 0x00, 0x01, 10, 0, 0, 1, 0x30, 0x39};

Outcome RunConnectReply(uint8_t rep) {
    ScriptedProxy proxy({{kGreetingNoAuth, {0x05, 0x00}},
        {kConnectIpv4, {0x05, rep, 0x00, 0x01, 0, 0, 0, 0, 0, 0}}});
    RDP_ASSERT(proxy.ready());
    return remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon());
}

} // namespace

RDP_TEST_CASE(socks5_builds_greetings_auth_and_three_address_types) {
    RDP_ASSERT(remotedesk::socks5::BuildGreeting(false) == kGreetingNoAuth);
    RDP_ASSERT(remotedesk::socks5::BuildGreeting(true) == kGreetingUserPass);

    Bytes auth;
    RDP_ASSERT(remotedesk::socks5::BuildUserPassAuth("lab", "pw", auth));
    RDP_ASSERT(auth == (Bytes{0x01, 3, 'l', 'a', 'b', 2, 'p', 'w'}));
    RDP_ASSERT(!remotedesk::socks5::BuildUserPassAuth(std::string(256, 'u'), "pw", auth));
    RDP_ASSERT(!remotedesk::socks5::BuildUserPassAuth("lab", std::string(256, 'p'), auth));

    Bytes request;
    RDP_ASSERT(remotedesk::socks5::BuildConnect("192.168.31.186", 2222, request));
    RDP_ASSERT(request == kConnectIpv4);
    RDP_ASSERT(remotedesk::socks5::BuildConnect("2001:db8::20", 22, request));
    RDP_ASSERT(request.size() == 4 + 16 + 2 && request[3] == 0x04 && request[4] == 0x20 && request[5] == 0x01);
    RDP_ASSERT(request[18] == 0x00 && request[19] == 0x20 && request[20] == 0x00 && request[21] == 22);
    RDP_ASSERT(remotedesk::socks5::BuildConnect("mac.lan", 3389, request));
    RDP_ASSERT(request == (Bytes{0x05, 0x01, 0x00, 0x03, 7, 'm', 'a', 'c', '.', 'l', 'a', 'n', 0x0D, 0x3D}));
    RDP_ASSERT(remotedesk::socks5::BuildConnect(std::string(255, 'a'), 1, request));
    RDP_ASSERT(!remotedesk::socks5::BuildConnect(std::string(256, 'a'), 1, request));
    RDP_ASSERT(!remotedesk::socks5::BuildConnect("", 1, request));
}

RDP_TEST_CASE(socks5_parses_method_and_reply_heads) {
    using remotedesk::socks5::Method;
    using remotedesk::socks5::ReplyHead;
    const uint8_t noAuth[2] = {0x05, 0x00};
    const uint8_t userPass[2] = {0x05, 0x02};
    const uint8_t rejected[2] = {0x05, 0xFF};
    const uint8_t gssapi[2] = {0x05, 0x01};
    const uint8_t notSocks[2] = {0x04, 0x00};
    RDP_ASSERT(remotedesk::socks5::ParseMethodReply(noAuth, false) == Method::NoAuth);
    RDP_ASSERT(remotedesk::socks5::ParseMethodReply(userPass, true) == Method::UserPass);
    RDP_ASSERT(remotedesk::socks5::ParseMethodReply(userPass, false) == Method::Rejected);
    RDP_ASSERT(remotedesk::socks5::ParseMethodReply(rejected, true) == Method::Rejected);
    RDP_ASSERT(remotedesk::socks5::ParseMethodReply(gssapi, true) == Method::Rejected);
    RDP_ASSERT(remotedesk::socks5::ParseMethodReply(notSocks, false) == Method::NotSocks5);

    const uint8_t accepted[2] = {0x01, 0x00};
    const uint8_t refused[2] = {0x01, 0x01};
    RDP_ASSERT(remotedesk::socks5::UserPassAccepted(accepted));
    RDP_ASSERT(!remotedesk::socks5::UserPassAccepted(refused));

    const uint8_t ok4[4] = {0x05, 0x00, 0x00, 0x01};
    const uint8_t ok6[4] = {0x05, 0x00, 0x00, 0x04};
    const uint8_t okName[4] = {0x05, 0x00, 0x00, 0x03};
    const uint8_t denied[4] = {0x05, 0x02, 0x00, 0x09};
    const uint8_t badType[4] = {0x05, 0x00, 0x00, 0x09};
    const uint8_t wrongVersion[4] = {0x04, 0x00, 0x00, 0x01};
    RDP_ASSERT(remotedesk::socks5::ParseReplyHead(ok4) == ReplyHead::Succeeded);
    RDP_ASSERT(remotedesk::socks5::ParseReplyHead(ok6) == ReplyHead::Succeeded);
    RDP_ASSERT(remotedesk::socks5::ParseReplyHead(okName) == ReplyHead::Succeeded);
    RDP_ASSERT(remotedesk::socks5::ParseReplyHead(denied) == ReplyHead::Failed);
    RDP_ASSERT(remotedesk::socks5::ParseReplyHead(badType) == ReplyHead::BadAddressType);
    RDP_ASSERT(remotedesk::socks5::ParseReplyHead(wrongVersion) == ReplyHead::NotSocks5);
    RDP_ASSERT(remotedesk::socks5::BoundAddressTailSize(0x01) == 6);
    RDP_ASSERT(remotedesk::socks5::BoundAddressTailSize(0x04) == 18);
    RDP_ASSERT(remotedesk::socks5::DomainTailSize(9) == 11);
}

RDP_TEST_CASE(socks5_handshake_no_auth_ipv4_target) {
    ScriptedProxy proxy({{kGreetingNoAuth, {0x05, 0x00}}, {kConnectIpv4, kBoundIpv4}});
    RDP_ASSERT(proxy.ready());
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) == Outcome::Ok);
    RDP_ASSERT(proxy.matched());
}

RDP_TEST_CASE(socks5_handshake_user_pass_domain_target_and_domain_bound_address) {
    const Bytes connect = {0x05, 0x01, 0x00, 0x03, 7, 'm', 'a', 'c', '.', 'l', 'a', 'n', 0x00, 0x16};
    Bytes bound = {0x05, 0x00, 0x00, 0x03, 5, 'p', 'r', 'o', 'x', 'y', 0x00, 0x50};
    ScriptedProxy proxy({{kGreetingUserPass, {0x05, 0x02}},
        {{0x01, 3, 'l', 'a', 'b', 2, 'p', 'w'}, {0x01, 0x00}}, {connect, bound}});
    RDP_ASSERT(proxy.ready());
    auto request = Target("mac.lan", 22);
    request.username = "lab";
    request.password = "pw";
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), request, Soon()) == Outcome::Ok);
    RDP_ASSERT(proxy.matched());
}

RDP_TEST_CASE(socks5_handshake_credentials_accepted_without_auth_and_ipv6_bound_address) {
    Bytes connect = {0x05, 0x01, 0x00, 0x04, 0x20, 0x01, 0x0D, 0xB8};
    connect.insert(connect.end(), 10, 0x00);
    connect.insert(connect.end(), {0x00, 0x20, 0x0D, 0x3D});
    Bytes bound = {0x05, 0x00, 0x00, 0x04};
    bound.insert(bound.end(), 18, 0x00);
    // The proxy picks no-auth although credentials were offered: no sub-negotiation follows.
    ScriptedProxy proxy({{kGreetingUserPass, {0x05, 0x00}}, {connect, bound}});
    RDP_ASSERT(proxy.ready());
    auto request = Target("2001:db8::20", 3389);
    request.username = "lab";
    request.password = "pw";
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), request, Soon()) == Outcome::Ok);
    RDP_ASSERT(proxy.matched());
}

RDP_TEST_CASE(socks5_handshake_authentication_failures) {
    {
        ScriptedProxy proxy({{kGreetingUserPass, {0x05, 0x02}},
            {{0x01, 3, 'l', 'a', 'b', 3, 'b', 'a', 'd'}, {0x01, 0x01}}});
        auto request = Target("192.168.31.186", 2222);
        request.username = "lab";
        request.password = "bad";
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), request, Soon()) == Outcome::AuthFailed);
        RDP_ASSERT(proxy.matched());
    }
    {
        ScriptedProxy proxy({{kGreetingNoAuth, {0x05, 0xFF}}});
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) ==
            Outcome::AuthRequired);
    }
    {
        ScriptedProxy proxy({{kGreetingNoAuth, {0x05, 0x02}}});
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) ==
            Outcome::AuthRequired);
    }
    {
        ScriptedProxy proxy({{kGreetingUserPass, {0x05, 0xFF}}});
        auto request = Target("192.168.31.186", 2222);
        request.username = "lab";
        request.password = "pw";
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), request, Soon()) == Outcome::MethodUnsupported);
    }
}

RDP_TEST_CASE(socks5_handshake_maps_every_connect_reply) {
    RDP_ASSERT(RunConnectReply(0x01) == Outcome::TargetUnreachable);
    RDP_ASSERT(RunConnectReply(0x02) == Outcome::Denied);
    RDP_ASSERT(RunConnectReply(0x03) == Outcome::TargetUnreachable);
    RDP_ASSERT(RunConnectReply(0x04) == Outcome::TargetUnreachable);
    RDP_ASSERT(RunConnectReply(0x05) == Outcome::TargetRefused);
    RDP_ASSERT(RunConnectReply(0x06) == Outcome::TargetUnreachable);
    RDP_ASSERT(RunConnectReply(0x07) == Outcome::CommandUnsupported);
    RDP_ASSERT(RunConnectReply(0x08) == Outcome::CommandUnsupported);
    RDP_ASSERT(RunConnectReply(0x09) == Outcome::ProtocolError);
}

RDP_TEST_CASE(socks5_handshake_rejects_non_socks_servers_and_closed_connections) {
    {
        ScriptedProxy proxy({{kGreetingNoAuth, {'H', 'T'}}});
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) ==
            Outcome::ProtocolError);
    }
    {
        ScriptedProxy proxy({{kGreetingNoAuth, {}}});
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) ==
            Outcome::ProtocolError);
    }
    {
        // A success head whose bound address is cut short.
        ScriptedProxy proxy({{kGreetingNoAuth, {0x05, 0x00}}, {kConnectIpv4, {0x05, 0x00, 0x00, 0x01, 10, 0}}});
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) ==
            Outcome::ProtocolError);
    }
    {
        ScriptedProxy proxy({{kGreetingNoAuth, {0x05, 0x00}}, {kConnectIpv4, {0x05, 0x00, 0x00, 0x09}}});
        RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon()) ==
            Outcome::ProtocolError);
    }
}

RDP_TEST_CASE(socks5_handshake_times_out_on_a_silent_proxy) {
    ScriptedProxy proxy({{kGreetingNoAuth, {}}}, false);
    RDP_ASSERT(proxy.ready());
    const auto started = std::chrono::steady_clock::now();
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target("192.168.31.186", 2222), Soon(150)) ==
        Outcome::Timeout);
    RDP_ASSERT(std::chrono::steady_clock::now() - started < std::chrono::seconds(2));
}

RDP_TEST_CASE(socks5_profile_test_stops_before_connect) {
    // The proxy closes after authentication; a CONNECT would fail on the closed socket.
    ScriptedProxy proxy({{kGreetingUserPass, {0x05, 0x02}},
        {{0x01, 3, 'l', 'a', 'b', 2, 'p', 'w'}, {0x01, 0x00}}});
    auto request = Target("", 0);
    request.username = "lab";
    request.password = "pw";
    request.connect = false;
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), request, Soon()) == Outcome::Ok);
    RDP_ASSERT(proxy.matched());
}

RDP_TEST_CASE(socks5_handshake_refuses_oversized_fields_before_sending) {
    ScriptedProxy proxy({});
    auto request = Target("192.168.31.186", 2222);
    request.username = std::string(256, 'u');
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), request, Soon()) == Outcome::InvalidRequest);
    RDP_ASSERT(remotedesk::socks5::Handshake(proxy.fd(), Target(std::string(256, 'h'), 1), Soon()) ==
        Outcome::InvalidRequest);
}
