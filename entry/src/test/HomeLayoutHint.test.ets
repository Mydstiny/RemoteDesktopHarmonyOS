import { describe, it, expect } from '@ohos/hypium';
import {
  HOME_GROUP_BAR_DEFAULT_VP,
  homeGroupBarHeightChanged,
  homeGroupBarSlotHeld,
  homeTopInsetPx,
  sanitizeHomeLayoutHint
} from '../main/ets/common/HomeLayoutHint';

export default function homeLayoutHintTest(): void {
  describe('HomeLayoutHint', (): void => {
    it('should_prefer_the_live_top_inset', 0, (): void => {
      expect(homeTopInsetPx(96, 80, false)).assertEqual(96);
      expect(homeTopInsetPx(96, 80, true)).assertEqual(96);
    });

    it('should_use_the_remembered_inset_before_the_live_one_lands_on_phone_and_pad', 0, (): void => {
      expect(homeTopInsetPx(0, 80, false)).assertEqual(80);
      expect(homeTopInsetPx(0, 0, false)).assertEqual(0);
    });

    it('should_keep_the_pc_fallback_when_the_live_inset_is_zero', 0, (): void => {
      expect(homeTopInsetPx(0, 80, true)).assertEqual(0);
    });

    it('should_hold_the_chip_bar_slot_only_until_pro_shows_it_or_the_wait_ends', 0, (): void => {
      expect(homeGroupBarSlotHeld(true, false, false)).assertTrue();
      expect(homeGroupBarSlotHeld(true, true, false)).assertFalse();
      expect(homeGroupBarSlotHeld(true, false, true)).assertFalse();
      expect(homeGroupBarSlotHeld(false, false, false)).assertFalse();
    });

    it('should_ignore_rounding_and_out_of_range_chip_bar_heights', 0, (): void => {
      expect(homeGroupBarHeightChanged(40, 40.2)).assertFalse();
      expect(homeGroupBarHeightChanged(40, 44)).assertTrue();
      expect(homeGroupBarHeightChanged(40, 0)).assertFalse();
      expect(homeGroupBarHeightChanged(40, 500)).assertFalse();
    });

    it('should_sanitize_stored_values', 0, (): void => {
      const broken = sanitizeHomeLayoutHint(-3, false, Number.NaN);
      expect(broken.topInsetPx).assertEqual(0);
      expect(broken.groupBarHeightVp).assertEqual(HOME_GROUP_BAR_DEFAULT_VP);
      const kept = sanitizeHomeLayoutHint(80, true, 44);
      expect(kept.topInsetPx).assertEqual(80);
      expect(kept.groupBarShown).assertTrue();
      expect(kept.groupBarHeightVp).assertEqual(44);
    });
  });
}
