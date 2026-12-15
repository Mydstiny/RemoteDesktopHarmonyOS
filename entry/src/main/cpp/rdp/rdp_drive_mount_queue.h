#ifndef RDP_DRIVE_MOUNT_QUEUE_H
#define RDP_DRIVE_MOUNT_QUEUE_H

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <utility>
#include <vector>

struct s_rdpdr_client_context;

class RdpDriveRemovalResult {
public:
    void complete(bool removed) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            result_ = removed;
        }
        changed_.notify_all();
    }

    bool waitFor(std::chrono::milliseconds budget) {
        std::unique_lock<std::mutex> lock(mutex_);
        return changed_.wait_for(lock, budget, [this] { return result_.has_value(); }) && *result_;
    }

private:
    std::mutex mutex_;
    std::condition_variable changed_;
    std::optional<bool> result_;
};

// Protected by the adapter's RDPDR mutex. The event worker keeps at most one
// command in flight per carrier; the native worker owns device mutations.
class RdpDriveMountQueue {
public:
    enum class Operation { Mount, Remove };
    struct Work {
        s_rdpdr_client_context* channel;
        uint64_t generation;
        uint64_t epoch;
        uint64_t serial;
        uint64_t request;
        Operation operation;
        uint32_t deviceId = 0;
        std::string name;
        std::string path;
        // RDP-20: further folders (name, path) announced after the main one; on Remove, their device IDs.
        std::vector<std::pair<std::string, std::string>> extras;
        std::vector<uint32_t> extraDeviceIds;
    };
    using Extras = std::vector<std::pair<std::string, std::string>>;

    void beginSession(uint64_t generation) {
        retireCarrier();
        pending_.reset();
        lastMount_.reset();
        generation_ = generation;
        initialRequest_ = ++request_;
    }

    bool endSession(uint64_t generation) {
        if (!generation || generation_ != generation) return false;
        beginSession(0);
        return true;
    }

    bool attach(s_rdpdr_client_context* channel, uint64_t generation) {
        if (!channel || !generation || generation != generation_ || channel == channel_) return false;
        if (channel_) retireCarrier();
        channel_ = channel;
        ++epoch_;
        return true;
    }

    bool detach(s_rdpdr_client_context* channel, uint64_t generation) {
        if (!channel_ || generation != generation_ || (channel && channel != channel_)) return false;
        retireCarrier();
        return true;
    }

    s_rdpdr_client_context* channel() const { return channel_; }
    bool hasPendingMount() const { return pending_.has_value(); }
    uint64_t request() const { return request_; }
    uint64_t initialRequest() const { return initialRequest_; }

    bool enqueue(uint64_t generation, uint64_t expectedRequest, std::string name, std::string path,
                 Extras extras = {}) {
        if (!generation || generation != generation_ || expectedRequest != request_ || path.empty()) return false;
        ++request_;
        pending_ = Mount {std::move(name), std::move(path), std::move(extras)};
        if (mountedDevice_) removalPending_ = true;
        return true;
    }

    std::shared_ptr<RdpDriveRemovalResult> disable() {
        if (mountedDevice_ && !removalResult_) removalResult_ = std::make_shared<RdpDriveRemovalResult>();
        ++request_;
        pending_.reset();
        lastMount_.reset();
        if (!mountedDevice_) return {};
        removalPending_ = true;
        return removalResult_;
    }

    std::optional<Work> take() {
        if (!channel_ || carrierClosing_ || activeSerial_) return {};
        if (removalPending_ && mountedDevice_) {
            activeSerial_ = ++serial_;
            return Work {channel_, generation_, epoch_, activeSerial_, request_, Operation::Remove,
                         mountedDevice_, {}, {}, {}, mountedExtras_};
        }
        if (!pending_ || mountedDevice_) return {};
        activeSerial_ = ++serial_;
        lastMount_ = *pending_;
        Work work {channel_, generation_, epoch_, activeSerial_, request_, Operation::Mount,
                   0, std::move(pending_->name), std::move(pending_->path), std::move(pending_->extras), {}};
        pending_.reset();
        return work;
    }

    /**
     * RDP-20: FreeRDP resumed the session on a new RDPDR channel. The folder that was shared (and not switched off
     * since) is announced again, as one new request; nothing happens when no folder was shared.
     */
    bool requeueLastMount(uint64_t generation) {
        if (!generation || generation != generation_ || !lastMount_ || pending_ || mountedDevice_) return false;
        ++request_;
        pending_ = *lastMount_;
        return true;
    }

    bool current(const Work& work) const {
        return activeSerial_ && activeSerial_ == work.serial && epoch_ == work.epoch &&
            generation_ == work.generation && channel_ == work.channel;
    }

    bool canRun(const Work& work) const {
        return current(work) && (work.operation == Operation::Remove || work.request == request_);
    }

    void retireWork(const Work& work) {
        if (!current(work)) return;
        // The native channel is closing, but the App detach event follows
        // worker retirement. Keep an unbound mount for the next carrier.
        // Only carrier detach confirms removal when the command never ran.
        activeSerial_ = 0;
        carrierClosing_ = true;
    }

    void finish(const Work& work, uint32_t mounted, std::optional<bool> removal,
                std::vector<uint32_t> extrasMounted = {}) {
        if (!current(work)) return;
        activeSerial_ = 0;
        if (work.operation == Operation::Mount) {
            if (work.request == request_) {
                mountedDevice_ = mounted;
                // Further folders exist only next to a mounted main folder.
                mountedExtras_ = mounted ? std::move(extrasMounted) : std::vector<uint32_t> {};
            }
            return;
        }
        removalPending_ = false;
        if (removal.has_value()) {
            // Native unregister removes the local device before announcing.
            mountedDevice_ = 0;
            mountedExtras_.clear();
        } else {
            // The old device is still owned by this channel. A later explicit
            // operation may retry removal before another folder is exposed.
            pending_.reset();
        }
        settleRemoval(removal.value_or(false));
    }

private:
    struct Mount { std::string name; std::string path; Extras extras; };

    void settleRemoval(bool removed) {
        if (!removalResult_) return;
        removalResult_->complete(removed);
        removalResult_.reset();
    }

    void retireCarrier() {
        channel_ = nullptr;
        carrierClosing_ = false;
        ++epoch_;
        // The latest request has no carrier until take() assigns one.
        // Keep that request through an in-session disconnect and reopen.
        activeSerial_ = 0;
        mountedDevice_ = 0;
        mountedExtras_.clear();
        removalPending_ = false;
        settleRemoval(true);
    }

    s_rdpdr_client_context* channel_ = nullptr;
    uint64_t generation_ = 0;
    uint64_t epoch_ = 0;
    uint64_t request_ = 0;
    uint64_t initialRequest_ = 0;
    uint64_t serial_ = 0;
    uint64_t activeSerial_ = 0;
    uint32_t mountedDevice_ = 0;
    std::vector<uint32_t> mountedExtras_;
    bool carrierClosing_ = false;
    bool removalPending_ = false;
    std::optional<Mount> pending_;
    // The last folder handed to the channel in this session; cleared when the share is switched off.
    std::optional<Mount> lastMount_;
    std::shared_ptr<RdpDriveRemovalResult> removalResult_;
};

#endif
