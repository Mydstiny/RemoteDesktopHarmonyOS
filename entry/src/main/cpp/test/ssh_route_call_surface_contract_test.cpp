#include "test_runner.h"

#include <algorithm>
#include <fstream>
#include <iterator>
#include <regex>
#include <string>
#include <unordered_set>
#include <vector>

#ifndef REMOTEDESK_NATIVE_SOURCE_DIR
#error "REMOTEDESK_NATIVE_SOURCE_DIR is required for production call-surface tests"
#endif

namespace {

std::string readProductionAdapter() {
    const std::string path =
        std::string(REMOTEDESK_NATIVE_SOURCE_DIR) + "/ssh/ssh_adapter.cpp";
    std::ifstream input(path, std::ios::binary);
    return std::string(
        std::istreambuf_iterator<char>(input),
        std::istreambuf_iterator<char>());
}

std::string readProductionLibssh2SessionPolicy() {
    const std::string path =
        std::string(REMOTEDESK_NATIVE_SOURCE_DIR) +
        "/ssh/ssh_libssh2_session.h";
    std::ifstream input(path, std::ios::binary);
    return std::string(
        std::istreambuf_iterator<char>(input),
        std::istreambuf_iterator<char>());
}

std::string readProductionLibssh2SessionReaper() {
    const std::string path =
        std::string(REMOTEDESK_NATIVE_SOURCE_DIR) +
        "/ssh/ssh_libssh2_session.cpp";
    std::ifstream input(path, std::ios::binary);
    return std::string(
        std::istreambuf_iterator<char>(input),
        std::istreambuf_iterator<char>());
}

std::string readProductionKeyTool() {
    const std::string path =
        std::string(REMOTEDESK_NATIVE_SOURCE_DIR) + "/ssh/ssh_key_tool.cpp";
    std::ifstream input(path, std::ios::binary);
    return std::string(
        std::istreambuf_iterator<char>(input),
        std::istreambuf_iterator<char>());
}

std::string stripCommentsAndLiterals(const std::string& source) {
    enum class State { Code, LineComment, BlockComment, String, Character };
    State state = State::Code;
    std::string code(source.size(), ' ');
    for (std::size_t index = 0; index < source.size(); ++index) {
        const char current = source[index];
        const char next = index + 1 < source.size() ? source[index + 1] : '\0';
        if (current == '\n') { code[index] = '\n'; }
        switch (state) {
            case State::Code:
                if (current == '/' && next == '/') {
                    state = State::LineComment;
                    ++index;
                } else if (current == '/' && next == '*') {
                    state = State::BlockComment;
                    ++index;
                } else if (current == '"') {
                    state = State::String;
                } else if (current == '\'') {
                    state = State::Character;
                } else {
                    code[index] = current;
                }
                break;
            case State::LineComment:
                if (current == '\n') { state = State::Code; }
                break;
            case State::BlockComment:
                if (current == '*' && next == '/') {
                    ++index;
                    state = State::Code;
                }
                break;
            case State::String:
            case State::Character: {
                const State quotedState = state;
                if (current == '\\' && index + 1 < source.size()) {
                    ++index;
                } else if ((quotedState == State::String && current == '"') ||
                           (quotedState == State::Character && current == '\'')) {
                    state = State::Code;
                }
                break;
            }
        }
    }
    return code;
}

std::vector<std::size_t> callPositions(
    const std::string& code, const std::string& token) {
    std::vector<std::size_t> positions;
    std::size_t position = 0;
    while ((position = code.find(token, position)) != std::string::npos) {
        positions.push_back(position);
        position += token.size();
    }
    return positions;
}

std::string enclosingAdapterMethod(
    const std::string& code, std::size_t position) {
    constexpr const char* kMarker = "SshAdapter::";
    std::size_t searchFrom = position;
    while (true) {
        const std::size_t marker = code.rfind(kMarker, searchFrom);
        if (marker == std::string::npos) { return {}; }
        const std::size_t nameStart =
            marker + std::char_traits<char>::length(kMarker);
        std::size_t nameEnd = nameStart;
        while (nameEnd < code.size() &&
               ((code[nameEnd] >= 'a' && code[nameEnd] <= 'z') ||
                (code[nameEnd] >= 'A' && code[nameEnd] <= 'Z') ||
                (code[nameEnd] >= '0' && code[nameEnd] <= '9') ||
                code[nameEnd] == '_')) {
            ++nameEnd;
        }
        std::size_t openParen = nameEnd;
        while (openParen < code.size() &&
               (code[openParen] == ' ' || code[openParen] == '\t' ||
                code[openParen] == '\n' || code[openParen] == '\r')) {
            ++openParen;
        }
        if (nameEnd > nameStart && openParen < position &&
            code[openParen] == '(') {
            return code.substr(nameStart, nameEnd - nameStart);
        }
        if (marker == 0) { return {}; }
        searchFrom = marker - 1;
    }
}

bool nearbyBefore(
    const std::string& code, std::size_t position, std::size_t window,
    const std::vector<std::string>& markers) {
    const std::size_t begin = position > window ? position - window : 0;
    const std::string context = code.substr(begin, position - begin);
    return std::any_of(markers.begin(), markers.end(), [&](const std::string& marker) {
        return context.find(marker) != std::string::npos;
    });
}

bool nearbyAfter(
    const std::string& code, std::size_t position, std::size_t window,
    const std::string& marker) {
    return code.substr(position, std::min(window, code.size() - position))
        .find(marker) != std::string::npos;
}

bool everyCallIsIn(
    const std::string& code, const std::vector<std::size_t>& positions,
    const std::unordered_set<std::string>& methods) {
    return std::all_of(positions.begin(), positions.end(), [&](std::size_t position) {
        return methods.find(enclosingAdapterMethod(code, position)) != methods.end();
    });
}

} // namespace

RDP_TEST_CASE(ssh_production_call_surface_fences_handshake_and_kbi) {
    const std::string code = stripCommentsAndLiterals(readProductionAdapter());
    RDP_ASSERT(!code.empty());

    const auto handshakes = callPositions(code, "libssh2_session_handshake(");
    RDP_ASSERT(handshakes.size() == 1);
    RDP_ASSERT(everyCallIsIn(
        code, handshakes, {"handshakeSessionOnRoute"}));
    RDP_ASSERT(std::all_of(handshakes.begin(), handshakes.end(), [&](std::size_t position) {
        return nearbyBefore(code, position, 700, {"admitRouteWrite("});
    }));
    const auto guardedHandshakeCalls = callPositions(
        code, "handshakeSessionOnRoute(");
    RDP_ASSERT(guardedHandshakeCalls.size() == 3);
    RDP_ASSERT(std::count_if(
        guardedHandshakeCalls.begin(), guardedHandshakeCalls.end(),
        [&](std::size_t position) {
            return enclosingAdapterMethod(code, position) ==
                "connectThroughSshJump";
        }) == 1);
    RDP_ASSERT(std::count_if(
        guardedHandshakeCalls.begin(), guardedHandshakeCalls.end(),
        [&](std::size_t position) {
            return enclosingAdapterMethod(code, position) == "sshHandshake";
        }) == 1);

    const auto interactive = callPositions(
        code, "libssh2_userauth_keyboard_interactive(");
    RDP_ASSERT(interactive.size() == 2);
    RDP_ASSERT(everyCallIsIn(
        code, interactive,
        {"connectThroughSshJump", "authenticateKeyboardInteractive"}));
    RDP_ASSERT(std::all_of(
        interactive.begin(), interactive.end(), [&](std::size_t position) {
            return nearbyBefore(
                       code, position, 900,
                       {"beginKeyboardInteractiveCallAdmission("}) &&
                nearbyAfter(
                       code, position, 500, "authRouteAdmission_.endCall(");
        }));
}

RDP_TEST_CASE(ssh_production_call_surface_fences_window_adjust_reads) {
    const std::string code = stripCommentsAndLiterals(readProductionAdapter());
    struct ReadContract {
        const char* method;
        const char* operation;
        const char* gate;
        const char* capturedRoute = nullptr;
        bool seen = false;
    };
    std::vector<ReadContract> contracts{
        {"pumpLocalForwardConnectionLocked", "libssh2_channel_read", "admitConnectedRouteRead"},
        {"sshJumpRelayLoop", "libssh2_channel_read", "admitRouteWrite", "connectNetworkSnapshot_"},
        {"drainShellOutputOnReactor", "libssh2_channel_read", "admitConnectedRouteRead"},
        {"executeChannelRequest", "libssh2_channel_read", "admitRouteWrite", "routeSnapshot"},
        {"executeChannelRequest", "libssh2_channel_read_stderr", "admitRouteWrite", "routeSnapshot"},
        {"readData", "libssh2_channel_read", "admitConnectedRouteRead"},
        {"readerLoop", "libssh2_channel_read", "admitConnectedRouteRead"},
        // Opt-in agent forwarding (613205dd6b) reads its channels on the reactor under the same gate.
        {"serviceAgentForwardingOnReactor", "libssh2_channel_read", "admitConnectedRouteRead"},
        {"pumpHeldTransportLocked", "libssh2_channel_read_stderr", "admitConnectedRouteRead"},
        // Listings are read by the bounded scanner (8f182393bb); streamed SFTP reads have their own loop (5309b23b23).
        {"listRemoteDirBounded", "libssh2_sftp_readdir_ex", "admitConnectedRouteWrite"},
        {"readSftpStreamLocked", "libssh2_sftp_read", "admitConnectedRouteWrite"},
        {"readRemoteFile", "libssh2_sftp_read", "admitConnectedRouteWrite"},
        {"readRemoteFileChunk", "libssh2_sftp_read", "admitConnectedRouteWrite"},
    };
    const std::regex readCall(
        R"(\b(libssh2_(?:channel_(?:read(?:_stderr|_ex)?|receive_window_adjust(?:2)?)|sftp_(?:read|readdir(?:_ex)?)))\s*\()");
    for (auto read = std::sregex_iterator(code.begin(), code.end(), readCall);
         read != std::sregex_iterator{}; ++read) {
        const auto position = static_cast<std::size_t>(read->position(1));
        const auto method = enclosingAdapterMethod(code, position);
        const auto operation = (*read)[1].str();
        const auto contract = std::find_if(contracts.begin(), contracts.end(), [&](const ReadContract& entry) {
            return method == entry.method && operation == entry.operation;
        });
        RDP_ASSERT(contract != contracts.end() && !contract->seen);

        // Match the read's own guarded lambda. A gate in a nearby branch can
        // belong to another operation and cannot establish route admission.
        std::string gate = std::string(R"(\bif\s*\(\s*!\s*)") + contract->gate + R"(\s*\(\s*)";
        if (contract->capturedRoute != nullptr) {
            gate += std::string(contract->capturedRoute) + R"(\s*,\s*)";
        }
        gate += R"(\[\s*&\s*\]\s*\(\s*\)\s*\{\s*\w+\s*=\s*$)";
        constexpr std::size_t prefixLimit = 200U;
        const auto prefixStart = position > prefixLimit ? position - prefixLimit : 0U;
        const auto prefix = code.substr(prefixStart, position - prefixStart);
        RDP_ASSERT(std::regex_search(prefix, std::regex(gate)));
        contract->seen = true;
    }
    RDP_ASSERT(std::all_of(contracts.begin(), contracts.end(), [](const ReadContract& entry) {
        return entry.seen;
    }));
}

RDP_TEST_CASE(ssh_production_call_surface_routes_teardown_through_retirement) {
    const std::string code = stripCommentsAndLiterals(readProductionAdapter());

    const auto disconnects =
        callPositions(code, "libssh2_session_disconnect(");
    RDP_ASSERT(disconnects.size() == 1);
    RDP_ASSERT(everyCallIsIn(code, disconnects, {"teardownSessionHandlesLocked"}));
    RDP_ASSERT(nearbyBefore(
        code, disconnects.front(), 500,
        {"runTransportTeardownPrimitiveLocked("}));

    const auto immediateSessionFrees = callPositions(
        code, "sshFreeTrackedLibssh2Session(");
    RDP_ASSERT(immediateSessionFrees.size() == 1);
    RDP_ASSERT(everyCallIsIn(
        code, immediateSessionFrees,
        {"teardownSessionHandlesLocked"}));
    const auto sessionRetires = callPositions(
        code, "sshRetireTrackedLibssh2Session(");
    RDP_ASSERT(sessionRetires.size() == 2);
    RDP_ASSERT(everyCallIsIn(
        code, sessionRetires,
        {"teardownSessionHandlesLocked", "stopSshJumpRelay"}));
    std::vector<std::size_t> sessionReleases = immediateSessionFrees;
    sessionReleases.insert(
        sessionReleases.end(), sessionRetires.begin(), sessionRetires.end());
    RDP_ASSERT(std::all_of(
        sessionReleases.begin(), sessionReleases.end(), [&](std::size_t position) {
            return nearbyBefore(
                code, position, 1600,
                {"runTransportTeardownPrimitiveLocked(", "shutdown("});
        }));

    const auto channelFrees = callPositions(code, "libssh2_channel_free(");
    // Two of them free agent-forwarding channels in teardownAgentForwardingLocked (613205dd6b).
    RDP_ASSERT(channelFrees.size() == 9);
    RDP_ASSERT(std::count_if(
        channelFrees.begin(), channelFrees.end(), [&](std::size_t position) {
            return enclosingAdapterMethod(code, position) == "teardownAgentForwardingLocked";
        }) == 2);
    RDP_ASSERT(std::all_of(
        channelFrees.begin(), channelFrees.end(), [&](std::size_t position) {
            return nearbyBefore(
                code, position, 1600,
                {"admitConnectedRouteWrite(",
                 "runTransportTeardownPrimitiveLocked(",
                 "admitRouteWrite(", "shutdown("});
        }));

    const std::size_t handshakeStart = code.find("int SshAdapter::sshHandshake(");
    const std::size_t handshakeEnd = code.find(
        "int SshAdapter::authenticatePassword(", handshakeStart);
    RDP_ASSERT(handshakeStart != std::string::npos);
    RDP_ASSERT(handshakeEnd != std::string::npos);
    RDP_ASSERT(code.substr(handshakeStart, handshakeEnd - handshakeStart)
        .find("sshFreeTrackedLibssh2Session(") == std::string::npos);
}

RDP_TEST_CASE(ssh_production_call_surface_owns_kbi_secret_release) {
    const std::string code = stripCommentsAndLiterals(readProductionAdapter());
    const std::string allocator = stripCommentsAndLiterals(
        readProductionLibssh2SessionPolicy());
    const std::string keyTool = stripCommentsAndLiterals(readProductionKeyTool());
    RDP_ASSERT(callPositions(code, "libssh2_session_init(").empty());
    RDP_ASSERT(callPositions(code, "libssh2_session_init_ex(").empty());
    RDP_ASSERT(callPositions(code, "libssh2_session_free(").empty());
    RDP_ASSERT(callPositions(keyTool, "libssh2_session_init(").empty());
    RDP_ASSERT(callPositions(keyTool, "libssh2_session_init_ex(").empty());
    RDP_ASSERT(callPositions(keyTool, "libssh2_session_free(").empty());
    const auto extendedInit = callPositions(
        allocator, "libssh2_session_init_ex(");
    RDP_ASSERT(extendedInit.size() == 1);
    RDP_ASSERT(nearbyBefore(
        allocator, extendedInit.front(), 500,
        {"sshCreateTrackedLibssh2Session("}));
    RDP_ASSERT(nearbyAfter(
        allocator, extendedInit.front(), 300, "sshLibssh2TrackedFree"));
    const auto wrappedFree = callPositions(
        allocator, "libssh2_session_free(");
    RDP_ASSERT(wrappedFree.size() == 1);
    RDP_ASSERT(nearbyBefore(
        allocator, wrappedFree.front(), 400,
        {"sshFreeTrackedLibssh2Session("}));
    const auto retiredIoCallbacks = callPositions(
        allocator, "libssh2_session_callback_set2(");
    RDP_ASSERT(retiredIoCallbacks.size() == 2);
    RDP_ASSERT(std::all_of(
        retiredIoCallbacks.begin(), retiredIoCallbacks.end(),
        [&](std::size_t position) {
            return nearbyBefore(
                allocator, position, 900,
                {"sshQuarantineTrackedLibssh2SessionWithScheduling("});
        }));
    RDP_ASSERT(callPositions(
        allocator, "sshAllocateTrackedSensitive(").size() == 2);
    RDP_ASSERT(callPositions(
        code, "sshCreateTrackedLibssh2Session(").size() == 2);
    RDP_ASSERT(callPositions(
        keyTool, "sshCreateTrackedLibssh2Session(").size() == 4);
    RDP_ASSERT(callPositions(
        code, "sshFreeTrackedLibssh2Session(").size() == 1);
    RDP_ASSERT(callPositions(
        code, "sshRetireTrackedLibssh2Session(").size() == 2);
    RDP_ASSERT(callPositions(
        keyTool, "sshFreeTrackedLibssh2Session(").empty());
    RDP_ASSERT(callPositions(
        keyTool, "sshRetireTrackedLibssh2Session(").size() == 12);
    RDP_ASSERT(callPositions(code, "sshAllocateTrackedSensitive(").empty());
    RDP_ASSERT(callPositions(keyTool, "sshAllocateTrackedSensitive(").empty());
    RDP_ASSERT(callPositions(
        code, "sshAllocateLibssh2CallbackSensitive(").size() == 1);
    RDP_ASSERT(callPositions(
        keyTool, "sshAllocateLibssh2CallbackSensitive(").size() == 1);
    RDP_ASSERT(callPositions(
        code, "sshSetLibssh2ApplicationContext(").empty());
    RDP_ASSERT(callPositions(
        keyTool, "sshSetLibssh2ApplicationContext(").empty());
    RDP_ASSERT(callPositions(
        code, "SshLibssh2ApplicationContextBinding applicationBinding(").size() == 2);
    RDP_ASSERT(callPositions(
        keyTool, "SshLibssh2ApplicationContextBinding applicationBinding(").size() == 1);
    RDP_ASSERT(callPositions(
        code, "SshSensitiveStringCollectionGuard<").size() == 1);
}

RDP_TEST_CASE(ssh_production_deferred_reaper_is_joinable_and_bounded) {
    const std::string code = stripCommentsAndLiterals(
        readProductionLibssh2SessionReaper());
    RDP_ASSERT(!code.empty());
    RDP_ASSERT(code.find(".detach(") == std::string::npos);
    RDP_ASSERT(callPositions(code, ".join(").size() == 1);
    RDP_ASSERT(code.find("kDeferredReaperAttemptLimit = 8") !=
        std::string::npos);
    RDP_ASSERT(code.find(
        "attempt < kDeferredReaperAttemptLimit") != std::string::npos);
    RDP_ASSERT(callPositions(
        code, "sshReapDeferredTrackedLibssh2SessionsPass(false)").size() == 3);
}
