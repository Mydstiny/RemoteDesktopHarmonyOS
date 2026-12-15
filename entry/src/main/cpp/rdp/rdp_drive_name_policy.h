#ifndef RDP_DRIVE_NAME_POLICY_H
#define RDP_DRIVE_NAME_POLICY_H

#include <algorithm>
#include <cctype>
#include <string>
#include <utility>
#include <vector>

/** Windows share names of redirected RDPDR drives (\\tsclient\<name>) and RDP-20's further folders. */
namespace RdpDriveNamePolicy {

constexpr size_t kMaxNameLength = 7;
constexpr size_t kMaxExtraFolders = 3;
using Extras = std::vector<std::pair<std::string, std::string>>;

/**
 * RDPDR PreferredDosName holds 7 characters; Windows names the drive and its \\tsclient share after it, so a longer
 * name would only be cut there. Letters, digits, `_` and `-`; space, dot and slash become `_`; the rest is dropped.
 */
inline std::string sanitize(const std::string& name) {
    std::string out;
    for (char ch : name) {
        const bool alnum = (ch >= '0' && ch <= '9') || (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z');
        if (alnum || ch == '_' || ch == '-') {
            out.push_back(ch);
        } else if (ch == ' ' || ch == '.' || ch == '/') {
            out.push_back('_');
        }
        if (out.size() >= kMaxNameLength) {
            break;
        }
    }
    return out.empty() ? "RemoteD" : out;
}

/** Windows compares share names without case. */
inline std::string key(const std::string& name) {
    std::string lowered = name;
    std::transform(lowered.begin(), lowered.end(), lowered.begin(), [](unsigned char ch) {
        return static_cast<char>(std::tolower(ch));
    });
    return lowered;
}

/**
 * RDP-20: further shared folders from ArkTS ([name, path, ...]) as RDPDR drives. ArkTS already made the names
 * unique (rdpShareRemoteNames); here a name that still clashes with the main folder or an earlier one, an empty or
 * relative path, or a path with NUL is dropped rather than shadowing another share. At most kMaxExtraFolders.
 */
inline Extras extraMounts(const std::string& mainName, const std::vector<std::string>& pairs) {
    Extras extras;
    std::vector<std::string> taken {key(sanitize(mainName))};
    for (size_t index = 0; index + 1 < pairs.size() && extras.size() < kMaxExtraFolders; index += 2) {
        const std::string name = sanitize(pairs[index]);
        const std::string& path = pairs[index + 1];
        const std::string nameKey = key(name);
        if (path.empty() || path[0] != '/' || path.find('\0') != std::string::npos ||
            std::find(taken.begin(), taken.end(), nameKey) != taken.end()) {
            continue;
        }
        taken.push_back(nameKey);
        extras.emplace_back(name, path);
    }
    return extras;
}

}  // namespace RdpDriveNamePolicy

#endif  // RDP_DRIVE_NAME_POLICY_H
