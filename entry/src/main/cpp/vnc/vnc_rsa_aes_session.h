/**
 * vnc_rsa_aes_session.h - RFB RSA-AES (RA2 family) handshake pieces.
 *
 * Written from the community RFB specification (rfbproto.rst, "RSA-AES
 * Security Type" and the RA2ne / RA2_256 / RA2ne_256 variants): RSA public
 * key exchange, PKCS#1 v1.5 random exchange, session key derivation,
 * server/client hash check, credential encoding and the AES-EAX record
 * layer. The I/O ordering lives in VncRfbEngine::authenticateRsaAes.
 */
#ifndef VNC_RSA_AES_SESSION_H
#define VNC_RSA_AES_SESSION_H

#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "vnc_rsa_aes_eax.h"
#include "vnc_transport.h"

struct evp_pkey_st;

namespace VncRsaAes {

constexpr uint8_t kTypeRa2 = 5;
constexpr uint8_t kTypeRa2ne = 6;
// RA2r / RA2r_256 (two-step re-keying) are offered by RealVNC but the
// public specification does not define the second-round wire format.
constexpr uint8_t kTypeRa2r = 13;
constexpr uint8_t kTypeRa2_256 = 129;
constexpr uint8_t kTypeRa2ne_256 = 130;
constexpr uint8_t kTypeRa2r_256 = 133;

constexpr uint32_t kMinKeyBits = 1024;
constexpr uint32_t kMaxKeyBits = 8192;
constexpr uint32_t kClientKeyBits = 2048;
// The spec text says 16-byte randoms; RA2_256 / RA2ne_256 peers (TigerVNC,
// and the RealVNC behaviour it was matched against) use 32 = key bits / 8.
constexpr size_t kMaxRandomBytes = 32;
constexpr size_t kMaxRecordPlain = 65535;
// Sender chunk; any size up to 65535 is valid on the wire.
constexpr size_t kSendRecordPlain = 8192;
constexpr uint8_t kSubtypeUserPass = 1;
constexpr uint8_t kSubtypePass = 2;

bool isImplementedType(uint8_t type);
bool isRa2FamilyType(uint8_t type);
bool usesSha256(uint8_t type);
/** False for RA2ne / RA2ne_256: SecurityResult and later stay plaintext. */
bool encryptsSession(uint8_t type);
/** 16 (SHA-1 truncated) or 32 (SHA-256). */
size_t sessionKeyBytes(uint8_t type);
/** Random number size each side sends: 16 for RA2/RA2ne, 32 for the 256-bit types. */
size_t randomBytes(uint8_t type);
/** 20 or 32. */
size_t hashBytes(uint8_t type);
/** Bytes of each of modulus and exponent: ceil(bits / 8). */
size_t keyFieldBytes(uint32_t bits);

struct PublicKey {
    uint32_t bits = 0;
    std::vector<uint8_t> modulus;   // keyFieldBytes(bits), big endian
    std::vector<uint8_t> exponent;  // keyFieldBytes(bits), big endian
    /** U32 bits || modulus || exponent, the form the hashes cover. */
    std::vector<uint8_t> wire() const;
};

/** Range-checks the advertised key length before any field is read. */
bool keyBitsAcceptable(uint32_t bits);
/** Checks modulus/exponent and builds an OpenSSL key. */
bool loadPublicKey(const PublicKey& key, evp_pkey_st** out, std::string& error);
/** SHA-256 of the DER SubjectPublicKeyInfo, 64 lowercase hex characters. */
bool publicKeyFingerprintSha256(const PublicKey& key, std::string& fingerprint, std::string& error);

class KeyPair final {
public:
    KeyPair() = default;
    ~KeyPair();
    KeyPair(const KeyPair&) = delete;
    KeyPair& operator=(const KeyPair&) = delete;
    bool generate(uint32_t bits, std::string& error);
    const PublicKey& publicKey() const { return publicKey_; }
    /** PKCS#1 v1.5 decryption of a peer random; output must be exactly expectedBytes. */
    bool decryptRandom(const uint8_t* data, size_t size, size_t expectedBytes, std::vector<uint8_t>& random,
                       std::string& error) const;
#if defined(RDP_TESTS_ONLY) || defined(REMOTEDESK_VNC_RSA_AES_TESTING)
    bool adoptPemForTesting(const std::string& pem, std::string& error);
#endif

private:
    bool exportPublic(std::string& error);
    evp_pkey_st* key_ = nullptr;
    PublicKey publicKey_;
};

/** PKCS#1 v1.5 encryption of random under the peer key. */
bool encryptRandom(const PublicKey& peer, const uint8_t* random, size_t size,
                   std::vector<uint8_t>& out, std::string& error);

struct SessionKeys {
    std::vector<uint8_t> clientKey;  // client -> server
    std::vector<uint8_t> serverKey;  // server -> client
    ~SessionKeys();
};
/** Both randoms are randomBytes(type) long. */
bool deriveSessionKeys(uint8_t type, const uint8_t* serverRandom, const uint8_t* clientRandom,
                       SessionKeys& keys, std::string& error);
/** ServerHash = H(serverPub || clientPub); ClientHash = H(clientPub || serverPub). */
bool keyHash(uint8_t type, const PublicKey& first, const PublicKey& second,
             std::vector<uint8_t>& hash, std::string& error);
/** U8 len || username || U8 len || password; username is dropped for subtype 2. */
bool buildCredentials(uint8_t subtype, const std::string& username, const std::string& password,
                      std::vector<uint8_t>& out, std::string& error);

/** Normalizes 64 hex digits with optional ':' / '-' / ' ' separators to lowercase. */
bool normalizeFingerprint(const std::string& value, std::string& normalized);

/**
 * The AES-EAX record layer: U16 length (also the associated data),
 * ciphertext, 16-byte tag; the nonce is a 16-byte little-endian message
 * counter starting at zero, one counter per direction.
 */
class Channel final : public VncStreamCipher {
public:
    bool init(const SessionKeys& keys, std::string& error);
    size_t maxPlainChunk() const override { return kSendRecordPlain; }
    size_t headerBytes() const override { return 2; }
    bool bodyBytes(const uint8_t* header, size_t& body, std::string& error) const override;
    bool seal(const uint8_t* plain, size_t size, std::vector<uint8_t>& out, std::string& error) override;
    bool open(const uint8_t* header, const uint8_t* body, size_t bodySize,
              std::vector<uint8_t>& out, std::string& error) override;

private:
    static void increment(std::array<uint8_t, 16>& counter);
    Eax tx_;
    Eax rx_;
    std::array<uint8_t, 16> txNonce_ {};
    std::array<uint8_t, 16> rxNonce_ {};
};

} // namespace VncRsaAes

#endif // VNC_RSA_AES_SESSION_H
