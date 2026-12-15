/**
 * vnc_rfb_engine.cpp - bounded RFB 3.3/3.7/3.8 client implementation.
 *
 * Supported encodings are bounded ZRLE, Hextile, lossless Tight, Raw,
 * CopyRect, Cursor, DesktopSize and LastRect. Every rectangle, cursor
 * mask, compressed input and decompressed output is checked before use. The
 * engine never calls the shared video decoder.
 */
#include "vnc_rfb_engine.h"
#include "vnc_vencrypt.h"
#include "vnc_engine_lifecycle.h"
#include "vnc_hextile_decoder.h"
#include "vnc_video_settings.h"
#include "vnc_des.h"
#include "vnc_rfb_protocol.h"
#include "vnc_rsa_aes_session.h"
#include "vnc_pixel_rows.h"
#include "vnc_transport_policy.h"

#include "common/network_generation_fence.h"
#include "common/safe_log.h"
#if defined(VNC_DIAGNOSTICS) && VNC_DIAGNOSTICS
#define VNC_DIAGNOSTICS_ENABLED 1
#elif !defined(VNC_DIAGNOSTICS) && (defined(__OHOS__) || defined(__MUSL__))
#define VNC_DIAGNOSTICS_ENABLED 1
#else
#define VNC_DIAGNOSTICS_ENABLED 0
#endif

#if VNC_DIAGNOSTICS_ENABLED
#if defined(__OHOS__) || defined(__MUSL__)
#include <hilog/log.h>
#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0009
#define LOG_TAG "VNC_RFB_ENGINE"
#define VNC_DIAG_INFO(...) OH_LOG_INFO(LOG_APP, __VA_ARGS__)
#define VNC_DIAG_WARN(...) OH_LOG_WARN(LOG_APP, __VA_ARGS__)
#else
#define VNC_DIAG_INFO(...) do { } while (0)
#define VNC_DIAG_WARN(...) do { } while (0)
#endif
#else
#define VNC_DIAG_INFO(...) do { } while (0)
#define VNC_DIAG_WARN(...) do { } while (0)
#endif

#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <limits>
#include <new>
#include <cstdlib>
#include <memory>

#include <openssl/crypto.h>
#include <openssl/rand.h>

namespace {

constexpr size_t kMaxReasonBytes = 64 * 1024;
constexpr size_t kMaxDesktopPixels = 16 * 1024 * 1024;
constexpr size_t kMaxRectanglePixels = 8 * 1024 * 1024;
constexpr size_t kMaxZrleCompressedBytes = 64 * 1024 * 1024;
constexpr size_t kMaxClipboardBytes = 1024 * 1024;
constexpr int kMaxFramebufferEdge = 8192;
constexpr int kMaxSecurityTypes = 64;
constexpr uint32_t kMaxUpdateRectangles = 4096;
std::atomic<uint64_t> flowNonce {0};

uint64_t nowMs() {
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

bool checkedPixelBytes(int width, int height, size_t bytesPerPixel, size_t& bytes) {
    if (width <= 0 || height <= 0 || bytesPerPixel == 0) return false;
    const size_t w = static_cast<size_t>(width);
    const size_t h = static_cast<size_t>(height);
    if (w > std::numeric_limits<size_t>::max() / h) return false;
    const size_t pixels = w * h;
    if (pixels > std::numeric_limits<size_t>::max() / bytesPerPixel) return false;
    bytes = pixels * bytesPerPixel;
    return true;
}

void appendU32(std::vector<uint8_t>& output, uint32_t value) {
    output.push_back(static_cast<uint8_t>((value >> 24) & 0xFF));
    output.push_back(static_cast<uint8_t>((value >> 16) & 0xFF));
    output.push_back(static_cast<uint8_t>((value >> 8) & 0xFF));
    output.push_back(static_cast<uint8_t>(value & 0xFF));
}

void secureClear(std::string& value) {
    if (!value.empty()) {
        volatile char* data = value.data();
        for (size_t index = 0; index < value.size(); ++index) data[index] = '\0';
    }
    value.clear();
}

struct FramebufferRectangle {
    int left, top, right, bottom;
};

bool coversFramebuffer(std::vector<FramebufferRectangle>& rectangles, int width, int height) {
    if (rectangles.empty()) return false;
    const auto whole = [width, height](const FramebufferRectangle& rect) {
        return rect.left == 0 && rect.top == 0 && rect.right == width && rect.bottom == height;
    };
    if (std::any_of(rectangles.begin(), rectangles.end(), whole)) return true;
    if (rectangles.size() == 1) return false;
    std::vector<int> rows {0, height};
    rows.reserve(rectangles.size() * 2 + 2);
    for (const auto& rect : rectangles) {
        rows.push_back(rect.top);
        rows.push_back(rect.bottom);
    }
    std::sort(rows.begin(), rows.end());
    rows.erase(std::unique(rows.begin(), rows.end()), rows.end());
    std::sort(rectangles.begin(), rectangles.end(), [](const auto& left, const auto& right) {
        return left.left < right.left;
    });
    // Coverage only changes at rectangle edges. Check real horizontal spans
    // in each strip, so disjoint rectangles cannot masquerade as a full frame.
    for (const int y : rows) {
        if (y == height) break;
        int covered = 0;
        for (const auto& rect : rectangles) {
            if (rect.left > covered) break;
            if (y >= rect.top && y < rect.bottom) covered = std::max(covered, rect.right);
            if (covered == width) break;
        }
        if (covered != width) return false;
    }
    return true;
}

} // namespace

VncRfbEngine::VncRfbEngine(const ConnectionConfig& config, VideoFrameCallback frameCallback,
                           StateCallback stateCallback, CursorCallback cursorCallback,
                           uint64_t networkGeneration)
    : VncRfbEngine(config, VncEngineCallbacks(std::move(frameCallback),
        std::move(stateCallback), std::move(cursorCallback)), networkGeneration) {}

VncRfbEngine::VncRfbEngine(const ConnectionConfig& config, VncEngineCallbacks callbacks,
                           uint64_t networkGeneration)
    : config_(config), frameCallback_(std::move(callbacks.borrowedVideo)),
      ownedFrameCallback_(std::move(callbacks.ownedRawVideo)), rawScope_(callbacks.rawScope),
      stateCallback_(std::move(callbacks.state)),
      cursorCallback_(std::move(callbacks.cursor)),
      workspaceFrameTarget_(std::move(callbacks.workspaceFrameTarget)),
      networkGeneration_(networkGeneration == 0
          ? remotedesk::net::ProcessNetworkGenerationFence().snapshot().generation
          : networkGeneration),
      updateFlow_(config.vncFrameRateLimit, flowNonce.fetch_add(1, std::memory_order_relaxed) + 1) {
    if (ownedFrameCallback_) rawFrames_ = std::make_unique<VncMedia::RawFrameQueue>(rawScope_);
    transport_.setReadService([this](std::string& error) { return flushPendingPointerMove(error); });
    transport_.setDeadlineProvider([this] { return ioControlDeadline(); });
}

VncRfbEngine::~VncRfbEngine() {
    if ((worker_.joinable() || presenter_.joinable()) && !stopWithin(std::chrono::milliseconds(500))) {
        // A live engine must remain in the explicit deferred owner. Reaching
        // this destructor with an unfinished worker is a lifecycle contract
        // violation; aborting is fail-closed and bounded, whereas stop()
        // would hide an unbounded join and risk reclaiming callback state.
        std::abort();
    }
}

int VncRfbEngine::start() {
    if (worker_.joinable() || presenter_.joinable()) return -16;
    stopRequested_.store(false, std::memory_order_release);
    if (!startPresentation()) return -12;
    lastFramebufferRequestAtMs_.store(0, std::memory_order_release);
    // Publish CONNECTING before creating the worker.  The ArkTS session
    // waiter polls getConnectionState immediately after NAPI connect returns;
    // exposing the default DISCONNECTED state during this scheduling window
    // makes it tear down a healthy VNC attempt before TCP can begin.
    state_.store(ConnectionState::CONNECTING, std::memory_order_release);
    {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        workerDone_ = false;
    }
    try {
        worker_ = std::thread(&VncRfbEngine::run, this);
    } catch (const std::exception&) {
        {
            std::lock_guard<std::mutex> lock(workerStateMutex_);
            workerDone_ = true;
        }
        workerStateCv_.notify_all();
        requestStop();
        clearSensitiveConfig();
        releaseCallbacks();
        return -12;
    }
    return 0;
}

void VncRfbEngine::requestStop() {
    const bool wasRequested = stopRequested_.exchange(true, std::memory_order_acq_rel);
    if (rawFrames_) rawFrames_->stop();
    {
        std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
        pendingMonitor_.store(-1, std::memory_order_release);
        monitorSwitchInputBlocked_.store(false, std::memory_order_release);
        monitorSwitchFencePhase_.store(0, std::memory_order_release);
        monitorSwitchDeadlineMs_.store(0, std::memory_order_release);
        monitorPresentationFence_ = 0;
        refreshPresentationFence_ = 0;
        monitorSwitchLastResult_ = "disconnected";
    }
#if defined(RDP_NATIVE_CALLBACK_TESTING)
    if (!wasRequested) {
        std::function<void()> observer;
        {
            std::lock_guard<std::mutex> lock(callbackMutex_);
            observer = stopObserver_;
        }
        if (observer) observer();
    }
#else
    (void)wasRequested;
#endif
    // The worker owns SSL/socket teardown. Transport I/O observes the shared
    // stop token and returns through its bounded poll loop, so this method
    // never frees an SSL object concurrently with SSL_connect/read/write.
}

bool VncRfbEngine::isWorkerThread() const {
    std::lock_guard<std::mutex> lock(workerStateMutex_);
    const auto current = std::this_thread::get_id();
    return current == workerId_ || current == presenterId_;
}

void VncRfbEngine::deferStopAndJoin(std::unique_ptr<VncRfbEngine> engine) {
    if (!engine) return;
    deferStopAndJoin(std::shared_ptr<VncRfbEngine>(std::move(engine)));
}

void VncRfbEngine::deferStopAndJoin(std::shared_ptr<VncRfbEngine> engine) {
    VncEngineLifecycle::deferStopAndJoin(std::move(engine));
}
bool VncRfbEngine::drainDeferredJoinsWithin(std::chrono::milliseconds timeout) {
    return VncEngineLifecycle::drainDeferredJoinsWithin(timeout);
}
bool VncRfbEngine::shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout) {
    return VncEngineLifecycle::shutdownDeferredJoinsWithin(timeout);
}
std::size_t VncRfbEngine::deferredJoinRemaining() {
    return VncEngineLifecycle::deferredJoinRemaining();
}

void VncRfbEngine::stop() {
    requestStop();
    if (isWorkerThread()) {
        // The owning adapter transfers its shared engine to the reaper.
        setState(ConnectionState::DISCONNECTED, "[S-VNC-DISCONNECTED]");
        return;
    }
    if (stopWithin(std::chrono::milliseconds(500))) {
        return;
    }
    // A public stop must never wait beyond its fixed budget. Production
    // engines are shared-owned by VncAdapter; keep the complete engine and
    // its callback state in the same app-scope reaper until the done fence.
    try {
        auto retained = shared_from_this();
        deferStopAndJoin(std::move(retained));
    } catch (const std::bad_weak_ptr&) {
        // A stack/unique test engine cannot be safely retained after this
        // call. Fail closed rather than destroying a live worker or blocking
        // in a default destructor.
        std::abort();
    }
}

bool VncRfbEngine::stopWithin(std::chrono::milliseconds timeout) {
    requestStop();
    if (isWorkerThread()) {
        setState(ConnectionState::DISCONNECTED, "[S-VNC-DISCONNECTED]");
        return false;
    }
    if (!worker_.joinable() && !presenter_.joinable()) {
        clearSensitiveConfig();
        setState(ConnectionState::DISCONNECTED, "[S-VNC-DISCONNECTED]");
        releaseCallbacks();
        return true;
    }
    std::unique_lock<std::mutex> lock(workerStateMutex_);
    if (!workerStateCv_.wait_for(lock, timeout, [this]() { return workerDone_ && presenterDone_; })) {
        return false;
    }
    lock.unlock();
    if (worker_.joinable() && worker_.get_id() != std::this_thread::get_id()) {
        worker_.join();
    }
    if (presenter_.joinable()) presenter_.join();
    clearSensitiveConfig();
    setState(ConnectionState::DISCONNECTED, "[S-VNC-DISCONNECTED]");
    releaseCallbacks();
    return true;
}

void VncRfbEngine::waitForWorkerDone() {
    std::unique_lock<std::mutex> lock(workerStateMutex_);
    workerStateCv_.wait(lock, [this]() { return workerDone_ && presenterDone_; });
}

void VncRfbEngine::joinAfterWorkerDone() {
    if (isWorkerThread()) {
        return;
    }
    {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        if (!workerDone_ || !presenterDone_) {
            return;
        }
    }
    if (worker_.joinable()) worker_.join();
    if (presenter_.joinable()) presenter_.join();
    releaseCallbacks();
}

bool VncRfbEngine::workerDoneForDeferredJoin() const {
    std::lock_guard<std::mutex> lock(workerStateMutex_);
    return workerDone_ && presenterDone_;
}

ConnectionState VncRfbEngine::state() const {
    return state_.load(std::memory_order_acquire);
}

std::string VncRfbEngine::lastStateMessage() const {
    std::lock_guard<std::mutex> lock(stateMessageMutex_);
    return lastStateMessage_;
}

bool VncRfbEngine::keepsLocalCursorDuringBootstrap() const {
    return keepLocalCursorDuringBootstrap_.load(std::memory_order_acquire);
}

void VncRfbEngine::run() {
    {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        workerId_ = std::this_thread::get_id();
    }
    struct WorkerDone {
        VncRfbEngine* engine;
        ~WorkerDone() {
            {
                std::lock_guard<std::mutex> lock(engine->workerStateMutex_);
                engine->workerDone_ = true;
                engine->workerId_ = {};
            }
            engine->workerStateCv_.notify_all();
        }
    } workerDone {this};
    struct CallbackRelease {
        VncRfbEngine* engine;
        ~CallbackRelease() { engine->releaseCallbacks(); }
    } callbackRelease {this};
    setState(ConnectionState::CONNECTING, "[S-VNC-CONNECTING]");
    std::string error;
    if (networkGenerationInvalidated()) {
        setState(ConnectionState::RECONNECTING, "[S-VNC-NETWORK-CHANGED]");
        clearSensitiveConfig();
        return;
    }
    if (!VncVideoSettings::validate(config_, error)) {
        setState(ConnectionState::ERROR, error);
        clearSensitiveConfig();
        return;
    }
    // secure_only ("仅加密") without TLS is allowed: negotiateSecurity then accepts only RSA-AES types
    // that encrypt the session (5/129), whose server key must be trusted before any credential is sent.
    if (config_.vncSecurityPolicy.empty()) config_.vncSecurityPolicy = "secure_only";
    if (!vncNativeTransportIsAvailable(config_.vncTransport)) {
        setState(ConnectionState::ERROR, "[E-VNC-GATEWAY-CONTRACT]");
        clearSensitiveConfig();
        return;
    }
    // ioTimeoutMs_ limits a stalled read and stays independent of the first-frame setting: that setting
    // only decides when to tell the user the picture is late, and may be as low as one second.
    idleTimeoutMs_ = 5000;

    VncTransportConfig transportConfig;
    transportConfig.transport = config_.vncTransport;
    transportConfig.host = config_.host;
    transportConfig.port = config_.port;
    transportConfig.serverName = config_.vncServerName;
    transportConfig.tls = config_.vncTls;
    transportConfig.allowRfbTlsUpgrade = true;
    transportConfig.connectTimeoutMs = config_.vncConnectTimeoutMs;
    transportConfig.websocketPath = config_.vncGatewayPath.empty() ? "/vnc" : config_.vncGatewayPath;
    transportConfig.repeaterMode = config_.vncRepeaterMode;
    transportConfig.repeaterTarget = config_.vncRepeaterTarget;
    transportConfig.expectedCertificateFingerprintSha256 =
        config_.vncExpectedCertificateFingerprintSha256;
    transportConfig.cancelled = std::shared_ptr<std::atomic_bool>(
        &stopRequested_, [](std::atomic_bool*) {});
    transportConfig.networkGeneration = networkGeneration_;
    if (config_.vncTransport == "ultravnc_repeater") {
        if (!config_.vncGatewayHost.empty()) transportConfig.host = config_.vncGatewayHost;
        if (config_.vncGatewayPort > 0) transportConfig.port = config_.vncGatewayPort;
    }
    if (transportConfig.serverName.empty() &&
        !vncNormalizeCertificateEndpoint(
            transportConfig.host, transportConfig.port,
            transportConfig.serverName)) {
        setState(ConnectionState::ERROR, "[E-VNC-ENDPOINT-INVALID]");
        clearSensitiveConfig();
        return;
    }
    setPhase(VncHandshakePhase::TcpConnect);
    if (!transport_.connect(transportConfig, error)) {
        if (transportConfig.tls &&
            (error.find("E-VNC-CERT-TLS") != std::string::npos ||
             error.find("SSL") != std::string::npos)) {
            setPhase(VncHandshakePhase::Tls);
        }
        if (isTimeout(error) && error.find("E-VNC-PHASE-") == std::string::npos) {
            error = phaseTimeoutCode() + " " + error;
        }
        if (stopRequested_.load(std::memory_order_acquire)) {
            setState(ConnectionState::DISCONNECTED, "[S-VNC-CANCELLED]");
        } else if (networkGenerationInvalidated()) {
            setState(ConnectionState::RECONNECTING, "[S-VNC-NETWORK-CHANGED]");
        } else {
            setState(ConnectionState::ERROR, "[E-VNC-TRANSPORT] " + error);
        }
        clearSensitiveConfig();
        return;
    }
    if (!handshake(error, &transportConfig)) {
        if (isTimeout(error) && error.find("E-VNC-PHASE-") == std::string::npos) {
            error = phaseTimeoutCode() + " " + error;
        }
        transport_.close();
        if (stopRequested_.load(std::memory_order_acquire)) {
            setState(ConnectionState::DISCONNECTED, "[S-VNC-CANCELLED]");
        } else if (networkGenerationInvalidated()) {
            setState(ConnectionState::RECONNECTING, "[S-VNC-NETWORK-CHANGED]");
        } else {
            setState(ConnectionState::ERROR, "[E-VNC-RFB-HANDSHAKE] " + error);
        }
        clearSensitiveConfig();
        return;
    }
    VNC_DIAG_INFO(
                "[VNC-DIAG] handshake complete rfb=3.%{public}03d apple=%{public}d security=%{public}d framebuffer=%{public}dx%{public}d firstTimeoutMs=%{public}d ioTimeoutMs=%{public}d",
                negotiatedMinor_, appleRfb889_ ? 1 : 0,
                selectedSecurityType_.load(std::memory_order_relaxed),
                framebufferWidth_, framebufferHeight_,
                config_.vncFirstFrameTimeoutMs, ioTimeoutMs_);
    // The password is only needed for VNC authentication.  Do not retain it
    // for the lifetime of an otherwise long-lived framebuffer session.
    secureClear(config_.password);
    setPhase(VncHandshakePhase::FirstUpdate);
    setState(ConnectionState::CONNECTED, "[S-VNC-CONNECTED]");
    orderedInputFault_.store(false);
    const bool ordinary = !readWorkspaceFrameTarget();
    if (ordinary && !sendFramebufferUpdateRequest(false, error)) {
        if (networkGenerationInvalidated()) {
            setState(ConnectionState::RECONNECTING, "[S-VNC-NETWORK-CHANGED]");
        } else {
            setState(ConnectionState::ERROR, "[E-VNC-FIRST-FRAME] " + error);
        }
        transport_.close();
        clearSensitiveConfig();
        return;
    }
    if (ordinary) {
        VNC_DIAG_INFO("[VNC-DIAG] initial framebuffer update request sent incremental=0 bytes=10");
    }
    if (!receiveLoop(error) && !stopRequested_.load(std::memory_order_acquire) &&
        !networkGenerationInvalidated()) {
        setState(ConnectionState::ERROR, "[E-VNC-SESSION-END] " + error);
    }
    transport_.close();
    if (stopRequested_.load(std::memory_order_acquire)) {
        setState(ConnectionState::DISCONNECTED, "[S-VNC-CANCELLED]");
    } else if (networkGenerationInvalidated()) {
        setState(ConnectionState::RECONNECTING, "[S-VNC-NETWORK-CHANGED]");
    } else if (state() != ConnectionState::ERROR) {
        setState(ConnectionState::DISCONNECTED, "[S-VNC-SERVER-DISCONNECTED]");
    }
    clearSensitiveConfig();
}

bool VncRfbEngine::networkGenerationInvalidated() const {
    return networkGeneration_ == 0 ||
        remotedesk::net::ProcessNetworkGenerationFence().shouldCancel(
            remotedesk::net::NetworkGenerationSnapshot {
                networkGeneration_, true});
}

void VncRfbEngine::releaseCallbacks() {
    if (rawFrames_) rawFrames_->stop();
    std::lock_guard<std::mutex> lock(callbackMutex_);
    frameCallback_ = nullptr;
    ownedFrameCallback_ = nullptr;
    stateCallback_ = nullptr;
    cursorCallback_ = nullptr;
#if defined(RDP_NATIVE_CALLBACK_TESTING)
    stopObserver_ = nullptr;
#endif
}

bool VncRfbEngine::handshake(std::string& error, const VncTransportConfig* transportConfig) {
    return negotiateVersion(error) && negotiateSecurity(error, transportConfig) && sendClientInit(error) &&
        initializeServer(error) &&
        sendPixelFormatAndEncodings(error);
}

bool VncRfbEngine::negotiateVersion(std::string& error) {
    setPhase(VncHandshakePhase::Banner);
    std::array<uint8_t, 12> serverVersion = {0};
    if (!readBytes(serverVersion.data(), serverVersion.size(), config_.vncAuthTimeoutMs, error)) {
        return false;
    }
    const std::string version(reinterpret_cast<const char*>(serverVersion.data()), serverVersion.size());
    // RealVNC Server 5+ announces "RFB 005.000" (RFB 4 for its own viewer
    // only) and still serves RFB 3.8 to a client that answers 3.8.
    const bool realVncMajor = version.compare(4, 3, "004") == 0 || version.compare(4, 3, "005") == 0;
    if (version.compare(0, 4, "RFB ") != 0 || (version.compare(4, 3, "003") != 0 && !realVncMajor) ||
        version[7] != '.' || version[11] != '\n') {
        error = "server banner is not an RFB version";
        return false;
    }
    for (size_t index = 8; index < 11; ++index) {
        if (!std::isdigit(static_cast<unsigned char>(version[index]))) {
            error = "server RFB version is malformed";
            return false;
        }
    }
    int minor = 0;
    try {
        minor = std::stoi(version.substr(8, 3));
    } catch (...) {
        error = "server RFB version is malformed";
        return false;
    }
    if (realVncMajor) minor = 8;
    if (minor < 3) {
        error = "RFB versions older than 3.3 are not supported";
        return false;
    }
    negotiatedMinor_ = VncRfbProtocol::normalizeRfbMinor(minor);
    negotiated33_ = negotiatedMinor_ == 3;
    // macOS Screen Sharing (RFB 3.889) is driven as RFB 3.8 so the client can
    // choose VNC password or Apple Remote Desktop authentication; it keeps the
    // Mac-specific local-cursor bootstrap and RGB565 floor.
    appleRfb889_ = VncRfbProtocol::isAppleRfbMinor(minor);
    keepLocalCursorDuringBootstrap_.store(
        VncRfbProtocol::keepsLocalCursorDuringBootstrap(negotiatedMinor_) || appleRfb889_,
        std::memory_order_release);
    VNC_DIAG_INFO("[VNC-DIAG] server banner minor=%{public}d negotiated=%{public}d apple=%{public}d",
                  minor, negotiatedMinor_, appleRfb889_ ? 1 : 0);
    char response[13] = {0};
    std::snprintf(response, sizeof(response), "RFB 003.%03d\n", negotiatedMinor_);
    return writeBytes(reinterpret_cast<const uint8_t*>(response), 12, error);
}

bool VncRfbEngine::negotiateSecurity(std::string& error, const VncTransportConfig* transportConfig) {
    setPhase(VncHandshakePhase::SecurityTypes);
    std::vector<uint8_t> offered;
    if (negotiated33_) {
        uint32_t type = 0;
        if (!readU32(type, config_.vncAuthTimeoutMs, error)) return false;
        if (type == 0) {
            std::string reason;
            readReason(reason, error);
            error = reason.empty() ? "VNC server rejected the connection" : reason;
            return false;
        }
        if (type > 255) {
            error = "RFB 3.3 security type is outside the supported range";
            return false;
        }
        offered.push_back(static_cast<uint8_t>(type));
    } else {
        uint8_t count = 0;
        if (!readU8(count, config_.vncAuthTimeoutMs, error)) return false;
        if (count > kMaxSecurityTypes) {
            error = "VNC server offered too many security types";
            return false;
        }
        offered.resize(count);
        if (count > 0 && !readBytes(offered.data(), offered.size(), config_.vncAuthTimeoutMs, error)) return false;
        if (count == 0) {
            std::string reason;
            if (!readReason(reason, error)) return false;
            error = reason.empty() ? "VNC server offered no security type" : reason;
            return false;
        }
    }
    if (transport_.requiresTlsUpgrade()) {
        if (!config_.vncExpectedRsaAesKeyFingerprintSha256.empty()) {
            error = "E-VNC-RA2-DOWNGRADE: VeNCrypt does not replace the pinned RSA-AES key";
            return false;
        }
        if (transportConfig == nullptr || negotiatedMinor_ != 8 ||
            std::find(offered.begin(), offered.end(), VncVeNCrypt::kSecurityType) == offered.end()) {
            error = "VNC endpoint does not offer VeNCrypt [E-VNC-VENCRYPT-REQUIRED]";
            return false;
        }
        return authenticateVeNCrypt(*transportConfig, error);
    }
    const bool allowNone = config_.vncTls || config_.vncSecurityPolicy != "secure_only";
    const bool hasPassword = !config_.password.empty();
    const bool hasUsername =
        config_.username.find_first_not_of(" \t\r\n") != std::string::npos;
    const bool offersPassword = std::find(offered.begin(), offered.end(),
        VncRfbProtocol::kSecurityTypeVncAuth) != offered.end();
    const bool offersArd = std::find(offered.begin(), offered.end(),
        VncRfbProtocol::kSecurityTypeAppleRemoteDesktop) != offered.end();
    const bool offersRa2 = std::any_of(offered.begin(), offered.end(), VncRsaAes::isImplementedType);
    const bool offersRealVnc = std::any_of(offered.begin(), offered.end(),
                                           VncRfbProtocol::isRealVncSecurityType);
    // A pinned RSA-AES key means this host spoke RA2 before. The security list
    // is plaintext (outside the optional TLS wrapper), so an attacker could
    // strip 5/6/129/130 to force VNC Authentication or None; refuse instead.
    const bool rsaAesPinned = !config_.vncExpectedRsaAesKeyFingerprintSha256.empty();
    // "仅加密" without TLS: the only acceptable protection is an RSA-AES type that encrypts the whole
    // session. VNC Authentication (2), None, ARD and RA2ne (6/130, plaintext after auth) are refused.
    const bool encryptionRequired = VncRfbProtocol::securityPolicyRequiresRsaAesSession(
        config_.vncSecurityPolicy, config_.vncTls);
    const bool offersEncryptingRa2 = std::any_of(offered.begin(), offered.end(), [](uint8_t type) {
        return VncRsaAes::isImplementedType(type) && VncRsaAes::encryptsSession(type);
    });
    uint8_t selected = 0;
    if (negotiated33_) {
        // RFB 3.3: the server chooses; only None and VNC Authentication exist.
        const uint8_t type = offered.front();
        if (type == VncRfbProtocol::kSecurityTypeVncAuth && hasPassword) selected = type;
        else if (type == VncRfbProtocol::kSecurityTypeNone && allowNone) selected = type;
    } else {
        selected = VncRfbProtocol::selectSecurityType(offered, hasUsername, hasPassword, allowNone);
    }
    // Something weaker than RSA-AES would have been chosen: a downgrade, not "unsupported".
    const bool pinnedDowngrade = rsaAesPinned && selected != 0 && !VncRsaAes::isImplementedType(selected);
    if ((rsaAesPinned || encryptionRequired) && !negotiated33_) {
        std::vector<uint8_t> candidates = offered;
        if (encryptionRequired) {
            candidates.erase(std::remove_if(candidates.begin(), candidates.end(), [](uint8_t type) {
                return !VncRsaAes::encryptsSession(type);
            }), candidates.end());
        }
        selected = VncRfbProtocol::selectSecurityType(candidates, hasUsername, hasPassword, allowNone, true);
    }
    // RFB 3.3 has no RSA-AES at all.
    if (encryptionRequired && negotiated33_) selected = 0;
    if (pinnedDowngrade && !VncRsaAes::isImplementedType(selected)) selected = 0;
    const std::string typeList = VncRfbProtocol::securityTypeList(offered);
    uint64_t offeredPacked = 0;
    for (size_t i = 0; i < offered.size() && i < sizeof(offeredPacked); ++i) {
        offeredPacked |= static_cast<uint64_t>(offered[i]) << (i * 8);
    }
    diagSecurityTypesOffered_.store(offeredPacked, std::memory_order_relaxed);
    VNC_DIAG_INFO("[VNC-DIAG] security types offered=%{public}s selected=%{public}d username=%{public}d password=%{public}d",
                  typeList.c_str(), static_cast<int>(selected), hasUsername ? 1 : 0,
                  hasPassword ? 1 : 0);
    if (selected == 0 && pinnedDowngrade) {
        error = "E-VNC-RA2-DOWNGRADE types=" + typeList +
                ": this host's RSA-AES key is pinned but the server no longer offers RSA-AES";
        return false;
    }
    if (selected == 0 && encryptionRequired && (negotiated33_ || !offersEncryptingRa2)) {
        // ra2ne_only: the server speaks RSA-AES, but only the non-encrypting RA2ne (6/130) variants.
        error = "E-VNC-ENCRYPTION-REQUIRED types=" + typeList + (offersRa2 ? " ra2ne_only=1" : "") +
                ": the security policy needs TLS or a session-encrypting RSA-AES type";
        return false;
    }
    if (selected == 0) {
        if (!hasPassword && (offersPassword || offersRa2 || (offersArd && hasUsername))) {
            error = "VNC password is required or the security policy rejected None "
                    "[E-VNC-AUTH-MISSING types=" + typeList + "]";
        } else if (offersRealVnc) {
            // Only RealVNC schemes this client cannot speak (RA2r 13/133,
            // SSPI, RA4 ...): RealVNC Server needs Authentication = VNC
            // password and Encryption = Prefer off (or Prefer on / Always on).
            error = "E-VNC-RA2-UNSUPPORTED types=" + typeList +
                    ": RealVNC Server offered no security type this client supports";
        } else {
            error = "E-VNC-AUTH-UNSUPPORTED types=" + typeList +
                    (offersArd && !hasUsername ? " ard_username_missing=1" : "") +
                    ": VNC server offered no supported security type";
        }
        return false;
    }
    selectedSecurityType_.store(selected, std::memory_order_relaxed);
    // RFB 3.3 sends exactly one 32-bit security type and has no client
    // security-selection write-back.  RFB 3.7/3.8 instead sends a one-byte
    // list count and requires the selected one-byte type.
    if (!negotiated33_ && !writeBytes(&selected, 1, error)) {
        return false;
    }
    setPhase(VncHandshakePhase::Auth);
    if (selected == VncRfbProtocol::kSecurityTypeVncAuth && !authenticateVncPassword(error)) return false;
    if (selected == VncRfbProtocol::kSecurityTypeAppleRemoteDesktop &&
        !authenticateAppleRemoteDesktop(error)) return false;
    if (VncRsaAes::isImplementedType(selected) && !authenticateRsaAes(selected, error)) return false;
    return readSecurityResult(selected, error);
}

bool VncRfbEngine::authenticateVeNCrypt(const VncTransportConfig& transportConfig, std::string& error) {
    const auto read = [&](uint8_t* bytes, size_t size, std::string& detail) {
        return readBytes(bytes, size, config_.vncAuthTimeoutMs, detail);
    };
    const auto write = [&](const uint8_t* bytes, size_t size, std::string& detail) {
        return writeBytes(bytes, size, detail);
    };
    const bool hasUsername = config_.username.find_first_not_of(" \t\r\n") != std::string::npos;
    const auto credentials = config_.password.empty() ? VncVeNCrypt::Credentials::None :
        hasUsername ? VncVeNCrypt::Credentials::UsernameAndPassword : VncVeNCrypt::Credentials::Password;
    uint32_t subtype = 0;
    selectedSecurityType_.store(VncVeNCrypt::kSecurityType, std::memory_order_relaxed);
    if (!write(&VncVeNCrypt::kSecurityType, 1, error) ||
        !VncVeNCrypt::Negotiate(read, write, credentials, subtype, error)) return false;
    setPhase(VncHandshakePhase::Tls);
    if (!transport_.upgradeToTls(transportConfig, error)) return false;

    setPhase(VncHandshakePhase::Auth);
    if (subtype == VncVeNCrypt::kX509Vnc && !authenticateVncPassword(error)) return false;
    if (subtype == VncVeNCrypt::kX509Plain) {
        constexpr size_t kMaxCredentialBytes = 4096;
        if (config_.username.size() > kMaxCredentialBytes || config_.password.size() > kMaxCredentialBytes) {
            error = "VeNCrypt credentials exceed the safe limit [E-VNC-AUTH-MISSING]";
            return false;
        }
        std::vector<uint8_t> message;
        message.reserve(8 + config_.username.size() + config_.password.size());
        appendU32(message, static_cast<uint32_t>(config_.username.size()));
        appendU32(message, static_cast<uint32_t>(config_.password.size()));
        message.insert(message.end(), config_.username.begin(), config_.username.end());
        message.insert(message.end(), config_.password.begin(), config_.password.end());
        const bool sent = write(message.data(), message.size(), error);
        OPENSSL_cleanse(message.data(), message.size());
        if (!sent) return false;
    }
    return readSecurityResult(VncVeNCrypt::kSecurityType, error);
}

bool VncRfbEngine::readSecurityResult(uint8_t selected, std::string& error) {
    if (!VncRfbProtocol::securityResultExpected(negotiatedMinor_, selected)) {
        return true;
    }
    setPhase(VncHandshakePhase::SecurityResult);
    uint32_t result = 0;
    if (!readU32(result, config_.vncAuthTimeoutMs, error)) return false;
    if (result != 0) {
        std::string reason;
        std::string reasonError;
        // Only RFB 3.8 carries a failure reason; 3.7 servers close instead.
        if (negotiatedMinor_ == 8) readReason(reason, reasonError);
        if (reason.size() > 256) reason.resize(256);
        error = "VNC security authentication failed [E-VNC-AUTH-FAILED type=" +
            std::to_string(static_cast<int>(selected)) + "]" +
            (reason.empty() ? std::string() : " reason=" + reason);
        return false;
    }
    return true;
}

bool VncRfbEngine::authenticateAppleRemoteDesktop(std::string& error) {
    uint16_t generator = 0;
    uint16_t keyLength = 0;
    if (!readU16(generator, config_.vncAuthTimeoutMs, error) ||
        !readU16(keyLength, config_.vncAuthTimeoutMs, error)) return false;
    if (keyLength == 0 || keyLength > VncRfbProtocol::kArdMaxKeyBytes) {
        error = "E-VNC-AUTH-ARD-PARAMS: Apple Remote Desktop key length is outside the safe limit";
        return false;
    }
    std::vector<uint8_t> prime(keyLength);
    std::vector<uint8_t> serverKey(keyLength);
    if (!readBytes(prime.data(), prime.size(), config_.vncAuthTimeoutMs, error) ||
        !readBytes(serverKey.data(), serverKey.size(), config_.vncAuthTimeoutMs, error)) {
        return false;
    }
    std::string username = config_.username;
    const size_t first = username.find_first_not_of(" \t\r\n");
    const size_t last = username.find_last_not_of(" \t\r\n");
    username = first == std::string::npos ? std::string() : username.substr(first, last - first + 1);
    std::vector<uint8_t> response;
    std::string cryptoError;
    if (!VncRfbProtocol::buildArdAuthResponse(generator, prime.data(), serverKey.data(),
                                              keyLength, username, config_.password,
                                              response, cryptoError)) {
        error = "E-VNC-AUTH-ARD-PARAMS: " + cryptoError;
        return false;
    }
    const bool written = writeBytes(response.data(), response.size(), error);
    OPENSSL_cleanse(response.data(), response.size());
    return written;
}

// RSA-AES (rfbproto "RSA-AES Security Type"): server key -> trust check ->
// client key -> encrypted randoms -> AES-EAX layer -> hashes -> subtype ->
// credentials. Nothing secret is sent before the server key is trusted.
bool VncRfbEngine::authenticateRsaAes(uint8_t type, std::string& error) {
    const int timeoutMs = config_.vncAuthTimeoutMs;
    VncRsaAes::PublicKey serverKey;
    if (!readU32(serverKey.bits, timeoutMs, error)) return false;
    if (!VncRsaAes::keyBitsAcceptable(serverKey.bits)) {
        error = "E-VNC-RA2-KEY-INVALID bits=" + std::to_string(serverKey.bits) +
                ": server RSA key length is outside 1024..8192 bits";
        return false;
    }
    const size_t serverField = VncRsaAes::keyFieldBytes(serverKey.bits);
    serverKey.modulus.resize(serverField);
    serverKey.exponent.resize(serverField);
    if (!readBytes(serverKey.modulus.data(), serverField, timeoutMs, error) ||
        !readBytes(serverKey.exponent.data(), serverField, timeoutMs, error)) return false;
    std::string fingerprint;
    if (!VncRsaAes::publicKeyFingerprintSha256(serverKey, fingerprint, error)) return false;
    VNC_DIAG_INFO("[VNC-DIAG] rsa-aes type=%{public}d server key bits=%{public}u fingerprint=%{public}s...",
                  static_cast<int>(type), serverKey.bits, fingerprint.substr(0, 8).c_str());
    const std::string pinSuffix = ";VNC_RA2_KEY_BITS:" + std::to_string(serverKey.bits);
    if (config_.vncExpectedRsaAesKeyFingerprintSha256.empty()) {
        error = "E-VNC-RA2-TRUST-REQUIRED;VNC_RA2_TRUST_REQUIRED:" + fingerprint + pinSuffix;
        return false;
    }
    std::string expected;
    if (!VncRsaAes::normalizeFingerprint(config_.vncExpectedRsaAesKeyFingerprintSha256, expected)) {
        error = "E-VNC-RA2-INVALID-PIN";
        return false;
    }
    if (CRYPTO_memcmp(expected.data(), fingerprint.data(), expected.size()) != 0) {
        error = "E-VNC-RA2-KEY-CHANGED;VNC_RA2_KEY_CHANGED:" + fingerprint + pinSuffix;
        return false;
    }

    VncRsaAes::KeyPair clientKey;
    if (!clientKey.generate(VncRsaAes::kClientKeyBits, error)) return false;
    const std::vector<uint8_t> clientWire = clientKey.publicKey().wire();
    if (!writeBytes(clientWire.data(), clientWire.size(), error)) return false;

    uint16_t length = 0;
    if (!readU16(length, timeoutMs, error)) return false;
    if (length != VncRsaAes::keyFieldBytes(clientKey.publicKey().bits)) {
        error = "E-VNC-RA2-HANDSHAKE: server random has the wrong length";
        return false;
    }
    std::vector<uint8_t> encryptedServerRandom(length);
    if (!readBytes(encryptedServerRandom.data(), length, timeoutMs, error)) return false;
    const size_t randomBytes = VncRsaAes::randomBytes(type);
    std::vector<uint8_t> serverRandom;
    std::vector<uint8_t> clientRandom(randomBytes);
    struct WipeRandoms {
        std::vector<uint8_t>& a;
        std::vector<uint8_t>& b;
        ~WipeRandoms() { OPENSSL_cleanse(a.data(), a.size()); OPENSSL_cleanse(b.data(), b.size()); }
    } wipeRandoms {serverRandom, clientRandom};
    if (!clientKey.decryptRandom(encryptedServerRandom.data(), encryptedServerRandom.size(),
                                 randomBytes, serverRandom, error)) return false;
    if (RAND_bytes(clientRandom.data(), static_cast<int>(clientRandom.size())) != 1) {
        error = "E-VNC-RA2-HANDSHAKE: random generation failed";
        return false;
    }
    std::vector<uint8_t> encryptedClientRandom;
    if (!VncRsaAes::encryptRandom(serverKey, clientRandom.data(), clientRandom.size(),
                                  encryptedClientRandom, error)) return false;
    std::vector<uint8_t> randomMessage = {static_cast<uint8_t>(encryptedClientRandom.size() >> 8),
                                          static_cast<uint8_t>(encryptedClientRandom.size())};
    randomMessage.insert(randomMessage.end(), encryptedClientRandom.begin(), encryptedClientRandom.end());
    if (!writeBytes(randomMessage.data(), randomMessage.size(), error)) return false;

    VncRsaAes::SessionKeys keys;
    auto channel = std::make_unique<VncRsaAes::Channel>();
    if (!VncRsaAes::deriveSessionKeys(type, serverRandom.data(), clientRandom.data(), keys, error) ||
        !channel->init(keys, error)) return false;
    transport_.setStreamCipher(std::move(channel));

    std::vector<uint8_t> expectedServerHash;
    std::vector<uint8_t> clientHash;
    if (!VncRsaAes::keyHash(type, serverKey, clientKey.publicKey(), expectedServerHash, error) ||
        !VncRsaAes::keyHash(type, clientKey.publicKey(), serverKey, clientHash, error)) return false;
    std::vector<uint8_t> serverHash(expectedServerHash.size());
    if (!readBytes(serverHash.data(), serverHash.size(), timeoutMs, error)) return false;
    if (CRYPTO_memcmp(serverHash.data(), expectedServerHash.data(), serverHash.size()) != 0) {
        error = "E-VNC-RA2-HASH-MISMATCH: RSA-AES key confirmation failed";
        return false;
    }
    if (!writeBytes(clientHash.data(), clientHash.size(), error)) return false;

    uint8_t subtype = 0;
    if (!readU8(subtype, timeoutMs, error)) return false;
    std::string username = config_.username;
    const size_t first = username.find_first_not_of(" \t\r\n");
    const size_t last = username.find_last_not_of(" \t\r\n");
    username = first == std::string::npos ? std::string() : username.substr(first, last - first + 1);
    VNC_DIAG_INFO("[VNC-DIAG] rsa-aes subtype=%{public}d username=%{public}d",
                  static_cast<int>(subtype), username.empty() ? 0 : 1);
    if (subtype == VncRsaAes::kSubtypeUserPass && username.empty()) {
        error = "E-VNC-RA2-USERNAME-REQUIRED: the server asks for a username and password";
        return false;
    }
    std::vector<uint8_t> credentials;
    const bool built = VncRsaAes::buildCredentials(subtype, username, config_.password, credentials, error);
    const bool written = built && writeBytes(credentials.data(), credentials.size(), error);
    if (!credentials.empty()) OPENSSL_cleanse(credentials.data(), credentials.size());
    if (!written) return false;
    // RA2ne: only the handshake is encrypted; SecurityResult is plaintext.
    if (!VncRsaAes::encryptsSession(type) && !transport_.clearStreamCipher(error)) return false;
    return true;
}

bool VncRfbEngine::authenticateVncPassword(std::string& error) {
    std::array<uint8_t, 16> challenge = {0};
    if (!readBytes(challenge.data(), challenge.size(), config_.vncAuthTimeoutMs, error)) return false;
    uint8_t key[8] = {0};
    for (size_t index = 0; index < std::min<size_t>(8, config_.password.size()); ++index) {
        key[index] = reverseBits(static_cast<uint8_t>(config_.password[index]));
    }
    std::array<uint8_t, 16> response = {0};
    for (size_t offset = 0; offset < challenge.size(); offset += 8) {
        vncDesEncryptBlock(key, challenge.data() + offset, response.data() + offset);
    }
    return writeBytes(response.data(), response.size(), error);
}

bool VncRfbEngine::sendClientInit(std::string& error) {
    const uint8_t sharedFlag = VncRfbProtocol::clientInitSharedFlag();
    return writeBytes(&sharedFlag, sizeof(sharedFlag), error);
}

bool VncRfbEngine::initializeServer(std::string& error) {
    setPhase(VncHandshakePhase::ServerInit);
    uint16_t width = 0;
    uint16_t height = 0;
    if (!readU16(width, config_.vncFirstFrameTimeoutMs, error) ||
        !readU16(height, config_.vncFirstFrameTimeoutMs, error)) return false;
    if (width == 0 || height == 0 || width > kMaxFramebufferEdge || height > kMaxFramebufferEdge) {
        error = "VNC desktop size is outside the safe limit";
        return false;
    }
    serverInitWidth_.store(width, std::memory_order_relaxed);
    serverInitHeight_.store(height, std::memory_order_relaxed);
    std::array<uint8_t, 16> pixelFormat = {0};
    if (!readBytes(pixelFormat.data(), pixelFormat.size(), config_.vncFirstFrameTimeoutMs, error)) return false;
    serverPixelFormat_.bitsPerPixel = pixelFormat[0];
    serverPixelFormat_.depth = pixelFormat[1];
    serverPixelFormat_.bigEndian = pixelFormat[2] != 0;
    serverPixelFormat_.trueColor = pixelFormat[3] != 0;
    serverPixelFormat_.redMax = static_cast<uint16_t>((pixelFormat[4] << 8) | pixelFormat[5]);
    serverPixelFormat_.greenMax = static_cast<uint16_t>((pixelFormat[6] << 8) | pixelFormat[7]);
    serverPixelFormat_.blueMax = static_cast<uint16_t>((pixelFormat[8] << 8) | pixelFormat[9]);
    serverPixelFormat_.redShift = pixelFormat[10];
    serverPixelFormat_.greenShift = pixelFormat[11];
    serverPixelFormat_.blueShift = pixelFormat[12];
    const bool supportedBits = serverPixelFormat_.bitsPerPixel == 8 ||
        serverPixelFormat_.bitsPerPixel == 16 || serverPixelFormat_.bitsPerPixel == 32;
    const bool supportedTrueColor = serverPixelFormat_.redMax != 0 &&
        serverPixelFormat_.greenMax != 0 && serverPixelFormat_.blueMax != 0;
    // ServerInit can describe indexed colours. No pixel gets decoded in this
    // initial format because SetPixelFormat always requests true colour.
    if (!supportedBits || (serverPixelFormat_.trueColor && !supportedTrueColor)) {
        error = "VNC server pixel format is unsupported";
        return false;
    }
    uint32_t nameLength = 0;
    if (!readU32(nameLength, config_.vncFirstFrameTimeoutMs, error)) return false;
    if (nameLength > kMaxReasonBytes) {
        error = "VNC desktop name is too long";
        return false;
    }
    std::vector<uint8_t> name(nameLength);
    if (nameLength > 0 && !readBytes(name.data(), name.size(), config_.vncFirstFrameTimeoutMs, error)) return false;
    return resizeFramebuffer(width, height, error);
}

bool VncRfbEngine::sendPixelFormatAndEncodings(std::string& error) {
    const uint64_t desktopPixels = static_cast<uint64_t>(framebufferWidth_) *
        static_cast<uint64_t>(framebufferHeight_);
    const bool tightJpeg = config_.vncJpegEnabled && config_.vncPreferredEncoding == "tight";
    const int colorDepth = VncRfbProtocol::effectiveTrueColorDepth(
        config_.vncColorDepth, config_.vncImageQualityPreset, desktopPixels,
        appleRfb889_ ? 3 : negotiatedMinor_, tightJpeg);
    effectiveColorDepth_ = colorDepth;
    // SetPixelFormat message type 0 has three padding bytes before the 16-byte format.
    std::vector<uint8_t> setFormat = VncRfbProtocol::buildSetPixelFormat(colorDepth);
    if (!writeBytes(setFormat.data(), setFormat.size(), error)) return false;
    serverPixelFormat_.bitsPerPixel = setFormat[4];
    serverPixelFormat_.depth = setFormat[5];
    serverPixelFormat_.bigEndian = setFormat[6] != 0;
    serverPixelFormat_.trueColor = setFormat[7] != 0;
    serverPixelFormat_.redMax = static_cast<uint16_t>((setFormat[8] << 8) | setFormat[9]);
    serverPixelFormat_.greenMax = static_cast<uint16_t>((setFormat[10] << 8) | setFormat[11]);
    serverPixelFormat_.blueMax = static_cast<uint16_t>((setFormat[12] << 8) | setFormat[13]);
    serverPixelFormat_.redShift = setFormat[14];
    serverPixelFormat_.greenShift = setFormat[15];
    serverPixelFormat_.blueShift = setFormat[16];
    VNC_DIAG_INFO(
                "[VNC-DIAG] pixel format effectiveDepth=%{public}d requestedDepth=%{public}s quality=%{public}s rfbMinor=%{public}d framebuffer=%{public}dx%{public}d",
                colorDepth, config_.vncColorDepth.c_str(), config_.vncImageQualityPreset.c_str(),
                negotiatedMinor_, framebufferWidth_, framebufferHeight_);

    const bool jpeg = tightJpeg && colorDepth >= 16;
    // A fresh SetEncodings starts without the ExtendedMouseButtons acknowledgement until the server sends it again.
    extendedMouseButtons_.store(false, std::memory_order_release);
    const std::vector<uint8_t> encodings = VncRfbProtocol::buildSetEncodings(
        config_.vncPreferredEncoding, jpeg ? config_.vncJpegQuality : -1, true,
        negotiatedMinor_ == 8 && !appleRfb889_, config_.vncClipboardEnabled && !appleRfb889_);
    VNC_DIAG_INFO(
                "[VNC-DIAG] SetEncodings requested=%{public}s effectivePreference=%{public}s fallback=raw",
                config_.vncPreferredEncoding.c_str(),
                config_.vncPreferredEncoding == "raw" ? "raw" :
                    (config_.vncPreferredEncoding == "hextile" ? "hextile" :
                    (config_.vncPreferredEncoding == "tight" ? "tight-lossless" : "zrle")));
    if (encodings.empty()) {
        error = "VNC encoding request is unsupported [E-VNC-VIDEO-CONFIG]";
        return false;
    }
    if (!writeBytes(encodings.data(), encodings.size(), error)) return false;
    jpegNegotiated_ = jpeg;
    updateFlow_.advertised();
    publishFlowDiagnostics();
    return true;
}

bool VncRfbEngine::sendFramebufferUpdateRequest(bool incremental, std::string& error, bool keepalive) {
    // Never sleeps: incremental rate limiting is a worker-owned deadline in
    // requestIncrementalUpdate(), so socket reads are not delayed.
    std::lock_guard<std::mutex> requestLock(framebufferRequestMutex_);
    const std::vector<uint8_t> request = VncRfbProtocol::buildFramebufferUpdateRequest(
        incremental,
        keepalive ? 1 : static_cast<uint16_t>(framebufferWidth_),
        keepalive ? 1 : static_cast<uint16_t>(framebufferHeight_));
    if (!writeBytes(request.data(), request.size(), error)) return false;
    lastFramebufferRequestAtMs_.store(nowMs(), std::memory_order_release);
    diagFramebufferRequests_.fetch_add(1, std::memory_order_relaxed);
    if (!keepalive) {
        if (incremental) {
            pullRequestOutstanding_ = true;
        } else {
            fullRequestOutstanding_ = true;
            fullRequestLayoutSeen_ = false;
        }
    }
    return true;
}

uint64_t VncRfbEngine::nextReissueIntervalMs(bool afterServerMessage) const {
    const uint64_t base = requestReissueMs_.load(std::memory_order_relaxed);
    if (havePixelUpdate_) return base;
    // Each unanswered request may become one more full frame on a server that queues instead of merging.
    if (fullRequestReissues_ >= kFullReissuesBeforeBackoff) return base * kFullReissueBackoffFactor;
    return afterServerMessage ? std::min(base, kNoPixelReissueMs) : base;
}

bool VncRfbEngine::reissueFramebufferRequest(bool& sent, std::string& error) {
    sent = false;
    if (!workspaceFrameTargetCurrent(observedWorkspaceTarget_.value_or(WorkspaceRfbFrameTarget{})) ||
        !updateFlow_.canPull() || frameRefreshRequested_.load(std::memory_order_acquire) ||
        refreshWaitingPixels_ || refreshDrainPending_ ||
        monitorSwitchFencePhase_.load(std::memory_order_acquire) != 0) return true;
    sent = true;
    diagRequestReissues_.fetch_add(1, std::memory_order_relaxed);
    if (!havePixelUpdate_) ++fullRequestReissues_;
    deferredRequestDueMs_ = 0;
    return sendFramebufferUpdateRequest(
        fullRequestOutstanding_ ? fullRequestLayoutSeen_ : havePixelUpdate_, error);
}

bool VncRfbEngine::requestIncrementalUpdate(std::string& error) {
    if (!workspaceFrameTargetCurrent(observedWorkspaceTarget_.value_or(WorkspaceRfbFrameTarget{})) ||
        !updateFlow_.canPull() || pullRequestOutstanding_ || fullRequestOutstanding_ ||
        frameRefreshRequested_.load(std::memory_order_acquire) || refreshWaitingPixels_ || refreshDrainPending_ ||
        monitorSwitchFencePhase_.load(std::memory_order_acquire) != 0) {
        deferredRequestDueMs_ = 0;
        return true;
    }
    const uint64_t intervalMs = VncRfbProtocol::framebufferRequestIntervalMs(
        config_.vncFrameRateLimit);
    const uint64_t lastRequestMs = lastFramebufferRequestAtMs_.load(std::memory_order_acquire);
    const uint64_t currentMs = nowMs();
    if (intervalMs > 0 && lastRequestMs > 0 && currentMs < lastRequestMs + intervalMs) {
        if (deferredRequestDueMs_ == 0) {
            diagDeferredRequests_.fetch_add(1, std::memory_order_relaxed);
        }
        deferredRequestDueMs_ = lastRequestMs + intervalMs;
        return true;
    }
    deferredRequestDueMs_ = 0;
    return sendFramebufferUpdateRequest(true, error);
}

void VncRfbEngine::publishFlowDiagnostics() {
    flowStopDeadlineMs_.store(updateFlow_.stopDeadline(), std::memory_order_release);
    diagFlowMode_.store(static_cast<int>(updateFlow_.mode()), std::memory_order_relaxed);
    diagFlowPeerContinuous_.store(updateFlow_.peerContinuous(), std::memory_order_relaxed);
    diagFlowFenceConfirmed_.store(updateFlow_.fenceConfirmed(), std::memory_order_relaxed);
    diagFlowAdvertised_.store(updateFlow_.wasAdvertised(), std::memory_order_release);
}

void VncRfbEngine::publishRefreshPresentation(uint64_t completed) {
    // Publish completion before the I/O worker retires its own transaction.
    refreshPresentedAtMs_.store(completed, std::memory_order_release);
}

uint64_t VncRfbEngine::ioControlDeadline() const {
    auto deadline = flowStopDeadlineMs_.load(std::memory_order_acquire);
    const auto monitor = monitorSwitchDeadlineMs_.load(std::memory_order_acquire);
    if (monitor && (!deadline || monitor < deadline)) deadline = monitor;
    return deadline;
}

bool VncRfbEngine::sendFlowProbe(std::string& error) {
    const auto& payload = updateFlow_.probePayload();
    const auto packet = VncFlow::fencePacket(VncFlow::kRequest | VncFlow::kBlockBefore |
        VncFlow::kBlockAfter, payload.data(), payload.size());
    if (!writeBytes(packet.data(), packet.size(), error)) return false;
    updateFlow_.probeWasSent(nowMs());
    return true;
}

bool VncRfbEngine::applyFlowAction(const VncFlow::Action& action, std::string& error) {
    if (action.failed) {
        error = "VNC continuous update drain failed [E-VNC-FLOW-DRAIN]";
        stopForMedia(ConnectionState::ERROR, "VNC continuous update drain failed [E-VNC-FLOW-DRAIN]");
        publishFlowDiagnostics();
        return false;
    }
    publishFlowDiagnostics();
    if (action.enable || action.disable) {
        const auto packet = VncFlow::continuousPacket(action.enable, framebufferWidth_, framebufferHeight_);
        if (packet.empty() || !writeBytes(packet.data(), packet.size(), error)) return false;
        deferredRequestDueMs_ = 0;
        // While CU is enabled, incremental pull requests are ignored by peers.
        // A later drain barrier makes it safe to establish a fresh pull source.
        pullRequestOutstanding_ = false;
        if (action.enable) flowRegionChanged_ = false;
    }
    if (action.probe && !sendFlowProbe(error)) return false;
    if (action.pull) {
        pullRequestOutstanding_ = fullRequestOutstanding_ = false;
        if (monitorSwitchFencePhase_.load(std::memory_order_acquire) == 0 && !refreshDrainPending_ &&
            !requestIncrementalUpdate(error)) return false;
    }
    return true;
}

bool VncRfbEngine::receiveFence(std::string& error) {
    if (!updateFlow_.wasAdvertised()) { error = "Unadvertised VNC Fence [E-VNC-FLOW-CAPABILITY]"; return false; }
    const uint64_t current = nowMs();
    if (current - fenceWindowStartMs_ >= 1000) { fenceWindowStartMs_ = current; fenceWindowCount_ = 0; }
    if (++fenceWindowCount_ > 128) { error = "VNC Fence rate exceeds limit [E-VNC-FLOW-RATE]"; return false; }
    uint8_t header[8] {};
    if (!readBytes(header, sizeof(header), ioTimeoutMs_, error)) return false;
    const uint32_t flags = (uint32_t(header[3]) << 24) | (uint32_t(header[4]) << 16) |
        (uint32_t(header[5]) << 8) | uint32_t(header[6]);
    const size_t length = header[7];
    if (length > VncFlow::kMaxFencePayload) { error = "VNC Fence payload exceeds limit [E-VNC-FLOW-LENGTH]"; return false; }
    std::array<uint8_t, VncFlow::kMaxFencePayload> payload {};
    if (length && !readBytes(payload.data(), length, ioTimeoutMs_, error)) return false;
    if (flags & VncFlow::kRequest) {
        // This worker has parsed all earlier RFB bytes. With owned raw media,
        // BlockBefore additionally waits for the earlier local consumer leases.
        // SyncNext is unsupported and cleared rather than falsely acknowledged.
        if ((flags & VncFlow::kBlockBefore) && rawFrames_) {
            uint64_t budget = VncFlow::kDeadlineMs;
            const auto stopDeadline = updateFlow_.stopDeadline();
            const auto current = nowMs();
            if (stopDeadline) budget = stopDeadline > current ? stopDeadline - current : 0;
            const auto monitorDeadline = monitorSwitchDeadlineMs_.load(std::memory_order_acquire);
            if (monitorDeadline) {
                budget = std::min(budget, monitorDeadline > current ? monitorDeadline-current : uint64_t(0));
            }
            if (!budget || !rawFrames_->waitIdleWithin(std::chrono::milliseconds(budget)) ||
                stopRequested_.load(std::memory_order_acquire)) {
                error = "VNC Fence local consumer did not drain [E-VNC-FLOW-CONSUMER]"; return false;
            }
        }
        if (!checkControlDeadlines(error)) return false;
        const auto reply = VncFlow::fencePacket(flags & (VncFlow::kBlockBefore | VncFlow::kBlockAfter),
            payload.data(), length);
        // BlockAfter is satisfied by writing the reply before parsing more messages.
        if (!writeBytes(reply.data(), reply.size(), error)) return false;
    } else if (!applyFlowAction(updateFlow_.fenceResponse(flags, payload.data(), length, nowMs()), error)) {
        return false;
    }
    if (updateFlow_.noteFenceSeen() && !sendFlowProbe(error)) return false;
    publishFlowDiagnostics();
    return true;
}

bool VncRfbEngine::beginPendingMonitorSwitch(std::string& error) {
    // Never put baseline and target requests in flight together: peers may
    // legally merge several requests into one FBU, which has no request ID.
    if (!sendFramebufferUpdateRequest(false, error)) return false;
    std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
    if (stopRequested_.load(std::memory_order_acquire)) return true;
    monitorSwitchFencePhase_.store(1, std::memory_order_release);
    monitorSwitchLastResult_ = "requested";
    return true;
}

bool VncRfbEngine::beginMonitorTarget(std::string& error) {
    int monitor;
    uint64_t generation;
    {
        std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
        if (monitorSwitchFencePhase_.load(std::memory_order_relaxed) != 1) return true;
        monitor = pendingMonitor_.load(std::memory_order_relaxed);
        generation = monitorSwitchGeneration_.load(std::memory_order_relaxed);
    }
    const auto select = VncRfbProtocol::buildUltraVncSetMonitor(static_cast<uint8_t>(monitor));
    if (!writeBytes(select.data(), select.size(), error) ||
        !sendFramebufferUpdateRequest(false, error)) return false;
    std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
    if (!stopRequested_.load(std::memory_order_acquire) &&
        generation == monitorSwitchGeneration_.load(std::memory_order_relaxed)) {
        monitorSwitchFencePhase_.store(2, std::memory_order_release);
    }
    return true;
}

bool VncRfbEngine::checkControlDeadlines(std::string& error) {
    const auto now = nowMs();
    const auto monitorDeadline = monitorSwitchDeadlineMs_.load(std::memory_order_acquire);
    const char* message = nullptr;
    if (monitorDeadline && now >= monitorDeadline && pendingMonitor_.load(std::memory_order_acquire) >= 0)
        message = "VNC 显示器事务未完成 [E-VNC-MONITOR-TIMEOUT]";
    else if (updateFlow_.stopDeadline() && now >= updateFlow_.stopDeadline())
        message = "VNC continuous update drain failed [E-VNC-FLOW-DRAIN]";
    if (!message) return true;
    error = message;
    stopForMedia(ConnectionState::ERROR, message);
    return false;
}

std::optional<WorkspaceRfbFrameTarget> VncRfbEngine::readWorkspaceFrameTarget() const {
    return workspaceFrameTarget_ ? workspaceFrameTarget_() : std::nullopt;
}

bool VncRfbEngine::workspaceFramesHidden() const {
    return observedWorkspaceTarget_ && !observedWorkspaceTarget_->ready();
}

bool VncRfbEngine::workspaceFrameTargetCurrent(const WorkspaceRfbFrameTarget& target) const {
    const auto current = readWorkspaceFrameTarget();
    return current ? target.ready() && *current == target : !target.ready();
}

bool VncRfbEngine::synchronizeWorkspaceFrameTarget(std::string& error) {
    const auto target = readWorkspaceFrameTarget();
    if (observedWorkspaceTarget_ == target) return true;
    observedWorkspaceTarget_ = target;
    const bool visible = !target || target->ready();
    workspaceBaselinePending_ = target && target->ready();
    const auto now = nowMs();
    deferredRequestDueMs_ = 0;
    workspaceKeepaliveDueMs_ = !visible ?
        now + workspaceKeepaliveIntervalMs_.load(std::memory_order_relaxed) : 0;
    firstPixelDeadlineMs_ = visible && !havePixelUpdate_ ?
        now + std::max(1, config_.vncFirstFrameTimeoutMs) : 0;
    if (monitorSwitchFencePhase_.load(std::memory_order_acquire) == 0) {
        // Retire the old view's refresh receipt. Any in-flight rectangles
        // still update the framebuffer, which CopyRect may reference later.
        refreshDrainPending_ = refreshWaitingPixels_ = false;
        refreshDeadlineMs_ = 0;
        fullRequestOutstanding_ = false;
        {
            std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
            refreshPresentationFence_ = 0;
            refreshPresentedAtMs_.store(0, std::memory_order_release);
        }
    }
    frameRefreshRequested_.store(visible, std::memory_order_release);
    VNC_DIAG_INFO("[VNC-DIAG] workspace framebuffer demand %{public}s",
        target ? (visible ? "visible" : "hidden") : "ordinary");
    return visible || applyFlowAction(updateFlow_.pause(now), error);
}

bool VncRfbEngine::sendWorkspaceKeepalive(std::string& error) {
    if (!workspaceFramesHidden() || !updateFlow_.canPull() ||
        monitorSwitchFencePhase_.load(std::memory_order_acquire) != 0) return true;
    const auto now = nowMs();
    if (now < workspaceKeepaliveDueMs_) return true;
    workspaceKeepaliveDueMs_ = now + workspaceKeepaliveIntervalMs_.load(std::memory_order_relaxed);
    if (updateFlow_.fenceConfirmed()) {
        // A zero-payload Fence cannot match the capability or drain tokens.
        const auto packet = VncFlow::fencePacket(VncFlow::kRequest, nullptr, 0);
        return writeBytes(packet.data(), packet.size(), error);
    }
    // Servers and relays can close an application-idle stream despite TCP
    // keepalive. One small complete region gets a response even on a still
    // desktop and never claims that the viewer already has a CopyRect base.
    return sendFramebufferUpdateRequest(false, error, true);
}

bool VncRfbEngine::serviceUpdateFlow(std::string& error) {
    if (!synchronizeWorkspaceFrameTarget(error)) return false;
    if (refreshWaitingPixels_) frameRefreshRequested_.store(false, std::memory_order_release);
    const auto refreshPresented = refreshPresentedAtMs_.load(std::memory_order_acquire);
    if (refreshPresented && refreshWaitingPixels_ && refreshDeadlineMs_ &&
        (workspaceBaselinePending_ || refreshPresented < refreshDeadlineMs_)) {
        workspaceBaselinePending_ = false;
        refreshWaitingPixels_ = false;
        refreshDeadlineMs_ = 0;
        refreshPresentedAtMs_.store(0, std::memory_order_release);
        flowResumeRequested_.store(true, std::memory_order_release);
    }
    // An ordinary manual refresh may give way to incremental updates after
    // its deadline. A new workspace target still needs its complete baseline.
    if (refreshDeadlineMs_ && nowMs() >= refreshDeadlineMs_) {
        if (refreshWaitingPixels_) fullRequestOutstanding_ = false;
        refreshWaitingPixels_ = false;
        refreshDrainPending_ = false;
        refreshDeadlineMs_ = 0;
        const bool retryWorkspaceBaseline = workspaceBaselinePending_ && !workspaceFramesHidden();
        frameRefreshRequested_.store(retryWorkspaceBaseline, std::memory_order_release);
        if (!retryWorkspaceBaseline) flowResumeRequested_.store(true, std::memory_order_release);
        publishFlowDiagnostics();
    }
    // A host still preparing its first picture is not a failed session: input already works and requests continue.
    // Sticky: it records that the first pixels were late, also after they arrive.
    if (firstPixelDeadlineMs_ && !havePixelUpdate_ && nowMs() >= firstPixelDeadlineMs_) {
        firstPixelDeadlineMs_ = 0;
        diagFirstPixelOverdue_.store(true, std::memory_order_release);
        VNC_DIAG_WARN("[VNC-DIAG] first pixels overdue timeoutMs=%{public}d", config_.vncFirstFrameTimeoutMs);
    }
    if (!applyFlowAction(updateFlow_.tick(nowMs()), error)) return false;
    if (!checkControlDeadlines(error)) return false;
    if (pendingMonitor_.load(std::memory_order_acquire) >= 0 && !refreshDrainPending_ && !refreshWaitingPixels_) {
        if (!applyFlowAction(updateFlow_.pause(nowMs()), error)) return false;
        // Legacy pull has no cancel message, and a static desktop never answers an
        // incremental one: the baseline is a full request, which it does answer.
        if (updateFlow_.canPull() && !fullRequestOutstanding_ &&
            monitorSwitchFencePhase_.load(std::memory_order_acquire) == 3 &&
            !beginPendingMonitorSwitch(error)) return false;
    }
    if (flowResumeRequested_.exchange(false, std::memory_order_acq_rel) && !workspaceFramesHidden() &&
        pendingMonitor_.load(std::memory_order_acquire) < 0 &&
        !frameRefreshRequested_.load(std::memory_order_acquire) &&
        !refreshDrainPending_ && !refreshWaitingPixels_) {
        if (!applyFlowAction(updateFlow_.resume(nowMs()), error) || !requestIncrementalUpdate(error)) return false;
    }
    if (!workspaceFramesHidden() &&
        (monitorSwitchFencePhase_.load(std::memory_order_acquire) == 0 || refreshDrainPending_) &&
        frameRefreshRequested_.load(std::memory_order_acquire) && !refreshWaitingPixels_) {
        if (!refreshDeadlineMs_) {
            refreshDeadlineMs_ = nowMs() + VncFlow::kDeadlineMs;
            refreshPresentedAtMs_.store(0, std::memory_order_release);
            publishFlowDiagnostics();
        }
        if (updateFlow_.mode() == VncFlow::Mode::Continuous) {
            refreshDrainPending_ = true;
            if (!applyFlowAction(updateFlow_.pause(nowMs()), error)) return false;
        }
        // Not held back by an incremental request: a static desktop never answers it, and it answers this one.
        if (updateFlow_.canPull() && !fullRequestOutstanding_) {
            updateFlow_.pause(nowMs()); // Keep CU suspended until the unique refresh response.
            refreshDrainPending_ = false;
            refreshWaitingPixels_ = true;
            frameRefreshRequested_.store(false, std::memory_order_release);
            if (!sendFramebufferUpdateRequest(false, error)) return false;
        }
    }
    if (deferredRequestDueMs_ && nowMs() >= deferredRequestDueMs_) {
        deferredRequestDueMs_ = 0;
        if (!requestIncrementalUpdate(error)) return false;
    }
    return sendWorkspaceKeepalive(error);
}

bool VncRfbEngine::receiveLoop(std::string& error) {
    const auto failed = [&] { checkControlDeadlines(error); return false; };
    bool firstMessage = true;
    if (!readWorkspaceFrameTarget()) {
        firstPixelDeadlineMs_ = nowMs() + std::max(1, config_.vncFirstFrameTimeoutMs);
    }
    uint64_t idleDeadline = nowMs() + std::max(1, config_.vncFirstFrameTimeoutMs);
    // A server may keep a request unanswered, or answer it without pixels. Asking again costs one packet,
    // and without it such a session stays black until the server happens to speak.
    uint64_t reissueDeadline = nowMs() + requestReissueMs_.load(std::memory_order_relaxed);
    while (!stopRequested_.load(std::memory_order_acquire)) {
        if (!serviceUpdateFlow(error) || !sendPendingViewSize(error) ||
            !flushPendingPointerMove(error) || !serviceClipboardAuthority(error)) return failed();
        if (nowMs() >= reissueDeadline) {
            bool sent = false;
            if (!reissueFramebufferRequest(sent, error)) return failed();
            reissueDeadline = nowMs() + (sent ? nextReissueIntervalMs(false) : kSuppressedReissueRetryMs);
        }
        // Poll the transport without consuming TLS/WebSocket framing. A short
        // control tick must never discard a partially received transport record.
        if (!transport_.waitReadable(50, error)) {
            if (!isTimeout(error)) return failed();
            error.clear();
            if (nowMs() < idleDeadline) continue;
            diagTimeouts_.fetch_add(1, std::memory_order_relaxed);
            idleDeadline = nowMs() + std::max(1, firstMessage ? config_.vncFirstFrameTimeoutMs : idleTimeoutMs_);
            if (!requestIncrementalUpdate(error)) return failed();
            continue;
        }
        uint8_t type = 0;
        // Once a transport record has begun, a timeout is terminal, since a
        // truncated WebSocket/TLS header cannot be retried as a new RFB byte.
        if (!readU8(type, firstMessage ? ioTimeoutMs_ : idleTimeoutMs_, error)) return failed();
        firstMessage = false;
        diagServerMessages_.fetch_add(1, std::memory_order_relaxed);
        if (type == 0) {
            bool requestPipelined = false;
            if (!receiveFramebufferUpdate(requestPipelined, error)) return failed();
            if (havePixelUpdate_ && handshakePhase() == VncHandshakePhase::FirstUpdate) setPhase(VncHandshakePhase::Streaming);
        } else if (type == 1) {
            if (!receiveColourMapEntries(error)) return failed();
        } else if (type == 2) {
            // Bell: no payload.
        } else if (type == 3) {
            if (!receiveServerCutText(error)) return failed();
        } else if (type == VncRfbProtocol::kUltraVncMonitorInfoMessage) {
            if (!receiveUltraVncMonitorInfo(error)) return failed();
        } else if (type == VncFlow::kFenceMessage) {
            if (!receiveFence(error)) return failed();
        } else if (type == VncFlow::kContinuousMessage) {
            if (!applyFlowAction(updateFlow_.continuousEnd(nowMs()), error)) return failed();
        } else {
            error = "unsupported VNC server message type";
            return failed();
        }
        idleDeadline = nowMs() + std::max(1, idleTimeoutMs_);
        // Before the first pixels other traffic may bring the next request closer, never push it away.
        const uint64_t reissueAfterMessage = nowMs() + nextReissueIntervalMs(true);
        reissueDeadline = havePixelUpdate_ ? reissueAfterMessage : std::min(reissueDeadline, reissueAfterMessage);
    }
    return true;
}

bool VncRfbEngine::receiveFramebufferUpdate(bool& requestPipelined,
                                            std::string& error) {
    // Continuous/Stopping updates can predate a newly queued control request.
    // They never discharge an ordinary or forced request owned by pull mode.
    const bool pullResponse = updateFlow_.canPull();
    const bool awaitingFullResponse = pullResponse && fullRequestOutstanding_;
    const auto frameTarget = observedWorkspaceTarget_.value_or(WorkspaceRfbFrameTarget{});
    const bool workspaceRefresh = observedWorkspaceTarget_ && (workspaceBaselinePending_ || refreshWaitingPixels_);
    if (pullResponse) pullRequestOutstanding_ = false;
    requestPipelined = false;
    uint8_t padding[1] = {0};
    uint16_t count = 0;
    // FBU 头部是小读取，跟随空闲超时；实际矩形负载仍受 ioTimeoutMs_ 保护。
    if (!readBytes(padding, sizeof(padding), idleTimeoutMs_, error) ||
        !readU16(count, idleTimeoutMs_, error)) return false;
    diagFramebufferUpdates_.fetch_add(1, std::memory_order_relaxed);
    if (diagFramebufferUpdates_ <= 8 || diagFramebufferUpdates_ % 60 == 0 ||
        count == 0 || count > kMaxUpdateRectangles) {
        VNC_DIAG_INFO(
                    "[VNC-DIAG] framebuffer update count=%{public}llu rectangles=%{public}u",
                    static_cast<unsigned long long>(diagFramebufferUpdates_), count);
    }
    // The server answered, so nothing is queueing up there: only silence earns the slower schedule.
    if (!havePixelUpdate_) fullRequestReissues_ = 0;
    bool dirty = false;
    bool fullFrame = false;
    bool hasPixelFrame = false;
    bool layoutReply = false;
    int dirtyLeft = framebufferWidth_;
    int dirtyTop = framebufferHeight_;
    int dirtyRight = 0;
    int dirtyBottom = 0;
    int frameEncoding = -1;
    bool frameHasJpeg = false;
    std::vector<FramebufferRectangle> refreshRectangles;
    uint32_t processed = 0;
    // This numeric-only suffix is also consumed by the redacted JSONL exporter.
    // Reasons: 1=actual limit, 2=rectangle header, 3=payload, 4=encoding.
    const auto rejectUpdate = [&](int reason, int32_t encoding) -> bool {
        error += " [VNC-FBU reason=" + std::to_string(reason) +
            " advertised=" + std::to_string(count) +
            " processed=" + std::to_string(processed) +
            " encoding=" + std::to_string(encoding) + "]";
        VNC_DIAG_WARN("[VNC-DIAG] framebuffer update rejected update=%{public}llu reason=%{public}d advertised=%{public}u processed=%{public}u encoding=%{public}d",
            static_cast<unsigned long long>(diagFramebufferUpdates_), reason,
            count, processed, encoding);
        return false;
    };
    const auto markDirty = [&](int x, int y, int width, int height, bool full) -> void {
        if (full) {
            fullFrame = true;
            dirty = true;
            refreshRectangles.clear();
            return;
        }
        if (width <= 0 || height <= 0) return;
        if (workspaceRefresh) refreshRectangles.push_back({x, y, x + width, y + height});
        dirty = true;
        dirtyLeft = std::min(dirtyLeft, x);
        dirtyTop = std::min(dirtyTop, y);
        dirtyRight = std::max(dirtyRight, x + width);
        dirtyBottom = std::max(dirtyBottom, y + height);
    };
    for (uint32_t index = 0; index < count; ++index) {
        uint16_t x = 0, y = 0, width = 0, height = 0;
        int32_t encoding = 0;
        if (!readU16(x, ioTimeoutMs_, error) || !readU16(y, ioTimeoutMs_, error) ||
            !readU16(width, ioTimeoutMs_, error) || !readU16(height, ioTimeoutMs_, error) ||
            !readI32(encoding, ioTimeoutMs_, error)) return rejectUpdate(2, 0);
        if (diagFramebufferUpdates_ <= 8 || diagFramebufferUpdates_ % 60 == 0) {
            VNC_DIAG_INFO(
                        "[VNC-DIAG] rectangle update=%{public}llu index=%{public}u x=%{public}u y=%{public}u width=%{public}u height=%{public}u encoding=%{public}d",
                        static_cast<unsigned long long>(diagFramebufferUpdates_), index,
                        x, y, width, height, encoding);
        }
        // LastRect makes the advertised count an upper bound (often 65535).
        // Count actual work instead, and allow the terminator after exactly
        // 4096 rectangles without reading another rectangle's pixel payload.
        if (encoding == VncRfbProtocol::kLastRectEncoding) break;
        if (processed >= kMaxUpdateRectangles) {
            error = "VNC update contains too many rectangles";
            return rejectUpdate(1, encoding);
        }
        if (encoding == VncRfbProtocol::kRawEncoding) {
            if (!receiveRawRectangle(x, y, width, height, error)) return rejectUpdate(3, encoding);
            hasPixelFrame = true;
            markDirty(x, y, width, height, false);
            if (frameEncoding != VncRfbProtocol::kZrleEncoding) {
                frameEncoding = VncRfbProtocol::kRawEncoding;
            }
        } else if (encoding == VncRfbProtocol::kCopyRectEncoding) {
            if (!receiveCopyRectangle(x, y, width, height, error)) return rejectUpdate(3, encoding);
            hasPixelFrame = true;
            markDirty(x, y, width, height, false);
            if (frameEncoding < 0) {
                frameEncoding = VncRfbProtocol::kCopyRectEncoding;
            }
        } else if (encoding == VncRfbProtocol::kHextileEncoding) {
            if (!receiveHextileRectangle(x, y, width, height, error)) return rejectUpdate(3, encoding);
            hasPixelFrame = true;
            markDirty(x, y, width, height, false);
            frameEncoding = VncRfbProtocol::kHextileEncoding;
        } else if (encoding == VncRfbProtocol::kTightEncoding) {
            bool jpegDecoded = false;
            if (!receiveTightRectangle(x, y, width, height, jpegDecoded, error)) return rejectUpdate(3, encoding);
            frameHasJpeg = frameHasJpeg || jpegDecoded;
            hasPixelFrame = true;
            markDirty(x, y, width, height, false);
            frameEncoding = VncRfbProtocol::kTightEncoding;
        } else if (encoding == VncRfbProtocol::kZrleEncoding) {
            if (!receiveZrleRectangle(x, y, width, height,
                                      count == 1 && index == 0,
                                      requestPipelined, error)) return rejectUpdate(3, encoding);
            hasPixelFrame = true;
            markDirty(x, y, width, height, false);
            frameEncoding = VncRfbProtocol::kZrleEncoding;
        } else if (encoding == VncCursorProtocol::kEncoding) {
            if (!receiveCursorRectangle(x, y, width, height, error)) return rejectUpdate(3, encoding);
        } else if (encoding == VncRfbProtocol::kExtendedDesktopSizeEncoding) {
            bool resized = false;
            if (!receiveExtendedDesktopSize(x, y, width, height, resized, error)) return rejectUpdate(3, encoding);
            if (x != 1 && x != 2) layoutReply = true;
            if (resized) markDirty(0, 0, framebufferWidth_, framebufferHeight_, true);
        } else if (encoding == VncRfbProtocol::kDesktopSizeEncoding) {
            if (!receiveDesktopSize(width, height, error)) return rejectUpdate(3, encoding);
            markDirty(0, 0, framebufferWidth_, framebufferHeight_, true);
        } else if (encoding == VncRfbProtocol::kQemuExtendedKeyEncoding) {
            // No payload. QEMU reports its framebuffer dimensions in this header.
            auto pending = PhysicalKeyMode::AwaitingPeer;
            physicalKeyMode_.compare_exchange_strong(pending, PhysicalKeyMode::Qemu);
        } else if (encoding == VncRfbProtocol::kExtendedMouseButtonsEncoding) {
            // Acknowledgement only: an empty rectangle without payload.
            extendedMouseButtons_.store(true, std::memory_order_release);
            VNC_DIAG_INFO("[VNC-DIAG] server acknowledged ExtendedMouseButtons");
        } else {
            error = "VNC server selected an unsupported framebuffer encoding";
            return rejectUpdate(4, encoding);
        }
        ++processed;
    }
    // Flow and output must use the exact target observed before reading the
    // message. A read spanning lock, unlock or reattachment is still parsed
    // into the framebuffer, where subsequent CopyRect updates may need it.
    if (!synchronizeWorkspaceFrameTarget(error)) return false;
    const bool partialWorkspaceRefresh = workspaceRefresh &&
        !coversFramebuffer(refreshRectangles, framebufferWidth_, framebufferHeight_);
    const bool sameTarget = workspaceFrameTargetCurrent(frameTarget);
    const bool publishPixels = sameTarget && !partialWorkspaceRefresh;
    const bool fullResponse = awaitingFullResponse && (!workspaceRefresh || publishPixels);
    if (fullResponse && hasPixelFrame) {
        fullRequestOutstanding_ = false;
        fullRequestLayoutSeen_ = false;
    }
    if (awaitingFullResponse && layoutReply && !hasPixelFrame && sameTarget && !fullRequestLayoutSeen_) {
        // An extended server can answer a nonincremental request with layout
        // alone. Ask for pixels while keeping the original presentation fence.
        if (!sendFramebufferUpdateRequest(true, error)) return false;
        fullRequestLayoutSeen_ = true;
    }
    if (fullResponse && hasPixelFrame && refreshWaitingPixels_ && rawFrames_) {
        std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
        ++rawScope_.display; ++rawScope_.presentation;
        refreshPresentationFence_ = rawScope_.presentation;
    }
    // The whole update is parsed: ask for (or schedule) the next incremental
    // update before the synchronous EGL presentation below, so the server can
    // capture and transmit while this client presents. Single-rectangle ZRLE
    // already did this before inflate.
    if (hasPixelFrame && publishPixels) {
        if (!havePixelUpdate_) {
            // A blocking read can cross the deadline without serviceUpdateFlow seeing it.
            if (firstPixelDeadlineMs_ && nowMs() >= firstPixelDeadlineMs_) {
                diagFirstPixelOverdue_.store(true, std::memory_order_release);
            }
            if (fullFrame) {
                sampleFirstPixels(0, 0, framebufferWidth_, framebufferHeight_);
            } else {
                sampleFirstPixels(dirtyLeft, dirtyTop, dirtyRight, dirtyBottom);
            }
        }
        havePixelUpdate_ = true;
        if (!applyFlowAction(updateFlow_.pixels(nowMs()), error)) return false;
    }
    if (flowRegionChanged_ && updateFlow_.mode() == VncFlow::Mode::Continuous) {
        const auto region = VncFlow::continuousPacket(true, framebufferWidth_, framebufferHeight_);
        if (!writeBytes(region.data(), region.size(), error)) return false;
    }
    flowRegionChanged_ = false;
    // The earlier ZRLE hint may have been suppressed by an outstanding full
    // request. Revisit admission after completing this FBU; an already sent
    // pull remains deduplicated by requestIncrementalUpdate itself.
    if (!requestIncrementalUpdate(error)) return false;
    requestPipelined = true;
    // Give the target monitor its own presentation generation BEFORE enqueue.
    // A slow old-monitor callback must not release the new monitor's input fence.
    if (rawFrames_ && hasPixelFrame) {
        std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
        if (pendingMonitor_.load(std::memory_order_relaxed) >= 0 &&
            monitorSwitchFencePhase_.load(std::memory_order_relaxed) == 2 && !monitorPresentationFence_) {
            ++rawScope_.display; ++rawScope_.presentation;
            monitorPresentationFence_ = rawScope_.presentation;
            monitorPresentationGeneration_ = monitorSwitchGeneration_.load(std::memory_order_relaxed);
        }
    }
    // RFC 6143 groups all rectangles belonging to one server update.  Decode
    // the complete group first and present once so a multi-rectangle Mac
    // refresh does not force one EGL swap per rectangle.
    if (dirty && publishPixels) {
        if (frameEncoding >= 0) {
            effectiveEncoding_ = frameEncoding;
        }
        effectiveFrameHasJpeg_ = frameHasJpeg;
        if (fullFrame) {
            emitFrame(-1, -1, framebufferWidth_, framebufferHeight_);
        } else if (dirtyRight > dirtyLeft && dirtyBottom > dirtyTop) {
            emitFrame(dirtyLeft, dirtyTop, dirtyRight - dirtyLeft, dirtyBottom - dirtyTop);
        }
    }
    // UltraVNC does not send a separate acknowledgement for SetMonitor. The
    // client first completes its unique baseline request, then sends
    // SetMonitor and the target request. The requests cannot be coalesced.
    // Empty, cursor-only and LastRect-only groups never confirm.
    if (!checkControlDeadlines(error)) return false;
    if (fullResponse && hasPixelFrame && refreshWaitingPixels_ && !rawFrames_)
        publishRefreshPresentation(nowMs());
    if (hasPixelFrame && pendingMonitor_.load(std::memory_order_acquire) >= 0) {
        std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
        const int phase = monitorSwitchFencePhase_.load(std::memory_order_acquire);
        if (phase == 2 && (!rawFrames_ || workspaceFramesHidden())) {
            // A monitor command that was already sent must finish on the
            // wire even if the surface went away. No hidden pixels are sent
            // to the renderer, and its next target demands a full frame.
            const int confirmed = pendingMonitor_.exchange(-1, std::memory_order_acq_rel);
            monitorSwitchFencePhase_.store(0, std::memory_order_release);
            currentMonitor_.store(confirmed, std::memory_order_release);
            monitorSwitchInputBlocked_.store(false, std::memory_order_release);
            monitorSwitchLastResult_ = "confirmed";
            monitorSwitchDeadlineMs_.store(0, std::memory_order_release);
            flowResumeRequested_.store(true, std::memory_order_release);
        }
    }
    if (hasPixelFrame && fullResponse &&
        monitorSwitchFencePhase_.load(std::memory_order_acquire) == 1 &&
        !beginMonitorTarget(error)) return false;
    return true;
}

bool VncRfbEngine::receiveRawRectangle(int x, int y, int width, int height, std::string& error) {
    if (!validRectangle(x, y, width, height)) {
        error = "VNC Raw rectangle is outside the framebuffer";
        return false;
    }
    const size_t bytesPerPixel = serverPixelFormat_.bitsPerPixel / 8;
    size_t rawBytes = 0;
    size_t pixels = 0;
    if (!checkedPixelBytes(width, height, bytesPerPixel, rawBytes) ||
        !checkedPixelBytes(width, height, 1, pixels) || pixels > kMaxRectanglePixels) {
        error = "VNC Raw rectangle exceeds the safe limit";
        return false;
    }
    std::vector<uint8_t> raw(rawBytes);
    if (!readPayloadBytes(raw.data(), raw.size(), error)) return false;
    const VncPixels::RowConverter converter(serverPixelFormat_, false, true);
    for (int row = 0; row < height; ++row) {
        const size_t source = static_cast<size_t>(row) * width * bytesPerPixel;
        const size_t destination = (static_cast<size_t>(y + row) * framebufferWidth_ + x) * 4;
        if (!converter.convert(raw.data() + source, rawBytes - source,
            framebuffer_.data() + destination, framebuffer_.size() - destination, width)) {
            error = "VNC Raw pixel row cannot be converted";
            return false;
        }
    }
    return true;
}

bool VncRfbEngine::receiveHextileRectangle(int x, int y, int width, int height,
                                           std::string& error) {
    if (!validRectangle(x, y, width, height)) {
        error = "VNC Hextile rectangle is outside the framebuffer";
        return false;
    }
    const size_t offset = (static_cast<size_t>(y) * framebufferWidth_ + x) * 4;
    VncHextile::Statistics statistics;
    return VncHextile::decodeToBgra(serverPixelFormat_, width, height,
        [this](uint8_t* bytes, size_t size, std::string& readError) {
            return readBytes(bytes, size, ioTimeoutMs_, readError);
        }, framebuffer_.data() + offset, framebuffer_.size() - offset,
        static_cast<size_t>(framebufferWidth_) * 4, statistics, error);
}

bool VncRfbEngine::receiveTightRectangle(int x, int y, int width, int height,
                                         bool& jpegDecoded, std::string& error) {
    jpegDecoded = false;
    if (!validRectangle(x, y, width, height)) {
        error = "VNC Tight rectangle is outside the framebuffer [E-VNC-TIGHT]";
        return false;
    }
    const size_t offset = (static_cast<size_t>(y) * framebufferWidth_ + x) * 4;
    VncTight::Statistics statistics;
    const bool decoded = tightDecoder_.decodeToBgra(serverPixelFormat_, width, height,
        [this](uint8_t* bytes, size_t size, std::string& readError) {
            return readPayloadBytes(bytes, size, readError);
        }, framebuffer_.data() + offset, framebuffer_.size() - offset,
        static_cast<size_t>(framebufferWidth_) * 4, statistics, error,
        {jpegNegotiated_, [this] { return stopRequested_.load(std::memory_order_acquire) || networkGenerationInvalidated(); }});
    jpegDecoded = decoded && statistics.jpegDecoded;
    return decoded;
}

bool VncRfbEngine::receiveCopyRectangle(int x, int y, int width, int height, std::string& error) {
    if (!validRectangle(x, y, width, height)) {
        error = "VNC CopyRect destination is outside the framebuffer";
        return false;
    }
    uint16_t sourceX = 0, sourceY = 0;
    if (!readU16(sourceX, ioTimeoutMs_, error) || !readU16(sourceY, ioTimeoutMs_, error) ||
        !validRectangle(sourceX, sourceY, width, height)) {
        error = "VNC CopyRect source is outside the framebuffer";
        return false;
    }
    size_t copyBytes = 0;
    if (!checkedPixelBytes(width, height, 4, copyBytes) || copyBytes > kMaxRectanglePixels * 4) {
        error = "VNC CopyRect exceeds the safe limit";
        return false;
    }
    std::vector<uint8_t> copy(copyBytes);
    for (int row = 0; row < height; ++row) {
        const size_t source = (static_cast<size_t>(sourceY + row) * framebufferWidth_ + sourceX) * 4;
        std::memcpy(copy.data() + static_cast<size_t>(row) * width * 4,
                    framebuffer_.data() + source, static_cast<size_t>(width) * 4);
    }
    for (int row = 0; row < height; ++row) {
        const size_t destination = (static_cast<size_t>(y + row) * framebufferWidth_ + x) * 4;
        std::memcpy(framebuffer_.data() + destination,
                    copy.data() + static_cast<size_t>(row) * width * 4,
                    static_cast<size_t>(width) * 4);
    }
    return true;
}

bool VncRfbEngine::receiveZrleRectangle(int x, int y, int width, int height,
                                        bool pipelineNextRequest,
                                        bool& requestPipelined,
                                        std::string& error) {
#if VNC_DIAGNOSTICS_ENABLED
    const uint64_t zrleStartMs = nowMs();
#endif
    if (!validRectangle(x, y, width, height)) {
        error = "VNC ZRLE rectangle is outside the framebuffer";
        return false;
    }
    size_t pixels = 0;
    if (!checkedPixelBytes(width, height, 1, pixels) || pixels > kMaxRectanglePixels) {
        error = "VNC ZRLE rectangle exceeds the safe pixel limit";
        return false;
    }
    uint32_t compressedLength = 0;
    if (!readU32(compressedLength, ioTimeoutMs_, error)) {
        return false;
    }
    size_t maxDecodedBytes = 0;
    if (!VncRfbProtocol::maxZrleDecodedBytes(
            width, height, serverPixelFormat_, maxDecodedBytes)) {
        error = "VNC ZRLE decompressed bound is invalid";
        return false;
    }
    const size_t rectangleCompressedLimit =
        std::min(kMaxZrleCompressedBytes, maxDecodedBytes + 64U * 1024U);
    if (compressedLength == 0 || compressedLength > rectangleCompressedLimit) {
        error = "VNC ZRLE compressed length exceeds the rectangle-safe limit";
        return false;
    }
    try {
        zrleCompressedBuffer_.resize(compressedLength);
    } catch (const std::bad_alloc&) {
        error = "VNC ZRLE compressed allocation failed";
        return false;
    }
    if (!readPayloadBytes(zrleCompressedBuffer_.data(), zrleCompressedBuffer_.size(), error)) {
        return false;
    }
#if VNC_DIAGNOSTICS_ENABLED
    const uint64_t zrleReadMs = nowMs();
#endif
    // The RFB request is demand-driven.  Once this single rectangle's complete
    // wire payload is buffered, ask the server for the next update before CPU
    // inflate/decode and synchronous EGL presentation.  The next capture and
    // network transfer can then overlap the current client-side frame work.
    if (pipelineNextRequest) {
        if (!requestIncrementalUpdate(error)) {
            return false;
        }
        requestPipelined = true;
    }
    if (!zrleInflater_.inflateChunk(zrleCompressedBuffer_.data(),
                                    zrleCompressedBuffer_.size(),
                                    maxDecodedBytes, zrleDecodedBuffer_, error)) {
        return false;
    }
#if VNC_DIAGNOSTICS_ENABLED
    const uint64_t zrleInflateMs = nowMs();
#endif
    const size_t destinationOffset =
        (static_cast<size_t>(y) * static_cast<size_t>(framebufferWidth_) +
         static_cast<size_t>(x)) * 4U;
    if (!zrlePixels_.decode(
            serverPixelFormat_, width, height,
            zrleDecodedBuffer_.data(), zrleDecodedBuffer_.size(),
            framebuffer_.data() + destinationOffset,
            framebuffer_.size() - destinationOffset,
            static_cast<size_t>(framebufferWidth_) * 4U, error)) {
        return false;
    }
#if VNC_DIAGNOSTICS_ENABLED
    const uint64_t zrleDecodeTilesMs = nowMs();
#endif
#if VNC_DIAGNOSTICS_ENABLED
    if (width * height > 100000) {
        VNC_DIAG_INFO(
                    "[VNC-DIAG] ZRLE timing rect=%{public}dx%{public}d compressed=%{public}u readMs=%{public}llu inflateMs=%{public}llu directTilesMs=%{public}llu pipelined=%{public}d totalMs=%{public}llu",
                    width, height, compressedLength,
                    static_cast<unsigned long long>(zrleReadMs - zrleStartMs),
                    static_cast<unsigned long long>(zrleInflateMs - zrleReadMs),
                    static_cast<unsigned long long>(zrleDecodeTilesMs - zrleInflateMs),
                    requestPipelined ? 1 : 0,
                    static_cast<unsigned long long>(nowMs() - zrleStartMs));
    }
#endif
    return true;
}

bool VncRfbEngine::receiveCursorRectangle(int hotX, int hotY, int width, int height,
                                          std::string& error) {
    size_t payloadBytes = 0;
    if (width == 0 && height == 0) {
        payloadBytes = 0;
    } else {
        if (width <= 0 || height <= 0 ||
            width > VncCursorProtocol::kMaxDimension ||
            height > VncCursorProtocol::kMaxDimension) {
            error = "VNC cursor dimensions exceed the safe limit";
            return false;
        }
        const size_t bytesPerPixel =
            static_cast<size_t>(serverPixelFormat_.bitsPerPixel / 8);
        size_t pixelBytes = 0;
        size_t maskBytes = 0;
        if (!checkedPixelBytes(width, height, bytesPerPixel, pixelBytes) ||
            !checkedPixelBytes((width + 7) / 8, height, 1, maskBytes) ||
            pixelBytes > std::numeric_limits<size_t>::max() - maskBytes) {
            error = "VNC cursor payload size overflows";
            return false;
        }
        payloadBytes = pixelBytes + maskBytes;
    }
    std::vector<uint8_t> payload(payloadBytes);
    if (payloadBytes > 0 &&
        !readPayloadBytes(payload.data(), payload.size(), error)) {
        return false;
    }
    VncCursorProtocol::DecodedCursor cursor;
    if (!VncCursorProtocol::decodePayload(
            serverPixelFormat_, hotX, hotY, width, height,
            payloadBytes > 0 ? payload.data() : nullptr, payloadBytes,
            cursor, error)) {
        return false;
    }
    CursorCallback callback;
    {
        std::lock_guard<std::mutex> lock(callbackMutex_);
        callback = cursorCallback_;
    }
    if (callback) {
        callback(cursor);
    }
    return true;
}

bool VncRfbEngine::receiveDesktopSize(int width, int height, std::string& error) {
    if (!resizeFramebuffer(width, height, error)) return false;
    return true;
}

VncEngineCapabilities VncRfbEngine::capabilities() const {
    auto result = standardRfbBuildCapabilities();
    std::lock_guard<std::mutex> lock(desktopSizeMutex_);
    if (singleDesktopScreen_ && !config_.vncViewOnly) {
        result.remoteResolution = {VncCapabilityState::Supported, VncCapabilityEvidence::Peer,
            "VNC-EXTENDED-DESKTOP-SIZE"};
    }
    return result;
}

VncOperationResult VncRfbEngine::requestViewSize(int width, int height, bool /*retina*/) {
    if (width <= 0 || height <= 0 || width > kMaxFramebufferEdge || height > kMaxFramebufferEdge ||
        static_cast<uint64_t>(width) * height > kMaxDesktopPixels) {
        return {VncOperationStatus::InvalidRequest, "E-VNC-RESOLUTION-SIZE"};
    }
    if (state() != ConnectionState::CONNECTED || config_.vncViewOnly || monitorSwitchInputBlocked()) {
        return {VncOperationStatus::NotReady, "E-VNC-RESOLUTION-UNAVAILABLE"};
    }
    std::lock_guard<std::mutex> lock(desktopSizeMutex_);
    if (!singleDesktopScreen_) return {VncOperationStatus::Unsupported, "E-VNC-RESOLUTION-UNSUPPORTED"};
    pendingViewSize_.emplace(width, height);
    return {VncOperationStatus::Accepted, "VNC-RESOLUTION-QUEUED"};
}

bool VncRfbEngine::receiveExtendedDesktopSize(uint16_t reason, uint16_t status, uint16_t width,
    uint16_t height, bool& resized, std::string& error) {
    std::array<uint8_t, 4> header{};
    if (!readBytes(header.data(), header.size(), ioTimeoutMs_, error)) return false;
    // The count is a U8. Read every descriptor even when the peer denies
    // a resize or its multi-screen layout is passive-only on this client.
    std::array<uint8_t, 255 * 16> screens{};
    const size_t bytes = size_t{header[0]} * 16;
    if (bytes != 0 && !readBytes(screens.data(), bytes, ioTimeoutMs_, error)) return false;
    if (reason == 1) {
        desktopRequestDeadlineMs_ = 0;
        if (status != 0) return true;
    }
    const auto u16 = [&](size_t offset) {
        return (uint32_t{screens[offset]} << 8) | screens[offset + 1];
    };
    const auto u32 = [&](size_t offset) { return (u16(offset) << 16) | u16(offset + 2); };
    std::optional<DesktopScreen> single;
    if (header[0] == 1 && u16(4) == 0 && u16(6) == 0 && u16(8) == width && u16(10) == height) {
        single = DesktopScreen{u32(0), u32(12)};
    }
    resized = width != framebufferWidth_ || height != framebufferHeight_;
    if (resized && !receiveDesktopSize(width, height, error)) return false;
    std::lock_guard<std::mutex> lock(desktopSizeMutex_);
    singleDesktopScreen_ = single;
    if (!single) pendingViewSize_.reset();
    return true;
}

bool VncRfbEngine::sendPendingViewSize(std::string& error) {
    const auto now = nowMs();
    if (now < desktopRequestDeadlineMs_ || monitorSwitchInputBlocked()) return true;
    std::optional<std::pair<int, int>> wanted;
    std::optional<DesktopScreen> screen;
    {
        std::lock_guard<std::mutex> lock(desktopSizeMutex_);
        wanted.swap(pendingViewSize_);
        screen = singleDesktopScreen_;
    }
    if (!wanted || !screen || (wanted->first == framebufferWidth_ && wanted->second == framebufferHeight_)) {
        return true;
    }
    const auto width = static_cast<uint32_t>(wanted->first);
    const auto height = static_cast<uint32_t>(wanted->second);
    std::vector<uint8_t> packet{251, 0};
    packet.reserve(24);
    appendU32(packet, (width << 16) | height);
    packet.insert(packet.end(), {1, 0}); // one screen, padding
    appendU32(packet, screen->id);
    appendU32(packet, 0); // origin
    appendU32(packet, (width << 16) | height);
    appendU32(packet, screen->flags);
    if (!writeBytes(packet.data(), packet.size(), error)) return false;
    desktopRequestDeadlineMs_ = now + 2000;
    return true;
}

bool VncRfbEngine::receiveColourMapEntries(std::string& error) {
    uint8_t padding = 0;
    uint16_t first = 0;
    uint16_t count = 0;
    if (!readU8(padding, ioTimeoutMs_, error) || !readU16(first, ioTimeoutMs_, error) ||
        !readU16(count, ioTimeoutMs_, error)) return false;
    if (uint32_t{first} + count > 65536) {
        error = "VNC colour map exceeds the 16-bit index range";
        return false;
    }
    // Queued palette messages may predate our true-colour request. Read them
    // to keep framing without allocating a palette or applying old colours.
    const auto deadline = nowMs() + ioTimeoutMs_;
    std::array<uint8_t, 2048> discard{};
    size_t bytes = static_cast<size_t>(count) * 6;
    while (bytes != 0) {
        const auto now = nowMs();
        if (now >= deadline) {
            error = VncTransport::kReadExactTimeout;
            return false;
        }
        const auto chunk = std::min(bytes, discard.size());
        if (!readBytes(discard.data(), chunk, static_cast<int>(deadline - now), error)) return false;
        bytes -= chunk;
    }
    return true;
}

bool VncRfbEngine::receiveServerCutText(std::string& error) {
    uint8_t padding[3] = {0};
    uint32_t length = 0;
    if (!readBytes(padding, sizeof(padding), ioTimeoutMs_, error) ||
        !readU32(length, ioTimeoutMs_, error)) return false;
    if ((length & 0x80000000U) != 0) {
        const size_t bytes = 0U - length;
        if (bytes > VncRfbProtocol::Clipboard::kMaxMessageBytes) {
            error = "VNC extended clipboard payload exceeds the safe limit";
            return false;
        }
        std::vector<uint8_t> body(bytes);
        if (!readPayloadBytes(body.data(), body.size(), error)) return false;
        return !config_.vncClipboardEnabled || appleRfb889_ || receiveExtendedClipboard(body, error);
    }
    if (length > kMaxClipboardBytes) {
        error = "VNC clipboard payload exceeds the safe limit";
        return false;
    }
    std::string text(length, '\0');
    if (length > 0 && !readPayloadBytes(reinterpret_cast<uint8_t*>(text.data()), text.size(), error)) {
        return false;
    }
    // Legacy peers may proactively send plain CutText; the existing App
    // publication/receive lease still gates using its snapshot.
    if (config_.vncClipboardEnabled) storeRemoteClipboard(std::move(text));
    return true;
}

void VncRfbEngine::storeRemoteClipboard(std::string text, ClipboardAuthority authority) {
    std::lock_guard<std::mutex> lock(clipboardMutex_);
    if (authority && !clipboardReceiveAuthorized(authority)) {
        secureClear(text);
        return;
    }
    if (clipboardTextAuthority_) secureClear(clipboardText_);
    clipboardText_ = std::move(text);
    clipboardTextAuthority_ = std::move(authority);
    ++clipboardSequence_;
    clipboardReady_.store(true, std::memory_order_release);
}

void VncRfbEngine::clearExtendedClipboardSnapshot() {
    std::lock_guard<std::mutex> lock(clipboardMutex_);
    if (!clipboardTextAuthority_) return;
    secureClear(clipboardText_);
    clipboardTextAuthority_.reset();
    clipboardReady_.store(false, std::memory_order_release);
}

bool VncRfbEngine::clipboardReceiveAuthorized(const ClipboardAuthority& authority) const {
    return authority && state() == ConnectionState::CONNECTED &&
        !stopRequested_.load(std::memory_order_acquire) && !networkGenerationInvalidated() &&
        authority == std::atomic_load_explicit(&clipboardReceiveAuthority_, std::memory_order_acquire) &&
        (*authority)();
}

bool VncRfbEngine::requestRemoteClipboardLocked(std::string& error) {
    namespace Clip = VncRfbProtocol::Clipboard;
    if (!remoteClipboardNeedsRequest_ || clipboardRequestAuthority_ ||
        (clipboardPeerFlags_ & (Clip::kText | Clip::kRequest)) != (Clip::kText | Clip::kRequest)) return true;
    auto authority = std::atomic_load_explicit(&clipboardReceiveAuthority_, std::memory_order_acquire);
    const auto canReceive = [&] { return clipboardReceiveAuthorized(authority); };
    if (!canReceive()) return true;
    const auto packet = Clip::buildControl(Clip::kRequest | Clip::kText);
    if (!writeBytes(packet.data(), packet.size(), error, 10000, canReceive)) {
        if (error != VncTransport::kWriteAdmissionRevoked) return false;
        error.clear();
        return true;
    }
    // There is no request ID on the wire. Keep one outstanding so a delayed
    // Provide cannot be mistaken for text authorized by another lease.
    clipboardRequestAuthority_ = std::move(authority);
    clipboardRequestObsolete_ = false;
    clipboardRequestDeadlineMs_ = nowMs() + 5000;
    remoteClipboardNeedsRequest_ = false;
    return true;
}

void VncRfbEngine::setClipboardReceiveAuthority(std::function<bool()> stillAuthorized) {
    ClipboardAuthority authority;
    if (stillAuthorized) {
        try { authority = std::make_shared<const std::function<bool()>>(std::move(stillAuthorized)); }
        catch (const std::bad_alloc&) { /* An unavailable lease cannot authorize an active request. */ }
    }
    std::atomic_store_explicit(&clipboardReceiveAuthority_, std::move(authority), std::memory_order_release);
    clipboardAuthorityChanged_.store(true, std::memory_order_release);
}

void VncRfbEngine::expireClipboardRequestLocked(uint64_t now) {
    if (clipboardRequestDeadlineMs_ == 0 || now < clipboardRequestDeadlineMs_) return;
    // Requests have no wire ID. Keep the reservation so a late reply can
    // never be delivered as the result of a different grant or offer.
    clipboardRequestDeadlineMs_ = 0;
    clipboardRequestObsolete_ = true;
    clipboardReceivePaused_.store(true, std::memory_order_release);
    remoteClipboardNeedsRequest_ = remoteClipboardAvailable_;
}

bool VncRfbEngine::serviceClipboardAuthority(std::string& error) {
    const bool changed = clipboardAuthorityChanged_.exchange(false, std::memory_order_acq_rel);
    const auto now = nowMs();
    if (!changed && now < nextClipboardSweepMs_) return true;
    std::unique_lock<std::mutex> lock(clipboardWireMutex_, std::try_to_lock);
    if (!lock) {
        if (changed) clipboardAuthorityChanged_.store(true, std::memory_order_release);
        return true;
    }
    nextClipboardSweepMs_ = now + 250;
    if (clipboardOfferAuthority_ && (!clipboardSendAllowed() || !clipboardOfferAuthority_())) {
        clearClipboardOfferLocked();
    }
    {
        std::lock_guard<std::mutex> snapshotLock(clipboardMutex_);
        if (clipboardTextAuthority_ && !clipboardReceiveAuthorized(clipboardTextAuthority_)) {
            secureClear(clipboardText_);
            clipboardTextAuthority_.reset();
            clipboardReady_.store(false, std::memory_order_release);
        }
    }
    expireClipboardRequestLocked(now);
    if (changed && remoteClipboardAvailable_) {
        remoteClipboardNeedsRequest_ = true;
        if (clipboardRequestAuthority_ && !clipboardReceiveAuthorized(clipboardRequestAuthority_)) {
            clipboardRequestObsolete_ = true;
        }
    }
    return requestRemoteClipboardLocked(error);
}

bool VncRfbEngine::receiveExtendedClipboard(const std::vector<uint8_t>& body, std::string& error) {
    namespace Clip = VncRfbProtocol::Clipboard;
    Clip::Message message;
    if (!Clip::parseMessage(body, message)) return true;
    std::lock_guard<std::mutex> lock(clipboardWireMutex_);
    if ((message.flags & Clip::kCaps) != 0) {
        clipboardPeerFlags_ = message.flags;
        clipboardPeerUnsolicitedBytes_ = message.unsolicitedTextBytes;
        if ((message.flags & Clip::kText) == 0) {
            remoteClipboardAvailable_ = false;
            remoteClipboardNeedsRequest_ = false;
            clipboardRequestObsolete_ = clipboardRequestAuthority_ != nullptr;
            clearExtendedClipboardSnapshot();
        }
        clearClipboardOfferLocked();
        uint32_t caps = Clip::kCaps | Clip::kText | Clip::kNotify | Clip::kProvide;
        if (!config_.vncViewOnly) caps |= Clip::kRequest | Clip::kPeek;
        const auto packet = Clip::buildControl(caps);
        return writeBytes(packet.data(), packet.size(), error);
    }
    const bool peerSupportsText = (clipboardPeerFlags_ & (Clip::kCaps | Clip::kText)) == (Clip::kCaps | Clip::kText);
    const auto action = message.flags & Clip::kActionMask;
    // Even without current Text capability, an old Text reply can retire
    // the outstanding reservation. Only a current capability may deliver.
    if (!peerSupportsText && (action != Clip::kProvide || !clipboardRequestAuthority_)) return true;
    switch (action) {
        case Clip::kNotify:
            clearExtendedClipboardSnapshot();
            remoteClipboardAvailable_ = (message.flags & Clip::kText) != 0;
            remoteClipboardNeedsRequest_ = remoteClipboardAvailable_;
            clipboardRequestObsolete_ = clipboardRequestAuthority_ != nullptr;
            return requestRemoteClipboardLocked(error);
        case Clip::kProvide: {
            if ((message.flags & Clip::kText) == 0) return true;
            expireClipboardRequestLocked(nowMs());
            auto requested = std::move(clipboardRequestAuthority_);
            const bool current = peerSupportsText && !clipboardRequestObsolete_ && clipboardReceiveAuthorized(requested);
            clipboardRequestObsolete_ = false;
            clipboardRequestDeadlineMs_ = 0;
            clipboardReceivePaused_.store(false, std::memory_order_release);
            std::string text;
            if (current && Clip::decodeProvide(body, text)) {
                storeRemoteClipboard(std::move(text), std::move(requested));
            }
            return requestRemoteClipboardLocked(error);
        }
        case Clip::kRequest:
        case Clip::kPeek: {
            const auto canSend = [&] {
                return clipboardSendAllowed() && clipboardOfferAuthority_ && clipboardOfferAuthority_();
            };
            if (!canSend()) {
                clearClipboardOfferLocked();
                return true;
            }
            bool sent = true;
            if ((message.flags & (Clip::kRequest | Clip::kText)) == (Clip::kRequest | Clip::kText) &&
                (clipboardPeerFlags_ & Clip::kProvide)) {
                sent = writeBytes(clipboardOfferPacket_.data(), clipboardOfferPacket_.size(), error, 10000, canSend);
            } else if ((message.flags & Clip::kPeek) && (clipboardPeerFlags_ & Clip::kNotify)) {
                const auto packet = Clip::buildControl(Clip::kNotify | Clip::kText);
                sent = writeBytes(packet.data(), packet.size(), error, 10000, canSend);
            }
            if (!sent && error == VncTransport::kWriteAdmissionRevoked) {
                clearClipboardOfferLocked();
                error.clear();
                return true;
            }
            return sent;
        }
        default:
            return true;
    }
}

bool VncRfbEngine::receiveUltraVncMonitorInfo(std::string& error) {
    uint8_t payload[3] = {0};
    if (!readBytes(payload, sizeof(payload), idleTimeoutMs_, error)) return false;
    uint8_t count = 0;
    if (!VncRfbProtocol::parseUltraVncMonitorInfo(payload, sizeof(payload), count)) {
        error = "UltraVNC monitor-info payload is malformed";
        return false;
    }
    monitorCount_.store(static_cast<int>(count), std::memory_order_release);
    const int current = currentMonitor_.load(std::memory_order_acquire);
    if (count == 0) {
        currentMonitor_.store(-1, std::memory_order_release);
    } else if (current < 0 || current >= static_cast<int>(count)) {
        currentMonitor_.store(0, std::memory_order_release);
    }
    VNC_DIAG_INFO("[VNC-DIAG] UltraVNC monitor catalog count=%{public}d", count);
    return true;
}

bool VncRfbEngine::readReason(std::string& reason, std::string& error) {
    uint32_t length = 0;
    if (!readU32(length, config_.vncAuthTimeoutMs, error)) return false;
    if (length > kMaxReasonBytes) {
        error = "VNC failure reason is too long";
        return false;
    }
    reason.assign(length, '\0');
    if (length > 0 && !readBytes(reinterpret_cast<uint8_t*>(reason.data()), reason.size(),
                                  config_.vncAuthTimeoutMs, error)) return false;
    return true;
}

bool VncRfbEngine::readU8(uint8_t& value, int timeoutMs, std::string& error) {
    return readBytes(&value, 1, timeoutMs, error);
}

bool VncRfbEngine::readU16(uint16_t& value, int timeoutMs, std::string& error) {
    uint8_t bytes[2] = {0};
    if (!readBytes(bytes, sizeof(bytes), timeoutMs, error)) return false;
    value = static_cast<uint16_t>((bytes[0] << 8) | bytes[1]);
    return true;
}

bool VncRfbEngine::readU32(uint32_t& value, int timeoutMs, std::string& error) {
    uint8_t bytes[4] = {0};
    if (!readBytes(bytes, sizeof(bytes), timeoutMs, error)) return false;
    value = (static_cast<uint32_t>(bytes[0]) << 24) |
            (static_cast<uint32_t>(bytes[1]) << 16) |
            (static_cast<uint32_t>(bytes[2]) << 8) | bytes[3];
    return true;
}

bool VncRfbEngine::readI32(int32_t& value, int timeoutMs, std::string& error) {
    uint32_t raw = 0;
    if (!readU32(raw, timeoutMs, error)) return false;
    value = static_cast<int32_t>(raw);
    return true;
}

bool VncRfbEngine::readBytes(uint8_t* data, size_t size, int timeoutMs, std::string& error) {
    if (!checkControlDeadlines(error)) return false;
    // Control budgets are dynamic: a timely consumer can complete during
    // this read. Transport must recheck the provider rather than freeze its
    // current (possibly shorter) remainder as the ordinary read deadline.
    if (!transport_.readExact(data, size, timeoutMs, error)) {
        checkControlDeadlines(error);
        return false;
    }
    wireReadBytes_.fetch_add(static_cast<uint64_t>(size), std::memory_order_relaxed);
    return true;
}

bool VncRfbEngine::readPayloadBytes(uint8_t* data, size_t size, std::string& error) {
    if (!checkControlDeadlines(error)) return false;
    if (!transport_.readStream(data, size, ioTimeoutMs_, error)) {
        checkControlDeadlines(error);
        return false;
    }
    wireReadBytes_.fetch_add(static_cast<uint64_t>(size), std::memory_order_relaxed);
    return true;
}

bool VncRfbEngine::writeBytes(const uint8_t* data, size_t size, std::string& error, uint32_t budgetMs,
                              const std::function<bool()>& admitMessage) {
    const auto ordinaryDeadline = nowMs() + budgetMs;
    std::unique_lock<std::timed_mutex> lock(writeMutex_, std::defer_lock);
    int ordinaryRemainingMs = 0;
    for (;;) {
        if (stopRequested_.load(std::memory_order_acquire) || networkGenerationInvalidated()) {
            error = "E-VNC-CERT-CANCELLED"; return false;
        }
        if (admitMessage && !admitMessage()) {
            error = VncTransport::kWriteAdmissionRevoked;
            return false;
        }
        auto deadline = ordinaryDeadline;
        const auto control = ioControlDeadline();
        if (control) deadline = std::min(deadline, control);
        const auto current = nowMs();
        if (current >= deadline) { error = "VNC write lock timed out [E-VNC-CONTROL-WRITE-TIMEOUT]"; return false; }
        const auto remainingMs = static_cast<int>(std::min<uint64_t>(deadline-current, 10000));
        if (lock.try_lock_for(std::chrono::milliseconds(std::min(remainingMs,25)))) {
            const auto acquired = nowMs();
            ordinaryRemainingMs = acquired < ordinaryDeadline ?
                static_cast<int>(std::min<uint64_t>(ordinaryDeadline-acquired, 10000)) : 0;
            break;
        }
    }
    if (ordinaryRemainingMs <= 0) { error = "VNC write timed out"; return false; }
    if (!transport_.writeAll(data, size, error, ordinaryRemainingMs, {}, admitMessage)) return false;
    wireWriteBytes_.fetch_add(static_cast<uint64_t>(size), std::memory_order_relaxed);
    return true;
}

bool VncRfbEngine::writeU16(uint16_t value, std::string& error) {
    const uint8_t bytes[2] = {static_cast<uint8_t>(value >> 8), static_cast<uint8_t>(value)};
    return writeBytes(bytes, sizeof(bytes), error);
}

bool VncRfbEngine::writeU32(uint32_t value, std::string& error) {
    const uint8_t bytes[4] = {static_cast<uint8_t>(value >> 24), static_cast<uint8_t>(value >> 16),
                              static_cast<uint8_t>(value >> 8), static_cast<uint8_t>(value)};
    return writeBytes(bytes, sizeof(bytes), error);
}

bool VncRfbEngine::writeI32(int32_t value, std::string& error) {
    return writeU32(static_cast<uint32_t>(value), error);
}

bool VncRfbEngine::startPresentation() {
    if (!rawFrames_) return true;
    if (presenter_.joinable()) return true;
    if (stopRequested_.load(std::memory_order_acquire)) return false;
    {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        presenterDone_ = false;
    }
    try {
        presenter_ = std::thread(&VncRfbEngine::presentFrames, this);
    } catch (const std::exception&) {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        presenterDone_ = true;
        workerStateCv_.notify_all();
        return false;
    }
    return true;
}

void VncRfbEngine::presentFrames() {
    {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        presenterId_ = std::this_thread::get_id();
    }
    struct Done {
        VncRfbEngine* engine;
        ~Done() {
            {
                std::lock_guard<std::mutex> lock(engine->workerStateMutex_);
                engine->presenterDone_ = true; engine->presenterId_ = {};
            }
            engine->workerStateCv_.notify_all();
        }
    } done {this};
    for (;;) {
        auto frame = rawFrames_->waitTake();
        if (!frame) break;
        std::function<VncOperationResult(std::shared_ptr<const VncMedia::RawFrameLease>)> callback;
        {
            std::lock_guard<std::mutex> lock(callbackMutex_);
            callback = ownedFrameCallback_;
        }
        if (callback && !stopRequested_.load(std::memory_order_acquire) && !networkGenerationInvalidated() &&
            workspaceFrameTargetCurrent(frame->borrowedView().workspaceRfbTarget)) {
            try {
                const auto result = callback(frame);
                if (!result.accepted()) {
                    if (result.status == VncOperationStatus::StaleGeneration) {
                        stopForMedia(ConnectionState::DISCONNECTED,
                            "VNC 画面消费者已失效 [E-VNC-PRESENT-STALE]");
                    } else {
                        stopForMedia(ConnectionState::ERROR,
                            "VNC 画面消费者失败 [E-VNC-PRESENT-CONSUMER]");
                    }
                    frame.reset(); rawFrames_->complete();
                    break;
                }
                std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
                const auto completed = nowMs();
                if (!stopRequested_.load(std::memory_order_acquire) && monitorPresentationFence_ &&
                    (!monitorSwitchDeadlineMs_.load(std::memory_order_acquire) ||
                     completed < monitorSwitchDeadlineMs_.load(std::memory_order_acquire)) &&
                    frame->scope().presentation >= monitorPresentationFence_ &&
                    monitorPresentationGeneration_ == monitorSwitchGeneration_.load(std::memory_order_relaxed) &&
                    pendingMonitor_.load(std::memory_order_relaxed) >= 0 &&
                    monitorSwitchFencePhase_.load(std::memory_order_relaxed) == 2) {
                    currentMonitor_.store(pendingMonitor_.exchange(-1, std::memory_order_acq_rel), std::memory_order_release);
                    monitorSwitchFencePhase_.store(0, std::memory_order_release);
                    monitorSwitchInputBlocked_.store(false, std::memory_order_release);
                    monitorPresentationFence_ = 0; monitorSwitchLastResult_ = "confirmed";
                    monitorSwitchDeadlineMs_.store(0, std::memory_order_release);
                    flowResumeRequested_.store(true, std::memory_order_release);
                }
                if (!stopRequested_.load(std::memory_order_acquire) && refreshPresentationFence_ &&
                    frame->scope().presentation >= refreshPresentationFence_) {
                    refreshPresentationFence_ = 0;
                    publishRefreshPresentation(completed);
                }
            }
            catch (...) {
                stopForMedia(ConnectionState::ERROR, "VNC 画面呈现失败 [E-VNC-PRESENT]");
            }
        }
        // Release actual ownership before publishing the budget as available.
        frame.reset();
        rawFrames_->complete();
    }
}

// Whether the host's first picture was itself black separates a capture problem from a display one.
// Only the painted area counts: an unpainted part of the framebuffer says nothing about the capture.
void VncRfbEngine::sampleFirstPixels(int left, int top, int right, int bottom) {
    constexpr int kColumns = 16, kRows = 9, kLitThreshold = 16;
    const int width = right - left, height = bottom - top;
    if (framebufferWidth_ <= 0 || framebufferHeight_ <= 0 || width <= 0 || height <= 0) return;
    const size_t stride = static_cast<size_t>(framebufferWidth_) * 4;
    int lit = 0, sampled = 0;
    for (int row = 0; row < kRows; ++row) {
        for (int column = 0; column < kColumns; ++column) {
            const size_t y = static_cast<size_t>(top) + static_cast<size_t>((row * 2 + 1) * height / (kRows * 2));
            const size_t x = static_cast<size_t>(left) + static_cast<size_t>((column * 2 + 1) * width / (kColumns * 2));
            const size_t offset = y * stride + x * 4;
            if (offset + 3 > framebuffer_.size()) continue;
            ++sampled;
            if (framebuffer_[offset] >= kLitThreshold || framebuffer_[offset + 1] >= kLitThreshold ||
                framebuffer_[offset + 2] >= kLitThreshold) ++lit;
        }
    }
    diagFirstFrameSamples_.store(sampled, std::memory_order_relaxed);
    diagFirstFrameLitSamples_.store(lit, std::memory_order_relaxed);
}

void VncRfbEngine::emitFrame(int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight) {
    const auto target = observedWorkspaceTarget_.value_or(WorkspaceRfbFrameTarget{});
    if (!workspaceFrameTargetCurrent(target)) return;
    VideoFrameCallback callback;
    {
        std::lock_guard<std::mutex> lock(callbackMutex_);
        callback = frameCallback_;
    }
    if ((!callback && !rawFrames_) || framebuffer_.empty()) {
        VNC_DIAG_WARN("[VNC-DIAG] frame emission skipped callback=%{public}d framebufferBytes=%{public}zu",
                    callback ? 1 : 0, framebuffer_.size());
        return;
    }
    VideoFrame frame;
    frame.data = framebuffer_.data();
    frame.size = framebuffer_.size();
    frame.width = framebufferWidth_;
    frame.height = framebufferHeight_;
    frame.codec = CodecType::RAW_BGRA;
    frame.timestamp = nowMs();
    frame.isKeyFrame = dirtyX < 0;
    frame.display = 0;
    frame.stride = framebufferWidth_ * 4;
    frame.dirtyX = dirtyX;
    frame.dirtyY = dirtyY;
    frame.dirtyWidth = dirtyWidth;
    frame.dirtyHeight = dirtyHeight;
    frame.colorDepth = effectiveColorDepth_;
    frame.sourceEncoding = effectiveEncoding_;
    frame.sourceHasJpeg = effectiveFrameHasJpeg_;
    frame.workspaceRfbTarget = target;
    ++diagFrames_;
    if (diagFrames_ <= 8 || diagFrames_ % 60 == 0) {
        VNC_DIAG_INFO(
                    "[VNC-DIAG] frame emitted count=%{public}llu size=%{public}zu framebuffer=%{public}dx%{public}d dirty=%{public}d,%{public}d %{public}dx%{public}d",
                    static_cast<unsigned long long>(diagFrames_), frame.size, frame.width, frame.height,
                    frame.dirtyX, frame.dirtyY, frame.dirtyWidth, frame.dirtyHeight);
    }
    if (rawFrames_) {
        if (stopRequested_.load(std::memory_order_acquire) || networkGenerationInvalidated()) return;
        std::string error;
        if (!rawFrames_->submit(frame, rawScope_, error) && !stopRequested_.load(std::memory_order_acquire)) {
            stopForMedia(ConnectionState::ERROR, "VNC 画面队列失败 [E-VNC-QUEUE]");
        }
    } else {
        callback(frame);
    }
}

bool VncRfbEngine::validRectangle(int x, int y, int width, int height) const {
    if (x < 0 || y < 0 || width <= 0 || height <= 0) return false;
    if (x > framebufferWidth_ || y > framebufferHeight_) return false;
    return width <= framebufferWidth_ - x && height <= framebufferHeight_ - y;
}

bool VncRfbEngine::resizeFramebuffer(int width, int height, std::string& error) {
    size_t bytes = 0;
    if (width <= 0 || height <= 0 || width > kMaxFramebufferEdge || height > kMaxFramebufferEdge ||
        static_cast<size_t>(width) * static_cast<size_t>(height) > kMaxDesktopPixels ||
        !checkedPixelBytes(width, height, 4, bytes)) {
        error = "VNC DesktopSize exceeds the safe limit";
        return false;
    }
    try {
        framebuffer_.assign(bytes, 0);
    } catch (const std::bad_alloc&) {
        error = "VNC framebuffer allocation failed";
        return false;
    }
    framebufferWidth_ = width;
    framebufferHeight_ = height;
    {
        std::lock_guard<std::mutex> lock(pointerMoveMutex_);
        pendingPointerMove_.reset();
        pointerMovePending_.store(false, std::memory_order_release);
        pointerBounds_.store((uint64_t{static_cast<uint32_t>(width)} << 32) | static_cast<uint32_t>(height),
            std::memory_order_release);
    }
    flowRegionChanged_ = true;
    if (rawFrames_) {
        ++rawScope_.display;
        ++rawScope_.presentation;
    }
    return true;
}

uint32_t VncRfbEngine::decodePixel(const uint8_t* data) const {
    if (data == nullptr) return 0;
    const size_t bytes = serverPixelFormat_.bitsPerPixel / 8;
    uint32_t value = 0;
    if (serverPixelFormat_.bigEndian) {
        for (size_t index = 0; index < bytes; ++index) value = (value << 8) | data[index];
    } else {
        for (size_t index = 0; index < bytes; ++index) {
            value |= static_cast<uint32_t>(data[index]) << (index * 8);
        }
    }
    const uint32_t red = (value >> serverPixelFormat_.redShift) & serverPixelFormat_.redMax;
    const uint32_t green = (value >> serverPixelFormat_.greenShift) & serverPixelFormat_.greenMax;
    const uint32_t blue = (value >> serverPixelFormat_.blueShift) & serverPixelFormat_.blueMax;
    const uint32_t r = red * 255 / serverPixelFormat_.redMax;
    const uint32_t g = green * 255 / serverPixelFormat_.greenMax;
    const uint32_t b = blue * 255 / serverPixelFormat_.blueMax;
    return b | (g << 8) | (r << 16) | 0xFF000000;
}

bool VncRfbEngine::useQemuPhysicalKeys() {
    // A late acknowledgement must not change how a held key is released.
    auto pending = PhysicalKeyMode::AwaitingPeer;
    return !physicalKeyMode_.compare_exchange_strong(pending, PhysicalKeyMode::Standard) &&
        pending == PhysicalKeyMode::Qemu;
}

void VncRfbEngine::sendKey(uint32_t keyCode, bool pressed) {
    if (config_.vncViewOnly || state() != ConnectionState::CONNECTED ||
        monitorSwitchInputBlocked() || orderedInputFault_.load()) return;
    const auto packet = VncRfbProtocol::buildPhysicalKeyEvent(keyCode, pressed, useQemuPhysicalKeys());
    if (packet.length == 0) return;
    std::string error;
    if (!writeBytes(packet.bytes.data(), packet.length, error)) {
        VNC_DIAG_WARN("[VNC-DIAG] RFB KeyEvent write failed: %{public}s", error.c_str());
        // A lost key-up holds the key on the host, and a partial write breaks the stream.
        stopForInputWrite();
    }
}

std::pair<int, int> VncRfbEngine::pointerBounds() const {
    const uint64_t packed = pointerBounds_.load(std::memory_order_acquire);
    return {static_cast<int>(packed >> 32), static_cast<int>(packed & 0xffffffffU)};
}

void VncRfbEngine::clearPendingPointerMove() {
    std::lock_guard<std::mutex> lock(pointerMoveMutex_);
    pendingPointerMove_.reset();
    pointerMovePending_.store(false, std::memory_order_release);
}

bool VncRfbEngine::flushPendingPointerMove(std::string& error) {
    if (!pointerMovePending_.load(std::memory_order_acquire)) return true;
    // A button write already in progress owns the pointer ordering boundary.
    std::unique_lock<std::mutex> ordered(inputMutex_, std::try_to_lock);
    if (!ordered) return true;
    std::unique_lock<std::timed_mutex> writer(writeMutex_, std::try_to_lock);
    if (!writer || !transport_.socketWritableNow()) return true;
    std::optional<std::pair<int, int>> point;
    {
        std::lock_guard<std::mutex> lock(pointerMoveMutex_);
        point.swap(pendingPointerMove_);
        pointerMovePending_.store(false, std::memory_order_release);
    }
    if (!point || monitorSwitchInputBlocked()) return true;
    const auto [width, height] = pointerBounds();
    const auto packet = VncRfbProtocol::buildPointerEvent(buttonMask_,
        std::clamp(point->first, 0, std::max(0, width - 1)),
        std::clamp(point->second, 0, std::max(0, height - 1)),
        extendedMouseButtons_.load(std::memory_order_acquire));
    // A partial write invalidates RFB framing. The I/O owner closes this
    // connection rather than retrying a potentially delivered prefix.
    if (!transport_.writeAll(packet.data(), packet.size(), error, ioTimeoutMs_)) return false;
    wireWriteBytes_.fetch_add(packet.size(), std::memory_order_relaxed);
    return true;
}

void VncRfbEngine::sendMouse(int x, int y, MouseButton button, bool pressed) {
    if (config_.vncViewOnly || state() != ConnectionState::CONNECTED ||
        monitorSwitchInputBlocked()) return;
    if (static_cast<int>(button) < 0) {
        std::lock_guard<std::mutex> lock(pointerMoveMutex_);
        if (!monitorSwitchInputBlocked() && !stopRequested_.load(std::memory_order_acquire)) {
            pendingPointerMove_.emplace(x, y);
            pointerMovePending_.store(true, std::memory_order_release);
        }
        return;
    }
    std::lock_guard<std::mutex> lock(inputMutex_);
    clearPendingPointerMove();
    const auto [width, height] = pointerBounds();
    x = std::clamp(x, 0, std::max(0, width - 1));
    y = std::clamp(y, 0, std::max(0, height - 1));
    // Logical mask: bits 0..2 = L/M/R, bit 7 = button 8 (Back), bit 8 = button 9 (Forward). Forward reaches the
    // server only through ExtendedMouseButtons; without the acknowledgement it is dropped as before.
    const bool extended = extendedMouseButtons_.load(std::memory_order_acquire);
    const int bit = button == MouseButton::LEFT ? 1 :
                    (button == MouseButton::MIDDLE ? 2 :
                     (button == MouseButton::RIGHT ? 4 :
                      (button == MouseButton::BACK ? VncRfbProtocol::kPointerBackBit :
                       (button == MouseButton::FORWARD && extended ? VncRfbProtocol::kPointerForwardBit : 0))));
    if (bit == 0) return;
    if (pressed) buttonMask_ |= bit;
    else buttonMask_ &= ~bit;
    const std::vector<uint8_t> packet = VncRfbProtocol::buildPointerEvent(
        buttonMask_, x, y, extendedMouseButtons_.load(std::memory_order_acquire));
    std::string error;
    if (!writeBytes(packet.data(), packet.size(), error)) {
        VNC_DIAG_WARN("[VNC-DIAG] RFB PointerEvent write failed: %{public}s", error.c_str());
    }
}

int VncRfbEngine::wheelBurstButtonMask() const {
    // Wheel bursts use the classic 6-byte form. With ExtendedMouseButtons bit 7 marks the extended form, so only the
    // primary buttons are preserved there; a side button held during a wheel turn is rare and is re-sent on release.
    return extendedMouseButtons_.load(std::memory_order_acquire) ? (buttonMask_ & 0x07) : buttonMask_;
}

void VncRfbEngine::sendMouseWheel(int x, int y, int delta) {
    if (config_.vncViewOnly || state() != ConnectionState::CONNECTED || delta == 0 ||
        monitorSwitchInputBlocked()) return;
    std::lock_guard<std::mutex> lock(inputMutex_);
    // Keep a logical wheel burst contiguous on the RFB stream and pay for one
    // socket/TLS write instead of up to 128 tiny writes.  This also prevents a
    // pipelined framebuffer request from landing between wheel down/up pairs.
    clearPendingPointerMove();
    const auto [width, height] = pointerBounds();
    const std::vector<uint8_t> packets = VncRfbProtocol::buildPointerWheelBurst(
        wheelBurstButtonMask(), x, y, delta, width, height);
    std::string error;
    if (!packets.empty() && !writeBytes(packets.data(), packets.size(), error)) {
        VNC_DIAG_WARN("[VNC-DIAG] RFB wheel burst write failed: %{public}s", error.c_str());
    }
}

void VncRfbEngine::sendMouseHorizontalWheel(int x, int y, int delta) {
    if (config_.vncViewOnly || state() != ConnectionState::CONNECTED || delta == 0 ||
        monitorSwitchInputBlocked()) return;
    std::lock_guard<std::mutex> lock(inputMutex_);
    clearPendingPointerMove();
    const auto [width, height] = pointerBounds();
    const std::vector<uint8_t> packets = VncRfbProtocol::buildPointerHorizontalWheelBurst(
        wheelBurstButtonMask(), x, y, delta, width, height);
    std::string error;
    if (!packets.empty() && !writeBytes(packets.data(), packets.size(), error)) {
        VNC_DIAG_WARN("[VNC-DIAG] RFB horizontal wheel burst write failed: %{public}s", error.c_str());
    }
}

void VncRfbEngine::sendText(const std::string& text) {
    (void)sendTextAccepted(text);
}

bool VncRfbEngine::sendTextAccepted(const std::string& text) {
    if (text.empty() || !VncRfbProtocol::canSendTextInput(
        config_.vncViewOnly, config_.vncClipboardEnabled,
        state() == ConnectionState::CONNECTED) || monitorSwitchInputBlocked() || orderedInputFault_.load()) {
        return false;
    }
    std::vector<uint8_t> packet;
    std::string error;
    if (!VncRfbProtocol::buildTextKeyEvents(text, packet, error)) {
        VNC_DIAG_WARN("[VNC-DIAG] text input rejected: %{public}s", error.c_str());
        return false;
    }
    if (!packet.empty()) {
        if (writeBytes(packet.data(), packet.size(), error)) return true;
        // A failed TCP write may have delivered a prefix. Never replay on this transport.
        stopForInputWrite();
    }
    return false;
}

bool VncRfbEngine::sendKeyEvents(const std::vector<RemoteKeyEvent>& events) {
    if (events.empty() || events.size() > 32 || config_.vncViewOnly ||
        state() != ConnectionState::CONNECTED || monitorSwitchInputBlocked() || orderedInputFault_.load()) return false;
    std::vector<uint8_t> packet;
    packet.reserve(events.size() * 12);
    const bool qemu = useQemuPhysicalKeys();
    for (const auto& event : events) {
        const auto key = VncRfbProtocol::buildPhysicalKeyEvent(event.keyCode, event.pressed, qemu);
        if (key.length == 0) return false;
        packet.insert(packet.end(), key.bytes.begin(), key.bytes.begin() + key.length);
    }
    std::string error;
    if (writeBytes(packet.data(), packet.size(), error)) return true;
    stopForInputWrite(); return false;
}

bool VncRfbEngine::clipboardSendAllowed() const {
    return !config_.vncViewOnly && config_.vncClipboardEnabled &&
        state() == ConnectionState::CONNECTED && !monitorSwitchInputBlocked() &&
        !stopRequested_.load(std::memory_order_acquire) && !networkGenerationInvalidated();
}

void VncRfbEngine::clearClipboardOfferLocked() {
    if (!clipboardOfferPacket_.empty()) {
        OPENSSL_cleanse(clipboardOfferPacket_.data(), clipboardOfferPacket_.size());
        clipboardOfferPacket_.clear();
    }
    clipboardOfferAuthority_ = {};
}

bool VncRfbEngine::sendClipboard(const uint8_t* data, uint32_t len) {
    return sendClipboardImpl(data, len, {});
}

bool VncRfbEngine::sendClipboardAuthorized(
    const uint8_t* data, uint32_t len, std::function<bool()> stillAuthorized) {
    return stillAuthorized && sendClipboardImpl(data, len, std::move(stillAuthorized));
}

bool VncRfbEngine::sendClipboardImpl(
    const uint8_t* data, uint32_t len, std::function<bool()> stillAuthorized) {
    namespace Clip = VncRfbProtocol::Clipboard;
    if ((data == nullptr && len != 0) || len > 65536 || !clipboardSendAllowed()) return false;
    std::lock_guard<std::mutex> lock(clipboardWireMutex_);
    const auto canSend = [&] { return clipboardSendAllowed() && (!stillAuthorized || stillAuthorized()); };
    if (!canSend()) return false;
    clearClipboardOfferLocked();
    if (stillAuthorized && (clipboardPeerFlags_ & Clip::kCaps) && !(clipboardPeerFlags_ & Clip::kText)) {
        return false;
    }
    const auto onSent = [&] {
        remoteClipboardAvailable_ = false;
        remoteClipboardNeedsRequest_ = false;
        clipboardRequestObsolete_ = clipboardRequestAuthority_ != nullptr;
    };

    if (stillAuthorized &&
        (clipboardPeerFlags_ & (Clip::kText | Clip::kProvide)) == (Clip::kText | Clip::kProvide)) {
        std::string wire;
        const auto source = len ? std::string_view(reinterpret_cast<const char*>(data), len) : std::string_view{};
        if (Clip::makeWireText(source, wire)) {
            const bool immediate = wire.size() <= clipboardPeerUnsolicitedBytes_;
            if (immediate || (clipboardPeerFlags_ & Clip::kNotify)) {
                auto provide = Clip::buildProvide(wire);
                secureClear(wire);
                if (!provide.empty()) {
                    const auto notify = immediate ? std::vector<uint8_t>{} : Clip::buildControl(Clip::kNotify | Clip::kText);
                    const auto& packet = immediate ? provide : notify;
                    std::string error;
                    const bool sent = writeBytes(packet.data(), packet.size(), error, 10000, canSend);
                    if (!sent) {
                        OPENSSL_cleanse(provide.data(), provide.size());
                        if (error != VncTransport::kWriteAdmissionRevoked) stopForInputWrite();
                        return false;
                    }
                    onSent();
                    if (stillAuthorized()) {
                        clipboardOfferPacket_ = std::move(provide);
                        clipboardOfferAuthority_ = std::move(stillAuthorized);
                    } else {
                        OPENSSL_cleanse(provide.data(), provide.size());
                    }
                    return true;
                }
            }
        }
        secureClear(wire);
    }
    // A legacy caller must still place text on the wire immediately. It
    // does not grant a replayable offer for a future peer Request.
    std::vector<uint8_t> packet{6, 0, 0, 0};
    packet.reserve(8 + len);
    appendU32(packet, len);
    if (len != 0) packet.insert(packet.end(), data, data + len);
    std::string error;
    if (!writeBytes(packet.data(), packet.size(), error, 10000, canSend)) return false;
    onSent();
    return true;
}

ClipboardSnapshot VncRfbEngine::clipboardSnapshot() const {
    std::lock_guard<std::mutex> lock(clipboardMutex_);
    ClipboardSnapshot snapshot;
    snapshot.receivePaused = clipboardReceivePaused_.load(std::memory_order_acquire) &&
        clipboardReceiveAuthorized(std::atomic_load_explicit(&clipboardReceiveAuthority_, std::memory_order_acquire));
    if (!clipboardReady_.load(std::memory_order_acquire) ||
        (clipboardTextAuthority_ && !clipboardReceiveAuthorized(clipboardTextAuthority_))) return snapshot;
    snapshot.sequence = clipboardSequence_;
    snapshot.kind = clipboardText_.empty() ? "none" : "text";
    snapshot.text = clipboardText_;
    snapshot.ready = true;
    return snapshot;
}

std::string VncRfbEngine::clipboardText() const {
    return clipboardSnapshot().text;
}

bool VncRfbEngine::clipboardReady() const {
    return clipboardReady_.load(std::memory_order_acquire);
}

void VncRfbEngine::requestFrameRefresh() {
    if (state() == ConnectionState::CONNECTED) frameRefreshRequested_.store(true, std::memory_order_release);
}

int VncRfbEngine::monitorCount() const {
    return monitorCount_.load(std::memory_order_acquire);
}

int VncRfbEngine::currentMonitor() const {
    return currentMonitor_.load(std::memory_order_acquire);
}

int VncRfbEngine::pendingMonitor() const {
    return pendingMonitor_.load(std::memory_order_acquire);
}

uint64_t VncRfbEngine::monitorSwitchGeneration() const {
    return monitorSwitchGeneration_.load(std::memory_order_acquire);
}

bool VncRfbEngine::monitorSwitchInputBlocked() const {
    return monitorSwitchInputBlocked_.load(std::memory_order_acquire);
}

std::string VncRfbEngine::monitorSwitchLastResult() const {
    std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
    return monitorSwitchLastResult_;
}

bool VncRfbEngine::requestMonitorSwitch(int monitor) {
    if (monitor < 0 || monitor > 255 || state() != ConnectionState::CONNECTED ||
        monitorCount() <= 0 || monitor >= monitorCount()) return false;
    std::lock_guard<std::mutex> inputLock(inputMutex_);
    std::lock_guard<std::mutex> monitorLock(monitorSwitchMutex_);
    if (monitorSwitchInputBlocked_.load(std::memory_order_relaxed)) {
        // Coalesce a repeated request; do not create another network transaction.
        return monitor == pendingMonitor_.load(std::memory_order_relaxed);
    }
    buttonMask_ = 0;
    monitorSwitchGeneration_.fetch_add(1, std::memory_order_acq_rel);
    pendingMonitor_.store(monitor, std::memory_order_release);
    monitorSwitchInputBlocked_.store(true, std::memory_order_release);
    monitorPresentationFence_ = 0;
    monitorSwitchLastResult_ = "queued";
    monitorSwitchDeadlineMs_.store(nowMs() + VncFlow::kDeadlineMs, std::memory_order_release);
    monitorSwitchFencePhase_.store(3, std::memory_order_release);
    return true;
}

const char* vncHandshakePhaseName(VncHandshakePhase phase) {
    switch (phase) {
        case VncHandshakePhase::TcpConnect: return "tcp_connect";
        case VncHandshakePhase::Tls: return "tls";
        case VncHandshakePhase::Banner: return "banner";
        case VncHandshakePhase::SecurityTypes: return "security_types";
        case VncHandshakePhase::Auth: return "auth";
        case VncHandshakePhase::SecurityResult: return "security_result";
        case VncHandshakePhase::ServerInit: return "server_init";
        case VncHandshakePhase::FirstUpdate: return "first_update";
        case VncHandshakePhase::Streaming: return "streaming";
        case VncHandshakePhase::Idle:
        default: return "idle";
    }
}

void VncRfbEngine::setPhase(VncHandshakePhase phase) {
    handshakePhase_.store(static_cast<int>(phase), std::memory_order_release);
}

VncHandshakePhase VncRfbEngine::handshakePhase() const {
    return static_cast<VncHandshakePhase>(handshakePhase_.load(std::memory_order_acquire));
}

std::string VncRfbEngine::phaseTimeoutCode() const {
    std::string name = vncHandshakePhaseName(handshakePhase());
    for (char& c : name) c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
    return "E-VNC-PHASE-" + name + "-TIMEOUT";
}

VncEngineRuntimeDiagnostics VncRfbEngine::runtimeDiagnostics() const {
    VncEngineRuntimeDiagnostics diagnostics;
    diagnostics.wireReadBytes = wireReadBytes_.load(std::memory_order_relaxed);
    diagnostics.wireWriteBytes = wireWriteBytes_.load(std::memory_order_relaxed);
    diagnostics.serverMessages = diagServerMessages_.load(std::memory_order_relaxed);
    diagnostics.framebufferUpdates = diagFramebufferUpdates_.load(std::memory_order_relaxed);
    diagnostics.framebufferRequests = diagFramebufferRequests_.load(std::memory_order_relaxed);
    diagnostics.deferredRequests = diagDeferredRequests_.load(std::memory_order_relaxed);
    diagnostics.serverTimeouts = diagTimeouts_.load(std::memory_order_relaxed);
    diagnostics.requestReissues = diagRequestReissues_.load(std::memory_order_relaxed);
    diagnostics.securityTypesOffered = diagSecurityTypesOffered_.load(std::memory_order_relaxed);
    diagnostics.firstPixelOverdue = diagFirstPixelOverdue_.load(std::memory_order_acquire);
    diagnostics.firstFrameSamples = diagFirstFrameSamples_.load(std::memory_order_relaxed);
    diagnostics.firstFrameLitSamples = diagFirstFrameLitSamples_.load(std::memory_order_relaxed);
    diagnostics.flowAdvertised = diagFlowAdvertised_.load(std::memory_order_acquire);
    diagnostics.flowMode = diagFlowMode_.load(std::memory_order_relaxed);
    diagnostics.flowPeerContinuous = diagFlowPeerContinuous_.load(std::memory_order_relaxed);
    diagnostics.flowFenceConfirmed = diagFlowFenceConfirmed_.load(std::memory_order_relaxed);
    diagnostics.rawQueueAvailable = static_cast<bool>(rawFrames_);
    if (rawFrames_) {
        const auto queue = rawFrames_->statistics();
        diagnostics.rawQueueSubmitted = queue.submitted;
        diagnostics.rawQueueDequeued = queue.delivered;
        diagnostics.rawQueueSuperseded = queue.superseded;
        diagnostics.rawQueueRejected = queue.rejected;
        diagnostics.rawQueueCopiedBytes = queue.copiedBytes;
        diagnostics.rawQueuePendingBytes = queue.pendingBytes;
        diagnostics.rawQueueInFlightBytes = queue.inFlightBytes;
        diagnostics.rawQueuePeakOwnedBytes = queue.peakOwnedBytes;
    }
    diagnostics.serverInitWidth = serverInitWidth_.load(std::memory_order_relaxed);
    diagnostics.serverInitHeight = serverInitHeight_.load(std::memory_order_relaxed);
    diagnostics.phase = handshakePhase_.load(std::memory_order_acquire);
    diagnostics.securityType = selectedSecurityType_.load(std::memory_order_relaxed);
    // negotiatedMinor_/appleRfb889_ are written once during the banner phase.
    if (diagnostics.phase > static_cast<int>(VncHandshakePhase::Banner)) {
        diagnostics.rfbMinor = negotiatedMinor_;
        diagnostics.appleRfb = appleRfb889_;
    }
    return diagnostics;
}

#if defined(RDP_NATIVE_CALLBACK_TESTING)
bool VncRfbEngine::negotiateForTesting(int socketFd, std::string& error) {
    transport_.adoptConnectedSocketForTesting(socketFd, networkGeneration_,
        std::shared_ptr<std::atomic_bool>(&stopRequested_, [](std::atomic_bool*) {}));
    return negotiateVersion(error) && negotiateSecurity(error);
}

bool VncRfbEngine::handshakeForTesting(int socketFd, std::string& error) {
    transport_.adoptConnectedSocketForTesting(socketFd, networkGeneration_,
        std::shared_ptr<std::atomic_bool>(&stopRequested_, [](std::atomic_bool*) {}));
    return handshake(error) && (readWorkspaceFrameTarget() || sendFramebufferUpdateRequest(false, error));
}

bool VncRfbEngine::receiveLoopForTesting(std::string& error) {
    return receiveLoop(error);
}

bool VncRfbEngine::advertiseFlowForTesting(std::string& error) {
    return sendPixelFormatAndEncodings(error);
}

bool VncRfbEngine::initializeUpdateStreamForTesting(int socketFd, int width, int height, bool jpegNegotiated) {
    transport_.adoptConnectedSocketForTesting(socketFd, networkGeneration_,
        std::shared_ptr<std::atomic_bool>(&stopRequested_, [](std::atomic_bool*) {}));
    ioTimeoutMs_ = 100;
    idleTimeoutMs_ = 100;
    jpegNegotiated_ = jpegNegotiated;
    std::string error;
    return resizeFramebuffer(width, height, error);
}

bool VncRfbEngine::receiveUpdateForTesting(bool& requestPipelined, std::string& error) {
    return receiveFramebufferUpdate(requestPipelined, error);
}

void VncRfbEngine::armMonitorSwitchForTesting(int monitor, int fencePhase) {
    std::lock_guard<std::mutex> lock(monitorSwitchMutex_);
    monitorSwitchGeneration_.fetch_add(1, std::memory_order_relaxed);
    monitorPresentationFence_ = 0;
    pendingMonitor_.store(monitor, std::memory_order_release);
    monitorSwitchInputBlocked_.store(true, std::memory_order_release);
    monitorSwitchFencePhase_.store(fencePhase, std::memory_order_release);
    fullRequestOutstanding_ = true;
}

bool VncRfbEngine::invokeFrameCallbackForTesting(const VideoFrame& frame, bool waitForPresentation) {
    if (frame.data == nullptr || frame.size == 0 || frame.width <= 0 ||
        frame.height <= 0) {
        return false;
    }
    if (!startPresentation()) return false;
    const uint64_t submitted = rawFrames_ ? rawFrames_->statistics().submitted : 0;
    framebuffer_.assign(frame.data, frame.data + frame.size);
    framebufferWidth_ = frame.width;
    framebufferHeight_ = frame.height;
    effectiveColorDepth_ = frame.colorDepth;
    effectiveEncoding_ = VncRfbProtocol::kRawEncoding;
    effectiveFrameHasJpeg_ = frame.sourceHasJpeg;
    emitFrame(frame.dirtyX, frame.dirtyY, frame.dirtyWidth, frame.dirtyHeight);
    if (rawFrames_ && waitForPresentation) {
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
        while (std::chrono::steady_clock::now() < deadline) {
            const auto stats = rawFrames_->statistics();
            if (stats.submitted > submitted && stats.pendingBytes == 0 && stats.inFlightBytes == 0) break;
            if (stopRequested_.load(std::memory_order_acquire)) break;
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
    }
    return true;
}

bool VncRfbEngine::startPresentationForTesting() { return startPresentation(); }
VncMedia::RawFrameQueue::Statistics VncRfbEngine::rawFrameQueueStatisticsForTesting() const {
    return rawFrames_ ? rawFrames_->statistics() : VncMedia::RawFrameQueue::Statistics{};
}

int VncRfbEngine::startWorkerForTesting(std::function<void()> callback) {
    if (!callback || worker_.joinable()) return -1;
    if (!startPresentation()) return -12;
    {
        std::lock_guard<std::mutex> lock(workerStateMutex_);
        workerDone_ = false;
    }
    try {
        worker_ = std::thread([this, callback = std::move(callback)]() mutable {
            {
                std::lock_guard<std::mutex> lock(workerStateMutex_);
                workerId_ = std::this_thread::get_id();
            }
            struct TestWorkerDone {
                VncRfbEngine* engine;
                ~TestWorkerDone() {
                    {
                        std::lock_guard<std::mutex> lock(engine->workerStateMutex_);
                        engine->workerDone_ = true;
                        engine->workerId_ = {};
                    }
                    engine->workerStateCv_.notify_all();
                }
            } done {this};
            struct TestCallbackRelease {
                VncRfbEngine* engine;
                ~TestCallbackRelease() { engine->releaseCallbacks(); }
            } release {this};
            callback();
        });
    } catch (const std::exception&) {
        {
            std::lock_guard<std::mutex> lock(workerStateMutex_);
            workerDone_ = true;
        }
        workerStateCv_.notify_all();
        return -12;
    }
    return 0;
}

void VncRfbEngine::setStopObserverForTesting(std::function<void()> observer) {
    std::lock_guard<std::mutex> lock(callbackMutex_);
    stopObserver_ = std::move(observer);
}
#endif


#if defined(RDP_NATIVE_CALLBACK_TESTING)
void VncRfbEngine::emitStateForTesting(
    ConnectionState state, const std::string& message) {
    setState(state, message);
}

uint32_t VncRfbEngine::keySymForHarmonyCodeForTesting(uint32_t keyCode) {
    return VncRfbProtocol::keySymForHarmonyCode(keyCode);
}
#endif

uint8_t VncRfbEngine::reverseBits(uint8_t value) {
    value = static_cast<uint8_t>(((value & 0xF0) >> 4) | ((value & 0x0F) << 4));
    value = static_cast<uint8_t>(((value & 0xCC) >> 2) | ((value & 0x33) << 2));
    return static_cast<uint8_t>(((value & 0xAA) >> 1) | ((value & 0x55) << 1));
}

bool VncRfbEngine::isTimeout(const std::string& error) {
    return error.find("timed out") != std::string::npos ||
        error.find("E-VNC-CERT-TLS-TIMEOUT") != std::string::npos;
}

void VncRfbEngine::stopForInputWrite() {
    orderedInputFault_.store(true, std::memory_order_release);
    // Only the I/O worker closes SSL/socket resources. Input callbacks may
    // fail while it is reading; signal cancellation and retain worker ownership.
    if (!stopRequested_.load(std::memory_order_acquire) && !networkGenerationInvalidated())
        stopForMedia(ConnectionState::ERROR, "VNC 输入写入失败 [E-VNC-INPUT-WRITE]");
}

void VncRfbEngine::stopForMedia(ConnectionState state, const char* message) {
    {
        std::lock_guard<std::mutex> lock(stateMessageMutex_);
        if (mediaTerminalMessage_.empty() ||
            (mediaTerminalState_ != ConnectionState::ERROR && state == ConnectionState::ERROR)) {
            mediaTerminalState_ = state; mediaTerminalMessage_ = message;
        }
    }
    requestStop();
    setState(state, message);
}

void VncRfbEngine::setState(ConnectionState state, const std::string& message) {
    std::string effective;
    {
        std::lock_guard<std::mutex> lock(stateMessageMutex_);
        effective = mediaTerminalMessage_.empty() ? message : mediaTerminalMessage_;
        if (!mediaTerminalMessage_.empty()) {
            state = mediaTerminalState_;
            if (state_.load(std::memory_order_relaxed) == state && lastStateMessage_ == effective) return;
        }
        // A poll that observes ERROR must already be able to read its reason,
        // even while the external state callback is delayed or reentrant.
        lastStateMessage_ = effective;
        state_.store(state, std::memory_order_release);
    }
    StateCallback callback;
    {
        std::lock_guard<std::mutex> lock(callbackMutex_);
        callback = stateCallback_;
    }
    if (callback) callback(state, effective);
}

void VncRfbEngine::clearSensitiveConfig() {
    {
        std::lock_guard<std::mutex> lock(clipboardWireMutex_);
        clearClipboardOfferLocked();
        clipboardPeerFlags_ = 0;
        clipboardPeerUnsolicitedBytes_ = 0;
        remoteClipboardAvailable_ = false;
        remoteClipboardNeedsRequest_ = false;
        clipboardRequestObsolete_ = false;
        clipboardRequestDeadlineMs_ = 0;
        clipboardRequestAuthority_.reset();
        clipboardReceivePaused_.store(false, std::memory_order_release);
    }
    std::atomic_store_explicit(&clipboardReceiveAuthority_, ClipboardAuthority{}, std::memory_order_release);
    {
        std::lock_guard<std::mutex> lock(clipboardMutex_);
        if (clipboardTextAuthority_) {
            secureClear(clipboardText_);
            clipboardTextAuthority_.reset();
            clipboardReady_.store(false, std::memory_order_release);
        }
    }
    secureClear(config_.password);
    secureClear(config_.privateKeyPem);
    secureClear(config_.privateKeyPassphrase);
    secureClear(config_.vncExpectedCertificateFingerprintSha256);
    secureClear(config_.vncExpectedRsaAesKeyFingerprintSha256);
}
