#pragma once

#include <cstddef>

namespace remotedesk::ssh {
inline constexpr std::size_t kSftpInteractiveDirectoryEntries = 5000;

class SftpDirectoryScanBudget {
public:
    explicit SftpDirectoryScanBudget(std::size_t entryLimit) : entryLimit_(entryLimit) {}

    bool add(std::size_t entryBytes) noexcept {
        if (entryLimit_ != 0) {
            if (count_ >= entryLimit_ || entryBytes > kByteLimit - bytes_) {
                return false;
            }
            bytes_ += entryBytes;
        }
        ++count_;
        return true;
    }

    bool shouldYield() const noexcept { return count_ % 64U == 0; }

private:
    static constexpr std::size_t kByteLimit = 16U * 1024U * 1024U;
    std::size_t entryLimit_;
    std::size_t count_ = 0;
    std::size_t bytes_ = 0;
};
} // namespace remotedesk::ssh
