#ifndef AUDIO_PCM_RING_H
#define AUDIO_PCM_RING_H

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <new>

// AudioPlayer serializes access. Storage is allocated once per format at init.
class AudioPcmRing {
public:
    bool Reset(size_t capacity) {
        if (capacity == 0) { return false; }
        if (capacity_ != capacity) {
            std::unique_ptr<uint8_t[]> storage(new (std::nothrow) uint8_t[capacity]);
            if (!storage) { return false; }
            data_.swap(storage);
            capacity_ = capacity;
        }
        Clear();
        return true;
    }

    void Clear() {
        head_ = 0;
        size_ = 0;
    }

    size_t Size() const { return size_; }
    size_t Capacity() const { return capacity_; }

    size_t Discard(size_t bytes) {
        const size_t count = std::min(bytes, size_);
        if (count > 0) {
            head_ = (head_ + count) % capacity_;
            size_ -= count;
        }
        return count;
    }

    void Append(const uint8_t* source, size_t bytes) {
        const size_t count = std::min(bytes, capacity_ - size_);
        if (count == 0) { return; }
        const size_t tail = (head_ + size_) % capacity_;
        const size_t beforeWrap = std::min(count, capacity_ - tail);
        std::memcpy(data_.get() + tail, source, beforeWrap);
        if (beforeWrap < count) {
            std::memcpy(data_.get(), source + beforeWrap, count - beforeWrap);
        }
        size_ += count;
    }

    size_t Read(uint8_t* destination, size_t bytes) {
        const size_t count = std::min(bytes, size_);
        if (count == 0) { return 0; }
        const size_t beforeWrap = std::min(count, capacity_ - head_);
        std::memcpy(destination, data_.get() + head_, beforeWrap);
        if (beforeWrap < count) {
            std::memcpy(destination + beforeWrap, data_.get(), count - beforeWrap);
        }
        return Discard(count);
    }

private:
    std::unique_ptr<uint8_t[]> data_;
    size_t capacity_ = 0;
    size_t head_ = 0;
    size_t size_ = 0;
};

#endif // AUDIO_PCM_RING_H
