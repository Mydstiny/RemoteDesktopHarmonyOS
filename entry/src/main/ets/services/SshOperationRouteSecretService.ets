import { RemoteHost } from '../model/RemoteHost';
import { SshJumpHop, SshJumpHopHandoff, SshPrivateKeyInfo } from '../types/rdpnapi';
import { ExtensionLoader } from './ExtensionLoader';
import { KeyVaultService } from './KeyVaultService';
import { SshOperationRouteSecrets } from './SshOperationConfigPolicy';
import { sshHostKeyRouteBinding } from './SshHostKeyTrustPolicy';
import {
  SshProxyRuntimePlan,
  sshProxyRuntimeHasStrictJumpBindings
} from './SshProxyRuntimePolicy';
import { isRustDeskTunnelRouteType } from './rustdesktunnel/RustDeskTunnelRoutePolicy';
import { rustDeskTunnelSecretSource } from './rustdesktunnel/RustDeskTunnelSecretSource';
import { t } from './i18n/I18nService';

export const SSH_OPERATION_ROUTE_SECRET_TTL_MS: number = 60 * 1000;

export interface SshOperationRouteSecretScope {
  ownerScopeId: string;
  storeIdentity: string;
  accountGeneration: number;
}

export interface SshOperationRouteSecretBinding extends SshOperationRouteSecretScope {
  hostId: string;
  routeIdentity: string;
}

export interface SshOperationRouteSecretClock {
  now(): number;
}

export interface SshOperationRouteSecretTimer {
  schedule(callback: () => void, delayMs: number): number;
  cancel(timerId: number): void;
}

export interface SshOperationRouteSecretPublishFence {
  authenticated: boolean;
  expectedHostId: string;
  actualHostId: string;
  expectedRouteIdentity: string;
  actualRouteIdentity: string;
  expectedSessionId: number;
  actualSessionId: number;
  expectedGeneration: number;
  actualGeneration: number;
  hostOwnerScopeId: string;
  currentOwnerScopeId: string;
}

export interface SshOperationRouteSecretConsumeContext {
  explicitUserAction: boolean;
  appInBackground: boolean;
}

interface PendingSshOperationRouteSecret {
  binding: SshOperationRouteSecretBinding;
  secrets: SshOperationRouteSecrets;
  createdAtMs: number;
}

class SystemSshOperationRouteSecretClock implements SshOperationRouteSecretClock {
  now(): number { return Date.now(); }
}

class SystemSshOperationRouteSecretTimer implements SshOperationRouteSecretTimer {
  schedule(callback: () => void, delayMs: number): number {
    return setTimeout(callback, delayMs);
  }

  cancel(timerId: number): void { clearTimeout(timerId); }
}

/** Private keys stay authoritative in KeyVault and are never duplicated in this broker. */
function cloneHandoffForBroker(value: SshJumpHopHandoff): SshJumpHopHandoff {
  return {
    password: value.password || '',
    privateKeyPem: '',
    privateKeyPassphrase: value.privateKeyPassphrase || '',
    // Keyboard-interactive answers can contain an already-consumed OTP or a
    // challenge-specific response. They are never replayable broker data.
    keyboardInteractiveResponses: []
  };
}

function cloneSecretsForBroker(value: SshOperationRouteSecrets): SshOperationRouteSecrets {
  return {
    proxyPassword: value.proxyPassword || '',
    jumpHandoffs: value.jumpHandoffs.map(
      (handoff: SshJumpHopHandoff): SshJumpHopHandoff => cloneHandoffForBroker(handoff)),
    rustdeskServerKey: value.rustdeskServerKey || '',
    rustdeskToken: value.rustdeskToken || ''
  };
}

function scrubHandoff(value: SshJumpHopHandoff): void {
  value.password = '';
  value.privateKeyPem = '';
  value.privateKeyPassphrase = '';
  if (value.keyboardInteractiveResponses !== undefined) {
    for (let index: number = 0; index < value.keyboardInteractiveResponses.length; index++) {
      value.keyboardInteractiveResponses[index] = '';
    }
    value.keyboardInteractiveResponses = [];
  }
}

function scrubSecrets(value: SshOperationRouteSecrets): void {
  value.proxyPassword = '';
  value.rustdeskServerKey = '';
  value.rustdeskToken = '';
  for (let index: number = 0; index < value.jumpHandoffs.length; index++) {
    scrubHandoff(value.jumpHandoffs[index]);
  }
  value.jumpHandoffs = [];
}

function cloneBinding(value: SshOperationRouteSecretBinding): SshOperationRouteSecretBinding {
  return {
    ownerScopeId: value.ownerScopeId.trim(),
    storeIdentity: value.storeIdentity.trim(),
    accountGeneration: value.accountGeneration,
    hostId: value.hostId.trim(),
    routeIdentity: value.routeIdentity.trim()
  };
}

function bindingIsValid(value: SshOperationRouteSecretBinding): boolean {
  return value.ownerScopeId.trim().length > 0 && value.storeIdentity.trim().length > 0 &&
    value.hostId.trim().length > 0 && value.routeIdentity.trim().length > 0 &&
    Number.isSafeInteger(value.accountGeneration) && value.accountGeneration > 0;
}

function bindingEquals(left: SshOperationRouteSecretBinding,
  right: SshOperationRouteSecretBinding): boolean {
  return left.ownerScopeId === right.ownerScopeId &&
    left.storeIdentity === right.storeIdentity &&
    left.accountGeneration === right.accountGeneration &&
    left.hostId === right.hostId && left.routeIdentity === right.routeIdentity;
}

/** KBI answers are challenge-bound and may already be consumed OTP/MFA values. */
export function sshOperationRouteHasNonReplayableAuthentication(
  plan: SshProxyRuntimePlan
): boolean {
  // A tunnel that logs in by asking the device's user to accept cannot be repeated by a helper operation: the
  // approval was for the first connection and a second login would pop the dialog again.
  if (plan.valid && isRustDeskTunnelRouteType(plan.route.type)) {
    return plan.route.rustdesk === undefined || plan.route.rustdesk.requestApproval;
  }
  if (!plan.valid || plan.route.type !== 'ssh_jump') { return false; }
  for (let index: number = 0; index < plan.route.hops.length; index++) {
    if (plan.route.hops[index].authMethod === 'kbd-interactive') { return true; }
  }
  return false;
}

/** Exact post-authentication fence for publishing captured route credentials. */
export function sshOperationRouteSecretPublishAllowed(
  fence: SshOperationRouteSecretPublishFence
): boolean {
  return fence.authenticated && fence.expectedHostId.trim().length > 0 &&
    fence.expectedHostId.trim() === fence.actualHostId.trim() &&
    fence.expectedRouteIdentity.trim().length > 0 &&
    fence.expectedRouteIdentity.trim() === fence.actualRouteIdentity.trim() &&
    Number.isSafeInteger(fence.expectedSessionId) && fence.expectedSessionId > 0 &&
    fence.expectedSessionId === fence.actualSessionId &&
    Number.isSafeInteger(fence.expectedGeneration) && fence.expectedGeneration > 0 &&
    fence.expectedGeneration === fence.actualGeneration &&
    fence.hostOwnerScopeId.trim().length > 0 &&
    fence.hostOwnerScopeId.trim() === fence.currentOwnerScopeId.trim();
}

/** Background/silent probes must never consume an interactive one-shot handoff. */
export function sshOperationRouteSecretConsumeAllowed(
  context: SshOperationRouteSecretConsumeContext
): boolean {
  return context.explicitUserAction && !context.appInBackground;
}

/**
 * Process-memory-only, account/route-bound, one-shot handoff for auxiliary SSH
 * operations. This class deliberately has no serialization or storage API.
 */
export class SshOperationRouteSecretBroker {
  private pending: PendingSshOperationRouteSecret[] = [];
  private readonly clock: SshOperationRouteSecretClock;
  private readonly timer: SshOperationRouteSecretTimer;
  private cleanupTimerId: number = -1;

  constructor(clock: SshOperationRouteSecretClock =
    new SystemSshOperationRouteSecretClock(), timer: SshOperationRouteSecretTimer =
    new SystemSshOperationRouteSecretTimer()) {
    this.clock = clock;
    this.timer = timer;
  }

  put(binding: SshOperationRouteSecretBinding,
    secrets: SshOperationRouteSecrets): boolean {
    const normalized: SshOperationRouteSecretBinding = cloneBinding(binding);
    if (!bindingIsValid(normalized)) { return false; }
    this.cleanup();
    const next: PendingSshOperationRouteSecret[] = [];
    for (let index: number = 0; index < this.pending.length; index++) {
      const item: PendingSshOperationRouteSecret = this.pending[index];
      if (item.binding.ownerScopeId === normalized.ownerScopeId &&
        item.binding.accountGeneration === normalized.accountGeneration &&
        item.binding.hostId === normalized.hostId) {
        scrubSecrets(item.secrets);
      } else {
        next.push(item);
      }
    }
    this.pending = next;
    this.pending.push({
      binding: normalized,
      secrets: cloneSecretsForBroker(secrets),
      createdAtMs: this.clock.now()
    });
    this.scheduleCleanup();
    return true;
  }

  take(binding: SshOperationRouteSecretBinding): SshOperationRouteSecrets | null {
    const normalized: SshOperationRouteSecretBinding = cloneBinding(binding);
    if (!bindingIsValid(normalized)) { return null; }
    this.cleanup();
    for (let index: number = 0; index < this.pending.length; index++) {
      const item: PendingSshOperationRouteSecret = this.pending[index];
      if (!bindingEquals(item.binding, normalized)) { continue; }
      this.pending.splice(index, 1);
      const result: SshOperationRouteSecrets = cloneSecretsForBroker(item.secrets);
      scrubSecrets(item.secrets);
      this.scheduleCleanup();
      return result;
    }
    return null;
  }

  clear(binding: SshOperationRouteSecretBinding): void {
    const normalized: SshOperationRouteSecretBinding = cloneBinding(binding);
    if (!bindingIsValid(normalized)) { return; }
    const next: PendingSshOperationRouteSecret[] = [];
    for (let index: number = 0; index < this.pending.length; index++) {
      const item: PendingSshOperationRouteSecret = this.pending[index];
      if (bindingEquals(item.binding, normalized)) {
        scrubSecrets(item.secrets);
      } else {
        next.push(item);
      }
    }
    this.pending = next;
    this.scheduleCleanup();
  }

  cleanup(): void {
    const nowMs: number = this.clock.now();
    const next: PendingSshOperationRouteSecret[] = [];
    for (let index: number = 0; index < this.pending.length; index++) {
      const item: PendingSshOperationRouteSecret = this.pending[index];
      if (!Number.isSafeInteger(item.createdAtMs) || item.createdAtMs < 0 ||
        nowMs < item.createdAtMs ||
        nowMs - item.createdAtMs >= SSH_OPERATION_ROUTE_SECRET_TTL_MS) {
        scrubSecrets(item.secrets);
      } else {
        next.push(item);
      }
    }
    this.pending = next;
    this.scheduleCleanup();
  }

  clearAll(): void {
    this.cancelCleanupTimer();
    for (let index: number = 0; index < this.pending.length; index++) {
      scrubSecrets(this.pending[index].secrets);
    }
    this.pending = [];
  }

  pendingCountForTest(): number { return this.pending.length; }

  private cancelCleanupTimer(): void {
    if (this.cleanupTimerId === -1) { return; }
    this.timer.cancel(this.cleanupTimerId);
    this.cleanupTimerId = -1;
  }

  private scheduleCleanup(): void {
    this.cancelCleanupTimer();
    if (this.pending.length === 0) { return; }
    const nowMs: number = this.clock.now();
    let delayMs: number = SSH_OPERATION_ROUTE_SECRET_TTL_MS;
    for (let index: number = 0; index < this.pending.length; index++) {
      const createdAtMs: number = this.pending[index].createdAtMs;
      const remainingMs: number = createdAtMs + SSH_OPERATION_ROUTE_SECRET_TTL_MS - nowMs;
      delayMs = Math.min(delayMs, Math.max(0, remainingMs));
    }
    this.cleanupTimerId = this.timer.schedule((): void => {
      this.cleanupTimerId = -1;
      this.cleanup();
    }, delayMs);
  }
}

export class SshOperationRouteSecretResult {
  ok: boolean = false;
  code: string = 'E-SSH-OPERATION-ROUTE-SECRETS';
  message: string = 'SSH 连接路径凭据不可用';
  secrets: SshOperationRouteSecrets = { proxyPassword: '', jumpHandoffs: [] };
}

function failure(code: string, message: string): SshOperationRouteSecretResult {
  const result: SshOperationRouteSecretResult = new SshOperationRouteSecretResult();
  result.code = code;
  result.message = message;
  return result;
}

function routeNeedsTransientSecrets(plan: SshProxyRuntimePlan): boolean {
  if (!plan.valid || plan.source !== 'profile') { return false; }
  if (isRustDeskTunnelRouteType(plan.route.type)) { return true; }
  if ((plan.route.type === 'http_connect' || plan.route.type === 'socks5') &&
    plan.proxyAuthRequired) { return true; }
  return plan.route.type === 'ssh_jump' && plan.route.hops.length > 0;
}

export function sshOperationRouteSecretsMatchPlan(plan: SshProxyRuntimePlan,
  secrets: SshOperationRouteSecrets): boolean {
  if (sshOperationRouteHasNonReplayableAuthentication(plan)) { return false; }
  if (isRustDeskTunnelRouteType(plan.route.type)) {
    return secrets.proxyPassword.length > 0 && secrets.jumpHandoffs.length === 0;
  }
  if ((plan.route.type === 'http_connect' || plan.route.type === 'socks5') &&
    plan.proxyAuthRequired) {
    return secrets.proxyPassword.length > 0;
  }
  if (plan.route.type !== 'ssh_jump' ||
    secrets.jumpHandoffs.length !== plan.route.hops.length) { return false; }
  for (let index: number = 0; index < plan.route.hops.length; index++) {
    const hop: SshJumpHop = plan.route.hops[index];
    const handoff: SshJumpHopHandoff = secrets.jumpHandoffs[index];
    if (hop.authMethod === 'password' && (handoff.password || '').length === 0) { return false; }
  }
  return true;
}

/** Resolve credentials that are already available in device-local memory. */
export class SshOperationRouteSecretService {
  private static instance: SshOperationRouteSecretService;
  private readonly loader: ExtensionLoader = ExtensionLoader.getInstance();
  private readonly keys: KeyVaultService = KeyVaultService.getInstance();
  private readonly broker: SshOperationRouteSecretBroker =
    new SshOperationRouteSecretBroker();

  static getInstance(): SshOperationRouteSecretService {
    if (!SshOperationRouteSecretService.instance) {
      SshOperationRouteSecretService.instance = new SshOperationRouteSecretService();
    }
    return SshOperationRouteSecretService.instance;
  }

  stage(host: RemoteHost, plan: SshProxyRuntimePlan,
    scope: SshOperationRouteSecretScope,
    secrets: SshOperationRouteSecrets): boolean {
    if (!routeNeedsTransientSecrets(plan) ||
      !sshOperationRouteSecretsMatchPlan(plan, secrets)) {
      return false;
    }
    const binding: SshOperationRouteSecretBinding | null =
      this.binding(host, plan, scope);
    return binding !== null && this.broker.put(binding, secrets);
  }

  clear(host: RemoteHost, plan: SshProxyRuntimePlan,
    scope: SshOperationRouteSecretScope): void {
    const binding: SshOperationRouteSecretBinding | null =
      this.binding(host, plan, scope);
    if (binding !== null) { this.broker.clear(binding); }
  }

  clearAll(): void { this.broker.clearAll(); }

  resolve(host: RemoteHost, plan: SshProxyRuntimePlan,
    legacyProxyPassphrase: string = '',
    scope?: SshOperationRouteSecretScope): SshOperationRouteSecretResult {
    if (!plan.valid) {
      return failure(plan.code || 'E-SSH-OPERATION-ROUTE',
        plan.message || t('ssh.sshoperationconfigpolicy.a78905', undefined, 'SSH 连接路径无效'));
    }
    if (sshOperationRouteHasNonReplayableAuthentication(plan)) {
      return failure('E-SSH-OPERATION-HOP-INTERACTIVE-NONREPLAYABLE',
        t('ssh.sshoperationroutesecretservi.ca5c9c', undefined, '键盘交互或 OTP 必须在每个辅助 SSH 会话中重新认证，这个操作没有执行'));
    }
    if (isRustDeskTunnelRouteType(plan.route.type)) {
      return this.resolveRustDeskTunnel(host, plan, scope);
    }
    let staged: SshOperationRouteSecrets | null = null;
    if (routeNeedsTransientSecrets(plan) && scope !== undefined) {
      const binding: SshOperationRouteSecretBinding | null =
        this.binding(host, plan, scope);
      if (binding !== null) { staged = this.broker.take(binding); }
    }
    let proxyPassword: string = '';
    if ((plan.route.type === 'http_connect' || plan.route.type === 'socks5') &&
      plan.proxyAuthRequired) {
      proxyPassword = plan.source === 'legacy' ? host.sshProxyPassword :
        (staged === null ? '' : staged.proxyPassword);
      if (proxyPassword.length === 0) {
        if (staged !== null) { scrubSecrets(staged); }
        return failure('E-SSH-OPERATION-PROXY-PASSWORD',
          t('ssh.sshoperationroutesecretservi.3f31ac', undefined, '该连接路径需要一次性代理密码'));
      }
    }
    if (plan.route.type !== 'ssh_jump') {
      if (staged !== null) { scrubSecrets(staged); }
      return this.success(proxyPassword, []);
    }
    if (!sshProxyRuntimeHasStrictJumpBindings(plan)) {
      if (staged !== null) { scrubSecrets(staged); }
      return failure('E-SSH-OPERATION-JUMP-HOSTKEY',
        t('ssh.sshoperationconfigpolicy.afbbaa', undefined, 'ProxyJump 每一跳都必须先确认主机指纹'));
    }
    if (plan.source === 'profile' && (staged === null ||
      staged.jumpHandoffs.length !== plan.route.hops.length)) {
      if (staged !== null) { scrubSecrets(staged); }
      return failure('E-SSH-OPERATION-HOP-SECRETS',
        t('ssh.sshoperationroutesecretservi.12fb09', undefined, 'ProxyJump 各跳的一次性凭据不可用'));
    }
    const handoffs: SshJumpHopHandoff[] = [];
    for (let index: number = 0; index < plan.route.hops.length; index++) {
      const hop: SshJumpHop = plan.route.hops[index];
      const prefix: string = t('ssh.sshterminal.f49534', undefined, '第 ') + (index + 1).toString() + t('ssh.sshconnectionpreflightsheet.d21981', undefined, ' 跳');
      const stagedHandoff: SshJumpHopHandoff | null = staged === null ? null :
        staged.jumpHandoffs[index];
      if (hop.authMethod === 'password') {
        const password: string = plan.source === 'legacy' && index === 0 ?
          host.sshProxyPassword : (stagedHandoff === null ? '' : (stagedHandoff.password || ''));
        if (password.length === 0) {
          if (staged !== null) { scrubSecrets(staged); }
          return failure('E-SSH-OPERATION-HOP-PASSWORD', prefix + t('ssh.sshoperationroutesecretservi.49bdbb', undefined, '需要一次性 SSH 密码'));
        }
        handoffs.push({ password, privateKeyPem: '', privateKeyPassphrase: '',
          keyboardInteractiveResponses: [] });
        continue;
      }
      if (hop.authMethod === 'kbd-interactive') {
        if (staged !== null) { scrubSecrets(staged); }
        return failure('E-SSH-OPERATION-HOP-INTERACTIVE-NONREPLAYABLE',
          prefix + t('ssh.sshoperationroutesecretservi.bb87c7', undefined, '键盘交互或 OTP 不能重复使用'));
      }
      const keyId: string = index < plan.hopKeyIds.length ? plan.hopKeyIds[index] : '';
      const key = this.keys.getSshKey(keyId);
      if (key === undefined || key.privateKey.length === 0) {
        if (staged !== null) { scrubSecrets(staged); }
        return failure('E-SSH-OPERATION-HOP-KEY', prefix + t('ssh.sshkeycard.543c44', undefined, '私钥不可用'));
      }
      let passphrase: string = plan.source === 'legacy' && index === 0 ?
        (legacyProxyPassphrase || host.sshProxyKeyPassphrase) :
        (stagedHandoff === null ? '' : (stagedHandoff.privateKeyPassphrase || ''));
      const info: SshPrivateKeyInfo = this.loader.inspectSshPrivateKey(
        key.privateKey, passphrase);
      if (!info.ok) {
        if (staged !== null) { scrubSecrets(staged); }
        return failure('E-SSH-OPERATION-HOP-PASSPHRASE',
          prefix + t('ssh.sshoperationroutesecretservi.09df92', undefined, '私钥密码不可用'));
      }
      if (!info.encrypted) { passphrase = ''; }
      handoffs.push({ password: '', privateKeyPem: key.privateKey,
        privateKeyPassphrase: passphrase, keyboardInteractiveResponses: [] });
    }
    if (staged !== null) { scrubSecrets(staged); }
    return this.success(proxyPassword, handoffs);
  }

  /**
   * A tunnel's secrets are the RustDesk device password (and server key / token) of the linked RustDesk host. A
   * password staged by the connect that just happened wins (a one-time password the person typed is only
   * available that way); otherwise the stored one is read. Either way, missing means refused: the policy never
   * reads "no password needed" out of an empty value.
   */
  private resolveRustDeskTunnel(host: RemoteHost, plan: SshProxyRuntimePlan,
    scope?: SshOperationRouteSecretScope): SshOperationRouteSecretResult {
    const part = plan.route.rustdesk;
    if (part === undefined) {
      return failure('E-SSH-OPERATION-RUSTDESK-ROUTE', t('ssh.sshoperationconfigpolicy.c6be4d', undefined, 'RustDesk 设备信息缺失'));
    }
    let staged: SshOperationRouteSecrets | null = null;
    if (scope !== undefined) {
      const binding: SshOperationRouteSecretBinding | null = this.binding(host, plan, scope);
      if (binding !== null) { staged = this.broker.take(binding); }
    }
    let proxyPassword: string = staged === null ? '' : staged.proxyPassword;
    let serverKey: string = staged === null ? '' : (staged.rustdeskServerKey || '');
    let token: string = staged === null ? '' : (staged.rustdeskToken || '');
    if (staged !== null) { scrubSecrets(staged); }
    if (proxyPassword.length === 0 || (serverKey.length === 0 && token.length === 0)) {
      const source = rustDeskTunnelSecretSource();
      if (source !== null) {
        const stored = source.secretsFor(host.id);
        if (stored !== null) {
          if (proxyPassword.length === 0) { proxyPassword = stored.password; }
          if (serverKey.length === 0) { serverKey = stored.serverKey; }
          if (token.length === 0) { token = stored.token; }
        }
      }
    }
    if (proxyPassword.length === 0) {
      return failure('E-SSH-OPERATION-RUSTDESK-PASSWORD', t('ssh.sshoperationroutesecretservi.eef7cc', undefined, 'RustDesk 访问密码不可用，请先用「SSH 连接」连接一次'));
    }
    const result: SshOperationRouteSecretResult = new SshOperationRouteSecretResult();
    result.ok = true;
    result.code = '';
    result.message = '';
    result.secrets = { proxyPassword, jumpHandoffs: [], rustdeskServerKey: serverKey, rustdeskToken: token };
    return result;
  }

  private binding(host: RemoteHost, plan: SshProxyRuntimePlan,
    scope: SshOperationRouteSecretScope): SshOperationRouteSecretBinding | null {
    const ownerScopeId: string = scope.ownerScopeId.trim();
    const storeIdentity: string = scope.storeIdentity.trim();
    if (host.protocol !== 'ssh' || host.id.trim().length === 0 ||
      host.userId.trim().length === 0 || host.userId.trim() !== ownerScopeId ||
      storeIdentity.length === 0 || !Number.isSafeInteger(scope.accountGeneration) ||
      scope.accountGeneration <= 0) { return null; }
    const route = sshHostKeyRouteBinding(host, plan);
    if (!route.ok || route.identity.trim().length === 0) { return null; }
    const binding: SshOperationRouteSecretBinding = {
      ownerScopeId,
      storeIdentity,
      accountGeneration: scope.accountGeneration,
      hostId: host.id.trim(),
      routeIdentity: route.identity.trim()
    };
    return bindingIsValid(binding) ? binding : null;
  }

  private success(proxyPassword: string,
    jumpHandoffs: SshJumpHopHandoff[]): SshOperationRouteSecretResult {
    const result: SshOperationRouteSecretResult = new SshOperationRouteSecretResult();
    result.ok = true;
    result.code = '';
    result.message = '';
    result.secrets = { proxyPassword, jumpHandoffs };
    return result;
  }
}
