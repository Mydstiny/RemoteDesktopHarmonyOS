#include "rdp_damage_accumulator.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <new>

class RdpDamageAccumulator::StorageAccess {
public:
    explicit StorageAccess(const RdpDamageAccumulator& owner)
        : owner_(owner), lock_(owner.mutex_, std::defer_lock) {
        if ((owner_.storageState_.load(std::memory_order_acquire) & kStorageRetired) != 0) {
            return;
        }
        lock_.lock();
        // Only one holder can claim frame storage at a time. Retirement can
        // race the lock acquisition and then this holder must leave it alone.
        unsigned idle = 0;
        admitted_ = owner_.storageState_.compare_exchange_strong(
            idle, kStorageInUse, std::memory_order_acq_rel, std::memory_order_acquire);
    }

    ~StorageAccess() {
        if (admitted_ &&
            owner_.storageState_.fetch_and(~kStorageInUse, std::memory_order_acq_rel) ==
                (kStorageInUse | kStorageRetired)) {
            lock_.unlock();
            owner_.releaseRetiredStorage();
        }
    }

    explicit operator bool() const { return admitted_; }

private:
    const RdpDamageAccumulator& owner_;
    std::unique_lock<std::mutex> lock_;
    bool admitted_ = false;
};

RdpDamageRect RdpDamageAccumulator::ClipRect(int frameWidth, int frameHeight,
                                             int x, int y, int width, int height) {
    RdpDamageRect result;
    if (frameWidth <= 0 || frameHeight <= 0 || width <= 0 || height <= 0) {
        return result;
    }

    const int64_t left = std::max<int64_t>(0, x);
    const int64_t top = std::max<int64_t>(0, y);
    const int64_t right = std::min<int64_t>(frameWidth,
        static_cast<int64_t>(x) + static_cast<int64_t>(width));
    const int64_t bottom = std::min<int64_t>(frameHeight,
        static_cast<int64_t>(y) + static_cast<int64_t>(height));
    if (right <= left || bottom <= top) {
        return result;
    }

    result.x = static_cast<int>(left);
    result.y = static_cast<int>(top);
    result.width = static_cast<int>(right - left);
    result.height = static_cast<int>(bottom - top);
    result.valid = true;
    return result;
}

RdpDamageRect RdpDamageAccumulator::UnionRect(const RdpDamageRect& left,
                                              const RdpDamageRect& right) {
    if (!left.valid) {
        return right;
    }
    if (!right.valid) {
        return left;
    }
    RdpDamageRect result;
    result.x = std::min(left.x, right.x);
    result.y = std::min(left.y, right.y);
    const int maxX = std::max(left.x + left.width, right.x + right.width);
    const int maxY = std::max(left.y + left.height, right.y + right.height);
    result.width = maxX - result.x;
    result.height = maxY - result.y;
    result.valid = result.width > 0 && result.height > 0;
    return result;
}

bool RdpDamageAccumulator::CoversFullThreshold(const RdpDamageRect& rect,
                                               int frameWidth, int frameHeight) {
    if (!rect.valid || frameWidth <= 0 || frameHeight <= 0) {
        return false;
    }
    const uint64_t damagePixels = static_cast<uint64_t>(rect.width) *
        static_cast<uint64_t>(rect.height);
    const uint64_t framePixels = static_cast<uint64_t>(frameWidth) *
        static_cast<uint64_t>(frameHeight);
    return damagePixels * 100U >= framePixels * kFullFrameThresholdPercent;
}

RdpDamageUpdateResult RdpDamageAccumulator::update(
    const uint8_t* data, size_t size, int width, int height, int sourceStride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight,
    uint64_t rendererGeneration, bool forceFullResync) {
    return update(data, size, width, height, sourceStride, dirtyX, dirtyY,
                  dirtyWidth, dirtyHeight, rendererGeneration, forceFullResync, nullptr, 0);
}

RdpDamageUpdateResult RdpDamageAccumulator::update(
    const uint8_t* data, size_t size, int width, int height, int sourceStride,
    int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight,
    uint64_t rendererGeneration, bool forceFullResync,
    const RdpDamageRect* exactRects, size_t exactRectCount) {
    RdpDamageUpdateResult result;
    if (!data || width <= 0 || width > std::numeric_limits<int>::max() / 4 ||
        height <= 0 || sourceStride < width * 4 ||
        rendererGeneration == 0) {
        return result;
    }
    const size_t requiredSourceBytes =
        static_cast<size_t>(height - 1) * static_cast<size_t>(sourceStride) +
        static_cast<size_t>(width) * 4U;
    if (requiredSourceBytes > size) {
        return result;
    }

    const RdpDamageRect clipped = ClipRect(
        width, height, dirtyX, dirtyY, dirtyWidth, dirtyHeight);
    const StorageAccess access(*this);
    if (!access) {
        return result;
    }
    const size_t frameBytes = static_cast<size_t>(width) *
        static_cast<size_t>(height) * 4U;
    const bool dimensionsChanged = width_ != width || height_ != height ||
        stride_ != width * 4;
    const bool generationChanged = rendererGeneration_ != rendererGeneration;

    // A retained-only redraw already contains a complete, current desktop
    // frame. Promote that buffer back to producer staging before applying the
    // next GDI dirty rectangle. This keeps recovery from turning the first
    // post-refresh cursor/window update into another 1920x1080 copy/upload.
    if (!forceFullResync && !dimensionsChanged && !generationChanged && clipped.valid &&
        stagingNeedsFullResync_ && !stagingHasCurrentFrame_ && hasCompleteRetainedFrame(frameBytes)) {
        staging_.swap(retainedFrame_);
        stagingHasCurrentFrame_ = true;
        stagingNeedsFullResync_ = false;
        stagingVersion_ = retainedFrameVersion_;
        retainedFrameVersion_ = 0;
        fullFrameSpareSynchronized_ = !fullFrameSpare_.empty();
    }

    const bool geometryChanged = dimensionsChanged || staging_.size() != frameBytes;
    const bool fullResync = forceFullResync || geometryChanged || generationChanged ||
        !clipped.valid || stagingNeedsFullResync_ || !stagingHasCurrentFrame_;

    const int tightStride = width * 4;
    try {
        if (fullResync) {
            // Reuse the producer buffer whenever the geometry is stable.  The
            // old implementation allocated a replacement while EndPaint held
            // the callback lease, which amplified allocator and mutex stalls.
            staging_.resize(frameBytes);
            for (int row = 0; row < height; ++row) {
                std::memcpy(staging_.data() +
                                static_cast<size_t>(row) * static_cast<size_t>(tightStride),
                            data + static_cast<size_t>(row) * static_cast<size_t>(sourceStride),
                            static_cast<size_t>(tightStride));
            }
            // Allocate the producer spare and the retained/recovery slot once,
            // but do not mirror the source frame into either one.  The old
            // path copied the entire 1920x1080 surface twice while EndPaint
            // held the FreeRDP callback lease.  These buffers only need valid
            // capacity; ownership handoff and recycle below fill them without
            // another full-frame memcpy.
            if (fullFrameSpare_.size() != frameBytes) {
                fullFrameSpare_.resize(frameBytes);
            }
            if (dimensionsChanged || retainedFrame_.size() != frameBytes) {
                retainedFrameVersion_ = 0;
                retainedFrame_.resize(frameBytes);
            }
            fullFrameSpareSynchronized_ = !fullFrameSpare_.empty();
            bootstrapSpareAvailable_ = false;
            width_ = width;
            height_ = height;
            stride_ = tightStride;
            rendererGeneration_ = rendererGeneration;
            ++stagingVersion_;
            stagingNeedsFullResync_ = false;
            stagingHasCurrentFrame_ = true;
            pendingDamage_ = {0, 0, width, height, true};
            pendingFullFrame_ = true;
            result.copiedBytes = static_cast<uint64_t>(tightStride) *
                static_cast<uint64_t>(height);
        } else {
            const auto copyRect = [&](const RdpDamageRect& rect) {
                const size_t rowBytes = static_cast<size_t>(rect.width) * 4U;
                const size_t xBytes = static_cast<size_t>(rect.x) * 4U;
                for (int row = 0; row < rect.height; ++row) {
                    const size_t y = static_cast<size_t>(rect.y + row);
                    std::memcpy(staging_.data() + y * static_cast<size_t>(stride_) + xBytes,
                                data + y * static_cast<size_t>(sourceStride) + xBytes, rowBytes);
                }
                result.copiedBytes += static_cast<uint64_t>(rowBytes) * static_cast<uint64_t>(rect.height);
            };

            // FreeRDP records each invalidation in addition to its bounding
            // rectangle. Fall back to the bounds if the list is incomplete,
            // or would copy as many pixels as a single bounding read.
            bool copiedExact = false;
            if (exactRects && exactRectCount > 1 && exactRectCount <= kMaxExactDamageRects) {
                std::array<RdpDamageRect, kMaxExactDamageRects> rects;
                size_t count = 0;
                RdpDamageRect bounds;
                uint64_t pixels = 0;
                bool complete = true;
                for (size_t i = 0; i < exactRectCount; ++i) {
                    const auto& exact = exactRects[i];
                    if (!exact.valid) {
                        complete = false;
                        break;
                    }
                    const auto rect = ClipRect(width, height, exact.x, exact.y, exact.width, exact.height);
                    if (!rect.valid) continue;
                    rects[count++] = rect;
                    bounds = UnionRect(bounds, rect);
                    pixels += static_cast<uint64_t>(rect.width) * static_cast<uint64_t>(rect.height);
                }
                const uint64_t boundingPixels =
                    static_cast<uint64_t>(clipped.width) * static_cast<uint64_t>(clipped.height);
                if (complete && bounds.valid && bounds.x == clipped.x && bounds.y == clipped.y &&
                    bounds.width == clipped.width && bounds.height == clipped.height && pixels < boundingPixels) {
                    for (size_t i = 0; i < count; ++i) {
                        copyRect(rects[i]);
                    }
                    copiedExact = true;
                }
            }
            if (!copiedExact) {
                copyRect(clipped);
            }

            ++stagingVersion_;
            stagingHasCurrentFrame_ = true;
            pendingDamage_ = UnionRect(pendingDamage_, clipped);
            if (CoversFullThreshold(pendingDamage_, width_, height_)) {
                pendingDamage_ = {0, 0, width_, height_, true};
                pendingFullFrame_ = true;
            }
        }
    } catch (const std::bad_alloc&) {
        result.allocationFailed = true;
        return result;
    } catch (...) {
        result.allocationFailed = true;
        return result;
    }

    result.accepted = true;
    result.fullResync = fullResync || pendingFullFrame_;
    return result;
}

bool RdpDamageAccumulator::hasCompleteRetainedFrame(size_t frameBytes) const {
    return retainedFrameVersion_ != 0 && retainedFrameVersion_ == stagingVersion_ &&
        retainedFrame_.size() == frameBytes;
}

bool RdpDamageAccumulator::requestFullSnapshot(uint64_t rendererGeneration) {
    const StorageAccess access(*this);
    if (!access || rendererGeneration == 0 || width_ <= 0 || height_ <= 0) {
        return false;
    }
    const size_t frameBytes = static_cast<size_t>(stride_) * static_cast<size_t>(height_);
    if ((!stagingHasCurrentFrame_ || staging_.size() != frameBytes) &&
        !hasCompleteRetainedFrame(frameBytes)) {
        // Keep the current renderer generation so the borrowed complete
        // frame can still be reclaimed when its consumer returns it.
        return false;
    }
    rendererGeneration_ = rendererGeneration;
    pendingDamage_ = {0, 0, width_, height_, true};
    pendingFullFrame_ = true;
    preferRetainedRefresh_ = true;
    return true;
}

RdpDamageSnapshot RdpDamageAccumulator::takeSnapshot() {
    RdpDamageSnapshot snapshot;
    const StorageAccess access(*this);
    if (!access || !pendingDamage_.valid) {
        return snapshot;
    }

    const bool fullFrame = pendingFullFrame_;
    const size_t frameBytes = static_cast<size_t>(stride_) * static_cast<size_t>(height_);
    const bool hasCurrentStaging = stagingHasCurrentFrame_ && staging_.size() == frameBytes;
    if (!hasCurrentStaging && (!fullFrame || !hasCompleteRetainedFrame(frameBytes))) {
        return snapshot;
    }
    const RdpDamageRect damage = fullFrame ?
        RdpDamageRect{0, 0, width_, height_, true} : pendingDamage_;
    const int snapshotStride = damage.width * 4;
    const size_t snapshotBytes = static_cast<size_t>(snapshotStride) *
        static_cast<size_t>(damage.height);
    if (snapshotBytes > snapshotAllocationLimit_) {
        return snapshot;
    }

    uint64_t sourceVersion = stagingVersion_;
    try {
        if (fullFrame) {
            // Move the immutable full frame out of the producer path.  A
            // reusable spare keeps a writable buffer available for the next
            // GDI callback; the retained slot gives the renderer a third
            // ownership state so a fast producer never falls back to a full
            // mirror copy.
            if (hasCurrentStaging) {
                if (fullFrameSpare_.empty() && retainedFrame_.empty()) {
                    snapshot.deferred = true;
                    return snapshot;
                }
                snapshot.pixels.swap(staging_);
                sourceVersion = stagingVersion_;
                if (!fullFrameSpare_.empty()) {
                    staging_.swap(fullFrameSpare_);
                } else {
                    staging_.swap(retainedFrame_);
                    retainedFrameVersion_ = 0;
                }
                stagingHasCurrentFrame_ = false;
            } else {
                snapshot.pixels.swap(retainedFrame_);
                sourceVersion = retainedFrameVersion_;
                retainedFrameVersion_ = 0;
                stagingHasCurrentFrame_ = false;
                snapshot.fromRetainedFrame = true;
            }
            fullFrameSpareSynchronized_ = !fullFrameSpare_.empty();
            stagingNeedsFullResync_ = false;
        } else {
            // Dirty rectangles remain a bounded copy, but use a reusable
            // scratch buffer instead of allocating a vector for every cursor
            // update.
            dirtySnapshotScratch_.resize(snapshotBytes);
            snapshot.pixels.swap(dirtySnapshotScratch_);
            for (int row = 0; row < damage.height; ++row) {
                const size_t sourceOffset =
                    static_cast<size_t>(damage.y + row) * static_cast<size_t>(stride_) +
                    static_cast<size_t>(damage.x) * 4U;
                std::memcpy(snapshot.pixels.data() +
                                static_cast<size_t>(row) * static_cast<size_t>(snapshotStride),
                            staging_.data() + sourceOffset,
                            static_cast<size_t>(snapshotStride));
            }
        }
    } catch (...) {
        return RdpDamageSnapshot();
    }

    snapshot.valid = true;
    snapshot.fullFrame = fullFrame;
    snapshot.width = width_;
    snapshot.height = height_;
    snapshot.stride = snapshotStride;
    snapshot.damage = damage;
    snapshot.rendererGeneration = rendererGeneration_;
    // Full snapshots transfer ownership of an already staged buffer; only a
    // dirty snapshot performs a CPU copy at this point.
    snapshot.snapshotCopiedBytes = fullFrame ? 0 : snapshotBytes;
    snapshot.sourceVersion = sourceVersion;
    snapshot.retainOnRecycle = fullFrame && preferRetainedRefresh_;
    pendingDamage_ = RdpDamageRect();
    pendingFullFrame_ = false;
    preferRetainedRefresh_ = false;
    return snapshot;
}

void RdpDamageAccumulator::recycleSnapshot(RdpDamageSnapshot&& snapshot) {
    if (!snapshot.valid || snapshot.pixels.empty()) {
        return;
    }
    const StorageAccess access(*this);
    if (!access) {
        return;
    }
    if (!snapshot.fullFrame) {
        dirtySnapshotScratch_.swap(snapshot.pixels);
        return;
    }

    const size_t frameBytes = static_cast<size_t>(width_) *
        static_cast<size_t>(height_) * 4U;
    if (snapshot.rendererGeneration != rendererGeneration_ ||
        snapshot.width != width_ || snapshot.height != height_ || snapshot.stride != stride_ ||
        snapshot.pixels.size() != frameBytes) {
        return;
    }

    // Keep three ownership states in rotation without copying: the producer
    // staging buffer, the renderer-owned snapshot and the spare/recovery
    // buffers.  If no producer update arrived while the renderer consumed
    // the frame, put that exact buffer back into staging so the next dirty
    // callback can update only its changed rows.  If a newer update did
    // arrive, leave its staging buffer untouched and use the consumed frame
    // as retained/spare storage instead.
    const bool producerAdvanced = stagingVersion_ != snapshot.sourceVersion;
    if (!producerAdvanced && snapshot.retainOnRecycle) {
        retainedFrame_.swap(snapshot.pixels);
        retainedFrameVersion_ = snapshot.sourceVersion;
        if (!snapshot.pixels.empty()) {
            fullFrameSpare_.swap(snapshot.pixels);
        }
        stagingHasCurrentFrame_ = false;
        stagingNeedsFullResync_ = true;
    } else if (!producerAdvanced && !snapshot.fromRetainedFrame && !staging_.empty()) {
        staging_.swap(snapshot.pixels);
        stagingHasCurrentFrame_ = true;
        if (!snapshot.pixels.empty()) {
            fullFrameSpare_.swap(snapshot.pixels);
        }
    } else {
        retainedFrame_.swap(snapshot.pixels);
        retainedFrameVersion_ = snapshot.sourceVersion;
        if (!snapshot.pixels.empty()) {
            fullFrameSpare_.swap(snapshot.pixels);
        }
        if (!producerAdvanced && snapshot.fromRetainedFrame) {
            stagingHasCurrentFrame_ = false;
            stagingNeedsFullResync_ = true;
        }
    }
    fullFrameSpareSynchronized_ = !fullFrameSpare_.empty();
}

void RdpDamageAccumulator::clear() {
    const StorageAccess access(*this);
    if (!access) {
        return;
    }
    staging_.clear();
    fullFrameSpare_.clear();
    retainedFrame_.clear();
    dirtySnapshotScratch_.clear();
    width_ = 0;
    height_ = 0;
    stride_ = 0;
    rendererGeneration_ = 0;
    pendingDamage_ = RdpDamageRect();
    pendingFullFrame_ = false;
    fullFrameSpareSynchronized_ = false;
    bootstrapSpareAvailable_ = true;
    stagingNeedsFullResync_ = false;
    stagingHasCurrentFrame_ = false;
    stagingVersion_ = 0;
    retainedFrameVersion_ = 0;
    preferRetainedRefresh_ = false;
}

void RdpDamageAccumulator::retire() noexcept {
    // Once retired, no new access can claim frame storage. An admitted
    // holder frees it on exit, even if no one touches the accumulator again.
    if (storageState_.fetch_or(kStorageRetired, std::memory_order_acq_rel) == 0) {
        releaseRetiredStorage();
    }
}

void RdpDamageAccumulator::releaseRetiredStorage() const noexcept {
    // Snapshots already moved to the worker remain its own storage.
    std::vector<uint8_t>().swap(staging_);
    std::vector<uint8_t>().swap(fullFrameSpare_);
    std::vector<uint8_t>().swap(retainedFrame_);
    std::vector<uint8_t>().swap(dirtySnapshotScratch_);
    storageState_.store(kStorageRetired | kStorageReleased, std::memory_order_release);
}

std::optional<size_t> RdpDamageAccumulator::allocatedFrameBytesForTest(
    const std::function<void()>& whileLocked) const {
    const StorageAccess access(*this);
    if (!access) {
        if ((storageState_.load(std::memory_order_acquire) & kStorageReleased) != 0) {
            return 0;
        }
        return std::nullopt;
    }
    if (whileLocked) {
        whileLocked();
    }
    return staging_.capacity() + fullFrameSpare_.capacity() +
        retainedFrame_.capacity() + dirtySnapshotScratch_.capacity();
}

bool RdpDamageAccumulator::hasPending() const {
    const StorageAccess access(*this);
    return access && pendingDamage_.valid;
}

void RdpDamageAccumulator::setSnapshotAllocationLimitForTest(size_t limit) {
    const StorageAccess access(*this);
    if (access) {
        snapshotAllocationLimit_ = limit;
    }
}
