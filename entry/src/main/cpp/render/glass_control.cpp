#include "glass_control.h"

#include "gl_renderer.h"
#include "glass_control_shaders.h"

#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <hilog/log.h>
#include <native_vsync/native_vsync.h>
#include <native_window/external_window.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3200
#define LOG_TAG "RD_Glass"

// The numbers below are Liquid Glass UI's (engine.ts, glass-lens.tsx, ui/glass/physics.ts, RangeSlider.tsx, Switch.tsx,
// Checkbox.tsx; MIT, the notice is in glass_control_shaders.h).
namespace GlassControl {
namespace {

using Clock = std::chrono::steady_clock;

constexpr float kPi = 3.14159265F;
/** With no control left, the thread and its context stay for this long. */
constexpr int kIdleMs = 60000;

float Clamp(float v, float low = 0.0F, float high = 1.0F) { return std::min(std::max(v, low), high); }
float Lerp(float a, float b, float t) { return a + (b - a) * t; }
struct Spring {
    float x = 0;
    float v = 0;
};

struct SpringKind {
    float omega;
    float zeta;
};

/** Towards `target`; true while it still moves. */
bool Step(Spring& s, float target, SpringKind k, float dt) {
    const float d = s.x - target;
    if (k.zeta > 0.9995F) {
        const float b = s.v + k.omega * d;
        const float e = std::exp(-k.omega * dt);
        s.x = target + (d + b * dt) * e;
        s.v = (s.v - k.omega * b * dt) * e;
    } else {
        const float wd = k.omega * std::sqrt(1.0F - k.zeta * k.zeta);
        const float b = (s.v + k.zeta * k.omega * d) / wd;
        const float e = std::exp(-k.zeta * k.omega * dt);
        const float c = std::cos(wd * dt);
        const float n = std::sin(wd * dt);
        const float x = (d * c + b * n) * e;
        s.x = target + x;
        s.v = e * wd * (b * c - d * n) - k.zeta * k.omega * x;
    }
    if (std::fabs(s.x - target) < 5e-4F * std::max(1.0F, std::fabs(target)) && std::fabs(s.v) < 0.005F) {
        s.x = target;
        s.v = 0;
        return false;
    }
    return true;
}

// engine.ts, SPRINGS; physics.ts, PRESS.
constexpr SpringKind kPressSpring{ 16.0F, 0.6F };
constexpr SpringKind kSlide{ 14.0F, 0.75F };
constexpr SpringKind kDrag{ 40.0F, 0.999F };

/** The light of a press (engine.ts, LIGHT). */
struct Light {
    Spring glow;
    float x = 0;
    float y = 0;

    bool Advance(bool held, float dt, bool still) {
        const float target = held ? 1.0F : 0.0F;
        if (still) {
            const bool changed = glow.x != target;
            glow = { target, 0 };
            return changed;
        }
        return Step(glow, target, held ? SpringKind{ 2.0F * kPi / 0.24F, 0.8F } : SpringKind{ 2.0F * kPi / 0.42F, 1.0F }, dt);
    }
    float Strength(bool dark) const { return Clamp(glow.x) * (dark ? 0.16F : 0.3F); }
    static float Radius(float longer) { return Clamp(0.9F * longer, 36.0F, 180.0F); }
};

class Program {
public:
    bool Build(const char* vertex, const char* fragment, const char* first, const char* second) {
        const GLuint vs = Compile(GL_VERTEX_SHADER, vertex);
        const GLuint fs = Compile(GL_FRAGMENT_SHADER, fragment);
        if (vs != 0 && fs != 0) {
            id_ = glCreateProgram();
            glAttachShader(id_, vs);
            glAttachShader(id_, fs);
            glBindAttribLocation(id_, 0, first);
            if (second != nullptr) { glBindAttribLocation(id_, 1, second); }
            glLinkProgram(id_);
            GLint ok = 0;
            glGetProgramiv(id_, GL_LINK_STATUS, &ok);
            if (ok == 0) {
                char text[512] = { 0 };
                glGetProgramInfoLog(id_, sizeof(text) - 1, nullptr, text);
                OH_LOG_ERROR(LOG_APP, "[GLASS] link failed: %{public}s", text);
                glDeleteProgram(id_);
                id_ = 0;
            }
        }
        if (vs != 0) { glDeleteShader(vs); }
        if (fs != 0) { glDeleteShader(fs); }
        return id_ != 0;
    }
    GLuint Id() const { return id_; }
    void Use() const { glUseProgram(id_); }
    GLint At(const char* name) {
        const auto found = at_.find(name);
        if (found != at_.end()) { return found->second; }
        const GLint at = glGetUniformLocation(id_, name);
        at_.emplace(name, at);
        return at;
    }
    void I(const char* name, int v) { glUniform1i(At(name), v); }
    void F(const char* name, float a) { glUniform1f(At(name), a); }
    void F(const char* name, float a, float b) { glUniform2f(At(name), a, b); }
    void F(const char* name, float a, float b, float c) { glUniform3f(At(name), a, b, c); }
    void F(const char* name, float a, float b, float c, float d) { glUniform4f(At(name), a, b, c, d); }

private:
    static GLuint Compile(GLenum type, const char* source) {
        const GLuint shader = glCreateShader(type);
        glShaderSource(shader, 1, &source, nullptr);
        glCompileShader(shader);
        GLint ok = 0;
        glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
        if (ok != 0) { return shader; }
        char text[512] = { 0 };
        glGetShaderInfoLog(shader, sizeof(text) - 1, nullptr, text);
        OH_LOG_ERROR(LOG_APP, "[GLASS] compile failed: %{public}s", text);
        glDeleteShader(shader);
        return 0;
    }
    GLuint id_ = 0;
    std::unordered_map<std::string, GLint> at_;
};

/** What lies under the glass: the track and its filled part, a checkbox's mark, the labels of tabs. */
constexpr const char* kUnder = R"GLSL(#version 300 es
precision highp float;
uniform vec2 uSize;
uniform vec4 uTrack;
uniform float uRadius;
uniform float uFillEnd;
uniform float uFilled;
uniform vec4 uTrackColor;
uniform vec3 uFillColor;
uniform float uMark;
uniform vec3 uMarkColor;
uniform sampler2D uInk;
uniform vec3 uInkColor;
out vec4 outColor;
float box(vec2 p, vec2 from, vec2 to) {
  vec2 side = (to - from) * 0.5;
  float r = min(uRadius, min(side.x, side.y));
  vec2 q = abs(p - (from + to) * 0.5) - side + r;
  return clamp(0.5 - (length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r), 0.0, 1.0);
}
float line(vec2 p, vec2 a, vec2 b, float wide) {
  vec2 along = b - a;
  float at = clamp(dot(p - a, along) / max(dot(along, along), 1e-4), 0.0, 1.0);
  return clamp(0.5 - (length(p - a - along * at) - wide), 0.0, 1.0);
}
void main() {
  vec2 p = vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y);
  vec4 col = vec4(uTrackColor.rgb, 1.0) * uTrackColor.a * box(p, uTrack.xy, uTrack.zw);
  float fill = uFilled * box(p, uTrack.xy, vec2(uFillEnd, uTrack.w));
  col = vec4(uFillColor, 1.0) * fill + col * (1.0 - fill);
  if (uMark > 0.02) {
    vec2 side = uTrack.zw - uTrack.xy;
    vec2 middle = (uTrack.xy + uTrack.zw) * 0.5;
    // A little smaller than the original's: so near the rim of so small a cap its tip would show a second time.
    vec2 a = middle + vec2(-0.22, 0.02) * side;
    vec2 b = middle + vec2(-0.06, 0.17) * side;
    vec2 c = middle + vec2(0.23, -0.16) * side;
    float one = distance(a, b);
    float two = distance(b, c);
    float run = uMark * (one + two);
    float wide = side.x * 0.052;
    float mark = line(p, a, mix(a, b, min(run / one, 1.0)), wide);
    if (run > one) { mark = max(mark, line(p, b, mix(b, c, (run - one) / two), wide)); }
    mark *= uFilled;
    col = vec4(uMarkColor, 1.0) * mark + col * (1.0 - mark);
  }
  float ink = texture(uInk, gl_FragCoord.xy / uSize).a;
  outColor = vec4(uInkColor, 1.0) * ink + col * (1.0 - ink);
}
)GLSL";

constexpr const char* kTrackVertex = R"GLSL(#version 300 es
in vec2 aPos;
void main() { gl_Position = vec4(aPos, 0.0, 1.0); }
)GLSL";

constexpr std::array<const char*, 31> kLensNames = { "uSize", "uUnit", "uCenter", "uStretch", "uHalf", "uRadius", "uBevel",
    "uRefract", "uShift", "uMag", "uDisp", "uBlurC", "uBlurE", "uBlurShift", "uSurface", "uTopRefl", "uFrostCenter", "uFrostEdge",
    "uFrost", "uInner", "uLightDir", "uLightMix", "uDevicePx", "uRim", "uCaustic", "uLight", "uLensOn", "uFgHide", "uShSoft",
    "uShOff", "uShOp" };

/** kLens, drawing the glass alone (what lies beside it is the page's), its labels only on the glass and only as it rests. */
std::string TabsLens() {
    std::string text = kLens;
    const auto change = [&text](const std::string& from, const std::string& to) {
        const size_t at = text.find(from);
        if (at != std::string::npos) { text.replace(at, from.size(), to); }
    };
    change("base = baseTexel;", "base = vec4( 0.0 );");
    change("fg = ( fgTexel * vec4( (", "fg = ( fgTexel * vec4( mask * uFrost ) * vec4( (");
    return text;
}

/** The display's own beat. It outlives the thread: one asked for may come after it has gone. */
struct Beat {
    std::mutex mutex;
    std::condition_variable arrived;
    uint64_t count = 0;
};

Beat& TheBeat() {
    static Beat* const beat = new Beat();
    return *beat;
}

void OnBeat(long long /*timestamp*/, void* /*data*/) {
    Beat& beat = TheBeat();
    {
        std::lock_guard<std::mutex> lock(beat.mutex);
        beat.count++;
    }
    beat.arrived.notify_all();
}

/** What all controls are drawn with. */
struct Tools {
    Program lens;
    /** The same for tabs: only the glass is drawn, the labels on it as it rests (the page has the others). */
    Program tabs;
    Program under;
    GLuint quad = 0;
    GLuint lensQuad = 0;
    GLuint block = 0;
    /** One clear pixel, where the shaders read a picture there is none of. */
    GLuint blank = 0;
    std::unordered_map<std::string, int> lensAt;
    std::vector<float> lensBlock;
};

class View {
public:
    View(Kind kind, uint64_t surfaceId, int widthPx, int heightPx, std::vector<float> params)
        : kind_(kind), surfaceId_(surfaceId), width_(widthPx), height_(heightPx), params_(std::move(params)) {
        // What it is asked to be next, it moves to from here.
        value_ = { Target(), 0 };
    }

    bool Open(EGLDisplay display, EGLConfig config) {
        const int32_t got = OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId_, &window_);
        if (got != 0 || window_ == nullptr) {
            OH_LOG_WARN(LOG_APP, "[GLASS] no window for the surface: %{public}d", got);
            window_ = nullptr;
            return false;
        }
        OH_NativeWindow_NativeWindowHandleOpt(window_, SET_BUFFER_GEOMETRY, width_, height_);
        surface_ = eglCreateWindowSurface(display, config, reinterpret_cast<EGLNativeWindowType>(window_), nullptr);
        if (surface_ == EGL_NO_SURFACE) {
            OH_LOG_WARN(LOG_APP, "[GLASS] no surface %{public}dx%{public}d 0x%{public}x", width_, height_, eglGetError());
        }
        return surface_ != EGL_NO_SURFACE;
    }

    void Close(EGLDisplay display) {
        if (back_ != 0) { glDeleteTextures(1, &back_); }
        if (frame_ != 0) { glDeleteFramebuffers(1, &frame_); }
        if (ink_ != 0) { glDeleteTextures(1, &ink_); }
        back_ = 0;
        ink_ = 0;
        frame_ = 0;
        if (surface_ != EGL_NO_SURFACE) { eglDestroySurface(display, surface_); }
        surface_ = EGL_NO_SURFACE;
        if (window_ != nullptr) { OH_NativeWindow_DestroyNativeWindow(window_); }
        window_ = nullptr;
    }

    void Set(std::vector<float> params) {
        params_ = std::move(params);
        dirty_ = true;
    }

    void Labels(std::vector<uint8_t> rgba, int width, int height) {
        picture_ = std::move(rgba);
        pictureWidth_ = width;
        pictureHeight_ = height;
        dirty_ = true;
    }

    /** True while it moves by itself. `draw`: it is to be drawn again. */
    bool Advance(float dt, bool& draw) {
        // Tabs without their labels are not yet theirs to be seen.
        if (kind_ == Kind::TABS && ink_ == 0 && picture_.empty()) {
            draw = false;
            return false;
        }
        const bool moving = Move(dt);
        draw = moving || dirty_ || moved_;
        moved_ = moving;
        dirty_ = false;
        return moving;
    }

    bool Draw(Tools& tools, EGLDisplay display, EGLContext context) {
        if (eglMakeCurrent(display, surface_, surface_, context) == EGL_FALSE) { return false; }
        eglSwapInterval(display, 0);
        glDisable(GL_BLEND);
        TakeLabels();
        switch (kind_) {
            case Kind::SWITCH: DrawSwitch(tools); break;
            case Kind::CHECKBOX: DrawCheckbox(tools); break;
            case Kind::TABS: DrawTabs(tools); break;
            default: DrawSlider(tools); break;
        }
        return eglSwapBuffers(display, surface_) != EGL_FALSE;
    }

private:
    /** The glass; in its control's own units (physics.ts, LensState). */
    struct Lens {
        float x = 0;
        float y = 0;
        float hx = 1;
        float hy = 1;
        float radius = 1;
        float bevel = 2;
        float refract = 0;
        float mag = 0;
        float disp = 0;
        float blurCenter = 0.35F;
        float blurEdge = 2.2F;
        float frost = 0;
        float rim = 0;
        float caustic = 0;
        float inner = 0;
        float topRefl = 0;
        float shadow = 0;
        float shadowSoft = 34;
        float shadowOffset = 22;
        float stretch = 0;
    };

    /** physics.ts, sliderOptics: what its glass is, and how much of that scaleOptics leaves. */
    struct Optics {
        float refraction = 37;
        float restRefraction = 6;
        float bevel = 62;
        float corner = 126;
        float soft = 34;
        float offset = 22;

        static Optics Scaled(float k) { return { 37 * k, 6 * k, 62 * k, 126, 34 * k, 22 * k }; }
    };

    /** physics.ts, pressedLens. */
    static Lens Pressed(float press, float restW, float restH, float lensW, float lensH, float frostAtRest, const Optics& o) {
        const float p = Clamp(press, -0.12F, 1.15F);
        const float pc = Clamp(press);
        Lens lens;
        lens.hx = Lerp(restW / 2, lensW / 2, p);
        lens.hy = Lerp(restH / 2, lensH / 2, p);
        lens.frost = frostAtRest * (1 - pc);
        const float clear = 1 - lens.frost;
        lens.radius = std::min(Lerp(restH / 2, o.corner, pc), std::min(lens.hx, lens.hy) - 1);
        lens.bevel = std::max(Lerp(restH * 0.42F, o.bevel, pc), 2.0F);
        lens.refract = Lerp(o.restRefraction, o.refraction, pc) * Lerp(0.06F, 1.0F, clear);
        lens.disp = 0.12F * clear;
        lens.blurCenter = Lerp(0.35F, 4.0F, lens.frost);
        lens.blurEdge = Lerp(2.2F, 4.0F, lens.frost);
        lens.rim = 0.55F * Lerp(0.04F, 1.0F, clear);
        lens.caustic = 0.08F * clear;
        lens.inner = 0.1F * clear;
        lens.topRefl = 0.3F * clear;
        lens.shadow = 0.12F * Lerp(0.55F, 1.0F, pc) * clear;
        lens.shadowSoft = o.soft * Lerp(0.6F, 1.0F, pc);
        lens.shadowOffset = o.offset * Lerp(0.5F, 1.0F, pc);
        return lens;
    }

    float P(size_t at) const { return at < params_.size() ? params_[at] : 0.0F; }
    bool On(size_t at) const { return P(at) > 0.5F; }
    float Dpr() const { return static_cast<float>(width_) / std::max(P(Param::CANVAS_W), 1.0F); }

    // ---- how it moves ----

    /** Where VALUE and DRAG would have it. */
    float Target() const {
        namespace N = Param;
        const bool held = P(N::DRAG) >= 0.0F;
        if (kind_ == Kind::SWITCH) { return held ? Clamp(P(N::DRAG)) : (On(N::VALUE) ? 1.0F : 0.0F); }
        if (kind_ == Kind::TABS) {
            const float first = P(N::EXTRA) + OptionWidth() / 2;
            const float last = first + (Options() - 1) * (OptionWidth() + P(N::GAP));
            return held ? Clamp(P(N::DRAG), first, std::max(first, last)) : first + Clamp(P(N::VALUE), 0.0F, Options() - 1) * (OptionWidth() + P(N::GAP));
        }
        return Clamp(P(N::VALUE));
    }

    float Options() const { return std::max(P(Param::OPTIONS), 1.0F); }
    float OptionWidth() const {
        namespace N = Param;
        return std::max((P(N::LENGTH) - 2 * P(N::EXTRA) - (Options() - 1) * P(N::GAP)) / Options(), 1.0F);
    }

    /** One spring for where it is, one for the press, and the light. */
    bool Move(float dt) {
        namespace N = Param;
        const float target = Target();
        const bool pressed = On(N::PRESSED);
        const bool held = P(N::DRAG) >= 0.0F;
        if (On(N::REDUCED)) {
            const float press = pressed ? 1.0F : 0.0F;
            const bool changed = value_.x != target || press_.x != press;
            value_ = { target, 0 };
            press_ = { press, 0 };
            stretch_ = 0;
            return light_.Advance(pressed, dt, true) || changed;
        }
        SpringKind kind{ 30.0F, 1.0F };
        bool travelling = false;
        if (kind_ == Kind::SWITCH) {
            kind = held ? SpringKind{ 40.0F, 1.0F } : SpringKind{ 15.0F, 0.7F };
            // The knob swells into the clear lens while it crosses the track, then settles.
            travelling = !held && std::fabs(value_.x - target) > 0.08F;
        } else if (kind_ == Kind::CHECKBOX) {
            kind = { 18.0F, 1.0F };
        } else if (kind_ == Kind::TABS) {
            kind = held ? kDrag : kSlide;
            travelling = held || std::fabs(value_.x - target) > OptionWidth() * 0.06F;
        }
        const bool moving = Step(value_, target, kind, dt);
        bool stretching = false;
        if (kind_ == Kind::SLIDER) {
            const float length = P(N::LENGTH) / std::max(P(N::THICKNESS) / kTrackUnits, 1e-3F);
            const float stretch = Clamp(value_.v * length * 3e-5F * 3.0F, -0.04F, 0.04F);
            stretch_ += (stretch - stretch_) * std::min(1.0F, dt * 18.0F);
            stretching = std::fabs(stretch_) > 1e-4F;
        }
        const bool pressing = Step(press_, pressed || travelling ? 1.0F : 0.0F, kPressSpring, dt);
        if (pressed && !wasPressed_) {
            light_.x = P(N::PRESS_X);
            light_.y = P(N::PRESS_Y);
        }
        wasPressed_ = pressed;
        const bool lit = light_.Advance(pressed, dt, false);
        return moving || pressing || stretching || lit;
    }

    // ---- what it looks like ----

    static constexpr float kTrackUnits = 32.0F;

    /** RangeSlider.tsx. */
    void DrawSlider(Tools& tools) {
        namespace N = Param;
        const float unit = std::max(P(N::THICKNESS) / kTrackUnits, 1e-3F);
        const float run = P(N::LENGTH) / unit;
        const float pc = Clamp(press_.x);
        Under(tools, P(N::THICKNESS) / 2, std::max(P(N::LEFT) + P(N::THICKNESS), P(N::LEFT) + value_.x * P(N::LENGTH)),
            value_.x > 0.0F ? 1.0F : 0.0F, 0.0F);
        Lens lens = Pressed(press_.x, 132, 68, 245, 120, 1, Optics());
        const float inset = lens.hx * (1.0F - 0.44F * pc);
        lens.x = P(N::LEFT) / unit + std::min(run - inset, std::max(inset, value_.x * run - 22.0F * pc));
        lens.y = P(N::MIDDLE) / unit;
        lens.stretch = stretch_;
        Glass(tools, tools.lens, lens, unit);
    }

    /** Switch.tsx. */
    void DrawSwitch(Tools& tools) {
        namespace N = Param;
        constexpr float kScale = 1.55F;
        const float unit = std::max(P(N::THICKNESS) / 60.0F, 1e-3F);
        Under(tools, P(N::THICKNESS) / 2, P(N::LEFT) + P(N::LENGTH), Clamp(value_.x), 0.0F);
        Optics optics = Optics::Scaled(51.0F * kScale / 120.0F);
        optics.refraction = 26;
        optics.corner = 999;
        Lens lens = Pressed(press_.x, 81, 51, 81 * kScale, 51 * kScale, 1, optics);
        const float pad = (60.0F - 51.0F) / 2.0F;
        lens.x = P(N::LEFT) / unit + pad + 40.5F + value_.x * (P(N::LENGTH) / unit - 81.0F - pad * 2.0F);
        lens.y = P(N::MIDDLE) / unit;
        Glass(tools, tools.lens, lens, unit);
    }

    /** Checkbox.tsx. */
    void DrawCheckbox(Tools& tools) {
        namespace N = Param;
        constexpr float kCap = 1.2F;
        constexpr float kSwell = 1.18F;
        const float unit = std::max(P(N::THICKNESS) / 100.0F, 1e-3F);
        const float on = Clamp(value_.x);
        Under(tools, P(N::EXTRA) * P(N::THICKNESS), P(N::LEFT) + P(N::LENGTH), on, on);
        Optics optics = Optics::Scaled(100.0F * kCap * kSwell / 120.0F);
        optics.restRefraction = optics.refraction * 0.35F;
        Lens lens = Pressed(press_.x, 100 * kCap, 100 * kCap, 100 * kCap * kSwell, 100 * kCap * kSwell, 0, optics);
        lens.radius = P(N::EXTRA) * 100.0F * lens.hy / 50.0F;
        lens.x = P(N::LEFT) / unit + 50.0F;
        lens.y = P(N::MIDDLE) / unit;
        Glass(tools, tools.lens, lens, unit);
    }

    /** glass-lens.tsx. */
    void DrawTabs(Tools& tools) {
        namespace N = Param;
        constexpr float kScale = 80.0F * 1.35F / 120.0F;
        const float tall = std::max(P(N::THICKNESS) - 2 * P(N::EXTRA), 1.0F);
        const float unit = tall / 80.0F;
        if (P(N::VALUE) < 0.0F && P(N::DRAG) < 0.0F) {
            glViewport(0, 0, width_, height_);
            glClearColor(0, 0, 0, 0);
            glClear(GL_COLOR_BUFFER_BIT);
            return;
        }
        Under(tools, P(N::THICKNESS) / 2, 0.0F, 0.0F, 0.0F);
        const float p = Clamp(press_.x, -0.12F, 1.15F);
        const float pc = Clamp(press_.x);
        Optics optics = Optics::Scaled(kScale);
        Lens lens = Pressed(press_.x, 80, 80, 80, 80, 1, optics);
        lens.hx = OptionWidth() / unit / 2 * (1 + 0.12F * p);
        lens.hy = 40.0F * (1 + 0.35F * p);
        lens.radius = std::min(lens.hx, lens.hy) - 1;
        lens.bevel = Lerp(80.0F * 0.42F, 62.0F * kScale, pc);
        lens.mag = 0.12F * pc;
        lens.rim = 0.55F * pc;
        // At rest it lies on its track as any raised option does.
        lens.shadow = 0.12F * Lerp(0.55F, 1.0F, pc) * std::max(pc, 0.6F);
        lens.x = (P(N::LEFT) + value_.x) / unit;
        lens.y = P(N::MIDDLE) / unit;
        Glass(tools, tools.tabs, lens, unit);
    }

    /** Draws what lies under the glass into `back_`. */
    void Under(Tools& tools, float radius, float fillEnd, float filled, float mark) {
        namespace N = Param;
        const float dpr = Dpr();
        if (back_ == 0) {
            glGenTextures(1, &back_);
            glBindTexture(GL_TEXTURE_2D, back_);
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, width_, height_, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
            Filter(true);
            glGenFramebuffers(1, &frame_);
        }
        Texture(0, ink_ != 0 ? ink_ : tools.blank);
        glBindFramebuffer(GL_FRAMEBUFFER, frame_);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, back_, 0);
        glViewport(0, 0, width_, height_);
        glBindBuffer(GL_ARRAY_BUFFER, tools.quad);
        glEnableVertexAttribArray(0);
        glDisableVertexAttribArray(1);
        glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, nullptr);
        Program& u = tools.under;
        u.Use();
        u.I("uInk", 0);
        u.F("uSize", static_cast<float>(width_), static_cast<float>(height_));
        u.F("uTrack", P(N::LEFT) * dpr, (P(N::MIDDLE) - P(N::THICKNESS) / 2) * dpr, (P(N::LEFT) + P(N::LENGTH)) * dpr,
            (P(N::MIDDLE) + P(N::THICKNESS) / 2) * dpr);
        u.F("uRadius", radius * dpr);
        u.F("uFillEnd", std::max(fillEnd, P(N::LEFT) + 1.0F) * dpr);
        u.F("uFilled", filled);
        u.F("uTrackColor", P(N::TRACK_R), P(N::TRACK_G), P(N::TRACK_B), P(N::TRACK_A));
        u.F("uFillColor", P(N::FILL_R), P(N::FILL_G), P(N::FILL_B));
        u.F("uMark", mark);
        u.F("uMarkColor", P(N::KNOB_R), P(N::KNOB_G), P(N::KNOB_B));
        u.F("uInkColor", P(N::UNDER_R), P(N::UNDER_G), P(N::UNDER_B));
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        Texture(0, back_);
        glBindTexture(GL_TEXTURE_2D, back_);
        glGenerateMipmap(GL_TEXTURE_2D);
    }

    /** runtime.ts: the glass over what Under drew. */
    void Glass(Tools& tools, Program& program, const Lens& lens, float unit) {
        namespace N = Param;
        const float scale = unit * Dpr();
        glViewport(0, 0, width_, height_);
        glClearColor(0, 0, 0, 0);
        glClear(GL_COLOR_BUFFER_BIT);
        program.Use();
        Texture(0, back_);
        Texture(1, ink_ != 0 ? ink_ : tools.blank);
        program.I("uBack", 0);
        program.I("uFront", 1);
        std::vector<float>& block = tools.lensBlock;
        const auto put = [&tools, &block](const char* name, std::initializer_list<float> values) {
            const auto at = tools.lensAt.find(name);
            if (at != tools.lensAt.end()) { std::copy(values.begin(), values.end(), block.begin() + at->second); }
        };
        put("uSize", { static_cast<float>(width_), static_cast<float>(height_) });
        put("uUnit", { scale });
        put("uDevicePx", { 1.0F / scale });
        put("uBlurShift", { std::log2(std::max(scale / 2.27F, 1e-3F)) });
        put("uCenter", { lens.x, lens.y });
        put("uHalf", { std::max(lens.hx, 0.5F), std::max(lens.hy, 0.5F) });
        put("uRadius", { std::max(0.0F, std::min(lens.radius, std::min(lens.hx, lens.hy) - 0.5F)) });
        put("uBevel", { std::max(lens.bevel, 1.0F) });
        put("uRefract", { lens.refract });
        put("uMag", { lens.mag });
        put("uDisp", { lens.disp });
        put("uBlurC", { lens.blurCenter });
        put("uBlurE", { lens.blurEdge });
        put("uFrost", { lens.frost });
        put("uRim", { lens.rim });
        put("uCaustic", { lens.caustic });
        put("uInner", { lens.inner });
        put("uTopRefl", { lens.topRefl });
        put("uShOp", { lens.shadow });
        put("uShSoft", { lens.shadowSoft });
        put("uShOff", { lens.shadowOffset });
        put("uStretch", { 1.0F + std::fabs(lens.stretch), 1.0F - std::fabs(lens.stretch) * 0.45F });
        put("uShift", { lens.stretch * -60.0F, 0.0F });
        put("uFrostCenter", { P(N::KNOB_R), P(N::KNOB_G), P(N::KNOB_B) });
        put("uFrostEdge", { P(N::EDGE_R), P(N::EDGE_G), P(N::EDGE_B) });
        put("uSurface", { P(N::SURFACE_R), P(N::SURFACE_G), P(N::SURFACE_B) });
        put("uLensOn", { 1.0F });
        put("uLightDir", { 0.0F, -1.0F });
        put("uLightMix", { 0.0F });
        put("uLight", { light_.x / unit, light_.y / unit, Light::Radius(2.0F * std::max(lens.hx, lens.hy) * unit) / unit,
            light_.Strength(On(N::DARK)) });
        put("uFgHide", { 0.0F });
        glBindBufferBase(GL_UNIFORM_BUFFER, 0, tools.block);
        glBufferSubData(GL_UNIFORM_BUFFER, 0, static_cast<GLsizeiptr>(block.size() * sizeof(float)), block.data());
        glBindBuffer(GL_ARRAY_BUFFER, tools.lensQuad);
        glEnableVertexAttribArray(0);
        glEnableVertexAttribArray(1);
        glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 16, nullptr);
        glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 16, reinterpret_cast<const void*>(8));
        glDrawArrays(GL_TRIANGLES, 0, 6);
    }

    /** Takes up new labels: in the colour asked for, what they cover as it came. */
    void TakeLabels() {
        namespace N = Param;
        if (picture_.empty()) { return; }
        const size_t stride = static_cast<size_t>(pictureWidth_) * 4U;
        std::vector<uint8_t> turned(picture_.size());
        for (int y = 0; y < pictureHeight_; y++) {
            // The shader has the top row at the far end.
            const size_t from = stride * static_cast<size_t>(y);
            const size_t to = stride * static_cast<size_t>(pictureHeight_ - 1 - y);
            for (size_t x = 0; x < stride; x += 4U) {
                const float cover = static_cast<float>(picture_[from + x + 3U]);
                turned[to + x] = static_cast<uint8_t>(P(N::INK_R) * cover);
                turned[to + x + 1U] = static_cast<uint8_t>(P(N::INK_G) * cover);
                turned[to + x + 2U] = static_cast<uint8_t>(P(N::INK_B) * cover);
                turned[to + x + 3U] = picture_[from + x + 3U];
            }
        }
        if (ink_ == 0) { glGenTextures(1, &ink_); }
        glBindTexture(GL_TEXTURE_2D, ink_);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, pictureWidth_, pictureHeight_, 0, GL_RGBA, GL_UNSIGNED_BYTE, turned.data());
        Filter(false);
        picture_.clear();
        picture_.shrink_to_fit();
    }

    static void Texture(int unit, GLuint id) {
        glActiveTexture(static_cast<GLenum>(GL_TEXTURE0 + unit));
        glBindTexture(GL_TEXTURE_2D, id);
        glActiveTexture(GL_TEXTURE0);
    }

    static void Filter(bool mip) {
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, mip ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    }

    Kind kind_;
    uint64_t surfaceId_;
    int width_;
    int height_;
    std::vector<float> params_;
    OHNativeWindow* window_ = nullptr;
    EGLSurface surface_ = EGL_NO_SURFACE;
    GLuint back_ = 0;
    GLuint frame_ = 0;
    /** The labels of tabs. */
    GLuint ink_ = 0;
    std::vector<uint8_t> picture_;
    int pictureWidth_ = 0;
    int pictureHeight_ = 0;
    bool dirty_ = true;
    bool moved_ = false;
    bool wasPressed_ = false;
    /** Where it is: what VALUE and DRAG say, sprung. */
    Spring value_;
    Spring press_;
    Light light_;
    float stretch_ = 0;
};

/** One of what is asked of the thread. */
struct Order {
    enum class What { CREATE, SET, LABELS, DESTROY };
    What what = What::SET;
    uint32_t id = 0;
    std::unique_ptr<View> view;
    std::vector<float> params;
    std::vector<uint8_t> rgba;
    int width = 0;
    int height = 0;
};

class Stage {
public:
    static Stage& The() {
        // Outlives everything: its thread may still be ending as the process does.
        static Stage* const stage = new Stage();
        return *stage;
    }

    uint32_t Create(std::unique_ptr<View> view) {
        std::lock_guard<std::mutex> lock(mutex_);
        const uint32_t id = ++last_;
        Order order;
        order.what = Order::What::CREATE;
        order.id = id;
        order.view = std::move(view);
        orders_.push_back(std::move(order));
        if (!running_) {
            running_ = true;
            std::thread([this]() { Run(); }).detach();
        }
        wake_.notify_all();
        return id;
    }

    void Give(Order order) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!running_) { return; }
        // Only the newest of what a control is asked to be counts.
        if (order.what == Order::What::SET && !orders_.empty() && orders_.back().what == Order::What::SET &&
            orders_.back().id == order.id) {
            orders_.back().params = std::move(order.params);
        } else {
            orders_.push_back(std::move(order));
        }
        wake_.notify_all();
    }

    void Destroy(uint32_t id) {
        std::unique_lock<std::mutex> lock(mutex_);
        if (!running_) { return; }
        Order order;
        order.what = Order::What::DESTROY;
        order.id = id;
        // Not taken up yet: there is nothing to wait for.
        for (auto at = orders_.begin(); at != orders_.end(); ++at) {
            if (at->id == id && at->what == Order::What::CREATE) {
                orders_.erase(at);
                return;
            }
        }
        orders_.push_back(std::move(order));
        wake_.notify_all();
        gone_.wait_for(lock, std::chrono::milliseconds(120), [this, id]() { return !running_ || destroyed_ == id; });
        drawn_.erase(id);
    }

    /** Builds what the controls are drawn with, for the first one not to wait for it. */
    void Warm() {
        std::lock_guard<std::mutex> lock(mutex_);
        if (running_) { return; }
        running_ = true;
        std::thread([this]() { Run(); }).detach();
    }

    bool Drawn(uint32_t id) {
        std::lock_guard<std::mutex> lock(mutex_);
        return drawn_.count(id) != 0;
    }

private:
    void Run() {
        for (;;) {
            Serve();
            Close();
            std::lock_guard<std::mutex> lock(mutex_);
            // Something may have been asked for while it was closing.
            if (orders_.empty()) {
                running_ = false;
                gone_.notify_all();
                return;
            }
        }
    }

    /** Until there has been no control for a while. */
    void Serve() {
        const bool ready = Open();
        if (!ready) { OH_LOG_ERROR(LOG_APP, "[GLASS] GPU not ready 0x%{public}x", eglGetError()); }
        std::map<uint32_t, std::unique_ptr<View>> views;
        Clock::time_point last = Clock::now();
        bool moving = false;
        for (;;) {
            std::vector<Order> orders;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                if (!moving && orders_.empty()) {
                    const auto called = [this]() { return !orders_.empty(); };
                    if (!views.empty()) {
                        wake_.wait(lock, called);
                    } else if (!wake_.wait_for(lock, std::chrono::milliseconds(kIdleMs), called)) {
                        return;
                    }
                    last = Clock::now() - std::chrono::milliseconds(8);
                }
                orders.swap(orders_);
            }
            for (Order& order : orders) { Do(order, views, ready); }
            const Clock::time_point now = Clock::now();
            const float dt = Clamp(std::chrono::duration<float>(now - last).count(), 0.001F, 1.0F / 30.0F);
            last = now;
            moving = false;
            for (auto at = views.begin(); at != views.end();) {
                bool draw = false;
                moving = at->second->Advance(dt, draw) || moving;
                if (draw && !at->second->Draw(tools_, display_, context_)) {
                    OH_LOG_WARN(LOG_APP, "[GLASS] lost 0x%{public}x", eglGetError());
                    eglMakeCurrent(display_, idle_, idle_, context_);
                    at->second->Close(display_);
                    at = views.erase(at);
                    continue;
                }
                if (draw) {
                    std::lock_guard<std::mutex> lock(mutex_);
                    drawn_[at->first] = true;
                }
                ++at;
            }
            if (moving) { AwaitBeat(); }
        }
    }

    void Do(Order& order, std::map<uint32_t, std::unique_ptr<View>>& views, bool ready) {
        const auto found = views.find(order.id);
        switch (order.what) {
            case Order::What::CREATE:
                if (!ready || order.view == nullptr) { return; }
                if (!order.view->Open(display_, config_)) {
                    order.view->Close(display_);
                    return;
                }
                views.emplace(order.id, std::move(order.view));
                return;
            case Order::What::SET:
                if (found != views.end()) { found->second->Set(std::move(order.params)); }
                return;
            case Order::What::LABELS:
                if (found != views.end()) { found->second->Labels(std::move(order.rgba), order.width, order.height); }
                return;
            case Order::What::DESTROY:
                if (found != views.end()) {
                    eglMakeCurrent(display_, idle_, idle_, context_);
                    found->second->Close(display_);
                    views.erase(found);
                }
                {
                    std::lock_guard<std::mutex> lock(mutex_);
                    destroyed_ = order.id;
                }
                gone_.notify_all();
                return;
        }
    }

    bool Open() {
        if (!AcquireSharedEglDisplayLease(display_)) {
            display_ = EGL_NO_DISPLAY;
            return false;
        }
        const EGLint wanted[] = { EGL_SURFACE_TYPE, EGL_WINDOW_BIT | EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
            EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE };
        EGLint count = 0;
        if (eglChooseConfig(display_, wanted, &config_, 1, &count) == EGL_FALSE || count < 1) { return false; }
        const EGLint version[] = { EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE };
        context_ = eglCreateContext(display_, config_, EGL_NO_CONTEXT, version);
        const EGLint one[] = { EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE };
        idle_ = eglCreatePbufferSurface(display_, config_, one);
        if (context_ == EGL_NO_CONTEXT || idle_ == EGL_NO_SURFACE || eglMakeCurrent(display_, idle_, idle_, context_) == EGL_FALSE) {
            return false;
        }
        vsync_ = OH_NativeVSync_Create("GlassControl", 12);
        tools_ = Tools();
        const Clock::time_point began = Clock::now();
        if (!tools_.lens.Build(kLensVertex, kLens, "aPos", "aUv") || !tools_.under.Build(kTrackVertex, kUnder, "aPos", nullptr) ||
            !tools_.tabs.Build(kLensVertex, TabsLens().c_str(), "aPos", "aUv")) {
            return false;
        }
        OH_LOG_INFO(LOG_APP, "[GLASS] built in %{public}d ms", static_cast<int>(std::chrono::duration<float, std::milli>(Clock::now() - began).count()));
        GLuint vao = 0;
        glGenVertexArrays(1, &vao);
        glBindVertexArray(vao);
        const float corners[] = { -1, -1, 1, -1, -1, 1, 1, 1 };
        glGenBuffers(1, &tools_.quad);
        glBindBuffer(GL_ARRAY_BUFFER, tools_.quad);
        glBufferData(GL_ARRAY_BUFFER, sizeof(corners), corners, GL_STATIC_DRAW);
        const float lens[] = { -1, 1, 0, 1, -1, -1, 0, 0, 1, 1, 1, 1, -1, -1, 0, 0, 1, -1, 1, 0, 1, 1, 1, 1 };
        glGenBuffers(1, &tools_.lensQuad);
        glBindBuffer(GL_ARRAY_BUFFER, tools_.lensQuad);
        glBufferData(GL_ARRAY_BUFFER, sizeof(lens), lens, GL_STATIC_DRAW);
        const uint8_t none[4] = { 0, 0, 0, 0 };
        glGenTextures(1, &tools_.blank);
        glBindTexture(GL_TEXTURE_2D, tools_.blank);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, none);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        return OpenLens();
    }

    /** Where the lens program keeps each of its numbers. */
    bool OpenLens() {
        const GLuint program = tools_.lens.Id();
        const GLuint block = glGetUniformBlockIndex(program, "Lens");
        if (block == GL_INVALID_INDEX) { return false; }
        glUniformBlockBinding(program, block, 0);
        const GLuint tabs = glGetUniformBlockIndex(tools_.tabs.Id(), "Lens");
        if (tabs == GL_INVALID_INDEX) { return false; }
        glUniformBlockBinding(tools_.tabs.Id(), tabs, 0);
        GLint size = 0;
        glGetActiveUniformBlockiv(program, block, GL_UNIFORM_BLOCK_DATA_SIZE, &size);
        tools_.lensBlock.assign(static_cast<size_t>(size) / sizeof(float), 0.0F);
        for (const char* name : kLensNames) {
            GLuint index = GL_INVALID_INDEX;
            glGetUniformIndices(program, 1, &name, &index);
            if (index == GL_INVALID_INDEX) { continue; }
            GLint offset = -1;
            glGetActiveUniformsiv(program, 1, &index, GL_UNIFORM_OFFSET, &offset);
            if (offset >= 0 && offset + 16 <= size + 12) { tools_.lensAt[name] = offset / static_cast<int>(sizeof(float)); }
        }
        glGenBuffers(1, &tools_.block);
        glBindBufferBase(GL_UNIFORM_BUFFER, 0, tools_.block);
        glBufferData(GL_UNIFORM_BUFFER, size, nullptr, GL_DYNAMIC_DRAW);
        return glGetError() == GL_NO_ERROR;
    }

    void Close() {
        if (display_ != EGL_NO_DISPLAY) {
            eglMakeCurrent(display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
            if (idle_ != EGL_NO_SURFACE) { eglDestroySurface(display_, idle_); }
            if (context_ != EGL_NO_CONTEXT) { eglDestroyContext(display_, context_); }
            eglReleaseThread();
            ReleaseSharedEglDisplayLease(display_);
        }
        if (vsync_ != nullptr) { OH_NativeVSync_Destroy(vsync_); }
        display_ = EGL_NO_DISPLAY;
        idle_ = EGL_NO_SURFACE;
        context_ = EGL_NO_CONTEXT;
        vsync_ = nullptr;
    }

    void AwaitBeat() {
        if (vsync_ == nullptr) {
            std::this_thread::sleep_for(std::chrono::milliseconds(8));
            return;
        }
        Beat& beat = TheBeat();
        std::unique_lock<std::mutex> lock(beat.mutex);
        const uint64_t before = beat.count;
        if (OH_NativeVSync_RequestFrame(vsync_, OnBeat, nullptr) != 0) {
            lock.unlock();
            std::this_thread::sleep_for(std::chrono::milliseconds(8));
            return;
        }
        beat.arrived.wait_for(lock, std::chrono::milliseconds(40), [&beat, before]() { return beat.count != before; });
    }

    std::mutex mutex_;
    std::condition_variable wake_;
    std::condition_variable gone_;
    std::vector<Order> orders_;
    std::map<uint32_t, bool> drawn_;
    uint32_t last_ = 0;
    uint32_t destroyed_ = 0;
    bool running_ = false;

    // The thread's own.
    EGLDisplay display_ = EGL_NO_DISPLAY;
    EGLContext context_ = EGL_NO_CONTEXT;
    EGLConfig config_ = nullptr;
    EGLSurface idle_ = EGL_NO_SURFACE;
    OH_NativeVSync* vsync_ = nullptr;
    Tools tools_;
};

}  // namespace

uint32_t Create(uint64_t surfaceId, Kind kind, int widthPx, int heightPx, std::vector<float> params) {
    if (surfaceId == 0 || widthPx < 2 || heightPx < 2 || params.size() < static_cast<size_t>(Param::COUNT)) { return 0; }
    return Stage::The().Create(std::make_unique<View>(kind, surfaceId, widthPx, heightPx, std::move(params)));
}

void Set(uint32_t id, std::vector<float> params) {
    Order order;
    order.what = Order::What::SET;
    order.id = id;
    order.params = std::move(params);
    Stage::The().Give(std::move(order));
}

void Labels(uint32_t id, std::vector<uint8_t> rgba, int widthPx, int heightPx) {
    if (widthPx < 2 || heightPx < 2 || rgba.size() != static_cast<size_t>(widthPx) * static_cast<size_t>(heightPx) * 4U) { return; }
    Order order;
    order.what = Order::What::LABELS;
    order.id = id;
    order.rgba = std::move(rgba);
    order.width = widthPx;
    order.height = heightPx;
    Stage::The().Give(std::move(order));
}

void Destroy(uint32_t id) {
    if (id != 0) { Stage::The().Destroy(id); }
}

bool Drawn(uint32_t id) { return Stage::The().Drawn(id); }

void Warm() { Stage::The().Warm(); }

}  // namespace GlassControl
