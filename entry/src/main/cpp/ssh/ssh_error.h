#ifndef SSH_ERROR_H
#define SSH_ERROR_H

#include "ssh_route_policy.h"

// SSH adapter and auxiliary-operation errors. Keep the values stable because
// ArkTS surfaces them as part of the native operation contract.
enum SshError {
    ERR_SSH_SUCCESS             =  0,

    // TCP layer (-1x)
    ERR_SSH_SOCKET_CREATE       = -11,
    ERR_SSH_SOCKET_CONNECT      = -12,
    ERR_SSH_CONNECT_TIMEOUT     = -13,
    ERR_SSH_DNS_RESOLVE         = -14,
    ERR_SSH_BANNER_INVALID      = -15,
    ERR_SSH_PROXY_INVALID       = -16,
    ERR_SSH_PROXY_AUTH          = -17,
    ERR_SSH_PROXY_FAILED        = -18,
    ERR_SSH_PROXY_UNSUPPORTED   = kSshProxyUnsupportedError,

    // SSH protocol layer (-2x)
    ERR_SSH_SESSION_INIT        = -21,
    ERR_SSH_KEX_FAILED          = -22,
    ERR_SSH_KEX_TIMEOUT         = -23,
    ERR_SSH_HOSTKEY_MISMATCH    = -24,
    // The server and this host's algorithm lists share no key exchange, host-key, cipher, MAC or compression
    // method (libssh2 LIBSSH2_ERROR_KEX_FAILURE during the handshake). ArkTS points to 「兼容老旧设备」.
    ERR_SSH_ALGORITHM_MISMATCH  = -25,

    // Authentication layer (-3x)
    ERR_SSH_AUTH_FAILED         = -31,
    ERR_SSH_AUTH_TIMEOUT        = -32,
    ERR_SSH_AUTH_METHODS        = -33,
    ERR_SSH_AUTH_PARTIAL        = -34,
    ERR_SSH_AUTH_CANCELLED      = -35,

    // Channel layer (-4x)
    ERR_SSH_CHANNEL_OPEN        = -41,
    ERR_SSH_CHANNEL_CLOSED      = -42,
    ERR_SSH_PTY_FAILED          = -43,
    ERR_SSH_SHELL_FAILED        = -44,
    ERR_SSH_COMMAND_TIMEOUT     = -45,
    ERR_SSH_SUBSYSTEM_FAILED    = -46,

    // Data-transfer layer (-5x)
    ERR_SSH_READ_FAILED         = -51,
    ERR_SSH_WRITE_FAILED        = -52,
    ERR_SSH_SESSION_CLOSED      = -53,
    ERR_SSH_OUTPUT_LIMIT        = -54,
    ERR_SSH_REACTOR_QUEUE_FULL  = -55,
    ERR_SSH_SFTP_DURABILITY_UNSUPPORTED = -56,
    ERR_SSH_SESSION_STALE       = -57,
    // No SFTP subsystem and no usable SCP/shell fallback (or fallback disabled
    // by the host's "SFTP only" setting). Distinct from channel/network errors.
    ERR_SSH_SFTP_UNAVAILABLE    = -58,
    ERR_SSH_SFTP_CANCELLED      = -59,

    // Extended transport diagnostics (-6x). These values are appended rather
    // than inserted into the legacy groups because ArkTS persists and reports
    // the numeric native contract.
    ERR_SSH_DNS_TIMEOUT         = -61,
    ERR_SSH_DNS_CANCELLED       = -62,
    ERR_SSH_DNS_RESOURCE_EXHAUSTED = -63,
    ERR_SSH_CONNECT_CANCELLED   = -64,
    ERR_SSH_CONNECT_REFUSED     = -65,
    ERR_SSH_CONNECT_NO_ROUTE    = -66,
    ERR_SSH_SFTP_DIRECTORY_LIMIT = -67,

    // SSH over RustDesk (-7x..-8x). The RustDesk channel layer's own codes (-1..-30) are mapped onto these in
    // ssh_rustdesk_tunnel_policy.h; the numbers are appended, never reused.
    ERR_SSH_RD_FAILED               = -70,  // route, key exchange, protocol or internal failure on the RustDesk side
    ERR_SSH_RD_PEER_UNAVAILABLE     = -71,  // ID unknown or offline
    ERR_SSH_RD_AUTH_FAILED          = -72,  // RustDesk device password rejected
    ERR_SSH_RD_APPROVAL_FAILED      = -73,  // the device's user declined, or nobody answered in time
    ERR_SSH_RD_NO_TUNNEL_PERMISSION = -74,  // "No permission of IP tunneling"
    ERR_SSH_RD_TARGET_UNREACHABLE   = -75,  // RustDesk connected, the device could not reach the SSH target
    ERR_SSH_RD_CONNECTION_REFUSED   = -76,  // "Connection not allowed"
    ERR_SSH_RD_TOO_MANY_CONNECTIONS = -77,  // per-device / total limit of the channel layer
    ERR_SSH_RD_NEEDS_INTERACTION    = -78,  // a helper operation hit a question it may not ask
    ERR_SSH_RD_PLAIN_NOT_ACKNOWLEDGED = -79,  // unencrypted channel, credentials not yet allowed
    ERR_SSH_RD_UNAVAILABLE          = -80,  // not offered by this build, or no consumer in the library
    ERR_SSH_RD_LOGIN_LOCKED         = -81,  // too many wrong attempts; try later
    ERR_SSH_RD_ROUTE_INVALID        = -82,  // the route handoff violates the placeholder/target rules
    ERR_SSH_RD_NO_BANNER            = -83,  // the tunnel is up but the target sent no SSH identification
};

#endif // SSH_ERROR_H
