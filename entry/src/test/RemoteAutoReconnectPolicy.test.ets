import { describe, expect, it } from '@ohos/hypium';
import {
  RDP_FAILURE_CERTIFICATE,
  RDP_FAILURE_CONNECTION_LOST,
  RDP_FAILURE_CREDENTIALS,
  RDP_FAILURE_SERVER_DISCONNECT,
  RDP_FAILURE_TIMEOUT,
  rdpFailureClassification
} from '../main/ets/services/RdpDiagnosticEvents';
import {
  RDP_NATIVE_RECONNECTING_STALL_TIMEOUT_MS,
  rdpAutoReconnectApplies,
  rdpAutoReconnectProgress,
  rdpNativeReconnectingStalled,
  remoteAutoReconnectDelayMs,
  shouldPreserveRdpReconnectUiOnDisconnectFinish
} from '../main/ets/services/RemoteAutoReconnectPolicy';
import {
  connectionIntentReplayAllowed,
  RemoteSessionConnectionIntent
} from '../main/ets/services/RemoteSessionConnectionIntent';

export default function remoteAutoReconnectPolicyTest(): void {
  describe('RemoteAutoReconnectPolicy', (): void => {
    it('a_pc_reconnects_a_lost_connection_with_a_stored_password', 0, (): void => {
      expect(rdpAutoReconnectApplies(true, true, false, RDP_FAILURE_CONNECTION_LOST)).assertTrue();
      expect(rdpAutoReconnectApplies(true, true, false, RDP_FAILURE_TIMEOUT)).assertTrue();
      // Phones and tablets keep the session through PiP instead.
      expect(rdpAutoReconnectApplies(false, true, false, RDP_FAILURE_CONNECTION_LOST)).assertFalse();
      // A password typed at connect time is not kept for a later attempt.
      expect(rdpAutoReconnectApplies(true, false, false, RDP_FAILURE_CONNECTION_LOST)).assertFalse();
    });

    it('an_end_the_server_explained_or_that_needs_the_user_never_reconnects', 0, (): void => {
      expect(rdpAutoReconnectApplies(true, true, true, RDP_FAILURE_CONNECTION_LOST)).assertFalse();
      expect(rdpAutoReconnectApplies(true, true, false, RDP_FAILURE_SERVER_DISCONNECT)).assertFalse();
      expect(rdpAutoReconnectApplies(true, true, false, RDP_FAILURE_CREDENTIALS)).assertFalse();
      expect(rdpAutoReconnectApplies(true, true, false, RDP_FAILURE_CERTIFICATE)).assertFalse();
    });

    it('session_end_markers_classify_as_a_lost_connection', 0, (): void => {
      expect(rdpFailureClassification('RDP session ended [E-RDP-SESSION-CLOSED]')[0])
        .assertEqual(RDP_FAILURE_CONNECTION_LOST);
      expect(rdpFailureClassification('RDP session ended [E-RDP-TRANSPORT-LOST]')[0])
        .assertEqual(RDP_FAILURE_CONNECTION_LOST);
    });

    it('the_pause_grows_and_then_stays_at_a_minute', 0, (): void => {
      expect(remoteAutoReconnectDelayMs(1)).assertEqual(2000);
      expect(remoteAutoReconnectDelayMs(2)).assertEqual(5000);
      expect(remoteAutoReconnectDelayMs(6)).assertEqual(60000);
      expect(remoteAutoReconnectDelayMs(500)).assertEqual(60000);
      expect(remoteAutoReconnectDelayMs(0)).assertEqual(2000);
      expect(rdpAutoReconnectProgress(1, 2000)).assertEqual('连接中断，2 秒后自动重连…');
      expect(rdpAutoReconnectProgress(3, 10000)).assertEqual('仍未连上，10 秒后第 3 次重连…');
    });

    it('preserves_reconnect_ui_across_async_disconnect_only_for_reconnect_reasons', 0, (): void => {
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('rdp-auto-reconnect-in-session-4', true, false)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('rdp-native-reconnecting-stall', true, false)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('rdp-udp-tcp-retry', false, true)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('rdp-live-dns-fallback-retry', false, true)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('rdp-live-cert-trust-retry', false, true)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('connect-failed', true, false, false)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('connect-failed', false, true, false)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('connect-failed', false, false, true)).assertTrue();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('connect-failed', false, false, false)).assertFalse();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('user-disconnect', true, true, true)).assertFalse();
      expect(shouldPreserveRdpReconnectUiOnDisconnectFinish('rdp-auto-reconnect', false, false, false)).assertFalse();
    });

    it('bounds_native_reconnecting_state_and_supports_rdp_certificate_trust_intent', 0, (): void => {
      expect(rdpNativeReconnectingStalled(0, 30000)).assertFalse();
      expect(rdpNativeReconnectingStalled(1000, 1000 + RDP_NATIVE_RECONNECTING_STALL_TIMEOUT_MS - 1)).assertFalse();
      expect(rdpNativeReconnectingStalled(1000, 1000 + RDP_NATIVE_RECONNECTING_STALL_TIMEOUT_MS)).assertTrue();

      const intent = RemoteSessionConnectionIntent.getInstance();
      intent.resetForTest();
      let notified: number = 0;
      const unsub = intent.subscribe((): void => { notified += 1; });
      expect(intent.put('rdp', 'host-1', 1000, 'certificate_trust')).assertTrue();
      expect(notified).assertEqual(1);
      expect(intent.peek(2000)?.protocol).assertEqual('rdp');
      expect(intent.peek(2000)?.reason).assertEqual('certificate_trust');
      const taken = intent.take(2000);
      expect(taken !== null && taken.hostId === 'host-1').assertTrue();
      expect(intent.peek(2000) === null).assertTrue();
      unsub();
      expect(intent.put('rdp', 'host-2', 2000, 'certificate_trust')).assertTrue();
      expect(notified).assertEqual(1);
      expect(connectionIntentReplayAllowed('host-1', 1000, 'host-1', 'certificate_trust', false, 1500)).assertTrue();
    });
  });
}
