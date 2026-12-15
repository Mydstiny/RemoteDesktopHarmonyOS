import { RdpUdpStats } from '../types/rdpnapi';
import { RdpTransportPolicy } from './RdpTransportPreference';
import { t } from './i18n/I18nService';

export interface RdpUdpRecoveryLease {
  owner: string;
  accountGeneration: number;
  hostId: string;
  route: string;
  epoch: number;
  attempt: number;
  deadline: number;
}

/** Channel classes in RdpUdpStats.channelMask. */
export const RDP_UDP_CHANNEL_GRAPHICS: number = 1;
export const RDP_UDP_CHANNEL_AUDIO: number = 2;
export const RDP_UDP_CHANNEL_OTHER: number = 4;
export const RDP_UDP_CHANNEL_STATIC_BRIDGE: number = 8;
const RDP_UDP_CHANNEL_ALL: number = 15;

/** Silence from the server that is worth telling the user about. Keepalives are 4 s (RDPUDP2) and 5 s (v1) apart. */
export const RDP_UDP_SILENCE_WARN_MS: number = 6000;
/** How long after connecting a server that never asked for a tunnel is reported as not offering one. */
export const RDP_UDP_OFFER_WAIT_MS: number = 15000;

export interface RdpTransportStatusContext {
  /** This page recovered from a lost tunnel over TCP and no longer uses UDP. */
  tcpRecovery: boolean;
  /** Epoch ms the breaker pause lasts to, 0 when UDP is not paused. */
  breakerPausedUntil: number;
  now: number;
  /** Milliseconds since the session was connected. */
  connectedMs: number;
}

export function defaultRdpTransportStatusContext(): RdpTransportStatusContext {
  return { tcpRecovery: false, breakerPausedUntil: 0, now: 0, connectedMs: 0 };
}

function two(value: number): string {
  return value < 10 ? '0' + value.toString() : value.toString();
}

function pausedLabel(until: number): string {
  const date: Date = new Date(until);
  return two(date.getMonth() + 1) + '-' + two(date.getDate()) + ' ' + two(date.getHours()) + ':' +
    two(date.getMinutes());
}

/** The classes of the mask in words, without the graphics bit (it is named by the caller). */
function otherChannelWords(mask: number): string[] {
  const words: string[] = [];
  if ((mask & RDP_UDP_CHANNEL_AUDIO) !== 0) { words.push(t('rdp.rdptransportpolicy.461189', undefined, '音频')); }
  if ((mask & RDP_UDP_CHANNEL_OTHER) !== 0) { words.push(t('rdp.rdptransportpolicy.597c7b', undefined, '其他通道')); }
  if ((mask & RDP_UDP_CHANNEL_STATIC_BRIDGE) !== 0) { words.push(t('rdp.rdptransportpolicy.f5b56d', undefined, '静态通道')); }
  return words;
}

/**
 * Where the session's data goes, in one line. Only evidence counts: a ready tunnel is not usage, a channel that
 * moved to it but sent nothing is not usage. The server may also carry static channels (clipboard, drives) on a
 * dynamic channel, so the line names what actually moved instead of promising anything stays on TCP.
 */
export function rdpTransportStatus(stats: RdpUdpStats | undefined, context: RdpTransportStatusContext): string {
  if (context.tcpRecovery) { return t('rdp.rdptransportpolicy.dc5d9a', undefined, 'TCP（本次连接已停用 UDP）'); }
  if (context.breakerPausedUntil > context.now && context.breakerPausedUntil > 0) {
    return t('rdp.rdptransportpolicy.93bdd9', undefined, 'TCP（UDP 已暂停，至 ') + pausedLabel(context.breakerPausedUntil) + t('common.punct.close_paren', undefined, '）');
  }
  if (stats === undefined || !stats.policyRequested) { return 'TCP'; }
  if (stats.failedAfterReady) { return t('rdp.rdptransportpolicy.b91c39', undefined, 'UDP 已中断 · 正在改用 TCP'); }
  if (!stats.experimentalAllowed) { return t('rdp.rdptransportpolicy.ea2e77', undefined, 'TCP · 此版本已暂停 UDP'); }
  if (!stats.routeEligible) { return t('rdp.rdptransportpolicy.fadfea', undefined, 'TCP · 当前线路不支持 UDP'); }
  if (stats.fallbackReason === 4) { return t('rdp.rdptransportpolicy.334609', undefined, 'TCP · 当前安全方式不支持 UDP'); }
  if (stats.fallbackReason === 5) { return t('rdp.rdptransportpolicy.81bc29', undefined, 'TCP · 无法确定 UDP 地址'); }
  if (stats.tunnelState === 2 && stats.silenceMs >= RDP_UDP_SILENCE_WARN_MS) { return t('rdp.rdptransportpolicy.6b83f1', undefined, 'UDP 无响应 · 正在检测'); }
  if (stats.buildSupported && stats.serverOffered && stats.tunnelState === 2 && stats.channelMigrations > 0 &&
    stats.channelBytesSent + stats.channelBytesReceived > 0) {
    const others: string[] = otherChannelWords(stats.channelMask);
    if ((stats.channelMask & RDP_UDP_CHANNEL_GRAPHICS) !== 0) {
      return others.length === 0 ? t('rdp.rdptransportpolicy.655b71', undefined, 'UDP（画面）') : t('rdp.rdptransportpolicy.9efa3c', undefined, 'UDP（画面、') + others.join(t('common.punct.enum_sep', undefined, '、')) + t('common.punct.close_paren', undefined, '）');
    }
    return others.length === 0 ? t('rdp.rdptransportpolicy.592e22', undefined, 'TCP（画面）+ UDP（业务通道）') : t('rdp.rdptransportpolicy.e6a270', undefined, 'TCP（画面）+ UDP（') + others.join(t('common.punct.enum_sep', undefined, '、')) + t('common.punct.close_paren', undefined, '）');
  }
  if (stats.tunnelState === 2) { return t('rdp.rdptransportpolicy.c15983', undefined, 'TCP · UDP 已就绪，等待画面通道'); }
  if (stats.tunnelState === 1) { return t('rdp.rdptransportpolicy.00637f', undefined, 'TCP · 正在协商 UDP'); }
  if (stats.fallbackReason === 6) { return t('rdp.rdptransportpolicy.34c62d', undefined, 'TCP · UDP 不可达（可能被防火墙或 NAT 阻止）'); }
  if (!stats.serverOffered) {
    return context.connectedMs >= RDP_UDP_OFFER_WAIT_MS ? t('rdp.rdptransportpolicy.43f9a3', undefined, 'TCP · 服务器未提供 UDP') : t('rdp.rdptransportpolicy.00637f', undefined, 'TCP · 正在协商 UDP');
  }
  return 'TCP';
}

/** The status line for a running session from what the page knows (shared by the control center and the HUD). */
export function rdpTransportStatusFor(stats: RdpUdpStats | undefined, tcpRecovery: boolean,
  breakerPausedUntil: number, connectedAt: number): string {
  const now: number = Date.now();
  return rdpTransportStatus(stats, { tcpRecovery: tcpRecovery, breakerPausedUntil: breakerPausedUntil, now: now,
    connectedMs: connectedAt > 0 ? Math.max(0, now - connectedAt) : 0 });
}

export function rdpTransportSummary(stats: RdpUdpStats | undefined): string {
  return rdpTransportStatus(stats, defaultRdpTransportStatusContext());
}

export const RDP_UDP_TUNNEL_LOST_MARKER: string = '[E-RDP-UDP-TUNNEL-LOST]';

export function rdpUdpTunnelLost(message: string): boolean {
  return message.indexOf(RDP_UDP_TUNNEL_LOST_MARKER) >= 0;
}

/**
 * Added next to the lost marker when the tunnel ended the connection before it was ready (a failed setup). A tunnel
 * that was ready and then ended the connection carries the lost marker alone.
 */
export const RDP_UDP_TUNNEL_SETUP_MARKER: string = '[E-RDP-UDP-TUNNEL-SETUP]';

export function rdpUdpTunnelLostWhileSettingUp(message: string): boolean {
  return rdpUdpTunnelLost(message) && message.indexOf(RDP_UDP_TUNNEL_SETUP_MARKER) >= 0;
}

/**
 * What the circuit breaker counts for a tunnel that ended a connection. Only a tunnel that was ready and then lost
 * is a ready_lost; one that never got ready is a failed setup (U2).
 */
export function rdpUdpTunnelLostBreakerEvent(message: string): 'ready_lost' | 'setup_failed' {
  return rdpUdpTunnelLostWhileSettingUp(message) ? 'setup_failed' : 'ready_lost';
}

/** New native session only; no credential is carried from an ended connection. */
export function shouldRetryRdpUdpWithTcp(message: string, alreadyRetried: boolean,
  savedCredentials: boolean): boolean {
  return !alreadyRetried && savedCredentials && rdpUdpTunnelLost(message);
}

/**
 * What to do when the UDP tunnel ended a connection, in the connect phase or in the session: reconnect over TCP by
 * itself (a stored password, first loss on this page), show the error screen with 「用 TCP 重新连接」 (a password
 * that is not stored, or the retry was used), or nothing (another failure).
 */
export type RdpUdpLossAction = 'retry' | 'dialog' | 'none';

export function rdpUdpLossAction(message: string, alreadyRetried: boolean, savedCredentials: boolean): RdpUdpLossAction {
  if (!rdpUdpTunnelLost(message)) { return 'none'; }
  return shouldRetryRdpUdpWithTcp(message, alreadyRetried, savedCredentials) ? 'retry' : 'dialog';
}

/**
 * Whether a reconnect inside the running session can use the host's credentials again. A host whose password is
 * entered at connect time ('connect_time') keeps it only in a one-time handoff that the first connect consumed, so a
 * reconnect that tears the session down first has nothing to connect with.
 */
export function rdpReconnectKeepsCredentials(credentialStorageMode: string): boolean {
  return credentialStorageMode !== 'connect_time';
}

/**
 * The transport choice to save when the host was edited. A changed route (address, port, gateway) starts over at TCP:
 * the editor still holds the old route's choice, and the picker says so. Only a UDP the user picked in this very edit
 * is kept for the new route.
 */
export function rdpTransportToPersist(routeChanged: boolean, editorChoice: RdpTransportPolicy,
  pickedUdpThisEdit: boolean): RdpTransportPolicy {
  if (routeChanged && !pickedUdpThisEdit) { return 'tcp'; }
  return editorChoice;
}

/**
 * The transport policy a connection asks native for. UDP needs the user's choice for this host, a build that
 * allows it, no running breaker pause, no pending 「TCP once」 mark and no TCP recovery in this page. Native still
 * decides route and security eligibility (and repeats the build rule).
 */
export function rdpTransportForConnect(stored: RdpTransportPolicy, buildAllowed: boolean, breakerPausedUntil: number,
  now: number, tcpOnce: boolean, tcpRecovery: boolean): RdpTransportPolicy {
  if (stored !== 'auto' || !buildAllowed || tcpOnce || tcpRecovery) { return 'tcp'; }
  return breakerPausedUntil > now ? 'tcp' : 'auto';
}

export function rdpUdpStatsAreValid(stats: RdpUdpStats): boolean {
  if (stats === null || typeof stats !== 'object') { return false; }
  const flags: boolean[] = [stats.buildSupported, stats.experimentalAllowed, stats.policyRequested, stats.routeEligible, stats.serverOffered, stats.failedAfterReady];
  const values: number[] = [stats.tunnelState, stats.fallbackReason, stats.udpVersion, stats.channelMigrations, stats.wireBytesSent, stats.wireBytesReceived, stats.channelBytesSent, stats.channelBytesReceived, stats.channelMask, stats.silenceMs];
  return flags.every((value: boolean): boolean => typeof value === 'boolean') &&
    values.every((value: number): boolean => Number.isSafeInteger(value) && value >= 0) &&
    stats.tunnelState <= 2 && stats.fallbackReason <= 7 && stats.channelMask <= RDP_UDP_CHANNEL_ALL;
}

export function copyRdpUdpStats(stats: RdpUdpStats): RdpUdpStats {
  return {
    buildSupported: stats.buildSupported,
    experimentalAllowed: stats.experimentalAllowed,
    policyRequested: stats.policyRequested,
    routeEligible: stats.routeEligible,
    serverOffered: stats.serverOffered,
    failedAfterReady: stats.failedAfterReady,
    tunnelState: stats.tunnelState,
    fallbackReason: stats.fallbackReason,
    udpVersion: stats.udpVersion,
    channelMigrations: stats.channelMigrations,
    wireBytesSent: stats.wireBytesSent,
    wireBytesReceived: stats.wireBytesReceived,
    channelBytesSent: stats.channelBytesSent,
    channelBytesReceived: stats.channelBytesReceived,
    channelMask: stats.channelMask,
    silenceMs: stats.silenceMs
  };
}

export function parseRdpUdpStats(value: Object): RdpUdpStats | null {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) { return null; }
  const fields: string[] = ['buildSupported', 'experimentalAllowed', 'policyRequested', 'routeEligible', 'serverOffered', 'failedAfterReady', 'tunnelState', 'fallbackReason', 'udpVersion', 'channelMigrations', 'wireBytesSent', 'wireBytesReceived', 'channelBytesSent', 'channelBytesReceived', 'channelMask', 'silenceMs'];
  const keys: string[] = Object.keys(value);
  const stats: RdpUdpStats = value as RdpUdpStats;
  return keys.length === fields.length && keys.every((key: string): boolean => fields.indexOf(key) >= 0) &&
    rdpUdpStatsAreValid(stats) ? copyRdpUdpStats(stats) : null;
}
