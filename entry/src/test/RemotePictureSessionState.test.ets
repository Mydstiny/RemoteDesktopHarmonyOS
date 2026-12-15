import { describe, expect, it } from '@ohos/hypium';
import {
  REMOTE_CONTINUITY_WAITING_NETWORK,
  REMOTE_RENDER_RESTORE_RETRY_MAX,
  remotePictureSessionVerdict,
  remoteRenderRetryExhausted,
  remoteRestoreSessionEnded
} from '../main/ets/services/RemotePictureSessionStatePolicy';

export default function remotePictureSessionStateTest(): void {
  describe('RemotePictureSessionState', (): void => {
    it('error_and_plain_disconnect_end_the_session', 0, (): void => {
      expect(remotePictureSessionVerdict(4, '')).assertEqual('ended');
      expect(remotePictureSessionVerdict(4, REMOTE_CONTINUITY_WAITING_NETWORK)).assertEqual('ended');
      expect(remotePictureSessionVerdict(0, 'Disconnected')).assertEqual('ended');
      expect(remoteRestoreSessionEnded(0, '')).assertTrue();
    });

    it('rustdesk_waiting_for_network_and_reconnecting_stay_alive', 0, (): void => {
      expect(remotePictureSessionVerdict(0, REMOTE_CONTINUITY_WAITING_NETWORK)).assertEqual('reconnecting');
      expect(remotePictureSessionVerdict(3, '')).assertEqual('reconnecting');
      expect(remotePictureSessionVerdict(5, 'Continuity|event=REAUTH')).assertEqual('reconnecting');
      expect(remoteRestoreSessionEnded(0, REMOTE_CONTINUITY_WAITING_NETWORK)).assertFalse();
      expect(remoteRestoreSessionEnded(3, '')).assertFalse();
    });

    it('connected_and_connecting_are_live', 0, (): void => {
      expect(remotePictureSessionVerdict(2, '')).assertEqual('live');
      expect(remotePictureSessionVerdict(1, '')).assertEqual('live');
    });

    it('render_restore_retries_are_capped', 0, (): void => {
      expect(remoteRenderRetryExhausted(1)).assertFalse();
      expect(remoteRenderRetryExhausted(REMOTE_RENDER_RESTORE_RETRY_MAX)).assertFalse();
      expect(remoteRenderRetryExhausted(REMOTE_RENDER_RESTORE_RETRY_MAX + 1)).assertTrue();
    });
  });
}
