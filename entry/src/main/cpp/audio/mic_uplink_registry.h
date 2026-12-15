/**
 * mic_uplink_registry.h — per-session microphone state shared by every protocol that sends the local microphone.
 *
 * A protocol backend opens a MicCaptureStream when the remote asks for audio and attaches it here under the
 * session id; the session's mute switch (toolbar) then stops or restarts every attached stream. Muting stops the
 * platform capture itself, so the system privacy indicator goes off while muted.
 *
 * NAPI (rdpnapi):
 *   setSessionMicMuted(sessionId: number, muted: boolean): boolean
 *   getSessionMicState(sessionId: number): { open: boolean, capturing: boolean, muted: boolean, failed: boolean }
 *   forgetSessionMic(sessionId: number): void
 */
#ifndef MIC_UPLINK_REGISTRY_H
#define MIC_UPLINK_REGISTRY_H

#include <napi/native_api.h>
#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>

class MicCaptureStream;

namespace MicUplink {

struct SessionMicState {
    bool open = false;       // a remote channel holds a stream for this session
    bool capturing = false;  // the platform is capturing right now
    bool muted = false;
    bool failed = false;     // the last open or start was refused (permission, device busy)
};

/** Attaches an opened (not yet started) stream; starts it unless the session is muted. Returns false if starting
 *  failed. */
bool AttachAndStart(uint64_t sessionId, const std::shared_ptr<MicCaptureStream>& stream);

// A delayed capture operation can act only on the microphone record it
// acquired. Admission callbacks are short and do not call back into MicUplink.
enum class SessionAccess { Enabled, Muted, Revoked };
struct SessionLease {
    uint64_t sessionId = 0;
    std::shared_ptr<const std::atomic<SessionAccess>> access;
};
using CaptureAdmission = std::function<bool()>;
enum class GuardedStart { Open, StartFailed, Revoked };
// The RDP connection configures its lease before the microphone addin loads.
// Lookups and retirement belong to the exact physical connection generation.
bool ConfigureRdpSession(uint64_t sessionId, uint64_t connectionGeneration);
SessionLease FindRdpSession(uint64_t sessionId, uint64_t connectionGeneration);
void RetireRdpSession(uint64_t sessionId, uint64_t connectionGeneration);
GuardedStart AttachAndStart(SessionLease lease, const std::shared_ptr<MicCaptureStream>& stream,
                            const CaptureAdmission& admit);
bool CanSend(SessionLease lease);
void NoteOpenFailed(SessionLease lease, const CaptureAdmission& admit);

/** Detaches the stream (the caller closes it). */
void Detach(uint64_t sessionId, const MicCaptureStream* stream);
/** Records that the remote asked for the microphone but the stream could not be created. */
void NoteOpenFailed(uint64_t sessionId);

void SetMuted(uint64_t sessionId, bool muted);
bool IsMuted(uint64_t sessionId);
SessionMicState State(uint64_t sessionId);
/** Drops the session's record (called when the session ends). Attached streams are left to their owners. */
void Forget(uint64_t sessionId);

napi_value Init(napi_env env, napi_value exports);

} // namespace MicUplink

#endif // MIC_UPLINK_REGISTRY_H
