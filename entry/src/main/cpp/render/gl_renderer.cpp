/**
 * gl_renderer.cpp — OpenGL ES 3.0 渲染器 + NAPI 包装
 *
 * 零拷贝渲染：NativeImage 外部 OES 纹理 → NV12→RGB Shader → 屏幕
 */

#include "gl_renderer.h"
#include "renderer_resize_redraw_policy.h"
#include "presentation_geometry_policy.h"
#include "gl_surface_lifecycle_policy.h"
#include "planar_video_frame.h"
#include "retained_present_policy.h"
#include "planar_gl_format_policy.h"
#include <napi/native_api.h>
#include <hilog/log.h>
#include <cstring>
#include <cstdlib>
#include <chrono>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <memory>
#include <unordered_map>
#include <utility>
#include <GLES2/gl2ext.h>
#include <ace/xcomponent/native_interface_xcomponent.h>
#include <native_window/external_window.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0003
#define LOG_TAG "GL_RENDERER"

// ============================================================
// R1: XComponent 全局状态与生命周期回调
// ============================================================

static OH_NativeXComponent* g_xc = nullptr;
static EGLNativeWindowType g_nativeWindow = 0;
static std::atomic<uint64_t> g_surfaceId {0};
static std::atomic<bool> g_surfaceReady {false};
static uint64_t g_surfaceWidth = 1920;
static uint64_t g_surfaceHeight = 1080;
static napi_ref g_exportsRef = nullptr;  // exports 持久引用, 用于延迟 XComponent 查询
static bool g_surfaceIdWindowOwned = false;
// SurfaceId/native-window state is process-wide while renderer instances are
// per-session. Serialize compound replacement/ownership operations so a late
// renderer destructor cannot observe half of a new PIP surface binding.
static std::mutex g_surfaceStateMutex;
// A renderer context can outlive the active renderer during a fast PIP
// transfer. Only the context that currently owns this token may clear the
// process-wide SurfaceId window when it is destroyed.
static std::atomic<int64_t> g_surfaceOwnerHandle {0};
static std::atomic<bool> g_surfaceDetached {false};
static std::atomic<uint64_t> g_processSurfaceWindowGeneration {0};
static std::atomic<uint64_t> g_rendererGeneration {1};
// Auxiliary canvases are exact-handle resources and must never invalidate the
// process-global interactive renderer generation merely by being created.
static std::atomic<uint64_t> g_auxRendererGeneration {1};
static constexpr double kMaxCanvasScale = 12.0;

// EGL_DEFAULT_DISPLAY is a process connection even though contexts and
// window surfaces are renderer-local. Keep a single initialize/terminate
// owner so destroying an auxiliary canvas cannot terminate the interactive
// canvas's live contexts. A detached ArkUI window leaves EGL-owned objects in
// an implementation-defined state; in that case retain the process display
// until process exit, matching the previous fail-safe that skipped terminate.
static std::mutex g_eglDisplayMutex;
static EGLDisplay g_sharedEglDisplay = EGL_NO_DISPLAY;
static size_t g_sharedEglDisplayRefs = 0;
static bool g_sharedEglDisplayTerminateDeferred = false;
static EGLint g_sharedEglMajor = 0;
static EGLint g_sharedEglMinor = 0;

static bool AcquireSharedEglDisplay(
    EGLDisplay& display, EGLint& major, EGLint& minor) {
    std::lock_guard<std::mutex> lock(g_eglDisplayMutex);
    if (g_sharedEglDisplay == EGL_NO_DISPLAY) {
        const EGLDisplay candidate = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (candidate == EGL_NO_DISPLAY) {
            return false;
        }
        EGLint initializedMajor = 0;
        EGLint initializedMinor = 0;
        if (!eglInitialize(candidate, &initializedMajor, &initializedMinor)) {
            return false;
        }
        g_sharedEglDisplay = candidate;
        g_sharedEglMajor = initializedMajor;
        g_sharedEglMinor = initializedMinor;
        g_sharedEglDisplayTerminateDeferred = false;
    }
    ++g_sharedEglDisplayRefs;
    display = g_sharedEglDisplay;
    major = g_sharedEglMajor;
    minor = g_sharedEglMinor;
    OH_LOG_INFO(LOG_APP,
        "[GL] acquire shared EGLDisplay refs=%{public}zu deferred=%{public}d",
        g_sharedEglDisplayRefs,
        g_sharedEglDisplayTerminateDeferred ? 1 : 0);
    return true;
}

static void ReleaseSharedEglDisplay(EGLDisplay display, bool safeToTerminate) {
    if (display == EGL_NO_DISPLAY) {
        return;
    }
    std::lock_guard<std::mutex> lock(g_eglDisplayMutex);
    if (display != g_sharedEglDisplay || g_sharedEglDisplayRefs == 0) {
        OH_LOG_WARN(LOG_APP,
            "[GL] reject mismatched shared EGLDisplay release display=%{public}p shared=%{public}p refs=%{public}zu",
            reinterpret_cast<void*>(display),
            reinterpret_cast<void*>(g_sharedEglDisplay),
            g_sharedEglDisplayRefs);
        return;
    }
    if (!safeToTerminate) {
        g_sharedEglDisplayTerminateDeferred = true;
    }
    --g_sharedEglDisplayRefs;
    OH_LOG_INFO(LOG_APP,
        "[GL] release shared EGLDisplay refs=%{public}zu deferred=%{public}d",
        g_sharedEglDisplayRefs,
        g_sharedEglDisplayTerminateDeferred ? 1 : 0);
    if (g_sharedEglDisplayRefs == 0 &&
        !g_sharedEglDisplayTerminateDeferred) {
        if (eglTerminate(g_sharedEglDisplay)) {
            g_sharedEglDisplay = EGL_NO_DISPLAY;
            g_sharedEglMajor = 0;
            g_sharedEglMinor = 0;
        } else {
            g_sharedEglDisplayTerminateDeferred = true;
            OH_LOG_WARN(LOG_APP,
                "[GL] shared eglTerminate failed, retaining process display error=%{public}x",
                eglGetError());
        }
    }
}

bool AcquireSharedEglDisplayLease(EGLDisplay& display) {
    EGLint major = 0;
    EGLint minor = 0;
    return AcquireSharedEglDisplay(display, major, minor);
}

void ReleaseSharedEglDisplayLease(EGLDisplay display) {
    ReleaseSharedEglDisplay(display, true);
}
void ReleaseSharedEglDisplayLease(EGLDisplay display,bool safeToTerminate) {
    ReleaseSharedEglDisplay(display,safeToTerminate);
}

static uint64_t AdvanceRendererGeneration() {
    return g_rendererGeneration.fetch_add(1, std::memory_order_acq_rel) + 1;
}

static uint64_t NextAuxRendererGeneration() {
    uint64_t generation =
        g_auxRendererGeneration.fetch_add(1, std::memory_order_relaxed) + 1;
    if (generation == 0U) {
        generation =
            g_auxRendererGeneration.fetch_add(1, std::memory_order_relaxed) + 1;
    }
    return generation;
}

[[maybe_unused]] static void OnSurfaceCreatedCB(OH_NativeXComponent* component, void* window);
[[maybe_unused]] static void OnSurfaceChangedCB(OH_NativeXComponent* component, void* window);
[[maybe_unused]] static void OnSurfaceDestroyedCB(OH_NativeXComponent* component, void* window);
[[maybe_unused]] static void DispatchTouchEventStub(OH_NativeXComponent* component, void* window);

static bool TryLoadNativeXComponent(napi_env env, napi_value exports, const char* source) {
    if (g_xc != nullptr) {
        return true;
    }

    napi_value xcObj = nullptr;
    napi_status status = napi_get_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &xcObj);
    if (status != napi_ok || xcObj == nullptr) {
        OH_LOG_INFO(LOG_APP, "[GL-DIAG] %{public}s: 未找到 %{public}s", source, OH_NATIVE_XCOMPONENT_OBJ);
        return false;
    }

    // API 23 中 OH_NATIVE_XCOMPONENT_OBJ 是 napi_object, 官方示例要求用 napi_unwrap 提取。
    status = napi_unwrap(env, xcObj, reinterpret_cast<void**>(&g_xc));
    if (status != napi_ok || g_xc == nullptr) {
        napi_valuetype type;
        napi_typeof(env, xcObj, &type);
        OH_LOG_WARN(LOG_APP, "[GL-DIAG] %{public}s: napi_unwrap XComponent 失败 status=%{public}d type=%{public}d",
                    source, status, type);
        return false;
    }

    char idStr[OH_XCOMPONENT_ID_LEN_MAX + 1] = {0};
    uint64_t idSize = OH_XCOMPONENT_ID_LEN_MAX + 1;
    int32_t ret = OH_NativeXComponent_GetXComponentId(g_xc, idStr, &idSize);
    if (ret != OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
        OH_LOG_WARN(LOG_APP, "[GL-DIAG] %{public}s: GetXComponentId 失败 ret=%{public}d", source, ret);
    } else {
        OH_LOG_INFO(LOG_APP, "[GL-DIAG] %{public}s: GetXComponentId=%{public}s", source, idStr);
    }
    return true;
}

static bool RegisterXComponentCallbacks(const char* source) {
    if (g_xc == nullptr) {
        return false;
    }

    // ⚠ 不注册 OH_NativeXComponent_RegisterCallback。
    // 原因:
    //   1. 框架在 libraryname 触发 RendererNapi::Init 之前就已派发 OnSurfaceCreated,
    //      回调永远晚 1ms (竞态不可修复)
    //   2. 注册后 OnSurfaceDestroyed 触发框架内部 SIGSEGV@0x0 崩溃
    //      (XComponentPattern::OnSurfaceDestroyed+632, 框架 bug, 非我们回调导致)
    //   3. ArkTS XComponentController.onSurfaceCreated 在 API 23 设备不触发
    //
    // 替代方案: ArkTS onLoad → pollSurfaceId() → getXComponentSurfaceId() 轮询获取 surfaceId,
    //          然后通过 setXComponentSurfaceId NAPI 创建 NativeWindow
    OH_LOG_INFO(LOG_APP, "[GL] %{public}s: XComponent 已获取 (id=rdpSurface),"
                " 窗口生命周期由 ArkTS SurfaceId 轮询驱动", source);
    OH_LOG_INFO(LOG_APP, "[GL-DIAG] g_surfaceReady=%{public}d g_nativeWindow=%{public}p",
                g_surfaceReady.load(std::memory_order_acquire) ? 1 : 0,
                reinterpret_cast<void*>(g_nativeWindow));
    return true;
}

static bool SetNativeWindowFromSurfaceId(const char* surfaceId, int width, int height) {
    if (surfaceId == nullptr || surfaceId[0] == '\0') {
        OH_LOG_WARN(LOG_APP, "[GL] setXComponentSurfaceId: surfaceId 为空");
        return false;
    }
    std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
    uint64_t id = strtoull(surfaceId, nullptr, 10);
    const bool hasNativeWindow = g_nativeWindow != 0;
    const bool replaceWindow = Render::ShouldReplaceSurfaceWindow(
        hasNativeWindow, g_surfaceId, id,
        g_surfaceDetached.load(std::memory_order_acquire));
    if (!replaceWindow) {
        g_surfaceReady.store(true, std::memory_order_release);
        if (width > 0) { g_surfaceWidth = static_cast<uint64_t>(width); }
        if (height > 0) { g_surfaceHeight = static_cast<uint64_t>(height); }
        OH_LOG_INFO(LOG_APP, "[GL] setXComponentSurfaceId: reuse surfaceId=%{public}s win=%{public}p size=%{public}llux%{public}llu",
                    surfaceId,
                    reinterpret_cast<void*>(g_nativeWindow),
                    static_cast<unsigned long long>(g_surfaceWidth),
                    static_cast<unsigned long long>(g_surfaceHeight));
        return true;
    }

    if (hasNativeWindow) {
        // ArkUI 托管 SurfaceId 创建的 NativeWindow 生命周期；后台 detach 后只丢弃裸指针，
        // 重新从当前 SurfaceId 获取可用于 eglCreateWindowSurface 的窗口。
        OH_LOG_WARN(LOG_APP,
                    "[GL] setXComponentSurfaceId: replace stale window oldSurfaceId=%{public}llu newSurfaceId=%{public}s detached=%{public}d win=%{public}p",
                    static_cast<unsigned long long>(g_surfaceId),
                    surfaceId,
                    g_surfaceDetached.load(std::memory_order_acquire) ? 1 : 0,
                    reinterpret_cast<void*>(g_nativeWindow));
        g_nativeWindow = 0;
        g_surfaceReady.store(false, std::memory_order_release);
        g_surfaceIdWindowOwned = false;
        g_surfaceOwnerHandle.store(0, std::memory_order_release);
        g_surfaceDetached.store(true, std::memory_order_release);
        g_processSurfaceWindowGeneration.fetch_add(1, std::memory_order_acq_rel);
        AdvanceRendererGeneration();
    }

    OHNativeWindow* window = nullptr;
    int32_t ret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(id, &window);
    if (ret != 0 || window == nullptr) {
        OH_LOG_ERROR(LOG_APP, "[GL] setXComponentSurfaceId: surfaceId=%{public}s 创建 NativeWindow 失败 ret=%{public}d",
                     surfaceId, ret);
        return false;
    }

    g_nativeWindow = reinterpret_cast<EGLNativeWindowType>(window);
    g_surfaceId = id;
    g_surfaceReady.store(true, std::memory_order_release);
    g_surfaceIdWindowOwned = true;
    g_surfaceOwnerHandle.store(0, std::memory_order_release);
    g_surfaceDetached.store(false, std::memory_order_release);
    g_processSurfaceWindowGeneration.fetch_add(1, std::memory_order_acq_rel);
    AdvanceRendererGeneration();
    if (width > 0) { g_surfaceWidth = static_cast<uint64_t>(width); }
    if (height > 0) { g_surfaceHeight = static_cast<uint64_t>(height); }
    OH_LOG_INFO(LOG_APP, "[GL] setXComponentSurfaceId: surfaceId=%{public}s win=%{public}p size=%{public}llux%{public}llu",
                surfaceId, window,
                static_cast<unsigned long long>(g_surfaceWidth),
                static_cast<unsigned long long>(g_surfaceHeight));
    return true;
}

[[maybe_unused]] static void OnSurfaceCreatedCB(OH_NativeXComponent* component, void* window) {
    (void)component;
    std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
    if (g_surfaceIdWindowOwned && g_nativeWindow != 0) {
        OH_LOG_INFO(LOG_APP, "[GL] XComponent SurfaceCreated: 保留 SurfaceId window=%{public}p callbackWin=%{public}p size=%{public}llux%{public}llu",
                    reinterpret_cast<void*>(g_nativeWindow), window,
                    static_cast<unsigned long long>(g_surfaceWidth),
                    static_cast<unsigned long long>(g_surfaceHeight));
        const bool wasDetached = g_surfaceDetached.exchange(false, std::memory_order_acq_rel);
        g_surfaceReady.store(true, std::memory_order_release);
        if (wasDetached) {
            AdvanceRendererGeneration();
        }
        return;
    }
    if (window == nullptr) {
        OH_LOG_WARN(LOG_APP, "[GL] XComponent SurfaceCreated: window 为空, 等待 SurfaceId 回调");
        return;
    }
    g_nativeWindow = reinterpret_cast<EGLNativeWindowType>(window);
    g_surfaceId = 0;
    g_surfaceReady.store(true, std::memory_order_release);
    g_surfaceDetached.store(false, std::memory_order_release);
    g_processSurfaceWindowGeneration.fetch_add(1, std::memory_order_acq_rel);
    AdvanceRendererGeneration();
    OH_LOG_INFO(LOG_APP, "[GL] XComponent SurfaceCreated: win=%{public}p size deferred %{public}llux%{public}llu",
                window,
                static_cast<unsigned long long>(g_surfaceWidth),
                static_cast<unsigned long long>(g_surfaceHeight));
}

[[maybe_unused]] static void OnSurfaceChangedCB(OH_NativeXComponent* component, void* window) {
    (void)component;
    std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
    OH_LOG_INFO(LOG_APP, "[GL] XComponent SurfaceChanged: win=%{public}p size deferred %{public}llux%{public}llu",
                window,
                static_cast<unsigned long long>(g_surfaceWidth),
                static_cast<unsigned long long>(g_surfaceHeight));
}

// 空实现 stub — 防止 DispatchTouchEvent=NULL 导致框架 OnSurfaceDestroyed 中调用 NULL 指针崩溃
[[maybe_unused]] static void DispatchTouchEventStub(OH_NativeXComponent* component, void* window) {
    (void)component;
    (void)window;
}

[[maybe_unused]] static void OnSurfaceDestroyedCB(OH_NativeXComponent* component, void* window) {
    (void)component;
    (void)window;
    std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
    // 仅重置 flag — 不调用任何框架 API 避免触发框架内部崩溃路径
    OH_LOG_INFO(LOG_APP, "[GL] XComponent SurfaceDestroyed (win=%{public}p owned=%{public}d)",
                window, g_surfaceIdWindowOwned ? 1 : 0);
    g_surfaceReady.store(false, std::memory_order_release);
    g_surfaceDetached.store(true, std::memory_order_release);
    g_surfaceOwnerHandle.store(0, std::memory_order_release);
    g_processSurfaceWindowGeneration.fetch_add(1, std::memory_order_acq_rel);
    AdvanceRendererGeneration();
    // 注意: 不在这里销毁 NativeWindow — 框架会在 detach 后自行清理。
    // 如果 SurfaceId 创建的 window 需要销毁, 由 ArkTS 侧 onSurfaceDestroyed 触发。
}

static void MarkXComponentSurfaceDestroyed(const char* source) {
    std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
    OH_LOG_INFO(LOG_APP, "[GL] %{public}s: mark surface destroyed win=%{public}p owned=%{public}d",
                source,
                reinterpret_cast<void*>(g_nativeWindow),
                g_surfaceIdWindowOwned ? 1 : 0);
    g_surfaceReady.store(false, std::memory_order_release);
    g_surfaceDetached.store(true, std::memory_order_release);
    g_surfaceOwnerHandle.store(0, std::memory_order_release);
    g_processSurfaceWindowGeneration.fetch_add(1, std::memory_order_acq_rel);
    AdvanceRendererGeneration();
    // API 23 上 SurfaceId/native window 由 ArkUI XComponent 生命周期托管。
    // detach 后继续持有这个裸指针容易在 egl/native window 释放路径触发 vendor double free。
    g_nativeWindow = 0;
    g_surfaceId = 0;
    g_surfaceIdWindowOwned = false;
}

// ============================================================
// 着色器源码
// ============================================================

/** 顶点着色器 — 全屏四边形直通 */
static const char* VERTEX_SHADER = R"(#version 300 es
precision mediump float;
layout(location = 0) in vec2 aPosition;
layout(location = 1) in vec2 aTexCoord;
out vec2 vTexCoord;
uniform int uCanvasRotation;
uniform int uCanvasFlipX;
uniform int uCanvasFlipY;

vec2 canvasTexCoord(vec2 coord) {
    vec2 rotated = coord;
    if (uCanvasRotation == 1) {
        rotated = vec2(coord.y, 1.0 - coord.x);
    } else if (uCanvasRotation == 2) {
        rotated = vec2(1.0 - coord.x, 1.0 - coord.y);
    } else if (uCanvasRotation == 3) {
        rotated = vec2(1.0 - coord.y, coord.x);
    }
    if (uCanvasFlipX != 0) {
        rotated.x = 1.0 - rotated.x;
    }
    if (uCanvasFlipY != 0) {
        rotated.y = 1.0 - rotated.y;
    }
    return rotated;
}

void main() {
    gl_Position = vec4(aPosition, 0.0, 1.0);
    vTexCoord = canvasTexCoord(aTexCoord);
}
)";

/** NativeImage OES vertex shader — applies an explicit presentation transform. */
static const char* VERTEX_SHADER_OES = R"(#version 300 es
precision mediump float;
layout(location = 0) in vec2 aPosition;
layout(location = 1) in vec2 aTexCoord;
out vec2 vTexCoord;
uniform mat4 uTexTransform;
uniform int uCanvasRotation;
uniform int uCanvasFlipX;
uniform int uCanvasFlipY;

vec2 canvasTexCoord(vec2 coord) {
    vec2 rotated = coord;
    if (uCanvasRotation == 1) {
        rotated = vec2(coord.y, 1.0 - coord.x);
    } else if (uCanvasRotation == 2) {
        rotated = vec2(1.0 - coord.x, 1.0 - coord.y);
    } else if (uCanvasRotation == 3) {
        rotated = vec2(1.0 - coord.y, coord.x);
    }
    if (uCanvasFlipX != 0) {
        rotated.x = 1.0 - rotated.x;
    }
    if (uCanvasFlipY != 0) {
        rotated.y = 1.0 - rotated.y;
    }
    return rotated;
}

void main() {
    gl_Position = vec4(aPosition, 0.0, 1.0);
    vTexCoord = (uTexTransform * vec4(canvasTexCoord(aTexCoord), 0.0, 1.0)).xy;
}
)";

/**
 * 片段着色器 — NV12→RGB 转换 + 外部纹理采样
 *
 * NV12 格式：Y 平面全分辨率 + UV 交错平面半分辨率
 * 此着色器假设输入为单纹理的亮度和色度数据
 *
 * 简化版：直接采样外部 OES 纹理 (用于非 NV12 或已预转换的纹理)
 * 完整 NV12 版本需要两个纹理采样器和 YUV→RGB 矩阵
 */
static const char* FRAGMENT_SHADER_SIMPLE = R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision mediump float;
in vec2 vTexCoord;
out vec4 fragColor;
uniform samplerExternalOES uTexture;

void main() {
    fragColor = texture(uTexture, vTexCoord);
}
)";

/** BGRA→RGB 片段着色器 (RDP GDI 原始像素直出) */
static const char* FRAGMENT_SHADER_BGRA = R"(#version 300 es
precision mediump float;
in vec2 vTexCoord;
out vec4 fragColor;
uniform sampler2D uTexture;

void main() {
    vec4 bgra = texture(uTexture, vTexCoord);
    fragColor = vec4(bgra.b, bgra.g, bgra.r, bgra.a);
}
)";

/** Picture transition overlay: covers the picture outside an opening circle (frame_motion_policy.h). */
static const char* VERTEX_SHADER_MOTION = R"(#version 300 es
layout(location = 0) in vec2 aPosition;
void main() {
    gl_Position = vec4(aPosition, 0.0, 1.0);
}
)";

/**
 * Premultiplied output for glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA). Outside the circle: black or the kept
 * picture. Inside: optionally a blurred copy of this frame. Ring and dot are added light. Texture coordinates come
 * from gl_FragCoord, matching the bottom-left origin of the framebuffer blits.
 */
static const char* FRAGMENT_SHADER_MOTION = R"(#version 300 es
precision highp float;
out vec4 fragColor;
uniform vec2 uSize;
uniform vec2 uCenter;
uniform float uRadius;
uniform float uFeather;
uniform float uRing;
uniform float uDotRadius;
uniform float uDotAlpha;
uniform float uBlur;
uniform vec2 uBlurTexel;
uniform int uOutsideSnapshot;
uniform float uCrossfadeAlpha;
uniform vec4 uSnapshotMap;  // crossfade: snapshot uv = fragCoord * xy + zw (the kept picture in the current viewport)
uniform sampler2D uSnapshot;
uniform sampler2D uBlurred;

void main() {
    vec2 frag = gl_FragCoord.xy;
    vec2 uv = frag / uSize;
    if (uCrossfadeAlpha > 0.001) {
        vec2 snapUv = frag * uSnapshotMap.xy + uSnapshotMap.zw;
        if (snapUv.x < 0.0 || snapUv.y < 0.0 || snapUv.x > 1.0 || snapUv.y > 1.0) {
            fragColor = vec4(0.0);
            return;
        }
        vec3 snap = texture(uSnapshot, snapUv).rgb;
        fragColor = vec4(snap * uCrossfadeAlpha, uCrossfadeAlpha);
        return;
    }
    vec2 p = vec2(frag.x, uSize.y - frag.y);
    float d = distance(p, uCenter);
    float inside = uRadius <= 0.0 ? 0.0 : 1.0 - smoothstep(max(uRadius - uFeather, 0.0), uRadius, d);
    float outside = 1.0 - inside;
    vec3 outsideColor = uOutsideSnapshot != 0 ? texture(uSnapshot, uv).rgb : vec3(0.0);
    vec3 rgb = outsideColor * outside;
    float alpha = outside;
    if (uBlur > 0.0 && inside > 0.0) {
        vec3 blurred = vec3(0.0);
        for (int i = -1; i <= 1; ++i) {
            for (int j = -1; j <= 1; ++j) {
                blurred += texture(uBlurred, uv + vec2(float(i), float(j)) * uBlurTexel * 1.5).rgb;
            }
        }
        float k = uBlur * inside;
        rgb += blurred / 9.0 * k;
        alpha += k;
    }
    float ringRadius = max(uRadius - uFeather * 0.5, 0.0);
    float ringWidth = max(uFeather * 0.18, 2.0);
    float ringOffset = (d - ringRadius) / ringWidth;
    float glowOffset = (d - ringRadius) / (ringWidth * 4.0);
    float ring = uRing * exp(-ringOffset * ringOffset);
    float glow = uRing * 0.35 * exp(-glowOffset * glowOffset);
    float dotCore = uDotAlpha * (1.0 - smoothstep(uDotRadius * 0.7, max(uDotRadius, 0.001), d));
    float dotOffset = d / (uDotRadius * 3.0 + 1.0);
    float dotGlow = uDotAlpha * 0.6 * exp(-dotOffset * dotOffset);
    vec3 blue = vec3(0.43, 0.67, 1.0);
    rgb += vec3(1.0) * (ring * 0.55 + dotCore) + blue * (glow + dotGlow);
    fragColor = vec4(rgb, clamp(alpha, 0.0, 1.0));
}
)";

/** NV12→RGB 片段着色器 (双平面) */
[[maybe_unused]] static const char* FRAGMENT_SHADER_NV12 =R"(#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision mediump float;

in vec2 vTexCoord;
out vec4 fragColor;

uniform samplerExternalOES uTextureY;   // Y 平面 (全分辨率)
uniform samplerExternalOES uTextureUV;  // UV 平面 (半分辨率)

// YUV→RGB 转换矩阵 (BT.601)
const mat3 YUV2RGB = mat3(
    1.0,       1.0,      1.0,
    0.0,      -0.34413,  1.772,
    1.402,    -0.71414,  0.0
);

void main() {
    float y  = texture(uTextureY, vTexCoord).r;
    float u  = texture(uTextureUV, vTexCoord).r - 0.5;
    float v  = texture(uTextureUV, vTexCoord).a - 0.5;

    vec3 yuv = vec3(y, u, v);
    vec3 rgb = YUV2RGB * yuv;

    fragColor = vec4(rgb, 1.0);
}
)";

// ============================================================
// 全屏四边形顶点数据
// ============================================================

// 位置 (x, y) + 纹理坐标 (u, v)
static const float QUAD_VERTICES[] = {
    // 位置         纹理坐标
    -1.0f,  1.0f,   0.0f, 0.0f,  // 左上
    -1.0f, -1.0f,   0.0f, 1.0f,  // 左下
     1.0f,  1.0f,   1.0f, 0.0f,  // 右上
     1.0f, -1.0f,   1.0f, 1.0f,  // 右下
};

// ============================================================
// GLRenderer 实现
// ============================================================

struct GLRenderer::MotionLink {
    std::mutex mutex;
    GLRenderer* renderer = nullptr;
};

namespace {
int64_t FrameMotionNowUs() {
    return std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
}  // namespace

GLRenderer::GLRenderer()
    : eglDisplay_(EGL_NO_DISPLAY), eglContext_(EGL_NO_CONTEXT),
      eglSurface_(EGL_NO_SURFACE), eglConfig_(nullptr),
      eglDisplayLeaseHeld_(false),
      shaderProgram_(0), samplerLocation_(0), oesTransformLocation_(-1),
      canvasRotationLocation_(-1), canvasFlipXLocation_(-1), canvasFlipYLocation_(-1),
      rawShaderProgram_(0), rawTexture_(0), rawSamplerLocation_(0),
      rawCanvasRotationLocation_(-1), rawCanvasFlipXLocation_(-1),
      rawCanvasFlipYLocation_(-1),
      uploadPbo_{0, 0}, uploadPboCapacity_{0, 0}, uploadPboIndex_(0),
      pboUploadEnabled_(false), pboUploadFailedLogged_(false),
      rawTextureWidth_(0), rawTextureHeight_(0),
      rawPresentationWidth_(0), rawPresentationHeight_(0),
      vbo_(0), vao_(0),
      width_(0), height_(0), sourceWidth_(0), sourceHeight_(0),
      oesSourceWidth_(0), oesSourceHeight_(0),
      presentationPath_(PresentationPath::UNKNOWN),
      lastVpX_(0), lastVpY_(0), lastVpW_(0), lastVpH_(0),
      canvasScale_(1.0), canvasPanX_(0.0), canvasPanY_(0.0),
      canvasRotationQuarterTurns_(0), canvasFlipX_(false), canvasFlipY_(false),
      canvasTransformVersion_(0), pendingCanvasScale_(1.0),
      pendingCanvasPanX_(0.0), pendingCanvasPanY_(0.0),
      pendingCanvasRotationQuarterTurns_(0), pendingCanvasFlipX_(false),
      pendingCanvasFlipY_(false),
      appliedCanvasTransformVersion_(0),
      viewportSnapshotVersion_(0), snapshotVpX_(0), snapshotVpY_(0),
      snapshotVpW_(0), snapshotVpH_(0), snapshotSourceWidth_(0),
      snapshotSourceHeight_(0), snapshotSurfaceWidth_(0), snapshotSurfaceHeight_(0),
      snapshotTransformVersion_(0), snapshotPresentedTransformVersion_(0),
      snapshotRotationQuarterTurns_(0),
      snapshotFlipX_(false), snapshotFlipY_(false),
      rawFrameCount_(0), oesFrameCount_(0), rendererHandle_(0),
      explicitNativeWindow_(nullptr), usesProcessSurface_(true),
      initialized_(false), destroying_(false),
      motionClock_(std::make_unique<Render::FrameMotionClock>()),
      motionLink_(std::make_shared<MotionLink>()) {
    motionLink_->renderer = this;
}

GLRenderer::~GLRenderer() {
    Destroy();
}

void GLRenderer::SetRendererHandle(int64_t handle) {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    rendererHandle_ = handle > 0 ? handle : 0;
}

void GLRenderer::SetRedrawCallback(std::function<void()> callback) {
    std::lock_guard<std::mutex> lock(redrawCallbackMutex_);
    redrawCallback_ = std::move(callback);
}

void GLRenderer::SetSessionRedrawCallback(std::function<void()> callback) {
    std::lock_guard<std::mutex> lock(redrawCallbackMutex_);
    sessionRedrawCallback_ = std::move(callback);
}

void GLRenderer::SetActivePresentationPath(ActivePresentationPath path) {
    activePresentationPath_.store(static_cast<uint8_t>(path), std::memory_order_release);
}

GLRenderer::ActivePresentationPath GLRenderer::GetActivePresentationPath() const {
    return static_cast<ActivePresentationPath>(activePresentationPath_.load(std::memory_order_acquire));
}

void GLRenderer::RequestRedraw() {
    std::function<void()> decoderCallback;
    std::function<void()> sessionCallback;
    {
        std::lock_guard<std::mutex> lock(redrawCallbackMutex_);
        decoderCallback = redrawCallback_;
        sessionCallback = sessionRedrawCallback_;
    }
    const ActivePresentationPath path = GetActivePresentationPath();
    if (decoderCallback && path != ActivePresentationPath::RawBgra) {
        decoderCallback();
    }
    if (sessionCallback && path != ActivePresentationPath::Oes) {
        sessionCallback();
    }
}

uint64_t GLRenderer::RequestFrameCapture(int maxEdge) {
    uint64_t token = 0;
    {
        std::lock_guard<std::mutex> lock(captureMutex_);
        token = ++captureNextToken_;
        captureRequestToken_ = token;
        captureMaxEdge_ = std::clamp(maxEdge, 1, 4096);
    }
    // A still desktop sends no frame; the redraw presents the retained one so the capture is answered.
    RequestRedraw();
    return token;
}

bool GLRenderer::WaitFrameCapture(uint64_t token, int timeoutMs, std::vector<uint8_t>& rgba,
                                  int& width, int& height) {
    std::unique_lock<std::mutex> lock(captureMutex_);
    captureCv_.wait_for(lock, std::chrono::milliseconds(std::max(100, timeoutMs)),
        [this, token]() { return captureDoneToken_ >= token; });
    if (captureDoneToken_ != token || capturePixels_.empty()) {
        if (captureRequestToken_ == token) { captureRequestToken_ = 0; }
        return false;
    }
    rgba.swap(capturePixels_);
    width = captureWidth_;
    height = captureHeight_;
    capturePixels_.clear();
    return true;
}

void GLRenderer::CaptureIfRequestedLocked(bool oes, GLuint texture, int width, int height,
                                          const Render::NativeImageTransform* transform) {
    uint64_t token = 0;
    int maxEdge = 4096;
    {
        std::lock_guard<std::mutex> lock(captureMutex_);
        if (captureRequestToken_ == 0 || captureRequestToken_ == captureDoneToken_) { return; }
        token = captureRequestToken_;
        maxEdge = captureMaxEdge_;
    }
    std::vector<uint8_t> pixels;
    int outW = 0;
    int outH = 0;
    bool ok = false;
    const GLuint program = oes ? shaderProgram_ : rawShaderProgram_;
    if (texture != 0 && program != 0 && width > 0 && height > 0 && (!oes || transform != nullptr)) {
        const double scale = std::min(1.0, static_cast<double>(maxEdge) / std::max(width, height));
        outW = std::max(1, static_cast<int>(width * scale));
        outH = std::max(1, static_cast<int>(height * scale));
        GLuint target = 0;
        GLuint framebuffer = 0;
        glGenTextures(1, &target);
        glBindTexture(GL_TEXTURE_2D, target);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, outW, outH, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        glGenFramebuffers(1, &framebuffer);
        glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, target, 0);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) {
            glViewport(0, 0, outW, outH);
            glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
            glClear(GL_COLOR_BUFFER_BIT);
            glUseProgram(program);
            glActiveTexture(GL_TEXTURE0);
            // The remote picture as it is: no local rotation or flips (the next frame sets its own uniforms again).
            if (oes) {
                glBindTexture(GL_TEXTURE_EXTERNAL_OES, texture);
                glUniform1i(samplerLocation_, 0);
                glUniform1i(canvasRotationLocation_, 0);
                glUniform1i(canvasFlipXLocation_, 0);
                glUniform1i(canvasFlipYLocation_, 0);
                glUniformMatrix4fv(oesTransformLocation_, 1, GL_FALSE, transform->data());
            } else {
                glBindTexture(GL_TEXTURE_2D, texture);
                glUniform1i(rawSamplerLocation_, 0);
                if (rawCanvasRotationLocation_ >= 0) { glUniform1i(rawCanvasRotationLocation_, 0); }
                if (rawCanvasFlipXLocation_ >= 0) { glUniform1i(rawCanvasFlipXLocation_, 0); }
                if (rawCanvasFlipYLocation_ >= 0) { glUniform1i(rawCanvasFlipYLocation_, 0); }
            }
            glBindVertexArray(vao_);
            glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
            glBindVertexArray(0);
            const size_t rowBytes = static_cast<size_t>(outW) * 4U;
            std::vector<uint8_t> bottomUp(rowBytes * static_cast<size_t>(outH));
            glPixelStorei(GL_PACK_ALIGNMENT, 1);
            glReadPixels(0, 0, outW, outH, GL_RGBA, GL_UNSIGNED_BYTE, bottomUp.data());
            ok = glGetError() == GL_NO_ERROR;
            if (ok) {
                // glReadPixels starts at the bottom row; the picture's top row comes first in the result.
                pixels.resize(bottomUp.size());
                for (int row = 0; row < outH; ++row) {
                    std::memcpy(pixels.data() + static_cast<size_t>(row) * rowBytes,
                                bottomUp.data() + static_cast<size_t>(outH - 1 - row) * rowBytes, rowBytes);
                }
            }
        }
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &framebuffer);
        glDeleteTextures(1, &target);
    }
    {
        std::lock_guard<std::mutex> lock(captureMutex_);
        captureDoneToken_ = token;
        if (captureRequestToken_ == token) { captureRequestToken_ = 0; }
        capturePixels_ = ok ? std::move(pixels) : std::vector<uint8_t>();
        captureWidth_ = ok ? outW : 0;
        captureHeight_ = ok ? outH : 0;
    }
    captureCv_.notify_all();
    OH_LOG_INFO(LOG_APP, "[GL] frame capture path=%{public}s source=%{public}dx%{public}d out=%{public}dx%{public}d ok=%{public}d",
                oes ? "oes" : "raw", width, height, outW, outH, ok ? 1 : 0);
}

void GLRenderer::ApplyPendingCanvasTransformLocked() {
    for (;;) {
        const uint64_t before = canvasTransformVersion_.load(std::memory_order_acquire);
        if ((before & 1U) != 0U || before == appliedCanvasTransformVersion_) {
            return;
        }
        const double scale = pendingCanvasScale_.load(std::memory_order_relaxed);
        const double panX = pendingCanvasPanX_.load(std::memory_order_relaxed);
        const double panY = pendingCanvasPanY_.load(std::memory_order_relaxed);
        const int rotation = pendingCanvasRotationQuarterTurns_.load(std::memory_order_relaxed);
        const bool flipX = pendingCanvasFlipX_.load(std::memory_order_relaxed);
        const bool flipY = pendingCanvasFlipY_.load(std::memory_order_relaxed);
        // Pair with the publisher's release fence through the payload atomics.
        // Seeing any newer payload must make the final sequence check retry.
        std::atomic_thread_fence(std::memory_order_acquire);
        const uint64_t after = canvasTransformVersion_.load(std::memory_order_acquire);
        if (before != after || (after & 1U) != 0U) {
            continue;
        }
        canvasScale_ = scale;
        canvasPanX_ = panX;
        canvasPanY_ = panY;
        canvasRotationQuarterTurns_ = rotation;
        canvasFlipX_ = flipX;
        canvasFlipY_ = flipY;
        appliedCanvasTransformVersion_ = after;
        return;
    }
}

bool GLRenderer::IsProcessSurfaceSuperseded() const {
    return usesProcessSurface_ && eglNativeWindow_ != nullptr &&
        (boundProcessSurfaceGeneration_ == 0 ||
         boundProcessSurfaceGeneration_ !=
             g_processSurfaceWindowGeneration.load(std::memory_order_acquire));
}

bool GLRenderer::MakeCurrent() {
    if (eglDisplay_ == EGL_NO_DISPLAY || eglSurface_ == EGL_NO_SURFACE ||
        eglContext_ == EGL_NO_CONTEXT) {
        OH_LOG_WARN(LOG_APP, "[GL] eglMakeCurrent skipped: EGL not ready");
        return false;
    }
    if (OwnSurfaceDetached() ||
        (usesProcessSurface_ &&
         (g_surfaceDetached.load(std::memory_order_acquire) || IsProcessSurfaceSuperseded()))) {
        OH_LOG_WARN(LOG_APP, "[GL] eglMakeCurrent skipped: XComponent surface already detached");
        return false;
    }
    // The hardware decoder render thread intentionally retains this context
    // between NativeImage frames. Rebinding an already-current context for
    // both UpdateSurfaceImage and RenderFrame creates redundant native-fence
    // work on the PC graphics stack and can turn a quiet 2 fps stream into a
    // visible half-second delay. RAW/software callers release after each draw
    // and therefore keep their existing behavior.
    if (eglGetCurrentDisplay() == eglDisplay_ &&
        eglGetCurrentContext() == eglContext_ &&
        eglGetCurrentSurface(EGL_DRAW) == eglSurface_ &&
        eglGetCurrentSurface(EGL_READ) == eglSurface_) {
        return true;
    }
    if (!eglMakeCurrent(eglDisplay_, eglSurface_, eglSurface_, eglContext_)) {
        OH_LOG_WARN(LOG_APP, "[GL] eglMakeCurrent failed: %{public}x", eglGetError());
        return false;
    }
    return true;
}

void GLRenderer::ReleaseCurrent() {
    if (eglDisplay_ != EGL_NO_DISPLAY) {
        eglMakeCurrent(eglDisplay_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    }
}

int GLRenderer::Init(const std::string& xcomponentId, int width, int height, bool offscreen) {
    OH_LOG_INFO(LOG_APP, "[GL] 初始化渲染器: %{public}s, %{public}dx%{public}d",
                xcomponentId.c_str(), width, height);
    if (motionLink_) {
        // A renderer initialised again after Destroy() takes its vsync tick back.
        std::lock_guard<std::mutex> linkLock(motionLink_->mutex);
        motionLink_->renderer = this;
    }

    width_ = width;
    height_ = height;
    // Do not publish the local surface as remote source geometry. ArkTS uses
    // this snapshot for RustDesk display synchronization; before the first
    // frame the source is intentionally unknown and the page uses its own
    // protocol geometry fallback.
    sourceWidth_ = 0;
    sourceHeight_ = 0;
    rawPresentationWidth_ = 0;
    rawPresentationHeight_ = 0;
    rawDecodedSize_ = {0, 0};
    oesSourceWidth_ = 0;
    oesSourceHeight_ = 0;
    presentationPath_ = PresentationPath::UNKNOWN;
    oesRetainedTexture_ = 0;
    PublishViewportSnapshot(0, 0, width, height);

    const int eglResult = InitEGL(xcomponentId, offscreen);
    if (eglResult != 0) {
        OH_LOG_ERROR(LOG_APP, "[GL] EGL initialization failed code=%{public}d", eglResult);
        return eglResult;
    }

    if (!InitGL()) {
        OH_LOG_ERROR(LOG_APP, "[GL] OpenGL 初始化失败");
        return -2;
    }

    initialized_ = true;
    // 初始化在 UI/NAPI 线程完成；释放上下文，后续由实际渲染线程按帧绑定。
    ReleaseCurrent();
    OH_LOG_INFO(LOG_APP, "[GL] 渲染器初始化成功");
    return 0;
}

int GLRenderer::InitEGL(const std::string& xcomponentId, bool offscreen) {
    EGLint major = 0;
    EGLint minor = 0;
    if (!AcquireSharedEglDisplay(eglDisplay_, major, minor)) {
        OH_LOG_ERROR(LOG_APP,
            "[GL] acquire/initialize shared EGLDisplay 失败: %{public}x",
            eglGetError());
        return -1;
    }
    eglDisplayLeaseHeld_ = true;
    OH_LOG_INFO(LOG_APP, "[GL] EGL 版本 %{public}d.%{public}d", major, minor);

    // 选择 EGL 配置
    EGLint configAttribs[] = {
        EGL_SURFACE_TYPE,    offscreen ? EGL_PBUFFER_BIT : EGL_WINDOW_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
        EGL_RED_SIZE,        8,
        EGL_GREEN_SIZE,      8,
        EGL_BLUE_SIZE,       8,
        EGL_ALPHA_SIZE,      8,
        EGL_DEPTH_SIZE,      0,
        EGL_STENCIL_SIZE,    0,
        EGL_NONE
    };

    EGLint numConfigs;
    if (!eglChooseConfig(eglDisplay_, configAttribs, &eglConfig_, 1, &numConfigs) ||
        numConfigs < 1) {
        OH_LOG_ERROR(LOG_APP, "[GL] eglChooseConfig 失败: %{public}x", eglGetError());
        return -1;
    }

    // 创建 EGL 上下文 (OpenGL ES 3.0)
    EGLint contextAttribs[] = {
        EGL_CONTEXT_CLIENT_VERSION, 3,
        EGL_NONE
    };
    eglContext_ = eglCreateContext(eglDisplay_, eglConfig_,
                                    EGL_NO_CONTEXT, contextAttribs);
    if (eglContext_ == EGL_NO_CONTEXT) {
        OH_LOG_ERROR(LOG_APP, "[GL] eglCreateContext 失败: %{public}x", eglGetError());
        return -1;
    }

    // A numeric XComponent SurfaceId owns a renderer-local NativeWindow. This
    // is the multi-canvas path: no second renderer may overwrite the legacy
    // process-wide page/PIP surface binding.
    bool surfaceReady = false;
    EGLNativeWindowType nativeWindow = 0;
    uint64_t surfaceWidth = 0;
    uint64_t surfaceHeight = 0;
    char* surfaceEnd = nullptr;
    const unsigned long long parsedSurfaceId = xcomponentId.empty() ? 0ULL :
        std::strtoull(xcomponentId.c_str(), &surfaceEnd, 10);
    const bool explicitSurface = parsedSurfaceId > 0ULL && surfaceEnd != nullptr &&
        *surfaceEnd == '\0';
    boundProcessSurfaceGeneration_ = 0;
    offscreen_ = offscreen;
    if (offscreen) {
        usesProcessSurface_ = false;
        followsProcessSurface_ = false;
    } else if (explicitSurface) {
        const uint64_t targetSurfaceId = static_cast<uint64_t>(parsedSurfaceId);
        {
            // When the caller already bound this SurfaceId via setXComponentSurfaceId()
            // (foreground restore / PiP transfer), reuse the single live process NativeWindow
            // instead of creating a second OHNativeWindow producer on the same BufferQueue.
            std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
            if (targetSurfaceId == g_surfaceId.load(std::memory_order_acquire) &&
                g_surfaceReady.load(std::memory_order_acquire) &&
                !g_surfaceDetached.load(std::memory_order_acquire) &&
                g_nativeWindow != 0) {
                usesProcessSurface_ = true;
                followsProcessSurface_ = true;
                boundProcessSurfaceGeneration_ =
                    g_processSurfaceWindowGeneration.load(std::memory_order_acquire);
                nativeWindow = g_nativeWindow;
                surfaceReady = true;
                surfaceWidth = width_ > 0 ? static_cast<uint64_t>(width_) : g_surfaceWidth;
                surfaceHeight = height_ > 0 ? static_cast<uint64_t>(height_) : g_surfaceHeight;
                OH_LOG_INFO(LOG_APP,
                    "[GL] InitEGL: reuse bound process NativeWindow for SurfaceId=%{public}s win=%{public}p size=%{public}llux%{public}llu",
                    xcomponentId.c_str(),
                    reinterpret_cast<void*>(nativeWindow),
                    static_cast<unsigned long long>(surfaceWidth),
                    static_cast<unsigned long long>(surfaceHeight));
            }
        }
        if (!surfaceReady) {
            OHNativeWindow* window = nullptr;
            const int32_t createResult = OH_NativeWindow_CreateNativeWindowFromSurfaceId(
                targetSurfaceId, &window);
            if (createResult != 0 || window == nullptr) {
                OH_LOG_ERROR(LOG_APP,
                    "[GL] explicit SurfaceId window creation failed id=%{public}s result=%{public}d",
                    xcomponentId.c_str(), createResult);
                return kWindowSurfaceUnavailable;
            }
            explicitNativeWindow_ = window;
            usesProcessSurface_ = false;
            followsProcessSurface_ =
                static_cast<uint64_t>(parsedSurfaceId) == g_surfaceId.load(std::memory_order_acquire);
            nativeWindow = reinterpret_cast<EGLNativeWindowType>(window);
            surfaceReady = true;
            surfaceWidth = static_cast<uint64_t>(std::max(width_, 1));
            surfaceHeight = static_cast<uint64_t>(std::max(height_, 1));
        }
    } else {
        std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
        usesProcessSurface_ = true;
        followsProcessSurface_ = true;
        surfaceReady = g_surfaceReady.load(std::memory_order_acquire) &&
            !g_surfaceDetached.load(std::memory_order_acquire);
        nativeWindow = g_nativeWindow;
        surfaceWidth = g_surfaceWidth;
        surfaceHeight = g_surfaceHeight;
        boundProcessSurfaceGeneration_ =
            g_processSurfaceWindowGeneration.load(std::memory_order_acquire);
        OH_LOG_INFO(LOG_APP, "[GL-DIAG] InitEGL: g_surfaceReady=%{public}d g_nativeWindow=%{public}p",
                    surfaceReady ? 1 : 0,
                    reinterpret_cast<void*>(nativeWindow));
    }
    if (surfaceReady && nativeWindow != 0 && explicitSurface) {
        // Configure the actual window before attaching it to EGL.
        eglNativeWindow_ = reinterpret_cast<void*>(nativeWindow);
        ApplyBufferGeometryLocked(width_, height_);
    }
    const int surfaceResult = CreateEglSurface(offscreen, surfaceReady ? nativeWindow : 0);
    if (surfaceResult != 0) {
        return surfaceResult;
    }
    if (!offscreen) {
        width_ = static_cast<int>(surfaceWidth);
        height_ = static_cast<int>(surfaceHeight);
    }

    // 绑定上下文
    if (!eglMakeCurrent(eglDisplay_, eglSurface_, eglSurface_, eglContext_)) {
        OH_LOG_ERROR(LOG_APP, "[GL] eglMakeCurrent 失败: %{public}x", eglGetError());
        return -1;
    }

    const char* surfaceType = offscreen ? "Pbuffer" : "window";
    OH_LOG_INFO(LOG_APP, "[GL] EGL initialized (%{public}s %{public}dx%{public}d)", surfaceType, width_, height_);
    return 0;
}

int GLRenderer::CreateEglSurface(bool offscreen, EGLNativeWindowType window) {
    eglNativeWindow_ = nullptr;
    if (offscreen) {
        const EGLint attributes[] = {EGL_WIDTH, width_, EGL_HEIGHT, height_, EGL_NONE};
        eglSurface_ = eglCreatePbufferSurface(eglDisplay_, eglConfig_, attributes);
        if (eglSurface_ == EGL_NO_SURFACE) {
            OH_LOG_ERROR(LOG_APP, "[GL] Pbuffer creation failed: %{public}x", eglGetError());
            return -1;
        }
        return 0;
    }
    if (window == 0) {
        OH_LOG_WARN(LOG_APP, "[GL] NativeWindow is not available");
        return kWindowSurfaceUnavailable;
    }
    eglSurface_ = eglCreateWindowSurface(eglDisplay_, eglConfig_, window, nullptr);
    if (eglSurface_ == EGL_NO_SURFACE) {
        OH_LOG_ERROR(LOG_APP, "[GL] Window surface creation failed: %{public}x", eglGetError());
        return kWindowSurfaceUnavailable;
    }
    eglNativeWindow_ = reinterpret_cast<void*>(window);
    return 0;
}

/**
 * Link the OES program and look up its uniforms; the current program stays when either fails.
 */
bool GLRenderer::InstallOesProgram() {
    const GLuint program = CreateShaderProgram();
    if (program == 0) {
        return false;
    }
    const GLint sampler = glGetUniformLocation(program, "uTexture");
    const GLint transform = glGetUniformLocation(program, "uTexTransform");
    const GLint rotation = glGetUniformLocation(program, "uCanvasRotation");
    const GLint flipX = glGetUniformLocation(program, "uCanvasFlipX");
    const GLint flipY = glGetUniformLocation(program, "uCanvasFlipY");
    if (sampler < 0 || transform < 0 || rotation < 0 || flipX < 0 || flipY < 0) {
        OH_LOG_ERROR(LOG_APP,
                     "[GL] OES shader uniforms missing sampler=%{public}d transform=%{public}d rotation=%{public}d flipX=%{public}d flipY=%{public}d",
                     sampler, transform, rotation, flipX, flipY);
        glDeleteProgram(program);
        return false;
    }
    if (shaderProgram_ != 0) {
        glDeleteProgram(shaderProgram_);
    }
    shaderProgram_ = program;
    samplerLocation_ = sampler;
    oesTransformLocation_ = transform;
    canvasRotationLocation_ = rotation;
    canvasFlipXLocation_ = flipX;
    canvasFlipYLocation_ = flipY;
    oesProgramTexture_ = 0;
    return true;
}

bool GLRenderer::InitGL() {
    // 创建 NV12/OES 着色器程序 (硬解路径)
    if (!InstallOesProgram()) {
        return false;
    }

    // 创建 BGRA 着色器程序 (RDP GDI 路径)
    rawShaderProgram_ = CreateRawShaderProgram();
    rawSamplerLocation_ = rawShaderProgram_ > 0
        ? glGetUniformLocation(rawShaderProgram_, "uTexture") : 0;
    rawCanvasRotationLocation_ = rawShaderProgram_ > 0
        ? glGetUniformLocation(rawShaderProgram_, "uCanvasRotation") : -1;
    rawCanvasFlipXLocation_ = rawShaderProgram_ > 0
        ? glGetUniformLocation(rawShaderProgram_, "uCanvasFlipX") : -1;
    rawCanvasFlipYLocation_ = rawShaderProgram_ > 0
        ? glGetUniformLocation(rawShaderProgram_, "uCanvasFlipY") : -1;

    // 创建全屏四边形几何体
    CreateQuadGeometry();

    // 设置视口
    glViewport(0, 0, width_, height_);

    // 禁用深度测试 (2D 渲染不需要)
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_CULL_FACE);

    // 检查错误
    GLenum err = glGetError();
    if (err != GL_NO_ERROR) {
        OH_LOG_WARN(LOG_APP, "[GL] OpenGL 初始化后有未处理错误: %{public}x", err);
    }

    // PBO objects are tied to this EGL context. A surface/context rebind must
    // always start with direct uploads until the new session has a baseline.
    pboUploadEnabled_ = false;
    pboUploadFailedLogged_ = false;
    uploadPboIndex_ = 0;
    uploadPboCapacity_[0] = 0;
    uploadPboCapacity_[1] = 0;

    OH_LOG_INFO(LOG_APP, "[GL] OpenGL ES 初始化完成, shader=%{public}u", shaderProgram_);
    return true;
}

GLuint GLRenderer::CompileShader(GLenum type, const char* source) {
    GLuint shader = glCreateShader(type);
    glShaderSource(shader, 1, &source, nullptr);
    glCompileShader(shader);

    GLint compiled;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &compiled);
    if (!compiled) {
        GLint infoLen = 0;
        glGetShaderiv(shader, GL_INFO_LOG_LENGTH, &infoLen);
        if (infoLen > 1) {
            char* infoLog = new char[infoLen];
            glGetShaderInfoLog(shader, infoLen, nullptr, infoLog);
            OH_LOG_ERROR(LOG_APP, "[GL] 着色器编译失败: %{public}s", infoLog);
            delete[] infoLog;
        }
        glDeleteShader(shader);
        return 0;
    }

    return shader;
}

GLuint GLRenderer::CreateShaderProgram() {
    // 当前使用简化版着色器 (单纹理外部 OES)
    GLuint vertShader = CompileShader(GL_VERTEX_SHADER, VERTEX_SHADER_OES);
    GLuint fragShader = CompileShader(GL_FRAGMENT_SHADER, FRAGMENT_SHADER_SIMPLE);
    // 后续替换为 FRAGMENT_SHADER_NV12 以支持真实 NV12 解码数据

    if (vertShader == 0 || fragShader == 0) {
        if (vertShader) glDeleteShader(vertShader);
        if (fragShader) glDeleteShader(fragShader);
        return 0;
    }

    GLuint program = glCreateProgram();
    glAttachShader(program, vertShader);
    glAttachShader(program, fragShader);
    glLinkProgram(program);

    GLint linked;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
    if (!linked) {
        GLint infoLen = 0;
        glGetProgramiv(program, GL_INFO_LOG_LENGTH, &infoLen);
        if (infoLen > 1) {
            char* infoLog = new char[infoLen];
            glGetProgramInfoLog(program, infoLen, nullptr, infoLog);
            OH_LOG_ERROR(LOG_APP, "[GL] 着色器链接失败: %{public}s", infoLog);
            delete[] infoLog;
        }
        glDeleteProgram(program);
        program = 0;
    }

    // 着色器对象在链接后可以删除
    glDetachShader(program, vertShader);
    glDetachShader(program, fragShader);
    glDeleteShader(vertShader);
    glDeleteShader(fragShader);

    return program;
}

GLuint GLRenderer::CreateRawShaderProgram() {
    GLuint vertShader = CompileShader(GL_VERTEX_SHADER, VERTEX_SHADER);
    GLuint fragShader = CompileShader(GL_FRAGMENT_SHADER, FRAGMENT_SHADER_BGRA);

    if (vertShader == 0 || fragShader == 0) {
        if (vertShader) glDeleteShader(vertShader);
        if (fragShader) glDeleteShader(fragShader);
        return 0;
    }

    GLuint program = glCreateProgram();
    glAttachShader(program, vertShader);
    glAttachShader(program, fragShader);
    glLinkProgram(program);

    GLint linked;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
    if (!linked) {
        GLint infoLen = 0;
        glGetProgramiv(program, GL_INFO_LOG_LENGTH, &infoLen);
        if (infoLen > 1) {
            char* infoLog = new char[infoLen];
            glGetProgramInfoLog(program, infoLen, nullptr, infoLog);
            OH_LOG_ERROR(LOG_APP, "[GL] BGRA 着色器链接失败: %{public}s", infoLog);
            delete[] infoLog;
        }
        glDeleteProgram(program);
        program = 0;
    }

    glDetachShader(program, vertShader);
    glDetachShader(program, fragShader);
    glDeleteShader(vertShader);
    glDeleteShader(fragShader);

    return program;
}

void GLRenderer::SetupRawTexture(int width, int height) {
    if (rawTexture_ != 0) {
        glDeleteTextures(1, &rawTexture_);
        rawTexture_ = 0;
    }
    glGenTextures(1, &rawTexture_);
    glBindTexture(GL_TEXTURE_2D, rawTexture_);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    // 预分配 BGRA 纹理存储
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, width, height, 0,
                 GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    GLenum err = glGetError();
    if (err != GL_NO_ERROR) {
        OH_LOG_WARN(LOG_APP, "[GL] BGRA texture setup: %{public}dx%{public}d err=%{public}x",
                    width, height, err);
    }
}

void GLRenderer::SetPboUploadEnabled(bool enabled) {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (!initialized_ || destroying_) {
        return;
    }
    pboUploadEnabled_ = enabled;
    if (!enabled) {
        pboUploadFailedLogged_ = false;
    }
}

bool GLRenderer::UploadRawPixelsWithPbo(const uint8_t* uploadData, int uploadW,
                                        int uploadH, int sourceStride,
                                        int uploadX, int uploadY) {
    if (!pboUploadEnabled_ || !uploadData || uploadW <= 0 || uploadH <= 0 ||
        sourceStride < uploadW * 4) {
        return false;
    }

    const size_t rowBytes = static_cast<size_t>(uploadW) * 4U;
    const size_t requiredBytes = rowBytes * static_cast<size_t>(uploadH);
    const int index = uploadPboIndex_;
    if (uploadPbo_[index] == 0) {
        glGenBuffers(1, &uploadPbo_[index]);
    }
    if (uploadPbo_[index] == 0) {
        return false;
    }

    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, uploadPbo_[index]);
    // Orphan the previous store before mapping. This avoids a CPU wait for
    // the GPU when the previous swap is still sampling the same PBO.
    glBufferData(GL_PIXEL_UNPACK_BUFFER, static_cast<GLsizeiptr>(requiredBytes),
                 nullptr, GL_STREAM_DRAW);
    void* mapped = glMapBufferRange(GL_PIXEL_UNPACK_BUFFER, 0,
                                    static_cast<GLsizeiptr>(requiredBytes),
                                    GL_MAP_WRITE_BIT | GL_MAP_INVALIDATE_BUFFER_BIT);
    if (!mapped) {
        glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        if (!pboUploadFailedLogged_) {
            OH_LOG_WARN(LOG_APP, "[GL] PBO map failed; falling back to direct upload");
            pboUploadFailedLogged_ = true;
        }
        pboUploadEnabled_ = false;
        return false;
    }
    auto* destination = static_cast<uint8_t*>(mapped);
    for (int row = 0; row < uploadH; ++row) {
        std::memcpy(destination + static_cast<size_t>(row) * rowBytes,
                    uploadData + static_cast<size_t>(row) *
                        static_cast<size_t>(sourceStride), rowBytes);
    }
    if (glUnmapBuffer(GL_PIXEL_UNPACK_BUFFER) != GL_TRUE) {
        glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        if (!pboUploadFailedLogged_) {
            OH_LOG_WARN(LOG_APP, "[GL] PBO unmap failed; falling back to direct upload");
            pboUploadFailedLogged_ = true;
        }
        pboUploadEnabled_ = false;
        return false;
    }
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    glTexSubImage2D(GL_TEXTURE_2D, 0, uploadX, uploadY, uploadW, uploadH,
                    GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    uploadPboCapacity_[index] = requiredBytes;
    uploadPboIndex_ = (uploadPboIndex_ + 1) % 2;
    return true;
}

void GLRenderer::DestroyUploadPbosLocked() {
    if (uploadPbo_[0] != 0) {
        glDeleteBuffers(1, &uploadPbo_[0]);
        uploadPbo_[0] = 0;
    }
    if (uploadPbo_[1] != 0) {
        glDeleteBuffers(1, &uploadPbo_[1]);
        uploadPbo_[1] = 0;
    }
    uploadPboCapacity_[0] = 0;
    uploadPboCapacity_[1] = 0;
    uploadPboIndex_ = 0;
}

void GLRenderer::RenderRawBGRA(const uint8_t* bgraData, int width, int height, int stride) {
    (void)PresentRawBGRA(bgraData, width, height, stride, 0);
}

void GLRenderer::RenderRawBGRARect(const uint8_t* bgraData, int width, int height, int stride,
                                   int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight) {
    (void)PresentRawBGRARect(bgraData, width, height, stride,
                            dirtyX, dirtyY, dirtyWidth, dirtyHeight, 0);
}

RdpPresentMetrics GLRenderer::PresentRawBGRA(const uint8_t* bgraData, int width, int height,
                                             int stride, uint64_t generation,
                                             Render::PresentationGeometrySize decodedSize) {
    return RenderRawBGRAInternal(bgraData, width, height, stride,
                                 false, 0, 0, 0, 0, generation, 0, false, decodedSize);
}

RdpPresentMetrics GLRenderer::PresentRawBGRARect(
    const uint8_t* bgraData, int width, int height, int stride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight, uint64_t generation) {
    return RenderRawBGRAInternal(bgraData, width, height, stride, true,
                                 dirtyX, dirtyY, dirtyWidth, dirtyHeight, generation);
}

RdpPresentMetrics GLRenderer::PresentRawBGRARectCompact(
    const uint8_t* bgraData, size_t size, int width, int height, int stride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight, uint64_t generation) {
    return RenderRawBGRAInternal(bgraData, width, height, stride, true,
                                 dirtyX, dirtyY, dirtyWidth, dirtyHeight, generation,
                                 size, true);
}

void GLRenderer::ApplyBufferGeometryLocked(int width, int height) {
    if (width <= 0 || height <= 0 || eglNativeWindow_ == nullptr || OwnSurfaceDetached()) {
        return;
    }
    if (usesProcessSurface_ || followsProcessSurface_) {
        // Only while the process window is still the one this renderer draws into.
        std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
        if ((usesProcessSurface_ && reinterpret_cast<void*>(g_nativeWindow) != eglNativeWindow_) ||
            g_surfaceDetached.load(std::memory_order_acquire) ||
            !g_surfaceReady.load(std::memory_order_acquire) ||
            IsProcessSurfaceSuperseded()) {
            return;
        }
    }
    const int32_t result = OH_NativeWindow_NativeWindowHandleOpt(
        static_cast<OHNativeWindow*>(eglNativeWindow_), SET_BUFFER_GEOMETRY, width, height);
    OH_LOG_INFO(LOG_APP, "[GL] buffer geometry %{public}dx%{public}d explicit=%{public}d result=%{public}d",
                width, height, usesProcessSurface_ ? 0 : 1, result);
}

bool GLRenderer::IsSurfaceUnavailableLocked(bool followsProcessSurface) const {
    if (OwnSurfaceDetached()) {
        return true;
    }
    if (!followsProcessSurface) {
        return false;
    }
    return g_surfaceDetached.load(std::memory_order_acquire) ||
        !g_surfaceReady.load(std::memory_order_acquire) ||
        IsProcessSurfaceSuperseded();
}

bool GLRenderer::IsPresentationReady() {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    const bool surfaceAvailable = !IsSurfaceUnavailableLocked(FollowsProcessSurface());
    return !destroying_ && initialized_ && rawShaderProgram_ != 0 && surfaceAvailable &&
        (offscreen_ || eglNativeWindow_ != nullptr) && eglSurface_ != EGL_NO_SURFACE;
}

RdpPresentMetrics GLRenderer::RenderRawBGRAInternal(
    const uint8_t* bgraData, int width, int height, int stride, bool useDirtyRect,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight, uint64_t generation,
    size_t dataSize, bool compactDirtyBuffer, Render::PresentationGeometrySize decodedSize) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    using clock = std::chrono::steady_clock;
    // A concurrent session's renderer on its own surface: its epoch was checked by the caller against its own
    // generation, and only its own surface state applies.
    const bool followsProcessSurface = FollowsProcessSurface();
    if (followsProcessSurface && generation != 0 &&
        generation != g_rendererGeneration.load(std::memory_order_acquire)) {
        metrics.result = RdpPresentResult::GenerationMismatch;
        return metrics;
    }
    if (IsSurfaceUnavailableLocked(followsProcessSurface)) {
        metrics.result = RdpPresentResult::SurfaceDetached;
        return metrics;
    }
    if (destroying_ || !initialized_ || rawShaderProgram_ == 0) {
        metrics.result = RdpPresentResult::RendererNotReady;
        return metrics;
    }
    if (!bgraData || width <= 0 || height <= 0) {
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    if (!MakeCurrent()) {
        metrics.result = RdpPresentResult::MakeCurrentFailed;
        return metrics;
    }
    // The callback is the ownership boundary for the raw path. Clear only
    // staged OES geometry; raw texture dimensions remain upload metadata and a
    // pre-first-frame fallback, never a replacement for logical geometry.
    if (presentationPath_ != PresentationPath::RAW_BGRA) {
        presentationPath_ = PresentationPath::RAW_BGRA;
        oesSourceWidth_ = 0;
        oesSourceHeight_ = 0;
    }
    ApplyPendingCanvasTransformLocked();

    const auto uploadBeginAt = clock::now();
    int rowStride = stride > 0 ? stride : width * 4;
    const bool compactDirty = compactDirtyBuffer && useDirtyRect;
    const bool dirtyInBounds = useDirtyRect &&
        dirtyX >= 0 && dirtyY >= 0 && dirtyWidth > 0 && dirtyHeight > 0 &&
        dirtyX < width && dirtyY < height &&
        dirtyWidth <= width - dirtyX && dirtyHeight <= height - dirtyY;
    if (compactDirty && !dirtyInBounds) {
        ReleaseCurrent();
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    const int minimumRowBytes = compactDirty ? dirtyWidth * 4 : width * 4;
    if (rowStride < minimumRowBytes || rowStride % 4 != 0) {
        ReleaseCurrent();
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    if (compactDirty) {
        const size_t requiredBytes = static_cast<size_t>(dirtyHeight - 1) *
            static_cast<size_t>(rowStride) + static_cast<size_t>(dirtyWidth) * 4U;
        if (dataSize == 0 || requiredBytes > dataSize) {
            ReleaseCurrent();
            metrics.result = RdpPresentResult::InvalidFrame;
            return metrics;
        }
    }
    const bool textureWouldChange =
        rawTexture_ == 0 || width != rawTextureWidth_ || height != rawTextureHeight_;

    // A compact rectangle cannot initialize a new desktop texture. The
    // producer will retry after the next full-frame resync.
    if (compactDirty && textureWouldChange) {
        ReleaseCurrent();
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }

    // Both raw callers provide the complete framebuffer and use the dirty
    // rectangle only to reduce the steady-state upload. A new or resized
    // texture must therefore be initialized from the full buffer; rejecting
    // the first dirty rectangle would leave the texture uninitialized forever.
    if (textureWouldChange) {
        rawTextureWidth_ = width;
        rawTextureHeight_ = height;
        SetupRawTexture(width, height);
    }
    // The callback frame is the only authoritative geometry for the software
    // presentation. Keep it separate from rawTextureWidth_/Height_, which may
    // still describe an allocated texture during a reconfigure or retained
    // redraw.
    rawPresentationWidth_ = width;
    rawPresentationHeight_ = height;
    rawDecodedSize_ = decodedSize;
    const bool partialUpload = compactDirty || (!textureWouldChange && dirtyInBounds &&
        (dirtyX != 0 || dirtyY != 0 || dirtyWidth != width || dirtyHeight != height));
    const int uploadX = partialUpload ? dirtyX : 0;
    // QUAD_VERTICES deliberately maps v=0 to the visual top, so the texture
    // row index uses the same top-left contract as FreeRDP/GDI dirty rects.
    // Do not invert dirtyY here unless the vertex contract changes as well.
    const int uploadY = partialUpload ? dirtyY : 0;
    const int uploadW = partialUpload ? dirtyWidth : width;
    const int uploadH = partialUpload ? dirtyHeight : height;
    // The VNC/RDP raw callback owns the complete framebuffer.  When a dirty
    // rectangle is uploaded, GL must start at that rectangle's first pixel;
    // using the framebuffer base makes every later update overwrite the
    // wrong texture region and leaves the visible image looking frozen.
    const uint8_t* uploadData = compactDirty ? bgraData : (partialUpload ?
        bgraData + static_cast<size_t>(dirtyY) * static_cast<size_t>(rowStride) +
        static_cast<size_t>(dirtyX) * 4 : bgraData);

    // Use the adaptive PBO path once the RDP gate has proved that direct
    // upload+swap dominates the worker. The helper packs padded rows into a
    // compact buffer and leaves the texture update asynchronous.
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, rawTexture_);
    const bool uploadedWithPbo = UploadRawPixelsWithPbo(
        uploadData, uploadW, uploadH, rowStride, uploadX, uploadY);
    metrics.pboUpload = uploadedWithPbo;
    if (!uploadedWithPbo) {
        if (partialUpload || rowStride != width * 4) {
            glPixelStorei(GL_UNPACK_ROW_LENGTH, rowStride / 4);
        }
        glTexSubImage2D(GL_TEXTURE_2D, 0, uploadX, uploadY, uploadW, uploadH,
                        GL_RGBA, GL_UNSIGNED_BYTE, uploadData);
        if (partialUpload || rowStride != width * 4) {
            glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
        }
    }
    return DrawRawTextureLocked(metrics, uploadBeginAt, width, height);
}

// Draws rawTexture_, already holding the current frame, to the surface and swaps.
RdpPresentMetrics GLRenderer::DrawRawTextureLocked(RdpPresentMetrics metrics,
                                                   std::chrono::steady_clock::time_point uploadBeginAt,
                                                   int width, int height) {
    using clock = std::chrono::steady_clock;
    const auto uploadAt = clock::now();

    // Renderer snapshots use top-left coordinates so ArkTS hit testing and
    // cursor projection share the same canvas contract as the gesture layer.
    // Preserve the established RAW BGRA texture-size viewport. Software
    // decoding may downscale the uploaded texture; using the logical encoded
    // size here would enlarge/crop VP8/VP9/AV1 when the aspect ratios differ.
    presentationPath_ = PresentationPath::RAW_BGRA;
    const int logicalSourceWidth = sourceWidth_ > 0 ? sourceWidth_ : width;
    const int logicalSourceHeight = sourceHeight_ > 0 ? sourceHeight_ : height;
    int vpX = 0, vpY = 0, vpW = width_, vpH = height_;
    CalculateActiveViewport(vpX, vpY, vpW, vpH);
    const Render::FrameMotionFrame motion = BeginMotionFrameLocked(rawTextureWidth_, rawTextureHeight_);

    glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    {
        int drawX = vpX, drawY = vpY, drawW = vpW, drawH = vpH;
        ApplyMotionViewport(motion, drawX, drawY, drawW, drawH);
        glViewport(drawX, height_ - drawY - drawH, drawW, drawH);
    }

    // 缓存视口信息供 ArkTS 查询坐标映射
    lastVpX_ = vpX;
    lastVpY_ = vpY;
    lastVpW_ = vpW;
    lastVpH_ = vpH;
    PublishViewportSnapshot(vpX, vpY, vpW, vpH);

    glUseProgram(rawShaderProgram_);
    glUniform1i(rawSamplerLocation_, 0);
    if (rawCanvasRotationLocation_ >= 0) {
        glUniform1i(rawCanvasRotationLocation_, canvasRotationQuarterTurns_);
    }
    if (rawCanvasFlipXLocation_ >= 0) {
        glUniform1i(rawCanvasFlipXLocation_, canvasFlipX_ ? 1 : 0);
    }
    if (rawCanvasFlipYLocation_ >= 0) {
        glUniform1i(rawCanvasFlipYLocation_, canvasFlipY_ ? 1 : 0);
    }

    glBindVertexArray(vao_);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glBindVertexArray(0);
    const auto drawAt = clock::now();

    CaptureIfRequestedLocked(false, rawTexture_, rawTextureWidth_, rawTextureHeight_, nullptr);
    FinishMotionFrameLocked(motion, rawTextureWidth_, rawTextureHeight_);
    const bool swapped = eglSwapBuffers(eglDisplay_, eglSurface_) == EGL_TRUE;
    if (swapped) {
        PublishViewportSnapshot(lastVpX_, lastVpY_, lastVpW_, lastVpH_, true,
                                rawTextureWidth_, rawTextureHeight_, rawDecodedSize_);
    }
    const auto swapAt = clock::now();

    GLenum err = glGetError();
    if (err != GL_NO_ERROR) {
        OH_LOG_WARN(LOG_APP, "[GL] RenderRawBGRA 后 GL 错误: %{public}x", err);
    }
    ReleaseCurrent();
    rawFrameCount_++;
    if (rawFrameCount_ <= 3 || rawFrameCount_ % 120 == 0) {
        OH_LOG_INFO(LOG_APP,
                    "[GL] raw present path=raw logical=%{public}dx%{public}d texture=%{public}dx%{public}d surface=%{public}dx%{public}d viewport=%{public}d,%{public}d %{public}dx%{public}d scale=%{public}f",
                    logicalSourceWidth, logicalSourceHeight, width, height,
                    width_, height_, vpX, vpY, vpW, vpH, canvasScale_);
    }
    metrics.uploadUs = std::chrono::duration_cast<std::chrono::microseconds>(
        uploadAt - uploadBeginAt).count();
    metrics.drawUs = std::chrono::duration_cast<std::chrono::microseconds>(
        drawAt - uploadAt).count();
    metrics.swapUs = std::chrono::duration_cast<std::chrono::microseconds>(
        swapAt - drawAt).count();
    metrics.result = swapped ? RdpPresentResult::Presented : RdpPresentResult::SwapFailed;
    const auto nowUs = std::chrono::duration_cast<std::chrono::microseconds>(
        swapAt.time_since_epoch()).count();
    presentationMetrics_.recordPresent(nowUs, metrics);
    return metrics;
}

namespace {
constexpr const char* kPlanarVertexShader = R"(#version 300 es
const vec2 corners[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
void main() { gl_Position = vec4(corners[gl_VertexID], 0.0, 1.0); }
)";
// One output texel per source pixel: texture row 0 is the visual top row in
// both the planes and rawTexture_. Written in BGRA order, as the raw shader expects.
// 8-bit planes are R8UI, 10-bit planes R16UI (P010: R16UI luma and RG16UI Cb/Cr pairs, value in the high bits).
// PQ and HLG sources are tone-mapped to SDR here; the math mirrors PlanarToneMapReference (planar_gl_format_policy.h).
constexpr const char* kPlanarFragmentShader = R"(#version 300 es
precision highp float;
precision highp int;
uniform highp usampler2D uY;
uniform highp usampler2D uU;
uniform highp usampler2D uV;
uniform int uSub;
uniform int uShift;       // P010: 6, otherwise 0
uniform int uInterleaved; // P010: Cb,Cr from uU.rg
uniform int uTransfer;    // 0 SDR, 1 PQ, 2 HLG
uniform vec4 uScale;  // Y offset, Y multiplier, chroma offset, chroma multiplier
uniform vec4 uMatrix; // Rcr, Gcb, Gcr, Bcb
layout(location = 0) out vec4 color;

float pqToNits(float e) {
    const float m1 = 2610.0 / 16384.0;
    const float m2 = 2523.0 / 4096.0 * 128.0;
    const float c1 = 3424.0 / 4096.0;
    const float c2 = 2413.0 / 4096.0 * 32.0;
    const float c3 = 2392.0 / 4096.0 * 32.0;
    float p = pow(clamp(e, 0.0, 1.0), 1.0 / m2);
    return 10000.0 * pow(max(p - c1, 0.0) / (c2 - c3 * p), 1.0 / m1);
}
float hlgToScene(float e) {
    const float a = 0.17883277;
    const float b = 0.28466892;
    const float c = 0.55991073;
    float x = clamp(e, 0.0, 1.0);
    return x <= 0.5 ? x * x / 3.0 : (exp((x - c) / a) + b) / 12.0;
}
float srgbEncode(float v) {
    float x = clamp(v, 0.0, 1.0);
    return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1.0 / 2.4) - 0.055;
}
vec3 toneMapToSdr(vec3 rgb) {
    vec3 nits;
    if (uTransfer == 1) {
        nits = vec3(pqToNits(rgb.r), pqToNits(rgb.g), pqToNits(rgb.b));
    } else {
        vec3 scene = vec3(hlgToScene(rgb.r), hlgToScene(rgb.g), hlgToScene(rgb.b));
        float ys = dot(scene, vec3(0.2627, 0.6780, 0.0593));
        nits = 1000.0 * pow(max(ys, 1e-6), 0.2) * scene;
    }
    vec3 l = nits / 203.0;
    vec3 s = max(vec3(0.0), vec3(
        1.6605 * l.r - 0.5876 * l.g - 0.0728 * l.b,
        -0.1246 * l.r + 1.1329 * l.g - 0.0083 * l.b,
        -0.0182 * l.r - 0.1006 * l.g + 1.1187 * l.b));
    const float white = 1000.0 / 203.0;
    float y = dot(s, vec3(0.2126, 0.7152, 0.0722));
    vec3 mapped = vec3(0.0);
    if (y > 1e-6) {
        float yMapped = y * (1.0 + y / (white * white)) / (1.0 + y);
        mapped = s * (yMapped / y);
        float peak = max(mapped.r, max(mapped.g, mapped.b));
        if (peak > 1.0) {
            mapped /= peak;
        }
    }
    return vec3(srgbEncode(mapped.r), srgbEncode(mapped.g), srgbEncode(mapped.b));
}

void main() {
    ivec2 p = ivec2(gl_FragCoord.xy);
    uint shift = uint(uShift);
    float y = (float(texelFetch(uY, p, 0).r >> shift) - uScale.x) * uScale.y;
    uvec2 chroma = uInterleaved != 0 ? texelFetch(uU, p / uSub, 0).rg >> shift :
        uvec2(texelFetch(uU, p / uSub, 0).r, texelFetch(uV, p / uSub, 0).r);
    float u = (float(chroma.x) - uScale.z) * uScale.w;
    float v = (float(chroma.y) - uScale.z) * uScale.w;
    vec3 rgb = clamp(vec3(y + uMatrix.x * v, y + uMatrix.y * u + uMatrix.z * v, y + uMatrix.w * u), 0.0, 1.0);
    if (uTransfer != 0) {
        rgb = toneMapToSdr(rgb);
    }
    color = vec4(rgb.b, rgb.g, rgb.r, 1.0);
}
)";

bool PlanarFrameSupported(const Render::PlanarVideoFrame& frame) {
    return Render::PlanarGlParamsFor(frame.format(), frame.layout()).supported;
}
} // namespace

bool GLRenderer::ConvertPlanarLocked(const Render::PlanarVideoFrame& frame) {
    const auto& format = frame.format();
    const Render::PlanarGlParams params = Render::PlanarGlParamsFor(format, frame.layout());
    if (!params.supported) {
        return false;
    }
    const bool sub = params.chromaDivisor == 2;
    if (planarProgram_ == 0) {
        const GLuint vertex = CompileShader(GL_VERTEX_SHADER, kPlanarVertexShader);
        const GLuint fragment = CompileShader(GL_FRAGMENT_SHADER, kPlanarFragmentShader);
        if (vertex != 0 && fragment != 0) {
            planarProgram_ = glCreateProgram();
            if (planarProgram_ != 0) {
                glAttachShader(planarProgram_, vertex);
                glAttachShader(planarProgram_, fragment);
                glLinkProgram(planarProgram_);
                GLint linked = GL_FALSE;
                glGetProgramiv(planarProgram_, GL_LINK_STATUS, &linked);
                if (linked != GL_TRUE) {
                    glDeleteProgram(planarProgram_);
                    planarProgram_ = 0;
                }
            }
        }
        if (vertex != 0) {
            glDeleteShader(vertex);
        }
        if (fragment != 0) {
            glDeleteShader(fragment);
        }
        if (planarProgram_ == 0) {
            OH_LOG_WARN(LOG_APP, "[GL] planar YUV program unavailable");
            return false;
        }
        glUseProgram(planarProgram_);
        glUniform1i(glGetUniformLocation(planarProgram_, "uY"), 0);
        glUniform1i(glGetUniformLocation(planarProgram_, "uU"), 1);
        glUniform1i(glGetUniformLocation(planarProgram_, "uV"), 2);
        planarSubLocation_ = glGetUniformLocation(planarProgram_, "uSub");
        planarScaleLocation_ = glGetUniformLocation(planarProgram_, "uScale");
        planarMatrixLocation_ = glGetUniformLocation(planarProgram_, "uMatrix");
        planarShiftLocation_ = glGetUniformLocation(planarProgram_, "uShift");
        planarInterleavedLocation_ = glGetUniformLocation(planarProgram_, "uInterleaved");
        planarTransferLocation_ = glGetUniformLocation(planarProgram_, "uTransfer");
    }
    if (planarFbo_ == 0) {
        glGenFramebuffers(1, &planarFbo_);
    }
    if (planarTextures_[0] == 0) {
        glGenTextures(3, planarTextures_.data());
    }
    if (planarFbo_ == 0 || planarTextures_[0] == 0 || planarTextures_[1] == 0 || planarTextures_[2] == 0) {
        return false;
    }
    while (glGetError() != GL_NO_ERROR) {
    }
    GLint unpackAlignment = 4;
    glGetIntegerv(GL_UNPACK_ALIGNMENT, &unpackAlignment);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    // P010 has two planes; the unused third sampler gets a 1x1 texture of a matching integer format.
    static const uint16_t kUnusedPlane = 0;
    for (size_t p = 0; p < 3; ++p) {
        const bool unused = static_cast<int>(p) >= params.planeCount;
        const bool pairs = p == 1 && params.interleavedChroma;
        const int planeWidth = unused ? 1 : (p != 0 && sub ? (format.width + 1) / 2 : format.width);
        const int planeHeight = unused ? 1 : (p != 0 && sub ? (format.height + 1) / 2 : format.height);
        const size_t bytesPerTexel = (params.sixteenBit ? 2U : 1U) * (pairs ? 2U : 1U);
        const size_t rowBytes = static_cast<size_t>(planeWidth) * bytesPerTexel;
        const auto& plane = frame.planes()[p];
        if (!unused && (plane.stride != rowBytes ||
            plane.offset > frame.size() || rowBytes * static_cast<size_t>(planeHeight) > frame.size() - plane.offset)) {
            glPixelStorei(GL_UNPACK_ALIGNMENT, unpackAlignment);
            return false;
        }
        const GLenum internalFormat = params.sixteenBit ? (pairs ? GL_RG16UI : GL_R16UI) : GL_R8UI;
        const GLenum uploadFormat = pairs ? GL_RG_INTEGER : GL_RED_INTEGER;
        const GLenum uploadType = params.sixteenBit ? GL_UNSIGNED_SHORT : GL_UNSIGNED_BYTE;
        glActiveTexture(GL_TEXTURE0 + static_cast<GLenum>(p));
        glBindTexture(GL_TEXTURE_2D, planarTextures_[p]);
        const void* pixels = unused ? static_cast<const void*>(&kUnusedPlane) :
            static_cast<const void*>(frame.data() + plane.offset);
        if (planarTextureWidth_[p] != planeWidth || planarTextureHeight_[p] != planeHeight ||
            planarTextureFormat_[p] != internalFormat) {
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            glTexImage2D(GL_TEXTURE_2D, 0, static_cast<GLint>(internalFormat), planeWidth, planeHeight, 0,
                         uploadFormat, uploadType, pixels);
            planarTextureWidth_[p] = planeWidth;
            planarTextureHeight_[p] = planeHeight;
            planarTextureFormat_[p] = internalFormat;
        } else if (!unused) {
            glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, planeWidth, planeHeight, uploadFormat, uploadType, pixels);
        }
    }
    glPixelStorei(GL_UNPACK_ALIGNMENT, unpackAlignment);

    glBindFramebuffer(GL_FRAMEBUFFER, planarFbo_);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, rawTexture_, 0);
    const bool complete = glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    if (complete) {
        // Same coefficients as the software converter: unknown matrix is BT.601, unknown range limited.
        glDisable(GL_BLEND);
        glViewport(0, 0, format.width, format.height);
        glUseProgram(planarProgram_);
        glUniform1i(planarSubLocation_, params.chromaDivisor);
        glUniform1i(planarShiftLocation_, params.sampleShift);
        glUniform1i(planarInterleavedLocation_, params.interleavedChroma ? 1 : 0);
        glUniform1i(planarTransferLocation_, static_cast<GLint>(params.transfer));
        glUniform4f(planarScaleLocation_, params.yOffset, params.yScale, params.cOffset, params.cScale);
        glUniform4f(planarMatrixLocation_, params.rcr, params.gcb, params.gcr, params.bcb);
        glBindVertexArray(vao_);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        glBindVertexArray(0);
    }
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, rawTexture_);
    const GLenum error = glGetError();
    if (!complete || error != GL_NO_ERROR) {
        OH_LOG_WARN(LOG_APP, "[GL] planar YUV conversion failed complete=%{public}d err=%{public}x",
                    complete ? 1 : 0, error);
        return false;
    }
    return true;
}

void GLRenderer::DestroyPlanarLocked(bool hasCurrent) {
    if (hasCurrent) {
        if (planarProgram_ != 0) {
            glDeleteProgram(planarProgram_);
        }
        if (planarFbo_ != 0) {
            glDeleteFramebuffers(1, &planarFbo_);
        }
        if (planarTextures_[0] != 0) {
            glDeleteTextures(3, planarTextures_.data());
        }
    }
    planarProgram_ = 0;
    planarFbo_ = 0;
    planarTextures_ = {0, 0, 0};
    planarTextureWidth_ = {0, 0, 0};
    planarTextureHeight_ = {0, 0, 0};
    planarTextureFormat_ = {0, 0, 0};
}

RdpPresentMetrics GLRenderer::PresentPlanarYuv(const Render::PlanarVideoFrame& frame, uint64_t generation) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    using clock = std::chrono::steady_clock;
    const bool followsProcessSurface = FollowsProcessSurface();
    if (followsProcessSurface && generation != 0 &&
        generation != g_rendererGeneration.load(std::memory_order_acquire)) {
        metrics.result = RdpPresentResult::GenerationMismatch;
        return metrics;
    }
    if (IsSurfaceUnavailableLocked(followsProcessSurface)) {
        metrics.result = RdpPresentResult::SurfaceDetached;
        return metrics;
    }
    if (destroying_ || !initialized_ || rawShaderProgram_ == 0) {
        metrics.result = RdpPresentResult::RendererNotReady;
        return metrics;
    }
    if (!PlanarFrameSupported(frame)) {
        metrics.result = RdpPresentResult::Unsupported;
        return metrics;
    }
    if (!MakeCurrent()) {
        metrics.result = RdpPresentResult::MakeCurrentFailed;
        return metrics;
    }
    if (presentationPath_ != PresentationPath::RAW_BGRA) {
        presentationPath_ = PresentationPath::RAW_BGRA;
        oesSourceWidth_ = 0;
        oesSourceHeight_ = 0;
    }
    ApplyPendingCanvasTransformLocked();
    const auto uploadBeginAt = clock::now();
    const int width = frame.format().width;
    const int height = frame.format().height;
    if (rawTexture_ == 0 || width != rawTextureWidth_ || height != rawTextureHeight_) {
        rawTextureWidth_ = width;
        rawTextureHeight_ = height;
        SetupRawTexture(width, height);
    }
    if (!ConvertPlanarLocked(frame)) {
        ReleaseCurrent();
        metrics.result = RdpPresentResult::Unsupported;
        return metrics;
    }
    rawPresentationWidth_ = width;
    rawPresentationHeight_ = height;
    rawDecodedSize_ = {0, 0};
    return DrawRawTextureLocked(metrics, uploadBeginAt, width, height);
}

void GLRenderer::CreateQuadGeometry() {
    // VAO (GLES3)
    glGenVertexArrays(1, &vao_);
    glBindVertexArray(vao_);

    // VBO
    glGenBuffers(1, &vbo_);
    glBindBuffer(GL_ARRAY_BUFFER, vbo_);
    glBufferData(GL_ARRAY_BUFFER, sizeof(QUAD_VERTICES), QUAD_VERTICES, GL_STATIC_DRAW);

    // 位置属性 (location=0)
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(float),
                          reinterpret_cast<void*>(0));
    glEnableVertexAttribArray(0);

    // 纹理坐标属性 (location=1)
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(float),
                          reinterpret_cast<void*>(2 * sizeof(float)));
    glEnableVertexAttribArray(1);

    glBindVertexArray(0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
}

void GLRenderer::RenderFrame(GLuint textureId) {
    (void)PresentFrame(textureId, Render::IdentityNativeImageTransform());
}

void GLRenderer::RenderFrame(
    GLuint textureId, const Render::NativeImageTransform& textureTransform) {
    (void)PresentFrame(textureId, textureTransform);
}

RdpPresentMetrics GLRenderer::PresentFrame(
    GLuint textureId, const Render::NativeImageTransform& textureTransform,
    Render::PresentationGeometrySize picture) {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    return PresentOesFrameLocked(textureId, textureTransform, picture);
}

RdpPresentMetrics GLRenderer::PresentOesFrameLocked(
    GLuint textureId, const Render::NativeImageTransform& textureTransform,
    Render::PresentationGeometrySize picture) {
    RdpPresentMetrics metrics;
    using clock = std::chrono::steady_clock;
    const auto drawBeginAt = clock::now();
    const bool surfaceDetached = eglNativeWindow_ != nullptr
        ? IsSurfaceUnavailableLocked(FollowsProcessSurface())
        : ((usesProcessSurface_ &&
            (g_surfaceDetached.load(std::memory_order_acquire) ||
             IsProcessSurfaceSuperseded())) ||
           OwnSurfaceDetached());
    if (destroying_ || surfaceDetached || !initialized_) {
        OH_LOG_WARN(LOG_APP, "[GL] 渲染器未初始化, 跳过渲染");
        metrics.result = surfaceDetached
            ? RdpPresentResult::SurfaceDetached
            : RdpPresentResult::RendererNotReady;
        return metrics;
    }
    if (Render::IsValidPresentationSize(picture.width, picture.height)) {
        oesSourceWidth_ = picture.width;
        oesSourceHeight_ = picture.height;
    }
    const int oesWidth = oesSourceWidth_ > 0 ? oesSourceWidth_ : sourceWidth_;
    const int oesHeight = oesSourceHeight_ > 0 ? oesSourceHeight_ : sourceHeight_;
    const int logicalSourceWidth = sourceWidth_ > 0 ? sourceWidth_ : oesWidth;
    const int logicalSourceHeight = sourceHeight_ > 0 ? sourceHeight_ : oesHeight;

    // 绑定上下文
    // 清屏
    if (!MakeCurrent()) {
        metrics.result = RdpPresentResult::MakeCurrentFailed;
        return metrics;
    }
    // The decoder may supply the current OES dimensions with this frame.
    // Keep them on a RAW-to-OES transition so the first hardware frame uses its picture size.
    presentationPath_ = PresentationPath::OES;
    ApplyPendingCanvasTransformLocked();

    glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);

    // 使用着色器程序
    int viewportX = 0;
    int viewportY = 0;
    int viewportW = width_;
    int viewportH = height_;
    // OES dimensions are a fallback for the interval before the protocol
    // supplies logical geometry. Once available, logical dimensions win so a
    // decoder crop/reconfigure cannot resize the remote canvas unexpectedly.
    CalculateActiveViewport(viewportX, viewportY, viewportW, viewportH);
    const Render::FrameMotionFrame motion = BeginMotionFrameLocked(oesWidth, oesHeight);
    {
        int drawX = viewportX, drawY = viewportY, drawW = viewportW, drawH = viewportH;
        ApplyMotionViewport(motion, drawX, drawY, drawW, drawH);
        glViewport(drawX, height_ - drawY - drawH, drawW, drawH);
    }

    // 缓存视口信息供 ArkTS 查询坐标映射
    lastVpX_ = viewportX;
    lastVpY_ = viewportY;
    lastVpW_ = viewportW;
    lastVpH_ = viewportH;
    PublishViewportSnapshot(viewportX, viewportY, viewportW, viewportH);

    // On the HarmonyOS PC emulator an OES program that had already drawn showed a new decoder's texture upside
    // down with identity transform and uniforms, while the same source linked afresh drew it upright. Each decoder
    // brings a new texture, so link a fresh program for it; once per decoder costs one small link.
    if (textureId != oesProgramTexture_) {
        if (InstallOesProgram()) {
            OH_LOG_INFO(LOG_APP, "[GL] OES program relinked for texture=%{public}u", textureId);
        }
        oesProgramTexture_ = textureId;
    }
    glUseProgram(shaderProgram_);

    // 绑定外部纹理
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_EXTERNAL_OES, textureId);
    glUniform1i(samplerLocation_, 0);
    glUniform1i(canvasRotationLocation_, canvasRotationQuarterTurns_);
    glUniform1i(canvasFlipXLocation_, canvasFlipX_ ? 1 : 0);
    glUniform1i(canvasFlipYLocation_, canvasFlipY_ ? 1 : 0);
    glUniformMatrix4fv(oesTransformLocation_, 1, GL_FALSE,
                       textureTransform.data());

    // 绘制全屏四边形
    glBindVertexArray(vao_);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glBindVertexArray(0);

    const auto drawAt = clock::now();
    // 交换缓冲区
    CaptureIfRequestedLocked(true, textureId, oesWidth, oesHeight, &textureTransform);
    FinishMotionFrameLocked(motion, oesWidth, oesHeight);
    const bool swapped = eglSwapBuffers(eglDisplay_, eglSurface_) == EGL_TRUE;
    if (swapped) {
        // OES staging sizes describe the configuration, which can differ
        // from the cropped decoder output. Publish only the transform receipt.
        PublishViewportSnapshot(lastVpX_, lastVpY_, lastVpW_, lastVpH_, true);
        oesRetainedTexture_ = textureId;
        oesRetainedTransform_ = textureTransform;
    }
    const auto swapAt = clock::now();

    GLenum err = glGetError();
    if (err != GL_NO_ERROR) {
        OH_LOG_WARN(LOG_APP, "[GL] 渲染后 GL 错误: %{public}x", err);
    }

    metrics.result = swapped ? RdpPresentResult::Presented : RdpPresentResult::SwapFailed;
    metrics.drawUs = std::chrono::duration_cast<std::chrono::microseconds>(
        drawAt - drawBeginAt).count();
    metrics.swapUs = std::chrono::duration_cast<std::chrono::microseconds>(
        swapAt - drawAt).count();
    const auto nowUs = std::chrono::duration_cast<std::chrono::microseconds>(
        swapAt.time_since_epoch()).count();
    presentationMetrics_.recordPresent(nowUs, metrics);
    oesFrameCount_++;
    if (oesFrameCount_ <= 3 || oesFrameCount_ % 120 == 0) {
        OH_LOG_INFO(LOG_APP,
                    "[GL] OES present path=oes logical=%{public}dx%{public}d texture=%{public}dx%{public}d surface=%{public}dx%{public}d viewport=%{public}d,%{public}d %{public}dx%{public}d scale=%{public}f",
                    logicalSourceWidth, logicalSourceHeight, oesWidth, oesHeight,
                    width_, height_, viewportX, viewportY, viewportW, viewportH,
                    canvasScale_);
    }
    return metrics;
}

void GLRenderer::Resize(int width, int height) {
    Render::CommitRendererResizeAndRedraw(
        [this, width, height]() {
            std::lock_guard<std::mutex> lock(lifecycleMutex_);
            if (!Render::CommitRendererResizeGeometry(
                    width_, height_, width, height)) {
                return false;
            }
            // The window's buffers follow the new size; otherwise the compositor stretches the old buffer over the
            // resized view (a split window that becomes full screen).
            ApplyBufferGeometryLocked(width_, height_);
            ApplyPendingCanvasTransformLocked();
            // Resize recalculates the logical remote viewport. Decoder dimensions are
            // only fallbacks while the first logical frame is still unavailable.
            CalculateActiveViewport(lastVpX_, lastVpY_, lastVpW_, lastVpH_);
            PublishViewportSnapshot(lastVpX_, lastVpY_, lastVpW_, lastVpH_);
            return true;
        },
        [this, width, height]() {
            OH_LOG_INFO(LOG_APP, "[GL] 渲染区域大小改为 %{public}dx%{public}d", width, height);
            // A quiet desktop may not deliver another encoded frame for several
            // seconds. Wake the current OES/raw owner after publishing the new
            // viewport so the retained texture is fitted to the resized window in
            // the same display interval instead of leaving WindowManager to stretch
            // the previous swap until the next network frame arrives.
            RequestRedraw();
        });
}

void GLRenderer::SetSourceSize(int width, int height) {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    SetSourceSizeLocked(width, height);
}

RdpSourceSizeResult GLRenderer::TrySetRdpSourceSize(const RdpRendererGeometryRequest& size) {
    std::unique_lock<std::mutex> lock(lifecycleMutex_, std::try_to_lock);
    if (!lock.owns_lock()) {
        return RdpSourceSizeResult::Busy;
    }
    if (destroying_ || size.olderThan(lastRdpSourceSize_)) {
        return RdpSourceSizeResult::Unavailable;
    }
    lastRdpSourceSize_ = size;
    SetSourceSizeLocked(size.width, size.height);
    return RdpSourceSizeResult::Applied;
}

void GLRenderer::SetSourceSizeLocked(int width, int height) {
    ApplyPendingCanvasTransformLocked();
    if (width <= 0 || height <= 0) {
        return;
    }
    if (sourceWidth_ == width && sourceHeight_ == height) {
        return;
    }
    sourceWidth_ = width;
    sourceHeight_ = height;
    // The logical size arrives before the next decoded frame. An OES decoder
    // may still have the previous output dimensions staged, so do not let
    // that old output determine the pre-frame snapshot.
    if (presentationPath_ == PresentationPath::OES) {
        oesSourceWidth_ = 0;
        oesSourceHeight_ = 0;
    }
    // This setter updates both logical/input geometry and the display aspect
    // ratio. RAW/OES decoder dimensions remain path-local fallbacks only.
    CalculateActiveViewport(lastVpX_, lastVpY_, lastVpW_, lastVpH_);
    PublishViewportSnapshot(lastVpX_, lastVpY_, lastVpW_, lastVpH_);
    OH_LOG_INFO(LOG_APP, "[GL] 视频源尺寸更新为 %{public}dx%{public}d", width, height);
}

void GLRenderer::SetOesSourceSize(int width, int height) {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (width <= 0 || height <= 0) {
        return;
    }
    if (oesSourceWidth_ == width && oesSourceHeight_ == height) {
        return;
    }
    oesSourceWidth_ = width;
    oesSourceHeight_ = height;
    // Do not publish or switch the active path here. Hardware callbacks can
    // arrive after a decoder rebind; only RenderFrame may make OES the visible
    // presentation path after it has acquired the current EGL surface.
    OH_LOG_DEBUG(LOG_APP, "[GL] OES texture size staged %{public}dx%{public}d", width, height);
}

uint64_t GLRenderer::SetCanvasTransform(double scale, double panX, double panY,
                                        int rotationQuarterTurns, bool flipX, bool flipY) {
    if (!std::isfinite(scale) || scale <= 0.0 || !std::isfinite(panX) || !std::isfinite(panY)) {
        OH_LOG_WARN(LOG_APP, "[GL] ignored invalid canvas transform");
        return 0;
    }
    const double clampedScale = std::clamp(scale, 0.05, kMaxCanvasScale);
    const int normalizedRotation = ((rotationQuarterTurns % 4) + 4) % 4;
    uint64_t publishedVersion = 0;
    // Publish a complete transform with a tiny seqlock. The UI thread never
    // waits for the EGL owner; the owner consumes the newest stable tuple.
    {
        std::lock_guard<std::mutex> publishLock(transformPublishMutex_);
        canvasTransformVersion_.fetch_add(1, std::memory_order_acq_rel);
        // Release on the sequence RMW alone does not publish its odd value
        // through subsequent relaxed payload stores to a reader's fence.
        std::atomic_thread_fence(std::memory_order_release);
        pendingCanvasScale_.store(clampedScale, std::memory_order_relaxed);
        pendingCanvasPanX_.store(panX, std::memory_order_relaxed);
        pendingCanvasPanY_.store(panY, std::memory_order_relaxed);
        pendingCanvasRotationQuarterTurns_.store(normalizedRotation, std::memory_order_relaxed);
        pendingCanvasFlipX_.store(flipX, std::memory_order_relaxed);
        pendingCanvasFlipY_.store(flipY, std::memory_order_relaxed);
        publishedVersion = canvasTransformVersion_.fetch_add(1, std::memory_order_release) + 1;
    }
    RequestRedraw();
    return publishedVersion;
}

void GLRenderer::RenderRetainedFrame(uint64_t expectedGeneration) {
    (void)PresentRetainedFrame(expectedGeneration);
}

RdpPresentMetrics GLRenderer::PresentRetainedFrame(uint64_t expectedGeneration) {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    return RenderRetainedFrameLocked(expectedGeneration);
}

RdpPresentMetrics GLRenderer::RenderRetainedFrameLocked(uint64_t expectedGeneration) {
    using clock = std::chrono::steady_clock;
    RdpPresentMetrics metrics;
    metrics.generation = expectedGeneration;
    metrics.retainedFrame = true;
    const bool followsProcessSurface = FollowsProcessSurface();
    const bool generationStale = followsProcessSurface && expectedGeneration != 0 &&
        expectedGeneration != g_rendererGeneration.load(std::memory_order_acquire);
    const bool surfaceUnavailable = IsSurfaceUnavailableLocked(followsProcessSurface);
    const bool rawReady = rawShaderProgram_ != 0 && rawTexture_ != 0 && rawTextureWidth_ > 0 &&
        rawTextureHeight_ > 0;
    const Render::PresentationPathKind activePath = presentationPath_ == PresentationPath::OES ?
        Render::PresentationPathKind::Oes : (presentationPath_ == PresentationPath::RAW_BGRA ?
            Render::PresentationPathKind::RawBgra : Render::PresentationPathKind::Unknown);
    const Render::RetainedPresentRoute route =
        Render::RetainedPresentRouteFor(activePath, rawReady, oesRetainedTexture_ != 0);
    if (generationStale || destroying_ || !initialized_ || route == Render::RetainedPresentRoute::NotReady ||
        surfaceUnavailable) {
        metrics.result = generationStale ? RdpPresentResult::GenerationMismatch :
            surfaceUnavailable ? RdpPresentResult::SurfaceDetached : RdpPresentResult::RendererNotReady;
        return metrics;
    }
    if (route == Render::RetainedPresentRoute::Oes) {
        // Redraw the hardware decoder's last frame on its own path; the raw texture and the OES staging size stay
        // as they are. A texture the decoder already released is not drawn.
        if (!MakeCurrent()) {
            metrics.result = RdpPresentResult::MakeCurrentFailed;
            return metrics;
        }
        const bool textureAlive = glIsTexture(oesRetainedTexture_) == GL_TRUE;
        ReleaseCurrent();
        if (!textureAlive) {
            oesRetainedTexture_ = 0;
            metrics.result = RdpPresentResult::RendererNotReady;
            return metrics;
        }
        const GLuint texture = oesRetainedTexture_;
        const Render::NativeImageTransform transform = oesRetainedTransform_;
        RdpPresentMetrics oes = PresentOesFrameLocked(texture, transform, {0, 0});
        // Only the decoder thread may keep the context between frames. A redraw runs on any thread: left bound here it
        // locks every other one out (EGL_BAD_ACCESS), which froze the picture and then failed the next surface.
        ReleaseCurrent();
        oes.generation = expectedGeneration;
        oes.retainedFrame = true;
        return oes;
    }
    if (!MakeCurrent()) {
        metrics.result = RdpPresentResult::MakeCurrentFailed;
        return metrics;
    }
    if (followsProcessSurface && expectedGeneration != 0 && expectedGeneration !=
            g_rendererGeneration.load(std::memory_order_acquire)) {
        ReleaseCurrent();
        metrics.result = RdpPresentResult::GenerationMismatch;
        return metrics;
    }
    ApplyPendingCanvasTransformLocked();
    const auto drawBeginAt = clock::now();
    int vpX = 0, vpY = 0, vpW = width_, vpH = height_;
    presentationPath_ = PresentationPath::RAW_BGRA;
    oesSourceWidth_ = 0;
    oesSourceHeight_ = 0;
    CalculateActiveViewport(vpX, vpY, vpW, vpH);
    const Render::FrameMotionFrame motion = BeginMotionFrameLocked(rawTextureWidth_, rawTextureHeight_);
    glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    {
        int drawX = vpX, drawY = vpY, drawW = vpW, drawH = vpH;
        ApplyMotionViewport(motion, drawX, drawY, drawW, drawH);
        glViewport(drawX, height_ - drawY - drawH, drawW, drawH);
    }
    lastVpX_ = vpX;
    lastVpY_ = vpY;
    lastVpW_ = vpW;
    lastVpH_ = vpH;
    PublishViewportSnapshot(vpX, vpY, vpW, vpH);
    glUseProgram(rawShaderProgram_);
    glUniform1i(rawSamplerLocation_, 0);
    if (rawCanvasRotationLocation_ >= 0) {
        glUniform1i(rawCanvasRotationLocation_, canvasRotationQuarterTurns_);
    }
    if (rawCanvasFlipXLocation_ >= 0) {
        glUniform1i(rawCanvasFlipXLocation_, canvasFlipX_ ? 1 : 0);
    }
    if (rawCanvasFlipYLocation_ >= 0) {
        glUniform1i(rawCanvasFlipYLocation_, canvasFlipY_ ? 1 : 0);
    }
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, rawTexture_);
    glBindVertexArray(vao_);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glBindVertexArray(0);
    const auto drawAt = clock::now();
    CaptureIfRequestedLocked(false, rawTexture_, rawTextureWidth_, rawTextureHeight_, nullptr);
    FinishMotionFrameLocked(motion, rawTextureWidth_, rawTextureHeight_);
    const bool swapped = eglSwapBuffers(eglDisplay_, eglSurface_) == EGL_TRUE;
    if (swapped) {
        PublishViewportSnapshot(lastVpX_, lastVpY_, lastVpW_, lastVpH_, true,
                                rawTextureWidth_, rawTextureHeight_, rawDecodedSize_);
    }
    const auto swapAt = clock::now();
    ReleaseCurrent();
    metrics.result = swapped ? RdpPresentResult::Presented : RdpPresentResult::SwapFailed;
    metrics.drawUs = std::chrono::duration_cast<std::chrono::microseconds>(
        drawAt - drawBeginAt).count();
    metrics.swapUs = std::chrono::duration_cast<std::chrono::microseconds>(
        swapAt - drawAt).count();
    const auto nowUs = std::chrono::duration_cast<std::chrono::microseconds>(
        swapAt.time_since_epoch()).count();
    presentationMetrics_.recordPresent(nowUs, metrics);
    return metrics;
}

// ============================================================
// Picture transitions (frame_motion_policy.h)
// ============================================================

bool GLRenderer::HoldFrameReveal() {
    {
        std::lock_guard<std::mutex> lock(motionMutex_);
        motion_.Hold(FrameMotionNowUs());
    }
    RequestRedraw();
    return true;
}

bool GLRenderer::StartFrameReveal(float originX, float originY, bool depth) {
    bool accepted = false;
    {
        std::lock_guard<std::mutex> lock(motionMutex_);
        accepted = motion_.StartFirstFrame(originX, originY, depth, FrameMotionNowUs());
    }
    if (accepted) {
        // A picture already presented under the cover starts the reveal on this redraw.
        RequestRedraw();
    }
    return accepted;
}

bool GLRenderer::ArmResolutionReveal(float originX, float originY) {
    bool accepted = false;
    {
        std::lock_guard<std::mutex> lock(motionMutex_);
        accepted = motion_.ArmResolution(originX, originY, FrameMotionNowUs());
    }
    if (accepted) {
        // Keep the picture as it is now, before the remote answers with a new size.
        RequestRedraw();
    }
    return accepted;
}

bool GLRenderer::ArmCrossfadeMotion() {
    bool accepted = false;
    {
        std::lock_guard<std::mutex> lock(motionMutex_);
        accepted = motion_.ArmCrossfade(FrameMotionNowUs());
    }
    if (accepted) {
        RequestRedraw();
    }
    return accepted;
}

void GLRenderer::CancelFrameMotion() {
    bool wasActive = false;
    {
        std::lock_guard<std::mutex> lock(motionMutex_);
        wasActive = motion_.kind() != Render::FrameMotionKind::None;
        motion_.Cancel();
    }
    if (motionClock_) {
        motionClock_->Stop();
    }
    if (wasActive) {
        RequestRedraw();
    }
}

Render::FrameMotionFrame GLRenderer::BeginMotionFrameLocked(int contentWidth, int contentHeight) {
    std::lock_guard<std::mutex> lock(motionMutex_);
    return motion_.OnPresent(FrameMotionNowUs(), width_, height_, contentWidth, contentHeight);
}

void GLRenderer::ApplyMotionViewport(const Render::FrameMotionFrame& frame,
                                     int& vpX, int& vpY, int& vpW, int& vpH) {
    if (!frame.overlay || std::fabs(frame.depthScale - 1.0f) < 1e-4f) {
        return;
    }
    // Display only: the published viewport (input, cursor, 截屏) keeps the settled rectangle.
    const double scale = frame.depthScale;
    const double cx = frame.centerX;
    const double cy = frame.centerY;
    vpX = static_cast<int>(std::lround(cx + (static_cast<double>(vpX) - cx) * scale));
    vpY = static_cast<int>(std::lround(cy + (static_cast<double>(vpY) - cy) * scale));
    vpW = std::max(1, static_cast<int>(std::lround(static_cast<double>(vpW) * scale)));
    vpH = std::max(1, static_cast<int>(std::lround(static_cast<double>(vpH) * scale)));
}

bool GLRenderer::EnsureMotionProgramLocked() {
    if (motionProgram_ != 0) {
        return true;
    }
    if (motionProgramFailed_) {
        return false;
    }
    GLuint vertShader = CompileShader(GL_VERTEX_SHADER, VERTEX_SHADER_MOTION);
    GLuint fragShader = CompileShader(GL_FRAGMENT_SHADER, FRAGMENT_SHADER_MOTION);
    if (vertShader == 0 || fragShader == 0) {
        if (vertShader) glDeleteShader(vertShader);
        if (fragShader) glDeleteShader(fragShader);
        motionProgramFailed_ = true;
        OH_LOG_WARN(LOG_APP, "[GL] picture transition shader unavailable; transitions disabled");
        return false;
    }
    GLuint program = glCreateProgram();
    glAttachShader(program, vertShader);
    glAttachShader(program, fragShader);
    glLinkProgram(program);
    GLint linked = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
    glDetachShader(program, vertShader);
    glDetachShader(program, fragShader);
    glDeleteShader(vertShader);
    glDeleteShader(fragShader);
    if (!linked) {
        glDeleteProgram(program);
        motionProgramFailed_ = true;
        OH_LOG_WARN(LOG_APP, "[GL] picture transition program link failed; transitions disabled");
        return false;
    }
    motionProgram_ = program;
    motionSizeLocation_ = glGetUniformLocation(program, "uSize");
    motionCenterLocation_ = glGetUniformLocation(program, "uCenter");
    motionRadiusLocation_ = glGetUniformLocation(program, "uRadius");
    motionFeatherLocation_ = glGetUniformLocation(program, "uFeather");
    motionRingLocation_ = glGetUniformLocation(program, "uRing");
    motionDotRadiusLocation_ = glGetUniformLocation(program, "uDotRadius");
    motionDotAlphaLocation_ = glGetUniformLocation(program, "uDotAlpha");
    motionBlurLocation_ = glGetUniformLocation(program, "uBlur");
    motionBlurTexelLocation_ = glGetUniformLocation(program, "uBlurTexel");
    motionOutsideSnapshotLocation_ = glGetUniformLocation(program, "uOutsideSnapshot");
    motionCrossfadeAlphaLocation_ = glGetUniformLocation(program, "uCrossfadeAlpha");
    motionSnapshotMapLocation_ = glGetUniformLocation(program, "uSnapshotMap");
    motionSnapshotSamplerLocation_ = glGetUniformLocation(program, "uSnapshot");
    motionBlurSamplerLocation_ = glGetUniformLocation(program, "uBlurred");
    return true;
}

bool GLRenderer::CopySurfaceToMotionTargetLocked(GLuint& texture, GLuint& fbo, int& targetWidth,
                                                 int& targetHeight, int width, int height, bool linear) {
    if (width <= 0 || height <= 0 || width_ <= 0 || height_ <= 0) {
        return false;
    }
    if (texture == 0 || fbo == 0 || targetWidth != width || targetHeight != height) {
        if (fbo != 0) {
            glDeleteFramebuffers(1, &fbo);
            fbo = 0;
        }
        if (texture != 0) {
            glDeleteTextures(1, &texture);
            texture = 0;
        }
        targetWidth = 0;
        targetHeight = 0;
        // Unit 3 keeps the presentation paths' unit-0 bindings untouched.
        glActiveTexture(GL_TEXTURE3);
        glGenTextures(1, &texture);
        glBindTexture(GL_TEXTURE_2D, texture);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        glBindTexture(GL_TEXTURE_2D, 0);
        glActiveTexture(GL_TEXTURE0);
        glGenFramebuffers(1, &fbo);
        glBindFramebuffer(GL_FRAMEBUFFER, fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
        const bool complete = glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        if (!complete) {
            glDeleteFramebuffers(1, &fbo);
            glDeleteTextures(1, &texture);
            fbo = 0;
            texture = 0;
            OH_LOG_WARN(LOG_APP, "[GL] picture transition target %{public}dx%{public}d incomplete", width, height);
            return false;
        }
        targetWidth = width;
        targetHeight = height;
    }
    // Errors left by earlier work must not be charged to this blit. Bounded: a lost context can keep reporting.
    for (int drained = 0; drained < 8 && glGetError() != GL_NO_ERROR; ++drained) {
    }
    glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, fbo);
    const bool readable = glCheckFramebufferStatus(GL_READ_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE &&
        glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
    GLenum blitError = GL_NO_ERROR;
    if (readable) {
        glBlitFramebuffer(0, 0, width_, height_, 0, 0, width, height, GL_COLOR_BUFFER_BIT,
                          linear ? GL_LINEAR : GL_NEAREST);
        blitError = glGetError();
    }
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    if (!readable || blitError != GL_NO_ERROR) {
        // A multisampled or otherwise incompatible window surface rejects the copy (GL_INVALID_OPERATION). The
        // target then holds nothing usable: the caller drops the transition instead of drawing garbage over it.
        OH_LOG_WARN(LOG_APP, "[GL] picture transition copy failed complete=%{public}d err=%{public}x",
                    readable ? 1 : 0, blitError);
        return false;
    }
    return true;
}

void GLRenderer::ReleaseMotionTargetsLocked() {
    if (motionSnapshotFbo_ != 0) {
        glDeleteFramebuffers(1, &motionSnapshotFbo_);
        motionSnapshotFbo_ = 0;
    }
    if (motionSnapshotTexture_ != 0) {
        glDeleteTextures(1, &motionSnapshotTexture_);
        motionSnapshotTexture_ = 0;
    }
    if (motionBlurFbo_ != 0) {
        glDeleteFramebuffers(1, &motionBlurFbo_);
        motionBlurFbo_ = 0;
    }
    if (motionBlurTexture_ != 0) {
        glDeleteTextures(1, &motionBlurTexture_);
        motionBlurTexture_ = 0;
    }
    motionSnapshotWidth_ = 0;
    motionSnapshotHeight_ = 0;
    motionBlurWidth_ = 0;
    motionBlurHeight_ = 0;
}

void GLRenderer::DestroyMotionResourcesLocked(bool hasCurrent) {
    if (hasCurrent) {
        ReleaseMotionTargetsLocked();
        if (motionProgram_ != 0) {
            glDeleteProgram(motionProgram_);
        }
    }
    // Without a current context the names cannot be deleted; they die with the context.
    motionProgram_ = 0;
    motionProgramFailed_ = false;
    motionSnapshotTexture_ = 0;
    motionSnapshotFbo_ = 0;
    motionBlurTexture_ = 0;
    motionBlurFbo_ = 0;
    motionSnapshotWidth_ = 0;
    motionSnapshotHeight_ = 0;
    motionBlurWidth_ = 0;
    motionBlurHeight_ = 0;
}

void GLRenderer::FinishMotionFrameLocked(const Render::FrameMotionFrame& frame,
                                         int contentWidth, int contentHeight) {
    if (frame.releaseSnapshot &&
        (motionSnapshotTexture_ != 0 || motionBlurTexture_ != 0)) {
        ReleaseMotionTargetsLocked();
    }
    if (frame.captureSnapshot) {
        const bool captured = CopySurfaceToMotionTargetLocked(
            motionSnapshotTexture_, motionSnapshotFbo_, motionSnapshotWidth_, motionSnapshotHeight_,
            width_, height_, false);
        if (captured) {
            motionSnapshotViewport_ = Render::FrameMotionRect {lastVpX_, lastVpY_, lastVpW_, lastVpH_};
        }
        std::lock_guard<std::mutex> lock(motionMutex_);
        if (captured) {
            motion_.OnSnapshotCaptured(FrameMotionNowUs(), width_, height_, contentWidth, contentHeight);
        } else {
            motion_.OnSnapshotFailed();
        }
    }
    if (!frame.overlay) {
        return;
    }
    if (!EnsureMotionProgramLocked() || (frame.outsideSnapshot && motionSnapshotTexture_ == 0)) {
        // Never cover a picture with an overlay that cannot draw correctly.
        std::lock_guard<std::mutex> lock(motionMutex_);
        motion_.Cancel();
        return;
    }
    Render::FrameMotionSnapshotMap snapshotMap = Render::FrameMotionSnapshotMapFor(
        width_, height_, Render::FrameMotionRect {0, 0, width_, height_}, width_, height_,
        Render::FrameMotionRect {0, 0, width_, height_});
    if (frame.remapSnapshot) {
        // The window changed during the crossfade: the kept picture's viewport lands on the current one.
        snapshotMap = Render::FrameMotionSnapshotMapFor(
            motionSnapshotWidth_, motionSnapshotHeight_, motionSnapshotViewport_, width_, height_,
            Render::FrameMotionRect {lastVpX_, lastVpY_, lastVpW_, lastVpH_});
        if (!snapshotMap.valid) {
            std::lock_guard<std::mutex> lock(motionMutex_);
            motion_.Cancel();
            return;
        }
    }
    float blur = 0.0f;
    if (frame.blur > 0.01f && frame.radius > 0.0f) {
        const int blurWidth = std::max(1, width_ / 4);
        const int blurHeight = std::max(1, height_ / 4);
        if (CopySurfaceToMotionTargetLocked(motionBlurTexture_, motionBlurFbo_, motionBlurWidth_,
                                            motionBlurHeight_, blurWidth, blurHeight, true)) {
            blur = frame.blur;
        }
    }
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glViewport(0, 0, width_, height_);
    glEnable(GL_BLEND);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glUseProgram(motionProgram_);
    glUniform2f(motionSizeLocation_, static_cast<float>(width_), static_cast<float>(height_));
    glUniform2f(motionCenterLocation_, frame.centerX, frame.centerY);
    glUniform1f(motionRadiusLocation_, frame.radius);
    glUniform1f(motionFeatherLocation_, std::max(1.0f, frame.feather));
    glUniform1f(motionRingLocation_, frame.ringAlpha);
    glUniform1f(motionDotRadiusLocation_, frame.dotRadius);
    glUniform1f(motionDotAlphaLocation_, frame.dotRadius > 0.0f ? frame.dotAlpha : 0.0f);
    glUniform1f(motionBlurLocation_, blur);
    glUniform2f(motionBlurTexelLocation_,
                motionBlurWidth_ > 0 ? 1.0f / static_cast<float>(motionBlurWidth_) : 0.0f,
                motionBlurHeight_ > 0 ? 1.0f / static_cast<float>(motionBlurHeight_) : 0.0f);
    glUniform1i(motionOutsideSnapshotLocation_, frame.outsideSnapshot ? 1 : 0);
    if (motionCrossfadeAlphaLocation_ >= 0) {
        glUniform1f(motionCrossfadeAlphaLocation_, frame.crossfadeAlpha);
    }
    if (motionSnapshotMapLocation_ >= 0) {
        glUniform4f(motionSnapshotMapLocation_, snapshotMap.scaleX, snapshotMap.scaleY,
                    snapshotMap.offsetX, snapshotMap.offsetY);
    }
    glActiveTexture(GL_TEXTURE3);
    glBindTexture(GL_TEXTURE_2D, motionSnapshotTexture_);
    glUniform1i(motionSnapshotSamplerLocation_, 3);
    glActiveTexture(GL_TEXTURE4);
    glBindTexture(GL_TEXTURE_2D, motionBlurTexture_);
    glUniform1i(motionBlurSamplerLocation_, 4);
    glBindVertexArray(vao_);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glBindVertexArray(0);
    glBindTexture(GL_TEXTURE_2D, 0);
    glActiveTexture(GL_TEXTURE3);
    glBindTexture(GL_TEXTURE_2D, 0);
    glActiveTexture(GL_TEXTURE0);
    glDisable(GL_BLEND);
    if (frame.wantsFrames) {
        StartMotionClock();
    }
}

void GLRenderer::StartMotionClock() {
    if (!motionClock_) {
        return;
    }
    const std::shared_ptr<MotionLink> link = motionLink_;
    const auto tick = [link]() {
        std::lock_guard<std::mutex> linkLock(link->mutex);
        GLRenderer* renderer = link->renderer;
        if (renderer == nullptr) {
            return false;
        }
        bool wants = false;
        {
            std::lock_guard<std::mutex> lock(renderer->motionMutex_);
            wants = renderer->motion_.WantsFrames(FrameMotionNowUs());
        }
        // Also redraw on the tick that stops: that present ends the motion and draws the picture without the overlay.
        renderer->RequestRedraw();
        return wants;
    };
    const auto stall = [link]() {
        // Vsync stopped mid-transition: a still desktop would keep the last overlay frame, so show the picture now.
        std::lock_guard<std::mutex> linkLock(link->mutex);
        GLRenderer* renderer = link->renderer;
        if (renderer == nullptr) {
            return;
        }
        {
            std::lock_guard<std::mutex> lock(renderer->motionMutex_);
            renderer->motion_.Cancel();
        }
        renderer->RequestRedraw();
    };
    if (!motionClock_->Start(tick, stall)) {
        // Without vsync the transition would stall on a still picture; show the picture at once instead. The redraw
        // is asynchronous, so asking for it while this present holds its locks is safe.
        {
            std::lock_guard<std::mutex> lock(motionMutex_);
            motion_.Cancel();
        }
        RequestRedraw();
    }
}

void GLRenderer::CalculateViewport(int sourceWidth, int sourceHeight,
                                   int& vpX, int& vpY, int& vpW, int& vpH) const {
    vpX = 0;
    vpY = 0;
    vpW = width_;
    vpH = height_;
    if (width_ <= 0 || height_ <= 0 || sourceWidth <= 0 || sourceHeight <= 0) {
        return;
    }
    const bool swapSourceAxes = (canvasRotationQuarterTurns_ % 2) != 0;
    const int displaySourceWidth = swapSourceAxes ? sourceHeight : sourceWidth;
    const int displaySourceHeight = swapSourceAxes ? sourceWidth : sourceHeight;
    const double scaleW = static_cast<double>(width_) / static_cast<double>(displaySourceWidth);
    const double scaleH = static_cast<double>(height_) / static_cast<double>(displaySourceHeight);
    const double contain = std::min(scaleW, scaleH);
    const double scale = contain * canvasScale_;
    vpW = std::max(1, static_cast<int>(std::lround(static_cast<double>(displaySourceWidth) * scale)));
    vpH = std::max(1, static_cast<int>(std::lround(static_cast<double>(displaySourceHeight) * scale)));
    vpX = static_cast<int>(std::lround(static_cast<double>(width_ - vpW) / 2.0 + canvasPanX_));
    vpY = static_cast<int>(std::lround(static_cast<double>(height_ - vpH) / 2.0 + canvasPanY_));
}

void GLRenderer::CalculateActiveViewport(int& vpX, int& vpY, int& vpW, int& vpH) const {
    Render::PresentationPathKind path = Render::PresentationPathKind::Unknown;
    if (presentationPath_ == PresentationPath::RAW_BGRA) {
        path = Render::PresentationPathKind::RawBgra;
    } else if (presentationPath_ == PresentationPath::OES) {
        path = Render::PresentationPathKind::Oes;
    }
    const auto source = Render::SelectPresentationGeometry(
        path, sourceWidth_, sourceHeight_, rawPresentationWidth_,
        rawPresentationHeight_, rawTextureWidth_, rawTextureHeight_,
        oesSourceWidth_, oesSourceHeight_);
    CalculateViewport(source.width, source.height, vpX, vpY, vpW, vpH);
}

void GLRenderer::GetViewportSnapshot(int& vpX, int& vpY, int& vpW, int& vpH,
                                     int& sourceWidth, int& sourceHeight,
                                     int& surfaceWidth, int& surfaceHeight,
                                     uint64_t& transformVersion,
                                     uint64_t* presentedTransformVersion,
                                     RendererPresentedOutput* output) const {
    for (;;) {
        const uint64_t before = viewportSnapshotVersion_.load(std::memory_order_acquire);
        if ((before & 1U) != 0U) {
            continue;
        }
        vpX = snapshotVpX_.load(std::memory_order_relaxed);
        vpY = snapshotVpY_.load(std::memory_order_relaxed);
        vpW = snapshotVpW_.load(std::memory_order_relaxed);
        vpH = snapshotVpH_.load(std::memory_order_relaxed);
        sourceWidth = snapshotSourceWidth_.load(std::memory_order_relaxed);
        sourceHeight = snapshotSourceHeight_.load(std::memory_order_relaxed);
        surfaceWidth = snapshotSurfaceWidth_.load(std::memory_order_relaxed);
        surfaceHeight = snapshotSurfaceHeight_.load(std::memory_order_relaxed);
        transformVersion = snapshotTransformVersion_.load(std::memory_order_relaxed);
        if (presentedTransformVersion != nullptr) {
            *presentedTransformVersion = snapshotPresentedTransformVersion_.load(std::memory_order_relaxed);
        }
        if (output != nullptr) {
            output->width = snapshotOutputWidth_.load(std::memory_order_relaxed);
            output->height = snapshotOutputHeight_.load(std::memory_order_relaxed);
            output->decodedSize.width = snapshotDecodedWidth_.load(std::memory_order_relaxed);
            output->decodedSize.height = snapshotDecodedHeight_.load(std::memory_order_relaxed);
            const int turns = snapshotRotationQuarterTurns_.load(std::memory_order_relaxed);
            const int displayedWidth = turns % 2 == 0 ? output->width : output->height;
            output->scalePercent = displayedWidth > 0 && vpW > 0 ? 100.0 * vpW / displayedWidth : 0.0;
        }
        // Keep every relaxed payload read before the final sequence check.
        std::atomic_thread_fence(std::memory_order_acquire);
        const uint64_t after = viewportSnapshotVersion_.load(std::memory_order_acquire);
        if (before == after) {
            return;
        }
    }
}

RendererCanvasTransformSnapshot GLRenderer::GetCanvasTransformSnapshot() const {
    RendererCanvasTransformSnapshot snapshot;
    for (;;) {
        const uint64_t before = viewportSnapshotVersion_.load(std::memory_order_acquire);
        if ((before & 1U) != 0U) {
            continue;
        }
        snapshot.version = snapshotTransformVersion_.load(std::memory_order_relaxed);
        snapshot.rotationQuarterTurns =
            snapshotRotationQuarterTurns_.load(std::memory_order_relaxed);
        snapshot.flipX = snapshotFlipX_.load(std::memory_order_relaxed);
        snapshot.flipY = snapshotFlipY_.load(std::memory_order_relaxed);
        // Keep every relaxed payload read before the final sequence check.
        std::atomic_thread_fence(std::memory_order_acquire);
        const uint64_t after = viewportSnapshotVersion_.load(std::memory_order_acquire);
        if (before == after) {
            snapshot.valid = snapshot.version != 0U;
            return snapshot;
        }
    }
}

void GLRenderer::PublishViewportSnapshot(int vpX, int vpY, int vpW, int vpH,
                                         bool presented, int outputWidth, int outputHeight,
                                         Render::PresentationGeometrySize decodedSize) {
    viewportSnapshotVersion_.fetch_add(1, std::memory_order_acq_rel);
    // Pair through the payload with both snapshot readers' acquire fences;
    // a reader of newer geometry cannot retain the preceding even sequence.
    std::atomic_thread_fence(std::memory_order_release);
    // Logical resize/transform publication is useful to input mapping but is
    // not a presentation receipt. Any changed geometry invalidates the old
    // receipt until the matching draw has actually swapped successfully.
    const bool geometryChanged = snapshotVpX_.load(std::memory_order_relaxed) != vpX ||
        snapshotVpY_.load(std::memory_order_relaxed) != vpY ||
        snapshotVpW_.load(std::memory_order_relaxed) != vpW ||
        snapshotVpH_.load(std::memory_order_relaxed) != vpH ||
        snapshotSourceWidth_.load(std::memory_order_relaxed) != sourceWidth_ ||
        snapshotSourceHeight_.load(std::memory_order_relaxed) != sourceHeight_ ||
        snapshotSurfaceWidth_.load(std::memory_order_relaxed) != width_ ||
        snapshotSurfaceHeight_.load(std::memory_order_relaxed) != height_ ||
        snapshotTransformVersion_.load(std::memory_order_relaxed) != appliedCanvasTransformVersion_ ||
        snapshotRotationQuarterTurns_.load(std::memory_order_relaxed) != canvasRotationQuarterTurns_ ||
        snapshotFlipX_.load(std::memory_order_relaxed) != canvasFlipX_ ||
        snapshotFlipY_.load(std::memory_order_relaxed) != canvasFlipY_;
    if (presented || geometryChanged) {
        snapshotPresentedTransformVersion_.store(
            presented ? appliedCanvasTransformVersion_ : 0, std::memory_order_relaxed);
        snapshotOutputWidth_.store(presented ? outputWidth : 0, std::memory_order_relaxed);
        snapshotOutputHeight_.store(presented ? outputHeight : 0, std::memory_order_relaxed);
        snapshotDecodedWidth_.store(presented ? decodedSize.width : 0, std::memory_order_relaxed);
        snapshotDecodedHeight_.store(presented ? decodedSize.height : 0, std::memory_order_relaxed);
    }
    snapshotVpX_.store(vpX, std::memory_order_relaxed);
    snapshotVpY_.store(vpY, std::memory_order_relaxed);
    snapshotVpW_.store(vpW, std::memory_order_relaxed);
    snapshotVpH_.store(vpH, std::memory_order_relaxed);
    snapshotSourceWidth_.store(sourceWidth_, std::memory_order_relaxed);
    snapshotSourceHeight_.store(sourceHeight_, std::memory_order_relaxed);
    snapshotSurfaceWidth_.store(width_, std::memory_order_relaxed);
    snapshotSurfaceHeight_.store(height_, std::memory_order_relaxed);
    snapshotTransformVersion_.store(appliedCanvasTransformVersion_, std::memory_order_relaxed);
    snapshotRotationQuarterTurns_.store(
        canvasRotationQuarterTurns_, std::memory_order_relaxed);
    snapshotFlipX_.store(canvasFlipX_, std::memory_order_relaxed);
    snapshotFlipY_.store(canvasFlipY_, std::memory_order_relaxed);
    viewportSnapshotVersion_.fetch_add(1, std::memory_order_release);
}

RdpPresentationMetricsSnapshot GLRenderer::GetPresentationStats() {
    // presentationMetrics_ has its own mutex.  Do not take the EGL lifecycle
    // lock here: RenderFrame/PresentRawBGRA hold it across eglSwapBuffers(),
    // and diagnostics is polled from the UI timer thread.
    const auto nowUs = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
    return presentationMetrics_.snapshot(nowUs);
}

static void DestroyRendererEgl(EGLDisplay display, EGLSurface surface, EGLContext context,
                               bool hasCurrent, bool detachedWindowSurface) {
    if (display == EGL_NO_DISPLAY) { return; }
    if (hasCurrent) {
        eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    }
    // The window may already have been retired by the platform. The context
    // was created by this renderer and must still be released.
    if (!detachedWindowSurface && surface != EGL_NO_SURFACE) {
        eglDestroySurface(display, surface);
    }
    if (context != EGL_NO_CONTEXT) {
        eglDestroyContext(display, context);
    }
}

void GLRenderer::Destroy() {
    // Detach the vsync tick before taking the lifecycle lock: the tick holds the link while it asks for a redraw.
    if (motionLink_) {
        std::lock_guard<std::mutex> linkLock(motionLink_->mutex);
        motionLink_->renderer = nullptr;
    }
    if (motionClock_) {
        motionClock_->Stop();
    }
    {
        std::lock_guard<std::mutex> motionLock(motionMutex_);
        motion_.Cancel();
    }
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (destroying_) {
        OH_LOG_INFO(LOG_APP, "[GL] Destroy skipped: already destroying");
        return;
    }
    destroying_ = true;
    {
        std::lock_guard<std::mutex> callbackLock(redrawCallbackMutex_);
        redrawCallback_ = nullptr;
        sessionRedrawCallback_ = nullptr;
    }
    {
        // A pending 截屏 is cancelled now rather than waiting out its timeout.
        std::lock_guard<std::mutex> captureLock(captureMutex_);
        if (captureRequestToken_ != 0) {
            captureDoneToken_ = captureRequestToken_;
            captureRequestToken_ = 0;
            capturePixels_.clear();
        }
    }
    captureCv_.notify_all();
    const bool detachedWindowSurface = eglSurface_ != EGL_NO_SURFACE &&
        eglNativeWindow_ != nullptr &&
        (OwnSurfaceDetached() ||
         (usesProcessSurface_ &&
          (g_surfaceDetached.load(std::memory_order_acquire) ||
           !g_surfaceReady.load(std::memory_order_acquire) ||
           IsProcessSurfaceSuperseded())));
    EGLNativeWindowType surfaceWindow = 0;
    bool surfaceWindowOwned = false;
    if (usesProcessSurface_) {
        std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
        surfaceWindow = g_nativeWindow;
        surfaceWindowOwned = g_surfaceIdWindowOwned;
    } else {
        surfaceWindow = reinterpret_cast<EGLNativeWindowType>(explicitNativeWindow_);
        surfaceWindowOwned = explicitNativeWindow_ != nullptr;
    }
    OH_LOG_INFO(LOG_APP,
                "[GL] Destroy begin init=%{public}d display=%{public}p surface=%{public}p context=%{public}p detached=%{public}d win=%{public}p owned=%{public}d",
                initialized_ ? 1 : 0,
                reinterpret_cast<void*>(eglDisplay_),
                reinterpret_cast<void*>(eglSurface_),
                reinterpret_cast<void*>(eglContext_),
                detachedWindowSurface ? 1 : 0,
                reinterpret_cast<void*>(surfaceWindow),
                surfaceWindowOwned ? 1 : 0);
    bool hasCurrent = false;
    if (initialized_ && !detachedWindowSurface) {
        hasCurrent = MakeCurrent();
    } else if (detachedWindowSurface && eglDisplay_ != EGL_NO_DISPLAY &&
        eglContext_ != EGL_NO_CONTEXT) {
        hasCurrent = eglMakeCurrent(eglDisplay_, EGL_NO_SURFACE, EGL_NO_SURFACE, eglContext_) == EGL_TRUE;
        OH_LOG_INFO(LOG_APP, "[GL] Destroy: bind without detached window current=%{public}d", hasCurrent ? 1 : 0);
    }
    if (hasCurrent && shaderProgram_) {
        glDeleteProgram(shaderProgram_);
    }
    shaderProgram_ = 0;
    oesProgramTexture_ = 0;
    oesRetainedTexture_ = 0;
    if (hasCurrent && rawShaderProgram_) {
        glDeleteProgram(rawShaderProgram_);
    }
    rawShaderProgram_ = 0;
    if (hasCurrent && rawTexture_) {
        glDeleteTextures(1, &rawTexture_);
    }
    rawTexture_ = 0;
    rawTextureWidth_ = 0;
    rawTextureHeight_ = 0;
    DestroyPlanarLocked(hasCurrent);
    DestroyMotionResourcesLocked(hasCurrent);
    rawPresentationWidth_ = 0;
    rawPresentationHeight_ = 0;
    rawDecodedSize_ = {0, 0};
    if (hasCurrent) {
        DestroyUploadPbosLocked();
    } else {
        uploadPbo_[0] = 0;
        uploadPbo_[1] = 0;
        uploadPboCapacity_[0] = 0;
        uploadPboCapacity_[1] = 0;
        uploadPboIndex_ = 0;
    }
    pboUploadEnabled_ = false;
    if (hasCurrent && vbo_) {
        glDeleteBuffers(1, &vbo_);
    }
    vbo_ = 0;
    if (hasCurrent && vao_) {
        glDeleteVertexArrays(1, &vao_);
    }
    vao_ = 0;
    const EGLDisplay displayLease = eglDisplay_;
    const bool releaseDisplayLease = eglDisplayLeaseHeld_;
    DestroyRendererEgl(eglDisplay_, eglSurface_, eglContext_, hasCurrent, detachedWindowSurface);
    eglSurface_ = EGL_NO_SURFACE;
    eglContext_ = EGL_NO_CONTEXT;
    eglDisplay_ = EGL_NO_DISPLAY;
    eglDisplayLeaseHeld_ = false;
    if (releaseDisplayLease) {
        ReleaseSharedEglDisplay(displayLease, !detachedWindowSurface);
    }
    rawPresentationWidth_ = 0;
    rawPresentationHeight_ = 0;
    rawDecodedSize_ = {0, 0};
    if (usesProcessSurface_) {
        std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
        const bool ownsSurfaceWindow = g_surfaceIdWindowOwned && g_nativeWindow != 0 &&
            rendererHandle_ > 0 &&
            g_surfaceOwnerHandle.load(std::memory_order_acquire) == rendererHandle_;
        if (ownsSurfaceWindow) {
            OH_LOG_INFO(LOG_APP, "[GL] Destroy: clear renderer-owned XComponent NativeWindow state win=%{public}p",
                        reinterpret_cast<void*>(g_nativeWindow));
            g_nativeWindow = 0;
            g_surfaceId = 0;
            g_surfaceReady.store(false, std::memory_order_release);
            g_surfaceIdWindowOwned = false;
            g_surfaceOwnerHandle.store(0, std::memory_order_release);
            g_processSurfaceWindowGeneration.fetch_add(1, std::memory_order_acq_rel);
        }
    }
    eglNativeWindow_ = nullptr;
    boundProcessSurfaceGeneration_ = 0;
    if (!usesProcessSurface_ && explicitNativeWindow_ != nullptr) {
        OH_NativeWindow_DestroyNativeWindow(
            static_cast<OHNativeWindow*>(explicitNativeWindow_));
        explicitNativeWindow_ = nullptr;
    }
    initialized_ = false;
    destroying_ = false;
    OH_LOG_INFO(LOG_APP, "[GL] 渲染器已销毁");
}

// ============================================================
// NAPI 包装
// ============================================================

namespace {

// 存储活跃的渲染器实例 (NAPI 层传回的用户数据中)
struct RendererContext {
    std::shared_ptr<GLRenderer> renderer;
    uint64_t generation = 0;
    Render::DecoderSessionIdentity owner;
    Render::DecoderSessionIdentity boundOwner;
    bool active = false;
    bool detached = true;
    bool destroying = false;
};

// One slot per live picture session (several may present at the same time: Pad split screen, PC windows): the
// session's interactive renderer and its session redraw callback. Guarded by g_activeRendererMutex.
struct ActiveRendererSlot {
    Render::DecoderSessionIdentity owner;
    int64_t handle = 0;
    std::function<void()> redrawCallback;
    uint64_t redrawToken = 0;
};
static std::mutex g_activeRendererMutex;
static std::vector<ActiveRendererSlot> g_activeRenderers;
// A renderer made before its session exists (doConnect creates it first): the next activation adopts it.
static int64_t g_pendingRendererHandle = 0;
// Decoder callbacks can outlive the UI-side numeric handle. Handles must not
// be raw addresses: a destroyed context can be allocated at the same address
// during a fast PIP surface transfer, making an old callback target a new
// renderer. Keep monotonically increasing opaque IDs in the same registry
// mutex so stale callbacks are rejected before any context is dereferenced.
static std::atomic<int64_t> g_nextRendererHandle {1};
static std::unordered_map<int64_t, std::shared_ptr<RendererContext>> g_rendererContexts;
static uint64_t g_nextRedrawCallbackToken = 1;
// A session redraw callback registered without an owner while no session is live yet: adopted with the renderer.
static std::function<void()> g_pendingRedrawCallback;
static uint64_t g_pendingRedrawCallbackToken = 0;

static std::shared_ptr<RendererContext> FindRendererContextLocked(int64_t handle) {
    if (handle <= 0) {
        return nullptr;
    }
    const auto it = g_rendererContexts.find(handle);
    return it == g_rendererContexts.end() ? nullptr : it->second;
}

static ActiveRendererSlot* RendererSlotLocked(const Render::DecoderSessionIdentity& owner) {
    if (!owner.valid()) {
        return nullptr;
    }
    for (ActiveRendererSlot& slot : g_activeRenderers) {
        if (slot.owner == owner) {
            return &slot;
        }
    }
    return nullptr;
}

static ActiveRendererSlot* RendererSlotForHandleLocked(int64_t handle) {
    if (handle <= 0) {
        return nullptr;
    }
    for (ActiveRendererSlot& slot : g_activeRenderers) {
        if (slot.handle == handle) {
            return &slot;
        }
    }
    return nullptr;
}

// Entry points without an owner (single-session callers): the only live session's renderer, or the pending one
// while no session is live yet. With several live sessions such a call resolves to nothing.
static int64_t ImplicitActiveRendererHandleLocked() {
    if (g_activeRenderers.size() == 1) {
        return g_activeRenderers.front().handle;
    }
    return g_activeRenderers.empty() ? g_pendingRendererHandle : 0;
}

static bool IsActiveRendererHandleLocked(int64_t handle) {
    const auto ctx = FindRendererContextLocked(handle);
    return handle > 0 &&
        (handle == g_pendingRendererHandle || RendererSlotForHandleLocked(handle) != nullptr) &&
        ctx != nullptr && ctx->active && !ctx->detached && !ctx->destroying;
}

static int64_t ActiveRendererHandleForOwnerLocked(const Render::DecoderSessionIdentity& owner) {
    const ActiveRendererSlot* slot = RendererSlotLocked(owner);
    return slot != nullptr ? slot->handle : 0;
}

static bool IsActiveRendererOwnerAndHandleLocked(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    const auto ctx = FindRendererContextLocked(handle);
    return handle > 0 && ActiveRendererHandleForOwnerLocked(owner) == handle &&
        ctx != nullptr && ctx->active && !ctx->detached && !ctx->destroying &&
        Render::SessionOwnerMatches(ctx->boundOwner, owner);
}

// The epoch a presentation must carry: the process generation for a renderer that follows the process XComponent
// surface (bumped by every surface change), the renderer's own generation for one on a concurrent session's own
// surface (so another session's renderer or surface changes never invalidate it).
static uint64_t PresentationGenerationForLocked(const RendererContext& ctx) {
    if (ctx.renderer && !ctx.renderer->FollowsProcessSurface()) {
        return ctx.generation;
    }
    return g_rendererGeneration.load(std::memory_order_acquire);
}

// A fresh epoch for `ctx`: the process one (retiring every renderer that follows the process surface, as a single
// session always did) or, for a renderer on its own surface, a private one that touches no other session.
static uint64_t NextPresentationGenerationFor(const RendererContext& ctx) {
    if (ctx.renderer && !ctx.renderer->FollowsProcessSurface()) {
        return NextAuxRendererGeneration();
    }
    return AdvanceRendererGeneration();
}

static bool RendererSurfaceDetached(const std::shared_ptr<GLRenderer>& renderer) {
    return renderer && (renderer->OwnSurfaceDetached() ||
        (renderer->UsesProcessSurface() &&
         (g_surfaceDetached.load(std::memory_order_acquire) ||
          !g_surfaceReady.load(std::memory_order_acquire) ||
          renderer->IsProcessSurfaceSuperseded())));
}

// Clears the session slot (or the pending slot) holding `handle`; returns whether it was published.
static bool UnpublishRendererHandleLocked(int64_t handle) {
    bool cleared = false;
    if (handle > 0 && g_pendingRendererHandle == handle) {
        g_pendingRendererHandle = 0;
        cleared = true;
    }
    if (ActiveRendererSlot* slot = RendererSlotForHandleLocked(handle)) {
        slot->handle = 0;
        cleared = true;
    }
    return cleared;
}

static bool IsRendererOwnerAndHandleLocked(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    const auto ctx = FindRendererContextLocked(handle);
    return handle > 0 && ctx != nullptr && ctx->renderer != nullptr &&
        ctx->active && !ctx->detached && !ctx->destroying &&
        Render::SessionOwnerMatches(ctx->boundOwner, owner);
}

static std::shared_ptr<GLRenderer> AcquireRendererLocked(int64_t handle,
                                                          bool requireActive,
                                                          uint64_t* generation = nullptr) {
    const auto ctx = FindRendererContextLocked(handle);
    if (!ctx || !ctx->renderer || ctx->destroying ||
        (requireActive && (!IsActiveRendererHandleLocked(handle) || !ctx->active || ctx->detached))) {
        return nullptr;
    }
    if (generation) {
        *generation = ctx->generation;
    }
    return ctx->renderer;
}

// Auxiliary renderers are active for the same exact session owner without
// becoming the process-global interactive renderer. Do not route this access
// through IsActiveRendererHandleLocked(), which intentionally recognizes only
// the session slots and would reject every auxiliary canvas.
static std::shared_ptr<GLRenderer> AcquireRendererForOwnerLocked(
    int64_t handle, const Render::DecoderSessionIdentity& owner,
    uint64_t* generation = nullptr) {
    if (!IsRendererOwnerAndHandleLocked(handle, owner)) {
        return nullptr;
    }
    return AcquireRendererLocked(handle, false, generation);
}

// Public NAPI calls carry only the opaque handle, so pin the current session
// owner for the complete object call. This closes the check-then-use window in
// which S1 could pass the active-map lookup while S2 was being published.
struct PublicRendererAccess {
    Render::SessionSinkOwnerLease::Lease ownerLease;
    std::shared_ptr<GLRenderer> renderer;
    uint64_t generation = 0;
};

static PublicRendererAccess AcquirePublicRenderer(int64_t handle) {
    PublicRendererAccess access;
    // The handle names its session (several may be live).
    Render::DecoderSessionIdentity owner;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (ctx) {
            owner = ctx->boundOwner;
        }
    }
    access.ownerLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!access.ownerLease) {
        return access;
    }
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
        access.ownerLease = {};
        return access;
    }
    access.renderer = AcquireRendererLocked(handle, true, &access.generation);
    if (!access.renderer) {
        access.ownerLease = {};
    }
    return access;
}

/**
 * NAPI: initRenderer(xcomponentId: string, width: number, height: number, ownerSessionId?: number): number
 * 返回渲染器句柄 (指针地址转 int64)
 *
 * ownerSessionId: > 0 binds the renderer to that live session (foreground/PIP restore; pending when it is gone); < 0
 * makes a renderer for a session that does not exist yet (doConnect), adopted by its activation; absent or 0 keeps the
 * single-session behavior (the only live session, else pending).
 */
napi_value NapiInitRenderer(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr, nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    // 解析参数
    char xcomponentId[256] = {0};
    size_t strLen;
    napi_get_value_string_utf8(env, args[0], xcomponentId, sizeof(xcomponentId), &strLen);

    int32_t width, height;
    napi_get_value_int32(env, args[1], &width);
    napi_get_value_int32(env, args[2], &height);

    int64_t ownerSessionId = 0;
    if (argc >= 4 && args[3] != nullptr) {
        napi_valuetype ownerType = napi_undefined;
        if (napi_typeof(env, args[3], &ownerType) == napi_ok && ownerType == napi_number) {
            napi_get_value_int64(env, args[3], &ownerSessionId);
        }
    }
    // A named session that is no longer live leaves the renderer pending, as a renderer made with no live session
    // always was; it never falls back to another session.
    const Render::DecoderSessionIdentity owner = ownerSessionId > 0 ?
        Render::SharedSessionSinkOwnerLease().ownerForSession(static_cast<uint64_t>(ownerSessionId)) :
        (ownerSessionId < 0 ? Render::DecoderSessionIdentity {} :
            Render::SharedSessionSinkOwnerLease().snapshot());
    // doConnect() creates the renderer before connect() publishes the session
    // owner. Keep the shared lease only when an already-active session exists;
    // a cold-start renderer is intentionally owner-pending until the activation
    // transaction binds its exact session identity.
    Render::SessionSinkOwnerLease::Lease ownerLease;
    if (owner.valid()) {
        ownerLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
        if (!ownerLease) {
            napi_value errVal;
            napi_create_int32(env, -1, &errVal);
            return errVal;
        }
    }

    // 创建渲染器
    auto renderer = std::shared_ptr<GLRenderer>(new GLRenderer());
    int result = renderer->Init(xcomponentId, width, height);

    if (result != 0) {
        napi_value errVal;
        napi_create_int32(env, result, &errVal);
        return errVal;
    }

    // Return a process-local opaque ID instead of exposing a context address.
    // The decoder can retain this value while the UI tears down and rebuilds
    // the renderer during a PIP transfer.
    auto ctx = std::make_shared<RendererContext>();
    ctx->renderer = renderer;
    ctx->owner = owner;
    ctx->boundOwner = owner;
    ctx->active = false;
    ctx->detached = true;
    int64_t handleVal = g_nextRendererHandle.fetch_add(1, std::memory_order_relaxed);
    if (handleVal <= 0) {
        // Extremely defensive overflow handling; zero and negative values are
        // reserved for "no renderer" throughout the NAPI/decoder boundary.
        handleVal = g_nextRendererHandle.fetch_add(1, std::memory_order_relaxed);
    }
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        g_rendererContexts.emplace(handleVal, ctx);
    }
    renderer->SetRendererHandle(handleVal);
    napi_value handle;
    napi_create_int64(env, handleVal, &handle);

    // The owner lease is intentionally held while the token enters the active
    // map, so an S1->S2 transition cannot publish a half-bound renderer. When
    // restoring an existing session, bind the active owner in the same
    // transaction. The ownerless overload only makes the renderer pending for
    // the next activation.
    bool active = false;
    if (owner.valid()) {
        active = RendererNapi::SetActiveRenderer(handleVal, owner);
        if (active) {
            active = RendererNapi::IsActiveRendererForOwnerUnderLease(handleVal, owner);
        }
    } else {
        RendererNapi::SetActiveRenderer(handleVal);
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        active = IsActiveRendererHandleLocked(handleVal);
    }
    if (!active) {
        RendererNapi::DestroyRendererHandle(handleVal);
        napi_value errVal;
        napi_create_int32(env, -1, &errVal);
        return errVal;
    }

    OH_LOG_INFO(LOG_APP, "[GL] NAPI initRenderer 成功, active renderer=%{public}lld",
                static_cast<long long>(handleVal));
    return handle;
}

/**
 * NAPI: renderFrame(handle: number, textureId: number): void
 */
napi_value NapiRenderFrame(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t handleVal;
    napi_get_value_int64(env, args[0], &handleVal);
    int32_t textureId;
    napi_get_value_int32(env, args[1], &textureId);

    auto access = AcquirePublicRenderer(handleVal);
    if (access.renderer) {
        access.renderer->RenderFrame(static_cast<GLuint>(textureId));
    }

    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/**
 * NAPI: resizeRenderer(handle: number, width: number, height: number): void
 */
/**
 * NAPI: createSessionPictureRenderer(sessionId): number
 * A renderer without a window, to read one picture of a session nobody looks at. 0 while the session has a renderer
 * already (a page shows it) or is gone; it never takes a picture away from a page.
 */
napi_value NapiCreateSessionPictureRenderer(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sessionId = 0;
    if (argc >= 1) { napi_get_value_int64(env, args[0], &sessionId); }
    int64_t handle = 0;
    if (sessionId > 0) {
        const auto owner = Render::SharedSessionSinkOwnerLease().ownerForSession(static_cast<uint64_t>(sessionId));
        if (owner.valid() && RendererNapi::GetActiveRendererHandle(owner) == 0) {
            handle = RendererNapi::CreateOffscreenRenderer(owner);
        }
    }
    napi_value result;
    napi_create_int64(env, handle, &result);
    return result;
}

struct FrameCaptureWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::shared_ptr<GLRenderer> renderer;
    uint64_t token = 0;
    int timeoutMs = 2000;
    std::vector<uint8_t> rgba;
    int width = 0;
    int height = 0;
    bool ok = false;
};

/**
 * NAPI: captureRendererFrame(handle, timeoutMs?, maxEdge?): Promise<{ width, height, pixels: ArrayBuffer }>
 * 截屏 (Pro): the next presented remote frame at its own size, RGBA top row first. Rejects when the renderer is
 * gone or no frame is presented in time.
 */
napi_value NapiCaptureRendererFrame(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = { nullptr, nullptr, nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handleVal = 0;
    if (argc >= 1) { napi_get_value_int64(env, args[0], &handleVal); }
    int32_t timeoutMs = 2000;
    if (argc >= 2) { napi_get_value_int32(env, args[1], &timeoutMs); }
    int32_t maxEdge = 4096;
    if (argc >= 3) { napi_get_value_int32(env, args[2], &maxEdge); }
    napi_value promise = nullptr;
    auto* data = new FrameCaptureWork();
    napi_create_promise(env, &data->deferred, &promise);
    auto access = AcquirePublicRenderer(handleVal);
    if (!access.renderer) {
        napi_value message = nullptr;
        napi_create_string_utf8(env, "renderer unavailable", NAPI_AUTO_LENGTH, &message);
        napi_value error = nullptr;
        napi_create_error(env, nullptr, message, &error);
        napi_reject_deferred(env, data->deferred, error);
        delete data;
        return promise;
    }
    data->renderer = access.renderer;
    data->timeoutMs = std::max(200, std::min(10000, static_cast<int>(timeoutMs)));
    data->token = data->renderer->RequestFrameCapture(maxEdge);
    napi_value name = nullptr;
    napi_create_string_utf8(env, "captureRendererFrame", NAPI_AUTO_LENGTH, &name);
    napi_create_async_work(env, nullptr, name,
        [](napi_env, void* raw) {
            auto* work = static_cast<FrameCaptureWork*>(raw);
            work->ok = work->renderer->WaitFrameCapture(work->token, work->timeoutMs, work->rgba,
                                                        work->width, work->height);
        },
        [](napi_env env, napi_status, void* raw) {
            auto* work = static_cast<FrameCaptureWork*>(raw);
            if (work->ok && !work->rgba.empty()) {
                napi_value result = nullptr;
                napi_create_object(env, &result);
                napi_value width = nullptr;
                napi_value height = nullptr;
                napi_create_int32(env, work->width, &width);
                napi_create_int32(env, work->height, &height);
                napi_set_named_property(env, result, "width", width);
                napi_set_named_property(env, result, "height", height);
                void* bytes = nullptr;
                napi_value buffer = nullptr;
                napi_create_arraybuffer(env, work->rgba.size(), &bytes, &buffer);
                if (bytes != nullptr) { std::memcpy(bytes, work->rgba.data(), work->rgba.size()); }
                napi_set_named_property(env, result, "pixels", buffer);
                napi_resolve_deferred(env, work->deferred, result);
            } else {
                napi_value message = nullptr;
                napi_create_string_utf8(env, "no frame presented in time", NAPI_AUTO_LENGTH, &message);
                napi_value error = nullptr;
                napi_create_error(env, nullptr, message, &error);
                napi_reject_deferred(env, work->deferred, error);
            }
            napi_delete_async_work(env, work->work);
            delete work;
        }, data, &data->work);
    napi_queue_async_work(env, data->work);
    return promise;
}

napi_value NapiResizeRenderer(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t handleVal;
    napi_get_value_int64(env, args[0], &handleVal);

    int32_t width, height;
    napi_get_value_int32(env, args[1], &width);
    napi_get_value_int32(env, args[2], &height);

    auto access = AcquirePublicRenderer(handleVal);
    if (access.renderer) {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handleVal);
        if (!ctx || ctx->renderer != access.renderer ||
            !IsActiveRendererHandleLocked(handleVal)) {
            access.renderer.reset();
        }
        // Viewport size is presentation geometry, not renderer ownership.
        // Advancing the ownership generation here invalidates the exact
        // decoder binding on every rotation/PIP resize and strands a healthy
        // hardware pipeline after the first surface-size callback.
    }
    if (access.renderer) {
        access.renderer->Resize(width, height);
    }

    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/** NAPI: setRendererCanvasTransform(handle, scale, panX, panY, rotationQuarterTurns, flipX, flipY): number */
napi_value NapiSetRendererCanvasTransform(napi_env env, napi_callback_info info) {
    size_t argc = 7;
    napi_value args[7];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handleVal = 0;
    double scale = 1.0;
    double panX = 0.0;
    double panY = 0.0;
    int32_t rotationQuarterTurns = 0;
    bool flipX = false;
    bool flipY = false;
    if (argc > 0) napi_get_value_int64(env, args[0], &handleVal);
    if (argc > 1) napi_get_value_double(env, args[1], &scale);
    if (argc > 2) napi_get_value_double(env, args[2], &panX);
    if (argc > 3) napi_get_value_double(env, args[3], &panY);
    if (argc > 4) napi_get_value_int32(env, args[4], &rotationQuarterTurns);
    if (argc > 5) napi_get_value_bool(env, args[5], &flipX);
    if (argc > 6) napi_get_value_bool(env, args[6], &flipY);
    auto access = AcquirePublicRenderer(handleVal);
    uint64_t version = 0;
    if (access.renderer) {
        version = access.renderer->SetCanvasTransform(
            scale, panX, panY, rotationQuarterTurns, flipX, flipY);
    }
    napi_value result;
    napi_create_double(env, static_cast<double>(version), &result);
    return result;
}

namespace {
napi_value FrameMotionBool(napi_env env, bool value) {
    napi_value result;
    napi_get_boolean(env, value, &result);
    return result;
}

double FrameMotionNumberArg(napi_env env, size_t argc, napi_value* args, size_t index, double fallback) {
    double value = fallback;
    if (argc > index && napi_get_value_double(env, args[index], &value) != napi_ok) {
        value = fallback;
    }
    return value;
}
}  // namespace

/** NAPI: holdRendererFrameReveal(handle): boolean — black over the picture until the reveal starts. */
napi_value NapiHoldRendererFrameReveal(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handleVal = 0;
    if (argc > 0) napi_get_value_int64(env, args[0], &handleVal);
    auto access = AcquirePublicRenderer(handleVal);
    return FrameMotionBool(env, access.renderer && access.renderer->HoldFrameReveal());
}

/** NAPI: startRendererFrameReveal(handle, originX, originY, depth): boolean — origin as surface fractions. */
napi_value NapiStartRendererFrameReveal(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handleVal = 0;
    bool depth = false;
    if (argc > 0) napi_get_value_int64(env, args[0], &handleVal);
    const double originX = FrameMotionNumberArg(env, argc, args, 1, 0.5);
    const double originY = FrameMotionNumberArg(env, argc, args, 2, 0.5);
    if (argc > 3) napi_get_value_bool(env, args[3], &depth);
    auto access = AcquirePublicRenderer(handleVal);
    return FrameMotionBool(env, access.renderer && access.renderer->StartFrameReveal(
        static_cast<float>(originX), static_cast<float>(originY), depth));
}

/** NAPI: armRendererResolutionReveal(handle, originX, originY): boolean — keeps the picture for the next size. */
napi_value NapiArmRendererResolutionReveal(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handleVal = 0;
    if (argc > 0) napi_get_value_int64(env, args[0], &handleVal);
    const double originX = FrameMotionNumberArg(env, argc, args, 1, 0.5);
    const double originY = FrameMotionNumberArg(env, argc, args, 2, 0.5);
    auto access = AcquirePublicRenderer(handleVal);
    return FrameMotionBool(env, access.renderer && access.renderer->ArmResolutionReveal(
        static_cast<float>(originX), static_cast<float>(originY)));
}

/** NAPI: cancelRendererFrameMotion(handle): boolean */
napi_value NapiCancelRendererFrameMotion(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handleVal = 0;
    if (argc > 0) napi_get_value_int64(env, args[0], &handleVal);
    auto access = AcquirePublicRenderer(handleVal);
    if (!access.renderer) {
        return FrameMotionBool(env, false);
    }
    access.renderer->CancelFrameMotion();
    return FrameMotionBool(env, true);
}

/**
 * NAPI: destroyRenderer(handle: number): void
 */
napi_value NapiDestroyRenderer(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t handleVal;
    napi_get_value_int64(env, args[0], &handleVal);
    // The renderer's own session (several may be live), not whichever session happens to be current.
    Render::DecoderSessionIdentity owner;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handleVal);
        if (ctx) {
            owner = ctx->boundOwner;
        }
    }
    if (owner.valid()) {
        RendererNapi::DeactivateRenderer(handleVal, owner);
        RendererNapi::DestroyRendererHandle(handleVal, owner);
    } else {
        // A renderer can exist between initRenderer() and connect(). In that
        // window there is no session owner to pass to the owner-aware teardown;
        // the opaque handle is still exact, so use the unbound cleanup path.
        RendererNapi::DeactivateRenderer(handleVal);
        RendererNapi::DestroyRendererHandle(handleVal);
    }

    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/**
 * NAPI: renderRawBGRA(handle: number, data: ArrayBuffer, width: number, height: number, stride: number): void
 * RDP GDI 直出路径 — 将 BGRA 像素直接上传 GL 纹理并渲染
 */
napi_value NapiRenderRawBGRA(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t handleVal;
    napi_get_value_int64(env, args[0], &handleVal);

    void* data = nullptr;
    size_t size = 0;
    napi_get_arraybuffer_info(env, args[1], &data, &size);

    int32_t width = 0, height = 0, stride = 0;
    napi_get_value_int32(env, args[2], &width);
    napi_get_value_int32(env, args[3], &height);
    if (argc > 4) napi_get_value_int32(env, args[4], &stride);

    auto access = AcquirePublicRenderer(handleVal);
    if (access.renderer) {
        access.renderer->RenderRawBGRA(static_cast<const uint8_t*>(data), width, height, stride);
    }

    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/**
 * R1: testRender(handle: number): void
 * 清屏蓝色 + eglSwapBuffers — 证明 XComponent 真实上屏
 */
napi_value NapiTestRender(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t handleVal;
    napi_get_value_int64(env, args[0], &handleVal);

    auto access = AcquirePublicRenderer(handleVal);
    if (access.renderer) {
        // 直接清屏蓝色并 swap — 不依赖解码器纹理
        GLRenderer* r = access.renderer.get();
        if (r->MakeCurrent()) {
            glClearColor(0.0f, 0.2f, 0.8f, 1.0f); // 华为蓝 #0033CC
            glClear(GL_COLOR_BUFFER_BIT);
            eglSwapBuffers(r->GetDisplay(), r->GetSurface());
            r->ReleaseCurrent();
            OH_LOG_INFO(LOG_APP, "[GL] testRender: 蓝色清屏已上屏");
        }
    } else {
        OH_LOG_WARN(LOG_APP, "[GL] testRender: 渲染器未就绪");
    }

    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/**
 * R1: registerNativeXComponent(): boolean
 * 延迟查询 exports 中的 OH_NativeXComponent (框架在 XComponent mount 后注入),
 * 注册 surface 生命周期回调。ArkTS 在 XComponent.onLoad 中调用。
 */
napi_value NapiRegisterNativeXComponent(napi_env env, napi_callback_info info) {
    (void)info;
    if (g_xc != nullptr) {
        napi_value r; napi_get_boolean(env, true, &r); return r;
    }

    // 通过持久引用获取 exports, 查询框架注入的 XComponent
    if (g_exportsRef != nullptr) {
        napi_value exp;
        napi_get_reference_value(env, g_exportsRef, &exp);
        TryLoadNativeXComponent(env, exp, "registerNativeXComponent");
    }

    if (g_xc != nullptr) {
        bool ok = RegisterXComponentCallbacks("registerNativeXComponent");
        napi_value r; napi_get_boolean(env, ok, &r); return r;
    }

    OH_LOG_WARN(LOG_APP, "[GL] registerNativeXComponent: XComponent 不可用, 使用 Pbuffer 回退");
    napi_value r; napi_get_boolean(env, false, &r); return r;
}

/**
 * NAPI: setXComponentSurfaceId(surfaceId: string, width: number, height: number): boolean
 * ArkTS XComponentController 的 onSurfaceCreated 回调比 Native 注册回调更稳定。
 */
napi_value NapiSetXComponentSurfaceId(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    char surfaceId[64] = {0};
    size_t strLen = 0;
    napi_get_value_string_utf8(env, args[0], surfaceId, sizeof(surfaceId), &strLen);
    int32_t width = 0;
    int32_t height = 0;
    if (argc > 1) { napi_get_value_int32(env, args[1], &width); }
    if (argc > 2) { napi_get_value_int32(env, args[2], &height); }

    bool ok = SetNativeWindowFromSurfaceId(surfaceId, width, height);
    napi_value r;
    napi_get_boolean(env, ok, &r);
    return r;
}

/**
 * NAPI: markXComponentSurfaceDestroyed(): void
 * ArkTS XComponent.onDestroy 触发时调用，避免之后 native 再释放已 detach 的 window surface。
 */
napi_value NapiMarkXComponentSurfaceDestroyed(napi_env env, napi_callback_info info) {
    (void)info;
    MarkXComponentSurfaceDestroyed("NapiMarkXComponentSurfaceDestroyed");
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

// The process XComponent surface belongs to one picture page at a time. Every session window has its own ArkTS
// module instances, so the holder lives here, where all windows of the process see the same one.
static std::mutex g_processSurfaceClaimMutex;
static double g_processSurfaceHolder = 0;

/**
 * NAPI: claimProcessSurface(pageToken: number): boolean
 * true: this page uses the process surface (no other live page holds it); false: it renders to its own surface.
 */
napi_value NapiClaimProcessSurface(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double token = 0;
    if (argc > 0) {
        napi_get_value_double(env, args[0], &token);
    }
    bool granted = false;
    {
        std::lock_guard<std::mutex> lock(g_processSurfaceClaimMutex);
        if (token > 0 && (g_processSurfaceHolder <= 0 || g_processSurfaceHolder == token)) {
            g_processSurfaceHolder = token;
            granted = true;
        }
    }
    napi_value result;
    napi_get_boolean(env, granted, &result);
    return result;
}

/** NAPI: releaseProcessSurface(pageToken: number): void — the holder's page went away. */
napi_value NapiReleaseProcessSurface(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double token = 0;
    if (argc > 0) {
        napi_get_value_double(env, args[0], &token);
    }
    {
        std::lock_guard<std::mutex> lock(g_processSurfaceClaimMutex);
        if (token > 0 && g_processSurfaceHolder == token) {
            g_processSurfaceHolder = 0;
        }
    }
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/**
 * NAPI: markRendererSurfaceDestroyed(handle: number): void
 * A concurrent picture session's page lost its own XComponent surface. Its renderer stops presenting; the process
 * surface (and so every other session's renderer) is left alone.
 */
napi_value NapiMarkRendererSurfaceDestroyed(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t handle = 0;
    if (argc > 0) {
        napi_get_value_int64(env, args[0], &handle);
    }
    bool marked = false;
    {
        // Any renderer of that page, whether or not its session is still live.
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (ctx && ctx->renderer) {
            ctx->renderer->MarkOwnSurfaceDestroyed();
            marked = true;
        }
    }
    OH_LOG_INFO(LOG_APP, "[GL] renderer own surface destroyed handle=%{public}lld marked=%{public}d",
                static_cast<long long>(handle), marked ? 1 : 0);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

/**
 * NAPI: getRendererViewport(handle: number): RendererViewport | null
 *
 * 返回 GL 渲染器当前视口元数据，供 ArkTS 坐标映射使用。
 * 返回 null 表示渲染器未初始化或无可用视口数据。
 */
napi_value NapiGetRendererViewport(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int64_t handle = 0;
    if (argc > 0) {
        napi_get_value_int64(env, args[0], &handle);
    }

    auto access = AcquirePublicRenderer(handle);
    if (!access.renderer) {
        napi_value nullVal;
        napi_get_null(env, &nullVal);
        return nullVal;
    }

    int vpX = 0, vpY = 0, vpW = 0, vpH = 0;
    int srcW = 0, srcH = 0, surfW = 0, surfH = 0;
    uint64_t transformVersion = 0;
    uint64_t presentedTransformVersion = 0;
    RendererPresentedOutput output;
    access.renderer->GetViewportSnapshot(vpX, vpY, vpW, vpH, srcW, srcH, surfW, surfH,
                                         transformVersion, &presentedTransformVersion, &output);

    napi_value result;
    napi_create_object(env, &result);

    napi_value val;
    napi_create_int32(env, srcW, &val);
    napi_set_named_property(env, result, "sourceWidth", val);
    napi_create_int32(env, srcH, &val);
    napi_set_named_property(env, result, "sourceHeight", val);
    napi_create_int32(env, surfW, &val);
    napi_set_named_property(env, result, "surfaceWidth", val);
    napi_create_int32(env, surfH, &val);
    napi_set_named_property(env, result, "surfaceHeight", val);
    napi_create_int32(env, vpX, &val);
    napi_set_named_property(env, result, "viewportX", val);
    napi_create_int32(env, vpY, &val);
    napi_set_named_property(env, result, "viewportY", val);
    napi_create_int32(env, vpW, &val);
    napi_set_named_property(env, result, "viewportW", val);
    napi_create_int32(env, vpH, &val);
    napi_set_named_property(env, result, "viewportH", val);
    napi_create_double(env, static_cast<double>(transformVersion), &val);
    napi_set_named_property(env, result, "transformVersion", val);
    napi_create_double(env, static_cast<double>(presentedTransformVersion), &val);
    napi_set_named_property(env, result, "presentedTransformVersion", val);
    napi_create_int32(env, output.width, &val);
    napi_set_named_property(env, result, "outputWidth", val);
    napi_create_int32(env, output.height, &val);
    napi_set_named_property(env, result, "outputHeight", val);
    napi_create_double(env, output.scalePercent, &val);
    napi_set_named_property(env, result, "outputScalePercent", val);
    napi_create_int32(env, output.decodedSize.width, &val);
    napi_set_named_property(env, result, "decodedWidth", val);
    napi_create_int32(env, output.decodedSize.height, &val);
    napi_set_named_property(env, result, "decodedHeight", val);

    return result;
}

} // anonymous namespace

void RendererNapi::SetActiveRenderer(int64_t handle) {
    std::shared_ptr<GLRenderer> renderer;
    std::shared_ptr<GLRenderer> previousRenderer;
    std::function<void()> redrawCallback;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        ActiveRendererSlot* slot = ctx ? RendererSlotLocked(ctx->boundOwner) : nullptr;
        if (!ctx || !ctx->renderer || ctx->destroying ||
            (ctx->boundOwner.valid() && slot == nullptr)) {
            OH_LOG_WARN(LOG_APP, "[GL] active renderer rejected stale handle=%{public}lld",
                        static_cast<long long>(handle));
            return;
        }
        // A bound renderer becomes its own session's renderer; an ownerless one
        // is a pending token for the next activation and is never bound to a
        // session merely because that session is live (another page may own it).
        const int64_t previousHandle = slot != nullptr ? slot->handle : g_pendingRendererHandle;
        if (previousHandle != handle) {
            previousRenderer = AcquireRendererLocked(previousHandle, false);
        }
        const bool ownerMatches = slot != nullptr ?
            (ctx->boundOwner == slot->owner && ctx->owner == slot->owner) :
            !ctx->boundOwner.valid();
        if (Render::ShouldAdvanceRendererGeneration(
                previousHandle, handle, ctx->active, ctx->detached,
                ownerMatches, ctx->generation)) {
            ctx->generation = NextPresentationGenerationFor(*ctx);
        }
        ctx->owner = ctx->boundOwner;
        ctx->active = true;
        ctx->detached = false;
        if (slot != nullptr) {
            slot->handle = handle;
            redrawCallback = slot->redrawCallback;
        } else {
            g_pendingRendererHandle = handle;
            redrawCallback = g_pendingRedrawCallback;
        }
        if (ctx->renderer->UsesProcessSurface()) {
            std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
            g_surfaceOwnerHandle.store(handle, std::memory_order_release);
        }
        renderer = ctx->renderer;
    }
    if (previousRenderer && previousRenderer != renderer) {
        previousRenderer->SetSessionRedrawCallback(nullptr);
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(std::move(redrawCallback));
    }
    OH_LOG_INFO(LOG_APP, "[GL] active renderer set handle=%{public}lld",
                static_cast<long long>(handle));
}

int64_t RendererNapi::CreateOffscreenRenderer(const Render::DecoderSessionIdentity& owner) {
    auto ownerLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!ownerLease) {
        return 0;
    }
    auto renderer = std::make_shared<GLRenderer>();
    // Bootstrap only. This pbuffer has no connection to any page's NativeWindow.
    if (renderer->Init("", 32, 32, true) != 0) {
        return 0;
    }
    auto context = std::make_shared<RendererContext>();
    context->renderer = renderer;
    context->owner = owner;
    context->boundOwner = owner;
    context->detached = true;
    const int64_t handle = g_nextRendererHandle.fetch_add(1, std::memory_order_relaxed);
    if (handle <= 0) {
        return 0;
    }
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        g_rendererContexts.emplace(handle, context);
    }
    renderer->SetRendererHandle(handle);
    if (!SetActiveRenderer(handle, owner)) {
        DestroyRendererHandle(handle, owner);
        return 0;
    }
    return handle;
}

bool RendererNapi::SetActiveRenderer(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return false;
    }
    std::shared_ptr<GLRenderer> renderer;
    std::shared_ptr<GLRenderer> previousRenderer;
    std::function<void()> redrawCallback;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (!ctx || !ctx->renderer ||
            (ctx->boundOwner.valid() && ctx->boundOwner != owner) || ctx->destroying) {
            return false;
        }
        ActiveRendererSlot* slot = RendererSlotLocked(owner);
        if (slot == nullptr) {
            // The session is live (its sink lease is held) but its renderer slot was not opened by an activation
            // yet, or was emptied by a deactivation: open it here, as the single-session code bound the owner.
            ActiveRendererSlot fresh;
            fresh.owner = owner;
            g_activeRenderers.push_back(std::move(fresh));
            slot = &g_activeRenderers.back();
        }
        const int64_t previousHandle = slot->handle;
        if (previousHandle != handle) {
            previousRenderer = AcquireRendererLocked(previousHandle, false);
        }
        const bool ownerMatches = ctx->boundOwner == owner && ctx->owner == owner;
        if (Render::ShouldAdvanceRendererGeneration(
                previousHandle, handle, ctx->active, ctx->detached,
                ownerMatches, ctx->generation)) {
            ctx->generation = NextPresentationGenerationFor(*ctx);
        }
        if (g_pendingRendererHandle == handle) {
            g_pendingRendererHandle = 0;
        }
        ctx->boundOwner = owner;
        ctx->owner = owner;
        ctx->active = true;
        ctx->detached = false;
        slot->handle = handle;
        if (ctx->renderer->UsesProcessSurface()) {
            std::lock_guard<std::mutex> surfaceLock(g_surfaceStateMutex);
            g_surfaceOwnerHandle.store(handle, std::memory_order_release);
        }
        renderer = ctx->renderer;
        redrawCallback = slot->redrawCallback;
    }
    if (previousRenderer && previousRenderer != renderer) {
        previousRenderer->SetSessionRedrawCallback(nullptr);
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(std::move(redrawCallback));
    }
    return true;
}

bool RendererNapi::IsActiveRendererForOwnerUnderLease(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    return IsActiveRendererOwnerAndHandleLocked(handle, owner);
}

bool RendererNapi::IsRendererForOwnerUnderLease(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    return IsRendererOwnerAndHandleLocked(handle, owner);
}

uint64_t RendererNapi::GetRendererGenerationUnderOwnerLease(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const auto context = FindRendererContextLocked(handle);
    return context && IsRendererOwnerAndHandleLocked(handle, owner)
        ? context->generation : 0U;
}

uint64_t RendererNapi::GetRendererGeneration(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return 0U;
    }
    return GetRendererGenerationUnderOwnerLease(handle, owner);
}

RendererNapi::OwnedRendererCreationResult RendererNapi::CreateOwnedAuxRenderer(
    const std::string& surfaceId, int width, int height,
    const Render::DecoderSessionIdentity& owner) {
    OwnedRendererCreationResult result;
    if (surfaceId.empty() || width <= 0 || height <= 0 || !owner.valid()) {
        return result;
    }
    auto ownerLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!ownerLease) {
        return result;
    }
    auto renderer = std::shared_ptr<GLRenderer>(new GLRenderer());
    if (renderer->Init(surfaceId, width, height) != 0) {
        return result;
    }
    auto context = std::make_shared<RendererContext>();
    context->renderer = renderer;
    context->owner = owner;
    context->boundOwner = owner;
    context->active = true;
    context->detached = false;
    context->generation = NextAuxRendererGeneration();
    int64_t handle = g_nextRendererHandle.fetch_add(1, std::memory_order_relaxed);
    if (handle <= 0) {
        handle = g_nextRendererHandle.fetch_add(1, std::memory_order_relaxed);
    }
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        g_rendererContexts.emplace(handle, context);
    }
    renderer->SetRendererHandle(handle);
    result.ok = true;
    result.rendererHandle = handle;
    result.rendererGeneration = context->generation;
    OH_LOG_INFO(LOG_APP,
        "[GL] auxiliary renderer created handle=%{public}lld generation=%{public}llu surface=%{public}s",
        static_cast<long long>(handle),
        static_cast<unsigned long long>(context->generation),
        surfaceId.c_str());
    return result;
}

uint64_t RendererNapi::SetRendererCanvasTransform(
    int64_t handle, const Render::DecoderSessionIdentity& owner,
    double scale, double panX, double panY, int rotationQuarterTurns,
    bool flipX, bool flipY) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return 0U;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererForOwnerLocked(handle, owner);
    }
    return renderer ? renderer->SetCanvasTransform(
        scale, panX, panY, rotationQuarterTurns, flipX, flipY) : 0U;
}

uint64_t RendererNapi::GetActiveRendererGenerationUnderOwnerLease(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const auto context = FindRendererContextLocked(handle);
    return context && IsActiveRendererOwnerAndHandleLocked(handle, owner)
        ? context->generation : 0U;
}

RendererCanvasTransformSnapshot
RendererNapi::GetRendererCanvasTransformUnderOwnerLease(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    std::shared_ptr<GLRenderer> renderer;
    uint64_t rendererGeneration = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererForOwnerLocked(
            handle, owner, &rendererGeneration);
    }
    if (!renderer) {
        return {};
    }
    RendererCanvasTransformSnapshot snapshot =
        renderer->GetCanvasTransformSnapshot();
    snapshot.rendererGeneration = rendererGeneration;
    return snapshot;
}

uint64_t RendererNapi::GetActiveRendererGeneration(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return 0U;
    }
    return GetActiveRendererGenerationUnderOwnerLease(handle, owner);
}

int64_t RendererNapi::GetActiveRendererHandle(
    const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return 0;
    }
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
    return IsActiveRendererOwnerAndHandleLocked(handle, owner) ? handle : 0;
}

void RendererNapi::SetActiveSessionOwner(const Render::DecoderSessionIdentity& owner,
                                         bool adoptPending) {
    if (!owner.valid()) {
        return;
    }
    std::shared_ptr<GLRenderer> adoptedRenderer;
    std::function<void()> adoptedCallback;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        ActiveRendererSlot* slot = RendererSlotLocked(owner);
        if (slot == nullptr) {
            // Another live session keeps its own slot: each picture session presents through its own renderer.
            ActiveRendererSlot fresh;
            fresh.owner = owner;
            g_activeRenderers.push_back(std::move(fresh));
            slot = &g_activeRenderers.back();
        }
        // Workspace connections have no renderer. Keep a pending renderer for the foreground
        // route that created it, even when this session's transport starts on another JS thread.
        if (!adoptPending) {
            return;
        }
        // The renderer doConnect made for this session before it existed (unbound and pending) becomes this
        // session's renderer. A renderer bound to another session is never taken over.
        const int64_t pending = g_pendingRendererHandle;
        const auto ctx = FindRendererContextLocked(pending);
        if (slot->handle == 0 && ctx && !ctx->destroying &&
            (!ctx->boundOwner.valid() || ctx->boundOwner == owner)) {
            ctx->boundOwner = owner;
            ctx->owner = owner;
            slot->handle = pending;
            g_pendingRendererHandle = 0;
            if (!slot->redrawCallback && g_pendingRedrawCallback) {
                slot->redrawCallback = std::move(g_pendingRedrawCallback);
                slot->redrawToken = g_pendingRedrawCallbackToken;
                g_pendingRedrawCallback = nullptr;
                g_pendingRedrawCallbackToken = 0;
            }
            adoptedRenderer = ctx->renderer;
            adoptedCallback = slot->redrawCallback;
        } else if (pending > 0 && ctx && ctx->boundOwner.valid() && ctx->boundOwner != owner) {
            // A pending token that is bound elsewhere is stale: retire it from the pending slot only.
            g_pendingRendererHandle = 0;
        }
    }
    if (adoptedRenderer) {
        adoptedRenderer->SetSessionRedrawCallback(std::move(adoptedCallback));
    }
}

static void InvalidateRendererPresentationLocked(int64_t handle);

void RendererNapi::ClearActiveSessionOwner(const Render::DecoderSessionIdentity& owner) {
    std::shared_ptr<GLRenderer> staleRenderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        ActiveRendererSlot* slot = RendererSlotLocked(owner);
        if (slot == nullptr) {
            return;
        }
        const int64_t handle = slot->handle;
        const auto ctx = FindRendererContextLocked(handle);
        if (ctx && IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            staleRenderer = ctx->renderer;
            ctx->active = false;
            ctx->detached = true;
            // Only this session's epoch: another session's renderer keeps presenting.
            InvalidateRendererPresentationLocked(handle);
        }
        for (auto it = g_activeRenderers.begin(); it != g_activeRenderers.end(); ++it) {
            if (it->owner == owner) {
                g_activeRenderers.erase(it);
                break;
            }
        }
    }
    if (staleRenderer) {
        staleRenderer->SetSessionRedrawCallback(nullptr);
    }
}

RdpPresentationMetricsSnapshot RendererNapi::GetActivePresentationStats() {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(ImplicitActiveRendererHandleLocked(), true);
    }
    if (!renderer) {
        return RdpPresentationMetricsSnapshot();
    }
    return renderer->GetPresentationStats();
}

RdpPresentationMetricsSnapshot RendererNapi::GetActivePresentationStats(
    const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return RdpPresentationMetricsSnapshot();
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
        if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return RdpPresentationMetricsSnapshot();
        }
        renderer = AcquireRendererLocked(handle, true);
    }
    return renderer ? renderer->GetPresentationStats() : RdpPresentationMetricsSnapshot();
}

bool RendererNapi::SetActivePboUpload(bool enabled) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(ImplicitActiveRendererHandleLocked(), true);
    }
    if (!renderer) {
        return false;
    }
    renderer->SetPboUploadEnabled(enabled);
    return true;
}

bool RendererNapi::SetActivePboUpload(const Render::DecoderSessionIdentity& owner,
                                      bool enabled) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return false;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
        if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return false;
        }
        renderer = AcquireRendererLocked(handle, true);
    }
    if (!renderer) {
        return false;
    }
    renderer->SetPboUploadEnabled(enabled);
    return true;
}

// Invalidating a presentation retires the renderer's current epoch: the process generation for a renderer that follows
// the process surface, the renderer's own generation for one on its own surface (other sessions are untouched).
static void InvalidateRendererPresentationLocked(int64_t handle) {
    const auto ctx = FindRendererContextLocked(handle);
    if (!ctx || !ctx->renderer) {
        return;
    }
    if (ctx->renderer->FollowsProcessSurface()) {
        AdvanceRendererGeneration();
    } else {
        // Retire this renderer's epoch; ReenableActivePresentation() hands it a fresh one.
        ctx->generation = 0;
    }
}

void RendererNapi::InvalidateActivePresentation() {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = ImplicitActiveRendererHandleLocked();
    if (handle > 0) {
        InvalidateRendererPresentationLocked(handle);
    }
}

void RendererNapi::InvalidateActivePresentation(const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
    if (IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
        InvalidateRendererPresentationLocked(handle);
    }
}

bool RendererNapi::ReenableActivePresentation() {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = ImplicitActiveRendererHandleLocked();
    if (handle <= 0) {
        return false;
    }
    const auto ctx = FindRendererContextLocked(handle);
    if (!ctx || !ctx->renderer || RendererSurfaceDetached(ctx->renderer)) {
        return false;
    }
    ctx->generation = NextPresentationGenerationFor(*ctx);
    return true;
}

bool RendererNapi::ReenableActivePresentation(const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return false;
    }
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
    if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
        return false;
    }
    const auto ctx = FindRendererContextLocked(handle);
    if (!ctx || !ctx->renderer || RendererSurfaceDetached(ctx->renderer)) {
        return false;
    }
    ctx->generation = NextPresentationGenerationFor(*ctx);
    return true;
}

void RendererNapi::SetActivePresentationPath(const Render::DecoderSessionIdentity& owner,
                                             GLRenderer::ActivePresentationPath path) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
        if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return;
        }
        const auto ctx = FindRendererContextLocked(handle);
        if (ctx) {
            renderer = ctx->renderer;
        }
    }
    if (renderer) {
        renderer->SetActivePresentationPath(path);
    }
}

bool RendererNapi::ArmActiveCrossfadeMotion(const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return false;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
        if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return false;
        }
        const auto ctx = FindRendererContextLocked(handle);
        if (ctx) {
            renderer = ctx->renderer;
        }
    }
    return renderer ? renderer->ArmCrossfadeMotion() : false;
}

void RendererNapi::DeactivateRenderer(int64_t handle) {
    if (handle <= 0) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (ctx && UnpublishRendererHandleLocked(handle)) {
            renderer = ctx->renderer;
            ctx->active = false;
            ctx->detached = true;
            InvalidateRendererPresentationLocked(handle);
        }
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(nullptr);
    }
}

void RendererNapi::DeactivateRenderer(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    if (handle <= 0) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (!ctx || !IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return;
        }
        renderer = ctx->renderer;
        InvalidateRendererPresentationLocked(handle);
        ctx->active = false;
        ctx->detached = true;
        // The session keeps its slot (other sessions are unaffected); a later SetActiveRenderer for the same owner
        // publishes its next renderer there.
        if (ActiveRendererSlot* slot = RendererSlotLocked(owner)) {
            slot->handle = 0;
        }
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(nullptr);
    }
}

void RendererNapi::DestroyRendererHandle(int64_t handle) {
    if (handle <= 0) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    bool clearCallback = false;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (!ctx) {
            return;
        }
        if (UnpublishRendererHandleLocked(handle)) {
            clearCallback = true;
            InvalidateRendererPresentationLocked(handle);
        }
        ctx->active = false;
        ctx->detached = true;
        ctx->destroying = true;
        renderer = std::move(ctx->renderer);
        g_rendererContexts.erase(handle);
    }
    if (renderer && clearCallback) {
        renderer->SetSessionRedrawCallback(nullptr);
    }
}

void RendererNapi::DestroyRendererHandle(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    if (handle <= 0) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    bool clearCallback = false;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (!ctx || !Render::SessionOwnerMatches(ctx->boundOwner, owner)) {
            return;
        }
        if (UnpublishRendererHandleLocked(handle)) {
            clearCallback = true;
            InvalidateRendererPresentationLocked(handle);
        }
        ctx->active = false;
        ctx->detached = true;
        ctx->destroying = true;
        renderer = std::move(ctx->renderer);
        g_rendererContexts.erase(handle);
    }
    if (renderer && clearCallback) {
        renderer->SetSessionRedrawCallback(nullptr);
    }
}

// The renderer a presentation goes to (`owner` set: that session's renderer; null: the single-session renderer) and
// the epoch it accepts. Callers with an owner hold its sink lease.
struct ActivePresentationAccess {
    std::shared_ptr<GLRenderer> renderer;
    uint64_t expectedGeneration = 0;
    uint64_t contextGeneration = 0;
    bool ownerMismatch = false;
};

static ActivePresentationAccess AcquireActivePresentation(const Render::DecoderSessionIdentity* owner) {
    ActivePresentationAccess access;
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = owner != nullptr ?
        ActiveRendererHandleForOwnerLocked(*owner) : ImplicitActiveRendererHandleLocked();
    if (owner != nullptr && !IsActiveRendererOwnerAndHandleLocked(handle, *owner)) {
        access.ownerMismatch = true;
        return access;
    }
    access.renderer = AcquireRendererLocked(handle, true, &access.contextGeneration);
    const auto ctx = FindRendererContextLocked(handle);
    access.expectedGeneration = ctx ? PresentationGenerationForLocked(*ctx) :
        g_rendererGeneration.load(std::memory_order_acquire);
    return access;
}

static RdpPresentationTarget PresentationTargetFor(const ActivePresentationAccess& access,
                                                   bool checkReadiness = true) {
    RdpPresentationTarget target;
    target.generation = access.expectedGeneration;
    if (access.ownerMismatch) {
        target.rejection = RdpPresentResult::NoActiveRenderer;
        return target;
    }
    if (!access.renderer) {
        target.rejection = (g_surfaceDetached.load(std::memory_order_acquire) ||
            !g_surfaceReady.load(std::memory_order_acquire)) ?
            RdpPresentResult::SurfaceDetached : RdpPresentResult::NoActiveRenderer;
        return target;
    }
    if (RendererSurfaceDetached(access.renderer)) {
        target.rejection = RdpPresentResult::SurfaceDetached;
        return target;
    }
    if (access.contextGeneration == 0 || access.contextGeneration != target.generation) {
        target.rejection = RdpPresentResult::GenerationMismatch;
        return target;
    }
    if (checkReadiness && !access.renderer->IsPresentationReady()) {
        target.rejection = RendererSurfaceDetached(access.renderer) ?
            RdpPresentResult::SurfaceDetached : RdpPresentResult::RendererNotReady;
        return target;
    }
    target.rejection = RdpPresentResult::Presented;
    return target;
}

// Shared checks of every raw/retained presentation: the frame's epoch must be the renderer's current one.
template <typename PresentFn>
static RdpPresentMetrics PresentToActiveRenderer(const Render::DecoderSessionIdentity* owner,
                                                 uint64_t generation, PresentFn present) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    if (generation == 0) {
        metrics.result = RdpPresentResult::GenerationMismatch;
        return metrics;
    }
    const ActivePresentationAccess access = AcquireActivePresentation(owner);
    if (access.ownerMismatch) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    // As before: a frame for a renderer that is gone is a stale epoch, so the pump re-reads its target.
    if (!access.renderer || generation != access.expectedGeneration ||
        access.contextGeneration != generation) {
        metrics.result = RdpPresentResult::GenerationMismatch;
        return metrics;
    }
    if (RendererSurfaceDetached(access.renderer)) {
        metrics.result = RdpPresentResult::SurfaceDetached;
        return metrics;
    }
    return present(*access.renderer);
}

static bool ValidRawFrame(const uint8_t* data, size_t size, int width, int height, int stride) {
    return data != nullptr && size != 0 && width > 0 && height > 0 && stride > 0;
}

static bool ValidDirtyRect(int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight) {
    return dirtyX >= 0 && dirtyY >= 0 && dirtyWidth > 0 && dirtyHeight > 0;
}

// The compact upload carries only the dirty rows: the rectangle must lie in the frame and the buffer must hold it.
static bool ValidCompactDirtyFrame(const uint8_t* data, size_t size, int width, int height, int stride,
                                   int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight) {
    if (!data || size == 0 || width <= 0 || height <= 0 || stride <= 0 ||
        dirtyX < 0 || dirtyY < 0 || dirtyWidth <= 0 || dirtyHeight <= 0 ||
        dirtyX >= width || dirtyY >= height || dirtyWidth > width - dirtyX ||
        dirtyHeight > height - dirtyY || stride < dirtyWidth * 4 || stride % 4 != 0) {
        return false;
    }
    const size_t requiredBytes = static_cast<size_t>(dirtyHeight - 1) *
        static_cast<size_t>(stride) + static_cast<size_t>(dirtyWidth) * 4U;
    return requiredBytes <= size;
}

RdpPresentationTarget RendererNapi::GetRdpFrameSubmissionTarget(
    const Render::DecoderSessionIdentity& owner) {
    if (!owner.valid()) {
        return PresentationTargetFor(AcquireActivePresentation(nullptr), false);
    }
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    return sinkLease ? GetRdpFrameSubmissionTargetUnderOwnerLease(owner) : RdpPresentationTarget {};
}

RdpPresentationTarget RendererNapi::GetRdpFrameSubmissionTargetUnderOwnerLease(
    const Render::DecoderSessionIdentity& owner) {
    return PresentationTargetFor(AcquireActivePresentation(&owner), false);
}

RdpPresentationTarget RendererNapi::GetActivePresentationTarget() {
    return PresentationTargetFor(AcquireActivePresentation(nullptr));
}

RdpPresentationTarget RendererNapi::GetActivePresentationTarget(
    const Render::DecoderSessionIdentity& owner) {
    RdpPresentationTarget target;
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        target.rejection = RdpPresentResult::NoActiveRenderer;
        return target;
    }
    return GetActivePresentationTargetUnderOwnerLease(owner);
}

RdpPresentationTarget RendererNapi::GetActivePresentationTargetUnderOwnerLease(
    const Render::DecoderSessionIdentity& owner) {
    return PresentationTargetFor(AcquireActivePresentation(&owner));
}

bool RendererNapi::HasReadyActiveRenderer(uint64_t* generation) {
    const RdpPresentationTarget target = GetActivePresentationTarget();
    if (generation) {
        *generation = target.generation;
    }
    return target.ready();
}

RdpPresentMetrics RendererNapi::PresentRawBgraActive(
    const uint8_t* data, size_t size, int width, int height, int stride,
    uint64_t generation) {
    if (!ValidRawFrame(data, size, width, height, stride)) {
        RdpPresentMetrics metrics;
        metrics.generation = generation;
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    return PresentToActiveRenderer(nullptr, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRawBGRA(data, width, height, stride, generation);
    });
}

RdpPresentMetrics RendererNapi::PresentRawBgraActive(
    const Render::DecoderSessionIdentity& owner, const uint8_t* data, size_t size,
    int width, int height, int stride, uint64_t generation) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    if (!ValidRawFrame(data, size, width, height, stride)) {
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    return PresentToActiveRenderer(&owner, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRawBGRA(data, width, height, stride, generation);
    });
}

RdpPresentMetrics RendererNapi::PresentPlanarYuvActive(
    const Render::DecoderSessionIdentity& owner, const Render::PlanarVideoFrame& frame, uint64_t generation) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    return PresentToActiveRenderer(&owner, generation, [&](GLRenderer& renderer) {
        return renderer.PresentPlanarYuv(frame, generation);
    });
}

RdpPresentMetrics RendererNapi::PresentRawBgraRectActive(
    const uint8_t* data, size_t size, int width, int height, int stride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight, uint64_t generation) {
    if (!ValidRawFrame(data, size, width, height, stride) ||
        !ValidDirtyRect(dirtyX, dirtyY, dirtyWidth, dirtyHeight)) {
        RdpPresentMetrics metrics;
        metrics.generation = generation;
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    return PresentToActiveRenderer(nullptr, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRawBGRARect(data, width, height, stride,
                                           dirtyX, dirtyY, dirtyWidth, dirtyHeight, generation);
    });
}

RdpPresentMetrics RendererNapi::PresentRawBgraRectCompactActive(
    const uint8_t* data, size_t size, int width, int height, int stride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight, uint64_t generation) {
    if (!ValidCompactDirtyFrame(data, size, width, height, stride,
                                dirtyX, dirtyY, dirtyWidth, dirtyHeight)) {
        RdpPresentMetrics metrics;
        metrics.generation = generation;
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    return PresentToActiveRenderer(nullptr, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRawBGRARectCompact(data, size, width, height, stride,
                                                  dirtyX, dirtyY, dirtyWidth, dirtyHeight,
                                                  generation);
    });
}

RdpPresentMetrics RendererNapi::PresentRawBgraRectActive(
    const Render::DecoderSessionIdentity& owner, const uint8_t* data, size_t size,
    int width, int height, int stride, int dirtyX, int dirtyY, int dirtyWidth,
    int dirtyHeight, uint64_t generation) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    if (!ValidRawFrame(data, size, width, height, stride) ||
        !ValidDirtyRect(dirtyX, dirtyY, dirtyWidth, dirtyHeight)) {
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    return PresentToActiveRenderer(&owner, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRawBGRARect(data, width, height, stride,
                                           dirtyX, dirtyY, dirtyWidth, dirtyHeight, generation);
    });
}

RdpPresentMetrics RendererNapi::PresentRawBgraRectCompactActive(
    const Render::DecoderSessionIdentity& owner, const uint8_t* data, size_t size,
    int width, int height, int stride, int dirtyX, int dirtyY, int dirtyWidth,
    int dirtyHeight, uint64_t generation) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    if (!ValidCompactDirtyFrame(data, size, width, height, stride,
                                dirtyX, dirtyY, dirtyWidth, dirtyHeight)) {
        metrics.result = RdpPresentResult::InvalidFrame;
        return metrics;
    }
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    return PresentToActiveRenderer(&owner, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRawBGRARectCompact(data, size, width, height, stride,
                                                  dirtyX, dirtyY, dirtyWidth, dirtyHeight,
                                                  generation);
    });
}

RdpPresentMetrics RendererNapi::PresentRetainedActive(uint64_t generation) {
    RdpPresentMetrics metrics = PresentToActiveRenderer(nullptr, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRetainedFrame(generation);
    });
    metrics.retainedFrame = true;
    return metrics;
}

RdpPresentMetrics RendererNapi::PresentRetainedActive(
    const Render::DecoderSessionIdentity& owner, uint64_t generation) {
    RdpPresentMetrics metrics;
    metrics.generation = generation;
    metrics.retainedFrame = true;
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    metrics = PresentToActiveRenderer(&owner, generation, [&](GLRenderer& renderer) {
        return renderer.PresentRetainedFrame(generation);
    });
    metrics.retainedFrame = true;
    return metrics;
}

int RendererNapi::RenderRawBgraActive(
    const uint8_t* data, size_t size, int width, int height, int stride) {
    const RdpPresentationTarget target = GetActivePresentationTarget();
    if (!target.ready()) {
        return static_cast<int>(target.rejection);
    }
    return static_cast<int>(PresentRawBgraActive(
        data, size, width, height, stride, target.generation).result);
}

int RendererNapi::RenderRawBgraActive(
    const Render::DecoderSessionIdentity& owner, const uint8_t* data, size_t size,
    int width, int height, int stride, Render::PresentationGeometrySize decodedSize) {
    if (!ValidRawFrame(data, size, width, height, stride)) {
        return static_cast<int>(RdpPresentResult::InvalidFrame);
    }
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return static_cast<int>(RdpPresentResult::NoActiveRenderer);
    }
    const ActivePresentationAccess access = AcquireActivePresentation(&owner);
    if (access.ownerMismatch || access.expectedGeneration == 0) {
        return static_cast<int>(RdpPresentResult::NoActiveRenderer);
    }
    if (!access.renderer || access.contextGeneration != access.expectedGeneration) {
        return static_cast<int>(RdpPresentResult::GenerationMismatch);
    }
    if (RendererSurfaceDetached(access.renderer)) {
        return static_cast<int>(RdpPresentResult::SurfaceDetached);
    }
    return static_cast<int>(access.renderer->PresentRawBGRA(
        data, width, height, stride, access.expectedGeneration, decodedSize).result);
}

int RendererNapi::RenderRawBgraRectActive(
    const uint8_t* data, size_t size, int width, int height, int stride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight) {
    const RdpPresentationTarget target = GetActivePresentationTarget();
    if (!target.ready()) {
        return static_cast<int>(target.rejection);
    }
    return static_cast<int>(PresentRawBgraRectActive(
        data, size, width, height, stride, dirtyX, dirtyY,
        dirtyWidth, dirtyHeight, target.generation).result);
}

bool RendererNapi::MakeCurrent(int64_t handle) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(handle, true);
    }
    return renderer && renderer->MakeCurrent();
}

bool RendererNapi::MakeCurrent(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return false;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererForOwnerLocked(handle, owner);
    }
    return renderer && renderer->MakeCurrent();
}

void RendererNapi::ReleaseCurrent(int64_t handle) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(handle, true);
    }
    if (renderer) {
        renderer->ReleaseCurrent();
    }
}

void RendererNapi::ReleaseCurrent(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererForOwnerLocked(handle, owner);
    }
    if (renderer) {
        renderer->ReleaseCurrent();
    }
}

void RendererNapi::SetRendererSourceSize(int64_t handle, int width, int height) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(handle, true);
    }
    if (renderer) {
        renderer->SetOesSourceSize(width, height);
    }
}

void RendererNapi::SetRendererSourceSize(
    int64_t handle, const Render::DecoderSessionIdentity& owner, int width, int height) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererForOwnerLocked(handle, owner);
    }
    if (renderer) {
        renderer->SetOesSourceSize(width, height);
    }
}

void RendererNapi::RenderNative(int64_t handle, GLuint textureId) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(handle, true);
    }
    if (renderer) {
        renderer->RenderFrame(textureId);
    }
}

void RendererNapi::RenderNative(
    int64_t handle, const Render::DecoderSessionIdentity& owner, GLuint textureId) {
    RenderNative(handle, owner, textureId,
                 Render::IdentityNativeImageTransform());
}

void RendererNapi::RenderNative(
    int64_t handle, const Render::DecoderSessionIdentity& owner, GLuint textureId,
    const Render::NativeImageTransform& textureTransform) {
    (void)PresentNative(handle, owner, textureId, textureTransform);
}

RdpPresentMetrics RendererNapi::PresentNative(
    int64_t handle, const Render::DecoderSessionIdentity& owner, GLuint textureId,
    const Render::NativeImageTransform& textureTransform,
    Render::PresentationGeometrySize picture, uint64_t expectedGeneration) {
    RdpPresentMetrics metrics;
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    std::shared_ptr<GLRenderer> renderer;
    uint64_t generation = 0U;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererForOwnerLocked(handle, owner, &generation);
    }
    if (!renderer || generation == 0U) {
        metrics.result = RdpPresentResult::NoActiveRenderer;
        return metrics;
    }
    if (expectedGeneration != 0 && generation != expectedGeneration) {
        metrics.result = RdpPresentResult::GenerationMismatch;
        return metrics;
    }
    metrics = renderer->PresentFrame(textureId, textureTransform, picture);
    metrics.generation = generation;
    if (metrics.presented()) {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto context = FindRendererContextLocked(handle);
        if (!context || context->generation != generation ||
            !IsRendererOwnerAndHandleLocked(handle, owner)) {
            // The swap happened on the retained old renderer, but it is not a
            // presentation acknowledgement for the currently bound Surface.
            // Legacy RenderNative callers still retain the actual draw; only
            // the exact-owner proof is fenced out.
            metrics.result = RdpPresentResult::GenerationMismatch;
        }
    }
    return metrics;
}

static RdpSourceSizeResult TrySetRdpSourceSizeFor(
    const Render::DecoderSessionIdentity* owner, const RdpRendererGeometryRequest& size) {
    std::lock_guard<std::mutex> lock(g_activeRendererMutex);
    const int64_t handle = owner ? ActiveRendererHandleForOwnerLocked(*owner) :
        ImplicitActiveRendererHandleLocked();
    if (owner && !IsActiveRendererOwnerAndHandleLocked(handle, *owner)) {
        return RdpSourceSizeResult::Unavailable;
    }
    const auto ctx = FindRendererContextLocked(handle);
    if (!ctx || ctx->generation == 0 || ctx->generation != PresentationGenerationForLocked(*ctx)) {
        return RdpSourceSizeResult::Unavailable;
    }
    const auto renderer = AcquireRendererLocked(handle, true);
    if (!renderer || RendererSurfaceDetached(renderer)) {
        return RdpSourceSizeResult::Unavailable;
    }
    // Keep the exact binding through the try-lock and purely CPU-side update.
    // The renderer returns Busy rather than waiting behind a blocked swap.
    return renderer->TrySetRdpSourceSize(size);
}

RdpSourceSizeResult RendererNapi::TrySetActiveRdpSourceSize(
    const Render::DecoderSessionIdentity& owner, const RdpRendererGeometryRequest& size) {
    if (!size.valid()) {
        return RdpSourceSizeResult::Unavailable;
    }
    if (!owner.valid()) {
        return TrySetRdpSourceSizeFor(nullptr, size);
    }
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    return sinkLease ? TrySetRdpSourceSizeFor(&owner, size) : RdpSourceSizeResult::Unavailable;
}

void RendererNapi::SetActiveSourceSize(int width, int height) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(ImplicitActiveRendererHandleLocked(), true);
    }
    if (renderer) {
        renderer->SetSourceSize(width, height);
    }
}

void RendererNapi::SetActiveSourceSize(
    const Render::DecoderSessionIdentity& owner, int width, int height) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const int64_t handle = ActiveRendererHandleForOwnerLocked(owner);
        if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return;
        }
        renderer = AcquireRendererLocked(handle, true);
    }
    if (renderer) {
        renderer->SetSourceSize(width, height);
    }
}

void RendererNapi::SetRendererRedrawCallback(int64_t handle, std::function<void()> callback) {
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        // Detach/rebind must also be able to clear a callback on the previous
        // renderer after it is no longer the active presentation target.
        renderer = AcquireRendererLocked(handle, true);
    }
    if (renderer) {
        renderer->SetRedrawCallback(std::move(callback));
    }
}

void RendererNapi::SetRendererRedrawCallback(
    int64_t handle, const Render::DecoderSessionIdentity& owner,
    std::function<void()> callback) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        const auto ctx = FindRendererContextLocked(handle);
        if (!ctx || !Render::SessionOwnerMatches(ctx->boundOwner, owner)) {
            return;
        }
        renderer = ctx->renderer;
    }
    if (renderer) {
        renderer->SetRedrawCallback(std::move(callback));
    }
}

static uint64_t NextRedrawCallbackTokenLocked() {
    uint64_t token = g_nextRedrawCallbackToken++;
    if (token == 0) {
        token = g_nextRedrawCallbackToken++;
    }
    return token;
}

uint64_t RendererNapi::RegisterActiveRedrawCallback(std::function<void()> callback) {
    // Without an owner: the only live session's slot, or pending for the next activation.
    std::shared_ptr<GLRenderer> renderer;
    std::function<void()> callbackSnapshot;
    uint64_t token = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        token = NextRedrawCallbackTokenLocked();
        if (g_activeRenderers.size() == 1) {
            ActiveRendererSlot& slot = g_activeRenderers.front();
            slot.redrawCallback = std::move(callback);
            slot.redrawToken = token;
            renderer = AcquireRendererLocked(slot.handle, true);
            callbackSnapshot = slot.redrawCallback;
        } else if (g_activeRenderers.empty()) {
            g_pendingRedrawCallback = std::move(callback);
            g_pendingRedrawCallbackToken = token;
            renderer = AcquireRendererLocked(g_pendingRendererHandle, true);
            callbackSnapshot = g_pendingRedrawCallback;
        } else {
            // Several live sessions: an anonymous callback cannot pick one.
            return 0;
        }
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(std::move(callbackSnapshot));
    }
    return token;
}

uint64_t RendererNapi::RegisterActiveRedrawCallback(
    const Render::DecoderSessionIdentity& owner, std::function<void()> callback) {
    if (!owner.valid()) {
        return RegisterActiveRedrawCallback(std::move(callback));
    }
    // Only a live session gets a slot: a registration that loses the race with the session's teardown must not leave
    // a slot behind for a session that no longer exists.
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return 0;
    }
    std::shared_ptr<GLRenderer> renderer;
    std::function<void()> callbackSnapshot;
    uint64_t token = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        ActiveRendererSlot* slot = RendererSlotLocked(owner);
        if (slot == nullptr) {
            ActiveRendererSlot fresh;
            fresh.owner = owner;
            g_activeRenderers.push_back(std::move(fresh));
            slot = &g_activeRenderers.back();
        }
        token = NextRedrawCallbackTokenLocked();
        slot->redrawCallback = std::move(callback);
        slot->redrawToken = token;
        renderer = AcquireRendererLocked(slot->handle, true);
        callbackSnapshot = slot->redrawCallback;
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(std::move(callbackSnapshot));
    }
    return token;
}

void RendererNapi::UnregisterActiveRedrawCallback(uint64_t token) {
    if (token == 0) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        if (token == g_pendingRedrawCallbackToken) {
            g_pendingRedrawCallbackToken = 0;
            g_pendingRedrawCallback = nullptr;
            renderer = AcquireRendererLocked(g_pendingRendererHandle, true);
        } else {
            ActiveRendererSlot* match = nullptr;
            for (ActiveRendererSlot& slot : g_activeRenderers) {
                if (slot.redrawToken == token) {
                    match = &slot;
                    break;
                }
            }
            if (match == nullptr) {
                return;
            }
            match->redrawToken = 0;
            match->redrawCallback = nullptr;
            renderer = AcquireRendererLocked(match->handle, true);
        }
    }
    if (renderer) {
        renderer->SetSessionRedrawCallback(nullptr);
    }
}

void RendererNapi::RenderRetained(int64_t handle) {
    std::shared_ptr<GLRenderer> renderer;
    uint64_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        renderer = AcquireRendererLocked(handle, true, &generation);
    }
    if (renderer && generation != 0 &&
        (!renderer->FollowsProcessSurface() ||
         generation == g_rendererGeneration.load(std::memory_order_acquire))) {
        renderer->RenderRetainedFrame(generation);
    }
}

void RendererNapi::RenderRetained(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    std::shared_ptr<GLRenderer> renderer;
    uint64_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeRendererMutex);
        if (!IsActiveRendererOwnerAndHandleLocked(handle, owner)) {
            return;
        }
        renderer = AcquireRendererLocked(handle, true, &generation);
    }
    if (renderer && generation != 0 &&
        (!renderer->FollowsProcessSurface() ||
         generation == g_rendererGeneration.load(std::memory_order_acquire))) {
        renderer->RenderRetainedFrame(generation);
    }
}

// ============================================================
// RendererNapi::Init
// ============================================================

napi_value RendererNapi::Init(napi_env env, napi_value exports) {
    napi_value fn;

    // R1: 存 exports 持久引用, 供延迟 XComponent 注册使用
    napi_create_reference(env, exports, 1, &g_exportsRef);

    // 尝试立即提取 XComponent (普通 import 时没有; XComponent libraryname 加载时会注入)
    TryLoadNativeXComponent(env, exports, "RendererNapi::Init");

    if (g_xc != nullptr) {
        RegisterXComponentCallbacks("RendererNapi::Init");
    } else {
        OH_LOG_INFO(LOG_APP, "[GL] XComponent 暂不可用, 等待 registerNativeXComponent 延迟注册 (Pbuffer 回退生效)");
    }

    napi_create_function(env, "initRenderer", NAPI_AUTO_LENGTH,
                         NapiInitRenderer, nullptr, &fn);
    napi_set_named_property(env, exports, "initRenderer", fn);

    napi_create_function(env, "renderFrame", NAPI_AUTO_LENGTH,
                         NapiRenderFrame, nullptr, &fn);
    napi_set_named_property(env, exports, "renderFrame", fn);

    napi_create_function(env, "resizeRenderer", NAPI_AUTO_LENGTH,
                         NapiResizeRenderer, nullptr, &fn);
    napi_set_named_property(env, exports, "resizeRenderer", fn);
    napi_create_function(env, "createSessionPictureRenderer", NAPI_AUTO_LENGTH,
                         NapiCreateSessionPictureRenderer, nullptr, &fn);
    napi_set_named_property(env, exports, "createSessionPictureRenderer", fn);
    napi_create_function(env, "captureRendererFrame", NAPI_AUTO_LENGTH,
                         NapiCaptureRendererFrame, nullptr, &fn);
    napi_set_named_property(env, exports, "captureRendererFrame", fn);

    napi_create_function(env, "setRendererCanvasTransform", NAPI_AUTO_LENGTH,
                         NapiSetRendererCanvasTransform, nullptr, &fn);
    napi_set_named_property(env, exports, "setRendererCanvasTransform", fn);

    napi_create_function(env, "holdRendererFrameReveal", NAPI_AUTO_LENGTH,
                         NapiHoldRendererFrameReveal, nullptr, &fn);
    napi_set_named_property(env, exports, "holdRendererFrameReveal", fn);
    napi_create_function(env, "startRendererFrameReveal", NAPI_AUTO_LENGTH,
                         NapiStartRendererFrameReveal, nullptr, &fn);
    napi_set_named_property(env, exports, "startRendererFrameReveal", fn);
    napi_create_function(env, "armRendererResolutionReveal", NAPI_AUTO_LENGTH,
                         NapiArmRendererResolutionReveal, nullptr, &fn);
    napi_set_named_property(env, exports, "armRendererResolutionReveal", fn);
    napi_create_function(env, "cancelRendererFrameMotion", NAPI_AUTO_LENGTH,
                         NapiCancelRendererFrameMotion, nullptr, &fn);
    napi_set_named_property(env, exports, "cancelRendererFrameMotion", fn);

    napi_create_function(env, "destroyRenderer", NAPI_AUTO_LENGTH,
                         NapiDestroyRenderer, nullptr, &fn);
    napi_set_named_property(env, exports, "destroyRenderer", fn);

    napi_create_function(env, "testRender", NAPI_AUTO_LENGTH,
                         NapiTestRender, nullptr, &fn);
    napi_set_named_property(env, exports, "testRender", fn);

    napi_create_function(env, "renderRawBGRA", NAPI_AUTO_LENGTH,
                         NapiRenderRawBGRA, nullptr, &fn);
    napi_set_named_property(env, exports, "renderRawBGRA", fn);

    napi_create_function(env, "registerNativeXComponent", NAPI_AUTO_LENGTH,
                         NapiRegisterNativeXComponent, nullptr, &fn);
    napi_set_named_property(env, exports, "registerNativeXComponent", fn);

    napi_create_function(env, "setXComponentSurfaceId", NAPI_AUTO_LENGTH,
                         NapiSetXComponentSurfaceId, nullptr, &fn);
    napi_set_named_property(env, exports, "setXComponentSurfaceId", fn);

    napi_create_function(env, "markXComponentSurfaceDestroyed", NAPI_AUTO_LENGTH,
                         NapiMarkXComponentSurfaceDestroyed, nullptr, &fn);
    napi_set_named_property(env, exports, "markXComponentSurfaceDestroyed", fn);

    napi_create_function(env, "markRendererSurfaceDestroyed", NAPI_AUTO_LENGTH,
                         NapiMarkRendererSurfaceDestroyed, nullptr, &fn);
    napi_set_named_property(env, exports, "markRendererSurfaceDestroyed", fn);

    napi_create_function(env, "claimProcessSurface", NAPI_AUTO_LENGTH,
                         NapiClaimProcessSurface, nullptr, &fn);
    napi_set_named_property(env, exports, "claimProcessSurface", fn);

    napi_create_function(env, "releaseProcessSurface", NAPI_AUTO_LENGTH,
                         NapiReleaseProcessSurface, nullptr, &fn);
    napi_set_named_property(env, exports, "releaseProcessSurface", fn);

    napi_create_function(env, "getRendererViewport", NAPI_AUTO_LENGTH,
                         NapiGetRendererViewport, nullptr, &fn);
    napi_set_named_property(env, exports, "getRendererViewport", fn);

    return exports;
}
