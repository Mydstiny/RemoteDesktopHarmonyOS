import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { safeError } from '../utils/SafeLogger';
import { AccountSessionLease, accountSessionLeaseEquals, cloneAccountSessionLease } from './AccountScopePolicy';
import { backupResetEpochFromRows } from './BackupCryptoContractPolicy';
import { remoteCryptoLifecycleMutationAllowed } from './CloudLifecycleSafetyPolicy';
import { CloudMetadataReadResult } from './CloudMetadataSafetyPolicy';
import {
  cryptoContractParamsFromRows,
  CryptoPasswordRotation,
  cryptoPasswordRotationRows,
  cryptoPasswordRotationValid
} from './CryptoContractPolicy';
import { rdbInsertSucceeded } from './CloudStoreMutationPolicy';
import {
  CRYPTO_GATE_ACQUIRED,
  CRYPTO_GATE_ALREADY_EXCLUSIVE,
  CRYPTO_GATE_CLOSED,
  CRYPTO_GATE_ENVIRONMENT_BLOCKED,
  CRYPTO_GATE_LEASE_STALE,
  CRYPTO_GATE_QUIESCE_FAILED,
  CRYPTO_GATE_REOPEN_FAILED,
  CRYPTO_OPERATION_CONFIGURE,
  CRYPTO_OPERATION_MIGRATE,
  CRYPTO_OPERATION_DISABLE,
  CRYPTO_OPERATION_RESET,
  CRYPTO_REASON_LIFECYCLE,
  CRYPTO_REASON_SYNC_NOT_QUIET,
  CRYPTO_REASON_UNDECRYPTABLE_RECORDS,
  CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT,
  CRYPTO_USER_OPERATION_QUIESCE_MS,
  cryptoFailureReason,
  recordCryptoGate,
  recordCryptoLifecycle,
  recordCryptoOperation
} from './CryptoDiagnosticEvents';
import {
  CryptoCommittedState,
  CryptoLifecycleDurableState,
  CryptoLifecyclePhase,
  cryptoLifecycleCanConfigure,
  cryptoLifecycleCanDisable,
  cryptoLifecycleCanMigrate,
  cryptoLifecycleCanReset,
  cryptoLifecycleMemoryStateChanged,
  cryptoLifecycleOperationCommitted,
  cryptoLifecycleOperationFailed,
  cryptoLifecycleOperationRolledBack,
  cryptoLifecycleOperationStarted,
  cryptoLifecycleSensitiveWriteAllowed,
  cryptoLifecycleVerifiedUnlock,
  newCryptoLifecycleDurableState,
  recoverCryptoLifecycleDurableState
} from './CryptoLifecyclePolicy';
import { DataCrypto } from './DataCrypto';
import {
  sameSshStoreCryptoOrigin, SshStoreCryptoOrigin, SshStoreCryptoReceipt,
  sshStoreCryptoReceiptKey, sshStoreCryptoReceiptPhase
} from './ssh/SshStoreCryptoReceipt';
import { SshStoreContractPublication } from './ssh/SshStoreCryptoSharedGate';

export const VNC_RESET_EPOCH_KEY: string = 'vnc_reset_epoch';
/** transactionId label of a master password change; a durable 'migrating' state with it was interrupted. */
export const CRYPTO_PASSWORD_CHANGE_LABEL: string = 'rekey';
const CRYPTO_LIFECYCLE_DURABLE_STATE_KEY: string = 'crypto_lifecycle_durable_state_v1';
type RunningCryptoPhase = 'configuring' | 'migrating' | 'disabling' | 'reset_pending';

export interface CryptoCloudSelectionSnapshot {
  ordinary: string[];
  vnc: string[];
}

export interface CryptoDisableRowsResult {
  count: number;
  undecryptableRecords: number;
}

interface CryptoLocalTransitionIo {
  prepareSshDisableTransition: (lease: AccountSessionLease | null, stageId: string) => SshStoreCryptoReceipt | null;
  commitSshDisableTransition: (receipt: SshStoreCryptoReceipt) => boolean;
  readSshTransition: (lease: AccountSessionLease) => SshStoreCryptoReceipt | null | undefined;
  readSharedSshGate: (lease: AccountSessionLease) => SshStoreCryptoOrigin | null | undefined;
  prepareSshResetPublication: (lease: AccountSessionLease) => SshStoreContractPublication | null;
  refreshSshRecoveryFence: (lease: AccountSessionLease | null) => void;
  pauseCloudSelection: (reset: boolean) => CryptoCloudSelectionSnapshot | null;
  restoreCloudSelection: (snapshot: CryptoCloudSelectionSnapshot) => void;
  decryptRowsForDisable: (crypto: DataCrypto, lease: AccountSessionLease | null) => CryptoDisableRowsResult;
  readVncResetEpoch: () => number;
  clearResetSensitiveRows: (currentEpoch: number, nextEpoch: number) => void;
  clearCryptoSecrets: () => void;
  clearCryptoContractHold: () => boolean;
  clearCryptoContractConflict: () => void;
  notifyResetCommitted: () => void;
  pushCommittedTables: (reset: boolean) => void;
}

export interface PreparedCryptoContractReseal {
  resealedCount: number;
  applyInTransaction: () => void;
}

interface CryptoContractIo {
  withheldRows: () => Array<Record<string, string>>;
  externalWriteAllowed: (lease: AccountSessionLease | null) => boolean;
  prepareSshRekeyTransition: (lease: AccountSessionLease | null, stageId: string) => SshStoreCryptoReceipt | null;
  commitSshRekeyTransition: (receipt: SshStoreCryptoReceipt, verifier: string) => boolean;
  writeIncomingParams: (rows: Array<Record<string, string>>, targetResetEpoch: number) => void;
  clearDiscardedLocalSecrets: () => void;
  bumpNonSecretVncEpoch: (localEpoch: number, targetEpoch: number) => void;
  keepLocalJournalTables: () => string[];
  recordAdoptionPending: () => boolean;
  prepareReseal: (crypto: DataCrypto, newKey: Uint8Array, localEpoch: number, targetEpoch: number,
    clearUndecryptable: boolean) => PreparedCryptoContractReseal;
  resyncAfterKeepLocal: () => void;
}

export interface CryptoLifecycleIo {
  store: () => relationalStore.RdbStore | null;
  currentLease: () => AccountSessionLease | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
  currentOwnerScopeId: () => string;
  readCryptoParamState: (key: string) => CloudMetadataReadResult;
  cryptoParamBucket: (key: string, value: string) => relationalStore.ValuesBucket;
  readLocalMetadataStrict: (key: string) => string;
  writeLocalMetadata: (key: string, value: string) => boolean;

  localMutationAllowed: () => boolean;
  localMutationEnvironmentAllowed: () => boolean;
  mutationGateOpen: () => boolean;
  openLocalMutationGate: () => void;
  scopeQuiesceRequests: () => number;
  quiesceScopeGate: (timeoutMs: number) => Promise<boolean>;
  hasIndeterminateCloudSync: () => boolean;
  reopenCoordinatorGate: (lease: AccountSessionLease) => boolean;
  requeuePendingMutations: () => void;

  sshConfigurationReady: (lease: AccountSessionLease) => boolean;
  prepareSshConfigurationPublication: (lease: AccountSessionLease, verifier: string) =>
    SshStoreContractPublication | null;
  saveSshContractPublication: (lease: AccountSessionLease, publication: SshStoreContractPublication | null) =>
    boolean;
  migrateSensitiveRows: (crypto: DataCrypto, changedTables: string[]) => number;
  recordTableMutation: (table: string, action: string) => boolean;
  commitTrackedTransaction: () => void;
  rollbackTrackedTransaction: () => void;
  clearUnreadableSecretFields: () => void;
  pushTable: (table: string) => void;
  localTransition: CryptoLocalTransitionIo;
  contract: CryptoContractIo;
}

/** Owns the runtime crypto phase and its durable transitions for the active account store. */
export class CryptoLifecycleExecutor {
  private readonly io: CryptoLifecycleIo;
  private cryptoLifecycleState: CryptoLifecycleDurableState | null = null;
  private lastKnownCryptoStatus: string = '';
  private lastCryptoTransitionFailure: number = 0;
  // An unknown rollback outcome must not restore the prior phase.
  private cryptoOperationPriorPhase: CryptoLifecyclePhase | '' = '';
  private exclusiveCryptoLease: AccountSessionLease | null = null;
  private exclusiveCryptoReady: boolean = false;
  private exclusiveCryptoScopeQuiesceRequests: number = 0;
  private cryptoGateReopenOwed: boolean = false;
  // A master password change was running when the process died: its transaction never committed.
  private interruptedPasswordChange: boolean = false;

  constructor(io: CryptoLifecycleIo) {
    this.io = io;
  }

  phase(): CryptoLifecyclePhase | '' {
    return this.cryptoLifecycleState?.phase ?? '';
  }

  hasExclusiveOperation(): boolean {
    return this.exclusiveCryptoLease !== null;
  }

  clearExclusiveOperation(): void {
    this.exclusiveCryptoLease = null;
    this.exclusiveCryptoReady = false;
  }

  discardRuntimeState(): void {
    this.cryptoLifecycleState = null;
  }

  rememberStatus(status: string): void {
    this.lastKnownCryptoStatus = status;
  }

  private canMigrate(): boolean {
    return this.cryptoLifecycleState !== null && cryptoLifecycleCanMigrate(this.cryptoLifecycleState);
  }

  lastFailureReason(): number {
    return this.lastCryptoTransitionFailure;
  }

  private canDisable(): boolean {
    return this.cryptoLifecycleState !== null && cryptoLifecycleCanDisable(this.cryptoLifecycleState);
  }

  private canReset(): boolean {
    return this.cryptoLifecycleState !== null && cryptoLifecycleCanReset(this.cryptoLifecycleState);
  }

  sensitiveWriteAllowed(crypto: DataCrypto): boolean {
    return this.cryptoLifecycleState !== null &&
      cryptoLifecycleSensitiveWriteAllowed(this.cryptoLifecycleState, crypto.isSetupComplete(), crypto.isReady());
  }

  recoverAtStartup(lease: AccountSessionLease, forwardCompatibleSchemaLocalOnly: boolean): void {
    try {
      this.cryptoLifecycleState = this.recoverCryptoLifecycleState(lease);
    } catch (cryptoRecoveryError) {
      this.cryptoLifecycleState = newCryptoLifecycleDurableState(lease, this.committedCryptoState());
      this.cryptoLifecycleState.lastFailure =
        'crypto_lifecycle_metadata_rebuilt:' + DataCrypto.errDetail(cryptoRecoveryError);
      hilog.warn(0x0001, 'CloudSync', '加密生命周期元数据已按已提交密码参数重建');
    }
    if (!forwardCompatibleSchemaLocalOnly && !this.persistCryptoLifecycleState(this.cryptoLifecycleState)) {
      // The committed params still protect sensitive writes when advisory metadata cannot be saved.
      hilog.warn(0x0001, 'CloudSync', '加密生命周期状态暂未落盘；使用已提交密码参数继续本地访问');
    }
    recordCryptoLifecycle('succeeded', this.cryptoLifecycleState.phase);
  }

  committedCryptoState(): CryptoCommittedState {
    const statusRead: CloudMetadataReadResult =
      this.io.readCryptoParamState('crypto_status');
    const saltRead: CloudMetadataReadResult =
      this.io.readCryptoParamState('crypto_salt');
    const verifierRead: CloudMetadataReadResult =
      this.io.readCryptoParamState('crypto_verifier');
    if (statusRead.state === 'error' || saltRead.state === 'error' || verifierRead.state === 'error') {
      return {
        status: 'read_error',
        configured: false,
        kdfVersion: 0,
        kdfIterations: 0,
        keyVersion: 0,
        verifierVersion: 0,
        envelopeVersion: 0
      };
    }
    const status: string = statusRead.value;
    const salt: string = saltRead.value;
    const verifier: string = verifierRead.value;
    const configured: boolean = salt !== '' && verifier !== '';
    const readVersion = (key: string): number => {
      const read: CloudMetadataReadResult = this.io.readCryptoParamState(key);
      const value: number = Number(read.state === 'present' ? read.value : '');
      return Number.isFinite(value) && value >= 0
        ? Math.floor(value) : 0;
    };
    return {
      status: status === '' && configured ? 'active' : status,
      configured,
      kdfVersion: readVersion('crypto_kdf_version'),
      kdfIterations: readVersion('crypto_kdf_iterations'),
      keyVersion: readVersion('crypto_key_version'),
      verifierVersion: readVersion('crypto_verifier_version'),
      envelopeVersion: readVersion('crypto_envelope_version')
    };
  }

  private recoverCryptoLifecycleState(
    lease: AccountSessionLease
  ): CryptoLifecycleDurableState {
    const committed: CryptoCommittedState = this.committedCryptoState();
    const raw: string =
      this.io.readLocalMetadataStrict(CRYPTO_LIFECYCLE_DURABLE_STATE_KEY);
    let candidate: CryptoLifecycleDurableState | null = null;
    if (raw !== '') {
      try {
        candidate = JSON.parse(raw) as CryptoLifecycleDurableState;
        // The committed state is written inside the change's transaction, so a change still marked
        // as running never committed: the old parameters and ciphertext are what is on disk.
        this.interruptedPasswordChange = candidate !== null && candidate.phase === 'migrating' &&
          typeof candidate.transactionId === 'string' &&
          candidate.transactionId.startsWith(CRYPTO_PASSWORD_CHANGE_LABEL + '|');
      } catch (err) {
        // The committed cryptoparams rows are the authoritative crypto state.
        // Lifecycle JSON is only a restart hint; reconstruct it instead of
        // permanently blocking every later local save because an older build
        // wrote metadata this build cannot parse.
        const reconstructed: CryptoLifecycleDurableState =
          newCryptoLifecycleDurableState(lease, committed);
        reconstructed.lastFailure =
          'crypto_lifecycle_json_corrupted:' + safeError(err);
        return reconstructed;
      }
    }
    return recoverCryptoLifecycleDurableState(
      candidate, lease, committed);
  }

  /** Stage the durable phase inside the caller's active transaction. */
  persistCryptoLifecycleState(
    state: CryptoLifecycleDurableState
  ): boolean {
    const lease: AccountSessionLease | null = this.io.currentLease();
    if (!this.io.store() || lease === null ||
      state.ownerScopeId !== lease.ownerScopeId ||
      state.storeIdentity !== lease.storeIdentity ||
      state.generation !== lease.generation) {
      return false;
    }
    return this.io.writeLocalMetadata(
      CRYPTO_LIFECYCLE_DURABLE_STATE_KEY,
      JSON.stringify(state));
  }

  /** Publish the in-memory phase only after the database commit. */
  private confirmCommittedPhase(state: CryptoLifecycleDurableState): void {
    this.cryptoLifecycleState = state;
  }

  private startOperation(phase: RunningCryptoPhase, label: string): CryptoLifecycleDurableState | null {
    if (this.cryptoLifecycleState === null) { return null; }
    this.cryptoOperationPriorPhase = this.cryptoLifecycleState.phase;
    const transactionId: string = label + '|' + this.io.currentOwnerScopeId() + '|' +
      (this.cryptoLifecycleState.revision + 1).toString() + '|' + Date.now().toString();
    const next: CryptoLifecycleDurableState =
      cryptoLifecycleOperationStarted(this.cryptoLifecycleState, phase, transactionId);
    if (!this.persistCryptoLifecycleState(next)) { return null; }
    this.cryptoLifecycleState = next;
    return next;
  }

  private cryptoLeaseIsCurrent(
    lease: AccountSessionLease | null
  ): boolean {
    return lease !== null && this.io.isLeaseCurrent(lease);
  }

  cryptoLifecycleMutationAllowed(
    lease: AccountSessionLease | null
  ): boolean {
    return this.exclusiveCryptoReady &&
      accountSessionLeaseEquals(this.exclusiveCryptoLease, lease) &&
      this.cryptoLeaseIsCurrent(lease) &&
      this.io.localMutationEnvironmentAllowed();
  }

  /**
   * Crypto operations wait for the shared sync gate to quiesce before
   * taking exclusive mutation authority over the current physical store.
   */
  async beginExclusiveCryptoLifecycle(
    lease: AccountSessionLease | null,
    timeoutMs: number = 15000
  ): Promise<boolean> {
    if (!this.io.localMutationAllowed() ||
      !this.cryptoLeaseIsCurrent(lease) ||
      this.exclusiveCryptoLease !== null) {
      recordCryptoGate('failed', this.cryptoGateRefusal(lease));
      return false;
    }
    const startedAt: number = Date.now();
    this.exclusiveCryptoLease =
      cloneAccountSessionLease(lease as AccountSessionLease);
    this.exclusiveCryptoReady = false;
    this.exclusiveCryptoScopeQuiesceRequests = this.io.scopeQuiesceRequests();
    if (!(await this.io.quiesceScopeGate(timeoutMs)) ||
      !this.cryptoLeaseIsCurrent(lease)) {
      this.exclusiveCryptoLease = null;
      this.exclusiveCryptoReady = false;
      recordCryptoGate('failed', CRYPTO_GATE_QUIESCE_FAILED, Date.now() - startedAt);
      // Nothing was mutated yet, so the work still in flight may simply finish.
      this.reopenGateAfterCryptoExclusive(lease);
      return false;
    }
    this.exclusiveCryptoReady = true;
    recordCryptoGate('succeeded', CRYPTO_GATE_ACQUIRED, Date.now() - startedAt);
    return true;
  }

  private cryptoGateRefusal(lease: AccountSessionLease | null): number {
    if (!this.cryptoLeaseIsCurrent(lease)) { return CRYPTO_GATE_LEASE_STALE; }
    if (this.exclusiveCryptoLease !== null) { return CRYPTO_GATE_ALREADY_EXCLUSIVE; }
    return this.io.mutationGateOpen() ? CRYPTO_GATE_ENVIRONMENT_BLOCKED : CRYPTO_GATE_CLOSED;
  }

  endExclusiveCryptoLifecycle(
    lease: AccountSessionLease | null
  ): boolean {
    if (!accountSessionLeaseEquals(this.exclusiveCryptoLease, lease)) {
      return false;
    }
    this.exclusiveCryptoReady = false;
    this.exclusiveCryptoLease = null;
    return this.reopenGateAfterCryptoExclusive(lease);
  }

  // Account and Moonlight closes keep their gate. A late native terminal
  // must settle the gate owed by this operation before sync can resume.
  private reopenGateAfterCryptoExclusive(
    lease: AccountSessionLease | null
  ): boolean {
    if (!this.cryptoLeaseIsCurrent(lease) || lease === null ||
      this.io.scopeQuiesceRequests() !== this.exclusiveCryptoScopeQuiesceRequests) {
      return false;
    }
    if (this.io.hasIndeterminateCloudSync()) {
      this.io.openLocalMutationGate();
      this.cryptoGateReopenOwed = true;
      recordCryptoGate('failed', CRYPTO_GATE_REOPEN_FAILED);
      return false;
    }
    if (!this.io.reopenCoordinatorGate(lease)) {
      recordCryptoGate('failed', CRYPTO_GATE_REOPEN_FAILED);
      return false;
    }
    this.io.openLocalMutationGate();
    this.io.requeuePendingMutations();
    return true;
  }

  settleDeferredGateReopen(lease: AccountSessionLease): void {
    if (this.cryptoGateReopenOwed) {
      this.cryptoGateReopenOwed = false;
      this.reopenGateAfterCryptoExclusive(lease);
    }
  }

  beginCryptoConfiguration(
    lease: AccountSessionLease | null
  ): string {
    if (lease === null || !this.io.sshConfigurationReady(lease)) { return ''; }
    if (!this.cryptoLifecycleMutationAllowed(lease) ||
      !this.cryptoLeaseIsCurrent(lease) ||
      this.cryptoLifecycleState === null ||
      !cryptoLifecycleCanConfigure(this.cryptoLifecycleState)) {
      return '';
    }
    const configuring: CryptoLifecycleDurableState | null = this.startOperation('configuring', 'configure');
    return configuring === null ? '' : configuring.transactionId;
  }

  abortCryptoLifecycle(
    transactionId: string,
    lease: AccountSessionLease | null,
    failure: string
  ): void {
    if (!this.cryptoLeaseIsCurrent(lease) ||
      this.cryptoLifecycleState === null) {
      return;
    }
    const prior: CryptoLifecyclePhase | '' = this.cryptoOperationPriorPhase;
    this.cryptoOperationPriorPhase = '';
    let durable: CryptoLifecycleDurableState;
    if (prior !== '') {
      // Durable metadata written before the transaction still says "in progress",
      // so the phase moves on in memory even if this write fails; a restart then
      // recovers the same answer from the committed parameters.
      durable = cryptoLifecycleOperationRolledBack(
        this.cryptoLifecycleState, transactionId, failure,
        prior === 'active_unlocked' && !DataCrypto.getInstance().isReady()
          ? 'active_locked' : prior);
      if (durable === this.cryptoLifecycleState) { return; }
    } else {
      const next: CryptoLifecycleDurableState =
        cryptoLifecycleOperationFailed(
          this.cryptoLifecycleState, transactionId, failure);
      if (next === this.cryptoLifecycleState) { return; }
      durable = next;
      const committed: CryptoCommittedState =
        this.committedCryptoState();
      if (!committed.configured &&
        (committed.status === '' ||
          committed.status === 'disabled')) {
        durable = recoverCryptoLifecycleDurableState(
          next, lease as AccountSessionLease, committed);
      }
    }
    this.persistCryptoLifecycleState(durable);
    this.cryptoLifecycleState = durable;
    // Writes stay refused here, so the key must not read as unlocked: unlocking
    // again verifies it against the committed parameters and is the way out.
    if (durable.phase === 'recovery_required') {
      DataCrypto.getInstance().lock();
    }
    recordCryptoLifecycle('failed', this.cryptoLifecycleState.phase, 0,
      cryptoFailureReason(failure));
  }

  private rollbackCryptoTransaction(): void {
    try {
      this.io.rollbackTrackedTransaction();
    } catch (_rollbackError) {
      this.cryptoOperationPriorPhase = '';
    }
  }

  markCryptoUnlocked(lease: AccountSessionLease | null): boolean {
    if (!this.cryptoLeaseIsCurrent(lease) ||
      this.cryptoLifecycleState === null ||
      this.committedCryptoState().configured === false) {
      return false;
    }
    const next: CryptoLifecycleDurableState =
      cryptoLifecycleVerifiedUnlock(
        this.cryptoLifecycleState, this.committedCryptoState());
    if (next === this.cryptoLifecycleState) {
      const unlocked: boolean = this.cryptoLifecycleState.phase === 'active_unlocked';
      if (!unlocked) {
        recordCryptoLifecycle('failed', this.cryptoLifecycleState.phase, 0, CRYPTO_REASON_LIFECYCLE);
      }
      return unlocked;
    }
    if (!this.persistCryptoLifecycleState(next)) {
      recordCryptoLifecycle('failed', this.cryptoLifecycleState.phase);
      return false;
    }
    this.cryptoLifecycleState = next;
    return true;
  }

  markCryptoLocked(lease: AccountSessionLease | null): boolean {
    if (!this.cryptoLeaseIsCurrent(lease) ||
      this.cryptoLifecycleState === null) {
      return false;
    }
    const next: CryptoLifecycleDurableState =
      cryptoLifecycleMemoryStateChanged(
        this.cryptoLifecycleState, false);
    if (next === this.cryptoLifecycleState) { return true; }
    if (!this.persistCryptoLifecycleState(next)) { return false; }
    this.cryptoLifecycleState = next;
    return true;
  }

  getCryptoStatus(): string {
    return this.committedCryptoState().status;
  }

  /** True once after a start that found an interrupted master password change (rolled back by SQLite). */
  consumeInterruptedPasswordChange(): boolean {
    const interrupted: boolean = this.interruptedPasswordChange;
    this.interruptedPasswordChange = false;
    return interrupted;
  }

  /**
   * Changes the master password: every secret is opened with the installed (old) key and sealed with
   * newKey in memory first, then the new parameters, the resealed rows, the SSH store receipt and the
   * lifecycle state commit in one transaction. installKey runs only after the commit. On any failure
   * nothing on disk changes and the old key stays installed.
   */
  changeMasterPasswordV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    rotation: CryptoPasswordRotation,
    newKey: Uint8Array,
    clearUndecryptable: boolean,
    installKey: () => void,
    stageId: string
  ): number {
    this.lastCryptoTransitionFailure = CRYPTO_REASON_LIFECYCLE;
    const store: relationalStore.RdbStore | null = this.io.store();
    if (!this.cryptoLifecycleMutationAllowed(lease) || store === null || !crypto.isReady() ||
      !this.cryptoLeaseIsCurrent(lease) || !this.canMigrate() || !cryptoPasswordRotationValid(rotation) ||
      newKey.length !== crypto.KEY_SIZE || this.io.contract.withheldRows().length > 0) {
      return -1;
    }
    const prepared: SshStoreCryptoReceipt | null = this.io.contract.prepareSshRekeyTransition(lease, stageId);
    if (prepared === null) { return -1; }
    const changing: CryptoLifecycleDurableState | null =
      this.startOperation('migrating', CRYPTO_PASSWORD_CHANGE_LABEL);
    if (changing === null) { return -1; }
    let count: number = -1;
    let txOpen: boolean = false;
    try {
      const epoch: number = this.io.localTransition.readVncResetEpoch();
      const plan: PreparedCryptoContractReseal =
        this.io.contract.prepareReseal(crypto, newKey, epoch, epoch, clearUndecryptable);
      store.beginTransaction();
      txOpen = true;
      const rows: Array<Record<string, string>> = cryptoPasswordRotationRows(rotation);
      for (let i = 0; i < rows.length; i++) {
        if (!rdbInsertSucceeded(store.insertSync('cryptoparams',
          this.io.cryptoParamBucket(rows[i]['key'], rows[i]['value']),
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('crypto password change parameter write failed');
        }
      }
      plan.applyInTransaction();
      if (!this.io.recordTableMutation('cryptoparams', 'change_password_v3')) {
        throw new Error('crypto password change journal failed');
      }
      const committed: CryptoCommittedState = {
        status: 'active',
        configured: true,
        kdfVersion: rotation.kdfVersion,
        kdfIterations: rotation.kdfIterations,
        keyVersion: rotation.keyVersion,
        verifierVersion: rotation.verifierVersion,
        envelopeVersion: rotation.envelopeVersion
      };
      const activeState: CryptoLifecycleDurableState =
        cryptoLifecycleOperationCommitted(changing, 'active_unlocked', committed);
      if (!this.io.contract.commitSshRekeyTransition(prepared, rotation.verifier) ||
        !this.persistCryptoLifecycleState(activeState)) {
        throw new Error('crypto password change lifecycle commit failed');
      }
      this.io.commitTrackedTransaction();
      txOpen = false;
      this.io.localTransition.refreshSshRecoveryFence(lease);
      installKey();
      this.confirmCommittedPhase(activeState);
      count = plan.resealedCount;
    } catch (err) {
      if (txOpen) { this.rollbackCryptoTransaction(); }
      this.abortCryptoLifecycle(changing.transactionId, lease, safeError(err));
      const reason: number = cryptoFailureReason(safeError(err));
      this.lastCryptoTransitionFailure = reason;
      recordCryptoLifecycle('failed', this.phase(), CRYPTO_OPERATION_MIGRATE, reason);
      hilog.error(0x0001, 'CloudSync', '[changeMasterPasswordV3] 全量回滚: ' + safeError(err));
      return reason === CRYPTO_REASON_UNDECRYPTABLE_RECORDS ? CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT : -1;
    }
    this.lastCryptoTransitionFailure = 0;
    this.io.clearUnreadableSecretFields();
    this.rememberStatus(this.getCryptoStatus());
    return count;
  }

  migrateAllDataToScopedV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null
  ): number {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (!this.cryptoLifecycleMutationAllowed(lease) || store === null ||
      !crypto.isReady() || !this.cryptoLeaseIsCurrent(lease) || !this.canMigrate()) {
      return -1;
    }
    let count: number = 0;
    const changedTables: string[] = [];
    const migratingState: CryptoLifecycleDurableState | null = this.startOperation('migrating', 'migrate');
    if (migratingState === null) { return -1; }
    try {
      store.beginTransaction();
      count = this.io.migrateSensitiveRows(
        crypto, changedTables);
      const committed: CryptoCommittedState =
        this.committedCryptoState();
      const activeState: CryptoLifecycleDurableState =
        cryptoLifecycleOperationCommitted(
          migratingState, 'active_unlocked', committed);
      if (!this.persistCryptoLifecycleState(activeState)) {
        throw new Error('crypto migration lifecycle commit failed');
      }
      this.io.commitTrackedTransaction();
      this.cryptoLifecycleState = activeState;
    } catch (err) {
      this.rollbackCryptoTransaction();
      this.abortCryptoLifecycle(
        migratingState.transactionId, lease, safeError(err));
      recordCryptoLifecycle('failed', this.cryptoLifecycleState?.phase ?? '',
        CRYPTO_OPERATION_MIGRATE, cryptoFailureReason(safeError(err)));
      hilog.error(0x0001, 'CloudSync',
        '[migrateAllDataToScopedV3] 全量回滚: ' + safeError(err));
      return -1;
    }
    if (remoteCryptoLifecycleMutationAllowed()) {
      for (let i = 0; i < changedTables.length; i++) {
        this.io.pushTable(changedTables[i]);
      }
    }
    return count;
  }

  configureCryptoV3(
    salt: string,
    verifier: string,
    kdfVersion: number,
    kdfIterations: number,
    keyVersion: number,
    verifierVersion: number,
    crypto: DataCrypto,
    transactionId: string,
    lease: AccountSessionLease | null
  ): number {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (!this.cryptoLifecycleMutationAllowed(lease) || store === null ||
      !crypto.isReady() || salt === '' || verifier === '' ||
      kdfVersion < 1 || kdfIterations < 100000 ||
      keyVersion < 1 || verifierVersion < 1 ||
      !this.cryptoLeaseIsCurrent(lease) ||
      this.cryptoLifecycleState === null ||
      this.cryptoLifecycleState.phase !== 'configuring' ||
      this.cryptoLifecycleState.transactionId !== transactionId) {
      return -1;
    }
    if (lease === null) { return -1; }
    const sshPublication: SshStoreContractPublication | null =
      this.io.prepareSshConfigurationPublication(lease, verifier);
    const changedTables: string[] = [];
    let count: number = 0;
    try {
      store.beginTransaction();
      const configuring: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket('crypto_status', 'configuring');
      const saltBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket('crypto_salt', salt);
      const verifierBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket('crypto_verifier', verifier);
      const kdfVersionBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket(
          'crypto_kdf_version', kdfVersion.toString());
      const iterationsBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket(
          'crypto_kdf_iterations', kdfIterations.toString());
      const keyVersionBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket(
          'crypto_key_version', keyVersion.toString());
      const verifierVersionBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket(
          'crypto_verifier_version', verifierVersion.toString());
      const envelopeVersionBucket: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket(
          'crypto_envelope_version',
          crypto.SCOPED_ENVELOPE_VERSION.toString());
      if (!rdbInsertSucceeded(store.insertSync(
        'cryptoparams', configuring,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', saltBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', verifierBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', kdfVersionBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', iterationsBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', keyVersionBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', verifierVersionBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams', envelopeVersionBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('crypto v3 parameter staging failed');
      }
      count = this.io.migrateSensitiveRows(
        crypto, changedTables);
      const active: relationalStore.ValuesBucket =
        this.io.cryptoParamBucket('crypto_status', 'active');
      if (!rdbInsertSucceeded(store.insertSync(
        'cryptoparams', active,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('crypto v3 activation failed');
      }
      if (!this.io.recordTableMutation('cryptoparams', 'configure_v3')) {
        throw new Error('crypto v3 parameter journal failed');
      }
      const committed: CryptoCommittedState = {
        status: 'active',
        configured: true,
        kdfVersion,
        kdfIterations,
        keyVersion,
        verifierVersion,
        envelopeVersion: crypto.SCOPED_ENVELOPE_VERSION
      };
      const activeState: CryptoLifecycleDurableState =
        cryptoLifecycleOperationCommitted(
          this.cryptoLifecycleState, 'active_unlocked', committed);
      if (!this.io.saveSshContractPublication(lease, sshPublication) ||
        !this.persistCryptoLifecycleState(activeState)) {
        throw new Error('crypto lifecycle activation failed');
      }
      this.io.commitTrackedTransaction();
      this.cryptoLifecycleState = activeState;
    } catch (err) {
      this.rollbackCryptoTransaction();
      recordCryptoLifecycle('failed', this.cryptoLifecycleState?.phase ?? '',
        CRYPTO_OPERATION_CONFIGURE, cryptoFailureReason(safeError(err)));
      hilog.error(0x0001, 'CloudSync',
        '[configureCryptoV3] 全量回滚: ' + safeError(err));
      return -1;
    }
    this.lastKnownCryptoStatus = 'active';
    this.io.clearUnreadableSecretFields();
    if (remoteCryptoLifecycleMutationAllowed()) {
      this.io.pushTable('cryptoparams');
      for (let i = 0; i < changedTables.length; i++) {
        this.io.pushTable(changedTables[i]);
      }
    }
    return count;
  }

  /**
   * Decrypts every sensitive row, clears KDF material and commits the disabled
   * status in one transaction. A caller clears its key after a successful result.
   */
  async disableCryptoV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    clearUndecryptable: boolean, stageId: string,
    interactionGeneration: number
  ): Promise<number> {
    if (crypto.stateGeneration() !== interactionGeneration) { return -1; }
    const startedAt: number = Date.now();
    recordCryptoOperation('crypto_disable', 'started');
    if (!(await this.beginExclusiveCryptoLifecycle(
      lease, CRYPTO_USER_OPERATION_QUIESCE_MS))) {
      this.lastCryptoTransitionFailure = CRYPTO_REASON_SYNC_NOT_QUIET;
      recordCryptoOperation('crypto_disable', 'failed',
        CRYPTO_REASON_SYNC_NOT_QUIET, Date.now() - startedAt);
      return -1;
    }
    try {
      this.lastCryptoTransitionFailure = CRYPTO_REASON_LIFECYCLE;
      if (crypto.stateGeneration() !== interactionGeneration) { return -1; }
      const prepared: SshStoreCryptoReceipt | null = this.io.localTransition.prepareSshDisableTransition(lease, stageId);
      if (prepared === null) { return -1; }
      const count: number =
        this.disableCryptoV3Exclusive(crypto, lease, clearUndecryptable, prepared);
      if (count < 0) {
        recordCryptoOperation('crypto_disable', 'failed',
          this.lastCryptoTransitionFailure, Date.now() - startedAt);
      } else {
        recordCryptoOperation('crypto_disable', 'succeeded', 0,
          Date.now() - startedAt, count);
      }
      return count;
    } finally {
      if (!this.endExclusiveCryptoLifecycle(lease)) {
        hilog.error(0x0001, 'CloudSync',
          '[disableCryptoV3] 同步门闩恢复失败并保持关闭');
      }
    }
  }

  private disableCryptoV3Exclusive(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    clearUndecryptable: boolean, prepared: SshStoreCryptoReceipt
  ): number {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (!this.cryptoLifecycleMutationAllowed(lease) || store === null ||
      !crypto.isReady() ||
      !this.cryptoLeaseIsCurrent(lease) ||
      !this.canDisable()) {
      return -1;
    }
    const selectionSnapshot: CryptoCloudSelectionSnapshot | null =
      this.io.localTransition.pauseCloudSelection(false);
    if (selectionSnapshot === null) { return -1; }
    const disablingState: CryptoLifecycleDurableState | null =
      this.startOperation('disabling', 'disable');
    if (disablingState === null) {
      this.io.localTransition.restoreCloudSelection(selectionSnapshot);
      return -1;
    }
    const transactionId: string = disablingState.transactionId;
    let count: number = -1;
    try {
      store.beginTransaction();
      const result: CryptoDisableRowsResult = this.io.localTransition.decryptRowsForDisable(crypto, lease);
      count = result.count;
      if (result.undecryptableRecords > 0 && !clearUndecryptable) {
        throw new Error('undecryptable records need consent');
      }
      this.io.localTransition.clearCryptoSecrets();
      if (!rdbInsertSucceeded(store.insertSync(
        'cryptoparams',
        this.io.cryptoParamBucket('crypto_status', 'disabled'),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('crypto disabled status write failed');
      }
      if (!this.io.recordTableMutation(
        'cryptoparams', 'disable_v3')) {
        throw new Error('crypto disable journal failed');
      }
      const committed: CryptoCommittedState = {
        status: 'disabled',
        configured: false,
        kdfVersion: 0,
        kdfIterations: 0,
        keyVersion: 0,
        verifierVersion: 0,
        envelopeVersion: 0
      };
      const disabledState: CryptoLifecycleDurableState =
        cryptoLifecycleOperationCommitted(
          disablingState, 'disabled', committed);
      if (!this.io.localTransition.commitSshDisableTransition(prepared) ||
        !this.persistCryptoLifecycleState(disabledState) ||
        !this.io.localTransition.clearCryptoContractHold()) {
        throw new Error('crypto disable lifecycle commit failed');
      }
      this.io.commitTrackedTransaction();
      this.io.localTransition.refreshSshRecoveryFence(lease);
      this.confirmCommittedPhase(disabledState);
      this.rememberStatus('disabled');
      this.io.clearUnreadableSecretFields();
      this.io.localTransition.clearCryptoContractConflict();
    } catch (err) {
      this.rollbackCryptoTransaction();
      this.abortCryptoLifecycle(
        transactionId, lease, safeError(err));
      this.lastCryptoTransitionFailure = cryptoFailureReason(safeError(err));
      recordCryptoLifecycle('failed', this.phase(),
        CRYPTO_OPERATION_DISABLE, this.lastCryptoTransitionFailure);
      hilog.error(0x0001, 'CloudSync',
        '[disableCryptoV3] 全量回滚: ' + safeError(err));
      this.io.localTransition.restoreCloudSelection(
        selectionSnapshot);
      return this.lastCryptoTransitionFailure === CRYPTO_REASON_UNDECRYPTABLE_RECORDS
        ? CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT : -1;
    }
    this.io.localTransition.pushCommittedTables(false);
    return count;
  }

  /**
   * The local forgotten-password reset keeps business rows and commits the
   * cleared encrypted fields, VNC epoch, KDF removal and lifecycle together.
   */
  async resetCryptoV3(
    lease: AccountSessionLease | null,
    interactionGeneration: number
  ): Promise<boolean> {
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (crypto.stateGeneration() !== interactionGeneration) { return false; }
    const startedAt: number = Date.now();
    recordCryptoOperation('crypto_reset', 'started');
    if (!(await this.beginExclusiveCryptoLifecycle(
      lease, CRYPTO_USER_OPERATION_QUIESCE_MS))) {
      this.lastCryptoTransitionFailure = CRYPTO_REASON_SYNC_NOT_QUIET;
      recordCryptoOperation('crypto_reset', 'failed',
        CRYPTO_REASON_SYNC_NOT_QUIET, Date.now() - startedAt);
      return false;
    }
    try {
      this.lastCryptoTransitionFailure = CRYPTO_REASON_LIFECYCLE;
      if (crypto.stateGeneration() !== interactionGeneration) { return false; }
      const reset: boolean = this.resetCryptoV3Exclusive(lease);
      if (reset) {
        recordCryptoOperation('crypto_reset', 'succeeded', 0, Date.now() - startedAt);
      } else {
        recordCryptoOperation('crypto_reset', 'failed',
          this.lastCryptoTransitionFailure, Date.now() - startedAt);
      }
      return reset;
    } finally {
      if (!this.endExclusiveCryptoLifecycle(lease)) {
        hilog.error(0x0001, 'CloudSync',
          '[resetCryptoV3] 同步门闩恢复失败并保持关闭');
      }
    }
  }

  private resetCryptoV3Exclusive(
    lease: AccountSessionLease | null
  ): boolean {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (!this.cryptoLifecycleMutationAllowed(lease) || store === null ||
      !this.cryptoLeaseIsCurrent(lease) ||
      !this.canReset()) {
      return false;
    }
    if (lease === null) { return false; }
    const sshReceipt: SshStoreCryptoReceipt | null | undefined = this.io.localTransition.readSshTransition(lease);
    const sshGate: SshStoreCryptoOrigin | null | undefined = this.io.localTransition.readSharedSshGate(lease);
    if (sshReceipt === undefined || sshGate === undefined ||
      (sshGate !== null && sshGate.storeIdentity !== lease.storeIdentity) ||
      (sshReceipt !== null && !sameSshStoreCryptoOrigin(sshGate, sshReceipt))) { return false; }
    const sshPublication: SshStoreContractPublication | null =
      this.io.localTransition.prepareSshResetPublication(lease);
    const selectionSnapshot: CryptoCloudSelectionSnapshot | null =
      this.io.localTransition.pauseCloudSelection(true);
    if (selectionSnapshot === null) { return false; }
    const resetPending: CryptoLifecycleDurableState | null =
      this.startOperation('reset_pending', 'reset');
    if (resetPending === null) {
      this.io.localTransition.restoreCloudSelection(selectionSnapshot);
      return false;
    }
    const transactionId: string = resetPending.transactionId;
    try {
      const currentEpoch: number = this.io.localTransition.readVncResetEpoch();
      const nextEpoch: number = currentEpoch + 1;
      store.beginTransaction();
      this.io.localTransition.clearResetSensitiveRows(currentEpoch, nextEpoch);
      this.io.localTransition.clearCryptoSecrets();
      if (!rdbInsertSucceeded(store.insertSync(
        'cryptoparams',
        this.io.cryptoParamBucket(
          VNC_RESET_EPOCH_KEY, nextEpoch.toString()),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
        !rdbInsertSucceeded(store.insertSync(
          'cryptoparams',
          this.io.cryptoParamBucket('crypto_status', 'disabled'),
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('crypto reset marker write failed');
      }
      const committed: CryptoCommittedState = {
        status: 'disabled',
        configured: false,
        kdfVersion: 0,
        kdfIterations: 0,
        keyVersion: 0,
        verifierVersion: 0,
        envelopeVersion: 0
      };
      const resetState: CryptoLifecycleDurableState =
        cryptoLifecycleOperationCommitted(
          resetPending, 'reset_committed', committed);
      if ((sshReceipt !== null && !this.io.writeLocalMetadata(sshStoreCryptoReceiptKey(sshReceipt.owner),
        JSON.stringify(sshStoreCryptoReceiptPhase(sshReceipt, 'finalized')))) ||
        !this.io.saveSshContractPublication(lease, sshPublication) ||
        !this.persistCryptoLifecycleState(resetState) ||
        !this.io.localTransition.clearCryptoContractHold()) {
        throw new Error('crypto reset lifecycle commit failed');
      }
      this.io.commitTrackedTransaction();
      this.io.localTransition.refreshSshRecoveryFence(lease);
      this.confirmCommittedPhase(resetState);
      this.rememberStatus('disabled');
      this.io.clearUnreadableSecretFields();
      this.io.localTransition.clearCryptoContractConflict();
    } catch (err) {
      this.rollbackCryptoTransaction();
      this.abortCryptoLifecycle(
        transactionId, lease, safeError(err));
      this.lastCryptoTransitionFailure = cryptoFailureReason(safeError(err));
      recordCryptoLifecycle('failed', this.phase(),
        CRYPTO_OPERATION_RESET, this.lastCryptoTransitionFailure);
      hilog.error(0x0001, 'CloudSync',
        '[resetCryptoV3] 全量回滚: ' + safeError(err));
      this.io.localTransition.restoreCloudSelection(
        selectionSnapshot);
      return false;
    }
    DataCrypto.getInstance().lock();
    this.io.localTransition.notifyResetCommitted();
    this.io.localTransition.pushCommittedTables(true);
    return true;
  }

  /** Journal the local contract and dependent tables together before resuming with an upload. */
  async resolveCryptoContractKeepLocal(lease: AccountSessionLease | null): Promise<boolean> {
    if (!(await this.beginExclusiveCryptoLifecycle(lease, CRYPTO_USER_OPERATION_QUIESCE_MS))) {
      return false;
    }
    const committed: boolean = this.keepLocalCryptoContractExclusive(lease);
    if (!this.endExclusiveCryptoLifecycle(lease)) {
      hilog.error(0x0001, 'CloudSync', 'crypto contract keep-local left the sync gate closed');
    }
    if (committed) { this.io.contract.resyncAfterKeepLocal(); }
    return committed;
  }

  private keepLocalCryptoContractExclusive(lease: AccountSessionLease | null): boolean {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (store === null || !this.cryptoLifecycleMutationAllowed(lease)) { return false; }
    try {
      store.beginTransaction();
      const tables: string[] = this.io.contract.keepLocalJournalTables();
      for (let i = 0; i < tables.length; i++) {
        if (!this.io.recordTableMutation(tables[i], 'crypto_contract_keep_local')) {
          throw new Error('crypto contract journal failed');
        }
      }
      if (!this.io.localTransition.clearCryptoContractHold()) {
        throw new Error('crypto contract conflict clear failed');
      }
      this.io.commitTrackedTransaction();
    } catch (err) {
      this.rollbackCryptoTransaction();
      hilog.error(0x0001, 'CloudSync', 'crypto contract keep-local failed err=' + safeError(err));
      return false;
    }
    this.io.localTransition.clearCryptoContractConflict();
    return true;
  }

  /** Adopt the withheld cloud parameters, keeping shared rows on their cloud-first barrier. */
  adoptCloudCryptoContract(lease: AccountSessionLease | null, stageId: string): boolean {
    const rows: Array<Record<string, string>> = this.io.contract.withheldRows();
    const store: relationalStore.RdbStore | null = this.io.store();
    if (store === null || !this.cryptoLifecycleMutationAllowed(lease) || rows.length === 0) { return false; }
    const prepared: SshStoreCryptoReceipt | null = this.io.contract.prepareSshRekeyTransition(lease, stageId);
    if (stageId !== '' && prepared === null) { return false; }
    if (stageId === '' && !this.io.contract.externalWriteAllowed(lease)) { return false; }
    if (lease === null) { return false; }
    const pendingGate: SshStoreCryptoOrigin | null | undefined = this.io.localTransition.readSharedSshGate(lease);
    if (pendingGate === undefined || (prepared === null &&
      (pendingGate !== null || DataCrypto.getInstance().isReady()))) { return false; }
    const targetVerifier: string = cryptoContractParamsFromRows(rows)?.['verifier'] ?? '';
    const localEpoch: number = this.io.localTransition.readVncResetEpoch();
    const targetEpoch: number = Math.max(localEpoch, backupResetEpochFromRows(rows));
    try {
      store.beginTransaction();
      this.io.contract.writeIncomingParams(rows, targetEpoch);
      // These device-local secrets cannot be opened with the adopted key.
      this.io.contract.clearDiscardedLocalSecrets();
      if (targetEpoch > localEpoch) {
        this.io.contract.bumpNonSecretVncEpoch(localEpoch, targetEpoch);
      }
      if ((prepared !== null && !this.io.contract.commitSshRekeyTransition(prepared, targetVerifier)) ||
        !this.io.localTransition.clearCryptoContractHold() ||
        !this.io.contract.recordAdoptionPending()) {
        throw new Error('crypto contract adoption metadata failed');
      }
      this.io.commitTrackedTransaction();
      this.io.localTransition.refreshSshRecoveryFence(lease);
    } catch (err) {
      this.rollbackCryptoTransaction();
      hilog.error(0x0001, 'CloudSync', 'crypto contract adoption failed err=' + safeError(err));
      return false;
    }
    this.io.localTransition.clearCryptoContractConflict();
    this.io.clearUnreadableSecretFields();
    this.rememberStatus(this.getCryptoStatus());
    return true;
  }

  /** Plan resealing before SQLite opens the write transaction. Switch keys after commit. */
  moveDataToCloudCryptoContract(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    clearUndecryptable: boolean,
    newKey: Uint8Array,
    installKey: () => void,
    stageId: string
  ): number {
    const rows: Array<Record<string, string>> = this.io.contract.withheldRows();
    const store: relationalStore.RdbStore | null = this.io.store();
    if (!this.cryptoLifecycleMutationAllowed(lease) || store === null || !crypto.isReady() ||
      !this.cryptoLeaseIsCurrent(lease) || rows.length === 0 ||
      !this.canMigrate()) {
      return -1;
    }
    const prepared: SshStoreCryptoReceipt | null = this.io.contract.prepareSshRekeyTransition(lease, stageId);
    const targetVerifier: string = cryptoContractParamsFromRows(rows)?.['verifier'] ?? '';
    if (prepared === null || targetVerifier === '') { return -1; }
    const migratingState: CryptoLifecycleDurableState | null =
      this.startOperation('migrating', 'migrate');
    if (migratingState === null) { return -1; }
    const transactionId: string = migratingState.transactionId;
    let count: number = -1;
    let txOpen: boolean = false;
    try {
      const localEpoch: number = this.io.localTransition.readVncResetEpoch();
      const targetEpoch: number = Math.max(localEpoch, backupResetEpochFromRows(rows));
      const plan: PreparedCryptoContractReseal =
        this.io.contract.prepareReseal(crypto, newKey, localEpoch, targetEpoch, clearUndecryptable);

      store.beginTransaction();
      txOpen = true;
      this.io.contract.writeIncomingParams(rows, targetEpoch);
      plan.applyInTransaction();
      if (targetEpoch > localEpoch) {
        this.io.contract.bumpNonSecretVncEpoch(localEpoch, targetEpoch);
      }
      const activeState: CryptoLifecycleDurableState =
        cryptoLifecycleOperationCommitted(migratingState, 'active_unlocked', this.committedCryptoStateFromRows(rows));
      if (!this.io.contract.commitSshRekeyTransition(prepared, targetVerifier) ||
        !this.persistCryptoLifecycleState(activeState) ||
        !this.io.localTransition.clearCryptoContractHold()) {
        throw new Error('crypto contract move commit failed');
      }
      this.io.commitTrackedTransaction();
      txOpen = false;
      this.io.localTransition.refreshSshRecoveryFence(lease);
      installKey();
      this.confirmCommittedPhase(activeState);
      count = plan.resealedCount;
    } catch (err) {
      if (txOpen) { this.rollbackCryptoTransaction(); }
      this.abortCryptoLifecycle(transactionId, lease, safeError(err));
      const reason: number = cryptoFailureReason(safeError(err));
      this.lastCryptoTransitionFailure = reason;
      recordCryptoLifecycle('failed', this.phase(),
        CRYPTO_OPERATION_MIGRATE, reason);
      hilog.error(0x0001, 'CloudSync', '[moveDataToCloudCryptoContract] 全量回滚: ' + safeError(err));
      return reason === CRYPTO_REASON_UNDECRYPTABLE_RECORDS
        ? CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT : -1;
    }
    this.io.localTransition.clearCryptoContractConflict();
    this.io.clearUnreadableSecretFields();
    this.rememberStatus(this.getCryptoStatus());
    return count;
  }

  private committedCryptoStateFromRows(rows: Array<Record<string, string>>): CryptoCommittedState {
    const map: Record<string, string> = {};
    for (let i = 0; i < rows.length; i++) {
      const k: string = rows[i]['key'] || '';
      if (k !== '') { map[k] = rows[i]['value'] || ''; }
    }
    const salt: string = map['crypto_salt'] || '';
    const verifier: string = map['crypto_verifier'] || '';
    const configured: boolean = salt !== '' && verifier !== '';
    const status: string = map['crypto_status'] || '';
    const readVersion = (key: string): number => {
      const v: number = Number(map[key] || '');
      return Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0;
    };
    return {
      status: status === '' && configured ? 'active' : status,
      configured,
      kdfVersion: readVersion('crypto_kdf_version'),
      kdfIterations: readVersion('crypto_kdf_iterations'),
      keyVersion: readVersion('crypto_key_version'),
      verifierVersion: readVersion('crypto_verifier_version'),
      envelopeVersion: readVersion('crypto_envelope_version')
    };
  }

  reconcileCryptoLifecycleWithCommittedParams(): void {
    const lease: AccountSessionLease | null = this.io.currentLease();
    if (lease === null || this.cryptoLifecycleState === null ||
      this.exclusiveCryptoLease !== null) {
      return;
    }
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (this.loadedCryptoKeyIsStale()) { crypto.lock(); }
    const recovered: CryptoLifecycleDurableState =
      cryptoLifecycleMemoryStateChanged(
        recoverCryptoLifecycleDurableState(
          this.cryptoLifecycleState,
          lease,
          this.committedCryptoState()),
        crypto.isReady());
    this.persistCryptoLifecycleState(recovered);
    this.cryptoLifecycleState = recovered;
    recordCryptoLifecycle('succeeded', recovered.phase);
  }

  private loadedCryptoKeyIsStale(): boolean {
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (!crypto.isReady()) { return false; }
    const verifierRead: CloudMetadataReadResult =
      this.io.readCryptoParamState('crypto_verifier');
    if (verifierRead.state === 'error') { return true; }
    return !crypto.keyInstalledForVerifier(verifierRead.value);
  }

  checkCryptoStatusChange(): boolean {
    const newStatus: string = this.getCryptoStatus();
    if (newStatus === '' || (newStatus === this.lastKnownCryptoStatus &&
      !this.loadedCryptoKeyIsStale())) {
      return false;
    }
    hilog.info(0x0001, 'CloudSync',
      "[checkCryptoStatusChange] " + this.lastKnownCryptoStatus + " → " + newStatus);
    this.lastKnownCryptoStatus = newStatus;
    this.reconcileCryptoLifecycleWithCommittedParams();
    if (newStatus === 'reset' ||
      newStatus === 'disabled' ||
      newStatus === 'configuring' ||
      newStatus === 'read_error') {
      DataCrypto.getInstance().lock();
      hilog.warn(0x0001, 'CloudSync',
        '[checkCryptoStatusChange] 未验证的远端加密生命周期信令或读取异常已隔离；本地数据保持不变');
      return false;
    }
    return false;
  }
}
