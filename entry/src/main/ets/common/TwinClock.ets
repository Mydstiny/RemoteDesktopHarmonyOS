/**
 * TwinClock.ets — Debug-only time dilation for the digital twin (tools/twin-studio).
 *
 * 1.0 is normal speed; 0.25 plays every AppMotion duration, AppMotion spring and the startup
 * intro timeline four times slower, so a 120 Hz capture can be read frame by frame. Only
 * EntryAbility changes it, and only in a Debug build (`twinMotionScale` Want parameter), so a
 * release build always runs at 1.0. Free of @kit imports so host tests can load it.
 */

const TWIN_SCALE_MIN: number = 0.05;
const TWIN_SCALE_MAX: number = 1.0;
let currentTwinMotionScale: number = 1.0;

/** Sets the dilation and returns the applied value (invalid input resets to 1.0). */
export function setTwinMotionScale(scale: number): number {
  if (!Number.isFinite(scale) || scale <= 0) {
    currentTwinMotionScale = 1.0;
  } else {
    currentTwinMotionScale = Math.max(TWIN_SCALE_MIN, Math.min(TWIN_SCALE_MAX, scale));
  }
  return currentTwinMotionScale;
}

export function twinMotionScale(): number {
  return currentTwinMotionScale;
}

/** A duration stretched by the dilation (unchanged at 1.0 and for 0). */
export function twinScaleDuration(ms: number): number {
  if (ms <= 0 || currentTwinMotionScale >= 0.999) {
    return ms;
  }
  return Math.round(ms / currentTwinMotionScale);
}

/** A spring response stretched by the dilation; the damping fraction, and so the overshoot, stays the same. */
export function twinScaleSpringResponse(response: number): number {
  if (currentTwinMotionScale >= 0.999) {
    return response;
  }
  return response / currentTwinMotionScale;
}

/** Wall-clock milliseconds turned into animation milliseconds. */
export function twinScaleElapsed(wallMs: number): number {
  if (currentTwinMotionScale >= 0.999) {
    return wallMs;
  }
  return wallMs * currentTwinMotionScale;
}
