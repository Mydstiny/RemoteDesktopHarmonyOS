#include "moonlight/runtime/MoonlightProductHttpTransport.h"

#include "moonlight/runtime/MoonlightHttpRequestFormatting.h"
#include "moonlight/runtime/MoonlightHttpResponseFraming.h"
#include "common/happy_eyeballs_connector.h"

#include <openssl/crypto.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509_vfy.h>

#include <algorithm>
#include <array>
#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <string>
#include <sys/socket.h>
#include <unistd.h>
#include <utility>
#include <vector>

namespace remotedesk::moonlight {
namespace {

constexpr std::size_t kMaxHeaderBytes = 64U * 1024U;
constexpr std::chrono::milliseconds kPollSlice{100};

bool cancelled(const MoonlightHostTransport::CancellationProbe& probe) noexcept {
    try {
        return probe && probe();
    } catch (...) {
        return true;
    }
}

bool deadlineExpired(std::chrono::steady_clock::time_point deadline) noexcept {
    return std::chrono::steady_clock::now() >= deadline;
}

enum class WaitResult : std::uint8_t { Ready, Timeout, Error, Cancelled };

WaitResult waitForSocket(int descriptor, short events,
                         std::chrono::steady_clock::time_point deadline,
                         const MoonlightHostTransport::CancellationProbe& probe) noexcept {
    while (!deadlineExpired(deadline)) {
        if (cancelled(probe)) { return WaitResult::Cancelled; }
        const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
            deadline - std::chrono::steady_clock::now());
        const int timeout = static_cast<int>(std::max<std::int64_t>(
            1, std::min<std::int64_t>(remaining.count(), kPollSlice.count())));
        struct pollfd descriptorState { descriptor, events, 0 };
        const int result = ::poll(&descriptorState, 1, timeout);
        if (result > 0) {
            if ((descriptorState.revents & events) != 0) { return WaitResult::Ready; }
            // A peer that writes its response and immediately closes may
            // report POLLIN | POLLHUP, or only POLLHUP once all bytes have
            // been drained. Let the read path consume data or observe EOF.
            if ((events & POLLIN) != 0 &&
                (descriptorState.revents & POLLHUP) != 0) {
                return WaitResult::Ready;
            }
            if ((descriptorState.revents & (POLLERR | POLLHUP | POLLNVAL)) != 0) {
                return WaitResult::Error;
            }
        } else if (result < 0 && errno != EINTR) {
            return WaitResult::Error;
        }
    }
    return WaitResult::Timeout;
}

class ScopedSigpipeBlocker final {
public:
    ScopedSigpipeBlocker() noexcept {
        if (sigemptyset(&signalSet_) != 0 ||
            sigaddset(&signalSet_, SIGPIPE) != 0 ||
            ::pthread_sigmask(SIG_BLOCK, &signalSet_, &previousMask_) != 0) {
            return;
        }
        active_ = true;
        sigset_t pending{};
        if (::sigpending(&pending) == 0) {
            signalWasPending_ = sigismember(&pending, SIGPIPE) == 1;
        }
    }

    ~ScopedSigpipeBlocker() {
        if (!active_) {
            return;
        }
        if (!signalWasPending_) {
            sigset_t pending{};
            if (::sigpending(&pending) == 0 &&
                sigismember(&pending, SIGPIPE) == 1) {
                int consumedSignal = 0;
                (void)::sigwait(&signalSet_, &consumedSignal);
            }
        }
        (void)::pthread_sigmask(SIG_SETMASK, &previousMask_, nullptr);
    }

    ScopedSigpipeBlocker(const ScopedSigpipeBlocker&) = delete;
    ScopedSigpipeBlocker& operator=(const ScopedSigpipeBlocker&) = delete;

private:
    sigset_t signalSet_{};
    sigset_t previousMask_{};
    bool active_ = false;
    bool signalWasPending_ = false;
};

WaitResult resolveAddresses(
    const std::string& host, const std::string& port,
    MoonlightHostAddressFamily family,
    std::chrono::steady_clock::time_point deadline,
    const MoonlightHostTransport::CancellationProbe& cancellationProbe,
    std::vector<remotedesk::net::ResolvedAddress>& addresses) {
    const int requestedFamily = family == MoonlightHostAddressFamily::Ipv4 ? AF_INET :
        family == MoonlightHostAddressFamily::Ipv6 ? AF_INET6 : AF_UNSPEC;
    auto resolved = remotedesk::net::ResolveTcpAddresses(
        host, port, deadline, cancellationProbe, requestedFamily,
        MoonlightHostLimits::kMaxAddresses);
    addresses = std::move(resolved.addresses);
    switch (resolved.status) {
    case remotedesk::net::ResolveStatus::Ready:
        return addresses.empty() ? WaitResult::Error : WaitResult::Ready;
    case remotedesk::net::ResolveStatus::Cancelled:
        return WaitResult::Cancelled;
    case remotedesk::net::ResolveStatus::TimedOut:
        return WaitResult::Timeout;
    case remotedesk::net::ResolveStatus::Failed:
    case remotedesk::net::ResolveStatus::ResourceExhausted:
        return WaitResult::Error;
    }
    return WaitResult::Error;
}

class SocketGuard final {
public:
    explicit SocketGuard(int descriptor = -1) noexcept : descriptor_(descriptor) {}
    ~SocketGuard() { if (descriptor_ >= 0) { ::close(descriptor_); } }
    SocketGuard(const SocketGuard&) = delete;
    SocketGuard& operator=(const SocketGuard&) = delete;
    SocketGuard(SocketGuard&& other) noexcept : descriptor_(other.descriptor_) {
        other.descriptor_ = -1;
    }
    SocketGuard& operator=(SocketGuard&& other) noexcept {
        if (this != &other) {
            if (descriptor_ >= 0) { ::close(descriptor_); }
            descriptor_ = other.descriptor_;
            other.descriptor_ = -1;
        }
        return *this;
    }
    int get() const noexcept { return descriptor_; }

private:
    int descriptor_;
};

struct SslCtxDeleter final { void operator()(SSL_CTX* value) const noexcept { SSL_CTX_free(value); } };
struct SslDeleter final { void operator()(SSL* value) const noexcept { SSL_free(value); } };
struct X509Deleter final { void operator()(X509* value) const noexcept { X509_free(value); } };
using SslCtxPtr = std::unique_ptr<SSL_CTX, SslCtxDeleter>;
using SslPtr = std::unique_ptr<SSL, SslDeleter>;
using X509Ptr = std::unique_ptr<X509, X509Deleter>;

std::string hexDigest(X509* certificate) {
    std::array<unsigned char, EVP_MAX_MD_SIZE> digest{};
    unsigned int digestSize = 0;
    if (certificate == nullptr || X509_digest(certificate, EVP_sha256(),
                                               digest.data(), &digestSize) != 1) {
        return {};
    }
    static constexpr char kHex[] = "0123456789abcdef";
    std::string result;
    result.reserve(digestSize * 2U);
    for (unsigned int index = 0; index < digestSize; ++index) {
        result.push_back(kHex[(digest[index] >> 4U) & 0x0fU]);
        result.push_back(kHex[digest[index] & 0x0fU]);
    }
    return result;
}

std::string requestTarget(const MoonlightTransportRequest& request) {
    const std::string& url = request.url();
    const std::size_t scheme = url.find("://");
    if (scheme == std::string::npos) { return request.path(); }
    const std::size_t path = url.find('/', scheme + 3U);
    return path == std::string::npos ? "/" : url.substr(path);
}

class StringCleanser final {
public:
    explicit StringCleanser(std::string& value) noexcept : value_(value) {}
    ~StringCleanser() {
        if (!value_.empty()) { OPENSSL_cleanse(value_.data(), value_.size()); }
        value_.clear();
    }
    StringCleanser(const StringCleanser&) = delete;
    StringCleanser& operator=(const StringCleanser&) = delete;

private:
    std::string& value_;
};

// Replaces chain building for one handshake: only the exact leaf the host was
// paired with is trusted, and OpenSSL checks it before answering the host's
// client-certificate request.
struct ServerPinCheck final {
    const std::string* expectedSha256 = nullptr;
    bool rejected = false;
};

int verifyServerPin(X509_STORE_CTX* store, void* argument) noexcept {
    auto* check = static_cast<ServerPinCheck*>(argument);
    bool matched = false;
    try {
        const std::string fingerprint = hexDigest(X509_STORE_CTX_get0_cert(store));
        matched = !fingerprint.empty() && fingerprint == *check->expectedSha256;
    } catch (...) {
        matched = false;
    }
    if (matched) { return 1; }
    check->rejected = true;
    X509_STORE_CTX_set_error(store, X509_V_ERR_CERT_REJECTED);
    return 0;
}

class ProductHttpTransport final : public MoonlightHostTransport {
public:
    explicit ProductHttpTransport(MoonlightHttpsBindingLookup bindings)
        : bindings_(std::move(bindings)) {}

    MoonlightTransportOutcome execute(
        const MoonlightTransportRequest& request,
        std::chrono::steady_clock::time_point deadline,
        const CancellationProbe& cancellationProbe) override {
        MoonlightTransportOutcome outcome;
        ScopedSigpipeBlocker sigpipeBlocker;
        outcome.stage = MoonlightTransportStage::Dns;
        if (cancelled(cancellationProbe)) {
            outcome.error = MoonlightTransportError::Cancelled;
            return outcome;
        }
        if (deadlineExpired(deadline)) {
            outcome.error = MoonlightTransportError::Timeout;
            return outcome;
        }

        const std::string port = std::to_string(request.port());
        std::vector<remotedesk::net::ResolvedAddress> addresses;
        const WaitResult resolve = resolveAddresses(
            request.connectAddress(), port, request.family(), deadline,
            cancellationProbe, addresses);
        if (resolve == WaitResult::Cancelled) {
            outcome.error = MoonlightTransportError::Cancelled;
            return outcome;
        }
        if (resolve == WaitResult::Timeout) {
            outcome.error = MoonlightTransportError::Timeout;
            return outcome;
        }
        if (resolve != WaitResult::Ready) {
            outcome.error = MoonlightTransportError::DnsFailure;
            return outcome;
        }
        outcome.stage = MoonlightTransportStage::Connect;
        remotedesk::net::ConnectOptions connectOptions;
        const auto setupDeadline = std::min<std::chrono::steady_clock::time_point>(
            deadline, std::chrono::steady_clock::now() + request.setupBudget());
        connectOptions.deadline = setupDeadline;
        connectOptions.cancelled = cancellationProbe;
        // Product HTTP/TLS helpers already operate on non-blocking sockets.
        connectOptions.restoreBlocking = false;
        const remotedesk::net::ConnectResult connection =
            remotedesk::net::ConnectTcpCandidates(addresses, connectOptions);
        if (connection.status == remotedesk::net::ConnectStatus::Cancelled) {
            outcome.error = MoonlightTransportError::Cancelled;
            return outcome;
        }
        if (connection.status == remotedesk::net::ConnectStatus::TimedOut) {
            outcome.error = deadlineExpired(deadline) ? MoonlightTransportError::Timeout :
                MoonlightTransportError::ConnectFailure;
            return outcome;
        }
        if (connection.status != remotedesk::net::ConnectStatus::Connected ||
            connection.descriptor < 0) {
            outcome.error = MoonlightTransportError::ConnectFailure;
            return outcome;
        }
        SocketGuard socket(connection.descriptor);
        outcome.resolvedAddress = connection.numericAddress;
        outcome.resolvedFamily = connection.family == AF_INET6
            ? MoonlightHostAddressFamily::Ipv6
            : connection.family == AF_INET ? MoonlightHostAddressFamily::Ipv4
                                            : MoonlightHostAddressFamily::Unspecified;

        std::optional<MoonlightHttpsRequestBinding> binding;
        if (request.scheme() == MoonlightHostScheme::Https) {
            binding = bindings_(request.key());
            if ((request.requiresClientIdentity() &&
                 (!binding.has_value() || (binding->borrowedIdentity == nullptr &&
                                           binding->ownedIdentity == nullptr))) ||
                (request.requiresServerPin() &&
                 (!binding.has_value() || binding->certificateSha256.empty()))) {
                outcome.error = MoonlightTransportError::TrustConflict;
                outcome.stage = MoonlightTransportStage::Tls;
                return outcome;
            }
        }

        ServerPinCheck pinCheck;
        SslCtxPtr context(nullptr);
        SslPtr ssl(nullptr);
        if (request.scheme() == MoonlightHostScheme::Https) {
            outcome.stage = MoonlightTransportStage::Tls;
            context.reset(SSL_CTX_new(TLS_client_method()));
            if (!context || SSL_CTX_set_min_proto_version(context.get(), TLS1_2_VERSION) != 1) {
                outcome.error = MoonlightTransportError::TlsVersionFailure;
                return outcome;
            }
#if defined(SSL_OP_IGNORE_UNEXPECTED_EOF)
            // HTTP close-delimited responses use EOF as framing. Content-
            // Length and chunked truncation are still rejected by the parser.
            (void)SSL_CTX_set_options(context.get(), SSL_OP_IGNORE_UNEXPECTED_EOF);
#endif
            // Sunshine certificates are self-signed. Exact leaf pinning is the
            // trust decision; the public CA chain is intentionally not
            // consulted for this Moonlight-only transport.
            if (request.requiresServerPin()) {
                pinCheck.expectedSha256 = &binding->certificateSha256;
                SSL_CTX_set_verify(context.get(), SSL_VERIFY_PEER, nullptr);
                SSL_CTX_set_cert_verify_callback(context.get(), verifyServerPin, &pinCheck);
            } else {
                SSL_CTX_set_verify(context.get(), SSL_VERIFY_NONE, nullptr);
            }
            MoonlightIdentityLease* lease = nullptr;
            if (binding.has_value()) {
                lease = binding->borrowedIdentity != nullptr ? binding->borrowedIdentity :
                    binding->ownedIdentity.get();
            }
            if (request.requiresClientIdentity() &&
                (lease == nullptr || lease->configureTlsContext(context.get()) !=
                    MoonlightIdentityCode::Ok)) {
                outcome.error = MoonlightTransportError::TlsChainFailure;
                return outcome;
            }
            ssl.reset(SSL_new(context.get()));
            if (!ssl || SSL_set_fd(ssl.get(), socket.get()) != 1) {
                outcome.error = MoonlightTransportError::TlsVersionFailure;
                return outcome;
            }
            const auto tlsServerName =
                moonlightTlsServerName(request.serverName());
            if (tlsServerName.has_value() &&
                SSL_set_tlsext_host_name(
                    ssl.get(), tlsServerName->c_str()) != 1) {
                outcome.error = MoonlightTransportError::TlsVersionFailure;
                return outcome;
            }
            for (;;) {
                const int result = SSL_connect(ssl.get());
                if (result == 1) { break; }
                const int sslError = SSL_get_error(ssl.get(), result);
                if (sslError != SSL_ERROR_WANT_READ && sslError != SSL_ERROR_WANT_WRITE) {
                    // The pin verdict decides trust; the alert OpenSSL raises
                    // for it is not a chain failure.
                    outcome.error = pinCheck.rejected ? MoonlightTransportError::TrustConflict :
                        MoonlightTransportError::TlsChainFailure;
                    ERR_clear_error();
                    return outcome;
                }
                const WaitResult wait = waitForSocket(
                    socket.get(), sslError == SSL_ERROR_WANT_READ ? POLLIN : POLLOUT,
                    setupDeadline, cancellationProbe);
                if (wait == WaitResult::Cancelled) {
                    outcome.error = MoonlightTransportError::Cancelled;
                    return outcome;
                }
                if (wait == WaitResult::Timeout) {
                    outcome.error = deadlineExpired(deadline) ? MoonlightTransportError::Timeout :
                        MoonlightTransportError::ConnectFailure;
                    return outcome;
                }
                if (wait != WaitResult::Ready) {
                    outcome.error = MoonlightTransportError::TlsChainFailure;
                    return outcome;
                }
            }
            // A resumed session would skip the callback, so the negotiated
            // leaf is checked again before any request byte is written.
            X509Ptr peer(SSL_get1_peer_certificate(ssl.get()));
            const std::string peerFingerprint = hexDigest(peer.get());
            if (request.requiresServerPin() &&
                (!binding.has_value() || peerFingerprint.empty() ||
                 peerFingerprint != binding->certificateSha256)) {
                outcome.error = MoonlightTransportError::TrustConflict;
                return outcome;
            }
        }

        outcome.stage = MoonlightTransportStage::Http;
        std::string requestText;
        const std::string authorityHost = moonlightHttpAuthorityHost(
            request.serverName(), request.connectAddress());
        if (!buildMoonlightHttp11GetRequest(authorityHost, request.port(),
                                            requestTarget(request), requestText)) {
            outcome.error = MoonlightTransportError::ProtocolFailure;
            return outcome;
        }
        StringCleanser requestTextCleanser(requestText);
        std::size_t sent = 0;
        while (sent < requestText.size()) {
            if (cancelled(cancellationProbe)) {
                outcome.error = MoonlightTransportError::Cancelled;
                return outcome;
            }
            int count = 0;
            if (ssl) {
                count = SSL_write(ssl.get(), requestText.data() + sent,
                                  static_cast<int>(std::min<std::size_t>(
                                      requestText.size() - sent, 16384U)));
                if (count <= 0) {
                    const int sslError = SSL_get_error(ssl.get(), count);
                    if (sslError == SSL_ERROR_WANT_READ || sslError == SSL_ERROR_WANT_WRITE) {
                        const WaitResult wait = waitForSocket(
                            socket.get(), sslError == SSL_ERROR_WANT_READ ? POLLIN : POLLOUT,
                            deadline, cancellationProbe);
                        if (wait == WaitResult::Cancelled) {
                            outcome.error = MoonlightTransportError::Cancelled;
                        } else if (wait == WaitResult::Timeout) {
                            outcome.error = MoonlightTransportError::Timeout;
                        } else if (wait != WaitResult::Ready) {
                            outcome.error = MoonlightTransportError::ProtocolFailure;
                        }
                        if (outcome.error != MoonlightTransportError::None) { return outcome; }
                        continue;
                    }
                    outcome.error = MoonlightTransportError::ProtocolFailure;
                    return outcome;
                }
            } else {
                int sendFlags = 0;
#if defined(MSG_NOSIGNAL)
                sendFlags |= MSG_NOSIGNAL;
#endif
                count = static_cast<int>(::send(socket.get(), requestText.data() + sent,
                                                std::min<std::size_t>(requestText.size() - sent,
                                                                      16384U), sendFlags));
                if (count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
                    const WaitResult wait = waitForSocket(socket.get(), POLLOUT, deadline,
                                                           cancellationProbe);
                    if (wait == WaitResult::Cancelled) {
                        outcome.error = MoonlightTransportError::Cancelled;
                    } else if (wait == WaitResult::Timeout) {
                        outcome.error = MoonlightTransportError::Timeout;
                    } else if (wait != WaitResult::Ready) {
                        outcome.error = MoonlightTransportError::ProtocolFailure;
                    }
                    if (outcome.error != MoonlightTransportError::None) { return outcome; }
                    continue;
                }
                if (count < 0) {
                    outcome.error = MoonlightTransportError::ProtocolFailure;
                    return outcome;
                }
            }
            if (count == 0) {
                outcome.error = MoonlightTransportError::ProtocolFailure;
                return outcome;
            }
            sent += static_cast<std::size_t>(count);
        }
        outcome.sendState = MoonlightTransportSendState::SentResponseUnknown;

        std::string response;
        StringCleanser responseCleanser(response);
        response.reserve(4096U);
        while (!deadlineExpired(deadline)) {
            if (cancelled(cancellationProbe)) {
                outcome.error = MoonlightTransportError::Cancelled;
                return outcome;
            }
            char buffer[16384];
            int count = 0;
            bool endOfStream = false;
            if (ssl) {
                count = SSL_read(ssl.get(), buffer, sizeof(buffer));
                if (count <= 0) {
                    const int sslError = SSL_get_error(ssl.get(), count);
                    if (sslError == SSL_ERROR_ZERO_RETURN) {
                        endOfStream = true;
                    }
                    if (sslError == SSL_ERROR_WANT_READ || sslError == SSL_ERROR_WANT_WRITE) {
                        const WaitResult wait = waitForSocket(
                            socket.get(), sslError == SSL_ERROR_WANT_READ ? POLLIN : POLLOUT,
                            deadline, cancellationProbe);
                        if (wait == WaitResult::Cancelled) {
                            outcome.error = MoonlightTransportError::Cancelled;
                            return outcome;
                        }
                        if (wait == WaitResult::Timeout) {
                            outcome.error = MoonlightTransportError::Timeout;
                            return outcome;
                        }
                        if (wait != WaitResult::Ready) {
                            outcome.error = MoonlightTransportError::ProtocolFailure;
                            return outcome;
                        }
                        continue;
                    }
                    if (!endOfStream) {
                        outcome.error = MoonlightTransportError::ProtocolFailure;
                        return outcome;
                    }
                }
            } else {
                count = static_cast<int>(::recv(socket.get(), buffer, sizeof(buffer), 0));
                if (count == 0) { endOfStream = true; }
                if (count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
                    const WaitResult wait = waitForSocket(socket.get(), POLLIN, deadline,
                                                           cancellationProbe);
                    if (wait == WaitResult::Cancelled) {
                        outcome.error = MoonlightTransportError::Cancelled;
                        return outcome;
                    }
                    if (wait == WaitResult::Timeout) {
                        outcome.error = MoonlightTransportError::Timeout;
                        return outcome;
                    }
                    if (wait != WaitResult::Ready) {
                        outcome.error = MoonlightTransportError::ProtocolFailure;
                        return outcome;
                    }
                    continue;
                }
                if (count < 0) {
                    outcome.error = MoonlightTransportError::ProtocolFailure;
                    return outcome;
                }
            }
            if (count > 0) {
                response.append(buffer, static_cast<std::size_t>(count));
            }
            auto framing = inspectMoonlightHttpResponse(
                response, endOfStream, kMaxHeaderBytes, request.responseBudget());
            if (framing.headersComplete) {
                outcome.httpStatus = framing.httpStatus;
                outcome.sendState = MoonlightTransportSendState::ConfirmedResponse;
            }
            switch (framing.state) {
                case MoonlightHttpFramingState::NeedMore:
                    if (endOfStream) {
                        outcome.error = MoonlightTransportError::ProtocolFailure;
                        return outcome;
                    }
                    break;
                case MoonlightHttpFramingState::Complete:
                    outcome.body = std::move(framing.body);
                    outcome.receivedBodyBytes = outcome.body.size();
                    outcome.stage = MoonlightTransportStage::Complete;
                    return outcome;
                case MoonlightHttpFramingState::ProtocolError:
                    outcome.error = MoonlightTransportError::ProtocolFailure;
                    return outcome;
                case MoonlightHttpFramingState::BodyTooLarge:
                    outcome.error = MoonlightTransportError::BodyTooLarge;
                    return outcome;
            }
        }
        outcome.error = MoonlightTransportError::Timeout;
        return outcome;
    }

private:
    MoonlightHttpsBindingLookup bindings_;
};

} // namespace

std::shared_ptr<MoonlightHostTransport> createMoonlightProductHttpTransport(
    MoonlightHttpsBindingLookup bindings) {
    return std::make_shared<ProductHttpTransport>(std::move(bindings));
}

} // namespace remotedesk::moonlight
