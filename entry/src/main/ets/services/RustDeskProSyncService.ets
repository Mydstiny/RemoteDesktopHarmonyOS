import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  RustDeskProAccountState,
  rustDeskProAccessTokenFingerprint,
  rustDeskProTokenGeneration,
  rustDeskProTokenMatchesConnection
} from '../model/RustDeskProModels';
import { HostSyncService } from './HostSyncService';
import { RustDeskProApiService } from './RustDeskProApiService';
import { RustDeskProCredentialStore } from './RustDeskProCredentialStore';
import {
  normalizeRustDeskProServerUrl,
  rustDeskProSyncWarning,
  RustDeskProApiError,
  RustDeskProLoginChallenge,
  RustDeskProLoginResult,
  RustDeskProOidcProvider
} from './RustDeskProApiPolicy';
import { RustDeskProReconcileResult } from './RustDeskProSyncPolicy';
import { LegacyRustDeskAccountCloudAdapter } from './LegacyRustDeskAccountCloudAdapter';
import { RustDeskAccount } from '../model/RustDeskAccount';
import { RustDeskRelayConfig } from '../model/RustDeskRelayConfig';
import { rustDeskRelayIdFingerprint } from './RustDeskRelaySavePolicy';
import { CloudStore } from './CloudStore';
import {
  AccountSessionLease,
  accountSessionLeaseEquals,
  cloneAccountSessionLease
} from './AccountScopePolicy';
import {
  RustDeskControlPlaneCapabilityIssueResult
} from './RustDeskControlPlaneCapabilityPolicy';
import {
  resolveRustDeskConnectionContext,
  RustDeskConnectionContext
} from './RustDeskConnectionContextPolicy';
import {
  RustDeskControlPlaneProfile
} from './RustDeskControlPlanePolicy';
import {
  cloneRustDeskControlPlaneCapabilityProof
} from '../model/RustDeskControlPlaneCapabilityModels';
import { t } from './i18n/I18nService';

export interface RustDeskProLoginInput {
  id: string
  relayId: string
  serverUrl: string
  username: string
  password: string
  /** Present on the second step: the challenge from `verification_required` and the typed code. */
  challenge?: RustDeskProLoginChallenge
  verificationCode?: string
  /** UI cancellation is checked with the account lease before every commit. */
  isCurrent?: () => boolean
  oidcProvider?: string
  openAuthorization?: (url: string) => Promise<void>
}

interface RustDeskProOperation {
  generation: number;
  lease: AccountSessionLease;
  isCurrent?: () => boolean;
}

/**
 * UI-safe snapshot of the same control-plane gate used before connecting.
 * Never expose the access token through this status object.
 */
export interface RustDeskProControlPlaneStatus {
  profile: RustDeskControlPlaneProfile
  requiresAccount: boolean
  ready: boolean
  tokenProjected: boolean
  code: string
}

export class RustDeskProSyncService {
  private static instance: RustDeskProSyncService;
  private readonly api: RustDeskProApiService = RustDeskProApiService.getInstance();
  private readonly credentials: RustDeskProCredentialStore = RustDeskProCredentialStore.getInstance();
  private readonly hosts: HostSyncService = HostSyncService.getInstance();
  private context: common.Context | null = null;
  private operationGeneration: number = 0;
  private activeOperations: number = 0;

  static getInstance(): RustDeskProSyncService {
    if (!RustDeskProSyncService.instance) {
      RustDeskProSyncService.instance = new RustDeskProSyncService();
    }
    return RustDeskProSyncService.instance;
  }

  init(context: common.Context): void {
    this.context = context;
    this.credentials.init(context);
    // EntryAbility starts this initialization too; HostSyncService safely
    // coalesces concurrent init calls. Pro sync must never race the first
    // CloudStore load and then lose imported hosts.
    void this.initializeCurrentScope(context);
  }

  getAccounts(): RustDeskProAccountState[] {
    return this.credentials.getAll();
  }

  getAccount(accountId: string): RustDeskProAccountState | undefined {
    const id: string = accountId.trim();
    if (id.length === 0) { return undefined; }
    return this.credentials.get(id);
  }

  onDataChange(callback: () => void): () => void {
    return this.credentials.onDataChange(callback);
  }

  async prepareScopeTransition(timeoutMs: number = 10000): Promise<boolean> {
    this.operationGeneration++;
    const startedAt: number = Date.now();
    while (this.activeOperations > 0 &&
      Date.now() - startedAt < Math.max(1, timeoutMs)) {
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 20);
      });
    }
    return this.activeOperations === 0;
  }

  private beginOperation(isCurrent?: () => boolean): RustDeskProOperation {
    const lease: AccountSessionLease | null =
      CloudStore.getInstance().currentAccountLease();
    if (lease === null) {
      throw new RustDeskProApiError('account_scope_unavailable',
        t('rustdesk.rustdeskprosyncservice.96e4ed', undefined, '账号数据还没准备好'));
    }
    this.activeOperations++;
    return {
      generation: this.operationGeneration,
      lease: cloneAccountSessionLease(lease),
      isCurrent
    };
  }

  private endOperation(): void {
    this.activeOperations = Math.max(0, this.activeOperations - 1);
  }

  private operationIsCurrent(operation: RustDeskProOperation): boolean {
    return (operation.isCurrent === undefined || operation.isCurrent()) &&
      operation.generation === this.operationGeneration &&
      accountSessionLeaseEquals(
        CloudStore.getInstance().currentAccountLease(), operation.lease);
  }

  private requireCurrentOperation(operation: RustDeskProOperation): void {
    if (!this.operationIsCurrent(operation)) {
      throw new RustDeskProApiError('account_scope_changed',
        t('rustdesk.rustdeskprosyncservice.728090', undefined, '操作已取消或账号已切换，迟到的结果没有采用'));
    }
  }

  private async initializeCurrentScope(context: common.Context): Promise<void> {
    let operation: RustDeskProOperation | null = null;
    try {
      operation = this.beginOperation();
      await this.hosts.init(context);
      this.requireCurrentOperation(operation);
      this.importCloudAccountMetadata(operation);
    } catch (_err) {
      // A page may initialize while the account scope is still opening or
      // leaving. The active scope will initialize the service again.
    } finally {
      if (operation !== null) { this.endOperation(); }
    }
  }

  private importCloudAccountMetadata(operation: RustDeskProOperation): void {
    this.requireCurrentOperation(operation);
    const relays: RustDeskRelayConfig[] = this.hosts.getAllRelays();
    for (let i = 0; i < relays.length; i++) {
      this.requireCurrentOperation(operation);
      const relay: RustDeskRelayConfig = relays[i];
      let migrated: RustDeskRelayConfig | null = null;
      for (let j = 0; j < relay.accounts.length; j++) {
        const legacy: RustDeskAccount = relay.accounts[j];
        // Released versions called these records "Admin" accounts. They
        // are now Pro metadata; migrate every legacy row without carrying
        // its old password into the new local-only credential model.
        if (!LegacyRustDeskAccountCloudAdapter.isProMetadata(legacy)) {
          if (migrated === null) { migrated = RustDeskRelayConfig.fromJSON(relay.toJSON()); }
          const migratedRow: RustDeskAccount = migrated.accounts[j];
          migrated.accounts[j] = LegacyRustDeskAccountCloudAdapter.toLegacy(
            LegacyRustDeskAccountCloudAdapter.fromLegacy(legacy, relay.apiServer));
          migrated.accounts[j].id = migratedRow.id;
        }
        const local: RustDeskProAccountState | undefined = this.credentials.get(legacy.id);
        if (local !== undefined && local.accessToken.length > 0) { continue; }
        this.requireCurrentOperation(operation);
        this.saveCredentialOrThrow(
          LegacyRustDeskAccountCloudAdapter.fromLegacy(
            legacy, relay.apiServer));
      }
      if (migrated !== null) {
        this.requireCurrentOperation(operation);
        this.hosts.updateRelay(migrated);
      }
    }
  }

  private persistCloudAccountMetadata(account: RustDeskProAccountState): void {
    const relay: RustDeskRelayConfig | undefined = this.hosts.getAllRelays().find(
      (item: RustDeskRelayConfig): boolean => item.id === account.relayId);
    if (relay === undefined) { return; }
    const next: RustDeskRelayConfig = RustDeskRelayConfig.fromJSON(relay.toJSON());
    const metadata: RustDeskAccount = LegacyRustDeskAccountCloudAdapter.toLegacy(account);
    const index: number = next.accounts.findIndex((item: RustDeskAccount): boolean => item.id === account.id);
    if (index >= 0) { next.accounts[index] = metadata; } else { next.accounts.push(metadata); }
    this.hosts.updateRelay(next);
  }

  /**
   * A control-plane relay is one deployment: /api/login lives on the same
   * origin as hbbs/hbbr. When the relay was saved without an API address (the
   * common OSS/超享 add flow) and the user then logs in with their RustDesk
   * account, the successful login proves the API origin. Persist it back onto
   * the relay so the connection binding-identity check (accountApiServer ==
   * relay.apiServer) can pass and the same HTTP token is projected to the
   * rendezvous/relay exactly like the official client. Never overwrite an
   * explicitly configured API address.
   */
  private backfillRelayApiServerIfMissing(
    account: RustDeskProAccountState, attempt: number = 0
  ): void {
    const relay: RustDeskRelayConfig | undefined =
      this.hosts.getAllRelays().find(
        (item: RustDeskRelayConfig): boolean =>
          item.id === account.relayId);
    if (relay === undefined ||
      relay.apiServer.trim().length > 0 ||
      account.serverUrl.trim().length === 0) {
      return;
    }
    const next: RustDeskRelayConfig =
      RustDeskRelayConfig.fromJSON(relay.toJSON());
    next.apiServer =
      normalizeRustDeskProServerUrl(account.serverUrl);
    const result = this.hosts.updateRelayResult(next);
    if (!result.ok) {
      hilog.warn(0x0001, 'RustDeskProSync',
        'relay apiServer backfill failed relay=' +
        rustDeskRelayIdFingerprint(relay.id) +
        ' code=' + result.code + ' attempt=' + attempt.toString());
      // A cloud restore holds relay saves for a few seconds; try again after it instead of dropping the backfill.
      if (result.code === 'restore_in_progress' && attempt < 10) {
        setTimeout((): void => { this.backfillRelayApiServerIfMissing(account, attempt + 1); }, 3000);
      }
    }
  }

  private cloneAccount(account: RustDeskProAccountState): RustDeskProAccountState {
    return {
      id: account.id,
      relayId: account.relayId,
      serverUrl: account.serverUrl,
      username: account.username,
      displayName: account.displayName,
      userId: account.userId,
      accessToken: account.accessToken,
      accessTokenFingerprint: account.accessTokenFingerprint !== ''
        ? account.accessTokenFingerprint : rustDeskProAccessTokenFingerprint(account.accessToken),
      tokenGeneration: rustDeskProTokenGeneration(account),
      deviceId: account.deviceId,
      deviceUuid: account.deviceUuid,
      loginStatus: account.loginStatus,
      lastLoginAt: account.lastLoginAt,
      lastSyncAt: account.lastSyncAt,
      lastSyncError: account.lastSyncError,
      controlPlaneCapabilityProof:
        cloneRustDeskControlPlaneCapabilityProof(
          account.controlPlaneCapabilityProof)
    };
  }

  private saveCredentialOrThrow(
    account: RustDeskProAccountState
  ): void {
    if (!this.credentials.save(account)) {
      throw new RustDeskProApiError(
        'credential_store_failed',
        t('rustdesk.rustdeskprosyncservice.e632e0', undefined, 'Pro 登录凭据未能写入系统安全存储'));
    }
  }

  private async authenticate(input: RustDeskProLoginInput,
    operation: RustDeskProOperation): Promise<RustDeskProAccountState> {
    this.requireCurrentOperation(operation);
    const previous = this.credentials.get(input.id);
    const account: RustDeskProAccountState = {
      id: input.id,
      relayId: input.relayId,
      serverUrl: normalizeRustDeskProServerUrl(input.serverUrl),
      username: input.username.trim(),
      displayName: input.username.trim(),
      userId: '',
      accessToken: '',
      accessTokenFingerprint: rustDeskProAccessTokenFingerprint(''),
      tokenGeneration: previous ? rustDeskProTokenGeneration(previous) : 1,
      deviceId: previous ? previous.deviceId : '',
      deviceUuid: previous ? previous.deviceUuid : '',
      loginStatus: 'none',
      lastLoginAt: 0,
      lastSyncAt: 0,
      lastSyncError: '',
      controlPlaneCapabilityProof: undefined
    };
    const challenge: RustDeskProLoginChallenge | undefined = input.challenge;
    if (challenge !== undefined && challenge.deviceId.length > 0 && challenge.deviceUuid.length > 0) {
      // The server pairs the challenge secret with the first request's device.
      account.deviceId = challenge.deviceId;
      account.deviceUuid = challenge.deviceUuid;
    }
    this.credentials.ensureDeviceIdentity(account);
    const result: RustDeskProLoginResult = input.oidcProvider !== undefined
      ? await this.authenticateOidc(account, input, operation)
      : (challenge !== undefined
        ? await this.api.verifyLogin(account, challenge, input.verificationCode ?? '')
        : await this.api.login(account, input.username, input.password));
    this.requireCurrentOperation(operation);
    account.accessToken = result.accessToken;
    account.accessTokenFingerprint = rustDeskProAccessTokenFingerprint(result.accessToken);
    account.tokenGeneration = previous ? rustDeskProTokenGeneration(previous) + 1 : 1;
    account.userId = result.userId;
    account.username = result.username.length > 0 ? result.username : input.username.trim();
    account.displayName = result.displayName.length > 0 ? result.displayName : account.username;
    account.loginStatus = 'logged_in';
    account.lastLoginAt = Date.now();
    account.lastSyncError = '';
    return account;
  }

  async getOidcProviders(serverUrl: string): Promise<RustDeskProOidcProvider[]> {
    return await this.api.getOidcProviders(serverUrl);
  }

  private async authenticateOidc(account: RustDeskProAccountState, input: RustDeskProLoginInput,
    operation: RustDeskProOperation): Promise<RustDeskProLoginResult> {
    if (input.openAuthorization === undefined || input.oidcProvider === undefined || input.oidcProvider.trim() === '') {
      throw new RustDeskProApiError('oidc_unavailable', t('rustdesk.rustdeskprosyncservice.7181f8', undefined, '请选择服务器提供的网页登录方式'));
    }
    const deadline: number = Date.now() + 180000;
    const authorization = await this.api.beginOidc(account, input.oidcProvider);
    this.requireCurrentOperation(operation);
    this.requireOidcDeadline(deadline);
    await input.openAuthorization(authorization.url);
    this.requireCurrentOperation(operation);
    this.requireOidcDeadline(deadline);
    let networkFailures: number = 0;
    while (Date.now() < deadline) {
      this.requireCurrentOperation(operation);
      try {
        const result = await this.api.queryOidc(account, authorization.code);
        this.requireCurrentOperation(operation);
        this.requireOidcDeadline(deadline);
        networkFailures = 0;
        if (result !== null) { return result; }
      } catch (err) {
        this.requireCurrentOperation(operation);
        if (!(err instanceof RustDeskProApiError) || err.code !== 'network_error' || ++networkFailures >= 3) {
          throw err instanceof Error ? err : new Error(t('rustdesk.rustdeskprosyncservice.bc84f1', undefined, '网页授权查询失败'));
        }
      }
      // Bounded, cancellable polling; sleep is not an extension of the deadline.
      for (let i = 0; i < 4; i++) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 250); });
        this.requireCurrentOperation(operation);
        if (Date.now() >= deadline) { break; }
      }
    }
    throw new RustDeskProApiError('oidc_timeout', t('rustdesk.rustdeskprosyncservice.09346e', undefined, '等待网页授权超时，请重新选择登录方式；也可以返回使用账号密码'));
  }

  private requireOidcDeadline(deadline: number): void {
    if (Date.now() >= deadline) {
      throw new RustDeskProApiError('oidc_timeout', t('rustdesk.rustdeskprosyncservice.09346e', undefined, '等待网页授权超时，请重新选择登录方式；也可以返回使用账号密码'));
    }
  }

  private async syncAccount(account: RustDeskProAccountState,
    operation: RustDeskProOperation): Promise<RustDeskProReconcileResult> {
    this.requireCurrentOperation(operation);
    if (this.context !== null) {
      await this.hosts.init(this.context);
      this.requireCurrentOperation(operation);
    }
    await this.hosts.whenReady();
    this.requireCurrentOperation(operation);
    const addressBook = await this.api.getAddressBook(account,
      (): void => { this.requireCurrentOperation(operation); });
    this.requireCurrentOperation(operation);
    const relay = this.hosts.getAllRelays().find((item) => item.id === account.relayId);
    this.requireCurrentOperation(operation);
    const result = this.hosts.reconcileRustDeskProHosts(account.relayId, account.id, addressBook.peers,
      addressBook.updatedAt > 0 ? addressBook.updatedAt : Date.now(),
      relay ? relay.idServer : '', relay ? relay.idServerPort : 21116,
      (_hostId: string): boolean => false);
    account.loginStatus = 'logged_in';
    account.lastSyncAt = Date.now();
    account.lastSyncError = '';
    return result;
  }

  /**
   * Resolve the effective connection gate for UI status.  The sync toast must
   * use this same gate instead of checking only the optional persisted proof:
   * binding identity is a valid runtime gate even while the attestation
   * registry is intentionally empty.
   */
  getConnectionCapabilityStatus(
    accountId: string
  ): RustDeskProControlPlaneStatus | undefined {
    const account: RustDeskProAccountState | undefined =
      this.credentials.get(accountId);
    if (account === undefined) { return undefined; }
    const relay: RustDeskRelayConfig | undefined =
      this.hosts.getAllRelays().find(
        (item: RustDeskRelayConfig): boolean => item.id === account.relayId);
    if (relay === undefined) { return undefined; }
    const context: RustDeskConnectionContext =
      resolveRustDeskConnectionContext({
        direct: false,
        relayId: relay.id,
        profile: relay.controlPlaneProfile,
        keyMode: relay.keyMode,
        accountId: account.id,
        accountRelayId: account.relayId,
        accountPresent: true,
        accountLoginStatus: account.loginStatus,
        accessToken: account.accessToken,
        accessTokenFingerprint: account.accessTokenFingerprint,
        tokenGeneration: account.tokenGeneration,
        ownerScopeId: CloudStore.getInstance().currentScope().ownerScopeId,
        accountApiServer: account.serverUrl,
        configuredApiServer: relay.apiServer,
        idServer: relay.idServer,
        idServerPort: relay.idServerPort,
        relayServer: relay.relayServer,
        relayPort: relay.relayPort,
        serverKeyMode: relay.keyMode,
        serverKey: relay.key,
        capabilityProof: account.controlPlaneCapabilityProof
      });
    return {
      profile: context.profile,
      requiresAccount: context.requiresAccount,
      ready: context.ready,
      tokenProjected: context.accessToken.trim().length > 0,
      code: context.code
    };
  }

  private bindAuthenticatedControlPlaneCapability(
    account: RustDeskProAccountState,
    operation: RustDeskProOperation
  ): RustDeskControlPlaneCapabilityIssueResult {
    this.requireCurrentOperation(operation);
    const relay: RustDeskRelayConfig | undefined =
      this.hosts.getAllRelays().find(
        (item: RustDeskRelayConfig): boolean =>
          item.id === account.relayId);
    const unavailable = new RustDeskControlPlaneCapabilityIssueResult();
    account.controlPlaneCapabilityProof = undefined;
    unavailable.code = relay === undefined
      ? 'relay_missing' : 'capability_attestation_unavailable';
    unavailable.message =
      t('rustdesk.rustdeskprosyncservice.94f7f5', undefined, '没有得到服务器的支持证明；连接是否携带账号由当前中继模式及账号绑定检查决定。');
    return unavailable;
  }

  async login(input: RustDeskProLoginInput): Promise<RustDeskProAccountState> {
    const operation: RustDeskProOperation = this.beginOperation(input.isCurrent);
    try {
      const account = await this.authenticate(input, operation);
      this.requireCurrentOperation(operation);
      this.bindAuthenticatedControlPlaneCapability(account, operation);
      this.backfillRelayApiServerIfMissing(account);
      this.requireCurrentOperation(operation);
      this.saveCredentialOrThrow(account);
      this.persistCloudAccountMetadata(account);
      return this.cloneAccount(account);
    } finally {
      this.endOperation();
    }
  }

  async loginAndSync(input: RustDeskProLoginInput): Promise<RustDeskProReconcileResult> {
    // Authentication is useful even when a panel has no address-book API.
    // Commit it independently; only a definitive 401 may revoke this token.
    const operation: RustDeskProOperation = this.beginOperation(input.isCurrent);
    try {
      const account = await this.authenticate(input, operation);
      this.requireCurrentOperation(operation);
      this.bindAuthenticatedControlPlaneCapability(account, operation);
      this.backfillRelayApiServerIfMissing(account);
      this.requireCurrentOperation(operation);
      this.saveCredentialOrThrow(account);
      this.persistCloudAccountMetadata(account);
      let result: RustDeskProReconcileResult;
      try {
        result = await this.syncAccount(account, operation);
      } catch (err) {
        this.requireCurrentOperation(operation);
        const code: string = err instanceof RustDeskProApiError ? err.code : 'sync_error';
        if (code === 'credential_store_failed') { throw err instanceof Error ? err : new Error(t('rustdesk.rustdeskprosyncservice.7308be', undefined, '登录凭据保存失败')); }
        this.applySyncFailure(account, code);
        this.requireCurrentOperation(operation);
        this.saveCredentialOrThrow(account);
        this.persistCloudAccountMetadata(account);
        if (code === 'token_expired') { throw err instanceof Error ? err : new Error(t('rustdesk.rustdeskprosyncservice.3c3735', undefined, '账号登录已失效')); }
        // No reconcile ran for a failed fetch: preserve every existing host.
        return { hosts: [], addedIds: [], updatedIds: [], missingIds: [], adoptedIds: [], removedIds: [], mergedIntoIds: [],
          syncWarningCode: code, syncWarning: rustDeskProSyncWarning(code) };
      }
      this.requireCurrentOperation(operation);
      this.saveCredentialOrThrow(account);
      this.persistCloudAccountMetadata(account);
      return result;
    } finally {
      this.endOperation();
    }
  }

  async sync(accountId: string): Promise<RustDeskProReconcileResult> {
    const operation: RustDeskProOperation = this.beginOperation();
    const account = this.credentials.get(accountId);
    if (!account) {
      this.endOperation();
      throw new RustDeskProApiError('account_missing', t('rustdesk.rustdeskprosyncservice.1a6db2', undefined, 'Pro 账号不存在'));
    }
    try {
      const result = await this.syncAccount(account, operation);
      this.requireCurrentOperation(operation);
      this.bindAuthenticatedControlPlaneCapability(account, operation);
      this.backfillRelayApiServerIfMissing(account);
      this.saveCredentialOrThrow(account);
      return result;
    } catch (err) {
      if (!this.operationIsCurrent(operation)) {
        throw err instanceof Error ? err : new Error(t('rustdesk.rustdeskprosyncservice.ab8457', undefined, '账号已切换'));
      }
      const code = err instanceof RustDeskProApiError ? err.code : 'sync_error';
      this.applySyncFailure(account, code);
      this.saveCredentialOrThrow(account);
      throw err instanceof Error ? err : new Error(t('rustdesk.rustdeskprosyncservice.e41847', undefined, 'Pro 同步失败'));
    } finally {
      this.endOperation();
    }
  }

  private applySyncFailure(account: RustDeskProAccountState, code: string): void {
    account.lastSyncError = code;
    if (code === 'token_expired') {
      account.loginStatus = 'expired';
      account.accessToken = '';
      account.accessTokenFingerprint = rustDeskProAccessTokenFingerprint('');
      account.controlPlaneCapabilityProof = undefined;
    }
  }

  markConnectionSessionExpired(accountId: string, reason: string = 'connection_token_expired',
    expectedFingerprint: string = '', expectedGeneration: number = 0,
    expectedOwnerScopeId: string = '', expectedAccountGeneration: number = 0): boolean {
    const lease: AccountSessionLease | null =
      CloudStore.getInstance().currentAccountLease();
    if (lease === null ||
      expectedOwnerScopeId.trim() !== lease.ownerScopeId ||
      expectedAccountGeneration !== lease.generation) {
      return false;
    }
    const account = this.credentials.get(accountId);
    if (!account) { return false; }
    const currentFingerprint: string = account.accessTokenFingerprint !== ''
      ? account.accessTokenFingerprint : rustDeskProAccessTokenFingerprint(account.accessToken);
    const currentGeneration: number = rustDeskProTokenGeneration(account);
    if (!rustDeskProTokenMatchesConnection(
      expectedFingerprint, expectedGeneration, currentFingerprint, currentGeneration)) {
      return false;
    }
    account.accessToken = '';
    account.accessTokenFingerprint = rustDeskProAccessTokenFingerprint('');
    account.loginStatus = 'expired';
    account.lastSyncError = reason;
    account.controlPlaneCapabilityProof = undefined;
    if (!this.credentials.save(account)) { return false; }
    this.persistCloudAccountMetadata(account);
    return true;
  }

  async logout(accountId: string): Promise<void> {
    const operation: RustDeskProOperation = this.beginOperation();
    const account = this.credentials.get(accountId);
    try {
      if (!account) { return; }
      await this.api.logout(account);
      this.requireCurrentOperation(operation);
      if (!this.credentials.clear(accountId)) {
        throw new RustDeskProApiError(
          'credential_store_failed',
          t('rustdesk.rustdeskprosyncservice.68ec1a', undefined, 'Pro 登录凭据未能从系统安全存储中删除'));
      }
      const relay = this.hosts.getAllRelays().find(
        (item: RustDeskRelayConfig): boolean => item.id === account.relayId);
      if (relay !== undefined) {
        const next: RustDeskRelayConfig = RustDeskRelayConfig.fromJSON(relay.toJSON());
        next.accounts = next.accounts.filter(
          (item: RustDeskAccount): boolean => item.id !== accountId);
        this.hosts.updateRelay(next);
      }
    } finally {
      this.endOperation();
    }
  }
}
