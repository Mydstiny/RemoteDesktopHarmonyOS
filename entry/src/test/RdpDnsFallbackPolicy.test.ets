import { describe, it, expect } from '@ohos/hypium';
import {
  normalizeRdpDnsCandidate,
  rdpDnsFallbackCandidates,
  rdpDnsFallbackEligible,
  rdpDnsFallbackShouldEnumerate,
  rdpDnsFallbackProbeCanReuseTransport,
  rdpDnsFallbackNeedsResolution,
  rdpErrorIsDnsFailure,
  rdpGatewayDnsFallbackEligible,
  rdpGatewayDnsFallbackRetryableProbeError,
  rdpLiveDnsFallbackEligible,
  rdpLiveDnsFallbackShouldAdvanceCandidate,
  rdpLocalNameEligible,
  rdpReconnectTransportHostPolicy,
  rdpSearchDomainNames,
  shouldResetRdpLiveDnsFallbackOnReconnect
} from '../main/ets/services/RdpDnsFallbackPolicy';

export default function rdpDnsFallbackPolicyTest() {
  describe('RdpDnsFallbackPolicy', (): void => {
    it('keeps_only_numeric_runtime_candidates', 0, (): void => {
      expect(normalizeRdpDnsCandidate('192.0.2.10')).assertEqual('192.0.2.10');
      expect(normalizeRdpDnsCandidate('[2001:db8::10]')).assertEqual('2001:db8::10');
      expect(normalizeRdpDnsCandidate('rdp.example.test')).assertEqual('');
    });

    it('deduplicates_and_bounds_candidates', 0, (): void => {
      expect(rdpDnsFallbackCandidates([
        '192.0.2.10', '192.0.2.10', 'rdp.example.test',
        '2001:db8::10', '192.0.2.11'
      ], 2)).assertDeepEquals(['192.0.2.10', '2001:db8::10']);
    });

    it('allows_fallback_only_for_hostname_direct_routes', 0, (): void => {
      expect(rdpDnsFallbackEligible('rdp.example.test', -11, 'direct_rdp')).assertTrue();
      expect(rdpDnsFallbackEligible('rdp.example.test', -11, 'transparent_tcp_rdp')).assertTrue();
      expect(rdpDnsFallbackEligible('192.0.2.10', -11, 'direct_rdp')).assertFalse();
      expect(rdpDnsFallbackEligible('rdp.example.test', -12, 'direct_rdp')).assertFalse();
      expect(rdpDnsFallbackEligible('rdp.example.test', -11, 'microsoft_rd_gateway')).assertFalse();
    });

    it('enumerates_hostname_routes_even_when_native_probe_did_not_fail_dns', 0, (): void => {
      expect(rdpDnsFallbackShouldEnumerate('rdp.example.test', 'direct_rdp')).assertTrue();
      expect(rdpDnsFallbackShouldEnumerate('rdp.example.test', 'transparent_tcp_rdp')).assertTrue();
      expect(rdpDnsFallbackShouldEnumerate('192.0.2.10', 'direct_rdp')).assertFalse();
      expect(rdpDnsFallbackShouldEnumerate('rdp.example.test', 'microsoft_rd_gateway')).assertFalse();
    });

    it('reuses_a_candidate_only_after_tcp_reached_the_service', 0, (): void => {
      expect(rdpDnsFallbackProbeCanReuseTransport(-18)).assertTrue();
      expect(rdpDnsFallbackProbeCanReuseTransport(-25)).assertTrue();
      expect(rdpDnsFallbackProbeCanReuseTransport(-11)).assertFalse();
      expect(rdpDnsFallbackProbeCanReuseTransport(-12)).assertFalse();
      expect(rdpDnsFallbackProbeCanReuseTransport(-39)).assertFalse();
    });

    it('asks_the_local_network_only_for_computer_names_and_dot_local', 0, (): void => {
      expect(rdpLocalNameEligible('DESKTOP-1A2B3C')).assertTrue();
      expect(rdpLocalNameEligible('office-pc.')).assertTrue();
      expect(rdpLocalNameEligible('Office-PC.local')).assertTrue();
      expect(rdpLocalNameEligible('rdp.example.test')).assertFalse();
      expect(rdpLocalNameEligible('192.168.1.2')).assertFalse();
      expect(rdpLocalNameEligible('12345')).assertFalse();
      expect(rdpLocalNameEligible('-bad')).assertFalse();
      expect(rdpLocalNameEligible('has space')).assertFalse();
    });

    it('applies_network_search_suffixes_to_computer_names', 0, (): void => {
      expect(rdpSearchDomainNames('office-pc', 'lan corp.example.com,lan; .home.')).assertDeepEquals(
        ['office-pc.lan', 'office-pc.corp.example.com', 'office-pc.home']);
      expect(rdpSearchDomainNames('pc.example.com', 'lan')).assertDeepEquals([]);
      expect(rdpSearchDomainNames('pc', '')).assertDeepEquals([]);
      expect(rdpSearchDomainNames('pc', 'a b c d')).assertDeepEquals(['pc.a', 'pc.b', 'pc.c']);
      expect(rdpSearchDomainNames('pc', 'bad/suffix')).assertDeepEquals([]);
    });

    it('resolves_again_only_when_the_name_or_its_addresses_failed', 0, (): void => {
      expect(rdpDnsFallbackNeedsResolution(-11)).assertTrue();
      expect(rdpDnsFallbackNeedsResolution(-12)).assertTrue();
      expect(rdpDnsFallbackNeedsResolution(-22)).assertFalse();
      expect(rdpDnsFallbackNeedsResolution(0)).assertFalse();
    });

    it('detects_freerdp_live_dns_failures_and_guards_live_fallback', 0, (): void => {
      const msg20005: string = 'FreeRDP 连接错误: ERRCONNECT_DNS_NAME_NOT_FOUND [E-CONN-0x00020005]';
      const msg20004: string = 'FreeRDP 连接错误: ERRCONNECT_DNS_ERROR [E-CONN-0x00020004]';
      expect(rdpErrorIsDnsFailure(msg20005)).assertTrue();
      expect(rdpErrorIsDnsFailure(msg20004)).assertTrue();
      expect(rdpErrorIsDnsFailure('0x20005')).assertTrue();
      expect(rdpErrorIsDnsFailure('[E-RDP-TARGET-CERT]')).assertFalse();

      expect(rdpLiveDnsFallbackEligible('home.example.test', 'direct_rdp', false, msg20005)).assertTrue();
      expect(rdpLiveDnsFallbackEligible('home.example.test', 'direct_rdp', true, msg20005)).assertFalse();
      expect(rdpLiveDnsFallbackEligible('192.0.2.10', 'direct_rdp', false, msg20005)).assertFalse();
      expect(rdpLiveDnsFallbackEligible('home.example.test', 'microsoft_rd_gateway', false, msg20005)).assertFalse();
      expect(rdpLiveDnsFallbackEligible('home.example.test', 'direct_rdp', false, '[E-RDP-TARGET-CERT]')).assertFalse();

      expect(rdpGatewayDnsFallbackEligible('gw.example.test', 'microsoft_rd_gateway', 'E-RDP-GATEWAY-DNS')).assertTrue();
      expect(rdpGatewayDnsFallbackEligible('gw.example.test', 'microsoft_rd_gateway', msg20005)).assertTrue();
      expect(rdpGatewayDnsFallbackEligible('192.0.2.10', 'microsoft_rd_gateway', 'E-RDP-GATEWAY-DNS')).assertFalse();
      expect(rdpGatewayDnsFallbackEligible('gw.example.test', 'direct_rdp', 'E-RDP-GATEWAY-DNS')).assertFalse();
    });

    it('retains_transport_host_on_same_network_retry_and_re_resolves_on_auto_reconnect', 0, (): void => {
      expect(rdpReconnectTransportHostPolicy('rdp-udp-tcp-retry')).assertEqual('retain_same_network');
      expect(rdpReconnectTransportHostPolicy('rdp-graphics-mode-reconnect')).assertEqual('retain_same_network');
      expect(rdpReconnectTransportHostPolicy('rdp-auto-reconnect')).assertEqual('re_resolve');
      expect(rdpReconnectTransportHostPolicy('connect-failed')).assertEqual('re_resolve');
      expect(shouldResetRdpLiveDnsFallbackOnReconnect('rdp-live-dns-fallback-retry')).assertFalse();
      expect(shouldResetRdpLiveDnsFallbackOnReconnect('rdp-udp-tcp-retry')).assertFalse();
      expect(shouldResetRdpLiveDnsFallbackOnReconnect('rdp-auto-reconnect')).assertTrue();
      expect(shouldResetRdpLiveDnsFallbackOnReconnect('rdp-user-retry')).assertTrue();
    });

    it('advances_live_dns_candidates_only_on_transport_dns_or_timeout_failures', 0, (): void => {
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-CONN-0x00020006]', 1, false)).assertTrue();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-CONN-0x00020005]', 2, false)).assertTrue();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-RDP-TIMEOUT]', 9, false)).assertTrue();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-RDP-TRANSPORT-LOST]', 15, false)).assertTrue();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-RDP-TARGET-CERT]', 6, false)).assertFalse();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-RDP-ERRINFO-0x00000005]', 8, false)).assertFalse();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-CONN-0x00020009]', 4, false)).assertFalse();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-RDP-GATEWAY-TCP]', 7, true)).assertTrue();
      expect(rdpLiveDnsFallbackShouldAdvanceCandidate('[E-RDP-GATEWAY-CERT]', 6, true)).assertFalse();
      expect(rdpGatewayDnsFallbackRetryableProbeError('E-RDP-GATEWAY-DNS')).assertTrue();
      expect(rdpGatewayDnsFallbackRetryableProbeError('E-RDP-GATEWAY-TCP')).assertTrue();
      expect(rdpGatewayDnsFallbackRetryableProbeError('E-RDP-GATEWAY-CERT')).assertFalse();
    });
  });
}
