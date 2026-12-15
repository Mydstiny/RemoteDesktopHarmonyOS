import { DiagnosticModuleId, DiagnosticOutcome } from './DiagnosticCapturePolicy';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import { ConnectionJournal } from './ConnectionJournal';
import { RDP_SECURITY_CHECK_NOTHING_TO_OFFER, RDP_SECURITY_CHECK_STANDARD_SECURITY } from './RdpCertificatePreflightPolicy';
import { RdpUdpMonitorEvent, rdpUdpBytesBucket } from './RdpUdpMonitorPolicy';

/**
 * Remote-session diagnostic events that carry no text: an RDP failure is reduced to a closed category and the
 * native numeric code (FreeRDP connect error or server ErrorInfo), never the message itself.
 */

/** rdp_failure count: what kind of failure it was. */
export const RDP_FAILURE_UNCLASSIFIED: number = 0;
export const RDP_FAILURE_TRANSPORT: number = 1;
export const RDP_FAILURE_DNS: number = 2;
export const RDP_FAILURE_TLS: number = 3;
export const RDP_FAILURE_CREDENTIALS: number = 4;
export const RDP_FAILURE_ACCOUNT: number = 5;
export const RDP_FAILURE_CERTIFICATE: number = 6;
export const RDP_FAILURE_GATEWAY: number = 7;
export const RDP_FAILURE_SERVER_DISCONNECT: number = 8;
export const RDP_FAILURE_TIMEOUT: number = 9;
export const RDP_FAILURE_CANCELLED: number = 10;
export const RDP_FAILURE_NEGOTIATION: number = 11;
export const RDP_FAILURE_PERMISSION: number = 12;
export const RDP_FAILURE_PASSWORD_EXPIRED: number = 13;
/** The app's own session bookkeeping refused the attempt (E-SESSION-*, stale attempt or scope). */
export const RDP_FAILURE_SESSION_CONFLICT: number = 14;
/** An established connection ended without server ErrorInfo (close, reset, keepalive timeout). */
export const RDP_FAILURE_CONNECTION_LOST: number = 15;

/** rdp_failure generation: where it happened. */
export const RDP_FAILURE_WHILE_CONNECTING: number = 1;
export const RDP_FAILURE_IN_SESSION: number = 2;

/**
 * Closed numeric code for the RDP identity format (0..4) in diagnostics:
 * 0 = unrecorded/unknown, 1 = MicrosoftAccount\email (0), 2 = MicrosoftAccount domain (1),
 * 3 = bare email (2), 4 = .\AzureAD\email (3), 5 = AzureAD domain (4).
 */
export function rdpAuthIdentityDiagnosticCode(mode: number | undefined): number {
  if (mode === undefined || !Number.isInteger(mode) || mode < 0 || mode > 4) {
    return 0;
  }
  return mode + 1;
}

/**
 * Non-sensitive RDP auth/security mode bitmask for rdp_connection_request.bytes:
 * 1 password, 2 blank_password, 4 restricted_admin, 8 tls_without_nla,
 * 16 legacy_tls, 32 standard_security_once.
 */
export function rdpConnectionRequestAuthFlags(
  rdpAuthMode: string | undefined,
  tlsWithoutNla: boolean | undefined,
  allowLegacyTls: boolean | undefined,
  allowStandardSecurityOnce: boolean | undefined
): number {
  let flags: number = rdpAuthMode === 'blank_password' ? 2 :
    (rdpAuthMode === 'restricted_admin' ? 4 : 1);
  if (tlsWithoutNla === true) { flags += 8; }
  if (allowLegacyTls === true) { flags += 16; }
  if (allowStandardSecurityOnce === true) { flags += 32; }
  return flags;
}

function bracketedHex(message: string, marker: string): number {
  const match: RegExpMatchArray | null = message.match(new RegExp('\\[' + marker + '0x([0-9a-fA-F]{1,8})\\]'));
  if (match === null || match.length < 2) { return 0; }
  const value: number = parseInt(match[1], 16);
  return Number.isSafeInteger(value) ? value : 0;
}

/**
 * Why the live certificate callback rejected the connection, "[RDP-CRT mask=0x45]", as the mask (0 without
 * such evidence). Bits: 1 fingerprint/pin, 2 host name, 4 root, 8 validity failed; 0x10 raw host mismatch,
 * 0x20 pin saved, 0x40 live-only check (preflight skipped), 0x80 no PEM, 0x100 host mismatch allowed,
 * 0x200 untrusted root allowed, 0x400 continue-once active.
 */
export function rdpCertificateRejectMask(message: string): number {
  const match: RegExpMatchArray | null = message.match(new RegExp('\\[RDP-CRT mask=0x([0-9a-fA-F]{1,8})\\]'));
  if (match === null || match.length < 2) { return 0; }
  const value: number = parseInt(match[1], 16);
  return Number.isSafeInteger(value) ? value : 0;
}

/**
 * What to tell the user after the live certificate check rejected a connection, from the reject mask
 * (empty without evidence). The first sentence is the likely reason, the second the way out.
 */
export function rdpCertificateRejectHint(message: string): string {
  const mask: number = rdpCertificateRejectMask(message);
  if (mask === 0) { return ''; }
  const reasons: string[] = [];
  if ((mask & 0x1) !== 0) { reasons.push('证书与已保存的信任不一致（主机可能换了证书）'); }
  if ((mask & 0x2) !== 0) { reasons.push('证书里的主机名与连接地址不符（用 IP 或 VPN 地址连接时很常见）'); }
  if ((mask & 0x4) !== 0) { reasons.push('证书是自签的或根证书不受信任'); }
  if ((mask & 0x8) !== 0) { reasons.push('证书已过期或尚未生效'); }
  const reasonText: string = reasons.length > 0 ? reasons.join('；') : '证书校验未通过';
  const way: string = (mask & 0x40) !== 0 ?
    '本次跳过了连接前预检，没有机会确认证书。请返回主机列表重新连接，在证书确认窗口选择“继续一次”或“信任并保存”。' :
    '请在证书确认窗口选择“继续一次”或“信任并保存”；若确认窗口未出现，请先清除这台主机已保存的证书信任后重试。';
  return '原因：' + reasonText + '。' + way;
}

/** FreeRDP connect error (ERRCONNECT_*) → category. */
function categoryForConnectCode(code: number): number {
  switch (code) {
    case 0x20004: case 0x20005: return RDP_FAILURE_DNS;
    case 0x20002: case 0x20006: case 0x20007: case 0x2000D: return RDP_FAILURE_TRANSPORT;
    case 0x20008: return RDP_FAILURE_TLS;
    case 0x20009: case 0x20011: case 0x20014: case 0x20015: case 0x2001B: return RDP_FAILURE_CREDENTIALS;
    case 0x2000A: case 0x20016: case 0x2001A: return RDP_FAILURE_PERMISSION;
    case 0x2000E: case 0x2000F: case 0x20013: return RDP_FAILURE_PASSWORD_EXPIRED;
    case 0x20010: case 0x20012: case 0x20017: case 0x20018: case 0x20019: return RDP_FAILURE_ACCOUNT;
    case 0x2000B: return RDP_FAILURE_CANCELLED;
    case 0x2000C: case 0x2001E: case 0x2001F: return RDP_FAILURE_NEGOTIATION;
    default: return RDP_FAILURE_UNCLASSIFIED;
  }
}

/** The category and numeric code of an RDP failure message (the message is read here and dropped). */
export function rdpFailureClassification(message: string): number[] {
  const connectCode: number = bracketedHex(message, 'E-CONN-');
  if (connectCode > 0) {
    const category: number = categoryForConnectCode(connectCode);
    return [category === RDP_FAILURE_UNCLASSIFIED ? RDP_FAILURE_TRANSPORT : category, connectCode];
  }
  const errorInfo: number = bracketedHex(message, 'E-RDP-ERRINFO-');
  if (errorInfo > 0) { return [RDP_FAILURE_SERVER_DISCONNECT, errorInfo]; }
  const text: string = message.toUpperCase();
  // Internal markers come before the wording rules: their Chinese text mentions 拒绝 or 凭据 and
  // was reported as 网络或端口不通 or 用户名或密码错误, which sent users looking in the wrong place.
  if (text.indexOf('[E-SESSION-') >= 0 || text.indexOf('[E-RDP-ATTEMPT-STALE]') >= 0 ||
    text.indexOf('[E-RDP-SCOPE-STALE]') >= 0) { return [RDP_FAILURE_SESSION_CONFLICT, 0]; }
  if (text.indexOf('[E-RDP-TRANSPORT-LOST]') >= 0 || text.indexOf('[E-RDP-SESSION-CLOSED]') >= 0) {
    return [RDP_FAILURE_CONNECTION_LOST, 0];
  }
  if (text.indexOf('E-RDP-TIMEOUT') >= 0 || text.indexOf('TIMED OUT') >= 0 || text.indexOf('TIMEOUT') >= 0 ||
    message.indexOf('超时') >= 0) { return [RDP_FAILURE_TIMEOUT, 0]; }
  if (text.indexOf('CERT') >= 0 || message.indexOf('证书') >= 0) {
    return [RDP_FAILURE_CERTIFICATE, rdpCertificateRejectMask(message)];
  }
  if (text.indexOf('GATEWAY') >= 0 || message.indexOf('网关') >= 0) { return [RDP_FAILURE_GATEWAY, 0]; }
  if (text.indexOf('E-RDP-AUTH') >= 0 || text.indexOf('CREDENTIAL') >= 0 || text.indexOf('AUTHENTICATION FAILED') >= 0 ||
    message.indexOf('凭据') >= 0) {
    return [RDP_FAILURE_CREDENTIALS, 0];
  }
  if (text.indexOf('CANCEL') >= 0 || message.indexOf('取消') >= 0) { return [RDP_FAILURE_CANCELLED, 0]; }
  if (text.indexOf('E-CONNECT-2]') >= 0 || text.indexOf('REFUSED') >= 0 || message.indexOf('拒绝') >= 0) {
    return [RDP_FAILURE_TRANSPORT, 0];
  }
  return [RDP_FAILURE_UNCLASSIFIED, 0];
}

/** An RDP connection failed (while connecting) or ended with an error (in the session). */
/** rdp_failure categories in words, for 连接记录. */
const RDP_FAILURE_WORDS: string[] = ['连接失败', '网络或端口不通', '域名解析失败', 'TLS 握手失败', '用户名或密码错误', '账号被禁用或受限',
  '证书问题', '网关失败', '服务器断开', '连接超时', '已取消', '安全协商失败', '没有远程登录权限', '密码已过期',
  '会话状态冲突，请关闭后重试', '连接中断'];

export function recordRdpFailure(message: string, stage: number, elapsedMs: number,
  authIdentityMode?: number): void {
  const classified: number[] = rdpFailureClassification(message);
  if (classified[0] !== RDP_FAILURE_CANCELLED) {
    ConnectionJournal.failed('rdp', (stage === RDP_FAILURE_IN_SESSION ? '会话中断：' : '') +
      (RDP_FAILURE_WORDS[classified[0]] ?? '连接失败'));
  }
  const identityCode: number = rdpAuthIdentityDiagnosticCode(authIdentityMode);
  recordDiagnosticEvent('connection.rdp', 'rdp_failure', 'failed', 0, stage, classified[1],
    Math.max(0, Math.round(elapsedMs)), classified[0], identityCode);
  recordRdpSecurityLayerEvidence(message);
  const tls: number[] | null = rdpTlsHandshakeEvidence(message);
  if (tls !== null) {
    recordDiagnosticEvent('connection.rdp', 'rdp_tls_failure', 'failed', 0, RDP_TLS_FAILURE_CONNECT,
      tls[0], 0, Math.max(0, tls[1] + 1), Math.max(0, tls[2]));
  }
  const licensing: number[] | null = rdpLicensingEvidence(message);
  if (licensing !== null) {
    recordDiagnosticEvent('connection.rdp', 'rdp_licensing', 'failed', 0, 0, licensing[0], 0, licensing[1]);
  }
}

/** rdp_security_layer generation bits. */
export const RDP_SECURITY_LAYER_ALLOWED: number = 1;
export const RDP_SECURITY_LAYER_REACHED: number = 2;
export const RDP_SECURITY_LAYER_CHECK: number = 8;

/**
 * The native security-layer evidence of a failed connection,
 * "[RDP-SEC proto=0x0 allowed=1 layer=1 level=4 method=0x10]", as numbers:
 * code the selected protocol, generation 1 Standard RDP Security allowed +
 * 2 reached, count the server encryption level, bytes the encryption method.
 * Null when the message carries no such evidence.
 */
export function rdpSecurityLayerEvidence(message: string): number[] | null {
  const match: RegExpMatchArray | null = message.match(new RegExp(
    '\\[RDP-SEC proto=0x([0-9a-fA-F]{1,8}) allowed=([01]) layer=([01]) level=([0-9]{1,10}) method=0x([0-9a-fA-F]{1,8})\\]'));
  if (match === null || match.length < 6) { return null; }
  const values: number[] = [parseInt(match[1], 16), parseInt(match[4], 10), parseInt(match[5], 16)];
  if (values.some((value: number): boolean => !Number.isSafeInteger(value))) { return null; }
  const flags: number = (match[2] === '1' ? RDP_SECURITY_LAYER_ALLOWED : 0) +
    (match[3] === '1' ? RDP_SECURITY_LAYER_REACHED : 0);
  return [values[0], flags, values[1], values[2]];
}

/** The failure message without its security-layer and TLS evidence, for showing to the user. */
export function withoutRdpSecurityLayerEvidence(message: string): string {
  return message.replace(new RegExp('\\s*\\[RDP-(SEC|TLS|LIC|CRT) [^\\]]*\\]', 'g'), '');
}

/**
 * What FreeRDP accepted in the licensing phase without the licensing flag (patch 0007),
 * "[RDP-LIC anomaly=1 type=1]", as [anomaly bits, PDU type]; null without such evidence.
 * Bits: 1 Demand Active instead of licensing, 2 licensing PDU without SEC_LICENSE_PKT,
 * 4 another PDU handled out of sequence, 8 unrecognised (the connection failed there).
 */
export function rdpLicensingEvidence(message: string): number[] | null {
  const match: RegExpMatchArray | null = message.match(new RegExp('\\[RDP-LIC anomaly=([0-9]{1,3}) type=([0-9]{1,5})\\]'));
  if (match === null || match.length < 3) { return null; }
  const values: number[] = [parseInt(match[1], 10), parseInt(match[2], 10)];
  return values.some((value: number): boolean => !Number.isSafeInteger(value)) ? null : values;
}

/** rdp_tls_failure generation: where the TLS handshake failed. */
export const RDP_TLS_FAILURE_CONNECT: number = 1;
export const RDP_TLS_FAILURE_PROBE: number = 2;
export const RDP_TLS_FAILURE_PROBE_LEGACY: number = 3;

/**
 * The real connection's TLS handshake failure, "[RDP-TLS reason=1040 alert=40 errno=0]", as
 * [reason, alert, errno]; null without such evidence.
 */
export function rdpTlsHandshakeEvidence(message: string): number[] | null {
  const match: RegExpMatchArray | null = message.match(new RegExp(
    '\\[RDP-TLS reason=(-?[0-9]{1,10}) alert=(-?[0-9]{1,4}) errno=(-?[0-9]{1,6})\\]'));
  if (match === null || match.length < 4) { return null; }
  const values: number[] = [parseInt(match[1], 10), parseInt(match[2], 10), parseInt(match[3], 10)];
  return values.some((value: number): boolean => !Number.isSafeInteger(value)) ? null : values;
}

/** The TLS facts a probe returns (a subset of RdpCertificateInfo). */
export interface RdpTlsProbeFacts {
  errorCode: number;
  tlsFailureReason?: number;
  tlsFailureAlert?: number;
  tlsEvidenceFlags?: number;
  tlsLegacyFailureReason?: number;
  tlsLegacyFailureAlert?: number;
}

/**
 * A probe's TLS evidence: the default handshake's failure (when it failed or legacy TLS was
 * needed) and, when it ran and failed too, the legacy retry's. Numbers only.
 */
export function recordRdpTlsProbeEvidence(facts: RdpTlsProbeFacts): void {
  const flags: number = facts.tlsEvidenceFlags ?? 0;
  if (facts.errorCode !== -22 && flags === 0) { return; }
  // count is the alert + 1 (0 = no alert): diagnostics keep counts non-negative.
  recordDiagnosticEvent('connection.rdp', 'rdp_tls_failure', 'failed', 0, RDP_TLS_FAILURE_PROBE,
    facts.tlsFailureReason ?? 0, 0, Math.max(0, (facts.tlsFailureAlert ?? -1) + 1), flags);
  if ((flags & 4) !== 0 && (flags & 8) === 0) {
    recordDiagnosticEvent('connection.rdp', 'rdp_tls_failure', 'failed', 0, RDP_TLS_FAILURE_PROBE_LEGACY,
      facts.tlsLegacyFailureReason ?? 0, 0, Math.max(0, (facts.tlsLegacyFailureAlert ?? -1) + 1), flags);
  }
}

function recordRdpSecurityLayerEvidence(message: string): void {
  const evidence: number[] | null = rdpSecurityLayerEvidence(message);
  if (evidence === null) { return; }
  recordDiagnosticEvent('connection.rdp', 'rdp_security_layer', 'failed', 0, evidence[1], evidence[0], 0,
    evidence[2], evidence[3]);
}

/**
 * After a normal connection failed, the credential-free check of the host's
 * security layer: succeeded when it only speaks Standard RDP Security (the
 * downgrade choice is then offered), skipped when it does not.
 */
export function recordRdpStandardSecurityCheck(required: boolean): void {
  recordRdpSecurityCheckVerdict(required ? RDP_SECURITY_CHECK_STANDARD_SECURITY : RDP_SECURITY_CHECK_NOTHING_TO_OFFER);
}

/**
 * The check's verdict: succeeded when it found something to offer or explain (old security layer,
 * legacy TLS, ciphers this client lacks, a pinned host refusing TLS), skipped when it did not.
 */
export function recordRdpSecurityCheckVerdict(verdict: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_security_layer',
    verdict === RDP_SECURITY_CHECK_NOTHING_TO_OFFER ? 'skipped' : 'succeeded', 0, RDP_SECURITY_LAYER_CHECK, verdict);
}

/** rdp_certificate code: what the user did with the certificate sheet. */
export const RDP_CERTIFICATE_CONTINUE_ONCE: number = 1;
export const RDP_CERTIFICATE_TRUST: number = 2;
export const RDP_CERTIFICATE_CANCEL: number = 3;
export const RDP_CERTIFICATE_BYPASS: number = 4;

export function recordRdpCertificateDecision(decision: number): void {
  const outcome: DiagnosticOutcome = decision === RDP_CERTIFICATE_CANCEL ? 'cancelled' :
    decision === RDP_CERTIFICATE_BYPASS ? 'skipped' : 'succeeded';
  recordDiagnosticEvent('connection.rdp', 'rdp_certificate', outcome, 0, 0, decision);
}

/** *_clipboard code: how the session clipboard bridge came up. */
export const CLIPBOARD_STARTED: number = 0;
export const CLIPBOARD_AUTHORITY_BUSY: number = 1;
export const CLIPBOARD_READ_PERMISSION_MISSING: number = 2;
export const CLIPBOARD_CHANNEL_NOT_NEGOTIATED: number = 3;
export const CLIPBOARD_START_ERROR: number = 4;
export const CLIPBOARD_NATIVE_REJECTED: number = 5;

/** The session clipboard for RDP or RustDesk (count 1 when local reading is allowed). */
export function recordSessionClipboard(protocol: string, outcome: DiagnosticOutcome, code: number,
  localRead: boolean = false): void {
  const moduleId: DiagnosticModuleId | null = protocol === 'rdp' ? 'connection.rdp' :
    protocol === 'rustdesk' ? 'connection.rustdesk' : null;
  if (moduleId === null) { return; }
  recordDiagnosticEvent(moduleId, protocol + '_clipboard', outcome, 0, 0, code, 0, localRead ? 1 : 0);
}

/** rdp_clipboard with a file code from RdpClipboardReceivePolicy: count is the entries, bytes the announced size. */
export function recordRdpClipboardFiles(outcome: DiagnosticOutcome, code: number, count: number, bytes: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_clipboard', outcome, 0, 0, code, 0, count, bytes);
}

/** rdp_drive code: 0 mounted, 1 unavailable on the server side, 2 not mounted in time. */
export function recordRdpDrive(outcome: DiagnosticOutcome, code: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_drive', outcome, 0, 0, code);
}

/** rdp_audio: the local player for remote audio (code: the native handle, ≤ 0 is a failure). */
export function recordRdpAudio(outcome: DiagnosticOutcome, code: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_audio', outcome, 0, 0, code);
}

/**
 * rdp_auto_feedback: the 「把诊断日志发给开发者」 offer on a failed connection's error screen. code is
 * the kind of failure (RDP_AUTO_FEEDBACK_*); started = offer shown, succeeded = mail editor opened,
 * cancelled = 「不用了」, failed = the log or the mail could not be prepared (count: 1 no log kept,
 * 2 log not serializable, 3 mail app unavailable).
 */
export function recordRdpAutoFeedback(outcome: DiagnosticOutcome, category: number, reason: number = 0): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_auto_feedback', outcome, 0, 0, category, 0, reason);
}

/**
 * rdp_udp_*: how the reliable UDP transport of an RDP session went. Closed codes and numbers only, never an
 * address, cookie or payload.
 *  - rdp_udp_policy: generation 1 requested + 2 route eligible + 4 build allows, code the native reason (0 enabled,
 *    1 TCP policy, 2 build, 3 route, 4 TLS policy), count the reasons the app sent TCP although UDP was saved
 *    (1 breaker pause, 2 TCP once, 4 TCP recovery);
 *  - rdp_udp_offer: generation 1 the server offered a tunnel, 0 it did not within 15 s of connecting;
 *  - rdp_udp_tunnel: succeeded/failed, generation the RDP-UDP version, code the native reason on failure,
 *    durationMs since connecting;
 *  - rdp_udp_migration: code the channel mask (1 graphics, 2 audio, 4 other, 8 bridged static), count the migrated
 *    channels, bytes the business bytes on the tunnel;
 *  - rdp_udp_stall: code 1 silence started, 2 ended, count the silence bucket (1 from 6 s, 2 from 10 s, 3 from 15 s),
 *    durationMs the silence when it started;
 *  - rdp_udp_lost: generation 1 while connecting, 2 in the session, durationMs the last silence seen, count the
 *    wire bytes bucket (log2 of KiB);
 *  - rdp_udp_recovery: succeeded/failed/skipped, code the credential kind (1 stored, 2 not stored: no automatic
 *    recovery), durationMs from the loss;
 *  - rdp_udp_breaker: code 1 paused, 2 cleared, generation the pause step, count the pause hours.
 */
export function recordRdpUdpMonitorEvent(event: RdpUdpMonitorEvent): void {
  switch (event.kind) {
    case 'policy':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_policy', 'state', 0, event.generation, event.code, 0,
        event.count);
      return;
    case 'offer':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_offer', 'state', 0, event.generation, event.code,
        event.durationMs);
      return;
    case 'tunnel_ready':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_tunnel', 'succeeded', 0, event.generation, event.code,
        event.durationMs);
      return;
    case 'tunnel_failed':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_tunnel', 'failed', 0, event.generation, event.code,
        event.durationMs);
      return;
    case 'migration':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_migration', 'state', 0, 0, event.code, event.durationMs,
        event.count, event.bytes);
      return;
    case 'stall_start':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_stall', 'state', 0, 0, 1, event.durationMs, event.count);
      return;
    case 'stall_end':
      recordDiagnosticEvent('connection.rdp', 'rdp_udp_stall', 'state', 0, 0, 2, 0, event.count);
      return;
    default:
      return;
  }
}

export const RDP_UDP_LOST_WHILE_CONNECTING: number = 1;
export const RDP_UDP_LOST_IN_SESSION: number = 2;

export function recordRdpUdpLost(phase: number, silenceMs: number, wireBytes: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_udp_lost', 'failed', 0, phase, 0, Math.max(0, Math.round(silenceMs)),
    rdpUdpBytesBucket(wireBytes));
}

export function recordRdpUdpRecovery(outcome: DiagnosticOutcome, passwordStored: boolean, elapsedMs: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_udp_recovery', outcome, 0, 0, passwordStored ? 1 : 2,
    Math.max(0, Math.round(elapsedMs)));
}

export function recordRdpUdpBreaker(paused: boolean, level: number, hours: number): void {
  recordDiagnosticEvent('connection.rdp', 'rdp_udp_breaker', 'state', 0, level, paused ? 1 : 2, 0, hours);
}
