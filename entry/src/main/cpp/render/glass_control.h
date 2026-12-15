#pragma once

#include <cstdint>
#include <vector>

// Glass controls: a slider, a switch, a checkbox and a row of tabs, drawn by Liquid Glass UI's own shader and moved by
// its own springs (see glass_control_shaders.h for whose they are). One thread and one context draw all of them, each on
// its own surface, and only while something in one moves: a control at rest costs nothing.
namespace GlassControl {

enum class Kind : int { SLIDER = 0, SWITCH = 1, CHECKBOX = 2, TABS = 3, COUNT = 4 };

/** What a control is asked to be; lengths in vp, colours 0..1. */
namespace Param {
enum : size_t {
    CANVAS_W, CANVAS_H,
    /** The track (the box, of a checkbox): where it begins, its middle line, its length and thickness. */
    LEFT, MIDDLE, LENGTH, THICKNESS,
    /** Slider 0..1; switch and checkbox 0 or 1; tabs the option chosen, -1 for none. */
    VALUE,
    /** Where a finger has the knob of a switch (0..1) or the lens of tabs (its middle, from LEFT, vp); below 0 nobody does. */
    DRAG,
    PRESSED,
    /** Where the press landed, from the middle of the glass. */
    PRESS_X, PRESS_Y,
    TRACK_R, TRACK_G, TRACK_B, TRACK_A,
    FILL_R, FILL_G, FILL_B,
    /** What it stands on. */
    SURFACE_R, SURFACE_G, SURFACE_B,
    /** The glass at rest, where that is not clear; a checkbox's mark. */
    KNOB_R, KNOB_G, KNOB_B,
    EDGE_R, EDGE_G, EDGE_B,
    /** The labels of tabs: on the glass as it rests, and as it lets them through. */
    INK_R, INK_G, INK_B,
    UNDER_R, UNDER_G, UNDER_B,
    DARK, REDUCED,
    /** Checkbox: its corners, a share of its side. Tabs: the room between the track's edge and an option. */
    EXTRA,
    /** Tabs: how many, and the room between two. */
    OPTIONS, GAP,
    COUNT
};
}

/** Returns what names the control from here on, 0 when it cannot be drawn. */
uint32_t Create(uint64_t surfaceId, Kind kind, int widthPx, int heightPx, std::vector<float> params);
void Set(uint32_t id, std::vector<float> params);
/** The labels of tabs, over the whole of their canvas: RGBA, the top row first; only how much of each pixel they cover counts. */
void Labels(uint32_t id, std::vector<uint8_t> rgba, int widthPx, int heightPx);
/** Back once its surface is let go of. */
void Destroy(uint32_t id);
/** Whether it has been drawn yet. */
bool Drawn(uint32_t id);
/** Gets ready to draw one, away from the caller's thread. */
void Warm();

}  // namespace GlassControl
