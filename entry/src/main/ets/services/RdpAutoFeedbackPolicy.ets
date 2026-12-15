import { t } from './i18n/I18nService';
/**
 * When a failed RDP connection offers to send its diagnostic log to the developer: a closed set of
 * failures we cannot reproduce ourselves (bastion hosts, old servers), never account, DNS,
 * reachability, cancellation or network failures.
 */

/** rdp_auto_feedback code: which kind of failure the offer is about (0 = no offer). */
export const RDP_AUTO_FEEDBACK_NONE: number = 0;
export const RDP_AUTO_FEEDBACK_TLS_HANDSHAKE: number = 1;
export const RDP_AUTO_FEEDBACK_NEGOTIATION: number = 2;
export const RDP_AUTO_FEEDBACK_CLOSED_AFTER_CONNECT: number = 3;
export const RDP_AUTO_FEEDBACK_STANDARD_SECURITY: number = 4;
export const RDP_AUTO_FEEDBACK_LEGACY_TLS: number = 5;
export const RDP_AUTO_FEEDBACK_UNSUPPORTED_CIPHERS: number = 6;
export const RDP_AUTO_FEEDBACK_DOWNGRADE_FAILED: number = 7;

/** One offer per host and kind within this time. */
export const RDP_AUTO_FEEDBACK_INTERVAL_MS: number = 24 * 3600 * 1000;
/** How long the error screen waits for the security-layer check before offering anyway. */
export const RDP_AUTO_FEEDBACK_CHECK_WAIT_MS: number = 3000;

/** Probe codes that mean the RDP service was never reached (DNS, TCP, timeout, network change). */
const UNREACHED_PROBE_CODES: number[] = [-10, -11, -12, -14, -39];
/**
 * Probe codes showing a problem at the TLS / negotiation layer itself: the peer dropped the
 * negotiation request (-13), the old security layer (-18), a negotiation failure or an
 * unsupported or invalid answer (-19, -20, -21), or a failed TLS handshake (-22).
 */
const SECURITY_LAYER_PROBE_CODES: number[] = [-13, -18, -19, -20, -21, -22];

/** The facts a failed connection and its check leave, as the policy reads them. */
export interface RdpAutoFeedbackFacts {
  /** FreeRDP connect error, normalized ("0x20008"), or the dialog code. */
  failureCode: string;
  /** rdp_security_layer generation-8 verdict (RDP_SECURITY_CHECK_*), or null when the check did not finish. */
  verdict: number | null;
  /** The check's probe error code (0 ok), or null when it did not run or finish. */
  probeErrorCode: number | null;
  /** The failed attempt already used the old security layer or legacy TLS. */
  downgradeUsed: boolean;
}

function codeIs(code: string, expected: string): boolean {
  return code.toUpperCase().replace('0X', '0x') === expected;
}

/** Which offer (if any) a failed connection gets. */
export function rdpAutoFeedbackCategory(facts: RdpAutoFeedbackFacts): number {
  const reachedService: boolean = facts.probeErrorCode === null ||
    UNREACHED_PROBE_CODES.indexOf(facts.probeErrorCode) < 0;
  if (!reachedService) { return RDP_AUTO_FEEDBACK_NONE; }
  const tlsOrNegotiation: boolean = codeIs(facts.failureCode, '0x20008') || codeIs(facts.failureCode, '0x2000C');
  const closedAfterConnect: boolean = codeIs(facts.failureCode, '0x20006') || codeIs(facts.failureCode, '0x2000D');
  if (!tlsOrNegotiation && !closedAfterConnect) { return RDP_AUTO_FEEDBACK_NONE; }
  // 0x2000C is also how an NLA (account / password) failure ends on some hosts, and 0x20006 /
  // 0x2000D also cover passing network trouble: offer for those only when the credential-free
  // check itself saw a problem at the TLS / negotiation layer. 0x20008 is a TLS failure as such.
  const checkSawSecurityProblem: boolean = (facts.verdict !== null && facts.verdict !== 0) ||
    (facts.probeErrorCode !== null && SECURITY_LAYER_PROBE_CODES.indexOf(facts.probeErrorCode) >= 0);
  if (!codeIs(facts.failureCode, '0x20008') && !checkSawSecurityProblem) { return RDP_AUTO_FEEDBACK_NONE; }
  if (facts.downgradeUsed) { return RDP_AUTO_FEEDBACK_DOWNGRADE_FAILED; }
  switch (facts.verdict) {
    case -18:
    case 4:
      return RDP_AUTO_FEEDBACK_STANDARD_SECURITY;
    case 2:
      return RDP_AUTO_FEEDBACK_LEGACY_TLS;
    case 3:
      return RDP_AUTO_FEEDBACK_UNSUPPORTED_CIPHERS;
    default:
      break;
  }
  if (closedAfterConnect) {
    return RDP_AUTO_FEEDBACK_CLOSED_AFTER_CONNECT;
  }
  return codeIs(facts.failureCode, '0x20008') ? RDP_AUTO_FEEDBACK_TLS_HANDSHAKE : RDP_AUTO_FEEDBACK_NEGOTIATION;
}

/** Whether the offer is shown now: switched on, and not offered for this host and kind within a day. */
export function rdpAutoFeedbackShouldOffer(category: number, enabled: boolean, lastOfferedMs: number,
  nowMs: number): boolean {
  if (category === RDP_AUTO_FEEDBACK_NONE || !enabled) { return false; }
  return lastOfferedMs <= 0 || nowMs - lastOfferedMs >= RDP_AUTO_FEEDBACK_INTERVAL_MS || nowMs < lastOfferedMs;
}

export function rdpAutoFeedbackCategoryLabel(category: number): string {
  switch (category) {
    case RDP_AUTO_FEEDBACK_TLS_HANDSHAKE: return t('rdp.rdpautofeedbackpolicy.751452', undefined, 'TLS 握手失败');
    case RDP_AUTO_FEEDBACK_NEGOTIATION: return t('rdp.rdpautofeedbackpolicy.fb92ee', undefined, '安全协商失败');
    case RDP_AUTO_FEEDBACK_CLOSED_AFTER_CONNECT: return t('rdp.rdpautofeedbackpolicy.0ca8e2', undefined, '连上后被服务器断开');
    case RDP_AUTO_FEEDBACK_STANDARD_SECURITY: return t('rdp.rdpautofeedbackpolicy.e27957', undefined, '服务器只支持旧版 RDP 安全层');
    case RDP_AUTO_FEEDBACK_LEGACY_TLS: return t('rdp.rdpautofeedbackpolicy.cb0629', undefined, '服务器只接受旧版 TLS');
    case RDP_AUTO_FEEDBACK_UNSUPPORTED_CIPHERS: return t('rdp.rdpautofeedbackpolicy.a035dc', undefined, '服务器只提供本应用不支持的加密套件');
    case RDP_AUTO_FEEDBACK_DOWNGRADE_FAILED: return t('rdp.rdpautofeedbackpolicy.b7e936', undefined, '降级安全设置后仍然失败');
    default: return t('rdp.rdpautofeedbackpolicy.2c056f', undefined, '连接失败');
  }
}

/** The mail the user checks and sends from their own mail app (the log goes as an attachment). */
export function rdpAutoFeedbackMailSubject(appVersion: string): string {
  return t('rdp.rdpautofeedbackpolicy.6ea364', undefined, 'RDP 堡垒机连接失败反馈 ') + appVersion;
}

export function rdpAutoFeedbackMailBody(appVersion: string, buildId: string, category: number,
  failureCode: string): string {
  return [
    t('rdp.rdpautofeedbackpolicy.560f33', undefined, '你好，RDP 连接失败，附件是应用自动整理的诊断日志（只有数字代码，不含地址、账号和密码）。'),
    '',
    t('rdp.rdpautofeedbackpolicy.bfc2c7', undefined, '版本：') + appVersion + '（' + buildId + '）',
    t('rdp.rdpautofeedbackpolicy.4a007f', undefined, '失败类型：') + rdpAutoFeedbackCategoryLabel(category),
    t('rdp.rdpautofeedbackpolicy.1e71eb', undefined, '错误代码：') + failureCode,
    '',
    t('rdp.rdpautofeedbackpolicy.0ef644', undefined, '补充说明（可选，帮助适配）：'),
    t('rdp.rdpautofeedbackpolicy.be839b', undefined, '- 堡垒机品牌 / 型号：'),
    t('rdp.rdpautofeedbackpolicy.2c1ee6', undefined, '- 被控端系统：'),
    t('rdp.rdpautofeedbackpolicy.ac22b9', undefined, '- mstsc 是怎么连上的（手动填地址，还是网页下载 .rdp 文件）：'),
    ''
  ].join('\n');
}
