import { expect } from '@ohos/hypium';
import { auditedDescribe as describe, auditedIt as it } from '../main/ets/services/FocusedTestRegistrationAudit';
import { RdpUdpStats } from '../main/ets/types/rdpnapi';
import { RDP_UDP_SILENCE_WARN_MS, RdpTransportStatusContext, parseRdpUdpStats, rdpReconnectKeepsCredentials,
  rdpTransportStatus, rdpTransportSummary, rdpTransportToPersist, rdpUdpStatsAreValid,
  shouldRetryRdpUdpWithTcp } from '../main/ets/services/RdpTransportPolicy';
import { RdpUdpMonitor, RdpUdpMonitorEvent } from '../main/ets/services/RdpUdpMonitorPolicy';

function evidence(): RdpUdpStats {
  return { buildSupported: true, experimentalAllowed: true, policyRequested: true,
    routeEligible: true, serverOffered: true, failedAfterReady: false,
    tunnelState: 2, fallbackReason: 0, udpVersion: 257, channelMigrations: 1,
    wireBytesSent: 100, wireBytesReceived: 300, channelBytesSent: 0, channelBytesReceived: 0,
    channelMask: 1, silenceMs: 0 };
}

export default function RdpTransportPolicyTest(): void {
  describe('RdpTransportPolicy', (): void => {
    it('requires_business_channel_bytes_before_reporting_udp', 0, (): void => {
      const stats: RdpUdpStats = evidence();
      expect(rdpTransportSummary(stats)).assertEqual('TCP · UDP 已就绪，等待画面通道');
      stats.channelBytesReceived = 100;
      expect(rdpTransportSummary(stats)).assertEqual('UDP（画面）');
      stats.channelMask = 3;
      expect(rdpTransportSummary(stats)).assertEqual('UDP（画面、音频）');
      stats.channelMask = 8;
      expect(rdpTransportSummary(stats)).assertEqual('TCP（画面）+ UDP（静态通道）');
      stats.channelMigrations = 0;
      expect(rdpTransportSummary(stats)).assertEqual('TCP · UDP 已就绪，等待画面通道');
    });
    it('reports_silence_loss_recovery_and_pause_in_the_status_line', 0, (): void => {
      const stats: RdpUdpStats = evidence();
      stats.channelBytesReceived = 100;
      stats.silenceMs = RDP_UDP_SILENCE_WARN_MS;
      expect(rdpTransportSummary(stats)).assertEqual('UDP 无响应 · 正在检测');
      stats.silenceMs = 0;
      stats.failedAfterReady = true;
      expect(rdpTransportSummary(stats)).assertEqual('UDP 已中断 · 正在改用 TCP');
      const recovery: RdpTransportStatusContext = { tcpRecovery: true, breakerPausedUntil: 0, now: 1, connectedMs: 0 };
      expect(rdpTransportStatus(stats, recovery)).assertEqual('TCP（本次连接已停用 UDP）');
      const paused: RdpTransportStatusContext = { tcpRecovery: false, breakerPausedUntil: 5000, now: 1000, connectedMs: 0 };
      expect(rdpTransportStatus(undefined, paused).indexOf('TCP（UDP 已暂停，至 ') === 0).assertTrue();
    });
    it('monitor_reports_each_udp_moment_once', 0, (): void => {
      const monitor: RdpUdpMonitor = new RdpUdpMonitor(1000, 0);
      const stats: RdpUdpStats = evidence();
      stats.channelBytesReceived = 100;
      const first: RdpUdpMonitorEvent[] = monitor.step(stats, 2000);
      expect(first.length).assertEqual(4);
      expect(monitor.step(stats, 3000).length).assertEqual(0);
      stats.silenceMs = RDP_UDP_SILENCE_WARN_MS;
      const stall: RdpUdpMonitorEvent[] = monitor.step(stats, 4000);
      expect(stall.length).assertEqual(1);
      expect(stall[0].kind).assertEqual('stall_start');
    });
    it('a_changed_route_stores_tcp_unless_udp_was_picked_in_this_edit', 0, (): void => {
      expect(rdpTransportToPersist(true, 'auto', false)).assertEqual('tcp');
      expect(rdpTransportToPersist(true, 'auto', true)).assertEqual('auto');
      expect(rdpTransportToPersist(false, 'auto', false)).assertEqual('auto');
      expect(rdpTransportToPersist(true, 'tcp', true)).assertEqual('tcp');
    });
    it('only_a_connect_time_password_cannot_be_reused_by_a_session_reconnect', 0, (): void => {
      expect(rdpReconnectKeepsCredentials('connect_time')).assertFalse();
      expect(rdpReconnectKeepsCredentials('saved')).assertTrue();
      expect(rdpReconnectKeepsCredentials('')).assertTrue();
    });
    it('validates_fixed_diagnostic_fields_and_retry_circuit', 0, (): void => {
      const stats: RdpUdpStats = evidence();
      expect(rdpUdpStatsAreValid(stats)).assertTrue();
      stats.wireBytesSent = -1;
      expect(parseRdpUdpStats(stats) === null).assertTrue();
      const marker: string = '[E-RDP-UDP-TUNNEL-LOST]';
      expect(shouldRetryRdpUdpWithTcp(marker, false, true)).assertTrue();
      expect(shouldRetryRdpUdpWithTcp(marker, true, true)).assertFalse();
      expect(shouldRetryRdpUdpWithTcp(marker, false, false)).assertFalse();
    });
  });
}
