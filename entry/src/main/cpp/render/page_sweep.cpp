#include "page_sweep.h"
#include "gl_renderer.h"
#include "page_sweep_shaders.h"

#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <hilog/log.h>
#include <native_vsync/native_vsync.h>
#include <native_window/external_window.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3200
#define LOG_TAG "RD_PageSweep"

// The timeline below is glass-wave-model.ts (Distortion Waves, MIT, Copyright (c) 2026 Jakub Antalik) for its ring, and
// the turn of glass-sweep.ts (Liquid Glass UI, MIT); the notice is in page_sweep_shaders.h.
namespace PageSweep {
namespace {

using Clock = std::chrono::steady_clock;

constexpr float kPi = 3.14159265F;
constexpr int kLumps = 7;
constexpr float kCoverZone = 60.0F;
constexpr float kNear = 7.0F;
/** The screen the wave was tuned on: a point is as many vp as this screen is larger. */
constexpr float kPhone = 393.0F * 852.0F;

// glass-sweep.ts, SWEEP: how far in the page waits, how far the blow takes it, and their times (ms).
constexpr float kHold = 1.35F;
constexpr float kStrike = 1.8F;
constexpr float kSnapMs = 700.0F;
constexpr float kLetGoMs = 240.0F;
/** Feed's count once there is nothing left to feed. */
constexpr int kFedAll = 7;
// glass-gather.ts, GATHER.
constexpr float kReach = 1.15F;
constexpr float kTight = 28.0F;
constexpr float kPull = 0.16F;
constexpr float kFalloff = 0.45F;
constexpr float kHaze = 16.0F;
constexpr float kCrest = 22.0F;
constexpr float kTrough = 8.0F;
constexpr float kWake = 14.0F;
constexpr float kSplit = 2.0F;
/** The new page goes to the GPU in this many frames. */
constexpr int kStrips = 10;

// glass-wave-model.ts, defaultStyle('center'), leaving at once (the page has leaned in already).
struct Style {
    float travel = 3.43F;
    float linger = -0.35F;
    float rimFade = 2.51F;
    float amplitude = 20.4F;
    float lensWidth = 90.0F;
    float aberration = 0.0F;
    float swell = 13.2F;
    float blur = 10.8F;
    float blurAhead = 54.0F;
    float blurBehind = 144.0F;
    float lead = 78.0F;
    float tail = 180.0F;
    float strength = 0.6F;
    float rimWidth = 14.0F;
    float rimUnevenness = 1.0F;
    float rimStrength = 0.6F;
    float rimSoftness = 205.8F;
    float rimPulse = 0.6F;
    float hairlineWidth = 1.5F;
    float hairlineOpacity = 0.9F;
    float hairlineWhite = 0.95F;
    float hairlineLinger = 0.96F;
    float hairlineFade = 3.0F;
    int particleCount = 89;
    float particleSize = 1.8F;
    float particleLife = 3.93F;
    float particleSpread = 0.64F;
};

float Clamp(float value, float low = 0.0F, float high = 1.0F) { return std::min(std::max(value, low), high); }
float Ease(float t) { return t * t * (3.0F - 2.0F * t); }
float Land(float t) { return 1.0F - (1.0F - t) * (1.0F - t) * (1.0F - t); }
float Smooth(float a, float b, float x) { return Ease(Clamp((x - a) / (b - a))); }
float Fract(double v) { return static_cast<float>(v - std::floor(v)); }

/** CSS cubic-bezier(), solved by halving. */
float Bezier(float x1, float y1, float x2, float y2, float x) {
    if (x <= 0.0F) { return 0.0F; }
    if (x >= 1.0F) { return 1.0F; }
    const auto at = [](float s, float a, float c) {
        const float r = 1.0F - s;
        return 3.0F * r * r * s * a + 3.0F * r * s * s * c + s * s * s;
    };
    float lo = 0.0F;
    float hi = 1.0F;
    for (int i = 0; i < 24; i++) {
        const float s = (lo + hi) / 2.0F;
        if (at(s, x1, x2) < x) { lo = s; } else { hi = s; }
    }
    return at((lo + hi) / 2.0F, y1, y2);
}

float Duration(const Style& s) {
    return std::max({ s.travel * 0.6F, s.linger + s.rimFade, s.linger + s.hairlineLinger + s.hairlineFade, s.particleLife });
}

struct Rect {
    float x = 0;
    float y = 0;
    float w = 0;
    float h = 0;
};

struct Front {
    float ox = 0;
    float oy = 0;
    float radius = 0;
    float time = 0;
    float energy = 0;
    float swell = 0;
    float glow = 0;
    float clearRadius = 0;
    float hairClearRadius = 0;
    float rim = 0;
    float flying = 0;
    float hold = 0;
    bool launched = false;
    bool hasCleared = false;
};

Front FrontAt(float progress, const Rect& source, float width, float height, const Style& s) {
    const float total = Duration(s);
    const float t = Clamp(progress) * total;
    const float x = Clamp(t / s.travel);
    const float moved = Bezier(0.22F, 1.0F, 0.36F, 1.0F, x);
    const float startRadius = std::min(source.w, source.h) / 2.0F;
    Front f;
    f.ox = source.x + source.w / 2.0F;
    f.oy = source.y + source.h / 2.0F;
    float reach = 0.0F;
    for (int i = 0; i < 4; i++) {
        reach = std::max(reach, std::hypot(((i & 1) != 0 ? width : 0.0F) - f.ox, ((i & 2) != 0 ? height : 0.0F) - f.oy));
    }
    const float crossed = reach + s.swell + kCoverZone;
    const float settling = 1.0F - Smooth(0.2F, 0.55F, x);
    f.radius = startRadius + (crossed + 100.0F - startRadius) * moved;
    const float clearStart = startRadius - s.rimSoftness;
    const float clearEnd = reach + s.rimSoftness + s.swell;
    f.time = t;
    f.energy = Smooth(0.0F, 0.05F, x) * settling;
    f.swell = s.swell * Smooth(0.0F, 0.3F, moved);
    f.glow = Smooth(0.0F, 0.07F, x) * settling;
    f.clearRadius = clearStart + (clearEnd - clearStart) *
        Bezier(0.42F, 0.0F, 0.58F, 1.0F, (t - s.linger) / std::max(s.rimFade, 0.01F));
    f.hairClearRadius = clearStart + (clearEnd - clearStart) *
        Bezier(0.42F, 0.0F, 0.58F, 1.0F, (t - s.linger - s.hairlineLinger) / std::max(s.hairlineFade, 0.01F));
    f.rim = s.rimStrength * Smooth(0.0F, 0.1F, x) * (1.0F - Smooth(0.9F, 1.0F, t / total));
    f.flying = t;
    f.launched = t > 0.0F;
    f.hasCleared = f.radius > crossed;
    f.hold = startRadius;
    return f;
}

std::array<float, kLumps * 3> RimLumps(float time, float width, float height, float pulse) {
    const auto hash = [](int i, double a, double b) { return Fract(std::sin(i * a + b) * 43758.5453); };
    const float perimeter = 2.0F * (width + height);
    std::array<float, kLumps * 3> out{};
    for (int i = 0; i < kLumps; i++) {
        const float a = hash(i, 12.9898, 1.3);
        const float b = hash(i, 78.233, 4.1);
        const float c = hash(i, 39.425, 2.7);
        const float breath = (0.25F + 0.3F * pulse) * std::sin(time * (1.1F + 1.2F * a) * (1.0F + pulse) + static_cast<float>(i) * 2.4F);
        const size_t at = static_cast<size_t>(i) * 3U;
        out[at] = perimeter * (static_cast<float>(i) + 0.35F * a) / kLumps + time * (-22.0F + 44.0F * b) * (1.0F + 2.0F * pulse);
        out[at + 1] = perimeter / kLumps * (0.2F + 0.25F * c);
        out[at + 2] = (0.2F + 2.6F * b) * (1.0F + breath);
    }
    return out;
}

struct Particle {
    float heading = 0;
    float pace = 0;
    float drift = 0;
    float sway = 0;
    float swayRate = 0;
    float twinkleRate = 0;
    float phase = 0;
    float life = 0;
    float size = 0;
    float brightness = 0;
};

std::vector<Particle> MakeParticles(const Style& style) {
    std::vector<Particle> out;
    for (int i = 1; i <= style.particleCount; i++) {
        const auto scatter = [i](double step) { return Fract(i * step); };
        const float small = scatter(0.5497004779);
        Particle p;
        p.heading = scatter(0.7548776662) * 2.0F * kPi;
        p.pace = 0.35F + 0.72F * std::sqrt(scatter(0.8191725134));
        p.drift = 15.0F + 50.0F * scatter(0.6710436067);
        p.sway = 3.0F + 11.0F * scatter(0.4142135624);
        p.swayRate = 2.5F + 3.5F * scatter(0.7320508076);
        p.twinkleRate = 8.0F + 12.0F * scatter(0.2360679775);
        p.phase = scatter(0.6180339887) * 2.0F * kPi;
        p.life = style.particleLife * (0.4F + 0.6F * scatter(0.6457513111));
        p.size = style.particleSize * (0.55F + 0.45F * small * small);
        p.brightness = 0.3F + 0.7F * scatter(0.6055512755);
        out.push_back(p);
    }
    return out;
}

std::array<float, 3> Oklab(float r255, float g255, float b255) {
    const auto lin = [](float v) {
        const float x = v / 255.0F;
        return x <= 0.04045F ? x / 12.92F : std::pow((x + 0.055F) / 1.055F, 2.4F);
    };
    const float r = lin(r255);
    const float g = lin(g255);
    const float b = lin(b255);
    const float l = std::cbrt(0.4122214708F * r + 0.5363325363F * g + 0.0514459929F * b);
    const float m = std::cbrt(0.2119034982F * r + 0.6806995451F * g + 0.1073969566F * b);
    const float s = std::cbrt(0.0883024619F * r + 0.2817188376F * g + 0.6299787005F * b);
    return { 0.2104542553F * l + 0.793617785F * m - 0.0040720468F * s,
        1.9779984951F * l - 2.428592205F * m + 0.4505937099F * s,
        0.0259040371F * l + 0.7827717662F * m - 0.808675766F * s };
}

class Program {
public:
    bool Build(const char* vertex, const char* fragment) {
        const GLuint vs = Compile(GL_VERTEX_SHADER, vertex);
        const GLuint fs = Compile(GL_FRAGMENT_SHADER, fragment);
        if (vs != 0 && fs != 0) {
            id_ = glCreateProgram();
            glAttachShader(id_, vs);
            glAttachShader(id_, fs);
            glBindAttribLocation(id_, 0, "aPos");
            glLinkProgram(id_);
            GLint ok = 0;
            glGetProgramiv(id_, GL_LINK_STATUS, &ok);
            if (ok == 0) {
                OH_LOG_ERROR(LOG_APP, "[SWEEP] program link failed");
                glDeleteProgram(id_);
                id_ = 0;
            }
        }
        if (vs != 0) { glDeleteShader(vs); }
        if (fs != 0) { glDeleteShader(fs); }
        return id_ != 0;
    }
    bool BuildDots(const char* vertex, const char* fragment) {
        // The only attribute, so the linker gives it location 0.
        return Build(vertex, fragment) && glGetAttribLocation(id_, "aDot") == 0;
    }
    void Use() const { glUseProgram(id_); }
    GLint At(const char* name) {
        const auto found = locations_.find(name);
        if (found != locations_.end()) { return found->second; }
        const GLint at = glGetUniformLocation(id_, name);
        locations_.emplace(name, at);
        return at;
    }
    void F(const char* name, float v) { glUniform1f(At(name), v); }
    void I(const char* name, int v) { glUniform1i(At(name), v); }
    void F2(const char* name, float a, float b) { glUniform2f(At(name), a, b); }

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
        OH_LOG_ERROR(LOG_APP, "[SWEEP] shader compile failed: %{public}s", text);
        glDeleteShader(shader);
        return 0;
    }
    GLuint id_ = 0;
    std::unordered_map<std::string, GLint> locations_;
};

/** The display's own beat. The gate outlives every player: a beat asked for may come after its player has gone. */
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

/** One page: sharp, and its near and far blurred copies. */
struct Screen {
    GLuint sharp = 0;
    GLuint near = 0;
    GLuint far = 0;
    int width = 0;
    int height = 0;
};

class Player {
public:
    void Launch() { thread_ = std::thread([this]() { Run(); }); }

    /** Once for a player, however long it has been warm. */
    void Play(Options options) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            options_ = std::move(options);
            hasOptions_ = true;
        }
        wake_.notify_all();
    }

    bool Playing() {
        std::lock_guard<std::mutex> lock(mutex_);
        return hasOptions_;
    }

    void Reveal(Picture picture) {
        std::lock_guard<std::mutex> lock(mutex_);
        pending_ = std::move(picture);
        hasPending_ = true;
    }

    /** The page under the old one is the same one: what is there of it serves for both. */
    void RevealSame() {
        std::lock_guard<std::mutex> lock(mutex_);
        pendingSame_ = true;
    }

    State Current() const { return state_.load(std::memory_order_acquire); }

    void RequestStop() {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            stop_.store(true, std::memory_order_release);
        }
        wake_.notify_all();
    }

    void Stop() {
        RequestStop();
        if (thread_.joinable()) { thread_.join(); }
    }

private:
    enum class Phase { WAITING, SNAP, RUN };

    void Run() {
        const bool ready = OpenContext() && BuildPrograms();
        if (!ready && !stop_.load(std::memory_order_acquire)) { OH_LOG_ERROR(LOG_APP, "[SWEEP] GPU not ready 0x%{public}x", eglGetError()); }
        {
            std::unique_lock<std::mutex> lock(mutex_);
            wake_.wait(lock, [this]() { return hasOptions_ || stop_.load(std::memory_order_acquire); });
        }
        const bool finished = ready && !stop_.load(std::memory_order_acquire) && OpenSurface() && Prepare() && Loop();
        CloseSurface();
        if (display_ != EGL_NO_DISPLAY) {
            ReleaseSharedEglDisplayLease(display_);
            display_ = EGL_NO_DISPLAY;
        }
        if (!finished && !stop_.load(std::memory_order_acquire)) {
            state_.store(State::FAILED, std::memory_order_release);
        }
    }

    bool OpenContext() {
        // The process's one display is shared with the session renderers, and terminated by whoever leaves last.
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
        return context_ != EGL_NO_CONTEXT && idle_ != EGL_NO_SURFACE &&
            eglMakeCurrent(display_, idle_, idle_, context_) != EGL_FALSE;
    }

    /** The programs, each drawn with once: a driver puts off the last of its work until then. */
    bool BuildPrograms() {
        glGenVertexArrays(1, &vao_);
        glBindVertexArray(vao_);
        glGenBuffers(1, &quad_);
        glBindBuffer(GL_ARRAY_BUFFER, quad_);
        const float corners[] = { -1, -1, 1, -1, -1, 1, 1, 1 };
        glBufferData(GL_ARRAY_BUFFER, sizeof(corners), corners, GL_STATIC_DRAW);
        glGenBuffers(1, &dots_);
        const auto stopped = [this]() { return stop_.load(std::memory_order_acquire); };
        if (!lean_.Build(kLeanVertex, kLean) || stopped() || !main_.Build(kQuadVertex, kMain) || stopped() ||
            !blur_.Build(kQuadVertex, kBlur) || !copy_.Build(kQuadVertex, kCopy) || stopped() ||
            !dot_.BuildDots(kDotVertex, kDot)) {
            return false;
        }
        glViewport(0, 0, 1, 1);
        for (Program* program : { &copy_, &blur_, &lean_, &main_ }) {
            if (stopped()) { return false; }
            program->Use();
            Quad();
        }
        glFinish();
        return true;
    }

    bool OpenSurface() {
        if (OH_NativeWindow_CreateNativeWindowFromSurfaceId(options_.surfaceId, &window_) != 0 || window_ == nullptr) {
            OH_LOG_ERROR(LOG_APP, "[SWEEP] no window for the surface");
            window_ = nullptr;
            return false;
        }
        OH_NativeWindow_NativeWindowHandleOpt(window_, SET_BUFFER_GEOMETRY, options_.bufferWidth, options_.bufferHeight);
        surface_ = eglCreateWindowSurface(display_, config_, reinterpret_cast<EGLNativeWindowType>(window_), nullptr);
        if (surface_ == EGL_NO_SURFACE || eglMakeCurrent(display_, surface_, surface_, context_) == EGL_FALSE) {
            OH_LOG_ERROR(LOG_APP, "[SWEEP] EGL failed 0x%{public}x", eglGetError());
            return false;
        }
        // The beat below paces the frames.
        eglSwapInterval(display_, 0);
        vsync_ = OH_NativeVSync_Create("LitePageSweep", 13);
        return true;
    }

    /** Until the display's next beat; a beat that does not come holds nothing up. */
    void AwaitBeat() {
        if (vsync_ == nullptr) { return; }
        Beat& beat = TheBeat();
        std::unique_lock<std::mutex> lock(beat.mutex);
        const uint64_t before = beat.count;
        if (OH_NativeVSync_RequestFrame(vsync_, OnBeat, nullptr) != 0) { return; }
        beat.arrived.wait_for(lock, std::chrono::milliseconds(40), [&beat, before]() { return beat.count != before; });
    }

    /** The context takes every texture and program with it. */
    void CloseSurface() {
        if (display_ != EGL_NO_DISPLAY) {
            eglMakeCurrent(display_, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
            if (surface_ != EGL_NO_SURFACE) { eglDestroySurface(display_, surface_); }
            if (idle_ != EGL_NO_SURFACE) { eglDestroySurface(display_, idle_); }
            if (context_ != EGL_NO_CONTEXT) { eglDestroyContext(display_, context_); }
            eglReleaseThread();
        }
        surface_ = EGL_NO_SURFACE;
        idle_ = EGL_NO_SURFACE;
        context_ = EGL_NO_CONTEXT;
        if (vsync_ != nullptr) {
            OH_NativeVSync_Destroy(vsync_);
            vsync_ = nullptr;
        }
        if (window_ != nullptr) {
            OH_NativeWindow_DestroyNativeWindow(window_);
            window_ = nullptr;
        }
    }

    bool Prepare() {
        scale_ = Clamp(std::sqrt(options_.width * options_.height / kPhone), 0.6F, 2.2F);
        areaWidth_ = options_.width / scale_;
        areaHeight_ = options_.height / scale_;
        source_ = { options_.source[0] / scale_, options_.source[1] / scale_, options_.source[2] / scale_, options_.source[3] / scale_ };
        style_.hairlineWidth /= std::sqrt(scale_);
        style_.particleSize /= std::sqrt(scale_);
        particles_ = MakeParticles(style_);
        if (options_.eraseSource) { EraseSource(); }
        old_ = Upload(options_.oldPage);
        glGenerateMipmap(GL_TEXTURE_2D);
        options_.oldPage = Picture();
        PrepareColors();
        return true;
    }

    /**
     * The button is drawn over the sweep, live: its own place in the old page's picture is filled in from above and
     * below it, or the wave would show a second one as it bends the picture.
     */
    void EraseSource() {
        Picture& page = options_.oldPage;
        const float toPixels = static_cast<float>(page.width) / options_.width;
        constexpr float kRoom = 10.0F;
        const auto pixel = [toPixels](float vp, int most) { return std::clamp(static_cast<int>(std::lround(vp * toPixels)), 0, most); };
        const int left = pixel(options_.source[0] - kRoom, page.width);
        const int right = pixel(options_.source[0] + options_.source[2] + kRoom, page.width);
        const int top = pixel(options_.source[1] - kRoom, page.height - 1);
        const int bottom = pixel(options_.source[1] + options_.source[3] + kRoom, page.height - 1);
        if (bottom - top < 2) { return; }
        const size_t stride = static_cast<size_t>(page.width) * 4U;
        for (int y = top + 1; y < bottom; y++) {
            const int share = (y - top) * 256 / (bottom - top);
            for (size_t at = static_cast<size_t>(left) * 4U; at < static_cast<size_t>(right) * 4U; at++) {
                const int above = page.rgba[static_cast<size_t>(top) * stride + at];
                const int below = page.rgba[static_cast<size_t>(bottom) * stride + at];
                page.rgba[static_cast<size_t>(y) * stride + at] = static_cast<uint8_t>((above * (256 - share) + below * share) / 256);
            }
        }
    }

    void PrepareColors() {
        const auto color = [this](size_t i) {
            return std::array<float, 3>{ options_.colors[i * 3], options_.colors[i * 3 + 1], options_.colors[i * 3 + 2] };
        };
        const auto blend = [](const std::array<float, 3>& a, const std::array<float, 3>& b) {
            return std::array<float, 3>{ (a[0] + b[0]) / 2.0F, (a[1] + b[1]) / 2.0F, (a[2] + b[2]) / 2.0F };
        };
        const auto deep = color(0);
        const auto vivid = color(1);
        const auto light = color(2);
        const auto pale = color(3);
        const std::array<std::array<float, 3>, 7> run = { vivid, light, deep, pale, vivid, blend(light, pale), blend(vivid, deep) };
        for (size_t i = 0; i < run.size(); i++) {
            const auto lab = Oklab(run[i][0], run[i][1], run[i][2]);
            std::copy(lab.begin(), lab.end(), palette_.begin() + static_cast<std::ptrdiff_t>(i * 3));
        }
        ahead_ = Oklab(pale[0], pale[1], pale[2]);
        behind_ = Oklab(deep[0], deep[1], deep[2]);
    }

    static GLuint NewTexture(int width, int height, const void* pixels, bool mip) {
        GLuint id = 0;
        glGenTextures(1, &id);
        glBindTexture(GL_TEXTURE_2D, id);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, mip ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        return id;
    }

    static Screen Upload(const Picture& picture) {
        Screen screen;
        screen.width = picture.width;
        screen.height = picture.height;
        screen.sharp = NewTexture(picture.width, picture.height, picture.rgba.data(), true);
        return screen;
    }

    /** A copy blurred by `points`: downsampled so the kernel stays short, then along x and y. */
    GLuint Blurred(const Screen& screen, float points) {
        const float sigma = points * static_cast<float>(screen.width) / areaWidth_;
        const float factor = std::max(1.0F, std::round(sigma / 5.0F));
        const int width = std::max(1, static_cast<int>(std::lround(static_cast<float>(screen.width) / factor)));
        const int height = std::max(1, static_cast<int>(std::lround(static_cast<float>(screen.height) / factor)));
        const GLuint result = NewTexture(width, height, nullptr, false);
        const GLuint scratch = NewTexture(width, height, nullptr, false);
        GLuint frame = 0;
        glGenFramebuffers(1, &frame);
        glBindFramebuffer(GL_FRAMEBUFFER, frame);
        glViewport(0, 0, width, height);
        glDisable(GL_BLEND);
        glActiveTexture(GL_TEXTURE0);
        const auto into = [](GLuint texture) {
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
        };
        into(result);
        glBindTexture(GL_TEXTURE_2D, screen.sharp);
        copy_.Use();
        copy_.I("uTex", 0);
        copy_.F("uLod", std::log2(factor));
        Quad();
        blur_.Use();
        blur_.I("uTex", 0);
        blur_.F("uSigma", std::max(sigma / factor, 0.01F));
        into(scratch);
        glBindTexture(GL_TEXTURE_2D, result);
        blur_.F2("uStep", 1.0F / static_cast<float>(width), 0.0F);
        Quad();
        into(result);
        glBindTexture(GL_TEXTURE_2D, scratch);
        blur_.F2("uStep", 0.0F, 1.0F / static_cast<float>(height));
        Quad();
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &frame);
        glDeleteTextures(1, &scratch);
        return result;
    }

    void Quad() const {
        glBindBuffer(GL_ARRAY_BUFFER, quad_);
        glEnableVertexAttribArray(0);
        glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, nullptr);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    }

    static float Since(Clock::time_point from) {
        return std::chrono::duration<float, std::milli>(Clock::now() - from).count();
    }

    /** One piece of what the wave reads, a frame each: all of it in one frame would show. Returns whether all is there. */
    bool Feed() {
        switch (fed_) {
            case 0: old_.near = Blurred(old_, kNear); fed_++; return false;
            case 1: old_.far = Blurred(old_, std::max(style_.blur, kNear)); fed_++; return false;
            case 2: {
                Picture picture;
                {
                    std::lock_guard<std::mutex> lock(mutex_);
                    if (pendingSame_) {
                        new_ = old_;
                        fed_ = kFedAll;
                        return true;
                    }
                    if (!hasPending_) { return false; }
                    hasPending_ = false;
                    picture = std::move(pending_);
                }
                if (!picture.Valid()) { return false; }
                newPage_ = std::move(picture);
                new_.width = newPage_.width;
                new_.height = newPage_.height;
                new_.sharp = NewTexture(new_.width, new_.height, nullptr, true);
                fed_++;
                return false;
            }
            case 3: {
                const int rows = std::min((newPage_.height + kStrips - 1) / kStrips, newPage_.height - fedRows_);
                glBindTexture(GL_TEXTURE_2D, new_.sharp);
                glTexSubImage2D(GL_TEXTURE_2D, 0, 0, fedRows_, newPage_.width, rows, GL_RGBA, GL_UNSIGNED_BYTE,
                    newPage_.rgba.data() + static_cast<size_t>(fedRows_) * static_cast<size_t>(newPage_.width) * 4U);
                fedRows_ += rows;
                if (fedRows_ >= newPage_.height) { fed_++; }
                return false;
            }
            case 4:
                glBindTexture(GL_TEXTURE_2D, new_.sharp);
                glGenerateMipmap(GL_TEXTURE_2D);
                fed_++;
                return false;
            case 5: new_.near = Blurred(new_, kNear); fed_++; return false;
            case 6: new_.far = Blurred(new_, std::max(style_.blur, kNear)); fed_++; return false;
            default: return true;
        }
    }

    /** Returns whether the turn ended by itself. */
    bool Loop() {
        Phase phase = Phase::WAITING;
        const Clock::time_point began = Clock::now();
        Clock::time_point mark = began;
        float gather = 0.0F;
        float haze = 0.0F;
        float markGather = 0.0F;
        bool ready = false;
        int frames = 0;
        int slow = 0;
        float worst = 0.0F;
        Clock::time_point last = began;
        const float total = Duration(style_) * 1000.0F;
        while (!stop_.load(std::memory_order_acquire)) {
            glBindFramebuffer(GL_FRAMEBUFFER, 0);
            glViewport(0, 0, options_.bufferWidth, options_.bufferHeight);
            glDisable(GL_BLEND);
            glClearColor(0, 0, 0, 0);
            glClear(GL_COLOR_BUFFER_BIT);
            if (phase == Phase::WAITING) {
                const float pull = Clamp(Since(began) / std::max(options_.gatherMs, 1.0F));
                gather = kHold * Ease(pull) * pull;
                if (ready && pull >= 1.0F) {
                    phase = Phase::SNAP;
                    mark = Clock::now();
                    markGather = gather;
                }
            }
            if (phase == Phase::SNAP) {
                const float length = kSnapMs * (1.0F - markGather / kStrike);
                const float blow = length > 0.0F ? Clamp(Since(mark) / length) : 1.0F;
                gather = markGather + (kStrike - markGather) * Land(blow);
                haze = Ease(blow);
                if (blow >= 1.0F) {
                    phase = Phase::RUN;
                    mark = Clock::now();
                    markGather = gather;
                    state_.store(State::RUNNING, std::memory_order_release);
                }
            }
            if (phase == Phase::RUN) {
                const float since = Since(mark);
                const float progress = since / total;
                if (progress >= 1.0F) { break; }
                const Front front = FrontAt(progress, source_, areaWidth_, areaHeight_, style_);
                if (front.hasCleared) {
                    state_.store(State::CLEARED, std::memory_order_release);
                } else {
                    const float rest = std::max(0.0F, 1.0F - since / kLetGoMs);
                    gather = markGather * rest * rest;
                    haze = std::min(1.0F, markGather) * rest * rest;
                    DrawLean(gather, haze, &front);
                }
                DrawWave(front);
            } else {
                DrawLean(gather, haze, nullptr);
            }
            if (eglSwapBuffers(display_, surface_) == EGL_FALSE) {
                OH_LOG_WARN(LOG_APP, "[SWEEP] swap failed 0x%{public}x", eglGetError());
                return false;
            }
            frames++;
            if (frames == 2) { state_.store(State::COVERING, std::memory_order_release); }
            if (frames > 2 && !ready) { ready = Feed(); }
            AwaitBeat();
            if (frames > 2) {
                const float gap = Since(last);
                worst = std::max(worst, gap);
                if (gap > 25.0F) { slow++; }
            }
            last = Clock::now();
        }
        if (stop_.load(std::memory_order_acquire)) { return false; }
        glDisable(GL_BLEND);
        glClearColor(0, 0, 0, 0);
        glClear(GL_COLOR_BUFFER_BIT);
        eglSwapBuffers(display_, surface_);
        OH_LOG_INFO(LOG_APP, "[SWEEP] done frames=%{public}d ms=%{public}d slow=%{public}d worst=%{public}d", frames, static_cast<int>(Since(began)),
            slow, static_cast<int>(worst));
        state_.store(State::DONE, std::memory_order_release);
        return true;
    }

    /** The old page, drawn in towards what was pressed; `front` cuts it where the wave has passed. */
    void DrawLean(float gather, float haze, const Front* front) {
        const float span = std::max(120.0F, std::min(options_.width, options_.height));
        const float reach = span * kReach;
        lean_.Use();
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, old_.sharp);
        lean_.I("uPage", 0);
        lean_.F2("uRes", options_.width, options_.height);
        lean_.F("uDpr", static_cast<float>(old_.width) / options_.width);
        lean_.F2("uO", options_.source[0] + options_.source[2] / 2.0F, options_.source[1] + options_.source[3] / 2.0F);
        lean_.F("uSpan", span);
        lean_.F("uReach", reach);
        lean_.F("uScale", Clamp(span / 600.0F, 0.25F, 1.0F));
        lean_.F("uGather", gather);
        lean_.F("uHaze", haze);
        lean_.F("uFront", 0.0F);
        lean_.F("uWidth", 0.5F * reach / std::sqrt(kTight));
        lean_.F("uRing", 0.0F);
        lean_.F2("uLean", kPull, kFalloff);
        glUniform4f(lean_.At("uWave"), kHaze, kCrest, kTrough, kWake);
        lean_.F("uSplit", kSplit);
        lean_.F("uCut", front != nullptr ? (front->radius - kCoverZone) * scale_ : 0.0F);
        lean_.F2("uCutAt", front != nullptr ? front->ox * scale_ : 0.0F, front != nullptr ? front->oy * scale_ : 0.0F);
        Quad();
    }

    void DrawWave(const Front& front) {
        glEnable(GL_BLEND);
        glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
        main_.Use();
        const GLuint textures[] = { old_.sharp, old_.near, old_.far, new_.sharp, new_.near, new_.far };
        const char* names[] = { "uC0", "uC1", "uC2", "uR0", "uR1", "uR2" };
        for (int i = 0; i < 6; i++) {
            glActiveTexture(static_cast<GLenum>(GL_TEXTURE0 + i));
            glBindTexture(GL_TEXTURE_2D, textures[i]);
            main_.I(names[i], i);
        }
        main_.F2("uSize", areaWidth_, areaHeight_);
        main_.F2("uPx", static_cast<float>(options_.bufferWidth), static_cast<float>(options_.bufferHeight));
        const float field[19] = { front.ox, front.oy, 0.0F, front.radius, 1.0F, front.time, front.energy, front.swell, areaWidth_,
            areaHeight_, 0.0F, front.glow, front.clearRadius, front.rim, 0.0F, 1.0F, front.hold, front.launched ? 1.0F : 0.0F,
            front.hairClearRadius };
        glUniform1fv(main_.At("uF"), 19, field);
        const bool acting = front.energy > 0.0F;
        main_.I("uLive", 1);
        main_.I("uContent", front.hasCleared ? 0 : 1);
        main_.I("uRevealed", front.launched ? 1 : 0);
        main_.I("uLens", acting ? 1 : 0);
        main_.I("uSame", 0);
        main_.I("uRound", 1);
        main_.F("uFloor", 0.0F);
        // Behind the front the page itself is there, live: the picture of it goes past where the old page is cut.
        main_.F("uRelease", kCoverZone + style_.swell + 12.0F);
        main_.F("uAmplitude", style_.amplitude);
        main_.F("uLensWidth", style_.lensWidth);
        main_.F("uAberration", style_.aberration);
        main_.F("uBlur", acting ? std::max(style_.blur, kNear) : 0.0F);
        main_.F("uBlurAhead", style_.blurAhead);
        main_.F("uBlurBehind", style_.blurBehind);
        main_.F("uNear", kNear);
        glUniform3fv(main_.At("uPal"), 9, palette_.data());
        main_.I("uPalCount", 7);
        glUniform3fv(main_.At("uAhead"), 1, ahead_.data());
        glUniform3fv(main_.At("uBehind"), 1, behind_.data());
        main_.F("uLead", style_.lead);
        main_.F("uTail", style_.tail);
        main_.F("uStrength", style_.strength);
        main_.F("uRimWidth", style_.rimWidth);
        main_.F("uRimSoftness", style_.rimSoftness);
        main_.F("uCorner", 0.0F);
        main_.F("uUneven", style_.rimUnevenness);
        main_.F("uPulse", style_.rimPulse);
        main_.F("uHairW", style_.hairlineWidth);
        main_.F("uHairO", style_.hairlineOpacity);
        main_.F("uHairWhite", style_.hairlineWhite);
        const auto lumps = RimLumps(front.time, areaWidth_, areaHeight_, style_.rimPulse);
        glUniform3fv(main_.At("uLumps"), kLumps, lumps.data());
        Quad();
        glActiveTexture(GL_TEXTURE0);
        DrawDots(front);
    }

    void DrawDots(const Front& front) {
        dotData_.clear();
        const float edge = std::min(source_.w, source_.h) / 2.0F;
        for (const Particle& p : particles_) {
            const float twinkle = 0.5F + 0.5F * std::sin(front.time * p.twinkleRate + p.phase);
            const float alpha = (1.0F - Smooth(p.life * 0.55F, p.life, front.flying)) * p.brightness * (0.7F + 0.3F * twinkle);
            if (alpha <= 0.002F) { continue; }
            const float swaying = p.sway * std::sin(p.swayRate * front.flying + p.phase) * std::min(front.flying / 0.25F, 1.0F);
            const float out = edge + ((front.radius - edge) * p.pace + p.drift * front.flying) * style_.particleSpread;
            const float dx = std::cos(p.heading);
            const float dy = std::sin(p.heading);
            dotData_.push_back(front.ox + dx * out - dy * swaying);
            dotData_.push_back(front.oy + dy * out + dx * swaying);
            dotData_.push_back(std::floor(p.size * 10.0F) + std::min(alpha, 0.999F));
        }
        if (dotData_.empty()) { return; }
        const float scale = static_cast<float>(options_.bufferWidth) / areaWidth_;
        dot_.Use();
        dot_.F2("uSize", areaWidth_, areaHeight_);
        dot_.F("uScale", scale);
        dot_.F("uPoint", std::ceil((style_.particleSize + 1.0F) * scale) + 2.0F);
        glBindBuffer(GL_ARRAY_BUFFER, dots_);
        glBufferData(GL_ARRAY_BUFFER, static_cast<GLsizeiptr>(dotData_.size() * sizeof(float)), dotData_.data(), GL_STREAM_DRAW);
        glEnableVertexAttribArray(0);
        glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, nullptr);
        glDrawArrays(GL_POINTS, 0, static_cast<GLsizei>(dotData_.size() / 3U));
    }

    Options options_;
    bool hasOptions_ = false;
    std::condition_variable wake_;
    std::thread thread_;
    std::atomic<bool> stop_{ false };
    std::atomic<State> state_{ State::STARTING };
    std::mutex mutex_;
    Picture pending_;
    bool hasPending_ = false;
    bool pendingSame_ = false;

    // The render thread's own.
    OHNativeWindow* window_ = nullptr;
    EGLDisplay display_ = EGL_NO_DISPLAY;
    EGLContext context_ = EGL_NO_CONTEXT;
    EGLConfig config_ = nullptr;
    EGLSurface idle_ = EGL_NO_SURFACE;
    EGLSurface surface_ = EGL_NO_SURFACE;
    OH_NativeVSync* vsync_ = nullptr;
    int fed_ = 0;
    int fedRows_ = 0;
    Picture newPage_;
    GLuint vao_ = 0;
    GLuint quad_ = 0;
    GLuint dots_ = 0;
    Program lean_;
    Program main_;
    Program blur_;
    Program copy_;
    Program dot_;
    Screen old_;
    Screen new_;
    Style style_;
    Rect source_;
    float scale_ = 1.0F;
    float areaWidth_ = 1.0F;
    float areaHeight_ = 1.0F;
    std::vector<Particle> particles_;
    std::vector<float> dotData_;
    std::array<float, 27> palette_{};
    std::array<float, 3> ahead_{};
    std::array<float, 3> behind_{};
};

std::mutex g_mutex;
uint32_t g_playerId = 0;
int g_warm = 0;

/** Never destroyed: a process that exits in the middle of a sweep must not meet a thread still running. */
std::unique_ptr<Player>& ThePlayer() {
    static auto* const player = new std::unique_ptr<Player>();
    return *player;
}

/** A player that draws on nothing is waited for elsewhere, not on the caller's thread. */
void Retire(std::unique_ptr<Player> idle) {
    idle->RequestStop();
    std::thread([player = std::move(idle)]() { player->Stop(); }).detach();
}

}  // namespace

void Warm() {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_warm++;
    if (ThePlayer() != nullptr) { return; }
    ThePlayer() = std::make_unique<Player>();
    ThePlayer()->Launch();
}

void Cool() {
    std::unique_ptr<Player> idle;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        if (g_warm > 0) { g_warm--; }
        if (g_warm > 0 || ThePlayer() == nullptr || ThePlayer()->Playing()) { return; }
        idle = std::move(ThePlayer());
    }
    Retire(std::move(idle));
}

uint32_t Start(Options options) {
    if (options.surfaceId == 0 || options.bufferWidth <= 0 || options.bufferHeight <= 0 || !(options.width > 0.0F) ||
        !(options.height > 0.0F) || !(options.source[2] > 0.0F) || !(options.source[3] > 0.0F) || !options.oldPage.Valid()) {
        return 0;
    }
    std::unique_ptr<Player> last;
    uint32_t id = 0;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        std::unique_ptr<Player>& player = ThePlayer();
        if (player != nullptr && player->Playing()) { last = std::move(player); }
        if (player == nullptr) {
            player = std::make_unique<Player>();
            player->Launch();
        }
        player->Play(std::move(options));
        g_playerId = g_playerId == UINT32_MAX ? 1 : g_playerId + 1;
        id = g_playerId;
    }
    if (last != nullptr) { last->Stop(); }
    return id;
}

bool Reveal(uint32_t id, Picture newPage) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (id != g_playerId || ThePlayer() == nullptr || !newPage.Valid()) { return false; }
    ThePlayer()->Reveal(std::move(newPage));
    return true;
}

bool RevealSame(uint32_t id) {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (id != g_playerId || ThePlayer() == nullptr) { return false; }
    ThePlayer()->RevealSame();
    return true;
}

State Current(uint32_t id) {
    std::lock_guard<std::mutex> lock(g_mutex);
    return id != g_playerId || ThePlayer() == nullptr ? State::DONE : ThePlayer()->Current();
}

void Stop(uint32_t id) {
    std::unique_ptr<Player> last;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        if (id == 0 || id != g_playerId || ThePlayer() == nullptr || !ThePlayer()->Playing()) { return; }
        last = std::move(ThePlayer());
    }
    last->Stop();
}

}  // namespace PageSweep
