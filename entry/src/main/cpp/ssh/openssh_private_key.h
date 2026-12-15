/**
 * openssh_private_key.h — OpenSSH 原生私钥格式 (openssh-key-v1) 编解码。
 *
 * 格式见 OpenSSH PROTOCOL.key：
 *   "openssh-key-v1\0" + cipher + kdf + kdfoptions + N + publickey + 加密的私钥段
 *
 * - 解码：none 以及 aes128/192/256-ctr、aes128/192/256-cbc、aes128/256-gcm@openssh.com，
 *   KDF 为 bcrypt；密钥类型 ssh-ed25519、ssh-rsa、ecdsa-sha2-nistp256/384/521。
 *   解密后校验 checkint、填充、公钥与私钥是否配对。
 * - 编码：与 ssh-keygen 默认一致，无密码为 none，有密码为 aes256-ctr + bcrypt (16 轮)。
 *
 * 只依赖 OpenSSL，便于宿主机单独编译测试。
 */
#ifndef OPENSSH_PRIVATE_KEY_H
#define OPENSSH_PRIVATE_KEY_H

#include <openssl/evp.h>

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

enum class OpenSshKeyStatus {
    Ok,                  // 私钥已完整解出并校验
    NotOpenSsh,          // 文本里没有 BEGIN OPENSSH PRIVATE KEY
    Malformed,           // 格式损坏
    Unsupported,         // 头部可读，但加密方式/密钥类型/KDF 参数不支持完整解码
    PassphraseRequired,  // 已加密，未提供密码
    WrongPassphrase,     // 密码错误
};

struct OpenSshPkeyDeleter {
    void operator()(EVP_PKEY* pkey) const { EVP_PKEY_free(pkey); }
};
using OpenSshPkeyPtr = std::unique_ptr<EVP_PKEY, OpenSshPkeyDeleter>;

struct OpenSshDecodedKey {
    OpenSshKeyStatus status = OpenSshKeyStatus::NotOpenSsh;
    std::string error;
    // 头部字段：只要头部可读 (status 不是 NotOpenSsh/Malformed 头部错误) 就会填写。
    bool headerParsed = false;
    std::string keyType;                    // 公钥 blob 里的类型名, 如 "ssh-ed25519"
    std::vector<unsigned char> publicBlob;  // SSH wire 格式公钥 blob
    std::string cipherName;
    std::string kdfName;
    bool encrypted = false;
    // 仅 status == Ok 时有效。
    std::string comment;
    OpenSshPkeyPtr pkey;
};

/** 文本是否带 OpenSSH 原生私钥标记。 */
bool isOpenSshPrivateKeyText(const std::string& text);

/**
 * 解码 OpenSSH 原生私钥。
 * passphrase 为空且私钥已加密时返回 PassphraseRequired (头部字段已填写)。
 */
OpenSshDecodedKey decodeOpenSshPrivateKey(const std::string& text, const std::string& passphrase);

/**
 * 计算 EVP_PKEY 的 SSH wire 公钥 blob 和类型名。
 * 支持 Ed25519、RSA、ECDSA P-256/384/521。
 */
bool opensshPublicBlobForPkey(EVP_PKEY* pkey, std::vector<unsigned char>& blob,
                              std::string& keyType);

/**
 * 编码为 OpenSSH 原生私钥文本 (BEGIN/END OPENSSH PRIVATE KEY, 每行 70 字符)。
 * passphrase 为空时不加密；否则 aes256-ctr + bcrypt。
 */
bool encodeOpenSshPrivateKey(EVP_PKEY* pkey, const std::string& comment,
                             const std::string& passphrase, std::string& out,
                             std::string& error, uint32_t kdfRounds = 16);

/** OpenBSD bcrypt_pbkdf (OpenSSH 私钥 KDF)。参数不合法时返回 false。 */
bool opensshBcryptPbkdf(const std::string& passphrase, const unsigned char* salt,
                        size_t saltLen, uint32_t rounds, unsigned char* key, size_t keyLen);

/**
 * 解码时同步执行的 bcrypt 轮数上限。inspect 在界面线程同步调用：16 轮约 0.1 s，
 * 100 轮 (常见的 ssh-keygen -a 100) 约 0.6 s (Mac，手机更慢)。超过上限返回
 * Unsupported，按头部接受、连接时交给 libssh2 在工作线程解密。
 */
constexpr uint32_t kOpenSshMaxKdfRounds = 100;

#endif  // OPENSSH_PRIVATE_KEY_H
