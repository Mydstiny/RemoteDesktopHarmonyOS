import { t } from './i18n/I18nService';
/**
 * Shared single-finger timing for the virtual touchpad (RDP, RustDesk, VNC and Moonlight) and for touch mode.
 * Both session pages read these numbers so a tap, a hold-to-drag and a long press feel the same everywhere.
 * Distances are local vp, times are milliseconds.
 */

/** A touchpad tap is short and nearly still; a slow nudge to aim the pointer is not a click. */
export const TOUCH_TAP_MAX_MS: number = 250;
export const TOUCH_TAP_MAX_TRAVEL_VP: number = 8;
/** Holding one finger this long, nearly still, presses the left button for a drag. */
export const TOUCH_HOLD_DRAG_MS: number = 550;
export const TOUCH_HOLD_MAX_TRAVEL_VP: number = 8;
/**
 * A press this soon after a tap, landing near it, then moved, drags with the left button held (tap, then press
 * and slide). Android's double-tap timeout; a press elsewhere, or later, only moves the pointer, so tapping a
 * file and then quickly sliding to aim somewhere else no longer drags the file.
 */
export const TOUCHPAD_TAP_DRAG_WINDOW_MS: number = 300;
export const TOUCHPAD_TAP_DRAG_SLOP_VP: number = 40;
/**
 * Touch mode: holding this long presses the left button with a haptic (on a desktop peer); a move then drags, and
 * lifting in place right-clicks instead.
 */
export const TOUCH_LONG_PRESS_MS: number = 600;

function finite(value: number, fallback: number): number {
  return Number.isFinite(value) ? value : fallback;
}

/** Whether one finger, lifted after `durationMs` having travelled `travelVp` in total, was a tap. */
export function isTouchpadTap(durationMs: number, travelVp: number): boolean {
  const duration: number = finite(durationMs, Number.MAX_SAFE_INTEGER);
  const travel: number = finite(travelVp, Number.MAX_SAFE_INTEGER);
  return duration >= 0 && duration <= TOUCH_TAP_MAX_MS && travel <= TOUCH_TAP_MAX_TRAVEL_VP;
}

/** Whether a finger held for `elapsedMs` with `travelVp` of total travel starts a hold-to-drag. */
export function touchHoldDragDue(elapsedMs: number, travelVp: number): boolean {
  const elapsed: number = finite(elapsedMs, 0);
  const travel: number = finite(travelVp, Number.MAX_SAFE_INTEGER);
  return elapsed >= TOUCH_HOLD_DRAG_MS && travel <= TOUCH_HOLD_MAX_TRAVEL_VP;
}

/**
 * Whether a press at `nowMs`, `distanceVp` from where the tap released at `lastTapUpMs` landed, follows it closely
 * enough (in time and place) to drag.
 */
export function isTouchpadTapDragPress(nowMs: number, lastTapUpMs: number, distanceVp: number = 0): boolean {
  const now: number = finite(nowMs, 0);
  const last: number = finite(lastTapUpMs, 0);
  const distance: number = finite(distanceVp, Number.MAX_SAFE_INTEGER);
  return last > 0 && now >= last && now - last <= TOUCHPAD_TAP_DRAG_WINDOW_MS &&
    distance <= TOUCHPAD_TAP_DRAG_SLOP_VP;
}

/**
 * A second tap this soon after the first, landing this close to it, clicks exactly where the first one did.
 * Windows only joins two clicks into a double-click within a few pixels (SM_CXDOUBLECLK, 4 px), and two finger
 * taps on a scaled-down desktop land tens of remote pixels apart, so without this a double-tap opened nothing.
 */
export const TOUCH_DOUBLE_TAP_WINDOW_MS: number = 500;
export const TOUCH_DOUBLE_TAP_SLOP_VP: number = 32;

/** Whether a tap pressed at `nowMs`, `distanceVp` from the previous tap released at `lastTapUpMs`, is its second tap. */
export function isDoubleTapFollowUp(nowMs: number, lastTapUpMs: number, distanceVp: number): boolean {
  const now: number = finite(nowMs, 0);
  const last: number = finite(lastTapUpMs, 0);
  const distance: number = finite(distanceVp, Number.MAX_SAFE_INTEGER);
  return last > 0 && now >= last && now - last <= TOUCH_DOUBLE_TAP_WINDOW_MS && distance <= TOUCH_DOUBLE_TAP_SLOP_VP;
}

/**
 * Virtual touchpad single-finger scheme (设置 › 显示与交互 › 触控板单指手势), for RDP, RustDesk, VNC,
 * HarmonyOS Link and Moonlight.
 * - 'hold-drag' (default, traditional): a still hold (TOUCHPAD_HOLD_DRAG_STILL_MS) presses the left button so a slide
 *   drags and lifting in place right-clicks; one finger sliding up or down along the right edge scrolls.
 * - 'one-finger' (like AVNC): slide moves the pointer, tap clicks, double-tap double-clicks, a long press lifted in
 *   place right-clicks, a long press then slid scrolls, tap-then-press-and-slide drags. Holding never drags.
 * Two- and three-finger gestures are the same in both.
 */
export type TouchpadGestureScheme = 'one-finger' | 'hold-drag';
export const TOUCHPAD_GESTURE_SCHEME_KEY: string = 'touchpadGestureScheme';
export const DEFAULT_TOUCHPAD_GESTURE_SCHEME: TouchpadGestureScheme = 'hold-drag';

export function normalizeTouchpadGestureScheme(value: string | null | undefined): TouchpadGestureScheme {
  return value === 'one-finger' ? 'one-finger' : DEFAULT_TOUCHPAD_GESTURE_SCHEME;
}

/**
 * Restores the saved touchpad gesture scheme from Preferences without overriding a previous version's explicit user
 * choice: any stored valid scheme ('one-finger' or 'hold-drag') is inherited verbatim; only an unset or invalid entry
 * falls back to DEFAULT_TOUCHPAD_GESTURE_SCHEME ('hold-drag').
 */
export function resolveStoredTouchpadGestureScheme(
  hasStored: boolean,
  storedValue: string | null | undefined
): TouchpadGestureScheme {
  if (!hasStored) {
    return DEFAULT_TOUCHPAD_GESTURE_SCHEME;
  }
  if (storedValue === 'one-finger' || storedValue === 'hold-drag') {
    return storedValue;
  }
  return DEFAULT_TOUCHPAD_GESTURE_SCHEME;
}

export function touchpadGestureSchemeLabel(scheme: TouchpadGestureScheme, revision?: number): string {
  return scheme === 'hold-drag' ?
    t('common.touchgesturetimingpolicy.d7193d', undefined, '长按拖动', revision) :
    t('common.touchgesturetimingpolicy.306554', undefined, '单指全手势', revision);
}

export function touchpadGestureSchemeSummary(scheme: TouchpadGestureScheme, revision?: number): string {
  return scheme === 'hold-drag' ?
    t('common.touchgesturetimingpolicy.c047ac', undefined, '长按约 0.8 秒后滑动拖动、原地松开右键；沿右边缘上下滑动滚动', revision) :
    t('common.touchgesturetimingpolicy.50827c', undefined, '长按松开右键、长按后滑动滚动；点一下再按住滑动拖动', revision);
}

/** 'one-finger': a still hold this long arms the right-click (lifted in place) or scrolling (slid). */
export const TOUCHPAD_LONG_PRESS_MS: number = 500;
/** 'hold-drag': the hold that presses the left button is longer and stiller than the old 550 ms / 8 vp. */
export const TOUCHPAD_HOLD_DRAG_STILL_MS: number = 800;
export const TOUCHPAD_HOLD_DRAG_STILL_TRAVEL_VP: number = 5;

/** How long a still hold takes to arm under `scheme`. */
export function touchpadHoldDelayMs(scheme: TouchpadGestureScheme): number {
  return scheme === 'hold-drag' ? TOUCHPAD_HOLD_DRAG_STILL_MS : TOUCHPAD_LONG_PRESS_MS;
}

/** Whether a finger held `elapsedMs` with `travelVp` of total travel arms the scheme's hold action. */
export function touchpadHoldDue(scheme: TouchpadGestureScheme, elapsedMs: number, travelVp: number): boolean {
  const elapsed: number = finite(elapsedMs, 0);
  const travel: number = finite(travelVp, Number.MAX_SAFE_INTEGER);
  const maxTravel: number = scheme === 'hold-drag' ? TOUCHPAD_HOLD_DRAG_STILL_TRAVEL_VP : TOUCH_HOLD_MAX_TRAVEL_VP;
  return elapsed >= touchpadHoldDelayMs(scheme) && travel <= maxTravel;
}

/** 'hold-drag': width of the right-edge strip where one finger scrolls, a share of the canvas within bounds. */
export function touchpadEdgeScrollStripVp(surfaceWidthVp: number): number {
  const width: number = finite(surfaceWidthVp, 0);
  return width > 0 ? Math.max(28, Math.min(48, width * 0.08)) : 0;
}

/** Whether a finger landing at local `xVp` starts an edge scroll under `scheme`. */
export function isTouchpadEdgeScrollStart(scheme: TouchpadGestureScheme, xVp: number, surfaceWidthVp: number): boolean {
  const strip: number = touchpadEdgeScrollStripVp(surfaceWidthVp);
  const x: number = finite(xVp, -1);
  return scheme === 'hold-drag' && strip > 0 && x >= surfaceWidthVp - strip && x <= surfaceWidthVp;
}

export type TouchpadHoldRelease = 'right-click' | 'release' | 'none';

/**
 * What lifting the finger does once the hold armed: lifted in place it right-clicks (both schemes); a hold that
 * slid released its drag ('hold-drag') or was scrolling ('one-finger'), which needs no click.
 */
export function touchpadHoldRelease(scheme: TouchpadGestureScheme, holdArmed: boolean, slid: boolean): TouchpadHoldRelease {
  if (!holdArmed) {
    return 'none';
  }
  if (!slid) {
    return 'right-click';
  }
  return scheme === 'hold-drag' ? 'release' : 'none';
}

/** Whether a tap-then-press has moved far enough to start dragging. */
export function touchpadTapDragShouldStart(travelVp: number): boolean {
  return finite(travelVp, 0) > TOUCH_TAP_MAX_TRAVEL_VP;
}

export type DirectTouchRelease = 'release' | 'right-click';

/**
 * Touch mode release: an armed long press that never moved becomes a right-click; anything else (a tap, or a
 * long press that started moving, which is a drag) just releases the left button.
 */
export function directTouchRelease(longPressArmed: boolean, moved: boolean): DirectTouchRelease {
  return longPressArmed && !moved ? 'right-click' : 'release';
}

/** Virtual touchpad pointer speed multiplier (RDP and RustDesk), clamped to the session menu's range. */
export function normalizeTouchpadSpeed(value: number): number {
  return Number.isFinite(value) && value > 0 ? Math.max(0.4, Math.min(2.2, value)) : 1;
}

/** Two- and three-finger taps land and lift less tidily than one finger, so they get a longer window. */
export const TOUCH_MULTI_TAP_MAX_MS: number = 350;
/** Three fingers start scrolling only after their centroid moves this far, so a three-finger tap stays a tap. */
export const THREE_FINGER_SCROLL_SLOP_VP: number = 8;

/** Whether a two/three-finger gesture lifted after `durationMs` without scrolling or moving was a tap. */
export function isMultiFingerTap(durationMs: number, moved: boolean): boolean {
  const duration: number = finite(durationMs, Number.MAX_SAFE_INTEGER);
  return !moved && duration >= 0 && duration <= TOUCH_MULTI_TAP_MAX_MS;
}

/** Whether three fingers have moved far enough from where they landed to start scrolling. */
export function threeFingerScrollEngaged(dxVp: number, dyVp: number): boolean {
  const distance: number = Math.hypot(finite(dxVp, 0), finite(dyVp, 0));
  return distance >= THREE_FINGER_SCROLL_SLOP_VP;
}
