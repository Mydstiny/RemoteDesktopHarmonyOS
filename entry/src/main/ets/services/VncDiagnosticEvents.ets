import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import { ConnectionJournal } from './ConnectionJournal';

/** vnc_failure count: what kind of failure it was (from the app's E-VNC-* code; the message itself is dropped). */
export const VNC_FAILURE_UNCLASSIFIED: number = 0;
export const VNC_FAILURE_CONNECTION: number = 1;
export const VNC_FAILURE_PASSWORD: number = 2;
export const VNC_FAILURE_PASSWORD_MISSING: number = 3;
export const VNC_FAILURE_TLS: number = 4;
export const VNC_FAILURE_CERTIFICATE: number = 5;
export const VNC_FAILURE_GATEWAY: number = 6;
export const VNC_FAILURE_CONFIG: number = 7;
export const VNC_FAILURE_RESTORE: number = 8;
export const VNC_FAILURE_TIMEOUT: number = 9;
export const VNC_FAILURE_AUTH_UNSUPPORTED: number = 10;
export const VNC_FAILURE_MAC_ACCOUNT: number = 11;

/** vnc_failure code: the native handshake phase the failure was attributed to (0 = unknown). */
export const VNC_PHASE_UNKNOWN: number = 0;
export const VNC_PHASE_TCP_CONNECT: number = 1;
export const VNC_PHASE_TLS: number = 2;
export const VNC_PHASE_BANNER: number = 3;
export const VNC_PHASE_SECURITY_TYPES: number = 4;
export const VNC_PHASE_AUTH: number = 5;
export const VNC_PHASE_SECURITY_RESULT: number = 6;
export const VNC_PHASE_SERVER_INIT: number = 7;
export const VNC_PHASE_FIRST_UPDATE: number = 8;

const VNC_PHASE_NAMES: string[] = ['', 'TCP_CONNECT', 'TLS', 'BANNER', 'SECURITY_TYPES', 'AUTH',
  'SECURITY_RESULT', 'SERVER_INIT', 'FIRST_UPDATE'];

function isTimeoutText(text: string, message: string): boolean {
  return text.indexOf('TIMEOUT') >= 0 || text.indexOf('TIMED OUT') >= 0 || message.indexOf('超时') >= 0;
}

export function vncFailureCategory(message: string): number {
  const text: string = message.toUpperCase();
  // A timeout during the TLS handshake or a named handshake phase is a
  // timeout first; it must not be reported as a certificate problem.
  if (text.indexOf('E-VNC-PHASE-') >= 0 && text.indexOf('-TIMEOUT') >= 0) { return VNC_FAILURE_TIMEOUT; }
  if (text.indexOf('E-VNC-CERT-TLS-TIMEOUT') >= 0) { return VNC_FAILURE_TIMEOUT; }
  if (text.indexOf('E-VNC-AUTH-UNSUPPORTED') >= 0) { return VNC_FAILURE_AUTH_UNSUPPORTED; }
  if (text.indexOf('E-VNC-AUTH-PASSWORD-ARD') >= 0 || text.indexOf('E-VNC-AUTH-FAILED TYPE=30') >= 0) {
    return VNC_FAILURE_MAC_ACCOUNT;
  }
  if (text.indexOf('E-VNC-AUTH-PASSWORD') >= 0 || text.indexOf('E-VNC-AUTH-FAILED') >= 0) {
    return VNC_FAILURE_PASSWORD;
  }
  if (text.indexOf('E-VNC-AUTH-MISSING') >= 0) { return VNC_FAILURE_PASSWORD_MISSING; }
  if (text.indexOf('E-VNC-ENCRYPTION-REQUIRED') >= 0 || text.indexOf('E-VNC-RA2-UNSUPPORTED') >= 0) {
    return VNC_FAILURE_AUTH_UNSUPPORTED;
  }
  // The RSA-AES server key plays the certificate's role: unknown, changed, or no longer offered.
  if (text.indexOf('E-VNC-RA2-TRUST-REQUIRED') >= 0 || text.indexOf('E-VNC-RA2-KEY-CHANGED') >= 0 ||
    text.indexOf('E-VNC-RA2-DOWNGRADE') >= 0 || text.indexOf('E-VNC-RA2-INVALID-PIN') >= 0) {
    return VNC_FAILURE_CERTIFICATE;
  }
  if (text.indexOf('E-VNC-TLS') >= 0) { return VNC_FAILURE_TLS; }
  if (text.indexOf('E-VNC-CERT') >= 0) { return VNC_FAILURE_CERTIFICATE; }
  if (text.indexOf('E-VNC-GATEWAY') >= 0 || text.indexOf('E-VNC-WS') >= 0) { return VNC_FAILURE_GATEWAY; }
  if (text.indexOf('E-VNC-PAIRING') >= 0 || text.indexOf('E-VNC-ENDPOINT') >= 0 || text.indexOf('E-VNC-HOST') >= 0 ||
    text.indexOf('E-VNC-PROBE') >= 0 || text.indexOf('E-VNC-SCOPE') >= 0) {
    return VNC_FAILURE_CONFIG;
  }
  if (text.indexOf('E-VNC-RESTORE') >= 0) { return VNC_FAILURE_RESTORE; }
  if (isTimeoutText(text, message)) { return VNC_FAILURE_TIMEOUT; }
  if (text.indexOf('E-VNC-CONNECTION') >= 0 || text.indexOf('E-CONNECT') >= 0) { return VNC_FAILURE_CONNECTION; }
  return VNC_FAILURE_UNCLASSIFIED;
}

/** Native handshake phase named by an E-VNC-PHASE-<PHASE>-TIMEOUT marker or an auth/TLS code. */
export function vncFailurePhase(message: string): number {
  const text: string = message.toUpperCase();
  const marker: string = 'E-VNC-PHASE-';
  const start: number = text.indexOf(marker);
  if (start >= 0) {
    const end: number = text.indexOf('-TIMEOUT', start + marker.length);
    if (end > start) {
      const index: number = VNC_PHASE_NAMES.indexOf(text.substring(start + marker.length, end));
      if (index > 0) { return index; }
    }
  }
  if (text.indexOf('E-VNC-CERT-TLS') >= 0 || text.indexOf('E-VNC-TLS-VERSION') >= 0) { return VNC_PHASE_TLS; }
  if (text.indexOf('E-VNC-AUTH-UNSUPPORTED') >= 0 || text.indexOf('E-VNC-AUTH-MISSING') >= 0 ||
    text.indexOf('E-VNC-ENCRYPTION-REQUIRED') >= 0 || text.indexOf('E-VNC-RA2-UNSUPPORTED') >= 0 ||
    text.indexOf('E-VNC-RA2-DOWNGRADE') >= 0) {
    return VNC_PHASE_SECURITY_TYPES;
  }
  if (text.indexOf('E-VNC-AUTH-') >= 0) { return VNC_PHASE_SECURITY_RESULT; }
  return VNC_PHASE_UNKNOWN;
}

/** A VNC connection failed (generation 1 while connecting). */
const VNC_FAILURE_WORDS: string[] = ['连接失败', '地址或端口不通', 'VNC 密码错误', '缺少密码', 'TLS 配置不匹配', '证书问题',
  '网关配置问题', '主机配置无效', '恢复画面失败', '连接超时', '认证方式不受支持', 'Mac 账户认证失败'];

export function recordVncFailure(message: string, elapsedMs: number): void {
  const category: number = vncFailureCategory(message);
  ConnectionJournal.failed('vnc', VNC_FAILURE_WORDS[category] ?? '连接失败');
  // Schema unchanged: count keeps the category; code now carries the phase.
  recordDiagnosticEvent('connection.vnc', 'vnc_failure', 'failed', 0, 1, vncFailurePhase(message),
    Math.max(0, Math.round(elapsedMs)), category);
}
