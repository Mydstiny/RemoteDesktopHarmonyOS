import { describe, it, expect } from '@ohos/hypium';
import {
  SCROLL_MOMENTUM_MAX_VP_PER_MS,
  advanceScrollMomentum,
  idleScrollMomentum,
  resetScrollVelocityTracker,
  startScrollMomentum,
  trackScrollVelocity
} from '../main/ets/services/RemoteScrollMomentumPolicy';

export default function remoteScrollMomentumPolicyTest() {
  describe('RemoteScrollMomentumPolicy', (): void => {
    it('a flick starts momentum that decays to a stop', 0, (): void => {
      let tracker = resetScrollVelocityTracker();
      for (let t = 0; t <= 80; t += 16) {
        tracker = trackScrollVelocity(tracker, 0, 24, 1000 + t);
      }
      let state = startScrollMomentum(tracker, 1090);
      expect(state.active).assertTrue();
      expect(state.vy > 0).assertTrue();
      let total: number = 0;
      let frames: number = 0;
      while (state.active && frames < 500) {
        const frame = advanceScrollMomentum(state, 16);
        total += frame.dy;
        state = frame.state;
        frames++;
      }
      expect(state.active).assertFalse();
      expect(total > 0).assertTrue();
      expect(frames < 500).assertTrue();
    });
    it('a slow drag or a pause before lifting starts no momentum', 0, (): void => {
      let slow = resetScrollVelocityTracker();
      for (let t = 0; t <= 80; t += 16) {
        slow = trackScrollVelocity(slow, 0, 1, 1000 + t);
      }
      expect(startScrollMomentum(slow, 1090).active).assertFalse();
      let fast = resetScrollVelocityTracker();
      for (let t = 0; t <= 80; t += 16) {
        fast = trackScrollVelocity(fast, 0, 24, 1000 + t);
      }
      expect(startScrollMomentum(fast, 1300).active).assertFalse();
    });
    it('caps the release speed and ignores invalid input', 0, (): void => {
      let tracker = resetScrollVelocityTracker();
      tracker = trackScrollVelocity(tracker, 0, 0, 1000);
      tracker = trackScrollVelocity(tracker, 0, 9999, 1004);
      expect(Math.abs(tracker.vy) <= SCROLL_MOMENTUM_MAX_VP_PER_MS).assertTrue();
      const after = trackScrollVelocity(tracker, NaN, Infinity, 1010);
      expect(Number.isFinite(after.vx) && Number.isFinite(after.vy)).assertTrue();
      expect(advanceScrollMomentum(idleScrollMomentum(), 16).dy).assertEqual(0);
    });
  });
}
