/**
 * crypto_utils.cpp — 加密工具类 (基于 CryptoArchitectureKit C API)
 *
 * 提供密码学基础操作：随机数生成 (OH_CryptoRand)、
 * 密钥派生 PBKDF2 (OH_CryptoKdf)、SHA256 摘要 (OH_CryptoDigest)、
 * 常量时间比较、Base64 编解码。
 */

#include "crypto_utils.h"
#include <hilog/log.h>
#include <limits>
#include <memory>
#include <openssl/crypto.h>
#include <sstream>
#include <iomanip>

// CryptoArchitectureKit C API
#include <CryptoArchitectureKit/crypto_common.h>
#include <CryptoArchitectureKit/crypto_kdf.h>
#include <CryptoArchitectureKit/crypto_digest.h>
#include <CryptoArchitectureKit/crypto_rand.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0020
#define LOG_TAG "CRYPTO"

namespace {
class CryptoOutputBlob {
public:
    CryptoOutputBlob() = default;
    CryptoOutputBlob(const CryptoOutputBlob&) = delete;
    CryptoOutputBlob& operator=(const CryptoOutputBlob&) = delete;

    ~CryptoOutputBlob() {
        if (value.data != nullptr) {
            OPENSSL_cleanse(value.data, value.len);
            OH_Crypto_FreeDataBlob(&value);
        }
    }

    Crypto_DataBlob value{};
};
}

std::vector<uint8_t> CryptoUtils::generateRandom(size_t size) {
    if (size == 0 || size > static_cast<size_t>(std::numeric_limits<int>::max())) {
        return {};
    }

    using Rand = std::unique_ptr<OH_CryptoRand, decltype(&OH_CryptoRand_Destroy)>;
    OH_CryptoRand* raw = nullptr;
    auto rc = OH_CryptoRand_Create(&raw);
    Rand ctx(raw, OH_CryptoRand_Destroy);
    if (rc != CRYPTO_SUCCESS || !ctx) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoRand_Create failed: %{public}d — retrying once",
                     LOG_TAG, rc);
        raw = nullptr;
        rc = OH_CryptoRand_Create(&raw);
        ctx.reset(raw);
        if (rc != CRYPTO_SUCCESS || !ctx) {
            OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoRand_Create retry failed: %{public}d", LOG_TAG, rc);
            return {};
        }
    }

    CryptoOutputBlob output;
    rc = OH_CryptoRand_GenerateRandom(ctx.get(), static_cast<int>(size), &output.value);
    if (rc != CRYPTO_SUCCESS || output.value.data == nullptr || output.value.len != size) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoRand_GenerateRandom failed: %{public}d", LOG_TAG, rc);
        return {};
    }
    return {output.value.data, output.value.data + output.value.len};
}

std::vector<uint8_t> CryptoUtils::deriveKey(const std::string& password,
                                           const std::vector<uint8_t>& salt,
                                           size_t keyLength, uint32_t iterations) {
    constexpr int maxProviderInt = std::numeric_limits<int>::max();
    if (password.empty() || salt.empty() || keyLength == 0 ||
        keyLength > static_cast<size_t>(maxProviderInt) || iterations == 0 ||
        iterations > static_cast<uint32_t>(maxProviderInt)) {
        return {};
    }

    OH_CryptoKdfParams* rawParams = nullptr;
    auto rc = OH_CryptoKdfParams_Create("PBKDF2", &rawParams);
    const std::unique_ptr<OH_CryptoKdfParams, decltype(&OH_CryptoKdfParams_Destroy)>
        params(rawParams, OH_CryptoKdfParams_Destroy);
    if (rc != CRYPTO_SUCCESS || !params) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoKdfParams_Create failed: %{public}d", LOG_TAG, rc);
        return {};
    }

    Crypto_DataBlob keyBlob{
        const_cast<uint8_t*>(reinterpret_cast<const uint8_t*>(password.data())), password.size()
    };
    rc = OH_CryptoKdfParams_SetParam(params.get(), CRYPTO_KDF_KEY_DATABLOB, &keyBlob);
    if (rc != CRYPTO_SUCCESS) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] SetParam KEY failed: %{public}d", LOG_TAG, rc);
        return {};
    }

    Crypto_DataBlob saltBlob{const_cast<uint8_t*>(salt.data()), salt.size()};
    rc = OH_CryptoKdfParams_SetParam(params.get(), CRYPTO_KDF_SALT_DATABLOB, &saltBlob);
    if (rc != CRYPTO_SUCCESS) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] SetParam SALT failed: %{public}d", LOG_TAG, rc);
        return {};
    }

    Crypto_DataBlob iterationBlob{reinterpret_cast<uint8_t*>(&iterations), sizeof(iterations)};
    rc = OH_CryptoKdfParams_SetParam(params.get(), CRYPTO_KDF_ITER_COUNT_INT, &iterationBlob);
    if (rc != CRYPTO_SUCCESS) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] SetParam ITER failed: %{public}d", LOG_TAG, rc);
        return {};
    }

    OH_CryptoKdf* rawKdf = nullptr;
    rc = OH_CryptoKdf_Create("PBKDF2|SHA256", &rawKdf);
    const std::unique_ptr<OH_CryptoKdf, decltype(&OH_CryptoKdf_Destroy)> kdf(rawKdf, OH_CryptoKdf_Destroy);
    if (rc != CRYPTO_SUCCESS || !kdf) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoKdf_Create failed: %{public}d", LOG_TAG, rc);
        return {};
    }

    CryptoOutputBlob output;
    rc = OH_CryptoKdf_Derive(kdf.get(), params.get(), static_cast<int>(keyLength), &output.value);
    if (rc != CRYPTO_SUCCESS || output.value.data == nullptr || output.value.len != keyLength) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoKdf_Derive failed: %{public}d", LOG_TAG, rc);
        return {};
    }
    return {output.value.data, output.value.data + output.value.len};
}

bool CryptoUtils::secureCompare(const std::string& a, const std::string& b) {
    if (a.size() != b.size()) return false;
    int result = 0;
    for (size_t i = 0; i < a.size(); ++i) result |= (a[i] ^ b[i]);
    return result == 0;
}

bool CryptoUtils::secureCompare(const std::vector<uint8_t>& a, const std::vector<uint8_t>& b) {
    if (a.size() != b.size()) return false;
    int result = 0;
    for (size_t i = 0; i < a.size(); ++i) result |= (a[i] ^ b[i]);
    return result == 0;
}

// ============================================================
// Base64 编解码 (独立实现，不依赖 CryptoArchitectureKit)
// ============================================================

static const char BASE64_CHARS[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

std::string CryptoUtils::base64Encode(const std::vector<uint8_t>& data) {
    std::string result;
    int val = 0, valb = -6;
    for (uint8_t c : data) {
        val = (val << 8) + c;
        valb += 8;
        while (valb >= 0) {
            result.push_back(BASE64_CHARS[(val >> valb) & 0x3F]);
            valb -= 6;
        }
    }
    if (valb > -6) result.push_back(BASE64_CHARS[((val << 8) >> (valb + 8)) & 0x3F]);
    while (result.size() % 4) result.push_back('=');
    return result;
}

std::vector<uint8_t> CryptoUtils::base64Decode(const std::string& encoded) {
    std::vector<uint8_t> result;
    static const int DECODE_TABLE[256] = {
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
        52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-1,-1,-1,
        -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
        15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
        -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
        41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1,
    };
    const size_t len = encoded.size();
    for (size_t i = 0; i < len; i += 4) {
        int b0 = DECODE_TABLE[static_cast<uint8_t>(encoded[i])];
        int b1 = (i + 1 < len && encoded[i + 1] != '=') ? DECODE_TABLE[static_cast<uint8_t>(encoded[i + 1])] : -1;
        int b2 = (i + 2 < len && encoded[i + 2] != '=') ? DECODE_TABLE[static_cast<uint8_t>(encoded[i + 2])] : -1;
        int b3 = (i + 3 < len && encoded[i + 3] != '=') ? DECODE_TABLE[static_cast<uint8_t>(encoded[i + 3])] : -1;
        if (b0 >= 0 && b1 >= 0) {
            result.push_back(static_cast<uint8_t>((b0 << 2) | (b1 >> 4)));
        }
        if (b2 >= 0) {
            result.push_back(static_cast<uint8_t>(((b1 & 0x0F) << 4) | (b2 >> 2)));
        }
        if (b3 >= 0) {
            result.push_back(static_cast<uint8_t>(((b2 & 0x03) << 6) | b3));
        }
    }
    return result;
}

std::string CryptoUtils::sha256(const std::string& input) {
    constexpr size_t digestSize = 32;
    OH_CryptoDigest* raw = nullptr;
    auto rc = OH_CryptoDigest_Create("SHA256", &raw);
    const std::unique_ptr<OH_CryptoDigest, decltype(&OH_DigestCrypto_Destroy)> ctx(raw, OH_DigestCrypto_Destroy);
    if (rc != CRYPTO_SUCCESS || !ctx) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoDigest_Create failed: %{public}d", LOG_TAG, rc);
        return {};
    }

    if (!input.empty()) {
        Crypto_DataBlob inBlob{
            const_cast<uint8_t*>(reinterpret_cast<const uint8_t*>(input.data())), input.size()
        };
        rc = OH_CryptoDigest_Update(ctx.get(), &inBlob);
        if (rc != CRYPTO_SUCCESS) {
            OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoDigest_Update failed: %{public}d", LOG_TAG, rc);
            return {};
        }
    }

    CryptoOutputBlob output;
    rc = OH_CryptoDigest_Final(ctx.get(), &output.value);
    if (rc != CRYPTO_SUCCESS || output.value.data == nullptr || output.value.len != digestSize) {
        OH_LOG_ERROR(LOG_APP, "[%{public}s] OH_CryptoDigest_Final failed: %{public}d", LOG_TAG, rc);
        return {};
    }
    return {reinterpret_cast<const char*>(output.value.data), output.value.len};
}

std::string CryptoUtils::toHex(const std::vector<uint8_t>& data) {
    std::stringstream ss;
    ss << std::hex << std::setfill('0');
    for (uint8_t b : data) ss << std::setw(2) << static_cast<int>(b);
    return ss.str();
}

std::vector<uint8_t> CryptoUtils::fromHex(const std::string& hex) {
    std::vector<uint8_t> result;
    for (size_t i = 0; i + 1 < hex.length(); i += 2) {
        unsigned int byte;
        std::stringstream ss;
        ss << std::hex << hex.substr(i, 2);
        ss >> byte;
        result.push_back(static_cast<uint8_t>(byte));
    }
    return result;
}
