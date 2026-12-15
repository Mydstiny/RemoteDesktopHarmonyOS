/**
 * DataCrypto.ets — 敏感数据端到端加密服务
 *
 * 基于 PBKDF2 + AES-256-GCM 的透明加密层.
 * 主密码不持久化、不上传；可移植 DEK 仅由用户密码派生并存在于内存.
 *
 * 新密文格式: "3:base64(canonical-header):base64(iv):base64(ciphertext+tag)"
 *   - version=3: PBKDF2-SHA256(600k) + 字段/账号 AAD → AES-256-GCM
 *   - version=1/2 仅用于受控兼容迁移
 *
 * 安全设计:
 *   - DEK 从不持久化 (仅内存)
 *   - 新配置 PBKDF2 600,000 迭代；旧配置按持久元数据兼容
 *   - AES-256-GCM 认证加密 (防篡改)
 *   - 常量时间验证器比较 (防时序攻击)
 *   - 失败锁定 (5次/30秒)
 */

import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { buffer, util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AccountSessionLease,
  accountSessionLeaseEquals,
  cloneAccountSessionLease
} from './AccountScopePolicy';
import {
  CryptoEnvelopeKind,
  classifyCryptoEnvelope,
  cryptoEnvelopeIsProtected
} from './CryptoEnvelopePolicy';
import {
  CRYPTO_CHANGE_LOCKED_OUT,
  CRYPTO_CONTRACT_WRONG_PASSWORD,
  CRYPTO_MIGRATION_IDLE_WAIT_MS,
  CRYPTO_REASON_ALREADY_CONFIGURED,
  CRYPTO_REASON_LIFECYCLE,
  CRYPTO_REASON_RECORDS_SKIPPED,
  CRYPTO_REASON_SCOPE_CHANGED,
  CRYPTO_REASON_STORE_UNAVAILABLE,
  CRYPTO_REASON_SYNC_NOT_QUIET,
  CRYPTO_REASON_TRANSACTION_ROLLED_BACK,
  CRYPTO_REASON_UNKNOWN_ENVELOPE,
  CRYPTO_UNLOCK_METHOD_DEVICE_KEY,
  CRYPTO_UNLOCK_METHOD_PASSWORD,
  CRYPTO_USER_OPERATION_QUIESCE_MS,
  cryptoCodedError,
  cryptoFailureReasonFromError,
  recordCryptoOperation,
  recordCryptoUnlock
} from './CryptoDiagnosticEvents';
import { masterPasswordValueAcceptable } from './MasterPasswordPolicy';
import {
  CRYPTO_UNLOCK_ATTEMPT_LIMIT, CRYPTO_UNLOCK_INITIAL_DELAY_MS, CryptoUnlockAttemptBudget,
  CryptoUnlockAttemptPersistence, CryptoUnlockAttemptResult
} from './CryptoUnlockAttemptBudget';
import {
  CRYPTO_KDF_ITERATIONS_INVALID,
  CryptoUnlockOutcome,
  CryptoUnlockStatus,
  cryptoKdfIterations,
  cryptoUnlockOutcome
} from './CryptoUnlockPolicy';
import {
  cryptoContractParamsEqual,
  CryptoPasswordRotation,
  nextCryptoKeyVersion
} from './CryptoContractPolicy';
import { t } from './i18n/I18nService';

const TAG = 'DataCrypto';
const DOMAIN = 0x0011;

// ============================================================
// CloudStore 接口 (用于类型定义, 避免循环依赖)
// ============================================================

export interface CryptoCloudStore {
  readCryptoParam(key: string, lease: AccountSessionLease | null): string;
  beginExclusiveCryptoLifecycle(
    lease: AccountSessionLease | null,
    timeoutMs?: number
  ): Promise<boolean>;
  waitForCloudSyncIdle(
    lease: AccountSessionLease | null, timeoutMs: number
  ): Promise<boolean>;
  cryptoMigrationPending(lease: AccountSessionLease | null): boolean;
  lastCryptoMigrationSkippedRecords(): number;
  endExclusiveCryptoLifecycle(
    lease: AccountSessionLease | null
  ): boolean;
  beginCryptoConfiguration(lease: AccountSessionLease | null): string;
  abortCryptoLifecycle(
    transactionId: string,
    lease: AccountSessionLease | null,
    failure: string
  ): void;
  markCryptoUnlocked(lease: AccountSessionLease | null): boolean;
  markCryptoLocked(lease: AccountSessionLease | null): boolean;
  configureCryptoV3(
    saltB64: string,
    verifierB64: string,
    kdfVersion: number,
    kdfIterations: number,
    keyVersion: number,
    verifierVersion: number,
    crypto: DataCrypto,
    transactionId: string,
    lease: AccountSessionLease | null
  ): number;
  migrateAllDataToScopedV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null
  ): number;
  cryptoContractInConflict(): boolean;
  cryptoContractConflictParams(): Record<string, string> | null;
  adoptCloudCryptoContract(lease: AccountSessionLease | null, stageId?: string): boolean;
  moveDataToCloudCryptoContract(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    clearUndecryptable: boolean,
    newKey: Uint8Array,
    installKey: () => void,
    stageId?: string
  ): number;
  resyncCloudAfterCryptoContractChange(pushFirst: boolean): void;
  changeMasterPasswordCryptoV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    rotation: CryptoPasswordRotation,
    newKey: Uint8Array,
    clearUndecryptable: boolean,
    installKey: () => void,
    stageId: string
  ): number;
}

export interface VncFieldEnvelopeHeader {
  scope: string;
  table: string;
  recordId: string;
  fieldName: string;
  schemaVersion: number;
  cryptoVersion: number;
  keyVersion: number;
  aadVersion: number;
}

export interface ScopedFieldEnvelopeHeader extends VncFieldEnvelopeHeader {
  resetEpoch: number;
}

export type DataCryptoStateListener = (ready: boolean, configured: boolean) => void;

// ============================================================
// DataCrypto 单例
// ============================================================

export class DataCrypto {
  private static instance: DataCrypto | null = null;

  // 常量
  readonly LEGACY_PBKDF2_ITERATIONS: number = 100000;
  readonly PBKDF2_ITERATIONS: number = 600000;
  readonly KDF_VERSION: number = 2;
  readonly VERIFIER_VERSION: number = 2;
  readonly SALT_LENGTH: number = 32;
  readonly IV_LENGTH: number = 12;
  readonly TAG_LENGTH: number = 16;
  readonly KEY_SIZE: number = 32; // AES-256
  readonly CURRENT_VERSION: number = 1;
  readonly ENCRYPTED_PREFIX: string = '1:';
  readonly VERIFY_CONTEXT: string = 'remotedesktop-verify-v1';
  readonly MAX_ATTEMPTS: number = CRYPTO_UNLOCK_ATTEMPT_LIMIT;
  readonly LOCK_DURATION_MS: number = CRYPTO_UNLOCK_INITIAL_DELAY_MS;
  readonly LEGACY_VNC_CRYPTO_VERSION: number = 2;
  readonly LEGACY_VNC_ENVELOPE_VERSION: number = 2;
  readonly LEGACY_VNC_KEY_VERSION: number = 1;
  readonly LEGACY_VNC_AAD_VERSION: number = 1;
  readonly VNC_CRYPTO_VERSION: number = 3;
  readonly VNC_ENVELOPE_VERSION: number = 3;
  readonly VNC_KEY_VERSION: number = 1;
  readonly VNC_AAD_VERSION: number = 2;
  readonly SCOPED_CRYPTO_VERSION: number = 3;
  readonly SCOPED_ENVELOPE_VERSION: number = 3;
  readonly SCOPED_KEY_VERSION: number = 1;
  readonly SCOPED_AAD_VERSION: number = 1;

  // 状态
  private dek: Uint8Array | null = null; // 内存中的 DEK
  private importedDek: cryptoFramework.SymKey | null = null;
  private static base64Helper: util.Base64Helper | null = null;
  private static textEncoder: util.TextEncoder | null = null;
  private ready: boolean = false;
  private installedVerifier: string = '';
  private readonly unlockBudget: CryptoUnlockAttemptBudget = new CryptoUnlockAttemptBudget();
  private scopeLease: AccountSessionLease | null = null;
  private cryptoGeneration: number = 0;
  private pendingCryptoTasks: number = 0;
  private kdfInFlight: boolean = false;

  // CloudStore 引用 (由 init 设置)
  private cloudStore: Object | null = null;
  private stateListeners: Array<DataCryptoStateListener> = [];

  static getInstance(): DataCrypto {
    if (!DataCrypto.instance) {
      DataCrypto.instance = new DataCrypto();
    }
    return DataCrypto.instance;
  }

  private constructor() {}

  // ============================================================
  // 公开 API
  // ============================================================

  /** DEK 是否已就绪 (已解锁) */
  /** Separates a failing cipher from damaged data. */
  cipherIsHealthy(): boolean {
    try {
      const probe: string = 'probe';
      return this.decryptScoped('probe', 'probe', 'probe', 'probe',
        this.encryptScoped('probe', 'probe', 'probe', 'probe', probe, 0), 0) === probe;
    } catch (_e) {
      return false;
    }
  }

  keyInstalledForVerifier(verifier: string): boolean {
    return this.ready && this.installedVerifier === verifier;
  }

  isReady(): boolean {
    return this.ready && this.dek !== null;
  }

  /** 是否已完成初始设置 (检查盐值是否存在) */
  isSetupComplete(): boolean {
    try {
      const salt = this.getCloudPref('crypto_salt');
      return salt.length > 0;
    } catch (_e) {
      return false;
    }
  }

  /**
   * 初始化 — 注入 CloudStore 引用
   * @param cloudStore CloudStore 实例 (需要 getStore/setStore 方法)
   */
  init(cloudStore: Object, lease?: AccountSessionLease, attemptPersistence?: CryptoUnlockAttemptPersistence): void {
    this.cloudStore = cloudStore;
    if (attemptPersistence !== undefined) { this.unlockBudget.setPersistence(attemptPersistence); }
    if (lease !== undefined) { this.bindScope(lease); }
  }

  bindScope(lease: AccountSessionLease): void {
    if (accountSessionLeaseEquals(this.scopeLease, lease)) { return; }
    this.invalidateCryptoOperations();
    this.scopeLease = cloneAccountSessionLease(lease);
    this.unlockBudget.bindOwner(lease.ownerScopeId);
  }

  async prepareScopeTransition(timeoutMs: number = 10000): Promise<boolean> {
    this.invalidateCryptoOperations();
    const startedAt: number = Date.now();
    while (this.pendingCryptoTasks > 0 &&
      Date.now() - startedAt < Math.max(1, timeoutMs)) {
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 20);
      });
    }
    return this.pendingCryptoTasks === 0;
  }

  /** Services use this to discard redacted/decrypted snapshots exactly when the DEK state changes. */
  onStateChange(listener: DataCryptoStateListener): () => void {
    if (this.stateListeners.indexOf(listener) < 0) { this.stateListeners.push(listener); }
    return (): void => {
      const index: number = this.stateListeners.indexOf(listener);
      if (index >= 0) { this.stateListeners.splice(index, 1); }
    };
  }

  /** Monotonic fence for decrypted local caches. A lock or account-scope
   * transition invalidates every generation captured before it. */
  stateGeneration(): number { return this.cryptoGeneration; }

  /** Rejects outstanding user-authorized derivations when their UI goes to the background. */
  invalidatePendingCryptoOperations(): void {
    this.cryptoGeneration++;
  }

  /**
   * 设置主密码 (首次使用)
   * 生成随机盐, PBKDF2 派生 DEK, 计算验证器, 存储到 cloudPrefs
   * @returns 已加密的记录数
   */
  async setMasterPassword(password: string): Promise<number> {
    if (!masterPasswordValueAcceptable(password)) {
      throw new Error(t('keyvault_crypto.datacrypto.f0a960', undefined, '[DataCrypto] 主密码不能为空'));
    }

    const startedAt: number = Date.now();
    recordCryptoOperation('crypto_enable', 'started');
    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null = this.scopeLease === null
      ? null : cloneAccountSessionLease(this.scopeLease);
    let candidateDek: Uint8Array | null = null;
    let installed: boolean = false;
    let exclusiveLifecycleAcquired: boolean = false;
    let lifecycleTransactionId: string = '';
    const cryptoStore = this.cloudStore as CryptoCloudStore;
    try {
      if (!cryptoStore) {
        throw cryptoCodedError(CRYPTO_REASON_STORE_UNAVAILABLE, t('keyvault_crypto.datacrypto.7972f0', undefined, '[DataCrypto] 数据存储尚未初始化'));
      }
      exclusiveLifecycleAcquired =
        await cryptoStore.beginExclusiveCryptoLifecycle(
          operationLease, CRYPTO_USER_OPERATION_QUIESCE_MS);
      if (!exclusiveLifecycleAcquired) {
        throw cryptoCodedError(CRYPTO_REASON_SYNC_NOT_QUIET, t('keyvault_crypto.datacrypto.a6a9ab', undefined, '[DataCrypto] 无法等待云同步进入安全静默状态'));
      }
      if (this.isSetupComplete()) {
        throw cryptoCodedError(CRYPTO_REASON_ALREADY_CONFIGURED, t('keyvault_crypto.datacrypto.a62d18', undefined, '[DataCrypto] 加密已经配置，不能覆盖现有密钥'));
      }
      lifecycleTransactionId =
        cryptoStore.beginCryptoConfiguration(operationLease);
      if (lifecycleTransactionId === '') {
        throw cryptoCodedError(CRYPTO_REASON_LIFECYCLE, t('keyvault_crypto.datacrypto.2fdee5', undefined, '[DataCrypto] 加密生命周期不允许开始配置'));
      }
      // 1. 生成随机盐
      const salt = this.generateRandomSync(this.SALT_LENGTH);

      // 2. PBKDF2 派生 DEK
      candidateDek = await this.deriveKey(password, salt);
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) {
        throw cryptoCodedError(CRYPTO_REASON_SCOPE_CHANGED, t('keyvault_crypto.datacrypto.293d78', undefined, '[DataCrypto] 账号作用域已变更'));
      }

      // 3. HMAC 计算验证器
      const verifier = await this.computeVerifier(
        candidateDek,
        this.verifierContext(
          this.VERIFIER_VERSION, this.SCOPED_KEY_VERSION));
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) {
        throw cryptoCodedError(CRYPTO_REASON_SCOPE_CHANGED, t('keyvault_crypto.datacrypto.293d78', undefined, '[DataCrypto] 账号作用域已变更'));
      }

      // 4. 存储盐值和验证器 -> 云端 (通过 insertSync 触发云同步)
      const saltB64 = this.base64Encode(salt);
      const verifierB64 = this.base64Encode(verifier);

      // The candidate key is installed only for the duration of the database
      // transaction. A failed transaction removes it again in the catch/finally
      // path, so encrypted rows can never commit without their matching KDF
      // metadata.
      this.replaceDek(candidateDek);
      this.installedVerifier = verifierB64;
      this.ready = true;
      const migrated: number =
        cryptoStore.configureCryptoV3(
          saltB64,
          verifierB64,
          this.KDF_VERSION,
          this.PBKDF2_ITERATIONS,
          this.SCOPED_KEY_VERSION,
          this.VERIFIER_VERSION,
          this,
          lifecycleTransactionId,
          operationLease
        );
      if (migrated < 0) {
        this.replaceDek(null);
        this.ready = false;
        throw cryptoCodedError(CRYPTO_REASON_TRANSACTION_ROLLED_BACK, t('keyvault_crypto.datacrypto.7a709f', undefined, '[DataCrypto] 加密参数与业务数据原子迁移失败'));
      }
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) {
        throw cryptoCodedError(CRYPTO_REASON_SCOPE_CHANGED, t('keyvault_crypto.datacrypto.293d78', undefined, '[DataCrypto] 账号作用域已变更'));
      }

      // 5. 缓存 DEK
      this.replaceDek(candidateDek);
      this.installedVerifier = verifierB64;
      installed = true;
      this.ready = true;
      this.unlockBudget.clear();
      this.notifyStateChange();
      recordCryptoOperation('crypto_enable', 'succeeded', 0,
        Date.now() - startedAt, migrated);

      hilog.info(DOMAIN, TAG, '主密码已设置, DEK 已派生');
      return migrated;
    } catch (err) {
      if (!installed && this.dek === candidateDek) {
        this.replaceDek(null);
        this.ready = false;
      }
      const detail: string = DataCrypto.errDetail(err);
      if (lifecycleTransactionId !== '') {
        cryptoStore.abortCryptoLifecycle(
          lifecycleTransactionId, operationLease, detail);
      }
      recordCryptoOperation('crypto_enable', 'failed',
        cryptoFailureReasonFromError(err as Object), Date.now() - startedAt);
      hilog.error(DOMAIN, TAG, "[setMasterPassword] 失败: " + detail);
      throw new Error(t('keyvault_crypto.datacrypto.5f0a24', undefined, '设置主密码失败: ') + detail);
    } finally {
      if (!installed && candidateDek !== null) { candidateDek.fill(0); }
      if (exclusiveLifecycleAcquired &&
        !cryptoStore.endExclusiveCryptoLifecycle(operationLease)) {
        hilog.error(DOMAIN, TAG,
          '[setMasterPassword] 数据已安全落库，但同步门闩恢复失败并保持关闭');
      }
      this.endCryptoOperation();
    }
  }

  /**
   * 解锁 (每次启动或恢复前台时调用)
   * @returns true=解锁成功；需要失败原因时用 unlockDetailed()
   */
  async unlock(password: string): Promise<boolean> {
    return (await this.unlockDetailed(password)).status === 'ok';
  }

  /**
   * 从 cloudPrefs 读取盐值和验证器, PBKDF2 派生 DEK 并验证。
   * 返回具体原因：密码错误、尝试过多、参数缺失与操作被作用域切换取消不再共用“密码错误”。
   */
  async unlockDetailed(password: string): Promise<CryptoUnlockOutcome> {
    const startedAt: number = Date.now();
    const outcome: CryptoUnlockOutcome = await this.unlockWithPassword(password);
    recordCryptoUnlock(outcome.status, CRYPTO_UNLOCK_METHOD_PASSWORD, Date.now() - startedAt);
    return outcome;
  }

  private async unlockWithPassword(password: string): Promise<CryptoUnlockOutcome> {
    const remaining: number = this.unlockBudget.remainingSeconds();
    if (remaining > 0) {
      hilog.warn(DOMAIN, TAG, "已锁定, 剩余 " + remaining.toString() + " 秒");
      return cryptoUnlockOutcome('locked_out', 0, remaining, '');
    }

    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null = this.scopeLease === null
      ? null : cloneAccountSessionLease(this.scopeLease);
    let candidateDek: Uint8Array | null = null;
    let installed: boolean = false;
    try {
      const params = this.getCryptoParams();
      if (!params) {
        hilog.error(DOMAIN, TAG, '未找到加密参数, 请先设置主密码');
        return cryptoUnlockOutcome('params_missing', 0, 0, '');
      }
      const salt = this.base64Decode(params['salt'] as string);
      const iterations: number = cryptoKdfIterations(
        params['kdfIterations'] || '', this.LEGACY_PBKDF2_ITERATIONS, params['kdfVersion'] || '');
      if (iterations === CRYPTO_KDF_ITERATIONS_INVALID) {
        return cryptoUnlockOutcome('params_invalid', 0, 0, '');
      }
      candidateDek = await this.deriveKey(password, salt, iterations);
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) {
        return cryptoUnlockOutcome('stale', 0, 0, '');
      }
      const verified: CryptoUnlockStatus = await this.verifyAndInstall(
        candidateDek, params, operationGeneration, operationLease);
      if (verified === 'ok') {
        installed = true;
        return cryptoUnlockOutcome('ok', 0, 0, '');
      }
      if (verified !== 'wrong_password') {
        return cryptoUnlockOutcome(verified, 0, 0, '');
      }
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) {
        return cryptoUnlockOutcome('stale', 0, 0, '');
      }
      const budget: CryptoUnlockAttemptResult = this.unlockBudget.failed();
      hilog.warn(DOMAIN, TAG, "密码验证失败, 剩余尝试: " + budget.remainingAttempts.toString());
      if (budget.remainingSeconds > 0) {
        hilog.error(DOMAIN, TAG, "已锁定 " + budget.remainingSeconds.toString() + " 秒");
        return cryptoUnlockOutcome('locked_out', 0, budget.remainingSeconds, '');
      }
      return cryptoUnlockOutcome('wrong_password', budget.remainingAttempts, 0, '');
    } catch (err) {
      const detail: string = DataCrypto.errDetail(err);
      hilog.error(DOMAIN, TAG, "解锁失败: " + detail);
      return cryptoUnlockOutcome('error', 0, 0, detail);
    } finally {
      if (!installed && candidateDek !== null) { candidateDek.fill(0); }
      this.endCryptoOperation();
    }
  }

  /**
   * Resolves a parameter conflict with the cloud's password. moveLocalData
   * reseals this device's secrets under the cloud's key, which needs the current
   * key installed. Otherwise only the parameters change and local ciphertext
   * reads as unreadable until the cloud's rows replace it.
   * Returns the resealed count, -1 on failure, or a CRYPTO_CONTRACT_* /
   * CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT result; nothing has changed on any negative.
   */
  /**
   * The key behind another contract's parameters (a backup, or the offline store), or null
   * when the password does not open it. Nothing here touches this device's own state. The
   * caller zeroes the key.
   */
  async openForeignContract(
    password: string,
    params: Record<string, string>,
    sourceOwnerScopeId: string = ''
  ): Promise<Uint8Array | null> {
    const iterations: number = cryptoKdfIterations(
      params['kdfIterations'] || '', this.LEGACY_PBKDF2_ITERATIONS, params['kdfVersion'] || '');
    if (iterations === CRYPTO_KDF_ITERATIONS_INVALID) { return null; }
    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null = this.scopeLease === null
      ? null : cloneAccountSessionLease(this.scopeLease);
    let key: Uint8Array | null = null;
    let released: boolean = false;
    try {
      key = await this.deriveKey(password, this.base64Decode(params['salt']), iterations);
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return null; }
      const verifierVersionRaw: number = Number(params['verifierVersion'] || '');
      const keyVersionRaw: number = Number(params['keyVersion'] || '');
      const verifierVersion: number =
        Number.isFinite(verifierVersionRaw) && verifierVersionRaw >= this.VERIFIER_VERSION
          ? Math.floor(verifierVersionRaw) : 1;
      const keyVersion: number =
        Number.isFinite(keyVersionRaw) && keyVersionRaw >= 1 ? Math.floor(keyVersionRaw) : 1;
      const expected: Uint8Array = this.base64Decode(params['verifier']);
      const candidateScopes: string[] = [];
      if (verifierVersion <= 1) {
        candidateScopes.push('');
      } else {
        const scope: string = sourceOwnerScopeId.trim();
        if (scope === '' || scope === 'device-local') {
          candidateScopes.push('device-local', 'local');
        } else {
          candidateScopes.push(scope);
        }
      }
      for (let i: number = 0; i < candidateScopes.length; i++) {
        const verifier: Uint8Array = await this.computeVerifier(
          key, this.verifierContextForScope(verifierVersion, keyVersion, candidateScopes[i]));
        if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return null; }
        if (this.constantTimeEqual(verifier, expected)) {
          released = true;
          return key;
        }
      }
      return null;
    } finally {
      if (!released && key !== null) { key.fill(0); }
      this.endCryptoOperation();
    }
  }

  /**
   * Plaintext of a value under `key`. Scoped envelopes authenticate against their own
   * header, since the file's account and epoch are not this device's; a non-empty
   * expected identity must still match it, so a value moved within the file fails. No
   * await in here: nothing else can run while the key is swapped in.
   */
  decryptWithForeignKey(key: Uint8Array, value: string,
    table: string, recordId: string, fieldName: string): string {
    return this.withTemporaryKey(key, (): string => {
      const kind: CryptoEnvelopeKind = classifyCryptoEnvelope(value);
      if (kind === 'legacy_v1') { return this.decrypt(value); }
      if (kind !== 'scoped_v3') { throw new Error('unsupported envelope: ' + kind); }
      const header: ScopedFieldEnvelopeHeader = this.parseScopedHeader(
        this.uint8ArrayToString(this.base64Decode(value.split(':')[1])));
      if ((table !== '' && header.table !== table) ||
        (recordId !== '' && header.recordId !== recordId) ||
        (fieldName !== '' && header.fieldName !== fieldName)) {
        throw new Error('field identity mismatch');
      }
      return this.decryptScoped(
        header.scope, header.table, header.recordId, header.fieldName, value, header.resetEpoch);
    });
  }

  /** For stores that were closed to the state change itself and need to hear about it again. */
  republishState(): void {
    this.notifyStateChange();
  }

  /**
   * Runs a purely synchronous closure with `key` temporarily installed, restoring the
   * previous DEK and ready flag in `finally`. Used to prepare in-memory reseal plans
   * under a target cloud key before opening a database transaction (P0-1 / I-01).
   */
  withTemporaryKey<T>(key: Uint8Array, work: () => T): T {
    const previousKey: Uint8Array | null = this.dek;
    const previousImported: cryptoFramework.SymKey | null = this.importedDek;
    const previousReady: boolean = this.ready;
    const generation: number = this.cryptoGeneration;
    this.dek = key;
    this.importedDek = null;
    this.ready = true;
    try {
      return work();
    } finally {
      if (generation === this.cryptoGeneration && this.dek === key) {
        const temporaryImported: cryptoFramework.SymKey | null = this.importedDek;
        this.dek = previousKey;
        this.importedDek = previousImported;
        this.ready = previousReady;
        this.clearImportedDek(temporaryImported);
      } else {
        // A synchronous lock or account switch inside work retires both keys.
        this.clearImportedDek(previousImported);
        if (previousKey !== null && previousKey !== this.dek) { previousKey.fill(0); }
      }
    }
  }

  async joinCloudCryptoContract(
    password: string, moveLocalData: boolean, clearUndecryptable: boolean = false, stageId: string = ''
  ): Promise<number> {
    const cryptoStore = this.cloudStore as CryptoCloudStore;
    if (!cryptoStore || (moveLocalData && !this.isReady())) { return -1; }
    if (this.unlockBudget.remainingSeconds() > 0) { return CRYPTO_CONTRACT_WRONG_PASSWORD; }
    const params: Record<string, string> | null = cryptoStore.cryptoContractConflictParams();
    if (params === null) { return -1; }
    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null = this.scopeLease === null
      ? null : cloneAccountSessionLease(this.scopeLease);
    let candidateDek: Uint8Array | null = null;
    let installed: boolean = false;
    let exclusive: boolean = false;
    try {
      const iterations: number = cryptoKdfIterations(
        params['kdfIterations'] || '', this.LEGACY_PBKDF2_ITERATIONS, params['kdfVersion'] || '');
      if (iterations === CRYPTO_KDF_ITERATIONS_INVALID) { return -1; }
      candidateDek = await this.deriveKey(password, this.base64Decode(params['salt']), iterations);
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return -1; }
      const storedVerifierVersion: number = Number(params['verifierVersion'] || '');
      const storedKeyVersion: number = Number(params['keyVersion'] || '');
      const candidateVerifier = await this.computeVerifier(candidateDek, this.verifierContext(
        Number.isFinite(storedVerifierVersion) && storedVerifierVersion >= this.VERIFIER_VERSION
          ? Math.floor(storedVerifierVersion) : 1,
        Number.isFinite(storedKeyVersion) && storedKeyVersion >= 1 ? Math.floor(storedKeyVersion) : 1));
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return -1; }
      if (!this.constantTimeEqual(candidateVerifier, this.base64Decode(params['verifier']))) {
        this.unlockBudget.failed();
        return CRYPTO_CONTRACT_WRONG_PASSWORD;
      }
      exclusive = await cryptoStore.beginExclusiveCryptoLifecycle(
        operationLease, CRYPTO_USER_OPERATION_QUIESCE_MS);
      if (!exclusive || !this.cryptoOperationIsCurrent(operationGeneration, operationLease) ||
        !cryptoContractParamsEqual(params, cryptoStore.cryptoContractConflictParams())) { return -1; }
      const previousDek: Uint8Array | null = this.dek;
      const previousVerifier: string = this.installedVerifier;
      if (moveLocalData) {
        const newKey: Uint8Array = candidateDek;
        const count: number = cryptoStore.moveDataToCloudCryptoContract(
          this, operationLease, clearUndecryptable, newKey, (): void => {
            this.replaceDek(newKey);
            this.installedVerifier = params['verifier'];
          }, stageId);
        if (count < 0) {
          this.replaceDek(previousDek);
          this.installedVerifier = previousVerifier;
          return count;
        }
        installed = true;
        if (previousDek !== null) { previousDek.fill(0); }
        this.unlockBudget.clear();
        this.notifyStateChange();
        return count;
      }
      if (!cryptoStore.adoptCloudCryptoContract(operationLease, stageId)) { return -1; }
      if (previousDek !== null) { previousDek.fill(0); }
      this.replaceDek(null);
      this.installedVerifier = '';
      this.ready = false;
      // Same check as any unlock. If only this step fails the parameters are in
      // place and the cloud's password still unlocks the device.
      installed = (await this.verifyAndInstall(candidateDek, params, operationGeneration, operationLease)) === 'ok';
      if (!installed) { this.notifyStateChange(); }
      return 0;
    } catch (err) {
      hilog.error(DOMAIN, TAG, '[joinCloudCryptoContract] 失败: ' + DataCrypto.errDetail(err));
      return -1;
    } finally {
      if (exclusive && !cryptoStore.endExclusiveCryptoLifecycle(operationLease)) {
        hilog.error(DOMAIN, TAG, '[joinCloudCryptoContract] 同步门闩恢复失败并保持关闭');
      }
      if (!installed && candidateDek !== null) { candidateDek.fill(0); }
      this.endCryptoOperation();
      if (cryptoStore && !cryptoStore.cryptoContractInConflict()) {
        // Resealed rows are what the user chose to keep; adopted ones yield to the cloud.
        cryptoStore.resyncCloudAfterCryptoContractChange(moveLocalData);
      }
    }
  }

  /**
   * Changes the master password (DAT-08 / CONTRACT-12). The current password is checked against the
   * committed verifier first (a wrong one counts against the unlock budget). A new salt and key are
   * derived, every scoped v3/v2/v1 secret is opened with the current key and sealed with the new one in
   * memory, and the new parameters (key version + 1, the previous verifier kept for other devices), the
   * resealed rows, the SSH store receipt and the lifecycle state commit in one SQLite transaction inside
   * the exclusive crypto lifecycle. The new key is installed only after that commit; on any failure the
   * old parameters, ciphertext and installed key are untouched. No password, key or plaintext is written
   * or logged. A process death mid-way leaves the transaction uncommitted: the old password still opens
   * everything and the next start reports the interrupted change.
   *
   * Returns the resealed count (>= 0); CRYPTO_CONTRACT_WRONG_PASSWORD, CRYPTO_CHANGE_LOCKED_OUT,
   * CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT (retry with clearUndecryptable to drop records no key opens), or -1.
   * stageId is the SSH stores' prepared 'rekey' stage (prepareSshStoresForKeyChange).
   */
  async changeMasterPassword(oldPassword: string, newPassword: string, stageId: string = '',
    clearUndecryptable: boolean = false): Promise<number> {
    const cryptoStore = this.cloudStore as CryptoCloudStore;
    if (!cryptoStore || !masterPasswordValueAcceptable(oldPassword) ||
      !masterPasswordValueAcceptable(newPassword) || oldPassword === newPassword ||
      !this.isSetupComplete() || cryptoStore.cryptoContractInConflict()) {
      return -1;
    }
    if (this.unlockBudget.remainingSeconds() > 0) { return CRYPTO_CHANGE_LOCKED_OUT; }
    const params: Record<string, string> | null = this.getCryptoParams();
    if (params === null) { return -1; }
    const iterations: number = cryptoKdfIterations(
      params['kdfIterations'] || '', this.LEGACY_PBKDF2_ITERATIONS, params['kdfVersion'] || '');
    if (iterations === CRYPTO_KDF_ITERATIONS_INVALID) { return -1; }
    const startedAt: number = Date.now();
    recordCryptoOperation('crypto_migrate', 'started');
    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null = this.scopeLease === null
      ? null : cloneAccountSessionLease(this.scopeLease);
    let oldKey: Uint8Array | null = null;
    let newKey: Uint8Array | null = null;
    let installed: boolean = false;
    let exclusive: boolean = false;
    let result: number = -1;
    try {
      oldKey = await this.deriveKey(oldPassword, this.base64Decode(params['salt']), iterations);
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return -1; }
      const storedVerifierVersion: number = Number(params['verifierVersion'] || '');
      const storedKeyVersion: number = Number(params['keyVersion'] || '');
      const oldVerifier: Uint8Array = await this.computeVerifier(oldKey, this.verifierContext(
        Number.isFinite(storedVerifierVersion) && storedVerifierVersion >= this.VERIFIER_VERSION
          ? Math.floor(storedVerifierVersion) : 1,
        Number.isFinite(storedKeyVersion) && storedKeyVersion >= 1 ? Math.floor(storedKeyVersion) : 1));
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return -1; }
      if (!this.constantTimeEqual(oldVerifier, this.base64Decode(params['verifier']))) {
        const budget: CryptoUnlockAttemptResult = this.unlockBudget.failed();
        result = budget.remainingSeconds > 0 ? CRYPTO_CHANGE_LOCKED_OUT : CRYPTO_CONTRACT_WRONG_PASSWORD;
        return result;
      }
      // The reseal opens every secret with the installed key, so it must be the key just verified.
      if (!this.keyInstalledForVerifier(params['verifier'])) {
        const verified: CryptoUnlockStatus =
          await this.verifyAndInstall(oldKey, params, operationGeneration, operationLease);
        if (verified !== 'ok') { return -1; }
        oldKey = null; // now owned as the installed key
      }
      const salt: Uint8Array = this.generateRandomSync(this.SALT_LENGTH);
      newKey = await this.deriveKey(newPassword, salt, this.PBKDF2_ITERATIONS);
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return -1; }
      const keyVersion: number = nextCryptoKeyVersion(params['keyVersion'] || '');
      const verifierB64: string = this.base64Encode(await this.computeVerifier(
        newKey, this.verifierContext(this.VERIFIER_VERSION, keyVersion)));
      if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) { return -1; }
      exclusive = await cryptoStore.beginExclusiveCryptoLifecycle(operationLease, CRYPTO_USER_OPERATION_QUIESCE_MS);
      // Deriving and waiting yield the thread: a pull, lock or other change may have happened meanwhile.
      if (!exclusive || !this.cryptoOperationIsCurrent(operationGeneration, operationLease) ||
        !cryptoContractParamsEqual(params, this.getCryptoParams()) || cryptoStore.cryptoContractInConflict() ||
        !this.keyInstalledForVerifier(params['verifier'])) {
        return -1;
      }
      const rotation: CryptoPasswordRotation = {
        salt: this.base64Encode(salt),
        verifier: verifierB64,
        kdfVersion: this.KDF_VERSION,
        kdfIterations: this.PBKDF2_ITERATIONS,
        keyVersion: keyVersion,
        verifierVersion: this.VERIFIER_VERSION,
        envelopeVersion: this.SCOPED_ENVELOPE_VERSION,
        previousVerifier: params['verifier']
      };
      const previousDek: Uint8Array | null = this.dek;
      const targetKey: Uint8Array = newKey;
      const count: number = cryptoStore.changeMasterPasswordCryptoV3(this, operationLease, rotation, targetKey,
        clearUndecryptable, (): void => {
          this.replaceDek(targetKey);
          this.installedVerifier = verifierB64;
          this.ready = true;
        }, stageId);
      if (count < 0) {
        if (this.dek === targetKey) {
          // Unreachable by contract (installKey runs only after the commit); never keep a key the disk does not know.
          this.lock();
        }
        result = count;
        return result;
      }
      installed = true;
      if (previousDek !== null && previousDek !== targetKey) { previousDek.fill(0); }
      this.unlockBudget.clear();
      // Read back what committed. A mismatch keeps the data safe but the key must not stay in use.
      const committed: Record<string, string> | null = this.getCryptoParams();
      if (committed === null || committed['verifier'] !== verifierB64 || !this.cipherIsHealthy()) {
        hilog.error(DOMAIN, TAG, '[changeMasterPassword] committed parameters did not read back; locked');
        this.lock();
      } else {
        this.notifyStateChange();
      }
      recordCryptoOperation('crypto_migrate', 'succeeded', 0, Date.now() - startedAt, count);
      hilog.info(DOMAIN, TAG, '[changeMasterPassword] 主密码已更换');
      result = count;
      return result;
    } catch (err) {
      hilog.error(DOMAIN, TAG, '[changeMasterPassword] 失败: ' + DataCrypto.errDetail(err));
      result = -1;
      return result;
    } finally {
      if (exclusive && !cryptoStore.endExclusiveCryptoLifecycle(operationLease)) {
        hilog.error(DOMAIN, TAG, '[changeMasterPassword] 同步门闩恢复失败并保持关闭');
      }
      if (oldKey !== null && oldKey !== this.dek) { oldKey.fill(0); }
      if (!installed && newKey !== null && newKey !== this.dek) { newKey.fill(0); }
      this.endCryptoOperation();
      if (result < 0 && result !== CRYPTO_CONTRACT_WRONG_PASSWORD && result !== CRYPTO_CHANGE_LOCKED_OUT) {
        recordCryptoOperation('crypto_migrate', 'failed', CRYPTO_REASON_TRANSACTION_ROLLED_BACK, Date.now() - startedAt);
      }
      if (installed) {
        // Parameters first, then every dependent table; other devices then see the change.
        cryptoStore.resyncCloudAfterCryptoContractChange(true);
      }
    }
  }

  /**
   * 用本机安全硬件（指纹/面容）解封出的 DEK 解锁。DEK 仍须通过云端同步的验证器校验，
   * 所以主密码在其它设备被重置或更换后，旧的本机绑定只会得到 wrong_password，不会装入错误密钥。
   * 调用方交出 dek 的所有权：无论成功与否都不应再使用它。
   */
  async unlockWithKey(dek: Uint8Array): Promise<CryptoUnlockOutcome> {
    const startedAt: number = Date.now();
    const outcome: CryptoUnlockOutcome = await this.unlockWithDeviceKey(dek);
    recordCryptoUnlock(outcome.status, CRYPTO_UNLOCK_METHOD_DEVICE_KEY, Date.now() - startedAt);
    return outcome;
  }

  private async unlockWithDeviceKey(dek: Uint8Array): Promise<CryptoUnlockOutcome> {
    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null = this.scopeLease === null
      ? null : cloneAccountSessionLease(this.scopeLease);
    let installed: boolean = false;
    try {
      if (dek.length !== this.KEY_SIZE) {
        return cryptoUnlockOutcome('wrong_password', 0, 0, '');
      }
      const params = this.getCryptoParams();
      if (!params) { return cryptoUnlockOutcome('params_missing', 0, 0, ''); }
      const verified: CryptoUnlockStatus = await this.verifyAndInstall(
        dek, params, operationGeneration, operationLease);
      installed = verified === 'ok';
      return cryptoUnlockOutcome(verified, 0, 0, '');
    } catch (err) {
      const detail: string = DataCrypto.errDetail(err);
      hilog.error(DOMAIN, TAG, "快捷解锁失败: " + detail);
      return cryptoUnlockOutcome('error', 0, 0, detail);
    } finally {
      if (!installed) { dek.fill(0); }
      this.endCryptoOperation();
    }
  }

  /**
   * 已解锁时返回 DEK 的副本，只用于在本机安全硬件中包裹（指纹/面容快捷解锁）。
   * 调用方用完必须 fill(0)；副本绝不能持久化明文或进入云同步/备份。
   */
  copyKeyForDeviceWrap(): Uint8Array | null {
    if (!this.ready || this.dek === null) { return null; }
    return new Uint8Array(this.dek);
  }

  /** Account scope the current DEK and verifier belong to; '' when unbound. */
  currentOwnerScopeId(): string {
    return this.scopeLease === null ? '' : this.scopeLease.ownerScopeId;
  }

  private async verifyAndInstall(candidateDek: Uint8Array,
    params: Record<string, string>, operationGeneration: number,
    operationLease: AccountSessionLease | null): Promise<CryptoUnlockStatus> {
    const storedVerifier = this.base64Decode(params['verifier'] as string);
    const storedVerifierVersion: number =
      Number(params['verifierVersion'] || '');
    const storedKeyVersion: number =
      Number(params['keyVersion'] || '');
    const verifierVersion: number =
      Number.isFinite(storedVerifierVersion) &&
      storedVerifierVersion >= this.VERIFIER_VERSION
        ? Math.floor(storedVerifierVersion) : 1;
    const keyVersion: number =
      Number.isFinite(storedKeyVersion) && storedKeyVersion >= 1
        ? Math.floor(storedKeyVersion) : 1;
    const candidateVerifier = await this.computeVerifier(
      candidateDek,
      this.verifierContext(verifierVersion, keyVersion));
    if (!this.cryptoOperationIsCurrent(operationGeneration, operationLease)) {
      return 'stale';
    }
    // 常量时间比较
    if (!this.constantTimeEqual(candidateVerifier, storedVerifier)) {
      return 'wrong_password';
    }
    // Key derivation yields the thread: a cloud download may have replaced the parameters.
    if (!cryptoContractParamsEqual(params, this.getCryptoParams())) {
      return 'stale';
    }
    const cryptoStore = this.cloudStore as CryptoCloudStore;
    if (!cryptoStore ||
      !cryptoStore.markCryptoUnlocked(operationLease)) {
      hilog.error(DOMAIN, TAG,
        'DEK 验证成功但生命周期状态无法持久化，拒绝解锁');
      return 'persist_failed';
    }
    if (this.dek !== null && this.dek !== candidateDek) { this.dek.fill(0); }
    this.replaceDek(candidateDek);
    this.installedVerifier = params['verifier'] as string;
    this.ready = true;
    this.unlockBudget.clear();
    this.notifyStateChange();
    hilog.info(DOMAIN, TAG, 'DEK 解锁成功');
    return 'ok';
  }

  /**
   * 加密明文 → 格式化密文
   * @param plaintext 明文字符串
   * @returns "1:base64(iv):base64(ciphertext+tag)" 格式的密文
   */
  /**
   * 加密明文 → 格式化密文
   * 失败时抛出异常，绝不静默返回明文
   * @throws {Error} 加密失败或 DEK 未就绪
   */
  encrypt(plaintext: string): string {
    if (!this.ready || !this.dek) {
      throw new Error(t('keyvault_crypto.datacrypto.63cb1d', undefined, '[DataCrypto] encrypt: DEK 未就绪，请先解锁'));
    }
    if (!plaintext || plaintext.length === 0) {
      return plaintext;
    }

    try {
      // 1. 生成随机 IV (12 bytes)
      const iv = this.generateRandomSync(this.IV_LENGTH);

      // 2. 创建 AES-256-GCM 加密器
      const cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
      const symKey = this.importDekAsSymKey();

      // 3. GCM 参数
      const gcmParams: cryptoFramework.GcmParamsSpec = {
        iv: { data: iv },
        aad: { data: new Uint8Array(0) },
        authTag: { data: new Uint8Array(this.TAG_LENGTH) },
        algName: 'GcmParamsSpec'
      };

      // 4. 初始化 + 加密
      cipher.initSync(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, gcmParams);
      const encryptData = this.encryptTextBuffer(cipher, plaintext);

      // 5. GCM doFinalSync 输出已经是 ciphertext + authTag。
      const ctWithTag = new Uint8Array(encryptData.data);

      // 6. 格式化: "1:base64(iv):base64(ct+tag)"
      const result = this.ENCRYPTED_PREFIX + this.base64Encode(iv) + ":" + this.base64Encode(ctWithTag);
      return result;
    } catch (err) {
      const errMsg: string = err instanceof Error ? err.message : DataCrypto.errDetail(err);
      hilog.error(DOMAIN, TAG, "[encrypt] 加密失败: " + errMsg);
      throw new Error(t('keyvault_crypto.datacrypto.f60a5f', undefined, '[DataCrypto] encrypt: 加密失败 — ') + errMsg);
    }
  }

  /**
   * 解密密文 → 明文
   * 失败时抛出异常，绝不静默返回密文
   * @param wrapped 密文字符串 (或明文 — 兼容旧数据)
   * @throws {Error} 解密失败
   */
  decrypt(wrapped: string): string {
    if (!wrapped || wrapped.length === 0) {
      return wrapped;
    }

    const kind: CryptoEnvelopeKind = classifyCryptoEnvelope(wrapped);
    // 兼容旧未加密数据: 非密文格式直接返回
    if (kind === 'plaintext') {
      hilog.info(DOMAIN, TAG, '[decrypt] 旧数据格式, 视为明文');
      return wrapped;
    }
    if (kind !== 'legacy_v1') {
      throw new Error(t('keyvault_crypto.datacrypto.806019', undefined, '[DataCrypto] decrypt: 需要字段上下文或密文版本未知'));
    }

    if (!this.ready || !this.dek) {
      throw new Error(t('keyvault_crypto.datacrypto.e123a4', undefined, '[DataCrypto] decrypt: DEK 未就绪，请先解锁'));
    }

    try {
      // 1. 解析格式: "1:base64(iv):base64(ct+tag)"
      const parts = wrapped.substring(2).split(':');
      if (parts.length !== 2) {
        throw new Error(t('keyvault_crypto.datacrypto.c7b568', undefined, '[DataCrypto] decrypt: 密文格式错误 parts=') + parts.length.toString());
      }

      const iv = this.base64Decode(parts[0]);
      let ctWithTag = this.base64Decode(parts[1]);

      if (iv.length !== this.IV_LENGTH) {
        throw new Error(t('keyvault_crypto.datacrypto.3563c1', undefined, '[DataCrypto] decrypt: IV 长度错误 len=') + iv.length.toString() + " exp=" + this.IV_LENGTH.toString());
      }
      if (ctWithTag.length < this.TAG_LENGTH) {
        throw new Error(t('keyvault_crypto.datacrypto.425281', undefined, '[DataCrypto] decrypt: 密文太短 len=') + ctWithTag.length.toString() + " min=" + this.TAG_LENGTH.toString());
      }

      // 2. 解密。先按新格式尝试；失败后再兼容早期错误格式:
      // ciphertext+tag 后又追加 16 字节空 tag。
      let decryptData: cryptoFramework.DataBlob;
      try {
        decryptData = this.decryptGcmPayload(iv, ctWithTag);
      } catch (primaryErr) {
        if (ctWithTag.length >= this.TAG_LENGTH * 2 && this.hasTrailingZeroTag(ctWithTag)) {
          decryptData = this.decryptGcmPayload(iv, ctWithTag.subarray(0, ctWithTag.length - this.TAG_LENGTH));
        } else {
          throw new Error(DataCrypto.errDetail(primaryErr));
        }
      }

      return this.decodeDecryptedText(decryptData.data);
    } catch (err) {
      const errMsg: string = err instanceof Error ? err.message : DataCrypto.errDetail(err);
      hilog.error(DOMAIN, TAG, "[decrypt] 解密失败: " + errMsg);
      throw new Error(t('keyvault_crypto.datacrypto.652b7a', undefined, '[DataCrypto] decrypt: 解密失败 (密钥不匹配或数据损坏) — ') + errMsg);
    }
  }

  /** 检查字符串是否为加密格式 */
  isEncrypted(data: string): boolean {
    return cryptoEnvelopeIsProtected(data);
  }

  /**
   * Encrypt an ordinary sensitive field with account, table, record and field
   * identity authenticated as AAD. Ciphertext copied to another field or
   * account cannot be decrypted successfully.
   */
  encryptScoped(scope: string, table: string, recordId: string,
    fieldName: string, plaintext: string, resetEpoch: number,
    schemaVersion: number = 1,
    keyVersion: number = this.SCOPED_KEY_VERSION,
    aadVersion: number = this.SCOPED_AAD_VERSION): string {
    if (!this.ready || !this.dek) {
      throw new Error(t('keyvault_crypto.datacrypto.2d8118', undefined, '[DataCrypto] encryptScoped: DEK 未就绪，请先解锁'));
    }
    if (plaintext.length === 0) { return plaintext; }
    this.validateFieldContext(
      scope, table, recordId, fieldName, schemaVersion, keyVersion, aadVersion);
    if (!Number.isFinite(resetEpoch) || resetEpoch < 0) {
      throw new Error(t('keyvault_crypto.datacrypto.b64810', undefined, '[DataCrypto] encryptScoped: reset epoch 无效'));
    }
    try {
      const header: ScopedFieldEnvelopeHeader = {
        scope, table, recordId, fieldName, schemaVersion,
        cryptoVersion: this.SCOPED_CRYPTO_VERSION,
        keyVersion,
        aadVersion,
        resetEpoch: Math.floor(resetEpoch)
      };
      const headerJson: string = this.canonicalScopedHeader(header);
      const aad: Uint8Array =
        this.stringToUint8Array(this.scopedFieldAad(header, headerJson));
      const iv: Uint8Array = this.generateRandomSync(this.IV_LENGTH);
      const cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
      const gcmParams: cryptoFramework.GcmParamsSpec = {
        iv: { data: iv },
        aad: { data: aad },
        authTag: { data: new Uint8Array(this.TAG_LENGTH) },
        algName: 'GcmParamsSpec'
      };
      cipher.initSync(
        cryptoFramework.CryptoMode.ENCRYPT_MODE,
        this.importDekAsSymKey(),
        gcmParams
      );
      const encrypted = this.encryptTextBuffer(cipher, plaintext);
      return this.SCOPED_ENVELOPE_VERSION.toString() + ':' +
        this.base64Encode(this.stringToUint8Array(headerJson)) + ':' +
        this.base64Encode(iv) + ':' +
        this.base64Encode(new Uint8Array(encrypted.data));
    } catch (err) {
      throw new Error(t('keyvault_crypto.datacrypto.315a2c', undefined, '[DataCrypto] encryptScoped: 加密失败 — ') +
        DataCrypto.errDetail(err));
    }
  }

  decryptScoped(scope: string, table: string, recordId: string,
    fieldName: string, envelope: string, resetEpoch: number): string {
    if (!this.ready || !this.dek) {
      throw new Error(t('keyvault_crypto.datacrypto.39445f', undefined, '[DataCrypto] decryptScoped: DEK 未就绪，请先解锁'));
    }
    this.validateFieldContext(scope, table, recordId, fieldName, 1, 1, 1);
    try {
      const parts: string[] = envelope.split(':');
      if (parts.length !== 4 ||
        parts[0] !== this.SCOPED_ENVELOPE_VERSION.toString()) {
        throw new Error(t('keyvault_crypto.datacrypto.1a367f', undefined, '字段密文版本或格式错误'));
      }
      const headerJson: string =
        this.uint8ArrayToString(this.base64Decode(parts[1]));
      const header: ScopedFieldEnvelopeHeader =
        this.parseScopedHeader(headerJson);
      if (header.scope !== scope ||
        header.table !== table ||
        header.recordId !== recordId ||
        header.fieldName !== fieldName ||
        header.cryptoVersion !== this.SCOPED_CRYPTO_VERSION ||
        header.resetEpoch !== Math.floor(resetEpoch) ||
        header.keyVersion < 1 ||
        header.aadVersion < 1 ||
        header.schemaVersion < 1) {
        throw new Error(t('keyvault_crypto.datacrypto.6a75da', undefined, '字段密文上下文不匹配'));
      }
      const iv: Uint8Array = this.base64Decode(parts[2]);
      const ctWithTag: Uint8Array = this.base64Decode(parts[3]);
      if (iv.length !== this.IV_LENGTH ||
        ctWithTag.length < this.TAG_LENGTH) {
        throw new Error(t('keyvault_crypto.datacrypto.f49669', undefined, '字段密文长度错误'));
      }
      const aad: Uint8Array =
        this.stringToUint8Array(this.scopedFieldAad(header, headerJson));
      const decrypted = this.decryptGcmPayload(iv, ctWithTag, aad);
      return this.decodeDecryptedText(decrypted.data);
    } catch (err) {
      throw new Error(
        t('keyvault_crypto.datacrypto.bdd62d', undefined, '[DataCrypto] decryptScoped: 解密失败 (上下文不匹配或数据损坏) — ') +
        DataCrypto.errDetail(err));
    }
  }

  decryptScopedOrLegacy(scope: string, table: string, recordId: string,
    fieldName: string, value: string, resetEpoch: number): string {
    const kind: CryptoEnvelopeKind = classifyCryptoEnvelope(value);
    if (kind === 'plaintext') { return value; }
    if (kind === 'legacy_v1') { return this.decrypt(value); }
    if (kind === 'scoped_v3') {
      return this.decryptScoped(
        scope, table, recordId, fieldName, value, resetEpoch);
    }
    throw cryptoCodedError(CRYPTO_REASON_UNKNOWN_ENVELOPE,
      t('keyvault_crypto.datacrypto.c51cd0', undefined, '[DataCrypto] 不支持或损坏的字段密文: ') + kind);
  }

  migrateValueToScopedV3(scope: string, table: string, recordId: string,
    fieldName: string, value: string, resetEpoch: number): string {
    if (value.length === 0) { return value; }
    const kind: CryptoEnvelopeKind = classifyCryptoEnvelope(value);
    if (kind === 'scoped_v3') {
      // Authentication is required even when no rewrite is necessary.
      this.decryptScoped(
        scope, table, recordId, fieldName, value, resetEpoch);
      return value;
    }
    if (kind === 'plaintext') {
      return this.encryptScoped(
        scope, table, recordId, fieldName, value, resetEpoch);
    }
    if (kind === 'legacy_v1') {
      return this.encryptScoped(
        scope, table, recordId, fieldName, this.decrypt(value),
        resetEpoch);
    }
    throw cryptoCodedError(CRYPTO_REASON_UNKNOWN_ENVELOPE,
      t('keyvault_crypto.datacrypto.8fb6a5', undefined, '[DataCrypto] 无法迁移未知或损坏的密文: ') + kind);
  }

  /** New VNC writes use the account/reset-bound v3 envelope. */
  encryptVncFieldV3(scope: string, table: string, recordId: string,
    fieldName: string, plaintext: string, resetEpoch: number,
    schemaVersion: number = 1): string {
    return this.encryptScoped(
      scope, table, recordId, fieldName, plaintext, resetEpoch,
      schemaVersion, this.VNC_KEY_VERSION, this.VNC_AAD_VERSION);
  }

  /** Authenticate and decrypt a VNC v3 envelope in its complete owner context. */
  decryptVncFieldV3(scope: string, table: string, recordId: string,
    fieldName: string, envelope: string, resetEpoch: number): string {
    return this.decryptScoped(
      scope, table, recordId, fieldName, envelope, resetEpoch);
  }

  /**
   * Read-only compatibility path for VNC v2. The fixed legacy scope is never
   * used for a new write; successful reads are rewritten as v3 by CloudStore.
   */
  decryptLegacyVncFieldV2(
    scope: string, table: string, recordId: string,
    fieldName: string, envelope: string
  ): string {
    if (!this.ready || !this.dek) {
      throw new Error(
        t('keyvault_crypto.datacrypto.a86da9', undefined, '[DataCrypto] decryptLegacyVncFieldV2: DEK 未就绪，请先解锁'));
    }
    try {
      const parts: string[] = envelope.split(':');
      if (parts.length !== 4 ||
        parts[0] !== this.LEGACY_VNC_ENVELOPE_VERSION.toString()) {
        throw new Error(t('keyvault_crypto.datacrypto.19439b', undefined, 'VNC 密文版本或格式错误'));
      }
      const headerJson: string = this.uint8ArrayToString(this.base64Decode(parts[1]));
      const header: VncFieldEnvelopeHeader = this.parseVncHeader(headerJson);
      if (header.scope !== scope || header.table !== table || header.recordId !== recordId ||
        header.fieldName !== fieldName ||
        header.cryptoVersion !== this.LEGACY_VNC_CRYPTO_VERSION ||
        header.keyVersion !== this.LEGACY_VNC_KEY_VERSION ||
        header.aadVersion !== this.LEGACY_VNC_AAD_VERSION ||
        header.schemaVersion < 1) {
        throw new Error(t('keyvault_crypto.datacrypto.1ade2f', undefined, 'VNC 密文上下文不匹配'));
      }
      const iv: Uint8Array = this.base64Decode(parts[2]);
      const ctWithTag: Uint8Array = this.base64Decode(parts[3]);
      if (iv.length !== this.IV_LENGTH || ctWithTag.length < this.TAG_LENGTH) {
        throw new Error(t('keyvault_crypto.datacrypto.d47da6', undefined, 'VNC 密文长度错误'));
      }
      const aad: Uint8Array =
        this.stringToUint8Array(this.vncFieldAad(header, headerJson));
      const decrypted = this.decryptGcmPayload(iv, ctWithTag, aad);
      return this.decodeDecryptedText(decrypted.data);
    } catch (err) {
      throw new Error(
        t('keyvault_crypto.datacrypto.6fe369', undefined, '[DataCrypto] decryptLegacyVncFieldV2: 解密失败 ') +
        t('keyvault_crypto.datacrypto.6a182f', undefined, '(上下文不匹配或数据损坏) — ') + DataCrypto.errDetail(err));
    }
  }

  /** 清除内存 DEK (切后台时调用) — 保留云端盐值+验证器, 回前台后可解锁恢复 */
  lock(): boolean {
    const operationLease: AccountSessionLease | null =
      this.scopeLease === null
        ? null : cloneAccountSessionLease(this.scopeLease);
    this.cryptoGeneration++;
    const changed: boolean = this.ready || this.dek !== null;
    if (this.dek) {
      this.dek.fill(0); // 覆写内存
    }
    this.replaceDek(null);
    this.ready = false;
    try {
      const cryptoStore = this.cloudStore as CryptoCloudStore;
      if (cryptoStore) { cryptoStore.markCryptoLocked(operationLease); }
    } catch (_e) {
      // The in-memory DEK is already gone. Persistence failure remains
      // fail-closed and will reconcile as locked on the next store open.
    }
    if (changed) { this.notifyStateChange(); }
    hilog.info(DOMAIN, TAG, 'DEK 已清除 (lock)');
    return changed;
  }

  private invalidateCryptoOperations(): void {
    this.lock();
    this.cryptoGeneration++;
  }

  private beginCryptoOperation(): number {
    this.pendingCryptoTasks++;
    return this.cryptoGeneration;
  }

  private endCryptoOperation(): void {
    this.pendingCryptoTasks = Math.max(0, this.pendingCryptoTasks - 1);
  }

  private cryptoOperationIsCurrent(generation: number,
    lease: AccountSessionLease | null): boolean {
    return generation === this.cryptoGeneration &&
      accountSessionLeaseEquals(this.scopeLease, lease);
  }

  /** 清除所有加密状态 (用户主动关闭加密时调用) — 清除盐值+验证器, 数据恢复明文存储 */
  resetSetup(): void {
    this.lock();
    this.unlockBudget.clear();
    // RDB 状态必须由 CloudStore 的原子关闭/重置事务处理。
    hilog.info(DOMAIN, TAG, '加密内存状态已清除 (resetSetup)');
  }

  /**
   * 关闭加密 (需验证密码)
   * 验证密码并保留 DEK 在内存中, 供调用方执行批量解密。
   * @returns true=验证成功 DEK已就绪, false=密码错误
   */
  async disableEncryption(password: string): Promise<boolean> {
    return await this.unlock(password);
  }

  /**
   * Atomically migrates every account-owned sensitive field to scoped v3. With
   * nothing to migrate cloud sync is left alone; otherwise queued sync work
   * finishes first instead of being refused.
   */
  async autoMigrate(cloud: CryptoCloudStore): Promise<number> {
    if (!this.ready || !this.dek) {
      hilog.warn(DOMAIN, TAG, 'DEK 未就绪, 跳过迁移');
      return 0;
    }
    const startedAt: number = Date.now();
    const operationGeneration: number = this.beginCryptoOperation();
    const operationLease: AccountSessionLease | null =
      this.scopeLease === null
        ? null : cloneAccountSessionLease(this.scopeLease);
    let exclusiveLifecycleAcquired: boolean = false;
    try {
      if (!cloud.cryptoMigrationPending(operationLease)) { return 0; }
      if (!(await cloud.waitForCloudSyncIdle(
        operationLease, CRYPTO_MIGRATION_IDLE_WAIT_MS))) {
        throw cryptoCodedError(CRYPTO_REASON_SYNC_NOT_QUIET, t('keyvault_crypto.datacrypto.a6a9ab', undefined, '[DataCrypto] 无法等待云同步进入安全静默状态'));
      }
      exclusiveLifecycleAcquired =
        await cloud.beginExclusiveCryptoLifecycle(operationLease);
      if (!exclusiveLifecycleAcquired ||
        !this.cryptoOperationIsCurrent(
          operationGeneration, operationLease)) {
        throw cryptoCodedError(CRYPTO_REASON_SYNC_NOT_QUIET, t('keyvault_crypto.datacrypto.a6a9ab', undefined, '[DataCrypto] 无法等待云同步进入安全静默状态'));
      }
      const count: number =
        cloud.migrateAllDataToScopedV3(this, operationLease);
      if (count < 0) {
        throw cryptoCodedError(CRYPTO_REASON_TRANSACTION_ROLLED_BACK, t('keyvault_crypto.datacrypto.a6f1bb', undefined, '[DataCrypto] 原子加密迁移失败，全部改动已回滚'));
      }
      hilog.info(DOMAIN, TAG,
        '原子加密迁移完成: ' + count.toString() + ' 条记录已升级');
      recordCryptoOperation('crypto_migrate', 'succeeded',
        cloud.lastCryptoMigrationSkippedRecords() > 0 ? CRYPTO_REASON_RECORDS_SKIPPED : 0,
        Date.now() - startedAt, count);
      return count;
    } catch (err) {
      const detail: string = DataCrypto.errDetail(err);
      recordCryptoOperation('crypto_migrate', 'failed',
        cryptoFailureReasonFromError(err as Object), Date.now() - startedAt);
      throw new Error(detail);
    } finally {
      if (exclusiveLifecycleAcquired &&
        !cloud.endExclusiveCryptoLifecycle(operationLease)) {
        hilog.error(DOMAIN, TAG,
          '[autoMigrate] 数据已安全落库，但同步门闩恢复失败并保持关闭');
      }
      this.endCryptoOperation();
    }
  }

  // ============================================================
  // 内部方法
  // ============================================================

  private notifyStateChange(): void {
    const listeners: Array<DataCryptoStateListener> = this.stateListeners.slice();
    const ready: boolean = this.isReady();
    const configured: boolean = this.isSetupComplete();
    for (let i = 0; i < listeners.length; i++) {
      try { listeners[i](ready, configured); } catch (_e) { /* listeners must not affect cryptography */ }
    }
  }

  /** 获取 cloudPref 值 (通过 SQL) */
  private getCloudPref(key: string): string {
    try {
      const cryptoStore = this.cloudStore as CryptoCloudStore;
      return cryptoStore
        ? cryptoStore.readCryptoParam(key, this.scopeLease)
        : '';
    } catch (_e) { return ''; }
  }

  /** 从 cloudPrefs 读取密码学参数 */
  getCryptoParams(): Record<string, string> | null {
    const salt = this.getCloudPref('crypto_salt');
    const verifier = this.getCloudPref('crypto_verifier');
    if (salt && verifier) {
      const result: Record<string, string> = {};
      result['salt'] = salt;
      result['verifier'] = verifier;
      result['kdfVersion'] = this.getCloudPref('crypto_kdf_version');
      result['kdfIterations'] =
        this.getCloudPref('crypto_kdf_iterations');
      result['keyVersion'] = this.getCloudPref('crypto_key_version');
      result['verifierVersion'] =
        this.getCloudPref('crypto_verifier_version');
      return result;
    }
    return null;
  }

  /** PBKDF2 派生 AES-256 密钥 */
  private async deriveKey(password: string, salt: Uint8Array,
    iterations: number = this.PBKDF2_ITERATIONS): Promise<Uint8Array> {
    if (this.kdfInFlight) {
      throw new Error(t('keyvault_crypto.cryptounlockpolicy.e98654', undefined, '身份验证超时或系统繁忙，请重试'));
    }
    this.kdfInFlight = true;
    try {
      const spec: cryptoFramework.PBKDF2Spec = {
        algName: 'PBKDF2',
        password: password,
        salt: salt,
        iterations,
        keySize: this.KEY_SIZE
      };
      const kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
      const secret = await kdf.generateSecret(spec);
      try { return new Uint8Array(secret.data); } finally { secret.data.fill(0); }
    } catch (err) {
      hilog.error(DOMAIN, TAG, "[deriveKey] PBKDF2失败: " + DataCrypto.errDetail(err));
      throw new Error(t('keyvault_crypto.datacrypto.58c4a0', undefined, 'PBKDF2 密钥派生失败, 设备可能不支持此加密算法'));
    } finally {
      this.kdfInFlight = false;
    }
  }

  /** HMAC-SHA256 计算验证器 */
  private verifierContext(verifierVersion: number, keyVersion: number): string {
    return this.verifierContextForScope(
      verifierVersion,
      keyVersion,
      this.scopeLease !== null ? this.scopeLease.ownerScopeId : ''
    );
  }

  private verifierContextForScope(
    verifierVersion: number,
    keyVersion: number,
    ownerScopeId: string
  ): string {
    if (verifierVersion <= 1) { return this.VERIFY_CONTEXT; }
    const scope: string = ownerScopeId.trim();
    if (scope === '') {
      throw cryptoCodedError(CRYPTO_REASON_SCOPE_CHANGED,
        t('keyvault_crypto.datacrypto.3e9e3f', undefined, '[DataCrypto] 验证器缺少账户作用域'));
    }
    return 'remotedesktop-verify-v2|' +
      scope +
      '|key=' + keyVersion.toString();
  }

  private async computeVerifier(dek: Uint8Array,
    context: string = this.VERIFY_CONTEXT): Promise<Uint8Array> {
    try {
      // 官方文档: createMac 参数是摘要算法名 ('SHA256'), 非复合名 ('HMAC|SHA256')
      const mac = cryptoFramework.createMac('SHA256');
      // createSymKeyGenerator('HMAC|SHA256') 强制要求 key 长度 = 32 字节, 匹配 DEK
      const hmacKeyGenerator = cryptoFramework.createSymKeyGenerator('HMAC|SHA256');
      const hmacKey = hmacKeyGenerator.convertKeySync({ data: dek });
      mac.initSync(hmacKey);
      const contextData = this.stringToUint8Array(context);
      mac.updateSync({ data: contextData });
      const result = mac.doFinalSync();
      return new Uint8Array(result.data);
    } catch (err) {
      hilog.error(DOMAIN, TAG, "[computeVerifier] HMAC失败: " + DataCrypto.errDetail(err));
      throw new Error(t('keyvault_crypto.datacrypto.51ff6e', undefined, 'HMAC 验证器计算失败, 设备可能不支持此加密算法'));
    }
  }

  private replaceDek(key: Uint8Array | null): void {
    if (this.dek === key) { return; }
    const imported: cryptoFramework.SymKey | null = this.importedDek;
    this.dek = key;
    this.importedDek = null;
    this.clearImportedDek(imported);
  }

  private clearImportedDek(imported: cryptoFramework.SymKey | null): void {
    if (imported === null) { return; }
    try { imported.clearMem(); } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'Platform could not clear an imported DEK');
    }
  }

  private importDekAsSymKey(): cryptoFramework.SymKey {
    if (this.importedDek === null) {
      const key: Uint8Array | null = this.dek;
      if (key === null) { throw new Error('DEK unavailable'); }
      const generator: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
      this.importedDek = generator.convertKeySync({ data: key });
    }
    return this.importedDek;
  }

  private decryptGcmPayload(iv: Uint8Array, ctWithTag: Uint8Array,
    aad: Uint8Array = new Uint8Array(0)): cryptoFramework.DataBlob {
    if (ctWithTag.length < this.TAG_LENGTH) {
      throw new Error(t('keyvault_crypto.datacrypto.425281', undefined, '[DataCrypto] decrypt: 密文太短 len=') + ctWithTag.length.toString() + " min=" + this.TAG_LENGTH.toString());
    }
    const ctLen = ctWithTag.length - this.TAG_LENGTH;
    const ct = new Uint8Array(ctLen);
    ct.set(ctWithTag.subarray(0, ctLen));
    const tag = new Uint8Array(this.TAG_LENGTH);
    tag.set(ctWithTag.subarray(ctLen));

    const cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
    const symKey = this.importDekAsSymKey();
    const gcmParams: cryptoFramework.GcmParamsSpec = {
      iv: { data: iv },
      aad: { data: aad },
      authTag: { data: tag },
      algName: 'GcmParamsSpec'
    };
    cipher.initSync(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, gcmParams);
    return cipher.doFinalSync({ data: ct });
  }

  private canonicalVncHeader(header: VncFieldEnvelopeHeader): string {
    return '{"aadVersion":' + header.aadVersion.toString() +
      ',"cryptoVersion":' + header.cryptoVersion.toString() +
      ',"fieldName":' + JSON.stringify(header.fieldName) +
      ',"keyVersion":' + header.keyVersion.toString() +
      ',"recordId":' + JSON.stringify(header.recordId) +
      ',"schemaVersion":' + header.schemaVersion.toString() +
      ',"scope":' + JSON.stringify(header.scope) +
      ',"table":' + JSON.stringify(header.table) + '}';
  }

  private parseVncHeader(value: string): VncFieldEnvelopeHeader {
    const parsed: Object = JSON.parse(value) as Object;
    const source: Record<string, Object> = parsed as Record<string, Object>;
    const scope: string = source['scope'] as string;
    const table: string = source['table'] as string;
    const recordId: string = source['recordId'] as string;
    const fieldName: string = source['fieldName'] as string;
    const schemaVersion: number = source['schemaVersion'] as number;
    const cryptoVersion: number = source['cryptoVersion'] as number;
    const keyVersion: number = source['keyVersion'] as number;
    const aadVersion: number = source['aadVersion'] as number;
    if (typeof scope !== 'string' || typeof table !== 'string' || typeof recordId !== 'string' ||
      typeof fieldName !== 'string' || typeof schemaVersion !== 'number' ||
      typeof cryptoVersion !== 'number' || typeof keyVersion !== 'number' || typeof aadVersion !== 'number') {
      throw new Error(t('keyvault_crypto.datacrypto.bdca1a', undefined, 'VNC 密文头字段错误'));
    }
    const header: VncFieldEnvelopeHeader = {
      scope, table, recordId, fieldName, schemaVersion, cryptoVersion, keyVersion, aadVersion
    };
    if (this.canonicalVncHeader(header) !== value) {
      throw new Error(t('keyvault_crypto.datacrypto.139fbc', undefined, 'VNC 密文头不是 canonical JSON'));
    }
    return header;
  }

  private canonicalScopedHeader(
    header: ScopedFieldEnvelopeHeader
  ): string {
    return '{"aadVersion":' + header.aadVersion.toString() +
      ',"cryptoVersion":' + header.cryptoVersion.toString() +
      ',"fieldName":' + JSON.stringify(header.fieldName) +
      ',"keyVersion":' + header.keyVersion.toString() +
      ',"recordId":' + JSON.stringify(header.recordId) +
      ',"resetEpoch":' + header.resetEpoch.toString() +
      ',"schemaVersion":' + header.schemaVersion.toString() +
      ',"scope":' + JSON.stringify(header.scope) +
      ',"table":' + JSON.stringify(header.table) + '}';
  }

  private parseScopedHeader(value: string): ScopedFieldEnvelopeHeader {
    const parsed: Object = JSON.parse(value) as Object;
    const source: Record<string, Object> =
      parsed as Record<string, Object>;
    const header: ScopedFieldEnvelopeHeader = {
      scope: source['scope'] as string,
      table: source['table'] as string,
      recordId: source['recordId'] as string,
      fieldName: source['fieldName'] as string,
      schemaVersion: source['schemaVersion'] as number,
      cryptoVersion: source['cryptoVersion'] as number,
      keyVersion: source['keyVersion'] as number,
      aadVersion: source['aadVersion'] as number,
      resetEpoch: source['resetEpoch'] as number
    };
    if (typeof header.scope !== 'string' ||
      typeof header.table !== 'string' ||
      typeof header.recordId !== 'string' ||
      typeof header.fieldName !== 'string' ||
      typeof header.schemaVersion !== 'number' ||
      typeof header.cryptoVersion !== 'number' ||
      typeof header.keyVersion !== 'number' ||
      typeof header.aadVersion !== 'number' ||
      typeof header.resetEpoch !== 'number' ||
      !Number.isFinite(header.resetEpoch) ||
      header.resetEpoch < 0 ||
      Math.floor(header.resetEpoch) !== header.resetEpoch ||
      this.canonicalScopedHeader(header) !== value) {
      throw new Error(t('keyvault_crypto.datacrypto.a8c470', undefined, '字段密文头错误或不是 canonical JSON'));
    }
    return header;
  }

  private validateFieldContext(scope: string, table: string, recordId: string,
    fieldName: string, schemaVersion: number, keyVersion: number,
    aadVersion: number): void {
    if (scope.trim() === '' ||
      table.trim() === '' ||
      recordId.trim() === '' ||
      fieldName.trim() === '') {
      throw new Error(t('keyvault_crypto.datacrypto.0be3e9', undefined, '[DataCrypto] 字段加密上下文不能为空'));
    }
    if (schemaVersion < 1 || keyVersion < 1 || aadVersion < 1) {
      throw new Error(t('keyvault_crypto.datacrypto.796470', undefined, '[DataCrypto] 字段加密版本无效'));
    }
  }

  private vncFieldAad(
    header: VncFieldEnvelopeHeader, headerJson: string
  ): string {
    return header.scope + '|' + header.table + '|' + header.recordId + '|' + header.fieldName + '|' +
      header.schemaVersion.toString() + '|' + headerJson;
  }

  private scopedFieldAad(
    header: ScopedFieldEnvelopeHeader, headerJson: string
  ): string {
    return 'RemoteDeskHarmonyOS|crypto-field-v3|' +
      header.scope + '|' + header.table + '|' +
      header.recordId + '|' + header.fieldName + '|' +
      header.schemaVersion.toString() + '|' +
      header.resetEpoch.toString() + '|' + headerJson;
  }

  /**
   * 生成密码学安全随机字节
   *
   * 部分设备固件 cryptoFramework.createRandom() 可能返回 401 (硬件RNG不可用),
   * 重试2次后仍失败则抛出明确错误 (不做 Math.random 不安全回退)。
   */
  private generateRandomSync(length: number): Uint8Array {
    let lastErr: string = '';
    for (let retry = 0; retry < 2; retry++) {
      try {
        const rand = cryptoFramework.createRandom();
        const blob = rand.generateRandomSync(length);
        if (blob && blob.data) {
          return new Uint8Array(blob.data);
        }
        lastErr = t('keyvault_crypto.datacrypto.da2dec', undefined, 'generateRandomSync 返回空数据');
      } catch (err) {
        lastErr = DataCrypto.errDetail(err);
        hilog.warn(DOMAIN, TAG,
          "[generateRandom] 硬件RNG不可用 (retry=" + retry.toString() + "): " + lastErr);
      }
    }
    throw new Error(t('keyvault_crypto.datacrypto.855481', undefined, '硬件随机数生成器不可用 (') + lastErr + t('keyvault_crypto.datacrypto.f1585b', undefined, '), 请确认设备支持加密功能'));
  }

  /** 常量时间字节比较 (防时序攻击) */
  private constantTimeEqual(a: Uint8Array, b: Uint8Array): boolean {
    if (a.length !== b.length) {
      return false;
    }
    let result = 0;
    for (let i = 0; i < a.length; i++) {
      result |= (a[i] ^ b[i]);
    }
    return result === 0;
  }

  private hasTrailingZeroTag(data: Uint8Array): boolean {
    for (let i = data.length - this.TAG_LENGTH; i < data.length; i++) {
      if (data[i] !== 0) { return false; }
    }
    return true;
  }

  // ============================================================
  // 编码辅助
  // ============================================================

  private static base64(): util.Base64Helper {
    if (DataCrypto.base64Helper === null) { DataCrypto.base64Helper = new util.Base64Helper(); }
    return DataCrypto.base64Helper;
  }

  /** Base64 编码 */
  private base64Encode(data: Uint8Array): string {
    return DataCrypto.base64().encodeToStringSync(data);
  }

  /** Base64 解码 */
  private base64Decode(encoded: string): Uint8Array {
    return DataCrypto.base64().decodeSync(encoded);
  }

  /** 字符串 → Uint8Array (UTF-8) */
  private stringToUint8Array(str: string): Uint8Array {
    if (DataCrypto.textEncoder === null) { DataCrypto.textEncoder = new util.TextEncoder(); }
    return DataCrypto.textEncoder.encodeInto(str);
  }

  private encryptTextBuffer(cipher: cryptoFramework.Cipher, plaintext: string): cryptoFramework.DataBlob {
    const data: Uint8Array = this.stringToUint8Array(plaintext);
    try { return cipher.doFinalSync({ data }); } finally { data.fill(0); }
  }

  private decodeDecryptedText(data: Uint8Array): string {
    try { return this.uint8ArrayToString(data); } finally { data.fill(0); }
  }

  /** Decode through a view of the caller's bytes, avoiding an extra plaintext copy. */
  private uint8ArrayToString(data: Uint8Array): string {
    return buffer.from(data.buffer, data.byteOffset, data.byteLength).toString('utf-8');
  }

  /**
   * 提取错误详情 (ArkTS Error/BusinessError 属性不可枚举, JSON.stringify 返回 {})
   * @returns "code=N message" 或 "message" 或 "未知错误"
   */
  static errDetail(err: Object): string {
    const e = err as Record<string, Object>;
    const code = e['code'];
    const msg = (e['message'] as string) || '';
    let detail = msg.length > 0 ? msg : t('keyvault_crypto.datacrypto.5f76ed', undefined, '未知错误');
    if (code !== undefined && code !== null) {
      detail = 'code=' + code.toString() + ' ' + detail;
    }
    return detail;
  }
}
