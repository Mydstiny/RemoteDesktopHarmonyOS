#include "rustdesk/rustdesk_transport_endpoint.h"
#include <cassert>
#include <iostream>
#include <vector>

int main() {
    using namespace remotedesk::rustdesk_transport;
    std::string endpoint = "WSS://RELAY.example/Ws/ID";
    int port = 21116;
    assert(NormalizeEndpoint(endpoint, port, false));
    assert(endpoint == "wss://relay.example:443/Ws/ID" && port == 443);
    endpoint = "ws://[2001:db8::1]:21119/Relay";
    assert(NormalizeRelayOverride(endpoint, port));
    assert(endpoint == "ws://[2001:db8::1]:21119/Relay" && port == 21119);
    endpoint = "hbbr.example:21127"; port = 21117;
    assert(NormalizeRelayOverride(endpoint, port));
    assert(endpoint == "hbbr.example:21127" && port == 21127);
    endpoint = "[2001:db8::1]"; port = 21118;
    assert(NormalizeEndpoint(endpoint, port, true));
    assert(endpoint == "2001:db8::1" && port == 21118);
    endpoint = "wss://relay.example/";
    assert(!NormalizeEndpoint(endpoint, port, true));
    endpoint = "ws://relay.example/" + std::string(600, 'p');
    assert(NormalizeEndpoint(endpoint, port, false) && endpoint.size() > 512);
    endpoint = "wss://relay.example/" + std::string(2048, 'p');
    assert(!NormalizeEndpoint(endpoint, port, false));
    const std::vector<std::string> invalid = { "wss://u:p@relay.example/ws", "wss://relay.example/ws?token=secret",
        "wss://relay.example/ws#x", "wss://relay.example/a b", "wss://relay.example/%zz",
        "wss://relay.example:0/", "https://relay.example/ws", "wss://[fe80::1%en0]/ws" };
    for (auto value : invalid) { assert(!NormalizeEndpoint(value, port, false)); }
    std::cout << "15 RustDesk NAPI endpoint boundary cases PASS\n";
}
