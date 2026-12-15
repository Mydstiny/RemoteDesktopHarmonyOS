import { t } from './i18n/I18nService';

export enum RdpCertificatePreflightState {
  PROBING = 0,
  TRUST_FIRST_TIME = 1,
  TRUSTED_MATCH = 2,
  CERTIFICATE_CHANGED = 3,
  ERROR = 4
}

export type RdpPreflightStatus = 'completed' | 'inconclusive' | 'unavailable' | 'transportFailed';

export const RDP_PREFLIGHT_COMPLETED: RdpPreflightStatus = 'completed';
export const RDP_PREFLIGHT_INCONCLUSIVE: RdpPreflightStatus = 'inconclusive';
export const RDP_PREFLIGHT_UNAVAILABLE: RdpPreflightStatus = 'unavailable';
export const RDP_PREFLIGHT_TRANSPORT_FAILED: RdpPreflightStatus = 'transportFailed';

export enum RdpCertificatePreflightDecision {
  CONTINUE_ONCE = 0,
  TRUST = 1
}

export const RDP_CERTIFICATE_UNKNOWN_TRUST_MODE: number = 0;
export const RDP_CERTIFICATE_LEGACY_IMPLICIT_TRUST_MODE: number = 1;
export const RDP_CERTIFICATE_EXPLICIT_TRUST_MODE: number = 2;

/**
 * The diagnostic bypass is limited to direct TCP RDP routes. Gateway routes
 * have two independently verified TLS identities and keep route preflight.
 * The live FreeRDP certificate callback remains active when this is enabled;
 * this helper only decides whether the ArkUI preflight sheet may be skipped.
 */
export function rdpCertificatePreflightSkipAllowed(
  requested: boolean, endpointMode: string
): boolean {
  return requested && (endpointMode === 'direct_rdp' ||
    endpointMode === 'transparent_tcp_rdp');
}

/**
 * A direct route may offer a one-time preflight bypass when no target
 * certificate was obtained. This is only a UX hint: the live FreeRDP
 * certificate callback still decides whether the actual connection is safe.
 * Gateway routes intentionally stay out of this path because they have a
 * separate Gateway TLS identity and policy.
 */
export function rdpCertificatePreflightBypassHintAllowed(
  requested: boolean,
  endpointMode: string,
  status: RdpPreflightStatus,
  errorCode: string,
  targetCertificatePresent: boolean
): boolean {
  if (requested || (endpointMode !== 'direct_rdp' &&
    endpointMode !== 'transparent_tcp_rdp') || targetCertificatePresent) {
    return false;
  }
  const normalizedErrorCode: string = errorCode.trim();
  switch (normalizedErrorCode) {
    case 'E-RDP-ENDPOINT':
    case 'E-RDP-TARGET-DNS':
    case 'E-RDP-TARGET-TCP':
    case 'E-RDP-TARGET-TIMEOUT':
    case 'E-RDP-TARGET-TLS':
    case 'E-RDP-TARGET-CERT':
    case 'E-RDP-NEGOTIATION':
    case 'E-RDP-ADAPTER':
    case 'E-RDP-FREERDP-NEGOTIATION':
    case 'E-RDP-PREFLIGHT-NAPI':
    case 'E-RDP-PREFLIGHT-EXCEPTION':
      return true;
    default:
      return status === RDP_PREFLIGHT_TRANSPORT_FAILED && normalizedErrorCode === '';
  }
}

/**
 * 证书预检使用独立 TLS probe，而真实 FreeRDP 连接有自己的 endpoint/resolver 路径。
 * 预检只报告观察结果。DNS/TCP/明确的连接超时仍然是传输失败；其余证书、TLS
 * 元数据或协议兼容性结果都交给真实连接和用户的明确选择处理。
 */
export function rdpCertificateRouteIsCurrent(
  savedRouteIdentity: string,
  currentRouteIdentity: string
): boolean {
  const saved: string = savedRouteIdentity.trim();
  const current: string = currentRouteIdentity.trim();
  return saved.length > 0 && current.length > 0 && saved === current;
}

export function shouldFallbackToNativeRdpConnectionAfterResolverFailure(errorCode: number,
  trustMode: number, savedFingerprintSha256: string,
  savedRouteIdentity: string, currentRouteIdentity: string): boolean {
  // DNS failure is a transport failure under the explicit preflight
  // contract. A saved pin must not turn it into an implicit connect decision.
  return false;
}

/**
 * Decide whether a failed certificate probe may still hand control to the
 * real RDP connection. This is a transport classification, not a trust
 * decision: the real certificate callback remains authoritative.
 */
export function rdpCertificatePreflightAllowsRealConnection(
  status: RdpPreflightStatus, errorCode: number
): boolean {
  // Preserve the diagnostic meaning for legacy numeric payloads as well.
  // These values map to negotiation/TLS/certificate observations, so an old
  // transportFailed status must not replace the user's explicit choice.
  switch (errorCode) {
    case -13:
    case -17:
    case -18:
    case -19:
    case -20:
    case -21:
    case -22:
    case -23:
    case -24:
    case -25:
    case -36:
    case -37:
    case -38:
      return true;
    default:
      break;
  }
  if (status === RDP_PREFLIGHT_TRANSPORT_FAILED) {
    return false;
  }
  if (status === RDP_PREFLIGHT_COMPLETED || status === RDP_PREFLIGHT_INCONCLUSIVE) {
    return true;
  }
  switch (errorCode) {
    case -10:
    case -11:
    case -12:
    case -14:
      return false;
    default:
      // Local probe setup and unknown diagnostics must not preempt a
      // FreeRDP attempt.
      return true;
  }
}

/**
 * Route probes report string error codes while the legacy direct probe reports
 * numeric ones. Keep the UI's admission rule explicit: a preflight can only
 * stop before the real connection for a known transport/configuration failure.
 * TLS, certificate, callback, and unknown-gateway observations stay advisory.
 */
export function rdpCertificateRoutePreflightAllowsRealConnection(
  status: RdpPreflightStatus, errorCode: string = '', riskFlags: string[] = []
): boolean {
  const normalizedErrorCode: string = errorCode.trim();
  // These codes describe what the certificate probe could (or could not)
  // observe after it reached the endpoint.  Older native payloads sometimes
  // attach transportFailed to them, so the diagnostic code must take
  // precedence over that stale status.  None of these observations is a
  // decision to trust the live certificate: Continue Once is still required
  // and FreeRDP's callback remains the final verifier.
  switch (normalizedErrorCode) {
    case 'E-RDP-TARGET-TLS':
    case 'E-RDP-GATEWAY-TLS':
    case 'E-RDP-TARGET-CERT':
    case 'E-RDP-GATEWAY-CERT':
    case 'E-RDP-CERT':
    case 'E-RDP-NEGOTIATION':
    case 'E-RDP-PREFLIGHT-NAPI':
    case 'E-RDP-PREFLIGHT-EXCEPTION':
    case 'E-RDP-BASTION-UNSUPPORTED':
    case 'E-RDP-GATEWAY-AWARE-UNAVAILABLE':
    case 'E-RDP-GATEWAY-AUTH-REQUIRED':
      return true;
    default:
      break;
  }
  if (riskFlags.indexOf('TLS_PROBE_RESET') >= 0) {
    return true;
  }
  if (status === RDP_PREFLIGHT_COMPLETED || status === RDP_PREFLIGHT_INCONCLUSIVE) {
    return true;
  }
  if (status === RDP_PREFLIGHT_TRANSPORT_FAILED) {
    return false;
  }
  switch (normalizedErrorCode) {
    case 'E-RDP-TARGET-DNS':
    case 'E-RDP-GATEWAY-DNS':
    case 'E-RDP-TARGET-TCP':
    case 'E-RDP-GATEWAY-TCP':
    case 'E-RDP-TARGET-TIMEOUT':
    case 'E-RDP-GATEWAY-TUNNEL':
    case 'E-RDP-GATEWAY-AUTH':
    case 'E-RDP-ENDPOINT':
    case 'E-RDP-GATEWAY-SNI':
    case 'E-RDP-ADAPTER':
    case 'E-RDP-CERT-ROUTE-STALE':
    case 'E-RDP-FREERDP-NEGOTIATION':
      return false;
    default:
      // Unknown probe diagnostics are advisory by default. The user's
      // Continue Once choice reaches FreeRDP, whose certificate callback
      // still validates the live peer.
      return true;
  }
}

/** Preserve both stage-level and record-level risks across old/new NAPI payloads. */
export function rdpCertificateEffectiveRiskFlags(
  primary: string[] = [], fallback: string[] = []
): string[] {
  const merged: string[] = [];
  primary.concat(fallback).forEach((flag: string): void => {
    if (flag.trim() !== '' && merged.indexOf(flag) < 0) {
      merged.push(flag);
    }
  });
  return merged;
}

/**
 * After a normal connection failed, the credential-free check may only run
 * for a route whose target is reached directly (through an RD Gateway the
 * route preflight already reports the target's security layer), and not for
 * Restricted Admin, which needs CredSSP and cannot use the old layer.
 */
export function rdpStandardSecurityCheckAllowed(endpointMode: string, authenticationMode: string = 'password'): boolean {
  return (endpointMode === 'direct_rdp' || endpointMode === 'transparent_tcp_rdp') &&
    authenticationMode !== 'restricted_admin';
}

/** The verdict of the credential-free check after a failed connection (rdp_security_layer generation 8 code). */
export const RDP_SECURITY_CHECK_NOTHING_TO_OFFER: number = 0;
export const RDP_SECURITY_CHECK_STANDARD_SECURITY: number = -18;
export const RDP_SECURITY_CHECK_LEGACY_TLS: number = 2;
export const RDP_SECURITY_CHECK_UNSUPPORTED_CIPHERS: number = 3;
export const RDP_SECURITY_CHECK_PINNED_HOST_REFUSES_TLS: number = 4;

/** RdpTlsProbePolicy evidence flags carried by the probe. */
export const RDP_TLS_EVIDENCE_UNSUPPORTED_CIPHERS: number = 16;

/**
 * What a failed connection's check found, in the order the error screen offers it: the old
 * Standard RDP Security layer (never for a pinned host: a warning instead), legacy TLS when only
 * the legacy parameters complete the handshake, or an explanation that the host only offers
 * ciphers this client cannot use. A choice already used by the failed attempt is not offered again.
 */
export function rdpSecurityCheckVerdict(ok: boolean, errorCode: number, riskFlags: string[], tlsEvidenceFlags: number,
  standardAllowed: boolean, legacyAllowed: boolean, pinned: boolean): number {
  if (rdpProbeRequiresStandardSecurity(errorCode, riskFlags)) {
    if (standardAllowed) { return RDP_SECURITY_CHECK_NOTHING_TO_OFFER; }
    return pinned ? RDP_SECURITY_CHECK_PINNED_HOST_REFUSES_TLS : RDP_SECURITY_CHECK_STANDARD_SECURITY;
  }
  if (ok && riskFlags.indexOf('LEGACY_TLS') >= 0) {
    return legacyAllowed ? RDP_SECURITY_CHECK_NOTHING_TO_OFFER : RDP_SECURITY_CHECK_LEGACY_TLS;
  }
  if (!ok && errorCode === -22 && (tlsEvidenceFlags & RDP_TLS_EVIDENCE_UNSUPPORTED_CIPHERS) !== 0) {
    return RDP_SECURITY_CHECK_UNSUPPORTED_CIPHERS;
  }
  return RDP_SECURITY_CHECK_NOTHING_TO_OFFER;
}

/**
 * The probe's verdict that the host only speaks the old Standard RDP Security
 * layer: no negotiation data, an explicit RDP selection, or a TLS refusal
 * (SSL_NOT_ALLOWED_BY_SERVER) are all reported as native code -18.
 */
export function rdpProbeRequiresStandardSecurity(errorCode: number, riskFlags: string[] = []): boolean {
  return errorCode === -18 || riskFlags.indexOf('STANDARD_RDP_SECURITY') >= 0;
}

/**
 * A remembered Standard RDP Security choice applies only while no TLS
 * certificate is pinned for the route: with a pin, the host has shown it
 * speaks TLS, and allowing the old layer would let an attacker who answers
 * without TLS bypass the pin.
 */
export function rdpRememberedStandardSecurityApplies(remembered: boolean, pinnedTargetFingerprint: string): boolean {
  return remembered && pinnedTargetFingerprint.trim() === '';
}

export function shouldEnableStandardRdpSecurityOnce(
  userApprovedAdvisory: boolean, riskFlags: string[] = []
): boolean {
  return userApprovedAdvisory && riskFlags.indexOf('STANDARD_RDP_SECURITY') >= 0;
}

/**
 * Keeps the opt-in TLS-without-NLA escape hatch isolated from every existing
 * RDP path. Gateway, blank-password, and Restricted Admin always retain NLA.
 */
export function shouldUseRdpTlsWithoutNla(
  requested: boolean, endpointMode: string, authenticationMode: string
): boolean {
  return requested && endpointMode === 'direct_rdp' && authenticationMode === 'password';
}

export interface RdpCertificateProbeView {
  ok: boolean;
  fingerprintSha256: string;
  commonName: string;
  subject: string;
  issuer: string;
  notBeforeMs?: number;
  notAfterMs?: number;
  flags: number;
  rootTrusted: boolean;
  hostMismatch: boolean;
  errorMessage: string;
  preflightStatus?: RdpPreflightStatus;
  riskFlags?: string[];
  requiresUserDecision?: boolean;
}

export function rdpCertificateRiskLabel(flag: string): string {
  switch (flag) {
    case 'UNTRUSTED_ROOT':
      return t('rdp.rdpcertificatepreflightpolic.fda1a0', undefined, '证书链不受信');
    case 'HOSTNAME_MISMATCH':
      return t('rdp.rdpcertificatepreflightpolic.c68013', undefined, '主机名不匹配');
    case 'CERTIFICATE_CHANGED':
      return t('rdp.rdpcertificatepreflightpolic.f81b24', undefined, '证书已变化');
    case 'CERTIFICATE_TIME_INVALID':
      return t('rdp.rdpcertificatepreflightpolic.7604ea', undefined, '证书时间异常');
    case 'CERTIFICATE_METADATA_UNAVAILABLE':
      return t('rdp.rdpcertificatepreflightpolic.883655', undefined, '证书元数据不完整，无法验证证书链和时间');
    case 'STANDARD_RDP_SECURITY':
      return t('rdp.rdpcertificatepreflightpolic.47bc56', undefined, '服务器未提供 TLS 证书，连接安全性较低');
    case 'TLS_PROBE_RESET':
      return t('rdp.rdpcertificatepreflightpolic.4d9fcb', undefined, '预检无法完成，可能是服务端、网关或协议兼容性问题');
    case 'GATEWAY_CERTIFICATE_RISK':
      return t('rdp.rdpcertificatepreflightpolic.dc6e5b', undefined, '网关证书存在风险');
    case 'TARGET_CERTIFICATE_RISK':
      return t('rdp.rdpcertificatepreflightpolic.e76cf1', undefined, '目标 RDP 证书存在风险');
    case 'UNKNOWN_GATEWAY_PROTOCOL':
      return t('rdp.rdpcertificatepreflightpolic.d6ef85', undefined, '当前预检无法识别该网关协议');
    case 'LEGACY_TLS':
      return t('rdp.rdpcertificatepreflightpolic.96cf58', undefined, '这台电脑只支持旧版 TLS（1.0/1.1 或弱加密），加密强度较低');
    default:
      return flag;
  }
}

export function rdpCertificateRiskSummary(flags: string[] = []): string {
  const unique: string[] = [];
  flags.forEach((flag: string): void => {
    if (flag.trim() !== '' && unique.indexOf(flag) < 0) {
      unique.push(flag);
    }
  });
  return unique.map((flag: string): string => rdpCertificateRiskLabel(flag)).join(t('common.punct.semicolon_sep', undefined, '；'));
}

export function rdpPreflightStatusLabel(status: RdpPreflightStatus): string {
  switch (status) {
    case RDP_PREFLIGHT_COMPLETED:
      return t('rdp.rdpcertificatepreflightpolic.499b11', undefined, '预检已完成');
    case RDP_PREFLIGHT_INCONCLUSIVE:
      return t('rdp.rdpcertificatepreflightpolic.f24d39', undefined, '预检结果不确定');
    case RDP_PREFLIGHT_TRANSPORT_FAILED:
      return t('rdp.rdpcertificatepreflightpolic.2ced95', undefined, '连接通道失败');
    case RDP_PREFLIGHT_UNAVAILABLE:
    default:
      return t('rdp.rdpcertificatepreflightpolic.764fed', undefined, '预检不可用');
  }
}

export function rdpCertificateValidityState(
  notBeforeMs: number = 0,
  notAfterMs: number = 0,
  nowMs: number = Date.now()
): string {
  if (notBeforeMs <= 0 && notAfterMs <= 0) {
    return 'unknown';
  }
  if (notBeforeMs <= 0 || notAfterMs <= notBeforeMs) {
    return 'invalid';
  }
  if (nowMs < notBeforeMs) {
    return 'not_yet_valid';
  }
  if (nowMs > notAfterMs) {
    return 'expired';
  }
  return 'valid';
}

export function rdpCertificateErrorTitle(stage: string, errorCode: string): string {
  switch (errorCode) {
    case 'E-RDP-GATEWAY-DNS':
      return t('rdp.rdpcertificatepreflightpolic.55a04b', undefined, '堡垒机地址解析失败');
    case 'E-RDP-GATEWAY-TCP':
      return t('rdp.rdpcertificatepreflightpolic.c596e4', undefined, '堡垒机连接失败');
    case 'E-RDP-GATEWAY-TLS':
      return t('rdp.rdpcertificatepreflightpolic.270c2d', undefined, '堡垒机 TLS 检查失败');
    case 'E-RDP-GATEWAY-CERT':
      return t('rdp.rdpcertificatepreflightpolic.a1102f', undefined, '堡垒机证书检查失败');
    case 'E-RDP-GATEWAY-TUNNEL':
      return t('rdp.rdpcertificatepreflightpolic.6f8e3b', undefined, '堡垒机隧道协商失败');
    case 'E-RDP-GATEWAY-AUTH-REQUIRED':
      return t('rdp.rdpcertificatepreflightpolic.3ac7ad', undefined, '堡垒机需要认证后才能检查目标证书');
    case 'E-RDP-GATEWAY-AUTH':
      return t('rdp.rdpcertificatepreflightpolic.2f14c6', undefined, '堡垒机认证配置无效');
    case 'E-RDP-NEGOTIATION':
      return t('rdp.rdpcertificatepreflightpolic.322686', undefined, '目标 RDP 协商失败');
    case 'E-RDP-TARGET-DNS':
      return t('rdp.rdpcertificatepreflightpolic.62b519', undefined, '目标 RDP 地址解析失败');
    case 'E-RDP-TARGET-TCP':
      return t('rdp.rdpcertificatepreflightpolic.2dbbc8', undefined, '目标 RDP 连接失败');
    case 'E-RDP-TARGET-TIMEOUT':
      return t('rdp.rdpcertificatepreflightpolic.2737e2', undefined, '目标 RDP 连接超时');
    case 'E-RDP-TARGET-TLS':
      return t('rdp.rdpcertificatepreflightpolic.9cf7f9', undefined, '目标 RDP TLS 检查失败');
    case 'E-RDP-TARGET-CERT':
      return t('rdp.rdpcertificatepreflightpolic.76da59', undefined, '目标 RDP 证书检查失败');
    case 'E-RDP-BASTION-UNSUPPORTED':
      return t('rdp.rdpcertificatepreflightpolic.a48f2b', undefined, '堡垒机类型暂不支持');
    case 'E-RDP-GATEWAY-AWARE-UNAVAILABLE':
      return t('rdp.rdpcertificatepreflightpolic.512dba', undefined, '网关证书预检不可用');
    case 'E-RDP-ENDPOINT':
      return t('rdp.rdpcertificatepreflightpolic.ec2551', undefined, 'RDP 连接地址配置无效');
    case 'E-RDP-CERT-ROUTE-STALE':
      return t('rdp.rdpcertificatepreflightpolic.1fa980', undefined, 'RDP 线路已变化，需要重新检查证书');
    case 'E-RDP-CERT-PERSIST':
      return t('rdp.rdpcertificatepreflightpolic.264ff9', undefined, 'RDP 证书信任保存失败');
    case 'E-RDP-PREFLIGHT-NAPI':
    case 'E-RDP-PREFLIGHT-EXCEPTION':
      return t('rdp.rdpcertificatepreflightpolic.617b0f', undefined, 'RDP 证书预检失败');
    default:
      if (stage === 'endpoint') {
        return t('rdp.rdpcertificatepreflightpolic.0223ab', undefined, 'RDP 预检地址检查失败');
      }
      if (stage === 'gateway') {
        return t('rdp.rdpcertificatepreflightpolic.270c2d', undefined, '堡垒机 TLS 检查失败');
      }
      if (stage === 'tunnel') {
        return t('rdp.rdpcertificatepreflightpolic.6f8e3b', undefined, '堡垒机隧道协商失败');
      }
      if (stage === 'negotiation') {
        return t('rdp.rdpcertificatepreflightpolic.322686', undefined, '目标 RDP 协商失败');
      }
      return t('rdp.rdpcertificatepreflightpolic.76da59', undefined, '目标 RDP 证书检查失败');
  }
}

/** Keep the requested Gateway policy separate from observed wire evidence. */
export function rdpGatewayTransportSummary(
  requested: string,
  negotiated: string
): string {
  const requestedValue: string = requested.trim() !== '' ? requested.trim() : 'auto';
  const observed: string = negotiated === 'http' || negotiated === 'rpc' ||
    negotiated === 'websocket' ? negotiated : 'unknown';
  const observedLabel: string = observed === 'unknown' ? t('rdp.rdpcertificatepreflightpolic.00c46d', undefined, '未观测') : observed;
  return t('rdp.rdpcertificatepreflightpolic.7b0890', undefined, '网关传输策略：请求 ') + requestedValue + t('rdp.rdpcertificatepreflightpolic.457940', undefined, ' · 实际 ') + observedLabel;
}

export function rdpCertificateLegacyProbeStage(errorCode: number): string {
  switch (errorCode) {
    case -10:
    case -11:
      return 'endpoint';
    case -12:
      return 'target_tcp';
    case -13:
      return 'negotiation';
    case -14:
      return 'target_tcp';
    case -18:
    case -19:
    case -20:
    case -21:
      return 'negotiation';
    case -17:
    case -25:
      return 'target_cert';
    default:
      return 'target';
  }
}

export function rdpCertificateLegacyProbeErrorCode(errorCode: number): string {
  switch (errorCode) {
    case -10:
      return 'E-RDP-ENDPOINT';
    case -11:
      return 'E-RDP-TARGET-DNS';
    case -12:
      return 'E-RDP-TARGET-TCP';
    case -13:
      return 'E-RDP-NEGOTIATION';
    case -14:
      return 'E-RDP-TARGET-TIMEOUT';
    case -18:
    case -19:
    case -20:
    case -21:
      return 'E-RDP-NEGOTIATION';
    case -17:
    case -25:
      return 'E-RDP-TARGET-CERT';
    default:
      return 'E-RDP-TARGET-TLS';
  }
}

export interface RdpCertificateTrustView {
  trustMode: number;
  savedFingerprintSha256: string;
  routeBound?: boolean;
  savedAllowUntrustedRoot?: boolean;
  savedAllowHostMismatch?: boolean;
}

export function classifyRdpCertificateProbe(
  probe: RdpCertificateProbeView,
  trust: RdpCertificateTrustView
): RdpCertificatePreflightState {
  if ((probe.riskFlags || []).indexOf('CERTIFICATE_CHANGED') >= 0) {
    return RdpCertificatePreflightState.CERTIFICATE_CHANGED;
  }
  if (!probe.ok || probe.fingerprintSha256.length === 0) {
    if (probe.preflightStatus === RDP_PREFLIGHT_INCONCLUSIVE ||
      probe.requiresUserDecision === true || (probe.riskFlags || []).length > 0) {
      // A populated risk list is an observation, even when an older/native
      // probe reports its status as unavailable. Keep it user-decidable so
      // the real FreeRDP callback can evaluate the live endpoint.
      return RdpCertificatePreflightState.TRUST_FIRST_TIME;
    }
    return RdpCertificatePreflightState.ERROR;
  }
  const certificateTimeState: string = rdpCertificateValidityState(
    probe.notBeforeMs ?? 0, probe.notAfterMs ?? 0);
  if (trust.trustMode === RDP_CERTIFICATE_EXPLICIT_TRUST_MODE && trust.savedFingerprintSha256.length > 0) {
    if (trust.routeBound !== true) {
      return RdpCertificatePreflightState.TRUST_FIRST_TIME;
    }
    if (trust.savedFingerprintSha256 !== probe.fingerprintSha256) {
      return RdpCertificatePreflightState.CERTIFICATE_CHANGED;
    }
    if (probe.hostMismatch && trust.savedAllowHostMismatch !== true) {
      return RdpCertificatePreflightState.TRUST_FIRST_TIME;
    }
    if (!probe.rootTrusted && trust.savedAllowUntrustedRoot !== true) {
      return RdpCertificatePreflightState.TRUST_FIRST_TIME;
    }
    if (certificateTimeState !== 'valid') {
      return RdpCertificatePreflightState.TRUST_FIRST_TIME;
    }
    return RdpCertificatePreflightState.TRUSTED_MATCH;
  }
  return RdpCertificatePreflightState.TRUST_FIRST_TIME;
}

export function rdpCertificateWarningMessage(
  hostLabel: string,
  rootTrusted: boolean,
  hostMismatch: boolean,
  riskFlags: string[] = []
): string {
  let message: string = t('rdp.rdpcertificatepreflightpolic.a73f64', undefined, '你正在连接到 RDP 主机「') + hostLabel + t('common.punct.quote_stop', undefined, '」。');
  if (riskFlags.indexOf('CERTIFICATE_METADATA_UNAVAILABLE') >= 0) {
    message += t('rdp.rdpcertificatepreflightpolic.329768', undefined, '证书元数据不完整，无法验证证书链和时间。');
  } else if (!rootTrusted) {
    message += t('rdp.rdpcertificatepreflightpolic.7d6152', undefined, '无法将证书反向验证到根证书。你的连接可能不安全。是否要继续？');
  } else {
    message += t('rdp.rdpcertificatepreflightpolic.8170c8', undefined, '此证书已通过根证书验证。是否继续连接？');
  }
  if (hostMismatch) {
    message += t('rdp.rdpcertificatepreflightpolic.9eca28', undefined, '证书名称与当前主机不匹配。');
  }
  if (riskFlags.indexOf('LEGACY_TLS') >= 0) {
    message += t('rdp.rdpcertificatepreflightpolic.8267e3', undefined, '这台电脑只支持旧版 TLS（常见于未更新的 Windows 7 / Server 2008 R2），连接的加密强度较低。') +
      t('rdp.rdpcertificatepreflightpolic.e0ca92', undefined, '选择「继续」或「信任」，表示你同意为这台电脑降低 TLS 安全要求。');
  }
  return message;
}

/**
 * Legacy TLS (TLS 1.0/1.1, security level 0) is used only after the user
 * agreed: on the certificate sheet now, or earlier for this route.
 */
export function shouldAllowRdpLegacyTls(riskFlags: string[], userApproved: boolean, consentStored: boolean): boolean {
  return riskFlags.indexOf('LEGACY_TLS') >= 0 && (userApproved || consentStored);
}

/** A trusted certificate still stops for the user when the host needs legacy TLS nobody agreed to. */
export function rdpLegacyTlsNeedsDecision(riskFlags: string[], consentStored: boolean): boolean {
  return riskFlags.indexOf('LEGACY_TLS') >= 0 && !consentStored;
}

export function shouldRequireRdpCertificateConfirmation(
  state: RdpCertificatePreflightState
): boolean {
  return state === RdpCertificatePreflightState.TRUST_FIRST_TIME ||
    state === RdpCertificatePreflightState.CERTIFICATE_CHANGED;
}

export function shouldPersistRdpCertificateTrust(
  decision: RdpCertificatePreflightDecision
): boolean {
  return decision === RdpCertificatePreflightDecision.TRUST;
}

export function rdpCertificateRouteDelayMsAfterSheetClose(): number {
  return 0;
}

export function shouldRouteRdpCertificateAfterSheetDisappear(sheetVisible: boolean): boolean {
  return sheetVisible;
}

export function shouldShowRdpCertificateProbeSheetBeforeProbe(
  trustMode: number,
  savedFingerprintSha256: string,
  routeBound: boolean = false
): boolean {
  return trustMode !== RDP_CERTIFICATE_EXPLICIT_TRUST_MODE ||
    savedFingerprintSha256.length === 0 || !routeBound;
}
