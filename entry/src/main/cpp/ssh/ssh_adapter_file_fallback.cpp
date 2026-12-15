/**
 * ssh_adapter_file_fallback.cpp — 无 SFTP 子系统时的文件通道。
 *
 * 顺序：SFTP → SCP（libssh2_scp_*）→ shell `cat`。目录浏览与删除/改名/建目录
 * 在没有 SFTP 时一律走 exec 命令（ls/rm/mv/mkdir，路径统一单引号引用）。
 * 整文件传输走 openRemoteStream/…：同一条 channel 跨多次 N-API 调用保持打开，
 * 每次只做不超过 32 KiB 的非阻塞片段，片段之间把 reactor 让给终端输入。
 */
#include "ssh_adapter.h"
#include "common/safe_log.h"
#if defined(RDP_TESTS_ONLY)
#define LOG_APP 0
#define OH_LOG_ERROR(...) ((void)0)
#define OH_LOG_INFO(...) ((void)0)
#define OH_LOG_WARN(...) ((void)0)
#else
#include <hilog/log.h>
#endif
#include <algorithm>
#include <chrono>
#include <ctime>
#include <functional>
#include <sys/stat.h>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x0010
#define LOG_TAG "SSH_FILE_FALLBACK"

using remotedesk::ssh::SshFileChannel;
using remotedesk::ssh::SshFileChannelPreference;

namespace {

constexpr int kFallbackProbeTimeoutMs = 15000;
constexpr int kFallbackListTimeoutMs = 30000;
constexpr int kFallbackChunkTimeoutMs = 60000;
constexpr size_t kFallbackStreamSlice = 32 * 1024;
// A stream call without any progress for this long fails instead of pinning
// the owner reactor; the next call (retry) starts from a fresh channel.
constexpr auto kFallbackStreamStall = std::chrono::seconds(45);

int MapFallbackExit(int exitCode, int failure) {
    return exitCode == 0 ? 0 : failure;
}

}  // namespace

void SshAdapter::setFileChannelPreference(int preference) {
    const int normalized = static_cast<int>(
        remotedesk::ssh::SshFileChannelPreferenceFromInt(preference));
    const int previous = fileChannelPreference_.exchange(normalized, std::memory_order_acq_rel);
    if (previous != normalized) {
        // Re-resolve on the next file operation. A live SFTP handle is kept:
        // "SCP first" only changes the choice for a connection that has not
        // resolved yet or for the next reconnect.
        const int current = fileChannel_.load(std::memory_order_acquire);
        if (current != static_cast<int>(SshFileChannel::Sftp)) {
            fileChannel_.store(static_cast<int>(SshFileChannel::Unknown), std::memory_order_release);
        }
    }
}

int SshAdapter::fileChannelPreference() const {
    return fileChannelPreference_.load(std::memory_order_acquire);
}

SshFileChannel SshAdapter::currentFileChannel() const {
    return static_cast<SshFileChannel>(fileChannel_.load(std::memory_order_acquire));
}

int SshAdapter::resolveFileChannel(SshFileChannel& channel) {
    if (!isReactorThread() && readerRunning_.load(std::memory_order_acquire)) {
        return runOnReactor([this, &channel]() {
            return resolveFileChannelOnOwner(channel);
        });
    }
    return resolveFileChannelOnOwner(channel);
}

int SshAdapter::resolveFileChannelOnOwner(SshFileChannel& channel) {
    channel = currentFileChannel();
    if (channel != SshFileChannel::Unknown && channel != SshFileChannel::None) {
        return 0;
    }
    if (channel == SshFileChannel::None) {
        return ERR_SSH_SFTP_UNAVAILABLE;
    }
    const SshFileChannelPreference preference =
        remotedesk::ssh::SshFileChannelPreferenceFromInt(fileChannelPreference());
    int sftpError = 0;
    if (remotedesk::ssh::SshFileChannelPreferenceTriesSftp(preference)) {
        std::lock_guard<std::recursive_mutex> lifecycleLock(lifecycleMutex_);
        std::lock_guard<std::mutex> sftpLock(sftpOperationMutex_);
        std::unique_lock<std::mutex> sessionLock(sessionMutex_);
        sftpError = ensureSftpLocked(sessionLock);
        if (sftpError == 0) {
            fileChannel_.store(static_cast<int>(SshFileChannel::Sftp), std::memory_order_release);
            channel = SshFileChannel::Sftp;
            return 0;
        }
        if (sftpError == ERR_SSH_SESSION_CLOSED || session_ == nullptr ||
            state_.load(std::memory_order_acquire) != ConnectionState::CONNECTED) {
            return sftpError;
        }
        if (!sftpSubsystemRefused_) {
            // Transient (MaxSessions, a refused channel open, a timeout):
            // report it and try SFTP again next time; never cache a fallback.
            OH_LOG_WARN(LOG_APP, "[FILE] SFTP 暂时不可用，不降级: err=%{public}d", sftpError);
            return sftpError;
        }
    }
    // SFTP was skipped or refused. An exec round trip tells a missing
    // subsystem (session alive) apart from a dying transport, and discovers
    // which fallback tools the server has.
    SshCommandResult probeResult;
    const int probeRc = executeChannelRequest(
        remotedesk::ssh::BuildSshFallbackProbeCommand(), false, probeResult,
        kFallbackProbeTimeoutMs);
    if (probeRc != 0) {
        OH_LOG_WARN(LOG_APP, "[FILE] 后备探测失败: sftp=%{public}d probe=%{public}d",
                    sftpError, probeRc);
        return sftpError != 0 ? sftpError : probeRc;
    }
    const std::string output(probeResult.stdoutBytes.begin(), probeResult.stdoutBytes.end());
    const remotedesk::ssh::SshFallbackProbe probe =
        remotedesk::ssh::ParseSshFallbackProbeOutput(output);
    fileFallbackProbe_ = probe;
    const SshFileChannel resolved = remotedesk::ssh::ResolveSshFallbackChannel(preference, probe);
    OH_LOG_INFO(LOG_APP,
                "[FILE] 文件通道: pref=%{public}d sftpErr=%{public}d probe=%{public}d "
                "scp=%{public}d cat=%{public}d dd=%{public}d -> %{public}s",
                static_cast<int>(preference), sftpError, probe.ok ? 1 : 0, probe.scp ? 1 : 0,
                probe.cat ? 1 : 0, probe.dd ? 1 : 0, remotedesk::ssh::SshFileChannelName(resolved));
    if (preference == SshFileChannelPreference::Sftp) {
        // "SFTP only": report the distinct capability error, keep retrying
        // SFTP on later operations (the user may install sftp-server).
        return ERR_SSH_SFTP_UNAVAILABLE;
    }
    fileChannel_.store(static_cast<int>(resolved), std::memory_order_release);
    channel = resolved;
    return resolved == SshFileChannel::None ? ERR_SSH_SFTP_UNAVAILABLE : 0;
}

int SshAdapter::runFileFallbackCommand(const std::string& command, SshCommandResult& result,
                                       int timeoutMs,
                                       const std::vector<uint8_t>* stdinBytes) {
    if (!isReactorThread() && readerRunning_.load(std::memory_order_acquire)) {
        // Run inline on the owner so executeChannelRequest never hops to the
        // reactor while this thread holds the locks below.
        return runOnReactor([this, &command, &result, timeoutMs, stdinBytes]() {
            return runFileFallbackCommand(command, result, timeoutMs, stdinBytes);
        });
    }
    // Documented order lifecycle -> sftpOp -> session (executeChannelRequest
    // re-takes the recursive lifecycle lock and then the session lock).
    std::lock_guard<std::recursive_mutex> lifecycleLock(lifecycleMutex_);
    std::lock_guard<std::mutex> sftpLock(sftpOperationMutex_);
    return executeChannelRequest(command, false, result, timeoutMs, nullptr, stdinBytes);
}

int SshAdapter::fallbackListRemoteDir(const std::string& remotePath,
                                      std::vector<SftpFileEntry>& entries) {
    entries.clear();
    const std::string dirPath = remotePath.empty() ? "." : remotePath;
    const std::string pathId = SafeLog::HashForLog(dirPath);
    SshCommandResult result;
    const int rc = runFileFallbackCommand(
        remotedesk::ssh::BuildSshFallbackListCommand(dirPath), result, kFallbackListTimeoutMs);
    if (rc != 0) { return rc; }
    if (result.exitCode != 0 || result.signaled) {
        OH_LOG_WARN(LOG_APP, "[FILE] ls 失败: pathId=%{public}s exit=%{public}d",
                    pathId.c_str(), result.exitCode);
        return ERR_SSH_READ_FAILED;
    }
    std::vector<remotedesk::ssh::SshFallbackEntry> parsed;
    size_t skipped = 0;
    const std::string output(result.stdoutBytes.begin(), result.stdoutBytes.end());
    (void)remotedesk::ssh::ParseSshFallbackLsOutput(
        output, dirPath, static_cast<int64_t>(std::time(nullptr)), parsed, &skipped);
    entries.reserve(parsed.size());
    for (const auto& item : parsed) {
        SftpFileEntry entry {};
        entry.name = item.name;
        // Same join rule as the SFTP listing so identity lookups by path match.
        entry.path = dirPath == "/" ? "/" + item.name : dirPath + "/" + item.name;
        entry.isDirectory = item.isDirectory;
        entry.isSymbolicLink = item.isSymbolicLink;
        entry.isSpecialFile = item.isSpecialFile;
        entry.size = item.size;
        entry.mode = item.mode;
        entry.uid = item.uid;
        entry.gid = item.gid;
        entry.atime = -1;
        entry.mtime = item.mtime;
        entries.push_back(entry);
    }
    OH_LOG_INFO(LOG_APP, "[FILE] ls 完成: pathId=%{public}s count=%{public}zu skipped=%{public}zu",
                pathId.c_str(), entries.size(), skipped);
    return static_cast<int>(entries.size());
}

int SshAdapter::fallbackReadRemoteFileChunk(const std::string& remotePath, uint64_t offset,
                                            uint32_t maxLen, std::vector<uint8_t>& out) {
    out.clear();
    if (!remotedesk::ssh::SshFallbackPathAcceptable(remotePath)) { return ERR_SSH_READ_FAILED; }
    SshCommandResult result;
    const int rc = runFileFallbackCommand(
        remotedesk::ssh::BuildSshFallbackReadCommand(remotePath, offset, maxLen,
                                                     fileFallbackProbe_.dd),
        result, kFallbackChunkTimeoutMs);
    if (rc != 0) { return rc; }
    if (result.exitCode != 0 || result.signaled) { return ERR_SSH_READ_FAILED; }
    out = std::move(result.stdoutBytes);
    if (out.size() > maxLen) { out.resize(maxLen); }
    return static_cast<int>(out.size());
}

int SshAdapter::fallbackWriteRemoteFileChunk(const std::string& remotePath, const uint8_t* data,
                                             uint32_t len, uint64_t offset, bool truncate) {
    if (!remotedesk::ssh::SshFallbackPathAcceptable(remotePath)) { return ERR_SSH_WRITE_FAILED; }
    std::vector<uint8_t> payload;
    if (len > 0 && data != nullptr) { payload.assign(data, data + len); }
    SshCommandResult result;
    const int rc = runFileFallbackCommand(
        remotedesk::ssh::BuildSshFallbackWriteCommand(remotePath, offset, truncate),
        result, kFallbackChunkTimeoutMs, &payload);
    if (rc != 0) { return rc; }
    if (result.exitCode != 0 || result.signaled) {
        OH_LOG_WARN(LOG_APP, "[FILE] 分块写入失败: pathId=%{public}s exit=%{public}d",
                    SafeLog::HashForLog(remotePath).c_str(), result.exitCode);
        return ERR_SSH_WRITE_FAILED;
    }
    return static_cast<int>(len);
}

int SshAdapter::fallbackMutation(const std::string& command, const char* operation) {
    SshCommandResult result;
    const int rc = runFileFallbackCommand(command, result, kFallbackListTimeoutMs);
    if (rc != 0) { return rc; }
    OH_LOG_INFO(LOG_APP, "[FILE] %{public}s exit=%{public}d signaled=%{public}d", operation,
                result.exitCode, result.signaled ? 1 : 0);
    // A command killed by a signal has no exit status (libssh2 reports 0).
    if (result.signaled) { return ERR_SSH_WRITE_FAILED; }
    return MapFallbackExit(result.exitCode, ERR_SSH_WRITE_FAILED);
}

// ---------------------------------------------------------------------------
// Whole-file streams
// ---------------------------------------------------------------------------

std::shared_ptr<SshAdapter::FileStream> SshAdapter::findFileStream(uint32_t streamId) {
    std::lock_guard<std::mutex> lock(fileStreamsMutex_);
    const auto it = fileStreams_.find(streamId);
    return it == fileStreams_.end() ? nullptr : it->second;
}

void SshAdapter::retireFileStreamsLocked() {
    // Called with sessionMutex_ held during transport teardown. Channels are
    // owned by the session; libssh2_session_free releases them, so only the
    // pointers are dropped here.
    std::lock_guard<std::mutex> lock(fileStreamsMutex_);
    for (auto& item : fileStreams_) {
        item.second->dead = true;
        item.second->channel = nullptr;
        item.second->sftpHandle = nullptr;
    }
    fileStreams_.clear();
}

void SshAdapter::closeFileStreamChannelLocked(FileStream& stream,
                                              std::unique_lock<std::mutex>& sessionLock) {
    if (stream.channel == nullptr) { return; }
    LIBSSH2_CHANNEL* channel = stream.channel;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    int rc = LIBSSH2_ERROR_EAGAIN;
    while (rc == LIBSSH2_ERROR_EAGAIN && !stream.dead) {
        if (!admitConnectedRouteWrite([&]() { rc = libssh2_channel_close(channel); })) { break; }
        if (rc != LIBSSH2_ERROR_EAGAIN || std::chrono::steady_clock::now() >= deadline) { break; }
        if (!yieldSftpSlice(sessionLock, 2, 1)) { break; }
    }
    rc = LIBSSH2_ERROR_EAGAIN;
    while (rc == LIBSSH2_ERROR_EAGAIN && !stream.dead) {
        if (!admitConnectedRouteWrite([&]() { rc = libssh2_channel_free(channel); })) { break; }
        if (rc != LIBSSH2_ERROR_EAGAIN || std::chrono::steady_clock::now() >= deadline) { break; }
        if (!yieldSftpSlice(sessionLock, 2, 1)) { break; }
    }
    stream.channel = nullptr;
}

int SshAdapter::openRemoteStream(const std::string& remotePath, bool upload, int64_t size,
                                 uint32_t& streamId, int64_t& remoteSize) {
    streamId = 0;
    remoteSize = -1;
    if (!remotedesk::ssh::SshFallbackPathAcceptable(remotePath) || (upload && size < 0)) {
        return upload ? ERR_SSH_WRITE_FAILED : ERR_SSH_READ_FAILED;
    }
    if (!isReactorThread() && readerRunning_.load(std::memory_order_acquire)) {
        return runOnReactor([this, remotePath, upload, size, &streamId, &remoteSize]() {
            return openRemoteStream(remotePath, upload, size, streamId, remoteSize);
        });
    }
    SshFileChannel channel = SshFileChannel::Unknown;
    const int channelRc = resolveFileChannelOnOwner(channel);
    if (channelRc != 0) { return channelRc; }
    if (channel != SshFileChannel::Scp && channel != SshFileChannel::Shell) {
        // SFTP sessions keep the resumable chunk API.
        return ERR_SSH_SUBSYSTEM_FAILED;
    }
    const int failure = upload ? ERR_SSH_WRITE_FAILED : ERR_SSH_READ_FAILED;
    std::lock_guard<std::recursive_mutex> lifecycleLock(lifecycleMutex_);
    std::lock_guard<std::mutex> sftpLock(sftpOperationMutex_);
    std::unique_lock<std::mutex> sessionLock(sessionMutex_);
    if (!session_ || state_.load(std::memory_order_acquire) != ConnectionState::CONNECTED) {
        return ERR_SSH_SESSION_CLOSED;
    }
    auto stream = std::make_shared<FileStream>();
    stream->upload = upload;
    stream->scp = channel == SshFileChannel::Scp;
    stream->size = upload ? size : -1;
    stream->pathId = SafeLog::HashForLog(remotePath);
    const auto deadline = std::chrono::steady_clock::now() + kFallbackStreamStall;
    LIBSSH2_CHANNEL* opened = nullptr;
    if (stream->scp) {
        libssh2_struct_stat info {};
        while (opened == nullptr) {
            if (!admitConnectedRouteWrite([&]() {
                    opened = upload
                        ? libssh2_scp_send64(session_, remotePath.c_str(), 0644,
                                             static_cast<libssh2_int64_t>(size), 0, 0)
                        : libssh2_scp_recv2(session_, remotePath.c_str(), &info);
                })) {
                return ERR_SSH_SESSION_CLOSED;
            }
            if (opened != nullptr) { break; }
            const int err = libssh2_session_last_errno(session_);
            if (err != LIBSSH2_ERROR_EAGAIN) {
                char* message = nullptr;
                libssh2_session_last_error(session_, &message, nullptr, 0);
                OH_LOG_WARN(LOG_APP, "[SCP] 打开失败: pathId=%{public}s up=%{public}d err=%{public}d msg=%{public}s",
                            stream->pathId.c_str(), upload ? 1 : 0, err, message ? message : "");
                return failure;
            }
            if (std::chrono::steady_clock::now() >= deadline ||
                !yieldSftpSlice(sessionLock, 2, 1)) {
                return failure;
            }
        }
        if (!upload) {
            stream->size = static_cast<int64_t>(info.st_size);
            if (S_ISDIR(info.st_mode)) {
                stream->channel = opened;
                closeFileStreamChannelLocked(*stream, sessionLock);
                return failure;
            }
        }
    } else {
        while (opened == nullptr) {
            if (!admitConnectedRouteWrite([&]() {
                    opened = libssh2_channel_open_session(session_);
                })) {
                return ERR_SSH_SESSION_CLOSED;
            }
            if (opened != nullptr) { break; }
            if (libssh2_session_last_errno(session_) != LIBSSH2_ERROR_EAGAIN) {
                return ERR_SSH_CHANNEL_OPEN;
            }
            if (std::chrono::steady_clock::now() >= deadline ||
                !yieldSftpSlice(sessionLock, 2, 1)) {
                return failure;
            }
        }
        stream->channel = opened;
        const std::string command = upload
            ? remotedesk::ssh::BuildSshFallbackStreamUploadCommand(remotePath)
            : remotedesk::ssh::BuildSshFallbackStreamDownloadCommand(remotePath);
        int rc = LIBSSH2_ERROR_EAGAIN;
        while (rc == LIBSSH2_ERROR_EAGAIN) {
            if (!admitConnectedRouteWrite([&]() {
                    rc = libssh2_channel_exec(opened, command.c_str());
                })) {
                return ERR_SSH_SESSION_CLOSED;
            }
            if (rc != LIBSSH2_ERROR_EAGAIN) { break; }
            if (std::chrono::steady_clock::now() >= deadline ||
                !yieldSftpSlice(sessionLock, 2, 1)) {
                closeFileStreamChannelLocked(*stream, sessionLock);
                return failure;
            }
        }
        if (rc != 0) {
            closeFileStreamChannelLocked(*stream, sessionLock);
            return ERR_SSH_SUBSYSTEM_FAILED;
        }
    }
    stream->channel = opened;
    {
        std::lock_guard<std::mutex> lock(fileStreamsMutex_);
        stream->id = nextFileStreamId_++;
        if (nextFileStreamId_ == 0) { nextFileStreamId_ = 1; }
        fileStreams_[stream->id] = stream;
    }
    streamId = stream->id;
    remoteSize = stream->size;
    OH_LOG_INFO(LOG_APP, "[FILE] 流已打开: id=%{public}u %{public}s %{public}s pathId=%{public}s size=%{public}lld",
                stream->id, stream->scp ? "scp" : "shell", upload ? "up" : "down",
                stream->pathId.c_str(), static_cast<long long>(stream->size));
    return 0;
}

int SshAdapter::writeRemoteStream(uint32_t streamId, const uint8_t* data, uint32_t len) {
    if (data == nullptr && len > 0) { return ERR_SSH_WRITE_FAILED; }
    if (!isReactorThread() && readerRunning_.load(std::memory_order_acquire)) {
        return runOnReactor([this, streamId, data, len]() {
            return writeRemoteStream(streamId, data, len);
        });
    }
    std::lock_guard<std::recursive_mutex> lifecycleLock(lifecycleMutex_);
    std::lock_guard<std::mutex> sftpLock(sftpOperationMutex_);
    std::unique_lock<std::mutex> sessionLock(sessionMutex_);
    const std::shared_ptr<FileStream> stream = findFileStream(streamId);
    if (stream && stream->sftpStream) {
        return writeSftpStreamLocked(*stream, data, len, sessionLock);
    }
    if (!stream || stream->dead || stream->channel == nullptr) { return ERR_SSH_SESSION_CLOSED; }
    if (!stream->upload) { return ERR_SSH_WRITE_FAILED; }
    if (stream->size >= 0 && stream->transferred + static_cast<int64_t>(len) > stream->size) {
        return ERR_SSH_WRITE_FAILED;
    }
    uint32_t sent = 0;
    auto lastProgress = std::chrono::steady_clock::now();
    while (sent < len) {
        if (stream->dead || stream->channel == nullptr) { return ERR_SSH_SESSION_CLOSED; }
        ssize_t written = LIBSSH2_ERROR_SOCKET_SEND;
        const size_t slice = std::min<size_t>(kFallbackStreamSlice, len - sent);
        if (!admitConnectedRouteWrite([&]() {
                written = libssh2_channel_write(
                    stream->channel, reinterpret_cast<const char*>(data + sent), slice);
            })) {
            return ERR_SSH_SESSION_CLOSED;
        }
        if (written == LIBSSH2_ERROR_EAGAIN) {
            if (std::chrono::steady_clock::now() - lastProgress >= kFallbackStreamStall ||
                !yieldSftpSlice(sessionLock, 1, 1)) {
                return ERR_SSH_WRITE_FAILED;
            }
            continue;
        }
        if (written < 0) {
            OH_LOG_WARN(LOG_APP, "[FILE] 流写入失败: id=%{public}u ret=%{public}zd", streamId, written);
            return ERR_SSH_WRITE_FAILED;
        }
        sent += static_cast<uint32_t>(written);
        stream->transferred += written;
        lastProgress = std::chrono::steady_clock::now();
        if (sent < len && !yieldSftpSlice(sessionLock, -1, 0)) { return ERR_SSH_WRITE_FAILED; }
    }
    return static_cast<int>(sent);
}

int SshAdapter::readRemoteStream(uint32_t streamId, uint32_t maxLen, std::vector<uint8_t>& out) {
    out.clear();
    if (maxLen == 0) { return ERR_SSH_READ_FAILED; }
    if (!isReactorThread() && readerRunning_.load(std::memory_order_acquire)) {
        return runOnReactor([this, streamId, maxLen, &out]() {
            return readRemoteStream(streamId, maxLen, out);
        });
    }
    std::lock_guard<std::recursive_mutex> lifecycleLock(lifecycleMutex_);
    std::lock_guard<std::mutex> sftpLock(sftpOperationMutex_);
    std::unique_lock<std::mutex> sessionLock(sessionMutex_);
    const std::shared_ptr<FileStream> stream = findFileStream(streamId);
    if (stream && stream->sftpStream) {
        return readSftpStreamLocked(*stream, maxLen, out, sessionLock);
    }
    if (!stream || stream->dead || stream->channel == nullptr) { return ERR_SSH_SESSION_CLOSED; }
    if (stream->upload) { return ERR_SSH_READ_FAILED; }
    uint32_t want = maxLen;
    if (stream->size >= 0) {
        // SCP appends a status byte after the file body; never read past size.
        const int64_t remaining = stream->size - stream->transferred;
        if (remaining <= 0) { return 0; }
        want = static_cast<uint32_t>(std::min<int64_t>(want, remaining));
    }
    std::vector<uint8_t> buffer(std::min<size_t>(want, kFallbackStreamSlice));
    std::vector<uint8_t> discard(1024);
    auto lastProgress = std::chrono::steady_clock::now();
    while (out.size() < want) {
        if (stream->dead || stream->channel == nullptr) { return ERR_SSH_SESSION_CLOSED; }
        // Keep stderr drained so a chatty remote cannot stall the window.
        (void)admitConnectedRouteWrite([&]() {
            (void)libssh2_channel_read_stderr(
                stream->channel, reinterpret_cast<char*>(discard.data()), discard.size());
        });
        ssize_t got = LIBSSH2_ERROR_SOCKET_SEND;
        const size_t slice = std::min<size_t>(buffer.size(), want - out.size());
        if (!admitConnectedRouteWrite([&]() {
                got = libssh2_channel_read(stream->channel,
                                           reinterpret_cast<char*>(buffer.data()), slice);
            })) {
            return ERR_SSH_SESSION_CLOSED;
        }
        if (got > 0) {
            out.insert(out.end(), buffer.begin(), buffer.begin() + got);
            stream->transferred += got;
            lastProgress = std::chrono::steady_clock::now();
            if (out.size() >= want) { break; }
            if (!yieldSftpSlice(sessionLock, -1, 0)) { return ERR_SSH_READ_FAILED; }
            continue;
        }
        if (got != 0 && got != LIBSSH2_ERROR_EAGAIN) {
            OH_LOG_WARN(LOG_APP, "[FILE] 流读取失败: id=%{public}u ret=%{public}zd", streamId, got);
            return ERR_SSH_READ_FAILED;
        }
        if (libssh2_channel_eof(stream->channel)) { break; }
        if (!out.empty()) {
            // Hand partial data back promptly; progress updates stay smooth.
            break;
        }
        if (std::chrono::steady_clock::now() - lastProgress >= kFallbackStreamStall ||
            !yieldSftpSlice(sessionLock, 0, 1)) {
            return ERR_SSH_READ_FAILED;
        }
    }
    return static_cast<int>(out.size());
}

int SshAdapter::closeRemoteStream(uint32_t streamId, bool commit, bool* fsyncDegraded) {
    if (fsyncDegraded != nullptr) { *fsyncDegraded = false; }
    if (!isReactorThread() && readerRunning_.load(std::memory_order_acquire)) {
        return runOnReactor([this, streamId, commit, fsyncDegraded]() {
            return closeRemoteStream(streamId, commit, fsyncDegraded);
        });
    }
    std::lock_guard<std::recursive_mutex> lifecycleLock(lifecycleMutex_);
    std::lock_guard<std::mutex> sftpLock(sftpOperationMutex_);
    std::unique_lock<std::mutex> sessionLock(sessionMutex_);
    auto current = findFileStream(streamId);
    if (current && current->sftpStream) {
        const int rc = closeSftpStreamLocked(*current, commit, fsyncDegraded, sessionLock);
        if (current->sftpHandle == nullptr) {
            std::lock_guard<std::mutex> lock(fileStreamsMutex_);
            fileStreams_.erase(streamId);
        }
        return rc;
    }
    std::shared_ptr<FileStream> stream;
    {
        std::lock_guard<std::mutex> lock(fileStreamsMutex_);
        const auto it = fileStreams_.find(streamId);
        if (it != fileStreams_.end()) {
            stream = it->second;
            fileStreams_.erase(it);
        }
    }
    if (!stream) { return commit ? ERR_SSH_SESSION_CLOSED : 0; }
    if (stream->dead || stream->channel == nullptr) {
        return commit ? ERR_SSH_SESSION_CLOSED : 0;
    }
    const int failure = stream->upload ? ERR_SSH_WRITE_FAILED : ERR_SSH_READ_FAILED;
    int result = 0;
    if (commit) {
        if (stream->size >= 0 && stream->transferred != stream->size) {
            result = failure;
        } else if (!stream->upload && stream->scp) {
            // SCP download: the body length came from the SCP header and was
            // fully read; `scp -f` then waits for an ack we do not need.
            result = 0;
        } else {
            // EOF → the remote cat/scp sink finishes and reports its exit status.
            const auto deadline = std::chrono::steady_clock::now() + kFallbackStreamStall;
            auto runUntilDone = [&](const std::function<int()>& step) -> int {
                int rc = LIBSSH2_ERROR_EAGAIN;
                while (true) {
                    if (stream->dead || stream->channel == nullptr) { return ERR_SSH_SESSION_CLOSED; }
                    if (!admitConnectedRouteWrite([&]() { rc = step(); })) {
                        return ERR_SSH_SESSION_CLOSED;
                    }
                    if (rc != LIBSSH2_ERROR_EAGAIN) { return rc; }
                    if (std::chrono::steady_clock::now() >= deadline ||
                        !yieldSftpSlice(sessionLock, 2, 1)) {
                        return LIBSSH2_ERROR_TIMEOUT;
                    }
                }
            };
            int rc = 0;
            bool scpAcknowledged = false;
            if (stream->upload && stream->scp) {
                // SCP sink protocol: a NUL ends the file body, then the server
                // answers one status byte (0 ok, 1/2 + message on error).
                const char terminator = '\0';
                rc = runUntilDone([&]() -> int {
                    const ssize_t written = libssh2_channel_write(stream->channel, &terminator, 1);
                    return written == 1 ? 0 : static_cast<int>(written == 0 ? LIBSSH2_ERROR_EAGAIN : written);
                });
                char status = 1;
                if (rc == 0) {
                    rc = runUntilDone([&]() -> int {
                        const ssize_t got = libssh2_channel_read(stream->channel, &status, 1);
                        if (got == 1) { return 0; }
                        if (got == 0) {
                            return libssh2_channel_eof(stream->channel)
                                ? LIBSSH2_ERROR_CHANNEL_CLOSED : LIBSSH2_ERROR_EAGAIN;
                        }
                        return static_cast<int>(got);
                    });
                }
                scpAcknowledged = rc == 0 && status == 0;
                if (rc == 0 && status != 0) {
                    OH_LOG_WARN(LOG_APP, "[SCP] 服务器拒绝文件: id=%{public}u status=%{public}d",
                                streamId, static_cast<int>(status));
                    rc = LIBSSH2_ERROR_SCP_PROTOCOL;
                }
            }
            if (rc == 0) {
                rc = runUntilDone([&]() { return libssh2_channel_send_eof(stream->channel); });
            }
            if (rc == 0) {
                rc = runUntilDone([&]() { return libssh2_channel_wait_eof(stream->channel); });
            }
            if (rc == 0) {
                rc = runUntilDone([&]() { return libssh2_channel_close(stream->channel); });
            }
            if (rc == 0) {
                rc = runUntilDone([&]() { return libssh2_channel_wait_closed(stream->channel); });
            }
            const int exitCode = stream->channel != nullptr
                ? libssh2_channel_get_exit_status(stream->channel) : -1;
            if (rc != 0 || (exitCode != 0 && !scpAcknowledged)) {
                OH_LOG_WARN(LOG_APP, "[FILE] 流提交失败: id=%{public}u rc=%{public}d exit=%{public}d",
                            streamId, rc, exitCode);
                result = rc == ERR_SSH_SESSION_CLOSED ? rc : failure;
            }
        }
    }
    closeFileStreamChannelLocked(*stream, sessionLock);
    OH_LOG_INFO(LOG_APP, "[FILE] 流关闭: id=%{public}u commit=%{public}d bytes=%{public}lld rc=%{public}d",
                streamId, commit ? 1 : 0, static_cast<long long>(stream->transferred), result);
    return result;
}
