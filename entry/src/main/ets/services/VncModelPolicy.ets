import { VncRecord } from '../model/VncRecord';
import { MeshHostRouteKind, MeshLinkTargetMode, MeshRoutePreference } from '../model/RemoteHost';
import { vncCanonicalJson, vncPayloadHashSha256, VNC_SCHEMA_VERSION } from './VncRecordPolicy';
import {
  EndpointAddressResult,
  endpointTransportHost,
  parseEndpointFields
} from './EndpointAddressPolicy';
import { t } from './i18n/I18nService';

export type VncTransport = 'direct_tcp' | 'ultravnc_repeater' | 'websocket_gateway' | 'ssh_tunnel';
export type VncRepeaterMode = 'mode2' | 'mode12';
export type VncScalingMode = 'fit' | 'integer' | 'one_to_one' | 'pan';
/** `standard` is RFB; `apple_hp` is Mac high performance (Apple Screen Sharing H.264, Pro). */
export type VncConnectionMode = 'standard' | 'apple_hp';
export type VncSecurityPolicy = 'secure_only' | 'trusted_network' | 'allow_plaintext';
export type VncDisplayScaleMode = 'fit' | '100' | 'integer' | 'custom';
export type VncImageQualityPreset = 'speed' | 'balanced' | 'quality' | 'custom';
export type VncPreferredEncoding = 'auto' | 'zrle' | 'hextile' | 'tight' | 'raw';
export type VncColorDepth = 'auto' | '32' | '16' | '8';
export type VncLocalCursorMode = 'auto' | 'arrow' | 'circle' | 'hidden';

export interface VncSettingsValues {
  defaultTransport: VncTransport;
  defaultPort: number;
  connectTimeoutMs: number;
  authTimeoutMs: number;
  firstFrameTimeoutMs: number;
  viewOnly: boolean;
  /** 0=touchpad, 1=direct touch, 2=keyboard/mouse. */
  controlMode: number;
  showDiagnostics: boolean;
  scalingMode: VncScalingMode;
  displayScaleMode: VncDisplayScaleMode;
  customScalePercent: number;
  imageQualityPreset: VncImageQualityPreset;
  preferredEncoding: VncPreferredEncoding;
  colorDepth: VncColorDepth;
  frameRateLimit: number;
  jpegQuality: number;
  jpegEnabled: boolean;
  localCursorMode: VncLocalCursorMode;
  touchpadSpeed: number;
  reverseWheel: boolean;
  swapMouseButtons: boolean;
  diagnosticsExpanded: boolean;
  diagnosticsRefreshMs: number;
  diagnosticsMetricMask: number;
  clipboardEnabled: boolean;
  securityPolicy: VncSecurityPolicy;
  defaultGatewayId: string;
  repeaterMode: VncRepeaterMode;
  syncPreferences: boolean;
  syncHosts: boolean;
  syncGateways: boolean;
  syncSecrets: boolean;
  syncTrust: boolean;
}

export interface VncHostValues {
  label: string;
  host: string;
  port: number;
  username: string;
  gatewayId: string;
  transport: VncTransport;
  repeaterMode: VncRepeaterMode;
  rememberPassword: boolean;
  viewOnly: boolean;
  /** False inherits VNC display settings; true preserves this host's scalingMode. */
  displayOverrideEnabled: boolean;
  scalingMode: VncScalingMode;
  clipboardEnabled: boolean;
  securityPolicy: VncSecurityPolicy;
  tls: boolean;
  /** UI lock metadata stays in the VNC host payload, never remotehosts. */
  locked: boolean;
  lockType: number;
  /** Absent means `standard`; older payloads and older app versions keep RFB. */
  connectionMode?: VncConnectionMode;
  /** Mac high performance only: ask for HEVC 4:4:4 (画质优先) instead of H.264. Absent means H.264. */
  appleHevc444?: boolean;
  /** Mac high performance only: keep the Mac's sound on the Mac. Absent means the Mac's audio plays here. */
  appleAudioMuted?: boolean;
  /** Mac high performance only: show the Mac's own screen instead of a display that follows this window. */
  appleFixedResolution?: boolean;
  /**
   * 虚拟组网 link (contract MeshHostLink). Absent on a save keeps the stored link, so editors that do not know it
   * never clear it. The profile hint is this device's profile id and lives in the local personalization payload.
   */
  meshLinkKind?: MeshHostRouteKind;
  meshPeerId?: string;
  meshAddress?: string;
  meshPeerName?: string;
  meshRoutePreference?: MeshRoutePreference;
  meshProfileHint?: string;
  meshTargetMode?: MeshLinkTargetMode;
  meshSubnetCidr?: string;
  /** Serialized HostWakeConfig; '' or absent = never configured. */
  wakeOnLan?: string;
  /** The proxy profile of the proxy route (contract 10.9); synced, written only when set. */
  proxyProfileId?: string;
}

export interface VncGatewayValues {
  label: string;
  transport: VncTransport;
  host: string;
  port: number;
  path: string;
  repeaterMode: VncRepeaterMode;
  targetId: string;
  tls: boolean;
  enabled: boolean;
}

/**
 * Non-authoritative certificate metadata retained for the trust manager.
 * The endpoint binding and SHA-256 fingerprint remain the only trust inputs;
 * these fields are bounded display data and never contain a PEM or chain.
 */
export interface VncTrustCertificateMetadata {
  endpointLabel: string;
  commonName: string;
  subject: string;
  issuer: string;
  notBeforeMs: number;
  notAfterMs: number;
  rootTrusted: boolean;
  hostMismatch: boolean;
}

export function defaultVncSettings(controlMode: number = 0): VncSettingsValues {
  return {
    defaultTransport: 'direct_tcp', defaultPort: 5900, connectTimeoutMs: 10000,
    authTimeoutMs: 15000, firstFrameTimeoutMs: 15000, viewOnly: false,
    controlMode: controlMode === 2 ? 2 : 0,
    showDiagnostics: false, scalingMode: 'fit', displayScaleMode: 'fit',
    customScalePercent: 100, imageQualityPreset: 'balanced', preferredEncoding: 'auto',
    colorDepth: 'auto', frameRateLimit: 30, jpegQuality: 6, jpegEnabled: false,
    localCursorMode: 'auto', touchpadSpeed: 100, reverseWheel: false,
    swapMouseButtons: false, diagnosticsExpanded: false, diagnosticsRefreshMs: 500,
    diagnosticsMetricMask: 63,
    clipboardEnabled: false, securityPolicy: 'secure_only', defaultGatewayId: '',
    repeaterMode: 'mode12', syncPreferences: true, syncHosts: true, syncGateways: true,
    syncSecrets: false, syncTrust: false
  };
}

export function validVncPort(port: number): boolean {
  return Number.isSafeInteger(port) && port >= 1 && port <= 65535;
}

function vncNetworkEndpoint(host: string, port: number): EndpointAddressResult {
  return parseEndpointFields(host, port);
}

export function canonicalVncNetworkHost(host: string, port: number): string {
  const parsed: EndpointAddressResult = vncNetworkEndpoint(host, port);
  return parsed.ok ? endpointTransportHost(parsed.endpoint) : host;
}

/** Interface-scoped link-local endpoints are valid only on this device. */
export function vncNetworkEndpointRequiresLocalStorage(host: string, port: number): boolean {
  const parsed: EndpointAddressResult = vncNetworkEndpoint(host, port);
  return parsed.ok && parsed.endpoint.scopeKind === 'interface';
}

export function vncHostRequiresLocalStorage(values: VncHostValues): boolean {
  return values.transport === 'direct_tcp' &&
    vncNetworkEndpointRequiresLocalStorage(values.host, values.port);
}

export function vncGatewayRequiresLocalStorage(values: VncGatewayValues): boolean {
  return vncNetworkEndpointRequiresLocalStorage(values.host, values.port);
}

function appendVncEndpointError(errors: string[], label: string, host: string, port: number): void {
  const parsed: EndpointAddressResult = vncNetworkEndpoint(host, port);
  if (!parsed.ok) {
    errors.push(parsed.error === 'invalid_port' ? label + t('vnc.vncmodelpolicy.8f1a75', undefined, '端口必须在 1-65535 之间') :
      label + t('vnc.vncmodelpolicy.5ce083', undefined, '必须是有效的域名、IPv4 或 IPv6 地址'));
  }
}

export function vncHostIsAppleHp(values: VncHostValues): boolean {
  return values.connectionMode === 'apple_hp';
}

/** Only `apple_hp` is kept; any other stored value reads as standard RFB. */
export function vncConnectionModeFromPayload(value: Object | undefined): VncConnectionMode {
  return value === 'apple_hp' ? 'apple_hp' : 'standard';
}

/** Mac high performance is direct TCP with a Mac account; Apple encrypts control and media itself. */
export function validateVncAppleHpHost(values: VncHostValues): string[] {
  const errors: string[] = [];
  if (values.label.trim() === '') { errors.push(t('vnc.vncmodelpolicy.8b9388', undefined, '主机名称不能为空')); }
  appendVncEndpointError(errors, t('vnc.vncaddflow.fbf3ea', undefined, 'Mac 地址'), values.host, values.port);
  if (validVncPort(values.port) && values.port >= 65535) { errors.push(t('vnc.vncmodelpolicy.720849', undefined, '端口必须在 1-65534 之间（视频使用下一个端口）')); }
  if (values.transport !== 'direct_tcp' || values.gatewayId.trim() !== '' || values.tls) {
    errors.push(t('vnc.vncmodelpolicy.5b524b', undefined, 'Mac 高性能只支持直连'));
  }
  const username: string = values.username.trim();
  if (username === '') { errors.push(t('vnc.vncaddflow.9bf62b', undefined, '请填写 Mac 用户名')); }
  else if (vncUtf8ByteLength(username) > VNC_MAC_USERNAME_MAX_BYTES) { errors.push(t('vnc.vncmodelpolicy.d4fa23', undefined, 'Mac 用户名过长（最多 63 字节）')); }
  return errors;
}

export function validateVncHost(values: VncHostValues): string[] {
  if (vncHostIsAppleHp(values)) { return validateVncAppleHpHost(values); }
  const errors: string[] = [];
  if (values.label.trim() === '') { errors.push(t('vnc.vncmodelpolicy.8c27bf', undefined, 'VNC 主机名称不能为空')); }
  if (values.transport === 'direct_tcp') {
    appendVncEndpointError(errors, t('vnc.vncmodelpolicy.f9aa88', undefined, 'VNC 主机地址'), values.host, values.port);
  } else {
    if (values.host.trim() === '') { errors.push(t('vnc.vncmodelpolicy.5c4e37', undefined, 'VNC Repeater 目标 ID 不能为空')); }
    if (!validVncPort(values.port)) { errors.push(t('vnc.vncaddflow.8fce1d', undefined, 'VNC 端口必须在 1-65535 之间')); }
  }
  if (values.gatewayId.trim() !== '' && values.transport === 'direct_tcp') {
    errors.push(t('vnc.vncmodelpolicy.b42532', undefined, 'TCP 直连不能绑定网关'));
  }
  if (values.transport !== 'direct_tcp' && values.gatewayId.trim() === '') {
    errors.push(t('vnc.vncmodelpolicy.349425', undefined, '使用 VNC 网关连接时必须选择一个 VNC 网关'));
  }
  // Apple Remote Desktop carries at most 63 username bytes in its 64-byte slot.
  if (vncUtf8ByteLength(values.username.trim()) > VNC_MAC_USERNAME_MAX_BYTES) {
    errors.push(t('vnc.vncmodelpolicy.d4fa23', undefined, 'Mac 用户名过长（最多 63 字节）'));
  }
  return errors;
}

export const VNC_MAC_USERNAME_MAX_BYTES: number = 63;

/** UTF-8 byte length without TextEncoder (strict ArkTS, host-test friendly). */
export function vncUtf8ByteLength(value: string): number {
  let bytes: number = 0;
  for (let index: number = 0; index < value.length; index++) {
    const code: number = value.charCodeAt(index);
    if (code < 0x80) { bytes += 1; }
    else if (code < 0x800) { bytes += 2; }
    else if (code >= 0xD800 && code <= 0xDBFF && index + 1 < value.length) { bytes += 4; index++; }
    else { bytes += 3; }
  }
  return bytes;
}

export function validateVncGateway(values: VncGatewayValues): string[] {
  const errors: string[] = [];
  if (values.label.trim() === '') { errors.push(t('vnc.vncmodelpolicy.37d3c8', undefined, 'VNC 网关名称不能为空')); }
  appendVncEndpointError(errors, t('vnc.vncmodelpolicy.0481a4', undefined, 'VNC 网关地址'), values.host, values.port);
  if (values.transport === 'websocket_gateway' && values.path.trim() === '') {
    errors.push(t('vnc.vncmodelpolicy.68ecf2', undefined, 'WebSocket 网关必须配置路径'));
  }
  if (values.transport === 'ultravnc_repeater' && values.targetId.trim() === '') {
    errors.push(t('vnc.vncmodelpolicy.c0458b', undefined, 'Repeater 必须配置目标 ID'));
  }
  return errors;
}

export function vncSettingsPayload(values: VncSettingsValues): string {
  const payload: Record<string, Object> = {};
  payload['defaultTransport'] = values.defaultTransport;
  payload['defaultPort'] = values.defaultPort;
  payload['connectTimeoutMs'] = values.connectTimeoutMs;
  payload['authTimeoutMs'] = values.authTimeoutMs;
  payload['firstFrameTimeoutMs'] = values.firstFrameTimeoutMs;
  payload['viewOnly'] = values.viewOnly;
  payload['controlMode'] = values.controlMode;
  payload['showDiagnostics'] = values.showDiagnostics;
  payload['scalingMode'] = values.scalingMode;
  payload['displayScaleMode'] = values.displayScaleMode;
  payload['customScalePercent'] = values.customScalePercent;
  payload['imageQualityPreset'] = values.imageQualityPreset;
  payload['preferredEncoding'] = values.preferredEncoding;
  payload['colorDepth'] = values.colorDepth;
  payload['frameRateLimit'] = values.frameRateLimit;
  payload['jpegQuality'] = values.jpegQuality;
  payload['jpegEnabled'] = values.jpegEnabled;
  payload['localCursorMode'] = values.localCursorMode;
  payload['touchpadSpeed'] = values.touchpadSpeed;
  payload['reverseWheel'] = values.reverseWheel;
  payload['swapMouseButtons'] = values.swapMouseButtons;
  payload['diagnosticsExpanded'] = values.diagnosticsExpanded;
  payload['diagnosticsRefreshMs'] = values.diagnosticsRefreshMs;
  payload['diagnosticsMetricMask'] = values.diagnosticsMetricMask;
  payload['clipboardEnabled'] = values.clipboardEnabled;
  payload['securityPolicy'] = values.securityPolicy;
  payload['defaultGatewayId'] = values.defaultGatewayId;
  payload['repeaterMode'] = values.repeaterMode;
  payload['syncPreferences'] = values.syncPreferences;
  payload['syncHosts'] = values.syncHosts;
  payload['syncGateways'] = values.syncGateways;
  payload['syncSecrets'] = values.syncSecrets;
  payload['syncTrust'] = values.syncTrust;
  return vncCanonicalJson(payload);
}

export function vncHostPayload(values: VncHostValues): string {
  const payload: Record<string, Object> = {};
  payload['label'] = values.label.trim();
  payload['host'] = values.transport === 'direct_tcp' ?
    canonicalVncNetworkHost(values.host, values.port) : values.host.trim();
  payload['port'] = values.port;
  payload['username'] = values.username.trim();
  payload['gatewayId'] = values.gatewayId.trim();
  payload['transport'] = values.transport;
  payload['repeaterMode'] = values.repeaterMode;
  payload['rememberPassword'] = values.rememberPassword;
  payload['viewOnly'] = values.viewOnly;
  payload['displayOverrideEnabled'] = values.displayOverrideEnabled;
  payload['scalingMode'] = values.scalingMode;
  payload['clipboardEnabled'] = values.clipboardEnabled;
  payload['securityPolicy'] = values.securityPolicy;
  payload['tls'] = values.tls;
  payload['locked'] = values.locked;
  payload['lockType'] = values.lockType;
  // Written only for Mac high performance, so standard payloads and their hashes stay unchanged.
  if (vncHostIsAppleHp(values)) { payload['connectionMode'] = 'apple_hp'; }
  if (vncHostIsAppleHp(values) && values.appleHevc444 === true) { payload['appleHevc444'] = true; }
  if (vncHostIsAppleHp(values) && values.appleAudioMuted === true) { payload['appleAudioMuted'] = true; }
  if (vncHostIsAppleHp(values) && values.appleFixedResolution === true) { payload['appleFixedResolution'] = true; }
  // Written only when set, so hosts without a 虚拟组网 link keep the payload (and hash) older versions write.
  if (values.meshLinkKind !== undefined && values.meshLinkKind !== 'direct') { payload['meshLinkKind'] = values.meshLinkKind; }
  if (values.meshPeerId !== undefined && values.meshPeerId !== '') { payload['meshPeerId'] = values.meshPeerId; }
  if (values.meshAddress !== undefined && values.meshAddress !== '') { payload['meshAddress'] = values.meshAddress; }
  if (values.meshPeerName !== undefined && values.meshPeerName !== '') { payload['meshPeerName'] = values.meshPeerName; }
  if (values.meshRoutePreference !== undefined && values.meshRoutePreference !== 'auto') {
    payload['meshRoutePreference'] = values.meshRoutePreference;
  }
  if (values.meshTargetMode === 'subnet') { payload['meshTargetMode'] = 'subnet'; }
  if (values.meshSubnetCidr !== undefined && values.meshSubnetCidr !== '') { payload['meshSubnetCidr'] = values.meshSubnetCidr; }
  if (values.wakeOnLan !== undefined && values.wakeOnLan !== '') { payload['wakeOnLan'] = values.wakeOnLan; }
  if (values.proxyProfileId !== undefined && values.proxyProfileId !== '') { payload['proxyProfileId'] = values.proxyProfileId; }
  return vncCanonicalJson(payload);
}

export function vncGatewayPayload(values: VncGatewayValues): string {
  const payload: Record<string, Object> = {};
  payload['label'] = values.label.trim();
  payload['transport'] = values.transport;
  payload['host'] = canonicalVncNetworkHost(values.host, values.port);
  payload['port'] = values.port;
  payload['path'] = values.path.trim();
  payload['repeaterMode'] = values.repeaterMode;
  payload['targetId'] = values.targetId.trim();
  payload['tls'] = values.tls;
  payload['enabled'] = values.enabled;
  return vncCanonicalJson(payload);
}

export function vncTrustPayload(fingerprintSha256: string, confirmed: boolean, confirmedAt: number,
  ownerType: string, storeIdentityFingerprint: string, endpointBindingFingerprint: string,
  metadata: VncTrustCertificateMetadata | null = null): string {
  const payload: Record<string, Object> = {};
  payload['payloadVersion'] = 2;
  payload['fingerprintSha256'] = fingerprintSha256.trim().toLowerCase();
  payload['confirmed'] = confirmed;
  payload['confirmedAt'] = confirmedAt;
  payload['ownerType'] = ownerType.trim();
  payload['storeIdentityFingerprint'] = storeIdentityFingerprint.trim().toLowerCase();
  payload['endpointBindingFingerprint'] = endpointBindingFingerprint.trim().toLowerCase();
  if (metadata !== null) {
    payload['endpointLabel'] = metadata.endpointLabel.trim();
    payload['commonName'] = metadata.commonName.trim();
    payload['subject'] = metadata.subject.trim();
    payload['issuer'] = metadata.issuer.trim();
    payload['notBeforeMs'] = metadata.notBeforeMs;
    payload['notAfterMs'] = metadata.notAfterMs;
    payload['rootTrusted'] = metadata.rootTrusted;
    payload['hostMismatch'] = metadata.hostMismatch;
  }
  return vncCanonicalJson(payload);
}

export function vncSecretMetadataPayload(secretKind: string, label: string,
  storageMode: string = 'encrypted_v3'): string {
  const payload: Record<string, Object> = {};
  payload['kind'] = secretKind;
  payload['label'] = label.trim();
  payload['storageMode'] = storageMode;
  return vncCanonicalJson(payload);
}

export function finalizeVncRecord(record: VncRecord): VncRecord {
  record.schemaVersion = VNC_SCHEMA_VERSION;
  record.updatedAt = record.updatedAt > 0 ? record.updatedAt : Date.now();
  record.payloadHashSha256 = vncPayloadHashSha256(record.payload);
  return record;
}
