/**
 * rustdesk_bridge.h — RustDesk 协议适配器
 *
 * 双模式架构:
 *   RD_MODE_IPC (默认, 生产): Unix Domain Socket → rustdesk_helper 进程
 *     - AGPL 隔离: 主进程不链接 RustDesk core
 *     - 密码/密钥仅通过 IPC 加密通道传输
 *   RD_MODE_EXPERIMENTAL (RUSTDESK_EXPERIMENTAL 宏, 仅 dev):
 *     - 手写 TCP 握手骨架 (明文密码风险, 仅用于协议研究)
 *
 * RustDesk 采用 AGPL-3.0 许可证，推荐独立进程通信避免许可证传染。
 */

#ifndef RUSTDESK_BRIDGE_H
#define RUSTDESK_BRIDGE_H

#include "extensions/protocol_adapter.h"
#include "rustdesk_connection_continuity_executor.h"
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <vector>

// Separate fixed-width ABI: codec preference observed after serialization/write.
struct RustDeskFfiCodecEvidence {
    uint32_t version = 1;
    int32_t requestedPreference = -1;
    int32_t sentPreference = -1;
    int32_t wirePreference = -1;
    uint32_t advertisedMask = 0;
    int32_t peerEncodingMask = -1;
    uint32_t lastSendStage = 0;
    uint32_t reserved = 0;
    uint64_t loginSends = 0;
    uint64_t optionSends = 0;
    uint64_t sendFailures = 0;
};
static_assert(sizeof(RustDeskFfiCodecEvidence) == 56);
static_assert(alignof(RustDeskFfiCodecEvidence) == 8);
static_assert(offsetof(RustDeskFfiCodecEvidence, loginSends) == 32);

/** Non-destructive RustDesk stream diagnostics returned to the NAPI layer. */
struct RustDeskDiagnosticsStats {
    RustDeskFfiCodecEvidence codecEvidence;
    bool supported = false;
    uint64_t sessionId = 0;
    int latencyMs = -1;
    int targetBitrateKbps = 0;
    uint64_t videoMessages = 0;
    uint64_t receivedFrames = 0;
    uint64_t keyframes = 0;
    uint64_t receivedBytes = 0;
    uint64_t audioFrames = 0;
    uint64_t cadenceGaps = 0;
    uint64_t maxCadenceGapMs = 0;
    uint64_t testDelayCount = 0;
    int codec = -1;
    int width = 0;
    int height = 0;
    int connectionPath = 0; // 0=rendezvous/relay, 1=direct
    int requestedImageQuality = -1;
    int effectiveImageQuality = -1;
    int sentImageQuality = -1;
    int qualityProfile = -1;
    int qualityFps = 0;
    uint64_t qualityRequestedGeneration = 0;
    uint64_t qualityAppliedGeneration = 0;
    int qualityUpdateStatus = 0;
    // The peer's extras (PeerInfo.platform_additions) and the last privacy-mode answer (BackNotification).
    bool peerInstalled = false; // peerInstalledState == 1 (kept for older readers)
    int peerInstalledState = 0; // platform_additions.is_installed: 0 unknown (absent), 1 installed, 2 not installed
    int peerSasState = 0; // PeerInfo.sas_enabled: 0 unknown, 1 yes, 2 no
    int peerScrollWire = 0; // 0 whole notches, 1 WHEEL_DELTA units (Windows), 2 pixels (macOS)
    int virtualDisplayImpl = 0; // 0 none, 1 rustdesk_idd, 2 amyuni_idd
    uint32_t rustdeskVirtualDisplayMask = 0; // bit n: virtual display n (1..4) plugged in
    int amyuniVirtualDisplayCount = 0;
    bool privacySupported = false;
    int privacyState = 0;
    uint32_t privacyGeneration = 0;
    // Privacy implementations the peer lists (bit n-1: code n, 1 mag, 2 exclude-from-capture, 3 virtual display,
    // 4 macOS), the implementation of the last answer and why it failed (0 none … 15 other).
    uint32_t privacyImplMask = 0;
    int privacyAnswerImpl = 0;
    int privacyDetailsCode = 0;
    std::string peerPlatform = "unknown";
    bool remoteInputPermissionKnown = false;
    bool remoteInputAllowed = true;
    bool remoteClipboardPermissionKnown = false;
    bool remoteClipboardAllowed = true;
    bool remoteFilePermissionKnown = false;
    bool remoteFileAllowed = true;
    uint64_t lastFrameAtMs = 0;
    uint64_t presentedFrames = 0;
    uint64_t presentationWindowSamples = 0;
    int64_t renderP50Us = 0;
    int64_t renderP95Us = 0;
    int64_t renderMaxUs = 0;
};

struct RustDeskDisplayResolution {
    int width = 0;
    int height = 0;
};

struct RustDeskDisplayInfo {
    int display = 0;
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
    int originalWidth = 0;
    int originalHeight = 0;
    int scaleMilli = 1000;
    bool online = false;
    bool cursorEmbedded = false;
    std::string name;
    std::vector<RustDeskDisplayResolution> resolutions;
};

struct RustDeskDisplayCapabilities {
    bool supported = false;
    int currentDisplay = 0;
    uint64_t switchGeneration = 0;
    uint64_t readySwitchGeneration = 0;
    int pendingDisplay = -1;
    int confirmedDisplay = -1;
    bool inputBlocked = false;
    int width = 0;
    int height = 0;
    int originalWidth = 0;
    int originalHeight = 0;
    int scaleMilli = 1000;
    uint32_t geometryEpoch = 0;
    std::string peerVersion;
    std::string peerPlatform;
    bool hasDisplayIndex = false;
    bool hasPermission = false;
    bool hasVirtualDisplay = false;
    std::vector<RustDeskDisplayResolution> resolutions;
    std::vector<RustDeskDisplayInfo> displays;
};

struct RustDeskDisplaySwitchRequest {
    bool accepted = false;
    uint64_t generation = 0;
};

using RustDeskDisplayStateCallback = std::function<void(int display)>;

// C 兼容连接配置 (与 rustdesk_ffi/src/lib.rs 中的 RustDeskConfig 内存布局一致)
// 必须保持与 Rust #[repr(C)] 完全对应
struct RustDeskFfiConfig {
    const char* host;       // 远程主机 IP 或域名
    int         port;       // 端口号 (默认 21116)
    const char* key;        // Rendezvous 公钥或共享准入 Key (可选)
    const char* username;   // 用户名 / peer ID
    const char* password;   // 密码
    int         width;      // 期望宽度 (0=auto from profile)
    int         height;     // 期望高度 (0=auto from profile)
    int         codec;      // 0=auto, 1=VP8, 2=VP9, 3=AV1, 4=H264, 5=H265
    int         imageQuality; // 0=Low, 1=Balanced, 2=Best
    bool        privacyMode;
    bool        audioEnabled;
    // T-121: Must match RustDeskConfig layout
    int         profile;    // 0=Stable, 1=Balanced, 2=Performance, 3=Custom
    int         fps;        // 期望 FPS (0=from profile)
    bool        direct_connection; // 直连模式: false=rendezvous (默认), true=TCP直连peer
    int         auth_mode;  // 0=设备密码, 1=请求被控端点击批准
    int         key_mode;   // 0=legacy/auto, 1=server public key, 2=shared access key
    const char* token;      // transient Server Pro control-plane session token
    uint64_t    connection_id; // native session identity for pending Peer 2FA
    // Configured hbbr fallback port. A hbbs-provided relay_server:port wins.
    int         relay_fallback_port;
};

// Versioned route policy. The legacy 104-byte config remains the leading
// field so older ABI entry points and the presence probe stay unchanged.
struct RustDeskFfiConfigV6 {
    RustDeskFfiConfig legacy;
    int      connection_strategy; // 0=force relay, 1=direct IP, 2=AUTO
    uint32_t nat_traversal_flags;  // AUTO only, and only bits the rollout publishes (0 by default)
    int      nat_probe_serial;
    uint32_t reserved;
};

// Optional explicit hbbr host override. An empty pointer keeps the hbbs
// advertised relay endpoint authoritative.
struct RustDeskFfiConfigV7 {
    RustDeskFfiConfigV6 legacy;
    const char* relay_override_host;
};

// Versioned release capability boundary returned by the Rust core. Compiled
// code paths are not automatically product capabilities: both sides must
// explicitly agree before any route/network work starts.
struct RustDeskFfiTransportCapabilitiesV1 {
    uint32_t abiVersion;
    uint32_t structSize;
    uint32_t connectionStrategyMask;
    uint32_t peerCandidateTransportMask;
    uint32_t natTraversalFlags;
    uint32_t rolloutSupportedMask;  // rollout bits the Rust core implements
    uint32_t rolloutEnabledMask;    // rollout bits currently published
    uint32_t reserved;
};

/** Result of a non-authenticating RustDesk peer presence probe. */
struct RustDeskPresenceResult {
    int state = 0;      // 0=unknown, 1=online, 2=offline
    int latencyMs = -1;
    int errorCode = 0;
};

static_assert(offsetof(RustDeskFfiConfig, relay_fallback_port) == 96,
              "RustDeskConfig ABI tail offset changed; update Rust and C++ together");
static_assert(sizeof(RustDeskFfiConfig) == 104,
              "RustDeskConfig ABI size changed; update Rust and C++ together");
static_assert(offsetof(RustDeskFfiConfigV6, legacy) == 0,
              "RustDeskConfigV6 must preserve the legacy leading layout");
static_assert(offsetof(RustDeskFfiConfigV6, connection_strategy) == 104,
              "RustDeskConfigV6 policy offset changed; update Rust and C++ together");
static_assert(sizeof(RustDeskFfiConfigV6) == 120,
              "RustDeskConfigV6 ABI size changed; update Rust and C++ together");
static_assert(offsetof(RustDeskFfiConfigV7, legacy) == 0,
              "RustDeskConfigV7 must preserve the V6 leading layout");
static_assert(offsetof(RustDeskFfiConfigV7, relay_override_host) == 120,
              "RustDeskConfigV7 relay override offset changed; update Rust and C++ together");
static_assert(sizeof(RustDeskFfiConfigV7) == 128,
              "RustDeskConfigV7 ABI size changed; update Rust and C++ together");
static_assert(sizeof(RustDeskFfiTransportCapabilitiesV1) == 32,
              "RustDesk transport capability ABI size changed");
static_assert(alignof(RustDeskFfiTransportCapabilitiesV1) == 4,
              "RustDesk transport capability ABI alignment changed");
static_assert(offsetof(RustDeskFfiTransportCapabilitiesV1, connectionStrategyMask) == 8,
              "RustDesk transport capability strategy offset changed");
static_assert(offsetof(RustDeskFfiTransportCapabilitiesV1, rolloutSupportedMask) == 20,
              "RustDesk transport capability rollout offset changed");
static_assert(offsetof(RustDeskFfiTransportCapabilitiesV1, reserved) == 28,
              "RustDesk transport capability reserved offset changed");

enum class RustDeskMode {
    IPC = 0,           // IPC 转发 → rustdesk_helper
    EXPERIMENTAL = 1,  // 手写协议 (仅开发/研究)
    FFI = 2            // Rust FFI 直连 → librustdesk_ffi.a (真实 protobuf 协议)
};

/**
 * RustDeskBridge — RustDesk 协议适配器
 */
struct RustDeskRemoteFileEntry {
    std::string name;
    uint32_t type = 0;
    uint64_t size = 0;
    uint64_t modifiedTime = 0;
};

struct RustDeskFileClipboardSnapshot {
    uint64_t revision = 0;
    uint32_t state = 0;
    uint32_t capable = 0;
    uint32_t enabled = 0;
    uint32_t entryCount = 0;
    uint32_t diagnosticCode = 0;
};
struct RustDeskFileClipboardPublication {
    uint64_t publicationId = 0;
    uint32_t state = 0;
    uint32_t diagnosticCode = 0;
    uint64_t requestedBytes = 0;
    uint32_t drained = 0;
};
struct RustDeskFileClipboardEntry {
    std::string name;
    bool isDirectory = false;
    uint64_t size = 0;
    uint64_t modifiedTime = 0;
};
struct RustDeskFileClipboardSource {
    std::string name;
    int fd = -1;
    bool isDirectory = false;
};

struct RustDeskTransferAuthSnapshot {
    uint64_t transferId = 0;
    uint64_t challengeId = 0;
    uint32_t kind = 0;
    uint32_t state = 0;
    uint64_t expiresInMs = 0;
    uint32_t attemptsRemaining = 0;
    uint32_t diagnosticCode = 0;
};
struct RustDeskTransferResult {
    uint32_t operationKind = 0;
    uint32_t sourceMetadataAvailable = 0;
    uint64_t sourceSize = 0;
    uint64_t sourceModifiedTime = 0;
    uint32_t remoteOperationAcknowledged = 0;
};

class RustDeskBridge : public ProtocolAdapter {
public:
    // The real-core lifetime helpers need the incomplete type while keeping
    // its storage private to the bridge.
    struct Impl;

    // Kept as a source-compatible boundary for the session registry. The
    // relay rollback does not implement transport continuity, but callers
    // must still be able to bind and validate the current session identity.
    using ContinuityGenerationCallback =
        std::function<bool(uint64_t sessionId, uint64_t generation, uint64_t ownerToken)>;

    explicit RustDeskBridge(RustDeskMode mode = RustDeskMode::IPC);
    ~RustDeskBridge() override;

    // ---- 协议元信息 ----
    std::string protocolName() override;
    int         defaultPort() override;
    std::string protocolVersion() override;

    // ---- 连接管理 ----
    int             connect(const ConnectionConfig& cfg) override;
    void            disconnect() override;
    ConnectionState getState() override;
    void            setSessionIdentity(uint64_t sessionId) override;
    void            setSessionOwnerToken(uint64_t ownerToken);
    void            setContinuityGenerationCallback(ContinuityGenerationCallback callback);
    void            onNetworkChanged(bool available, uint64_t networkGeneration) override;
    uint64_t        sessionGeneration() const;
    bool            submitTwoFactorCode(const std::string& code);
    RustDeskDiagnosticsStats getDiagnostics() const;
    SessionTrafficSnapshot getTrafficStats() override;
    RemoteCursorSnapshot getRemoteCursorSnapshot(bool includePixels) override;
    void            requestFrameRefresh() override;
    void            reportVideoPressure(int level) override;
    bool            setImageQuality(int quality);
    /** 0 follows the quality tier; the quality-first tier keeps 30 FPS. */
    bool            setCustomFps(int fps);
    /** Windows secure attention sequence (official ControlKey::CtrlAltDel), not three key presses. */
    bool            sendCtrlAltDel();
    /**
     * Live privacy mode (Misc.toggle_privacy_mode) for one implementation code (0: the peer's first, or for off the
     * one it answered for); the peer's answer shows up in getDiagnostics().privacyState.
     */
    bool            togglePrivacyMode(bool on, int implCode = 0);
    /** PeerInfo.windows_sessions: current sid, then one `sid<TAB>name` line per session; empty when not asked. */
    std::string     windowsSessionsText();
    /** Answer the peer's session question with Misc.selected_sid. */
    bool            selectWindowsSession(uint32_t sid);
    /** Plug a Windows peer's virtual display in or out (display -1 with on=false: all). */
    bool            toggleVirtualDisplay(int display, bool on);
    /** Live codec preference (0 auto … 5 H265) and remote audio. */
    bool            setStreamOptions(int codec, bool audioEnabled);
    bool            reportAv1Unavailable(uint64_t sessionId, uint64_t generation, uint64_t ownerToken);
    /** 语音对讲: ask the peer for a voice call (connect) or hang up. */
    bool            voiceCall(bool connect);
    /**
     * 0 idle, 1 requesting, 2 active, 3 rejected, 4 ended by peer, 5 failed. Also opens the local microphone
     * while active and closes it otherwise; the caller polls it.
     */
    int             voiceCallState();
    /**
     * A voice call the peer asked for: its request timestamp (ms), 0 when there is none. Polling marks it seen;
     * the Rust core refuses it after 30 s without an answer (5 s if nobody polled), so the peer never hangs.
     */
    int64_t         incomingVoiceCall();
    /** Answer the peer's voice call; accepting arms the microphone like voiceCall(true). */
    bool            answerVoiceCall(bool accept, int64_t reqTimestamp);
    /** Text chat to the peer (UTF-8, non-blank, at most 4096 bytes). */
    bool            sendChatMessage(const std::string& text);
    /** Oldest chat text from the peer: 1 taken into `text`, 0 none, negative on error. */
    int             takeChatMessage(std::string& text);
    /** Restart the peer's machine; refused unless the peer explicitly granted the restart permission. */
    bool            restartRemote();
    /** Block or unblock the peer's local input; refused unless the block-input permission is granted. */
    bool            toggleBlockInput(bool on);
    bool            reportVideoPressureForSession(uint64_t sessionId,
                                                  uint64_t generation,
                                                  uint64_t ownerToken,
                                                  int level);

    // ---- 输入事件 ----
    void sendKey(uint32_t scancode, bool pressed) override;
    bool sendLockState(uint32_t lockFlags) override;
    bool sendKeyEvents(const std::vector<RemoteKeyEvent>& events) override;
    void sendMouse(int x, int y, MouseButton button, bool pressed) override;
    void sendMouseWheel(int x, int y, int delta) override;
    bool sendTouchpadWheel(int x, int y);
    /** High-resolution scroll for peers whose peerScrollWire is 1 (units) or 2 (pixels). */
    bool sendTrackpadScroll(int x, int y);
    void sendText(const std::string& text) override;
    bool sendTextAccepted(const std::string& text) override;
    void setDisplayStateCallback(RustDeskDisplayStateCallback callback);
    RustDeskDisplayCapabilities getDisplayCapabilities() const;
    RustDeskDisplaySwitchRequest beginDisplaySwitch(int display);
    bool switchDisplay(int display);
    bool captureDisplays(const std::vector<int>& displays);
    bool refreshVideoDisplay(int display);
    bool changeDisplayResolution(int display, int width, int height);
    bool sendTouchScale(int scale);
    bool sendTouchPan(int phase, int x, int y);
    void observePhonePresentation(const Render::PhoneFrameIdentity& frame, int textureWidth, int textureHeight);
    uint64_t phoneStreamEpoch() const;
    int64_t phoneControl(uint64_t generation, uint64_t ownerToken, int operation, int x, int y, uint64_t streamEpoch);
    int  sendFileData(const std::string& remotePath, const uint8_t* data, uint32_t len) override;
    SessionTransferStatus getSessionTransferStatus() override;
    int64_t sendFileFromFd(const std::string& remotePath, int fd, int conflictPolicy);
    SessionTransferStatus getTransferStatusById(uint64_t transferId);
    bool cancelTransfer(uint64_t transferId);
    bool releaseTransfer(uint64_t transferId);
    bool configureFileClipboard(bool enabled);
    RustDeskFileClipboardSnapshot getFileClipboardSnapshot();
    std::vector<RustDeskFileClipboardEntry> getFileClipboardEntries(uint64_t revision);
    uint64_t publishFileClipboard(const std::vector<RustDeskFileClipboardSource>& sources);
    RustDeskFileClipboardPublication getFileClipboardPublication(uint64_t publicationId);
    bool revokeFileClipboardPublication(uint64_t publicationId);
    int64_t receiveFileClipboardToFd(uint64_t revision, uint32_t index, int fd);
    int64_t createRemoteDirectory(const std::string& remotePath);
    RustDeskTransferAuthSnapshot getTransferAuthentication(uint64_t transferId);
    bool submitTransferAuthentication(uint64_t transferId, uint64_t challengeId, uint32_t responseKind, const std::string& secret);
    RustDeskTransferResult getTransferResult(uint64_t transferId);
    int64_t requestRemoteDirectory(const std::string& remotePath, bool includeHidden = false);
    int64_t requestRemoteTree(const std::string& remotePath, bool includeHidden);
    int64_t removeRemotePath(const std::string& remotePath, bool directory);
    int64_t renameFileSessionPath(const std::string& remotePath, const std::string& newName);
    std::string getRemoteDirectoryPath(uint64_t transferId);
    std::vector<RustDeskRemoteFileEntry> getRemoteDirectoryEntries(uint64_t transferId);
    int64_t downloadFileToFd(const std::string& remotePath, int fd, uint64_t expectedSize, uint64_t modifiedTime);
    bool getTransferPermissionSnapshot(uint32_t& knownMask, uint32_t& enabledMask);
    ClipboardSnapshot getClipboardSnapshot() override;
    bool publishClipboard(const uint8_t* data, uint32_t len) override;
    uint64_t publishClipboardTracked(const uint8_t* data, uint32_t len);
    uint32_t getClipboardPublicationState(uint64_t publicationId);
    void sendClipboardData(const uint8_t* data, uint32_t len) override;
    std::string getClipboardText() override;
    bool isClipboardReceiveReady() override;
    RustDeskContinuityQuiesceSnapshot continuityQuiesceSnapshot() const;

    // ---- 编码能力 ----
    bool supportsCodec(CodecType codec) override;
    std::vector<CodecType> supportedCodecs() override;

    // ---- 回调注册 ----
    void setVideoCallback(VideoFrameCallback callback) override;
    void setAudioCallback(AudioDataCallback callback) override;
    void setConnectionStateCallback(ConnectionStateCallback callback) override;

#ifdef RDP_NATIVE_CALLBACK_TESTING
    bool InvokeVideoCallbackForTesting(const uint8_t* data, size_t size,
                                       int width, int height, int codec,
                                       uint64_t timestamp, bool isKeyFrame,
                                       int display, uint64_t generation,
                                       uint64_t ownerToken);
    bool InvokeTransportCallbackForTesting(int state, const char* errorClass,
                                           uint64_t networkGeneration,
                                           bool userInitiated, uint64_t generation,
                                           uint64_t ownerToken);
    bool InvokeProgressCallbackForTesting(int stage, const char* message,
                                          uint64_t generation,
                                          uint64_t ownerToken);
    void SetAttemptDequeuedHookForTesting(std::function<void()> hook);
    void SetNetworkActionReadyHookForTesting(std::function<void(uint64_t)> hook);
    void SetFirstFrameClaimHookForTesting(std::function<void()> hook);
    void SetFfiStateCommitHookForTesting(std::function<void()> hook);
    void SetContinuityAttemptStageHookForTesting(std::function<void(int)> hook);
    void SetContinuityConnectResultHookForTesting(
        std::function<int(uint64_t, uint64_t)> hook);
    void SetDisplaySwitchFfiHookForTesting(
        std::function<bool(void*, int)> hook);
    void SetDisplayCapabilitiesFfiHookForTesting(
        std::function<bool(void*, RustDeskDisplayCapabilities&)> hook);
    void SetDisplayCapabilitiesBeforeSnapshotHookForTesting(
        std::function<void()> hook);
    void SetTwoFactorFfiHookForTesting(
        std::function<bool(uint64_t, const std::string&)> hook);
    bool AttachFfiOutboundHandleForTesting(void* handle);
    bool RetireFfiOutboundHandleForTesting(void* expectedHandle);
    void SetContinuityConfigForTesting(const ConnectionConfig& config);
    uint32_t continuityConnectCallCountForTesting() const;
    std::size_t continuityRemainingCountForTesting() const;
    bool continuityNetworkAvailableForTesting() const;
    void ArmFirstGenerationFrameForTesting();
    bool QueueDeferredCancelledSessionRetirementForTesting(uint64_t sessionId);
    void CompleteDeferredCancelledSessionRetirementForTesting();
    std::size_t pendingCancelledSessionRetirementsForTesting() const;
#endif

    // ---- 扩展功能 ----
    bool supportsNatTraversal() override;
    bool supportsFileTransfer() override;

private:
    std::shared_ptr<Impl> impl_;
    RustDeskMode mode_;

    std::optional<RustDeskConnectionContinuityExecutor::PreparedAttemptTicket>
        prepareContinuityAttempt(
            const RustDeskConnectionContinuityExecutor::AttemptTicket& source);
    bool startContinuityAttempt(
        const RustDeskConnectionContinuityExecutor::PreparedAttemptTicket& ticket);
    int connectInternal(
        const ConnectionConfig& cfg,
        const RustDeskConnectionContinuityExecutor::PreparedAttemptTicket* continuityTicket);
    void applyContinuityFastQuiesce(
        const RustDeskConnectionContinuityExecutor::ActionAdmission& admission = {});
    void onContinuityMaintenance(uint64_t nowMs);
    void disconnectImpl(bool cancelContinuity);

#ifdef RUSTDESK_USE_REAL_CORE
    static void onFfiFrame(const void* frame, void* userData);
    static void onFfiAudio(const void* audio, void* userData);
    static void onFfiCursor(const void* cursor, void* userData);
    static void onFfiDisplay(const void* snapshot, void* userData);
    static void onFfiAuth(int state, const char* message, void* userData);
    static void onFfiProgress(int stage, const char* message, void* userData);
    static bool onFfiPeerPlatform(const char* platform, void* userData);
    static void onFfiDisconnect(int state, const char* message, void* userData) noexcept;
#endif

#ifdef RUSTDESK_EXPERIMENTAL
    int connectExperimental(const ConnectionConfig& cfg);
#endif
};

/** 在扩展系统中注册 RustDesk 适配器 (默认 IPC 模式) */
void registerRustDeskBridge();

#endif // RUSTDESK_BRIDGE_H
