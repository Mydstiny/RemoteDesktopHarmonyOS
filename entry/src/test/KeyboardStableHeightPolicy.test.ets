import { describe, it, expect } from '@ohos/hypium';
import { keyboardHeightIsUp, nextKeyboardHoldHeight } from '../main/ets/services/KeyboardStableHeightPolicy';

export default function keyboardStableHeightPolicyTest(): void {
  describe('KeyboardStableHeightPolicy', (): void => {
    it('holds_the_tallest_height_while_the_keyboard_is_up', 0, (): void => {
      // The keyboard opens over a 520vp sheet; an error banner then clears and the content measures 465vp.
      const opened: number = nextKeyboardHoldHeight(true, 0, 520);
      expect(opened).assertEqual(520);
      expect(nextKeyboardHoldHeight(true, opened, 465)).assertEqual(520);
      // Growing while typing is kept.
      expect(nextKeyboardHoldHeight(true, opened, 600)).assertEqual(600);
    });
    it('releases_the_hold_when_the_keyboard_hides', 0, (): void => {
      expect(nextKeyboardHoldHeight(false, 520, 465)).assertEqual(0);
    });
    it('ignores_unusable_measurements', 0, (): void => {
      expect(nextKeyboardHoldHeight(true, 0, Number.NaN)).assertEqual(0);
      expect(nextKeyboardHoldHeight(true, 300, -1)).assertEqual(300);
      expect(nextKeyboardHoldHeight(true, Number.POSITIVE_INFINITY, 200)).assertEqual(200);
    });
    it('treats_a_zero_or_tiny_keyboard_as_hidden', 0, (): void => {
      expect(keyboardHeightIsUp(0)).assertFalse();
      expect(keyboardHeightIsUp(1)).assertFalse();
      expect(keyboardHeightIsUp(Number.NaN)).assertFalse();
      expect(keyboardHeightIsUp(1103)).assertTrue();
    });
  });
}
