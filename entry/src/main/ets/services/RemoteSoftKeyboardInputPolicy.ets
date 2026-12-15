/**
 * RemoteSoftKeyboardInputPolicy.ets — 软键盘修饰键的手势状态机
 *
 * 修饰键锁存与组合键面板共用：off / once（单次锁存：下一个普通键用后释放）/ held（软键盘上
 * 手指按住，期间每个键都带上它）/ locked（常驻）。软键盘支持两种单击模式：
 * - 'latchOnce'（默认）：单击锁定一次（off ↔ once），按任意普通键后自动释放；长按常驻锁定，再单击解除（不额外发单键）。
 * - 'tapKey'：轻点发送该键本身一次（Shift 切中英、Win 开开始菜单）；长按常驻锁定，再轻点解除。
 * 两种模式下，按住修饰键时点别的键都是真按住，抬指即释放。本文件不发送任何按键，只给出下一状态。
 */

export type RemoteSoftLatch = 'off' | 'once' | 'held' | 'locked';
export type RemoteSoftLongPressAction = 'none' | 'lock';
export type RemoteSoftModifierTapMode = 'latchOnce' | 'tapKey';

export const REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY: string = 'remoteSoftKeyboardModifierTapMode';
export const DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE: RemoteSoftModifierTapMode = 'latchOnce';

export function normalizeRemoteSoftModifierTapMode(value: string | undefined): RemoteSoftModifierTapMode {
  return value === 'tapKey' ? 'tapKey' : DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE;
}

export const REMOTE_SOFT_KEY_DOUBLE_TAP_MS: number = 350;
export const REMOTE_SOFT_KEY_LONG_PRESS_MS: number = 500;
export const REMOTE_SOFT_KEY_REPEAT_DELAY_MS: number = 500;
export const REMOTE_SOFT_KEY_REPEAT_INTERVAL_MS: number = 50;
/** A Mac's Caps Lock key: held this long it locks capitals; a shorter tap switches the input source. */
export const REMOTE_MAC_CAPS_LOCK_HOLD_MS: number = 500;

/**
 * Mac peer, Caps Lock key up: a press that found it on has already switched it off; otherwise a hold of
 * REMOTE_MAC_CAPS_LOCK_HOLD_MS or more locks it and a tap (the input source switch) leaves it off.
 */
export function remoteMacCapsLockOnRelease(wasOnAtPress: boolean, heldMs: number): boolean {
  return !wasOnAtPress && Number.isFinite(heldMs) && heldMs >= REMOTE_MAC_CAPS_LOCK_HOLD_MS;
}

const KC_FORWARD_DEL = 2071;

export function normalizeRemoteSoftLatch(value: string): RemoteSoftLatch {
  if (value === 'once' || value === 'held' || value === 'locked') { return value; }
  return 'off';
}

/** Latches that keep the remote modifier down across keys until released explicitly. */
export function remoteSoftLatchPersistent(latch: string): boolean {
  return latch === 'locked' || latch === 'held';
}

/**
 * The next latch for a plain tap. `previousTapAtMs` is when the last tap of this modifier started;
 * a second tap within the double-tap window turns once into locked.
 */
export function remoteSoftModifierTapNext(current: string, previousTapAtMs: number, nowMs: number): RemoteSoftLatch {
  const latch: RemoteSoftLatch = normalizeRemoteSoftLatch(current);
  if (latch === 'locked') { return 'off'; }
  if (latch === 'once') {
    return previousTapAtMs > 0 && nowMs - previousTapAtMs >= 0 &&
      nowMs - previousTapAtMs <= REMOTE_SOFT_KEY_DOUBLE_TAP_MS ? 'locked' : 'off';
  }
  return 'once';
}

/** Ctrl+Alt+Del on the soft keyboard goes through the protocol's secure-attention path. */
export function remoteSoftKeyRoutesToSecureAttention(keyCode: number, ctrl: boolean, alt: boolean,
  shift: boolean, win: boolean): boolean {
  return keyCode === KC_FORWARD_DEL && ctrl && alt && !shift && !win;
}

class RemoteSoftModifierPress {
  modifier: string = '';
  previous: RemoteSoftLatch = 'off';
  startedAtMs: number = 0;
  chorded: boolean = false;
  longPressed: boolean = false;
}

/** What lifting a modifier finger does: the latch to show, and whether the key itself is tapped on the remote. */
export class RemoteSoftModifierRelease {
  latch: RemoteSoftLatch = 'off';
  /** A light tap sends the modifier alone (Shift switches 中/英, Win opens Start, Alt focuses the menu bar). */
  tap: boolean = false;
}

/**
 * Soft keyboard modifiers:
 * - 'latchOnce' (default): a tap toggles a one-shot latch (off ↔ once, consumed by the next key);
 *   holding while another key goes down is a real combination; a long press locks it until tapped again.
 * - 'tapKey': a light tap presses the key itself once (Shift switches 中/英, Win opens Start);
 *   hold+key and long-press lock behave identically.
 * begin() returns the latch to show while the finger is down, end() what to do when it lifts; the caller
 * applies them through the page's shared latch setter.
 */
export class RemoteSoftModifierTracker {
  private presses: Array<RemoteSoftModifierPress> = [];
  private tapMode: RemoteSoftModifierTapMode = DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE;

  constructor(tapMode: RemoteSoftModifierTapMode = DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE) {
    this.tapMode = normalizeRemoteSoftModifierTapMode(tapMode);
  }

  setTapMode(tapMode: RemoteSoftModifierTapMode): void {
    this.tapMode = normalizeRemoteSoftModifierTapMode(tapMode);
  }

  getTapMode(): RemoteSoftModifierTapMode {
    return this.tapMode;
  }

  pressed(modifier: string): boolean {
    return this.find(modifier) !== undefined;
  }

  begin(modifier: string, current: string, nowMs: number): RemoteSoftLatch {
    const latch: RemoteSoftLatch = normalizeRemoteSoftLatch(current);
    this.remove(modifier);
    const press: RemoteSoftModifierPress = new RemoteSoftModifierPress();
    press.modifier = modifier;
    press.previous = latch === 'locked' ? 'locked' : (latch === 'once' ? 'once' : 'off');
    press.startedAtMs = nowMs;
    this.presses.push(press);
    return latch === 'locked' ? 'locked' : 'held';
  }

  /** Another key went down: every modifier finger resting now is a real hold. */
  noteChord(): void {
    for (const press of this.presses) { press.chorded = true; }
  }

  /** The long-press timer fired: lock, unless another key was pressed meanwhile or it is already locked. */
  longPress(modifier: string): RemoteSoftLongPressAction {
    const press: RemoteSoftModifierPress | undefined = this.find(modifier);
    if (press === undefined || press.chorded || press.longPressed || press.previous === 'locked') { return 'none'; }
    press.longPressed = true;
    return 'lock';
  }

  end(modifier: string, _nowMs: number): RemoteSoftModifierRelease {
    const press: RemoteSoftModifierPress | undefined = this.find(modifier);
    this.remove(modifier);
    const release: RemoteSoftModifierRelease = new RemoteSoftModifierRelease();
    if (press === undefined) { return release; }
    if (press.longPressed) {
      release.latch = 'locked';
    } else if (press.chorded) {
      release.latch = press.previous === 'locked' ? 'locked' : 'off';
    } else if (press.previous === 'locked') {
      release.latch = 'off';
    } else if (this.tapMode === 'latchOnce') {
      release.latch = press.previous === 'once' ? 'off' : 'once';
    } else {
      release.tap = true;
    }
    return release;
  }

  /** A cancelled touch never toggles or taps: return to the state before the finger landed. */
  cancel(modifier: string): RemoteSoftLatch {
    const press: RemoteSoftModifierPress | undefined = this.find(modifier);
    this.remove(modifier);
    return press === undefined ? 'off' : press.previous;
  }

  pressedModifiers(): Array<string> {
    return this.presses.map((press: RemoteSoftModifierPress): string => press.modifier);
  }

  clear(): void {
    this.presses = [];
  }

  private find(modifier: string): RemoteSoftModifierPress | undefined {
    return this.presses.find((press: RemoteSoftModifierPress): boolean => press.modifier === modifier);
  }

  private remove(modifier: string): void {
    this.presses = this.presses.filter((press: RemoteSoftModifierPress): boolean => press.modifier !== modifier);
  }
}

/** One soft key held down on the remote: the wire code it went down with and the once-modifiers it carried. */
export class RemoteSoftHeldKey {
  keyCode: number = 0;
  wireCode: number = 0;
  onceModifiers: Array<string> = [];
  /** Routed elsewhere (secure attention); its release sends nothing. */
  consumed: boolean = false;
}

/** Soft keys currently down on the remote, released in reverse order. */
export class RemoteSoftHeldKeys {
  private keys: Array<RemoteSoftHeldKey> = [];

  add(key: RemoteSoftHeldKey): void {
    this.take(key.keyCode);
    this.keys.push(key);
  }

  take(keyCode: number): RemoteSoftHeldKey | null {
    const index: number = this.keys.findIndex((key: RemoteSoftHeldKey): boolean => key.keyCode === keyCode);
    if (index < 0) { return null; }
    const key: RemoteSoftHeldKey = this.keys[index];
    this.keys.splice(index, 1);
    return key;
  }

  /** Every key, newest first, emptying the set. */
  drain(): Array<RemoteSoftHeldKey> {
    const keys: Array<RemoteSoftHeldKey> = this.keys.slice().reverse();
    this.keys = [];
    return keys;
  }

  count(): number {
    return this.keys.length;
  }

  /** Once-modifiers still owed a release by a key that is down. */
  carries(modifier: string): boolean {
    return this.keys.some((key: RemoteSoftHeldKey): boolean => key.onceModifiers.indexOf(modifier) >= 0);
  }
}

/**
 * How far to lift the remote picture (surface px, negative = up) so its bottom clears a docked soft
 * keyboard. Without `liftFully` only the letterbox above the picture is used, so nothing of the top is
 * hidden; with it the picture's bottom sits on the keyboard's top edge.
 */
export function remoteSoftKeyboardCanvasLift(contentTop: number, contentHeight: number, surfaceHeight: number,
  keyboardHeight: number, liftFully: boolean): number {
  if (!Number.isFinite(contentTop) || !Number.isFinite(contentHeight) || !Number.isFinite(surfaceHeight) ||
    !Number.isFinite(keyboardHeight) || keyboardHeight <= 0 || surfaceHeight <= 0) { return 0; }
  const keyboardTop: number = surfaceHeight - Math.min(keyboardHeight, surfaceHeight);
  const covered: number = contentTop + contentHeight - keyboardTop;
  if (covered <= 0) { return 0; }
  const room: number = liftFully ? covered : Math.max(0, contentTop);
  const lift: number = Math.min(covered, room);
  return lift > 0 ? -lift : 0;
}
