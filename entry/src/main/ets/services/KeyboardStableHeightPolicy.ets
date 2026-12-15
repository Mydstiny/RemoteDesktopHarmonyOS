/**
 * Soft-keyboard avoidance for content-sized (FIT_CONTENT) sheets.
 *
 * bindSheet avoids the keyboard once, from the caret: it lifts the sheet just far enough to show the focused line.
 * When the sheet's content then gets shorter while the keyboard is still up (an error banner that clears on the
 * first keystroke, a hint that hides), the sheet loses that much height from the top and the focused field drops
 * under the keyboard. Growing is harmless: the sheet grows upward and the caret stays put.
 *
 * So while the keyboard is up the content keeps the tallest height it has had since the keyboard opened; once the
 * keyboard is gone it may shrink again.
 */

/** The minimum height (vp) to hold, given the keyboard state, the height held so far and the measured height. */
export function nextKeyboardHoldHeight(keyboardUp: boolean, heldVp: number, measuredVp: number): number {
  if (!keyboardUp) { return 0; }
  const measured: number = Number.isFinite(measuredVp) && measuredVp > 0 ? measuredVp : 0;
  const held: number = Number.isFinite(heldVp) && heldVp > 0 ? heldVp : 0;
  return Math.max(held, measured);
}

/** A keyboard whose reported height is at or below this (px) counts as hidden (floating bars, rounding). */
export const KEYBOARD_HIDDEN_MAX_PX: number = 1;

export function keyboardHeightIsUp(heightPx: number): boolean {
  return Number.isFinite(heightPx) && heightPx > KEYBOARD_HIDDEN_MAX_PX;
}
