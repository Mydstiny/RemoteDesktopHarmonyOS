#ifndef REMOTEDESK_RDP_CONTROL_WAKE_H
#define REMOTEDESK_RDP_CONTROL_WAKE_H

#include <winpr/handle.h>
#include <winpr/synch.h>

// WinPR's POSIX event implementation requires manual reset. Consumers reset
// before draining queued work so any later producer signal survives the wait.
class RdpControlWake {
public:
    RdpControlWake() = default;
    RdpControlWake(const RdpControlWake&) = delete;
    RdpControlWake& operator=(const RdpControlWake&) = delete;
    ~RdpControlWake() {
        if (handle_) { (void)CloseHandle(handle_); }
    }

    HANDLE handle() const { return handle_; }
    void signal() const {
        if (handle_) { (void)SetEvent(handle_); }
    }
    void resetBeforeDrain() const {
        if (handle_) { (void)ResetEvent(handle_); }
    }

private:
    const HANDLE handle_ = CreateEvent(nullptr, TRUE, FALSE, nullptr);
};

#endif // REMOTEDESK_RDP_CONTROL_WAKE_H
