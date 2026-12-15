#ifndef VNC_RFB_PHASE_H
#define VNC_RFB_PHASE_H

/** Coarse RFB connection phase used for stable timeout codes and diagnostics. */
enum class VncHandshakePhase : int {
    Idle = 0,
    TcpConnect = 1,
    Tls = 2,
    Banner = 3,
    SecurityTypes = 4,
    Auth = 5,
    SecurityResult = 6,
    ServerInit = 7,
    FirstUpdate = 8,
    Streaming = 9,
};

/** Stable lowercase phase name (tcp_connect, tls, banner, ...). */
const char* vncHandshakePhaseName(VncHandshakePhase phase);

#endif
