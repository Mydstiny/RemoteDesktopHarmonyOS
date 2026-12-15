#include "moonlight/media/MoonlightProductSessionMediaPort.h"

#include "moonlight/media/MoonlightProductMediaPort.h"
#include "moonlight/media/MoonlightVideoCodecSupport.h"
#include "render/gl_renderer.h"
#include "render/hw_decoder.h"
#include "render/shared_session_context.h"

#include <algorithm>
#include <condition_variable>
#include <limits>
#include <mutex>
#include <optional>
#include <utility>

namespace remotedesk::moonlight {
namespace {

Render::DecoderSessionIdentity sinkOwner(const MoonlightSessionKey& key) noexcept {
    return {key.sessionId, key.generation, key.ownerToken};
}

class PresentationDecoder final {
public:
    bool acquire(const MoonlightSessionKey& key) noexcept {
        std::lock_guard<std::mutex> lock(mutex_);
        if (owner_.valid() && owner_ != key) {
            return false;
        }
        owner_ = key;
        return true;
    }

    void release(const MoonlightSessionKey& key) noexcept {
        std::lock_guard<std::mutex> lock(mutex_);
        if (owner_ == key) {
            owner_ = {};
        }
    }

private:
    std::mutex mutex_;
    MoonlightSessionKey owner_ {};
};

PresentationDecoder& presentationDecoder() noexcept {
    static PresentationDecoder decoder;
    return decoder;
}

MoonlightVideoSubmitResult staleVideoResult() noexcept {
    MoonlightVideoSubmitResult result;
    result.status = MoonlightVideoSubmitStatus::Stale;
    return result;
}

} // namespace

struct MoonlightProductSessionMediaPort::Impl final {
    Impl(std::int64_t renderer, std::int32_t exactWidth,
         std::int32_t exactHeight, MoonlightStreamCodec videoCodec,
         bool playAudio, bool desktopSurface, bool workspaceWithoutSurface) noexcept
        : rendererHandle(renderer), width(exactWidth), height(exactHeight),
          codec(videoCodec), audioPlaybackEnabled(playAudio),
          desktopSurfaceCompatibility(desktopSurface), detachedStart(workspaceWithoutSurface),
          audioPaused(workspaceWithoutSurface) {}

    const std::int64_t rendererHandle;
    const std::int32_t width;
    const std::int32_t height;
    const MoonlightStreamCodec codec;
    const bool audioPlaybackEnabled;
    const bool desktopSurfaceCompatibility;
    const bool detachedStart;
    // Serializes the complete activate/create/publish transaction with release.
    // The state mutex alone cannot cover platform calls, but allowing two binds
    // to pass its initial empty-state check would publish competing sink owners.
    std::mutex bindLane;
    std::condition_variable retirementDone;
    bool retiringPresentation = false;  // bindLane
    std::uint64_t presentationClaimGeneration = 0;  // bindLane
    bool presentationClaimed = false;  // bindLane
    mutable std::mutex mutex;
    MoonlightSessionKey key {};
    bool ownerActive = false;
    bool presentationAttached = false;
    bool detachedMediaQuiescent = false;
    bool discardAudioConfigured = false;
    bool discardAudioStarted = false;
    bool networkVideoStarted = false;
    bool networkAudioStarted = false;
    bool audioPaused;
    std::optional<MoonlightCommonCVideoSelection> detachedVideo;
    std::optional<MoonlightCommonCAudioSelection> detachedAudio;
    std::shared_ptr<MoonlightProductMediaPort> delegate;

    std::shared_ptr<MoonlightProductMediaPort> createDelegate(
        const MoonlightSessionKey& key, std::int64_t renderer) noexcept;
};

MoonlightProductSessionMediaPort::MoonlightProductSessionMediaPort(
    std::unique_ptr<Impl> impl) noexcept : impl_(std::move(impl)) {}

MoonlightProductSessionMediaPort::~MoonlightProductSessionMediaPort() {
    if (impl_ == nullptr) {
        return;
    }
    MoonlightSessionKey key;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        key = impl_->key;
    }
    releaseSession(key);
}

std::shared_ptr<MoonlightProductSessionMediaPort>
MoonlightProductSessionMediaPort::create(
    std::int64_t rendererHandle, std::int32_t width,
    std::int32_t height, MoonlightStreamCodec codec,
    bool audioPlaybackEnabled,
    bool desktopSurfaceCompatibility, bool workspaceWithoutSurface) noexcept {
    if ((workspaceWithoutSurface ? rendererHandle != 0 : rendererHandle <= 0) || width <= 0 || height <= 0 ||
        !moonlightHardwareVideoProfileSupported(
            moonlightHardwareVideoProfile(codec))) {
        return nullptr;
    }
    try {
        return std::shared_ptr<MoonlightProductSessionMediaPort>(
            new MoonlightProductSessionMediaPort(
                std::make_unique<Impl>(rendererHandle, width, height, codec,
                                       audioPlaybackEnabled,
                                       desktopSurfaceCompatibility,
                                       workspaceWithoutSurface)));
    } catch (...) {
        return nullptr;
    }
}

bool MoonlightProductSessionMediaPort::bindSession(
    const MoonlightSessionKey& key) noexcept {
    if (impl_ == nullptr || !key.valid()) {
        return false;
    }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->key == key && impl_->ownerActive) {
            return true;
        }
        if (impl_->ownerActive || impl_->delegate != nullptr || impl_->key.valid()) {
            return false;
        }
    }
    const auto owner = sinkOwner(key);
    if (!Render::ActivateSharedSessionSinks(owner, !impl_->detachedStart, !impl_->detachedStart)) {
        return false;
    }
    const auto presentationMode =
        Render::NativeImageModeForDesktopSurface(impl_->desktopSurfaceCompatibility);
    if (!DecoderNapi::SetActiveNativeImagePresentationMode(owner, presentationMode)) {
        (void)Render::DeactivateSharedSessionSinks(owner);
        return false;
    }
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    if (!impl_->detachedStart) {
        if (!presentationDecoder().acquire(key)) {
            (void)Render::DeactivateSharedSessionSinks(owner);
            return false;
        }
        delegate = impl_->createDelegate(key, impl_->rendererHandle);
        if (delegate == nullptr) {
            presentationDecoder().release(key);
            (void)Render::DeactivateSharedSessionSinks(owner);
            return false;
        }
    }
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->key = key;
    impl_->ownerActive = true;
    impl_->presentationClaimGeneration = 0;
    impl_->presentationClaimed = false;
    impl_->presentationAttached = delegate != nullptr;
    impl_->delegate = std::move(delegate);
    return true;
}

std::shared_ptr<MoonlightProductMediaPort> MoonlightProductSessionMediaPort::Impl::createDelegate(
    const MoonlightSessionKey& key, std::int64_t rendererHandle) noexcept {
    const auto owner = sinkOwner(key);
    const auto created = DecoderNapi::CreateOwnedHardwareDecoder(
        width, height,
        static_cast<int>(moonlightHardwareCodecType(codec)),
        rendererHandle, owner,
        desktopSurfaceCompatibility);
    if (!created.ok) {
        return nullptr;
    }
    MoonlightVideoDecoderBinding binding;
    binding.key = key;
    binding.profile = moonlightHardwareVideoProfile(codec);
    binding.width = width;
    binding.height = height;
    binding.display = created.display;
    binding.decoderHandle = created.decoderHandle;
    binding.rendererHandle = rendererHandle;
    binding.decoderGeneration = created.decoderGeneration;
    binding.displayGeneration = created.displayGeneration;
    binding.rendererGeneration = created.rendererGeneration;
    binding.ownsDecoderHandle = true;
    binding.runtimeProof = {created.decoderGeneration, true, true, true};
    auto delegate = MoonlightProductMediaPort::createProduction(key, binding);
    if (delegate == nullptr) {
        DecoderNapi::DestroyDecoderHandle(created.decoderHandle, owner);
    }
    return delegate;
}

void MoonlightProductSessionMediaPort::releaseSession(
    const MoonlightSessionKey& key) noexcept {
    if (impl_ == nullptr || !key.valid()) {
        return;
    }
    std::unique_lock<std::mutex> bind(impl_->bindLane);
    // Terminal ownership must stay alive through cleanup of its own retired media.
    impl_->retirementDone.wait(bind, [this]() { return !impl_->retiringPresentation; });
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    bool ownerActive = false;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->key != key) {
            return;
        }
        delegate = std::move(impl_->delegate);
        ownerActive = impl_->ownerActive;
        impl_->ownerActive = false;
        impl_->presentationAttached = false;
        impl_->detachedMediaQuiescent = false;
        impl_->discardAudioConfigured = false;
        impl_->discardAudioStarted = false;
        impl_->networkVideoStarted = false;
        impl_->networkAudioStarted = false;
        impl_->detachedVideo.reset();
        impl_->detachedAudio.reset();
        impl_->key = {};
    }
    delegate.reset();
    if (ownerActive) {
        (void)Render::DeactivateSharedSessionSinks(sinkOwner(key));
        presentationDecoder().release(key);
    }
}

bool MoonlightProductSessionMediaPort::firstFrameReady() const noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return false; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        delegate = impl_->delegate;
    }
    return delegate != nullptr && delegate->firstFrameReady();
}

#define MOONLIGHT_DELEGATE_BOOL(method, fallback, ...) \
    std::shared_ptr<MoonlightProductMediaPort> delegate; \
    { \
        if (impl_ == nullptr) { return fallback; } \
        std::lock_guard<std::mutex> lock(impl_->mutex); \
        delegate = impl_->delegate; \
    } \
    return delegate != nullptr ? delegate->method(__VA_ARGS__) : fallback

bool MoonlightProductSessionMediaPort::videoReady() const noexcept {
    if (impl_ == nullptr) { return false; }
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->detachedStart) {
            return impl_->ownerActive && !impl_->detachedVideo.has_value();
        }
    }
    MOONLIGHT_DELEGATE_BOOL(videoReady, false);
}

bool MoonlightProductSessionMediaPort::videoLive() const noexcept {
    if (impl_ == nullptr) { return false; }
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->detachedStart) {
            return impl_->ownerActive && impl_->networkVideoStarted;
        }
    }
    MOONLIGHT_DELEGATE_BOOL(videoLive, false);
}
bool MoonlightProductSessionMediaPort::audioReady(
    MoonlightStreamAudioLayout layout) const noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    bool playback = true;
    {
        if (impl_ == nullptr) { return false; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        delegate = impl_->delegate;
        playback = impl_->audioPlaybackEnabled;
        if (impl_->detachedStart) {
            return impl_->ownerActive && !impl_->detachedAudio.has_value() &&
                (playback ? layout == MoonlightStreamAudioLayout::Stereo :
                            layout == MoonlightStreamAudioLayout::Disabled);
        }
    }
    if (!playback) {
        return layout == MoonlightStreamAudioLayout::Disabled && delegate != nullptr;
    }
    return delegate != nullptr && delegate->audioReady(layout);
}
bool MoonlightProductSessionMediaPort::setupVideo(
    const MoonlightCommonCVideoSelection& selection) noexcept {
    if (impl_ == nullptr) { return false; }
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->detachedStart) {
            if (!impl_->ownerActive || impl_->detachedVideo.has_value() ||
                selection.profile.codec != impl_->codec || selection.width != impl_->width ||
                selection.height != impl_->height || selection.redrawRate <= 0) {
                return false;
            }
            impl_->detachedVideo = selection;
            return true;
        }
    }
    MOONLIGHT_DELEGATE_BOOL(setupVideo, false, selection);
}
#undef MOONLIGHT_DELEGATE_BOOL

bool MoonlightProductSessionMediaPort::audioLive() const noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return false; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->detachedStart) {
            return impl_->ownerActive && impl_->networkAudioStarted;
        }
        if (!impl_->audioPlaybackEnabled) {
            return impl_->ownerActive && impl_->discardAudioStarted;
        }
        delegate = impl_->delegate;
    }
    return delegate != nullptr && delegate->audioLive();
}

bool MoonlightProductSessionMediaPort::presentationAttached() const noexcept {
    if (impl_ == nullptr) { return false; }
    std::lock_guard<std::mutex> lock(impl_->mutex);
    return impl_->ownerActive && impl_->presentationAttached;
}

bool MoonlightProductSessionMediaPort::suspendSurface() noexcept {
    if (impl_ == nullptr) { return false; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    MoonlightSessionKey key;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (!impl_->ownerActive) { return false; }
        if (!impl_->presentationAttached) { return true; }
        delegate = impl_->delegate;
        key = impl_->key;
    }
    if (delegate == nullptr || !delegate->suspendVideo()) {
        return false;
    }
    const bool audioQuiescent = !impl_->audioPlaybackEnabled ||
        delegate->pauseAudio(MoonlightAudioPauseReason::Background);
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->presentationAttached = false;
        impl_->detachedMediaQuiescent = audioQuiescent;
        impl_->audioPaused = true;
    }
    presentationDecoder().release(key);
    return true;
}

bool MoonlightProductSessionMediaPort::updatePresentationClaim(
    const MoonlightSessionKey& key, std::uint64_t generation, bool claimed) noexcept {
    if (impl_ == nullptr || !key.valid() || generation == 0U) { return false; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::lock_guard<std::mutex> lock(impl_->mutex);
    if (!impl_->ownerActive || impl_->key != key) { return false; }
    if (!impl_->detachedStart) { return true; }
    const auto current = impl_->presentationClaimGeneration;
    if (!claimed) {
        if (current != generation) { return false; }
        impl_->presentationClaimed = false;
        return true;
    }
    if (generation <= current) { return generation == current && impl_->presentationClaimed; }
    if (impl_->retiringPresentation || impl_->presentationClaimed) { return false; }
    impl_->presentationClaimGeneration = generation;
    impl_->presentationClaimed = true;
    return true;
}

bool MoonlightProductSessionMediaPort::reclaimDetachedPresentation(
    const MoonlightSessionKey& key) noexcept {
    if (impl_ == nullptr || !key.valid()) { return false; }
    std::shared_ptr<MoonlightProductMediaPort> retired;
    {
        std::unique_lock<std::mutex> bind(impl_->bindLane, std::try_to_lock);
        if (!bind.owns_lock() || impl_->retiringPresentation || impl_->presentationClaimed) { return false; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        // Adopted ordinary streams lack the cold path's negotiated media facts.
        // Keep their original decoder, and keep any delegate with active readers.
        if (!impl_->detachedStart || !impl_->ownerActive || impl_->key != key ||
            impl_->presentationAttached || !impl_->detachedMediaQuiescent ||
            !impl_->networkVideoStarted || !impl_->networkAudioStarted ||
            !impl_->detachedVideo.has_value() || !impl_->detachedAudio.has_value() ||
            impl_->delegate.use_count() != 1) {
            return false;
        }
        impl_->retiringPresentation = true;
        retired = std::move(impl_->delegate);
    }
    // Standard decoder and audio destructors drain their exact old callbacks.
    // No media or slot lock is held, and no same-owner replacement can bind yet.
    retired.reset();
    {
        std::lock_guard<std::mutex> bind(impl_->bindLane);
        impl_->retiringPresentation = false;
    }
    impl_->retirementDone.notify_all();
    return true;
}

bool MoonlightProductSessionMediaPort::rebindSurface(std::int64_t rendererHandle) noexcept {
    if (impl_ == nullptr || rendererHandle <= 0) { return false; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    if (impl_->retiringPresentation) { return false; }
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    MoonlightSessionKey key;
    std::optional<MoonlightCommonCVideoSelection> video;
    std::optional<MoonlightCommonCAudioSelection> audio;
    bool pauseAudio = false;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (!impl_->ownerActive || impl_->presentationAttached) { return false; }
        delegate = impl_->delegate;
        key = impl_->key;
        if (impl_->networkVideoStarted) { video = impl_->detachedVideo; }
        if (impl_->networkAudioStarted) { audio = impl_->detachedAudio; }
        pauseAudio = impl_->audioPaused;
    }
    const auto owner = sinkOwner(key);
    if (!key.valid() || RendererNapi::GetActiveRendererHandle(owner) != rendererHandle ||
        !presentationDecoder().acquire(key)) {
        return false;
    }
    bool ready = false;
    std::int64_t newDecoderHandle = 0;
    if (delegate != nullptr) {
        const auto current = delegate->videoBindingSnapshot();
        const auto rendererGeneration =
            RendererNapi::GetActiveRendererGeneration(rendererHandle, owner);
        if (current.key == key && current.runtimeProof.valid() &&
            current.runtimeProof.generation < std::numeric_limits<std::uint64_t>::max() &&
            rendererGeneration > current.rendererGeneration) {
            auto next = current;
            next.rendererHandle = rendererHandle;
            next.rendererGeneration = rendererGeneration;
            next.runtimeProof.generation = std::max(
                current.runtimeProof.generation + 1U, rendererGeneration);
            ready = delegate->rebindVideo(next);
            if (!ready && current.ownsDecoderHandle) {
                // The retained decoder can fail to rebind after its surface was destroyed.
                // Keep the transport and audio while a fresh exact-owner decoder is tried.
                const auto recreated = DecoderNapi::CreateOwnedHardwareDecoder(
                    current.width, current.height, static_cast<int>(moonlightHardwareCodecType(current.profile.codec)),
                    rendererHandle, owner, impl_->desktopSurfaceCompatibility);
                if (recreated.ok) {
                    newDecoderHandle = recreated.decoderHandle;
                    next.decoderHandle = recreated.decoderHandle;
                    next.decoderGeneration = recreated.decoderGeneration;
                    next.displayGeneration = recreated.displayGeneration;
                    next.display = recreated.display;
                    next.rendererGeneration = recreated.rendererGeneration;
                    next.runtimeProof.generation = std::max(next.runtimeProof.generation, recreated.decoderGeneration);
                    if (moonlightValidSurfaceDecoderRebind(current, next) &&
                        DecoderNapi::DetachVideoPipeline(next.decoderHandle, owner)) {
                        ready = delegate->rebindVideo(next);
                    }
                }
            }
        }
    } else if (video.has_value() && audio.has_value()) {
        delegate = impl_->createDelegate(key, rendererHandle);
        if (delegate != nullptr) { newDecoderHandle = delegate->videoBindingSnapshot().decoderHandle; }
        if (delegate != nullptr && delegate->setupVideo(*video)) {
            delegate->startVideo();
            if (impl_->audioPlaybackEnabled && delegate->setupAudio(*audio)) {
                delegate->startAudio();
                ready = delegate->audioLive() &&
                    (!pauseAudio || delegate->pauseAudio(MoonlightAudioPauseReason::Background));
            } else {
                ready = !impl_->audioPlaybackEnabled;
            }
            ready = ready && delegate->videoLive();
        }
    }
    if (!ready) {
        delegate.reset();
        // If setup rejected before the sink took ownership, its destructor may
        // have no handle to retire. Exact destruction is idempotent either way.
        if (newDecoderHandle > 0) { DecoderNapi::DestroyDecoderHandle(newDecoderHandle, owner); }
        presentationDecoder().release(key);
        return false;
    }
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->delegate = std::move(delegate);
        impl_->presentationAttached = true;
        impl_->detachedMediaQuiescent = false;
    }
    return true;
}

bool MoonlightProductSessionMediaPort::pauseAudio() noexcept {
    if (impl_ == nullptr) { return false; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (!impl_->ownerActive) { return false; }
        impl_->audioPaused = true;
        if (!impl_->audioPlaybackEnabled || !impl_->presentationAttached) { return true; }
        delegate = impl_->delegate;
    }
    return delegate != nullptr && delegate->pauseAudio(MoonlightAudioPauseReason::Background);
}

bool MoonlightProductSessionMediaPort::resumeAudio() noexcept {
    if (impl_ == nullptr) { return false; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (!impl_->ownerActive) { return false; }
        if (!impl_->audioPlaybackEnabled) { return true; }
        if (!impl_->presentationAttached) { return false; }
        delegate = impl_->delegate;
    }
    const bool resumed = delegate != nullptr && delegate->resumeAudio();
    if (resumed) {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->audioPaused = false;
    }
    return resumed;
}

MoonlightProductMediaDiagnostics
MoonlightProductSessionMediaPort::diagnostics() const noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return {}; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        delegate = impl_->delegate;
    }
    return delegate == nullptr ? MoonlightProductMediaDiagnostics {}
                               : delegate->diagnostics();
}

bool MoonlightProductSessionMediaPort::setupAudio(
    const MoonlightCommonCAudioSelection& selection) noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return false; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->detachedStart) {
            if (!impl_->ownerActive || impl_->detachedAudio.has_value() ||
                selection.layout != (impl_->audioPlaybackEnabled ? MoonlightStreamAudioLayout::Stereo :
                                                                  MoonlightStreamAudioLayout::Disabled)) {
                return false;
            }
            impl_->detachedAudio = selection;
            return true;
        }
        if (!impl_->audioPlaybackEnabled) {
            if (!impl_->ownerActive || impl_->delegate == nullptr ||
                selection.layout != MoonlightStreamAudioLayout::Disabled ||
                impl_->discardAudioConfigured || impl_->discardAudioStarted) {
                return false;
            }
            impl_->discardAudioConfigured = true;
            return true;
        }
        delegate = impl_->delegate;
    }
    return delegate != nullptr && delegate->setupAudio(selection);
}

#define MOONLIGHT_DELEGATE_VOID(method, ...) \
    std::shared_ptr<MoonlightProductMediaPort> delegate; \
    { \
        if (impl_ == nullptr) { return; } \
        std::lock_guard<std::mutex> lock(impl_->mutex); \
        delegate = impl_->delegate; \
    } \
    if (delegate != nullptr) { delegate->method(__VA_ARGS__); }

void MoonlightProductSessionMediaPort::startVideo() noexcept {
    if (impl_ == nullptr) { return; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->networkVideoStarted = impl_->detachedVideo.has_value();
    }
    MOONLIGHT_DELEGATE_VOID(startVideo);
}

void MoonlightProductSessionMediaPort::stopVideo() noexcept {
    if (impl_ == nullptr) { return; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->networkVideoStarted = false;
    }
    MOONLIGHT_DELEGATE_VOID(stopVideo);
}

void MoonlightProductSessionMediaPort::cleanupVideo() noexcept {
    if (impl_ == nullptr) { return; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->networkVideoStarted = false;
        impl_->detachedVideo.reset();
    }
    MOONLIGHT_DELEGATE_VOID(cleanupVideo);
}
#undef MOONLIGHT_DELEGATE_VOID

void MoonlightProductSessionMediaPort::startAudio() noexcept {
    if (impl_ == nullptr) { return; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->detachedStart) {
            impl_->networkAudioStarted = impl_->ownerActive && impl_->detachedAudio.has_value();
            return;
        }
        if (!impl_->audioPlaybackEnabled) {
            if (impl_->ownerActive && impl_->discardAudioConfigured) {
                impl_->discardAudioStarted = true;
            }
            return;
        }
        delegate = impl_->delegate;
    }
    if (delegate != nullptr) { delegate->startAudio(); }
}

void MoonlightProductSessionMediaPort::stopAudio() noexcept {
    if (impl_ == nullptr) { return; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->networkAudioStarted = false;
        if (!impl_->audioPlaybackEnabled) {
            impl_->discardAudioStarted = false;
            return;
        }
        delegate = impl_->delegate;
    }
    if (delegate != nullptr) { delegate->stopAudio(); }
}

void MoonlightProductSessionMediaPort::cleanupAudio() noexcept {
    if (impl_ == nullptr) { return; }
    std::lock_guard<std::mutex> bind(impl_->bindLane);
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        std::lock_guard<std::mutex> lock(impl_->mutex);
        impl_->networkAudioStarted = false;
        impl_->detachedAudio.reset();
        if (!impl_->audioPlaybackEnabled) {
            impl_->discardAudioStarted = false;
            impl_->discardAudioConfigured = false;
            return;
        }
        delegate = impl_->delegate;
    }
    if (delegate != nullptr) { delegate->cleanupAudio(); }
}

void MoonlightProductSessionMediaPort::submitAudioPayload(
    const std::uint8_t* bytes, std::size_t byteCount) noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return; }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (!impl_->audioPlaybackEnabled || !impl_->presentationAttached || impl_->audioPaused) { return; }
        delegate = impl_->delegate;
    }
    if (delegate != nullptr) { delegate->submitAudioPayload(bytes, byteCount); }
}

MoonlightVideoSubmitResult MoonlightProductSessionMediaPort::submitVideoPayload(
    const MoonlightVideoDecodeUnitView& decodeUnit) noexcept {
    std::shared_ptr<MoonlightProductMediaPort> delegate;
    {
        if (impl_ == nullptr) { return staleVideoResult(); }
        std::lock_guard<std::mutex> lock(impl_->mutex);
        if (impl_->ownerActive && decodeUnit.key == impl_->key &&
            !impl_->presentationAttached) {
            MoonlightVideoSubmitResult result;
            result.status = MoonlightVideoSubmitStatus::NoSurface;
            result.dropReason = MoonlightVideoDropReason::NoSurface;
            return result;
        }
        delegate = impl_->delegate;
    }
    return delegate == nullptr ? staleVideoResult()
                               : delegate->submitVideoPayload(decodeUnit);
}

} // namespace remotedesk::moonlight
