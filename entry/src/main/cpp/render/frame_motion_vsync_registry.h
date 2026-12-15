#ifndef REMOTEDESK_RENDER_FRAME_MOTION_VSYNC_REGISTRY_H
#define REMOTEDESK_RENDER_FRAME_MOTION_VSYNC_REGISTRY_H

#include <cstdint>
#include <map>
#include <memory>
#include <mutex>

namespace Render {

/**
 * Outstanding vsync requests of the picture-transition clock. The platform callback gets a token, never a heap
 * pointer: the box behind it is a shared_ptr owned here and refers to its clock only weakly. A callback that never
 * comes (the vsync object destroyed with a request pending) no longer leaks its box, because the clock drops its own
 * token when it dies; a late callback for a dropped token finds nothing and does nothing.
 */
template <typename Owner>
class FrameMotionVsyncRegistry {
public:
    struct Box {
        std::weak_ptr<Owner> owner;
    };

    /** Registers a request; 0 only when the box could not be allocated. */
    uint64_t Admit(const std::shared_ptr<Owner>& owner) {
        std::lock_guard<std::mutex> lock(mutex_);
        try {
            uint64_t token = ++next_;
            if (token == 0) {
                token = ++next_;
            }
            boxes_[token] = std::make_shared<Box>(Box{owner});
            return token;
        } catch (...) {
            return 0;
        }
    }

    /** The callback side: removes the token and returns its clock when that is still alive. */
    std::shared_ptr<Owner> Take(uint64_t token) {
        std::shared_ptr<Box> box;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            const auto found = boxes_.find(token);
            if (found == boxes_.end()) {
                return nullptr;
            }
            box = std::move(found->second);
            boxes_.erase(found);
        }
        return box->owner.lock();
    }

    /** The owner side: a failed request, or a clock that dies while its request is pending. */
    void Drop(uint64_t token) {
        std::lock_guard<std::mutex> lock(mutex_);
        boxes_.erase(token);
    }

    size_t Size() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return boxes_.size();
    }

    static void* TokenData(uint64_t token) {
        return reinterpret_cast<void*>(static_cast<uintptr_t>(token));
    }

    static uint64_t TokenFromData(void* data) {
        return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(data));
    }

private:
    mutable std::mutex mutex_;
    uint64_t next_ = 0;
    std::map<uint64_t, std::shared_ptr<Box>> boxes_;
};

}  // namespace Render

#endif  // REMOTEDESK_RENDER_FRAME_MOTION_VSYNC_REGISTRY_H
