/** Standard RFB extension state; independent of transport and presentation. */
#ifndef VNC_UPDATE_FLOW_H
#define VNC_UPDATE_FLOW_H
#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace VncFlow {
constexpr int kFenceEncoding = -312, kContinuousEncoding = -313;
constexpr uint8_t kFenceMessage = 248, kContinuousMessage = 150;
constexpr uint32_t kBlockBefore = 1, kBlockAfter = 2, kSyncNext = 4, kRequest = 0x80000000U;
constexpr size_t kMaxFencePayload = 64;
constexpr uint64_t kDeadlineMs = 2000;
std::vector<uint8_t> fencePacket(uint32_t flags, const uint8_t* payload, size_t size);
std::vector<uint8_t> continuousPacket(bool enable, int width, int height);

enum class Mode : uint8_t { Pull = 0, Continuous, Stopping, Failed };
struct Action {
    bool enable = false, disable = false, pull = false, failed = false;
    bool probe = false;
};
// Single I/O-thread owner. Callers publish a separate atomic diagnostics view.
// Finite frame-rate settings retain demand-driven pull: CU has no peer-FPS cap.
class Controller final {
public:
    Controller(int frameRateLimit, uint64_t nonce);
    void advertised() { advertised_ = true; }
    bool wasAdvertised() const { return advertised_; }
    bool noteFenceSeen();
    void probeWasSent(uint64_t now);
    const std::array<uint8_t, 16>& probePayload() const { return token_; }
    Action fenceResponse(uint32_t flags, const uint8_t* payload, size_t size, uint64_t now);
    Action pixels(uint64_t now);
    Action continuousEnd(uint64_t now);
    Action pause(uint64_t now);
    Action resume(uint64_t now);
    Action tick(uint64_t now);
    Mode mode() const { return mode_; }
    bool canPull() const { return mode_ == Mode::Pull; }
    bool peerContinuous() const { return continuousSupported_; }
    bool fenceConfirmed() const { return fenceConfirmed_; }
    bool probePending() const { return probePending_; }
    uint64_t stopDeadline() const { return mode_ == Mode::Stopping ? stopDeadline_ : 0; }
private:
    enum class Probe { Capability, Stop };
    bool prepareProbe(Probe kind);
    Action finishStop();
    Action maybeEnable(uint64_t now);
    const bool eligible_;
    const uint64_t nonce_;
    uint32_t probeSequence_ = 0;
    std::array<uint8_t, 16> token_ {};
    Probe probeKind_ = Probe::Capability;
    Mode mode_ = Mode::Pull;
    bool advertised_ = false, continuousSupported_ = false, havePixels_ = false;
    bool fenceSeen_ = false, probeSent_ = false, probePending_ = false, fenceConfirmed_ = false;
    bool fenceFailed_ = false, attempted_ = false;
    bool initialProbePrepared_ = false, probePrepared_ = false;
    bool stopEndSeen_ = false, stopBarrierConfirmed_ = false;
    uint64_t probeDeadline_ = 0, stopDeadline_ = 0;
};
} // namespace VncFlow
#endif
