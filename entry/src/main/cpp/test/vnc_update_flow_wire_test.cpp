// Exercise actual RFB request ownership and parsing over a connected socket.
#include "test_runner.h"
#include "vnc/vnc_rfb_engine.h"
#include "common/network_generation_fence.h"
#include <sys/socket.h>
#include <sys/poll.h>
#include <unistd.h>
#include <future>
#include <atomic>
#include <thread>
using namespace std::chrono_literals;
namespace {
using Bytes = std::vector<uint8_t>;
bool transfer(int fd, uint8_t* p, size_t n, bool send) {
    size_t offset=0;
    while(offset<n) {
        const auto count=send ? ::send(fd,p+offset,n-offset,0) : ::recv(fd,p+offset,n-offset,0);
        if(count<0 && errno==EINTR) continue;
        if(count<=0) return false;
        offset+=static_cast<size_t>(count);
    }
    return true;
}
bool writePacket(int fd, Bytes bytes) { return transfer(fd,bytes.data(),bytes.size(),true); }
Bytes readPacket(int fd) {
    Bytes p(1); if(!transfer(fd,p.data(),1,false)) return {};
    size_t header=0;
    switch(p[0]) {
        case 0: header=20;break;
        case 2: header=4;break;
        case 3: header=10;break;
        case 150: header=10;break;
        case 248: header=9;break;
        case 254: header=4;break;
        default: return {};
    }
    p.resize(header);if(!transfer(fd,p.data()+1,header-1,false))return {};
    size_t body=0;
    if(p[0]==2) body=((size_t(p[2])<<8)|p[3])*4;
    if(p[0]==248) body=p[8];
    p.resize(header+body);
    if(body && !transfer(fd,p.data()+header,body,false))return {};
    return p;
}
bool quiet(int fd,int ms=120) { pollfd p{fd,POLLIN,0};return ::poll(&p,1,ms)==0; }
Bytes pixels() { return {0,0,0,1, 0,0,0,0,0,1,0,1, 0,0,0,0, 0x33,0x22,0x11,0}; }
Bytes wholePixels() { return {0,0,0,1, 0,0,0,0,0,2,0,1, 0,0,0,0, 0x33,0x22,0x11,0, 0x33,0x22,0x11,0}; }
Bytes copyFirstPixel() { return {0,0,0,1, 0,1,0,0,0,1,0,1, 0,0,0,1, 0,0,0,0}; }
WorkspaceRfbFrameTarget visibleTarget(uint64_t renderer, uint64_t screen = 1) {
    return renderer != 0 && screen % 2 != 0 ? WorkspaceRfbFrameTarget{renderer, screen} : WorkspaceRfbFrameTarget{};
}
Bytes response(const Bytes& request,uint32_t flags=3) {
    if(request.size()<9)return {};
    return VncFlow::fencePacket(flags,request.data()+9,request.size()-9);
}
struct Wire {
    int peer=-1;
    std::shared_ptr<VncRfbEngine> engine;
    std::future<bool> loop;
    std::string error;
    std::atomic<int> frames{0};
    std::atomic<uint16_t> pixelPair{0};
    explicit Wire(int fps=0, bool advertised=true, int firstTimeout=15000,
        std::function<VncOperationResult(std::shared_ptr<const VncMedia::RawFrameLease>)> sink={}, int sendBuffer=0,
        std::function<std::optional<WorkspaceRfbFrameTarget>()> workspaceTarget={}, uint64_t keepaliveIntervalMs=15000,
        int width=2) {
        int fd[2]; if(::socketpair(AF_UNIX,SOCK_STREAM,0,fd)!=0)throw std::runtime_error("socketpair");
        if(sendBuffer>0)::setsockopt(fd[0],SOL_SOCKET,SO_SNDBUF,&sendBuffer,sizeof(sendBuffer));
        peer=fd[1];timeval timeout{2,0};::setsockopt(peer,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
#ifdef SO_NOSIGPIPE
        int one=1;::setsockopt(peer,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
#endif
        ConnectionConfig config{};config.vncFirstFrameTimeoutMs=firstTimeout;config.vncFrameRateLimit=fps;config.vncPreferredEncoding="raw";config.vncClipboardEnabled=true;
        VncEngineCallbacks callbacks;
        callbacks.workspaceFrameTarget=std::move(workspaceTarget);
        if(sink) {
            callbacks.rawScope.owner={318,4,19};callbacks.rawScope.connection=1;
            callbacks.rawScope.network=remotedesk::net::ProcessNetworkGenerationFence().snapshot().generation;
            callbacks.rawScope.stream=callbacks.rawScope.display=callbacks.rawScope.decoder=callbacks.rawScope.presentation=1;
            callbacks.ownedRawVideo=std::move(sink);
        } else {
            callbacks.borrowedVideo=[&](const VideoFrame& frame) {
                if (frame.width == 2 && frame.height == 1 && frame.size >= 8) {
                    pixelPair.store(static_cast<uint16_t>(frame.data[0] << 8) | frame.data[4]);
                }
                ++frames;
            };
        }
        const bool hasOwnedSink=static_cast<bool>(callbacks.ownedRawVideo);
        engine=std::make_shared<VncRfbEngine>(config,std::move(callbacks));
        if(hasOwnedSink && !engine->startPresentationForTesting())throw std::runtime_error("presenter");
        engine->setWorkspaceKeepaliveForTesting(keepaliveIntervalMs);
        if(!engine->initializeUpdateStreamForTesting(fd[0],width,1))throw std::runtime_error("fixture init");
        if(advertised) {
            if(!engine->advertiseFlowForTesting(error))throw std::runtime_error("fixture advertisement");
            const auto format=readPacket(peer), encodings=readPacket(peer);
            // Fence (-312) and ContinuousUpdates (-313), then the extended clipboard pseudo-encoding
            // (0xc0a1e5ce) because the fixture enables the clipboard (guarded VNC clipboard, 3b9e56cfff).
            if(format.size()!=20 || encodings.size()<16 ||
                Bytes(encodings.end()-12,encodings.end())!=Bytes({255,255,254,200,255,255,254,199,0xc0,0xa1,0xe5,0xce}))
                throw std::runtime_error("flow advertisement bytes");
        }
        engine->emitStateForTesting(ConnectionState::CONNECTED,"fixture");
        loop=std::async(std::launch::async,[&]{return engine->receiveLoopForTesting(error);});
    }
    ~Wire() {
        engine->requestStop();::shutdown(peer,SHUT_RDWR);
        if(loop.valid())loop.wait();engine.reset();::close(peer);
    }
    Bytes capability() {
        if(!writePacket(peer,VncFlow::fencePacket(VncFlow::kRequest|3,nullptr,0)))return {};
        const auto reply=readPacket(peer),probe=readPacket(peer);
        if(reply!=Bytes({248,0,0,0,0,0,0,3,0}) || probe.size()!=25)return {};
        return probe;
    }
    Bytes activate() {
        auto probe=capability();if(probe.empty())return {};
        if(!writePacket(peer,{150}) || !writePacket(peer,pixels()))return {};
        const auto pull=readPacket(peer);if(pull.size()!=10||pull[0]!=3)return {};
        if(!writePacket(peer,response(probe)))return {};
        const auto enable=readPacket(peer);
        if(enable!=VncFlow::continuousPacket(true,2,1))return {};
        return probe;
    }
    bool failed(const char* marker) {
        return loop.wait_for(2500ms)==std::future_status::ready && !loop.get() && error.find(marker)!=std::string::npos;
    }
};
}
RDP_TEST_CASE(vnc_flow_wire_requires_advertisement_before_server_extension_messages) {
    for(uint8_t type:{uint8_t(150),uint8_t(248)}) {
        Wire wire(0,false);RDP_ASSERT(writePacket(wire.peer,{type}));
        RDP_ASSERT(wire.failed(type==150?"E-VNC-FLOW-DRAIN":"E-VNC-FLOW-CAPABILITY"));
    }
}
RDP_TEST_CASE(vnc_flow_wire_fence_echo_clears_unknown_and_syncnext_flags_preserving_payload) {
    Wire wire;Bytes data(64,0x57);
    RDP_ASSERT(writePacket(wire.peer,VncFlow::fencePacket(VncFlow::kRequest|7|0x40000000U,data.data(),data.size())));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::fencePacket(3,data.data(),data.size()));
    RDP_ASSERT_EQ(readPacket(wire.peer).size(),25U);
}
RDP_TEST_CASE(vnc_flow_wire_rejects_oversized_server_fence_before_payload_allocation) {
    Wire wire;RDP_ASSERT(writePacket(wire.peer,{248,0,0,0,0x80,0,0,0,65}));
    RDP_ASSERT(wire.failed("E-VNC-FLOW-LENGTH"));
}
RDP_TEST_CASE(vnc_flow_wire_has_one_continuous_source_and_coalesces_manual_full_refresh) {
    Wire wire;RDP_ASSERT(!wire.activate().empty());RDP_ASSERT(quiet(wire.peer));
    for(int i=0;i<5;++i)RDP_ASSERT(writePacket(wire.peer,pixels()));
    RDP_ASSERT(quiet(wire.peer));
    wire.engine->requestFrameRefresh();wire.engine->requestFrameRefresh();wire.engine->requestFrameRefresh();
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(false,2,1));auto stop=readPacket(wire.peer);
    RDP_ASSERT_EQ(stop.size(),25U);RDP_ASSERT(quiet(wire.peer));
    RDP_ASSERT(writePacket(wire.peer,{150}));RDP_ASSERT(writePacket(wire.peer,response(stop)));
    const auto full=readPacket(wire.peer);RDP_ASSERT_EQ(full.size(),10U);RDP_ASSERT(full[0]==3 && full[1]==0);
    RDP_ASSERT(quiet(wire.peer));RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(true,2,1));RDP_ASSERT(quiet(wire.peer));
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().flowMode,1);RDP_ASSERT_EQ(wire.frames.load(),7);
}
RDP_TEST_CASE(vnc_flow_wire_preserves_finite_rate_and_one_pending_pull_during_idle) {
    Wire wire(30);auto probe=wire.capability();RDP_ASSERT(!probe.empty());
    RDP_ASSERT(writePacket(wire.peer,response(probe)));RDP_ASSERT(writePacket(wire.peer,{150}));
    RDP_ASSERT(writePacket(wire.peer,pixels()));const auto pull=readPacket(wire.peer);
    RDP_ASSERT(pull.size()==10 && pull[0]==3 && pull[1]==1);
    RDP_ASSERT(quiet(wire.peer,250));RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().flowMode,0);
}

RDP_TEST_CASE(vnc_workspace_pull_drains_late_updates_and_waits_for_a_complete_visible_frame) {
    std::atomic<uint64_t> installedSurface{0};
    std::atomic<uint64_t> screenGeneration{1};
    Wire wire(30, true, 100, {}, 0,
        [&] { return visibleTarget(installedSurface.load(), screenGeneration.load()); }, 475);
    RDP_ASSERT(quiet(wire.peer, 250));
    RDP_ASSERT(!wire.engine->runtimeDiagnostics().firstPixelOverdue);
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().framebufferRequests, 0U);

    // The hidden reader still consumes server traffic, and the next client
    // message retains the same connection with a full 1x1 keepalive region.
    RDP_ASSERT(writePacket(wire.peer, {3,0,0,0,0,0,0,2,'q','a'}));
    const auto keepalive = VncRfbProtocol::buildFramebufferUpdateRequest(false, 1, 1);
    const auto full = VncRfbProtocol::buildFramebufferUpdateRequest(false, 2, 1);
    const auto incremental = VncRfbProtocol::buildFramebufferUpdateRequest(true, 2, 1);
    RDP_ASSERT(readPacket(wire.peer) == keepalive);
    RDP_ASSERT(wire.engine->clipboardText() == "qa");
    installedSurface.store(7);
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, pixels())); // outstanding heartbeat reply
    RDP_ASSERT(quiet(wire.peer, 100));
    RDP_ASSERT_EQ(wire.frames.load(), 0);

    auto baseline = wholePixels();
    baseline[20] = 0x77;
    RDP_ASSERT(writePacket(wire.peer, baseline));
    RDP_ASSERT(readPacket(wire.peer) == incremental);
    RDP_ASSERT_EQ(wire.frames.load(), 1);
    RDP_ASSERT_EQ(wire.pixelPair.load(), 0x3377);
    RDP_ASSERT(writePacket(wire.peer, copyFirstPixel()));
    RDP_ASSERT(readPacket(wire.peer) == incremental);
    RDP_ASSERT_EQ(wire.pixelPair.load(), 0x3333);

    // Lock the screen while the platform surface is still registered. The
    // outstanding pull can complete, but no full-speed successor is issued.
    screenGeneration.store(2);
    RDP_ASSERT(quiet(wire.peer, 110));
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(quiet(wire.peer, 170));
    RDP_ASSERT_EQ(wire.frames.load(), 2);
    RDP_ASSERT(readPacket(wire.peer) == keepalive);
    RDP_ASSERT(writePacket(wire.peer, wholePixels())); // peer ignores the region hint
    RDP_ASSERT(quiet(wire.peer, 160));
    RDP_ASSERT_EQ(wire.frames.load(), 2);
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().framebufferUpdates, 5U);
    screenGeneration.store(3);
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, baseline));
    RDP_ASSERT(readPacket(wire.peer) == incremental);
    RDP_ASSERT(wire.engine->state() == ConnectionState::CONNECTED);
}

RDP_TEST_CASE(vnc_workspace_continuous_updates_wait_for_drain_use_fence_keepalive_and_resume_at_full) {
    std::atomic<uint64_t> target{40};
    Wire wire(0, true, 15000, {}, 0, [&] { return visibleTarget(target.load()); }, 550);
    const auto full = VncRfbProtocol::buildFramebufferUpdateRequest(false, 2, 1);
    const auto enable = VncFlow::continuousPacket(true, 2, 1);
    const auto disable = VncFlow::continuousPacket(false, 2, 1);
    RDP_ASSERT(readPacket(wire.peer) == full);
    const auto capability = wire.capability();
    RDP_ASSERT(!capability.empty());
    RDP_ASSERT(writePacket(wire.peer, {150}));
    RDP_ASSERT(writePacket(wire.peer, response(capability)));
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == enable);

    target.store(0);
    RDP_ASSERT(readPacket(wire.peer) == disable);
    const auto stop = readPacket(wire.peer);
    RDP_ASSERT(stop.size() == 25 && stop != capability);
    RDP_ASSERT(writePacket(wire.peer, pixels()));
    RDP_ASSERT(writePacket(wire.peer, {150}));
    RDP_ASSERT(writePacket(wire.peer, response(capability)));
    RDP_ASSERT(quiet(wire.peer, 120));
    RDP_ASSERT_EQ(wire.frames.load(), 1);
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().flowMode, 2);
    RDP_ASSERT(writePacket(wire.peer, response(stop)));
    const auto ping = VncFlow::fencePacket(VncFlow::kRequest, nullptr, 0);
    RDP_ASSERT(readPacket(wire.peer) == ping);
    RDP_ASSERT(writePacket(wire.peer, response(ping, 0)));
    RDP_ASSERT(quiet(wire.peer, 110));

    target.store(41);
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == enable);
    RDP_ASSERT_EQ(wire.frames.load(), 2);
    // Replace the renderer directly between native ticks. Its new generation
    // still goes through a separate whole-frame transaction.
    target.store(42);
    RDP_ASSERT(readPacket(wire.peer) == disable);
    const auto replacementStop = readPacket(wire.peer);
    RDP_ASSERT(replacementStop.size() == 25 && replacementStop != stop);
    RDP_ASSERT(writePacket(wire.peer, response(replacementStop)));
    RDP_ASSERT(writePacket(wire.peer, {150}));
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == enable);
    RDP_ASSERT_EQ(wire.frames.load(), 3);
}

RDP_TEST_CASE(vnc_workspace_frame_parsed_across_lock_or_unlock_cannot_reach_the_surface) {
    for (bool stillLocked : {true, false}) {
        std::atomic<uint64_t> screen{1};
        Wire wire(0, false, 15000, {}, 0, [&] { return visibleTarget(85, screen.load()); });
        const auto full = VncRfbProtocol::buildFramebufferUpdateRequest(false, 2, 1);
        const auto incremental = VncRfbProtocol::buildFramebufferUpdateRequest(true, 2, 1);
        RDP_ASSERT(readPacket(wire.peer) == full);
        const auto update = wholePixels();
        RDP_ASSERT(writePacket(wire.peer, update));
        RDP_ASSERT(readPacket(wire.peer) == incremental);
        const auto before = wire.engine->runtimeDiagnostics().serverMessages;
        RDP_ASSERT(writePacket(wire.peer, Bytes(update.begin(), update.begin() + 16)));
        for (int tries = 0; tries < 100 && wire.engine->runtimeDiagnostics().serverMessages == before; ++tries) {
            std::this_thread::sleep_for(2ms);
        }
        RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().serverMessages, before + 1);
        screen.store(stillLocked ? 2 : 3);
        RDP_ASSERT(writePacket(wire.peer, Bytes(update.begin() + 16, update.end())));
        if (stillLocked) {
            RDP_ASSERT(quiet(wire.peer, 150));
            RDP_ASSERT_EQ(wire.frames.load(), 1);
            screen.store(3);
        }
        RDP_ASSERT(readPacket(wire.peer) == full);
        RDP_ASSERT_EQ(wire.frames.load(), 1);
        RDP_ASSERT(writePacket(wire.peer, update));
        RDP_ASSERT(readPacket(wire.peer) == incremental);
        RDP_ASSERT_EQ(wire.frames.load(), 2);
    }
}

RDP_TEST_CASE(vnc_workspace_full_refresh_requires_rectangle_coverage_without_holes) {
    Wire wire(0, false, 15000, {}, 0, [] { return visibleTarget(9); }, 15000, 3);
    RDP_ASSERT(readPacket(wire.peer) == VncRfbProtocol::buildFramebufferUpdateRequest(false, 3, 1));
    const Bytes sparse{0,0,0,2,
        0,0,0,0,0,1,0,1,0,0,0,0,0x15,0,0,0,
        0,2,0,0,0,1,0,1,0,0,0,0,0x53,0,0,0};
    RDP_ASSERT(writePacket(wire.peer, sparse));
    RDP_ASSERT(quiet(wire.peer, 150));
    RDP_ASSERT_EQ(wire.frames.load(), 0);
    const Bytes overlapping{0,0,0,2,
        0,0,0,0,0,2,0,1,0,0,0,0,0x15,0,0,0,0x38,0,0,0,
        0,1,0,0,0,2,0,1,0,0,0,0,0x38,0,0,0,0x53,0,0,0};
    RDP_ASSERT(writePacket(wire.peer, overlapping));
    RDP_ASSERT(readPacket(wire.peer) == VncRfbProtocol::buildFramebufferUpdateRequest(true, 3, 1));
    RDP_ASSERT_EQ(wire.frames.load(), 1);
}

RDP_TEST_CASE(vnc_workspace_full_refresh_timeout_reasks_only_for_the_complete_baseline) {
    Wire wire(0, false, 15000, {}, 0, [] { return visibleTarget(9); });
    const auto full = VncRfbProtocol::buildFramebufferUpdateRequest(false, 2, 1);
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(quiet(wire.peer, 1800));
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, pixels()));
    RDP_ASSERT(quiet(wire.peer, 140));
    RDP_ASSERT_EQ(wire.frames.load(), 0);
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == VncRfbProtocol::buildFramebufferUpdateRequest(true, 2, 1));
    RDP_ASSERT_EQ(wire.frames.load(), 1);
}

RDP_TEST_CASE(vnc_live_ordinary_transport_adopts_and_releases_workspace_demand_on_the_same_socket) {
    std::atomic<bool> managed{false};
    std::atomic<uint64_t> surface{5};
    Wire wire(30, false, 15000, {}, 0, [&]() -> std::optional<WorkspaceRfbFrameTarget> {
        return managed.load() ? std::optional<WorkspaceRfbFrameTarget>{visibleTarget(surface.load())} : std::nullopt;
    }, 415);
    const auto full = VncRfbProtocol::buildFramebufferUpdateRequest(false, 2, 1);
    const auto incremental = VncRfbProtocol::buildFramebufferUpdateRequest(true, 2, 1);
    const auto heartbeat = VncRfbProtocol::buildFramebufferUpdateRequest(false, 1, 1);
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == incremental);
    RDP_ASSERT_EQ(wire.frames.load(), 1);
    surface.store(0);
    managed.store(true);
    RDP_ASSERT(quiet(wire.peer, 110));
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(quiet(wire.peer, 140));
    RDP_ASSERT_EQ(wire.frames.load(), 1);
    RDP_ASSERT(readPacket(wire.peer) == heartbeat);
    RDP_ASSERT(writePacket(wire.peer, pixels()));
    RDP_ASSERT(quiet(wire.peer, 110));

    surface.store(6);
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == incremental);
    RDP_ASSERT_EQ(wire.frames.load(), 2);
    managed.store(false);
    surface.store(0);
    RDP_ASSERT(readPacket(wire.peer) == full);
    RDP_ASSERT(writePacket(wire.peer, wholePixels()));
    RDP_ASSERT(readPacket(wire.peer) == incremental);
    RDP_ASSERT_EQ(wire.frames.load(), 3);
    RDP_ASSERT(wire.engine->state() == ConnectionState::CONNECTED);
}
RDP_TEST_CASE(vnc_flow_wire_duplicate_end_needs_fresh_barrier_before_any_pull) {
    Wire wire;auto old=wire.activate();RDP_ASSERT(!old.empty());RDP_ASSERT(writePacket(wire.peer,{150}));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(false,2,1));auto stop=readPacket(wire.peer);
    RDP_ASSERT(stop.size()==25 && stop!=old);
    RDP_ASSERT(writePacket(wire.peer,{150}));RDP_ASSERT(writePacket(wire.peer,response(old)));
    RDP_ASSERT(quiet(wire.peer));RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().flowMode,2);
    RDP_ASSERT(writePacket(wire.peer,response(stop)));const auto pull=readPacket(wire.peer);
    RDP_ASSERT(pull.size()==10 && pull[0]==3 && pull[1]==1);RDP_ASSERT(quiet(wire.peer));
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().flowMode,0);
}
RDP_TEST_CASE(vnc_flow_wire_missing_stop_barrier_fails_within_absolute_budget) {
    Wire wire;RDP_ASSERT(!wire.activate().empty());RDP_ASSERT(writePacket(wire.peer,{150}));
    RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);RDP_ASSERT_EQ(readPacket(wire.peer).size(),25U);
    RDP_ASSERT(writePacket(wire.peer,{150}));RDP_ASSERT(wire.failed("E-VNC-FLOW-DRAIN"));
    RDP_ASSERT(quiet(wire.peer));
}
RDP_TEST_CASE(vnc_flow_wire_monitor_transaction_waits_for_drain_and_resumes_after_target_pixels) {
    Wire wire;RDP_ASSERT(!wire.activate().empty());RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));
    const auto until=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    RDP_ASSERT(wire.engine->requestMonitorSwitch(1));const auto generation=wire.engine->monitorSwitchGeneration();
    RDP_ASSERT(wire.engine->requestMonitorSwitch(1));RDP_ASSERT_EQ(wire.engine->monitorSwitchGeneration(),generation);
    RDP_ASSERT(!wire.engine->requestMonitorSwitch(0));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(false,2,1));auto probe=readPacket(wire.peer);
    RDP_ASSERT_EQ(probe.size(),25U);RDP_ASSERT(quiet(wire.peer));
    RDP_ASSERT(writePacket(wire.peer,response(probe)));RDP_ASSERT(quiet(wire.peer));
    RDP_ASSERT(writePacket(wire.peer,{150}));
    const auto baseline=readPacket(wire.peer);RDP_ASSERT(baseline.size()==10 && baseline[0]==3 && baseline[1]==0);
    RDP_ASSERT(quiet(wire.peer)); // SetMonitor is not sent before baseline completion.
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(readPacket(wire.peer)==Bytes({254,1,0,0}));
    const auto target=readPacket(wire.peer);RDP_ASSERT(target.size()==10 && target[0]==3 && target[1]==0);
    RDP_ASSERT(wire.engine->monitorSwitchInputBlocked());
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(true,2,1));
    RDP_ASSERT(!wire.engine->monitorSwitchInputBlocked() && wire.engine->currentMonitor()==1);
    RDP_ASSERT(quiet(wire.peer));
}

RDP_TEST_CASE(vnc_flow_wire_overdue_first_pixels_keep_the_session_and_arrive_later) {
    Wire wire(0,true,150);RDP_ASSERT(writePacket(wire.peer,{2,0,0,0,0,2}));
    const auto request=readPacket(wire.peer);RDP_ASSERT(request.size()==10 && request[0]==3);
    RDP_ASSERT(wire.loop.wait_for(300ms)==std::future_status::timeout);
    RDP_ASSERT(wire.engine->runtimeDiagnostics().firstPixelOverdue);
    RDP_ASSERT(writePacket(wire.peer,pixels()));
    for(int i=0;i<100 && wire.frames.load()==0;++i)std::this_thread::sleep_for(10ms);
    RDP_ASSERT_EQ(wire.frames.load(),1);
    const auto facts=wire.engine->runtimeDiagnostics();
    RDP_ASSERT(facts.firstFrameSamples>0);RDP_ASSERT_EQ(facts.firstFrameLitSamples,facts.firstFrameSamples);
}
RDP_TEST_CASE(vnc_flow_wire_no_pixel_answer_asks_for_the_full_frame_again) {
    Wire wire(0,true);RDP_ASSERT(writePacket(wire.peer,{0,0,0,0}));
    const auto ordinary=readPacket(wire.peer);RDP_ASSERT(ordinary.size()==10 && ordinary[1]==1);
    const auto request=readPacket(wire.peer);RDP_ASSERT(request.size()==10 && request[0]==3 && request[1]==0);
    RDP_ASSERT_EQ(wire.frames.load(),0);
}
RDP_TEST_CASE(vnc_flow_wire_first_frame_arriving_slower_than_the_read_budget_keeps_the_session) {
    Wire wire(0,true,150);RDP_ASSERT(writePacket(wire.peer,{2,0,0,0,0,2}));
    RDP_ASSERT(readPacket(wire.peer).size()==10);
    const Bytes frame=pixels();
    RDP_ASSERT(writePacket(wire.peer,Bytes(frame.begin(),frame.end()-4)));
    for(size_t i=frame.size()-4;i<frame.size();++i){std::this_thread::sleep_for(60ms);RDP_ASSERT(writePacket(wire.peer,{frame[i]}));}
    for(int i=0;i<100 && wire.frames.load()==0;++i)std::this_thread::sleep_for(10ms);
    RDP_ASSERT_EQ(wire.frames.load(),1);
}
RDP_TEST_CASE(vnc_flow_wire_frame_that_stops_arriving_still_fails) {
    Wire wire(0,true,150);RDP_ASSERT(writePacket(wire.peer,{2,0,0,0,0,2}));
    RDP_ASSERT(readPacket(wire.peer).size()==10);
    const Bytes frame=pixels();
    RDP_ASSERT(writePacket(wire.peer,Bytes(frame.begin(),frame.end()-2)));
    RDP_ASSERT(wire.loop.wait_for(600ms)==std::future_status::ready);
}
RDP_TEST_CASE(vnc_flow_wire_desktop_size_alone_is_not_a_first_picture_sample) {
    Wire wire(0,true,15000);RDP_ASSERT(writePacket(wire.peer,{2,0,0,0,0,2}));
    RDP_ASSERT(readPacket(wire.peer).size()==10);
    RDP_ASSERT(writePacket(wire.peer,{0,0,0,1, 0,0,0,0,0,2,0,1, 0xff,0xff,0xff,0x21}));
    std::this_thread::sleep_for(100ms);
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().firstFrameSamples,0);
}
RDP_TEST_CASE(vnc_flow_wire_unanswered_full_requests_back_off) {
    Wire wire(0,true,15000);wire.engine->setRequestReissueForTesting(20);
    RDP_ASSERT(writePacket(wire.peer,{2,0,0,0,0,2}));
    RDP_ASSERT(readPacket(wire.peer).size()==10);
    RDP_ASSERT(writePacket(wire.peer,{0,0,0,0}));
    RDP_ASSERT(readPacket(wire.peer).size()==10); // The ordinary pull that answers any update.
    for(int i=0;i<4;++i){const auto request=readPacket(wire.peer);RDP_ASSERT(request.size()==10 && request[1]==0);}
    RDP_ASSERT(quiet(wire.peer,70));
    const auto later=readPacket(wire.peer);RDP_ASSERT(later.size()==10 && later[1]==0);
}
RDP_TEST_CASE(vnc_flow_wire_answered_full_requests_keep_the_fast_schedule) {
    Wire wire(0,true,15000);wire.engine->setRequestReissueForTesting(20);
    RDP_ASSERT(writePacket(wire.peer,{2,0,0,0,0,2}));
    const auto start=std::chrono::steady_clock::now();
    for(int full=0;full<8;){
        const auto request=readPacket(wire.peer);RDP_ASSERT(request.size()==10);
        if(request[1]==0)++full;
        RDP_ASSERT(writePacket(wire.peer,{0,0,0,0}));
    }
    RDP_ASSERT(std::chrono::steady_clock::now()-start<400ms);
}
RDP_TEST_CASE(vnc_flow_wire_silent_server_is_asked_again_after_pixels) {
    Wire wire(0,true);wire.engine->setRequestReissueForTesting(100);
    RDP_ASSERT(writePacket(wire.peer,pixels()));
    Bytes request;
    for(int i=0;i<4;++i){request=readPacket(wire.peer);RDP_ASSERT(request.size()==10 && request[0]==3);}
    RDP_ASSERT(request[1]==1);
    RDP_ASSERT(wire.engine->runtimeDiagnostics().requestReissues>0);
}
RDP_TEST_CASE(vnc_flow_wire_reads_final_buffered_update_before_peer_write_shutdown) {
    Wire wire;RDP_ASSERT(writePacket(wire.peer,pixels()));::shutdown(wire.peer,SHUT_WR);
    RDP_ASSERT(wire.loop.wait_for(1s)==std::future_status::ready);(void)wire.loop.get();RDP_ASSERT_EQ(wire.frames.load(),1);
}
RDP_TEST_CASE(vnc_flow_wire_blockbefore_waits_for_actual_owned_consumer_before_reply) {
    std::promise<void> entered,release;auto ready=entered.get_future();auto resume=release.get_future().share();
    Wire wire(0,true,15000,[&](std::shared_ptr<const VncMedia::RawFrameLease>) {
        entered.set_value();resume.wait();return VncOperationResult{VncOperationStatus::Accepted,"TEST"};
    });
    struct Release { std::promise<void>& p;bool done=false;~Release(){if(!done)p.set_value();} } guard{release};
    auto probe=wire.capability();RDP_ASSERT(!probe.empty());RDP_ASSERT(writePacket(wire.peer,response(probe)));
    RDP_ASSERT(writePacket(wire.peer,pixels()));RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);
    RDP_ASSERT(ready.wait_for(1s)==std::future_status::ready);
    RDP_ASSERT(writePacket(wire.peer,VncFlow::fencePacket(VncFlow::kRequest|3,nullptr,0)));
    RDP_ASSERT(quiet(wire.peer));release.set_value();guard.done=true;
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::fencePacket(3,nullptr,0));
}

RDP_TEST_CASE(vnc_flow_wire_legacy_monitor_serializes_full_requests_so_peer_cannot_merge_target_with_baseline) {
    Wire wire(30);RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));
    const auto until=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    RDP_ASSERT(wire.engine->requestMonitorSwitch(1));auto baseline=readPacket(wire.peer);
    RDP_ASSERT(baseline.size()==10 && baseline[0]==3 && baseline[1]==0);RDP_ASSERT(quiet(wire.peer));
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(readPacket(wire.peer)==Bytes({254,1,0,0}));
    auto target=readPacket(wire.peer);RDP_ASSERT(target.size()==10 && target[0]==3 && target[1]==0);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    const auto confirmed=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorSwitchInputBlocked() && std::chrono::steady_clock::now()<confirmed)std::this_thread::yield();
    RDP_ASSERT_EQ(wire.frames.load(),2);RDP_ASSERT_EQ(wire.engine->currentMonitor(),1);
    RDP_ASSERT(!wire.engine->monitorSwitchInputBlocked());
}
RDP_TEST_CASE(vnc_flow_wire_monitor_waiting_old_pull_or_missing_target_has_one_absolute_deadline) {
    for(bool oldPending:{false,true}) {
        Wire wire(30);RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));
        const auto until=std::chrono::steady_clock::now()+1s;
        while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
        if(oldPending) {RDP_ASSERT(writePacket(wire.peer,wholePixels()));auto pull=readPacket(wire.peer);RDP_ASSERT(pull.size()==10 && pull[0]==3);}
        RDP_ASSERT(wire.engine->requestMonitorSwitch(1));
        // The baseline goes out even with an incremental request open: a static desktop never answers that one.
        if(oldPending) {auto baseline=readPacket(wire.peer);RDP_ASSERT(baseline.size()==10 && baseline[1]==0);}
        if(!oldPending) {
            RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);RDP_ASSERT(writePacket(wire.peer,wholePixels()));
            RDP_ASSERT(readPacket(wire.peer)==Bytes({254,1,0,0}));RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);
        }
        RDP_ASSERT(wire.failed("E-VNC-MONITOR-TIMEOUT"));
        RDP_ASSERT(!wire.engine->monitorSwitchInputBlocked() && wire.engine->pendingMonitor()<0);
        RDP_ASSERT(wire.engine->state()==ConnectionState::ERROR);
    }
}
RDP_TEST_CASE(vnc_flow_wire_old_cu_frame_before_full_never_releases_forced_refresh_or_resumes_before_consumer) {
    std::promise<void> entered,release,freshEntered,releaseFresh;
    auto ready=entered.get_future();auto resume=release.get_future().share();
    auto fresh=freshEntered.get_future();auto complete=releaseFresh.get_future().share();std::atomic<unsigned> calls{0};
    Wire wire(0,true,15000,[&](std::shared_ptr<const VncMedia::RawFrameLease>) {
        const auto n=++calls;if(n==1){entered.set_value();resume.wait();}
        if(n==3){freshEntered.set_value();complete.wait();}
        return VncOperationResult{VncOperationStatus::Accepted,"TEST"};
    });
    struct Release { std::promise<void>& p;bool done=false;~Release(){if(!done)p.set_value();} } first{release},last{releaseFresh};
    RDP_ASSERT(!wire.activate().empty());RDP_ASSERT(ready.wait_for(1s)==std::future_status::ready);
    RDP_ASSERT(writePacket(wire.peer,VncFlow::fencePacket(VncFlow::kRequest|3,nullptr,0)));RDP_ASSERT(quiet(wire.peer));
    // This old CU update is physically sent BEFORE any full request.
    RDP_ASSERT(writePacket(wire.peer,pixels()));wire.engine->requestFrameRefresh();
    release.set_value();first.done=true;RDP_ASSERT(readPacket(wire.peer)==VncFlow::fencePacket(3,nullptr,0));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(false,2,1));auto stop=readPacket(wire.peer);
    RDP_ASSERT_EQ(stop.size(),25U);RDP_ASSERT(writePacket(wire.peer,{150}));RDP_ASSERT(writePacket(wire.peer,response(stop)));
    auto full=readPacket(wire.peer);RDP_ASSERT(full.size()==10 && full[0]==3 && full[1]==0);
    wire.engine->requestFrameRefresh();RDP_ASSERT(quiet(wire.peer)); // First full has no response yet.
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(fresh.wait_for(1s)==std::future_status::ready);
    RDP_ASSERT(quiet(wire.peer)); // Fresh local consumer must complete first.
    releaseFresh.set_value();last.done=true;
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(true,2,1));RDP_ASSERT(quiet(wire.peer));
}
RDP_TEST_CASE(vnc_flow_wire_monitor_deadline_includes_owned_target_consumer_and_late_return_cannot_confirm) {
    std::promise<void> entered,release;auto ready=entered.get_future();auto resume=release.get_future().share();
    Wire wire(30,true,15000,[&](const std::shared_ptr<const VncMedia::RawFrameLease>& frame){
        // The target generation supersedes a baseline still in the queue.
        // Block the exact target even if it is the first consumer callback.
        if(frame->scope().presentation==2){entered.set_value();resume.wait();}
        return VncOperationResult{VncOperationStatus::Accepted,"TEST"};
    });
    struct Release {std::promise<void>& p;bool done=false;~Release(){if(!done)p.set_value();}} guard{release};
    RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));const auto until=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    RDP_ASSERT(wire.engine->requestMonitorSwitch(1));RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(readPacket(wire.peer)==Bytes({254,1,0,0}));
    RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(ready.wait_for(1s)==std::future_status::ready);RDP_ASSERT(wire.failed("E-VNC-MONITOR-TIMEOUT"));
    RDP_ASSERT_EQ(wire.engine->currentMonitor(),0);RDP_ASSERT(!wire.engine->monitorSwitchInputBlocked());
    release.set_value();guard.done=true;
    RDP_ASSERT(wire.engine->stopWithin(1s));RDP_ASSERT_EQ(wire.engine->currentMonitor(),0);
    RDP_ASSERT(wire.engine->state()==ConnectionState::ERROR);
}
RDP_TEST_CASE(vnc_flow_wire_legacy_refresh_does_not_wait_for_an_incremental_request_a_static_peer_leaves_open) {
    // A static desktop leaves the incremental request unanswered: the full request goes out anyway and is answered.
    Wire wire(30);RDP_ASSERT(writePacket(wire.peer,wholePixels()));auto pull=readPacket(wire.peer);
    RDP_ASSERT(pull.size()==10 && pull[0]==3 && pull[1]==1);
    wire.engine->requestFrameRefresh();auto full=readPacket(wire.peer);
    RDP_ASSERT(full.size()==10 && full[0]==3 && full[1]==0);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(!quiet(wire.peer,1000));
    RDP_ASSERT(wire.engine->state()==ConnectionState::CONNECTED);
}
RDP_TEST_CASE(vnc_flow_wire_unanswered_refresh_gives_up_without_ending_the_session) {
    Wire wire(30);RDP_ASSERT(writePacket(wire.peer,wholePixels()));auto pull=readPacket(wire.peer);
    RDP_ASSERT(pull.size()==10 && pull[0]==3 && pull[1]==1);
    wire.engine->requestFrameRefresh();auto full=readPacket(wire.peer);
    RDP_ASSERT(full.size()==10 && full[0]==3 && full[1]==0);
    RDP_ASSERT(quiet(wire.peer,VncFlow::kDeadlineMs+300));
    RDP_ASSERT(wire.engine->state()==ConnectionState::CONNECTED);
    // Ordinary updates carry on after it, and a later refresh still works.
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));auto next=readPacket(wire.peer);
    RDP_ASSERT(next.size()==10 && next[0]==3 && next[1]==1);
    wire.engine->requestFrameRefresh();auto again=readPacket(wire.peer);
    RDP_ASSERT(again.size()==10 && again[0]==3 && again[1]==0);
    RDP_ASSERT(wire.engine->state()==ConnectionState::CONNECTED);
}
RDP_TEST_CASE(vnc_flow_wire_monitor_queued_during_refresh_drain_waits_for_active_refresh_then_completes) {
    Wire wire;RDP_ASSERT(!wire.activate().empty());wire.engine->requestFrameRefresh();
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(false,2,1));auto stop=readPacket(wire.peer);
    RDP_ASSERT_EQ(stop.size(),25U);RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));
    const auto until=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    RDP_ASSERT(wire.engine->requestMonitorSwitch(1));
    RDP_ASSERT(writePacket(wire.peer,{150}));RDP_ASSERT(writePacket(wire.peer,response(stop)));
    auto refresh=readPacket(wire.peer);RDP_ASSERT(refresh.size()==10 && refresh[0]==3 && refresh[1]==0);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    auto baseline=readPacket(wire.peer);RDP_ASSERT(baseline.size()==10 && baseline[0]==3 && baseline[1]==0);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(readPacket(wire.peer)==Bytes({254,1,0,0}));
    auto target=readPacket(wire.peer);RDP_ASSERT(target.size()==10 && target[0]==3 && target[1]==0);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(true,2,1));
    RDP_ASSERT_EQ(wire.engine->currentMonitor(),1);RDP_ASSERT_EQ(wire.frames.load(),4);
    RDP_ASSERT(wire.engine->state()==ConnectionState::CONNECTED && !wire.engine->monitorSwitchInputBlocked());
}
RDP_TEST_CASE(vnc_flow_wire_monitor_queued_during_refresh_consumer_waits_without_early_cu_resume) {
    std::promise<void> entered,release;auto ready=entered.get_future();auto resume=release.get_future().share();std::atomic<unsigned> calls{0};
    Wire wire(0,true,15000,[&](std::shared_ptr<const VncMedia::RawFrameLease>){
        if(++calls==2){entered.set_value();resume.wait();}return VncOperationResult{VncOperationStatus::Accepted,"TEST"};
    });
    struct Release {std::promise<void>& p;bool done=false;~Release(){if(!done)p.set_value();}} guard{release};
    RDP_ASSERT(!wire.activate().empty());wire.engine->requestFrameRefresh();
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(false,2,1));auto stop=readPacket(wire.peer);
    RDP_ASSERT_EQ(stop.size(),25U);RDP_ASSERT(writePacket(wire.peer,{150}));RDP_ASSERT(writePacket(wire.peer,response(stop)));
    RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(ready.wait_for(1s)==std::future_status::ready);RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));
    const auto until=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    RDP_ASSERT(wire.engine->requestMonitorSwitch(1));RDP_ASSERT(quiet(wire.peer));release.set_value();guard.done=true;
    auto baseline=readPacket(wire.peer);RDP_ASSERT(baseline.size()==10 && baseline[0]==3 && baseline[1]==0);
    RDP_ASSERT(writePacket(wire.peer,wholePixels()));RDP_ASSERT(readPacket(wire.peer)==Bytes({254,1,0,0}));
    RDP_ASSERT_EQ(readPacket(wire.peer).size(),10U);RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(readPacket(wire.peer)==VncFlow::continuousPacket(true,2,1));
    RDP_ASSERT_EQ(wire.engine->currentMonitor(),1);RDP_ASSERT(wire.engine->state()==ConnectionState::CONNECTED);
}

RDP_TEST_CASE(vnc_flow_wire_monitor_deadline_interrupts_prior_backpressured_clipboard_and_write_lock) {
    Wire wire(30,true,15000,{},4096);RDP_ASSERT(writePacket(wire.peer,{252,2,0,0}));
    const auto until=std::chrono::steady_clock::now()+1s;
    while(wire.engine->monitorCount()!=2 && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    Bytes clipboard(65536,'A');auto sender=std::async(std::launch::async,[&]{return wire.engine->sendClipboard(clipboard.data(),clipboard.size());});
    struct StopWriter {Wire& wire;~StopWriter(){wire.engine->requestStop();::shutdown(wire.peer,SHUT_RDWR);}} stop{wire};
    RDP_ASSERT(sender.wait_for(150ms)!=std::future_status::ready);
    const auto started=std::chrono::steady_clock::now();RDP_ASSERT(wire.engine->requestMonitorSwitch(1));
    RDP_ASSERT(wire.failed("E-VNC-MONITOR-TIMEOUT"));
    RDP_ASSERT(std::chrono::steady_clock::now()-started<2500ms);
    RDP_ASSERT(sender.wait_for(500ms)==std::future_status::ready);RDP_ASSERT(!sender.get());
    RDP_ASSERT(wire.engine->state()==ConnectionState::ERROR && !wire.engine->monitorSwitchInputBlocked());
}
RDP_TEST_CASE(vnc_transport_new_control_deadline_interrupts_an_already_started_partial_read) {
    int fd[2];RDP_ASSERT(::socketpair(AF_UNIX,SOCK_STREAM,0,fd)==0);
    auto cancelled=std::make_shared<std::atomic_bool>(false);std::atomic<uint64_t> deadline{0};
    VncTransport transport;transport.setDeadlineProvider([&]{return deadline.load();});
    transport.adoptConnectedSocketForTesting(fd[0],0,cancelled);
    std::string error;uint8_t output[4]{};RDP_ASSERT(writePacket(fd[1],{7}));
    auto reader=std::async(std::launch::async,[&]{return transport.readExact(output,4,10000,error);});
    struct Stop {std::shared_ptr<std::atomic_bool> cancel;int peer;~Stop(){*cancel=true;::shutdown(peer,SHUT_RDWR);::close(peer);}} stop{cancelled,fd[1]};
    RDP_ASSERT(reader.wait_for(100ms)!=std::future_status::ready);
    deadline=std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count()+100;
    RDP_ASSERT(reader.wait_for(500ms)==std::future_status::ready);RDP_ASSERT(!reader.get());
    RDP_ASSERT(error.find("timed out")!=std::string::npos);RDP_ASSERT_EQ(output[0],7);
}
RDP_TEST_CASE(vnc_transport_new_control_deadline_interrupts_a_backpressured_write_already_in_progress) {
    int fd[2];RDP_ASSERT(::socketpair(AF_UNIX,SOCK_STREAM,0,fd)==0);int small=4096;
    RDP_ASSERT(::setsockopt(fd[0],SOL_SOCKET,SO_SNDBUF,&small,sizeof(small))==0);
    auto cancelled=std::make_shared<std::atomic_bool>(false);std::atomic<uint64_t> deadline{0};
    VncTransport transport;transport.setDeadlineProvider([&]{return deadline.load();});
    transport.adoptConnectedSocketForTesting(fd[0],0,cancelled);Bytes payload(65536,'A');std::string error;
    auto writer=std::async(std::launch::async,[&]{return transport.writeAll(payload.data(),payload.size(),error);});
    struct Stop {std::shared_ptr<std::atomic_bool> cancel;int peer;~Stop(){*cancel=true;::shutdown(peer,SHUT_RDWR);::close(peer);}} stop{cancelled,fd[1]};
    RDP_ASSERT(writer.wait_for(100ms)!=std::future_status::ready);
    deadline=std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count()+100;
    RDP_ASSERT(writer.wait_for(500ms)==std::future_status::ready);RDP_ASSERT(!writer.get());
    RDP_ASSERT(error.find("timed out")!=std::string::npos);
}

RDP_TEST_CASE(vnc_flow_wire_timely_refresh_consumer_retires_deadline_during_unrelated_fragmented_cuttext) {
    std::promise<void> entered,release;auto ready=entered.get_future();auto resume=release.get_future().share();
    Wire wire(30,true,15000,[&](std::shared_ptr<const VncMedia::RawFrameLease>){
        entered.set_value();resume.wait();return VncOperationResult{VncOperationStatus::Accepted,"TEST"};
    });
    struct Release {std::promise<void>& p;bool done=false;~Release(){if(!done)p.set_value();}} guard{release};
    wire.engine->requestFrameRefresh();auto full=readPacket(wire.peer);
    RDP_ASSERT(full.size()==10 && full[0]==3 && full[1]==0);
    const auto start=std::chrono::steady_clock::now();RDP_ASSERT(writePacket(wire.peer,wholePixels()));
    RDP_ASSERT(ready.wait_for(1s)==std::future_status::ready);
    // The complete 80ms CutText body fits the ordinary 100ms read budget,
    // but straddles the refresh deadline. Consumer completes before that deadline.
    std::this_thread::sleep_until(start+1940ms);
    RDP_ASSERT(writePacket(wire.peer,{3,0,0,0,0,0,0,4,'A'}));
    std::this_thread::sleep_until(start+1960ms);release.set_value();guard.done=true;
    while(wire.engine->runtimeDiagnostics().rawQueueInFlightBytes &&
          std::chrono::steady_clock::now()<start+1990ms)std::this_thread::yield();
    RDP_ASSERT_EQ(wire.engine->runtimeDiagnostics().rawQueueInFlightBytes,0U);
    std::this_thread::sleep_until(start+2020ms);RDP_ASSERT(writePacket(wire.peer,{'B','C','D'}));
    const auto until=std::chrono::steady_clock::now()+100ms;
    while(!wire.engine->clipboardReady() && std::chrono::steady_clock::now()<until)std::this_thread::yield();
    RDP_ASSERT(wire.engine->clipboardReady());RDP_ASSERT(wire.engine->clipboardText()=="ABCD");
    RDP_ASSERT(wire.loop.wait_for(20ms)!=std::future_status::ready);
    RDP_ASSERT(wire.engine->state()==ConnectionState::CONNECTED);
}

RDP_TEST_CASE(vnc_transport_retired_control_deadline_restores_original_partial_read_budget) {
    int fd[2];RDP_ASSERT(::socketpair(AF_UNIX,SOCK_STREAM,0,fd)==0);
    auto cancelled=std::make_shared<std::atomic_bool>(false);std::atomic<uint64_t> deadline{0};
    const auto start=std::chrono::steady_clock::now();
    deadline=std::chrono::duration_cast<std::chrono::milliseconds>(start.time_since_epoch()).count()+180;
    VncTransport transport;transport.setDeadlineProvider([&]{return deadline.load();});
    transport.adoptConnectedSocketForTesting(fd[0],0,cancelled);
    std::string error;uint8_t output[4]{};RDP_ASSERT(writePacket(fd[1],{7}));
    auto reader=std::async(std::launch::async,[&]{return transport.readExact(output,4,500,error);});
    struct Stop {std::shared_ptr<std::atomic_bool> cancel;int peer;~Stop(){*cancel=true;::shutdown(peer,SHUT_RDWR);::close(peer);}} stop{cancelled,fd[1]};
    RDP_ASSERT(reader.wait_for(80ms)!=std::future_status::ready);deadline=0;
    std::this_thread::sleep_until(start+240ms);RDP_ASSERT(writePacket(fd[1],{8,9,10}));
    RDP_ASSERT(reader.wait_for(200ms)==std::future_status::ready);RDP_ASSERT(reader.get());
    RDP_ASSERT(Bytes(output,output+4)==Bytes({7,8,9,10}));RDP_ASSERT(error.empty());
}

RDP_TEST_CASE(vnc_transport_retired_control_deadline_restores_original_backpressured_write_budget) {
    int fd[2];RDP_ASSERT(::socketpair(AF_UNIX,SOCK_STREAM,0,fd)==0);int small=4096;
    RDP_ASSERT(::setsockopt(fd[0],SOL_SOCKET,SO_SNDBUF,&small,sizeof(small))==0);
    auto cancelled=std::make_shared<std::atomic_bool>(false);std::atomic<uint64_t> deadline{0};
    const auto start=std::chrono::steady_clock::now();
    deadline=std::chrono::duration_cast<std::chrono::milliseconds>(start.time_since_epoch()).count()+180;
    VncTransport transport;transport.setDeadlineProvider([&]{return deadline.load();});
    transport.adoptConnectedSocketForTesting(fd[0],0,cancelled);Bytes payload(65536,'A');std::string error;
    auto writer=std::async(std::launch::async,[&]{return transport.writeAll(payload.data(),payload.size(),error,500);});
    struct Stop {std::shared_ptr<std::atomic_bool> cancel;int peer;~Stop(){*cancel=true;::shutdown(peer,SHUT_RDWR);::close(peer);}} stop{cancelled,fd[1]};
    RDP_ASSERT(writer.wait_for(80ms)!=std::future_status::ready);deadline=0;
    std::this_thread::sleep_until(start+240ms);
    RDP_ASSERT(writer.wait_for(0ms)!=std::future_status::ready);
    Bytes received(payload.size());RDP_ASSERT(transfer(fd[1],received.data(),received.size(),false));
    RDP_ASSERT(writer.wait_for(200ms)==std::future_status::ready);RDP_ASSERT(writer.get());
    RDP_ASSERT(received==payload);RDP_ASSERT(error.empty());
}

RDP_TEST_CASE(vnc_transport_cancel_close_preserves_owner_for_active_and_pending_writers) {
    for(int repeat=0;repeat<8;++repeat) {
        int fd[2];RDP_ASSERT(::socketpair(AF_UNIX,SOCK_STREAM,0,fd)==0);int small=4096;
        RDP_ASSERT(::setsockopt(fd[0],SOL_SOCKET,SO_SNDBUF,&small,sizeof(small))==0);
        auto cancelled=std::make_shared<std::atomic_bool>(false);
        VncTransport transport;
        transport.adoptConnectedSocketForTesting(fd[0],
            remotedesk::net::ProcessNetworkGenerationFence().snapshot().generation,cancelled);
        Bytes payload(65536,'A');std::string activeError,pendingError;
        std::future<bool> active,pending;std::future<void> closer;
        struct Stop {
            std::shared_ptr<std::atomic_bool> cancel;int peer;
            ~Stop(){*cancel=true;::shutdown(peer,SHUT_RDWR);::close(peer);}
        } stop{cancelled,fd[1]};
        active=std::async(std::launch::async,[&]{return transport.writeAll(payload.data(),payload.size(),activeError);});
        RDP_ASSERT(active.wait_for(40ms)!=std::future_status::ready);
        pending=std::async(std::launch::async,[&]{return transport.writeAll(payload.data(),payload.size(),pendingError);});
        RDP_ASSERT(pending.wait_for(40ms)!=std::future_status::ready);
        *cancelled=true;closer=std::async(std::launch::async,[&]{transport.close();});
        RDP_ASSERT(active.wait_for(500ms)==std::future_status::ready);RDP_ASSERT(!active.get());
        RDP_ASSERT(pending.wait_for(500ms)==std::future_status::ready);RDP_ASSERT(!pending.get());
        RDP_ASSERT(closer.wait_for(500ms)==std::future_status::ready);closer.get();
        RDP_ASSERT(activeError=="E-VNC-CERT-CANCELLED");RDP_ASSERT(pendingError=="E-VNC-CERT-CANCELLED");
    }
}
