#include "ssh/ssh_lifecycle_napi.h"

#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <utility>
#include <vector>

namespace {
constexpr uint64_t kMaxJsInteger = (uint64_t{1} << 53U) - 1U;
constexpr size_t kMaxPendingSessions = 128;

struct SshLifecycleSink {
    std::mutex mutex;
    napi_threadsafe_function callback = nullptr;
    bool queued = false;
    std::map<int32_t, uint64_t> pending;
};

using Sink = std::shared_ptr<SshLifecycleSink>;
std::mutex sinkMutex;
std::map<napi_env, Sink> sinks;

void Stop(const Sink& sink) {
    if (!sink) {
        return;
    }
    napi_threadsafe_function callback = nullptr;
    {
        const std::lock_guard<std::mutex> lock(sink->mutex);
        callback = std::exchange(sink->callback, nullptr);
        sink->pending.clear();
    }
    if (callback != nullptr) {
        napi_release_threadsafe_function(callback, napi_tsfn_abort);
    }
}

void CleanupEnvironment(void* raw) {
    Sink sink;
    {
        const std::lock_guard<std::mutex> lock(sinkMutex);
        const auto found = sinks.find(static_cast<napi_env>(raw));
        if (found != sinks.end()) {
            sink = std::move(found->second);
            sinks.erase(found);
        }
    }
    Stop(sink);
}

void Finalize(napi_env, void* raw, void*) {
    delete static_cast<Sink*>(raw);
}

void CallJs(napi_env env, napi_value callback, void* raw, void*) {
    if (env == nullptr || callback == nullptr || raw == nullptr) {
        return;
    }
    const auto& sink = *static_cast<Sink*>(raw);
    std::map<int32_t, uint64_t> events;
    {
        const std::lock_guard<std::mutex> lock(sink->mutex);
        sink->queued = false;
        if (sink->callback == nullptr) {
            return;
        }
        events.swap(sink->pending);
    }
    if (events.empty()) {
        return;
    }
    napi_value array = nullptr;
    if (napi_create_array_with_length(env, events.size(), &array) != napi_ok) {
        return;
    }
    uint32_t index = 0;
    for (const auto& [sessionId, generation] : events) {
        napi_value event = nullptr;
        napi_value id = nullptr;
        napi_value version = nullptr;
        if (napi_create_object(env, &event) != napi_ok ||
            napi_create_int32(env, sessionId, &id) != napi_ok ||
            napi_create_int64(env, static_cast<int64_t>(generation), &version) != napi_ok ||
            napi_set_named_property(env, event, "sessionId", id) != napi_ok ||
            napi_set_named_property(env, event, "generation", version) != napi_ok ||
            napi_set_element(env, array, index++, event) != napi_ok) {
            return;
        }
    }
    napi_value receiver = nullptr;
    napi_value ignored = nullptr;
    if (napi_get_undefined(env, &receiver) == napi_ok) {
        (void)napi_call_function(env, receiver, callback, 1, &array, &ignored);
    }
}

Sink CreateSink(napi_env env, napi_value listener) {
    auto sink = std::make_shared<SshLifecycleSink>();
    auto* holder = new (std::nothrow) Sink(sink);
    if (holder == nullptr) {
        return {};
    }
    napi_value name = nullptr;
    if (napi_create_string_utf8(env, "SshLifecycle", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_threadsafe_function(env, listener, nullptr, name, 1, 1, holder,
                                       Finalize, holder, CallJs, &sink->callback) != napi_ok) {
        delete holder;
        return {};
    }
    (void)napi_unref_threadsafe_function(env, sink->callback);
    return sink;
}

bool ReplaceSink(napi_env env, napi_value listener) {
    Sink next = listener != nullptr ? CreateSink(env, listener) : nullptr;
    if (listener != nullptr && !next) {
        return false;
    }
    Sink previous;
    bool added = true;
    try {
        const std::lock_guard<std::mutex> lock(sinkMutex);
        const auto [position, inserted] = sinks.try_emplace(env);
        if (inserted && napi_add_env_cleanup_hook(env, CleanupEnvironment, env) != napi_ok) {
            sinks.erase(position);
            added = false;
        } else {
            previous = std::move(position->second);
            position->second = std::move(next);
        }
    } catch (...) {
        added = false;
    }
    Stop(previous);
    Stop(next);
    return added;
}

napi_value SetListener(napi_env env, napi_callback_info info) {
    napi_value args[1] = {};
    size_t count = 1;
    bool registered = false;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) == napi_ok) {
        napi_valuetype type = napi_undefined;
        if (count == 0 || napi_typeof(env, args[0], &type) == napi_ok) {
            try {
                if (type == napi_function) {
                    registered = ReplaceSink(env, args[0]);
                } else if (type == napi_undefined || type == napi_null) {
                    registered = ReplaceSink(env, nullptr);
                }
            } catch (...) {}
        }
    }
    napi_value result = nullptr;
    (void)napi_get_boolean(env, registered, &result);
    return result;
}
} // namespace

namespace SshLifecycleNapi {

napi_value Init(napi_env env, napi_value exports) {
    const napi_property_descriptor method {
        "setSshLifecycleListener", nullptr, SetListener, nullptr, nullptr, nullptr, napi_default, nullptr
    };
    (void)napi_define_properties(env, exports, 1, &method);
    return exports;
}

void Publish(int32_t sessionId, uint64_t generation) noexcept {
    if (sessionId <= 0 || generation == 0 || generation > kMaxJsInteger) {
        return;
    }
    try {
        std::vector<Sink> listeners;
        {
            const std::lock_guard<std::mutex> lock(sinkMutex);
            for (const auto& [environment, sink] : sinks) {
                if (sink) {
                    listeners.push_back(sink);
                }
            }
        }
        for (const Sink& sink : listeners) {
            const std::lock_guard<std::mutex> lock(sink->mutex);
            if (sink->callback == nullptr) {
                continue;
            }
            const auto existing = sink->pending.find(sessionId);
            if (existing != sink->pending.end() || sink->pending.size() < kMaxPendingSessions) {
                sink->pending.insert_or_assign(sessionId, generation);
            }
            if (!sink->queued && !sink->pending.empty()) {
                sink->queued = napi_call_threadsafe_function(sink->callback, nullptr, napi_tsfn_nonblocking) == napi_ok;
            }
        }
    } catch (...) {
        // The page still reconciles via the existing snapshot poll.
    }
}
} // namespace SshLifecycleNapi
