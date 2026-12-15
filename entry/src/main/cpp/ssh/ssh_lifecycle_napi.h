#pragma once

#include <cstdint>
#include <napi/native_api.h>

namespace SshLifecycleNapi {

napi_value Init(napi_env env, napi_value exports);
void Publish(int32_t sessionId, uint64_t generation) noexcept;

} // namespace SshLifecycleNapi
