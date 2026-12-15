import { RemoteHost, normalizeRdpEndpointMode } from '../model/RemoteHost';
import { t } from './i18n/I18nService';

/**
 * Whether a route may use reliable UDP at all, answered before any connection. It must stay the same table as the
 * native Rdp::ResolveUdpPolicy (direct endpoint, no Gateway, no legacy TLS, no standard RDP security);
 * scripts/tests/rdp_udp_route_table.txt pins both sides to the same rows. Native still decides at connect time, this
 * only lets the host editor grey the choice out with the right words.
 */
export interface RdpUdpRouteVerdict {
  eligible: boolean;
  /** 0 eligible, 3 the route (Gateway, bastion or transparent forwarding), 4 legacy TLS or standard RDP security. */
  reason: number;
}

export function rdpUdpRouteVerdict(endpointMode: string, gatewayHost: string, legacyTls: boolean,
  standardSecurity: boolean): RdpUdpRouteVerdict {
  if (normalizeRdpEndpointMode(endpointMode, gatewayHost) !== 'direct_rdp' || gatewayHost.trim() !== '') {
    return { eligible: false, reason: 3 };
  }
  if (legacyTls || standardSecurity) { return { eligible: false, reason: 4 }; }
  return { eligible: true, reason: 0 };
}

/**
 * The route of a saved or new host. Legacy TLS and standard RDP security are per-connection decisions the user makes
 * at the certificate or failure screens, so the editor cannot know them; they default to off here.
 */
export function rdpUdpRouteEligibility(host: RemoteHost, legacyTls: boolean = false,
  standardSecurity: boolean = false): RdpUdpRouteVerdict {
  return rdpUdpRouteVerdict(host.rdpEndpointMode, host.gatewayHost, legacyTls, standardSecurity);
}

/** Why a route cannot use UDP, for the greyed-out choice. */
export function rdpUdpRouteNote(verdict: RdpUdpRouteVerdict): string {
  if (verdict.eligible) { return ''; }
  return verdict.reason === 4 ? t('rdp.rdpudproutepolicy.007416', undefined, '此连接方式（旧版 TLS 或旧版 RDP 安全层）只能使用 TCP。') : t('rdp.rdpudproutepolicy.5173f2', undefined, '此线路只能使用 TCP。');
}
