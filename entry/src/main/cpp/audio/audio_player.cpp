/**
 * audio_player.cpp — OHAudio 音频播放器 (R5: 真实实现)
 */

#include "audio_player.h"
#include "audio_activity_state.h"
#include "audio_queue_policy.h"
#include "render/opaque_handle_registry.h"
#include <napi/native_api.h>
#include <hilog/log.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <limits>
#include <memory>
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostreambuilder.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0010
#define LOG_TAG "AUDIO_PLAYER"

// One slot per live picture session (several may be live: Pad split screen, PC windows): its lazily created player
// and its own activity/mute state. Guarded by g_activeAudioMutex; the activity state itself is atomic.
struct ActiveAudioSlot {
    Render::DecoderSessionIdentity owner;
    std::shared_ptr<AudioPlayer> player;
    int64_t handle = 0;
    std::shared_ptr<AudioActivityState> activity = std::make_shared<AudioActivityState>();
    bool focusRequired = false;
};
static std::mutex g_activeAudioMutex;
static std::vector<ActiveAudioSlot> g_activeAudio;
// Only the selected workspace session plays. Ordinary sessions retain their fallback when one is not selected.
static std::atomic<uint64_t> g_audioFocusSessionId {0};
static OpaqueHandleRegistry<AudioPlayer> g_audioRegistry;

static ActiveAudioSlot* AudioSlotLocked(const Render::DecoderSessionIdentity& owner) {
    if (!owner.valid()) {
        return nullptr;
    }
    for (ActiveAudioSlot& slot : g_activeAudio) {
        if (slot.owner == owner) {
            return &slot;
        }
    }
    return nullptr;
}

// Sessions muted before their slot exists (a page sends the host's saved mute as soon as it knows the session).
static constexpr size_t kMaxPendingMutedSessions = 16;
static std::vector<uint64_t> g_pendingMutedSessions;

static bool ErasePendingMuteLocked(uint64_t sessionId) {
    const auto it = std::find(g_pendingMutedSessions.begin(), g_pendingMutedSessions.end(), sessionId);
    if (it == g_pendingMutedSessions.end()) {
        return false;
    }
    g_pendingMutedSessions.erase(it);
    return true;
}

static ActiveAudioSlot* SoleAudioSlotLocked() {
    return g_activeAudio.size() == 1 ? &g_activeAudio.front() : nullptr;
}

static std::shared_ptr<AudioActivityState> AudioActivityFor(const Render::DecoderSessionIdentity& owner) {
    std::lock_guard<std::mutex> lock(g_activeAudioMutex);
    ActiveAudioSlot* slot = AudioSlotLocked(owner);
    return slot != nullptr ? slot->activity : nullptr;
}

// Another live session holding the audio focus silences this one (its PCM is dropped, not queued).
static bool AudioFocusAllows(const Render::DecoderSessionIdentity& owner) {
    const uint64_t focus = g_audioFocusSessionId.load(std::memory_order_acquire);
    std::lock_guard<std::mutex> lock(g_activeAudioMutex);
    const ActiveAudioSlot* ownSlot = AudioSlotLocked(owner);
    if (ownSlot == nullptr) { return false; }
    const bool anotherLiveSelection = focus != 0 && std::any_of(
        g_activeAudio.begin(), g_activeAudio.end(),
        [focus](const ActiveAudioSlot& slot) { return slot.owner.sessionId == focus; });
    return AudioFocusAllowsPlayback(focus == owner.sessionId, ownSlot->focusRequired, anotherLiveSelection);
}

// Entry points that carry only a player handle act for the session that handle is bound to.
static Render::DecoderSessionIdentity OwnerForAudioHandle(int64_t handle) {
    if (handle > 0) {
        const auto metadata = g_audioRegistry.snapshot(handle);
        if (metadata.found && metadata.boundOwner.valid()) {
            return metadata.boundOwner;
        }
    }
    return Render::SharedSessionSinkOwnerLease().snapshot();
}

struct AudioPlayerRegistration {
    std::shared_ptr<AudioPlayer> player;
    int64_t handle = 0;
};

static void ReleaseRendererResources(OH_AudioRenderer* renderer,
                                     OH_AudioStreamBuilder* builder);

static void RetireAudioCallbackContext(
    std::shared_ptr<Render::CallbackAdmissionContext> context,
    OH_AudioRenderer* renderer,
    OH_AudioStreamBuilder* builder,
    bool testResourceLive,
    std::shared_ptr<std::atomic<int>> testDestroyCount) {
    auto cleanup = [renderer, builder, testResourceLive,
                    testDestroyCount = std::move(testDestroyCount)]() {
        ReleaseRendererResources(renderer, builder);
        if (testResourceLive && testDestroyCount) {
            testDestroyCount->fetch_add(1, std::memory_order_release);
        }
    };
    if (!context) {
        cleanup();
        return;
    }
    const bool drained = context->closeAndWait();
    const bool cleanupCompleted = context->deferCleanupAfterDrain(std::move(cleanup));
    if (!drained && cleanupCompleted) {
        OH_LOG_WARN(LOG_APP,
                    "[Audio] callback admission timed out before deferred renderer cleanup");
    }
}

static uint64_t AudioNowMs() {
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

static void ReleaseRendererResources(OH_AudioRenderer* renderer,
                                     OH_AudioStreamBuilder* builder) {
    if (renderer) {
        (void)OH_AudioRenderer_Stop(renderer);
        (void)OH_AudioRenderer_Flush(renderer);
        (void)OH_AudioRenderer_Release(renderer);
    }
    if (builder) {
        (void)OH_AudioStreamBuilder_Destroy(builder);
    }
}

static AudioPlayerRegistration CreateAudioPlayer(
    int sampleRate, int channels, const Render::DecoderSessionIdentity& owner,
    AudioLatencyProfile profile = AudioLatencyProfile::Buffered) {
    const int safeRate = sampleRate > 0 ? sampleRate : 48000;
    const int safeChannels = channels > 0 ? channels : 2;
    auto player = std::shared_ptr<AudioPlayer>(new AudioPlayer(owner, AudioActivityFor(owner)));
    const int64_t handle = g_audioRegistry.registerObject(player, owner);
    if (handle <= 0 || !player->BindCallbackHandle(handle)) {
        if (handle > 0) {
            g_audioRegistry.destroy(handle, owner);
        }
        player->Destroy();
        return {};
    }
    int ret = player->Init(safeRate, safeChannels, profile);
    if (ret != 0) {
        OH_LOG_ERROR(LOG_APP,
            "[Audio] lazy init failed ret=%{public}d rate=%{public}d channels=%{public}d",
            ret,
            safeRate,
            safeChannels);
        player->BeginCallbackTeardown();
        const std::shared_ptr<AudioPlayer> discarded = g_audioRegistry.destroy(handle, owner);
        if (discarded) {
            discarded->Destroy();
        }
        return {};
    }
    OH_LOG_INFO(LOG_APP,
        "[Audio] lazy active player ready rate=%{public}d channels=%{public}d",
        safeRate,
        safeChannels);
    return AudioPlayerRegistration {std::move(player), handle};
}

// ============================================================
// AudioPlayer 实现 (OHAudio)
// ============================================================

AudioPlayer::AudioPlayer(Render::DecoderSessionIdentity owner,
                         std::shared_ptr<AudioActivityState> activity)
    : renderer_(nullptr), builder_(nullptr),
      sampleRate_(48000), channels_(2),
      owner_(owner), activity_(std::move(activity)),
      state_(AudioPlayerState::IDLE) {
    callbackContext_ = std::make_shared<Render::CallbackAdmissionContext>(owner_);
    writeCallbackGate_.Set([this](void* audioData, int32_t audioDataSize) {
        FillAudioBuffer(audioData, audioDataSize);
    });
}

AudioPlayer::~AudioPlayer() {
    Destroy();
}

int AudioPlayer::Init(int sampleRate, int channels, AudioLatencyProfile profile) {
    OH_LOG_INFO(LOG_APP, "[Audio] Init: %{public}dHz %{public}dch", sampleRate, channels);
    // Keep shared-owned instances alive while a bounded Destroy handoff is
    // waiting for this Init thread. The local also covers the narrow window
    // between beginInit() and publishing the member hold.
    std::shared_ptr<AudioPlayer> initKeepAlive;
    try {
        initKeepAlive = shared_from_this();
    } catch (const std::bad_weak_ptr&) {
        // Stack-owned tests have no shared owner; they must not be destroyed
        // concurrently with Init. Production registry objects are shared-owned.
    }
    const auto initToken = platformLifecycle_.beginInit();
    if (!initToken.valid) {
        OH_LOG_WARN(LOG_APP, "[Audio] Init rejected by lifecycle state");
        return -4;
    }
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        initLifetimeHold_ = initKeepAlive;
    }
    const auto releaseInitHold = [this]() { ReleaseInitLifetimeHold(); };
    const int safeRate = sampleRate > 0 ? sampleRate : 48000;
    const int safeChannels = channels > 0 ? channels : 2;
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        sampleRate_ = safeRate;
        channels_ = safeChannels;
    }
    bool queueReady = false;
    {
        std::lock_guard<std::mutex> lock(bufferMutex_);
        const size_t capacity = AudioQueueCapacityBytes(profile, safeRate, safeChannels);
        queueReady = capacity <= static_cast<size_t>(std::numeric_limits<int>::max()) &&
            pcmBuffer_.Reset(capacity);
        latencyProfile_ = profile;
        queueConfig_ = AudioQueuePolicyFor(profile, safeRate, safeChannels, 0);
        prebuffering_ = true;
    }

    // Init owns these locals until the lifecycle coordinator accepts publish.
    OH_AudioStreamBuilder* builder = nullptr;
    OH_AudioRenderer* renderer = nullptr;
    OH_AudioStream_Result ret = queueReady ? OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_RENDERER)
        : AUDIOSTREAM_ERROR_SYSTEM;
    if (ret != AUDIOSTREAM_SUCCESS || !builder) {
        OH_LOG_ERROR(LOG_APP, "[Audio] Builder or PCM queue create failed: %{public}d", ret);
        ReleaseRendererResources(renderer, builder);
        const auto completion = platformLifecycle_.completeInit(initToken, false);
        if (completion == Render::PlatformLifecycle::InitCompletion::DestroyDeferredToInitOwner) {
            CompleteDeferredDestroyOnInitOwner();
        } else if (completion == Render::PlatformLifecycle::InitCompletion::Failed) {
            std::lock_guard<std::mutex> lock(lifecycleMutex_);
            state_ = AudioPlayerState::ERROR;
        }
        releaseInitHold();
        return -1;
    }

    // Buffered sessions use the platform's normal latency. Only Interactive
    // asks for FAST, and it can still fall back to the normal renderer.
    OH_AudioStreamBuilder_SetSamplingRate(builder, safeRate);
    OH_AudioStreamBuilder_SetChannelCount(builder, safeChannels);
    OH_AudioStreamBuilder_SetSampleFormat(builder, AUDIOSTREAM_SAMPLE_S16LE);
    OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW);
    const bool interactive = profile == AudioLatencyProfile::Interactive;
    const bool fast = interactive &&
        OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_FAST) == AUDIOSTREAM_SUCCESS;
    if (!fast) {
        OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_NORMAL);
    }
    if (interactive) {
        // Pull 10 ms at a time instead of the platform's ~90 ms so a short queue keeps the sound near the picture.
        const OH_AudioStream_Result frameResult = OH_AudioStreamBuilder_SetFrameSizeInCallback(
            builder, safeRate * static_cast<int>(kInteractiveAudioCallbackMs) / 1000);
        OH_LOG_INFO(LOG_APP, "[Audio] interactive profile callbackMs=%{public}u result=%{public}d",
            kInteractiveAudioCallbackMs, frameResult);
    }
    OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_MUSIC);
    OH_AudioStreamBuilder_SetRendererWriteDataCallback(
        builder, AudioPlayer::OnWriteData, callbackContext_.get());
    // Voice input or a call takes audio focus and force-pauses this stream;
    // without the interrupt callback it never learned it may resume and the
    // remote audio stayed silent until reconnect.
    const OH_AudioStream_Result interruptResult = OH_AudioStreamBuilder_SetRendererInterruptCallback(
        builder, AudioPlayer::OnInterrupt, callbackContext_.get());
    if (interruptResult != AUDIOSTREAM_SUCCESS) {
        OH_LOG_WARN(LOG_APP, "[Audio] interrupt callback unavailable: %{public}d", interruptResult);
    }

    ret = OH_AudioStreamBuilder_GenerateRenderer(builder, &renderer);
    if (fast && (ret != AUDIOSTREAM_SUCCESS || !renderer)) {
        ReleaseRendererResources(renderer, nullptr);
        renderer = nullptr;
        ret = OH_AudioStreamBuilder_SetLatencyMode(builder, AUDIOSTREAM_LATENCY_MODE_NORMAL);
        if (ret == AUDIOSTREAM_SUCCESS) {
            ret = OH_AudioStreamBuilder_GenerateRenderer(builder, &renderer);
        }
    }
    if (ret != AUDIOSTREAM_SUCCESS || !renderer) {
        OH_LOG_ERROR(LOG_APP, "[Audio] GenerateRenderer failed: %{public}d", ret);
        ReleaseRendererResources(renderer, builder);
        const auto completion = platformLifecycle_.completeInit(initToken, false);
        if (completion == Render::PlatformLifecycle::InitCompletion::DestroyDeferredToInitOwner) {
            CompleteDeferredDestroyOnInitOwner();
        } else if (completion == Render::PlatformLifecycle::InitCompletion::Failed) {
            std::lock_guard<std::mutex> lock(lifecycleMutex_);
            state_ = AudioPlayerState::ERROR;
        }
        releaseInitHold();
        return -2;
    }

    // Apply persisted per-session volume before starting so initial PCM never pops at 100%.
    if (activity_) {
        const float initialVolume = activity_->volume();
        if (initialVolume < 0.9999f) {
            const OH_AudioStream_Result volResult = OH_AudioRenderer_SetVolume(renderer, initialVolume);
            if (volResult != AUDIOSTREAM_SUCCESS) {
                OH_LOG_WARN(LOG_APP, "[Audio] initial SetVolume failed: %{public}d", volResult);
            }
        }
    }

    // 启动播放
    ret = OH_AudioRenderer_Start(renderer);
    if (ret != AUDIOSTREAM_SUCCESS) {
        OH_LOG_ERROR(LOG_APP, "[Audio] Start failed: %{public}d", ret);
        ReleaseRendererResources(renderer, builder);
        const auto completion = platformLifecycle_.completeInit(initToken, false);
        if (completion == Render::PlatformLifecycle::InitCompletion::DestroyDeferredToInitOwner) {
            CompleteDeferredDestroyOnInitOwner();
        } else if (completion == Render::PlatformLifecycle::InitCompletion::Failed) {
            std::lock_guard<std::mutex> lock(lifecycleMutex_);
            state_ = AudioPlayerState::ERROR;
        }
        releaseInitHold();
        return -3;
    }

    Render::PlatformLifecycle::InitCompletion completion;
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        completion = platformLifecycle_.completeInit(initToken, true);
        if (completion == Render::PlatformLifecycle::InitCompletion::Published) {
            builder_ = builder;
            renderer_ = renderer;
            builder = nullptr;
            renderer = nullptr;
            rendererStopped_ = false;
            destroying_ = false;
            suspendedForInactivity_ = false;
            state_ = AudioPlayerState::RUNNING;
        }
    }
    if (completion == Render::PlatformLifecycle::InitCompletion::Published) {
        if (activity_) {
            // Re-apply in case volume changed while Init was in flight.
            SetVolume(activity_->volume());
        }
        OH_LOG_INFO(LOG_APP, "[Audio] ✓ Renderer running: %{public}dHz %{public}dch",
                    safeRate, safeChannels);
        releaseInitHold();
        return 0;
    }
    ReleaseRendererResources(renderer, builder);
    if (completion == Render::PlatformLifecycle::InitCompletion::DestroyDeferredToInitOwner) {
        CompleteDeferredDestroyOnInitOwner();
    }
    releaseInitHold();
    return -4;
}

bool AudioPlayer::BindCallbackHandle(int64_t handle) {
    return callbackContext_ && callbackContext_->bind(handle, owner_, owner_.generation);
}

void AudioPlayer::BeginCallbackTeardown() {
    if (callbackContext_) {
        const bool drained = callbackContext_->closeAndWait();
        if (!drained) {
            OH_LOG_WARN(LOG_APP,
                        "[Audio] callback admission remains leased; platform cleanup deferred");
        }
    }
}

#if defined(RDP_NATIVE_CALLBACK_TESTING)
bool AudioPlayer::HoldCallbackAdmissionForTesting() {
    if (callbackTestLease_ || !callbackContext_) {
        return static_cast<bool>(callbackTestLease_);
    }
    auto lease = callbackContext_->tryAcquire();
    if (!lease) {
        return false;
    }
    callbackTestLease_ = std::make_unique<Render::CallbackAdmissionContext::Lease>(
        std::move(lease));
    return true;
}

void AudioPlayer::ReleaseCallbackAdmissionForTesting() {
    callbackTestLease_.reset();
}

void AudioPlayer::MarkPlatformResourceLiveForTesting() {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    testPlatformResourceLive_ = true;
}

int AudioPlayer::PlatformResourceDestroyCountForTesting() const {
    return callbackResourceDestroyCount_
        ? callbackResourceDestroyCount_->load(std::memory_order_acquire) : 0;
}
#endif

void AudioPlayer::CompleteDeferredDestroyOnInitOwner() {
    // This path is used only when Destroy re-enters the Init owner thread.
    // Platform locals have already been released; publish terminal object
    // state before completing the lifecycle transition.
    BeginCallbackTeardown();
    writeCallbackGate_.ClearAndWait();
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        destroying_ = true;
        rendererStopped_ = true;
        state_ = AudioPlayerState::RELEASED;
    }
    {
        std::lock_guard<std::mutex> lock(bufferMutex_);
        pcmBuffer_.Clear();
        prebuffering_ = true;
    }
    platformLifecycle_.finishDeferredDestroy();
    ReleaseInitLifetimeHold();
}

void AudioPlayer::ReleaseInitLifetimeHold() {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    initLifetimeHold_.reset();
}

AudioPlayerState AudioPlayer::GetState() const {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    return state_;
}

bool AudioPlayer::IsRunning() const {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    return state_ == AudioPlayerState::RUNNING && renderer_ != nullptr && !destroying_;
}

bool AudioPlayer::IsReusableForPcm() const {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    return renderer_ && !destroying_ && (state_ == AudioPlayerState::RUNNING ||
        (state_ == AudioPlayerState::PAUSED && suspendedForInactivity_));
}

size_t AudioPlayer::FrameBytes() const {
    const int safeChannels = channels_ > 0 ? channels_ : 2;
    return static_cast<size_t>(safeChannels) * 2;
}

size_t AudioPlayer::QueuedBytesLocked() const {
    return pcmBuffer_.Size();
}

void AudioPlayer::LogQueueStatsIfDue(uint64_t nowMs, const char* reason, size_t queuedBytes,
                                     bool prebuffering) {
    const uint64_t lastDiagMs = lastDiagMs_.load();
    if (lastDiagMs != 0 && nowMs - lastDiagMs < 1000) {
        return;
    }
    lastDiagMs_.store(nowMs);
    OH_LOG_INFO(LOG_APP,
        "[AudioDiag] reason=%{public}s queued=%{public}zu prebuffer=%{public}s writes=%{public}llu fills=%{public}llu underruns=%{public}llu prebufferSilence=%{public}llu drops=%{public}llu written=%{public}llu callback=%{public}llu silence=%{public}llu dropped=%{public}llu rate=%{public}d channels=%{public}d",
        reason ? reason : "tick",
        queuedBytes,
        prebuffering ? "true" : "false",
        static_cast<unsigned long long>(writeCount_.load()),
        static_cast<unsigned long long>(fillCount_.load()),
        static_cast<unsigned long long>(underrunCount_.load()),
        static_cast<unsigned long long>(prebufferSilenceCount_.load()),
        static_cast<unsigned long long>(dropCount_.load()),
        static_cast<unsigned long long>(writtenBytes_.load()),
        static_cast<unsigned long long>(callbackBytes_.load()),
        static_cast<unsigned long long>(silenceBytes_.load()),
        static_cast<unsigned long long>(droppedBytes_.load()),
        sampleRate_,
        channels_);
}

int AudioPlayer::Write(const uint8_t* data, size_t size) {
    // Keep the lifecycle lease through the buffer mutation. Destroy waits
    // for this lease before clearing PCM storage, so a writer cannot pass the
    // state check and append after renderer teardown has completed.
    std::unique_lock<std::mutex> lifecycleLock(lifecycleMutex_);
    if ((state_ != AudioPlayerState::RUNNING &&
         !(state_ == AudioPlayerState::PAUSED && suspendedForInactivity_)) ||
        !renderer_ || destroying_) {
        return -1;
    }
    if (!data || size == 0) {
        return 0;
    }
    if (size > static_cast<size_t>(std::numeric_limits<int>::max())) { return -1; }
    if (state_ == AudioPlayerState::RUNNING) {
        RecoverFromSystemInterruptLocked(AudioNowMs());
        ApplySharedDuckLocked();
    }
    // OHAudio uses callback-based pull; protocol PCM is buffered here and drained
    // by the renderer callback with a small jitter budget.
    size_t queuedBytes = 0;
    bool prebuffering = true;
    bool shouldResume = false;
    {
        std::lock_guard<std::mutex> lock(bufferMutex_);
        queueConfig_ = AudioQueuePolicyFor(latencyProfile_, sampleRate_, channels_, size);
        const AudioQueuePolicyConfig config = queueConfig_;
        const size_t bufferedBytes = QueuedBytesLocked();
        const size_t frameBytes = FrameBytes();
        const size_t limit = std::min(MaxAudioQueueBytes(config), pcmBuffer_.Capacity());
        size_t skipped = size > limit ? size - limit : 0;
        if (skipped > 0 && frameBytes > 0 && skipped % frameBytes != 0) {
            skipped = std::min(size, skipped + frameBytes - skipped % frameBytes);
        }
        const size_t incoming = size - skipped;
        size_t dropBytes = AudioDropBytesForOverflow(config, bufferedBytes, incoming);
        if (frameBytes > 0 && dropBytes > 0) {
            dropBytes -= dropBytes % frameBytes;
        }
        if (latencyProfile_ == AudioLatencyProfile::Interactive && !prebuffering_) {
            trimWindowMinBytes_ = std::min(trimWindowMinBytes_, bufferedBytes);
            const uint64_t nowMs = AudioNowMs();
            if (trimWindowStartMs_ == 0) {
                trimWindowStartMs_ = nowMs;
            } else if (nowMs - trimWindowStartMs_ >= kInteractiveAudioTrimWindowMs) {
                dropBytes = std::max(dropBytes, InteractiveAudioTrimBytes(config, trimWindowMinBytes_));
                trimWindowMinBytes_ = SIZE_MAX;
                trimWindowStartMs_ = nowMs;
            }
        } else {
            trimWindowMinBytes_ = SIZE_MAX;
            trimWindowStartMs_ = 0;
        }
        const size_t physicalOverflow = bufferedBytes + incoming > pcmBuffer_.Capacity()
            ? bufferedBytes + incoming - pcmBuffer_.Capacity() : 0;
        const size_t dropped = skipped + pcmBuffer_.Discard(std::max(dropBytes, physicalOverflow));
        if (dropped > 0) {
            dropCount_.fetch_add(1, std::memory_order_relaxed);
            droppedBytes_.fetch_add(dropped, std::memory_order_relaxed);
        }
        pcmBuffer_.Append(data + skipped, incoming);
        queuedBytes = QueuedBytesLocked();
        if (prebuffering_ && ShouldReleaseAudioFromPrebuffer(config, queuedBytes)) {
            prebuffering_ = false;
        }
        prebuffering = prebuffering_;
        shouldResume = suspendedForInactivity_ && ShouldReleaseAudioFromPrebuffer(config, queuedBytes);
    }
    // Start can synchronously request PCM. The lifecycle lock pins the renderer;
    // the pull callback must be free to take bufferMutex_.
    if (shouldResume) {
        const OH_AudioStream_Result resumeResult = OH_AudioRenderer_Start(renderer_);
        if (resumeResult == AUDIOSTREAM_SUCCESS) {
            suspendedForInactivity_ = false;
            rendererStopped_ = false;
            state_ = AudioPlayerState::RUNNING;
            // A FORCE interrupt can arrive inside Start. Its later RESUME must
            // reach RecoverFromSystemInterruptLocked on the next PCM write.
            if (activity_) {
                activity_->markResumed();
            }
            OH_LOG_INFO(LOG_APP, "[AudioDiag] inactivity resume after prebuffer queued=%{public}zu", queuedBytes);
        } else {
            OH_LOG_WARN(LOG_APP, "[AudioDiag] inactivity resume failed result=%{public}d", resumeResult);
        }
    }
    const uint64_t writeCount = writeCount_.fetch_add(1) + 1;
    writtenBytes_.fetch_add(size);
    if (writeCount <= 10 || writeCount % 100 == 0) {
        OH_LOG_INFO(LOG_APP,
            "[Audio] Write #%{public}llu size=%{public}zu queued=%{public}zu rate=%{public}d channels=%{public}d",
            static_cast<unsigned long long>(writeCount),
            size,
            queuedBytes,
            sampleRate_,
            channels_);
    }
    LogQueueStatsIfDue(AudioNowMs(), "write", queuedBytes, prebuffering);
    return static_cast<int>(size);
}

int AudioPlayer::FillAudioBuffer(void* audioData, int32_t audioDataSize) {
    if (!audioData || audioDataSize <= 0) { return 0; }
    auto* out = static_cast<uint8_t*>(audioData);
    const size_t requested = static_cast<size_t>(audioDataSize);
    size_t copied = 0;
    bool prebufferSilence = false;
    {
        std::lock_guard<std::mutex> lock(bufferMutex_);
        prebufferSilence = prebuffering_ && !ShouldReleaseAudioFromPrebuffer(queueConfig_, QueuedBytesLocked());
        if (!prebufferSilence) {
            copied = pcmBuffer_.Read(out, requested);
            prebuffering_ = copied < requested;
        }
    }
    if (copied < requested) {
        std::memset(out + copied, 0, requested - copied);
        silenceBytes_.fetch_add(requested - copied, std::memory_order_relaxed);
        if (prebufferSilence) {
            prebufferSilenceCount_.fetch_add(1, std::memory_order_relaxed);
        } else {
            underrunCount_.fetch_add(1, std::memory_order_relaxed);
        }
    } else {
        fillCount_.fetch_add(1, std::memory_order_relaxed);
    }
    callbackBytes_.fetch_add(requested, std::memory_order_relaxed);
    return audioDataSize;
}

OH_AudioData_Callback_Result AudioPlayer::OnWriteData(
    OH_AudioRenderer* /*renderer*/, void* userData, void* audioData, int32_t audioDataSize) {
    // The platform may resume a callback after teardown has started.  The
    // first dereference is therefore limited to this stable admission
    // context; AudioPlayer is reached only through the registry token after
    // the context and owner leases are held.
    auto* context = static_cast<Render::CallbackAdmissionContext*>(userData);
    if (!context) {
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }
#if defined(RDP_NATIVE_CALLBACK_TESTING)
    context->invokeBeforeAcquireHookForTesting();
#endif
    auto callbackLease = context->tryAcquire();
    if (!callbackLease) {
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }
    const auto callbackSnapshot = callbackLease.snapshot();
    auto ownerLease = Render::SharedSessionSinkOwnerLease().acquire(callbackSnapshot.owner);
    if (!ownerLease) {
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }
    const auto playerLease = g_audioRegistry.acquire(
        callbackSnapshot.token, callbackSnapshot.owner);
    if (!playerLease) {
        return AUDIO_DATA_CALLBACK_RESULT_INVALID;
    }
    // OHAudio can have one callback in flight while teardown releases the
    // renderer. The context admission and registry lease pin the object until
    // the pull callback returns; a late callback never dereferences it.
    if (!AudioFocusAllows(callbackSnapshot.owner)) {
        if (audioData != nullptr && audioDataSize > 0) {
            std::memset(audioData, 0, static_cast<size_t>(audioDataSize));
        }
        return AUDIO_DATA_CALLBACK_RESULT_VALID;
    }
    playerLease->writeCallbackGate_.Invoke(audioData, audioDataSize);
    return AUDIO_DATA_CALLBACK_RESULT_VALID;
}

void AudioPlayer::OnInterrupt(OH_AudioRenderer* /*renderer*/, void* userData,
    OH_AudioInterrupt_ForceType type, OH_AudioInterrupt_Hint hint) {
    // Same admission chain as OnWriteData: the platform may deliver this
    // after teardown began, so the player is reached only through leases.
    auto* context = static_cast<Render::CallbackAdmissionContext*>(userData);
    if (!context) {
        return;
    }
    auto callbackLease = context->tryAcquire();
    if (!callbackLease) {
        return;
    }
    const auto callbackSnapshot = callbackLease.snapshot();
    auto ownerLease = Render::SharedSessionSinkOwnerLease().acquire(callbackSnapshot.owner);
    if (!ownerLease) {
        return;
    }
    const auto playerLease = g_audioRegistry.acquire(
        callbackSnapshot.token, callbackSnapshot.owner);
    if (!playerLease) {
        return;
    }
    playerLease->RecordSystemInterrupt(type, hint);
}

void AudioPlayer::RecordSystemInterrupt(OH_AudioInterrupt_ForceType type, OH_AudioInterrupt_Hint hint) {
    // The system already applies forced volume changes. Shared hints ask
    // the application to adjust its renderer from a non-callback thread.
    if (hint == AUDIOSTREAM_INTERRUPT_HINT_DUCK || hint == AUDIOSTREAM_INTERRUPT_HINT_UNDUCK) {
        if (type == AUDIOSTREAM_INTERRUPT_SHARE) {
            sharedDuckRequested_.store(hint == AUDIOSTREAM_INTERRUPT_HINT_DUCK);
        }
        return;
    }
    // No OHAudio control call inside the platform callback.
    if (type == AUDIOSTREAM_INTERRUPT_FORCE &&
        (hint == AUDIOSTREAM_INTERRUPT_HINT_PAUSE || hint == AUDIOSTREAM_INTERRUPT_HINT_STOP)) {
        systemResumeReady_.store(false);
        // A stop never gets a resume hint; retry it later, not while the
        // other stream (voice input) still holds focus.
        systemInterruptRetryAtMs_.store(AudioNowMs() + kSystemInterruptRetryMs);
        systemInterruptHint_.store(static_cast<int>(hint));
    } else if (hint == AUDIOSTREAM_INTERRUPT_HINT_RESUME && systemInterruptHint_.load() != 0) {
        systemResumeReady_.store(true);
    }
    OH_LOG_INFO(LOG_APP, "[AudioDiag] interrupt force=%{public}d hint=%{public}d",
        static_cast<int>(type), static_cast<int>(hint));
}

void AudioPlayer::RecoverFromSystemInterruptLocked(uint64_t nowMs) {
    const int hint = systemInterruptHint_.load();
    if (hint == 0 || !renderer_ || destroying_) {
        return;
    }
    const bool resume = systemResumeReady_.exchange(false);
    if (!resume && (hint != static_cast<int>(AUDIOSTREAM_INTERRUPT_HINT_STOP) ||
                    nowMs < systemInterruptRetryAtMs_.load())) {
        return;
    }
    // Take the hint before Start: an interrupt that arrives while Start runs
    // stores a new hint, which must survive for its own resume.
    int taken = hint;
    if (!systemInterruptHint_.compare_exchange_strong(taken, 0)) {
        return;
    }
    const OH_AudioStream_Result result = OH_AudioRenderer_Start(renderer_);
    if (result == AUDIOSTREAM_SUCCESS) {
        rendererStopped_ = false;
        {
            // Audio queued while paused is stale; start from fresh PCM.
            std::lock_guard<std::mutex> bufferLock(bufferMutex_);
            pcmBuffer_.Clear();
            prebuffering_ = true;
        }
        OH_LOG_INFO(LOG_APP, "[AudioDiag] resumed after system interrupt hint=%{public}d trigger=%{public}s",
            hint, resume ? "resume" : "retry");
    } else {
        int cleared = 0;
        systemInterruptHint_.compare_exchange_strong(cleared, hint);
        systemInterruptRetryAtMs_.store(nowMs + kSystemInterruptRetryMs);
        OH_LOG_WARN(LOG_APP, "[AudioDiag] resume after system interrupt failed result=%{public}d", result);
    }
}

namespace {
constexpr float kSharedDuckGain = 0.25f;
constexpr int32_t kSharedDuckRampMs = 120;
}

void AudioPlayer::ApplySharedDuckLocked() {
    const bool desired = sharedDuckRequested_.load();
    if (desired == sharedDuckApplied_) {
        return;
    }
    const float volume = desired ? requestedVolume_ * kSharedDuckGain : requestedVolume_;
    const OH_AudioStream_Result ramp = OH_AudioRenderer_SetVolumeWithRamp(renderer_, volume, kSharedDuckRampMs);
    if (ramp == AUDIOSTREAM_SUCCESS || OH_AudioRenderer_SetVolume(renderer_, volume) == AUDIOSTREAM_SUCCESS) {
        sharedDuckApplied_ = desired;
    }
}

void AudioPlayer::ClearSystemInterruptLocked() {
    systemInterruptHint_.store(0);
    systemResumeReady_.store(false);
}

void AudioPlayer::Pause() {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (state_ == AudioPlayerState::RUNNING && renderer_ && !destroying_) {
        const OH_AudioStream_Result result = OH_AudioRenderer_Pause(renderer_);
        if (result == AUDIOSTREAM_SUCCESS) {
            suspendedForInactivity_ = false;
            state_ = AudioPlayerState::PAUSED;
            OH_LOG_INFO(LOG_APP, "[Audio] Paused");
        } else {
            OH_LOG_WARN(LOG_APP, "[Audio] Pause failed: %{public}d", result);
        }
    }
}

void AudioPlayer::Resume() {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (state_ == AudioPlayerState::PAUSED && renderer_ && !destroying_) {
        const OH_AudioStream_Result result = OH_AudioRenderer_Start(renderer_);
        if (result == AUDIOSTREAM_SUCCESS) {
            suspendedForInactivity_ = false;
            rendererStopped_ = false;
            state_ = AudioPlayerState::RUNNING;
            ClearSystemInterruptLocked();
            OH_LOG_INFO(LOG_APP, "[Audio] Resumed");
        } else {
            OH_LOG_WARN(LOG_APP, "[Audio] Resume failed: %{public}d", result);
        }
    }
}

void AudioPlayer::Stop() {
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (!renderer_ || state_ == AudioPlayerState::RELEASED || rendererStopped_) {
        return;
    }
    // Stop is legal for every created renderer state, including PAUSED and
    // ERROR after Start failed.  Mark it stopped before calling the platform
    // so repeated teardown is bounded and idempotent.
    rendererStopped_ = true;
    suspendedForInactivity_ = false;
    const OH_AudioStream_Result stopResult = OH_AudioRenderer_Stop(renderer_);
    const OH_AudioStream_Result flushResult = OH_AudioRenderer_Flush(renderer_);
    state_ = AudioPlayerState::STOPPED;
    if (stopResult != AUDIOSTREAM_SUCCESS || flushResult != AUDIOSTREAM_SUCCESS) {
        OH_LOG_WARN(LOG_APP,
            "[Audio] Stop/Flush result stop=%{public}d flush=%{public}d",
            stopResult, flushResult);
    } else {
        OH_LOG_INFO(LOG_APP, "[Audio] Stopped and flushed");
    }
}

bool AudioPlayer::SetVolume(float volume) {
    const float clamped = (!std::isfinite(volume) || volume <= 0.0f)
        ? 0.0f
        : (volume >= 1.0f ? 1.0f : volume);
    if (activity_) {
        activity_->setVolume(clamped);
    }
    std::lock_guard<std::mutex> lock(lifecycleMutex_);
    if (!renderer_ || destroying_ || state_ == AudioPlayerState::RELEASED) {
        return false;
    }
    requestedVolume_ = clamped;
    const bool desired = sharedDuckRequested_.load();
    const float volumeDuringInterrupt = desired ? clamped * kSharedDuckGain : clamped;
    const OH_AudioStream_Result result = OH_AudioRenderer_SetVolume(renderer_, volumeDuringInterrupt);
    if (result != AUDIOSTREAM_SUCCESS) {
        OH_LOG_WARN(LOG_APP, "[Audio] SetVolume failed: %{public}d", result);
        return false;
    }
    sharedDuckApplied_ = desired;
    return true;
}

void AudioPlayer::SuspendForInactivity() {
    std::lock_guard<std::mutex> lifecycleLock(lifecycleMutex_);
    if (!renderer_ || destroying_ || state_ == AudioPlayerState::RELEASED ||
        rendererStopped_) {
        return;
    }
    const OH_AudioStream_Result pauseResult = OH_AudioRenderer_Pause(renderer_);
    if (pauseResult != AUDIOSTREAM_SUCCESS && state_ != AudioPlayerState::PAUSED) {
        OH_LOG_WARN(LOG_APP,
            "[AudioDiag] inactivity pause failed result=%{public}d", pauseResult);
        return;
    }
    state_ = AudioPlayerState::PAUSED;
    suspendedForInactivity_ = true;
    {
        std::lock_guard<std::mutex> bufferLock(bufferMutex_);
        pcmBuffer_.Clear();
        prebuffering_ = true;
    }
    OH_LOG_INFO(LOG_APP,
        "[AudioDiag] inactivity suspend thresholdMs=1500 queueCleared=true");
}

void AudioPlayer::Destroy() {
    const auto destroyToken = platformLifecycle_.beginDestroy();
    if (!destroyToken.valid) {
        return;
    }
    if (destroyToken.deferredToInitOwner) {
        // The Init owner will clean its local platform resources after the
        // re-entrant callback returns; waiting here would self-deadlock.
        return;
    }
    // Close admission before waiting for Init or touching platform resources.
    BeginCallbackTeardown();
    writeCallbackGate_.ClearAndWait();
    if (!platformLifecycle_.waitForInit(destroyToken)) {
        OH_LOG_WARN(LOG_APP,
                    "[Audio] Destroy deferred: Init did not quiesce within 500ms");
        return;
    }
    OH_AudioRenderer* renderer = nullptr;
    OH_AudioStreamBuilder* builder = nullptr;
    bool testResourceLive = false;
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        destroying_ = true;
        suspendedForInactivity_ = false;
        renderer = renderer_;
        builder = builder_;
        renderer_ = nullptr;
        builder_ = nullptr;
#if defined(RDP_NATIVE_CALLBACK_TESTING)
        testResourceLive = testPlatformResourceLive_;
        testPlatformResourceLive_ = false;
#endif
    }
    {
        std::lock_guard<std::mutex> lock(lifecycleMutex_);
        rendererStopped_ = true;
        state_ = AudioPlayerState::RELEASED;
    }
    {
        std::lock_guard<std::mutex> lock(bufferMutex_);
        pcmBuffer_.Clear();
        prebuffering_ = true;
    }
    RetireAudioCallbackContext(std::move(callbackContext_), renderer, builder,
                               testResourceLive, callbackResourceDestroyCount_);
    platformLifecycle_.finishDestroy(destroyToken);
    OH_LOG_INFO(LOG_APP, "[Audio] Destroyed");
}

// ============================================================
// NAPI 包装
// ============================================================

namespace {

static void QuiesceRegisteredAudioPlayer(
    int64_t handle, const Render::DecoderSessionIdentity* owner) {
    if (handle <= 0) {
        return;
    }
    std::shared_ptr<AudioPlayer> player;
    if (owner != nullptr && owner->valid()) {
        const auto lease = g_audioRegistry.acquire(handle, *owner);
        if (lease) {
            player = lease.shared();
        } else {
            // TakeSlotPlayer(..., deferQuiesce=true) deactivates the entry on
            // the UI thread before DestroyDetachedNative runs on the teardown
            // executor. Still retain it by matching bound owner so
            // BeginCallbackTeardown() quiesces audio callbacks before Destroy().
            const auto metadata = g_audioRegistry.snapshot(handle);
            if (metadata.found && metadata.boundOwner == *owner) {
                player = g_audioRegistry.retain(handle);
            }
        }
    } else {
        player = g_audioRegistry.retain(handle);
    }
    if (player) {
        player->BeginCallbackTeardown();
    }
}

// Optional trailing session id argument: names the picture session (several may be live); absent means the only one.
// A positive session id names that session; a negative one names a session that is not live yet (none); absent or 0
// keeps the single-session behavior (the only live session).
static Render::DecoderSessionIdentity OwnerFromSessionArg(napi_env env, napi_value arg) {
    if (arg != nullptr) {
        napi_valuetype type = napi_undefined;
        int64_t sessionId = 0;
        if (napi_typeof(env, arg, &type) == napi_ok && type == napi_number &&
            napi_get_value_int64(env, arg, &sessionId) == napi_ok && sessionId != 0) {
            return sessionId > 0 ?
                Render::SharedSessionSinkOwnerLease().ownerForSession(static_cast<uint64_t>(sessionId)) :
                Render::DecoderSessionIdentity {};
        }
    }
    return Render::SharedSessionSinkOwnerLease().snapshot();
}

// Installs `player` as the session's player; false when the session is gone or already has another one.
static bool InstallSessionPlayer(const Render::DecoderSessionIdentity& owner,
                                 const std::shared_ptr<AudioPlayer>& player, int64_t handle,
                                 int64_t expectedPrevious) {
    std::lock_guard<std::mutex> lock(g_activeAudioMutex);
    ActiveAudioSlot* slot = AudioSlotLocked(owner);
    if (slot == nullptr || (slot->handle != 0 && slot->handle != expectedPrevious)) {
        return false;
    }
    slot->player = player;
    slot->handle = handle;
    return true;
}

static void EnsureAudioSlot(const Render::DecoderSessionIdentity& owner) {
    std::lock_guard<std::mutex> lock(g_activeAudioMutex);
    if (owner.valid() && AudioSlotLocked(owner) == nullptr) {
        ActiveAudioSlot slot;
        slot.owner = owner;
        slot.activity->setMuted(ErasePendingMuteLocked(owner.sessionId));
        g_activeAudio.push_back(std::move(slot));
    }
}

static void DestroyRegisteredPlayer(int64_t handle, const Render::DecoderSessionIdentity& owner,
                                    std::shared_ptr<AudioPlayer> fallback) {
    if (handle > 0) {
        QuiesceRegisteredAudioPlayer(handle, owner.valid() ? &owner : nullptr);
        const std::shared_ptr<AudioPlayer> registered = owner.valid() ?
            g_audioRegistry.destroy(handle, owner) : g_audioRegistry.destroy(handle);
        if (registered) {
            fallback = registered;
        }
    }
    if (fallback) {
        fallback->Destroy();
    }
}

napi_value NapiInitAudioPlayer(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr, nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    int32_t sampleRate = 48000, channels = 2;
    if (argc >= 1) { napi_get_value_int32(env, args[0], &sampleRate); }
    if (argc >= 2) { napi_get_value_int32(env, args[1], &channels); }

    const Render::DecoderSessionIdentity owner = OwnerFromSessionArg(env, argc >= 3 ? args[2] : nullptr);
    const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        napi_value errVal;
        napi_create_int32(env, -1, &errVal);
        return errVal;
    }

    EnsureAudioSlot(owner);
    if (const auto activity = AudioActivityFor(owner)) {
        activity->reset();
    }
    // A player this session already had is replaced, as before (one player per session).
    std::shared_ptr<AudioPlayer> previous;
    int64_t previousHandle = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        if (ActiveAudioSlot* slot = AudioSlotLocked(owner)) {
            previous = std::move(slot->player);
            previousHandle = slot->handle;
            slot->handle = 0;
        }
    }
    if (previousHandle > 0 || previous) {
        DestroyRegisteredPlayer(previousHandle, owner, std::move(previous));
    }
    auto registration = CreateAudioPlayer(sampleRate, channels, owner);
    auto player = registration.player;
    if (!player || registration.handle <= 0 ||
        !InstallSessionPlayer(owner, player, registration.handle, 0)) {
        if (registration.handle > 0) {
            DestroyRegisteredPlayer(registration.handle, owner, player);
        }
        napi_value errVal;
        napi_create_int32(env, -1, &errVal);
        return errVal;
    }
    napi_value result;
    napi_create_int64(env, registration.handle, &result);
    return result;
}

napi_value NapiDestroyAudioPlayer(napi_env env, napi_callback_info info) {
    napi_value undefined;
    napi_get_undefined(env, &undefined);

    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1) {
        return undefined;
    }

    int64_t handleVal = 0;
    if (napi_get_value_int64(env, args[0], &handleVal) != napi_ok || handleVal <= 0) {
        return undefined;
    }

    const Render::DecoderSessionIdentity owner = OwnerForAudioHandle(handleVal);
    if (!owner.valid()) {
        return undefined;
    }
    const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return undefined;
    }
    QuiesceRegisteredAudioPlayer(handleVal, &owner);
    const std::shared_ptr<AudioPlayer> player = g_audioRegistry.destroy(handleVal, owner);
    if (!player) {
        return undefined;
    }

    player->Destroy();
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        if (ActiveAudioSlot* slot = AudioSlotLocked(owner)) {
            if (slot->handle == handleVal) {
                slot->player = nullptr;
                slot->handle = 0;
            }
        }
    }
    return undefined;
}

napi_value NapiSetAudioMute(napi_env env, napi_callback_info info) {
    napi_value undefined;
    napi_get_undefined(env, &undefined);

    size_t argc = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 2) {
        OH_LOG_WARN(LOG_APP, "[Audio] setAudioMute: insufficient arguments");
        return undefined;
    }

    int64_t handleVal = 0;
    if (napi_get_value_int64(env, args[0], &handleVal) != napi_ok || handleVal <= 0) {
        OH_LOG_WARN(LOG_APP, "[Audio] setAudioMute: invalid handle");
        return undefined;
    }

    bool mute = false;
    napi_get_value_bool(env, args[1], &mute);
    const Render::DecoderSessionIdentity owner = OwnerForAudioHandle(handleVal);
    if (!owner.valid()) {
        OH_LOG_WARN(LOG_APP, "[Audio] setAudioMute: no active session owner");
        return undefined;
    }
    const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        OH_LOG_WARN(LOG_APP, "[Audio] setAudioMute: stale session owner");
        return undefined;
    }
    const auto playerLease = g_audioRegistry.acquire(handleVal, owner);
    if (!playerLease) {
        OH_LOG_WARN(LOG_APP, "[Audio] setAudioMute: null context or player");
        return undefined;
    }
    if (const auto activity = AudioActivityFor(owner)) {
        activity->setMuted(mute);
    }

    if (mute) {
        playerLease->Pause();
        OH_LOG_INFO(LOG_APP, "[Audio] setAudioMute: muted");
    } else {
        playerLease->Resume();
        OH_LOG_INFO(LOG_APP, "[Audio] setAudioMute: unmuted");
    }
    return undefined;
}

napi_value NapiSetActiveAudioMute(napi_env env, napi_callback_info info) {
    napi_value undefined;
    napi_get_undefined(env, &undefined);

    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1) {
        OH_LOG_WARN(LOG_APP, "[Audio] setActiveAudioMute: insufficient arguments");
        return undefined;
    }

    bool mute = false;
    napi_get_value_bool(env, args[0], &mute);
    // setActiveAudioMute(mute, sessionId?): the page's own session when named.
    int64_t sessionId = 0;
    if (argc >= 2 && napi_get_value_int64(env, args[1], &sessionId) == napi_ok && sessionId > 0) {
        AudioPlayerNapi::SetSessionAudioMuted(static_cast<uint64_t>(sessionId), mute);
    } else {
        AudioPlayerNapi::SetActiveAudioMuted(OwnerFromSessionArg(env, argc >= 2 ? args[1] : nullptr), mute);
    }
    OH_LOG_INFO(LOG_APP, "[Audio] setActiveAudioMute: muted=%{public}s", mute ? "true" : "false");
    return undefined;
}

napi_value NapiIsAudioPlaybackActive(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value active;
    napi_get_boolean(env, AudioPlayerNapi::IsActivePlaybackReceiving(
        OwnerFromSessionArg(env, argc >= 1 ? args[0] : nullptr)), &active);
    return active;
}

// setAudioFocusSession(sessionId): the focused window's session plays; 0 lets every live session play.
napi_value NapiSetAudioFocusSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sessionId = 0;
    if (argc >= 1 && args[0] != nullptr) {
        napi_get_value_int64(env, args[0], &sessionId);
    }
    AudioPlayerNapi::SetAudioFocusSession(sessionId > 0 ? static_cast<uint64_t>(sessionId) : 0);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    return undefined;
}

static napi_value NapiClearAudioFocusSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sessionId = 0;
    if (argc == 1 && napi_get_value_int64(env, args[0], &sessionId) == napi_ok && sessionId > 0) {
        AudioPlayerNapi::ClearAudioFocusSession(static_cast<uint64_t>(sessionId));
    }
    napi_value result;
    napi_get_undefined(env, &result);
    return result;
}

static napi_value NapiSetSessionAudioFocusRequired(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int64_t sessionId = 0, generation = 0, ownerToken = 0;
    bool required = false;
    int previous = -1;
    if (argc == 4 && napi_get_value_int64(env, args[0], &sessionId) == napi_ok &&
        napi_get_value_int64(env, args[1], &generation) == napi_ok &&
        napi_get_value_int64(env, args[2], &ownerToken) == napi_ok &&
        napi_get_value_bool(env, args[3], &required) == napi_ok &&
        sessionId > 0 && generation > 0 && ownerToken > 0) {
        const Render::DecoderSessionIdentity owner {
            static_cast<uint64_t>(sessionId), static_cast<uint64_t>(generation),
            static_cast<uint64_t>(ownerToken)};
        previous = AudioPlayerNapi::SetSessionFocusRequired(owner, required);
    }
    napi_value result;
    napi_create_int32(env, previous, &result);
    return result;
}

napi_value NapiSetActiveAudioVolume(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr, nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value ok;
    if (argc < 1 || args[0] == nullptr) {
        napi_get_boolean(env, false, &ok);
        return ok;
    }
    double vol = 1.0;
    if (napi_get_value_double(env, args[0], &vol) != napi_ok) {
        napi_get_boolean(env, false, &ok);
        return ok;
    }
    const bool applied = AudioPlayerNapi::SetActiveAudioVolume(
        OwnerFromSessionArg(env, argc >= 2 ? args[1] : nullptr),
        static_cast<float>(vol));
    napi_get_boolean(env, applied, &ok);
    return ok;
}

napi_value NapiGetActiveAudioVolume(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const float vol = AudioPlayerNapi::GetActiveAudioVolume(
        OwnerFromSessionArg(env, argc >= 1 ? args[0] : nullptr));
    napi_value out;
    napi_create_double(env, static_cast<double>(vol), &out);
    return out;
}

} // anonymous namespace

napi_value AudioPlayerNapi::Init(napi_env env, napi_value exports) {
    napi_value fn;
    napi_create_function(env, "initAudioPlayer", NAPI_AUTO_LENGTH, NapiInitAudioPlayer, nullptr, &fn);
    napi_set_named_property(env, exports, "initAudioPlayer", fn);
    napi_create_function(env, "destroyAudioPlayer", NAPI_AUTO_LENGTH, NapiDestroyAudioPlayer, nullptr, &fn);
    napi_set_named_property(env, exports, "destroyAudioPlayer", fn);
    napi_create_function(env, "setAudioMute", NAPI_AUTO_LENGTH, NapiSetAudioMute, nullptr, &fn);
    napi_set_named_property(env, exports, "setAudioMute", fn);
    napi_create_function(env, "setActiveAudioMute", NAPI_AUTO_LENGTH, NapiSetActiveAudioMute, nullptr, &fn);
    napi_set_named_property(env, exports, "setActiveAudioMute", fn);
    napi_create_function(env, "setActiveAudioVolume", NAPI_AUTO_LENGTH, NapiSetActiveAudioVolume, nullptr, &fn);
    napi_set_named_property(env, exports, "setActiveAudioVolume", fn);
    napi_create_function(env, "getActiveAudioVolume", NAPI_AUTO_LENGTH, NapiGetActiveAudioVolume, nullptr, &fn);
    napi_set_named_property(env, exports, "getActiveAudioVolume", fn);
    napi_create_function(env, "isAudioPlaybackActive", NAPI_AUTO_LENGTH, NapiIsAudioPlaybackActive, nullptr, &fn);
    napi_set_named_property(env, exports, "isAudioPlaybackActive", fn);
    napi_create_function(env, "setAudioFocusSession", NAPI_AUTO_LENGTH, NapiSetAudioFocusSession, nullptr, &fn);
    napi_set_named_property(env, exports, "setAudioFocusSession", fn);
    napi_create_function(env, "clearAudioFocusSession", NAPI_AUTO_LENGTH, NapiClearAudioFocusSession, nullptr, &fn);
    napi_set_named_property(env, exports, "clearAudioFocusSession", fn);
    napi_create_function(env, "setSessionAudioFocusRequired", NAPI_AUTO_LENGTH,
                         NapiSetSessionAudioFocusRequired, nullptr, &fn);
    napi_set_named_property(env, exports, "setSessionAudioFocusRequired", fn);
    return exports;
}

int AudioPlayerNapi::DispatchActiveNative(const uint8_t* data, size_t size, int sampleRate, int channels) {
    const Render::DecoderSessionIdentity owner =
        Render::SharedSessionSinkOwnerLease().snapshot();
    if (!owner.valid()) {
        return -1;
    }
    return DispatchActiveNative(owner, data, size, sampleRate, channels);
}

int AudioPlayerNapi::DispatchActiveNative(
    const Render::DecoderSessionIdentity& owner, const uint8_t* data, size_t size,
    int sampleRate, int channels, AudioLatencyProfile profile) {
    auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return -1;
    }
    const int safeRate = sampleRate > 0 ? sampleRate : 48000;
    const int safeChannels = channels > 0 ? channels : 2;
    const size_t bytesPerFrame = static_cast<size_t>(safeChannels) * 2;
    size_t writableSize = size;
    if (bytesPerFrame > 0 && (writableSize % bytesPerFrame) != 0) {
        const size_t alignedSize = writableSize - (writableSize % bytesPerFrame);
        static std::atomic<uint64_t> unalignedCount {0};
        const uint64_t unaligned =
            unalignedCount.fetch_add(1, std::memory_order_relaxed) + 1;
        if (unaligned <= 10 || unaligned % 100 == 0) {
            OH_LOG_WARN(LOG_APP,
                "[Audio] unaligned PCM trimmed #%{public}llu size=%{public}zu aligned=%{public}zu rate=%{public}d channels=%{public}d",
                static_cast<unsigned long long>(unaligned),
                writableSize,
                alignedSize,
                safeRate,
                safeChannels);
        }
        writableSize = alignedSize;
        if (writableSize == 0) {
            return -2;
        }
    }

    // RustDesk audio is intentionally lazy: SetActiveSessionOwner installs
    // the session slot before the first PCM arrives, while the player
    // handle is still zero. Reject only a session without a slot and let the
    // normal create/install path handle that first frame.
    std::shared_ptr<AudioActivityState> activity;
    int64_t handle = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        ActiveAudioSlot* slot = AudioSlotLocked(owner);
        if (slot == nullptr) {
            return -1;
        }
        activity = slot->activity;
        handle = slot->handle;
    }

    activity->recordPcmFrame(writableSize);
    if (activity->shouldDropIncomingPcm() || !AudioFocusAllows(owner)) {
        static std::atomic<uint64_t> mutedDropCount {0};
        const uint64_t mutedDrop =
            mutedDropCount.fetch_add(1, std::memory_order_relaxed) + 1;
        if (mutedDrop <= 5 || mutedDrop % 100 == 0) {
            OH_LOG_INFO(LOG_APP,
                "[Audio] muted PCM drop #%{public}llu size=%{public}zu rate=%{public}d channels=%{public}d",
                static_cast<unsigned long long>(mutedDrop),
                writableSize,
                safeRate,
                safeChannels);
        }
        return 0;
    }

    auto playerLease = g_audioRegistry.acquire(handle, owner);
    const bool reusable = playerLease && playerLease->IsReusableForPcm();
    const bool formatMismatch = reusable &&
        (playerLease->SampleRate() != safeRate || playerLease->Channels() != safeChannels);
    if (reusable && !formatMismatch) {
        return playerLease->Write(data, writableSize);
    }
    playerLease = {};

    if (handle > 0) {
        QuiesceRegisteredAudioPlayer(handle, &owner);
        const std::shared_ptr<AudioPlayer> oldPlayer = g_audioRegistry.destroy(handle, owner);
        if (oldPlayer) {
            OH_LOG_INFO(LOG_APP,
                "[Audio] %{public}s, recreate renderer handle=%{public}lld rate=%{public}d channels=%{public}d",
                formatMismatch ? "format changed" : "active renderer unavailable",
                static_cast<long long>(handle), safeRate, safeChannels);
            oldPlayer->Destroy();
        }
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        if (ActiveAudioSlot* slot = AudioSlotLocked(owner)) {
            if (slot->handle == handle) {
                slot->player = nullptr;
                slot->handle = 0;
            }
        }
    }

    auto registration = CreateAudioPlayer(safeRate, safeChannels, owner, profile);
    auto newPlayer = registration.player;
    const int64_t newHandle = registration.handle;
    if (!newPlayer || newHandle <= 0) {
        return -3;
    }
    if (!InstallSessionPlayer(owner, newPlayer, newHandle, handle)) {
        QuiesceRegisteredAudioPlayer(newHandle, &owner);
        const std::shared_ptr<AudioPlayer> discarded = g_audioRegistry.destroy(newHandle, owner);
        if (discarded) {
            discarded->Destroy();
        }
        return -1;
    }
    playerLease = g_audioRegistry.acquire(newHandle, owner);
    if (!playerLease) {
        return -1;
    }
    return playerLease->Write(data, writableSize);
}

void AudioPlayerNapi::DestroyActiveNative() {
    std::shared_ptr<AudioPlayer> player = TakeActiveNative();
    if (player) {
        player->Destroy();
    }
}

// Takes a session's player out of its slot (`target` null: the only live session's); the slot itself stays until the
// session is deactivated.
static std::shared_ptr<AudioPlayer> TakeSlotPlayer(
    const Render::DecoderSessionIdentity* target,
    int64_t* outHandle = nullptr,
    bool deferQuiesce = false) {
    std::shared_ptr<AudioPlayer> player;
    int64_t handle = 0;
    Render::DecoderSessionIdentity owner;
    std::shared_ptr<AudioActivityState> activity;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        ActiveAudioSlot* slot = target != nullptr ? AudioSlotLocked(*target) : SoleAudioSlotLocked();
        if (slot == nullptr) {
            if (outHandle != nullptr) {
                *outHandle = -1;
            }
            return nullptr;
        }
        player = std::move(slot->player);
        handle = slot->handle;
        owner = slot->owner;
        activity = slot->activity;
        slot->player = nullptr;
        slot->handle = 0;
    }
    if (outHandle != nullptr) {
        *outHandle = handle > 0 ? handle : -1;
    }
    if (handle > 0) {
        const Render::DecoderSessionIdentity* ownerPtr = owner.valid() ? &owner : nullptr;
        if (deferQuiesce && owner.valid()) {
            // Non-blocking deactivation on the UI thread; DestroyDetachedNative
            // performs QuiesceRegisteredAudioPlayer + destroy on g_teardownExecutor.
            g_audioRegistry.deactivate(handle, owner);
        } else {
            QuiesceRegisteredAudioPlayer(handle, ownerPtr);
            const std::shared_ptr<AudioPlayer> registered = owner.valid() ?
                g_audioRegistry.destroy(handle, owner) : g_audioRegistry.destroy(handle);
            if (registered) {
                player = registered;
            }
        }
    }
    if (activity) {
        activity->reset();
    }
    return player;
}

std::shared_ptr<AudioPlayer> AudioPlayerNapi::TakeActiveNative() {
    return TakeSlotPlayer(nullptr);
}

std::shared_ptr<AudioPlayer> AudioPlayerNapi::TakeActiveNative(
    const Render::DecoderSessionIdentity& owner, int64_t* outHandle) {
    return TakeSlotPlayer(&owner, outHandle, outHandle != nullptr);
}

void AudioPlayerNapi::SetActiveSessionOwner(
    const Render::DecoderSessionIdentity& owner, bool focusRequired) {
    if (!owner.valid()) {
        return;
    }
    int64_t activeHandle = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        if (ActiveAudioSlot* slot = AudioSlotLocked(owner)) {
            // Same session again (a RustDesk transport reconnect): keep its player.
            activeHandle = slot->handle;
            slot->focusRequired = slot->focusRequired || focusRequired;
        } else {
            // Another live session keeps its own player; this one starts without (created lazily on first PCM).
            ActiveAudioSlot fresh;
            fresh.owner = owner;
            fresh.focusRequired = focusRequired;
            fresh.activity->setMuted(ErasePendingMuteLocked(owner.sessionId));
            g_activeAudio.push_back(std::move(fresh));
        }
    }
    if (activeHandle > 0) {
        g_audioRegistry.activate(activeHandle, owner);
    }
}

void AudioPlayerNapi::ClearActiveSessionOwner(
    const Render::DecoderSessionIdentity& owner) {
    std::shared_ptr<AudioPlayer> leftover;
    int64_t leftoverHandle = 0;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        (void)ErasePendingMuteLocked(owner.sessionId);
        for (auto it = g_activeAudio.begin(); it != g_activeAudio.end(); ++it) {
            if (it->owner == owner) {
                leftover = std::move(it->player);
                leftoverHandle = it->handle;
                g_activeAudio.erase(it);
                break;
            }
        }
    }
    // Teardown normally takes the player first (TakeActiveNative); one still here goes with its session, so it can
    // neither keep playing nor be inherited by another session.
    if (leftoverHandle > 0 || leftover) {
        DestroyRegisteredPlayer(leftoverHandle, owner, std::move(leftover));
    }
}

void AudioPlayerNapi::DestroyDetachedNative(
    int64_t handle, std::shared_ptr<AudioPlayer> activePlayer) {
    QuiesceRegisteredAudioPlayer(handle, nullptr);
    const std::shared_ptr<AudioPlayer> handlePlayer =
        handle > 0 ? g_audioRegistry.destroy(handle) : nullptr;
    if (handlePlayer) {
        handlePlayer->Destroy();
    }
    if (activePlayer && activePlayer != handlePlayer) {
        activePlayer->Destroy();
    }
}

void AudioPlayerNapi::DestroyDetachedNative(
    int64_t handle, std::shared_ptr<AudioPlayer> activePlayer,
    const Render::DecoderSessionIdentity& owner) {
    QuiesceRegisteredAudioPlayer(handle, &owner);
    const std::shared_ptr<AudioPlayer> handlePlayer =
        handle > 0 ? g_audioRegistry.destroy(handle, owner) : nullptr;
    if (handle > 0 && !handlePlayer) {
        OH_LOG_INFO(LOG_APP,
            "[Audio] reject stale detached token owner session=%{public}llu generation=%{public}llu",
            static_cast<unsigned long long>(owner.sessionId),
            static_cast<unsigned long long>(owner.generation));
    }
    if (handlePlayer) {
        handlePlayer->Destroy();
    }
    if (activePlayer && activePlayer != handlePlayer) {
        activePlayer->Destroy();
    }
}

bool AudioPlayerNapi::IsActivePlaybackReceiving() {
    std::lock_guard<std::mutex> lock(g_activeAudioMutex);
    const ActiveAudioSlot* slot = SoleAudioSlotLocked();
    return slot != nullptr && slot->activity->hasReceivedPcm();
}

bool AudioPlayerNapi::IsActivePlaybackReceiving(const Render::DecoderSessionIdentity& owner) {
    const auto activity = AudioActivityFor(owner);
    return activity != nullptr && activity->hasReceivedPcm();
}

bool AudioPlayerNapi::SuspendActiveNative(
    const Render::DecoderSessionIdentity& owner) {
    const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return false;
    }
    std::shared_ptr<AudioPlayer> player;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        const ActiveAudioSlot* slot = AudioSlotLocked(owner);
        if (slot == nullptr || slot->handle <= 0) {
            return false;
        }
        const auto playerLease = g_audioRegistry.acquire(slot->handle, owner);
        if (!playerLease) {
            return false;
        }
        player = playerLease.shared();
    }
    if (!player) {
        return false;
    }
    player->SuspendForInactivity();
    return true;
}

bool AudioPlayerNapi::PollActiveAudioInactivity(
    const Render::DecoderSessionIdentity& owner, uint64_t nowMs) {
    const auto activity = AudioActivityFor(owner);
    if (!activity || !activity->pollInactivity(nowMs)) {
        return false;
    }
    if (!SuspendActiveNative(owner)) {
        activity->markResumed();
        return false;
    }
    return true;
}

bool AudioPlayerNapi::IsActiveAudioMuted() {
    std::lock_guard<std::mutex> lock(g_activeAudioMutex);
    const ActiveAudioSlot* slot = SoleAudioSlotLocked();
    return slot != nullptr && slot->activity->isMuted();
}

void AudioPlayerNapi::SetActiveAudioMuted(bool muted) {
    SetActiveAudioMuted(Render::SharedSessionSinkOwnerLease().snapshot(), muted);
}

void AudioPlayerNapi::SetActiveAudioMuted(const Render::DecoderSessionIdentity& owner, bool muted) {
    int64_t handle = 0;
    std::shared_ptr<AudioActivityState> activity;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        const ActiveAudioSlot* slot = AudioSlotLocked(owner);
        if (slot == nullptr) {
            return;
        }
        handle = slot->handle;
        activity = slot->activity;
    }
    activity->setMuted(muted);
    const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return;
    }
    const auto playerLease = g_audioRegistry.acquire(handle, owner);
    if (!playerLease) {
        return;
    }
    if (muted) {
        playerLease->Pause();
    } else {
        playerLease->Resume();
    }
}

void AudioPlayerNapi::SetSessionAudioMuted(uint64_t sessionId, bool muted) {
    if (sessionId == 0) {
        return;
    }
    Render::DecoderSessionIdentity owner;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        for (const ActiveAudioSlot& slot : g_activeAudio) {
            if (slot.owner.sessionId == sessionId) {
                owner = slot.owner;
                break;
            }
        }
        if (!owner.valid()) {
            (void)ErasePendingMuteLocked(sessionId);
            if (muted) {
                if (g_pendingMutedSessions.size() >= kMaxPendingMutedSessions) {
                    g_pendingMutedSessions.erase(g_pendingMutedSessions.begin());
                }
                g_pendingMutedSessions.push_back(sessionId);
            }
            return;
        }
    }
    SetActiveAudioMuted(owner, muted);
}

bool AudioPlayerNapi::SetActiveAudioVolume(const Render::DecoderSessionIdentity& owner, float volume) {
    int64_t handle = 0;
    std::shared_ptr<AudioActivityState> activity;
    {
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        const ActiveAudioSlot* slot = AudioSlotLocked(owner);
        if (slot == nullptr) {
            return false;
        }
        handle = slot->handle;
        activity = slot->activity;
    }
    activity->setVolume(volume);
    const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!sinkLease) {
        return true;
    }
    const auto playerLease = g_audioRegistry.acquire(handle, owner);
    if (!playerLease) {
        // Lazy player not yet created: persisted on activity_ and applied on Init().
        return true;
    }
    return playerLease->SetVolume(activity->volume());
}

float AudioPlayerNapi::GetActiveAudioVolume(const Render::DecoderSessionIdentity& owner) {
    const auto activity = AudioActivityFor(owner);
    return activity != nullptr ? activity->volume() : 1.0f;
}

void AudioPlayerNapi::SetAudioFocusSession(uint64_t sessionId) {
    g_audioFocusSessionId.store(sessionId, std::memory_order_release);
}

void AudioPlayerNapi::ClearAudioFocusSession(uint64_t sessionId) {
    const uint64_t target = sessionId;
    if (g_audioFocusSessionId.compare_exchange_strong(sessionId, 0, std::memory_order_acq_rel)) {
        const auto owner = Render::SharedSessionSinkOwnerLease().ownerForSession(target);
        bool required = false;
        {
            std::lock_guard<std::mutex> lock(g_activeAudioMutex);
            const ActiveAudioSlot* slot = AudioSlotLocked(owner);
            required = slot != nullptr && slot->focusRequired;
        }
        if (required) { SuspendActiveNative(owner); }
    }
}

int AudioPlayerNapi::SetSessionFocusRequired(const Render::DecoderSessionIdentity& owner, bool required) {
    int previous = -1;
    {
        const auto sinkLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
        if (!sinkLease) { return -1; }
        std::lock_guard<std::mutex> lock(g_activeAudioMutex);
        ActiveAudioSlot* slot = AudioSlotLocked(owner);
        if (slot == nullptr) { return -1; }
        previous = slot->focusRequired ? 1 : 0;
        slot->focusRequired = required;
    }
    if (required && previous == 0) { SuspendActiveNative(owner); }
    return previous;
}

#if defined(RDP_NATIVE_CALLBACK_TESTING)
std::shared_ptr<AudioPlayer> AudioPlayerNapi::RegisterCallbackTestPlayer(
    const Render::DecoderSessionIdentity& owner, int64_t& handle) {
    handle = 0;
    const auto ownerLease = Render::SharedSessionSinkOwnerLease().acquire(owner);
    if (!owner.valid() || !ownerLease) {
        return nullptr;
    }
    EnsureAudioSlot(owner);
    auto player = std::make_shared<AudioPlayer>(owner);
    handle = g_audioRegistry.registerObject(player, owner);
    if (handle <= 0 || !player->BindCallbackHandle(handle)) {
        if (handle > 0) {
            g_audioRegistry.destroy(handle, owner);
        }
        handle = 0;
        player->Destroy();
        return nullptr;
    }
    return player;
}

void AudioPlayerNapi::DestroyCallbackTestPlayer(
    int64_t handle, const Render::DecoderSessionIdentity& owner) {
    QuiesceRegisteredAudioPlayer(handle, &owner);
    const auto player = g_audioRegistry.destroy(handle, owner);
    if (player) {
        player->Destroy();
    }
}
#endif
