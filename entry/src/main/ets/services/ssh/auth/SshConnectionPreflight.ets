import { savedSshJumpPassword } from '../../SshJumpHostOptionPolicy';
import { common } from '@kit.AbilityKit';
import { AccountSessionCoordinator } from '../../AccountSessionCoordinator';
import { AccountScopeToken } from '../../AccountScopePolicy';
import { ExtensionLoader, SshNativeConnectPromise } from '../../ExtensionLoader';
import { HostSyncService } from '../../HostSyncService';
import { KeyVaultService } from '../../KeyVaultService';
import { RemoteHost } from '../../../model/RemoteHost';
import { SshKey } from '../../../model/SshKey';
import { SshProxyProfileStore } from '../../SshProxyProfileStore';
import { resolveSshProxyRuntimePlan, SshProxyRuntimePlan } from '../../SshProxyRuntimePolicy';
import {
  sshHostKeyRouteBinding, sshHostKeyPinsForRoute
} from '../../SshHostKeyTrustPolicy';
import { SshSettingsService } from '../../SshSettingsService';
import { SessionConfig, SshAuthPromptRequest, SshJumpHopHandoff } from '../../../types/rdpnapi';
import { persistSshHostKeyTrust } from './SshHostKeyTrustWriter';
import { SshAuthenticatedHandoff } from './SshAuthenticatedHandoff';
import { SshOperationRouteSecretService } from '../../SshOperationRouteSecretService';
import { RustDeskTunnelHostService } from '../../rustdesktunnel/RustDeskTunnelHostService';
import { RustDeskTunnelSecrets, rustDeskTunnelSecretSource } from '../../rustdesktunnel/RustDeskTunnelSecretSource';
import { RustDeskTunnelSecretLoad } from '../../rustdesktunnel/RustDeskTunnelTableStore';
import { RustDeskTunnelFormEntry } from '../../rustdesktunnel/RustDeskTunnelFormMemory';
import {
  isRustDeskTunnelHostId,
  rustDeskTunnelDisplayTarget,
  rustDeskTunnelInteractiveRoute
} from '../../rustdesktunnel/RustDeskTunnelRoutePolicy';
import {
  RustDeskTunnelErrorView,
  RustDeskTunnelSecurityMemory,
  rustDeskTunnelErrorView,
  rustDeskTunnelLoginNote,
  rustDeskTunnelSecurityMemory
} from '../../rustdesktunnel/RustDeskTunnelPresentationPolicy';
import { t } from '../../i18n/I18nService';
import { sshAgentForwardingFor, sshCompressionFor, sshLegacyAlgorithmsFor } from '../SshConnectionOptionsPolicy';

/** A vault key the user may pick when this device has no key saved for the host. */
export interface SshCredentialKeyOption { id: string; label: string; fingerprint: string; }
/** keyId selects a vault key; otherwise password is used. Both empty means cancelled. */
export interface SshCredentialChoice { keyId: string; password: string; }

export interface SshPreflightInteraction {
  active: () => boolean;
  beforeNativeStart?: () => Promise<boolean>;
  nativeStartAllowed?: () => boolean;
  secret: (title: string, label: string) => Promise<string>;
  credential: (label: string, keys: SshCredentialKeyOption[]) => Promise<SshCredentialChoice>;
  prompt: (request: SshAuthPromptRequest | null) => void;
  cancelled: () => void;
}

/** Owns a detached login while the host list remains visible. No terminal UI is mounted. */
export class SshConnectionPreflight {
  private loader: ExtensionLoader = ExtensionLoader.getInstance();
  private hosts: HostSyncService = HostSyncService.getInstance();
  private profiles: SshProxyProfileStore = new SshProxyProfileStore();
  private scope: AccountScopeToken = AccountSessionCoordinator.getInstance().currentScope();
  private hostId: string = '';
  private routeIdentity: string = '';
  private username: string = '';
  private hostOwnerId: string = '';
  private sessionId: number = 0;
  private generation: number = 0;
  private polling: number = -1;
  private live: boolean = false;
  private request: number = 0;
  private promptId: number = 0;
  private handledPromptId: number = 0;
  private interaction: SshPreflightInteraction;
  // SSH over RustDesk: what the device connection turned out to be, and whether the person answered the
  // unencrypted-channel question during it. Read by the caller after connect().
  private deviceSecurity: number = 0;
  private plainNoticeAnswered: boolean = false;
  private typedSshPassword: string = '';
  private saveSshPasswordAfterSuccess: boolean = false;

  constructor(interaction: SshPreflightInteraction) { this.interaction = interaction; }

  private current(request: number = this.request): boolean {
    if (request !== this.request || !this.live || !this.interaction.active()) { return false; }
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    if (scope.ownerScopeId !== this.scope.ownerScopeId || scope.generation !== this.scope.generation ||
      scope.storeIdentity !== this.scope.storeIdentity) { return false; }
    const host = this.hosts.getHost(this.hostId);
    if (host === undefined || host.protocol !== 'ssh' || host.username !== this.username ||
      host.userId !== this.hostOwnerId) { return false; }
    const binding = sshHostKeyRouteBinding(host,
      resolveSshProxyRuntimePlan(host, this.profiles.load(host.id)));
    return binding.ok && binding.identity === this.routeIdentity;
  }

  /** How the device connection was secured (1 unencrypted, 2 encrypted, 3 verified), 0 when unknown / not a tunnel. */
  channelSecurity(): number { return this.deviceSecurity; }

  /** The SSH password the person typed during this connect, handed over once so the caller may save it. */
  takeTypedSshPassword(): string {
    const value: string = this.typedSshPassword;
    this.typedSshPassword = '';
    return value;
  }

  cancel(): void {
    this.request++;
    this.typedSshPassword = this.live ? this.typedSshPassword : '';
    this.live = false;
    if (this.polling !== -1) { clearInterval(this.polling); this.polling = -1; }
    if (this.sessionId > 0) {
      if (this.promptId > 0) {
        this.loader.cancelSshAuthPrompt(this.sessionId, this.generation, this.promptId);
      }
      this.loader.disconnectSshSession(this.sessionId);
    }
    this.sessionId = 0;
    this.promptId = 0;
    this.interaction.prompt(null);
    this.interaction.cancelled();
    // D18: a first connection that did not authenticate leaves no host behind. Only a draft is deleted; a saved host
    // (including one just promoted by a success) is refused by the store and stays.
    if (isRustDeskTunnelHostId(this.hostId)) {
      RustDeskTunnelHostService.getInstance().abandonDraft(this.hostId);
    }
  }

  submit(request: SshAuthPromptRequest, responses: string[], rememberHostKey: boolean = true): boolean {
    if (!this.current() || request.sessionId !== this.sessionId ||
      request.generation !== this.generation || request.requestId !== this.promptId ||
      responses.length !== request.prompts.length) { this.cancel(); return false; }
    if (request.kind === 'host_key' && rememberHostKey && !persistSshHostKeyTrust(request, this.hosts, this.profiles)) {
      this.cancel();
      return false;
    }
    if (request.kind === 'rustdesk_security_notice') { this.plainNoticeAnswered = true; }
    const accepted: boolean = this.loader.respondSshAuthPrompt({
      schemaVersion: request.schemaVersion, requestId: request.requestId,
      sessionId: this.sessionId, generation: this.generation, responses, cancelled: false
    });
    if (!accepted) { this.cancel(); return false; }
    this.handledPromptId = request.requestId;
    this.promptId = 0;
    this.interaction.prompt(null);
    return true;
  }

  private poll(request: number): void {
    if (request !== this.request) { return; }
    if (!this.current(request)) { this.cancel(); return; }
    if (this.sessionId <= 0) { return; }
    const prompt = this.loader.getSshAuthPrompt(this.sessionId, this.generation);
    if (prompt === null || prompt.requestId === this.handledPromptId || prompt.requestId === this.promptId) {
      return;
    }
    this.promptId = prompt.requestId;
    this.interaction.prompt(prompt);
  }

  private async secret(request: number, title: string, label: string): Promise<string> {
    this.requireCurrent(request);
    const value: string = await this.interaction.secret(title, label);
    if (!this.current(request) || value.length === 0) { throw new Error(t('ssh.sshconnectionpreflight.c212c3', undefined, '已取消 SSH 鉴权')); }
    return value;
  }

  private async credential(request: number, label: string): Promise<SshCredentialChoice> {
    this.requireCurrent(request);
    const keys: SshCredentialKeyOption[] = KeyVaultService.getInstance().getAllSshKeys()
      .filter((key: SshKey): boolean => key.privateKey.length > 0)
      .map((key: SshKey): SshCredentialKeyOption => ({ id: key.id, label: key.label || key.comment || t('ssh.sshconnectionpreflight.ed89a7', undefined, 'SSH 密钥'),
        fingerprint: key.fingerprint }));
    const choice: SshCredentialChoice = await this.interaction.credential(label, keys);
    if (!this.current(request) || (choice.keyId.length === 0 && choice.password.length === 0)) {
      throw new Error(t('ssh.sshconnectionpreflight.c212c3', undefined, '已取消 SSH 鉴权'));
    }
    if (choice.keyId.length > 0 && keys.every((key: SshCredentialKeyOption): boolean => key.id !== choice.keyId)) {
      throw new Error(t('ssh.sshconnectionpreflight.1907d6', undefined, '所选私钥不可用'));
    }
    return choice;
  }

  private requireCurrent(request: number): void {
    if (!this.current(request)) {
      throw new Error(t('ssh.sshconnectionpreflight.c45128', undefined, 'SSH 主机或账号状态已变化，请重新连接'));
    }
  }

  private async keyPassphrase(request: number, key: string, saved: string, label: string): Promise<string> {
    this.requireCurrent(request);
    const info = await this.loader.inspectSshPrivateKeyAsync(key, saved);
    this.requireCurrent(request);
    if (info.ok && (!info.encrypted || saved.length > 0)) { return info.encrypted ? saved : ''; }
    const passphrase: string = await this.secret(request, t('ssh.sshconnectionpreflight.b4715a', undefined, 'SSH 私钥认证'), label + t('ssh.sshconnectionpreflight.3ec3d7', undefined, '的私钥密码'));
    const retry = await this.loader.inspectSshPrivateKeyAsync(key, passphrase);
    this.requireCurrent(request);
    if (!retry.ok) {
      throw new Error(t('ssh.sshconnectionpreflight.d4f1e7', undefined, '私钥密码错误或密钥不可用'));
    }
    return passphrase;
  }

  private async jumpHandoffs(request: number, host: RemoteHost, plan: SshProxyRuntimePlan): Promise<SshJumpHopHandoff[]> {
    const handoffs: SshJumpHopHandoff[] = [];
    for (let index: number = 0; index < plan.route.hops.length; index++) {
      const hop = plan.route.hops[index];
      const label: string = t('ssh.sshterminal.f49534', undefined, '第 ') + (index + 1).toString() + t('ssh.sshterminal.78f85a', undefined, ' 跳 ') + hop.username + '@' + hop.host;
      const legacy: boolean = plan.source === 'legacy' && index === 0;
      let password: string = '';
      let key: string = '';
      let passphrase: string = '';
      if (hop.authMethod === 'password') {
        password = legacy ? host.sshProxyPassword : '';
        if (password.length === 0) { password = savedSshJumpPassword(this.hosts.getAllHosts(), hop); }
        if (password.length === 0) { password = await this.secret(request, t('ssh.sshterminal.138223', undefined, 'ProxyJump 认证'), label + t('ssh.sshconnectionpreflight.a04746', undefined, '的 SSH 密码')); }
      } else if (hop.authMethod === 'publickey') {
        const keyId: string = plan.hopKeyIds[index] || (legacy ? host.sshProxyKeyId : '');
        key = KeyVaultService.getInstance().getSshKey(keyId)?.privateKey || '';
        if (key.length === 0) { throw new Error(label + t('ssh.sshconnectionpreflight.339153', undefined, '的私钥不可用')); }
        passphrase = await this.keyPassphrase(request, key, legacy ? host.sshProxyKeyPassphrase : '', label);
      }
      // KBI/MFA must be answered live after the native broker issues its challenge.
      handoffs.push({ password, privateKeyPem: key, privateKeyPassphrase: passphrase,
        keyboardInteractiveResponses: [] });
    }
    return handoffs;
  }

  private deviceSecretsOf(hostId: string): RustDeskTunnelSecrets | null {
    const source = rustDeskTunnelSecretSource();
    return source === null ? null : source.secretsFor(hostId);
  }

  /**
   * The tunnel is up and the device logged in: remember how the device connection was secured (D17), and turn a
   * draft into a host (D18). A host that cannot be remembered is not worth a session that nobody can reopen, so
   * the failure ends the connect.
   */
  private finishTunnel(hostId: string, sessionId: number): void {
    const snapshot = this.loader.getSshSessionSnapshot(sessionId, this.generation);
    this.deviceSecurity = snapshot.rustdeskChannelSecurity === undefined ? 0 : snapshot.rustdeskChannelSecurity;
    const service: RustDeskTunnelHostService = RustDeskTunnelHostService.getInstance();
    const record = service.record(hostId, true);
    if (record === null) { throw new Error(t('ssh.sshconnectionpreflight.255661', undefined, 'SSH 主机已移除')); }
    const memory: RustDeskTunnelSecurityMemory = rustDeskTunnelSecurityMemory(
      this.deviceSecurity, this.plainNoticeAnswered, record.lastSecure);
    if (memory.lastSecure === 'verified' || memory.lastSecure === 'plain') {
      const wrote = service.setSecurity(hostId, memory.lastSecure, memory.acknowledgePlain || record.plainAck);
      if (!wrote.ok) { throw new Error(t('ssh.sshconnectionpreflight.72ed6b', undefined, '无法保存设备连接状态，请重试')); }
    }
    if (!service.promote(hostId).ok) { throw new Error(t('ssh.sshconnectionpreflight.bb6021', undefined, '无法保存主机，请重试')); }
    // The SSH password goes to the master-password-protected table only when the person chose "保存密码" and the
    // store is ready; a refusal (locked, no master password) does not undo a connection that worked.
    if (this.saveSshPasswordAfterSuccess && this.typedSshPassword.length > 0) {
      service.saveSshSecret(hostId, this.typedSshPassword, '');
    }
    this.typedSshPassword = '';
  }

  async connect(hostId: string, context: common.Context): Promise<string> {
    this.cancel();
    if (!this.interaction.active()) { throw new Error(t('ssh.sshconnectionpreflight.c212c3', undefined, '已取消 SSH 鉴权')); }
    if (!this.profiles.init(context)) { throw new Error(t('ssh.sshconnectionpreflight.459fe0', undefined, 'SSH 连接方式存储不可读')); }
    const host = this.hosts.getHost(hostId);
    if (host === undefined || host.protocol !== 'ssh') { throw new Error(t('ssh.sshconnectionpreflight.4649f1', undefined, 'SSH 主机不存在')); }
    const plan = resolveSshProxyRuntimePlan(host, this.profiles.load(host.id));
    const binding = sshHostKeyRouteBinding(host, plan);
    if (!plan.valid || !binding.ok) { throw new Error(plan.message || t('ssh.sshoperationconfigpolicy.a78905', undefined, 'SSH 连接路径无效')); }
    this.scope = AccountSessionCoordinator.getInstance().currentScope();
    this.hostId = host.id;
    this.username = host.username;
    this.hostOwnerId = host.userId;
    this.routeIdentity = binding.identity;
    this.handledPromptId = 0;
    this.deviceSecurity = 0;
    this.plainNoticeAnswered = false;
    this.typedSshPassword = '';
    this.saveSshPasswordAfterSuccess = false;
    this.live = true;
    const request: number = this.request;
    this.polling = setInterval((): void => { this.poll(request); }, 160);
    let config: SessionConfig | null = null;
    try {
      const resumed: string = SshAuthenticatedHandoff.getInstance().resume(host, plan);
      if (resumed.length > 0) { this.cancel(); return resumed; }
      let key: string = host.sshKeyData;
      if (host.sshKeyId.length > 0) {
        key = KeyVaultService.getInstance().getSshKey(host.sshKeyId)?.privateKey || '';
      }
      let useKey: boolean = host.sshUseKey;
      let storedPassphrase: string = host.sshKeyPassphrase;
      let password: string = host.password;
      // SSH over RustDesk: the stored SSH secrets of the tunnel host (a locked, conflicting or migrating store reads
      // as "nothing"; the entry decision already unlocked it when something was saved).
      const tunnel: boolean = isRustDeskTunnelHostId(host.id);
      let loginNote: string = '';
      if (tunnel) {
        const saved: RustDeskTunnelSecretLoad = RustDeskTunnelHostService.getInstance().loadSshSecret(host.id);
        // Still locked here means the person declined the unlock (C4 asked first): the prompt below is the answer, not
        // an error. An unreadable, conflicting or migrating store says so under the prompt (spec 10c-10f).
        if (saved.status === 'ready') {
          password = saved.password;
          if (storedPassphrase.length === 0) { storedPassphrase = saved.passphrase; }
        } else {
          loginNote = rustDeskTunnelLoginNote(saved.status);
        }
      }
      if (useKey && key.length === 0) {
        // This device lacks the host's key: ask for this connection only.
        const choice: SshCredentialChoice = await this.credential(request, host.username + '@' + host.host);
        if (choice.keyId.length > 0) {
          key = KeyVaultService.getInstance().getSshKey(choice.keyId)?.privateKey || '';
          storedPassphrase = '';
          if (key.length === 0) { throw new Error(t('ssh.sshconnectionpreflight.1907d6', undefined, '所选私钥不可用')); }
        } else {
          useKey = false; password = choice.password;
        }
      }
      const passphrase: string = useKey ? await this.keyPassphrase(request, key, storedPassphrase, t('ssh.sshconnectionpreflightsheet.d24ba7', undefined, '目标主机')) : '';
      if (useKey) { password = ''; }
      if (tunnel && !useKey && password.length === 0) {
        // The form's password (typed into "SSH 连接", held in memory once) before asking again.
        const formEntry: RustDeskTunnelFormEntry | null = RustDeskTunnelHostService.getInstance().takeFormSecret(host.id);
        if (formEntry !== null) {
          password = formEntry.secret;
          this.saveSshPasswordAfterSuccess = formEntry.saveAfterSuccess;
        } else {
          // Step 3 of the three layers: the SSH password, labelled as such (not the RustDesk password).
          password = await this.secret(request, t('ssh.sshterminal.0c953d', undefined, 'SSH 密码'), t('ssh.sshconnectionpreflight.42bc22', undefined, '用户 ') + host.username + ' @ ' +
            rustDeskTunnelDisplayTarget(plan.route) + (loginNote.length > 0 ? '\n' + loginNote : ''));
        }
        this.typedSshPassword = password;
      }
      let proxyPassword: string = '';
      let rustdeskServerKey: string = '';
      let rustdeskToken: string = '';
      if (tunnel) {
        // The RustDesk device password and relay key of the linked host travel in the transient route-secret slots.
        // `null`: the linked device is gone or its key cannot be read; nothing is sent anywhere.
        const device: RustDeskTunnelSecrets | null = this.deviceSecretsOf(host.id);
        if (device === null) { throw new Error(t('ssh.sshterminal.447b8d', undefined, '关联的 RustDesk 设备信息暂不可用，没有发起连接')); }
        proxyPassword = device.password;
        rustdeskServerKey = device.serverKey;
        rustdeskToken = device.token;
      }
      if (plan.proxyAuthRequired && (plan.route.type === 'http_connect' || plan.route.type === 'socks5')) {
        proxyPassword = await this.secret(request, t('ssh.sshconnectionpreflight.99892b', undefined, '代理认证'), plan.proxyUsername + t('ssh.sshterminal.8ef42f', undefined, ' 的代理密码'));
      }
      const jumpHandoffs: SshJumpHopHandoff[] = await this.jumpHandoffs(request, host, plan);
      this.requireCurrent(request);
      const pins = sshHostKeyPinsForRoute(host, plan);
      const settings: SshSettingsService = new SshSettingsService();
      settings.init(context);
      config = {
        protocol: 'ssh', host: host.host, port: host.port, username: host.username, password,
        width: 80, height: 24, customHostname: host.customHostname,
        gatewayHost: '', gatewayPort: 0, domain: '', codec: '', multiMonitor: false,
        monitorCount: 1, colorDepth: 32, authMethod: useKey ? 'publickey' : 'password',
        privateKeyPem: useKey ? key : '', privateKeyPassphrase: passphrase,
        sshLocale: settings.getSshSessionLocale(host.id),
        sshRoute: tunnel ? rustDeskTunnelInteractiveRoute(plan.route) : plan.route, sshJumpHopHandoffs: jumpHandoffs,
        sshProxyType: plan.route.type, sshProxyHost: plan.proxyHost, sshProxyPort: plan.proxyPort,
        sshProxyUsername: plan.proxyUsername, sshProxyPassword: proxyPassword,
        sshRustDeskServerKey: rustdeskServerKey, sshRustDeskToken: rustdeskToken,
        sshProxyAuthMethod: plan.route.type === 'ssh_jump' && plan.route.hops.length > 0
          ? plan.route.hops[0].authMethod : undefined,
        sshProxyPrivateKeyPem: '', sshProxyPrivateKeyPassphrase: '',
        expectedHostKeyRawBase64: pins.rawBase64, expectedHostKeyFingerprintSha256: pins.fingerprintSha256,
        sshHostKeyPromptEnabled: true,
        sshTargetHostKeyStrict: false,
        sshTrustHostId: host.id, sshHostKeyRouteIdentity: binding.identity,
        sshLegacyAlgorithms: sshLegacyAlgorithmsFor(host), sshCompression: sshCompressionFor(host),
        sshAgentForwarding: sshAgentForwardingFor(host, useKey, useKey ? key : ''),
        sshJumpHostKeyRawBase64: host.sshJumpHostKeyRawBase64,
        sshJumpHostKeyFingerprintSha256: host.sshJumpHostKeyFingerprintSha256
      };
      if (!await this.loader.waitForPendingTeardown() || !this.current(request)) {
        throw new Error(t('ssh.sshconnectionpreflight.e0e6fc', undefined, 'SSH 连接已取消或上一会话尚未清理'));
      }
      if (this.interaction.beforeNativeStart !== undefined && (!await this.interaction.beforeNativeStart() ||
        !this.current(request) || this.interaction.nativeStartAllowed?.() !== true)) {
        throw new Error('E-WORKSPACE-ADMISSION-STALE');
      }
      const promise: SshNativeConnectPromise = this.loader.connectSshAsync(config, false);
      this.sessionId = promise.sessionId;
      this.generation = promise.generation;
      const result: number = await promise;
      if (!this.current(request)) {
        if (result > 0) { this.loader.disconnectSshSession(result); }
        throw new Error(t('ssh.sshconnectionpreflight.3ee198', undefined, 'SSH 连接已取消'));
      }
      if (tunnel && result <= 0) {
        // The page shows plain language per layer (plan 4.9), never the number.
        const failure: RustDeskTunnelErrorView = rustDeskTunnelErrorView(result, host.username);
        throw new Error(failure.cancelled ? t('ssh.sshterminal.a5ffdc', undefined, '已取消') : failure.title + t('common.punct.colon_sep', undefined, '：') + failure.description);
      }
      if (result <= 0 || result !== this.sessionId) { throw new Error(t('ssh.sshconnectionpreflight.211ff3', undefined, 'SSH 鉴权或连接失败（') + result + t('common.punct.close_paren', undefined, '）')); }
      const currentHost: RemoteHost | undefined = this.hosts.getHost(host.id);
      if (currentHost === undefined) { throw new Error(t('ssh.sshconnectionpreflight.255661', undefined, 'SSH 主机已移除')); }
      const currentPlan = resolveSshProxyRuntimePlan(currentHost, this.profiles.load(host.id));
      if (tunnel) { this.finishTunnel(currentHost.id, result); }
      const token: string = SshAuthenticatedHandoff.getInstance().stage(
        currentHost, currentPlan, this.scope, result, this.generation);
      if (token.length === 0) { throw new Error(t('ssh.sshconnectionpreflight.76982f', undefined, 'SSH 已鉴权会话交接失败')); }
      SshOperationRouteSecretService.getInstance().stage(currentHost, currentPlan, {
        ownerScopeId: this.scope.ownerScopeId, storeIdentity: this.scope.storeIdentity,
        accountGeneration: this.scope.generation
      }, { proxyPassword, jumpHandoffs, rustdeskServerKey, rustdeskToken });
      this.sessionId = 0; // The handoff receipt now owns expiry and cleanup.
      this.cancel();
      return token;
    } catch (error) {
      if (this.request === request) { this.cancel(); }
      throw new Error(error instanceof Error ? error.message : t('ssh.sshconnectionpreflight.048d83', undefined, 'SSH 鉴权失败'));
    } finally {
      if (config !== null) {
        config.password = ''; config.privateKeyPem = ''; config.privateKeyPassphrase = '';
        config.sshProxyPassword = '';
        config.sshRustDeskServerKey = ''; config.sshRustDeskToken = '';
        config.sshJumpHopHandoffs?.forEach((hop: SshJumpHopHandoff): void => {
          hop.password = ''; hop.privateKeyPem = ''; hop.privateKeyPassphrase = '';
          hop.keyboardInteractiveResponses = [];
        });
        config.sshJumpHopHandoffs = [];
      }
    }
  }
}
