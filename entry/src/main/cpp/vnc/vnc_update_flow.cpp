#include "vnc_update_flow.h"
#include <algorithm>
#include <limits>

namespace VncFlow {
namespace {
void u16(std::vector<uint8_t>& output, uint16_t n) {
    output.push_back(static_cast<uint8_t>(n >> 8)); output.push_back(static_cast<uint8_t>(n));
}
uint64_t deadline(uint64_t now) {
    return now > std::numeric_limits<uint64_t>::max()-kDeadlineMs ?
        std::numeric_limits<uint64_t>::max() : now+kDeadlineMs;
}
std::array<uint8_t, 16> token(uint64_t value, uint32_t sequence) {
    std::array<uint8_t, 16> result {{'R','D','F','1'}};
    for (size_t i=0; i<8; ++i) result[4+i] = static_cast<uint8_t>(value >> (56-i*8));
    for (size_t i=0; i<4; ++i) result[12+i] = static_cast<uint8_t>(sequence >> (24-i*8));
    return result;
}
}
std::vector<uint8_t> fencePacket(uint32_t flags, const uint8_t* payload, size_t size) {
    if (size > kMaxFencePayload || (size && !payload)) return {};
    std::vector<uint8_t> packet {kFenceMessage,0,0,0};
    u16(packet, static_cast<uint16_t>(flags >> 16)); u16(packet, static_cast<uint16_t>(flags));
    packet.push_back(static_cast<uint8_t>(size));
    if (size) packet.insert(packet.end(), payload, payload+size);
    return packet;
}
std::vector<uint8_t> continuousPacket(bool enable, int width, int height) {
    if (width < 0 || height < 0 || width > 65535 || height > 65535 ||
        (enable && (!width || !height))) return {};
    std::vector<uint8_t> packet {kContinuousMessage,static_cast<uint8_t>(enable),0,0,0,0};
    u16(packet, static_cast<uint16_t>(width)); u16(packet, static_cast<uint16_t>(height));
    return packet;
}
Controller::Controller(int frameRateLimit, uint64_t nonce) : eligible_(frameRateLimit==0), nonce_(nonce) {}
bool Controller::prepareProbe(Probe kind) {
    if (probeSequence_ == std::numeric_limits<uint32_t>::max()) { mode_ = Mode::Failed; return false; }
    token_ = token(nonce_, ++probeSequence_); probeKind_ = kind; probePrepared_ = true;
    return true;
}
bool Controller::noteFenceSeen() {
    if (!advertised_) return false;
    fenceSeen_ = true;
    if (initialProbePrepared_ || probeSent_ || fenceFailed_) return false;
    initialProbePrepared_ = true; return prepareProbe(Probe::Capability);
}
void Controller::probeWasSent(uint64_t now) {
    if (!fenceSeen_ || !probePrepared_ || fenceFailed_) return;
    probePrepared_ = false; probeSent_ = probePending_ = true;
    probeDeadline_ = probeKind_ == Probe::Stop ? stopDeadline_ : deadline(now);
}
Action Controller::fenceResponse(uint32_t flags, const uint8_t* payload, size_t size, uint64_t now) {
    const auto expired = tick(now); if (expired.failed) return expired;
    if (!probePending_ || now >= probeDeadline_ || (flags & kRequest) ||
        !payload || size != token_.size() || !std::equal(token_.begin(), token_.end(), payload)) return {};
    probePending_ = false;
    // Only the requested synchronization flags constitute proof. A response
    // with unknown flags or missing support never authorizes continuous mode.
    if (flags != (kBlockBefore | kBlockAfter)) {
        fenceFailed_ = true;
        if (probeKind_ == Probe::Stop) { mode_ = Mode::Failed; return {false,false,false,true}; }
        return {};
    }
    if (probeKind_ == Probe::Stop) { stopBarrierConfirmed_ = true; return finishStop(); }
    fenceConfirmed_ = true;
    return maybeEnable(now);
}
Action Controller::maybeEnable(uint64_t) {
    if (mode_ != Mode::Pull || attempted_ || !eligible_ || !advertised_ ||
        !continuousSupported_ || !fenceConfirmed_ || !havePixels_) return {};
    mode_ = Mode::Continuous; attempted_ = true;
    return {true,false,false,false};
}
Action Controller::pixels(uint64_t now) {
    const auto expired = tick(now); if (expired.failed) return expired;
    havePixels_ = true; return maybeEnable(now);
}
Action Controller::finishStop() {
    if (mode_ != Mode::Stopping || !stopEndSeen_ || !stopBarrierConfirmed_) return {};
    mode_ = Mode::Pull; stopDeadline_ = 0;
    return {false,false,true,false};
}
Action Controller::continuousEnd(uint64_t now) {
    const auto expired = tick(now); if (expired.failed) return expired;
    if (!advertised_) { mode_ = Mode::Failed; return {false,false,false,true}; }
    if (mode_ == Mode::Stopping) {
        stopEndSeen_ = true; return finishStop();
    }
    if (mode_ == Mode::Continuous) {
        // A duplicate old advertisement cannot start a second request source.
        // Explicitly stop and await a new End marker before returning to pull.
        return pause(now);
    }
    if (mode_ == Mode::Failed) return {false,false,false,true};
    continuousSupported_ = true; return maybeEnable(now);
}
Action Controller::pause(uint64_t now) {
    if (mode_ == Mode::Pull) { attempted_ = true; return {}; }
    if (mode_ != Mode::Continuous) return {};
    mode_ = Mode::Stopping; stopDeadline_ = deadline(now);
    stopEndSeen_ = stopBarrierConfirmed_ = false;
    if (!prepareProbe(Probe::Stop)) return {false,false,false,true};
    return {false,true,false,false,true};
}
Action Controller::resume(uint64_t now) {
    if (mode_ != Mode::Pull) return {};
    attempted_ = false; return maybeEnable(now);
}
Action Controller::tick(uint64_t now) {
    if (mode_ == Mode::Failed) return {false,false,false,true};
    if (probePending_ && now >= probeDeadline_) {
        probePending_ = false; fenceFailed_ = true;
        if (probeKind_ == Probe::Stop) { mode_ = Mode::Failed; return {false,false,false,true}; }
    }
    if (mode_ == Mode::Stopping && now >= stopDeadline_) {
        mode_ = Mode::Failed; return {false,false,false,true};
    }
    return {};
}
} // namespace VncFlow
