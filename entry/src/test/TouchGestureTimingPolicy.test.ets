import { describe, it, expect } from '@ohos/hypium';
import {
  TOUCH_DOUBLE_TAP_SLOP_VP,
  TOUCH_DOUBLE_TAP_WINDOW_MS,
  TOUCHPAD_HOLD_DRAG_STILL_MS,
  TOUCHPAD_LONG_PRESS_MS,
  TOUCHPAD_TAP_DRAG_SLOP_VP,
  isDoubleTapFollowUp,
  isTouchpadEdgeScrollStart,
  normalizeTouchpadGestureScheme,
  resolveStoredTouchpadGestureScheme,
  touchpadHoldDue,
  touchpadHoldRelease,
  TOUCH_HOLD_DRAG_MS,
  TOUCH_TAP_MAX_MS,
  TOUCH_TAP_MAX_TRAVEL_VP,
  TOUCHPAD_TAP_DRAG_WINDOW_MS,
  TOUCH_MULTI_TAP_MAX_MS,
  directTouchRelease,
  isMultiFingerTap,
  threeFingerScrollEngaged,
  isTouchpadTap,
  isTouchpadTapDragPress,
  touchHoldDragDue,
  touchpadTapDragShouldStart
} from '../main/ets/services/TouchGestureTimingPolicy';

export default function touchGestureTimingPolicyTest() {
  describe('TouchGestureTimingPolicy', (): void => {
    it('a tap is short and nearly still; a slow aiming nudge is not a click', 0, (): void => {
      expect(isTouchpadTap(120, 2)).assertTrue();
      expect(isTouchpadTap(TOUCH_TAP_MAX_MS, TOUCH_TAP_MAX_TRAVEL_VP)).assertTrue();
      expect(isTouchpadTap(TOUCH_TAP_MAX_MS + 1, 0)).assertFalse();
      expect(isTouchpadTap(900, 6)).assertFalse();
      expect(isTouchpadTap(100, TOUCH_TAP_MAX_TRAVEL_VP + 0.5)).assertFalse();
      expect(isTouchpadTap(NaN, 0)).assertFalse();
    });
    it('hold-to-drag needs the hold time and a nearly still finger', 0, (): void => {
      expect(touchHoldDragDue(TOUCH_HOLD_DRAG_MS, 3)).assertTrue();
      expect(touchHoldDragDue(TOUCH_HOLD_DRAG_MS - 1, 0)).assertFalse();
      expect(touchHoldDragDue(1000, 20)).assertFalse();
    });
    it('tap-then-press drags only inside the window and once it moves', 0, (): void => {
      expect(isTouchpadTapDragPress(1000 + TOUCHPAD_TAP_DRAG_WINDOW_MS, 1000)).assertTrue();
      expect(isTouchpadTapDragPress(1001 + TOUCHPAD_TAP_DRAG_WINDOW_MS, 1000)).assertFalse();
      expect(isTouchpadTapDragPress(1000, 0)).assertFalse();
      // A press away from the tap only moves the pointer: tapping a file then sliding elsewhere must not drag it.
      expect(isTouchpadTapDragPress(1100, 1000, TOUCHPAD_TAP_DRAG_SLOP_VP)).assertTrue();
      expect(isTouchpadTapDragPress(1100, 1000, TOUCHPAD_TAP_DRAG_SLOP_VP + 1)).assertFalse();
      expect(touchpadTapDragShouldStart(TOUCH_TAP_MAX_TRAVEL_VP + 1)).assertTrue();
      expect(touchpadTapDragShouldStart(1)).assertFalse();
    });
    it('multi-finger taps get a longer window and three fingers scroll only past the slop', 0, (): void => {
      expect(isMultiFingerTap(TOUCH_MULTI_TAP_MAX_MS, false)).assertTrue();
      expect(isMultiFingerTap(TOUCH_MULTI_TAP_MAX_MS + 1, false)).assertFalse();
      expect(isMultiFingerTap(100, true)).assertFalse();
      expect(threeFingerScrollEngaged(3, 4)).assertFalse();
      expect(threeFingerScrollEngaged(0, 9)).assertTrue();
    });
    it('a second tap close in time and place is a double-tap follow-up', 0, (): void => {
      expect(isDoubleTapFollowUp(1000 + TOUCH_DOUBLE_TAP_WINDOW_MS, 1000, TOUCH_DOUBLE_TAP_SLOP_VP)).assertTrue();
      expect(isDoubleTapFollowUp(1001 + TOUCH_DOUBLE_TAP_WINDOW_MS, 1000, 0)).assertFalse();
      expect(isDoubleTapFollowUp(1100, 1000, TOUCH_DOUBLE_TAP_SLOP_VP + 1)).assertFalse();
      expect(isDoubleTapFollowUp(1100, 0, 0)).assertFalse();
    });
    it('the touchpad schemes arm their hold at their own delay and stillness', 0, (): void => {
      expect(normalizeTouchpadGestureScheme(undefined)).assertEqual('hold-drag');
      expect(normalizeTouchpadGestureScheme('hold-drag')).assertEqual('hold-drag');
      expect(normalizeTouchpadGestureScheme('one-finger')).assertEqual('one-finger');
      // Saved choices from a previous version are inherited verbatim; only unset/invalid falls back to hold-drag.
      expect(resolveStoredTouchpadGestureScheme(true, 'one-finger')).assertEqual('one-finger');
      expect(resolveStoredTouchpadGestureScheme(true, 'hold-drag')).assertEqual('hold-drag');
      expect(resolveStoredTouchpadGestureScheme(false, 'one-finger')).assertEqual('hold-drag');
      expect(resolveStoredTouchpadGestureScheme(false, '')).assertEqual('hold-drag');
      expect(resolveStoredTouchpadGestureScheme(true, 'unknown')).assertEqual('hold-drag');
      expect(touchpadHoldDue('one-finger', TOUCHPAD_LONG_PRESS_MS, 6)).assertTrue();
      expect(touchpadHoldDue('one-finger', TOUCHPAD_LONG_PRESS_MS - 1, 0)).assertFalse();
      expect(touchpadHoldDue('hold-drag', TOUCHPAD_LONG_PRESS_MS, 0)).assertFalse();
      expect(touchpadHoldDue('hold-drag', TOUCHPAD_HOLD_DRAG_STILL_MS, 5)).assertTrue();
      expect(touchpadHoldDue('hold-drag', TOUCHPAD_HOLD_DRAG_STILL_MS, 6)).assertFalse();
      expect(touchpadHoldRelease('one-finger', true, false)).assertEqual('right-click');
      expect(touchpadHoldRelease('one-finger', true, true)).assertEqual('none');
      expect(touchpadHoldRelease('hold-drag', true, true)).assertEqual('release');
      expect(touchpadHoldRelease('hold-drag', false, false)).assertEqual('none');
    });
    it('only the hold-drag scheme scrolls from the right edge strip', 0, (): void => {
      expect(isTouchpadEdgeScrollStart('hold-drag', 390, 400)).assertTrue();
      expect(isTouchpadEdgeScrollStart('hold-drag', 300, 400)).assertFalse();
      expect(isTouchpadEdgeScrollStart('one-finger', 390, 400)).assertFalse();
      expect(isTouchpadEdgeScrollStart('hold-drag', 390, 0)).assertFalse();
    });
    it('a touch-mode long press right-clicks only when it never moved', 0, (): void => {
      expect(directTouchRelease(true, false)).assertEqual('right-click');
      expect(directTouchRelease(true, true)).assertEqual('release');
      expect(directTouchRelease(false, false)).assertEqual('release');
    });
  });
}
