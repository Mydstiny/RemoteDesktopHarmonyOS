/**
 * rdp_tls_probe_policy_test.cpp - how a failed RDP TLS handshake is read.
 */

#include "test_runner.h"
#include "rdp/rdp_tls_probe_policy.h"

#include <cstdio>
#include <memory>

namespace {

unsigned long sslError(int reason) {
    return ERR_PACK(ERR_LIB_SSL, 0, reason);
}

RdpTlsProbePolicy::HandshakeFailure failure(int kind, unsigned long error, int sysErrno = 0) {
    RdpTlsProbePolicy::HandshakeFailure value;
    value.sslError = kind;
    value.opensslError = error;
    value.sysErrno = sysErrno;
    return value;
}

} // namespace

RDP_TEST_CASE(rdp_tls_alerts_and_reasons_are_read_from_the_error_code) {
    RDP_ASSERT(RdpTlsProbePolicy::alertOf(sslError(SSL_R_SSLV3_ALERT_HANDSHAKE_FAILURE)) == 40);
    RDP_ASSERT(RdpTlsProbePolicy::alertOf(sslError(SSL_R_TLSV1_ALERT_PROTOCOL_VERSION)) == 70);
    RDP_ASSERT(RdpTlsProbePolicy::alertOf(sslError(SSL_R_NO_SHARED_CIPHER)) == -1);
    RDP_ASSERT(RdpTlsProbePolicy::alertOf(0) == -1);
    RDP_ASSERT(RdpTlsProbePolicy::reasonOf(sslError(SSL_R_NO_SHARED_CIPHER)) == SSL_R_NO_SHARED_CIPHER);
    RDP_ASSERT(RdpTlsProbePolicy::reasonOf(0) == 0);
}

RDP_TEST_CASE(rdp_tls_legacy_retry_covers_refusals_and_a_peer_ending_the_handshake) {
    using RdpTlsProbePolicy::warrantsLegacyRetry;
    // Refusals inside TLS (version, ciphers, renegotiation).
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_SSL, sslError(SSL_R_TLSV1_ALERT_PROTOCOL_VERSION))));
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_SSL, sslError(SSL_R_SSLV3_ALERT_HANDSHAKE_FAILURE))));
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_SSL, sslError(SSL_R_UNSAFE_LEGACY_RENEGOTIATION_DISABLED))));
    // The peer closed or reset the connection mid-handshake (TLS 1.3 ClientHello intolerance).
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_SYSCALL, 0, 0)));
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_SYSCALL, 0, ECONNRESET)));
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_ZERO_RETURN, 0)));
    RDP_ASSERT(warrantsLegacyRetry(failure(SSL_ERROR_SSL, sslError(SSL_R_UNEXPECTED_EOF_WHILE_READING))));
    // Not: a timeout, a cancellation, or an unrelated failure.
    RdpTlsProbePolicy::HandshakeFailure timedOut = failure(SSL_ERROR_SYSCALL, 0, 0);
    timedOut.timedOut = true;
    RDP_ASSERT(!warrantsLegacyRetry(timedOut));
    RdpTlsProbePolicy::HandshakeFailure cancelled = failure(SSL_ERROR_SYSCALL, 0, ECONNRESET);
    cancelled.cancelled = true;
    RDP_ASSERT(!warrantsLegacyRetry(cancelled));
    RDP_ASSERT(!warrantsLegacyRetry(failure(SSL_ERROR_SYSCALL, 0, ETIMEDOUT)));
    RDP_ASSERT(!warrantsLegacyRetry(failure(SSL_ERROR_SSL, sslError(SSL_R_CERTIFICATE_VERIFY_FAILED))));
}

RDP_TEST_CASE(rdp_tls_legacy_failure_names_ciphers_this_client_cannot_offer) {
    using RdpTlsProbePolicy::legacyFailureMeansUnsupportedCiphers;
    RDP_ASSERT(legacyFailureMeansUnsupportedCiphers(sslError(SSL_R_SSLV3_ALERT_HANDSHAKE_FAILURE)));
    RDP_ASSERT(legacyFailureMeansUnsupportedCiphers(sslError(SSL_R_TLSV1_ALERT_INSUFFICIENT_SECURITY)));
    RDP_ASSERT(legacyFailureMeansUnsupportedCiphers(sslError(SSL_R_NO_SHARED_CIPHER)));
    RDP_ASSERT(!legacyFailureMeansUnsupportedCiphers(sslError(SSL_R_TLSV1_ALERT_PROTOCOL_VERSION)));
    RDP_ASSERT(!legacyFailureMeansUnsupportedCiphers(0));
}

RDP_TEST_CASE(rdp_tls_legacy_parameters_match_older_clients) {
    const uint64_t options = RdpTlsProbePolicy::legacyCompatOptions();
    RDP_ASSERT((options & SSL_OP_LEGACY_SERVER_CONNECT) != 0);
    RDP_ASSERT((options & SSL_OP_NO_TICKET) != 0);
    RDP_ASSERT((options & SSL_OP_NO_ENCRYPT_THEN_MAC) != 0);
    RDP_ASSERT((options & SSL_OP_NO_EXTENDED_MASTER_SECRET) != 0);
    RDP_ASSERT((options & SSL_OP_TLSEXT_PADDING) != 0);
    RDP_ASSERT(RdpTlsProbePolicy::kLegacyMinVersion == TLS1_VERSION);
    RDP_ASSERT(RdpTlsProbePolicy::kLegacyMaxVersion == TLS1_2_VERSION);
    RDP_ASSERT(std::string(RdpTlsProbePolicy::kLegacyCipherList) == "ALL:!aNULL:@SECLEVEL=0");
}

RDP_TEST_CASE(rdp_tls_default_probe_context_matches_freerdp_floor_and_keeps_stricter_defaults) {
    using RdpTlsProbePolicy::configureProbeContext;
    std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
        SSL_CTX_new(TLS_client_method()), &SSL_CTX_free);
    RDP_ASSERT(context != nullptr);
    RDP_ASSERT_EQ(SSL_CTX_set_min_proto_version(context.get(), TLS1_VERSION), 1);
    RDP_ASSERT_EQ(SSL_CTX_set_max_proto_version(context.get(), TLS1_2_VERSION), 1);
    SSL_CTX_set_security_level(context.get(), 1);
    const auto options = SSL_CTX_get_options(context.get());
    RDP_ASSERT(configureProbeContext(context.get(), false));
    RDP_ASSERT_EQ(SSL_CTX_get_min_proto_version(context.get()), TLS1_2_VERSION);
    RDP_ASSERT_EQ(SSL_CTX_get_max_proto_version(context.get()), TLS1_2_VERSION);
    RDP_ASSERT_EQ(SSL_CTX_get_security_level(context.get()), 2);
    RDP_ASSERT_EQ(SSL_CTX_get_options(context.get()), options);

    RDP_ASSERT_EQ(SSL_CTX_set_max_proto_version(context.get(), 0), 1);
    RDP_ASSERT_EQ(SSL_CTX_set_min_proto_version(context.get(), TLS1_3_VERSION), 1);
    SSL_CTX_set_security_level(context.get(), 3);
    RDP_ASSERT(configureProbeContext(context.get(), false));
    RDP_ASSERT_EQ(SSL_CTX_get_min_proto_version(context.get()), TLS1_3_VERSION);
    RDP_ASSERT_EQ(SSL_CTX_get_max_proto_version(context.get()), 0);
    RDP_ASSERT_EQ(SSL_CTX_get_security_level(context.get()), 3);
}

RDP_TEST_CASE(rdp_tls_legacy_probe_uses_the_permitted_versions_and_options) {
    std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
        SSL_CTX_new(TLS_client_method()), &SSL_CTX_free);
    RDP_ASSERT(context != nullptr);
    RDP_ASSERT(RdpTlsProbePolicy::configureProbeContext(context.get(), true));
    RDP_ASSERT_EQ(SSL_CTX_get_min_proto_version(context.get()), TLS1_VERSION);
    RDP_ASSERT_EQ(SSL_CTX_get_max_proto_version(context.get()), TLS1_2_VERSION);
    RDP_ASSERT_EQ(SSL_CTX_get_security_level(context.get()), 0);
    const auto options = RdpTlsProbePolicy::legacyCompatOptions();
    RDP_ASSERT_EQ(SSL_CTX_get_options(context.get()) & options, options);
}

RDP_TEST_CASE(rdp_tls_default_limits_reject_disjoint_version_bounds) {
    std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
        SSL_CTX_new(TLS_client_method()), &SSL_CTX_free);
    RDP_ASSERT(context != nullptr);
    RDP_ASSERT_EQ(SSL_CTX_set_min_proto_version(context.get(), TLS1_3_VERSION), 1);
    RDP_ASSERT_EQ(SSL_CTX_set_max_proto_version(context.get(), TLS1_3_VERSION), 1);
    const auto limits = RdpTlsProbePolicy::resolveDefaultTlsLimits(
        context.get(), {TLS1_2_VERSION, TLS1_2_VERSION, 4});
    RDP_ASSERT_EQ(limits.minimumVersion, TLS1_3_VERSION);
    RDP_ASSERT_EQ(limits.maximumVersion, TLS1_2_VERSION);
    RDP_ASSERT_EQ(limits.securityLevel, 4U);
    RDP_ASSERT(!limits.valid());
}

#ifdef USE_REAL_FREERDP
RDP_TEST_CASE(rdp_freerdp_default_tls_settings_keep_process_and_application_limits) {
    std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
        SSL_CTX_new(TLS_client_method()), &SSL_CTX_free);
    std::unique_ptr<rdpSettings, decltype(&freerdp_settings_free)> settings(
        freerdp_settings_new(0), &freerdp_settings_free);
    RDP_ASSERT(context != nullptr && settings != nullptr);
    RDP_ASSERT(RdpTlsProbePolicy::configureProbeContext(context.get(), false));
    const auto expectedMinimum = static_cast<uint16_t>(SSL_CTX_get_min_proto_version(context.get()));
    const auto expectedMaximum = static_cast<uint16_t>(SSL_CTX_get_max_proto_version(context.get()));
    const auto expectedSecurity = static_cast<uint32_t>(SSL_CTX_get_security_level(context.get()));
    RDP_ASSERT(RdpTlsProbePolicy::configureFreeRdpTlsSettings(settings.get(), false));
    const auto minimum = freerdp_settings_get_uint16(settings.get(), FreeRDP_TLSMinVersion);
    const auto maximum = freerdp_settings_get_uint16(settings.get(), FreeRDP_TLSMaxVersion);
    const auto security = freerdp_settings_get_uint32(settings.get(), FreeRDP_TlsSecLevel);
    RDP_ASSERT_EQ(minimum, expectedMinimum);
    RDP_ASSERT_EQ(maximum, expectedMaximum);
    RDP_ASSERT_EQ(security, expectedSecurity);
    RDP_ASSERT(freerdp_settings_get_string(settings.get(), FreeRDP_AllowedTlsCiphers) == nullptr);
    std::printf("[FreeRDP min=0x%04x max=0x%04x security=%u] ",
                static_cast<unsigned>(minimum), static_cast<unsigned>(maximum),
                static_cast<unsigned>(security));

    RDP_ASSERT(freerdp_settings_set_uint16(settings.get(), FreeRDP_TLSMaxVersion, expectedMinimum));
    RDP_ASSERT(freerdp_settings_set_uint32(settings.get(), FreeRDP_TlsSecLevel, expectedSecurity + 1));
    RDP_ASSERT(RdpTlsProbePolicy::configureFreeRdpTlsSettings(settings.get(), false));
    RDP_ASSERT_EQ(freerdp_settings_get_uint16(settings.get(), FreeRDP_TLSMaxVersion), expectedMinimum);
    RDP_ASSERT_EQ(freerdp_settings_get_uint32(settings.get(), FreeRDP_TlsSecLevel), expectedSecurity + 1);

    RDP_ASSERT(freerdp_settings_set_uint16(settings.get(), FreeRDP_TLSMaxVersion, TLS1_1_VERSION));
    RDP_ASSERT(!RdpTlsProbePolicy::configureFreeRdpTlsSettings(settings.get(), false));

    RDP_ASSERT(RdpTlsProbePolicy::configureFreeRdpTlsSettings(settings.get(), true));
    RDP_ASSERT_EQ(freerdp_settings_get_uint16(settings.get(), FreeRDP_TLSMinVersion), TLS1_VERSION);
    RDP_ASSERT_EQ(freerdp_settings_get_uint16(settings.get(), FreeRDP_TLSMaxVersion), TLS1_2_VERSION);
    RDP_ASSERT_EQ(freerdp_settings_get_uint32(settings.get(), FreeRDP_TlsSecLevel), 0U);
    RDP_ASSERT(std::string(freerdp_settings_get_string(settings.get(), FreeRDP_AllowedTlsCiphers)) ==
               RdpTlsProbePolicy::kLegacyCipherList);
}
#endif
