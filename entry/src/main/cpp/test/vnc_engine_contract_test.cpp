#include "test_runner.h"
#include "vnc/vnc_adapter.h"
#include "vnc/vnc_engine_factory.h"
#include "vnc/vnc_engine_lifecycle.h"
#include "vnc/vnc_media_types.h"
#include "vnc/vnc_geometry_transaction.h"
#include <atomic>
#include <future>
#include <thread>
#include <type_traits>
using namespace std::chrono_literals;
namespace {
VncMedia::Scope mediaScope() {
    VncMedia::Scope value;
    value.owner = {71, 2, 83};
    value.connection = 3; value.network = 4; value.stream = 5; value.display = 6;
    value.decoder = 7; value.presentation = 8;
    return value;
}
// An independent implementation, not derived from VncRfbEngine. No sockets or
// real companion protocol; it tests the actual generic deferred owner.
class ControlledEngine final : public VncEngine {
public:
    explicit ControlledEngine(std::shared_future<void> release, VncEngineKind kind = VncEngineKind::Companion)
        : release_(std::move(release)), kind_(kind) {}
    ~ControlledEngine() override { if (worker_.joinable()) std::abort(); }
    VncEngineKind kind() const override { return kind_; }
    VncEngineCapabilities capabilities() const override { return {}; }
    int start() override {
        worker_ = std::thread([this] { release_.wait(); done_.store(true, std::memory_order_release); });
        return 0;
    }
    void stop() override { requestStop(); }
    void requestStop() override { stopped_.store(true, std::memory_order_release); }
    bool stopWithin(std::chrono::milliseconds) override {
        if (!workerDoneForDeferredJoin()) {
            std::this_thread::yield();
            return false;
        }
        joinAfterWorkerDone();
        return true;
    }
    bool workerDoneForDeferredJoin() const override { return done_.load(std::memory_order_acquire); }
    void joinAfterWorkerDone() override { if (worker_.joinable()) worker_.join(); }
    bool isWorkerThread() const override { return false; }
    ConnectionState state() const override { return ConnectionState::CONNECTED; }
    std::string lastStateMessage() const override { return {}; }
    bool keepsLocalCursorDuringBootstrap() const override { return false; }
    void sendKey(uint32_t, bool) override {}
    void sendMouse(int, int, MouseButton, bool) override {}
    void sendMouseWheel(int, int, int) override {}
    void sendMouseHorizontalWheel(int, int, int) override {}
    void sendText(const std::string&) override {}
    bool sendTextAccepted(const std::string&) override { return false; }
    bool sendKeyEvents(const std::vector<RemoteKeyEvent>&) override { return false; }
    bool sendClipboard(const uint8_t*, uint32_t) override { return false; }
    ClipboardSnapshot clipboardSnapshot() const override { return {}; }
    std::string clipboardText() const override { return {}; }
    bool clipboardReady() const override { return false; }
    void requestFrameRefresh() override {}
    int monitorCount() const override { return 0; }
    int currentMonitor() const override { return -1; }
    int pendingMonitor() const override { return -1; }
    uint64_t monitorSwitchGeneration() const override { return 0; }
    bool monitorSwitchInputBlocked() const override { return false; }
    std::string monitorSwitchLastResult() const override { return {}; }
    bool requestMonitorSwitch(int) override { return false; }
    VncEngineRuntimeDiagnostics runtimeDiagnostics() const override { return {}; }
    bool stopped() const { return stopped_.load(std::memory_order_acquire); }
private:
    std::shared_future<void> release_;
    const VncEngineKind kind_;
    std::atomic<bool> done_ {false}, stopped_ {false};
    std::thread worker_;
};
}
RDP_TEST_CASE(vnc_engine_factory_rejects_unimplemented_engines_without_callback_or_network) {
    int called = 0;
    for (auto kind : {VncEngineKind::AppleScreenSharing, VncEngineKind::Companion,
                       static_cast<VncEngineKind>(255)}) {
        auto created = VncEngineFactory::create(kind, {}, {nullptr,
            [&](ConnectionState, const std::string&) { ++called; }, nullptr});
        RDP_ASSERT(!created.engine);
        RDP_ASSERT(created.result.status == VncOperationStatus::Unsupported);
        RDP_ASSERT(created.result.code == "E-VNC-ENGINE-UNAVAILABLE");
    }
    RDP_ASSERT_EQ(called, 0);
    VncEngineCallbacks unsupported;
    unsupported.ownedRawVideo = [](std::shared_ptr<const VncMedia::RawFrameLease>) {
        return VncOperationResult {VncOperationStatus::Accepted, "TEST"};
    };
    const auto rejected = VncEngineFactory::create(VncEngineKind::StandardRfb, {}, unsupported);
    RDP_ASSERT(!rejected.engine && rejected.result.status == VncOperationStatus::InvalidRequest);
    RDP_ASSERT(rejected.result.code == "E-VNC-MEDIA-SCOPE");
    auto created = VncEngineFactory::create(VncEngineKind::StandardRfb, {}, {});
    RDP_ASSERT(created.engine && created.result.accepted());
    RDP_ASSERT(created.engine->kind() == VncEngineKind::StandardRfb);
    RDP_ASSERT(created.engine->capabilities().declaresVideoOutput(CodecType::RAW_BGRA));
    RDP_ASSERT(!created.engine->capabilities().declaresVideoOutput(CodecType::H264));
    RDP_ASSERT(created.engine->capabilities().audio.state == VncCapabilityState::Unsupported);
    RDP_ASSERT(!created.engine->setAudioEnabled(true).accepted());
    RDP_ASSERT(!created.engine->requestRemoteResolution(1920, 1080, 1).accepted());
    RDP_ASSERT(!created.engine->setPrivacyEnabled(true).accepted());
    RDP_ASSERT_EQ(created.engine->runtimeDiagnostics().wireWriteBytes, 0U);
}
RDP_TEST_CASE(vnc_media_scope_rejects_every_stale_identity_and_generation) {
    const auto scope = mediaScope(); RDP_ASSERT(scope.valid() && scope.matches(scope));
    for (int i = 0; i < 11; ++i) {
        auto stale = scope;
        switch (i) {
            case 0: ++stale.owner.sessionId; break;
            case 1: ++stale.owner.generation; break;
            case 2: ++stale.owner.ownerToken; break;
            case 3: ++stale.connection; break; case 4: ++stale.network; break;
            case 5: ++stale.stream; break; case 6: ++stale.display; break;
            case 7: ++stale.decoder; break; case 8: ++stale.presentation; break;
            case 9: stale.engine = VncEngineKind::AppleScreenSharing; break;
            case 10: ++stale.schema; break;
        }
        RDP_ASSERT(!scope.matches(stale));
    }
    RDP_ASSERT(!VncMedia::Scope{}.matches(VncMedia::Scope{}));
}
RDP_TEST_CASE(vnc_raw_lease_owns_pixels_after_producer_reuse_and_preserves_dirty_stride) {
    std::vector<uint8_t> input(24, 0x33); std::string error;
    VideoFrame frame; frame.codec = CodecType::RAW_BGRA; frame.data = input.data(); frame.size = input.size();
    frame.width = 2; frame.height = 2; frame.stride = 12; frame.timestamp = 250;
    frame.dirtyX = 1; frame.dirtyY = 1; frame.dirtyWidth = 1; frame.dirtyHeight = 1;
    frame.sourceEncoding = 5; frame.sourceHasJpeg = true;
    const auto lease = VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error);
    RDP_ASSERT(lease); RDP_ASSERT_EQ(lease->size(), 24U);
    input.assign(24, 0x66);
    auto view = lease->borrowedView();
    RDP_ASSERT_EQ(view.data[0], 0x33); RDP_ASSERT_EQ(view.stride, 12);
    RDP_ASSERT_EQ(view.dirtyX, 1); RDP_ASSERT_EQ(view.dirtyY, 1); RDP_ASSERT_EQ(view.sourceEncoding, 5); RDP_ASSERT(view.sourceHasJpeg);
    RDP_ASSERT_EQ(lease->clock().ticks, 250U);
    RDP_ASSERT(lease->format().chroma == VncMedia::Chroma::Rgb);
    frame.size = 19; RDP_ASSERT(!VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error));
    frame.size = 24; frame.dirtyWidth = 2; RDP_ASSERT(!VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error));
    frame.dirtyWidth = 1; frame.phoneStreamEpoch = 1;
    RDP_ASSERT(!VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error));
    frame.phoneStreamEpoch = 0; frame.stride = 9;
    RDP_ASSERT(!VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error));
}
RDP_TEST_CASE(vnc_raw_lease_preserves_legacy_consumer_capacity_including_final_padding) {
    std::vector<uint8_t> source(24, 0x44); source[23] = 0x7F;
    VideoFrame frame; frame.codec = CodecType::RAW_BGRA; frame.data = source.data();
    frame.width = 2; frame.height = 2; frame.stride = 12; frame.size = 24;
    std::string error;
    const auto lease = VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error);
    RDP_ASSERT(lease);
    const auto view = lease->borrowedView();
    RDP_ASSERT_EQ(view.size, 24U); RDP_ASSERT_EQ(view.data[23], 0x7F);
    // Exact production NAPI capacity rule, separate from the lease's producer.
    RDP_ASSERT(view.size >= static_cast<size_t>(view.stride) * static_cast<size_t>(view.height));
    frame.size = 20; RDP_ASSERT(!VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error));
    frame.height = 1; frame.size = 12;
    const auto oneRow = VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error);
    RDP_ASSERT(oneRow); RDP_ASSERT_EQ(oneRow->borrowedView().size, 12U);
    frame.height = 2; frame.stride = 8; frame.size = 16;
    const auto compact = VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error);
    RDP_ASSERT(compact); RDP_ASSERT_EQ(compact->borrowedView().size, 16U);
    frame.height = 8192; frame.stride = 2147483644; frame.size = SIZE_MAX;
    RDP_ASSERT(!VncMedia::RawFrameLease::copyBorrowed(frame, mediaScope(), error));
}
RDP_TEST_CASE(vnc_access_units_preserve_format_random_access_and_reject_invalid_shapes) {
    using namespace VncMedia;
    uint8_t bytes[] {0, 0, 1, 0x65}; std::string error;
    VideoFormat format; format.codec = CodecType::H264; format.width = 1920; format.height = 1080;
    format.bitDepth = 8; format.chroma = Chroma::Yuv420;
    const auto unit = EncodedAccessUnit::copy(bytes, sizeof(bytes), mediaScope(), format, {},
        PacketFraming::AnnexB, RandomAccess::CodecRandomAccess, error);
    RDP_ASSERT(unit); bytes[3] = 0;
    RDP_ASSERT_EQ(unit->bytes().data()[3], 0x65);
    RDP_ASSERT(unit->randomAccess() == RandomAccess::CodecRandomAccess);
    RDP_ASSERT(!EncodedAccessUnit::copy(bytes, sizeof(bytes), mediaScope(), format, {},
        PacketFraming::CodecNative, RandomAccess::None, error));
    format.codec = CodecType::RAW_BGRA;
    RDP_ASSERT(!EncodedAccessUnit::copy(bytes, sizeof(bytes), mediaScope(), format, {},
        PacketFraming::AnnexB, RandomAccess::None, error));
    RDP_ASSERT(!OwnedBytes::copy(bytes, kMaxRawFrameBytes + 1, kMaxRawFrameBytes, error));
    RDP_ASSERT(!OwnedBytes::copy(bytes, sizeof(bytes), sizeof(bytes)-1, error));
}
RDP_TEST_CASE(vnc_plane_layout_validates_444_10bit_and_odd_420_without_claiming_decoder_support) {
    using namespace VncMedia;
    VideoFormat format; format.width = 2; format.height = 2; format.bitDepth = 10; format.chroma = Chroma::Yuv444;
    std::array<PlaneLayout, 3> planes {{{0,4},{8,4},{16,4}}}; std::string error;
    RDP_ASSERT(validatePlanes(format, PixelLayout::I44410Le, planes, 3, 24, error));
    planes[1].offset = 6; RDP_ASSERT(!validatePlanes(format, PixelLayout::I44410Le, planes, 3, 24, error));
    planes[1].offset = 8; planes[2].stride = SIZE_MAX;
    RDP_ASSERT(!validatePlanes(format, PixelLayout::I44410Le, planes, 3, 24, error));
    format.width = 3; format.height = 3; format.bitDepth = 8; format.chroma = Chroma::Yuv420;
    planes = {{{0,3},{9,2},{13,2}}};
    RDP_ASSERT(validatePlanes(format, PixelLayout::I4208, planes, 3, 17, error));
    RDP_ASSERT(!validatePlanes(format, PixelLayout::I4208, planes, 3, 16, error));
    RDP_ASSERT(!validatePlanes(format, PixelLayout::I4208, planes, 2, 17, error));
    format.bitDepth = 10; planes = {{{0,6},{18,8},{0,0}}};
    RDP_ASSERT(validatePlanes(format, PixelLayout::P010, planes, 2, 34, error));
}
RDP_TEST_CASE(vnc_compressed_audio_and_pcm_are_distinct_with_real_sample_alignment) {
    using namespace VncMedia;
    static_assert(!std::is_convertible<CompressedAudioPacket, AudioData>::value, "Compressed is not PCM");
    uint8_t bytes[8] {1,2,3,4,5,6,7,8}; std::string error;
    const auto compressed = CompressedAudioPacket::copy(bytes, 8, mediaScope(), AudioCodec::Opus,
        48000, 2, {}, error);
    RDP_ASSERT(compressed);
    const auto pcm = PcmAudioFrame::copyS16Le(bytes, 8, mediaScope(), 48000, 2, {}, error);
    RDP_ASSERT(pcm); bytes[0] = 9; RDP_ASSERT_EQ(pcm->bytes().data()[0], 1);
    RDP_ASSERT(!PcmAudioFrame::copyS16Le(bytes, 8, mediaScope(), 44100, 2, {}, error));
    RDP_ASSERT(!PcmAudioFrame::copyS16Le(bytes, 7, mediaScope(), 48000, 2, {}, error));
    RDP_ASSERT(!PcmAudioFrame::copyS16Le(bytes, 8, mediaScope(), 48000, 6, {}, error));
    Clock invalid; invalid.domain = static_cast<ClockDomain>(255);
    RDP_ASSERT(!PcmAudioFrame::copyS16Le(bytes, 8, mediaScope(), 48000, 2, invalid, error));
}
RDP_TEST_CASE(vnc_display_transaction_waits_for_ack_and_new_generation_frame) {
    using namespace VncMedia;
    GeometryTransaction transaction; auto old = mediaScope(); auto current = old;
    ++current.stream; ++current.display; ++current.decoder;
    RDP_ASSERT(transaction.begin(old, 2560, 1440, 1).accepted());
    RDP_ASSERT(transaction.inputBlocked());
    RDP_ASSERT(!transaction.confirmFrame(current, 2560, 1440).accepted());
    RDP_ASSERT(!transaction.acknowledge(1, old, 2560, 1440).accepted());
    RDP_ASSERT(!transaction.acknowledge(2, current, 2560, 1440).accepted());
    RDP_ASSERT(transaction.acknowledge(1, current, 1920, 1080).accepted()); // server clamp is explicit
    RDP_ASSERT_EQ(transaction.requestedWidth(), 2560); RDP_ASSERT_EQ(transaction.negotiatedWidth(), 1920);
    RDP_ASSERT(!transaction.cancel(1).accepted()); RDP_ASSERT(transaction.inputBlocked());
    RDP_ASSERT(!transaction.confirmFrame(old, 1920, 1080).accepted());
    RDP_ASSERT(!transaction.confirmFrame(current, 2560, 1440).accepted());
    RDP_ASSERT(transaction.confirmFrame(current, 1920, 1080).accepted());
    RDP_ASSERT(!transaction.inputBlocked());
    RDP_ASSERT(!transaction.begin(old, 1280, 720, 2).accepted());
    RDP_ASSERT(transaction.begin(current, 1280, 720, 2).accepted());
    RDP_ASSERT(transaction.cancel(2).accepted()); RDP_ASSERT(!transaction.inputBlocked());
    RDP_ASSERT(!transaction.begin(current, 1280, 720, 2).accepted());
}
RDP_TEST_CASE(vnc_generic_reaper_retains_independent_engine_and_does_not_starve_ready_owners) {
    RDP_ASSERT(VncEngineLifecycle::shutdownDeferredJoinsWithin(1s));
    std::promise<void> stuck, ready;
    auto slow = std::make_shared<ControlledEngine>(stuck.get_future().share());
    auto fast = std::make_shared<ControlledEngine>(ready.get_future().share());
    slow->start(); fast->start();
    std::weak_ptr<VncEngine> weakSlow = slow, weakFast = fast;
    ready.set_value();
    VncEngineLifecycle::deferStopAndJoin(slow); VncEngineLifecycle::deferStopAndJoin(fast);
    RDP_ASSERT(slow->stopped()); slow.reset(); fast.reset();
    const auto deadline = std::chrono::steady_clock::now() + 1s;
    while (!weakFast.expired() && std::chrono::steady_clock::now() < deadline) std::this_thread::yield();
    RDP_ASSERT(weakFast.expired()); RDP_ASSERT(!weakSlow.expired());
    RDP_ASSERT(!VncEngineLifecycle::shutdownDeferredJoinsWithin(5ms));
    stuck.set_value();
    RDP_ASSERT(VncEngineLifecycle::drainDeferredJoinsWithin(1s));
    RDP_ASSERT(VncEngineLifecycle::shutdownDeferredJoinsWithin(1s));
    RDP_ASSERT(weakSlow.expired());
    // A new engine after a completed shutdown must receive a live owner.
    std::promise<void> next; auto engine = std::make_shared<ControlledEngine>(next.get_future().share());
    engine->start(); std::weak_ptr<VncEngine> weak = engine;
    VncEngineLifecycle::deferStopAndJoin(engine); engine.reset(); next.set_value();
    RDP_ASSERT(VncEngineLifecycle::drainDeferredJoinsWithin(1s));
    RDP_ASSERT(weak.expired()); RDP_ASSERT(VncEngineLifecycle::shutdownDeferredJoinsWithin(1s));
}
RDP_TEST_CASE(vnc_generic_reaper_concurrent_shutdown_and_admission_preserves_all_owners) {
    for (int round = 0; round < 30; ++round) {
        std::promise<void> release; auto engine = std::make_shared<ControlledEngine>(release.get_future().share());
        engine->start(); std::weak_ptr<VncEngine> weak = engine;
        std::thread shutdown([] { (void)VncEngineLifecycle::shutdownDeferredJoinsWithin(100ms); });
        VncEngineLifecycle::deferStopAndJoin(engine); engine.reset(); release.set_value(); shutdown.join();
        RDP_ASSERT(VncEngineLifecycle::drainDeferredJoinsWithin(1s)); RDP_ASSERT(weak.expired());
        RDP_ASSERT(VncEngineLifecycle::shutdownDeferredJoinsWithin(1s));
    }
}
