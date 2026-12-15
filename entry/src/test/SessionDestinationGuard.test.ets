import { describe, expect, it } from '@ohos/hypium';
import {
  SESSION_DESTINATION_DEDUP_MS,
  sessionDestinationIsDuplicate
} from '../main/ets/services/SessionDestinationGuardPolicy';
import { remotePictureFacadeBusy } from '../main/ets/services/RemotePictureSessionLimitPolicy';

export default function sessionDestinationGuardTest(): void {
  describe('SessionDestinationGuard', (): void => {
    it('a_doubled_route_for_the_same_host_is_dropped', 0, (): void => {
      const key: string = 'pages/RemoteDesktop|host-1';
      expect(sessionDestinationIsDuplicate(key, 1000, key, 1205)).assertTrue();
      expect(sessionDestinationIsDuplicate(key, 1000, key, 1000 + SESSION_DESTINATION_DEDUP_MS))
        .assertFalse();
      expect(sessionDestinationIsDuplicate(key, 1000, 'pages/RemoteDesktop|host-2', 1100)).assertFalse();
      expect(sessionDestinationIsDuplicate('', 0, key, 1100)).assertFalse();
      expect(sessionDestinationIsDuplicate('', 1000, '', 1100)).assertFalse();
      expect(sessionDestinationIsDuplicate(key, 2000, key, 1000)).assertFalse();
    });

    it('only_a_live_held_picture_session_refuses_a_second_connect', 0, (): void => {
      expect(remotePictureFacadeBusy(true, true, 1)).assertTrue();
      expect(remotePictureFacadeBusy(true, true, 2)).assertTrue();
      expect(remotePictureFacadeBusy(true, true, 3)).assertTrue();
      expect(remotePictureFacadeBusy(true, true, 5)).assertTrue();
      expect(remotePictureFacadeBusy(true, true, 4)).assertFalse();
      expect(remotePictureFacadeBusy(true, true, 0)).assertFalse();
      // RustDesk waiting for the network reconnects by itself: overwriting it would orphan it.
      expect(remotePictureFacadeBusy(true, true, 0, 'Continuity|event=WAITING_NETWORK|attempt=1')).assertTrue();
      expect(remotePictureFacadeBusy(true, true, 0, 'stream ended')).assertFalse();
      expect(remotePictureFacadeBusy(true, false, 2)).assertFalse();
      expect(remotePictureFacadeBusy(false, true, 2)).assertFalse();
    });
  });
}
