#include "vnc_rsa_aes_session.h"

#include <cctype>
#include <cstring>
#include <openssl/bio.h>
#include <openssl/bn.h>
#include <openssl/core_names.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/param_build.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <openssl/x509.h>

namespace VncRsaAes {
namespace {
struct BnFree { void operator()(BIGNUM* value) const { BN_free(value); } };
using Bn = std::unique_ptr<BIGNUM, BnFree>;
struct PkeyCtxFree { void operator()(EVP_PKEY_CTX* value) const { EVP_PKEY_CTX_free(value); } };
using PkeyCtx = std::unique_ptr<EVP_PKEY_CTX, PkeyCtxFree>;
struct PkeyFree { void operator()(EVP_PKEY* value) const { EVP_PKEY_free(value); } };
using Pkey = std::unique_ptr<EVP_PKEY, PkeyFree>;

bool digest(uint8_t type, const std::vector<uint8_t>& first, const std::vector<uint8_t>& second,
            std::vector<uint8_t>& out) {
    const EVP_MD* md = usesSha256(type) ? EVP_sha256() : EVP_sha1();
    std::unique_ptr<EVP_MD_CTX, decltype(&EVP_MD_CTX_free)> context(EVP_MD_CTX_new(), EVP_MD_CTX_free);
    uint8_t buffer[EVP_MAX_MD_SIZE] = {0};
    unsigned produced = 0;
    if (!context || EVP_DigestInit_ex(context.get(), md, nullptr) != 1 ||
        EVP_DigestUpdate(context.get(), first.data(), first.size()) != 1 ||
        EVP_DigestUpdate(context.get(), second.data(), second.size()) != 1 ||
        EVP_DigestFinal_ex(context.get(), buffer, &produced) != 1) return false;
    out.assign(buffer, buffer + produced);
    OPENSSL_cleanse(buffer, sizeof(buffer));
    return true;
}

bool exportBn(EVP_PKEY* key, const char* name, size_t bytes, std::vector<uint8_t>& out) {
    BIGNUM* raw = nullptr;
    if (EVP_PKEY_get_bn_param(key, name, &raw) != 1) return false;
    Bn value(raw);
    out.assign(bytes, 0);
    return BN_bn2binpad(value.get(), out.data(), static_cast<int>(bytes)) == static_cast<int>(bytes);
}
} // namespace

bool isImplementedType(uint8_t type) {
    return type == kTypeRa2 || type == kTypeRa2ne || type == kTypeRa2_256 || type == kTypeRa2ne_256;
}

bool isRa2FamilyType(uint8_t type) {
    return isImplementedType(type) || type == kTypeRa2r || type == kTypeRa2r_256;
}

bool usesSha256(uint8_t type) { return type >= 128; }
bool encryptsSession(uint8_t type) { return type != kTypeRa2ne && type != kTypeRa2ne_256; }
size_t sessionKeyBytes(uint8_t type) { return usesSha256(type) ? 32 : 16; }
size_t hashBytes(uint8_t type) { return usesSha256(type) ? 32 : 20; }
size_t randomBytes(uint8_t type) { return usesSha256(type) ? 32 : 16; }
size_t keyFieldBytes(uint32_t bits) { return (static_cast<size_t>(bits) + 7) / 8; }
bool keyBitsAcceptable(uint32_t bits) { return bits >= kMinKeyBits && bits <= kMaxKeyBits; }

std::vector<uint8_t> PublicKey::wire() const {
    std::vector<uint8_t> out = {static_cast<uint8_t>(bits >> 24), static_cast<uint8_t>(bits >> 16),
                                static_cast<uint8_t>(bits >> 8), static_cast<uint8_t>(bits)};
    out.insert(out.end(), modulus.begin(), modulus.end());
    out.insert(out.end(), exponent.begin(), exponent.end());
    return out;
}

bool loadPublicKey(const PublicKey& key, EVP_PKEY** out, std::string& error) {
    *out = nullptr;
    const size_t field = keyFieldBytes(key.bits);
    if (!keyBitsAcceptable(key.bits) || key.modulus.size() != field || key.exponent.size() != field) {
        error = "E-VNC-RA2-KEY-INVALID: RSA key length is outside 1024..8192 bits";
        return false;
    }
    Bn n(BN_bin2bn(key.modulus.data(), static_cast<int>(field), nullptr));
    Bn e(BN_bin2bn(key.exponent.data(), static_cast<int>(field), nullptr));
    if (!n || !e || BN_num_bits(n.get()) < static_cast<int>(kMinKeyBits) ||
        BN_num_bits(n.get()) > static_cast<int>(key.bits) || !BN_is_odd(n.get()) ||
        !BN_is_odd(e.get()) || BN_is_one(e.get()) || BN_cmp(e.get(), n.get()) >= 0) {
        error = "E-VNC-RA2-KEY-INVALID: server RSA public key is malformed";
        return false;
    }
    std::unique_ptr<OSSL_PARAM_BLD, decltype(&OSSL_PARAM_BLD_free)> builder(OSSL_PARAM_BLD_new(),
                                                                            OSSL_PARAM_BLD_free);
    if (!builder || OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_N, n.get()) != 1 ||
        OSSL_PARAM_BLD_push_BN(builder.get(), OSSL_PKEY_PARAM_RSA_E, e.get()) != 1) {
        error = "E-VNC-RA2-KEY-INVALID: RSA parameter build failed";
        return false;
    }
    std::unique_ptr<OSSL_PARAM, decltype(&OSSL_PARAM_free)> params(OSSL_PARAM_BLD_to_param(builder.get()),
                                                                   OSSL_PARAM_free);
    PkeyCtx context(EVP_PKEY_CTX_new_from_name(nullptr, "RSA", nullptr));
    EVP_PKEY* loaded = nullptr;
    if (!params || !context || EVP_PKEY_fromdata_init(context.get()) != 1 ||
        EVP_PKEY_fromdata(context.get(), &loaded, EVP_PKEY_PUBLIC_KEY, params.get()) != 1) {
        error = "E-VNC-RA2-KEY-INVALID: RSA public key import failed";
        return false;
    }
    *out = loaded;
    return true;
}

bool publicKeyFingerprintSha256(const PublicKey& key, std::string& fingerprint, std::string& error) {
    EVP_PKEY* raw = nullptr;
    if (!loadPublicKey(key, &raw, error)) return false;
    Pkey pkey(raw);
    unsigned char* der = nullptr;
    const int derBytes = i2d_PUBKEY(pkey.get(), &der);
    if (derBytes <= 0 || der == nullptr) {
        error = "E-VNC-RA2-KEY-INVALID: RSA public key encoding failed";
        return false;
    }
    uint8_t hash[32] = {0};
    unsigned produced = 0;
    const bool ok = EVP_Digest(der, static_cast<size_t>(derBytes), hash, &produced, EVP_sha256(), nullptr) == 1 &&
        produced == sizeof(hash);
    OPENSSL_free(der);
    if (!ok) {
        error = "E-VNC-RA2-KEY-INVALID: fingerprint digest failed";
        return false;
    }
    static constexpr char kHex[] = "0123456789abcdef";
    fingerprint.clear();
    for (uint8_t byte : hash) {
        fingerprint.push_back(kHex[byte >> 4]);
        fingerprint.push_back(kHex[byte & 15]);
    }
    return true;
}

bool normalizeFingerprint(const std::string& value, std::string& normalized) {
    normalized.clear();
    for (char raw : value) {
        const unsigned char ch = static_cast<unsigned char>(raw);
        if (ch == ':' || ch == '-' || ch == ' ') continue;
        if (!std::isxdigit(ch)) { normalized.clear(); return false; }
        normalized.push_back(static_cast<char>(std::tolower(ch)));
    }
    if (normalized.size() != 64) { normalized.clear(); return false; }
    return true;
}

KeyPair::~KeyPair() {
    if (key_ != nullptr) EVP_PKEY_free(key_);
}

bool KeyPair::exportPublic(std::string& error) {
    const int bits = EVP_PKEY_get_bits(key_);
    if (bits <= 0 || !keyBitsAcceptable(static_cast<uint32_t>(bits))) {
        error = "E-VNC-RA2-KEYGEN: client RSA key size is invalid";
        return false;
    }
    publicKey_.bits = static_cast<uint32_t>(bits);
    const size_t field = keyFieldBytes(publicKey_.bits);
    if (!exportBn(key_, OSSL_PKEY_PARAM_RSA_N, field, publicKey_.modulus) ||
        !exportBn(key_, OSSL_PKEY_PARAM_RSA_E, field, publicKey_.exponent)) {
        error = "E-VNC-RA2-KEYGEN: client RSA public key export failed";
        return false;
    }
    return true;
}

bool KeyPair::generate(uint32_t bits, std::string& error) {
    if (key_ != nullptr) { EVP_PKEY_free(key_); key_ = nullptr; }
    key_ = EVP_PKEY_Q_keygen(nullptr, nullptr, "RSA", static_cast<size_t>(bits));
    if (key_ == nullptr) {
        error = "E-VNC-RA2-KEYGEN: client RSA key generation failed";
        return false;
    }
    return exportPublic(error);
}

#if defined(RDP_TESTS_ONLY) || defined(REMOTEDESK_VNC_RSA_AES_TESTING)
bool KeyPair::adoptPemForTesting(const std::string& pem, std::string& error) {
    std::unique_ptr<BIO, decltype(&BIO_free)> bio(BIO_new_mem_buf(pem.data(), static_cast<int>(pem.size())),
                                                  BIO_free);
    EVP_PKEY* key = bio ? PEM_read_bio_PrivateKey(bio.get(), nullptr, nullptr, nullptr) : nullptr;
    if (key == nullptr) { error = "invalid test PEM"; return false; }
    if (key_ != nullptr) EVP_PKEY_free(key_);
    key_ = key;
    return exportPublic(error);
}
#endif

bool KeyPair::decryptRandom(const uint8_t* data, size_t size, size_t expectedBytes,
                            std::vector<uint8_t>& random, std::string& error) const {
    error = "E-VNC-RA2-HANDSHAKE: server random could not be decrypted";
    if (key_ == nullptr || size != keyFieldBytes(publicKey_.bits) || expectedBytes == 0 ||
        expectedBytes > kMaxRandomBytes) return false;
    PkeyCtx context(EVP_PKEY_CTX_new_from_pkey(nullptr, key_, nullptr));
    size_t produced = 0;
    if (!context || EVP_PKEY_decrypt_init(context.get()) != 1 ||
        EVP_PKEY_CTX_set_rsa_padding(context.get(), RSA_PKCS1_PADDING) != 1 ||
        EVP_PKEY_decrypt(context.get(), nullptr, &produced, data, size) != 1) return false;
    std::vector<uint8_t> plain(produced);
    const bool ok = EVP_PKEY_decrypt(context.get(), plain.data(), &produced, data, size) == 1 &&
        produced == expectedBytes;
    if (ok) random.assign(plain.begin(), plain.begin() + static_cast<std::ptrdiff_t>(expectedBytes));
    OPENSSL_cleanse(plain.data(), plain.size());
    if (ok) error.clear();
    return ok;
}

bool encryptRandom(const PublicKey& peer, const uint8_t* random, size_t size,
                   std::vector<uint8_t>& out, std::string& error) {
    EVP_PKEY* raw = nullptr;
    if (!loadPublicKey(peer, &raw, error)) return false;
    Pkey key(raw);
    PkeyCtx context(EVP_PKEY_CTX_new_from_pkey(nullptr, key.get(), nullptr));
    size_t produced = 0;
    const size_t field = keyFieldBytes(peer.bits);
    if (!context || EVP_PKEY_encrypt_init(context.get()) != 1 ||
        EVP_PKEY_CTX_set_rsa_padding(context.get(), RSA_PKCS1_PADDING) != 1 ||
        EVP_PKEY_encrypt(context.get(), nullptr, &produced, random, size) != 1) {
        error = "E-VNC-RA2-HANDSHAKE: client random encryption failed";
        return false;
    }
    std::vector<uint8_t> cipher(produced);
    if (EVP_PKEY_encrypt(context.get(), cipher.data(), &produced, random, size) != 1 || produced > field) {
        error = "E-VNC-RA2-HANDSHAKE: client random encryption failed";
        return false;
    }
    // The wire length is always ceil(server-key-length / 8).
    out.assign(field - produced, 0);
    out.insert(out.end(), cipher.begin(), cipher.begin() + static_cast<std::ptrdiff_t>(produced));
    return true;
}

SessionKeys::~SessionKeys() {
    if (!clientKey.empty()) OPENSSL_cleanse(clientKey.data(), clientKey.size());
    if (!serverKey.empty()) OPENSSL_cleanse(serverKey.data(), serverKey.size());
}

bool deriveSessionKeys(uint8_t type, const uint8_t* serverRandom, const uint8_t* clientRandom,
                       SessionKeys& keys, std::string& error) {
    const size_t bytes = randomBytes(type);
    std::vector<uint8_t> server(serverRandom, serverRandom + bytes);
    std::vector<uint8_t> client(clientRandom, clientRandom + bytes);
    struct Wipe {
        std::vector<uint8_t>& a;
        std::vector<uint8_t>& b;
        ~Wipe() { OPENSSL_cleanse(a.data(), a.size()); OPENSSL_cleanse(b.data(), b.size()); }
    } wipe {server, client};
    if (!digest(type, server, client, keys.clientKey) || !digest(type, client, server, keys.serverKey)) {
        error = "E-VNC-RA2-HANDSHAKE: session key derivation failed";
        return false;
    }
    // ClientSessionKey = first 16 bytes of SHA1(ServerRandom || ClientRandom); SHA-256 keeps all 32.
    keys.clientKey.resize(sessionKeyBytes(type));
    keys.serverKey.resize(sessionKeyBytes(type));
    return true;
}

bool keyHash(uint8_t type, const PublicKey& first, const PublicKey& second,
             std::vector<uint8_t>& hash, std::string& error) {
    if (!digest(type, first.wire(), second.wire(), hash) || hash.size() != hashBytes(type)) {
        error = "E-VNC-RA2-HANDSHAKE: key hash failed";
        return false;
    }
    return true;
}

bool buildCredentials(uint8_t subtype, const std::string& username, const std::string& password,
                      std::vector<uint8_t>& out, std::string& error) {
    if (subtype != kSubtypeUserPass && subtype != kSubtypePass) {
        error = "E-VNC-RA2-SUBTYPE: server requested an unknown RSA-AES credential subtype";
        return false;
    }
    const std::string user = subtype == kSubtypeUserPass ? username : std::string();
    if (user.size() > 255 || password.size() > 255) {
        error = "E-VNC-RA2-CREDENTIALS: username or password is longer than 255 bytes";
        return false;
    }
    out.clear();
    out.reserve(2 + user.size() + password.size());
    out.push_back(static_cast<uint8_t>(user.size()));
    out.insert(out.end(), user.begin(), user.end());
    out.push_back(static_cast<uint8_t>(password.size()));
    out.insert(out.end(), password.begin(), password.end());
    return true;
}

bool Channel::init(const SessionKeys& keys, std::string& error) {
    txNonce_.fill(0);
    rxNonce_.fill(0);
    return tx_.init(keys.clientKey.data(), keys.clientKey.size(), error) &&
        rx_.init(keys.serverKey.data(), keys.serverKey.size(), error);
}

void Channel::increment(std::array<uint8_t, 16>& counter) {
    for (uint8_t& byte : counter) {
        if (++byte != 0) break;
    }
}

bool Channel::bodyBytes(const uint8_t* header, size_t& body, std::string&) const {
    body = ((static_cast<size_t>(header[0]) << 8) | header[1]) + kEaxTagBytes;
    return true;
}

bool Channel::seal(const uint8_t* plain, size_t size, std::vector<uint8_t>& out, std::string& error) {
    if (size > kMaxRecordPlain) {
        error = "E-VNC-RA2-FRAME: record is larger than 65535 bytes";
        return false;
    }
    const size_t start = out.size();
    out.resize(start + 2 + size + kEaxTagBytes);
    uint8_t* header = out.data() + start;
    header[0] = static_cast<uint8_t>(size >> 8);
    header[1] = static_cast<uint8_t>(size);
    if (!tx_.encrypt(txNonce_.data(), txNonce_.size(), header, 2, plain, size, header + 2,
                     header + 2 + size, error)) {
        out.resize(start);
        return false;
    }
    increment(txNonce_);
    return true;
}

bool Channel::open(const uint8_t* header, const uint8_t* body, size_t bodySize,
                   std::vector<uint8_t>& out, std::string& error) {
    if (bodySize < kEaxTagBytes) {
        error = "E-VNC-RA2-FRAME: record is shorter than its tag";
        return false;
    }
    const size_t size = bodySize - kEaxTagBytes;
    const size_t start = out.size();
    out.resize(start + size);
    if (!rx_.decrypt(rxNonce_.data(), rxNonce_.size(), header, 2, body, size, body + size,
                     out.data() + start, error)) {
        out.resize(start);
        return false;
    }
    increment(rxNonce_);
    return true;
}

} // namespace VncRsaAes
