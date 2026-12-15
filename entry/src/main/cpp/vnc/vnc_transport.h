/**
 * vnc_transport.h - VNC byte transports.
 *
 * This layer deliberately knows nothing about RFB messages. It owns the
 * socket, optional TLS session, WebSocket framing and UltraVNC pairing bytes
 * so the RFB engine can consume one ordered byte stream.
 */
#ifndef VNC_TRANSPORT_H
#define VNC_TRANSPORT_H

#include <cstddef>
#include <cstdint>
#include <atomic>
#include <chrono>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

struct VncTransportConfig {
    std::string host;
    int port = 5900;
    std::string transport = "direct_tcp";
    std::string repeaterMode = "mode12";
    std::string repeaterTarget;
    std::string websocketPath = "/vnc";
    // The resolver and the live transport share this explicit SNI contract.
    // It is normally the direct host or the selected gateway host.
    std::string serverName;
    bool tls = false;
    // Only the standard RFB engine can consume the plaintext protocol prelude.
    bool allowRfbTlsUpgrade = false;
    int connectTimeoutMs = 10000;
    std::string expectedCertificateFingerprintSha256;
    // Shared with the owning connection attempt so close/cancel can produce a
    // stable certificate cancellation code instead of a generic I/O error.
    std::shared_ptr<std::atomic_bool> cancelled;
    // Non-zero only for a live session attempt. The process network fence
    // invalidates DNS, candidate racing, TLS and established I/O from an old
    // default-network generation. Standalone certificate probes keep zero
    // here and use their existing request-scoped cancellation owner.
    uint64_t networkGeneration = 0;
#if defined(RDP_TESTS_ONLY)
    std::function<void()> afterConnectRestoreForTesting;
#endif
};

/**
 * Record layer that sits between the RFB byte stream and the socket/TLS/
 * WebSocket bytes once a security type such as RSA-AES (RA2) negotiates
 * it. The reader thread only calls open(); writers call seal() under the
 * transport write lock, so each direction keeps its own state.
 */
class VncStreamCipher {
public:
    virtual ~VncStreamCipher() = default;
    /** Largest plaintext carried by one sealed record. */
    virtual size_t maxPlainChunk() const = 0;
    /** Bytes before the body: the body length is read from them. */
    virtual size_t headerBytes() const = 0;
    /** Body bytes (ciphertext + tag) that follow header, or false if malformed. */
    virtual bool bodyBytes(const uint8_t* header, size_t& body, std::string& error) const = 0;
    /** Appends one complete record carrying plain to out. */
    virtual bool seal(const uint8_t* plain, size_t size, std::vector<uint8_t>& out, std::string& error) = 0;
    /** Authenticates and decrypts one record, appending the plaintext to out. */
    virtual bool open(const uint8_t* header, const uint8_t* body, size_t bodySize,
                      std::vector<uint8_t>& out, std::string& error) = 0;
};

class VncTransport {
public:
    VncTransport();
    ~VncTransport();

    VncTransport(const VncTransport&) = delete;
    VncTransport& operator=(const VncTransport&) = delete;

    // The owner serializes connection setup/reuse after all old I/O callers
    // have exited. close waits for the active writer; cancelled lock waiters
    // may still be leaving and keep the old cancellation/generation snapshot.
    bool connect(const VncTransportConfig& config, std::string& error);
    bool requiresTlsUpgrade() const { return tlsUpgradeRequired_; }
    // Called once by the owning RFB handshake, after the selected subtype is acknowledged.
    bool upgradeToTls(const VncTransportConfig& config, std::string& error);
    bool readExact(uint8_t* destination, size_t size, int timeoutMs, std::string& error);
    // Like readExact, but stallTimeoutMs only limits the gap between received bytes, so a large
    // payload on a slow link is not failed while it is still arriving. Control deadlines stay absolute.
    bool readStream(uint8_t* destination, size_t size, int stallTimeoutMs, std::string& error);
    static constexpr char kWaitReadableTimeout[] = "socket operation timed out";
    static constexpr char kReadExactTimeout[] = "VNC socket operation timed out";
    static constexpr char kWriteLockTimeout[] = "socket write lock timed out";
    static constexpr char kWriteTimeout[] = "socket write timed out";
    static constexpr char kWriteAdmissionRevoked[] = "VNC write admission revoked";
    // Poll without consuming a partial TLS/WebSocket record. False timeout is
    // retryable; a timed-out readExact after readiness is terminal to the stream.
    bool waitReadable(int timeoutMs, std::string& error);
    // Optional owner-thread admission for direct TCP. Checked after waiting
    // for the writer and immediately before every socket send. The callback
    // must not reenter the transport. A rejected partial write is terminal.
    // Per-message admission works with every transport and is checked after
    // acquiring the writer, before encryption or protocol bytes are emitted.
    bool writeAll(const uint8_t* source, size_t size, std::string& error, int timeoutMs = 0,
                  const std::function<bool()>& admitDirectWrite = {},
                  const std::function<bool()>& admitMessage = {});
    // Install once before I/O. Return an absolute steady-clock millisecond
    // deadline, or0. Atomic owner state may shorten an already blocked read,
    // write or write-lock wait when a control transaction is admitted.
    // Invoked by the reader between socket reads and during idle read polling.
    void setReadService(std::function<bool(std::string&)> service) { readService_ = std::move(service); }
    bool socketWritableNow() const;
    void setDeadlineProvider(std::function<uint64_t()> provider);
    // Owner-serialized grant for a series of direct TCP startup writes.
    // Clear it before handing the transport to steady-state code.
    void setDirectWriteAdmission(std::function<bool()> admission);
    void close();
    bool isOpen() const;
    // Owner thread, handshake only (no concurrent reader or writer): every
    // later readExact/readStream/writeAll goes through the record layer.
    void setStreamCipher(std::unique_ptr<VncStreamCipher> cipher);
    // Back to the plain stream (RA2ne after credentials). Fails when
    // decrypted bytes are still buffered, since they would be reordered.
    bool clearStreamCipher(std::string& error);
    bool hasStreamCipher() const { return streamCipher_ != nullptr; }
    // Owner-only identity of the last successful connect on this transport.
    uint64_t connectionSerial() const { return connectionSerial_; }
    // Owner-thread borrow. The caller may inspect addresses and must keep
    // the transport alive. No ownership, I/O or close transfers.
    int borrowDirectTcpSocket(uint64_t networkGeneration) const;
#if defined(RDP_NATIVE_CALLBACK_TESTING)
    // Takes ownership of one connected stream descriptor so established read
    // and write cancellation can exercise the production I/O loops.
    void adoptConnectedSocketForTesting(int socketFd,
                                        uint64_t networkGeneration,
                                        std::shared_ptr<std::atomic_bool> cancelled = {});
#endif

private:
    bool connectTcp(const std::string& host, int port,
                    std::chrono::steady_clock::time_point deadline,
                    const std::shared_ptr<std::atomic_bool>& cancelled,
                    uint64_t networkGeneration,
                    std::string& error);
    bool enableTls(const VncTransportConfig& config,
                   std::chrono::steady_clock::time_point deadline,
                   std::string& error, bool* unexpectedFraming = nullptr);
    bool validatePeerCertificate(const std::string& expectedFingerprint, std::string& error);
    bool websocketHandshake(const VncTransportConfig& config, std::string& error);
    bool readRaw(uint8_t* destination, size_t size, int timeoutMs, std::string& error);
    bool writeRaw(const uint8_t* source, size_t size, std::string& error,
                  const std::function<bool()>& admitDirectWrite = {},
                  const std::function<bool()>& admitMessage = {});
    bool acquireWrite(std::unique_lock<std::timed_mutex>& lock,
        std::chrono::steady_clock::time_point deadline, std::string& error);
    bool readWebSocketBytes(uint8_t* destination, size_t size, int timeoutMs, std::string& error);
    bool readLayerBytes(uint8_t* destination, size_t size, int timeoutMs, std::string& error);
    bool readCipherBytes(uint8_t* destination, size_t size, int timeoutMs, std::string& error);
    bool writeLayerBytes(const uint8_t* source, size_t size, std::string& error,
                         const std::function<bool()>& admitDirectWrite,
                         const std::function<bool()>& admitMessage);
    void resetStreamCipher();
    bool writeWebSocketFrame(uint8_t opcode, const uint8_t* source, size_t size,
                             std::string& error, const std::function<bool()>& admitMessage = {});
    bool readWebSocketFrame(std::vector<uint8_t>& payload, uint8_t& opcode,
                            int timeoutMs, std::string& error);
    bool sendRepeaterPairing(const VncTransportConfig& config, std::string& error);
    static std::string base64(const uint8_t* data, size_t size);
    static std::string lower(std::string value);
    static bool constantTimeEqual(const std::string& left, const std::string& right);

    uint64_t connectionSerial_ = 0;
    int socketFd_ = -1;
    bool directTcp_ = false;
    bool tls_ = false;
    bool tlsUpgradeRequired_ = false;
    std::chrono::steady_clock::time_point tlsUpgradeDeadline_{};
    bool websocket_ = false;
    bool open_ = false;
    void* sslContext_ = nullptr;
    void* ssl_ = nullptr;
    std::shared_ptr<std::atomic_bool> cancelled_;
    uint64_t networkGeneration_ = 0;
#if defined(RDP_TESTS_ONLY)
    std::function<void()> afterConnectRestoreForTesting_;
#endif
    std::timed_mutex writeMutex_;
    std::function<uint64_t()> deadlineProvider_;
    std::function<bool(std::string&)> readService_;
    std::function<bool()> directWriteAdmission_;
    std::chrono::steady_clock::time_point writeDeadline_ = std::chrono::steady_clock::time_point::max();
    std::vector<uint8_t> websocketIncoming_;
    size_t websocketIncomingOffset_ = 0;
    std::unique_ptr<VncStreamCipher> streamCipher_;
    std::vector<uint8_t> cipherIncoming_;
    size_t cipherIncomingOffset_ = 0;
    std::vector<uint8_t> cipherRecord_;
    std::chrono::steady_clock::time_point readDeadline_ = std::chrono::steady_clock::time_point::max();
    bool rearmReadOnProgress_ = false;
};

#endif // VNC_TRANSPORT_H
