import { t } from './i18n/I18nService';

export type HostAuthPopupProtocol = 'rustdesk' | 'ssh' | 'vnc' | 'rdp';

export type HostAuthPopupMode =
  'rustdesk_auth' |
  'ssh_auth' |
  'vnc_tls_probe' |
  'vnc_plaintext' |
  'rdp_direct_preflight' |
  'unsupported';

export type HostAuthPopupReasonCode =
  'ready' |
  'rustdesk_password_missing' |
  'rustdesk_request_approval' |
  'ssh_untrusted_first_connect' |
  'vnc_tls_untrusted' |
  'vnc_plaintext_risk' |
  'vnc_secure_only_rsa_aes' |
  'vnc_apple_hp_direct' |
  'rdp_direct_only' |
  'rdp_gateway_unsupported' |
  'rdp_global_skip_on' |
  'unsupported_protocol';

export const HOST_AUTH_POPUP_SCHEMA_VERSION: number = 1;
export const HOST_AUTH_POPUP_PREFS_NAME: string = 'HostAuthPopupPrefs';
export const HOST_AUTH_POPUP_MAX_PAYLOAD_BYTES: number = 512;
export const HOST_AUTH_POPUP_MAX_ROUTE_BINDING_LEN: number = 256;

export interface HostAuthPopupRecord {
  version: number;
  suppressPopup: boolean;
  routeBindingFingerprint: string;
  acknowledgedRiskAtMs: number;
  updatedAtMs: number;
}

export interface HostAuthPopupEligibility {
  configurable: boolean;
  mode: HostAuthPopupMode;
  requiresRiskConfirm: boolean;
  requiresRouteBinding: boolean;
  readyNow: boolean;
  reasonCode: HostAuthPopupReasonCode;
}

export interface RustDeskAuthPopupBypassInput {
  protocol: string;
  directEnabled: boolean;
  authMode: string;
  passwordPresent: boolean;
  passwordConfigured: boolean;
  hasPendingDraft: boolean;
  record: HostAuthPopupRecord;
}

export interface SshAuthPopupBypassInput {
  protocol: string;
  record: HostAuthPopupRecord;
}

export interface VncPlaintextBypassInput {
  tlsRequired: boolean;
  securityPolicy: string;
  isAppleHp: boolean;
  endpointBindingFingerprint: string;
  record: HostAuthPopupRecord;
}

export interface RdpPreflightSkipInput {
  globalSkipEnabled: boolean;
  endpointMode: string;
  routeIdentity: string;
  record: HostAuthPopupRecord;
}

export function defaultHostAuthPopupRecord(): HostAuthPopupRecord {
  return {
    version: HOST_AUTH_POPUP_SCHEMA_VERSION,
    suppressPopup: false,
    routeBindingFingerprint: '',
    acknowledgedRiskAtMs: 0,
    updatedAtMs: 0
  };
}

export function isHostAuthPopupProtocol(value: string): boolean {
  return value === 'rustdesk' || value === 'ssh' || value === 'vnc' || value === 'rdp';
}

export function normalizeHostAuthPopupOwner(ownerScopeId: string): string {
  const trimmed: string = ownerScopeId.trim();
  return trimmed.length > 0 ? trimmed : 'device-local';
}

export function canonicalHostAuthPopupId(protocol: HostAuthPopupProtocol, rawHostId: string): string {
  const trimmed: string = rawHostId.trim();
  if (trimmed.length === 0) { return ''; }
  if (protocol === 'vnc' && trimmed.startsWith('vnc:')) {
    return trimmed.substring(4).trim();
  }
  return trimmed;
}

export function hostAuthPopupOwnerPrefix(ownerScopeId: string): string {
  return 'v1|' + normalizeHostAuthPopupOwner(ownerScopeId) + '|';
}

export function hostAuthPopupStorageKey(
  ownerScopeId: string,
  protocol: HostAuthPopupProtocol,
  rawHostId: string
): string {
  const canonicalId: string = canonicalHostAuthPopupId(protocol, rawHostId);
  if (canonicalId.length === 0) { return ''; }
  return hostAuthPopupOwnerPrefix(ownerScopeId) + protocol + ':' + canonicalId;
}

function finiteNonNegativeInt(value: Object | undefined): number {
  if (typeof value !== 'number') { return 0; }
  const n: number = value as number;
  if (!Number.isFinite(n) || n < 0) { return 0; }
  return Math.trunc(n);
}

function sanitizedRouteBinding(value: Object | undefined): string {
  if (typeof value !== 'string') { return ''; }
  const trimmed: string = (value as string).trim();
  if (trimmed.length === 0 || trimmed.length > HOST_AUTH_POPUP_MAX_ROUTE_BINDING_LEN) {
    return '';
  }
  return trimmed;
}

export function normalizeHostAuthPopupRecord(value: Object | null | undefined): HostAuthPopupRecord {
  if (value === null || value === undefined || Array.isArray(value) || typeof value !== 'object') {
    return defaultHostAuthPopupRecord();
  }
  const obj: Record<string, Object> = value as Record<string, Object>;
  if (obj['version'] !== HOST_AUTH_POPUP_SCHEMA_VERSION ||
    typeof obj['suppressPopup'] !== 'boolean') {
    return defaultHostAuthPopupRecord();
  }
  return {
    version: HOST_AUTH_POPUP_SCHEMA_VERSION,
    suppressPopup: obj['suppressPopup'] as boolean,
    routeBindingFingerprint: sanitizedRouteBinding(obj['routeBindingFingerprint']),
    acknowledgedRiskAtMs: finiteNonNegativeInt(obj['acknowledgedRiskAtMs']),
    updatedAtMs: finiteNonNegativeInt(obj['updatedAtMs'])
  };
}

export function parseHostAuthPopupRecord(payload: string): HostAuthPopupRecord {
  if (payload.length === 0 || payload.length > HOST_AUTH_POPUP_MAX_PAYLOAD_BYTES) {
    return defaultHostAuthPopupRecord();
  }
  try {
    return normalizeHostAuthPopupRecord(JSON.parse(payload) as Object);
  } catch (_err) {
    return defaultHostAuthPopupRecord();
  }
}

export function serializeHostAuthPopupRecord(record: HostAuthPopupRecord): string {
  const normalized: HostAuthPopupRecord = normalizeHostAuthPopupRecord(record as Object);
  return JSON.stringify(normalized);
}

export function createHostAuthPopupRecord(
  suppressPopup: boolean,
  routeBindingFingerprint: string = '',
  acknowledgedRiskAtMs: number = 0,
  nowMs: number = Date.now()
): HostAuthPopupRecord {
  if (!suppressPopup) {
    return defaultHostAuthPopupRecord();
  }
  const raw: HostAuthPopupRecord = {
    version: HOST_AUTH_POPUP_SCHEMA_VERSION,
    suppressPopup: true,
    routeBindingFingerprint: routeBindingFingerprint.trim(),
    acknowledgedRiskAtMs: acknowledgedRiskAtMs > 0 ? Math.trunc(acknowledgedRiskAtMs) : 0,
    updatedAtMs: Number.isFinite(nowMs) && nowMs > 0 ? Math.trunc(nowMs) : 0
  };
  return normalizeHostAuthPopupRecord(raw as Object);
}

/**
 * Evaluates whether a persisted opt-out record is currently active.
 * Any missing/mismatched route binding or missing risk acknowledgement fails closed (false).
 */
export function isHostAuthPopupRecordEffective(
  record: HostAuthPopupRecord,
  requiredRouteBinding: string = '',
  requireRiskAck: boolean = false
): boolean {
  const normalized: HostAuthPopupRecord = normalizeHostAuthPopupRecord(record as Object);
  if (!normalized.suppressPopup) { return false; }
  const requiredBinding: string = requiredRouteBinding.trim();
  if (requiredBinding.length > 0 && normalized.routeBindingFingerprint !== requiredBinding) {
    return false;
  }
  if (requireRiskAck && normalized.acknowledgedRiskAtMs <= 0) {
    return false;
  }
  return true;
}

/**
 * RustDesk: bypasses the interactive sheet only when the host is opted out, no
 * unsaved user draft is pending, and either a readable password is stored or
 * relay request_approval mode is configured. Direct mode requires a password.
 */
export function canRustDeskBypassAuthPopup(input: RustDeskAuthPopupBypassInput): boolean {
  if (input.protocol !== 'rustdesk') { return false; }
  if (!isHostAuthPopupRecordEffective(input.record)) { return false; }
  if (input.hasPendingDraft) { return false; }
  if (input.directEnabled) {
    return input.passwordPresent;
  }
  if (input.authMode === 'request_approval') {
    return true;
  }
  return input.passwordPresent;
}

/**
 * SSH: headless preflight runs the exact native connection & host-key checks
 * and immediately escalates to SshConnectionPreflightSheet on any interactive
 * prompt (first-time/changed host key, passphrase, missing key, KBI/MFA, tunnel).
 */
export function canSshUseHeadlessPreflight(input: SshAuthPopupBypassInput): boolean {
  return input.protocol === 'ssh' && isHostAuthPopupRecordEffective(input.record);
}

/**
 * VNC TLS: skips showing the initial PROBING sheet only when this device already
 * has a locally confirmed matching trust record and the host opted out.
 */
export function canVncBypassTrustedTlsProbeSheet(
  tlsRequired: boolean,
  pinConfirmed: boolean,
  record: HostAuthPopupRecord
): boolean {
  return tlsRequired && pinConfirmed && isHostAuthPopupRecordEffective(record);
}

/**
 * VNC Plaintext: never allowed for Apple HP, TLS hosts, or `secure_only`.
 * Requires both exact endpoint binding match and explicit risk acknowledgement.
 */
export function canVncBypassPlaintextConfirm(input: VncPlaintextBypassInput): boolean {
  if (input.isAppleHp || input.tlsRequired) { return false; }
  if (input.securityPolicy === 'secure_only') { return false; }
  const binding: string = input.endpointBindingFingerprint.trim();
  if (binding.length === 0) { return false; }
  return isHostAuthPopupRecordEffective(input.record, binding, true);
}

/**
 * RDP: per-host preflight skip is restricted strictly to direct TCP routes
 * (`direct_rdp` / `transparent_tcp_rdp`) and bound to the current route identity.
 * FreeRDP's live certificate verification callback remains authoritative.
 */
export function canRdpBypassCertificatePreflightForHost(input: RdpPreflightSkipInput): boolean {
  if (input.endpointMode !== 'direct_rdp' && input.endpointMode !== 'transparent_tcp_rdp') {
    return false;
  }
  if (input.globalSkipEnabled) { return true; }
  const routeId: string = input.routeIdentity.trim();
  if (routeId.length === 0) { return false; }
  return isHostAuthPopupRecordEffective(input.record, routeId, false);
}

export function evaluateRustDeskAuthPopupEligibility(
  directEnabled: boolean,
  authMode: string,
  passwordConfigured: boolean
): HostAuthPopupEligibility {
  if (!directEnabled && authMode === 'request_approval') {
    return {
      configurable: true,
      mode: 'rustdesk_auth',
      requiresRiskConfirm: false,
      requiresRouteBinding: false,
      readyNow: true,
      reasonCode: 'rustdesk_request_approval'
    };
  }
  return {
    configurable: true,
    mode: 'rustdesk_auth',
    requiresRiskConfirm: false,
    requiresRouteBinding: false,
    readyNow: passwordConfigured,
    reasonCode: passwordConfigured ? 'ready' : 'rustdesk_password_missing'
  };
}

export function evaluateSshAuthPopupEligibility(hostKeyTrusted: boolean): HostAuthPopupEligibility {
  return {
    configurable: true,
    mode: 'ssh_auth',
    requiresRiskConfirm: false,
    requiresRouteBinding: false,
    readyNow: hostKeyTrusted,
    reasonCode: hostKeyTrusted ? 'ready' : 'ssh_untrusted_first_connect'
  };
}

export function evaluateVncAuthPopupEligibility(
  isAppleHp: boolean,
  tlsRequired: boolean,
  securityPolicy: string,
  pinConfirmed: boolean
): HostAuthPopupEligibility {
  if (isAppleHp) {
    return {
      configurable: false,
      mode: 'unsupported',
      requiresRiskConfirm: false,
      requiresRouteBinding: false,
      readyNow: false,
      reasonCode: 'vnc_apple_hp_direct'
    };
  }
  if (tlsRequired) {
    return {
      configurable: true,
      mode: 'vnc_tls_probe',
      requiresRiskConfirm: false,
      requiresRouteBinding: false,
      readyNow: pinConfirmed,
      reasonCode: pinConfirmed ? 'ready' : 'vnc_tls_untrusted'
    };
  }
  if (securityPolicy === 'secure_only') {
    return {
      configurable: false,
      mode: 'unsupported',
      requiresRiskConfirm: false,
      requiresRouteBinding: false,
      readyNow: false,
      reasonCode: 'vnc_secure_only_rsa_aes'
    };
  }
  return {
    configurable: true,
    mode: 'vnc_plaintext',
    requiresRiskConfirm: true,
    requiresRouteBinding: true,
    readyNow: true,
    reasonCode: 'vnc_plaintext_risk'
  };
}

export function evaluateRdpAuthPopupEligibility(
  endpointMode: string,
  globalSkipEnabled: boolean
): HostAuthPopupEligibility {
  if (endpointMode !== 'direct_rdp' && endpointMode !== 'transparent_tcp_rdp') {
    return {
      configurable: false,
      mode: 'unsupported',
      requiresRiskConfirm: false,
      requiresRouteBinding: false,
      readyNow: false,
      reasonCode: 'rdp_gateway_unsupported'
    };
  }
  return {
    configurable: true,
    mode: 'rdp_direct_preflight',
    requiresRiskConfirm: false,
    requiresRouteBinding: true,
    readyNow: true,
    reasonCode: globalSkipEnabled ? 'rdp_global_skip_on' : 'rdp_direct_only'
  };
}

export function hostAuthPopupSummary(suppressedCount: number, revision?: number): string {
  const count: number = Number.isFinite(suppressedCount) && suppressedCount > 0 ?
    Math.trunc(suppressedCount) : 0;
  if (count === 0) {
    return t('settings.hostauthpopup.summary_default', undefined, '全部按默认弹出 · 仅本机', revision);
  }
  return t('settings.hostauthpopup.summary_count',
    [{ key: 'count', value: count.toString() }],
    '已对 {count} 台主机关闭 · 仅本机', revision);
}
