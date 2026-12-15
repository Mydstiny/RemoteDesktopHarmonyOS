/**
 * vnc_rsa_aes_eax.h - AES-EAX for the VNC RSA-AES (RA2) security types.
 *
 * EAX (Bellare, Rogaway, Wagner 2004) is built here from AES-CTR and an
 * own OMAC1/CMAC (RFC 4493) because the bundled OpenSSL is configured with
 * no-cmac. The tag is always the full 16 bytes and the key is AES-128 or
 * AES-256, matching RA2 (SHA-1 derived) and RA2_256 (SHA-256 derived).
 */
#ifndef VNC_RSA_AES_EAX_H
#define VNC_RSA_AES_EAX_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct evp_cipher_ctx_st;

namespace VncRsaAes {

constexpr size_t kEaxTagBytes = 16;
constexpr size_t kEaxBlockBytes = 16;

class Eax final {
public:
    Eax() = default;
    ~Eax();
    Eax(const Eax&) = delete;
    Eax& operator=(const Eax&) = delete;

    /** keyBytes must be 16 or 32. */
    bool init(const uint8_t* key, size_t keyBytes, std::string& error);
    bool ready() const { return ecb_ != nullptr; }

    /** cipher receives plainSize bytes; tag receives kEaxTagBytes. In-place is allowed. */
    bool encrypt(const uint8_t* nonce, size_t nonceSize, const uint8_t* header, size_t headerSize,
                 const uint8_t* plain, size_t plainSize, uint8_t* cipher, uint8_t* tag,
                 std::string& error);
    /** Verifies the tag (constant time) before decrypting; plain is untouched on failure. */
    bool decrypt(const uint8_t* nonce, size_t nonceSize, const uint8_t* header, size_t headerSize,
                 const uint8_t* cipher, size_t cipherSize, const uint8_t* tag, uint8_t* plain,
                 std::string& error);

private:
    bool omac(uint8_t domain, const uint8_t* data, size_t size, uint8_t out[kEaxBlockBytes]);
    bool encryptBlock(const uint8_t in[kEaxBlockBytes], uint8_t out[kEaxBlockBytes]);
    bool ctr(const uint8_t iv[kEaxBlockBytes], const uint8_t* in, size_t size, uint8_t* out);
    void reset();

    evp_cipher_ctx_st* ecb_ = nullptr;
    evp_cipher_ctx_st* ctr_ = nullptr;
    uint8_t k1_[kEaxBlockBytes] = {0};
    uint8_t k2_[kEaxBlockBytes] = {0};
};

} // namespace VncRsaAes

#endif // VNC_RSA_AES_EAX_H
