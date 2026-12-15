/**
 * SSH over a RustDesk device connection: the route shape, the placeholder rule and the rules for which SSH
 * operations may use it. Pure functions, no storage and no native calls, so host tests can drive them.
 *
 * The one rule behind most of this file (plan 4.5): a tunnel route must never become a direct connection, in this
 * app or in an older one. It therefore
 *  - is never persisted in the shared SSH route store (ssh.proxy.profiles.v1) or in remotehosts;
 *  - travels with a placeholder host (`rustdesk-tunnel.invalid`, RFC 6761) that cannot resolve, and the real
 *    target lives only in `route.rustdesk`;
 *  - is validated here with the same rules as the native `CheckRoute()` (ssh_rustdesk_tunnel_policy.h).
 */
import { SshRoute, SshRouteType, SshRustDeskRoute } from '../../types/rdpnapi';
import { t } from '../i18n/I18nService';

export const RUSTDESK_TUNNEL_HOST_ID_PREFIX: string = 'rdssh:';
export const RUSTDESK_TUNNEL_PLACEHOLDER_HOST: string = 'rustdesk-tunnel.invalid';
export const RUSTDESK_TUNNEL_ROUTE_TYPE: SshRouteType = 'rustdesk_port_forward';
export const RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST: string = '127.0.0.1';
export const RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT: number = 22;
export const RUSTDESK_TUNNEL_CONTROL_PREFIX: string = 'rd:';
export const RUSTDESK_TUNNEL_DIRECT_SOURCE: string = 'direct';
/** The tunnel protocol is "ssh": every `=== 'ssh'` branch of the SSH workbench applies unchanged. */
export const RUSTDESK_TUNNEL_PROJECTED_PROTOCOL: string = 'ssh';
/** Old readers and native fail closed on this value, so a leaked projection is never turned into a direct host. */
export const RUSTDESK_TUNNEL_LEGACY_PROXY_TYPE: string = 'legacy_gateway';

export function isRustDeskTunnelHostId(id: string): boolean {
  return id.startsWith(RUSTDESK_TUNNEL_HOST_ID_PREFIX);
}

export function isRustDeskTunnelRouteType(type: string): boolean {
  return type === 'rustdesk_port_forward';
}

export function isRustDeskTunnelPlaceholderHost(host: string): boolean {
  return host === RUSTDESK_TUNNEL_PLACEHOLDER_HOST;
}

function plainText(value: string, maxLen: number): boolean {
  if (value.length === 0 || value.length > maxLen) { return false; }
  for (let i: number = 0; i < value.length; i++) {
    const code: number = value.charCodeAt(i);
    if (code <= 0x20 || code === 0x7f) { return false; }
  }
  return true;
}

function identityToken(value: string): boolean {
  if (value.length === 0 || value.length > 64) { return false; }
  for (let i: number = 0; i < value.length; i++) {
    const c: string = value.charAt(i);
    const ok: boolean = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
      c === '.' || c === '_' || c === '-';
    if (!ok) { return false; }
  }
  return true;
}

function portOk(value: number): boolean {
  return Number.isInteger(value) && value >= 1 && value <= 65535;
}

export function rustDeskTunnelTargetHostValid(host: string): boolean {
  return plainText(host, 253) && host !== 'RDP' && host !== RUSTDESK_TUNNEL_PLACEHOLDER_HOST;
}

/** `rd:<source>:<peer>`, both parts restricted to letters, digits, dot, underscore and hyphen. */
export function rustDeskTunnelControlId(source: string, peer: string): string {
  return RUSTDESK_TUNNEL_CONTROL_PREFIX + source + ':' + peer;
}

export class RustDeskTunnelControlParts {
  ok: boolean = false;
  source: string = '';
  peer: string = '';
}

export function parseRustDeskTunnelControlId(controlId: string): RustDeskTunnelControlParts {
  const result: RustDeskTunnelControlParts = new RustDeskTunnelControlParts();
  if (!controlId.startsWith(RUSTDESK_TUNNEL_CONTROL_PREFIX)) { return result; }
  const rest: string = controlId.substring(RUSTDESK_TUNNEL_CONTROL_PREFIX.length);
  const split: number = rest.indexOf(':');
  if (split <= 0) { return result; }
  const source: string = rest.substring(0, split);
  const peer: string = rest.substring(split + 1);
  if (!identityToken(source) || !identityToken(peer)) { return result; }
  result.ok = true;
  result.source = source;
  result.peer = peer;
  return result;
}

export interface RustDeskTunnelRouteInput {
  /** Relay id, or 'direct'. The address of a direct device is deliberately not part of the identity. */
  source: string;
  /** The device's RustDesk id, or (direct) its LAN identity / linked host id. */
  peer: string;
  direct: boolean;
  serverHost: string;
  serverPort: number;
  relayHost: string;
  relayPort: number;
  /** 0 auto, 1 server public key, 2 shared access key. */
  serverKeyMode: number;
  /** The RustDesk id to log in to; empty for a direct listener. */
  peerId: string;
  targetHost: string;
  targetPort: number;
  requestApproval: boolean;
  allowUnverifiedLogin: boolean;
  allowInteractive: boolean;
}

/** The route for one tunnel host. The placeholder is the host and the endpoint; the target is only in `rustdesk`. */
export function buildRustDeskTunnelRoute(input: RustDeskTunnelRouteInput): SshRoute {
  const part: SshRustDeskRoute = {
    peerId: input.peerId,
    direct: input.direct,
    serverHost: input.serverHost,
    serverPort: input.serverPort,
    relayHost: input.relayHost,
    relayPort: input.relayPort,
    serverKeyMode: input.serverKeyMode,
    targetHost: input.targetHost,
    targetPort: input.targetPort,
    allowInteractive: input.allowInteractive,
    allowUnverifiedLogin: input.allowUnverifiedLogin,
    requestApproval: input.requestApproval
  };
  return {
    schemaVersion: 1,
    type: RUSTDESK_TUNNEL_ROUTE_TYPE,
    endpointHost: RUSTDESK_TUNNEL_PLACEHOLDER_HOST,
    endpointPort: input.targetPort,
    hops: [],
    controlId: rustDeskTunnelControlId(input.source, input.peer),
    connectTimeoutMs: 10000,
    rustdesk: part
  };
}

export class RustDeskTunnelRouteCheck {
  valid: boolean = false;
  code: string = 'E-RDSSH-ROUTE';
  message: string = 'RustDesk SSH 路由无效';
}

function routeFailure(code: string, message: string): RustDeskTunnelRouteCheck {
  const result: RustDeskTunnelRouteCheck = new RustDeskTunnelRouteCheck();
  result.code = code;
  result.message = message;
  return result;
}

export function cloneRustDeskRoutePart(part: SshRustDeskRoute): SshRustDeskRoute {
  const result: SshRustDeskRoute = {
    peerId: part.peerId,
    direct: part.direct,
    serverHost: part.serverHost,
    serverPort: part.serverPort,
    serverKeyMode: part.serverKeyMode,
    targetHost: part.targetHost,
    targetPort: part.targetPort,
    allowInteractive: part.allowInteractive,
    allowUnverifiedLogin: part.allowUnverifiedLogin,
    requestApproval: part.requestApproval
  };
  if (part.relayHost !== undefined) { result.relayHost = part.relayHost; }
  if (part.relayPort !== undefined) { result.relayPort = part.relayPort; }
  return result;
}

/**
 * Every rule of the native CheckRoute(), on the ArkTS side. A route that fails here is never handed to native;
 * one that passes here is checked again there.
 */
export function validateRustDeskTunnelRoute(route: SshRoute): RustDeskTunnelRouteCheck {
  if (route.type !== RUSTDESK_TUNNEL_ROUTE_TYPE) {
    return routeFailure('E-RDSSH-ROUTE-TYPE', t('rustdesk.rustdesktunnelroutepolicy.debf7d', undefined, '不是 RustDesk SSH 路由'));
  }
  const part: SshRustDeskRoute | undefined = route.rustdesk;
  if (part === undefined) { return routeFailure('E-RDSSH-ROUTE-PART', t('rustdesk.rustdesktunnelroutepolicy.ab6b5c', undefined, 'RustDesk SSH 路由缺少设备信息')); }
  if (route.schemaVersion !== 1) { return routeFailure('E-RDSSH-ROUTE-SCHEMA', t('rustdesk.rustdesktunnelroutepolicy.3d7565', undefined, 'RustDesk SSH 路由版本无效')); }
  if (route.endpointHost !== RUSTDESK_TUNNEL_PLACEHOLDER_HOST) {
    return routeFailure('E-RDSSH-ROUTE-PLACEHOLDER', t('rustdesk.rustdesktunnelroutepolicy.d63bc9', undefined, 'RustDesk SSH 路由的占位地址无效'));
  }
  if (route.hops.length !== 0) { return routeFailure('E-RDSSH-ROUTE-HOPS', t('rustdesk.rustdesktunnelroutepolicy.ca9f88', undefined, 'RustDesk SSH 路由不能带跳板')); }
  if (!rustDeskTunnelTargetHostValid(part.targetHost) || !portOk(part.targetPort)) {
    return routeFailure('E-RDSSH-ROUTE-TARGET', t('rustdesk.rustdesktunnelroutepolicy.4a3b33', undefined, 'SSH 目标地址或端口无效'));
  }
  if (route.endpointPort !== part.targetPort) {
    return routeFailure('E-RDSSH-ROUTE-PORT', t('rustdesk.rustdesktunnelroutepolicy.353e22', undefined, 'SSH 目标端口不一致'));
  }
  if (part.serverKeyMode !== 0 && part.serverKeyMode !== 1 && part.serverKeyMode !== 2) {
    return routeFailure('E-RDSSH-ROUTE-KEYMODE', t('rustdesk.rustdesktunnelroutepolicy.d6773c', undefined, '服务器密钥类型无效'));
  }
  if (part.direct && part.serverKeyMode === 2) {
    return routeFailure('E-RDSSH-ROUTE-KEYMODE', t('rustdesk.rustdesktunnelroutepolicy.148822', undefined, '直连设备不能使用共享访问密钥'));
  }
  if (!part.direct && !plainText(part.peerId, 64)) {
    return routeFailure('E-RDSSH-ROUTE-PEER', t('rustdesk.rustdesktunnelroutepolicy.e45e09', undefined, '设备 ID 无效'));
  }
  if (!plainText(part.serverHost, 255) || !portOk(part.serverPort) ||
    (part.relayPort !== undefined && (!Number.isInteger(part.relayPort) || part.relayPort < 0 || part.relayPort > 65535)) ||
    (part.relayHost !== undefined && part.relayHost.length > 255)) {
    return routeFailure('E-RDSSH-ROUTE-SERVER', t('rustdesk.rustdesktunnelroutepolicy.56e924', undefined, '设备所在的服务器地址无效'));
  }
  const control: RustDeskTunnelControlParts = parseRustDeskTunnelControlId(route.controlId === undefined ? '' : route.controlId);
  if (!control.ok) { return routeFailure('E-RDSSH-ROUTE-CONTROL', t('rustdesk.rustdesktunnelroutepolicy.d24b2f', undefined, 'RustDesk SSH 路由缺少稳定的设备身份')); }
  if (!part.direct && control.source === RUSTDESK_TUNNEL_DIRECT_SOURCE) {
    return routeFailure('E-RDSSH-ROUTE-CONTROL', t('rustdesk.rustdesktunnelroutepolicy.1878d7', undefined, '经服务器连接的设备身份不能标为直连'));
  }
  if (part.direct && control.source !== RUSTDESK_TUNNEL_DIRECT_SOURCE) {
    return routeFailure('E-RDSSH-ROUTE-CONTROL', t('rustdesk.rustdesktunnelroutepolicy.641a26', undefined, '直连设备身份必须标为直连'));
  }
  const ok: RustDeskTunnelRouteCheck = new RustDeskTunnelRouteCheck();
  ok.valid = true;
  ok.code = '';
  ok.message = '';
  return ok;
}

/** The target as shown to the user, never the placeholder. */
export function rustDeskTunnelDisplayTarget(route: SshRoute): string {
  const part: SshRustDeskRoute | undefined = route.rustdesk;
  if (part === undefined) { return ''; }
  return part.targetHost.indexOf(':') >= 0 ?
    '[' + part.targetHost + ']:' + part.targetPort.toString() : part.targetHost + ':' + part.targetPort.toString();
}

// ---------------------------------------------------------------------------
// Which SSH operations may use the tunnel (plan 4.4)
// ---------------------------------------------------------------------------

export type RustDeskTunnelOperation =
  'interactive_connect' | 'sftp_peer' | 'host_key_refresh' | 'auth_test' | 'key_install' |
  'presence_probe' | 'batch_probe' | 'direct_jump_probe';

export class RustDeskTunnelOperationRule {
  /** The operation may use the tunnel at all. */
  allowed: boolean = false;
  /** A question to the person (device password, 2FA, approval, plain notice) is allowed during it. */
  interactive: boolean = false;
  reason: string = '';
}

function rule(allowed: boolean, interactive: boolean, reason: string): RustDeskTunnelOperationRule {
  const result: RustDeskTunnelOperationRule = new RustDeskTunnelOperationRule();
  result.allowed = allowed;
  result.interactive = interactive;
  result.reason = reason;
  return result;
}

export function rustDeskTunnelOperationRule(operation: RustDeskTunnelOperation): RustDeskTunnelOperationRule {
  switch (operation) {
    case 'interactive_connect':
    case 'sftp_peer':
      return rule(true, true, '');
    case 'host_key_refresh':
    case 'auth_test':
    case 'key_install':
      // No question may be asked: a device that wants approval or a code fails with "needs interaction" and
      // the person is told to connect once with "SSH 连接".
      return rule(true, false, '');
    case 'presence_probe':
    case 'batch_probe':
      return rule(false, false, t('rustdesk.rustdesktunnelroutepolicy.b3d7e9', undefined, '每次探测都是一次 RustDesk 登录，可能让对方弹出批准窗口，所以不探测'));
    case 'direct_jump_probe':
      return rule(false, false, t('rustdesk.rustdesktunnelroutepolicy.2c4064', undefined, '经 RustDesk 的连接没有跳板'));
    default:
      return rule(false, false, t('rustdesk.rustdesktunnelroutepolicy.fedca6', undefined, '未知操作'));
  }
}

/** Fail-closed set: anything the table does not know is refused. */
export function rustDeskTunnelOperationAllowed(operation: string): boolean {
  return operation === 'interactive_connect' || operation === 'sftp_peer' || operation === 'host_key_refresh' ||
    operation === 'auth_test' || operation === 'key_install';
}

/**
 * A copy of a tunnel route for a connect where a person is present (the preflight, the SFTP peer, a resumed
 * terminal): questions about the device (password, 2FA, approval, plain notice) may be asked. Everything else is
 * copied unchanged, so the route stays the one the plan produced.
 */
export function rustDeskTunnelInteractiveRoute(route: SshRoute): SshRoute {
  const copy: SshRoute = {
    schemaVersion: route.schemaVersion, type: route.type, endpointHost: route.endpointHost,
    endpointPort: route.endpointPort, hops: [], connectTimeoutMs: route.connectTimeoutMs
  };
  if (route.controlId !== undefined) { copy.controlId = route.controlId; }
  if (route.rustdesk !== undefined) {
    copy.rustdesk = cloneRustDeskRoutePart(route.rustdesk);
    copy.rustdesk.allowInteractive = true;
  }
  return copy;
}
