import { describe, it, expect } from '@ohos/hypium';
import {
  RECT_CHANGE_REASON_DRAG, RECT_CHANGE_REASON_DRAG_END, RECT_CHANGE_REASON_DRAG_START, RECT_CHANGE_REASON_MAXIMIZE,
  RECT_CHANGE_REASON_MOVE, RECT_CHANGE_REASON_RECOVER, RECT_CHANGE_REASON_UNDEFINED,
  REMOTE_FRAME_MOTION_FAST_SETTLE_MS, REMOTE_FRAME_MOTION_ORIGIN_MAX, REMOTE_FRAME_MOTION_ORIGIN_MIN,
  REMOTE_FRAME_MOTION_WINDOW_CHANGE_TTL_MS, RemoteFrameMotionOrigin, RemoteWindowChangeState,
  remoteFrameMotionDragOrigin, remoteFrameMotionHoldsFirstFrame, remoteFrameMotionRandomOrigin,
  remoteFrameMotionResolutionChanges, remoteFrameMotionResolutionOrigin, remoteFrameMotionSettleMs,
  remoteFrameMotionSkipsSettle, remoteWindowChangeIdle, remoteWindowChangeKind, remoteWindowChangeReduce
} from '../main/ets/services/RemoteFrameMotionPolicy';

export default function remoteFrameMotionPolicyTest() {
  describe('RemoteFrameMotionPolicy', () => {
    it('keeps the random reveal origin inside the inner band', 0, () => {
      const low: RemoteFrameMotionOrigin = remoteFrameMotionRandomOrigin(0, 0);
      const high: RemoteFrameMotionOrigin = remoteFrameMotionRandomOrigin(1, 1);
      expect(low.x).assertEqual(REMOTE_FRAME_MOTION_ORIGIN_MIN);
      expect(high.y).assertEqual(REMOTE_FRAME_MOTION_ORIGIN_MAX);
      const bad: RemoteFrameMotionOrigin = remoteFrameMotionRandomOrigin(Number.NaN, -3);
      expect(bad.x).assertEqual(0.5);
      expect(bad.y).assertEqual(REMOTE_FRAME_MOTION_ORIGIN_MIN);
    });

    it('maps window rectangle reasons', 0, () => {
      expect(remoteWindowChangeKind(RECT_CHANGE_REASON_MAXIMIZE)).assertEqual('maximize');
      expect(remoteWindowChangeKind(RECT_CHANGE_REASON_RECOVER)).assertEqual('recover');
      expect(remoteWindowChangeKind(RECT_CHANGE_REASON_DRAG)).assertEqual('drag');
      expect(remoteWindowChangeKind(RECT_CHANGE_REASON_DRAG_END)).assertEqual('drag');
      expect(remoteWindowChangeKind(RECT_CHANGE_REASON_MOVE)).assertEqual('none');
      expect(remoteWindowChangeKind(RECT_CHANGE_REASON_UNDEFINED)).assertEqual('other');
    });

    it('starts a maximize reveal at the caption corner and skips the settle briefly', 0, () => {
      const state: RemoteWindowChangeState = remoteWindowChangeReduce(remoteWindowChangeIdle(),
        RECT_CHANGE_REASON_MAXIMIZE, { left: 0, top: 0, width: 2560, height: 1600 }, 1000);
      const origin: RemoteFrameMotionOrigin = remoteFrameMotionResolutionOrigin(state, 1500);
      expect(origin.x).assertEqual(0.96);
      expect(origin.y).assertEqual(0);
      expect(remoteFrameMotionSkipsSettle(state, 1500)).assertTrue();
      expect(remoteFrameMotionSettleMs(state, 1500, 500)).assertEqual(REMOTE_FRAME_MOTION_FAST_SETTLE_MS);
      const late: number = 1000 + REMOTE_FRAME_MOTION_WINDOW_CHANGE_TTL_MS + 1;
      expect(remoteFrameMotionSkipsSettle(state, late)).assertFalse();
      expect(remoteFrameMotionSettleMs(state, late, 500)).assertEqual(500);
      expect(remoteFrameMotionResolutionOrigin(state, late).x).assertEqual(0.5);
      // A clock that went backwards never counts as recent.
      expect(remoteFrameMotionSkipsSettle(state, 900)).assertFalse();
    });

    it('starts a drag reveal at the corner that moved', 0, () => {
      let state: RemoteWindowChangeState = remoteWindowChangeReduce(remoteWindowChangeIdle(),
        RECT_CHANGE_REASON_DRAG_START, { left: 100, top: 100, width: 800, height: 600 }, 10);
      state = remoteWindowChangeReduce(state, RECT_CHANGE_REASON_DRAG,
        { left: 40, top: 100, width: 860, height: 700 }, 20);
      const origin: RemoteFrameMotionOrigin = remoteFrameMotionResolutionOrigin(state, 30);
      expect(origin.x).assertEqual(0);
      expect(origin.y).assertEqual(1);
      const topRight: RemoteFrameMotionOrigin = remoteFrameMotionDragOrigin(
        { left: 0, top: 100, width: 800, height: 600 }, { left: 0, top: 50, width: 900, height: 650 });
      expect(topRight.x).assertEqual(1);
      expect(topRight.y).assertEqual(0);
      const unknown: RemoteFrameMotionOrigin = remoteFrameMotionDragOrigin(null,
        { left: 0, top: 0, width: 10, height: 10 });
      expect(unknown.x).assertEqual(1);
      expect(unknown.y).assertEqual(1);
    });

    it('ignores moves and uses the centre for other changes', 0, () => {
      const idle: RemoteWindowChangeState = remoteWindowChangeIdle();
      const moved: RemoteWindowChangeState = remoteWindowChangeReduce(idle, RECT_CHANGE_REASON_MOVE,
        { left: 5, top: 5, width: 10, height: 10 }, 50);
      expect(moved.kind).assertEqual('none');
      const other: RemoteWindowChangeState = remoteWindowChangeReduce(idle, RECT_CHANGE_REASON_UNDEFINED,
        { left: 5, top: 5, width: 10, height: 10 }, 50);
      expect(remoteFrameMotionResolutionOrigin(other, 60).x).assertEqual(0.5);
      expect(remoteFrameMotionSkipsSettle(other, 60)).assertFalse();
    });

    it('arms a resolution reveal only for a real size change', 0, () => {
      expect(remoteFrameMotionResolutionChanges(1920, 1080, 2560, 1600)).assertTrue();
      expect(remoteFrameMotionResolutionChanges(1920, 1080, 1920.4, 1080)).assertFalse();
      expect(remoteFrameMotionResolutionChanges(1920, 1080, 0, 1080)).assertFalse();
      expect(remoteFrameMotionResolutionChanges(0, 0, 1920, 1080)).assertFalse();
      expect(remoteFrameMotionResolutionChanges(1920, 1080, Number.NaN, 1080)).assertFalse();
    });

    it('holds the first picture only for a fresh connect outside picture-in-picture', 0, () => {
      expect(remoteFrameMotionHoldsFirstFrame(true, true, false)).assertTrue();
      expect(remoteFrameMotionHoldsFirstFrame(false, true, false)).assertFalse();
      expect(remoteFrameMotionHoldsFirstFrame(true, false, false)).assertFalse();
      expect(remoteFrameMotionHoldsFirstFrame(true, true, true)).assertFalse();
    });
  });
}
