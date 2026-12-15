#ifndef RDP_CLIPBOARD_STATE_H
#define RDP_CLIPBOARD_STATE_H

#include "extensions/protocol_adapter.h"
#include <array>
#include <chrono>
#include <cstddef>
#include <deque>
#include <utility>

struct RdpClipboardFormatRequest {
    uint64_t sequence = 0;
    uint32_t formatId = 0;
    bool files = false;
    uint64_t richRequestId = 0;
    uint64_t ticket = 0;
};

enum class RdpClipboardFormatSubmission {
    Queued,
    PossiblySubmitted,
    Submitted,
    NotSubmitted,
};

// A new preview pin belongs to the native caller until the current queue
// ticket binds it to adapter state. All other exits release that same ID.
template <typename Unlock>
class RdpClipboardPreviewLock {
public:
    RdpClipboardPreviewLock(uint32_t id, const Unlock& unlock) : id_(id), unlock_(unlock) {}
    RdpClipboardPreviewLock(const RdpClipboardPreviewLock&) = delete;
    RdpClipboardPreviewLock& operator=(const RdpClipboardPreviewLock&) = delete;
    ~RdpClipboardPreviewLock() {
        if (id_) unlock_(id_);
    }
    uint32_t transfer() { return std::exchange(id_, 0); }

private:
    uint32_t id_;
    const Unlock& unlock_;
};

// One ledger per cliprdr carrier, protected by cliprdrMutex. IDs are assigned
// once per process. Reserve space before locking the peer so failure cannot
// leave a pin outside the bounded ledger.
class RdpClipboardPreviewPins {
public:
    using Clock = std::chrono::steady_clock;
    static constexpr unsigned kMaximumAttempts = 4;
    static constexpr size_t kMaximumPins = 64;

    bool reserve(uint32_t id) {
        if (!id || find(id)) return false;
        for (auto& pin : pins_) {
            if (!pin.id) {
                pin.id = id;
                return true;
            }
        }
        return false;
    }

    void discardUnacquired(uint32_t id) {
        if (auto* pin = find(id)) *pin = {};
    }

    void queueRelease(uint32_t id) {
        if (auto* pin = find(id)) pin->releaseQueued = true;
    }

    uint32_t dueRelease(Clock::time_point now) const {
        for (const auto& pin : pins_) {
            if (pin.releaseQueued && pin.failures < kMaximumAttempts && pin.retryAt <= now) return pin.id;
        }
        return 0;
    }

    // Whether this release exhausted its retries. Keep the pin reserved until
    // its carrier retires if the queue persistently rejects write attempts.
    bool completeRelease(uint32_t id, bool submitted, Clock::time_point now) {
        auto* pin = find(id);
        if (!pin || !pin->releaseQueued || pin->failures >= kMaximumAttempts) return false;
        if (submitted) {
            *pin = {};
            return false;
        }
        ++pin->failures;
        pin->retryAt = now + std::chrono::milliseconds(50U << (pin->failures - 1));
        return pin->failures == kMaximumAttempts;
    }

    void clear() { pins_ = {}; }

private:
    struct Pin {
        uint32_t id = 0;
        unsigned failures = 0;
        bool releaseQueued = false;
        Clock::time_point retryAt {};
    };

    Pin* find(uint32_t id) {
        if (!id) return nullptr;
        for (auto& pin : pins_) {
            if (pin.id == id) return &pin;
        }
        return nullptr;
    }

    std::array<Pin, kMaximumPins> pins_ {};
};

// Called under the adapter clipboard mutex. Wire format responses have no ID,
// so never issue a second request until the previous response has been drained.
class RdpClipboardState {
public:
    uint64_t formatList(bool text, bool files, bool empty, bool rich = false) {
        ++snapshot_.sequence;
        queuedFile_ = {}; queuedRich_.clear();
        if (submission_ == RdpClipboardFormatSubmission::Queued) pending_ = {};
        snapshot_.kind = files ? "files" : rich ? "rich" : text ? "text" : empty ? "none" : "unsupported";
        snapshot_.text.clear();
        snapshot_.ready = snapshot_.kind != "text";
        return requestLatest();
    }
    uint64_t response(bool valid, std::string text) {
        if (!waitingForResponse().ticket) return 0;
        const uint64_t completed = pending_.sequence;
        const bool wasText = !pending_.files && !pending_.richRequestId;
        pending_ = {};
        if (completed != 0 && completed == snapshot_.sequence && snapshot_.kind == "text" && wasText) {
            snapshot_.ready = valid;
            if (valid) snapshot_.text = std::move(text);
            if (queuedRich_.empty()) return 0;
        }
        return completed != 0 ? requestLatest() : 0;
    }
    RdpClipboardFormatRequest readyToSubmit() const {
        return submission_ == RdpClipboardFormatSubmission::Queued
            ? pending_ : RdpClipboardFormatRequest {};
    }
    RdpClipboardFormatRequest waitingForResponse() const {
        return submission_ != RdpClipboardFormatSubmission::Queued
            ? pending_ : RdpClipboardFormatRequest {};
    }
    bool beginSubmission(uint64_t ticket) {
        if (!ticket || readyToSubmit().ticket != ticket) return false;
        // A reply may already reenter before the platform send returns.
        submission_ = RdpClipboardFormatSubmission::PossiblySubmitted;
        return true;
    }
    bool finishSubmission(uint64_t ticket, RdpClipboardFormatSubmission outcome) {
        if (!ticket || pending_.ticket != ticket ||
            submission_ != RdpClipboardFormatSubmission::PossiblySubmitted) return false;
        if (outcome == RdpClipboardFormatSubmission::NotSubmitted) {
            pending_ = {};
            (void)requestLatest();
        } else {
            submission_ = outcome;
        }
        return true;
    }
    bool discardQueued(uint64_t ticket) {
        if (!ticket || readyToSubmit().ticket != ticket) return false;
        pending_ = {};
        (void)requestLatest();
        return true;
    }
    void invalidate(bool newCarrier = false) {
        ++snapshot_.sequence;
        snapshot_.kind = "none";
        snapshot_.text.clear();
        snapshot_.ready = false;
        queuedFile_ = {}; queuedRich_.clear();
        if (newCarrier || submission_ == RdpClipboardFormatSubmission::Queued) pending_ = {};
    }
    void cancelQueuedFileRequest(uint64_t sequence) {
        if (queuedFile_.sequence == sequence) queuedFile_ = {};
        if (pending_.files && pending_.sequence == sequence) (void)discardQueued(pending_.ticket);
    }
    const ClipboardSnapshot& snapshot() const { return snapshot_; }
    RdpClipboardFormatRequest pendingRequest() const { return pending_; }
    bool requestFiles(uint64_t sequence, uint32_t formatId) {
        if (!sequence || !formatId || snapshot_.sequence != sequence || snapshot_.kind != "files") return false;
        if (pending_.sequence == sequence && pending_.files) return true;
        queuedFile_ = {sequence, formatId, true};
        (void)requestLatest();
        return true;
    }
    bool requestRich(uint64_t sequence, uint32_t formatId, uint64_t requestId) {
        if (!sequence || sequence != snapshot_.sequence || !formatId || !requestId) return false;
        // A replaced request of this format must still drain if already sent.
        for (auto it=queuedRich_.begin();it!=queuedRich_.end();) {
            if (it->formatId==formatId) it=queuedRich_.erase(it); else ++it;
        }
        if (queuedRich_.size() >= 5) return false;
        queuedRich_.push_back({sequence, formatId, false, requestId});
        (void)requestLatest(); return true;
    }
    void cancelQueuedRichRequest(uint64_t requestId) {
        for (auto it=queuedRich_.begin();it!=queuedRich_.end();) {
            if (it->richRequestId==requestId) it=queuedRich_.erase(it); else ++it;
        }
        if (requestId && pending_.richRequestId == requestId) (void)discardQueued(pending_.ticket);
    }
private:
    uint64_t stage(RdpClipboardFormatRequest request) {
        request.ticket = ++nextTicket_;
        pending_ = request;
        submission_ = RdpClipboardFormatSubmission::Queued;
        return request.sequence;
    }
    uint64_t requestLatest() {
        if (pending_.sequence != 0) return 0;
        if (queuedFile_.sequence == snapshot_.sequence && snapshot_.kind == "files") {
            const auto request = queuedFile_;
            queuedFile_ = {};
            return stage(request);
        }
        while (!queuedRich_.empty()) {
            auto next=queuedRich_.front(); queuedRich_.pop_front();
            if (next.sequence == snapshot_.sequence) return stage(next);
        }
        if (snapshot_.kind != "text" || snapshot_.ready || snapshot_.sequence == automaticTextSequence_) return 0;
        automaticTextSequence_ = snapshot_.sequence;
        return stage({snapshot_.sequence, 13, false});
    }
    ClipboardSnapshot snapshot_;
    RdpClipboardFormatRequest pending_;
    RdpClipboardFormatSubmission submission_ = RdpClipboardFormatSubmission::Queued;
    uint64_t nextTicket_ = 0;
    uint64_t automaticTextSequence_ = 0;
    RdpClipboardFormatRequest queuedFile_;
    std::deque<RdpClipboardFormatRequest> queuedRich_;
};
#endif
