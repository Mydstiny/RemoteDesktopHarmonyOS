#include "rdp_auth_identity_policy.h"

#include <cctype>
#include <cstring>

namespace {

constexpr const char* kMicrosoftAccount = "MicrosoftAccount";
constexpr const char* kAzureAd = "AzureAD";

char toLowerAscii(char ch) {
    return static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
}

std::string trimWhitespace(const std::string& value) {
    std::size_t start = 0;
    while (start < value.size() && std::isspace(static_cast<unsigned char>(value[start])) != 0) {
        ++start;
    }
    std::size_t end = value.size();
    while (end > start && std::isspace(static_cast<unsigned char>(value[end - 1])) != 0) {
        --end;
    }
    return value.substr(start, end - start);
}

bool startsWithIgnoreCase(const std::string& value, const char* prefix) {
    const std::size_t len = std::strlen(prefix);
    if (value.size() < len) {
        return false;
    }
    for (std::size_t i = 0; i < len; ++i) {
        if (toLowerAscii(value[i]) != toLowerAscii(prefix[i])) {
            return false;
        }
    }
    return true;
}

bool equalsIgnoreCase(const std::string& value, const char* other) {
    const std::size_t len = std::strlen(other);
    if (value.size() != len) {
        return false;
    }
    for (std::size_t i = 0; i < len; ++i) {
        if (toLowerAscii(value[i]) != toLowerAscii(other[i])) {
            return false;
        }
    }
    return true;
}

bool containsEmailMarker(const std::string& value) {
    const std::size_t at = value.find('@');
    return at != std::string::npos && at > 0;
}

RdpAuthIdentity splitDomainUser(const std::string& value, const char* modeName) {
    const std::size_t slash = value.find('\\');
    if (slash == std::string::npos || slash == 0 || slash >= value.size() - 1) {
        return { value, "", modeName };
    }
    return { value.substr(slash + 1), value.substr(0, slash), modeName };
}

std::string stripPrefixIgnoreCase(const std::string& value, const char* prefix) {
    return startsWithIgnoreCase(value, prefix) ? value.substr(std::strlen(prefix)) : value;
}

std::string stripMicrosoftPrefix(const std::string& value) {
    return stripPrefixIgnoreCase(value, "MicrosoftAccount\\");
}

std::string stripAzureAdPrefix(const std::string& value) {
    std::string user = stripPrefixIgnoreCase(value, ".\\AzureAD\\");
    user = stripPrefixIgnoreCase(user, "\\AzureAD\\");
    user = stripPrefixIgnoreCase(user, "AzureAD\\");
    return user;
}

} // namespace

RdpAuthIdentity NormalizeRdpAuthIdentity(const std::string& username,
                                         const std::string& domain,
                                         int mode) {
    const std::string trimmedUser = trimWhitespace(username);
    const std::string trimmedDomain = trimWhitespace(domain);
    if (trimmedUser.empty()) {
        return { trimmedUser, trimmedDomain, "empty" };
    }

    if (mode == RDP_AUTH_IDENTITY_AZUREAD_DOT_DOMAIN) {
        const std::string user = stripAzureAdPrefix(trimmedUser);
        return { std::string(kAzureAd) + "\\" + user, ".", "azuread-dot-domain" };
    }

    if (mode == RDP_AUTH_IDENTITY_AZUREAD_DOMAIN) {
        const std::string user = stripAzureAdPrefix(trimmedUser);
        return { user, kAzureAd, "azuread-domain" };
    }

    if (startsWithIgnoreCase(trimmedUser, ".\\AzureAD\\") ||
        startsWithIgnoreCase(trimmedUser, "\\AzureAD\\") ||
        startsWithIgnoreCase(trimmedUser, "AzureAD\\")) {
        return NormalizeRdpAuthIdentity(trimmedUser, trimmedDomain, RDP_AUTH_IDENTITY_AZUREAD_DOT_DOMAIN);
    }

    const bool hasMicrosoftPrefix = startsWithIgnoreCase(trimmedUser, "MicrosoftAccount\\");
    const std::size_t slash = trimmedUser.find('\\');
    if (slash != std::string::npos && slash > 0 && slash < trimmedUser.size() - 1 && !hasMicrosoftPrefix) {
        return splitDomainUser(trimmedUser, "explicit-domain");
    }

    if (!trimmedDomain.empty() && !hasMicrosoftPrefix && !equalsIgnoreCase(trimmedDomain, kMicrosoftAccount)) {
        if (equalsIgnoreCase(trimmedDomain, kAzureAd)) {
            return { stripAzureAdPrefix(trimmedUser), kAzureAd, "azuread-domain" };
        }
        return { trimmedUser, trimmedDomain, "explicit-domain" };
    }

    if (hasMicrosoftPrefix || equalsIgnoreCase(trimmedDomain, kMicrosoftAccount) ||
        containsEmailMarker(trimmedUser)) {
        const std::string email = stripMicrosoftPrefix(trimmedUser);
        if (mode == RDP_AUTH_IDENTITY_BARE_EMAIL) {
            return { email, "", "bare-email" };
        }
        if (mode == RDP_AUTH_IDENTITY_MICROSOFT_PREFIX) {
            return { std::string(kMicrosoftAccount) + "\\" + email, "", "microsoft-prefix" };
        }
        return { email, kMicrosoftAccount, "microsoft-domain" };
    }

    return { trimmedUser, trimmedDomain, "plain" };
}
