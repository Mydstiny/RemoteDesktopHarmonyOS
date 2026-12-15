#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

// A page that turns behind a wave (精简设置's 应用): the old page leans in towards the button while the new one is
// built under it, is struck further in, and a ring opens from under the button, bending and blurring both pages along
// its front. The motion is Liquid Glass UI's Deploy button (see page_sweep_shaders.h for what is whose).
namespace PageSweep {

struct Picture {
    std::vector<uint8_t> rgba;
    int width = 0;
    int height = 0;

    bool Valid() const {
        return width > 0 && height > 0 && rgba.size() == static_cast<size_t>(width) * static_cast<size_t>(height) * 4U;
    }
};

struct Options {
    uint64_t surfaceId = 0;
    /** The surface's own size, pixels. */
    int bufferWidth = 0;
    int bufferHeight = 0;
    /** The page's size, vp. */
    float width = 0;
    float height = 0;
    /** What was pressed, vp: x, y, width, height. */
    std::array<float, 4> source{};
    /** How long the page leans in at the least, ms. */
    float gatherMs = 0;
    /** Deep, vivid, light, pale: r, g, b of 0..255 each. */
    std::array<float, 12> colors{};
    Picture oldPage;
    /** What was pressed is drawn over the sweep: the picture is to be without it. */
    bool eraseSource = false;
};

enum class State : int {
    FAILED = -1,
    STARTING = 0,
    /** The old page covers everything: what is under it may change unseen. */
    COVERING = 1,
    /** The ring is out. */
    RUNNING = 2,
    /** Nothing of the old page is left; colour still hangs on the edges. */
    CLEARED = 3,
    DONE = 4,
};

/** Gets the GPU ready (context, programs) ahead of a sweep that may come: compiled as it starts, it would stutter. */
void Warm();
/** One for each Warm: after the last, lets go of what it made, unless a sweep is using it. Never waits. */
void Cool();
/** One sweep at a time: starting one ends the last. Returns what names it from here on, 0 when nothing can play. */
uint32_t Start(Options options);
/** The page that is under the old one now; the wave leaves once the lean has had its time. */
bool Reveal(uint32_t id, Picture newPage);
/** DONE for a sweep that another has replaced. */
/** The same page is under the old one (only what was pressed has changed): one picture does for both. */
bool RevealSame(uint32_t id);
State Current(uint32_t id);
/** Returns once nothing draws on the sweep's surface any more. */
void Stop(uint32_t id);

}  // namespace PageSweep
