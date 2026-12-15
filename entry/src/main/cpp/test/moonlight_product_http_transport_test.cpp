/** Real-socket Moonlight transport tests. The host side mirrors Sunshine's TLS setup. */
#include "moonlight/runtime/MoonlightProductHttpTransport.h"
#include "test_runner.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {

using namespace remotedesk::moonlight;
using namespace std::chrono_literals;

const std::string OWNER(64U, 'd');
const std::string RESPONSE_BODY = "<root status_code=\"200\"/>";

class IdentityBackend final : public MoonlightIdentityBackend {
public:
    MoonlightIdentityCapability capability() const noexcept override {
        MoonlightIdentityCapability value;
        value.status = MoonlightIdentityCapabilityStatus::RuntimeReady;
        value.storageMode = MoonlightIdentityStorageMode::HuksWrappedPkcs8;
        value.huksApiLinked = true;
        value.assetApiLinked = true;
        value.wrappedPkcs8Ready = true;
        value.encryptedBlobAtomic = true;
        value.secureBufferPageLockSupported = true;
        return value;
    }

    MoonlightIdentityBackendLoadResult load(const std::string& alias) noexcept override {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto iterator = records_.find(alias);
        if (iterator == records_.end()) {
            return {MoonlightIdentityBackendCode::NotFound, nullptr};
        }
        auto record = std::make_unique<MoonlightIdentityStoredRecord>();
        record->metadata = iterator->second.metadata;
        record->certificateDer = iterator->second.certificateDer;
        record->certificatePem = iterator->second.certificatePem;
        record->privateKeyPkcs8 = MoonlightSecureBuffer(iterator->second.privateKey);
        return {MoonlightIdentityBackendCode::Ok, std::move(record)};
    }

    MoonlightIdentityBackendCode store(const MoonlightIdentityStoredRecord& record,
                                       bool) noexcept override {
        std::lock_guard<std::mutex> lock(mutex_);
        Stored stored;
        stored.metadata = record.metadata;
        stored.certificateDer = record.certificateDer;
        stored.certificatePem = record.certificatePem;
        stored.privateKey.assign(record.privateKeyPkcs8.data(),
                                 record.privateKeyPkcs8.data() + record.privateKeyPkcs8.size());
        records_[record.metadata.localSecureStoreRef] = std::move(stored);
        return MoonlightIdentityBackendCode::Ok;
    }

    MoonlightIdentityBackendCode erase(const std::string&) noexcept override {
        return MoonlightIdentityBackendCode::Ok;
    }

    MoonlightIdentityBackendListResult list(const std::string&) noexcept override {
        MoonlightIdentityBackendListResult result;
        result.code = MoonlightIdentityBackendCode::Ok;
        return result;
    }

private:
    struct Stored final {
        MoonlightIdentityMetadata metadata;
        std::vector<std::uint8_t> certificateDer;
        std::string certificatePem;
        std::vector<std::uint8_t> privateKey;
    };
    std::mutex mutex_;
    std::map<std::string, Stored> records_;
};

std::string hexOf(const unsigned char* bytes, unsigned int size) {
    static constexpr char kHex[] = "0123456789abcdef";
    std::string result;
    for (unsigned int index = 0; index < size; ++index) {
        result.push_back(kHex[bytes[index] >> 4U]);
        result.push_back(kHex[bytes[index] & 0x0fU]);
    }
    return result;
}

std::string fingerprintOf(X509* certificate) {
    std::array<unsigned char, EVP_MAX_MD_SIZE> digest{};
    unsigned int size = 0;
    return certificate != nullptr &&
            X509_digest(certificate, EVP_sha256(), digest.data(), &size) == 1
        ? hexOf(digest.data(), size)
        : std::string();
}

struct HostCertificate final {
    std::unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> key{nullptr, EVP_PKEY_free};
    std::unique_ptr<X509, decltype(&X509_free)> certificate{nullptr, X509_free};
    std::string fingerprint;
};

HostCertificate makeHostCertificate(long notBeforeSeconds, long notAfterSeconds) {
    HostCertificate result;
    result.key.reset(EVP_RSA_gen(2048U));
    result.certificate.reset(X509_new());
    X509* certificate = result.certificate.get();
    (void)X509_set_version(certificate, 2);
    (void)ASN1_INTEGER_set(X509_get_serialNumber(certificate), 7);
    (void)X509_gmtime_adj(X509_getm_notBefore(certificate), notBeforeSeconds);
    (void)X509_gmtime_adj(X509_getm_notAfter(certificate), notAfterSeconds);
    X509_NAME* name = X509_get_subject_name(certificate);
    (void)X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC,
                                     reinterpret_cast<const unsigned char*>("Sunshine Gamestream Host"),
                                     -1, -1, 0);
    (void)X509_set_issuer_name(certificate, name);
    (void)X509_set_pubkey(certificate, result.key.get());
    (void)X509_sign(certificate, result.key.get(), EVP_sha256());
    result.fingerprint = fingerprintOf(certificate);
    return result;
}

const HostCertificate& currentHostCertificate() {
    static const HostCertificate certificate = makeHostCertificate(-3600L, 3600L * 24L * 365L);
    return certificate;
}

enum class HostBehavior : std::uint8_t { Tls, PlainHttp, SilentAfterAccept, GarbageBytes };

// One-connection loopback host. It asks for a client certificate the way
// Sunshine's HTTPS server does, and records what the client actually sent.
class LoopbackHost final {
public:
    LoopbackHost(HostBehavior behavior, int tlsVersion, const HostCertificate& certificate)
        : behavior_(behavior), tlsVersion_(tlsVersion), certificate_(certificate) {
        listener_ = ::socket(AF_INET, SOCK_STREAM, 0);
        sockaddr_in address{};
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        (void)::bind(listener_, reinterpret_cast<const sockaddr*>(&address), sizeof(address));
        (void)::listen(listener_, 1);
        socklen_t length = sizeof(address);
        (void)::getsockname(listener_, reinterpret_cast<sockaddr*>(&address), &length);
        port_ = ntohs(address.sin_port);
        thread_ = std::thread([this]() { run(); });
    }

    ~LoopbackHost() {
        stop_.store(true);
        if (thread_.joinable()) { thread_.join(); }
        ::close(listener_);
    }

    LoopbackHost(const LoopbackHost&) = delete;
    LoopbackHost& operator=(const LoopbackHost&) = delete;

    std::uint16_t port() const noexcept { return port_; }

    // Waits for the connection to finish, so the recorded facts are final.
    void finish() {
        stop_.store(true);
        if (thread_.joinable()) { thread_.join(); }
    }

    bool clientSpoke = false;
    bool clientCertificateMessageSeen = false;
    bool handshakeCompleted = false;
    std::string clientCertificateFingerprint;
    std::string request;

private:
    static void onMessage(int writeP, int, int contentType, const void* data, std::size_t size,
                          SSL*, void* argument) {
        auto* host = static_cast<LoopbackHost*>(argument);
        if (writeP == 0 && contentType == SSL3_RT_HANDSHAKE && size > 0U &&
            static_cast<const unsigned char*>(data)[0] == SSL3_MT_CERTIFICATE) {
            host->clientCertificateMessageSeen = true;
        }
    }

    bool waitReadable(int descriptor) const {
        while (!stop_.load()) {
            struct pollfd state { descriptor, POLLIN, 0 };
            const int result = ::poll(&state, 1, 10);
            if (result > 0) { return true; }
            if (result < 0 && errno != EINTR) { return false; }
        }
        return false;
    }

    void run() {
        if (!waitReadable(listener_)) { return; }
        const int connection = ::accept(listener_, nullptr, nullptr);
        if (connection < 0) { return; }
#if defined(SO_NOSIGPIPE)
        const int enabled = 1;
        (void)::setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled));
#endif
        const timeval timeout { 5, 0 };
        (void)::setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        (void)::setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
        serve(connection);
        ::close(connection);
    }

    void serve(int connection) {
        if (behavior_ == HostBehavior::SilentAfterAccept) {
            while (!stop_.load()) { std::this_thread::sleep_for(5ms); }
            return;
        }
        char peek = 0;
        clientSpoke = ::recv(connection, &peek, 1, MSG_PEEK) == 1;
        if (!clientSpoke) { return; }
        if (behavior_ == HostBehavior::GarbageBytes) {
            static constexpr char kNotTls[] = "this is not a TLS record at all\r\n";
            (void)::send(connection, kNotTls, sizeof(kNotTls) - 1U, 0);
            return;
        }
        if (behavior_ == HostBehavior::PlainHttp) {
            char buffer[4096];
            while (request.find("\r\n\r\n") == std::string::npos) {
                const auto count = ::recv(connection, buffer, sizeof(buffer), 0);
                if (count <= 0) { return; }
                request.append(buffer, static_cast<std::size_t>(count));
            }
            const std::string response = responseText();
            (void)::send(connection, response.data(), response.size(), 0);
            return;
        }
        serveTls(connection);
    }

    void serveTls(int connection) {
        const std::unique_ptr<SSL_CTX, decltype(&SSL_CTX_free)> context(
            SSL_CTX_new(TLS_server_method()), SSL_CTX_free);
        (void)SSL_CTX_set_min_proto_version(context.get(), tlsVersion_);
        (void)SSL_CTX_set_max_proto_version(context.get(), tlsVersion_);
        (void)SSL_CTX_use_certificate(context.get(), certificate_.certificate.get());
        (void)SSL_CTX_use_PrivateKey(context.get(), certificate_.key.get());
        // Sunshine accepts any certificate here and judges it after the
        // connection is up, so that it can answer with an XML error.
        SSL_CTX_set_verify(context.get(),
                           SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT |
                               SSL_VERIFY_CLIENT_ONCE,
                           [](int, X509_STORE_CTX*) { return 1; });
        const std::unique_ptr<SSL, decltype(&SSL_free)> ssl(SSL_new(context.get()), SSL_free);
        SSL_set_msg_callback(ssl.get(), onMessage);
        SSL_set_msg_callback_arg(ssl.get(), this);
        (void)SSL_set_fd(ssl.get(), connection);
        handshakeCompleted = SSL_accept(ssl.get()) == 1;
        if (!handshakeCompleted) {
            ERR_clear_error();
            return;
        }
        const std::unique_ptr<X509, decltype(&X509_free)> peer(
            SSL_get1_peer_certificate(ssl.get()), X509_free);
        clientCertificateFingerprint = fingerprintOf(peer.get());
        char buffer[4096];
        while (request.find("\r\n\r\n") == std::string::npos) {
            const int count = SSL_read(ssl.get(), buffer, sizeof(buffer));
            if (count <= 0) {
                ERR_clear_error();
                return;
            }
            request.append(buffer, static_cast<std::size_t>(count));
        }
        const std::string response = responseText();
        (void)SSL_write(ssl.get(), response.data(), static_cast<int>(response.size()));
        (void)SSL_shutdown(ssl.get());
        ERR_clear_error();
    }

    static std::string responseText() {
        return "HTTP/1.1 200 OK\r\nContent-Type: application/xml\r\nContent-Length: " +
            std::to_string(RESPONSE_BODY.size()) + "\r\nConnection: close\r\n\r\n" + RESPONSE_BODY;
    }

    const HostBehavior behavior_;
    const int tlsVersion_;
    const HostCertificate& certificate_;
    int listener_ = -1;
    std::uint16_t port_ = 0;
    std::atomic<bool> stop_{false};
    std::thread thread_;
};

struct ClientFixture final {
    std::unique_ptr<MoonlightSecureIdentity> identity;
    MoonlightIdentityLease lease;
    std::string certificateFingerprint;

    ClientFixture() {
        identity = std::make_unique<MoonlightSecureIdentity>(
            std::make_unique<IdentityBackend>(), []() { return 1760000000000ULL; });
        const MoonlightIdentityScope scope { OWNER, "install-transport-01" };
        (void)identity->ensure(scope, {1U, 2U, 3U});
        auto acquired = identity->acquire(scope, {4U, 5U, 6U});
        lease = std::move(acquired.lease);
        const auto& der = lease.certificateDer();
        std::array<unsigned char, EVP_MAX_MD_SIZE> digest{};
        unsigned int size = 0;
        (void)EVP_Digest(der.data(), der.size(), digest.data(), &size, EVP_sha256(), nullptr);
        certificateFingerprint = hexOf(digest.data(), size);
    }

    MoonlightHttpsBindingLookup pinnedTo(std::string fingerprint) {
        return [this, fingerprint = std::move(fingerprint)](const MoonlightHostRequestKey&) {
            MoonlightHttpsRequestBinding binding;
            binding.certificateSha256 = fingerprint;
            binding.borrowedIdentity = &lease;
            return std::optional<MoonlightHttpsRequestBinding>(std::move(binding));
        };
    }
};

MoonlightTransportOutcome send(const MoonlightHttpsBindingLookup& bindings, std::uint16_t port,
                               MoonlightHostScheme scheme = MoonlightHostScheme::Https,
                               std::chrono::milliseconds setupBudget = 3000ms,
                               std::chrono::milliseconds overall = 8000ms) {
    const bool https = scheme == MoonlightHostScheme::Https;
    const MoonlightTransportRequest request(
        MoonlightHostRequestKey{1U, 2U, 3U}, MoonlightHostOperation::ServerInfo, scheme,
        MoonlightHostAddressFamily::Ipv4, "127.0.0.1", "127.0.0.1", port, "/serverinfo",
        std::string(https ? "https" : "http") + "://127.0.0.1:" + std::to_string(port) +
            "/serverinfo?uniqueid=0123456789ABCDEF",
        https, https, 64U * 1024U, setupBudget);
    const auto transport = createMoonlightProductHttpTransport(bindings);
    return transport->execute(request, std::chrono::steady_clock::now() + overall, {});
}

} // namespace

RDP_TEST_CASE(moonlight_transport_pin_match_sends_client_certificate_and_gets_response) {
    ClientFixture client;
    for (const int version : {TLS1_2_VERSION, TLS1_3_VERSION}) {
        LoopbackHost host(HostBehavior::Tls, version, currentHostCertificate());
        const auto outcome = send(client.pinnedTo(currentHostCertificate().fingerprint), host.port());
        host.finish();
        RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::None);
        RDP_ASSERT_EQ(outcome.stage, MoonlightTransportStage::Complete);
        RDP_ASSERT_EQ(outcome.sendState, MoonlightTransportSendState::ConfirmedResponse);
        RDP_ASSERT(outcome.body == RESPONSE_BODY);
        RDP_ASSERT(host.handshakeCompleted);
        RDP_ASSERT(host.clientCertificateMessageSeen);
        RDP_ASSERT(host.clientCertificateFingerprint == client.certificateFingerprint);
        RDP_ASSERT(host.request.rfind("GET /serverinfo?uniqueid=", 0U) == 0U);
    }
}

RDP_TEST_CASE(moonlight_transport_pin_mismatch_rejects_before_client_certificate_is_sent) {
    ClientFixture client;
    const HostCertificate& stranger = currentHostCertificate();
    const std::string pairedFingerprint(64U, 'a');
    RDP_ASSERT(stranger.fingerprint != pairedFingerprint);
    for (const int version : {TLS1_2_VERSION, TLS1_3_VERSION}) {
        LoopbackHost host(HostBehavior::Tls, version, stranger);
        const auto outcome = send(client.pinnedTo(pairedFingerprint), host.port());
        host.finish();
        RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::TrustConflict);
        RDP_ASSERT_EQ(outcome.stage, MoonlightTransportStage::Tls);
        RDP_ASSERT_EQ(outcome.sendState, MoonlightTransportSendState::NotSent);
        RDP_ASSERT(host.clientSpoke);
        RDP_ASSERT(!host.clientCertificateMessageSeen);
        RDP_ASSERT(host.clientCertificateFingerprint.empty());
        RDP_ASSERT(host.request.empty());
        RDP_ASSERT_EQ(ERR_peek_error(), 0UL);
    }
}

// HTTPS port fallback retries on the same thread right after a pin rejection.
RDP_TEST_CASE(moonlight_transport_pin_rejection_does_not_disturb_the_next_request) {
    ClientFixture client;
    {
        LoopbackHost stranger(HostBehavior::Tls, TLS1_2_VERSION, currentHostCertificate());
        const auto rejected = send(client.pinnedTo(std::string(64U, 'a')), stranger.port());
        RDP_ASSERT_EQ(rejected.error, MoonlightTransportError::TrustConflict);
    }
    LoopbackHost paired(HostBehavior::Tls, TLS1_2_VERSION, currentHostCertificate());
    const auto outcome = send(client.pinnedTo(currentHostCertificate().fingerprint), paired.port());
    RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::None);
    RDP_ASSERT(outcome.body == RESPONSE_BODY);
}

RDP_TEST_CASE(moonlight_transport_pin_ignores_certificate_validity_like_sunshine_needs) {
    ClientFixture client;
    const HostCertificate expired = makeHostCertificate(-3600L * 48L, -3600L * 24L);
    for (const int version : {TLS1_2_VERSION, TLS1_3_VERSION}) {
        LoopbackHost host(HostBehavior::Tls, version, expired);
        const auto outcome = send(client.pinnedTo(expired.fingerprint), host.port());
        RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::None);
        RDP_ASSERT(outcome.body == RESPONSE_BODY);
    }
}

RDP_TEST_CASE(moonlight_transport_missing_trust_material_never_starts_tls) {
    ClientFixture client;
    const MoonlightHttpsBindingLookup noBinding = [](const MoonlightHostRequestKey&) {
        return std::optional<MoonlightHttpsRequestBinding>();
    };
    const MoonlightHttpsBindingLookup noIdentity = [](const MoonlightHostRequestKey&) {
        MoonlightHttpsRequestBinding binding;
        binding.certificateSha256 = std::string(64U, 'a');
        return std::optional<MoonlightHttpsRequestBinding>(std::move(binding));
    };
    for (const MoonlightHttpsBindingLookup& bindings :
         {noBinding, noIdentity, client.pinnedTo(std::string())}) {
        LoopbackHost host(HostBehavior::Tls, TLS1_2_VERSION, currentHostCertificate());
        const auto outcome = send(bindings, host.port());
        host.finish();
        RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::TrustConflict);
        RDP_ASSERT_EQ(outcome.stage, MoonlightTransportStage::Tls);
        RDP_ASSERT(!host.clientSpoke);
    }
}

RDP_TEST_CASE(moonlight_transport_non_tls_host_stays_a_chain_failure_not_a_pin_conflict) {
    ClientFixture client;
    LoopbackHost host(HostBehavior::GarbageBytes, TLS1_2_VERSION, currentHostCertificate());
    const auto outcome = send(client.pinnedTo(currentHostCertificate().fingerprint), host.port());
    host.finish();
    RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::TlsChainFailure);
    RDP_ASSERT_EQ(ERR_peek_error(), 0UL);
}

RDP_TEST_CASE(moonlight_transport_setup_budget_bounds_a_silent_https_port) {
    ClientFixture client;
    const auto bindings = client.pinnedTo(currentHostCertificate().fingerprint);
    {
        LoopbackHost host(HostBehavior::SilentAfterAccept, TLS1_2_VERSION, currentHostCertificate());
        const auto started = std::chrono::steady_clock::now();
        const auto outcome = send(bindings, host.port(), MoonlightHostScheme::Https, 200ms, 8000ms);
        const auto elapsed = std::chrono::steady_clock::now() - started;
        // Out of setup budget means "try the next port", not "out of time".
        RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::ConnectFailure);
        RDP_ASSERT_EQ(outcome.stage, MoonlightTransportStage::Tls);
        RDP_ASSERT(elapsed >= 150ms);
        RDP_ASSERT(elapsed < 4000ms);
    }
    {
        LoopbackHost host(HostBehavior::SilentAfterAccept, TLS1_2_VERSION, currentHostCertificate());
        const auto outcome = send(bindings, host.port(), MoonlightHostScheme::Https, 5000ms, 200ms);
        RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::Timeout);
    }
}

RDP_TEST_CASE(moonlight_transport_plain_http_does_not_consult_tls_bindings) {
    bool consulted = false;
    const MoonlightHttpsBindingLookup bindings = [&consulted](const MoonlightHostRequestKey&) {
        consulted = true;
        return std::optional<MoonlightHttpsRequestBinding>();
    };
    LoopbackHost host(HostBehavior::PlainHttp, TLS1_2_VERSION, currentHostCertificate());
    const auto outcome = send(bindings, host.port(), MoonlightHostScheme::Http);
    host.finish();
    RDP_ASSERT_EQ(outcome.error, MoonlightTransportError::None);
    RDP_ASSERT(outcome.body == RESPONSE_BODY);
    RDP_ASSERT(!consulted);
    RDP_ASSERT(host.request.rfind("GET /serverinfo?uniqueid=", 0U) == 0U);
}
