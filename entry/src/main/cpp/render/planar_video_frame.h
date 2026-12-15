#pragma once
#include "vnc/vnc_media_types.h"
#include <array>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <vector>

namespace Render {
// These descriptors have no protocol-specific ownership. Existing format values
// remain shared with the VNC contract; Moonlight need not invent a VNC engine.
using PlanarVideoFormat = VncMedia::VideoFormat;
using PlanarPixelLayout = VncMedia::PixelLayout;
using PlanarClock = VncMedia::Clock;
struct MediaFrameIdentity {
    DecoderSessionIdentity owner;
    uint64_t connection=0,network=0,stream=0,display=0,decoder=0,presentation=0;
    bool valid() const;
    bool matches(const MediaFrameIdentity& other) const;
};
struct VideoMemoryStats {
    size_t currentBytes=0,peakBytes=0,currentSlots=0,peakSlots=0,maxBytes=0,maxSlots=0;
};
class VideoMemoryReservation;
class VideoMemoryBudget {
public:
    // Invalid budgets never admit an allocation. Limits cannot be increased.
    VideoMemoryBudget(size_t bytes,size_t slots);
    std::unique_ptr<VideoMemoryReservation> reserve(size_t bytes) const;
    VideoMemoryStats snapshot() const;
private:
    struct State;
    std::shared_ptr<State> state_;
    friend class VideoMemoryReservation;
};
class VideoMemoryReservation final {
public:
    ~VideoMemoryReservation();
    VideoMemoryReservation(const VideoMemoryReservation&)=delete;
    VideoMemoryReservation& operator=(const VideoMemoryReservation&)=delete;
    // Storage of the reserved size, uninitialized: a buffer a released frame
    // of the same budget left behind, or a new one. Null on allocation failure.
    std::unique_ptr<uint8_t[]> takeStorage();
    // Keep a released frame's storage for the next frame of this budget.
    void keepStorage(std::unique_ptr<uint8_t[]> storage);
private:
    VideoMemoryReservation(std::shared_ptr<VideoMemoryBudget::State> state,size_t bytes);
    std::shared_ptr<VideoMemoryBudget::State> state_;
    size_t bytes_=0;
    friend class VideoMemoryBudget;
};
struct BorrowedVideoPlane {
    const uint8_t* data=nullptr;
    size_t capacity=0,stride=0;
};
struct PlanarImageGeometry {
    std::array<size_t,3> rows{},rowBytes{};
    std::array<VncMedia::PlaneLayout,3> planes{};
    size_t bytes=0;
};
bool describePlanarImage(const PlanarVideoFormat& format,PlanarPixelLayout layout,
                        PlanarImageGeometry& geometry,std::string& error);
class PlanarVideoFrame final {
public:
    // Source pointers are borrowed only for this call. The result is immutable,
    // tightly packed, and retains its budget until the last consumer releases it.
    ~PlanarVideoFrame();
    PlanarVideoFrame(const PlanarVideoFrame&)=delete;
    PlanarVideoFrame& operator=(const PlanarVideoFrame&)=delete;
    static std::shared_ptr<const PlanarVideoFrame> copyPlanes(const VideoMemoryBudget& budget,
        MediaFrameIdentity identity,PlanarVideoFormat format,PlanarPixelLayout layout,
        const std::array<BorrowedVideoPlane,3>& source,PlanarClock clock,bool timestampKnown,
        std::string& error);
    const MediaFrameIdentity& identity() const {return identity_;}
    const PlanarVideoFormat& format() const {return format_;}
    PlanarPixelLayout layout() const {return layout_;}
    const std::array<VncMedia::PlaneLayout,3>& planes() const {return planes_;}
    const uint8_t* data() const;
    size_t size() const {return size_;}
    PlanarClock clock() const {return clock_;}
    bool timestampKnown() const {return timestampKnown_;}
private:
    PlanarVideoFrame()=default;
    MediaFrameIdentity identity_;
    PlanarVideoFormat format_;
    PlanarPixelLayout layout_=PlanarPixelLayout::I4208;
    std::array<VncMedia::PlaneLayout,3> planes_{};
    PlanarClock clock_;
    bool timestampKnown_=false;
    std::unique_ptr<VideoMemoryReservation> reservation_;
    std::unique_ptr<uint8_t[]> storage_;
    struct CanvasStorage;
    std::shared_ptr<CanvasStorage> canvasStorage_;
    size_t size_=0;
    friend class PlanarVideoCanvas;
};

// One writer assembles already validated, tightly packed horizontal strips.
// The published frame and its metadata remain immutable for all consumers.
class PlanarVideoCanvas final {
public:
    // The callback follows each retired storage lease, after its slot is returned.
    explicit PlanarVideoCanvas(std::function<void()> storageRetired = {});
    PlanarVideoCanvas(const PlanarVideoCanvas&) = delete;
    PlanarVideoCanvas& operator=(const PlanarVideoCanvas&) = delete;

    bool reset(PlanarVideoFormat format, PlanarPixelLayout layout, std::string& error);
    void clear();
    bool ready() const { return pixels_ != nullptr; }
    bool hasSnapshotCapacity() const;
    const PlanarVideoFormat& format() const { return format_; }
    PlanarPixelLayout layout() const { return layout_; }
    bool copyStrip(const PlanarVideoFrame& strip, uint8_t index, std::string& error);
    std::shared_ptr<const PlanarVideoFrame> snapshot(MediaFrameIdentity identity, PlanarClock clock,
                                                    std::string& error) const;

private:
    using Storage = PlanarVideoFrame::CanvasStorage;
    static constexpr size_t kMaxBuffers = 3; // Two retained snapshots and one writable canvas.
    std::shared_ptr<Storage> allocate(const VideoMemoryBudget& budget, size_t bytes, std::string& error) const;

    PlanarVideoFormat format_;
    PlanarPixelLayout layout_ = PlanarPixelLayout::I4208;
    PlanarImageGeometry geometry_;
    std::optional<VideoMemoryBudget> budget_;
    std::shared_ptr<Storage> pixels_;
    std::function<void()> storageRetired_;
};
} // namespace Render
