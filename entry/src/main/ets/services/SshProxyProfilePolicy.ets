import { SshJumpHop, SshRoute, SshRouteType, SshRustDeskRoute } from '../types/rdpnapi';
import {
  RustDeskTunnelRouteCheck,
  cloneRustDeskRoutePart,
  isRustDeskTunnelHostId,
  isRustDeskTunnelRouteType,
  validateRustDeskTunnelRoute
} from './rustdesktunnel/RustDeskTunnelRoutePolicy';
import {
  EndpointAddressResult,
  endpointTransportHost,
  parseEndpointFields
} from './EndpointAddressPolicy';
import { t } from './i18n/I18nService';

export const SSH_PROXY_PROFILE_SCHEMA_VERSION: number = 1;
export const SSH_PROXY_ROUTE_SCHEMA_VERSION: number = 1;
export const SSH_PROXY_MAX_JUMP_HOPS: number = 3;
const SSH_PROXY_MAX_TEXT: number = 255;
const SSH_PROXY_MAX_ID: number = 128;
const SSH_PROXY_MAX_TIMEOUT_MS: number = 2147483647;

export type SshProxyHopHostKeyPolicy = 'strict';

/** Durable UI metadata kept parallel to the frozen native hop array. */
export interface SshProxyHopMetadataV1 {
  hopId: string;
  label: string;
  keyId: string;
  hostKeyPolicy: SshProxyHopHostKeyPolicy;
  position: number;
}

/** Durable SSH proxy metadata. Credentials are deliberately not part of this shape. */
export interface SshProxyProfileV1 {
  schemaVersion: 1;
  hostId: string;
  route: SshRoute;
  proxyHost?: string;
  proxyPort?: number;
  proxyUsername?: string;
  proxyAuthRequired?: boolean;
  hopMetadata?: SshProxyHopMetadataV1[];
  updatedAtMs?: number;
}

export interface SshRouteValidationResult {
  valid: boolean;
  code: string;
  message: string;
  route: SshRoute;
}

export interface SshProxyProfileValidationResult {
  valid: boolean;
  code: string;
  message: string;
  profile: SshProxyProfileV1 | null;
}

/** Structural input accepted from the legacy RemoteHost flat fields. */
export interface SshLegacyRemoteHostInput {
  id?: string;
  hostId?: string;
  type?: string;
  sshProxyType?: string;
  host?: string;
  port?: number;
  username?: string;
  proxyUsername?: string;
  sshProxyUsername?: string;
  authMethod?: string;
  sshProxyAuthMethod?: string;
  keyId?: string;
  sshKeyId?: string;
  sshProxyKeyId?: string;
  proxyHost?: string;
  proxyPort?: number;
  jumpHost?: string;
  jumpPort?: number;
  jumpUsername?: string;
  jumpAuthMethod?: string;
  expectedHostKeyRawBase64?: string;
  expectedHostKeyFingerprintSha256?: string;
  sshHostKeyAlgorithm?: string;
  sshHostKeyFingerprintSha256?: string;
  sshHostKeyRawBase64?: string;
  sshJumpHostKeyAlgorithm?: string;
  sshJumpHostKeyFingerprintSha256?: string;
  sshJumpHostKeyRawBase64?: string;
}

const ROUTE_TYPES: SshRouteType[] = [
  'direct', 'http_connect', 'socks5', 'frp_tcp', 'ssh_jump',
  'frp_visitor', 'frp_stcp', 'frp_sudp', 'frp_xtcp', 'rustdesk_port_forward'
];
const PROFILE_KEYS: string[] = [
  'schemaVersion', 'hostId', 'route', 'proxyHost', 'proxyPort', 'proxyUsername',
  'proxyAuthRequired', 'hopMetadata', 'updatedAtMs'
];
const ROUTE_KEYS: string[] = [
  'schemaVersion', 'type', 'endpointHost', 'endpointPort', 'hops', 'controlId', 'connectTimeoutMs', 'rustdesk'
];
const RUSTDESK_PART_KEYS: string[] = [
  'peerId', 'direct', 'serverHost', 'serverPort', 'relayHost', 'relayPort', 'serverKeyMode',
  'targetHost', 'targetPort', 'allowInteractive', 'allowUnverifiedLogin', 'requestApproval'
];
const HOP_KEYS: string[] = [
  'host', 'port', 'username', 'authMethod',
  'expectedHostKeyRawBase64', 'expectedHostKeyFingerprintSha256', 'connectTimeoutMs'
];
const HOP_METADATA_KEYS: string[] = ['hopId', 'label', 'keyId', 'hostKeyPolicy', 'position'];

function isObject(value: Object): boolean {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function hasOwn(value: Object, key: string): boolean {
  return Object.keys(value as Record<string, Object>).indexOf(key) >= 0;
}

function hasOnlyKeys(value: Object, allowed: string[]): boolean {
  const record: Record<string, Object> = value as Record<string, Object>;
  const keys: string[] = Object.keys(record);
  for (let index: number = 0; index < keys.length; index++) {
    if (allowed.indexOf(keys[index]) < 0) { return false; }
  }
  return true;
}

function text(record: Record<string, Object>, key: string, required: boolean = false): string | null {
  if (!hasOwn(record, key)) { return required ? null : ''; }
  return typeof record[key] === 'string' ? (record[key] as string).trim() : null;
}

function validPort(value: Object): boolean {
  return typeof value === 'number' && Number.isFinite(value as number) &&
    Number.isInteger(value as number) && (value as number) >= 1 && (value as number) <= 65535;
}

function validTimeout(value: Object): boolean {
  return typeof value === 'number' && Number.isFinite(value as number) &&
    Number.isInteger(value as number) && (value as number) >= 1 &&
    (value as number) <= SSH_PROXY_MAX_TIMEOUT_MS;
}

function validTimestamp(value: Object): boolean {
  return typeof value === 'number' && Number.isFinite(value as number) &&
    Number.isInteger(value as number) && (value as number) >= 0;
}

function knownRouteType(value: string): boolean {
  return ROUTE_TYPES.indexOf(value as SshRouteType) >= 0;
}

function authMethod(value: string): boolean {
  return value === 'password' || value === 'publickey' || value === 'kbd-interactive';
}

function invalidRoute(code: string, message: string, route: SshRoute): SshRouteValidationResult {
  return { valid: false, code, message, route };
}

function cloneHop(hop: SshJumpHop): SshJumpHop {
  const result: SshJumpHop = {
    host: hop.host, port: hop.port, username: hop.username,
    authMethod: hop.authMethod, connectTimeoutMs: hop.connectTimeoutMs
  };
  if (hop.expectedHostKeyRawBase64 !== undefined) {
    result.expectedHostKeyRawBase64 = hop.expectedHostKeyRawBase64;
  }
  if (hop.expectedHostKeyFingerprintSha256 !== undefined) {
    result.expectedHostKeyFingerprintSha256 = hop.expectedHostKeyFingerprintSha256;
  }
  return result;
}

function cloneRoute(route: SshRoute): SshRoute {
  const result: SshRoute = {
    schemaVersion: route.schemaVersion, type: route.type,
    endpointHost: route.endpointHost, endpointPort: route.endpointPort,
    hops: route.hops.map((hop: SshJumpHop): SshJumpHop => cloneHop(hop)),
    connectTimeoutMs: route.connectTimeoutMs
  };
  if (route.controlId !== undefined) { result.controlId = route.controlId; }
  if (route.rustdesk !== undefined) { result.rustdesk = cloneRustDeskRoutePart(route.rustdesk); }
  return result;
}

/** Read the tunnel part field by field; any other key, or a wrong type, makes the whole route invalid. */
function readRustDeskPart(value: Object): SshRustDeskRoute | null {
  if (!isObject(value) || !hasOnlyKeys(value, RUSTDESK_PART_KEYS)) { return null; }
  const record: Record<string, Object> = value as Record<string, Object>;
  const peerId: string | null = text(record, 'peerId');
  const serverHost: string | null = text(record, 'serverHost', true);
  const targetHost: string | null = text(record, 'targetHost', true);
  const relayHost: string | null = text(record, 'relayHost');
  if (peerId === null || serverHost === null || targetHost === null || relayHost === null) { return null; }
  if (typeof record['direct'] !== 'boolean' || typeof record['allowInteractive'] !== 'boolean' ||
    typeof record['allowUnverifiedLogin'] !== 'boolean' || typeof record['requestApproval'] !== 'boolean') {
    return null;
  }
  if (typeof record['serverPort'] !== 'number' || typeof record['targetPort'] !== 'number' ||
    typeof record['serverKeyMode'] !== 'number') { return null; }
  const part: SshRustDeskRoute = {
    peerId, direct: record['direct'] as boolean, serverHost, serverPort: record['serverPort'] as number,
    serverKeyMode: record['serverKeyMode'] as number, targetHost, targetPort: record['targetPort'] as number,
    allowInteractive: record['allowInteractive'] as boolean,
    allowUnverifiedLogin: record['allowUnverifiedLogin'] as boolean,
    requestApproval: record['requestApproval'] as boolean
  };
  if (hasOwn(record, 'relayHost')) { part.relayHost = relayHost; }
  if (hasOwn(record, 'relayPort')) {
    if (typeof record['relayPort'] !== 'number') { return null; }
    part.relayPort = record['relayPort'] as number;
  }
  return part;
}

export function validateSshRoute(route: SshRoute): SshRouteValidationResult {
  const raw: Object = route as Object;
  if (!isObject(raw) || !hasOnlyKeys(raw, ROUTE_KEYS)) {
    return invalidRoute('E-SSH-PROXY-ROUTE-FIELDS', t('ssh.sshproxyprofilepolicy.de0c8a', undefined, 'SSH 连接方式含有无法识别的内容'), route);
  }
  const record: Record<string, Object> = raw as Record<string, Object>;
  if (record['schemaVersion'] !== SSH_PROXY_ROUTE_SCHEMA_VERSION) {
    return invalidRoute('E-SSH-PROXY-ROUTE-SCHEMA', t('ssh.sshproxyprofilepolicy.ae2344', undefined, 'SSH 连接方式的版本不受支持，请重新保存主机'), route);
  }
  const typeValue: string | null = text(record, 'type', true);
  if (typeValue === 'legacy_gateway') {
    return invalidRoute('E-SSH-PROXY-LEGACY-GATEWAY', t('ssh.sshproxyprofilepolicy.aef822', undefined, '旧版网关连接方式不受支持'), route);
  }
  if (typeValue === null || !knownRouteType(typeValue)) {
    return invalidRoute('E-SSH-PROXY-ROUTE-TYPE', t('ssh.sshproxyprofilepolicy.d50fa1', undefined, 'SSH 连接方式的类型无效'), route);
  }
  if (!validPort(record['endpointPort'])) {
    return invalidRoute('E-SSH-PROXY-ENDPOINT-PORT', t('ssh.sshproxyprofilepolicy.3c160c', undefined, 'SSH 端口无效'), route);
  }
  const endpointHostInput: string | null = typeof record['endpointHost'] === 'string' ?
    record['endpointHost'] as string : null;
  const endpoint: EndpointAddressResult = endpointHostInput === null ?
    new EndpointAddressResult() : parseEndpointFields(endpointHostInput, record['endpointPort'] as number);
  // endpointHost is resolved in the local namespace only for direct. HTTP
  // CONNECT/SOCKS and the final ProxyJump target are interpreted remotely, so
  // a local interface zone must never cross that protocol boundary.
  const endpointScopeAllowed: boolean = typeValue === 'direct';
  if (!endpoint.ok || (!endpointScopeAllowed && endpoint.endpoint.scope !== '')) {
    return invalidRoute('E-SSH-PROXY-ENDPOINT-HOST',
      t('ssh.sshproxyprofilepolicy.902b81', undefined, 'SSH 主机地址无效；地址由远端解析时，不能带本机网卡标识'), route);
  }
  const endpointHost: string = endpointTransportHost(endpoint.endpoint);
  if (!validTimeout(record['connectTimeoutMs'])) {
    return invalidRoute('E-SSH-PROXY-TIMEOUT', t('ssh.sshproxyprofilepolicy.ed050d', undefined, 'SSH 连接超时时间无效'), route);
  }
  if (!Array.isArray(record['hops'])) {
    return invalidRoute('E-SSH-PROXY-HOPS', t('ssh.sshproxyprofilepolicy.e48f81', undefined, '跳板机列表格式无效'), route);
  }
  const rawHops: Object[] = record['hops'] as Object[];
  if (rawHops.length > SSH_PROXY_MAX_JUMP_HOPS) {
    return invalidRoute('E-SSH-PROXY-HOP-LIMIT', t('ssh.sshproxyprofilepolicy.c65c16', undefined, '最多支持三台跳板机'), route);
  }
  if (typeValue !== 'ssh_jump' && rawHops.length > 0) {
    return invalidRoute('E-SSH-PROXY-HOPS-NOT-ALLOWED', t('ssh.sshproxyprofilepolicy.8af7b4', undefined, '当前连接方式不能设置跳板机'), route);
  }
  if (typeValue === 'ssh_jump' && rawHops.length === 0) {
    return invalidRoute('E-SSH-PROXY-HOPS-REQUIRED', t('ssh.sshproxyprofilepolicy.bba0dc', undefined, '至少需要一台跳板机'), route);
  }
  const hops: SshJumpHop[] = [];
  for (let index: number = 0; index < rawHops.length; index++) {
    const rawHop: Object = rawHops[index];
    if (!isObject(rawHop) || !hasOnlyKeys(rawHop, HOP_KEYS)) {
      return invalidRoute('E-SSH-PROXY-HOP-FIELDS', t('ssh.sshproxyprofilepolicy.b6b72d', undefined, '跳板机设置含有无法识别的内容'), route);
    }
    const hopRecord: Record<string, Object> = rawHop as Record<string, Object>;
    const hostInput: string | null = typeof hopRecord['host'] === 'string' ?
      hopRecord['host'] as string : null;
    const username: string | null = text(hopRecord, 'username', true);
    const method: string | null = text(hopRecord, 'authMethod', true);
    if (hostInput === null || username === null || username.length === 0 || username.length > SSH_PROXY_MAX_TEXT ||
      method === null || !authMethod(method) || !validPort(hopRecord['port']) ||
      !validTimeout(hopRecord['connectTimeoutMs'])) {
      return invalidRoute('E-SSH-PROXY-HOP', t('ssh.sshproxyprofilepolicy.353d5b', undefined, '跳板机设置无效'), route);
    }
    const parsedHop: EndpointAddressResult =
      parseEndpointFields(hostInput, hopRecord['port'] as number);
    if (!parsedHop.ok || (index > 0 && parsedHop.endpoint.scope !== '')) {
      return invalidRoute('E-SSH-PROXY-HOP',
        t('ssh.sshproxyprofilepolicy.bb8ee1', undefined, '跳板机地址无效；只有第一台跳板机的地址可以带本机网卡标识'), route);
    }
    const host: string = endpointTransportHost(parsedHop.endpoint);
    const rawKey: string | null = text(hopRecord, 'expectedHostKeyRawBase64');
    const fingerprint: string | null = text(hopRecord, 'expectedHostKeyFingerprintSha256');
    if (rawKey === null || fingerprint === null ||
      rawKey.length > SSH_PROXY_MAX_TEXT || fingerprint.length > SSH_PROXY_MAX_TEXT) {
      return invalidRoute('E-SSH-PROXY-HOST-KEY', t('ssh.sshproxyprofilepolicy.bd8820', undefined, '跳板机的主机密钥信息无效'), route);
    }
    const hop: SshJumpHop = {
      host, port: hopRecord['port'] as number, username,
      authMethod: method as 'password' | 'publickey' | 'kbd-interactive',
      connectTimeoutMs: hopRecord['connectTimeoutMs'] as number
    };
    if (rawKey.length > 0) { hop.expectedHostKeyRawBase64 = rawKey; }
    if (fingerprint.length > 0) { hop.expectedHostKeyFingerprintSha256 = fingerprint; }
    hops.push(hop);
  }
  const controlId: string | null = text(record, 'controlId');
  if (controlId === null || controlId.length > SSH_PROXY_MAX_TEXT) {
    return invalidRoute('E-SSH-PROXY-CONTROL-ID', t('ssh.sshproxyprofilepolicy.d54601', undefined, 'SSH 连接方式的控制编号无效'), route);
  }
  const normalized: SshRoute = {
    schemaVersion: SSH_PROXY_ROUTE_SCHEMA_VERSION, type: typeValue as SshRouteType,
    endpointHost, endpointPort: record['endpointPort'] as number,
    hops, connectTimeoutMs: record['connectTimeoutMs'] as number
  };
  if (controlId.length > 0) { normalized.controlId = controlId; }
  // The tunnel part belongs to the tunnel route and to nothing else.
  const tunnel: boolean = isRustDeskTunnelRouteType(typeValue);
  if (hasOwn(record, 'rustdesk') !== tunnel) {
    return invalidRoute('E-SSH-PROXY-RUSTDESK-PART', t('ssh.sshproxyprofilepolicy.246cff', undefined, 'RustDesk 设备信息只能用于经 RustDesk 的连接方式'), route);
  }
  if (tunnel) {
    const part: SshRustDeskRoute | null = readRustDeskPart(record['rustdesk']);
    if (part === null) {
      return invalidRoute('E-SSH-PROXY-RUSTDESK-PART', t('ssh.sshproxyprofilepolicy.d30a48', undefined, 'RustDesk 设备信息无效'), route);
    }
    normalized.rustdesk = part;
    const check: RustDeskTunnelRouteCheck = validateRustDeskTunnelRoute(normalized);
    if (!check.valid) { return invalidRoute(check.code, check.message, route); }
  }
  return { valid: true, code: '', message: '', route: normalized };
}

export function validateSshProxyProfile(profile: SshProxyProfileV1): SshProxyProfileValidationResult {
  const raw: Object = profile as Object;
  if (!isObject(raw) || !hasOnlyKeys(raw, PROFILE_KEYS)) {
    return { valid: false, code: 'E-SSH-PROXY-PROFILE-FIELDS', message: t('ssh.sshproxyprofilepolicy.edb822', undefined, 'SSH 代理设置含有无法识别的内容'), profile: null };
  }
  const record: Record<string, Object> = raw as Record<string, Object>;
  if (record['schemaVersion'] !== SSH_PROXY_PROFILE_SCHEMA_VERSION) {
    return { valid: false, code: 'E-SSH-PROXY-PROFILE-SCHEMA', message: t('ssh.sshproxyprofilepolicy.7f94a5', undefined, 'SSH 代理设置的版本不受支持，请重新保存主机'), profile: null };
  }
  const hostId: string | null = text(record, 'hostId', true);
  if (hostId === null || hostId.length === 0 || hostId.length > SSH_PROXY_MAX_ID) {
    return { valid: false, code: 'E-SSH-PROXY-HOST-ID', message: t('ssh.sshproxyprofilepolicy.16620f', undefined, 'SSH 连接方式没有关联到主机，请重新保存主机'), profile: null };
  }
  const route: SshRouteValidationResult = validateSshRoute(record['route'] as SshRoute);
  if (!route.valid) {
    return { valid: false, code: route.code, message: route.message, profile: null };
  }
  // A tunnel profile belongs to a tunnel host id and an ordinary profile never does: the id namespace is what
  // keeps the projection out of the ordinary stores.
  if (isRustDeskTunnelRouteType(route.route.type) !== isRustDeskTunnelHostId(hostId)) {
    return { valid: false, code: 'E-SSH-PROXY-RUSTDESK-HOST-ID',
      message: t('ssh.sshproxyprofilepolicy.9d2e55', undefined, 'RustDesk 连接方式与这台主机不匹配'), profile: null };
  }
  if (route.route.type === 'frp_visitor' || route.route.type === 'frp_stcp' ||
    route.route.type === 'frp_sudp' || route.route.type === 'frp_xtcp') {
    return {
      valid: false,
      code: 'E-SSH-PROXY-FRP-CONTROL-PLANE',
      message: t('ssh.sshproxyprofilepolicy.9b7472', undefined, '只支持外部 FRP 已开放的 TCP 入口'),
      profile: null
    };
  }
  const proxyHostInput: string | null = !hasOwn(record, 'proxyHost') ? '' :
    (typeof record['proxyHost'] === 'string' ? record['proxyHost'] as string : null);
  if (proxyHostInput === null) {
    return { valid: false, code: 'E-SSH-PROXY-HOST', message: t('ssh.sshproxyprofilepolicy.1e81f8', undefined, '代理地址无效'), profile: null };
  }
  const needsProxyEndpoint: boolean = route.route.type === 'http_connect' ||
    route.route.type === 'socks5' || route.route.type === 'frp_tcp';
  if (needsProxyEndpoint && !validPort(record['proxyPort'])) {
    return { valid: false, code: 'E-SSH-PROXY-ENDPOINT', message: t('ssh.sshproxyprofilepolicy.599d57', undefined, '代理或 FRP TCP 入口无效'), profile: null };
  }
  const parsedProxy: EndpointAddressResult = needsProxyEndpoint ?
    parseEndpointFields(proxyHostInput, record['proxyPort'] as number) : new EndpointAddressResult();
  if (needsProxyEndpoint && !parsedProxy.ok) {
    return { valid: false, code: 'E-SSH-PROXY-ENDPOINT', message: t('ssh.sshproxyprofilepolicy.fda4e7', undefined, '代理或 FRP TCP 地址无效'), profile: null };
  }
  const proxyHost: string = parsedProxy.ok ? endpointTransportHost(parsedProxy.endpoint) : proxyHostInput;
  if (!needsProxyEndpoint && (proxyHost.length > 0 || hasOwn(record, 'proxyPort'))) {
    return { valid: false, code: 'E-SSH-PROXY-ENDPOINT-NOT-ALLOWED', message: t('ssh.sshproxyprofilepolicy.917485', undefined, '当前连接方式不能设置代理地址'), profile: null };
  }
  if (hasOwn(record, 'proxyAuthRequired') && typeof record['proxyAuthRequired'] !== 'boolean') {
    return { valid: false, code: 'E-SSH-PROXY-AUTH-FLAG', message: t('ssh.sshproxyprofilepolicy.dfa01b', undefined, '代理认证设置无效'), profile: null };
  }
  const proxyAuthRequired: boolean = record['proxyAuthRequired'] === true;
  if (proxyAuthRequired && route.route.type !== 'http_connect' && route.route.type !== 'socks5') {
    return { valid: false, code: 'E-SSH-PROXY-AUTH-NOT-ALLOWED', message: t('ssh.sshproxyprofilepolicy.1c4db4', undefined, '当前连接方式不支持代理认证'), profile: null };
  }
  const username: string | null = text(record, 'proxyUsername');
  if (username === null || username.length > SSH_PROXY_MAX_TEXT) {
    return { valid: false, code: 'E-SSH-PROXY-USERNAME', message: t('ssh.sshproxyprofilepolicy.33f1d1', undefined, '代理用户名无效'), profile: null };
  }
  if (hasOwn(record, 'updatedAtMs') && !validTimestamp(record['updatedAtMs'])) {
    return { valid: false, code: 'E-SSH-PROXY-UPDATED-AT', message: t('ssh.sshproxyprofilepolicy.9357d8', undefined, 'SSH 代理设置的更新时间无效，请重新保存主机'), profile: null };
  }
  const metadata: SshProxyHopMetadataV1[] = [];
  if (hasOwn(record, 'hopMetadata')) {
    if (!Array.isArray(record['hopMetadata'])) {
      return { valid: false, code: 'E-SSH-PROXY-HOP-METADATA', message: t('ssh.sshproxyprofilepolicy.1a2e2b', undefined, '跳板机信息格式无效，请重新添加跳板机'), profile: null };
    }
    const rawMetadata: Object[] = record['hopMetadata'] as Object[];
    if (rawMetadata.length !== route.route.hops.length || route.route.type !== 'ssh_jump') {
      return { valid: false, code: 'E-SSH-PROXY-HOP-METADATA-COUNT', message: t('ssh.sshproxyprofilepolicy.c86a28', undefined, '跳板机信息与跳板机数量不一致'), profile: null };
    }
    const hopIds: Set<string> = new Set<string>();
    for (let index: number = 0; index < rawMetadata.length; index++) {
      const rawItem: Object = rawMetadata[index];
      if (!isObject(rawItem) || !hasOnlyKeys(rawItem, HOP_METADATA_KEYS)) {
        return { valid: false, code: 'E-SSH-PROXY-HOP-METADATA-FIELDS', message: t('ssh.sshproxyprofilepolicy.dfab4a', undefined, '跳板机信息含有无法识别的内容'), profile: null };
      }
      const item: Record<string, Object> = rawItem as Record<string, Object>;
      const hopId: string | null = text(item, 'hopId', true);
      const label: string | null = text(item, 'label', true);
      const keyId: string | null = text(item, 'keyId');
      if (hopId === null || hopId.length === 0 || hopId.length > SSH_PROXY_MAX_ID || hopIds.has(hopId) ||
        label === null || label.length === 0 || label.length > SSH_PROXY_MAX_TEXT ||
        keyId === null || keyId.length > SSH_PROXY_MAX_ID || item['hostKeyPolicy'] !== 'strict' ||
        item['position'] !== index) {
        return { valid: false, code: 'E-SSH-PROXY-HOP-METADATA', message: t('ssh.sshproxyprofilepolicy.c6d027', undefined, '跳板机信息无效'), profile: null };
      }
      if (route.route.hops[index].authMethod === 'publickey' && keyId.length === 0) {
        return { valid: false, code: 'E-SSH-PROXY-HOP-KEY', message: t('ssh.sshproxyprofilepolicy.6dcfdf', undefined, '使用公钥认证的跳板机没有选择私钥'), profile: null };
      }
      if (route.route.hops[index].authMethod !== 'publickey' && keyId.length > 0) {
        return { valid: false, code: 'E-SSH-PROXY-HOP-KEY-NOT-ALLOWED', message: t('ssh.sshproxyprofilepolicy.d9aad5', undefined, '不使用公钥认证的跳板机不能选择私钥'), profile: null };
      }
      hopIds.add(hopId);
      metadata.push({ hopId, label, keyId, hostKeyPolicy: 'strict', position: index });
    }
  } else if (route.route.type === 'ssh_jump') {
    return { valid: false, code: 'E-SSH-PROXY-HOP-METADATA-REQUIRED', message: t('ssh.sshproxyprofilepolicy.9b14ed', undefined, '缺少跳板机信息，请重新添加跳板机'), profile: null };
  }
  const normalized: SshProxyProfileV1 = {
    schemaVersion: 1, hostId, route: route.route
  };
  if (needsProxyEndpoint) {
    normalized.proxyHost = proxyHost;
    normalized.proxyPort = record['proxyPort'] as number;
  }
  if (username.length > 0) { normalized.proxyUsername = username; }
  if (proxyAuthRequired) { normalized.proxyAuthRequired = true; }
  if (metadata.length > 0) { normalized.hopMetadata = metadata; }
  if (hasOwn(record, 'updatedAtMs')) { normalized.updatedAtMs = record['updatedAtMs'] as number; }
  return { valid: true, code: '', message: '', profile: normalized };
}

/**
 * A tunnel profile is device-local memory-only state. Every serializer of the shared route store refuses it, so a
 * route that an older version would read as "direct" can never reach ssh.proxy.profiles.v1 (plan 4.5, P08).
 */
export function sshProxyProfileIsPersistable(profile: SshProxyProfileV1): boolean {
  return !isRustDeskTunnelRouteType(profile.route.type) && !isRustDeskTunnelHostId(profile.hostId);
}

export function serializeSshProxyProfile(profile: SshProxyProfileV1): string | null {
  if (!sshProxyProfileIsPersistable(profile)) { return null; }
  const result: SshProxyProfileValidationResult = validateSshProxyProfile(profile);
  if (!result.valid || result.profile === null) { return null; }
  try { return JSON.stringify(result.profile); } catch (_err) { return null; }
}

export function deserializeSshProxyProfile(raw: string): SshProxyProfileV1 | null {
  try {
    if (raw.trim().length === 0) { return null; }
    const parsed: Object = JSON.parse(raw) as Object;
    const result: SshProxyProfileValidationResult = validateSshProxyProfile(parsed as SshProxyProfileV1);
    return result.valid && result.profile !== null && sshProxyProfileIsPersistable(result.profile) ?
      result.profile : null;
  } catch (_err) { return null; }
}

export function serializeSshProxyProfiles(profiles: SshProxyProfileV1[]): string | null {
  if (!Array.isArray(profiles)) { return null; }
  const normalized: SshProxyProfileV1[] = [];
  const ids: Set<string> = new Set<string>();
  for (let index: number = 0; index < profiles.length; index++) {
    const result: SshProxyProfileValidationResult = validateSshProxyProfile(profiles[index]);
    if (!result.valid || result.profile === null || ids.has(result.profile.hostId) ||
      !sshProxyProfileIsPersistable(result.profile)) { return null; }
    ids.add(result.profile.hostId);
    normalized.push(result.profile);
  }
  try { return JSON.stringify(normalized); } catch (_err) { return null; }
}

export function deserializeSshProxyProfiles(raw: string): SshProxyProfileV1[] | null {
  try {
    if (raw.trim().length === 0) { return []; }
    const parsed: Object = JSON.parse(raw) as Object;
    if (!Array.isArray(parsed)) { return null; }
    const values: SshProxyProfileV1[] = [];
    const ids: Set<string> = new Set<string>();
    for (let index: number = 0; index < parsed.length; index++) {
      const result: SshProxyProfileValidationResult =
        validateSshProxyProfile(parsed[index] as SshProxyProfileV1);
      if (!result.valid || result.profile === null || ids.has(result.profile.hostId) ||
        !sshProxyProfileIsPersistable(result.profile)) { return null; }
      ids.add(result.profile.hostId);
      values.push(result.profile);
    }
    return values;
  } catch (_err) { return null; }
}

export function mapLegacyRemoteHostToSshProxyProfile(
  source: SshLegacyRemoteHostInput
): SshProxyProfileV1 | null {
  const hostId: string = (source.id || source.hostId || '').trim();
  const endpointHost: string = (source.host || '').trim();
  const endpointPort: number = source.port === undefined ? 22 : source.port;
  const type: string = (source.sshProxyType || source.type || 'direct').trim() || 'direct';
  // A tunnel is never derived from flat host fields: it has no endpoint there to be guessed from.
  if (isRustDeskTunnelRouteType(type) || isRustDeskTunnelHostId(hostId)) { return null; }
  const route: SshRoute = {
    schemaVersion: 1, type: type as SshRouteType, endpointHost, endpointPort,
    hops: [], connectTimeoutMs: 10000
  };
  if (type === 'ssh_jump') {
    const jumpHost: string = (source.proxyHost || source.jumpHost || '').trim();
    const jumpPort: number = source.proxyPort === undefined
      ? (source.jumpPort === undefined ? 22 : source.jumpPort) : source.proxyPort;
    const jumpUsername: string = (source.sshProxyUsername || source.proxyUsername ||
      source.jumpUsername || '').trim();
    const jumpAuthMethod: string = (source.sshProxyAuthMethod || source.jumpAuthMethod || 'password').trim();
    const hop: SshJumpHop = {
      host: jumpHost, port: jumpPort, username: jumpUsername,
      authMethod: jumpAuthMethod as 'password' | 'publickey' | 'kbd-interactive',
      connectTimeoutMs: 10000
    };
    const rawKey: string = (source.sshJumpHostKeyRawBase64 || source.expectedHostKeyRawBase64 || '').trim();
    const fingerprint: string = (source.sshJumpHostKeyFingerprintSha256 ||
      source.expectedHostKeyFingerprintSha256 || '').trim();
    if (rawKey.length > 0) { hop.expectedHostKeyRawBase64 = rawKey; }
    if (fingerprint.length > 0) { hop.expectedHostKeyFingerprintSha256 = fingerprint; }
    route.hops.push(hop);
  }
  const result: SshProxyProfileV1 = { schemaVersion: 1, hostId, route };
  if (type === 'http_connect' || type === 'socks5' || type === 'frp_tcp') {
    result.proxyHost = (source.proxyHost || '').trim();
    result.proxyPort = source.proxyPort === undefined ? 0 : source.proxyPort;
  }
  const username: string = (source.sshProxyUsername || source.proxyUsername || '').trim();
  if (username.length > 0) { result.proxyUsername = username; }
  if (type === 'ssh_jump') {
    result.hopMetadata = [{
      hopId: 'legacy-hop-1', label: t('ssh.sshproxyprofilepolicy.a22157', undefined, '跳板机 1'),
      keyId: (source.sshProxyKeyId || '').trim(),
      hostKeyPolicy: 'strict', position: 0
    }];
  }
  return validateSshProxyProfile(result).profile;
}
