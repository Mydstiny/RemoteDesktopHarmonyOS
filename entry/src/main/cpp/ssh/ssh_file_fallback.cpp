#include "ssh_file_fallback.h"

#include <cctype>
#include <cstdlib>
#include <cstring>

namespace remotedesk::ssh {

namespace {

constexpr const char* kProbeHasPrefix = "RDHAS=";
constexpr const char* kProbeEnd = "RDPROBE=END";

struct Token {
    size_t begin = 0;
    size_t end = 0;
};

std::vector<Token> Tokenize(const std::string& line) {
    std::vector<Token> tokens;
    size_t index = 0;
    while (index < line.size()) {
        while (index < line.size() && (line[index] == ' ' || line[index] == '\t')) { ++index; }
        if (index >= line.size()) { break; }
        Token token;
        token.begin = index;
        while (index < line.size() && line[index] != ' ' && line[index] != '\t') { ++index; }
        token.end = index;
        tokens.push_back(token);
    }
    return tokens;
}

std::string TokenText(const std::string& line, const Token& token) {
    return line.substr(token.begin, token.end - token.begin);
}

bool AllDigits(const std::string& text) {
    if (text.empty()) { return false; }
    for (char ch : text) {
        if (ch < '0' || ch > '9') { return false; }
    }
    return true;
}

bool ParseInt64(const std::string& text, int64_t& value) {
    if (!AllDigits(text) || text.size() > 18) { return false; }
    value = std::strtoll(text.c_str(), nullptr, 10);
    return true;
}

int MonthIndex(const std::string& text) {
    static const char* const kMonths[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                          "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    for (int index = 0; index < 12; ++index) {
        if (text == kMonths[index]) { return index + 1; }
    }
    return 0;
}

bool IsWeekday(const std::string& text) {
    static const char* const kDays[] = {"Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"};
    for (const char* day : kDays) {
        if (text == day) { return true; }
    }
    return false;
}

// "HH:MM" or "HH:MM:SS" with an optional ".fraction".
bool ParseClock(const std::string& text, int& hour, int& minute, int& second) {
    hour = minute = second = 0;
    const size_t dot = text.find('.');
    const std::string clock = dot == std::string::npos ? text : text.substr(0, dot);
    if (clock.size() != 5 && clock.size() != 8) { return false; }
    if (clock[2] != ':' || (clock.size() == 8 && clock[5] != ':')) { return false; }
    const std::string hh = clock.substr(0, 2);
    const std::string mm = clock.substr(3, 2);
    const std::string ss = clock.size() == 8 ? clock.substr(6, 2) : "00";
    if (!AllDigits(hh) || !AllDigits(mm) || !AllDigits(ss)) { return false; }
    hour = std::atoi(hh.c_str());
    minute = std::atoi(mm.c_str());
    second = std::atoi(ss.c_str());
    return hour < 24 && minute < 60 && second < 61;
}

bool ParseIsoDate(const std::string& text, int& year, int& month, int& day) {
    if (text.size() != 10 || text[4] != '-' || text[7] != '-') { return false; }
    const std::string yy = text.substr(0, 4);
    const std::string mm = text.substr(5, 2);
    const std::string dd = text.substr(8, 2);
    if (!AllDigits(yy) || !AllDigits(mm) || !AllDigits(dd)) { return false; }
    year = std::atoi(yy.c_str());
    month = std::atoi(mm.c_str());
    day = std::atoi(dd.c_str());
    return month >= 1 && month <= 12 && day >= 1 && day <= 31;
}

// "+0800" / "-0530" -> seconds east of UTC.
bool ParseZone(const std::string& text, int64_t& offsetSeconds) {
    if (text.size() != 5 || (text[0] != '+' && text[0] != '-') || !AllDigits(text.substr(1))) {
        return false;
    }
    const int hours = std::atoi(text.substr(1, 2).c_str());
    const int minutes = std::atoi(text.substr(3, 2).c_str());
    offsetSeconds = static_cast<int64_t>(hours * 3600 + minutes * 60);
    if (text[0] == '-') { offsetSeconds = -offsetSeconds; }
    return true;
}

void CivilFromEpoch(int64_t epoch, int& year) {
    int64_t days = epoch >= 0 ? epoch / 86400 : (epoch - 86399) / 86400;
    days += 719468;
    const int64_t era = (days >= 0 ? days : days - 146096) / 146097;
    const int64_t doe = days - era * 146097;
    const int64_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int64_t y = yoe + era * 400;
    const int64_t doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const int64_t mp = (5 * doy + 2) / 153;
    const int64_t m = mp + (mp < 10 ? 3 : -9);
    if (m <= 2) { ++y; }
    year = static_cast<int>(y);
}

bool PermissionsLookValid(const std::string& text) {
    if (text.size() < 10) { return false; }
    if (std::strchr("-dlcbps", text[0]) == nullptr) { return false; }
    for (size_t index = 1; index < 10; ++index) {
        if (std::strchr("rwxsStTl-", text[index]) == nullptr) { return false; }
    }
    // Trailing ACL / xattr / SELinux markers ('+', '@', '.') are allowed.
    for (size_t index = 10; index < text.size(); ++index) {
        if (std::strchr("+@.", text[index]) == nullptr) { return false; }
    }
    return true;
}

}  // namespace

const char* SshFileChannelName(SshFileChannel channel) {
    switch (channel) {
        case SshFileChannel::Sftp: return "sftp";
        case SshFileChannel::Scp: return "scp";
        case SshFileChannel::Shell: return "shell";
        case SshFileChannel::None: return "none";
        case SshFileChannel::Unknown: break;
    }
    return "unknown";
}

SshFileChannelPreference SshFileChannelPreferenceFromInt(int value) {
    switch (value) {
        case 1: return SshFileChannelPreference::Sftp;
        case 2: return SshFileChannelPreference::Scp;
        default: return SshFileChannelPreference::Auto;
    }
}

bool SshFileChannelPreferenceTriesSftp(SshFileChannelPreference preference) {
    return preference != SshFileChannelPreference::Scp;
}

std::string BuildSshFallbackProbeCommand() {
    return "for c in scp cat dd; do command -v \"$c\" >/dev/null 2>&1 && echo \"RDHAS=$c\"; "
           "done; echo RDPROBE=END";
}

SshFallbackProbe ParseSshFallbackProbeOutput(const std::string& output) {
    SshFallbackProbe probe;
    size_t start = 0;
    while (start <= output.size()) {
        size_t end = output.find('\n', start);
        if (end == std::string::npos) { end = output.size(); }
        std::string line = output.substr(start, end - start);
        while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) { line.pop_back(); }
        if (line == kProbeEnd) {
            probe.ok = true;
        } else if (line.rfind(kProbeHasPrefix, 0) == 0) {
            const std::string tool = line.substr(std::strlen(kProbeHasPrefix));
            if (tool == "scp") { probe.scp = true; }
            if (tool == "cat") { probe.cat = true; }
            if (tool == "dd") { probe.dd = true; }
        }
        if (end >= output.size()) { break; }
        start = end + 1;
    }
    return probe;
}

SshFileChannel ResolveSshFallbackChannel(SshFileChannelPreference preference,
                                         const SshFallbackProbe& probe) {
    if (preference == SshFileChannelPreference::Sftp || !probe.ok) {
        return SshFileChannel::None;
    }
    if (probe.scp) { return SshFileChannel::Scp; }
    if (probe.cat) { return SshFileChannel::Shell; }
    return SshFileChannel::None;
}

std::string SshShellQuote(const std::string& value) {
    std::string quoted = "'";
    for (char ch : value) {
        if (ch == '\'') {
            quoted += "'\\''";
        } else {
            quoted += ch;
        }
    }
    quoted += "'";
    return quoted;
}

std::string SshShellPathArg(const std::string& path) {
    if (!path.empty() && path[0] == '-') {
        return SshShellQuote("./" + path);
    }
    return SshShellQuote(path);
}

bool SshFallbackPathAcceptable(const std::string& path) {
    return !path.empty() && path.find('\0') == std::string::npos;
}

std::string BuildSshFallbackListCommand(const std::string& directory) {
    const std::string dir = directory.empty() ? "." : directory;
    return "LC_ALL=C; export LC_ALL; cd " + SshShellPathArg(dir) +
        " 2>/dev/null || exit " + std::to_string(kSshFallbackExitNotFound) +
        // GNU ls prints names raw to a pipe, so a name holding a newline could
        // forge a second entry. -b escapes them; the marker tells the parser.
        "; if ls -d -b --full-time . >/dev/null 2>&1; then echo '" + kSshFallbackLsEscapedMarker +
        "'; ls -lanb --full-time; elif ls -d --full-time . >/dev/null 2>&1; then ls -lan --full-time;"
        " else ls -lan; fi";
}

std::string BuildSshFallbackReadCommand(const std::string& path, uint64_t offset,
                                        uint32_t length, bool haveDd) {
    const std::string arg = SshShellPathArg(path);
    std::string command = "[ -f " + arg + " ] || exit " +
        std::to_string(kSshFallbackExitNotFound) + "; ";
    if (haveDd) {
        // Largest power-of-two block (<= 4 KiB) that divides the offset, so
        // `skip` is exact. The transfer engine reads 64 KiB-aligned chunks.
        uint64_t block = 4096;
        while (block > 1 && offset % block != 0) { block /= 2; }
        const uint64_t count = (static_cast<uint64_t>(length) + block - 1) / block;
        command += "dd if=" + arg + " bs=" + std::to_string(block) + " skip=" +
            std::to_string(offset / block) + " count=" + std::to_string(count) +
            " 2>/dev/null";
    } else {
        command += "tail -c +" + std::to_string(offset + 1) + " " + arg + " | head -c " +
            std::to_string(length);
    }
    return command;
}

std::string BuildSshFallbackWriteCommand(const std::string& path, uint64_t offset,
                                         bool truncate) {
    const std::string arg = SshShellPathArg(path);
    if (offset == 0 && truncate) {
        return "cat > " + arg;
    }
    const std::string mismatch = std::to_string(kSshFallbackExitOffsetMismatch);
    // Size via `ls -lnd` (field 5) instead of wc/stat, which minimal
    // systems may lack; globbing is off so the name cannot expand.
    return "[ -f " + arg + " ] || exit " + std::to_string(kSshFallbackExitNotFound) +
        "; set -f; set -- $(ls -lnd " + arg + "); [ \"$5\" -eq " +
        std::to_string(offset) + " ] || exit " + mismatch + "; cat >> " + arg;
}

std::string BuildSshFallbackRemoveFileCommand(const std::string& path) {
    const std::string arg = SshShellPathArg(path);
    return "if [ -d " + arg + " ] && [ ! -L " + arg + " ]; then exit " +
        std::to_string(kSshFallbackExitIsDirectory) + "; fi; [ -e " + arg + " ] || [ -L " +
        arg + " ] || exit " + std::to_string(kSshFallbackExitNotFound) + "; rm -f " + arg;
}

std::string BuildSshFallbackRemoveDirCommand(const std::string& path) {
    const std::string arg = SshShellPathArg(path);
    return "[ -d " + arg + " ] || exit " + std::to_string(kSshFallbackExitNotFound) +
        "; rmdir " + arg;
}

std::string BuildSshFallbackMakeDirCommand(const std::string& path) {
    const std::string arg = SshShellPathArg(path);
    return "if [ -e " + arg + " ] || [ -L " + arg + " ]; then exit " +
        std::to_string(kSshFallbackExitExists) + "; fi; mkdir " + arg;
}

std::string BuildSshFallbackRenameCommand(const std::string& from, const std::string& to,
                                          bool atomic) {
    const std::string source = SshShellPathArg(from);
    const std::string target = SshShellPathArg(to);
    const std::string missing = "{ [ -e " + source + " ] || [ -L " + source + " ]; } || exit " +
        std::to_string(kSshFallbackExitNotFound) + "; ";
    if (atomic) {
        return missing + "if [ -d " + target + " ] && [ ! -L " + target + " ]; then exit " +
            std::to_string(kSshFallbackExitIsDirectory) + "; fi; mv -f " + source + " " + target;
    }
    return missing + "if [ -e " + target + " ] || [ -L " + target + " ]; then exit " +
        std::to_string(kSshFallbackExitExists) + "; fi; mv " + source + " " + target;
}

std::string BuildSshFallbackStreamUploadCommand(const std::string& path) {
    return "cat > " + SshShellPathArg(path);
}

std::string BuildSshFallbackStreamDownloadCommand(const std::string& path) {
    const std::string arg = SshShellPathArg(path);
    return "[ -f " + arg + " ] || exit " + std::to_string(kSshFallbackExitNotFound) +
        "; cat " + arg;
}

std::string JoinSshFallbackPath(const std::string& directory, const std::string& name) {
    if (directory.empty() || directory == ".") { return name; }
    if (directory == "/") { return "/" + name; }
    if (directory.back() == '/') { return directory + name; }
    return directory + "/" + name;
}

int64_t SshFallbackModeFromPermissions(const std::string& permissions) {
    if (permissions.size() < 10) { return 0; }
    int64_t mode = 0;
    switch (permissions[0]) {
        case '-': mode = 0100000; break;
        case 'd': mode = 0040000; break;
        case 'l': mode = 0120000; break;
        case 'c': mode = 0020000; break;
        case 'b': mode = 0060000; break;
        case 'p': mode = 0010000; break;
        case 's': mode = 0140000; break;
        default: return 0;
    }
    const int64_t bits[9] = {0400, 0200, 0100, 040, 020, 010, 04, 02, 01};
    for (int index = 0; index < 9; ++index) {
        const char ch = permissions[static_cast<size_t>(index + 1)];
        const bool execPosition = index == 2 || index == 5 || index == 8;
        if (ch == 'r' || ch == 'w' || ch == 'x') { mode |= bits[index]; }
        if (execPosition && (ch == 's' || ch == 't')) { mode |= bits[index]; }
        if (index == 2 && (ch == 's' || ch == 'S')) { mode |= 04000; }
        if (index == 5 && (ch == 's' || ch == 'S' || ch == 'l')) { mode |= 02000; }
        if (index == 8 && (ch == 't' || ch == 'T')) { mode |= 01000; }
    }
    return mode;
}

int64_t SshFallbackEpochFromCivil(int year, int month, int day, int hour, int minute,
                                  int second) {
    int64_t y = year;
    const int64_t m = month;
    y -= m <= 2 ? 1 : 0;
    const int64_t era = (y >= 0 ? y : y - 399) / 400;
    const int64_t yoe = y - era * 400;
    const int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + day - 1;
    const int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    const int64_t days = era * 146097 + doe - 719468;
    return days * 86400 + hour * 3600 + minute * 60 + second;
}

bool UnescapeSshFallbackLsName(const std::string& escaped, std::string& name) {
    name.clear();
    for (size_t index = 0; index < escaped.size(); ++index) {
        const char ch = escaped[index];
        if (ch != '\\') { name.push_back(ch); continue; }
        if (++index >= escaped.size()) { return false; }
        const char next = escaped[index];
        if (next >= '0' && next <= '7') {
            int value = 0;
            size_t digits = 0;
            while (digits < 3 && index < escaped.size() && escaped[index] >= '0' &&
                   escaped[index] <= '7') {
                value = value * 8 + (escaped[index] - '0');
                ++index;
                ++digits;
            }
            --index;
            if (value > 0xFF) { return false; }
            name.push_back(static_cast<char>(value));
            continue;
        }
        switch (next) {
            case 'n': name.push_back('\n'); break;
            case 't': name.push_back('\t'); break;
            case 'r': name.push_back('\r'); break;
            case 'a': name.push_back('\a'); break;
            case 'b': name.push_back('\b'); break;
            case 'f': name.push_back('\f'); break;
            case 'v': name.push_back('\v'); break;
            default: name.push_back(next); break;  // \\ \  \" \' \?
        }
    }
    return true;
}

bool ParseSshFallbackLsOutput(const std::string& output, const std::string& directory,
                              int64_t nowEpoch, std::vector<SshFallbackEntry>& entries,
                              size_t* skipped) {
    entries.clear();
    size_t skippedLines = 0;
    bool escapedNames = false;
    int currentYear = 1970;
    CivilFromEpoch(nowEpoch, currentYear);
    size_t start = 0;
    while (start < output.size()) {
        size_t end = output.find('\n', start);
        if (end == std::string::npos) { end = output.size(); }
        std::string line = output.substr(start, end - start);
        start = end + 1;
        if (!line.empty() && line.back() == '\r') { line.pop_back(); }
        if (line == kSshFallbackLsEscapedMarker) { escapedNames = true; continue; }
        if (line.empty() || line.rfind("total ", 0) == 0) { continue; }
        const std::vector<Token> tokens = Tokenize(line);
        if (tokens.size() < 8) { ++skippedLines; continue; }
        const std::string permissions = TokenText(line, tokens[0]);
        if (!PermissionsLookValid(permissions)) { ++skippedLines; continue; }
        SshFallbackEntry entry;
        entry.mode = SshFallbackModeFromPermissions(permissions);
        int64_t number = 0;
        entry.uid = ParseInt64(TokenText(line, tokens[2]), number) ? number : -1;
        entry.gid = ParseInt64(TokenText(line, tokens[3]), number) ? number : -1;
        size_t index = 4;
        const char type = permissions[0];
        if (type == 'c' || type == 'b') {
            const std::string major = TokenText(line, tokens[index]);
            entry.size = 0;
            index += major.back() == ',' ? 2 : 1;
        } else {
            if (!ParseInt64(TokenText(line, tokens[index]), number)) { ++skippedLines; continue; }
            entry.size = number;
            ++index;
        }
        if (index + 2 >= tokens.size()) { ++skippedLines; continue; }
        int year = 0;
        int month = 0;
        int day = 0;
        int hour = 0;
        int minute = 0;
        int second = 0;
        int64_t zone = 0;
        size_t lastDateToken = 0;
        const std::string first = TokenText(line, tokens[index]);
        if (ParseIsoDate(first, year, month, day)) {
            // GNU / busybox --full-time: 2026-11-18 12:34:56.000000000 +0800
            if (!ParseClock(TokenText(line, tokens[index + 1]), hour, minute, second)) {
                ++skippedLines;
                continue;
            }
            lastDateToken = index + 1;
            if (index + 3 < tokens.size() && ParseZone(TokenText(line, tokens[index + 2]), zone)) {
                lastDateToken = index + 2;
            }
        } else if (IsWeekday(first) && index + 4 < tokens.size()) {
            // busybox -e: Tue Nov 18 12:34:56 2026
            month = MonthIndex(TokenText(line, tokens[index + 1]));
            const std::string dayText = TokenText(line, tokens[index + 2]);
            const std::string yearText = TokenText(line, tokens[index + 4]);
            if (month == 0 || !AllDigits(dayText) || !AllDigits(yearText) ||
                !ParseClock(TokenText(line, tokens[index + 3]), hour, minute, second)) {
                ++skippedLines;
                continue;
            }
            day = std::atoi(dayText.c_str());
            year = std::atoi(yearText.c_str());
            lastDateToken = index + 4;
        } else if (MonthIndex(first) != 0) {
            // Plain: "Nov 18 12:34" (this year) or "Nov 18  2024"
            month = MonthIndex(first);
            const std::string dayText = TokenText(line, tokens[index + 1]);
            const std::string third = TokenText(line, tokens[index + 2]);
            if (!AllDigits(dayText)) { ++skippedLines; continue; }
            day = std::atoi(dayText.c_str());
            if (AllDigits(third) && third.size() == 4) {
                year = std::atoi(third.c_str());
            } else if (ParseClock(third, hour, minute, second)) {
                year = currentYear;
                const int64_t candidate =
                    SshFallbackEpochFromCivil(year, month, day, hour, minute, second);
                if (candidate > nowEpoch + 86400) { year -= 1; }
            } else {
                ++skippedLines;
                continue;
            }
            lastDateToken = index + 2;
        } else {
            ++skippedLines;
            continue;
        }
        if (lastDateToken + 1 >= tokens.size() && tokens[lastDateToken].end + 1 >= line.size()) {
            ++skippedLines;
            continue;
        }
        // Exactly one separator precedes the name; keep inner/trailing spaces.
        std::string name = line.substr(tokens[lastDateToken].end + 1);
        if (type == 'l') {
            // With -b every space inside a name is escaped, so the arrow is unambiguous.
            const size_t arrow = name.find(" -> ");
            if (arrow != std::string::npos) {
                entry.linkTarget = name.substr(arrow + 4);
                name = name.substr(0, arrow);
            }
        }
        if (escapedNames) {
            std::string decoded;
            std::string target;
            if (!UnescapeSshFallbackLsName(name, decoded) ||
                !UnescapeSshFallbackLsName(entry.linkTarget, target)) {
                ++skippedLines;
                continue;
            }
            name = decoded;
            entry.linkTarget = target;
        }
        if (name.empty() || name == "." || name == ".." || name.find('/') != std::string::npos) {
            if (name != "." && name != "..") { ++skippedLines; }
            continue;
        }
        entry.mtime = SshFallbackEpochFromCivil(year, month, day, hour, minute, second) - zone;
        if (entry.mtime < 0) { entry.mtime = -1; }
        entry.name = name;
        entry.path = JoinSshFallbackPath(directory.empty() ? "." : directory, name);
        entry.isDirectory = type == 'd';
        entry.isSymbolicLink = type == 'l';
        entry.isSpecialFile = type != 'd' && type != 'l' && type != '-';
        entries.push_back(entry);
    }
    if (skipped != nullptr) { *skipped = skippedLines; }
    return true;
}

}  // namespace remotedesk::ssh
