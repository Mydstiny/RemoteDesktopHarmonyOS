#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <limits>

namespace remotedesk::input {

// Consecutive Int32 tuples: pointer ID, action, x, y, pressure.
inline constexpr size_t kTouchBatchStride = 5;
inline constexpr size_t kTouchBatchMaxEvents = 32;

template<typename SendTouch>
bool DispatchTouchBatch(const int32_t* events, size_t length, SendTouch send) {
    if (events == nullptr || length == 0 || length % kTouchBatchStride != 0 ||
        length > kTouchBatchStride * kTouchBatchMaxEvents) {
        return false;
    }
    struct Touch {
        uint32_t id;
        uint8_t action;
        int32_t x;
        int32_t y;
        uint16_t pressure;
    };
    std::array<Touch, kTouchBatchMaxEvents> prepared{};
    const size_t count = length / kTouchBatchStride;
    for (size_t row = 0; row < count; ++row) {
        const size_t i = row * kTouchBatchStride;
        if (events[i] < 0 || events[i + 1] < 0 ||
            events[i + 1] > std::numeric_limits<uint8_t>::max() ||
            events[i + 4] < 0 || events[i + 4] > std::numeric_limits<uint16_t>::max()) {
            return false;
        }
        prepared[row] = {static_cast<uint32_t>(events[i]), static_cast<uint8_t>(events[i + 1]),
            events[i + 2], events[i + 3], static_cast<uint16_t>(events[i + 4])};
    }
    for (size_t row = 0; row < count; ++row) {
        const auto& touch = prepared[row];
        if (!send(touch.id, touch.action, touch.x, touch.y, touch.pressure)) {
            return false;
        }
    }
    return true;
}

}  // namespace remotedesk::input
