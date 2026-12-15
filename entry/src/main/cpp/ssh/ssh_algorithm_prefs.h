/**
 * ssh_algorithm_prefs.h — libssh2 SSH algorithm preferences shared by probe/auth/connect.
 */
#ifndef SSH_ALGORITHM_PREFS_H
#define SSH_ALGORITHM_PREFS_H

#include <libssh2.h>

static inline const char* sshHostKeyTypeName(int type) {
    switch (type) {
        case LIBSSH2_HOSTKEY_TYPE_RSA: return "ssh-rsa";
        case LIBSSH2_HOSTKEY_TYPE_DSS: return "ssh-dss";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_256: return "ecdsa-sha2-nistp256";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_384: return "ecdsa-sha2-nistp384";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_521: return "ecdsa-sha2-nistp521";
        case LIBSSH2_HOSTKEY_TYPE_ED25519: return "ssh-ed25519";
        default: return "unknown";
    }
}

/**
 * Per-host algorithm options. Defaults are the modern set: no SHA-1 key exchange, no ssh-rsa (SHA-1) host-key
 * signatures, no hmac-sha1, no compression.
 *  - legacySha1: the host's 「兼容老旧设备」 switch. Appends the SHA-1 algorithms after every modern one, so a
 *    server that offers a modern algorithm still negotiates it.
 *  - compression: the host's zlib@openssh.com switch. Offers delayed (post-auth) zlib first; "none" stays last
 *    so a server without compression still connects. A libssh2 built without zlib strips the zlib names.
 */
struct SshAlgorithmOptions {
    bool legacySha1 = false;
    bool compression = false;
};

static inline const char* sshKexPreference(bool legacySha1) {
    return legacySha1 ?
        "curve25519-sha256,curve25519-sha256@libssh.org,"
        "ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521,"
        "diffie-hellman-group-exchange-sha256,"
        "diffie-hellman-group16-sha512,diffie-hellman-group18-sha512,"
        "diffie-hellman-group14-sha256,"
        "diffie-hellman-group14-sha1,diffie-hellman-group-exchange-sha1,diffie-hellman-group1-sha1" :
        "curve25519-sha256,curve25519-sha256@libssh.org,"
        "ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521,"
        "diffie-hellman-group-exchange-sha256,"
        "diffie-hellman-group16-sha512,diffie-hellman-group18-sha512,"
        "diffie-hellman-group14-sha256";
}

static inline const char* sshHostKeyPreference(bool legacySha1) {
    // An RSA host key still verifies through rsa-sha2-512/256; only the SHA-1 signature (ssh-rsa) and DSA are legacy.
    return legacySha1 ?
        "ssh-ed25519,ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,ecdsa-sha2-nistp521,"
        "rsa-sha2-512,rsa-sha2-256,ssh-rsa,ssh-dss" :
        "ssh-ed25519,ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,ecdsa-sha2-nistp521,"
        "rsa-sha2-512,rsa-sha2-256";
}

static inline const char* sshCipherPreference() {
    return "aes256-gcm@openssh.com,aes128-gcm@openssh.com,"
           "aes256-ctr,aes192-ctr,aes128-ctr,"
           "chacha20-poly1305@openssh.com";
}

static inline const char* sshMacPreference(bool legacySha1) {
    return legacySha1 ?
        "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,"
        "hmac-sha2-256,hmac-sha2-512,hmac-sha1" :
        "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,"
        "hmac-sha2-256,hmac-sha2-512";
}

static inline const char* sshCompressionPreference(bool compression) {
    return compression ? "zlib@openssh.com,zlib,none" : "none";
}

static inline void applySshAlgorithmPreferences(LIBSSH2_SESSION* session,
                                                const SshAlgorithmOptions& options = SshAlgorithmOptions()) {
    if (!session) {
        return;
    }
    // Probe, auth test, key install, jump hops and the session itself must use the same lists for one host.
    libssh2_session_method_pref(session, LIBSSH2_METHOD_KEX, sshKexPreference(options.legacySha1));
    libssh2_session_method_pref(session, LIBSSH2_METHOD_HOSTKEY, sshHostKeyPreference(options.legacySha1));
    libssh2_session_method_pref(session, LIBSSH2_METHOD_CRYPT_CS, sshCipherPreference());
    libssh2_session_method_pref(session, LIBSSH2_METHOD_CRYPT_SC, sshCipherPreference());
    libssh2_session_method_pref(session, LIBSSH2_METHOD_MAC_CS, sshMacPreference(options.legacySha1));
    libssh2_session_method_pref(session, LIBSSH2_METHOD_MAC_SC, sshMacPreference(options.legacySha1));
    // The compression list is filtered by this flag, so it is set first.
    libssh2_session_flag(session, LIBSSH2_FLAG_COMPRESS, options.compression ? 1 : 0);
    libssh2_session_method_pref(session, LIBSSH2_METHOD_COMP_CS, sshCompressionPreference(options.compression));
    libssh2_session_method_pref(session, LIBSSH2_METHOD_COMP_SC, sshCompressionPreference(options.compression));
}

#endif // SSH_ALGORITHM_PREFS_H
