/**
 * ssh_agent_forwarding.h — the built-in SSH agent a session forwards when its host turns on agent forwarding (SSH-09).
 *
 * The agent holds exactly one key: the private key this host signs in with, decoded from the connect configuration
 * that already carries it. It lists that key and signs with it locally; the private key never leaves the device and
 * nothing is ever added, removed, locked or exported through the agent. Every other request is refused.
 *
 * Protocol: draft-miller-ssh-agent (SSH_AGENTC_REQUEST_IDENTITIES / SSH_AGENTC_SIGN_REQUEST). RSA signs with
 * rsa-sha2-256/512 when asked; a plain ssh-rsa (SHA-1) signature only when the host's 「兼容老旧设备」 is on.
 *
 * Depends only on OpenSSL and openssh_private_key, so it is compiled and tested on the host.
 */
#ifndef SSH_AGENT_FORWARDING_H
#define SSH_AGENT_FORWARDING_H

#include <openssl/evp.h>

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace remotedesk {
namespace ssh {

constexpr uint8_t kSshAgentFailure = 5;
constexpr uint8_t kSshAgentRequestIdentities = 11;
constexpr uint8_t kSshAgentIdentitiesAnswer = 12;
constexpr uint8_t kSshAgentSignRequest = 13;
constexpr uint8_t kSshAgentSignResponse = 14;
constexpr uint32_t kSshAgentRsaSha2_256 = 2;
constexpr uint32_t kSshAgentRsaSha2_512 = 4;
/** Largest request the agent reads; a bigger length prefix closes the channel. */
constexpr size_t kSshAgentMaxMessage = 256 * 1024;

class SshAgentKey final {
public:
    /**
     * Decodes the host's key (OpenSSH, PKCS#8 or traditional PEM; Ed25519, RSA, ECDSA P-256/384/521). nullptr with
     * error set when it cannot be used (wrong passphrase, PuTTY format, unsupported type).
     */
    static std::unique_ptr<SshAgentKey> load(const std::string& privateKeyText, const std::string& passphrase,
                                             bool allowSha1Rsa, std::string& error);
    ~SshAgentKey();
    SshAgentKey(const SshAgentKey&) = delete;
    SshAgentKey& operator=(const SshAgentKey&) = delete;

    const std::vector<uint8_t>& publicBlob() const { return publicBlob_; }
    const std::string& keyType() const { return keyType_; }
    /** SSH signature blob (string algorithm + string signature) over data, or false when refused. */
    bool sign(const uint8_t* data, size_t length, uint32_t flags, std::vector<uint8_t>& signatureBlob) const;

private:
    SshAgentKey() = default;
    EVP_PKEY* pkey_ = nullptr;
    std::vector<uint8_t> publicBlob_;
    std::string keyType_;
    bool allowSha1Rsa_ = false;
};

struct SshAgentCounters {
    uint64_t identities = 0;
    uint64_t signatures = 0;
    uint64_t refused = 0;
};

/** Answers one request body (no length prefix) with a response body. key may be nullptr (then every request fails). */
std::vector<uint8_t> sshAgentHandleRequest(const SshAgentKey* key, const uint8_t* body, size_t length,
                                           SshAgentCounters* counters = nullptr);

/**
 * One forwarded agent channel's byte stream: accumulates requests, frames them and queues length-prefixed replies.
 * consume() returns false when the peer sent a malformed or oversized frame; the channel is then closed.
 */
class SshAgentConnection final {
public:
    bool consume(const SshAgentKey* key, const uint8_t* data, size_t length, SshAgentCounters* counters = nullptr);
    std::vector<uint8_t>& pendingOutput() { return output_; }
    size_t bufferedInput() const { return input_.size(); }

private:
    std::vector<uint8_t> input_;
    std::vector<uint8_t> output_;
};

} // namespace ssh
} // namespace remotedesk

#endif // SSH_AGENT_FORWARDING_H
