#ifndef RDP_TLS_PROBE_POLICY_H
#define RDP_TLS_PROBE_POLICY_H

#include <algorithm>
#include <cerrno>
#include <cstdint>

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/tls1.h>

#ifdef USE_REAL_FREERDP
#include <freerdp/settings.h>
#include <memory>
#endif

/**
 * Shared TLS settings for certificate inspections and connections, plus
 * failure evidence for the credential-free legacy TLS retry.
 */
namespace RdpTlsProbePolicy {

/** Evidence flags (diagnostics, rdp_tls_failure bytes). */
constexpr int kPeerEndedHandshake = 1;
constexpr int kTimedOut = 2;
constexpr int kLegacyRetried = 4;
constexpr int kLegacyRetryOk = 8;
constexpr int kUnsupportedCiphers = 16;
constexpr int kUnsafeRenegotiation = 32;

struct HandshakeFailure {
    int sslError = SSL_ERROR_NONE;
    unsigned long opensslError = 0;
    int sysErrno = 0;
    bool timedOut = false;
    bool cancelled = false;
};

/** The OpenSSL reason of an SSL-library error; 0 for none or another library's error. */
inline int reasonOf(unsigned long opensslError) {
    return opensslError == 0 || ERR_GET_LIB(opensslError) != ERR_LIB_SSL ? 0 : ERR_GET_REASON(opensslError);
}

/** The TLS alert the peer sent (0-255), or -1 when the error is not a received alert. */
inline int alertOf(unsigned long opensslError) {
    if (opensslError == 0 || ERR_GET_LIB(opensslError) != ERR_LIB_SSL) {
        return -1;
    }
    const int reason = ERR_GET_REASON(opensslError);
    return reason >= SSL_AD_REASON_OFFSET && reason < SSL_AD_REASON_OFFSET + 256
        ? reason - SSL_AD_REASON_OFFSET : -1;
}

/** A refusal a host speaking TLS below our defaults (version, ciphers, keys, signatures) causes. */
inline bool isLegacyRefusalReason(int reason) {
    switch (reason) {
        case SSL_R_TLSV1_ALERT_PROTOCOL_VERSION:
        case SSL_R_UNSUPPORTED_PROTOCOL:
        case SSL_R_NO_PROTOCOLS_AVAILABLE:
        case SSL_R_VERSION_TOO_LOW:
        case SSL_R_SSLV3_ALERT_HANDSHAKE_FAILURE:
        case SSL_R_TLSV1_ALERT_INSUFFICIENT_SECURITY:
        case SSL_R_NO_SHARED_CIPHER:
        case SSL_R_NO_CIPHERS_AVAILABLE:
        case SSL_R_DH_KEY_TOO_SMALL:
        case SSL_R_EE_KEY_TOO_SMALL:
        case SSL_R_CA_KEY_TOO_SMALL:
        case SSL_R_CA_MD_TOO_WEAK:
        case SSL_R_LEGACY_SIGALG_DISALLOWED_OR_UNSUPPORTED:
        case SSL_R_NO_SUITABLE_SIGNATURE_ALGORITHM:
        case SSL_R_UNSAFE_LEGACY_RENEGOTIATION_DISABLED:
            return true;
        default:
            return false;
    }
}

/**
 * The peer closed or reset the connection in the middle of the handshake
 * (no alert): typical of old TLS stacks that cannot parse a TLS 1.3
 * ClientHello or one of its extensions. Timeouts and cancellations are not.
 */
inline bool peerEndedHandshake(const HandshakeFailure& failure) {
    if (failure.timedOut || failure.cancelled) {
        return false;
    }
    if (failure.sslError == SSL_ERROR_ZERO_RETURN) {
        return true;
    }
    if (failure.sslError == SSL_ERROR_SYSCALL) {
        return failure.sysErrno == 0 || failure.sysErrno == ECONNRESET ||
            failure.sysErrno == EPIPE || failure.sysErrno == ECONNABORTED;
    }
#ifdef SSL_R_UNEXPECTED_EOF_WHILE_READING
    if (failure.sslError == SSL_ERROR_SSL &&
        reasonOf(failure.opensslError) == SSL_R_UNEXPECTED_EOF_WHILE_READING) {
        return true;
    }
#endif
    return false;
}

/** Whether retrying with the legacy parameters can reach a host the default handshake could not. */
inline bool warrantsLegacyRetry(const HandshakeFailure& failure) {
    if (failure.timedOut || failure.cancelled) {
        return false;
    }
    return (failure.sslError == SSL_ERROR_SSL && isLegacyRefusalReason(reasonOf(failure.opensslError))) ||
        peerEndedHandshake(failure);
}

/**
 * Even the legacy parameters found no common cipher: the host only offers
 * suites this client cannot provide (3DES, RC4 or DHE key exchange).
 */
inline bool legacyFailureMeansUnsupportedCiphers(unsigned long legacyError) {
    const int reason = reasonOf(legacyError);
    const int alert = alertOf(legacyError);
    return reason == SSL_R_NO_SHARED_CIPHER || reason == SSL_R_NO_CIPHERS_AVAILABLE ||
        alert == SSL3_AD_HANDSHAKE_FAILURE || alert == TLS1_AD_INSUFFICIENT_SECURITY;
}

/**
 * The legacy-TLS parameters, mirroring how older clients (mstsc) talk to
 * old servers: TLS 1.0-1.2 only (no TLS 1.3 ClientHello), security level 0,
 * every compiled cipher, servers without RFC 5746 secure renegotiation
 * accepted, and none of the extensions old stacks reject. FreeRDP patch 0006
 * applies the same options when the connection runs at security level 0.
 */
inline uint64_t legacyCompatOptions() {
    uint64_t options = 0;
#ifdef SSL_OP_LEGACY_SERVER_CONNECT
    options |= SSL_OP_LEGACY_SERVER_CONNECT;
#endif
#ifdef SSL_OP_NO_TICKET
    options |= SSL_OP_NO_TICKET;
#endif
#ifdef SSL_OP_NO_ENCRYPT_THEN_MAC
    options |= SSL_OP_NO_ENCRYPT_THEN_MAC;
#endif
#ifdef SSL_OP_NO_EXTENDED_MASTER_SECRET
    options |= SSL_OP_NO_EXTENDED_MASTER_SECRET;
#endif
#ifdef SSL_OP_TLSEXT_PADDING
    options |= SSL_OP_TLSEXT_PADDING;
#endif
    return options;
}

// The shipping FreeRDP client starts at TLS 1.2 and 112-bit security.
constexpr int kDefaultMinVersion = TLS1_2_VERSION;
constexpr int kDefaultSecurityLevel = 2;
constexpr int kLegacyMinVersion = TLS1_VERSION;
constexpr int kLegacyMaxVersion = TLS1_2_VERSION;
constexpr int kLegacySecurityLevel = 0;
/** Every compiled cipher except anonymous ones (no certificate, which FreeRDP refuses anyway). */
constexpr const char* kLegacyCipherList = "ALL:!aNULL:@SECLEVEL=0";

struct DefaultTlsLimits {
    uint16_t minimumVersion = kDefaultMinVersion;
    uint16_t maximumVersion = 0;
    uint32_t securityLevel = kDefaultSecurityLevel;

    bool valid() const { return maximumVersion == 0 || minimumVersion <= maximumVersion; }
};

inline DefaultTlsLimits resolveDefaultTlsLimits(SSL_CTX* context, DefaultTlsLimits configured = {}) {
    const auto systemMin = static_cast<uint16_t>(SSL_CTX_get_min_proto_version(context));
    const auto systemMax = static_cast<uint16_t>(SSL_CTX_get_max_proto_version(context));
    const auto systemSecurity = static_cast<uint32_t>(SSL_CTX_get_security_level(context));
    configured.minimumVersion = std::max(
        {static_cast<uint16_t>(kDefaultMinVersion), configured.minimumVersion, systemMin});
    configured.securityLevel = std::max(
        {static_cast<uint32_t>(kDefaultSecurityLevel), configured.securityLevel, systemSecurity});
    // Zero represents no explicit maximum. Intersect nonzero upper limits.
    if (configured.maximumVersion == 0 || (systemMax != 0 && systemMax < configured.maximumVersion)) {
        configured.maximumVersion = systemMax;
    }
    return configured;
}

/** Configure a credential-free inspection with the corresponding client profile. */
inline bool configureProbeContext(SSL_CTX* context, bool legacyTls) {
    if (!legacyTls) {
        const auto limits = resolveDefaultTlsLimits(context);
        if (!limits.valid() || SSL_CTX_set_min_proto_version(context, limits.minimumVersion) != 1 ||
            SSL_CTX_set_max_proto_version(context, limits.maximumVersion) != 1) {
            return false;
        }
        SSL_CTX_set_security_level(context, static_cast<int>(limits.securityLevel));
        return true;
    }

    SSL_CTX_set_security_level(context, kLegacySecurityLevel);
    if (SSL_CTX_set_min_proto_version(context, kLegacyMinVersion) != 1 ||
        SSL_CTX_set_max_proto_version(context, kLegacyMaxVersion) != 1 ||
        SSL_CTX_set_cipher_list(context, kLegacyCipherList) != 1) {
        return false;
    }
    SSL_CTX_set_options(context, legacyCompatOptions());
    return true;
}

#ifdef USE_REAL_FREERDP
static_assert(kDefaultSecurityLevel == FREERDP_TLS_SECLEVEL_112BIT);

inline bool configureFreeRdpTlsSettings(rdpSettings* settings, bool legacyTls) {
    if (legacyTls) {
        // FreeRDP patch 0006 applies the legacy compatibility options at level 0.
        return freerdp_settings_set_uint16(settings, FreeRDP_TLSMinVersion, kLegacyMinVersion) &&
            freerdp_settings_set_uint16(settings, FreeRDP_TLSMaxVersion, kLegacyMaxVersion) &&
            freerdp_settings_set_uint32(settings, FreeRDP_TlsSecLevel, kLegacySecurityLevel) &&
            freerdp_settings_set_string(settings, FreeRDP_AllowedTlsCiphers, kLegacyCipherList);
    }

    // FreeRDP creates its own SSL_CTX and then overrides these three fields.
    // Capture the process defaults on a context with no socket before that override.
    const std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
        SSL_CTX_new(TLS_client_method()), &SSL_CTX_free);
    if (!context) {
        return false;
    }
    const auto limits = resolveDefaultTlsLimits(context.get(), {
        freerdp_settings_get_uint16(settings, FreeRDP_TLSMinVersion),
        freerdp_settings_get_uint16(settings, FreeRDP_TLSMaxVersion),
        freerdp_settings_get_uint32(settings, FreeRDP_TlsSecLevel),
    });
    return limits.valid() &&
        freerdp_settings_set_uint16(settings, FreeRDP_TLSMinVersion, limits.minimumVersion) &&
        freerdp_settings_set_uint16(settings, FreeRDP_TLSMaxVersion, limits.maximumVersion) &&
        freerdp_settings_set_uint32(settings, FreeRDP_TlsSecLevel, limits.securityLevel);
}
#endif

} // namespace RdpTlsProbePolicy

#endif // RDP_TLS_PROBE_POLICY_H
