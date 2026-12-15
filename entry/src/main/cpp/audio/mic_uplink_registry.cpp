/**
 * mic_uplink_registry.cpp — see mic_uplink_registry.h.
 *
 * Start/Stop on a stream never run under the registry mutex: the registry copies the owners it needs, releases
 * the mutex, then acts. A stream that was detached meanwhile has been closed by its owner and ignores the call.
 */
#include "audio/mic_uplink_registry.h"
#include "audio/mic_capture_stream.h"

#include <hilog/log.h>
#include <algorithm>
#include <mutex>
#include <unordered_map>
#include <vector>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0011
#define LOG_TAG "MIC_UPLINK"

namespace MicUplink {
namespace {

struct StreamBinding {
    std::weak_ptr<MicCaptureStream> stream;
    uint64_t id = 0; // Legacy protocols do not use the guarded operation owner.
    bool reconciling = false;
};

struct SessionRecord {
    bool muted = false;
    bool failed = false;
    std::vector<StreamBinding> streams;
    std::shared_ptr<std::atomic<SessionAccess>> access;
    uint64_t accessRevision = 0;
    uint64_t rdpConnectionGeneration = 0;
};

std::mutex g_mutex;
std::unordered_map<uint64_t, SessionRecord>& sessions() {
    static std::unordered_map<uint64_t, SessionRecord> records;
    return records;
}

void prune(SessionRecord& record) {
    auto& streams = record.streams;
    streams.erase(std::remove_if(streams.begin(), streams.end(), [](const auto& binding) {
        return binding.stream.expired();
    }), streams.end());
}

void revokeRdpConfiguration(SessionRecord& record) {
    if (!record.access) return;
    record.access->store(SessionAccess::Revoked, std::memory_order_release);
    record.access.reset();
    ++record.accessRevision;
    auto& streams = record.streams;
    streams.erase(std::remove_if(streams.begin(), streams.end(), [](const auto& binding) {
        return binding.id != 0;
    }), streams.end());
}

// The caller holds g_mutex. IDs are never reused within one session lease.
SessionRecord* findSession(const SessionLease& lease) {
    const auto it = sessions().find(lease.sessionId);
    return it != sessions().end() && it->second.access == lease.access ? &it->second : nullptr;
}

StreamBinding* findBinding(SessionRecord* record, uint64_t id) {
    if (!record) return nullptr;
    const auto it = std::find_if(record->streams.begin(), record->streams.end(),
        [id](const auto& entry) { return entry.id == id; });
    return it == record->streams.end() ? nullptr : &*it;
}

void revokeBinding(SessionRecord& record, const StreamBinding* binding) {
    record.streams.erase(record.streams.begin() + (binding - record.streams.data()));
    ++record.accessRevision;
}

bool claimCaptureAction(const SessionLease& lease, uint64_t id) {
    std::lock_guard<std::mutex> lock(g_mutex);
    auto* binding = findBinding(findSession(lease), id);
    if (!binding || binding->reconciling) return false;
    binding->reconciling = true;
    return true;
}

GuardedStart reconcileCapture(const SessionLease& lease, uint64_t id,
                              const std::shared_ptr<MicCaptureStream>& stream,
                              const CaptureAdmission* admit = nullptr) {
    // One owner per guarded binding performs its physical actions. New mute
    // requests can publish intent during an action; this owner then converges
    // to that revision without holding a registry or device lock in OHAudio.
    for (;;) {
        bool muted;
        uint64_t revision;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            auto* record = findSession(lease);
            auto* binding = findBinding(record, id);
            if (!binding) return GuardedStart::Revoked;
            if (admit && !(*admit)()) {
                revokeBinding(*record, binding);
                return GuardedStart::Revoked;
            }
            muted = record->muted;
            revision = record->accessRevision;
        }

        bool started = false;
        if (muted) stream->Stop();
        else started = stream->Start() == 0;

        {
            std::lock_guard<std::mutex> lock(g_mutex);
            auto* record = findSession(lease);
            auto* binding = findBinding(record, id);
            if (!binding) return GuardedStart::Revoked;
            if (admit && !(*admit)()) {
                revokeBinding(*record, binding);
                return GuardedStart::Revoked;
            }
            if (record->accessRevision != revision) continue;
            binding->reconciling = false;
            if (!muted) record->failed = !started;
        }
        return muted || started ? GuardedStart::Open : GuardedStart::StartFailed;
    }
}

} // namespace

bool AttachAndStart(uint64_t sessionId, const std::shared_ptr<MicCaptureStream>& stream) {
    if (sessionId == 0 || !stream) {
        return false;
    }
    bool muted = false;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        SessionRecord& record = sessions()[sessionId];
        prune(record);
        record.streams.push_back({stream});
        muted = record.muted;
    }
    if (muted) {
        OH_LOG_INFO(LOG_APP, "[Mic] session %{public}llu muted: stream attached without capture",
                    static_cast<unsigned long long>(sessionId));
        return true;
    }
    const bool started = stream->Start() == 0;
    bool mutedMeanwhile = false;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        SessionRecord& record = sessions()[sessionId];
        record.failed = !started;
        mutedMeanwhile = record.muted;
    }
    if (started && mutedMeanwhile) {
        stream->Stop();  // the user muted between attaching and starting
    }
    return started;
}

bool ConfigureRdpSession(uint64_t sessionId, uint64_t connectionGeneration) {
    if (!sessionId || !connectionGeneration) return false;
    std::lock_guard<std::mutex> lock(g_mutex);
    auto& record = sessions()[sessionId];
    if (record.rdpConnectionGeneration >= connectionGeneration) {
        return record.rdpConnectionGeneration == connectionGeneration && record.access != nullptr;
    }
    auto access = std::make_shared<std::atomic<SessionAccess>>(
        record.muted ? SessionAccess::Muted : SessionAccess::Enabled);
    revokeRdpConfiguration(record);
    record.rdpConnectionGeneration = connectionGeneration;
    record.access = std::move(access);
    record.failed = false;
    return true;
}

SessionLease FindRdpSession(uint64_t sessionId, uint64_t connectionGeneration) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = sessions().find(sessionId);
    if (it == sessions().end() || it->second.rdpConnectionGeneration != connectionGeneration ||
        !it->second.access) return {};
    return {sessionId, it->second.access};
}

void RetireRdpSession(uint64_t sessionId, uint64_t connectionGeneration) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = sessions().find(sessionId);
    if (it != sessions().end() && it->second.rdpConnectionGeneration == connectionGeneration) {
        revokeRdpConfiguration(it->second);
    }
}

GuardedStart AttachAndStart(SessionLease lease, const std::shared_ptr<MicCaptureStream>& stream,
                            const CaptureAdmission& admit) {
    if (!lease.access || !stream) return GuardedStart::Revoked;
    uint64_t id;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto* record = findSession(lease);
        if (!record || !admit()) return GuardedStart::Revoked;
        prune(*record);
        id = ++record->accessRevision;
        record->streams.push_back({stream, id, !record->muted});
        if (record->muted) {
            record->failed = false;
            return GuardedStart::Open;
        }
    }
    return reconcileCapture(lease, id, stream, &admit);
}

bool CanSend(SessionLease lease) {
    // The capturer invokes the sink with its lifetime gate held. Consult the
    // token directly, without entering the registry from the audio callback.
    return lease.access && lease.access->load(std::memory_order_acquire) == SessionAccess::Enabled;
}

void NoteOpenFailed(SessionLease lease, const CaptureAdmission& admit) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = sessions().find(lease.sessionId);
    if (lease.access && it != sessions().end() && it->second.access == lease.access && admit()) {
        it->second.failed = true;
    }
}

void Detach(uint64_t sessionId, const MicCaptureStream* stream) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = sessions().find(sessionId);
    if (it == sessions().end()) {
        return;
    }
    auto& streams = it->second.streams;
    const auto before = streams.size();
    streams.erase(std::remove_if(streams.begin(), streams.end(), [&](const auto& binding) {
        const auto owner = binding.stream.lock();
        return !owner || owner.get() == stream;
    }), streams.end());
    if (it->second.access && streams.size() != before) ++it->second.accessRevision;
}

void NoteOpenFailed(uint64_t sessionId) {
    if (sessionId == 0) {
        return;
    }
    std::lock_guard<std::mutex> lock(g_mutex);
    sessions()[sessionId].failed = true;
}

static bool setMuted(uint64_t sessionId, bool muted, bool onlyConfigured) {
    if (!sessionId) return false;
    struct Target {
        std::shared_ptr<MicCaptureStream> stream;
        uint64_t id;
    };
    std::vector<Target> targets;
    SessionLease lease {sessionId, {}};
    uint64_t revision = 0;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto& records = sessions();
        const auto it = records.find(sessionId);
        if (onlyConfigured && (it == records.end() || !it->second.rdpConnectionGeneration)) return false;
        SessionRecord& record = it == records.end() ? records[sessionId] : it->second;
        record.muted = muted;
        // Between physical connections only the logical RDP mute may change.
        // The replacement transport must configure its own capture lease.
        if (onlyConfigured && !record.access) return true;
        if (record.access) {
            lease.access = record.access;
            revision = ++record.accessRevision;
            record.access->store(muted ? SessionAccess::Muted : SessionAccess::Enabled, std::memory_order_release);
        }
        prune(record);
        for (const auto& binding : record.streams) {
            if (auto owner = binding.stream.lock()) {
                targets.push_back({std::move(owner), binding.id});
            }
        }
    }
    bool failed = false;
    bool handledLegacyStream = false;
    for (const auto& target : targets) {
        if (target.id) {
            if (claimCaptureAction(lease, target.id)) {
                (void)reconcileCapture(lease, target.id, target.stream);
            }
        } else {
            handledLegacyStream = true;
            if (muted) target.stream->Stop();
            else if (target.stream->Start() != 0) failed = true;
        }
    }
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        const auto it = sessions().find(sessionId);
        if (it != sessions().end() && !muted && it->second.access == lease.access &&
            (!lease.access || ((handledLegacyStream || targets.empty()) &&
                               it->second.accessRevision == revision))) {
            it->second.failed = failed;
        }
    }
    OH_LOG_INFO(LOG_APP, "[Mic] session %{public}llu muted=%{public}d streams=%{public}zu",
                static_cast<unsigned long long>(sessionId), muted ? 1 : 0, targets.size());
    return true;
}

void SetMuted(uint64_t sessionId, bool muted) {
    (void)setMuted(sessionId, muted, false);
}

bool IsMuted(uint64_t sessionId) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = sessions().find(sessionId);
    return it != sessions().end() && it->second.muted;
}

SessionMicState State(uint64_t sessionId) {
    SessionMicState state;
    std::vector<std::shared_ptr<MicCaptureStream>> streams;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        const auto it = sessions().find(sessionId);
        if (it == sessions().end()) {
            return state;
        }
        state.muted = it->second.muted;
        state.failed = it->second.failed;
        for (const auto& binding : it->second.streams) {
            if (auto owner = binding.stream.lock()) {
                streams.push_back(std::move(owner));
            }
        }
    }
    for (auto& stream : streams) {
        const auto streamState = stream->state();
        if (streamState == MicCaptureStream::State::Closed) {
            continue;
        }
        state.open = true;
        if (streamState == MicCaptureStream::State::Running) {
            state.capturing = true;
        }
    }
    return state;
}

void Forget(uint64_t sessionId) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const auto it = sessions().find(sessionId);
    if (it == sessions().end()) return;
    if (it->second.access) it->second.access->store(SessionAccess::Revoked, std::memory_order_release);
    sessions().erase(it);
}

namespace {

bool readSessionId(napi_env env, napi_value value, uint64_t& sessionId) {
    int64_t raw = 0;
    if (value == nullptr || napi_get_value_int64(env, value, &raw) != napi_ok || raw <= 0) {
        return false;
    }
    sessionId = static_cast<uint64_t>(raw);
    return true;
}

napi_value NapiSetSessionMicMuted(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint64_t sessionId = 0;
    bool muted = false;
    bool onlyConfigured = false;
    bool ok = argc >= 2 && readSessionId(env, args[0], sessionId) &&
        napi_get_value_bool(env, args[1], &muted) == napi_ok;
    if (ok && argc >= 3) {
        napi_valuetype type = napi_undefined;
        ok = napi_typeof(env, args[2], &type) == napi_ok &&
            (type == napi_undefined || napi_get_value_bool(env, args[2], &onlyConfigured) == napi_ok);
    }
    if (ok) ok = setMuted(sessionId, muted, onlyConfigured);
    napi_value result;
    napi_get_boolean(env, ok, &result);
    return result;
}

napi_value NapiGetSessionMicState(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint64_t sessionId = 0;
    SessionMicState state;
    if (argc >= 1 && readSessionId(env, args[0], sessionId)) {
        state = State(sessionId);
    }
    napi_value object;
    napi_create_object(env, &object);
    const auto put = [env, object](const char* name, bool value) {
        napi_value v;
        napi_get_boolean(env, value, &v);
        napi_set_named_property(env, object, name, v);
    };
    put("open", state.open);
    put("capturing", state.capturing);
    put("muted", state.muted);
    put("failed", state.failed);
    return object;
}

napi_value NapiForgetSessionMic(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint64_t sessionId = 0;
    if (argc >= 1 && readSessionId(env, args[0], sessionId)) {
        Forget(sessionId);
    }
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

} // namespace

napi_value Init(napi_env env, napi_value exports) {
    const napi_property_descriptor props[] = {
        {"setSessionMicMuted", nullptr, NapiSetSessionMicMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getSessionMicState", nullptr, NapiGetSessionMicState, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"forgetSessionMic", nullptr, NapiForgetSessionMic, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(props) / sizeof(props[0]), props);
    return exports;
}

} // namespace MicUplink
