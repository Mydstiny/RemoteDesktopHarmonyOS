#include "rdp/rdp_drive_async_napi.h"
#include "rdp/rdp_drive_mount_queue.h"

#include <chrono>
#include <new>
#include <utility>

namespace {

constexpr std::chrono::milliseconds kRemovalWait{500};

struct RemovalWork {
    std::shared_ptr<RdpDriveRemovalResult> removal;
    std::chrono::steady_clock::time_point deadline;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
    bool removed = false;
};

void ResolveRemoval(napi_env env, napi_deferred deferred, bool removed) {
    napi_value result = nullptr;
    if (napi_get_boolean(env, removed, &result) == napi_ok) {
        napi_resolve_deferred(env, deferred, result);
    }
}

void ExecuteRemovalWait(napi_env, void* raw) {
    auto& job = *static_cast<RemovalWork*>(raw);
    const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
        job.deadline - std::chrono::steady_clock::now());
    try {
        // waitFor with an expired budget still observes an already completed ticket.
        job.removed = job.removal->waitFor(remaining);
    } catch (...) {
        job.removed = false;
    }
}

void CompleteRemovalWait(napi_env env, napi_status status, void* raw) {
    const std::unique_ptr<RemovalWork> job(static_cast<RemovalWork*>(raw));
    ResolveRemoval(env, job->deferred, status == napi_ok && job->removed);
    napi_delete_async_work(env, job->work);
}

} // namespace

napi_value RdpDriveAsyncNapi::WaitForRemoval(napi_env env, bool accepted,
    std::shared_ptr<RdpDriveRemovalResult> removal) {
    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok) { return nullptr; }
    if (!accepted || !removal) {
        ResolveRemoval(env, deferred, accepted);
        return promise;
    }

    const auto deadline = std::chrono::steady_clock::now() + kRemovalWait;
    std::unique_ptr<RemovalWork> job(new (std::nothrow) RemovalWork{
        std::move(removal), deadline, deferred
    });
    napi_value name = nullptr;
    if (!job || napi_create_string_utf8(env, "RdpDriveRemoval", NAPI_AUTO_LENGTH, &name) != napi_ok ||
        napi_create_async_work(env, nullptr, name, ExecuteRemovalWait, CompleteRemovalWait,
                               job.get(), &job->work) != napi_ok) {
        ResolveRemoval(env, deferred, false);
        return promise;
    }
    if (napi_queue_async_work(env, job->work) != napi_ok) {
        napi_delete_async_work(env, job->work);
        ResolveRemoval(env, deferred, false);
        return promise;
    }
    (void)job.release();
    return promise;
}
