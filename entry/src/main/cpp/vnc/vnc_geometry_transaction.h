/** Single-control-lane display transaction. Wire adapters supply actual ACK/frame evidence. */
#ifndef VNC_GEOMETRY_TRANSACTION_H
#define VNC_GEOMETRY_TRANSACTION_H
#include "vnc_media_types.h"
namespace VncMedia {
class GeometryTransaction {
public:
    VncOperationResult begin(const Scope& current, int width, int height, uint64_t request) {
        if (pending_) return {VncOperationStatus::NotReady, "E-VNC-DISPLAY-PENDING"};
        if (active_.valid() && !active_.matches(current)) {
            return {VncOperationStatus::StaleGeneration, "E-VNC-DISPLAY-STALE-REQUEST"};
        }
        if (!current.valid() || !dimensions(width, height) || request == 0 || request <= lastRequest_) {
            return {VncOperationStatus::InvalidRequest, "E-VNC-DISPLAY-REQUEST"};
        }
        active_ = previous_ = current; requestedWidth_ = width; requestedHeight_ = height; lastRequest_ = request;
        pending_ = true; acknowledged_ = false;
        return {VncOperationStatus::Accepted, "VNC-DISPLAY-REQUESTED"};
    }
    VncOperationResult acknowledge(uint64_t request, const Scope& scope, int width, int height) {
        if (!pending_ || request != lastRequest_ || !previous_.sameConnection(scope) ||
            scope.stream <= previous_.stream || scope.display <= previous_.display ||
            scope.decoder <= previous_.decoder || scope.presentation < previous_.presentation) {
            return {VncOperationStatus::StaleGeneration, "E-VNC-DISPLAY-STALE-ACK"};
        }
        if (acknowledged_ || !dimensions(width, height)) {
            return {VncOperationStatus::InvalidRequest, "E-VNC-DISPLAY-ACK"};
        }
        confirmed_ = scope; width_ = width; height_ = height; acknowledged_ = true;
        return {VncOperationStatus::Accepted, "VNC-DISPLAY-ACKNOWLEDGED"};
    }
    VncOperationResult confirmFrame(const Scope& scope, int width, int height) {
        if (!pending_ || !acknowledged_ || !confirmed_.matches(scope)) {
            return {VncOperationStatus::StaleGeneration, "E-VNC-DISPLAY-STALE-FRAME"};
        }
        if (width != width_ || height != height_) return {VncOperationStatus::InvalidRequest, "E-VNC-DISPLAY-FRAME"};
        pending_ = false; active_ = confirmed_;
        return {VncOperationStatus::Accepted, "VNC-DISPLAY-CONFIRMED"};
    }
    VncOperationResult cancel(uint64_t request) {
        if (!pending_ || request != lastRequest_) return {VncOperationStatus::StaleGeneration, "E-VNC-DISPLAY-STALE-CANCEL"};
        if (acknowledged_) return {VncOperationStatus::NotReady, "E-VNC-DISPLAY-RESYNC-REQUIRED"};
        pending_ = false;
        return {VncOperationStatus::Accepted, "VNC-DISPLAY-CANCELLED"};
    }
    bool inputBlocked() const { return pending_; }
    int requestedWidth() const { return requestedWidth_; }
    int requestedHeight() const { return requestedHeight_; }
    int negotiatedWidth() const { return acknowledged_ ? width_ : 0; }
    int negotiatedHeight() const { return acknowledged_ ? height_ : 0; }
private:
    static bool dimensions(int width, int height) {
        return width > 0 && height > 0 && width <= 8192 && height <= 8192 &&
            static_cast<uint64_t>(width) * height <= 16ULL * 1024ULL * 1024ULL;
    }
    Scope active_, previous_, confirmed_;
    uint64_t lastRequest_ = 0;
    int width_ = 0, height_ = 0, requestedWidth_ = 0, requestedHeight_ = 0;
    bool pending_ = false, acknowledged_ = false;
};
} // namespace VncMedia
#endif
