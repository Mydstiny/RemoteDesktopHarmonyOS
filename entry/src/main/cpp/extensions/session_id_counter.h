#pragma once

// The one process-wide counter of native session ids. Desktop sessions, SSH sessions and every RustDesk channel
// connection (SSH tunnels, terminals) draw from it, because the id is also the key of the RustDesk session-level
// connect cancellation table (rustdesk_cancel_pending_connect_for_session): two live connections with the same id
// would cancel each other. Never wraps in practice (2^31 ids); an id is never reused within a process.

#include <atomic>

inline std::atomic<int>& NativeSessionIdCounter() {
    static std::atomic<int> counter {1};
    return counter;
}

/** The next unused id (>= 1). */
inline int AllocateNativeSessionId() {
    return NativeSessionIdCounter().fetch_add(1, std::memory_order_acq_rel);
}
