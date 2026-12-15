#include "vnc_raw_frame_queue.h"
#include <algorithm>
#include <cstring>
#include <new>

namespace VncMedia {
RawFrameQueue::RawFrameQueue(Scope scope, size_t budget) : scope_(scope), budget_(budget) {}

void RawFrameQueue::Slot::includeDamage(const VideoFrame& frame, bool geometryChanged) {
    if (geometryChanged || frame.dirtyX == -1) full = true;
    if (full) return;
    const Damage patch{frame.dirtyX, frame.dirtyY, frame.dirtyX + frame.dirtyWidth, frame.dirtyY + frame.dirtyHeight};
    for (size_t i = 0; i < damageCount; ++i) {
        const auto& prior = damage[i];
        if (prior.left <= patch.left && prior.top <= patch.top &&
            prior.right >= patch.right && prior.bottom >= patch.bottom) return;
    }
    if (!mergedDamage && damageCount < damage.size()) {
        damage[damageCount++] = patch;
        return;
    }
    Damage bounds = patch;
    for (size_t i = 0; i < damageCount; ++i) {
        bounds.left = std::min(bounds.left, damage[i].left);
        bounds.top = std::min(bounds.top, damage[i].top);
        bounds.right = std::max(bounds.right, damage[i].right);
        bounds.bottom = std::max(bounds.bottom, damage[i].bottom);
    }
    damage[0] = bounds;
    damageCount = 1;
    mergedDamage = true;
}

size_t RawFrameQueue::Slot::copyPixels(const VideoFrame& frame) {
    size_t copied = 0;
    if (full) {
        copied = pixels->size();
        std::memcpy(pixels->data(), frame.data, copied);
        full = false;
    } else {
        for (size_t i = 0; i < damageCount; ++i) {
            const auto& patch = damage[i];
            const size_t rowBytes = static_cast<size_t>(patch.right - patch.left) * 4;
            for (int row = patch.top; row < patch.bottom; ++row) {
                const size_t offset = static_cast<size_t>(row) * frame.stride + static_cast<size_t>(patch.left) * 4;
                std::memcpy(pixels->data() + offset, frame.data + offset, rowBytes);
            }
            copied += rowBytes * static_cast<size_t>(patch.bottom - patch.top);
        }
    }
    damageCount = 0;
    mergedDamage = false;
    return copied;
}

bool RawFrameQueue::submit(const VideoFrame& source, const Scope& scope, std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    auto reject = [&](const char* code) { ++stats_.rejected; error = code; return false; };
    if (stopped_) return reject("E-VNC-QUEUE-CLOSED");
    if (!scope_.sameConnection(scope) || scope.stream != scope_.stream ||
        scope.decoder != scope_.decoder || scope.display < scope_.display ||
        scope.presentation < scope_.presentation ||
        ((scope.display != scope_.display) != (scope.presentation != scope_.presentation))) {
        return reject("E-VNC-QUEUE-STALE-SCOPE");
    }
    if (!source.data || !source.size || source.size > kMaxRawFrameBytes ||
        budget_ > kDefaultBudget || source.size > budget_ ||
        stats_.inFlightBytes > budget_ - source.size) {
        // The producer has already applied this update. A later dirty rectangle
        // alone cannot bring either cached slot or the displayed image up to date.
        fullNext_ = true;
        for (auto& slot : slots_) slot.full = true;
        return reject("E-VNC-QUEUE-BUDGET");
    }
    const bool changed = !scope_.matches(scope);
    if (width_ && !changed && (source.width != width_ || source.height != height_ || source.stride != stride_)) {
        return reject("E-VNC-QUEUE-GEOMETRY-SCOPE");
    }
    const auto required = RawFrameLease::requiredBytes(source, scope, error);
    if (!required) {
        ++stats_.rejected;
        fullNext_ = true;
        for (auto& slot : slots_) slot.full = true;
        return false;
    }
    for (auto& slot : slots_) slot.includeDamage(source, changed);
    // Pending packets own their buffers until replaced or taken. Clients holding
    // a previously taken lease can never observe writes into that buffer.
    if (pending_) {
        pending_.reset(); stats_.pendingBytes = 0; ++stats_.superseded; fullNext_ = true;
    }
    if (changed) fullNext_ = true;
    VideoFrame frame = source;
    if (fullNext_) {
        // Every snapshot contains the complete decoded framebuffer, including
        // changes from skipped FBU patches. A skipped patch needs a full upload.
        frame.isKeyFrame = true;
        frame.dirtyX = frame.dirtyY = -1;
        frame.dirtyWidth = frame.width; frame.dirtyHeight = frame.height;
    }
    const auto freeSlot = std::find_if(slots_.begin(), slots_.end(), [](const Slot& slot) {
        return slot.writable();
    });
    if (freeSlot == slots_.end()) {
        fullNext_ = true;
        return reject("E-VNC-QUEUE-BUDGET");
    }
    auto& other = freeSlot == slots_.begin() ? slots_.back() : slots_.front();
    size_t otherBytes = other.pixels ? other.pixels->capacity() : 0;
    if (otherBytes > budget_ - required) {
        if (!other.writable()) {
            fullNext_ = true;
            return reject("E-VNC-QUEUE-BUDGET");
        }
        other = {};
        otherBytes = 0;
    }
    auto& slot = *freeSlot;
    try {
        if (!slot.pixels || slot.pixels->capacity() < required ||
            slot.pixels->capacity() > budget_ - otherBytes) {
            slot = {};
            slot.available = std::make_shared<std::atomic<bool>>(true);
            slot.pixels = std::make_shared<std::vector<uint8_t>>(required);
        } else if (slot.pixels->size() != required) {
            slot.full = true;
            slot.pixels->resize(required);
        }
    } catch (const std::bad_alloc&) {
        fullNext_ = true;
        return reject("E-VNC-MEDIA-ALLOCATION");
    }
    stats_.copiedBytes += slot.copyPixels(source);
    auto owned = RawFrameLease::fromBuffer(frame, scope, slot.pixels, error, slot.available);
    if (!owned) { ++stats_.rejected; fullNext_ = true; return false; }
    scope_ = scope;
    width_ = source.width; height_ = source.height; stride_ = source.stride;
    pending_ = std::move(owned);
    stats_.pendingBytes = pending_->size();
    stats_.peakOwnedBytes = std::max(stats_.peakOwnedBytes, otherBytes + slot.pixels->capacity());
    ++stats_.submitted;
    fullNext_ = false;
    cv_.notify_all();
    return true;
}
std::shared_ptr<const RawFrameLease> RawFrameQueue::takeLocked() {
    if (stopped_ || stats_.inFlightBytes || !pending_) return {};
    auto frame = std::move(pending_);
    stats_.pendingBytes = 0; stats_.inFlightBytes = frame->size(); ++stats_.delivered;
    return frame;
}
std::shared_ptr<const RawFrameLease> RawFrameQueue::waitTake() {
    std::unique_lock<std::mutex> lock(mutex_);
    cv_.wait(lock, [&] { return stopped_ || (pending_ && !stats_.inFlightBytes); });
    return takeLocked();
}
std::shared_ptr<const RawFrameLease> RawFrameQueue::tryTake() {
    std::lock_guard<std::mutex> lock(mutex_);
    return takeLocked();
}
void RawFrameQueue::complete() {
    std::lock_guard<std::mutex> lock(mutex_);
    stats_.inFlightBytes = 0; cv_.notify_all();
}
bool RawFrameQueue::waitIdleWithin(std::chrono::milliseconds timeout) {
    std::unique_lock<std::mutex> lock(mutex_);
    return cv_.wait_for(lock, timeout, [&] {
        return stopped_ || (!pending_ && !stats_.inFlightBytes);
    }) && !stopped_;
}
void RawFrameQueue::stop() {
    std::lock_guard<std::mutex> lock(mutex_);
    stopped_ = true; pending_.reset(); stats_.pendingBytes = 0;
    for (auto& slot : slots_) slot = {};
    cv_.notify_all();
}
RawFrameQueue::Statistics RawFrameQueue::statistics() const {
    std::lock_guard<std::mutex> lock(mutex_); return stats_;
}
} // namespace VncMedia
