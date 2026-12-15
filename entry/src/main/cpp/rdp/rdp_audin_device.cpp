/**
 * rdp_audin_device.cpp — see rdp_audin_device.h.
 *
 * The device ABI and the capture thread share an admitted state. Close
 * revokes the current generation, then drains the stream before returning
 * control of FreeRDP's receive callback and its data to the channel.
 */
#include "rdp/rdp_audin_device.h"
#include "rdp/rdp_audin_packets.h"

#include "audio/mic_capture_stream.h"
#include "audio/mic_uplink_registry.h"

#include <hilog/log.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <new>
#include <unordered_map>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0001
#define LOG_TAG "RDP_AUDIN"

namespace RdpAudin {
namespace {
std::atomic<SessionResolver> g_resolver {nullptr};
} // namespace

void SetSessionResolver(SessionResolver resolver) {
    g_resolver.store(resolver, std::memory_order_release);
}

bool FormatSupported(const AUDIO_FORMAT* format) {
    return format != nullptr && format->wFormatTag == WAVE_FORMAT_PCM &&
        MicCaptureStream::SupportsFormat(format->nSamplesPerSec, format->nChannels, format->wBitsPerSample);
}

size_t PacketBytes(const AUDIO_FORMAT& format, uint32_t framesPerPacket) {
    return PacketBytes(format.nChannels, format.wBitsPerSample, format.nSamplesPerSec, framesPerPacket);
}

} // namespace RdpAudin

namespace {

struct CaptureBinding {
    CaptureBinding(uint64_t sessionId, std::shared_ptr<MicCaptureStream> stream)
        : sessionId(sessionId), stream(std::move(stream)) {}
    const uint64_t sessionId;
    const std::shared_ptr<MicCaptureStream> stream;
    std::once_flag closed;
};

struct AudinState {
    explicit AudinState(MicUplink::SessionLease session) : session(std::move(session)) {}

    const MicUplink::SessionLease session;
    std::mutex mutex;
    std::mutex packetDispatchMutex;
    uint64_t lastDispatchedCapture = 0;  // packetDispatchMutex
    AUDIO_FORMAT format {};
    uint32_t framesPerPacket = 0;
    AudinReceive receive = nullptr;
    void* userData = nullptr;
    std::shared_ptr<RdpAudin::PcmPacketAssembler> packetAssembler;
    std::shared_ptr<CaptureBinding> binding;
    uint64_t captureGeneration = 0;
    uint64_t packetGeneration = 0;
    bool ready = false;
    bool freed = false;
};

std::mutex g_devicesMutex;
std::unordered_map<IAudinDevice*, std::shared_ptr<AudinState>> g_devices;

std::shared_ptr<AudinState> acquireDevice(IAudinDevice* iface) {
    std::lock_guard<std::mutex> lock(g_devicesMutex);
    const auto it = g_devices.find(iface);
    return it == g_devices.end() ? nullptr : it->second;
}

bool samePcm(const AUDIO_FORMAT& a, const AUDIO_FORMAT& b) {
    return a.nSamplesPerSec == b.nSamplesPerSec && a.nChannels == b.nChannels &&
        a.wBitsPerSample == b.wBitsPerSample;
}

void onPcm(AudinState& state, uint64_t generation, const uint8_t* data, size_t size) {
    // Keep a partial packet borrowed by FreeRDP until receive() returns. Control
    // paths swap the assembler with the format without taking this dispatch lock.
    std::lock_guard<std::mutex> dispatchLock(state.packetDispatchMutex);
    std::shared_ptr<RdpAudin::PcmPacketAssembler> assembler;
    AUDIO_FORMAT format {};
    uint64_t packetGeneration = 0;
    {
        std::lock_guard<std::mutex> lock(state.mutex);
        if (!state.ready || state.captureGeneration != generation) return;
        assembler = state.packetAssembler;
        format = state.format;
        packetGeneration = state.packetGeneration;
    }
    if (!assembler) return;
    if (state.lastDispatchedCapture != generation) {
        state.lastDispatchedCapture = generation;
        assembler->reset();
    }
    if (!MicUplink::CanSend(state.session)) {
        assembler->reset();
        return;
    }

    while (const uint8_t* packet = assembler->next(data, size)) {
        if (!MicUplink::CanSend(state.session)) {
            assembler->reset();
            return;
        }
        AudinReceive receive = nullptr;
        void* userData = nullptr;
        {
            std::lock_guard<std::mutex> lock(state.mutex);
            if (!state.ready || state.captureGeneration != generation ||
                state.packetGeneration != packetGeneration) return;
            receive = state.receive;
            userData = state.userData;
        }
        const UINT rc = receive(&format, packet, assembler->packetBytes(), userData);
        if (rc != CHANNEL_RC_OK) {
            static std::atomic<uint32_t> failures {0};
            const uint32_t n = failures.fetch_add(1, std::memory_order_relaxed) + 1;
            if (n <= 5 || n % 200 == 0) {
                OH_LOG_WARN(LOG_APP, "[RDP] audin send failed rc=%{public}u (#%{public}u)", rc, n);
            }
            // Drop the unsent whole packets but keep the trailing fragment.
            while (assembler->next(data, size) != nullptr) {}
            return;
        }
    }
}

void closeBinding(AudinState& state, const std::shared_ptr<CaptureBinding>& binding) {
    if (!binding) return;
    std::call_once(binding->closed, [&] {
        MicUplink::Detach(binding->sessionId, binding->stream.get());
        binding->stream->Close();
    });
    // Keep a borrowed binding visible until its drain completes, so a
    // concurrent channel Close or Free can also wait for the same drain.
    std::lock_guard<std::mutex> lock(state.mutex);
    if (state.binding == binding) state.binding.reset();
}

void closeDevice(AudinState& state, bool freeDevice) {
    std::shared_ptr<CaptureBinding> binding;
    {
        std::lock_guard<std::mutex> lock(state.mutex);
        state.freed = state.freed || freeDevice;
        ++state.captureGeneration;
        ++state.packetGeneration;
        state.ready = false;
        state.receive = nullptr;
        state.userData = nullptr;
        binding = state.binding;
    }
    closeBinding(state, binding);
}

UINT startCapture(const std::shared_ptr<AudinState>& state, uint64_t generation,
                  const std::shared_ptr<CaptureBinding>& previous) {
    closeBinding(*state, previous);
    AUDIO_FORMAT format {};
    const auto& session = state->session;
    const auto current = [&] {
        return !state->freed && state->captureGeneration == generation && state->receive;
    };
    {
        std::lock_guard<std::mutex> lock(state->mutex);
        if (!current()) return ERROR_CANCELLED;
        if (session.access && session.access->load(std::memory_order_acquire) == MicUplink::SessionAccess::Revoked) {
            state->receive = nullptr;
            state->userData = nullptr;
            return ERROR_CANCELLED;
        }
        format = state->format;
    }

    std::shared_ptr<CaptureBinding> binding;
    try {
        auto stream = MicCaptureStream::Create(format.nSamplesPerSec, format.nChannels,
            [weak = std::weak_ptr<AudinState>(state), generation](const uint8_t* data, size_t size) {
                if (const auto owner = weak.lock()) onPcm(*owner, generation, data, size);
            });
        if (stream) binding = std::make_shared<CaptureBinding>(session.sessionId, std::move(stream));
    } catch (const std::bad_alloc&) {
        // Handle exhausted storage like a refused capturer creation.
    }
    if (!binding) {
        MicUplink::NoteOpenFailed(session, [&] {
            std::lock_guard<std::mutex> lock(state->mutex);
            return current();
        });
        std::lock_guard<std::mutex> lock(state->mutex);
        if (!current()) return ERROR_CANCELLED;
        state->receive = nullptr;
        state->userData = nullptr;
        OH_LOG_ERROR(LOG_APP, "[RDP] audin open failed: microphone unavailable");
        return ERROR_INTERNAL_ERROR;
    }

    bool installed = false;
    {
        std::lock_guard<std::mutex> lock(state->mutex);
        if (current()) {
            state->binding = binding;
            installed = true;
        }
    }
    if (!installed) {
        closeBinding(*state, binding);
        return ERROR_CANCELLED;
    }

    // An unknown session stays idle. A current but refused start still
    // leaves the channel open so the existing mute control can retry it.
    auto started = MicUplink::GuardedStart::Open;
    if (session.sessionId) {
        try {
            started = MicUplink::AttachAndStart(session, binding->stream, [&] {
                std::lock_guard<std::mutex> lock(state->mutex);
                return current() && state->binding == binding;
            });
        } catch (const std::bad_alloc&) {
            started = MicUplink::GuardedStart::Revoked;
        }
    }
    uint32_t framesPerPacket = 0;
    {
        std::lock_guard<std::mutex> lock(state->mutex);
        installed = current() && state->binding == binding;
        if (installed && started != MicUplink::GuardedStart::Revoked) {
            state->ready = session.sessionId != 0;
            framesPerPacket = state->framesPerPacket;
        } else if (installed) {
            state->receive = nullptr;
            state->userData = nullptr;
        }
    }
    if (!installed || started == MicUplink::GuardedStart::Revoked) {
        closeBinding(*state, binding);
        return ERROR_CANCELLED;
    }
    OH_LOG_INFO(LOG_APP,
                "[RDP] audin open session=%{public}llu rate=%{public}u channels=%{public}u frames=%{public}u "
                "started=%{public}d muted=%{public}d",
                static_cast<unsigned long long>(session.sessionId), format.nSamplesPerSec, format.nChannels,
                framesPerPacket, session.sessionId && started == MicUplink::GuardedStart::Open,
                MicUplink::IsMuted(session.sessionId));
    return CHANNEL_RC_OK;
}

UINT audinOpen(IAudinDevice* iface, AudinReceive receive, void* userData) {
    const auto state = acquireDevice(iface);
    if (!state || !receive) return ERROR_INVALID_PARAMETER;

    std::shared_ptr<CaptureBinding> previous;
    uint64_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(state->mutex);
        if (state->freed) return ERROR_CANCELLED;
        generation = ++state->captureGeneration;
        ++state->packetGeneration;
        state->ready = false;
        state->receive = receive;
        state->userData = userData;
        previous = state->binding;
    }
    return startCapture(state, generation, previous);
}

BOOL audinFormatSupported(IAudinDevice* /*iface*/, const AUDIO_FORMAT* format) {
    return RdpAudin::FormatSupported(format) ? TRUE : FALSE;
}

UINT audinSetFormat(IAudinDevice* iface, const AUDIO_FORMAT* format, UINT32 framesPerPacket) {
    const auto state = acquireDevice(iface);
    if (!state || !RdpAudin::FormatSupported(format)) return ERROR_INVALID_PARAMETER;

    // Bound a packet advertised by the peer before allocating the one-packet
    // workspace. Standard short packets and the default 20 ms are unchanged.
    constexpr uint32_t kMaxPacketSeconds = 2;
    if (framesPerPacket > format->nSamplesPerSec * kMaxPacketSeconds) return ERROR_INVALID_PARAMETER;
    const size_t packetBytes = RdpAudin::PacketBytes(*format, framesPerPacket);

    std::shared_ptr<CaptureBinding> previous;
    uint64_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(state->mutex);
        if (state->freed) return ERROR_CANCELLED;
        const bool changedPcm = !samePcm(state->format, *format);
        if (!changedPcm && state->framesPerPacket == framesPerPacket) return CHANNEL_RC_OK;

        try {
            state->packetAssembler = std::make_shared<RdpAudin::PcmPacketAssembler>(packetBytes);
        } catch (const std::bad_alloc&) {
            return CHANNEL_RC_NO_MEMORY;
        }
        state->format = *format;
        state->format.cbSize = 0;
        state->format.data = nullptr;
        state->format.nBlockAlign = static_cast<UINT16>(format->nChannels * (format->wBitsPerSample / 8));
        state->format.nAvgBytesPerSec = format->nSamplesPerSec * state->format.nBlockAlign;
        state->framesPerPacket = framesPerPacket;
        ++state->packetGeneration;
        if (!changedPcm || !state->receive) return CHANNEL_RC_OK;

        generation = ++state->captureGeneration;
        state->ready = false;
        previous = state->binding;
    }
    return startCapture(state, generation, previous);
}

UINT audinClose(IAudinDevice* iface) {
    const auto state = acquireDevice(iface);
    if (!state) return ERROR_INVALID_PARAMETER;
    closeDevice(*state, false);
    OH_LOG_INFO(LOG_APP, "[RDP] audin close");
    return CHANNEL_RC_OK;
}

UINT audinFree(IAudinDevice* iface) {
    std::shared_ptr<AudinState> state;
    {
        std::lock_guard<std::mutex> lock(g_devicesMutex);
        const auto it = g_devices.find(iface);
        if (it == g_devices.end()) return ERROR_INVALID_PARAMETER;
        state = std::move(it->second);
        g_devices.erase(it);
    }
    closeDevice(*state, true);
    delete iface;
    return CHANNEL_RC_OK;
}

} // namespace

extern "C" UINT VCAPITYPE RdpAudinOhosEntry(PFREERDP_AUDIN_DEVICE_ENTRY_POINTS entryPoints) {
    if (entryPoints == nullptr || entryPoints->pRegisterAudinDevice == nullptr || entryPoints->plugin == nullptr) {
        return ERROR_INVALID_PARAMETER;
    }
    IAudinDevice* device = nullptr;
    try {
        auto port = std::make_unique<IAudinDevice>();
        port->Open = audinOpen;
        port->FormatSupported = audinFormatSupported;
        port->SetFormat = audinSetFormat;
        port->Close = audinClose;
        port->Free = audinFree;
        // This addin is created with a registered RDP context. Reopening
        // the same device after Close does not reacquire a forgotten session.
        const auto resolver = RdpAudin::g_resolver.load(std::memory_order_acquire);
        const auto identity = resolver ? resolver(entryPoints->rdpcontext) : RdpAudin::SessionIdentity {};
        const auto session = MicUplink::FindRdpSession(identity.sessionId, identity.connectionGeneration);
        if (!session.access) return ERROR_ACCESS_DENIED;
        auto state = std::make_shared<AudinState>(session);
        {
            std::lock_guard<std::mutex> lock(g_devicesMutex);
            g_devices.emplace(port.get(), std::move(state));
        }
        device = port.release();
    } catch (const std::bad_alloc&) {
        return CHANNEL_RC_NO_MEMORY;
    }
    const UINT rc = entryPoints->pRegisterAudinDevice(entryPoints->plugin, device);
    if (rc != CHANNEL_RC_OK) {
        (void)audinFree(device);
        OH_LOG_ERROR(LOG_APP, "[RDP] audin device registration failed rc=%{public}u", rc);
        return rc;
    }
    OH_LOG_INFO(LOG_APP, "[RDP] audin ohos backend registered");
    return CHANNEL_RC_OK;
}
