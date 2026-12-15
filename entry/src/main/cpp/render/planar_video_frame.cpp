#include "planar_video_frame.h"
#include <algorithm>
#include <atomic>
#include <cstring>
#include <new>

namespace Render {
bool MediaFrameIdentity::valid() const {
    return owner.valid()&&connection&&network&&stream&&display&&decoder&&presentation;
}
bool MediaFrameIdentity::matches(const MediaFrameIdentity& other) const {
    return valid()&&other.valid()&&owner==other.owner&&connection==other.connection&&network==other.network&&
        stream==other.stream&&display==other.display&&decoder==other.decoder&&presentation==other.presentation;
}
// Released frame storage kept for reuse. A fresh multi-megabyte allocation
// costs page faults on every frame; a kept buffer is already mapped.
constexpr size_t kMaxSpareStorage=8;
struct VideoMemoryBudget::State {
    mutable std::mutex mutex;
    VideoMemoryStats stats;
    std::vector<std::unique_ptr<uint8_t[]>> spare; // each spareBytes long
    size_t spareBytes=0;
};
VideoMemoryBudget::VideoMemoryBudget(size_t bytes,size_t slots) {
    if(!bytes||bytes>256U*1024U*1024U||!slots||slots>64)return;
    state_=std::make_shared<State>();state_->stats.maxBytes=bytes;state_->stats.maxSlots=slots;
}
std::unique_ptr<VideoMemoryReservation> VideoMemoryBudget::reserve(size_t bytes) const {
    if(!state_||!bytes)return {};
    std::lock_guard<std::mutex> lock(state_->mutex);auto& s=state_->stats;
    if(s.currentSlots>=s.maxSlots||bytes>s.maxBytes-s.currentBytes)return {};
    auto result=std::unique_ptr<VideoMemoryReservation>(new(std::nothrow) VideoMemoryReservation(state_,bytes));
    if(!result)return {};
    s.currentBytes+=bytes;++s.currentSlots;
    s.peakBytes=std::max(s.peakBytes,s.currentBytes);s.peakSlots=std::max(s.peakSlots,s.currentSlots);
    return result;
}
VideoMemoryStats VideoMemoryBudget::snapshot() const {
    if(!state_)return {};
    std::lock_guard<std::mutex> lock(state_->mutex);return state_->stats;
}
VideoMemoryReservation::VideoMemoryReservation(std::shared_ptr<VideoMemoryBudget::State> state,size_t bytes)
    :state_(std::move(state)),bytes_(bytes) {}
VideoMemoryReservation::~VideoMemoryReservation() {
    std::lock_guard<std::mutex> lock(state_->mutex);
    state_->stats.currentBytes-=bytes_;--state_->stats.currentSlots;
}
std::unique_ptr<uint8_t[]> VideoMemoryReservation::takeStorage() {
    {
        std::lock_guard<std::mutex> lock(state_->mutex);
        if(state_->spareBytes==bytes_&&!state_->spare.empty()) {
            auto storage=std::move(state_->spare.back());state_->spare.pop_back();return storage;
        }
    }
    return std::unique_ptr<uint8_t[]>(new(std::nothrow) uint8_t[bytes_]);
}
void VideoMemoryReservation::keepStorage(std::unique_ptr<uint8_t[]> storage) {
    if(!storage)return;
    std::unique_ptr<uint8_t[]> dropped;
    std::lock_guard<std::mutex> lock(state_->mutex);
    if(state_->spareBytes!=bytes_) {
        // A new geometry: buffers of the old size are of no further use.
        for(auto& old:state_->spare)old.reset();
        state_->spare.clear();state_->spareBytes=bytes_;
    }
    const size_t limit=std::min(state_->stats.maxSlots,kMaxSpareStorage);
    if(state_->spare.size()<limit) {
        try{state_->spare.push_back(std::move(storage));}catch(const std::bad_alloc&){}
    }
}
bool describePlanarImage(const PlanarVideoFormat& format,PlanarPixelLayout layout,
                        PlanarImageGeometry& geometry,std::string& error) {
    error.clear();
    geometry={};
    // P010: a 16-bit luma plane and one plane of interleaved 16-bit Cb,Cr pairs; there is no third plane.
    const bool p010=layout==PlanarPixelLayout::P010;
    const bool ten=layout==PlanarPixelLayout::I42010Le||layout==PlanarPixelLayout::I44410Le||p010;
    const bool sub=layout==PlanarPixelLayout::I4208||layout==PlanarPixelLayout::I42010Le||p010;
    if(format.schema!=1||format.width<=0||format.height<=0||
       format.width>8192||format.height>8192||
       (format.codec!=CodecType::H264&&format.codec!=CodecType::H265&&format.codec!=CodecType::VP8&&
        format.codec!=CodecType::VP9&&format.codec!=CodecType::AV1)||format.profile>65535||format.level>65535||
       static_cast<unsigned>(format.matrix)>static_cast<unsigned>(VncMedia::ColorMatrix::Bt2020)||
       static_cast<unsigned>(format.range)>static_cast<unsigned>(VncMedia::ColorRange::Limited)||
       static_cast<unsigned>(format.primaries)>static_cast<unsigned>(VncMedia::Primaries::Bt2020)||
       static_cast<unsigned>(format.transfer)>static_cast<unsigned>(VncMedia::Transfer::Hlg)||
       (layout!=PlanarPixelLayout::I4208&&layout!=PlanarPixelLayout::I42010Le&&
        layout!=PlanarPixelLayout::I4448&&layout!=PlanarPixelLayout::I44410Le&&!p010)) {
        error="E-MEDIA-PLANE-FORMAT";return false;
    }
    std::array<size_t,3> rows{},rowBytes{};
    std::array<VncMedia::PlaneLayout,3> planes{};size_t total=0;
    const size_t planeCount=p010?2:3;
    for(size_t p=0;p<planeCount;++p) {
        const size_t divisor=p&&sub?2:1;
        rows[p]=(static_cast<size_t>(format.height)+divisor-1)/divisor;
        rowBytes[p]=((static_cast<size_t>(format.width)+divisor-1)/divisor)*(ten?2:1)*(p010&&p==1?2:1);
        const size_t size=rowBytes[p]*rows[p];
        if(size>VncMedia::kMaxRawFrameBytes-total){error="E-MEDIA-PLANE-SIZE";return false;}
        planes[p]={total,rowBytes[p]};total+=size;
    }
    if(!VncMedia::validatePlanes(format,layout,planes,planeCount,total,error))return false;
    geometry={rows,rowBytes,planes,total};return true;
}
struct PlanarVideoFrame::CanvasStorage {
    std::unique_ptr<VideoMemoryReservation> reservation;
    std::unique_ptr<uint8_t[]> bytes;
    std::atomic<size_t> readers{0};
    std::function<void()> storageRetired;

    ~CanvasStorage() {
        if (!reservation) return;
        if (bytes) reservation->keepStorage(std::move(bytes));
        reservation.reset();
        if (storageRetired) {
            try { storageRetired(); } catch (...) {}
        }
    }
};

PlanarVideoFrame::~PlanarVideoFrame() {
    if (canvasStorage_) {
        canvasStorage_->readers.fetch_sub(1, std::memory_order_release);
    }
    if(reservation_&&storage_)reservation_->keepStorage(std::move(storage_));
}

const uint8_t* PlanarVideoFrame::data() const {
    return canvasStorage_ ? canvasStorage_->bytes.get() : storage_.get();
}
std::shared_ptr<const PlanarVideoFrame> PlanarVideoFrame::copyPlanes(const VideoMemoryBudget& budget,
    MediaFrameIdentity identity,PlanarVideoFormat format,PlanarPixelLayout layout,
    const std::array<BorrowedVideoPlane,3>& source,PlanarClock clock,bool timestampKnown,std::string& error) {
    error.clear();
    if(!identity.valid()||!clock.valid()){error="E-MEDIA-PLANE-IDENTITY-OR-CLOCK";return {};}
    PlanarImageGeometry geometry;
    if(!describePlanarImage(format,layout,geometry,error))return {};
    const auto& rows=geometry.rows;const auto& rowBytes=geometry.rowBytes;const auto& planes=geometry.planes;
    // The 10-bit range check applies to low-bit words; P010 keeps its value in the high bits.
    const bool lowBitTen=format.bitDepth==10&&layout!=PlanarPixelLayout::P010;
    for(size_t p=0;p<3;++p) {
        const auto& input=source[p];
        if(rows[p]==0)continue;  // P010 has no third plane
        if(!input.data||input.capacity>VncMedia::kMaxRawFrameBytes||input.stride<rowBytes[p]||
           input.capacity<rowBytes[p]||
           (rows[p]>1&&input.stride>(input.capacity-rowBytes[p])/(rows[p]-1))) {
            error="E-MEDIA-PLANE-BOUNDS";return {};
        }
    }
    auto reservation=budget.reserve(geometry.bytes);
    if(!reservation){error="E-MEDIA-OUTPUT-BACKPRESSURE";return {};}
    try {
        auto frame=std::shared_ptr<PlanarVideoFrame>(new PlanarVideoFrame());
        // Every byte is written below: the planes are tightly packed.
        frame->storage_=reservation->takeStorage();
        if(!frame->storage_){error="E-MEDIA-PLANE-ALLOCATION";return {};}
        frame->size_=geometry.bytes;frame->reservation_=std::move(reservation);
        for(size_t p=0;p<3;++p)for(size_t row=0;row<rows[p];++row) {
            const auto* input=source[p].data+row*source[p].stride;
            if(lowBitTen)for(size_t x=0;x<rowBytes[p];x+=2) {
                const unsigned sample=static_cast<unsigned>(input[x])|(static_cast<unsigned>(input[x+1])<<8);
                if(sample>1023){error="E-MEDIA-TEN-BIT-RANGE";return {};}
            }
            std::memcpy(frame->storage_.get()+planes[p].offset+row*rowBytes[p],input,rowBytes[p]);
        }
        frame->identity_=identity;frame->format_=format;frame->layout_=layout;frame->planes_=planes;
        frame->clock_=clock;frame->timestampKnown_=timestampKnown;return frame;
    }catch(const std::bad_alloc&){error="E-MEDIA-PLANE-ALLOCATION";return {};}
}

PlanarVideoCanvas::PlanarVideoCanvas(std::function<void()> storageRetired)
    : storageRetired_(std::move(storageRetired)) {}

bool PlanarVideoCanvas::hasSnapshotCapacity() const {
    return budget_ && budget_->snapshot().currentSlots < kMaxBuffers;
}

std::shared_ptr<PlanarVideoCanvas::Storage> PlanarVideoCanvas::allocate(
    const VideoMemoryBudget& budget, size_t bytes, std::string& error) const {
    auto reservation = budget.reserve(bytes);
    if (!reservation) {
        error = "E-MEDIA-OUTPUT-BACKPRESSURE";
        return {};
    }
    try {
        auto storage = std::make_shared<Storage>();
        storage->bytes = reservation->takeStorage();
        if (storage->bytes) {
            storage->storageRetired = storageRetired_;
            storage->reservation = std::move(reservation);
            return storage;
        }
    } catch (const std::bad_alloc&) {
    }
    error = "E-MEDIA-PLANE-ALLOCATION";
    return {};
}

bool PlanarVideoCanvas::reset(PlanarVideoFormat format, PlanarPixelLayout layout, std::string& error) {
    clear();
    PlanarImageGeometry geometry;
    if (!describePlanarImage(format, layout, geometry, error)) return false;
    try {
        budget_.emplace(geometry.bytes * kMaxBuffers, kMaxBuffers);
    } catch (const std::bad_alloc&) {
        error = "E-MEDIA-PLANE-ALLOCATION";
        return false;
    }
    auto pixels = allocate(*budget_, geometry.bytes, error);
    if (!pixels) return false;

    const size_t chromaStart = geometry.planes[1].offset;
    auto* bytes = pixels->bytes.get();
    std::memset(bytes, 0, chromaStart);
    if (format.bitDepth == 10) {
        // Black luma and neutral chroma. The planar samples store 512 as 00 02.
        std::memset(bytes + chromaStart, 0, geometry.bytes - chromaStart);
        for (size_t offset = chromaStart + 1; offset < geometry.bytes; offset += 2) {
            bytes[offset] = 2;
        }
    } else {
        std::memset(bytes + chromaStart, 128, geometry.bytes - chromaStart);
    }

    format_ = format;
    layout_ = layout;
    geometry_ = geometry;
    pixels_ = std::move(pixels);
    return true;
}

void PlanarVideoCanvas::clear() {
    pixels_.reset();
    budget_.reset();
}

bool PlanarVideoCanvas::copyStrip(const PlanarVideoFrame& strip, uint8_t index, std::string& error) {
    error.clear();
    if (!pixels_ || strip.format().width != format_.width || strip.layout() != layout_) {
        error = "E-MEDIA-PLANE-FORMAT";
        return false;
    }
    PlanarImageGeometry stripGeometry;
    if (!describePlanarImage(strip.format(), layout_, stripGeometry, error)) return false;
    if (stripGeometry.rows[0] * index >= geometry_.rows[0]) return true;

    // Acquire the last retired frame's reads before reusing its storage.
    // The storage is private, so only this writer can open new reader leases.
    if (pixels_->readers.load(std::memory_order_acquire) != 0) {
        auto writable = allocate(*budget_, geometry_.bytes, error);
        if (!writable) return false;
        std::memcpy(writable->bytes.get(), pixels_->bytes.get(), geometry_.bytes);
        pixels_ = std::move(writable);
    }
    for (size_t plane = 0; plane < geometry_.planes.size(); ++plane) {
        const size_t first = stripGeometry.rows[plane] * index;
        if (first >= geometry_.rows[plane]) continue;
        const size_t rows = std::min(stripGeometry.rows[plane], geometry_.rows[plane] - first);
        const size_t rowBytes = geometry_.rowBytes[plane];
        // Width and layout match, so the tightly packed rows are contiguous on both sides.
        std::memcpy(pixels_->bytes.get() + geometry_.planes[plane].offset + first * rowBytes,
                    strip.data() + strip.planes()[plane].offset, rows * rowBytes);
    }
    return true;
}

std::shared_ptr<const PlanarVideoFrame> PlanarVideoCanvas::snapshot(
    MediaFrameIdentity identity, PlanarClock clock, std::string& error) const {
    error.clear();
    if (!identity.valid() || !clock.valid()) {
        error = "E-MEDIA-PLANE-IDENTITY-OR-CLOCK";
        return {};
    }
    if (!pixels_) return {};
    // Keep the last slot writable even when older frames are still retained.
    if (!hasSnapshotCapacity()) {
        error = "E-MEDIA-OUTPUT-BACKPRESSURE";
        return {};
    }
    try {
        auto frame = std::shared_ptr<PlanarVideoFrame>(new PlanarVideoFrame());
        frame->identity_ = identity;
        frame->format_ = format_;
        frame->layout_ = layout_;
        frame->planes_ = geometry_.planes;
        frame->clock_ = clock;
        frame->timestampKnown_ = true;
        frame->size_ = geometry_.bytes;
        // Each snapshot owns its lease until the last frame reference leaves.
        // A weak reference cannot lock a discarded frame or reach the storage.
        pixels_->readers.fetch_add(1, std::memory_order_relaxed);
        frame->canvasStorage_ = pixels_;
        return frame;
    } catch (const std::bad_alloc&) {
        error = "E-MEDIA-PLANE-ALLOCATION";
        return {};
    }
}
} // namespace Render
