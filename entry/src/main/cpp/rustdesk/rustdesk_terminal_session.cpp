#include "rustdesk/rustdesk_terminal_session.h"

#include "extensions/session_id_counter.h"
#include "rustdesk/rustdesk_channel_ffi.h"
#include "rustdesk/rustdesk_terminal_policy.h"

#include <hilog/log.h>

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#undef LOG_DOMAIN
#define LOG_DOMAIN 0x0005
#undef LOG_TAG
#define LOG_TAG "RdTerminal"

namespace RustDeskTerminalSession {
namespace {

using namespace RustDeskTerminal;

// Nothing the terminal prints, receives or sends, and no password, account or key, is ever logged here: only session
// ids, counts and error codes.

void Wipe(std::string& text) {
    volatile char* raw = text.empty() ? nullptr : &text[0];
    for (size_t i = 0; raw != nullptr && i < text.size(); ++i) {
        raw[i] = 0;
    }
    text.clear();
}

struct Event {
    const char* type = "";
    int32_t a = 0;
    int32_t b = 0;
    int32_t c = 0;
    uint64_t u = 0;
    std::string text;
    std::vector<uint8_t> bytes;
    bool counted = false;
};

struct Session : std::enable_shared_from_this<Session> {
    int32_t id = 0;
    uint64_t connectionId = 0;

    // Open parameters. Secrets are wiped as soon as the open returned.
    std::string serverHost;
    std::string relayHost;
    std::string serverKey;
    std::string token;
    std::string peerId;
    std::string password;
    std::string osUser;
    std::string osPassword;
    int32_t serverPort = 0;
    int32_t relayPort = 0;
    uint32_t flags = 0;
    uint32_t routeKind = 0;
    uint32_t rows = 24;
    uint32_t cols = 80;
    uint32_t pinState = 0;
    uint8_t pinKey[32] = {0};
    bool hasOsLogin = false;

    napi_threadsafe_function tsfn = nullptr;
    std::mutex postMutex;
    bool accepting = true;
    OutputBudget budget;

    std::atomic<uint64_t> handle{0};
    std::atomic<bool> closing{false};
    std::atomic<bool> overflowed{false};
    std::atomic<size_t> notices{0};
    std::thread openThread;
    std::mutex threadMutex;

    ~Session() {
        // The last reference can be the open thread's own (a failed open erases the session from inside it): such a
        // thread cannot join itself and is left to finish on its own.
        if (openThread.joinable()) {
            if (openThread.get_id() == std::this_thread::get_id()) {
                openThread.detach();
            } else {
                openThread.join();
            }
        }
    }

    void WipeSecrets() {
        Wipe(serverKey);
        Wipe(token);
        Wipe(password);
        Wipe(osUser);
        Wipe(osPassword);
        std::memset(pinKey, 0, sizeof(pinKey));
    }
};

struct Holder {
    std::shared_ptr<Session> session;
};

struct SessionRegistry {
    std::mutex mutex;
    std::condition_variable closePending;
    std::map<int32_t, std::shared_ptr<Session>> sessions;
    std::once_flag startCloser;
    std::thread closer;
};

SessionRegistry& Registry() {
    // The process-level closer must outlive all NAPI environments and library callbacks.
    static auto* registry = new SessionRegistry;
    return *registry;
}

std::shared_ptr<Session> Find(int32_t id) {
    auto& registry = Registry();
    std::lock_guard<std::mutex> lock(registry.mutex);
    auto it = registry.sessions.find(id);
    return it == registry.sessions.end() ? nullptr : it->second;
}

void Erase(const std::shared_ptr<Session>& session) {
    auto& registry = Registry();
    std::lock_guard<std::mutex> lock(registry.mutex);
    const auto it = registry.sessions.find(session->id);
    if (it != registry.sessions.end() && it->second == session) {
        registry.sessions.erase(it);
    }
}

bool RequestClose(const std::shared_ptr<Session>& session) {
    auto& registry = Registry();
    {
        std::lock_guard<std::mutex> lock(registry.mutex);
        if (session->closing.exchange(true, std::memory_order_acq_rel)) {
            return false;
        }
#ifdef RUSTDESK_USE_REAL_CORE
        const auto it = registry.sessions.find(session->id);
        if (it != registry.sessions.end() && it->second == session) {
            // Publish all stop signals before the closer can join or forget this session.
            (void)rustdesk_channel_cancel_v1(session->connectionId);
            const uint64_t handle = session->handle.load(std::memory_order_acquire);
            if (handle != 0) {
                (void)rustdesk_terminal_request_stop_v2(handle);
            }
        }
#endif
    }
    registry.closePending.notify_one();
    return true;
}

// ---------------------------------------------------------------------------
// Delivery to the page
// ---------------------------------------------------------------------------

void WipeOutput(void* bytes, size_t size) {
    auto* raw = static_cast<volatile uint8_t*>(bytes);
    for (size_t i = 0; i < size; ++i) { raw[i] = 0; }
}

void Discard(const std::shared_ptr<Session>& session, Event* event) {
    WipeOutput(event->bytes.data(), event->bytes.size());
    if (session && event->counted) {
        session->budget.Release(event->bytes.size());
    }
    delete event;
}

void ReleaseTsfnLocked(Session& session) {
    session.accepting = false;
    if (session.tsfn != nullptr) {
        const auto tsfn = session.tsfn;
        session.tsfn = nullptr;
        napi_release_threadsafe_function(tsfn, napi_tsfn_release);
    }
}

bool Post(const std::shared_ptr<Session>& session, Event* event, bool terminal = false) {
    napi_status status = napi_closing;
    {
        std::lock_guard<std::mutex> lock(session->postMutex);
        if (session->accepting && session->tsfn != nullptr) {
            status = napi_call_threadsafe_function(session->tsfn, event, napi_tsfn_nonblocking);
            if (status == napi_closing) {
                session->accepting = false;
                session->tsfn = nullptr;
            }
            if (terminal) {
                // Publish the last event and stop future posts under the same lock.
                ReleaseTsfnLocked(*session);
            }
        }
    }
    if (status != napi_ok) {
        Discard(session, event);
        if (status == napi_closing) { RequestClose(session); }
        return false;
    }
    return true;
}

void ReleaseTsfn(const std::shared_ptr<Session>& session) {
    std::lock_guard<std::mutex> lock(session->postMutex);
    ReleaseTsfnLocked(*session);
}

void SetInt(napi_env env, napi_value object, const char* key, int64_t value) {
    napi_value item;
    napi_create_int64(env, value, &item);
    napi_set_named_property(env, object, key, item);
}

void SetString(napi_env env, napi_value object, const char* key, const std::string& value) {
    napi_value item;
    napi_create_string_utf8(env, value.c_str(), value.size(), &item);
    napi_set_named_property(env, object, key, item);
}

void SetBool(napi_env env, napi_value object, const char* key, bool value) {
    napi_value item;
    napi_get_boolean(env, value, &item);
    napi_set_named_property(env, object, key, item);
}

void FinalizeHolder(napi_env /*env*/, void* data, void* /*hint*/) {
    const std::unique_ptr<Holder> holder(static_cast<Holder*>(data));
    if (!holder || !holder->session) { return; }
    const auto& session = holder->session;
    {
        std::lock_guard<std::mutex> lock(session->postMutex);
        session->accepting = false;
        session->tsfn = nullptr;
    }
    RequestClose(session);
}

bool SetOutputFields(napi_env env, napi_value object, const std::vector<uint8_t>& bytes) {
    napi_value type = nullptr;
    napi_value buffer = nullptr;
    void* raw = nullptr;
    if (napi_create_string_utf8(env, kEventOutput, NAPI_AUTO_LENGTH, &type) != napi_ok ||
        napi_set_named_property(env, object, "type", type) != napi_ok ||
        napi_create_arraybuffer(env, bytes.size(), &raw, &buffer) != napi_ok || raw == nullptr) {
        return false;
    }
    if (!bytes.empty()) {
        std::memcpy(raw, bytes.data(), bytes.size());
    }
    if (napi_set_named_property(env, object, "data", buffer) != napi_ok) {
        WipeOutput(raw, bytes.size());
        return false;
    }
    return true;
}

void CallJs(napi_env env, napi_value jsCallback, void* context, void* data) {
    Event* event = static_cast<Event*>(data);
    Holder* holder = static_cast<Holder*>(context);
    if (event == nullptr) {
        return;
    }
    const std::shared_ptr<Session> session = holder == nullptr ? nullptr : holder->session;
    if (env == nullptr || jsCallback == nullptr) {
        if (session) { RequestClose(session); }
        Discard(session, event);
        return;
    }
    const std::string_view type = event->type;
    const bool output = type == kEventOutput;
    if (output && session && session->overflowed.load(std::memory_order_acquire)) {
        Discard(session, event);
        return;
    }
    napi_value object = nullptr;
    if (napi_create_object(env, &object) != napi_ok || object == nullptr ||
        (output && !SetOutputFields(env, object, event->bytes))) {
        if (output && session) {
            session->overflowed.store(true, std::memory_order_release);
            RequestClose(session);
        }
        Discard(session, event);
        return;
    }
    if (!output) {
        SetString(env, object, "type", event->type);
    }
    if (type == kEventProgress) {
        SetInt(env, object, "stage", event->a);
    } else if (type == kEventAuth) {
        SetInt(env, object, "challengeId", static_cast<int64_t>(event->u));
        SetInt(env, object, "kind", event->a);
        SetInt(env, object, "attemptsRemaining", event->b);
        SetInt(env, object, "expiresInMs", event->c);
    } else if (type == kEventSecurity) {
        SetBool(env, object, "encrypted", (event->a & 1) != 0);
        SetBool(env, object, "verified", (event->a & 2) != 0);
        SetString(env, object, "identityPk", event->text);
    } else if (type == kEventFailed) {
        SetInt(env, object, "code", event->a);
        SetString(env, object, "name", ErrorName(event->a));
        SetString(env, object, "detail", event->text);
        SetInt(env, object, "retryAfterSeconds", event->b);
    } else if (type == kEventNotice) {
        SetString(env, object, "text", event->text);
    } else if (type == kEventEnded) {
        // An earlier JS delivery can fail after Rust already queued a successful end.
        const bool overflow = event->c != 0 ||
            (session && session->overflowed.load(std::memory_order_acquire));
        SetInt(env, object, "endKind", overflow ? static_cast<int32_t>(kEndedFailed) : event->a);
        SetInt(env, object, "value", overflow ? kEndedValueOverflow : event->b);
        SetBool(env, object, "overflow", overflow);
    }
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    napi_call_function(env, undefined, jsCallback, 1, &object, nullptr);
    Discard(session, event);
}

// ---------------------------------------------------------------------------
// Closing
// ---------------------------------------------------------------------------

#ifdef RUSTDESK_USE_REAL_CORE

/** Runs on a worker thread: waits for an open in flight, closes the handle (joins the terminal's thread). */
void CloseSession(const std::shared_ptr<Session>& session) {
    {
        std::lock_guard<std::mutex> lock(session->threadMutex);
        if (session->openThread.joinable() && session->openThread.get_id() != std::this_thread::get_id()) {
            session->openThread.join();
        }
    }
    const uint64_t handle = session->handle.exchange(0);
    if (handle != 0) {
        (void)rustdesk_terminal_close_v1(handle);
    }
    (void)rustdesk_forget_cancelled_connect_session(session->connectionId);
    Erase(session);
}

void DrainClosures() {
    auto& registry = Registry();
    for (;;) {
        std::shared_ptr<Session> closingSession;
        {
            std::unique_lock<std::mutex> lock(registry.mutex);
            registry.closePending.wait(lock, [&]() {
                const auto it = std::find_if(registry.sessions.begin(), registry.sessions.end(),
                    [](const auto& entry) { return entry.second->closing.load(std::memory_order_acquire); });
                if (it == registry.sessions.end()) { return false; }
                closingSession = it->second;
                return true;
            });
        }
        CloseSession(closingSession);
    }
}

bool PrepareCloser() {
    try {
        auto& registry = Registry();
        std::call_once(registry.startCloser, [&registry]() {
            registry.closer = std::thread(DrainClosures);
        });
        return true;
    } catch (...) {
        return false;
    }
}

// ---------------------------------------------------------------------------
// Callbacks from the library (user data is the Session)
// ---------------------------------------------------------------------------

Session* SessionOf(void* userData) {
    return static_cast<Session*>(userData);
}

void OnProgress(void* userData, uint64_t /*connectionId*/, uint32_t stage) {
    Session* raw = SessionOf(userData);
    if (raw == nullptr) { return; }
    auto* event = new Event();
    event->type = kEventProgress;
    event->a = static_cast<int32_t>(stage);
    Post(raw->shared_from_this(), event);
}

void OnAuthChallenge(void* userData, uint64_t /*connectionId*/, uint64_t challengeId, uint32_t kind,
                     uint32_t attemptsRemaining, uint32_t expiresInMs) {
    Session* raw = SessionOf(userData);
    if (raw == nullptr) { return; }
    auto* event = new Event();
    event->type = kEventAuth;
    event->u = challengeId;
    event->a = static_cast<int32_t>(kind);
    event->b = static_cast<int32_t>(attemptsRemaining);
    event->c = static_cast<int32_t>(std::min<uint32_t>(expiresInMs, 0x7fffffffU));
    Post(raw->shared_from_this(), event);
}

void OnChannelSecurity(void* userData, uint64_t /*connectionId*/, uint32_t flags, const uint8_t* identityPk,
                       uint32_t len) {
    Session* raw = SessionOf(userData);
    if (raw == nullptr) { return; }
    auto* event = new Event();
    event->type = kEventSecurity;
    event->a = static_cast<int32_t>(flags);
    if (identityPk != nullptr && len == 32) {
        char hex[65];
        HexEncode(identityPk, 32, hex);
        event->text = hex;
    }
    Post(raw->shared_from_this(), event);
}

int32_t OnOutput(void* userData, const uint8_t* bytes, uint32_t len) {
    Session* raw = SessionOf(userData);
    if (raw == nullptr || bytes == nullptr) { return -1; }
    const std::shared_ptr<Session> session = raw->shared_from_this();
    size_t offset = 0;
    while (offset < len && !session->closing.load(std::memory_order_acquire)) {
        const size_t take = std::min<size_t>(len - offset, kOutputEventMaxBytes);
        if (!session->budget.TryReserve(take)) {
            break; // Rust keeps the remainder and pauses its reads.
        }
        auto* event = new (std::nothrow) Event();
        try {
            if (event == nullptr) { throw std::bad_alloc(); }
            event->bytes.assign(bytes + offset, bytes + offset + take);
        } catch (const std::bad_alloc&) {
            session->budget.Release(take);
            if (event) { Discard(session, event); }
            session->overflowed.store(true, std::memory_order_release);
            return -1;
        }
        event->type = kEventOutput;
        event->counted = true;
        if (!Post(session, event)) { return -1; }
        offset += take;
    }
    return session->closing.load(std::memory_order_acquire) ? -1 : static_cast<int32_t>(offset);
}

void OnNotice(void* userData, const char* message) {
    Session* raw = SessionOf(userData);
    if (raw == nullptr || message == nullptr) { return; }
    if (raw->notices.fetch_add(1, std::memory_order_acq_rel) >= kMaxNoticesPerSession) { return; }
    auto* event = new Event();
    event->type = kEventNotice;
    event->text.assign(message, strnlen(message, 400));
    Post(raw->shared_from_this(), event);
}

void FinishEnded(const std::shared_ptr<Session>& session, uint32_t kind, int32_t value) {
    auto* event = new (std::nothrow) Event();
    if (event != nullptr) {
        event->type = kEventEnded;
        const bool overflow = session->overflowed.load(std::memory_order_acquire);
        event->a = static_cast<int32_t>(overflow ? kEndedFailed : kind);
        event->b = overflow ? kEndedValueOverflow : value;
        event->c = overflow ? 1 : 0;
        Post(session, event, true);
    } else {
        ReleaseTsfn(session);
    }
    RequestClose(session);
}

void OnEnded(void* userData, uint32_t kind, int32_t value) {
    if (Session* session = SessionOf(userData)) {
        FinishEnded(session->shared_from_this(), kind, value);
    }
}

// ---------------------------------------------------------------------------
// The open (a worker thread: it blocks for the dial, the login and the user's answers)
// ---------------------------------------------------------------------------

void RunOpen(const std::shared_ptr<Session>& session) {
    if (session->closing.load(std::memory_order_acquire)) {
        session->WipeSecrets();
        FinishEnded(session, kEndedClosed, 0);
        return;
    }
    RustDeskFfiChannelConfigV1 config = {};
    config.structSize = sizeof(config);
    config.flags = session->flags;
    config.connectionId = session->connectionId;
    config.routeKind = session->routeKind;
    config.port = session->serverPort;
    const bool direct = session->routeKind == 1;
    config.relayFallbackPort = direct ? 0 : session->relayPort;
    config.host = session->serverHost.c_str();
    // A direct listener has no rendezvous parameters at all; the library rejects stray ones.
    config.key = direct ? nullptr : session->serverKey.c_str();
    config.token = direct ? nullptr : session->token.c_str();
    config.relayOverrideHost = (direct || session->relayHost.empty()) ? nullptr : session->relayHost.c_str();
    config.peerId = direct ? nullptr : session->peerId.c_str();
    config.password = session->password.c_str();

    RustDeskFfiChannelCallbacksV1 callbacks = {};
    callbacks.structSize = sizeof(callbacks);
    callbacks.onProgress = &OnProgress;
    callbacks.onAuthChallenge = &OnAuthChallenge;
    callbacks.onChannelSecurity = &OnChannelSecurity;
    RustDeskFfiTerminalCallbacksV2 terminalCallbacks = {};
    terminalCallbacks.structSize = sizeof(terminalCallbacks);
    terminalCallbacks.onOutput = &OnOutput;
    terminalCallbacks.onNotice = &OnNotice;
    terminalCallbacks.onEnded = &OnEnded;

    RustDeskFfiOsLoginV1 osLogin = {};
    osLogin.structSize = sizeof(osLogin);
    osLogin.username = session->osUser.c_str();
    osLogin.password = session->osPassword.c_str();

    RustDeskFfiPeerPinV1 pin = {};
    pin.structSize = sizeof(pin);
    pin.state = session->pinState;
    std::memcpy(pin.identityPk, session->pinKey, sizeof(pin.identityPk));

    uint64_t handle = 0;
    char errorBuffer[320] = {0};
    const int32_t rc = rustdesk_terminal_open_v2(&config, session->rows, session->cols,
                                                 session->hasOsLogin ? &osLogin : nullptr, &pin, &callbacks,
                                                 &terminalCallbacks, session.get(), &handle, errorBuffer,
                                                 sizeof(errorBuffer));
    session->WipeSecrets();
    std::memset(&pin, 0, sizeof(pin));

    if (rc == 0 && handle != 0) {
        {
            auto& registry = Registry();
            std::lock_guard<std::mutex> lock(registry.mutex);
            session->handle.store(handle, std::memory_order_release);
            if (session->closing.load(std::memory_order_acquire)) {
                // The close was published before the handle became visible.
                (void)rustdesk_terminal_request_stop_v2(handle);
                return;
            }
        }
        auto* event = new (std::nothrow) Event();
        if (event == nullptr) {
            RequestClose(session);
        } else {
            event->type = kEventOpened;
            if (Post(session, event)) {
                OH_LOG_INFO(LOG_APP, "terminal %{public}d opened", session->id);
            } else {
                RequestClose(session);
            }
        }
        return;
    }
    if (session->closing.load(std::memory_order_acquire)) {
        FinishEnded(session, kEndedClosed, 0);
        return;
    }
    const int32_t code = rc == 0 ? RustDeskChannel::kErrInternal : rc;
    OH_LOG_WARN(LOG_APP, "terminal %{public}d open failed code=%{public}d", session->id, code);
    const ParsedError parsed = ParseErrorLine(errorBuffer);
    auto* event = new (std::nothrow) Event();
    if (event != nullptr) {
        event->type = kEventFailed;
        event->a = code;
        event->b = parsed.retryAfterSeconds;
        try {
            event->text = parsed.detail;
        } catch (const std::bad_alloc&) {
            // The terminal failure code is still available.
        }
        Post(session, event, true);
    } else {
        ReleaseTsfn(session);
    }
    RequestClose(session);
}

#endif  // RUSTDESK_USE_REAL_CORE

// ---------------------------------------------------------------------------
// N-API
// ---------------------------------------------------------------------------

bool GetString(napi_env env, napi_value object, const char* key, std::string& out, size_t maxBytes) {
    out.clear();
    bool has = false;
    if (napi_has_named_property(env, object, key, &has) != napi_ok || !has) { return true; }
    napi_value value;
    if (napi_get_named_property(env, object, key, &value) != napi_ok) { return false; }
    napi_valuetype type;
    if (napi_typeof(env, value, &type) != napi_ok) { return false; }
    if (type == napi_undefined || type == napi_null) { return true; }
    if (type != napi_string) { return false; }
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok || length > maxBytes) { return false; }
    out.resize(length);
    size_t copied = 0;
    if (length > 0 && napi_get_value_string_utf8(env, value, &out[0], length + 1, &copied) != napi_ok) { return false; }
    out.resize(copied);
    return true;
}

bool GetInt(napi_env env, napi_value object, const char* key, int64_t& out, int64_t fallback) {
    out = fallback;
    bool has = false;
    if (napi_has_named_property(env, object, key, &has) != napi_ok || !has) { return true; }
    napi_value value;
    if (napi_get_named_property(env, object, key, &value) != napi_ok) { return false; }
    napi_valuetype type;
    if (napi_typeof(env, value, &type) != napi_ok) { return false; }
    if (type == napi_undefined || type == napi_null) { return true; }
    return type == napi_number && napi_get_value_int64(env, value, &out) == napi_ok;
}

bool GetBool(napi_env env, napi_value object, const char* key) {
    bool has = false;
    if (napi_has_named_property(env, object, key, &has) != napi_ok || !has) { return false; }
    napi_value value;
    bool result = false;
    if (napi_get_named_property(env, object, key, &value) != napi_ok) { return false; }
    napi_valuetype type;
    if (napi_typeof(env, value, &type) != napi_ok || type != napi_boolean) { return false; }
    return napi_get_value_bool(env, value, &result) == napi_ok && result;
}

napi_value MakeInt(napi_env env, int64_t value) {
    napi_value result;
    napi_create_int64(env, value, &result);
    return result;
}

napi_value MakeBool(napi_env env, bool value) {
    napi_value result;
    napi_get_boolean(env, value, &result);
    return result;
}

napi_value NapiOpen(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
#ifdef RUSTDESK_USE_REAL_CORE
    // A build that does not offer the terminal answers before anything is read or started.
    const RustDeskChannel::Capabilities caps = RustDeskChannel::QueryCapabilities();
    if ((caps.effectiveMask & RustDeskChannel::kPurposeTerminal) == 0) {
        return MakeInt(env, RustDeskChannel::kErrUnavailable);
    }
    napi_valuetype configType = napi_undefined;
    napi_valuetype callbackType = napi_undefined;
    if (argc < 2 || napi_typeof(env, args[0], &configType) != napi_ok || configType != napi_object ||
        napi_typeof(env, args[1], &callbackType) != napi_ok || callbackType != napi_function) {
        return MakeInt(env, RustDeskChannel::kErrInvalidArgument);
    }
    auto session = std::make_shared<Session>();
    int64_t serverPort = 0, relayPort = 0, rows = 24, cols = 80, pinState = 0;
    std::string pinHex;
    bool ok = GetString(env, args[0], "serverHost", session->serverHost, 255) &&
        GetString(env, args[0], "relayHost", session->relayHost, 255) &&
        GetString(env, args[0], "serverKey", session->serverKey, 4096) &&
        GetString(env, args[0], "token", session->token, 4096) &&
        GetString(env, args[0], "peerId", session->peerId, 64) &&
        GetString(env, args[0], "password", session->password, 4096) &&
        GetString(env, args[0], "osUser", session->osUser, 256) &&
        GetString(env, args[0], "osPassword", session->osPassword, 1024) &&
        GetString(env, args[0], "pinKey", pinHex, 64) &&
        GetInt(env, args[0], "serverPort", serverPort, 0) && GetInt(env, args[0], "relayPort", relayPort, 0) &&
        GetInt(env, args[0], "rows", rows, 24) && GetInt(env, args[0], "cols", cols, 80) &&
        GetInt(env, args[0], "pinState", pinState, -1);
    if (!ok || serverPort < 1 || serverPort > 65535 || relayPort < 0 || relayPort > 65535 || rows < 1 ||
        rows > 65535 || cols < 1 || cols > 65535 || pinState < 0 || pinState > 2 || session->serverHost.empty() ||
        (pinState == 1 && !HexDecode(pinHex.c_str(), pinHex.size(), session->pinKey, sizeof(session->pinKey)))) {
        session->WipeSecrets();
        return MakeInt(env, RustDeskChannel::kErrInvalidArgument);
    }
    const bool direct = GetBool(env, args[0], "direct");
    session->hasOsLogin = !session->osUser.empty();
    session->serverPort = static_cast<int32_t>(serverPort);
    session->relayPort = static_cast<int32_t>(relayPort);
    session->rows = static_cast<uint32_t>(rows);
    session->cols = static_cast<uint32_t>(cols);
    session->pinState = static_cast<uint32_t>(pinState);
    session->routeKind = direct ? 1U : 0U;
    if (GetBool(env, args[0], "requestApproval")) { session->flags |= kRustDeskChannelFlagRequestApproval; }
    if (GetBool(env, args[0], "allowInteractive")) { session->flags |= kRustDeskChannelFlagAllowInteractiveAuth; }
    if (GetBool(env, args[0], "sharedAccessKey")) { session->flags |= kRustDeskChannelFlagSharedAccessKey; }
    // The same counter as desktop and SSH sessions: the id is also the key of the connect-cancellation table.
    session->id = AllocateNativeSessionId();
    session->connectionId = static_cast<uint64_t>(session->id);

    if (!PrepareCloser()) {
        session->WipeSecrets();
        return MakeInt(env, RustDeskChannel::kErrInternal);
    }
    auto* holder = new (std::nothrow) Holder{session};
    if (holder == nullptr) {
        session->WipeSecrets();
        return MakeInt(env, RustDeskChannel::kErrInternal);
    }
    napi_value resourceName;
    napi_create_string_utf8(env, "RustDeskTerminalEvents", NAPI_AUTO_LENGTH, &resourceName);
    // OutputBudget bounds the output events, while the terminal has few control events.
    napi_threadsafe_function tsfn = nullptr;
    if (napi_create_threadsafe_function(env, args[1], nullptr, resourceName, 0, 1, holder, FinalizeHolder, holder,
                                        CallJs, &tsfn) != napi_ok ||
        tsfn == nullptr) {
        delete holder;
        session->WipeSecrets();
        return MakeInt(env, RustDeskChannel::kErrInternal);
    }
    {
        std::lock_guard<std::mutex> lock(session->postMutex);
        if (session->accepting) { session->tsfn = tsfn; }
    }
    bool started = false;
    try {
        std::lock_guard<std::mutex> threadLock(session->threadMutex);
        bool registered = false;
        {
            auto& registry = Registry();
            std::lock_guard<std::mutex> lock(registry.mutex);
            if (!session->closing.load(std::memory_order_acquire)) {
                registered = registry.sessions.emplace(session->id, session).second;
            }
        }
        if (registered) {
            // The closer cannot pass threadMutex before the registry entry has
            // its open worker, even if another environment already closed it.
            session->openThread = std::thread([session]() { RunOpen(session); });
            started = true;
        }
    } catch (const std::exception&) {
        // Close a registered session through the same worker as a normal end.
    }
    if (!started) {
        session->WipeSecrets();
        ReleaseTsfn(session);
        RequestClose(session);
        return MakeInt(env, RustDeskChannel::kErrInternal);
    }
    OH_LOG_INFO(LOG_APP, "terminal %{public}d opening", session->id);
    return MakeInt(env, session->id);
#else
    (void)argc;
    (void)args;
    return MakeInt(env, -2);  // channel_unavailable: this build has no RustDesk core
#endif
}

napi_value NapiSubmitAuth(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
#ifdef RUSTDESK_USE_REAL_CORE
    int32_t id = 0;
    int64_t challengeId = 0;
    uint32_t kind = 0;
    std::string value;
    if (argc >= 3 && napi_get_value_int32(env, args[0], &id) == napi_ok &&
        napi_get_value_int64(env, args[1], &challengeId) == napi_ok &&
        napi_get_value_uint32(env, args[2], &kind) == napi_ok && challengeId > 0) {
        if (argc >= 4) {
            napi_valuetype type;
            if (napi_typeof(env, args[3], &type) == napi_ok && type == napi_string) {
                size_t length = 0;
                if (napi_get_value_string_utf8(env, args[3], nullptr, 0, &length) != napi_ok || length > 4096) {
                    return MakeBool(env, false);
                }
                value.resize(length);
                size_t copied = 0;
                if (length > 0) { napi_get_value_string_utf8(env, args[3], &value[0], length + 1, &copied); }
                value.resize(copied);
            }
        }
        const std::shared_ptr<Session> session = Find(id);
        bool accepted = false;
        if (session && !session->closing.load(std::memory_order_acquire)) {
            accepted = rustdesk_channel_submit_auth_v1(session->connectionId, static_cast<uint64_t>(challengeId), kind,
                                                       value.c_str());
        }
        Wipe(value);
        return MakeBool(env, accepted);
    }
#else
    (void)argc;
    (void)args;
#endif
    return MakeBool(env, false);
}

napi_value NapiWrite(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
#ifdef RUSTDESK_USE_REAL_CORE
    int32_t id = 0;
    if (argc < 2 || napi_get_value_int32(env, args[0], &id) != napi_ok) {
        return MakeInt(env, RustDeskChannel::kErrInvalidArgument);
    }
    size_t length = 0;
    if (napi_get_value_string_utf8(env, args[1], nullptr, 0, &length) != napi_ok || length > kMaxWriteBytes) {
        return MakeInt(env, RustDeskChannel::kErrInvalidArgument);
    }
    if (length == 0) { return MakeInt(env, 0); }
    const std::shared_ptr<Session> session = Find(id);
    const uint64_t handle = session && !session->closing.load(std::memory_order_acquire)
        ? session->handle.load(std::memory_order_acquire) : 0;
    if (handle == 0) { return MakeInt(env, RustDeskChannel::kErrPeerClosed); }
    std::vector<uint8_t> bytes(length + 1);
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, args[1], reinterpret_cast<char*>(bytes.data()), bytes.size(), &copied) !=
        napi_ok) {
        return MakeInt(env, RustDeskChannel::kErrInvalidArgument);
    }
    const int32_t rc = rustdesk_terminal_send_v1(handle, bytes.data(), static_cast<uint32_t>(copied));
    // The typed text is not kept.
    std::fill(bytes.begin(), bytes.end(), static_cast<uint8_t>(0));
    return MakeInt(env, rc);
#else
    (void)argc;
    (void)args;
    return MakeInt(env, -2);
#endif
}

napi_value NapiResize(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
#ifdef RUSTDESK_USE_REAL_CORE
    int32_t id = 0;
    uint32_t rows = 0, cols = 0;
    if (argc < 3 || napi_get_value_int32(env, args[0], &id) != napi_ok ||
        napi_get_value_uint32(env, args[1], &rows) != napi_ok || napi_get_value_uint32(env, args[2], &cols) != napi_ok) {
        return MakeInt(env, RustDeskChannel::kErrInvalidArgument);
    }
    const std::shared_ptr<Session> session = Find(id);
    const uint64_t handle = session && !session->closing.load(std::memory_order_acquire)
        ? session->handle.load(std::memory_order_acquire) : 0;
    if (handle == 0) { return MakeInt(env, RustDeskChannel::kErrPeerClosed); }
    return MakeInt(env, rustdesk_terminal_resize_v1(handle, rows, cols));
#else
    (void)argc;
    (void)args;
    return MakeInt(env, -2);
#endif
}

napi_value NapiClose(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
#ifdef RUSTDESK_USE_REAL_CORE
    int32_t id = 0;
    if (argc >= 1 && napi_get_value_int32(env, args[0], &id) == napi_ok) {
        const std::shared_ptr<Session> session = Find(id);
        if (session) {
            RequestClose(session);
            return MakeBool(env, true);
        }
    }
#else
    (void)argc;
    (void)args;
#endif
    return MakeBool(env, false);
}

napi_value NapiExists(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t id = 0;
    // The close worker erases this monotonic id only after it has joined
    // the dial and closed the original terminal handle.
    return MakeBool(env, argc == 1 && napi_get_value_int32(env, args[0], &id) == napi_ok &&
        id > 0 && Find(id) != nullptr);
}

napi_value NapiCloseAll(napi_env env, napi_callback_info /*info*/) {
    int count = 0;
#ifdef RUSTDESK_USE_REAL_CORE
    std::vector<std::shared_ptr<Session>> all;
    {
        auto& registry = Registry();
        std::lock_guard<std::mutex> lock(registry.mutex);
        for (const auto& entry : registry.sessions) { all.push_back(entry.second); }
    }
    for (const auto& session : all) {
        if (RequestClose(session)) { ++count; }
    }
#endif
    return MakeInt(env, count);
}

}  // namespace

void Register(napi_env env, napi_value exports) {
    struct Entry { const char* name; napi_callback fn; };
    const Entry entries[] = {
        {"rustDeskTerminalOpen", NapiOpen},
        {"rustDeskTerminalSubmitAuth", NapiSubmitAuth},
        {"rustDeskTerminalWrite", NapiWrite},
        {"rustDeskTerminalResize", NapiResize},
        {"rustDeskTerminalClose", NapiClose},
        {"rustDeskTerminalExists", NapiExists},
        {"rustDeskTerminalCloseAll", NapiCloseAll},
    };
    for (const Entry& entry : entries) {
        napi_value fn;
        napi_create_function(env, entry.name, NAPI_AUTO_LENGTH, entry.fn, nullptr, &fn);
        napi_set_named_property(env, exports, entry.name, fn);
    }
}

}  // namespace RustDeskTerminalSession
