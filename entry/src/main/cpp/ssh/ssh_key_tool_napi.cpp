#include "ssh/ssh_key_tool_napi.h"

#include <openssl/crypto.h>
#include <memory>
#include <new>
#include <string>

namespace {
enum class KeyOperation { Generate, Inspect, ChangePassphrase };

void Wipe(std::string& secret) noexcept {
    if (!secret.empty()) {
        OPENSSL_cleanse(secret.data(), secret.size());
        secret.clear();
    }
}

struct KeyWork {
    KeyOperation operation;
    std::string kind;
    std::string comment;
    int32_t bits = 0;
    std::string pem;
    std::string passphrase;
    std::string replacementPassphrase;
    GeneratedSshKeyPair generated{};
    SshPrivateKeyInfo inspection{};
    std::string replacementPem;
    bool failed = false;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;

    explicit KeyWork(KeyOperation method) : operation(method) {}
    ~KeyWork() {
        Wipe(pem);
        Wipe(passphrase);
        Wipe(replacementPassphrase);
        Wipe(generated.privateKeyPem);
        Wipe(replacementPem);
    }
};

bool ReadString(napi_env env, napi_value value, std::string& output) {
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) { return false; }
    output.resize(length + 1);
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, value, output.data(), output.size(), &copied) != napi_ok) { return false; }
    // The extra byte is only needed for the N-API terminator.
    output.resize(copied);
    return true;
}

napi_value String(napi_env env, const std::string& value) {
    napi_value result = nullptr;
    napi_create_string_utf8(env, value.data(), value.size(), &result);
    return result;
}

void SetString(napi_env env, napi_value result, const char* name, const std::string& value) {
    const napi_value field = String(env, value);
    if (field != nullptr) { napi_set_named_property(env, result, name, field); }
}

void SetBool(napi_env env, napi_value result, const char* name, bool value) {
    napi_value field = nullptr;
    if (napi_get_boolean(env, value, &field) == napi_ok) {
        napi_set_named_property(env, result, name, field);
    }
}

void ExecuteKeyWork(napi_env, void* raw) {
    auto& data = *static_cast<KeyWork*>(raw);
    try {
        switch (data.operation) {
        case KeyOperation::Generate:
            data.generated = generateSshKeyPair(data.kind, data.bits, data.comment, data.passphrase);
            break;
        case KeyOperation::Inspect:
            data.inspection = inspectSshPrivateKey(data.pem, data.passphrase);
            break;
        case KeyOperation::ChangePassphrase:
            data.replacementPem = changeSshPrivateKeyPassphrase(data.pem, data.passphrase, data.replacementPassphrase);
            break;
        }
    } catch (...) { data.failed = true; }
    Wipe(data.pem);
    Wipe(data.passphrase);
    Wipe(data.replacementPassphrase);
}

void RejectKeyWork(napi_env env, napi_deferred deferred, const char* reason) {
    napi_value message = nullptr;
    napi_value error = nullptr;
    if (napi_create_string_utf8(env, reason, NAPI_AUTO_LENGTH, &message) == napi_ok &&
        napi_create_error(env, nullptr, message, &error) == napi_ok) {
        napi_reject_deferred(env, deferred, error);
    }
}

void CompleteKeyWork(napi_env env, napi_status status, void* raw) {
    const std::unique_ptr<KeyWork> data(static_cast<KeyWork*>(raw));
    napi_value value = nullptr;
    if (status == napi_ok && !data->failed) {
        switch (data->operation) {
        case KeyOperation::Generate: value = SshKeyToolNapi::MakeGeneratedValue(env, data->generated); break;
        case KeyOperation::Inspect: value = SshKeyToolNapi::MakeInspectionValue(env, data->inspection); break;
        case KeyOperation::ChangePassphrase: value = String(env, data->replacementPem); break;
        }
    }
    if (value != nullptr) {
        napi_resolve_deferred(env, data->deferred, value);
    } else {
        RejectKeyWork(env, data->deferred, "SSH key operation failed");
    }
    napi_delete_async_work(env, data->work);
}

bool ReadKeyWorkArgs(napi_env env, napi_callback_info info, KeyWork& data) {
    size_t count = 4;
    napi_value args[4] = {};
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok) { return false; }
    switch (data.operation) {
    case KeyOperation::Generate:
        return count >= 3 && ReadString(env, args[0], data.kind) &&
            napi_get_value_int32(env, args[1], &data.bits) == napi_ok &&
            ReadString(env, args[2], data.comment) &&
            (count == 3 || ReadString(env, args[3], data.passphrase));
    case KeyOperation::Inspect:
        return count >= 1 && ReadString(env, args[0], data.pem) &&
            (count == 1 || ReadString(env, args[1], data.passphrase));
    case KeyOperation::ChangePassphrase:
        return count >= 3 && ReadString(env, args[0], data.pem) &&
            ReadString(env, args[1], data.passphrase) && ReadString(env, args[2], data.replacementPassphrase);
    }
    return false;
}

template <KeyOperation Operation>
napi_value QueueKeyWork(napi_env env, napi_callback_info info) {
    std::unique_ptr<KeyWork> data(new (std::nothrow) KeyWork(Operation));
    try {
        if (!data || !ReadKeyWorkArgs(env, info, *data)) {
            napi_throw_type_error(env, nullptr, "Invalid SSH key operation arguments");
            return nullptr;
        }
    } catch (...) {
        napi_throw_error(env, nullptr, "SSH key operation allocation failed");
        return nullptr;
    }

    napi_value promise = nullptr;
    napi_value resource = nullptr;
    if (napi_create_string_utf8(env, "SshKeyOperation", NAPI_AUTO_LENGTH, &resource) != napi_ok ||
        napi_create_async_work(env, nullptr, resource, ExecuteKeyWork, CompleteKeyWork,
                               data.get(), &data->work) != napi_ok) {
        napi_throw_error(env, nullptr, "SSH key worker creation failed");
        return nullptr;
    }
    if (napi_create_promise(env, &data->deferred, &promise) != napi_ok) {
        napi_delete_async_work(env, data->work);
        napi_throw_error(env, nullptr, "SSH key worker promise creation failed");
        return nullptr;
    }
    if (napi_queue_async_work(env, data->work) != napi_ok) {
        napi_delete_async_work(env, data->work);
        RejectKeyWork(env, data->deferred, "SSH key worker queue failed");
        return promise;
    }
    (void)data.release();
    return promise;
}
} // namespace

namespace SshKeyToolNapi {
napi_value MakeGeneratedValue(napi_env env, const GeneratedSshKeyPair& key) {
    napi_value result = nullptr;
    if (napi_create_object(env, &result) != napi_ok) { return nullptr; }
    SetBool(env, result, "ok", key.ok);
    SetString(env, result, "privateKeyPem", key.privateKeyPem);
    SetString(env, result, "publicKeyOpenSsh", key.publicKeyOpenSsh);
    SetString(env, result, "fingerprintSha256", key.fingerprintSha256);
    SetString(env, result, "keyType", key.keyType);
    napi_value bits = nullptr;
    if (napi_create_int32(env, key.keyBits, &bits) == napi_ok) {
        napi_set_named_property(env, result, "keyBits", bits);
    }
    SetString(env, result, "error", key.error);
    return result;
}

napi_value MakeInspectionValue(napi_env env, const SshPrivateKeyInfo& key) {
    napi_value result = nullptr;
    if (napi_create_object(env, &result) != napi_ok) { return nullptr; }
    SetBool(env, result, "ok", key.ok);
    SetBool(env, result, "encrypted", key.encrypted);
    SetString(env, result, "keyType", key.keyType);
    SetString(env, result, "publicKeyOpenSsh", key.publicKeyOpenSsh);
    SetString(env, result, "fingerprintSha256", key.fingerprintSha256);
    SetString(env, result, "error", key.error);
    return result;
}

void RegisterAsync(napi_env env, napi_value exports) {
    const napi_property_descriptor methods[] = {
        {"generateSshKeyPairAsync", nullptr, QueueKeyWork<KeyOperation::Generate>,
            nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspectSshPrivateKeyAsync", nullptr, QueueKeyWork<KeyOperation::Inspect>,
            nullptr, nullptr, nullptr, napi_default, nullptr},
        {"changeSshPrivateKeyPassphraseAsync", nullptr, QueueKeyWork<KeyOperation::ChangePassphrase>,
            nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    (void)napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
}
} // namespace SshKeyToolNapi
