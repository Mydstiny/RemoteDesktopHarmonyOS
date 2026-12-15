#pragma once

#include <cerrno>
#include <cstddef>
#include <cstdint>
#include <fcntl.h>
#include <unistd.h>

namespace remotedesk::net {

// The caller discards the complete request on failure, including any partial read.
inline bool ReadSystemRandom(void* output, size_t size) {
    if (size == 0) return true;
    if (output == nullptr) return false;
    int fd;
    do {
        fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    } while (fd < 0 && errno == EINTR);
    if (fd < 0) return false;

    auto* bytes = static_cast<uint8_t*>(output);
    size_t done = 0;
    while (done < size) {
        const ssize_t count = read(fd, bytes + done, size - done);
        if (count > 0) {
            done += static_cast<size_t>(count);
        } else if (count == 0 || errno != EINTR) {
            break;
        }
    }
    close(fd);
    return done == size;
}

} // namespace remotedesk::net
