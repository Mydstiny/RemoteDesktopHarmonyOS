import { common } from '@kit.AbilityKit';
import { authentication } from '@kit.AccountKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AccountKitService,
  CredentialParams,
  StoredCredential
} from './AccountKitService';
import {
  AccountScopeToken,
  ACCOUNT_CLOUD_STORE_IDENTITY,
  accountLocalCompatibilityScopeToken,
  accountScopeIdentityVerification,
  accountStoreIdentity,
  cloudAccountBindingForScope,
  accountScopeToken,
  deviceLocalScopeToken,
  ownerScopeIdForUnionId
} from './AccountScopePolicy';
import { AuthService } from './AuthService';
import { CloudStore } from './CloudStore';
import { recoverSshStoreCryptoTransition } from './ssh/SshStoreCryptoTransition';
import { HostSyncService } from './HostSyncService';
import { KeyVaultService } from './KeyVaultService';
import { SensitiveDataBarrier } from './SensitiveDataBarrier';
import {
  notifyActiveOwnerScopeChanged,
  setActiveOwnerScopeProvider
} from './ActiveOwnerScopeBridge';
import { RustDeskProCredentialStore } from './RustDeskProCredentialStore';
import { ActiveRemoteSessionRegistry } from './ActiveRemoteSessionRegistry';
import { UserAccountJSON } from '../model/UserAccount';
import {
  PlatformCloudIdentityProof,
  PlatformCloudIdentityProofState,
  platformCloudIdentityProofIsValid,
  unavailablePlatformCloudIdentityProof
} from './PlatformCloudIdentityPolicy';
import { PlatformCloudIdentityService } from './PlatformCloudIdentityService';
import {
  CloudSyncCoordinator,
  CloudSyncOperationResult
} from './CloudSyncCoordinator';
import { cloudFirstTablesForSelectionFinalization } from './CloudSyncCoordinatorPolicy';
import { cloudTransferAllowed } from './CloudLifecycleSafetyPolicy';
import { safeError } from '../utils/SafeLogger';
import { MoonlightDataLifecycleBarrier } from './MoonlightDataLifecycleBarrier';
import { MoonlightDataLifecycleRuntime } from './MoonlightDataLifecycleRuntime';
import { AppCloneContext } from './AppCloneContext';
import { RemoteSessionWindowCoordinator } from './RemoteSessionWindowCoordinator';
import { ExtensionLoader } from './ExtensionLoader';
import { RustDeskTunnelHostService } from './rustdesktunnel/RustDeskTunnelHostService';
import {
  RemoteSessionTransitionGate,
  RemoteSessionTransitionLease
} from './RemoteSessionTransitionGate';
import {
  CLOUD_BINDING_RECOVERY_PREFERENCES_NAME,
  CloudBindingRecoveryState,
  CloudBindingRecoverySourceAuthority,
  cloudBindingRecoveryAfterProof,
  cloudBindingRecoveryAfterRollback,
  cloudBindingRecoveryIsPending,
  cloudBindingRecoveryRepeatedDialogBlocked,
  cloudBindingRecoveryRequested,
  cloudBindingRecoverySourceAuthorityKey,
  cloudBindingRecoverySourceAuthorityInspect,
  cloudBindingRecoverySourceAuthorityValue
} from './CloudBindingRecoveryPolicy';
import { t } from './i18n/I18nService';

export interface AccountLoginIdentity extends CredentialParams {
  avatarUrl: string;
}

export interface AccountTransitionOptions {
  /**
   * Keep the account/store safety transition synchronous, but let the first
   * cloud-first bootstrap finish after the entry page is visible.
   */
  deferCloudBootstrap?: boolean;
  /**
   * True only when this process verified the Huawei account online. Offline
   * restore reuses a cached UnionID, so it must open the canonical store
   * locally without registering cloud tables: the next online silent login
   * upgrades the same owner to an account-kit cloud binding.
   */
  onlineIdentityVerified?: boolean;
}

export interface AccountTransitionResult {
  ok: boolean;
  state: string;
  message: string;
  scope: AccountScopeToken;
}

type AccountTransitionAction = () => Promise<AccountTransitionResult>;

const ACCOUNT_SESSION_PREFS: string =
  CLOUD_BINDING_RECOVERY_PREFERENCES_NAME;
const LOGIN_MODE_KEY: string = 'loginMode';

/**
 * The only owner of account/store transitions. UI pages may request a
 * transition but never open a database, mutate AuthService or publish a ready
 * account independently.
 */
export class AccountSessionCoordinator {
  private static instance: AccountSessionCoordinator;
  private context: common.Context | null = null;
  private current: AccountScopeToken = deviceLocalScopeToken(1);
  private transitionTail: Promise<void> = Promise.resolve();
  private listeners: Array<(scope: AccountScopeToken) => void> = [];
  private transitionActivityCount: number = 0;
  private transitionActivityListeners: Array<(active: boolean) => void> = [];
  private initPromise: Promise<boolean> | null = null;
  private startupFallbackPromise: Promise<boolean> | null = null;
  private initialized: boolean = false;
  private startupFallbackApplied: boolean = false;
  private transitionLoginModeSnapshot: string = '';
  private transitionIntentGeneration: number = 0;
  private platformCloudIdentityState:
    PlatformCloudIdentityProofState =
      'identity_unavailable';
  private cloudBindingRecoveryState:
    CloudBindingRecoveryState = 'idle';
  private cloudIdentityRecoveryPromise:
    Promise<boolean> | null = null;

  static getInstance(): AccountSessionCoordinator {
    if (!AccountSessionCoordinator.instance) {
      AccountSessionCoordinator.instance = new AccountSessionCoordinator();
    }
    return AccountSessionCoordinator.instance;
  }

  async init(context: common.Context): Promise<boolean> {
    if (this.initialized) { return true; }
    if (this.initPromise !== null) { return await this.initPromise; }
    this.context = context;
    setActiveOwnerScopeProvider((): string => this.current.ownerScopeId, (): number => this.current.generation);
    AppCloneContext.getInstance().init(context);
    SensitiveDataBarrier.getInstance().init(context as common.UIAbilityContext);
    MoonlightDataLifecycleBarrier.getInstance().registerPort(
      MoonlightDataLifecycleRuntime.getInstance());
    const operation: Promise<boolean> = this.initialize(context);
    this.initPromise = operation;
    let ready: boolean = false;
    try {
      ready = await operation;
    } catch (error) {
      hilog.error(0x0001, 'AccountSession',
        '账号生命周期初始化异常: ' + safeError(error));
      ready = false;
    } finally {
      if (this.initPromise === operation) { this.initPromise = null; }
    }
    if (!ready && context !== null) {
      const fallbackReady: boolean =
        await this.ensureStartupFallbackIfNeeded(context);
      if (fallbackReady) {
        ready = true;
      }
    }
    if (!ready) {
      this.startupFallbackApplied = false;
    }
    this.initialized = ready;
    return this.initialized;
  }

  private async initialize(context: common.Context): Promise<boolean> {
    const accountReady: boolean = await AccountKitService.getInstance().init(context);
    const store: CloudStore = CloudStore.getInstance();
    const storeReady: boolean = await store.rebindScope(context, this.current);
    if (storeReady) {
      this.current = store.currentScope();
      this.current.sessionState = 'offline';
    }
    if (!storeReady || !store.activateScope(this.current)) {
      this.current.sessionState = 'blocked';
      this.publish();
      return false;
    }
    if (!accountReady) {
      hilog.warn(0x0001, 'AccountSession',
        'AccountKit persistence unavailable; local device scope remains usable');
    }
    RustDeskProCredentialStore.getInstance().bindScope(context, this.current.ownerScopeId);
    ActiveRemoteSessionRegistry.getInstance()
      .bindScope(this.current.ownerScopeId, this.current.generation);
    this.bindMoonlightScope();
    this.publish();
    return true;
  }

  currentScope(): AccountScopeToken {
    return this.cloneScope(this.current);
  }

  /** True once startup account hydration has settled and is not mid-authentication/switch (P1-27). */
  isStartupSettled(): boolean {
    return this.initialized &&
      this.current.sessionState !== 'authenticating' &&
      this.current.sessionState !== 'switching';
  }

  /**
   * Retry only the permission-dialog race recorded by the preceding account
   * transition. An explicit user denial never enters this path. Rebinding is
   * coordinator-owned because a newly verified identity must move the same
   * account from its local-only hashed store to the canonical cloud store;
   * retrying setDistributedTables on the old store can never succeed.
   */
  async resumePendingCloudBindingAfterForeground():
    Promise<boolean> {
    const store: CloudStore = CloudStore.getInstance();
    if (store.isCloudAvailable()) {
      this.cloudBindingRecoveryState = 'idle';
      return true;
    }
    const verification = accountScopeIdentityVerification(this.current);
    const offlineNeedsSilentUpgrade: boolean = verification === 'none';
    const accountKitNeedsCanonicalRebind: boolean =
      verification === 'account_kit' &&
      this.current.storeIdentity !== ACCOUNT_CLOUD_STORE_IDENTITY &&
      cloudBindingRecoveryIsPending(this.cloudBindingRecoveryState);
    const platformRecoveryPending: boolean =
      verification === 'platform' &&
      cloudBindingRecoveryIsPending(this.cloudBindingRecoveryState);
    if (!this.initialized || this.context === null ||
        this.current.kind !== 'huawei_account' ||
        this.current.sessionState !== 'ready' ||
        (!offlineNeedsSilentUpgrade &&
          !accountKitNeedsCanonicalRebind &&
          !platformRecoveryPending)) {
      return false;
    }
    if (this.remoteSessionBlocksCloudIdentityRecovery()) {
      hilog.info(0x0001, 'AccountSession',
        '平台云身份恢复已延后：当前仍有远程会话');
      return false;
    }
    if (this.cloudIdentityRecoveryPromise !== null) {
      return await this.cloudIdentityRecoveryPromise;
    }
    // Recovery is subordinate to explicit login/logout intent. Capture the
    // current generation without advancing it, so a user action always
    // supersedes an in-flight foreground retry.
    const intentGeneration: number =
      this.transitionIntentGeneration;
    const operation: Promise<boolean> = this.serialize(
      (): Promise<AccountTransitionResult> =>
        this.doResumePendingCloudBinding(
          intentGeneration)).then(
      (result: AccountTransitionResult): boolean =>
        result.ok);
    this.cloudIdentityRecoveryPromise = operation;
    try {
      return await operation;
    } finally {
      if (this.cloudIdentityRecoveryPromise === operation) {
        this.cloudIdentityRecoveryPromise = null;
      }
    }
  }

  onChange(listener: (scope: AccountScopeToken) => void): () => void {
    if (this.listeners.indexOf(listener) < 0) { this.listeners.push(listener); }
    return (): void => {
      const index: number = this.listeners.indexOf(listener);
      if (index >= 0) { this.listeners.splice(index, 1); }
    };
  }

  onTransitionActivity(listener: (active: boolean) => void): () => void {
    this.transitionActivityListeners.push(listener);
    try { listener(this.transitionActivityCount > 0); } catch (_error) { /* isolate observers */ }
    return (): void => {
      this.transitionActivityListeners = this.transitionActivityListeners.filter(
        (item: (active: boolean) => void): boolean => item !== listener);
    };
  }

  private async trackTransitionActivity(action: AccountTransitionAction): Promise<AccountTransitionResult> {
    this.transitionActivityCount++;
    this.publishTransitionActivity();
    try { return await action(); }
    finally { this.transitionActivityCount--; this.publishTransitionActivity(); }
  }

  private publishTransitionActivity(): void {
    const active: boolean = this.transitionActivityCount > 0;
    this.transitionActivityListeners.slice().forEach((listener: (active: boolean) => void): void => {
      try { listener(active); } catch (_error) { /* account transitions must continue */ }
    });
  }

  async transitionToAccount(identity: AccountLoginIdentity,
    options: AccountTransitionOptions = {}): Promise<AccountTransitionResult> {
    const intentGeneration: number = ++this.transitionIntentGeneration;
    return await this.trackTransitionActivity(async (): Promise<AccountTransitionResult> => {
      if (!AppCloneContext.getInstance().accountKitAllowed()) {
        return this.result(false, 'local_only',
          AppCloneContext.getInstance().snapshot().statusText +
          t('nav_hosts.accountsessioncoordinator.f0c508', undefined, '，华为账号登录与云同步不可用'));
      }
      if (!(await this.whenReady())) {
        return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.772711', undefined, '账号服务启动失败，请重启应用后重试'));
      }
      return await this.serialize((): Promise<AccountTransitionResult> =>
        this.doTransitionToAccount(identity, intentGeneration,
          options.deferCloudBootstrap === true,
          options.onlineIdentityVerified !== false));
    });
  }

  async transitionToOffline(reason: string = 'offline'): Promise<AccountTransitionResult> {
    const intentGeneration: number = ++this.transitionIntentGeneration;
    return await this.trackTransitionActivity(async (): Promise<AccountTransitionResult> => {
      if (!(await this.whenReady())) {
        return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.772711', undefined, '账号服务启动失败，请重启应用后重试'));
      }
      return await this.serialize((): Promise<AccountTransitionResult> =>
        this.doTransitionToOffline(reason, intentGeneration));
    });
  }

  private async whenReady(): Promise<boolean> {
    if (this.initialized) { return true; }
    if (this.initPromise !== null) {
      let ready: boolean = false;
      try {
        ready = await this.initPromise;
      } catch (error) {
        hilog.error(0x0001, 'AccountSession',
          '等待账号生命周期时捕获初始化异常: ' + safeError(error));
      }
      if (!ready &&
        this.context !== null &&
        !this.startupFallbackApplied) {
        return await this.ensureStartupFallbackIfNeeded(this.context);
      }
      return ready;
    }
    if (this.context !== null && !this.startupFallbackApplied) {
      return await this.ensureStartupFallbackIfNeeded(this.context);
    }
    return false;
  }

  private async ensureStartupFallbackIfNeeded(
    context: common.Context
  ): Promise<boolean> {
    if (this.startupFallbackApplied) { return this.initialized; }
    if (this.startupFallbackPromise !== null) { return await this.startupFallbackPromise; }
    const attempt: Promise<boolean> = this.ensureStartupFallback(context);
    this.startupFallbackPromise = attempt.finally(
      (): void => { this.startupFallbackPromise = null; });
    const ready: boolean = await attempt;
    this.startupFallbackApplied = ready;
    return ready;
  }

  private async ensureStartupFallback(
    context: common.Context
  ): Promise<boolean> {
    const store: CloudStore = CloudStore.getInstance();
    const fallback: AccountScopeToken =
      deviceLocalScopeToken(this.current.generation + 1);
    try {
      const rebound: boolean = await store.rebindScope(
        context,
        fallback,
        '',
        unavailablePlatformCloudIdentityProof()
      );
      if (!rebound) {
        return false;
      }
      const fallbackScope: AccountScopeToken = store.currentScope();
      fallbackScope.sessionState = 'offline';
      if (!store.activateScope(fallbackScope)) {
        return false;
      }
      this.current = fallbackScope;
      this.current.sessionState = 'offline';
      this.current.cloudBindingState =
        this.current.kind === 'device_local'
          ? 'unbound' : this.current.cloudBindingState;
      this.reloadScopeServices();
      this.publish();
      hilog.warn(0x0001, 'AccountSession',
        '账号生命周期初始化未完成，已回退到本地设备作用域并允许离线入口');
      this.initialized = true;
      return true;
    } catch (_error) {
      return false;
    }
  }

  private async serialize(action: AccountTransitionAction): Promise<AccountTransitionResult> {
    let result: AccountTransitionResult = {
      ok: false,
      state: 'blocked',
      message: t('nav_hosts.accountsessioncoordinator.f0455f', undefined, '账号没有切换'),
      scope: this.cloneScope(this.current)
    };
    const previous: Promise<void> = this.transitionTail;
    const run: Promise<void> = previous.catch((_err: Error): void => {}).then(async (): Promise<void> => {
      try {
        result = await action();
      } finally {
        // SensitiveDataBarrier keeps RDP route-preflight admission closed for
        // the entire serialized account transaction. Reopen only after the
        // new scope is committed or the old scope is fully restored.
        if (!ExtensionLoader.getInstance().endRdpPreflightScopeTransition()) {
          hilog.error(0x0001, 'AccountSession',
            'RDP preflight admission could not be reopened');
        }
      }
    });
    this.transitionTail = run.catch((_err: Error): void => {});
    await run;
    return result;
  }

  private async doTransitionToAccount(identity: AccountLoginIdentity,
    intentGeneration: number,
    deferCloudBootstrap: boolean,
    onlineIdentityVerified: boolean): Promise<AccountTransitionResult> {
    if (this.context === null || !this.initialized) {
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.bfb1ec', undefined, '账号服务尚未就绪，请稍后重试'));
    }
    const generation: number = this.current.generation + 1;
    // Read-only: never raises the distributed-data permission dialog. When the
    // optional permission was granted the proof upgrades the binding to the
    // stronger platform mode; otherwise the verified Account Kit identity binds
    // the canonical cloud store so cloud sync stays enabled by default.
    const platformProof: PlatformCloudIdentityProof =
      await PlatformCloudIdentityService.getInstance()
        .proveCurrentCloudAccount(
          this.context, identity.unionID);
    const requested: AccountScopeToken | null =
      accountScopeToken(
        identity.unionID, generation, 'switching', 'validating',
        platformProof, onlineIdentityVerified);
    if (requested === null) {
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.610041', undefined, '华为账号没有返回账号标识，请重新登录'));
    }
    const expectedLocalStoreIdentity: string =
      accountStoreIdentity(requested.ownerScopeId);
    const switching: AccountScopeToken = requested;
    const sourceAuthority: CloudBindingRecoverySourceAuthority =
      this.readCloudRecoverySourceAuthority(
        requested.ownerScopeId,
        expectedLocalStoreIdentity);
    const previousScope: AccountScopeToken = this.cloneScope(this.current);
    this.transitionLoginModeSnapshot = this.readLoginMode();
    const accountKit: AccountKitService = AccountKitService.getInstance();
    const previousCredential: StoredCredential | null =
      accountKit.credentialSnapshot();
    const previousAuth: UserAccountJSON =
      AuthService.getInstance().sessionSnapshot();
    if (!this.intentIsCurrent(intentGeneration)) {
      return this.result(false, 'superseded', t('nav_hosts.accountsessioncoordinator.e7c60c', undefined, '登录请求已被更新的账号操作取代'));
    }

    const store: CloudStore = CloudStore.getInstance();
    if (!store.closeMutationGate()) {
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.dd8778', undefined, '无法暂停账号数据写入，账号没有切换'));
    }
    if (!(await SensitiveDataBarrier.getInstance().drain(
      'account-switch', previousScope.ownerScopeId, switching.ownerScopeId))) {
      store.activateScope(this.current);
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.e4120a', undefined, '远程会话还在退出，账号没有切换'));
    }
    if (!(await store.quiesceCurrentScope())) {
      this.current.sessionState = 'blocked';
      this.publish();
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.6d5087', undefined, '无法确认之前账号的云同步状态，请重启应用后再切换账号'));
    }
    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.e7c60c', undefined, '登录请求已被更新的账号操作取代'));
    }
    HostSyncService.getInstance().clearForScopeTransition();
    KeyVaultService.getInstance().clearForScopeTransition();
    if (!RustDeskProCredentialStore.getInstance()
      .clearForScopeTransition()) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1,
        t('nav_hosts.accountsessioncoordinator.20d8f0', undefined, '未能安全清除之前账号的 RustDesk Pro 凭据'));
    }

    let rebound: boolean = await store.rebindScope(
      this.context, switching, identity.unionID, platformProof);
    let compatibilityFallbackUsed: boolean = false;
    let primaryRebindFailure: string = 'none';
    if (!rebound) {
      primaryRebindFailure =
        store.lastScopeRebindFailureKind();
      const localFallback: AccountScopeToken | null =
        accountLocalCompatibilityScopeToken(switching);
      if (localFallback !== null &&
        this.intentIsCurrent(intentGeneration)) {
        hilog.warn(0x0001, 'AccountSession',
          '规范账号库初始化未完成，兼容降级到同账号本地库；登录继续，云绑定稍后重试 failureKind=' +
          primaryRebindFailure);
        rebound = await store.rebindScope(
          this.context, localFallback,
          identity.unionID, platformProof, true);
        compatibilityFallbackUsed = rebound;
      }
    }
    if (!rebound) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.63134d', undefined, '无法打开账号数据'));
    }

    const currentScope: AccountScopeToken = store.currentScope();
    let cloudRecoveryBaselineReady: boolean = true;
    let capturedRecoveryFingerprint: string = '';
    let recoveryBaselineStoredInSource: boolean = false;
    if (currentScope.storeIdentity !==
        ACCOUNT_CLOUD_STORE_IDENTITY) {
      if (sourceAuthority.state === 'recoverable_source') {
        cloudRecoveryBaselineReady = true;
      } else if (sourceAuthority.state === 'absent' &&
          primaryRebindFailure !== 'source_changed') {
        const baselineCapture =
          store.capturePendingCloudBindingSourceBaseline();
        capturedRecoveryFingerprint =
          baselineCapture.fingerprint;
        recoveryBaselineStoredInSource =
          baselineCapture.storedInSource;
        cloudRecoveryBaselineReady =
          recoveryBaselineStoredInSource ||
          capturedRecoveryFingerprint !== '';
      } else {
        // An older process may already have admitted local writes. Capturing a
        // new baseline now would incorrectly classify those rows as unchanged.
        cloudRecoveryBaselineReady = false;
      }
      if (!cloudRecoveryBaselineReady) {
        hilog.error(0x0001, 'AccountSession',
          '本地兼容数据域缺少可证明的写入前基线；自动云绑定保持关闭');
      }
    }
    // 云同步是否真正可用的判定必须同时满足: 账号绑定有效 且 物理库已完成
    // setDistributedTables 注册 (cloudAvailable)。若云端注册失败/云空间未开通,
    // 本地账号登录仍应成功, 只是云功能暂停; 不能把必然失败的 startup pull
    // 作为登录硬前置。
    const cloudBound: boolean = store.isCloudAvailable() &&
      cloudTransferAllowed(cloudAccountBindingForScope(currentScope));

    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.e7c60c', undefined, '登录请求已被更新的账号操作取代'));
    }

    let startupBootstrapDeferred: boolean = false;
    if (cloudBound && deferCloudBootstrap) {
      startupBootstrapDeferred = true;
      hilog.info(0x0001, 'AccountSession',
        '账号数据域已绑定，首次 cloud-first 延后到主页显示后执行');
    } else if (cloudBound) {
      const bootstrap: CloudSyncOperationResult =
        await CloudSyncCoordinator.getInstance()
          .requestStartupPull();
      if (!bootstrap.ok) {
        // The startup cloud-first is the bootstrap gate: uploads stay
        // blocked and bootstrapCompleted stays false until an authoritative
        // pull succeeds. A single table/platform failure (for example the AGC
        // vncrecordv2 table missing its primary key) must NOT roll the login
        // back to device-local: the account scope stays active with sync
        // paused so local data remains usable and the user can resolve the
        // failing table in its own settings.
        hilog.warn(0x0001, 'AccountSession',
          '首次云端核对未完成 failureKind=' + bootstrap.failureKind +
          '，保持账号作用域，云同步暂停，本地数据可用');
      }
      const finalizedTables: string[] =
        cloudFirstTablesForSelectionFinalization(
          bootstrap.ok, bootstrap.tables,
          bootstrap.failedTables);
      if (finalizedTables.length > 0) {
        if (!store.markStartupSelectionReenablePulled(
          finalizedTables) ||
          !store.prepareSelectionReenablePromotions()) {
          // The authoritative data transaction is already committed. Keep
          // the selection barrier closed and retry its metadata on a later
          // foreground; never roll the downloaded account data back here.
          hilog.warn(0x0001, 'AccountSession',
            '首次云端核对已提交，但同步范围 promotion 延后；上传保持暂停');
        }
      }
    } else if (cloudAccountBindingForScope(currentScope).state === 'bound' &&
      !store.isCloudAvailable()) {
      hilog.warn(0x0001, 'AccountSession',
        '华为账号本地登录成功，但云端存储不可用（setDistributedTables 失败或云空间未开通），跳过 cloud-first，保持本地可用');
    } else if (accountScopeIdentityVerification(currentScope) === 'none') {
      // Offline restore reuses a cached UnionID: the local canonical store is
      // available but no cloud identity was verified in this process, so the
      // cloud tables stay unregistered until the next online silent login.
      hilog.info(0x0001, 'AccountSession',
        '已离线恢复华为账号：本机数据可用，云同步等待下次联网校验');
    } else if (platformProof.state === 'permission_not_requested') {
      // Expected for the default-on cloud path: the optional distributed-data
      // permission is not requested by login, and an online account-kit login
      // can still bind cloud once registration succeeds.
      hilog.info(0x0001, 'AccountSession',
        '未申请分布式数据权限；云同步按 Account Kit 身份运行，云端注册未完成时保持本地可用');
    } else if (platformProof.state === 'permission_denied' ||
      platformProof.state === 'permission_dialog_blocked' ||
      platformProof.state === 'permission_unavailable' ||
      platformProof.state === 'identity_unavailable' ||
      platformProof.state === 'not_logged_in' ||
      platformProof.state === 'platform_error') {
      hilog.warn(0x0001, 'AccountSession',
        '华为账号已完成本地登录，但平台云身份不可验证，跳过云端 startup pull，保持本地可用');
    } else if (platformProof.state === 'identity_mismatch') {
      hilog.warn(0x0001, 'AccountSession',
        '华为账号已完成本地登录，但平台云身份未绑定，跳过 cloud-first，保持本地可用');
    }
    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1,
        t('nav_hosts.accountsessioncoordinator.e7c60c', undefined, '登录请求已被更新的账号操作取代'));
    }

    if (!(await accountKit.init(this.context)) || !(await accountKit.saveCredential(identity))) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.6c44b6', undefined, '账号凭据未能安全保存'));
    }
    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.e7c60c', undefined, '登录请求已被更新的账号操作取代'));
    }
    if (!AuthService.getInstance().setLoginResult(
      identity.unionID, identity.displayName, identity.avatarUrl, identity.openID)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.e0e974', undefined, '账号身份无效'));
    }
    let recoverySourceAuthorityValue: string = '';
    if (currentScope.storeIdentity !== ACCOUNT_CLOUD_STORE_IDENTITY) {
      if (sourceAuthority.state === 'recoverable_source' ||
          sourceAuthority.state === 'local_source') {
        recoverySourceAuthorityValue =
          sourceAuthority.persistedValue;
      } else if (sourceAuthority.state === 'uncertain' ||
          primaryRebindFailure === 'source_changed') {
        recoverySourceAuthorityValue =
          cloudBindingRecoverySourceAuthorityValue(
            expectedLocalStoreIdentity, '');
      } else if (!recoveryBaselineStoredInSource) {
        recoverySourceAuthorityValue =
          cloudBindingRecoverySourceAuthorityValue(
            expectedLocalStoreIdentity,
            capturedRecoveryFingerprint);
      }
    }
    if (!this.persistAccountLoginState(
      currentScope.ownerScopeId,
      recoverySourceAuthorityValue)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.0cc2a2', undefined, '登录状态未能保存'));
    }

    this.current = currentScope;
    this.current.sessionState = 'ready';
    this.platformCloudIdentityState =
      platformProof.state;
    this.cloudBindingRecoveryState =
      compatibilityFallbackUsed && cloudRecoveryBaselineReady
        ? (primaryRebindFailure === 'source_changed' ||
            primaryRebindFailure === 'identity_conflict'
          ? 'blocked' : 'binding_pending')
        : cloudBindingRecoveryRequested(
          platformProof.state, cloudBound);
    if (!cloudRecoveryBaselineReady) {
      this.cloudBindingRecoveryState = 'blocked';
    }
    if (!store.activateScope(this.current)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        generation + 1, t('nav_hosts.accountsessioncoordinator.9b4925', undefined, '账号状态更新失败'));
    }
    if (!store.releaseSelectionReenableBarriers()) {
      hilog.warn(0x0001, 'AccountSession',
        '同步范围 promotion 已完成但 barrier 尚未释放；上传保持暂停');
    }
    this.reloadScopeServices();
    this.publish();
    if (startupBootstrapDeferred) {
      this.scheduleDeferredCloudBootstrap(intentGeneration, store);
    }
    return this.result(true, 'ready', '');
  }

  /**
   * P1-16 / D-027: Silent Account Kit re-verification on foreground resume after
   * an offline cold start (forceAuthorization=false, zero UI dialog, never
   * requests DISTRIBUTED_DATASYNC).
   */
  private async verifyAccountKitSilently(
    context: common.Context,
    expectedUnionId: string
  ): Promise<boolean> {
    if (expectedUnionId.trim().length === 0) { return false; }
    let timeoutId: number = -1;
    try {
      const request: authentication.AuthorizationWithHuaweiIDRequest =
        new authentication.HuaweiIDProvider().createAuthorizationWithHuaweiIDRequest();
      request.forceAuthorization = false;
      request.scopes = ['openid', 'profile'];
      request.permissions = ['serviceauthcode'];
      request.state = util.generateRandomUUID();
      const controller: authentication.AuthenticationController =
        new authentication.AuthenticationController(context);
      const response: authentication.AuthorizationWithHuaweiIDResponse | null =
        await Promise.race([
          controller.executeRequest(request),
          new Promise<null>((resolve: (value: null) => void): void => {
            timeoutId = setTimeout((): void => { resolve(null); }, 5000) as number;
          })
        ]);
      if (timeoutId >= 0) { clearTimeout(timeoutId); }
      const returnedUnionId: string =
        response !== null && response.data && response.data.unionID
          ? response.data.unionID.trim() : '';
      return returnedUnionId.length > 0 && returnedUnionId === expectedUnionId.trim();
    } catch (_err) {
      if (timeoutId >= 0) { clearTimeout(timeoutId); }
      return false;
    }
  }

  private async doResumePendingCloudBinding(
    intentGeneration: number
  ): Promise<AccountTransitionResult> {
    const verification = accountScopeIdentityVerification(this.current);
    const offlineNeedsSilentUpgrade: boolean = verification === 'none';
    const accountKitNeedsCanonicalRebind: boolean =
      verification === 'account_kit' &&
      this.current.storeIdentity !== ACCOUNT_CLOUD_STORE_IDENTITY &&
      cloudBindingRecoveryIsPending(this.cloudBindingRecoveryState);
    const platformRecoveryPending: boolean =
      verification === 'platform' &&
      cloudBindingRecoveryIsPending(this.cloudBindingRecoveryState);
    if (this.context === null || !this.initialized ||
        !this.intentIsCurrent(intentGeneration) ||
        (!offlineNeedsSilentUpgrade &&
          !accountKitNeedsCanonicalRebind &&
          !platformRecoveryPending)) {
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.7c7aac', undefined, '账号状态已变化，云同步未恢复'));
    }
    const accountKit: AccountKitService =
      AccountKitService.getInstance();
    const credential: StoredCredential | null =
      accountKit.credentialSnapshot();
    const auth: UserAccountJSON =
      AuthService.getInstance().sessionSnapshot();
    if (credential === null ||
        credential.unionID.trim() === '' ||
        !auth.isLoggedIn ||
        auth.unionId !== credential.unionID ||
        ownerScopeIdForUnionId(credential.unionID) !==
          this.current.ownerScopeId) {
      this.platformCloudIdentityState =
        'identity_mismatch';
      this.cloudBindingRecoveryState = 'blocked';
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.d021f2', undefined, '当前账号凭据与本机数据不一致'));
    }
    if (this.remoteSessionBlocksCloudIdentityRecovery()) {
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.b64b9e', undefined, '远程会话结束后会恢复云同步'));
    }
    let proof: PlatformCloudIdentityProof =
      unavailablePlatformCloudIdentityProof('permission_not_requested');
    let nextOnlineVerified: boolean = true;
    if (offlineNeedsSilentUpgrade) {
      // P1-16: Cold start restored cached account offline (identityVerification='none').
      // Silently verify Account Kit once network returns and upgrade to account_kit cloud binding.
      const silentVerified: boolean =
        await this.verifyAccountKitSilently(this.context, credential.unionID);
      if (!this.intentIsCurrent(intentGeneration)) {
        return this.result(false, 'superseded',
          t('nav_hosts.accountsessioncoordinator.47bbdb', undefined, '云同步恢复已被新的账号操作取代'));
      }
      if (!silentVerified) {
        hilog.info(0x0001, 'AccountSession',
          '前台静默 Account Kit 复验暂未通过，保持离线本地库等待下次前台重试');
        return this.result(false, this.current.sessionState,
          t('nav_hosts.accountsessioncoordinator.777bd9', undefined, '已离线恢复华为账号：本机数据可用，云同步等待下次联网校验'));
      }
      proof = unavailablePlatformCloudIdentityProof('permission_not_requested');
      nextOnlineVerified = true;
    } else if (accountKitNeedsCanonicalRebind) {
      // P1-16: Account Kit binding previously fell back to local hashed store on a
      // transient canonical open error. Rebind to canonical remotedesktop.db without
      // touching the OS distributed-data permission path.
      proof = unavailablePlatformCloudIdentityProof('permission_not_requested');
      nextOnlineVerified = true;
    } else if (platformRecoveryPending) {
      proof = await PlatformCloudIdentityService.getInstance()
        .proveCurrentCloudAccount(
          this.context, credential.unionID);
      if (!this.intentIsCurrent(intentGeneration)) {
        return this.result(false, 'superseded',
          t('nav_hosts.accountsessioncoordinator.47bbdb', undefined, '云同步恢复已被新的账号操作取代'));
      }
      if (!platformCloudIdentityProofIsValid(proof)) {
        const repeatedBlockedDialog: boolean =
          cloudBindingRecoveryRepeatedDialogBlocked(
            this.platformCloudIdentityState,
            proof.state);
        this.platformCloudIdentityState = proof.state;
        this.cloudBindingRecoveryState =
          repeatedBlockedDialog
            ? 'blocked'
            : cloudBindingRecoveryAfterProof(proof.state);
        if (repeatedBlockedDialog) {
          this.platformCloudIdentityState =
            'permission_denied';
        }
        hilog.warn(0x0001, 'AccountSession',
          '前台平台云身份恢复未完成 state=' +
          proof.state);
        return this.result(false, this.current.sessionState,
          repeatedBlockedDialog
            ? t('nav_hosts.accountsessioncoordinator.d6141f', undefined, '系统仍未显示权限窗口，已停止自动重试；请重新登录后授权')
            : this.platformIdentityFailureMessage(proof));
      }
    } else {
      this.cloudBindingRecoveryState = 'idle';
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.39718f', undefined, '当前账号的云同步无需恢复'));
    }
    // Permission proof or silent check may have yielded. Re-check the
    // session boundary immediately before closing the mutation gate; a remote
    // connection started while awaiting must never be drained by a
    // background cloud repair.
    if (this.remoteSessionBlocksCloudIdentityRecovery()) {
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.b64b9e', undefined, '远程会话结束后会恢复云同步'));
    }
    const remoteTransitionGate: RemoteSessionTransitionGate =
      RemoteSessionTransitionGate.getInstance();
    const remoteTransitionLease:
      RemoteSessionTransitionLease | null =
      remoteTransitionGate.tryAcquire();
    if (remoteTransitionLease === null) {
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.1ce517', undefined, '远程会话正在启动，稍后再恢复云同步'));
    }
    try {
      // Acquisition synchronously closes native/window admission. This second
      // idle proof is therefore stable for the entire destructive barrier.
      if (this.remoteSessionBlocksCloudIdentityRecovery()) {
        return this.result(false, this.current.sessionState,
          t('nav_hosts.accountsessioncoordinator.1ce517', undefined, '远程会话正在启动，稍后再恢复云同步'));
      }
    this.platformCloudIdentityState = proof.state;
    this.cloudBindingRecoveryState =
      platformRecoveryPending
        ? cloudBindingRecoveryAfterProof(proof.state)
        : 'idle';
    const previousScope: AccountScopeToken =
      this.cloneScope(this.current);
    const target: AccountScopeToken | null =
      accountScopeToken(
        credential.unionID,
        previousScope.generation + 1,
        'switching', 'validating', proof, nextOnlineVerified);
    if (target === null) {
      this.platformCloudIdentityState =
        'identity_mismatch';
      this.cloudBindingRecoveryState = 'blocked';
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.c03136', undefined, '当前账号无法使用云同步'));
    }
    const store: CloudStore = CloudStore.getInstance();
    if (!store.closeMutationGate()) {
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.b36651', undefined, '无法暂停数据写入，云同步未恢复'));
    }
    if (!(await SensitiveDataBarrier.getInstance()
        .drain('cloud-identity-recovery', previousScope.ownerScopeId, target.ownerScopeId))) {
      store.activateScope(this.current);
      return this.result(false, this.current.sessionState,
        t('nav_hosts.accountsessioncoordinator.33f774', undefined, '正在等待当前任务结束，之后恢复云同步'));
    }
    if (!(await store.quiesceCurrentScope()) ||
        !this.intentIsCurrent(intentGeneration)) {
      store.activateScope(this.current);
      return this.result(false, this.current.sessionState,
        this.intentIsCurrent(intentGeneration)
          ? t('nav_hosts.accountsessioncoordinator.0774f8', undefined, '之前账号的云同步任务还没结束，请稍后重试')
          : t('nav_hosts.accountsessioncoordinator.47bbdb', undefined, '云同步恢复已被新的账号操作取代'));
    }
    HostSyncService.getInstance().clearForScopeTransition();
    KeyVaultService.getInstance().clearForScopeTransition();
    // This is a physical-store upgrade for the same owner, not an account
    // change. Drop decrypted memory only; revoking Asset Store tokens here
    // would damage an unrelated RustDesk Pro login.
    RustDeskProCredentialStore.getInstance()
      .clearMemoryForScopeTransition();
    const rebound: boolean = await store.rebindScope(
      this.context, target, credential.unionID, proof);
    if (!rebound || !this.intentIsCurrent(intentGeneration)) {
      const rebindFailure: string =
        store.lastScopeRebindFailureKind();
      const retryable: boolean =
        this.intentIsCurrent(intentGeneration) &&
        (rebindFailure === 'none' ||
          rebindFailure === 'transient');
      if (!retryable && this.intentIsCurrent(intentGeneration)) {
        this.platformCloudIdentityState =
          rebindFailure === 'identity_conflict'
            ? 'identity_mismatch'
            : (platformRecoveryPending ? 'verified' : proof.state);
      }
      return await this.restorePendingCloudBindingScope(
        previousScope, credential.unionID, proof,
        target.generation + 1,
        !this.intentIsCurrent(intentGeneration)
          ? t('nav_hosts.accountsessioncoordinator.47bbdb', undefined, '云同步恢复已被新的账号操作取代')
          : rebindFailure === 'source_changed'
            ? t('nav_hosts.accountsessioncoordinator.d89e9d', undefined, '旧版本机数据在迁移后又有新修改，为保护数据没有自动切换')
            : t('nav_hosts.accountsessioncoordinator.0bf139', undefined, '无法打开账号的云同步数据'),
        retryable);
    }
    const recovered: AccountScopeToken =
      store.currentScope();
    recovered.sessionState = 'ready';
    if (recovered.cloudBindingState !== 'bound' ||
        !store.activateScope(recovered)) {
      const retryable: boolean =
        store.lastScopeRebindFailureKind() === 'none' ||
        store.lastScopeRebindFailureKind() === 'transient';
      this.platformCloudIdentityState = retryable ||
        store.lastScopeRebindFailureKind() === 'source_changed'
        ? (platformRecoveryPending ? 'verified' : proof.state)
        : 'identity_mismatch';
      return await this.restorePendingCloudBindingScope(
        previousScope, credential.unionID, proof,
        recovered.generation + 1,
        t('nav_hosts.accountsessioncoordinator.59d6c3', undefined, '账号已验证，但云同步数据未能安全关联'),
        retryable);
    }
    this.current = recovered;
    this.platformCloudIdentityState = platformRecoveryPending ? 'verified' : proof.state;
    this.cloudBindingRecoveryState = 'idle';
    this.reloadScopeServices();
    this.publish();
    hilog.info(0x0001, 'AccountSession',
      '前台平台云身份恢复成功，已重绑规范云数据域');
    return this.result(true, 'ready', '');
    } finally {
      remoteTransitionGate.release(
        remoteTransitionLease);
    }
  }

  private async restorePendingCloudBindingScope(
    previous: AccountScopeToken,
    unionId: string,
    verifiedProof: PlatformCloudIdentityProof,
    generation: number,
    message: string,
    retryable: boolean
  ): Promise<AccountTransitionResult> {
    if (this.context === null) {
      this.cloudBindingRecoveryState = 'blocked';
      return this.result(false, 'blocked', message);
    }
    const rollback: AccountScopeToken =
      this.cloneScope(previous);
    rollback.generation = Math.max(
      1, Math.floor(generation));
    rollback.sessionState = 'ready';
    const rollbackProof: PlatformCloudIdentityProof =
      rollback.platformIdentityFingerprint ===
        verifiedProof.fingerprint
        ? verifiedProof
        : unavailablePlatformCloudIdentityProof(
          'permission_unavailable');
    const store: CloudStore = CloudStore.getInstance();
    const preserveCompatibilityStore: boolean =
      rollback.kind === 'huawei_account' &&
      rollback.storeIdentity !== ACCOUNT_CLOUD_STORE_IDENTITY;
    const restored: boolean = await store.rebindScope(
      this.context, rollback, unionId,
      rollbackProof, preserveCompatibilityStore);
    if (!restored) {
      this.cloudBindingRecoveryState =
        cloudBindingRecoveryAfterRollback(false, retryable);
      this.current = rollback;
      this.current.sessionState = 'blocked';
      this.publish();
      return this.result(false, 'blocked',
        message + t('nav_hosts.accountsessioncoordinator.de91ad', undefined, '；原有本机数据恢复失败'));
    }
    this.current = store.currentScope();
    this.current.sessionState = 'ready';
    if (!store.activateScope(this.current)) {
      this.cloudBindingRecoveryState =
        cloudBindingRecoveryAfterRollback(false, retryable);
      this.current.sessionState = 'blocked';
      this.publish();
      return this.result(false, 'blocked',
        message + t('nav_hosts.accountsessioncoordinator.d97001', undefined, '；原有本机数据启用失败'));
    }
    this.cloudBindingRecoveryState =
      cloudBindingRecoveryAfterRollback(true, retryable);
    this.reloadScopeServices();
    this.publish();
    return this.result(false, 'ready', message);
  }

  /**
   * The account/store transition is the security boundary; the initial
   * cloud-first pull is deliberately allowed to continue after navigation.
   * The coordinator still keeps startupState pending, so automatic uploads
   * remain fail-closed until the authoritative pull and selection promotion
   * complete.
   */
  private scheduleDeferredCloudBootstrap(
    intentGeneration: number,
    store: CloudStore
  ): void {
    void CloudSyncCoordinator.getInstance().requestStartupPull().then(
      (bootstrap: CloudSyncOperationResult): void => {
        if (!this.intentIsCurrent(intentGeneration)) { return; }
        const finalizedTables: string[] =
          cloudFirstTablesForSelectionFinalization(
            bootstrap.ok, bootstrap.tables,
            bootstrap.failedTables);
        if (!bootstrap.ok && finalizedTables.length === 0) {
          hilog.warn(0x0001, 'AccountSession',
            '主页已显示；首次云端核对未完成 failureKind=' +
            bootstrap.failureKind + '，云同步继续保持安全暂停');
          return;
        }
        if (!store.resumeSelectionReenableAfterCloudFirst(
          finalizedTables)) {
          hilog.error(0x0001, 'AccountSession',
            '首次云端核对完成，但同步范围 promotion 未能安全落盘；上传保持受限');
          return;
        }
        hilog.info(0x0001, 'AccountSession',
          '后台首次云端核对完成，已完成同步范围 promotion');
      },
      (error: Error): void => {
        if (!this.intentIsCurrent(intentGeneration)) { return; }
        hilog.warn(0x0001, 'AccountSession',
          '主页已显示；首次云端核对 Promise 异常，云同步继续保持安全暂停: ' +
          safeError(error));
      });
  }

  private async doTransitionToOffline(reason: string,
    intentGeneration: number): Promise<AccountTransitionResult> {
    if (this.context === null || !this.initialized) {
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.bfb1ec', undefined, '账号服务尚未就绪，请稍后重试'));
    }
    const previousScope: AccountScopeToken = this.cloneScope(this.current);
    this.transitionLoginModeSnapshot = this.readLoginMode();
    const accountKit: AccountKitService = AccountKitService.getInstance();
    const previousCredential: StoredCredential | null =
      accountKit.credentialSnapshot();
    const previousAuth: UserAccountJSON =
      AuthService.getInstance().sessionSnapshot();
    if (!this.intentIsCurrent(intentGeneration)) {
      return this.result(false, 'superseded', t('nav_hosts.accountsessioncoordinator.bf940f', undefined, '离线请求已被更新的账号操作取代'));
    }
    const next: AccountScopeToken = deviceLocalScopeToken(this.current.generation + 1);
    const store: CloudStore = CloudStore.getInstance();
    if (!store.closeMutationGate()) {
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.dd8778', undefined, '无法暂停账号数据写入，账号没有切换'));
    }
    if (!(await SensitiveDataBarrier.getInstance().drain(
      reason, previousScope.ownerScopeId, next.ownerScopeId))) {
      store.activateScope(this.current);
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.f24780', undefined, '远程会话还在退出，没有切换到离线模式'));
    }
    if (!(await store.quiesceCurrentScope())) {
      this.current.sessionState = 'blocked';
      this.publish();
      return this.result(false, 'blocked', t('nav_hosts.accountsessioncoordinator.f7a37f', undefined, '无法确认之前账号的云同步状态，请重启应用后再退出账号'));
    }
    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.bf940f', undefined, '离线请求已被更新的账号操作取代'));
    }
    HostSyncService.getInstance().clearForScopeTransition();
    KeyVaultService.getInstance().clearForScopeTransition();
    if (!RustDeskProCredentialStore.getInstance()
      .clearForScopeTransition()) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1,
        t('nav_hosts.accountsessioncoordinator.3bf3eb', undefined, '未能安全清除 RustDesk Pro 凭据'));
    }
    const rebound: boolean = await store.rebindScope(this.context, next);
    if (!rebound) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.754286', undefined, '无法打开离线数据'));
    }
    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.bf940f', undefined, '离线请求已被更新的账号操作取代'));
    }
    if (!(await accountKit.clearCredential())) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.cf4195', undefined, '账号凭据清除失败'));
    }
    if (!this.intentIsCurrent(intentGeneration)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.bf940f', undefined, '离线请求已被更新的账号操作取代'));
    }
    await AuthService.getInstance().logout();
    const nextLoginMode: string =
      reason === 'offline-login' ? 'offline' : '';
    if (!this.persistLoginMode(nextLoginMode)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.c196a5', undefined, '离线登录状态未能保存'));
    }
    this.current = store.currentScope();
    this.current.sessionState = 'offline';
    this.platformCloudIdentityState =
      'not_logged_in';
    this.cloudBindingRecoveryState = 'idle';
    if (!store.activateScope(this.current)) {
      return await this.restorePreviousScope(
        previousScope, previousCredential, previousAuth,
        next.generation + 1, t('nav_hosts.accountsessioncoordinator.e27f12', undefined, '离线状态更新失败'));
    }
    this.reloadScopeServices();
    this.publish();
    return this.result(true, 'offline', '');
  }

  /**
   * A failed target commit reopens the previous physical store under a fresh
   * generation, then restores both durable credentials and in-memory auth.
   * If any rollback component fails, fall back to an explicitly logged-out
   * device-local scope instead of publishing a mixed identity/store state.
   */
  private async restorePreviousScope(
    previous: AccountScopeToken,
    previousCredential: StoredCredential | null,
    previousAuth: UserAccountJSON,
    generation: number,
    message: string
  ): Promise<AccountTransitionResult> {
    if (this.context === null) {
      return this.result(false, 'blocked', message);
    }
    const rollback: AccountScopeToken = this.cloneScope(previous);
    rollback.generation = Math.max(1, Math.floor(generation));
    rollback.sessionState = rollback.kind === 'device_local' ? 'offline' : 'ready';
    const previousUnionId: string = previousCredential !== null
      ? previousCredential.unionID : previousAuth.unionId;
    const store: CloudStore = CloudStore.getInstance();
    let previousPlatformProof: PlatformCloudIdentityProof =
      unavailablePlatformCloudIdentityProof();
    // Only a platform-verified scope must re-prove the OS distributed account.
    // An account-kit scope was verified by the Account Kit authorization that
    // produced `previousUnionId`; requiring a platform proof here would roll a
    // valid account back to device-local merely because the user never granted
    // the optional distributed-data permission.
    if (rollback.kind === 'huawei_account' &&
      accountScopeIdentityVerification(rollback) === 'platform') {
      previousPlatformProof =
        await PlatformCloudIdentityService.getInstance()
          .proveCurrentCloudAccount(
            this.context, previousUnionId);
      if (!platformCloudIdentityProofIsValid(
        previousPlatformProof) ||
        previousPlatformProof.fingerprint !==
          rollback.platformIdentityFingerprint) {
        return await this.recoverDeviceLocal(
          rollback.generation + 1,
          message + t('nav_hosts.accountsessioncoordinator.3eda0a', undefined, '；系统登录的华为账号已变化，无法安全恢复之前的账号'));
      }
    }
    const rebound: boolean = await store.rebindScope(
      this.context, rollback, previousUnionId,
      previousPlatformProof,
      rollback.kind === 'huawei_account' &&
        rollback.storeIdentity !== ACCOUNT_CLOUD_STORE_IDENTITY);
    const credentialRestored: boolean =
      await AccountKitService.getInstance()
        .restoreCredentialSnapshot(previousCredential);
    if (!rebound || !credentialRestored) {
      return await this.recoverDeviceLocal(
        rollback.generation + 1, message + t('nav_hosts.accountsessioncoordinator.c29071', undefined, '；恢复之前的账号失败'));
    }
    AuthService.getInstance().restoreSessionSnapshot(previousAuth);
    if (!this.persistLoginMode(this.transitionLoginModeSnapshot)) {
      return await this.recoverDeviceLocal(
        rollback.generation + 1, message + t('nav_hosts.accountsessioncoordinator.185904', undefined, '；登录状态恢复失败'));
    }
    this.current = store.currentScope();
    this.current.sessionState = rollback.sessionState;
    this.platformCloudIdentityState =
      previousPlatformProof.state;
    if (!store.activateScope(this.current)) {
      return await this.recoverDeviceLocal(
        rollback.generation + 1, message + t('nav_hosts.accountsessioncoordinator.0cf2c3', undefined, '；之前账号的数据恢复失败'));
    }
    this.reloadScopeServices();
    this.publish();
    return this.result(false, this.current.sessionState, message);
  }

  private reloadScopeServices(): void {
    if (this.context === null) { return; }
    HostSyncService.getInstance().reloadForScopeTransition();
    KeyVaultService.getInstance().reloadForScopeTransition();
    RustDeskProCredentialStore.getInstance()
      .bindScope(this.context, this.current.ownerScopeId);
    ActiveRemoteSessionRegistry.getInstance()
      .bindScope(this.current.ownerScopeId, this.current.generation);
    this.bindMoonlightScope();
    RustDeskTunnelHostService.getInstance().reloadForScopeTransition();
  }

  private bindMoonlightScope(): void {
    const lease = CloudStore.getInstance().currentAccountLease();
    if (lease === null ||
        !MoonlightDataLifecycleBarrier.getInstance().bindScope(lease)) {
      hilog.error(0x0001, 'AccountSession',
        'Moonlight scope binding failed; feature remains closed');
    }
  }

  private async recoverDeviceLocal(generation: number, message: string): Promise<AccountTransitionResult> {
    if (this.context === null) { return this.result(false, 'blocked', message); }
    await AuthService.getInstance().logout();
    await AccountKitService.getInstance().clearCredential();
    this.persistLoginMode('');
    const fallback: AccountScopeToken = deviceLocalScopeToken(generation);
    const store: CloudStore = CloudStore.getInstance();
    const recovered: boolean = await store.rebindScope(this.context, fallback);
    this.current = this.cloneScope(fallback);
    this.platformCloudIdentityState =
      'not_logged_in';
    this.cloudBindingRecoveryState = 'idle';
    if (!recovered || !store.activateScope(this.current)) {
      this.current.sessionState = 'blocked';
    }
    this.reloadScopeServices();
    this.publish();
    return this.result(false, recovered ? 'offline' : 'blocked', message);
  }

  private readLoginMode(): string {
    if (this.context === null) { return ''; }
    try {
      const prefs = preferences.getPreferencesSync(
        this.context, { name: ACCOUNT_SESSION_PREFS });
      return prefs.getSync(LOGIN_MODE_KEY, '') as string;
    } catch (_error) {
      return '';
    }
  }

  private persistLoginMode(mode: string): boolean {
    if (this.context === null) { return false; }
    try {
      const prefs = preferences.getPreferencesSync(
        this.context, { name: ACCOUNT_SESSION_PREFS });
      prefs.putSync(LOGIN_MODE_KEY, mode);
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }

  private readCloudRecoverySourceAuthority(
    ownerScopeId: string,
    expectedLocalStoreIdentity: string
  ): CloudBindingRecoverySourceAuthority {
    if (this.context === null) {
      return cloudBindingRecoverySourceAuthorityInspect(
        '', expectedLocalStoreIdentity, false);
    }
    const key: string =
      cloudBindingRecoverySourceAuthorityKey(ownerScopeId);
    if (key === '' || expectedLocalStoreIdentity.trim() === '') {
      return cloudBindingRecoverySourceAuthorityInspect(
        '', expectedLocalStoreIdentity, false);
    }
    try {
      const prefs = preferences.getPreferencesSync(
        this.context, { name: ACCOUNT_SESSION_PREFS });
      const stored: Object = prefs.getSync(key, '') as Object;
      if (typeof stored !== 'string') {
        return cloudBindingRecoverySourceAuthorityInspect(
          '', expectedLocalStoreIdentity, false);
      }
      return cloudBindingRecoverySourceAuthorityInspect(
        stored as string, expectedLocalStoreIdentity, true);
    } catch (_error) {
      return cloudBindingRecoverySourceAuthorityInspect(
        '', expectedLocalStoreIdentity, false);
    }
  }

  /**
   * The login mode and recovery-source authority share one Preferences flush.
   * Therefore a session cannot publish local writes after a failed baseline
   * capture unless the next process can identify that exact owner/store and
   * compare it with the pre-write fingerprint (or refuse an unsafe switch).
   */
  private persistAccountLoginState(
    ownerScopeId: string,
    recoverySourceAuthorityValue: string
  ): boolean {
    if (this.context === null) { return false; }
    const key: string =
      cloudBindingRecoverySourceAuthorityKey(ownerScopeId);
    if (key === '') { return false; }
    try {
      const prefs = preferences.getPreferencesSync(
        this.context, { name: ACCOUNT_SESSION_PREFS });
      prefs.putSync(LOGIN_MODE_KEY, 'account');
      if (recoverySourceAuthorityValue !== '') {
        prefs.putSync(key, recoverySourceAuthorityValue);
        // A fallback session may admit local writes immediately after this
        // method returns, so its login mode and source authority must become
        // durable together.
        prefs.flushSync();
        return true;
      }
      // Preserve the pre-existing login durability contract first. Removing a
      // stale recovery marker is only cleanup: if its second flush fails, the
      // next process performs one extra safe source comparison.
      prefs.flushSync();
      try {
        if (!prefs.hasSync(key)) { return true; }
        prefs.deleteSync(key);
        prefs.flushSync();
      } catch (error) {
        hilog.warn(0x0001, 'AccountSession',
          '云恢复旧标记暂未清理；登录继续 err=' + safeError(error));
      }
      return true;
    } catch (_error) {
      return false;
    }
  }

  private intentIsCurrent(generation: number): boolean {
    return generation > 0 && generation === this.transitionIntentGeneration;
  }

  private remoteSessionBlocksCloudIdentityRecovery(): boolean {
    return ActiveRemoteSessionRegistry.getInstance()
      .getActive() !== null ||
      RemoteSessionWindowCoordinator.getInstance()
        .hasOpenOrPendingWindows() ||
      ExtensionLoader.getInstance()
        .hasSessionActivity();
  }

  private result(ok: boolean, state: string, message: string): AccountTransitionResult {
    return { ok, state, message, scope: this.cloneScope(this.current) };
  }

  private cloneScope(scope: AccountScopeToken): AccountScopeToken {
    return {
      kind: scope.kind,
      ownerScopeId: scope.ownerScopeId,
      generation: scope.generation,
      sessionState: scope.sessionState,
      cloudBindingState: scope.cloudBindingState,
      storeIdentity: scope.storeIdentity,
      schemaRevision: scope.schemaRevision,
      selectionRevision: scope.selectionRevision,
      platformIdentityFingerprint:
        scope.platformIdentityFingerprint,
      identityVerification:
        accountScopeIdentityVerification(scope)
    };
  }

  private platformIdentityFailureMessage(
    proof: PlatformCloudIdentityProof
  ): string {
    if (proof.state === 'permission_denied') {
      return t('nav_hosts.accountsessioncoordinator.e90574', undefined, '未授权分布式数据访问，无法验证当前华为账号');
    }
    if (proof.state === 'permission_not_requested') {
      return t('nav_hosts.accountsessioncoordinator.50fb5b', undefined, '未申请分布式数据访问权限；云同步使用华为账号，打开跨设备接续时会单独申请');
    }
    if (proof.state === 'permission_unavailable') {
      return t('nav_hosts.accountsessioncoordinator.68df57', undefined, '系统权限窗口暂不可用，回到应用前台后将自动恢复云同步');
    }
    if (proof.state === 'permission_dialog_blocked') {
      return t('nav_hosts.accountsessioncoordinator.3a942b', undefined, '系统权限窗口暂未显示，回到应用后会再试一次');
    }
    if (proof.state === 'not_logged_in') {
      return t('nav_hosts.accountsessioncoordinator.ac2377', undefined, '系统当前没有登录华为账号');
    }
    if (proof.state === 'identity_mismatch') {
      return t('nav_hosts.accountsessioncoordinator.8b6fc4', undefined, '无法确认应用登录的华为账号与系统账号一致，云同步已停止');
    }
    return t('nav_hosts.accountsessioncoordinator.d4e107', undefined, '无法单独验证系统登录的华为账号，云同步已安全停止');
  }

  private publish(): void {
    const snapshot: AccountScopeToken = this.cloneScope(this.current);
    notifyActiveOwnerScopeChanged(snapshot.ownerScopeId);
    if (this.context !== null && (snapshot.sessionState === 'ready' || snapshot.sessionState === 'offline' ||
      snapshot.sessionState === 'bound')) {
      void recoverSshStoreCryptoTransition(this.context);
    }
    const listeners: Array<(scope: AccountScopeToken) => void> = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try { listeners[i](this.cloneScope(snapshot)); } catch (_err) { /* isolate listeners */ }
    }
  }
}
