#ifndef SSH_FILE_FALLBACK_H
#define SSH_FILE_FALLBACK_H

// File transfer for SSH servers without an SFTP subsystem (OpenWrt/dropbear
// routers, minimal containers). Pure helpers only: no libssh2, no OHOS
// headers, so the command builders and the `ls` parser are host-testable.
//
// Channel order: SFTP -> SCP (libssh2_scp_*) -> shell `cat`. Directory
// browsing and mutations without SFTP always run through exec commands.

#include <cstdint>
#include <string>
#include <vector>

namespace remotedesk::ssh {

// Numeric values are part of the N-API contract (ArkTS persists them).
enum class SshFileChannel : int {
    Unknown = 0,
    Sftp = 1,
    Scp = 2,
    Shell = 3,
    None = 4,
};

enum class SshFileChannelPreference : int {
    Auto = 0,   // SFTP, then SCP, then shell
    Sftp = 1,   // SFTP only (pre-fallback behaviour)
    Scp = 2,    // skip SFTP; SCP when the server has scp, else shell
};

const char* SshFileChannelName(SshFileChannel channel);
SshFileChannelPreference SshFileChannelPreferenceFromInt(int value);

// Whether SFTP init should be attempted for this preference.
bool SshFileChannelPreferenceTriesSftp(SshFileChannelPreference preference);

struct SshFallbackProbe {
    bool ok = false;    // the probe command ran and printed its end marker
    bool scp = false;   // `scp` is on the remote PATH
    bool cat = false;   // `cat` is on the remote PATH
    bool dd = false;    // `dd` is on the remote PATH (ranged reads)
};

// Shell command run on an exec channel to discover the fallback tools.
std::string BuildSshFallbackProbeCommand();
SshFallbackProbe ParseSshFallbackProbeOutput(const std::string& output);
// Channel used after SFTP was skipped or found unavailable.
SshFileChannel ResolveSshFallbackChannel(SshFileChannelPreference preference,
                                         const SshFallbackProbe& probe);

// POSIX single-quote quoting. A leading '-' is protected with "./" so the
// path can never be parsed as an option by cat/dd/tail/rm.
std::string SshShellQuote(const std::string& value);
std::string SshShellPathArg(const std::string& path);
// Rejects empty paths and embedded NUL bytes.
bool SshFallbackPathAcceptable(const std::string& path);

// Exit codes used by the generated commands so the adapter can map them.
constexpr int kSshFallbackExitNotFound = 2;
// First output line of the list command when GNU `ls -b` escaped the names.
constexpr const char* kSshFallbackLsEscapedMarker = "#remotedesk-ls-escaped";
constexpr int kSshFallbackExitOffsetMismatch = 3;
constexpr int kSshFallbackExitIsDirectory = 21;
constexpr int kSshFallbackExitExists = 17;

std::string BuildSshFallbackListCommand(const std::string& directory);
std::string BuildSshFallbackReadCommand(const std::string& path, uint64_t offset,
                                        uint32_t length, bool haveDd = true);
// Upload a chunk from stdin. offset == 0 && truncate creates/truncates; any
// other offset must equal the current remote size (sequential append only).
std::string BuildSshFallbackWriteCommand(const std::string& path, uint64_t offset,
                                         bool truncate);
std::string BuildSshFallbackRemoveFileCommand(const std::string& path);
std::string BuildSshFallbackRemoveDirCommand(const std::string& path);
std::string BuildSshFallbackMakeDirCommand(const std::string& path);
// atomic=false keeps SFTP rename semantics (fail if the target exists);
// atomic=true replaces the target with rename(2) via `mv -f`.
std::string BuildSshFallbackRenameCommand(const std::string& from, const std::string& to,
                                          bool atomic);
// Whole-file stream commands for the shell channel.
std::string BuildSshFallbackStreamUploadCommand(const std::string& path);
std::string BuildSshFallbackStreamDownloadCommand(const std::string& path);

struct SshFallbackEntry {
    std::string name;
    std::string path;
    std::string linkTarget;
    bool isDirectory = false;
    bool isSymbolicLink = false;
    bool isSpecialFile = false;
    int64_t size = -1;
    int64_t mode = 0;
    int64_t uid = -1;
    int64_t gid = -1;
    int64_t mtime = -1;
};

// Decodes a GNU `ls -b` (escape quoting style) name; false on a dangling '\\'.
bool UnescapeSshFallbackLsName(const std::string& escaped, std::string& name);

// Parses `ls -lan` output (GNU --full-time, busybox --full-time/-e, BSD and
// plain busybox formats). After kSshFallbackLsEscapedMarker, names are
// GNU `ls -b` escaped and decoded. `nowEpoch` resolves year-less dates. Lines that
// cannot be parsed are skipped and counted in `skipped`.
bool ParseSshFallbackLsOutput(const std::string& output, const std::string& directory,
                              int64_t nowEpoch, std::vector<SshFallbackEntry>& entries,
                              size_t* skipped = nullptr);

std::string JoinSshFallbackPath(const std::string& directory, const std::string& name);
int64_t SshFallbackModeFromPermissions(const std::string& permissions);
// Days-from-civil helper exposed for tests.
int64_t SshFallbackEpochFromCivil(int year, int month, int day, int hour, int minute,
                                  int second);

}  // namespace remotedesk::ssh

#endif  // SSH_FILE_FALLBACK_H
