/**
 * ssh_agent_forwarding.cpp — built-in single-key SSH agent for forwarded agent channels (see the header).
 */
#include "ssh_agent_forwarding.h"
#include "openssh_private_key.h"

#include <openssl/bio.h>
#include <openssl/bn.h>
#include <openssl/crypto.h>
#include <openssl/ecdsa.h>
#include <openssl/pem.h>

#include <algorithm>
#include <cstring>

namespace remotedesk {
namespace ssh {
namespace {

void putU32(std::vector<uint8_t>& out, uint32_t value) {
    out.push_back(static_cast<uint8_t>(value >> 24));
    out.push_back(static_cast<uint8_t>(value >> 16));
    out.push_back(static_cast<uint8_t>(value >> 8));
    out.push_back(static_cast<uint8_t>(value));
}

void putString(std::vector<uint8_t>& out, const uint8_t* data, size_t length) {
    putU32(out, static_cast<uint32_t>(length));
    out.insert(out.end(), data, data + length);
}

void putString(std::vector<uint8_t>& out, const std::string& text) {
    putString(out, reinterpret_cast<const uint8_t*>(text.data()), text.size());
}

/** SSH mpint from a big-endian unsigned magnitude. */
void putMpint(std::vector<uint8_t>& out, const BIGNUM* value) {
    std::vector<uint8_t> bytes(static_cast<size_t>(BN_num_bytes(value)));
    if (!bytes.empty()) { (void)BN_bn2bin(value, bytes.data()); }
    if (!bytes.empty() && (bytes[0] & 0x80) != 0) { bytes.insert(bytes.begin(), 0); }
    putString(out, bytes.data(), bytes.size());
}

class Reader {
public:
    Reader(const uint8_t* data, size_t length) : data_(data), length_(length) {}
    bool u8(uint8_t& value) {
        if (offset_ + 1 > length_) { return false; }
        value = data_[offset_++];
        return true;
    }
    bool u32(uint32_t& value) {
        if (offset_ + 4 > length_) { return false; }
        value = (static_cast<uint32_t>(data_[offset_]) << 24) | (static_cast<uint32_t>(data_[offset_ + 1]) << 16) |
            (static_cast<uint32_t>(data_[offset_ + 2]) << 8) | static_cast<uint32_t>(data_[offset_ + 3]);
        offset_ += 4;
        return true;
    }
    bool string(const uint8_t*& data, size_t& length) {
        uint32_t size = 0;
        if (!u32(size) || size > length_ - offset_) { return false; }
        data = data_ + offset_;
        length = size;
        offset_ += size;
        return true;
    }
    bool done() const { return offset_ == length_; }

private:
    const uint8_t* data_;
    size_t length_;
    size_t offset_ = 0;
};

struct PassphraseContext {
    const std::string* passphrase;
};

int passphraseCallback(char* buffer, int size, int /*rwflag*/, void* user) {
    const auto* context = static_cast<const PassphraseContext*>(user);
    if (context == nullptr || context->passphrase == nullptr || size <= 0) { return -1; }
    const size_t length = std::min(context->passphrase->size(), static_cast<size_t>(size));
    std::memcpy(buffer, context->passphrase->data(), length);
    return static_cast<int>(length);
}

std::vector<uint8_t> failure() { return std::vector<uint8_t>{kSshAgentFailure}; }

bool digestSign(EVP_PKEY* pkey, const EVP_MD* digest, const uint8_t* data, size_t length,
                std::vector<uint8_t>& signature) {
    EVP_MD_CTX* context = EVP_MD_CTX_new();
    if (context == nullptr) { return false; }
    size_t size = 0;
    bool ok = EVP_DigestSignInit(context, nullptr, digest, nullptr, pkey) == 1 &&
        EVP_DigestSign(context, nullptr, &size, data, length) == 1;
    if (ok) {
        signature.assign(size, 0);
        ok = EVP_DigestSign(context, signature.data(), &size, data, length) == 1;
        signature.resize(ok ? size : 0);
    }
    EVP_MD_CTX_free(context);
    return ok;
}

} // namespace

std::unique_ptr<SshAgentKey> SshAgentKey::load(const std::string& privateKeyText, const std::string& passphrase,
                                               bool allowSha1Rsa, std::string& error) {
    std::unique_ptr<SshAgentKey> key(new SshAgentKey());
    key->allowSha1Rsa_ = allowSha1Rsa;
    if (isOpenSshPrivateKeyText(privateKeyText)) {
        OpenSshDecodedKey decoded = decodeOpenSshPrivateKey(privateKeyText, passphrase);
        if (decoded.status != OpenSshKeyStatus::Ok || !decoded.pkey) {
            error = "OpenSSH private key unavailable for the agent";
            return nullptr;
        }
        key->pkey_ = decoded.pkey.release();
    } else {
        BIO* bio = BIO_new_mem_buf(privateKeyText.data(), static_cast<int>(privateKeyText.size()));
        if (bio == nullptr) {
            error = "out of memory";
            return nullptr;
        }
        PassphraseContext context{&passphrase};
        key->pkey_ = PEM_read_bio_PrivateKey(bio, nullptr, passphraseCallback, &context);
        BIO_free(bio);
        if (key->pkey_ == nullptr) {
            error = "PEM private key unavailable for the agent";
            return nullptr;
        }
    }
    if (!opensshPublicBlobForPkey(key->pkey_, key->publicBlob_, key->keyType_)) {
        error = "private key type unsupported by the agent";
        return nullptr;
    }
    return key;
}

SshAgentKey::~SshAgentKey() {
    EVP_PKEY_free(pkey_);
}

bool SshAgentKey::sign(const uint8_t* data, size_t length, uint32_t flags,
                       std::vector<uint8_t>& signatureBlob) const {
    signatureBlob.clear();
    std::vector<uint8_t> raw;
    if (keyType_ == "ssh-ed25519") {
        if (!digestSign(pkey_, nullptr, data, length, raw)) { return false; }
        putString(signatureBlob, keyType_);
        putString(signatureBlob, raw.data(), raw.size());
        return true;
    }
    if (keyType_ == "ssh-rsa") {
        const char* algorithm = nullptr;
        const EVP_MD* digest = nullptr;
        if ((flags & kSshAgentRsaSha2_512) != 0) {
            algorithm = "rsa-sha2-512";
            digest = EVP_sha512();
        } else if ((flags & kSshAgentRsaSha2_256) != 0) {
            algorithm = "rsa-sha2-256";
            digest = EVP_sha256();
        } else if (allowSha1Rsa_) {
            algorithm = "ssh-rsa";
            digest = EVP_sha1();
        } else {
            return false;  // a SHA-1 signature needs the host's 「兼容老旧设备」
        }
        if (!digestSign(pkey_, digest, data, length, raw)) { return false; }
        putString(signatureBlob, algorithm);
        putString(signatureBlob, raw.data(), raw.size());
        return true;
    }
    const EVP_MD* digest = nullptr;
    if (keyType_ == "ecdsa-sha2-nistp256") {
        digest = EVP_sha256();
    } else if (keyType_ == "ecdsa-sha2-nistp384") {
        digest = EVP_sha384();
    } else if (keyType_ == "ecdsa-sha2-nistp521") {
        digest = EVP_sha512();
    } else {
        return false;
    }
    if (!digestSign(pkey_, digest, data, length, raw)) { return false; }
    const unsigned char* der = raw.data();
    ECDSA_SIG* parsed = d2i_ECDSA_SIG(nullptr, &der, static_cast<long>(raw.size()));
    if (parsed == nullptr) { return false; }
    const BIGNUM* r = nullptr;
    const BIGNUM* s = nullptr;
    ECDSA_SIG_get0(parsed, &r, &s);
    std::vector<uint8_t> inner;
    putMpint(inner, r);
    putMpint(inner, s);
    ECDSA_SIG_free(parsed);
    putString(signatureBlob, keyType_);
    putString(signatureBlob, inner.data(), inner.size());
    return true;
}

std::vector<uint8_t> sshAgentHandleRequest(const SshAgentKey* key, const uint8_t* body, size_t length,
                                           SshAgentCounters* counters) {
    Reader reader(body, length);
    uint8_t type = 0;
    if (!reader.u8(type)) {
        if (counters != nullptr) { ++counters->refused; }
        return failure();
    }
    if (type == kSshAgentRequestIdentities && reader.done()) {
        std::vector<uint8_t> answer{kSshAgentIdentitiesAnswer};
        if (key == nullptr) {
            putU32(answer, 0);
        } else {
            putU32(answer, 1);
            putString(answer, key->publicBlob().data(), key->publicBlob().size());
            putString(answer, std::string("RemoteDesk"));
        }
        if (counters != nullptr) { ++counters->identities; }
        return answer;
    }
    if (type == kSshAgentSignRequest && key != nullptr) {
        const uint8_t* blob = nullptr;
        size_t blobLength = 0;
        const uint8_t* data = nullptr;
        size_t dataLength = 0;
        uint32_t flags = 0;
        std::vector<uint8_t> signature;
        if (reader.string(blob, blobLength) && reader.string(data, dataLength) && reader.u32(flags) &&
            reader.done() && blobLength == key->publicBlob().size() &&
            CRYPTO_memcmp(blob, key->publicBlob().data(), blobLength) == 0 &&
            key->sign(data, dataLength, flags, signature)) {
            std::vector<uint8_t> answer{kSshAgentSignResponse};
            putString(answer, signature.data(), signature.size());
            if (counters != nullptr) { ++counters->signatures; }
            return answer;
        }
    }
    // Adding, removing, locking, extensions (including session-bind) and unknown keys are all refused.
    if (counters != nullptr) { ++counters->refused; }
    return failure();
}

bool SshAgentConnection::consume(const SshAgentKey* key, const uint8_t* data, size_t length,
                                 SshAgentCounters* counters) {
    if (length > 0) { input_.insert(input_.end(), data, data + length); }
    while (input_.size() >= 4) {
        const uint32_t frame = (static_cast<uint32_t>(input_[0]) << 24) | (static_cast<uint32_t>(input_[1]) << 16) |
            (static_cast<uint32_t>(input_[2]) << 8) | static_cast<uint32_t>(input_[3]);
        if (frame == 0 || frame > kSshAgentMaxMessage) { return false; }
        if (input_.size() < 4 + static_cast<size_t>(frame)) {
            return true;
        }
        const std::vector<uint8_t> reply = sshAgentHandleRequest(key, input_.data() + 4, frame, counters);
        // The request may carry data to be signed: wipe it before dropping it.
        OPENSSL_cleanse(input_.data(), 4 + static_cast<size_t>(frame));
        input_.erase(input_.begin(), input_.begin() + 4 + static_cast<long>(frame));
        putU32(output_, static_cast<uint32_t>(reply.size()));
        output_.insert(output_.end(), reply.begin(), reply.end());
    }
    return true;
}

} // namespace ssh
} // namespace remotedesk
