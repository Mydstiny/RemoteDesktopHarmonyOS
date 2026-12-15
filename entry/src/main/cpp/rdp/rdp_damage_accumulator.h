#ifndef RDP_DAMAGE_ACCUMULATOR_H
#define RDP_DAMAGE_ACCUMULATOR_H

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <limits>
#include <mutex>
#include <optional>
#include <vector>

struct RdpDamageRect {
    int x = 0;
    int y = 0;
    int width = 0;
    int height = 0;
    bool valid = false;
};

struct RdpDamageUpdateResult {
    bool accepted = false;
    bool fullResync = false;
    bool allocationFailed = false;
    uint64_t copiedBytes = 0;
};

struct RdpDamageSnapshot {
    bool valid = false;
    bool fullFrame = false;
    bool deferred = false;
    int64_t retryAtUs = 0;
    std::vector<uint8_t> pixels;
    int width = 0;
    int height = 0;
    int stride = 0;
    RdpDamageRect damage;
    uint64_t rendererGeneration = 0;
    uint64_t snapshotCopiedBytes = 0;
    bool fromRetainedFrame = false;
    bool retainOnRecycle = false;
    // Internal version of the accumulator state at snapshot selection.  It
    // lets the producer recycle a full-frame buffer only when no newer GDI
    // update has arrived while the renderer was consuming it.
    uint64_t sourceVersion = 0;
};

class RdpDamageAccumulator {
public:
    static constexpr uint64_t kFullFrameThresholdPercent = 70;
    static constexpr size_t kMaxExactDamageRects = 16;

    static RdpDamageRect ClipRect(int frameWidth, int frameHeight,
                                  int x, int y, int width, int height);

    RdpDamageUpdateResult update(const uint8_t* data, size_t size,
                                 int width, int height, int sourceStride,
                                 int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight,
                                 uint64_t rendererGeneration, bool forceFullResync);
    // Use the exact regions to stage source pixels when they agree with the
    // invalid bounds. The snapshot keeps the existing single-rectangle contract.
    RdpDamageUpdateResult update(const uint8_t* data, size_t size,
                                 int width, int height, int sourceStride,
                                 int dirtyX, int dirtyY, int dirtyWidth, int dirtyHeight,
                                 uint64_t rendererGeneration, bool forceFullResync,
                                 const RdpDamageRect* exactRects, size_t exactRectCount);
    bool requestFullSnapshot(uint64_t rendererGeneration);
    RdpDamageSnapshot takeSnapshot();
    // Return a consumed snapshot's storage to the accumulator.  Full-frame
    // snapshots are recycled only when the backing frame is still current;
    // stale storage is discarded instead of being exposed to a later frame.
    void recycleSnapshot(RdpDamageSnapshot&& snapshot);
    void clear();
    // A stopped pipeline rejects future writes and recycling, including
    // callbacks already holding a reference to this accumulator.
    void retire() noexcept;
    bool hasPending() const;
    void setSnapshotAllocationLimitForTest(size_t limit);
    // An empty result means retirement has been published and reclamation
    // is still in progress. The optional test callback holds the storage lock.
    std::optional<size_t> allocatedFrameBytesForTest(
        const std::function<void()>& whileLocked = {}) const;

private:
    class StorageAccess;
    static constexpr unsigned kStorageInUse = 1U;
    static constexpr unsigned kStorageRetired = 2U;
    static constexpr unsigned kStorageReleased = 4U;
    static_assert(std::atomic<unsigned>::is_always_lock_free);

    bool hasCompleteRetainedFrame(size_t frameBytes) const;
    void releaseRetiredStorage() const noexcept;

    static RdpDamageRect UnionRect(const RdpDamageRect& left,
                                   const RdpDamageRect& right);
    static bool CoversFullThreshold(const RdpDamageRect& rect,
                                    int frameWidth, int frameHeight);

    mutable std::mutex mutex_;
    mutable std::atomic<unsigned> storageState_{0};
    // The final admitted access can release these caches, including a reader.
    mutable std::vector<uint8_t> staging_;
    // A bootstrap full-frame buffer lets the first snapshot hand ownership to
    // the render worker without blocking the producer. After that handoff,
    // the worker-retained frame is kept only as a recovery source; normal
    // dirty/full updates never mirror every row into a second buffer.
    mutable std::vector<uint8_t> fullFrameSpare_;
    mutable std::vector<uint8_t> retainedFrame_;
    mutable std::vector<uint8_t> dirtySnapshotScratch_;
    int width_ = 0;
    int height_ = 0;
    int stride_ = 0;
    uint64_t rendererGeneration_ = 0;
    RdpDamageRect pendingDamage_;
    bool pendingFullFrame_ = false;
    bool fullFrameSpareSynchronized_ = false;
    bool bootstrapSpareAvailable_ = true;
    bool stagingNeedsFullResync_ = false;
    // A buffer can remain allocated after its ownership has moved to the
    // renderer.  Keep validity separate from capacity so a retained-only
    // redraw never presents stale spare-buffer bytes as a new desktop frame.
    bool stagingHasCurrentFrame_ = false;
    uint64_t stagingVersion_ = 0;
    uint64_t retainedFrameVersion_ = 0;
    bool preferRetainedRefresh_ = false;
    size_t snapshotAllocationLimit_ = std::numeric_limits<size_t>::max();
};

#endif // RDP_DAMAGE_ACCUMULATOR_H
