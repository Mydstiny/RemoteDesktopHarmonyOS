#include "glass_control.h"

#include <napi/native_api.h>

#include <cmath>
#include <cstdlib>

namespace GlassControlNapi {
namespace {

constexpr int kMaxSide = 8192;
constexpr uint32_t kMostParams = 64;

float Number(napi_env env, napi_value value) {
    double out = 0;
    return napi_get_value_double(env, value, &out) == napi_ok && std::isfinite(out) ? static_cast<float>(out) : 0.0F;
}

std::vector<float> Numbers(napi_env env, napi_value list) {
    std::vector<float> out;
    uint32_t count = 0;
    if (napi_get_array_length(env, list, &count) != napi_ok) { return out; }
    count = count > kMostParams ? kMostParams : count;
    out.reserve(count);
    for (uint32_t i = 0; i < count; i++) {
        napi_value item = nullptr;
        out.push_back(napi_get_element(env, list, i, &item) == napi_ok ? Number(env, item) : 0.0F);
    }
    return out;
}

uint32_t Id(napi_env env, napi_value value) {
    uint32_t id = 0;
    return napi_get_value_uint32(env, value, &id) == napi_ok ? id : 0;
}

napi_value Nothing(napi_env env) {
    napi_value out = nullptr;
    napi_get_undefined(env, &out);
    return out;
}

napi_value Create(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    uint32_t id = 0;
    char surface[32] = { 0 };
    size_t length = 0;
    if (argc == 5 && napi_get_value_string_utf8(env, args[0], surface, sizeof(surface), &length) == napi_ok) {
        const int width = static_cast<int>(Number(env, args[2]));
        const int height = static_cast<int>(Number(env, args[3]));
        const int kind = static_cast<int>(Number(env, args[1]));
        if (width <= kMaxSide && height <= kMaxSide && kind >= 0 && kind < static_cast<int>(GlassControl::Kind::COUNT)) {
            id = GlassControl::Create(std::strtoull(surface, nullptr, 10), static_cast<GlassControl::Kind>(kind), width, height,
                Numbers(env, args[4]));
        }
    }
    napi_value out = nullptr;
    napi_create_uint32(env, id, &out);
    return out;
}

napi_value Set(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc == 2) { GlassControl::Set(Id(env, args[0]), Numbers(env, args[1])); }
    return Nothing(env);
}

napi_value Labels(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    void* data = nullptr;
    size_t length = 0;
    bool isBuffer = false;
    if (argc == 4 && napi_is_arraybuffer(env, args[1], &isBuffer) == napi_ok && isBuffer &&
        napi_get_arraybuffer_info(env, args[1], &data, &length) == napi_ok && data != nullptr) {
        const auto* bytes = static_cast<const uint8_t*>(data);
        GlassControl::Labels(Id(env, args[0]), std::vector<uint8_t>(bytes, bytes + length), static_cast<int>(Number(env, args[2])),
            static_cast<int>(Number(env, args[3])));
    }
    return Nothing(env);
}

napi_value Drawn(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value arg = nullptr;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    napi_value out = nullptr;
    napi_get_boolean(env, argc == 1 && GlassControl::Drawn(Id(env, arg)), &out);
    return out;
}

napi_value Warm(napi_env env, napi_callback_info /*info*/) {
    GlassControl::Warm();
    return Nothing(env);
}

napi_value Destroy(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value arg = nullptr;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    if (argc == 1) { GlassControl::Destroy(Id(env, arg)); }
    return Nothing(env);
}

}  // namespace

void Init(napi_env env, napi_value exports) {
    napi_property_descriptor methods[] = {
        { "glassCreate", nullptr, Create, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "glassSet", nullptr, Set, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "glassLabels", nullptr, Labels, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "glassDrawn", nullptr, Drawn, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "glassWarm", nullptr, Warm, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "glassDestroy", nullptr, Destroy, nullptr, nullptr, nullptr, napi_default, nullptr },
    };
    napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
}

}  // namespace GlassControlNapi
