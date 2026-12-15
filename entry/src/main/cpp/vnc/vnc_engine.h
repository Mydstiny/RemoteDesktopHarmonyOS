/** Common VNC engine boundary; legacy frame callback remains synchronously borrowed. */
#ifndef VNC_ENGINE_H
#define VNC_ENGINE_H
#include "extensions/protocol_adapter.h"
#include "vnc_cursor_protocol.h"
#include "vnc_engine_types.h"
#include "vnc_media_types.h"
#include <chrono>
#include <functional>
#include <optional>
#include <string>
#include <vector>
#include <utility>

/** Existing standard counters retain their meanings; other engines leave RFB fields unset. */
struct VncEngineRuntimeDiagnostics {
    uint64_t wireReadBytes = 0;
    uint64_t wireWriteBytes = 0;
    uint64_t serverMessages = 0;
    uint64_t framebufferUpdates = 0;
    uint64_t framebufferRequests = 0;
    uint64_t deferredRequests = 0;
    uint64_t serverTimeouts = 0;
    uint64_t requestReissues = 0;
    /** The server's first security types, one per byte from the low end; a hint at which server this is. */
    uint64_t securityTypesOffered = 0;
    bool firstPixelOverdue = false;
    int firstFrameSamples = 0, firstFrameLitSamples = 0;
    int flowMode = 0;
    bool flowAdvertised = false, flowPeerContinuous = false, flowFenceConfirmed = false;
    bool rawQueueAvailable = false;
    uint64_t rawQueueSubmitted = 0, rawQueueDequeued = 0, rawQueueSuperseded = 0, rawQueueRejected = 0;
    uint64_t rawQueueCopiedBytes = 0;
    size_t rawQueuePendingBytes = 0, rawQueueInFlightBytes = 0, rawQueuePeakOwnedBytes = 0;
    int serverInitWidth = 0;
    int serverInitHeight = 0;
    int phase = 0;
    int rfbMinor = 0;
    bool appleRfb = false;
    int securityType = 0;
};

class VncEngine {
public:
    using StateCallback = std::function<void(ConnectionState, const std::string&)>;
    // Normalized RGBA image/hotspot. New engines translate their cursor wire format first.
    using CursorCallback = std::function<void(const VncCursorProtocol::DecodedCursor&)>;
    virtual ~VncEngine() = default;
    virtual VncEngineKind kind() const = 0;
    virtual VncEngineCapabilities capabilities() const = 0;
    virtual int start() = 0;
    virtual void stop() = 0;
    virtual void requestStop() = 0;
    // False retains ownership: transfer to VncEngineLifecycle, never destroy a live worker.
    virtual bool stopWithin(std::chrono::milliseconds timeout) = 0;
    virtual bool workerDoneForDeferredJoin() const = 0;
    virtual void joinAfterWorkerDone() = 0;
    virtual bool isWorkerThread() const = 0;
    virtual ConnectionState state() const = 0;
    virtual std::string lastStateMessage() const = 0;
    virtual bool keepsLocalCursorDuringBootstrap() const = 0;
    virtual void sendKey(uint32_t keyCode, bool pressed) = 0;
    virtual void sendMouse(int x, int y, MouseButton button, bool pressed) = 0;
    virtual void sendMouseWheel(int x, int y, int delta) = 0;
    virtual void sendMouseHorizontalWheel(int x, int y, int delta) = 0;
    virtual void sendText(const std::string& text) = 0;
    virtual bool sendTextAccepted(const std::string& text) = 0;
    virtual bool sendKeyEvents(const std::vector<RemoteKeyEvent>& events) = 0;
    virtual bool sendClipboard(const uint8_t* data, uint32_t len) = 0;
    virtual ClipboardSnapshot clipboardSnapshot() const = 0;
    virtual std::string clipboardText() const = 0;
    virtual bool clipboardReady() const = 0;
    virtual void requestFrameRefresh() = 0;
    virtual int monitorCount() const = 0;
    virtual int currentMonitor() const = 0;
    virtual int pendingMonitor() const = 0;
    virtual uint64_t monitorSwitchGeneration() const = 0;
    virtual bool monitorSwitchInputBlocked() const = 0;
    virtual std::string monitorSwitchLastResult() const = 0;
    virtual bool requestMonitorSwitch(int monitor) = 0;
    virtual VncEngineRuntimeDiagnostics runtimeDiagnostics() const = 0;
    // New operations must return a status, never a silent success. Specific
    // engine request types replace these unsupported defaults as implemented.
    virtual VncOperationResult setAudioEnabled(bool) {
        return {VncOperationStatus::Unsupported, "E-VNC-AUDIO-UNSUPPORTED"};
    }
    virtual VncOperationResult requestRemoteResolution(int, int, uint64_t) {
        return {VncOperationStatus::Unsupported, "E-VNC-RESOLUTION-UNSUPPORTED"};
    }
    // The viewer's drawing area in device pixels; an engine that follows it resizes the remote display.
    virtual VncOperationResult requestViewSize(int, int, bool) {
        return {VncOperationStatus::Unsupported, "E-VNC-VIEW-SIZE-UNSUPPORTED"};
    }
    virtual VncOperationResult setPrivacyEnabled(bool) {
        return {VncOperationStatus::Unsupported, "E-VNC-PRIVACY-UNSUPPORTED"};
    }
};
struct VncEngineCallbacks {
    VncEngineCallbacks() = default;
    VncEngineCallbacks(VideoFrameCallback videoCallback, VncEngine::StateCallback stateCallback,
                       VncEngine::CursorCallback cursorCallback)
        : borrowedVideo(std::move(videoCallback)), state(std::move(stateCallback)),
          cursor(std::move(cursorCallback)) {}

    VideoFrameCallback borrowedVideo;
    VncEngine::StateCallback state;
    VncEngine::CursorCallback cursor;
    // Shared immutable objects may outlive callbacks. A factory must reject
    // an unsupported sink instead of accepting and then silently ignoring it.
    // Local consumer admission only; Accepted does not prove a GPU swap.
    std::function<VncOperationResult(std::shared_ptr<const VncMedia::RawFrameLease>)> ownedRawVideo;
    VncMedia::Scope rawScope;
    // Standard RFB: no value preserves ordinary delivery, an empty receipt
    // pauses workspace demand, and a different ready receipt needs a full frame.
    std::function<std::optional<WorkspaceRfbFrameTarget>()> workspaceFrameTarget;
    std::function<void(std::shared_ptr<const VncMedia::EncodedAccessUnit>)> encodedVideo;
    std::function<void(std::shared_ptr<const VncMedia::CompressedAudioPacket>)> compressedAudio;
    std::function<void(std::shared_ptr<const VncMedia::PcmAudioFrame>)> pcmAudio;

};
#endif
