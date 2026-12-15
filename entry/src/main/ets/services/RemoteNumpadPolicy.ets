/**
 * RemoteNumpadPolicy.ets — Physical keyboard NumLock/lock-key state and ArkUI mouse button mapping.
 *
 * HarmonyOS external keyboards (especially USB/Bluetooth keyboards on Pad/Phone and freshly attached
 * keyboards on PC) often report `isNumLockOn === false` initially or never toggle `isNumLockOn` even
 * when the user presses NumLock. Blindly applying a static `false` turns remote Windows NumLock off
 * in RDP and rewrites numpad digits into arrow keys in VNC/RustDesk (even against macOS remotes).
 *
 * Rules:
 * 1. Effective NumLock starts ON (`true`) so physical numpads type digits by default.
 * 2. Initial OS snapshots with `numLock === false` record `lastOsNumLock = false` without turning
 *    effective NumLock off; only a real OS transition (`true -> false` or `false -> true`), or an
 *    explicit NumLock key press when the OS value did not change, toggles effective NumLock.
 * 3. Positive numeric Unicode (`'0'..'9'` or `'.'`) on a numpad key always confirms `numLockOn = true`.
 * 4. macOS remotes (and Mac local keyboards) never remap numpad digits into navigation keys.
 * 5. Physical mouse Back/Forward buttons map cleanly to protocol `BACK (4)` / `FORWARD (5)` and
 *    Moonlight `X1 (4)` / `X2 (5)`, covering both ArkUI `Back/Forward` (`8/16`) and HID `SIDE/EXTRA` (`32/64`).
 */

export const HARMONY_KEYCODE_CAPS_LOCK: number = 2074;
export const HARMONY_KEYCODE_SCROLL_LOCK: number = 2075;
export const HARMONY_KEYCODE_NUM_LOCK: number = 2102;

export const REMOTE_LOCK_FLAG_SCROLL: number = 0x01;
export const REMOTE_LOCK_FLAG_NUM: number = 0x02;
export const REMOTE_LOCK_FLAG_CAPS: number = 0x04;

export const REMOTE_MOUSE_BUTTON_LEFT: number = 0;
export const REMOTE_MOUSE_BUTTON_MIDDLE: number = 1;
export const REMOTE_MOUSE_BUTTON_RIGHT: number = 2;
export const REMOTE_MOUSE_BUTTON_BACK: number = 4;
export const REMOTE_MOUSE_BUTTON_FORWARD: number = 5;

export interface SystemLockKeySnapshot {
  capsLockKnown: boolean;
  capsLock: boolean;
  numLockKnown: boolean;
  numLock: boolean;
  scrollLockKnown: boolean;
  scrollLock: boolean;
}

export interface RemoteLockKeyState {
  /** Authoritative effective NumLock state synced to remote Windows/Linux (defaults true = digits). */
  numLockOn: boolean;
  /** Whether a real OS NumLock transition has been observed. */
  osNumLockDynamic: boolean;
  /** Last OS-reported NumLock value (`null` until reported). */
  lastOsNumLock: boolean | null;
  /** Authoritative effective CapsLock state. */
  capsLockOn: boolean;
  /** Last OS-reported CapsLock value (`null` until reported). */
  lastOsCapsLock: boolean | null;
  /** Whether CapsLock was toggled manually (soft/native/physical) without an OS change. */
  capsLockManuallyToggled: boolean;
  /** Authoritative effective ScrollLock state. */
  scrollLockOn: boolean;
  /** Last OS-reported ScrollLock value (`null` until reported). */
  lastOsScrollLock: boolean | null;
  /** Whether ScrollLock was toggled manually (soft/native/physical) without an OS change. */
  scrollLockManuallyToggled: boolean;
  /** Lock key codes currently held down (auto-repeated Downs must not toggle again). */
  heldLockKeys: Array<number>;
}

export interface ArkUiLockKeyObservation {
  isLockKey: boolean;
  toggledLockKey: boolean;
  /** True when the effective lock state needs immediate remote sync (non-lock key, or lock key whose effective state did not flip). */
  needsImmediateSync: boolean;
}

export function createRemoteLockKeyState(): RemoteLockKeyState {
  return {
    numLockOn: true,
    osNumLockDynamic: false,
    lastOsNumLock: null,
    capsLockOn: false,
    lastOsCapsLock: null,
    capsLockManuallyToggled: false,
    scrollLockOn: false,
    lastOsScrollLock: null,
    scrollLockManuallyToggled: false,
    heldLockKeys: []
  };
}

export function isRemoteLockKeyCode(keyCode: number): boolean {
  return keyCode === HARMONY_KEYCODE_CAPS_LOCK ||
    keyCode === HARMONY_KEYCODE_NUM_LOCK ||
    keyCode === HARMONY_KEYCODE_SCROLL_LOCK;
}

export function isNumpadNavigationEligibleKey(keyCode: number): boolean {
  return (keyCode >= 2103 && keyCode <= 2112) || keyCode === 2117;
}

export function isNumpadNumericUnicode(unicode: number | undefined): boolean {
  if (unicode === undefined || !Number.isFinite(unicode)) {
    return false;
  }
  return (unicode >= 0x30 && unicode <= 0x39) || unicode === 0x2E;
}

function recordLockKeyPressToggle(state: RemoteLockKeyState, keyCode: number, isDown: boolean): boolean {
  const index: number = state.heldLockKeys.indexOf(keyCode);
  if (!isDown) {
    if (index >= 0) {
      state.heldLockKeys.splice(index, 1);
    }
    return false;
  }
  if (index >= 0) {
    return false;
  }
  state.heldLockKeys.push(keyCode);
  return true;
}

function observeOsNumLock(state: RemoteLockKeyState, osNumLock: boolean, localIsMacKeyboard: boolean): boolean {
  if (localIsMacKeyboard) {
    state.lastOsNumLock = osNumLock;
    state.numLockOn = true;
    return false;
  }
  if (state.lastOsNumLock === null) {
    state.lastOsNumLock = osNumLock;
    // Keep effective NumLock ON on initial snapshot even when HarmonyOS defaults newly attached
    // keyboards to NumLock=false; only an actual transition to false switches to navigation mode.
    if (osNumLock) {
      state.numLockOn = true;
    }
    return false;
  }
  if (osNumLock !== state.lastOsNumLock) {
    state.osNumLockDynamic = true;
    state.lastOsNumLock = osNumLock;
    state.numLockOn = osNumLock;
    return true;
  }
  return false;
}

function observeOsCapsLock(state: RemoteLockKeyState, osCapsLock: boolean, adoptInitialBaseline: boolean): boolean {
  if (state.lastOsCapsLock === null) {
    state.lastOsCapsLock = osCapsLock;
    if (adoptInitialBaseline && !state.capsLockManuallyToggled) {
      state.capsLockOn = osCapsLock;
    }
    return false;
  }
  if (osCapsLock !== state.lastOsCapsLock) {
    state.lastOsCapsLock = osCapsLock;
    state.capsLockOn = osCapsLock;
    state.capsLockManuallyToggled = false;
    return true;
  }
  return false;
}

function observeOsScrollLock(state: RemoteLockKeyState, osScrollLock: boolean, adoptInitialBaseline: boolean): boolean {
  if (state.lastOsScrollLock === null) {
    state.lastOsScrollLock = osScrollLock;
    if (adoptInitialBaseline && !state.scrollLockManuallyToggled) {
      state.scrollLockOn = osScrollLock;
    }
    return false;
  }
  if (osScrollLock !== state.lastOsScrollLock) {
    state.lastOsScrollLock = osScrollLock;
    state.scrollLockOn = osScrollLock;
    state.scrollLockManuallyToggled = false;
    return true;
  }
  return false;
}

/** Merge a system lock-key snapshot (e.g. from OH_Input_GetKeyState) into session state. */
export function applySystemLockSnapshot(
  state: RemoteLockKeyState,
  snapshot: SystemLockKeySnapshot,
  localIsMacKeyboard: boolean = false
): void {
  if (snapshot.capsLockKnown) {
    observeOsCapsLock(state, snapshot.capsLock, true);
  }
  if (snapshot.scrollLockKnown) {
    observeOsScrollLock(state, snapshot.scrollLock, true);
  }
  if (snapshot.numLockKnown) {
    observeOsNumLock(state, snapshot.numLock, localIsMacKeyboard);
  } else if (localIsMacKeyboard) {
    state.numLockOn = true;
  }
}

/**
 * Observe lock states reported on an ArkUI KeyEvent.
 *
 * Edge-triggered OS updates prevent a stuck HarmonyOS `isNumLockOn === false` (or an initial
 * `lastOs* === null` baseline) from clobbering numeric input, suppressing the first Caps/Scroll
 * press, or undoing a manual/soft lock toggle on the very next keystroke.
 */
export function observeArkUiLockKeyEvent(
  state: RemoteLockKeyState,
  keyCode: number,
  isDown: boolean,
  osCapsLock: boolean | undefined,
  osNumLock: boolean | undefined,
  osScrollLock: boolean | undefined,
  unicode: number | undefined,
  localIsMacKeyboard: boolean = false
): ArkUiLockKeyObservation {
  const numLockBefore: boolean = state.numLockOn;
  const capsLockBefore: boolean = state.capsLockOn;
  const scrollLockBefore: boolean = state.scrollLockOn;
  let numTransitioned: boolean = false;
  let capsTransitioned: boolean = false;
  let scrollTransitioned: boolean = false;

  if (osNumLock !== undefined) {
    numTransitioned = observeOsNumLock(state, osNumLock, localIsMacKeyboard);
  } else if (localIsMacKeyboard) {
    state.numLockOn = true;
  }
  if (isNumpadNavigationEligibleKey(keyCode) && isNumpadNumericUnicode(unicode)) {
    state.numLockOn = true;
  }
  if (osCapsLock !== undefined) {
    capsTransitioned = observeOsCapsLock(state, osCapsLock, keyCode !== HARMONY_KEYCODE_CAPS_LOCK);
  }
  if (osScrollLock !== undefined) {
    scrollTransitioned = observeOsScrollLock(state, osScrollLock, keyCode !== HARMONY_KEYCODE_SCROLL_LOCK);
  }

  if (isRemoteLockKeyCode(keyCode)) {
    const toggled: boolean = recordLockKeyPressToggle(state, keyCode, isDown);
    if (toggled) {
      if (keyCode === HARMONY_KEYCODE_NUM_LOCK) {
        if (!localIsMacKeyboard && !numTransitioned) {
          state.numLockOn = !state.numLockOn;
        }
      } else if (keyCode === HARMONY_KEYCODE_CAPS_LOCK) {
        if (!capsTransitioned) {
          state.capsLockOn = !state.capsLockOn;
          state.capsLockManuallyToggled = true;
        }
      } else if (keyCode === HARMONY_KEYCODE_SCROLL_LOCK) {
        if (!scrollTransitioned) {
          state.scrollLockOn = !state.scrollLockOn;
          state.scrollLockManuallyToggled = true;
        }
      }
    }
    // Whenever a forwarded lock key press leaves our effective state unchanged (e.g. OS catch-up
    // false -> true or Mac Clear key 2102 with numLockOn kept true), forwarding the scancode flips
    // the remote unless we immediately re-sync after forwarding.
    const effectiveUnchanged: boolean =
      (keyCode === HARMONY_KEYCODE_NUM_LOCK && state.numLockOn === numLockBefore) ||
      (keyCode === HARMONY_KEYCODE_CAPS_LOCK && state.capsLockOn === capsLockBefore) ||
      (keyCode === HARMONY_KEYCODE_SCROLL_LOCK && state.scrollLockOn === scrollLockBefore);
    const needsSyncAfterLock: boolean = toggled && effectiveUnchanged;
    return { isLockKey: true, toggledLockKey: toggled, needsImmediateSync: needsSyncAfterLock };
  }

  return { isLockKey: false, toggledLockKey: false, needsImmediateSync: true };
}

/** Observe a key intercepted natively (OH_Input_AddKeyEventInterceptor) where OS flags are absent. */
export function observeNativeLockKeyEvent(
  state: RemoteLockKeyState,
  keyCode: number,
  isDown: boolean,
  localIsMacKeyboard: boolean = false
): ArkUiLockKeyObservation {
  if (!isRemoteLockKeyCode(keyCode)) {
    return { isLockKey: false, toggledLockKey: false, needsImmediateSync: true };
  }
  const numLockBefore: boolean = state.numLockOn;
  const capsLockBefore: boolean = state.capsLockOn;
  const scrollLockBefore: boolean = state.scrollLockOn;
  const toggled: boolean = recordLockKeyPressToggle(state, keyCode, isDown);
  if (toggled) {
    if (keyCode === HARMONY_KEYCODE_NUM_LOCK) {
      if (!localIsMacKeyboard) {
        state.numLockOn = !state.numLockOn;
      }
    } else if (keyCode === HARMONY_KEYCODE_SCROLL_LOCK) {
      state.scrollLockOn = !state.scrollLockOn;
      state.scrollLockManuallyToggled = true;
    } else {
      state.capsLockOn = !state.capsLockOn;
      state.capsLockManuallyToggled = true;
    }
  }
  const effectiveUnchanged: boolean =
    (keyCode === HARMONY_KEYCODE_NUM_LOCK && state.numLockOn === numLockBefore) ||
    (keyCode === HARMONY_KEYCODE_CAPS_LOCK && state.capsLockOn === capsLockBefore) ||
    (keyCode === HARMONY_KEYCODE_SCROLL_LOCK && state.scrollLockOn === scrollLockBefore);
  return { isLockKey: true, toggledLockKey: toggled, needsImmediateSync: toggled && effectiveUnchanged };
}

/** Observe a soft-keyboard lock key tap (single Down+Up toggle). */
export function observeSoftLockKeyTap(state: RemoteLockKeyState, keyCode: number): boolean {
  if (!isRemoteLockKeyCode(keyCode)) {
    return false;
  }
  if (keyCode === HARMONY_KEYCODE_NUM_LOCK) {
    state.numLockOn = !state.numLockOn;
  } else if (keyCode === HARMONY_KEYCODE_SCROLL_LOCK) {
    state.scrollLockOn = !state.scrollLockOn;
    state.scrollLockManuallyToggled = true;
  } else {
    state.capsLockOn = !state.capsLockOn;
    state.capsLockManuallyToggled = true;
  }
  return true;
}

/** RDP/RustDesk lock-key bitmask: SCROLL=0x01, NUM=0x02, CAPS=0x04. */
export function lockKeySyncFlags(state: RemoteLockKeyState): number {
  return (state.scrollLockOn ? REMOTE_LOCK_FLAG_SCROLL : 0) |
    (state.numLockOn ? REMOTE_LOCK_FLAG_NUM : 0) |
    (state.capsLockOn ? REMOTE_LOCK_FLAG_CAPS : 0);
}

/** Flip the expected remote lock-flag mirror when a lock key scancode itself is forwarded. */
export function toggleRemoteLockFlagBit(currentFlags: number, keyCode: number): number {
  if (currentFlags < 0 || !isRemoteLockKeyCode(keyCode)) {
    return currentFlags;
  }
  const bit: number = keyCode === HARMONY_KEYCODE_SCROLL_LOCK ? REMOTE_LOCK_FLAG_SCROLL :
    (keyCode === HARMONY_KEYCODE_NUM_LOCK ? REMOTE_LOCK_FLAG_NUM : REMOTE_LOCK_FLAG_CAPS);
  return currentFlags ^ bit;
}

/**
 * Remap numpad digit/decimal keys to navigation keys ONLY when:
 * - protocol is not RDP (RDP sends Set-1 scancodes and follows remote synchronized NumLock),
 * - remote target is not macOS (macOS numpads always emit digits, never arrows), and
 * - effective NumLock is OFF.
 *
 * Returns `-1` for Numpad 5 with NumLock off (no navigation binding).
 */
export function resolveNumpadNavigationKey(
  keyCode: number,
  numLockOn: boolean,
  isRdp: boolean,
  remoteIsMacOS: boolean
): number {
  if (isRdp || remoteIsMacOS || numLockOn) {
    return keyCode;
  }
  switch (keyCode) {
    case 2103: return 2083; // 0 -> Insert
    case 2104: return 2082; // 1 -> End
    case 2105: return 2013; // 2 -> Down
    case 2106: return 2069; // 3 -> Page Down
    case 2107: return 2014; // 4 -> Left
    case 2108: return -1;   // 5 -> no-op
    case 2109: return 2015; // 6 -> Right
    case 2110: return 2081; // 7 -> Home
    case 2111: return 2012; // 8 -> Up
    case 2112: return 2068; // 9 -> Page Up
    case 2117: return 2071; // . -> Delete
    default: return keyCode;
  }
}

/**
 * Map ArkUI MouseEvent.button to protocol MouseButton (LEFT=0, MIDDLE=1, RIGHT=2, BACK=4, FORWARD=5, NONE=-1).
 *
 * ArkUI bit values in OpenHarmony: None=0, Left=1, Right=2, Middle=4, Back=8, Forward=16,
 * plus vendor/HID side/extra bits Side=32 (Back), Extra=64 (Forward).
 */
export function mapArkUiMouseButtonToProtocol(
  rawButton: number,
  leftEnum: number,
  middleEnum: number,
  rightEnum: number,
  backEnum: number,
  forwardEnum: number
): number {
  if (rawButton === leftEnum) { return REMOTE_MOUSE_BUTTON_LEFT; }
  if (rawButton === middleEnum) { return REMOTE_MOUSE_BUTTON_MIDDLE; }
  if (rawButton === rightEnum) { return REMOTE_MOUSE_BUTTON_RIGHT; }
  if (rawButton === backEnum) { return REMOTE_MOUSE_BUTTON_BACK; }
  if (rawButton === forwardEnum) { return REMOTE_MOUSE_BUTTON_FORWARD; }
  if (rawButton === 1) { return REMOTE_MOUSE_BUTTON_LEFT; }
  if (rawButton === 4) { return REMOTE_MOUSE_BUTTON_MIDDLE; }
  if (rawButton === 2) { return REMOTE_MOUSE_BUTTON_RIGHT; }
  if (rawButton === 8 || rawButton === 32) { return REMOTE_MOUSE_BUTTON_BACK; }
  if (rawButton === 16 || rawButton === 64) { return REMOTE_MOUSE_BUTTON_FORWARD; }
  return -1;
}

/** Map ArkUI MouseEvent.button to MoonlightPointerButton (Left=1, Middle=2, Right=3, X1=4, X2=5, None=0). */
export function mapArkUiMouseButtonToMoonlight(
  rawButton: number,
  leftEnum: number,
  middleEnum: number,
  rightEnum: number,
  backEnum: number,
  forwardEnum: number
): number {
  if (rawButton === leftEnum) { return 1; }
  if (rawButton === middleEnum) { return 2; }
  if (rawButton === rightEnum) { return 3; }
  if (rawButton === backEnum) { return 4; }
  if (rawButton === forwardEnum) { return 5; }
  if (rawButton === 1) { return 1; }
  if (rawButton === 4) { return 2; }
  if (rawButton === 2) { return 3; }
  if (rawButton === 8 || rawButton === 32) { return 4; }
  if (rawButton === 16 || rawButton === 64) { return 5; }
  return 0;
}
