#include "vnc_rsa_aes_eax.h"

#include <algorithm>
#include <cstring>
#include <openssl/crypto.h>
#include <openssl/evp.h>

namespace VncRsaAes {
namespace {
constexpr size_t kChunk = 4096;

// GF(2^128) doubling with the CMAC polynomial x^128 + x^7 + x^2 + x + 1.
void doubleBlock(const uint8_t in[kEaxBlockBytes], uint8_t out[kEaxBlockBytes]) {
    const uint8_t carry = static_cast<uint8_t>(in[0] >> 7);
    for (size_t index = 0; index + 1 < kEaxBlockBytes; ++index) {
        out[index] = static_cast<uint8_t>((in[index] << 1) | (in[index + 1] >> 7));
    }
    out[kEaxBlockBytes - 1] = static_cast<uint8_t>((in[kEaxBlockBytes - 1] << 1) ^ (carry ? 0x87 : 0));
}

void xorInto(uint8_t* target, const uint8_t* source, size_t size) {
    for (size_t index = 0; index < size; ++index) target[index] ^= source[index];
}
} // namespace

Eax::~Eax() { reset(); }

void Eax::reset() {
    if (ecb_ != nullptr) EVP_CIPHER_CTX_free(ecb_);
    if (ctr_ != nullptr) EVP_CIPHER_CTX_free(ctr_);
    ecb_ = nullptr;
    ctr_ = nullptr;
    OPENSSL_cleanse(k1_, sizeof(k1_));
    OPENSSL_cleanse(k2_, sizeof(k2_));
}

bool Eax::init(const uint8_t* key, size_t keyBytes, std::string& error) {
    reset();
    if (key == nullptr || (keyBytes != 16 && keyBytes != 32)) {
        error = "E-VNC-RA2-CIPHER: AES-EAX key must be 128 or 256 bits";
        return false;
    }
    const EVP_CIPHER* ecb = keyBytes == 16 ? EVP_aes_128_ecb() : EVP_aes_256_ecb();
    const EVP_CIPHER* ctr = keyBytes == 16 ? EVP_aes_128_ctr() : EVP_aes_256_ctr();
    ecb_ = EVP_CIPHER_CTX_new();
    ctr_ = EVP_CIPHER_CTX_new();
    uint8_t zero[kEaxBlockBytes] = {0};
    uint8_t l[kEaxBlockBytes] = {0};
    const bool ok = ecb_ != nullptr && ctr_ != nullptr &&
        EVP_EncryptInit_ex(ecb_, ecb, nullptr, key, nullptr) == 1 &&
        EVP_CIPHER_CTX_set_padding(ecb_, 0) == 1 &&
        EVP_EncryptInit_ex(ctr_, ctr, nullptr, key, zero) == 1 &&
        encryptBlock(zero, l);
    if (!ok) {
        reset();
        error = "E-VNC-RA2-CIPHER: AES-EAX context setup failed";
        return false;
    }
    doubleBlock(l, k1_);
    doubleBlock(k1_, k2_);
    OPENSSL_cleanse(l, sizeof(l));
    return true;
}

bool Eax::encryptBlock(const uint8_t in[kEaxBlockBytes], uint8_t out[kEaxBlockBytes]) {
    int produced = 0;
    return EVP_EncryptUpdate(ecb_, out, &produced, in, static_cast<int>(kEaxBlockBytes)) == 1 &&
        produced == static_cast<int>(kEaxBlockBytes);
}

// OMAC1^t(M) = CMAC_K([t]_n || M). The prefix block keeps the CMAC input
// non-empty, so only the "complete last block" and "padded" cases exist.
bool Eax::omac(uint8_t domain, const uint8_t* data, size_t size, uint8_t out[kEaxBlockBytes]) {
    uint8_t x[kEaxBlockBytes] = {0};
    x[kEaxBlockBytes - 1] = domain;
    if (size == 0) {
        xorInto(x, k1_, kEaxBlockBytes);
        return encryptBlock(x, out);
    }
    if (!encryptBlock(x, x)) return false;
    // Every data block except the last one is a plain CBC-MAC step.
    const size_t lastStart = ((size - 1) / kEaxBlockBytes) * kEaxBlockBytes;
    uint8_t block[kEaxBlockBytes];
    for (size_t offset = 0; offset < lastStart; offset += kEaxBlockBytes) {
        std::memcpy(block, data + offset, kEaxBlockBytes);
        xorInto(block, x, kEaxBlockBytes);
        if (!encryptBlock(block, x)) return false;
    }
    const size_t tail = size - lastStart;
    std::memset(block, 0, sizeof(block));
    std::memcpy(block, data + lastStart, tail);
    if (tail == kEaxBlockBytes) {
        xorInto(block, k1_, kEaxBlockBytes);
    } else {
        block[tail] = 0x80;
        xorInto(block, k2_, kEaxBlockBytes);
    }
    xorInto(block, x, kEaxBlockBytes);
    return encryptBlock(block, out);
}

bool Eax::ctr(const uint8_t iv[kEaxBlockBytes], const uint8_t* in, size_t size, uint8_t* out) {
    if (EVP_EncryptInit_ex(ctr_, nullptr, nullptr, nullptr, iv) != 1) return false;
    size_t offset = 0;
    while (offset < size) {
        const size_t count = std::min(kChunk, size - offset);
        int produced = 0;
        if (EVP_EncryptUpdate(ctr_, out + offset, &produced, in + offset, static_cast<int>(count)) != 1 ||
            produced != static_cast<int>(count)) return false;
        offset += count;
    }
    return true;
}

bool Eax::encrypt(const uint8_t* nonce, size_t nonceSize, const uint8_t* header, size_t headerSize,
                  const uint8_t* plain, size_t plainSize, uint8_t* cipher, uint8_t* tag,
                  std::string& error) {
    if (!ready() || (plainSize != 0 && (plain == nullptr || cipher == nullptr)) || tag == nullptr) {
        error = "E-VNC-RA2-CIPHER: AES-EAX encrypt input is invalid";
        return false;
    }
    uint8_t n[kEaxBlockBytes], h[kEaxBlockBytes], c[kEaxBlockBytes];
    const bool ok = omac(0, nonce, nonceSize, n) && omac(1, header, headerSize, h) &&
        ctr(n, plain, plainSize, cipher) && omac(2, cipher, plainSize, c);
    if (!ok) {
        error = "E-VNC-RA2-CIPHER: AES-EAX encrypt failed";
        return false;
    }
    for (size_t index = 0; index < kEaxTagBytes; ++index) tag[index] = n[index] ^ h[index] ^ c[index];
    return true;
}

bool Eax::decrypt(const uint8_t* nonce, size_t nonceSize, const uint8_t* header, size_t headerSize,
                  const uint8_t* cipher, size_t cipherSize, const uint8_t* tag, uint8_t* plain,
                  std::string& error) {
    if (!ready() || (cipherSize != 0 && (plain == nullptr || cipher == nullptr)) || tag == nullptr) {
        error = "E-VNC-RA2-CIPHER: AES-EAX decrypt input is invalid";
        return false;
    }
    uint8_t n[kEaxBlockBytes], h[kEaxBlockBytes], c[kEaxBlockBytes], expected[kEaxTagBytes];
    if (!omac(0, nonce, nonceSize, n) || !omac(1, header, headerSize, h) ||
        !omac(2, cipher, cipherSize, c)) {
        error = "E-VNC-RA2-CIPHER: AES-EAX decrypt failed";
        return false;
    }
    for (size_t index = 0; index < kEaxTagBytes; ++index) expected[index] = n[index] ^ h[index] ^ c[index];
    if (CRYPTO_memcmp(expected, tag, kEaxTagBytes) != 0) {
        error = "E-VNC-RA2-MAC: AES-EAX message authentication failed";
        return false;
    }
    if (!ctr(n, cipher, cipherSize, plain)) {
        error = "E-VNC-RA2-CIPHER: AES-EAX decrypt failed";
        return false;
    }
    return true;
}

} // namespace VncRsaAes
