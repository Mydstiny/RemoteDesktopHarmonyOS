import { describe, it, expect } from '@ohos/hypium';
import {
  HARMONY_KEYCODE_CAPS_LOCK,
  HARMONY_KEYCODE_NUM_LOCK,
  HARMONY_KEYCODE_SCROLL_LOCK,
  REMOTE_LOCK_FLAG_CAPS,
  REMOTE_LOCK_FLAG_NUM,
  REMOTE_LOCK_FLAG_SCROLL,
  REMOTE_MOUSE_BUTTON_BACK,
  REMOTE_MOUSE_BUTTON_FORWARD,
  REMOTE_MOUSE_BUTTON_LEFT,
  REMOTE_MOUSE_BUTTON_MIDDLE,
  REMOTE_MOUSE_BUTTON_RIGHT,
  RemoteLockKeyState,
  applySystemLockSnapshot,
  createRemoteLockKeyState,
  lockKeySyncFlags,
  mapArkUiMouseButtonToMoonlight,
  mapArkUiMouseButtonToProtocol,
  observeArkUiLockKeyEvent,
  observeNativeLockKeyEvent,
  observeSoftLockKeyTap,
  resolveNumpadNavigationKey,
  toggleRemoteLockFlagBit
} from '../main/ets/services/RemoteNumpadPolicy';

export default function remoteNumpadPolicyTest(): void {
  describe('RemoteNumpadPolicy', (): void => {
    it('keeps_numpad_numeric_when_harmony_starts_with_static_numlock_off', 0, (): void => {
      const state: RemoteLockKeyState = createRemoteLockKeyState();
      applySystemLockSnapshot(state, {
        capsLockKnown: true,
        capsLock: false,
        numLockKnown: true,
        numLock: false,
        scrollLockKnown: true,
        scrollLock: false
      });
      expect(state.numLockOn).assertTrue();
      expect(lockKeySyncFlags(state)).assertEqual(REMOTE_LOCK_FLAG_NUM);

      // Repeated key events with unchanged HarmonyOS isNumLockOn=false must not turn NumLock off.
      observeArkUiLockKeyEvent(state, 2111, true, false, false, false, 0);
      expect(state.numLockOn).assertTrue();
      expect(resolveNumpadNavigationKey(2111, state.numLockOn, false, false)).assertEqual(2111);
    });

    it('follows_real_os_numlock_transitions_and_manual_toggles_without_revert', 0, (): void => {
      const state: RemoteLockKeyState = createRemoteLockKeyState();
      // Start with OS NumLock ON, then transition OFF -> navigation mode.
      applySystemLockSnapshot(state, {
        capsLockKnown: true,
        capsLock: false,
        numLockKnown: true,
        numLock: true,
        scrollLockKnown: false,
        scrollLock: false
      });
      expect(state.numLockOn).assertTrue();
      observeArkUiLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, true, false, false, false, 0);
      observeArkUiLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, false, false, false, false, 0);
      expect(state.numLockOn).assertFalse();
      expect(resolveNumpadNavigationKey(2111, state.numLockOn, false, false)).assertEqual(2012);
      expect(resolveNumpadNavigationKey(2105, state.numLockOn, false, false)).assertEqual(2013);
      expect(resolveNumpadNavigationKey(2107, state.numLockOn, false, false)).assertEqual(2014);
      expect(resolveNumpadNavigationKey(2109, state.numLockOn, false, false)).assertEqual(2015);
      // RDP and macOS remotes never remap numpad digits locally.
      expect(resolveNumpadNavigationKey(2111, state.numLockOn, true, false)).assertEqual(2111);
      expect(resolveNumpadNavigationKey(2111, state.numLockOn, false, true)).assertEqual(2111);

      // Soft NumLock toggle turns numeric mode back on and stuck OS false must not undo it.
      expect(observeSoftLockKeyTap(state, HARMONY_KEYCODE_NUM_LOCK)).assertTrue();
      expect(state.numLockOn).assertTrue();
      observeArkUiLockKeyEvent(state, 2104, true, false, false, false, 0);
      expect(state.numLockOn).assertTrue();
    });

    it('supports_native_interceptor_lock_toggles_and_numeric_unicode_proof', 0, (): void => {
      const state: RemoteLockKeyState = createRemoteLockKeyState();
      const numDown = observeNativeLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, true);
      expect(numDown.isLockKey).assertTrue();
      expect(numDown.toggledLockKey).assertTrue();
      expect(numDown.needsImmediateSync).assertFalse();
      expect(observeNativeLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, true).toggledLockKey).assertFalse();
      expect(observeNativeLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, false).toggledLockKey).assertFalse();
      expect(state.numLockOn).assertFalse();
      expect(toggleRemoteLockFlagBit(REMOTE_LOCK_FLAG_NUM, HARMONY_KEYCODE_NUM_LOCK)).assertEqual(0);

      // Receiving a real digit Unicode on Numpad 8 positively confirms numeric mode.
      observeArkUiLockKeyEvent(state, 2111, true, false, false, false, 0x38);
      expect(state.numLockOn).assertTrue();

      // Mac local keyboard pressing Clear (2102) keeps NumLock ON and requests immediate remote re-sync.
      const macClear = observeNativeLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, true, true);
      expect(macClear.toggledLockKey).assertTrue();
      expect(macClear.needsImmediateSync).assertTrue();
      expect(state.numLockOn).assertTrue();
      observeNativeLockKeyEvent(state, HARMONY_KEYCODE_NUM_LOCK, false, true);

      expect(observeNativeLockKeyEvent(state, HARMONY_KEYCODE_CAPS_LOCK, true).toggledLockKey).assertTrue();
      expect(observeNativeLockKeyEvent(state, HARMONY_KEYCODE_SCROLL_LOCK, true).toggledLockKey).assertTrue();
      expect(lockKeySyncFlags(state)).assertEqual(
        REMOTE_LOCK_FLAG_NUM | REMOTE_LOCK_FLAG_CAPS | REMOTE_LOCK_FLAG_SCROLL
      );
    });

    it('preserves_first_caps_or_scroll_press_and_soft_toggle_when_initial_os_baseline_is_null', 0, (): void => {
      const state: RemoteLockKeyState = createRemoteLockKeyState();
      // First ScrollLock press with static/pre-toggle false must still flip ScrollLock ON.
      const scrollDown = observeArkUiLockKeyEvent(state, HARMONY_KEYCODE_SCROLL_LOCK, true, false, false, false, 0);
      expect(scrollDown.toggledLockKey).assertTrue();
      expect(scrollDown.needsImmediateSync).assertFalse();
      expect(state.scrollLockOn).assertTrue();
      observeArkUiLockKeyEvent(state, HARMONY_KEYCODE_SCROLL_LOCK, false, false, false, false, 0);
      // Following non-lock key with unchanged OS false must not undo ScrollLock.
      observeArkUiLockKeyEvent(state, 2017, true, false, false, false, 0x61);
      expect(state.scrollLockOn).assertTrue();

      // Soft CapsLock toggle when OS CapsLock has never been reported must not be clobbered by next physical key.
      const softState: RemoteLockKeyState = createRemoteLockKeyState();
      expect(observeSoftLockKeyTap(softState, HARMONY_KEYCODE_CAPS_LOCK)).assertTrue();
      expect(softState.capsLockOn).assertTrue();
      observeArkUiLockKeyEvent(softState, 2017, true, false, false, false, 0x61);
      expect(softState.capsLockOn).assertTrue();
    });

    it('maps_arkui_and_hid_mouse_side_buttons_for_protocol_and_moonlight', 0, (): void => {
      // OpenHarmony runtime bit values: Left=1, Right=2, Middle=4, Back=8, Forward=16, Side=32, Extra=64.
      expect(mapArkUiMouseButtonToProtocol(1, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_LEFT);
      expect(mapArkUiMouseButtonToProtocol(4, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_MIDDLE);
      expect(mapArkUiMouseButtonToProtocol(2, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_RIGHT);
      expect(mapArkUiMouseButtonToProtocol(8, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_BACK);
      expect(mapArkUiMouseButtonToProtocol(32, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_BACK);
      expect(mapArkUiMouseButtonToProtocol(16, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_FORWARD);
      expect(mapArkUiMouseButtonToProtocol(64, 1, 4, 2, 8, 16)).assertEqual(REMOTE_MOUSE_BUTTON_FORWARD);
      expect(mapArkUiMouseButtonToProtocol(0, 1, 4, 2, 8, 16)).assertEqual(-1);

      expect(mapArkUiMouseButtonToMoonlight(8, 1, 4, 2, 8, 16)).assertEqual(4);
      expect(mapArkUiMouseButtonToMoonlight(32, 1, 4, 2, 8, 16)).assertEqual(4);
      expect(mapArkUiMouseButtonToMoonlight(16, 1, 4, 2, 8, 16)).assertEqual(5);
      expect(mapArkUiMouseButtonToMoonlight(64, 1, 4, 2, 8, 16)).assertEqual(5);
      expect(mapArkUiMouseButtonToMoonlight(0, 1, 4, 2, 8, 16)).assertEqual(0);
    });
  });
}
