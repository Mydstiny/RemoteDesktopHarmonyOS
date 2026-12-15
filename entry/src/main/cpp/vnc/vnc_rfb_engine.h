/**
 * vnc_rfb_engine.h - isolated RFB client engine for VNC sessions.
 */
#ifndef VNC_RFB_ENGINE_H
#define VNC_RFB_ENGINE_H

#include "vnc_engine.h"
#include "vnc_rfb_phase.h"
#include "vnc_cursor_protocol.h"
#include "vnc_rfb_protocol.h"
#include "vnc_tight_decoder.h"
#include "vnc_transport.h"
#include "vnc_raw_frame_queue.h"
#include "vnc_update_flow.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

class VncRfbEngine : public VncEngine, public std::enable_shared_from_this<VncRfbEngine> {
public:
    using StateCallback = std::function<void(ConnectionState, const std::string&)>;
    using CursorCallback =
        std::function<void(const VncCursorProtocol::DecodedCursor&)>;

    VncRfbEngine(const ConnectionConfig& config, VideoFrameCallback frameCallback,
                 StateCallback stateCallback, CursorCallback cursorCallback,
                 uint64_t networkGeneration = 0);
    VncRfbEngine(const ConnectionConfig& config, VncEngineCallbacks callbacks,
                 uint64_t networkGeneration = 0);
    ~VncRfbEngine() override;
    VncEngineKind kind() const override { return VncEngineKind::StandardRfb; }
    VncEngineCapabilities capabilities() const override;
    VncOperationResult requestViewSize(int width, int height, bool retina) override;

    VncRfbEngine(const VncRfbEngine&) = delete;
    VncRfbEngine& operator=(const VncRfbEngine&) = delete;

    int start() override;
    void stop() override;
    // Request stop and join only when the worker reaches its done fence.
    // Returns false on the bounded timeout; the caller must retain ownership
    // and hand the engine to deferStopAndJoin rather than destroying it.
    bool stopWithin(std::chrono::milliseconds timeout) override;
    void requestStop() override;
    void waitForWorkerDone();
    void joinAfterWorkerDone() override;
    bool workerDoneForDeferredJoin() const override;
    bool isWorkerThread() const override;
    static void deferStopAndJoin(std::unique_ptr<VncRfbEngine> engine);
    static void deferStopAndJoin(std::shared_ptr<VncRfbEngine> engine);
    // The reaper is an app-scope owner. Draining never extends its supplied
    // budget; shutdown additionally closes the owner after the worker done
    // fence is observed. A false result retains the queue for a later call.
    static bool drainDeferredJoinsWithin(std::chrono::milliseconds timeout);
    static bool shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout);
    static std::size_t deferredJoinRemaining();
    ConnectionState state() const override;
    std::string lastStateMessage() const override;
    bool keepsLocalCursorDuringBootstrap() const override;
    void sendKey(uint32_t keyCode, bool pressed) override;
    void sendMouse(int x, int y, MouseButton button, bool pressed) override;
    void sendMouseWheel(int x, int y, int delta) override;
    void sendMouseHorizontalWheel(int x, int y, int delta) override;
    void sendText(const std::string& text) override;
    bool sendTextAccepted(const std::string& text) override;
    bool sendKeyEvents(const std::vector<RemoteKeyEvent>& events) override;
    bool sendClipboard(const uint8_t* data, uint32_t len) override;
    // The authority is an atomic lease, safe to consult on the network worker.
    bool sendClipboardAuthorized(const uint8_t* data, uint32_t len, std::function<bool()> stillAuthorized);
    void setClipboardReceiveAuthority(std::function<bool()> stillAuthorized);
    ClipboardSnapshot clipboardSnapshot() const override;
    std::string clipboardText() const override;
    bool clipboardReady() const override;
    void requestFrameRefresh() override;
    int monitorCount() const override;
    int currentMonitor() const override;
    int pendingMonitor() const override;
    uint64_t monitorSwitchGeneration() const override;
    bool monitorSwitchInputBlocked() const override;
    std::string monitorSwitchLastResult() const override;
    bool requestMonitorSwitch(int monitor) override;
    VncEngineRuntimeDiagnostics runtimeDiagnostics() const override;
    VncHandshakePhase handshakePhase() const;

#if defined(RDP_NATIVE_CALLBACK_TESTING)
    // Initializes only test fixture bytes, then invokes production emitFrame.
    bool invokeFrameCallbackForTesting(const VideoFrame& frame, bool waitForPresentation = true);
    int startWorkerForTesting(std::function<void()> callback);
    void setStopObserverForTesting(std::function<void()> observer);
    void emitStateForTesting(ConnectionState state,
                             const std::string& message);
    static uint32_t keySymForHarmonyCodeForTesting(uint32_t keyCode);
    // Own a connected test stream and exercise the production FBU decoder.
    bool initializeUpdateStreamForTesting(int socketFd, int width, int height, bool jpegNegotiated = false);
    bool receiveUpdateForTesting(bool& requestPipelined, std::string& error);
    void armMonitorSwitchForTesting(int monitor, int fencePhase = 1);
    // Drive the production version/security negotiation over a test socket.
    bool negotiateForTesting(int socketFd, std::string& error);
    // Full production handshake (through ServerInit and SetEncodings) over a test socket.
    bool handshakeForTesting(int socketFd, std::string& error);
    // Run the production receive loop until the stream closes.
    bool receiveLoopForTesting(std::string& error);
    void setRequestReissueForTesting(uint64_t intervalMs) { requestReissueMs_.store(intervalMs, std::memory_order_relaxed); }
    void setWorkspaceKeepaliveForTesting(uint64_t intervalMs) {
        workspaceKeepaliveIntervalMs_.store(intervalMs, std::memory_order_relaxed);
    }
    bool startPresentationForTesting();
    bool advertiseFlowForTesting(std::string& error);
    VncMedia::RawFrameQueue::Statistics rawFrameQueueStatisticsForTesting() const;
#endif

private:
    void run();
    bool handshake(std::string& error, const VncTransportConfig* transportConfig = nullptr);
    bool negotiateVersion(std::string& error);
    bool negotiateSecurity(std::string& error, const VncTransportConfig* transportConfig = nullptr);
    bool authenticateVeNCrypt(const VncTransportConfig& transportConfig, std::string& error);
    bool readSecurityResult(uint8_t selected, std::string& error);
    bool authenticateVncPassword(std::string& error);
    bool authenticateAppleRemoteDesktop(std::string& error);
    bool authenticateRsaAes(uint8_t type, std::string& error);
    bool requestIncrementalUpdate(std::string& error);
    bool reissueFramebufferRequest(bool& sent, std::string& error);
    void sampleFirstPixels(int left, int top, int right, int bottom);
    uint64_t nextReissueIntervalMs(bool afterServerMessage) const;
    void setPhase(VncHandshakePhase phase);
    std::string phaseTimeoutCode() const;
    bool sendClientInit(std::string& error);
    bool initializeServer(std::string& error);
    bool sendPixelFormatAndEncodings(std::string& error);
    bool sendFramebufferUpdateRequest(bool incremental, std::string& error, bool keepalive = false);
    bool receiveLoop(std::string& error);
    bool receiveFence(std::string& error);
    bool applyFlowAction(const VncFlow::Action& action, std::string& error);
    bool sendFlowProbe(std::string& error);
    bool serviceUpdateFlow(std::string& error);
    std::optional<WorkspaceRfbFrameTarget> readWorkspaceFrameTarget() const;
    bool workspaceFramesHidden() const;
    bool workspaceFrameTargetCurrent(const WorkspaceRfbFrameTarget& target) const;
    bool synchronizeWorkspaceFrameTarget(std::string& error);
    bool sendWorkspaceKeepalive(std::string& error);
    bool beginPendingMonitorSwitch(std::string& error);
    bool beginMonitorTarget(std::string& error);
    bool checkControlDeadlines(std::string& error);
    void publishFlowDiagnostics();
    void publishRefreshPresentation(uint64_t completed);
    uint64_t ioControlDeadline() const;
    bool receiveFramebufferUpdate(bool& requestPipelined, std::string& error);
    bool receiveRawRectangle(int x, int y, int width, int height, std::string& error);
    bool receiveCopyRectangle(int x, int y, int width, int height, std::string& error);
    bool receiveHextileRectangle(int x, int y, int width, int height, std::string& error);
    bool receiveTightRectangle(int x, int y, int width, int height, bool& jpegDecoded, std::string& error);
    bool receiveZrleRectangle(int x, int y, int width, int height,
                              bool pipelineNextRequest, bool& requestPipelined,
                              std::string& error);
    bool receiveCursorRectangle(int hotX, int hotY, int width, int height,
                                std::string& error);
    bool receiveDesktopSize(int width, int height, std::string& error);
    bool receiveExtendedDesktopSize(uint16_t reason, uint16_t status, uint16_t width,
                                    uint16_t height, bool& resized, std::string& error);
    bool sendPendingViewSize(std::string& error);
    bool receiveColourMapEntries(std::string& error);
    bool receiveServerCutText(std::string& error);
    bool receiveExtendedClipboard(const std::vector<uint8_t>& body, std::string& error);
    bool serviceClipboardAuthority(std::string& error);
    bool requestRemoteClipboardLocked(std::string& error);
    void expireClipboardRequestLocked(uint64_t now);
    using ClipboardAuthority = std::shared_ptr<const std::function<bool()>>;
    bool clipboardReceiveAuthorized(const ClipboardAuthority& authority) const;
    bool sendClipboardImpl(const uint8_t* data, uint32_t len, std::function<bool()> stillAuthorized);
    bool clipboardSendAllowed() const;
    void clearClipboardOfferLocked();
    void clearExtendedClipboardSnapshot();
    void storeRemoteClipboard(std::string text, ClipboardAuthority authority = {});
    bool receiveUltraVncMonitorInfo(std::string& error);
    bool readReason(std::string& reason, std::string& error);
    bool readU8(uint8_t& value, int timeoutMs, std::string& error);
    bool readU16(uint16_t& value, int timeoutMs, std::string& error);
    bool readU32(uint32_t& value, int timeoutMs, std::string& error);
    bool readI32(int32_t& value, int timeoutMs, std::string& error);
    bool readBytes(uint8_t* data, size_t size, int timeoutMs, std::string& error);
    bool readPayloadBytes(uint8_t* data, size_t size, std::string& error);
    bool writeBytes(const uint8_t* data, size_t size, std::string& error, uint32_t budgetMs = 10000,
                    const std::function<bool()>& admitMessage = {});
    bool writeU16(uint16_t value, std::string& error);
    bool writeU32(uint32_t value, std::string& error);
    bool writeI32(int32_t value, std::string& error);
    void emitFrame(int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight);
    bool startPresentation();
    void presentFrames();
    void stopForMedia(ConnectionState state, const char* message);
    void stopForInputWrite();
    bool validRectangle(int x, int y, int width, int height) const;
    bool resizeFramebuffer(int width, int height, std::string& error);
    uint32_t decodePixel(const uint8_t* data) const;
    static uint8_t reverseBits(uint8_t value);
    static bool isTimeout(const std::string& error);
    bool networkGenerationInvalidated() const;
    void releaseCallbacks();
    void setState(ConnectionState state, const std::string& message);
    void clearSensitiveConfig();

    ConnectionConfig config_;
    VideoFrameCallback frameCallback_;
    std::function<VncOperationResult(std::shared_ptr<const VncMedia::RawFrameLease>)> ownedFrameCallback_;
    VncMedia::Scope rawScope_;
    std::unique_ptr<VncMedia::RawFrameQueue> rawFrames_;
    StateCallback stateCallback_;
    CursorCallback cursorCallback_;
    const std::function<std::optional<WorkspaceRfbFrameTarget>()> workspaceFrameTarget_;
    mutable std::mutex callbackMutex_;
    mutable std::mutex stateMessageMutex_;
    std::string lastStateMessage_;
    // Protected by stateMessageMutex_: local media terminal reasons survive
    // requestStop/run()/stopWithin cleanup and are published only once.
    std::string mediaTerminalMessage_;
    ConnectionState mediaTerminalState_ = ConnectionState::DISCONNECTED;
    mutable std::mutex clipboardMutex_;
    std::string clipboardText_;
    uint64_t clipboardSequence_ = 0;
    ClipboardAuthority clipboardTextAuthority_; // protected by clipboardMutex_
    std::shared_ptr<const std::function<bool()>> clipboardReceiveAuthority_; // atomically published by App
    std::atomic<bool> clipboardAuthorityChanged_{false};
    uint64_t nextClipboardSweepMs_ = 0; // worker-only
    // Clipboard negotiation and staged outbound text are serialized separately
    // from the existing receive snapshot and its publisher sequence.
    std::mutex clipboardWireMutex_;
    uint32_t clipboardPeerFlags_ = 0;
    uint32_t clipboardPeerUnsolicitedBytes_ = 0;
    std::vector<uint8_t> clipboardOfferPacket_;
    std::function<bool()> clipboardOfferAuthority_;
    bool remoteClipboardAvailable_ = false;
    bool remoteClipboardNeedsRequest_ = false;
    bool clipboardRequestObsolete_ = false;
    uint64_t clipboardRequestDeadlineMs_ = 0;
    ClipboardAuthority clipboardRequestAuthority_;
    std::atomic<bool> clipboardReceivePaused_{false};
    std::atomic<bool> clipboardReady_ {false};
    std::atomic<ConnectionState> state_ {ConnectionState::DISCONNECTED};
    std::atomic<bool> stopRequested_ {false};
    std::atomic<bool> orderedInputFault_ {false};
    uint64_t networkGeneration_ = 0;
#if defined(RDP_NATIVE_CALLBACK_TESTING)
    std::function<void()> stopObserver_;
#endif
    mutable std::mutex workerStateMutex_;
    std::condition_variable workerStateCv_;
    bool workerDone_ = true;
    bool presenterDone_ = true;
    std::thread::id workerId_, presenterId_;
    std::thread worker_;
    std::thread presenter_;
    VncTransport transport_;
    VncFlow::Controller updateFlow_;
    std::atomic<int> diagFlowMode_ {0};
    std::atomic<bool> diagFlowAdvertised_ {false}, diagFlowPeerContinuous_ {false}, diagFlowFenceConfirmed_ {false};
    std::atomic<bool> frameRefreshRequested_ {false}, flowResumeRequested_ {false};
    // I/O thread only: at most one pull-mode request total; controls queue behind it.
    bool pullRequestOutstanding_ = false, fullRequestOutstanding_ = false;
    bool fullRequestLayoutSeen_ = false; // pixel continuation for an ExtendedDesktopSize-only reply
    bool refreshDrainPending_ = false, refreshWaitingPixels_ = false;
    uint64_t refreshDeadlineMs_ = 0;
    std::atomic<uint64_t> refreshPresentedAtMs_ {0};
    std::optional<WorkspaceRfbFrameTarget> observedWorkspaceTarget_;
    bool workspaceBaselinePending_ = false;
    uint64_t workspaceKeepaliveDueMs_ = 0;
    std::atomic<uint64_t> workspaceKeepaliveIntervalMs_ {15000};
    bool flowRegionChanged_ = false;
    bool havePixelUpdate_ = false;
    uint64_t firstPixelDeadlineMs_ = 0;
    std::atomic<uint64_t> flowStopDeadlineMs_ {0};
    uint64_t fenceWindowStartMs_ = 0;
    unsigned fenceWindowCount_ = 0;
    VncRfbProtocol::PixelFormat serverPixelFormat_;
    VncRfbProtocol::ZrleInflater zrleInflater_;
    VncRfbProtocol::ZrleBgraDecoder zrlePixels_;
    VncTight::Decoder tightDecoder_;
    bool jpegNegotiated_ = false;
    bool effectiveFrameHasJpeg_ = false;
    std::vector<uint8_t> zrleCompressedBuffer_;
    std::vector<uint8_t> zrleDecodedBuffer_;
    std::vector<uint8_t> framebuffer_;
    struct DesktopScreen {
        uint32_t id = 0;
        uint32_t flags = 0;
    };
    mutable std::mutex desktopSizeMutex_;
    std::optional<DesktopScreen> singleDesktopScreen_;
    std::optional<std::pair<int, int>> pendingViewSize_;
    uint64_t desktopRequestDeadlineMs_ = 0; // RFB worker only
    int framebufferWidth_ = 0;
    int framebufferHeight_ = 0;
    int effectiveColorDepth_ = 0;
    int buttonMask_ = 0;
    /** The server acknowledged ExtendedMouseButtons (-316) on this connection. */
    std::atomic<bool> extendedMouseButtons_{false};
    enum class PhysicalKeyMode { AwaitingPeer, Standard, Qemu };
    std::atomic<PhysicalKeyMode> physicalKeyMode_{PhysicalKeyMode::AwaitingPeer};
    bool useQemuPhysicalKeys();
    /** buttonMask_ as a classic 8-bit wheel-burst mask; call with inputMutex_ held. */
    int wheelBurstButtonMask() const;
    mutable std::mutex inputMutex_;
    std::pair<int, int> pointerBounds() const;
    bool flushPendingPointerMove(std::string& error);
    void clearPendingPointerMove();
    std::atomic<bool> pointerMovePending_{false};
    std::mutex pointerMoveMutex_;
    std::optional<std::pair<int, int>> pendingPointerMove_;
    std::atomic<uint64_t> pointerBounds_{0};
    mutable std::timed_mutex writeMutex_;
    mutable std::mutex framebufferRequestMutex_;
    bool negotiated33_ = false;
    int negotiatedMinor_ = 3;
    bool appleRfb889_ = false;
    std::atomic<int> handshakePhase_ {0};
    std::atomic<int> selectedSecurityType_ {0};
    std::atomic<uint64_t> wireReadBytes_ {0};
    std::atomic<uint64_t> wireWriteBytes_ {0};
    std::atomic<uint64_t> diagFramebufferRequests_ {0};
    std::atomic<uint64_t> diagDeferredRequests_ {0};
    std::atomic<int> serverInitWidth_ {0};
    std::atomic<int> serverInitHeight_ {0};
    // Worker-only: due time of a rate-limited incremental request (0 = none).
    uint64_t deferredRequestDueMs_ = 0;
    std::atomic<bool> keepLocalCursorDuringBootstrap_ {true};
    int ioTimeoutMs_ = 30000;
    int idleTimeoutMs_ = 5000;
    static constexpr uint64_t kNoPixelReissueMs = 1000;
    static constexpr int kFullReissuesBeforeBackoff = 4;
    static constexpr uint64_t kFullReissueBackoffFactor = 6;
    static constexpr uint64_t kSuppressedReissueRetryMs = 200;
    std::atomic<uint64_t> requestReissueMs_ {5000};
    int fullRequestReissues_ = 0;
    std::atomic<uint64_t> diagRequestReissues_ {0};
    std::atomic<bool> diagFirstPixelOverdue_ {false};
    std::atomic<int> diagFirstFrameSamples_ {0};
    std::atomic<int> diagFirstFrameLitSamples_ {0};
    std::atomic<uint64_t> diagSecurityTypesOffered_ {0};
    std::atomic<uint64_t> diagServerMessages_ {0};
    std::atomic<uint64_t> diagFramebufferUpdates_ {0};
    uint64_t diagFrames_ = 0;
    std::atomic<uint64_t> diagTimeouts_ {0};
    int effectiveEncoding_ = VncRfbProtocol::kRawEncoding;
    std::atomic<uint64_t> lastFramebufferRequestAtMs_ {0};
    std::atomic<int> monitorCount_ {0};
    std::atomic<int> currentMonitor_ {-1};
    std::atomic<int> pendingMonitor_ {-1};
    std::atomic<uint64_t> monitorSwitchGeneration_ {0};
    std::atomic<bool> monitorSwitchInputBlocked_ {false};
    // 0=idle, 1=draining the baseline update request sent before SetMonitor,
    // 2=waiting for the target update request sent after SetMonitor,
    // 3=waiting for the I/O worker to stop/drain continuous updates.
    std::atomic<int> monitorSwitchFencePhase_ {0};
    std::atomic<uint64_t> monitorSwitchDeadlineMs_ {0};
    uint64_t monitorPresentationFence_ = 0, monitorPresentationGeneration_ = 0;
    uint64_t refreshPresentationFence_ = 0;
    mutable std::mutex monitorSwitchMutex_;
    std::string monitorSwitchLastResult_ = "idle";
};

#endif // VNC_RFB_ENGINE_H
