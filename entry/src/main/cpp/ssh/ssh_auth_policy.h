/**
 * SSH authentication method list policy.
 *
 * libssh2 returns a comma-separated method list. Keep the parser independent
 * from a live session so fallback decisions can be tested without credentials.
 */
#ifndef SSH_AUTH_POLICY_H
#define SSH_AUTH_POLICY_H

#include <cstddef>
#include <string>

inline bool sshAuthMethodAdvertised(const std::string& methods, const char* wanted) {
    if (wanted == nullptr || *wanted == '\0') {
        return false;
    }
    const std::string target(wanted);
    size_t start = 0;
    while (start <= methods.size()) {
        const size_t end = methods.find(',', start);
        const size_t length = end == std::string::npos ? methods.size() - start : end - start;
        size_t first = start;
        while (first < start + length &&
               (methods[first] == ' ' || methods[first] == '\t')) {
            ++first;
        }
        size_t last = start + length;
        while (last > first && (methods[last - 1] == ' ' || methods[last - 1] == '\t')) {
            --last;
        }
        if (last - first == target.size() && methods.compare(first, target.size(), target) == 0) {
            return true;
        }
        if (end == std::string::npos) {
            break;
        }
        start = end + 1;
    }
    return false;
}

inline bool sshPasswordFallbackAllowsKeyboardInteractive(
    const std::string& methods, int passwordResult) {
    return passwordResult != 0 &&
        sshAuthMethodAdvertised(methods, "keyboard-interactive");
}

inline int sshPasswordFallbackFinalResult(
    int passwordResult, int keyboardInteractiveResult) {
    (void)passwordResult;
    // The fallback method was actually attempted, so its cancellation,
    // timeout or authentication result is the user-visible outcome.
    return keyboardInteractiveResult;
}

/**
 * An advertised method list is authoritative when it is non-empty.  Calling
 * a method the server did not advertise can consume a PAM challenge or make
 * some older servers close the authentication exchange before the fallback
 * method gets a chance to run.
 */
inline bool sshPasswordAuthShouldAttempt(const std::string& methods) {
    return methods.empty() || sshAuthMethodAdvertised(methods, "password");
}

/** The server accepted the key (publickey left its list) and still wants another method. */
inline bool sshPublicKeyPartiallyAccepted(const std::string& initialMethods, const std::string& remainingMethods) {
    return sshAuthMethodAdvertised(initialMethods, "publickey") && !remainingMethods.empty() &&
        !sshAuthMethodAdvertised(remainingMethods, "publickey");
}

enum class SshJumpSecondFactor { None, Password, KeyboardInteractive };

inline SshJumpSecondFactor sshJumpSecondFactor(
    const std::string& initialMethods, const std::string& remainingMethods,
    bool hasPassword, bool hasInteractiveResponses, bool allowInteractivePrompt) {
    if (!sshAuthMethodAdvertised(initialMethods, "publickey") ||
        sshAuthMethodAdvertised(remainingMethods, "publickey")) {
        return SshJumpSecondFactor::None;
    }
    const bool interactive = sshAuthMethodAdvertised(remainingMethods, "keyboard-interactive");
    if (hasInteractiveResponses && interactive) return SshJumpSecondFactor::KeyboardInteractive;
    if (hasPassword && sshAuthMethodAdvertised(remainingMethods, "password")) {
        return SshJumpSecondFactor::Password;
    }
    return allowInteractivePrompt && interactive
        ? SshJumpSecondFactor::KeyboardInteractive : SshJumpSecondFactor::None;
}

inline bool sshKeyboardInteractivePromptCanUsePassword(bool echo) {
    // Password/PAM prompts are non-echoing.  Never put the account password
    // into a visible username/OTP challenge unless the caller supplied an
    // explicit response in the ordered response list.
    return !echo;
}

/**
 * Whether the question asks for the account password. Unknown wording counts as "no": the person is asked instead,
 * because a password sent as a verification code fails the login without ever showing the question.
 */
inline bool sshKeyboardInteractivePromptAsksForPassword(const std::string& text, const std::string& context = "") {
    const auto lowered = [](const std::string& value) {
        std::string lower;
        lower.reserve(value.size());
        for (const char ch : value) {
            lower.push_back(ch >= 'A' && ch <= 'Z' ? static_cast<char>(ch - 'A' + 'a') : ch);
        }
        return lower;
    };
    // `context` is the challenge's name and instruction: it can only rule a question out.
    const std::string question = lowered(text);
    const std::string everything = question + '\n' + lowered(context);
    for (const char* word : {"one-time", "one time", "otp", "verification", "token", "code", "2fa", "mfa",
                             "authenticator", "dynamic", "new password", "动态", "動態", "一次性", "验证码", "驗證碼",
                             "令牌", "新密码", "新密碼", "短信", "ワンタイム",
                             "einmal", "usage unique", "un solo uso", "одноразов", "일회용"}) {
        if (everything.find(word) != std::string::npos) { return false; }
    }
    for (const char* word : {"password", "passwort", "mot de passe", "contraseña", "ароль", "密码", "密碼", "口令",
                             "パスワード", "비밀번호"}) {
        if (question.find(word) != std::string::npos) { return true; }
    }
    return false;
}

inline bool sshKeyboardInteractivePasswordFallbackCanAutofill(
    size_t promptCount, bool echo, bool passwordFallbackUsed, const std::string& promptText,
    const std::string& challengeText = "") {
    // A saved account password may satisfy the first PAM-style password
    // question, but it must never be sent to an MFA/OTP question, replayed
    // into a later round or duplicated across a multi-prompt challenge.
    return !passwordFallbackUsed && promptCount == 1 &&
        sshKeyboardInteractivePromptCanUsePassword(echo) &&
        sshKeyboardInteractivePromptAsksForPassword(promptText, challengeText);
}

// 虚拟组网: over a linked device's line a confirmed target key that changed stops the connection, through a jump host
// too; each jump hop keeps its own prompt (hopIndex >= 0 is a hop, < 0 the target).
inline bool sshHostKeyMayPrompt(bool promptEnabled, bool targetStrict, int hopIndex) {
    return promptEnabled && !(targetStrict && hopIndex < 0);
}

#endif
