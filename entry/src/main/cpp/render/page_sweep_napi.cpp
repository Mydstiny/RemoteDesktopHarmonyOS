#include "page_sweep.h"

#include <napi/native_api.h>

#include <cmath>
#include <cstdlib>
#include <cstring>

namespace PageSweepNapi {
namespace {

constexpr size_t kStartArgs = 15;
constexpr int kMaxSide = 8192;

float Number(napi_env env, napi_value value) {
    double out = 0;
    return napi_get_value_double(env, value, &out) == napi_ok && std::isfinite(out) ? static_cast<float>(out) : 0.0F;
}

/** A picture of RGBA bytes; empty when the buffer is not the size it says. */
PageSweep::Picture PictureOf(napi_env env, napi_value buffer, napi_value width, napi_value height) {
    PageSweep::Picture picture;
    void* data = nullptr;
    size_t length = 0;
    bool isBuffer = false;
    if (napi_is_arraybuffer(env, buffer, &isBuffer) != napi_ok || !isBuffer ||
        napi_get_arraybuffer_info(env, buffer, &data, &length) != napi_ok || data == nullptr) {
        return picture;
    }
    const int w = static_cast<int>(Number(env, width));
    const int h = static_cast<int>(Number(env, height));
    if (w <= 0 || h <= 0 || w > kMaxSide || h > kMaxSide || length != static_cast<size_t>(w) * static_cast<size_t>(h) * 4U) {
        return picture;
    }
    picture.width = w;
    picture.height = h;
    const auto* bytes = static_cast<const uint8_t*>(data);
    picture.rgba.assign(bytes, bytes + length);
    return picture;
}

napi_value Integer(napi_env env, int64_t value) {
    napi_value out = nullptr;
    napi_create_int64(env, value, &out);
    return out;
}

uint32_t Id(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value arg = nullptr;
    uint32_t id = 0;
    napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr);
    return argc == 1 && napi_get_value_uint32(env, arg, &id) == napi_ok ? id : 0;
}

napi_value Bool(napi_env env, bool value) {
    napi_value out = nullptr;
    napi_get_boolean(env, value, &out);
    return out;
}

napi_value Start(napi_env env, napi_callback_info info) {
    size_t argc = kStartArgs;
    napi_value args[kStartArgs] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < kStartArgs) { return Integer(env, 0); }
    char id[32] = { 0 };
    size_t idLength = 0;
    if (napi_get_value_string_utf8(env, args[0], id, sizeof(id), &idLength) != napi_ok) { return Integer(env, 0); }
    PageSweep::Options options;
    options.surfaceId = std::strtoull(id, nullptr, 10);
    options.bufferWidth = static_cast<int>(Number(env, args[1]));
    options.bufferHeight = static_cast<int>(Number(env, args[2]));
    options.width = Number(env, args[3]);
    options.height = Number(env, args[4]);
    for (size_t i = 0; i < options.source.size(); i++) { options.source[i] = Number(env, args[5 + i]); }
    options.gatherMs = Number(env, args[9]);
    for (size_t i = 0; i < options.colors.size(); i++) {
        napi_value item = nullptr;
        if (napi_get_element(env, args[10], static_cast<uint32_t>(i), &item) == napi_ok) { options.colors[i] = Number(env, item); }
    }
    options.oldPage = PictureOf(env, args[11], args[12], args[13]);
    napi_get_value_bool(env, args[14], &options.eraseSource);
    if (options.bufferWidth > kMaxSide || options.bufferHeight > kMaxSide) { return Integer(env, 0); }
    return Integer(env, PageSweep::Start(std::move(options)));
}

napi_value Reveal(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = { nullptr };
    uint32_t id = 0;
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 4 || napi_get_value_uint32(env, args[0], &id) != napi_ok) { return Bool(env, false); }
    if (Number(env, args[2]) <= 0.0F && Number(env, args[3]) <= 0.0F) { return Bool(env, PageSweep::RevealSame(id)); }
    return Bool(env, PageSweep::Reveal(id, PictureOf(env, args[1], args[2], args[3])));
}

napi_value Current(napi_env env, napi_callback_info info) {
    return Integer(env, static_cast<int64_t>(PageSweep::Current(Id(env, info))));
}

napi_value Warm(napi_env env, napi_callback_info) {
    PageSweep::Warm();
    napi_value out = nullptr;
    napi_get_undefined(env, &out);
    return out;
}

napi_value Cool(napi_env env, napi_callback_info) {
    PageSweep::Cool();
    napi_value out = nullptr;
    napi_get_undefined(env, &out);
    return out;
}

napi_value Stop(napi_env env, napi_callback_info info) {
    PageSweep::Stop(Id(env, info));
    napi_value out = nullptr;
    napi_get_undefined(env, &out);
    return out;
}

}  // namespace

void Init(napi_env env, napi_value exports) {
    napi_property_descriptor methods[] = {
        { "pageSweepWarm", nullptr, Warm, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "pageSweepCool", nullptr, Cool, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "pageSweepStart", nullptr, Start, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "pageSweepReveal", nullptr, Reveal, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "pageSweepState", nullptr, Current, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "pageSweepStop", nullptr, Stop, nullptr, nullptr, nullptr, napi_default, nullptr },
    };
    napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
}

}  // namespace PageSweepNapi
