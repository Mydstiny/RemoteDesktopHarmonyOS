#pragma once

#include <utility>

struct SshSftpOperationObservation {
    int errorCode = 0;
    bool transportLost = false;
};

/**
 * Execute and classify an SFTP result synchronously inside one owner command.
 * The classifier runs before this function returns, so a queued recovery
 * command cannot be interposed between the libssh2 failure and its snapshot.
 */
template <typename Operation, typename Classifier>
SshSftpOperationObservation ObserveSshSftpOperationOnOwner(
        Operation&& operation, Classifier&& classifier) {
    const int errorCode = std::forward<Operation>(operation)();
    return {
        errorCode,
        std::forward<Classifier>(classifier)(errorCode)
    };
}

// An initially reply-only wait leaves the writer available. Once a stream owns
// a pending write, the session-wide wait mask cannot prove that write drained.
template <typename Stream>
class SshSftpWriteRetryGate {
public:
    void observe(Stream& stream, bool retry, bool replyOnly) {
        if (blocks(&stream)) return;
        if (!retry) {
            owner_ = nullptr;
        } else if (!replyOnly) {
            owner_ = &stream;
        }
    }
    Stream* owner() const { return owner_; }
    bool blocks(const Stream* stream = nullptr) const { return owner_ && owner_ != stream; }
    void reset() { owner_ = nullptr; }

private:
    Stream* owner_ = nullptr;
};
