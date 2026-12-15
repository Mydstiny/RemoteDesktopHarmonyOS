import { expect } from '@ohos/hypium';
import { auditedDescribe as describe, auditedIt as it } from '../main/ets/services/FocusedTestRegistrationAudit';
import {
  RDP_UDP_BREAKER_HOUR_MS,
  RdpUdpBreakerOutcome,
  RdpUdpBreakerRecord,
  applyRdpUdpBreakerEvent,
  emptyRdpUdpBreakerRecord,
  parseRdpUdpBreakerRecord,
  rdpUdpBreakerPausedUntil,
  rdpUdpBreakerTriggeredMessage,
  serializeRdpUdpBreakerRecord
} from '../main/ets/services/RdpUdpBreakerPolicy';
import { rdpTransportForConnect, rdpUdpLossAction, rdpUdpTunnelLostBreakerEvent,
  rdpUdpTunnelLostWhileSettingUp } from '../main/ets/services/RdpTransportPolicy';
import {
  RDP_UDP_TUNNEL_LOST_CODE,
  RdpSessionErrorSource,
  rdpSessionErrorFromNativeMessage,
  rdpUdpTunnelLostModel
} from '../main/ets/services/RdpSessionErrorPolicy';

const T0: number = 1800000000000;

function lose(record: RdpUdpBreakerRecord, now: number): RdpUdpBreakerOutcome {
  return applyRdpUdpBreakerEvent(record, 'ready_lost', now);
}

export default function RdpUdpBreakerPolicyTest(): void {
  describe('RdpUdpBreakerPolicy', (): void => {
    it('two_lost_tunnels_or_three_failed_setups_pause_for_24_hours', 0, (): void => {
      const first: RdpUdpBreakerOutcome = lose(emptyRdpUdpBreakerRecord(), T0);
      expect(first.triggered).assertFalse();
      expect(first.record.readyLost).assertEqual(1);
      const second: RdpUdpBreakerOutcome = lose(first.record, T0 + 1000);
      expect(second.triggered).assertTrue();
      expect(second.pauseHours).assertEqual(24);
      expect(second.record.pausedUntil).assertEqual(T0 + 1000 + 24 * RDP_UDP_BREAKER_HOUR_MS);
      expect(rdpUdpBreakerPausedUntil(second.record, T0 + 2000)).assertEqual(second.record.pausedUntil);
      let setup: RdpUdpBreakerRecord = emptyRdpUdpBreakerRecord();
      for (let i = 0; i < 2; i++) {
        const step: RdpUdpBreakerOutcome = applyRdpUdpBreakerEvent(setup, 'setup_failed', T0);
        expect(step.triggered).assertFalse();
        setup = step.record;
      }
      expect(applyRdpUdpBreakerEvent(setup, 'setup_failed', T0).triggered).assertTrue();
    });
    it('a_failure_after_a_pause_extends_it_to_72_hours_then_7_days', 0, (): void => {
      let record: RdpUdpBreakerRecord = lose(lose(emptyRdpUdpBreakerRecord(), T0).record, T0).record;
      const afterFirstPause: number = T0 + 25 * RDP_UDP_BREAKER_HOUR_MS;
      expect(rdpUdpBreakerPausedUntil(record, afterFirstPause)).assertEqual(0);
      const second: RdpUdpBreakerOutcome = lose(record, afterFirstPause);
      expect(second.triggered).assertTrue();
      expect(second.pauseHours).assertEqual(72);
      record = second.record;
      const third: RdpUdpBreakerOutcome = applyRdpUdpBreakerEvent(record, 'setup_failed',
        afterFirstPause + 73 * RDP_UDP_BREAKER_HOUR_MS);
      expect(third.pauseHours).assertEqual(168);
      const fourth: RdpUdpBreakerOutcome = lose(third.record, afterFirstPause + 300 * RDP_UDP_BREAKER_HOUR_MS);
      expect(fourth.pauseHours).assertEqual(168);
      expect(rdpUdpBreakerTriggeredMessage(168).indexOf('7 天') >= 0).assertTrue();
    });
    it('healthy_and_manual_retry_clear_but_failures_during_a_pause_are_ignored', 0, (): void => {
      const paused: RdpUdpBreakerRecord = lose(lose(emptyRdpUdpBreakerRecord(), T0).record, T0).record;
      const during: RdpUdpBreakerOutcome = lose(paused, T0 + 1000);
      expect(during.triggered).assertFalse();
      expect(during.record.pausedUntil).assertEqual(paused.pausedUntil);
      const retry: RdpUdpBreakerOutcome = applyRdpUdpBreakerEvent(paused, 'manual_retry', T0 + 1000);
      expect(retry.cleared).assertTrue();
      expect(rdpUdpBreakerPausedUntil(retry.record, T0 + 1000)).assertEqual(0);
      expect(retry.record.level).assertEqual(0);
      expect(applyRdpUdpBreakerEvent(retry.record, 'healthy', T0).cleared).assertFalse();
    });
    it('stored_records_are_strict_and_round_trip', 0, (): void => {
      const record: RdpUdpBreakerRecord = lose(emptyRdpUdpBreakerRecord(), T0).record;
      const parsed: RdpUdpBreakerRecord | null = parseRdpUdpBreakerRecord(serializeRdpUdpBreakerRecord(record));
      expect(parsed !== null && parsed.readyLost === 1 && parsed.pausedUntil === 0).assertTrue();
      expect(parseRdpUdpBreakerRecord('{"readyLost":1}') === null).assertTrue();
      expect(parseRdpUdpBreakerRecord('{"readyLost":-1,"setupFailed":0,"level":0,"pausedUntil":0}') === null).assertTrue();
      expect(parseRdpUdpBreakerRecord('{"readyLost":0,"setupFailed":0,"level":9,"pausedUntil":0}') === null).assertTrue();
      expect(parseRdpUdpBreakerRecord('{"readyLost":0,"setupFailed":0,"level":0,"pausedUntil":0,"host":"x"}') === null)
        .assertTrue();
      expect(parseRdpUdpBreakerRecord('not json') === null).assertTrue();
    });
  });
  describe('RdpUdpTunnelLossHandling', (): void => {
    it('loss_action_separates_automatic_retry_from_the_error_screen', 0, (): void => {
      const marker: string = 'ended [E-RDP-UDP-TUNNEL-LOST]';
      expect(rdpUdpLossAction(marker, false, true)).assertEqual('retry');
      expect(rdpUdpLossAction(marker, false, false)).assertEqual('dialog');
      expect(rdpUdpLossAction(marker, true, true)).assertEqual('dialog');
      expect(rdpUdpLossAction('[E-RDP-SESSION-END-UNCLASSIFIED]', false, true)).assertEqual('none');
    });
    it('a_tunnel_that_never_got_ready_is_a_failed_setup_not_a_lost_tunnel', 0, (): void => {
      const ready: string = 'RDP UDP tunnel ended while connecting; reconnect with TCP [E-RDP-UDP-TUNNEL-LOST]';
      const setup: string = 'RDP UDP tunnel failed while being set up; reconnect with TCP [E-RDP-UDP-TUNNEL-LOST] ' +
        '[E-RDP-UDP-TUNNEL-SETUP]';
      expect(rdpUdpTunnelLostBreakerEvent(ready)).assertEqual('ready_lost');
      expect(rdpUdpTunnelLostBreakerEvent(setup)).assertEqual('setup_failed');
      expect(rdpUdpTunnelLostWhileSettingUp(setup)).assertTrue();
      expect(rdpUdpTunnelLostWhileSettingUp(ready)).assertFalse();
      expect(rdpUdpTunnelLostWhileSettingUp('x [E-RDP-UDP-TUNNEL-SETUP]')).assertFalse();
      expect(rdpUdpLossAction(setup, false, true)).assertEqual('retry');
      expect(rdpUdpLossAction('[E-CONN-0x00020014] Logon failed.', false, true)).assertEqual('none');
    });
    it('a_pause_end_beyond_seven_days_is_expired', 0, (): void => {
      const week: number = 168 * RDP_UDP_BREAKER_HOUR_MS;
      const base: RdpUdpBreakerRecord = { readyLost: 0, setupFailed: 0, level: 3, pausedUntil: T0 + week };
      expect(rdpUdpBreakerPausedUntil(base, T0)).assertEqual(T0 + week);
      base.pausedUntil = T0 + week + 1;
      expect(rdpUdpBreakerPausedUntil(base, T0)).assertEqual(0);
      base.pausedUntil = T0 + 30 * 24 * RDP_UDP_BREAKER_HOUR_MS;
      expect(rdpUdpBreakerPausedUntil(base, T0)).assertEqual(0);
      const next: RdpUdpBreakerOutcome = lose(base, T0);
      expect(next.triggered).assertTrue();
      expect(next.record.pausedUntil).assertEqual(T0 + week);
      const idle: RdpUdpBreakerRecord = { readyLost: 0, setupFailed: 0, level: 0, pausedUntil: T0 + 400 * RDP_UDP_BREAKER_HOUR_MS };
      expect(applyRdpUdpBreakerEvent(idle, 'setup_failed', T0).record.pausedUntil).assertEqual(0);
    });
    it('transport_for_connect_needs_choice_build_no_pause_no_tcp_once', 0, (): void => {
      expect(rdpTransportForConnect('auto', true, 0, T0, false, false)).assertEqual('auto');
      expect(rdpTransportForConnect('tcp', true, 0, T0, false, false)).assertEqual('tcp');
      expect(rdpTransportForConnect('auto', false, 0, T0, false, false)).assertEqual('tcp');
      expect(rdpTransportForConnect('auto', true, T0 + 1, T0, false, false)).assertEqual('tcp');
      expect(rdpTransportForConnect('auto', true, T0, T0, false, false)).assertEqual('auto');
      expect(rdpTransportForConnect('auto', true, 0, T0, true, false)).assertEqual('tcp');
      expect(rdpTransportForConnect('auto', true, 0, T0, false, true)).assertEqual('tcp');
    });
    it('tunnel_loss_has_its_own_error_text_and_tcp_button', 0, (): void => {
      const connectPhase = rdpSessionErrorFromNativeMessage(
        'RDP 连接失败或被服务器拒绝：RDP UDP tunnel ended while connecting; reconnect with TCP [E-RDP-UDP-TUNNEL-LOST] [E-RDP-STATE-4]',
        'E-RDP-CONNECT-UNCLASSIFIED');
      expect(connectPhase.code).assertEqual(RDP_UDP_TUNNEL_LOST_CODE);
      expect(connectPhase.suggestTcpReconnect === true).assertTrue();
      const temporary = rdpUdpTunnelLostModel(RdpSessionErrorSource.TRANSPORT_FAILURE, false);
      expect(temporary.message).assertEqual('UDP 连接已中断。这台主机的密码不保存，请重新输入后用 TCP 连接。');
      expect(rdpUdpTunnelLostModel(RdpSessionErrorSource.TRANSPORT_FAILURE, true).message.indexOf('不保存') < 0)
        .assertTrue();
    });
  });
}
