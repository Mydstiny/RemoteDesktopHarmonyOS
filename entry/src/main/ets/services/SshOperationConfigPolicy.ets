import { RemoteHost } from '../model/RemoteHost';
import { sshLegacyAlgorithmsFor } from './ssh/SshConnectionOptionsPolicy';
import {
  SessionConfig,
  SshJumpHop,
  SshJumpHopHandoff,
  SshRoute
} from '../types/rdpnapi';
import {
  SshHostKeyPins,
  SshHostKeyRouteBinding,
  sshHostKeyPinsForRoute,
  sshHostKeyRouteBinding
} from './SshHostKeyTrustPolicy';
import {
  SshProxyRuntimePlan,
  sshProxyRuntimeHasStrictJumpBindings
} from './SshProxyRuntimePolicy';
import {
  cloneRustDeskRoutePart,
  isRustDeskTunnelRouteType
} from './rustdesktunnel/RustDeskTunnelRoutePolicy';
import { t } from './i18n/I18nService';

export type SshOperationPurpose = 'probe' | 'key_auth' | 'install';
export type SshJumpHostKeyProbeTrust = 'trust_first' | 'trusted' | 'changed';

export interface SshOperationTargetAuth {
  authMethod: 'password' | 'publickey' | 'kbd-interactive';
  password: string;
  privateKeyPem: string;
  privateKeyPassphrase: string;
  keyboardInteractiveResponses: string[];
}

export interface SshOperationRouteSecrets {
  /** HTTP/SOCKS proxy password; for a RustDesk tunnel, the RustDesk device password. */
  proxyPassword: string;
  jumpHandoffs: SshJumpHopHandoff[];
  /** RustDesk tunnel only: the rendezvous server key and the Server Pro token. */
  rustdeskServerKey?: string;
  rustdeskToken?: string;
}

export class SshOperationConfigResult {
  ok: boolean = false;
  code: string = 'E-SSH-OPERATION-CONFIG';
  message: string = 'SSH 操作配置无效';
  config: SessionConfig | null = null;
}

/** Decide whether a directly probed legacy jump may receive credentials. */
export function classifySshJumpHostKeyProbeTrust(host: RemoteHost,
  rawBase64: string): SshJumpHostKeyProbeTrust {
  const saved: string = host.sshJumpHostKeyRawBase64.trim();
  if (host.sshJumpHostKeyTrustMode !== 1 || saved.length === 0) { return 'trust_first'; }
  return saved === rawBase64.trim() ? 'trusted' : 'changed';
}

function invalid(code: string, message: string): SshOperationConfigResult {
  const result: SshOperationConfigResult = new SshOperationConfigResult();
  result.code = code;
  result.message = message;
  return result;
}

function cloneStringArray(values: string[] | undefined): string[] {
  if (values === undefined) { return []; }
  return values.map((value: string): string => value);
}

function cloneHandoff(value: SshJumpHopHandoff): SshJumpHopHandoff {
  return {
    password: value.password || '',
    privateKeyPem: value.privateKeyPem || '',
    privateKeyPassphrase: value.privateKeyPassphrase || '',
    keyboardInteractiveResponses: cloneStringArray(value.keyboardInteractiveResponses)
  };
}

function cloneRoute(route: SshRoute): SshRoute {
  const hops: SshJumpHop[] = route.hops.map((hop: SshJumpHop): SshJumpHop => {
    const result: SshJumpHop = {
      host: hop.host,
      port: hop.port,
      username: hop.username,
      authMethod: hop.authMethod,
      connectTimeoutMs: hop.connectTimeoutMs
    };
    if (hop.expectedHostKeyRawBase64 !== undefined) {
      result.expectedHostKeyRawBase64 = hop.expectedHostKeyRawBase64;
    }
    if (hop.expectedHostKeyFingerprintSha256 !== undefined) {
      result.expectedHostKeyFingerprintSha256 = hop.expectedHostKeyFingerprintSha256;
    }
    return result;
  });
  const result: SshRoute = {
    schemaVersion: route.schemaVersion,
    type: route.type,
    endpointHost: route.endpointHost,
    endpointPort: route.endpointPort,
    hops,
    connectTimeoutMs: route.connectTimeoutMs
  };
  if (route.controlId !== undefined) { result.controlId = route.controlId; }
  if (route.rustdesk !== undefined) {
    result.rustdesk = cloneRustDeskRoutePart(route.rustdesk);
    // An auxiliary operation can never ask a person (RT15/RT30): the interactive bit is cleared here, whatever the
    // stored route says, and native clears it again for operation sessions.
    result.rustdesk.allowInteractive = false;
  }
  return result;
}

function routeSecretsError(plan: SshProxyRuntimePlan,
  secrets: SshOperationRouteSecrets): SshOperationConfigResult | null {
  if ((plan.route.type === 'http_connect' || plan.route.type === 'socks5') &&
    plan.proxyAuthRequired && secrets.proxyPassword.length === 0) {
    return invalid('E-SSH-OPERATION-PROXY-PASSWORD', t('ssh.sshoperationconfigpolicy.400766', undefined, '代理认证需要一次性密码'));
  }
  if (isRustDeskTunnelRouteType(plan.route.type)) {
    if (secrets.jumpHandoffs.length !== 0) {
      return invalid('E-SSH-OPERATION-HANDOFF-NOT-ALLOWED', t('ssh.sshoperationconfigpolicy.b3a56c', undefined, '只有 ProxyJump 连接才能使用跳板凭据'));
    }
    const part = plan.route.rustdesk;
    if (part === undefined) {
      return invalid('E-SSH-OPERATION-RUSTDESK-ROUTE', t('ssh.sshoperationconfigpolicy.c6be4d', undefined, 'RustDesk 设备信息缺失'));
    }
    if (part.requestApproval) {
      return invalid('E-SSH-OPERATION-RUSTDESK-APPROVAL', t('ssh.sshoperationconfigpolicy.4b68e3', undefined, '这个操作需要你确认：请先用「SSH 连接」连接一次'));
    }
    if (secrets.proxyPassword.length === 0) {
      return invalid('E-SSH-OPERATION-RUSTDESK-PASSWORD', t('ssh.sshoperationconfigpolicy.73357a', undefined, 'RustDesk 访问密码不可用'));
    }
    return null;
  }
  if ((secrets.rustdeskServerKey || '').length !== 0 || (secrets.rustdeskToken || '').length !== 0) {
    return invalid('E-SSH-OPERATION-HANDOFF-NOT-ALLOWED', t('ssh.sshoperationconfigpolicy.94a07c', undefined, '只有经 RustDesk 的连接才能使用设备凭据'));
  }
  if (plan.route.type !== 'ssh_jump') {
    if (secrets.jumpHandoffs.length !== 0) {
      return invalid('E-SSH-OPERATION-HANDOFF-NOT-ALLOWED', t('ssh.sshoperationconfigpolicy.b3a56c', undefined, '只有 ProxyJump 连接才能使用跳板凭据'));
    }
    return null;
  }
  if (!sshProxyRuntimeHasStrictJumpBindings(plan)) {
    return invalid('E-SSH-OPERATION-JUMP-HOSTKEY', t('ssh.sshoperationconfigpolicy.afbbaa', undefined, 'ProxyJump 每一跳都必须先确认主机指纹'));
  }
  if (secrets.jumpHandoffs.length !== plan.route.hops.length) {
    return invalid('E-SSH-OPERATION-HANDOFF-COUNT', t('ssh.sshoperationconfigpolicy.ab71cb', undefined, 'ProxyJump 凭据必须与每一跳一一对应'));
  }
  for (let index: number = 0; index < plan.route.hops.length; index++) {
    const hop: SshJumpHop = plan.route.hops[index];
    const handoff: SshJumpHopHandoff = secrets.jumpHandoffs[index];
    if (hop.authMethod === 'password' && (handoff.password || '').length === 0) {
      return invalid('E-SSH-OPERATION-HOP-PASSWORD',
        t('ssh.sshterminal.f49534', undefined, '第 ') + (index + 1).toString() + t('ssh.sshoperationconfigpolicy.b8491b', undefined, ' 跳缺少 SSH 密码'));
    }
    if (hop.authMethod === 'publickey' && (handoff.privateKeyPem || '').length === 0) {
      return invalid('E-SSH-OPERATION-HOP-KEY',
        t('ssh.sshterminal.f49534', undefined, '第 ') + (index + 1).toString() + t('ssh.sshoperationconfigpolicy.530463', undefined, ' 跳缺少 SSH 私钥'));
    }
    if (hop.authMethod === 'kbd-interactive' &&
      (handoff.keyboardInteractiveResponses || []).length === 0) {
      return invalid('E-SSH-OPERATION-HOP-INTERACTIVE',
        t('ssh.sshterminal.f49534', undefined, '第 ') + (index + 1).toString() + t('ssh.sshoperationconfigpolicy.c37aef', undefined, ' 跳缺少键盘交互内容'));
    }
  }
  return null;
}

function targetAuthError(purpose: SshOperationPurpose,
  auth: SshOperationTargetAuth): SshOperationConfigResult | null {
  if (purpose === 'probe') { return null; }
  if (purpose === 'key_auth' && auth.authMethod !== 'publickey') {
    return invalid('E-SSH-OPERATION-TARGET-AUTH', t('ssh.sshoperationconfigpolicy.573e9b', undefined, 'SSH 密钥验证只能使用公钥认证'));
  }
  if (auth.authMethod === 'password' && auth.password.length === 0) {
    return invalid('E-SSH-OPERATION-TARGET-PASSWORD', t('ssh.sshoperationconfigpolicy.b07ee0', undefined, '目标 SSH 密码不可用'));
  }
  if (auth.authMethod === 'publickey' && auth.privateKeyPem.length === 0) {
    return invalid('E-SSH-OPERATION-TARGET-KEY', t('ssh.sshoperationconfigpolicy.7b2a71', undefined, '目标 SSH 私钥不可用'));
  }
  if (auth.authMethod === 'kbd-interactive' && auth.keyboardInteractiveResponses.length === 0) {
    return invalid('E-SSH-OPERATION-TARGET-INTERACTIVE', t('ssh.sshoperationconfigpolicy.35e738', undefined, '目标 SSH 的键盘交互内容不可用'));
  }
  return null;
}

/**
 * Build the exact native SessionConfig used by every auxiliary SSH operation.
 * Durable route metadata and one-shot credentials remain separate inputs; no
 * caller is allowed to fall back from a profile route to the legacy/direct path.
 */
export function buildSshOperationSessionConfig(host: RemoteHost,
  plan: SshProxyRuntimePlan, purpose: SshOperationPurpose,
  auth: SshOperationTargetAuth, secrets: SshOperationRouteSecrets):
  SshOperationConfigResult {
  if (host.protocol !== 'ssh' || !plan.valid) {
    return invalid(plan.code || 'E-SSH-OPERATION-ROUTE',
      plan.message || t('ssh.sshoperationconfigpolicy.a78905', undefined, 'SSH 连接路径无效'));
  }
  const binding: SshHostKeyRouteBinding = sshHostKeyRouteBinding(host, plan);
  if (!binding.ok) {
    return invalid(binding.code, t('ssh.sshoperationconfigpolicy.371d70', undefined, '无法确认这条 SSH 连接的目标主机身份'));
  }
  const routeError: SshOperationConfigResult | null = routeSecretsError(plan, secrets);
  if (routeError !== null) { return routeError; }
  const authError: SshOperationConfigResult | null = targetAuthError(purpose, auth);
  if (authError !== null) { return authError; }

  const pins: SshHostKeyPins = sshHostKeyPinsForRoute(host, plan);
  if (purpose !== 'probe' && !pins.trusted) {
    return invalid('E-SSH-OPERATION-TARGET-HOSTKEY',
      t('ssh.sshoperationconfigpolicy.f3bfeb', undefined, '这条连接还没有确认目标主机的指纹'));
  }
  const jumpHandoffs: SshJumpHopHandoff[] = secrets.jumpHandoffs.map(
    (value: SshJumpHopHandoff): SshJumpHopHandoff => cloneHandoff(value));
  const firstHop: SshJumpHop | null = plan.route.type === 'ssh_jump' &&
    plan.route.hops.length > 0 ? plan.route.hops[0] : null;
  const config: SessionConfig = {
    protocol: 'ssh',
    host: host.host,
    port: host.port,
    username: host.username,
    password: purpose === 'probe' ? '' : auth.password,
    width: 80,
    height: 24,
    customHostname: host.customHostname,
    gatewayHost: '',
    gatewayPort: 0,
    domain: '',
    codec: '',
    multiMonitor: false,
    monitorCount: 1,
    colorDepth: 32,
    authMethod: purpose === 'probe' ? 'password' : auth.authMethod,
    privateKeyPem: purpose === 'probe' ? '' : auth.privateKeyPem,
    privateKeyPassphrase: purpose === 'probe' ? '' : auth.privateKeyPassphrase,
    keyboardInteractiveResponses: purpose === 'probe' ? [] :
      cloneStringArray(auth.keyboardInteractiveResponses),
    sshRoute: cloneRoute(plan.route),
    sshJumpHopHandoffs: jumpHandoffs,
    sshProxyType: plan.route.type,
    sshProxyHost: plan.proxyHost,
    sshProxyPort: plan.proxyPort,
    sshProxyUsername: plan.proxyUsername,
    sshProxyPassword: secrets.proxyPassword,
    sshRustDeskServerKey: isRustDeskTunnelRouteType(plan.route.type) ? (secrets.rustdeskServerKey || '') : '',
    sshRustDeskToken: isRustDeskTunnelRouteType(plan.route.type) ? (secrets.rustdeskToken || '') : '',
    sshProxyAuthMethod: firstHop === null ? undefined : firstHop.authMethod,
    sshProxyPrivateKeyPem: '',
    sshProxyPrivateKeyPassphrase: '',
    expectedHostKeyRawBase64: purpose === 'probe' ? '' : pins.rawBase64,
    expectedHostKeyFingerprintSha256: purpose === 'probe' ? '' : pins.fingerprintSha256,
    sshHostKeyPromptEnabled: false,
    sshTrustHostId: host.id,
    sshHostKeyRouteIdentity: binding.identity,
    // Probe, key test and key install negotiate exactly what the session will.
    sshLegacyAlgorithms: sshLegacyAlgorithmsFor(host),
    sshJumpHostKeyRawBase64: firstHop?.expectedHostKeyRawBase64 || '',
    sshJumpHostKeyFingerprintSha256: firstHop?.expectedHostKeyFingerprintSha256 || ''
  };
  const result: SshOperationConfigResult = new SshOperationConfigResult();
  result.ok = true;
  result.code = '';
  result.message = '';
  result.config = config;
  return result;
}

/** Direct one-host probe used only to bootstrap a first legacy jump pin. */
export function buildDirectSshHostKeyProbeConfig(host: string, port: number): SessionConfig {
  return {
    protocol: 'ssh', host, port, username: 'probe', password: '', width: 80, height: 24,
    customHostname: '', gatewayHost: '', gatewayPort: 0, domain: '', codec: '',
    multiMonitor: false, monitorCount: 1, colorDepth: 32, authMethod: 'password',
    privateKeyPem: '', privateKeyPassphrase: '', keyboardInteractiveResponses: [],
    sshRoute: {
      schemaVersion: 1, type: 'direct', endpointHost: host, endpointPort: port,
      hops: [], connectTimeoutMs: 10000
    },
    sshJumpHopHandoffs: [], sshProxyType: 'direct', sshProxyHost: '', sshProxyPort: 0,
    sshProxyUsername: '', sshProxyPassword: '', sshProxyPrivateKeyPem: '',
    sshProxyPrivateKeyPassphrase: '', expectedHostKeyRawBase64: '',
    expectedHostKeyFingerprintSha256: '', sshHostKeyPromptEnabled: false,
    sshTrustHostId: '', sshHostKeyRouteIdentity: '', sshJumpHostKeyRawBase64: '',
    sshJumpHostKeyFingerprintSha256: ''
  };
}
