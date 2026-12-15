/**
 * rdp_frame_pump.h - latest-frame render worker for FreeRDP GDI frames
 */

#ifndef RDP_FRAME_PUMP_H
#define RDP_FRAME_PUMP_H

#include "rdp_presentation_metrics.h"
#include "rdp_damage_accumulator.h"
#include "rdp_gl_upload_gate.h"
#include "rdp_graphics_lifecycle.h"
#include "render/video_perf_counters.h"

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <memory>

struct RdpFrameSubmission {
    std::shared_ptr<RdpDamageAccumulator> damageSource;
    Render::DecoderSessionIdentity owner;
    uint64_t pumpGeneration = 0;
    int64_t enqueuedAtUs = 0;
    int64_t callbackUs = 0;
};

class RdpFramePump {
public:
    RdpFramePump();
    ~RdpFramePump();

    RdpFramePump(const RdpFramePump&) = delete;
    RdpFramePump& operator=(const RdpFramePump&) = delete;

    bool start(Render::DecoderSessionIdentity owner = {});
    // Cancel queued work without waiting. The worker holds its state until joined.
    void requestStop();
    void stop();
    bool stopWithin(std::chrono::milliseconds timeout);
    static bool drainDeferredJoinsWithin(std::chrono::milliseconds timeout);
    static bool shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout);
    static std::size_t deferredJoinRemaining();
    bool submitLatest(RdpFrameSubmission&& submission);
    /** Queue the latest logical desktop size before the worker presents its next frame. */
    bool requestSourceSize(const RdpRendererGeometryRequest& size);
    /** Request a transform-only redraw; caller only wakes this worker. */
    void requestTransformRefresh();
    void invalidatePending();
    bool isRunning() const;

    void recordInvalid(uint64_t pixels, int64_t callbackUs, int64_t nowUs);
    void recordCopy(uint64_t copiedBytes, int64_t copyUs, int64_t nowUs);
    RdpPresentationMetricsSnapshot metricsSnapshot(int64_t nowUs);
    int64_t lastWorkerCostUs() const;
    int targetFps() const;
    int64_t targetIntervalUs() const;
    uint64_t adaptationCount() const;
    RdpGlUploadGateSnapshot glUploadGateSnapshot() const;
    bool consumeFullResyncRequired();

    uint64_t submitted() const;
    uint64_t rendered() const;
    uint64_t replaced() const;
    uint64_t rejected() const;

private:
    struct PumpState;
    class Reaper;
    static Reaper& reaper();

    const std::shared_ptr<PumpState> state_;
};

#endif // RDP_FRAME_PUMP_H
