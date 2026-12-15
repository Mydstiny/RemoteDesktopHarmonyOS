#pragma once

#include <napi/native_api.h>
#include "ssh/ssh_key_tool.h"

namespace SshKeyToolNapi {
napi_value MakeGeneratedValue(napi_env env, const GeneratedSshKeyPair& key);
napi_value MakeInspectionValue(napi_env env, const SshPrivateKeyInfo& key);
void RegisterAsync(napi_env env, napi_value exports);
} // namespace SshKeyToolNapi
