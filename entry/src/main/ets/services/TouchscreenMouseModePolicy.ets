/**
 * Touchscreen alongside a keyboard and mouse (2026-12-02).
 *
 * Every HarmonyOS device has a touchscreen and can take a keyboard with a touchpad, which the system reports as a
 * mouse. 鼠标 mode used to drop single-finger touches, so docking a keyboard cover made the screen dead. Now the
 * pointer mode only decides what a mouse, touchpad or stylus does: a finger on the screen always works as 直接触控
 * (tap clicks where it lands, long press right-clicks, slide scrolls), in 鼠标 mode as in 直接触控. A stylus stays
 * on the 鼠标 path there (its pointer follows the pen). 虚拟触控板 keeps every touch: there the screen is the touchpad.
 */

/** Where a touch event came from, decoupled from ArkUI's SourceTool so host tests can run it. */
export type CanvasTouchSource = 'finger' | 'pen' | 'mouse' | 'touchpad' | 'other';

/**
 * - direct-touch: the whole gesture goes to the 直接触控 handler (one, two or three fingers);
 * - touchpad: the 虚拟触控板 handler;
 * - mouse-pointer: 鼠标 mode's own handling of a non-screen source (onMouse owns the pointer).
 */
export type CanvasTouchRoute = 'direct-touch' | 'touchpad' | 'mouse-pointer';

export const CONTROL_MODE_TOUCHPAD: number = 0;
export const CONTROL_MODE_DIRECT_TOUCH: number = 1;
export const CONTROL_MODE_MOUSE: number = 2;

/** Whether 鼠标 mode treats the contact as a finger on the screen (直接触控) rather than a pointing device. */
export function isScreenTouchSource(source: CanvasTouchSource): boolean {
  return source === 'finger';
}

/** Which handler a canvas touch event belongs to, for the given pointer mode. */
export function resolveCanvasTouchRoute(controlMode: number, source: CanvasTouchSource): CanvasTouchRoute {
  if (controlMode === CONTROL_MODE_DIRECT_TOUCH) { return 'direct-touch'; }
  if (controlMode === CONTROL_MODE_MOUSE) {
    return isScreenTouchSource(source) ? 'direct-touch' : 'mouse-pointer';
  }
  return 'touchpad';
}

/**
 * Real touches are forwarded when the peer accepts them. In 鼠标 mode a finger is forwarded the same way, while a
 * mouse or stylus keeps going through the pointer path.
 */
export function directTouchForSource(controlMode: number, source: CanvasTouchSource): boolean {
  if (controlMode === CONTROL_MODE_DIRECT_TOUCH) { return true; }
  return controlMode === CONTROL_MODE_MOUSE && isScreenTouchSource(source);
}

/**
 * Only the keyboard button opens the soft keyboard while a physical keyboard is in use: an automatic open (a tap
 * on a remote text field) would take the keyboard proxy's focus and its keys would no longer reach the remote.
 */
export function softKeyboardOpenAllowed(automatic: boolean, physicalKeyboardInputActive: boolean): boolean {
  return !automatic || !physicalKeyboardInputActive;
}
