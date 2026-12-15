import { hilog } from '@kit.PerformanceAnalysisKit';
import { CloudSyncSelectionStore } from './CloudSyncSelectionStore';
import { CloudSyncDirection } from './CloudSyncPolicy';
import {
  CloudSyncRetryClock as CloudSyncClock,
  CloudSyncRetryTimerTask as CloudSyncTimerTask,
  SystemCloudSyncRetryClock
} from './CloudSyncClock';
import { ActiveRemoteSessionRegistry } from './ActiveRemoteSessionRegistry';
import { VncRecordType } from '../model/VncRecord';
import { VncCloudSyncSelectionStore } from './VncCloudSyncSelectionStore';
import { VNC_CLOUD_TABLE } from './VncRecordPolicy';
import { DataCrypto } from './DataCrypto';
import {
  AccountSessionLease,
  accountSessionLeaseEquals,
  cloneAccountSessionLease
} from './AccountScopePolicy';
import {
  CloudAccountBinding,
  cloudTransferAllowed,
  unboundCloudAccountBinding
} from './CloudLifecycleSafetyPolicy';
import {
  CloudSyncDurableState,
  cloudSyncAutomaticUploadAllowed,
  cloudSyncBootstrapCompleted,
  cloneCloudSyncDurableState,
  cloudSyncDownloadAllowed,
  cloudSyncDurableStateWithIntents,
  cloudSyncExternalRecoveryRequired,
  cloudSyncIndeterminateSettled,
  cloudSyncManualDownloadAllowed,
  cloudSyncManualUploadAllowed,
  cloudSyncOperationFinished,
  cloudSyncOperationStarted,
  cloudSyncQuiesced,
  cloudSyncQuiescing,
  cloudSyncRestoreQuarantined,
  cloudSyncRestoreResolutionAttemptFinished,
  cloudSyncRestoreResolutionCompleted,
  cloudSyncRestoreReleased,
  newCloudSyncDurableState,
  recoverCloudSyncDurableState
} from './CloudSyncLifecyclePolicy';
import { cloudTableDependsOnCryptoParams } from './CloudSensitiveTransferPolicy';
import {
  CLOUD_SYNC_MAX_RETRY_ATTEMPTS,
  CloudSyncRequest,
  CloudSyncRetryRecord,
  CloudSyncSource,
  CloudSyncFailureKind,
  automaticRetryKey,
  cloudFirstCompatibleTablesAfterOptionalFailure,
  coalesceAutomaticPush,
  exclusiveCloudOperationLeaseValid,
  exclusiveVncSelectionAdmissionAllowed,
  shouldBlockAutomaticRetry,
  isAutomaticRetryRecord,
  nextCloudSyncRetryDelayMs,
  retryTablesStillSelected,
  retryVncTablesStillSelected,
  shouldDeferAutomaticPushDuringBootstrap,
  shouldDeferAutomaticPushDuringDownload,
  shouldUseCloudFirstForInitialBootstrap,
  shouldReplayAutomaticPush,
  snapshotCloudSyncTables,
  upsertAutomaticRetryRecord,
  CloudSyncBootstrapState
} from './CloudSyncCoordinatorPolicy';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';

const DOMAIN = 0x0001;
const TAG = 'CloudSyncCoordinator';

function diagnosticCloudSourceCode(source: CloudSyncSource): number {
  switch (source) {
    case 'startup': return 1;
    case 'foreground': return 2;
    case 'cloudEvent': return 3;
    case 'automaticPush': return 4;
    case 'manualUpload': return 5;
    case 'manualDownload': return 6;
    case 'selectionReenable': return 7;
    case 'localRestore': return 8;
  }
}

function diagnosticCloudDirectionCode(direction: CloudSyncDirection): number {
  return direction === 'nativeFirst' ? 1 : 2;
}

function diagnosticCloudFailureCode(failure: CloudSyncFailureKind): number {
  switch (failure) {
    case 'none': return 0;
    case 'version_conflict': return 1;
    case 'empty_snapshot': return 2;
    case 'tombstone_cleanup': return 3;
    case 'unsafe_payload': return 4;
    case 'cloud_service': return 5;
    case 'network': return 6;
    case 'indeterminate': return 7;
    case 'restore_pending': return 8;
    case 'no_selection': return 9;
    case 'unknown': return 10;
    case 'local_finalize': return 11;
    case 'crypto_reset_pending': return 12;
    case 'crypto_waiting': return 13;
    case 'empty_snapshot_changed': return 14;
    case 'empty_snapshot_finalize': return 15;
    case 'empty_snapshot_unverified': return 16;
  }
}

function diagnosticCloudRequestCode(request: CloudSyncRequest): number {
  return diagnosticCloudSourceCode(request.source) * 10 +
    diagnosticCloudDirectionCode(request.direction);
}

export interface CloudSyncOperationResult {
  ok: boolean;
  source: CloudSyncSource;
  tables: string[];
  failedTables: string[];
  rollbackFailed: boolean;
  failureKind: CloudSyncFailureKind;
  progressCode?: number;
  progressTable?: string;
  businessErrorCode?: number;
  /** Short diagnostic code of the step that refused or failed the request
   * before or after the transfer itself (for example `phase-blocked`). */
  failureStep?: string;
}

export interface EmptySnapshotResolutionWork {
  isCurrent: () => boolean;
  runTable: (table: string) => Promise<CloudSyncOperationResult>;
}

export type ExclusiveSelectionCloudFirst =
  (table: string) => Promise<CloudSyncOperationResult>;

export type ExclusiveVncSelectionWork =
  (
    lease: AccountSessionLease,
    cloudFirst: ExclusiveSelectionCloudFirst
  ) => Promise<void>;

/** A restored local snapshot is quarantined until the user chooses a direction. */
export function restoreQuarantinedStartupResult(
  tables: string[]
): CloudSyncOperationResult {
  return {
    ok: false,
    source: 'startup',
    tables: [],
    failedTables: snapshotCloudSyncTables(tables),
    rollbackFailed: false,
    failureKind: 'restore_pending'
  };
}

function mergeCloudSyncTableLists(
  first: string[], second: string[]
): string[] {
  const merged: string[] = [];
  const values: string[] = first.concat(second);
  for (let i = 0; i < values.length; i++) {
    if (values[i] !== '' && merged.indexOf(values[i]) < 0) {
      merged.push(values[i]);
    }
  }
  return merged;
}

function combineCloudSyncOperationResults(
  source: CloudSyncSource,
  first: CloudSyncOperationResult,
  second: CloudSyncOperationResult
): CloudSyncOperationResult {
  const failedTables: string[] = mergeCloudSyncTableLists(
    first.failedTables, second.failedTables);
  const firstHasProgressCode: boolean =
    first.progressCode !== undefined && first.progressCode > 0;
  const secondHasProgressCode: boolean =
    second.progressCode !== undefined && second.progressCode > 0;
  const progressCode: number | undefined =
    firstHasProgressCode ? first.progressCode :
      (secondHasProgressCode ? second.progressCode : undefined);
  const progressTable: string | undefined =
    firstHasProgressCode ? first.progressTable :
      (secondHasProgressCode ? second.progressTable : undefined);
  const businessErrorCode: number | undefined =
    first.businessErrorCode !== undefined && first.businessErrorCode > 0 ? first.businessErrorCode :
      (second.businessErrorCode !== undefined && second.businessErrorCode > 0 ? second.businessErrorCode : undefined);
  return {
    ok: first.ok && second.ok && failedTables.length === 0 &&
      !first.rollbackFailed && !second.rollbackFailed,
    source,
    tables: mergeCloudSyncTableLists(first.tables, second.tables),
    failedTables,
    rollbackFailed: first.rollbackFailed || second.rollbackFailed,
    failureKind: first.failureKind !== 'none'
      ? first.failureKind : second.failureKind,
    progressCode,
    progressTable,
    businessErrorCode
  };
}

export type CloudSyncTableExecutor = (table: string, direction: CloudSyncDirection, label: string) => Promise<boolean>;

/**
 * Narrow production dependency used when the coordinator freezes one
 * request. Tests can inject an isolated selection without mutating the
 * process singleton; production still reads CloudSyncSelectionStore.
 */
export interface CloudSyncSelectionSource {
  selectedBusinessTables(): string[];
}

export interface VncCloudSyncSelectionSource {
  hasSelection(): boolean;
  needsCrypto(cryptoConfigured: boolean): boolean;
}

export type CloudSyncRetryTimerTask = CloudSyncTimerTask;
export interface CloudSyncRetryClock extends CloudSyncClock {}

export interface CloudSyncCoordinatorHooks {
  beginManualDownload: () => boolean;
  rollbackManualDownload: () => Promise<boolean>;
  /** Return false to roll the just-applied cloud download back to its snapshot. */
  completeManualDownload: (tables: string[]) => boolean | void;
  /** Complete only successful tables without clearing unrelated restore quarantine. */
  completeManualDownloadPartial?: (
    tables: string[], failedTables: string[]
  ) => Promise<boolean>;
  beginSelectionReenableDownload?: () => boolean;
  rollbackSelectionReenableDownload?: () => Promise<boolean>;
  completeSelectionReenableDownload?: (tables: string[]) => boolean;
  beginStartupDownload?: () => boolean;
  rollbackStartupDownload?: () => Promise<boolean>;
  completeStartupDownload?: (
    dirtyTables: string[], completedTables: string[]
  ) => boolean;
  /**
   * Commit completed legacy tables while restoring failed optional-table
   * state from the same before-image. Failed optional barriers stay pending.
   */
  completeStartupDownloadPartial?: (
    dirtyTables: string[], completedTables: string[],
    failedTables: string[]
  ) => Promise<boolean>;
  setRestorePending: (pending: boolean) => void;
  pendingMutationTableRevisions?: () => Record<string, number>;
  emptySnapshotBlocked?: (table: string) => boolean;
  emptySnapshotSettlementPending?: (table: string) => boolean;
  acknowledgeMutationJournal?: (table: string, coveredRevision: number) => boolean;
  failureKindForTable?: (table: string) => CloudSyncFailureKind;
  progressCodeForTable?: (table: string) => number;
  businessErrorCodeForTable?: (table: string) => number;
  hasRestoredNotUploaded?: () => boolean;
  /** Exact restored-table markers; null means the metadata boundary is unreadable. */
  pendingRestoreTables?: () => string[] | null;
  clearRestoredNotUploaded?: () => boolean;
  /** Atomically clears restore markers and persists the supplied ready state. */
  completeRestoreResolution?: (
    state: CloudSyncDurableState,
    resolvedTables: string[]
  ) => boolean;
  setStartupSyncPending?: (pending: boolean) => void;
  setCloudDownloadPending?: (pending: boolean, resolvingEmptySnapshot?: boolean) => void;
  settlePendingIndeterminate?: () => void;
  hasCloudBootstrapCompleted?: () => boolean;
  markCloudBootstrapCompleted?: () => boolean;
  discardMutationJournalForTables?: (tables: string[]) => boolean;
  loadDurableState?: () => CloudSyncDurableState | null;
  persistDurableState?: (state: CloudSyncDurableState) => boolean;
  selectionReenableBlocked?: (table: string) => boolean;
  /** D2: Clear a table's selectionReenableBarrier ONLY after explicit user-confirmed upload succeeds. */
  clearSelectionReenableBarrier?: (table: string) => boolean;
  /**
   * Uploads a forgotten-password reset paused until the user explicitly makes
   * this device authoritative. Such tables are left out of every upload
   * (paused, not failed), so downloads and other tables keep working.
   */
  cryptoResetUploadBlocked?: (table: string) => boolean;
  /** D3 P2-2: Clear crypto reset upload blocks ONLY after explicit user-confirmed upload succeeds. */
  releaseCryptoResetUploadBlock?: () => boolean;
  /** P1-18: True when the last quiet sync held this table due to a crypto contract conflict. */
  wasTableDeferredByCryptoConflict?: (table: string) => boolean;
  /** P2-2: True when cloud tables have pending restored_not_uploaded quarantine markers. */
  hasPendingCloudRestoreQuarantine?: () => boolean;
  /** P2-4: True when any cloud table downloaded plaintext rows waiting for E2EE unlock. */
  hasCryptoWaitingTables?: () => boolean;
}

/**
 * Runs one frozen request and turns every executor/hook failure into data the
 * queue can observe.  Exported for deterministic policy tests; the singleton
 * coordinator is its only production caller.
 */
export async function executeCloudSyncRequest(
  request: CloudSyncRequest,
  executor: CloudSyncTableExecutor | null,
  hooks: CloudSyncCoordinatorHooks | null,
  onCloudFirstApplied: (tables: string[], source?: CloudSyncSource) => void
): Promise<CloudSyncOperationResult> {
  const failedTables: string[] = [];
  let appliedCloudFirstTables: string[] = [];
  let failureKind: CloudSyncFailureKind = 'none';
  // A VNC-only request may carry cryptoparams only as an optional dependency
  // for encrypted VNC secrets. Its failure must not prevent the independent
  // vncrecord transfer from preserving metadata or opaque ciphertext. A
  // mixed manual request must retain the ordinary fail-closed behavior so a
  // crypto failure cannot accidentally affect RDP, RustDesk, SSH, or TOTP.
  const vncOnlyRequest: boolean = request.tables.indexOf(VNC_CLOUD_TABLE) >= 0 &&
    request.tables.every((table: string): boolean =>
      table === VNC_CLOUD_TABLE || table === 'cryptoparams');
  if (!executor || request.tables.length === 0) {
    return {
      ok: request.tables.length === 0, source: request.source, tables: request.tables.slice(),
      failedTables: request.tables.slice(), rollbackFailed: false,
      failureKind: request.tables.length === 0 ? 'none' : 'unknown'
    };
  }
  if (request.source === 'manualDownload' ||
    request.source === 'selectionReenable') {
    try {
      const begun: boolean = request.source ===
        'manualDownload'
        ? hooks !== null &&
          hooks.beginManualDownload()
        : hooks !== null &&
          hooks.beginSelectionReenableDownload !==
            undefined &&
          hooks.beginSelectionReenableDownload();
      if (!begun) {
        return {
          ok: false, source: request.source, tables: request.tables.slice(),
          failedTables: request.tables.slice(), rollbackFailed: false, failureKind: 'unknown'
        };
      }
    } catch (_e) {
      return {
        ok: false, source: request.source, tables: request.tables.slice(),
        failedTables: request.tables.slice(), rollbackFailed: false, failureKind: 'unknown'
      };
    }
  }
  let blockingFailureKind: CloudSyncFailureKind = 'none';
  let indeterminateObserved: boolean = false;
  let cryptoParamsFailed: boolean = false;
  let cryptoParamsKind: CloudSyncFailureKind = 'none';
  let firstProgressCode: number = 0;
  let firstProgressTable: string = '';
  let firstBusinessErrorCode: number = 0;
  const captureTableDiagnostics = (table: string): void => {
    if (firstProgressCode === 0 && hooks && hooks.progressCodeForTable) {
      const candidate: number = hooks.progressCodeForTable(table);
      if (Number.isSafeInteger(candidate) && candidate > 0) {
        firstProgressCode = candidate;
        firstProgressTable = table;
      }
    }
    if (firstBusinessErrorCode === 0 && hooks && hooks.businessErrorCodeForTable) {
      const candidateErr: number = hooks.businessErrorCodeForTable(table);
      if (Number.isSafeInteger(candidateErr) && candidateErr > 0) {
        firstBusinessErrorCode = candidateErr;
      }
    }
  };
  for (let i = 0; i < request.tables.length; i++) {
    const table: string = request.tables[i];
    // Without the parameters only tables that need them must wait; settings and the rest go on.
    if (cryptoParamsFailed && cloudTableDependsOnCryptoParams(table)) {
      failedTables.push(table);
      continue;
    }
    let ok: boolean = false;
    try {
      ok = await executor(table, request.direction, request.source);
    } catch (_e) {
      failedTables.push(table);
      failureKind = hooks && hooks.failureKindForTable ? hooks.failureKindForTable(table) : 'unknown';
      captureTableDiagnostics(table);
      if (failureKind === 'indeterminate') { indeterminateObserved = true; }
      if (shouldBlockAutomaticRetry(failureKind) && blockingFailureKind === 'none') {
        blockingFailureKind = failureKind;
      }
      if (table === 'cryptoparams') {
        cryptoParamsFailed = !vncOnlyRequest;
        cryptoParamsKind = cryptoParamsFailed ? failureKind : 'none';
        continue;
      }
      break;
    }
    if (!ok) {
      failedTables.push(table);
      failureKind = hooks && hooks.failureKindForTable ? hooks.failureKindForTable(table) : 'unknown';
      captureTableDiagnostics(table);
      if (failureKind === 'indeterminate') { indeterminateObserved = true; }
      if (shouldBlockAutomaticRetry(failureKind) && blockingFailureKind === 'none') {
        blockingFailureKind = failureKind;
      }
      if (table === 'cryptoparams') {
        cryptoParamsFailed = !vncOnlyRequest;
        cryptoParamsKind = cryptoParamsFailed ? failureKind : 'none';
      }
    }
  }
  // Later tables now keep running; a milder failure of theirs must not hide this block.
  if (shouldBlockAutomaticRetry(cryptoParamsKind)) { failureKind = cryptoParamsKind; }
  else if (indeterminateObserved) { failureKind = 'indeterminate'; }
  else if (shouldBlockAutomaticRetry(blockingFailureKind)) { failureKind = blockingFailureKind; }
  let rollbackFailed: boolean = false;
  if (request.source === 'selectionReenable' &&
    hooks) {
    try {
      if (failedTables.length === 0) {
        const completed: boolean =
          hooks.completeSelectionReenableDownload !==
            undefined &&
          hooks.completeSelectionReenableDownload(
            request.tables.slice());
        if (!completed) {
          failedTables.push(
            request.tables.length > 0
              ? request.tables[0] : '');
          if (failureKind === 'none') {
            failureKind = 'unknown';
          }
          rollbackFailed =
            hooks.rollbackSelectionReenableDownload ===
              undefined ||
            !(await hooks
              .rollbackSelectionReenableDownload());
        }
      } else if (failureKind === 'indeterminate') {
        // P1-21: Native cloudSync may still be writing; never run destructive SQL rollback concurrently.
        rollbackFailed = false;
      } else {
        rollbackFailed =
          hooks.rollbackSelectionReenableDownload ===
            undefined ||
          !(await hooks
            .rollbackSelectionReenableDownload());
      }
    } catch (_error) {
      rollbackFailed = true;
    }
  } else if (request.source === 'manualDownload' && hooks) {
    try {
      if (failedTables.length === 0) {
        const completed: boolean | void = hooks.completeManualDownload(request.tables.slice());
        if (completed === false) {
          failedTables.push(request.tables.length > 0 ? request.tables[0] : '');
          if (failureKind === 'none') { failureKind = 'unknown'; }
          rollbackFailed = !(await hooks.rollbackManualDownload());
        }
      } else if (failureKind === 'indeterminate') {
        // P1-21: Do not execute destructive rollback while a timed-out native cloudSync may still mutate RDB.
        rollbackFailed = false;
      } else {
        let completedTables: string[] = [];
        if (vncOnlyRequest && failedTables.length === 1 &&
            failedTables[0] === 'cryptoparams') {
          completedTables = request.tables.filter(
            (table: string): boolean => table !== 'cryptoparams');
        } else {
          completedTables =
            cloudFirstCompatibleTablesAfterOptionalFailure(
              request.direction, request.tables, failedTables);
        }
        if (completedTables.length > 0) {
        // `cryptoparams` is optional for a VNC transfer: metadata and opaque
        // encrypted rows may still be pulled safely. Commit the successful
          // VNC table and retain the crypto failure for the caller. The same
          // compatibility rule applies to the optional Moonlight table: a
          // failed ninth table must not roll successful legacy pulls back.
          const completed: boolean | void =
            hooks.completeManualDownloadPartial
              ? await hooks.completeManualDownloadPartial(
                completedTables, failedTables.slice())
              : hooks.completeManualDownload(completedTables);
          if (completed === false) {
            rollbackFailed = !(await hooks.rollbackManualDownload());
            failedTables.splice(
              0, failedTables.length, ...request.tables);
          } else {
            appliedCloudFirstTables = completedTables.slice();
          }
        } else {
          rollbackFailed = !(await hooks.rollbackManualDownload());
        }
      }
    } catch (_e) {
      try {
        rollbackFailed = !(await hooks.rollbackManualDownload());
      } catch (_rollbackError) {
        rollbackFailed = true;
      }
      failedTables.splice(
        0, failedTables.length, ...request.tables);
    }
  }
  const result: CloudSyncOperationResult = {
    ok: failedTables.length === 0 && !rollbackFailed,
    source: request.source,
    tables: request.tables.slice(),
    failedTables,
    rollbackFailed,
    failureKind,
    progressCode: firstProgressCode > 0 ? firstProgressCode : undefined,
    progressTable: firstProgressCode > 0 ? firstProgressTable : undefined,
    businessErrorCode: firstBusinessErrorCode > 0 ? firstBusinessErrorCode : undefined
  };
  if (request.direction === 'cloudFirst') {
    if (result.ok) {
      appliedCloudFirstTables = request.tables.slice();
    } else if (appliedCloudFirstTables.length === 0 &&
        request.source !== 'manualDownload') {
      appliedCloudFirstTables =
        cloudFirstCompatibleTablesAfterOptionalFailure(
          request.direction, request.tables, failedTables);
    }
  }
  if (appliedCloudFirstTables.length > 0) {
    try { onCloudFirstApplied(appliedCloudFirstTables, request.source); } catch (_e) { /* listener failures do not stall sync */ }
  }
  return result;
}

/**
 * Owns the only synchronization queue in the app.  The RDB layer stays
 * ignorant of selection, foreground, retry, and restore policy so one source
 * cannot race another source with an opposite cloudSync direction.
 */
export class CloudSyncCoordinator {
  private static instance: CloudSyncCoordinator;
  private executor: CloudSyncTableExecutor | null = null;
  private readonly selection:
    CloudSyncSelectionSource;
  private readonly vncSelection:
    VncCloudSyncSelectionSource;
  private readonly retryClock:
    CloudSyncRetryClock;
  private queueTail: Promise<void> = Promise.resolve();
  private pendingAutomaticTables: string[] = [];
  private deferredAutomaticTables: string[] = [];
  private pendingPull: Promise<CloudSyncOperationResult> | null = null;
  private onCloudFirstApplied: ((tables: string[], source?: CloudSyncSource) => void) | null = null;
  private hooks: CloudSyncCoordinatorHooks | null = null;
  private retryTimer: number = -1;
  private retryRecords: CloudSyncRetryRecord[] = [];
  private restorePending: boolean = false;
  private restoreResolutionOperationInFlight: boolean = false;
  private automaticRetryAttempts: Record<string, number> = {};
  private automaticMutationVersions: Record<string, number> = {};
  private dirtyAutomaticTables: string[] = [];
  private blockedAutomaticTables: string[] = [];
  private journalMutationRevisions: Record<string, number> = {};
  private startupPull: Promise<CloudSyncOperationResult> | null = null;
  private startupState: CloudSyncBootstrapState = 'pending';
  private bootstrapCompleted: boolean = false;
  private currentLease: AccountSessionLease | null = null;
  private acceptingRequests: boolean = false;
  private bindingEpoch: number = 0;
  private currentBinding: CloudAccountBinding = unboundCloudAccountBinding();
  private transfersEnabled: boolean = false;
  // If lifecycle metadata cannot be persisted, the coordinator still owns a
  // local-only lease so CRUD and account navigation remain available. Cloud
  // transfer stays disabled until a later bind can persist a fresh state.
  private durabilityDegradedLocalOnly: boolean = false;
  private durableState: CloudSyncDurableState | null = null;
  private vncSelectionMutationPending: boolean = false;
  private exclusiveVncSelectionLease:
    AccountSessionLease | null = null;

  constructor(
    selection: CloudSyncSelectionSource =
      CloudSyncSelectionStore.getInstance(),
    retryClock: CloudSyncRetryClock =
      new SystemCloudSyncRetryClock(),
    vncSelection: VncCloudSyncSelectionSource =
      VncCloudSyncSelectionStore.getInstance()
  ) {
    this.selection = selection;
    this.retryClock = retryClock;
    this.vncSelection = vncSelection;
  }

  static getInstance(): CloudSyncCoordinator {
    if (!CloudSyncCoordinator.instance) {
      CloudSyncCoordinator.instance = new CloudSyncCoordinator();
    }
    return CloudSyncCoordinator.instance;
  }

  bind(
    lease: AccountSessionLease,
    binding: CloudAccountBinding,
    executor: CloudSyncTableExecutor,
    onCloudFirstApplied: (tables: string[], source?: CloudSyncSource) => void,
    hooks: CloudSyncCoordinatorHooks
  ): boolean {
    if (this.currentLease !== null &&
      !accountSessionLeaseEquals(this.currentLease, lease)) {
      hilog.error(DOMAIN, TAG,
        'refused to replace a live account lease before dispose');
      return false;
    }
    if (this.retryTimer >= 0) {
      this.retryClock.cancel(this.retryTimer);
      this.retryTimer = -1;
    }
    this.durabilityDegradedLocalOnly = false;
    this.executor = executor;
    this.onCloudFirstApplied = onCloudFirstApplied;
    this.hooks = hooks;
    this.currentLease = cloneAccountSessionLease(lease);
    this.currentBinding = {
      state: binding.state,
      ownerScopeId: binding.ownerScopeId,
      storeIdentity: binding.storeIdentity,
      generation: binding.generation,
      platformIdentityFingerprint:
        binding.platformIdentityFingerprint,
      identityVerification: binding.identityVerification
    };
    this.transfersEnabled = cloudTransferAllowed(this.currentBinding);
    this.acceptingRequests = true;
    this.bindingEpoch++;
    this.queueTail = Promise.resolve();
    this.retryRecords = [];
    this.dirtyAutomaticTables = [];
    this.blockedAutomaticTables = [];
    this.pendingAutomaticTables = [];
    this.deferredAutomaticTables = [];
    this.automaticRetryAttempts = {};
    this.automaticMutationVersions = {};
    this.journalMutationRevisions = {};
    this.pendingPull = null;
    this.startupPull = null;
    this.restorePending = false;
    this.restoreResolutionOperationInFlight = false;
    this.vncSelectionMutationPending = false;
    this.exclusiveVncSelectionLease = null;
    this.startupState = 'pending';
    this.bootstrapCompleted = true;
    if (hooks.hasCloudBootstrapCompleted) {
      try { this.bootstrapCompleted = hooks.hasCloudBootstrapCompleted(); } catch (_e) { this.bootstrapCompleted = false; }
    }
    let persistedState: CloudSyncDurableState | null = null;
    if (hooks.loadDurableState) {
      try { persistedState = hooks.loadDurableState(); } catch (_e) { persistedState = null; }
    }
    let recoveredState: CloudSyncDurableState =
      recoverCloudSyncDurableState(
        persistedState,
        this.currentBinding,
        this.transfersEnabled,
        this.bootstrapCompleted
      );
    // WP-5 legacy self-heal (P0-6 / P2-2): Older builds could leave durableState stuck in
    // restore_quarantine after a Moonlight-only or dynamicLanHosts-only restore (or a thrown
    // restore callback) even though zero cloud tables carry restored_not_uploaded markers.
    // Release quarantine automatically ONLY when metadata is provably readable and empty.
    if (recoveredState.phase === 'restore_quarantine' &&
      hooks.pendingRestoreTables !== undefined) {
      try {
        const pendingRestore: string[] | null = hooks.pendingRestoreTables();
        if (pendingRestore !== null && pendingRestore.length === 0) {
          const freshBaseline: CloudSyncDurableState = newCloudSyncDurableState(
            this.currentBinding, this.transfersEnabled, this.bootstrapCompleted);
          recoveredState = cloudSyncRestoreReleased(recoveredState, freshBaseline);
          hilog.warn(DOMAIN, TAG,
            'auto-healed stale restore_quarantine with zero pending cloud restore markers');
        }
      } catch (_selfHealErr) {
        // Fail closed when metadata cannot be proven empty.
      }
    }
    if (!this.persistDurableCandidate(recoveredState)) {
      this.durabilityDegradedLocalOnly = true;
      this.durableState = recoveredState;
      this.transfersEnabled = false;
      hilog.warn(DOMAIN, TAG,
        'cloud lifecycle metadata unavailable; retained local-only coordinator lease');
    }
    this.restoreRetryRecord();
    this.restoreDirtyTables();
    this.restoreConflictTables();
    this.restoreMutationJournal();
    return true;
  }

  isDurabilityDegradedLocalOnly(): boolean {
    return this.durabilityDegradedLocalOnly;
  }

  currentAccountLease(): AccountSessionLease | null {
    return this.currentLease === null ? null : cloneAccountSessionLease(this.currentLease);
  }

  requiresRestoreDirectionDecision(): boolean {
    return this.restoreResolutionPending();
  }

  isLeaseCurrent(lease: AccountSessionLease): boolean {
    return this.acceptingRequests && accountSessionLeaseEquals(this.currentLease, lease);
  }

  isExclusiveVncSelectionLease(
    lease: AccountSessionLease | null
  ): boolean {
    return lease !== null &&
      accountSessionLeaseEquals(
        this.exclusiveVncSelectionLease,
        lease) &&
      accountSessionLeaseEquals(
        this.currentLease, lease);
  }

  closeMutationGate(lease: AccountSessionLease): boolean {
    if (!accountSessionLeaseEquals(this.currentLease, lease)) { return false; }
    if (this.durableState !== null) {
      const next: CloudSyncDurableState =
        cloudSyncQuiescing(this.durableState);
      if (!this.persistDurableCandidate(next)) { return false; }
    }
    this.acceptingRequests = false;
    if (this.retryTimer >= 0) {
      this.retryClock.cancel(this.retryTimer);
      this.retryTimer = -1;
    }
    return true;
  }

  reopenMutationGate(lease: AccountSessionLease): boolean {
    if (!accountSessionLeaseEquals(this.currentLease, lease)) { return false; }
    if (this.durableState !== null) {
      const next: CloudSyncDurableState = cloudSyncQuiesced(
        this.durableState, this.currentBinding, this.transfersEnabled);
      if (!this.persistDurableCandidate(next)) { return false; }
    }
    this.acceptingRequests = true;
    this.scheduleRetryTimer();
    return true;
  }

  /**
   * Stop accepting work and wait until every operation submitted under this
   * lease has completed. API 23 exposes no public cloud-sync cancellation;
   * timeout therefore means "indeterminate" and the caller must not close or
   * reuse the old store.
   */
  async quiesce(lease: AccountSessionLease, timeoutMs: number = 15000): Promise<boolean> {
    if (!this.closeMutationGate(lease)) { return false; }
    let timeoutId: number = -1;
    const drained: Promise<boolean> = this.queueTail.then(
      (): boolean => true,
      (): boolean => true
    );
    const timeout: Promise<boolean> = new Promise<boolean>(
      (resolve: (ok: boolean) => void): void => {
        timeoutId = setTimeout((): void => { resolve(false); },
          Math.max(1, timeoutMs)) as number;
      });
    const ok: boolean = await Promise.race([drained, timeout]);
    if (timeoutId >= 0) { clearTimeout(timeoutId); }
    if (!ok || !accountSessionLeaseEquals(this.currentLease, lease)) {
      return false;
    }
    // recoverIndeterminateTransfer needs this phase when the late terminal arrives.
    if (this.durableState !== null &&
      !(this.durableState.phase === 'recovery_required' &&
        this.durableState.lastFailureKind === 'indeterminate')) {
      const next: CloudSyncDurableState = cloudSyncQuiesced(
        this.durableState, this.currentBinding, this.transfersEnabled);
      if (!this.persistDurableCandidate(next)) { return false; }
    }
    return true;
  }

  /** Wait for queued work to finish without refusing any request meanwhile. */
  async waitForIdle(lease: AccountSessionLease, timeoutMs: number): Promise<boolean> {
    if (!accountSessionLeaseEquals(this.currentLease, lease)) { return false; }
    let timeoutId: number = -1;
    const drained: Promise<boolean> = this.queueTail.then(
      (): boolean => true,
      (): boolean => true
    );
    const timeout: Promise<boolean> = new Promise<boolean>(
      (resolve: (ok: boolean) => void): void => {
        timeoutId = setTimeout((): void => { resolve(false); },
          Math.max(1, timeoutMs)) as number;
      });
    const ok: boolean = await Promise.race([drained, timeout]);
    if (timeoutId >= 0) { clearTimeout(timeoutId); }
    return ok && accountSessionLeaseEquals(this.currentLease, lease);
  }

  async dispose(lease: AccountSessionLease, timeoutMs: number = 15000): Promise<boolean> {
    if (!(await this.quiesce(lease, timeoutMs))) { return false; }
    if (!accountSessionLeaseEquals(this.currentLease, lease)) { return false; }
    this.bindingEpoch++;
    this.executor = null;
    this.onCloudFirstApplied = null;
    this.hooks = null;
    this.currentLease = null;
    this.currentBinding = unboundCloudAccountBinding();
    this.transfersEnabled = false;
    this.durabilityDegradedLocalOnly = false;
    this.durableState = null;
    this.pendingPull = null;
    this.startupPull = null;
    this.pendingAutomaticTables = [];
    this.deferredAutomaticTables = [];
    this.retryRecords = [];
    this.restorePending = false;
    this.restoreResolutionOperationInFlight = false;
    this.vncSelectionMutationPending = false;
    this.exclusiveVncSelectionLease = null;
    return true;
  }

  /**
   * Called only after CloudStore fences an exact late native terminal callback.
   * It releases the durable recovery phase without claiming transfer success.
   */
  recoverIndeterminateTransfer(lease: AccountSessionLease): boolean {
    if (!accountSessionLeaseEquals(this.currentLease, lease) ||
      this.durableState === null ||
      this.durableState.phase !== 'recovery_required' ||
      this.durableState.lastFailureKind !== 'indeterminate') {
      return false;
    }
    const next: CloudSyncDurableState = cloudSyncIndeterminateSettled(
      this.durableState, this.currentBinding, this.transfersEnabled);
    if (!this.persistDurableCandidate(next)) { return false; }
    this.scheduleRetryTimer();
    return true;
  }

  /** A caller-owned durable transaction could not restore its before-image. */
  requireExternalRecovery(
    failedTables: string[]
  ): boolean {
    if (this.durableState === null) { return false; }
    const next: CloudSyncDurableState =
      cloudSyncExternalRecoveryRequired(
        this.durableState,
        failedTables);
    return this.persistDurableCandidate(next);
  }

  /**
   * Read-only view of the startup pull in flight, settling (never rejecting) when it ends; null when none runs.
   * Never starts a pull: callers only use it to schedule non-critical work after cold-start sync.
   */
  startupPullInFlight(): Promise<void> | null {
    const pull: Promise<CloudSyncOperationResult> | null = this.startupPull;
    if (pull === null) { return null; }
    return pull.then((): void => {}, (): void => {});
  }

  requestStartupPull(): Promise<CloudSyncOperationResult> {
    if (this.startupPull) { return this.startupPull; }
    if (!this.transfersEnabled) {
      return Promise.resolve(this.rejectedResult(
        this.makeRequest('startup', 'cloudFirst'), 'cloud_service'));
    }
    if (!this.runtimeTransferSelectionAvailable() &&
        !this.restoreResolutionPending() && !this.restoreUploadBlocked()) {
      // A dormant optional-table preference is not a runtime transfer set.
      // Do not create a startup checkpoint or mark bootstrap complete when no
      // deployed business table has actually been selected.
      return Promise.resolve(this.rejectedResult(
        this.makeRequest('startup', 'cloudFirst'), 'no_selection'));
    }
    const restoreBlocked: boolean = this.restoreUploadBlocked();
    // D3 P1-2 (F8 Path C): Merge persisted mutation-journal revisions into initialDirty so
    // cold-start offline edits followed by delayed cloud registration are pushed before pull.
    const initialDirty: string[] = this.collectAllDirtyTables();
    const initialJournalRevisions: Record<string, number> =
      this.captureJournalRevisions(initialDirty);
    const initialMutationVersions: Record<string, number> = {};
    for (let i = 0; i < initialDirty.length; i++) {
      initialMutationVersions[initialDirty[i]] =
        this.automaticMutationVersions[initialDirty[i]] || 0;
    }
    const initialBootstrap: boolean = shouldUseCloudFirstForInitialBootstrap(this.bootstrapCompleted);
    this.startupState = 'pending';
    if (this.hooks && this.hooks.setStartupSyncPending) {
      try { this.hooks.setStartupSyncPending(true); } catch (_e) { /* best effort */ }
    }
    const startupCheckpointStarted: boolean =
      initialBootstrap && !restoreBlocked &&
      this.hooks !== null &&
      this.hooks.beginStartupDownload !== undefined &&
      this.hooks.beginStartupDownload();
    const checkpointFailed: boolean =
      initialBootstrap && !restoreBlocked &&
      !startupCheckpointStarted;
    const checkpointFailure: CloudSyncOperationResult = {
      ok: false, source: 'startup', tables: [],
      failedTables: this.selectedTables(),
      rollbackFailed: false, failureKind: 'local_finalize'
    };
    const operation: Promise<CloudSyncOperationResult> = checkpointFailed
      ? Promise.resolve(checkpointFailure)
      : restoreBlocked
      ? Promise.resolve(
        restoreQuarantinedStartupResult(
          this.selectedTables()))
      : initialBootstrap
        ? this.requestStartupCloudFirst()
        : this.requestEstablishedStartupPull(initialDirty);
    const completed: Promise<CloudSyncOperationResult> = operation.then(
      async (result: CloudSyncOperationResult):
        Promise<CloudSyncOperationResult> => {
      return await this.finishStartupPull(
        result, initialBootstrap, initialDirty,
        initialJournalRevisions, initialMutationVersions,
        restoreBlocked, startupCheckpointStarted);
    }, async (_e: Error):
      Promise<CloudSyncOperationResult> => {
      const failed: CloudSyncOperationResult = {
        ok: false, source: 'startup', tables: [], failedTables: [], rollbackFailed: false,
        failureKind: 'unknown'
      };
      return await this.finishStartupPull(
        failed, initialBootstrap, initialDirty,
        initialJournalRevisions, initialMutationVersions,
        restoreBlocked, startupCheckpointStarted);
    });
    const recovered: Promise<CloudSyncOperationResult> = completed.then(
      (result: CloudSyncOperationResult): CloudSyncOperationResult =>
        result,
      async (_error: Error): Promise<CloudSyncOperationResult> =>
        await this.recoverStartupFinalizationException(
          initialBootstrap, restoreBlocked,
          startupCheckpointStarted));
    this.startupPull = recovered;
    void recovered.then(
      (_result: CloudSyncOperationResult): void => {
        if (this.startupPull === recovered) {
          this.startupPull = null;
        }
      }, (_error: Error): void => {
        if (this.startupPull === recovered) {
          this.startupPull = null;
        }
      });
    return recovered;
  }

  private async recoverStartupFinalizationException(
    initialBootstrap: boolean,
    restoreBlocked: boolean,
    startupCheckpointStarted: boolean
  ): Promise<CloudSyncOperationResult> {
    let rollbackFailed: boolean = false;
    if (initialBootstrap && !restoreBlocked &&
        startupCheckpointStarted) {
      try {
        rollbackFailed = this.hooks === null ||
          this.hooks.rollbackStartupDownload === undefined ||
          !(await this.hooks.rollbackStartupDownload());
      } catch (_rollbackError) {
        rollbackFailed = true;
      }
    }
    this.startupState = 'pending';
    if (this.hooks && this.hooks.setStartupSyncPending) {
      try {
        this.hooks.setStartupSyncPending(false);
      } catch (_pendingError) { /* fail closed in memory */ }
    }
    return {
      ok: false,
      source: 'startup',
      tables: this.selectedTables(),
      failedTables: this.selectedTables(),
      rollbackFailed,
      failureKind: 'local_finalize'
    };
  }

  private requestStartupCloudFirst(): Promise<CloudSyncOperationResult> {
    return this.requestCloudFirst('startup').then((result: CloudSyncOperationResult): Promise<CloudSyncOperationResult> =>
      this.requestVncCloudFirst('startup', result));
  }

  /**
   * Established devices may have intentional offline mutations from the
   * previous session. Preserve the historical native-first recovery for those
   * devices, but only after the startup queue has been claimed by this method.
   * A device without the durable bootstrap marker never enters this branch.
   */
  private requestEstablishedStartupPull(dirty: string[]): Promise<CloudSyncOperationResult> {
    const selected: string[] = this.selectedTables();
    const pushable: string[] = dirty.filter((table: string): boolean =>
      (selected.indexOf(table) >= 0 ||
        (table === VNC_CLOUD_TABLE && this.vncPhysicalTableSelected())) &&
      !this.isAutomaticSyncBlocked(table) &&
      !this.selectionReenableBlocked(table) &&
      !this.uploadPausedByReset(table));
    const ordinaryPushable: string[] = pushable.filter((table: string): boolean => table !== VNC_CLOUD_TABLE);
    const vncPushable: boolean = pushable.indexOf(VNC_CLOUD_TABLE) >= 0 &&
      this.vncUploadTables().length > 0;
    if (ordinaryPushable.length === 0 && !vncPushable) {
      return this.requestStartupCloudFirst();
    }
    const versions: Record<string, number> = {};
    ordinaryPushable.forEach((table: string): void => {
      versions[table] = this.automaticMutationVersions[table] || 1;
    });
    const ordinaryRequest: CloudSyncRequest | null = ordinaryPushable.length === 0 ? null : {
      source: 'automaticPush', direction: 'nativeFirst', tables: snapshotCloudSyncTables(ordinaryPushable)
    };
    const ordinaryJournalRevisions: Record<string, number> =
      this.captureJournalRevisions(ordinaryPushable);
    const pushOrdinary = ordinaryRequest === null
      ? Promise.resolve(this.skippedResult('startup'))
      : this.enqueue(ordinaryRequest).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
        if (!result.ok) { return result; }
        ordinaryPushable.forEach((table: string): void => {
          if (this.tableDeferredByCryptoConflict(table)) { return; }
          this.acknowledgeJournal(table, ordinaryJournalRevisions[table] || 0);
          const currentJournalRevision: number = this.captureJournalRevisions([table])[table] || 0;
          if ((this.automaticMutationVersions[table] || versions[table]) === versions[table] &&
            currentJournalRevision <= 0) { this.clearDirtyTable(table); }
        });
        return result;
      });
    return pushOrdinary.then((ordinaryResult: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
      if (!ordinaryResult.ok) { return Promise.resolve(ordinaryResult); }
      const pushVnc = vncPushable ? this.requestVncStartupPush() : Promise.resolve(this.skippedResult('startup'));
      return pushVnc.then((vncResult: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
        if (!vncResult.ok) { return Promise.resolve(vncResult); }
        return this.requestStartupCloudFirst();
      });
    });
  }

  private async finishStartupPull(
    result: CloudSyncOperationResult,
    initialBootstrap: boolean,
    initialDirty: string[],
    _initialJournalRevisions: Record<string, number>,
    _initialMutationVersions: Record<string, number>,
    restoreBlocked: boolean,
    startupCheckpointStarted: boolean
  ): Promise<CloudSyncOperationResult> {
    let finalResult: CloudSyncOperationResult = result;
    const compatibleTables: string[] =
      cloudFirstCompatibleTablesAfterOptionalFailure(
        'cloudFirst', result.tables, result.failedTables);
    let compatibilityCommitted: boolean =
      !initialBootstrap && compatibleTables.length > 0;
    if (initialBootstrap && !restoreBlocked &&
      startupCheckpointStarted) {
      if (!result.ok) {
        let partialCompleted: boolean = false;
        if (compatibleTables.length > 0 && this.hooks !== null &&
            this.hooks.completeStartupDownloadPartial !== undefined) {
          const compatibleDirty: string[] = initialDirty.filter(
            (table: string): boolean =>
              compatibleTables.indexOf(table) >= 0);
          try {
            partialCompleted = await this.hooks
              .completeStartupDownloadPartial(
                compatibleDirty,
                compatibleTables.slice(),
                result.failedTables.slice());
          } catch (_partialError) {
            partialCompleted = false;
          }
        }
        if (partialCompleted) {
          compatibilityCommitted = true;
        } else if (result.failureKind === 'indeterminate') {
          // P1-21: Do not execute destructive rollback while a timed-out native cloudSync may still mutate RDB.
          finalResult = {
            ok: false,
            source: result.source,
            tables: result.tables.slice(),
            failedTables: mergeCloudSyncTableLists(
              result.tables, result.failedTables),
            rollbackFailed: false,
            failureKind: 'indeterminate',
            progressCode: result.progressCode,
            progressTable: result.progressTable,
            businessErrorCode: result.businessErrorCode
          };
        } else {
          const restored: boolean =
            this.hooks !== null &&
            this.hooks.rollbackStartupDownload !==
              undefined &&
            (await this.hooks.rollbackStartupDownload());
          finalResult = {
            ok: false,
            source: result.source,
            tables: result.tables.slice(),
            failedTables: mergeCloudSyncTableLists(
              result.tables, result.failedTables),
            rollbackFailed: !restored,
            failureKind: result.failureKind,
            progressCode: result.progressCode,
            progressTable: result.progressTable,
            businessErrorCode: result.businessErrorCode
          };
        }
      } else if (this.hooks === null ||
        this.hooks.completeStartupDownload === undefined ||
        !this.hooks.completeStartupDownload(
          initialDirty.slice(), result.tables.slice())) {
        hilog.error(DOMAIN, TAG,
          'startup transfer succeeded but local download finalization failed stage=download_transaction');
        const restored: boolean =
          this.hooks !== null &&
          this.hooks.rollbackStartupDownload !==
            undefined &&
          (await this.hooks.rollbackStartupDownload());
        finalResult = {
          ok: false, source: result.source,
          tables: result.tables.slice(),
          failedTables: initialDirty.slice(),
          rollbackFailed: !restored,
          failureKind: 'local_finalize'
        };
      }
    }
    // P1-18: Quiet crypto-contract conflict deferral skips encrypted tables without rolling back
    // non-crypto tables; do not prematurely mark initial bootstrap completed while crypto tables wait.
    const deferredByCryptoConflict: boolean =
      this.anyTableDeferredByCryptoConflict(result.tables);
    const bootstrapAccepted: boolean =
      (finalResult.ok || compatibilityCommitted) && !deferredByCryptoConflict;
    if (bootstrapAccepted && initialBootstrap &&
      !restoreBlocked) {
      // The record-level reconcile above retains every genuine pre-bootstrap
      // journal entry. Queue those intents only after the authoritative pull
      // has committed, never before.
      for (let i = 0; i < initialDirty.length; i++) {
        if (compatibilityCommitted &&
            compatibleTables.indexOf(initialDirty[i]) < 0) {
          continue;
        }
        if (this.deferredAutomaticTables.indexOf(
          initialDirty[i]) < 0) {
          this.deferredAutomaticTables.push(
            initialDirty[i]);
        }
      }
      if (this.hooks && this.hooks.markCloudBootstrapCompleted &&
        !this.hooks.markCloudBootstrapCompleted()) {
        hilog.error(DOMAIN, TAG,
          'startup local finalization failed stage=bootstrap_marker');
        finalResult = {
          ok: false, source: result.source,
          tables: result.tables.slice(),
          failedTables: result.tables.slice(),
          rollbackFailed: false, failureKind: 'local_finalize'
        };
        compatibilityCommitted = false;
      } else {
        const previousBootstrapCompleted: boolean = this.bootstrapCompleted;
        this.bootstrapCompleted = true;
        if (!this.persistBootstrapCompletion()) {
          // P2-5: Roll back in-memory bootstrapCompleted when durable lifecycle persistence fails.
          this.bootstrapCompleted = previousBootstrapCompleted;
          hilog.error(DOMAIN, TAG,
            'startup local finalization failed stage=lifecycle_persist');
          finalResult = {
            ok: false, source: result.source,
            tables: result.tables.slice(),
            failedTables: result.tables.slice(),
            rollbackFailed: false, failureKind: 'local_finalize'
          };
          compatibilityCommitted = false;
        }
      }
    }
    const startupReady: boolean =
      (finalResult.ok || compatibilityCommitted) &&
      (!initialBootstrap || !deferredByCryptoConflict);
    if (startupReady) {
      this.startupState = 'ready';
      this.bootstrapCompleted = this.bootstrapCompleted || (initialBootstrap && !deferredByCryptoConflict);
    } else {
      this.startupState = 'pending';
    }
    if (this.hooks && this.hooks.setStartupSyncPending) {
      try { this.hooks.setStartupSyncPending(false); } catch (_e) { /* best effort */ }
    }
    if (startupReady) { this.flushDeferredAutomaticPushes(); }
    return finalResult;
  }

  private completeExplicitBootstrap(
    result: CloudSyncOperationResult,
    resolvedTables: string[] = result.tables
  ): CloudSyncOperationResult {
    if (!result.ok) { return result; }
    if (this.restoreResolutionPending()) {
      if (this.durableState === null || !this.hooks ||
        !this.hooks.completeRestoreResolution) {
        return this.restoreResolutionRejected(result);
      }
      const completed: CloudSyncDurableState =
        cloudSyncRestoreResolutionCompleted(
          this.durableState);
      try {
        if (!this.hooks.completeRestoreResolution(
          completed,
          snapshotCloudSyncTables(resolvedTables))) {
          return this.restoreResolutionRejected(result);
        }
      } catch (_error) {
        return this.restoreResolutionRejected(result);
      }
      this.durableState = completed;
      this.bootstrapCompleted = true;
      this.startupState = 'ready';
      if (this.hooks.setStartupSyncPending) {
        try {
          this.hooks.setStartupSyncPending(false);
        } catch (_error) { /* best effort */ }
      }
      this.flushDeferredAutomaticPushes();
      return result;
    }
    if (!this.bootstrapCompleted && this.hooks && this.hooks.markCloudBootstrapCompleted &&
      !this.hooks.markCloudBootstrapCompleted()) {
      hilog.error(DOMAIN, TAG,
        'explicit sync transfer succeeded but bootstrap marker write failed source=' +
        result.source + ' tables=' + result.tables.join(','));
      this.startupState = 'pending';
      return {
        ok: false, source: result.source, tables: result.tables.slice(),
        failedTables: result.tables.slice(), rollbackFailed: false,
        failureKind: 'local_finalize'
      };
    }
    const previousBootstrapCompleted: boolean = this.bootstrapCompleted;
    this.bootstrapCompleted = true;
    if (!this.persistBootstrapCompletion()) {
      // P2-5: Roll back in-memory bootstrapCompleted when durable lifecycle persistence fails.
      this.bootstrapCompleted = previousBootstrapCompleted;
      hilog.error(DOMAIN, TAG,
        'explicit sync transfer succeeded but bootstrap lifecycle persist failed source=' +
        result.source + ' tables=' + result.tables.join(','));
      this.startupState = 'pending';
      return {
        ok: false, source: result.source, tables: result.tables.slice(),
        failedTables: result.tables.slice(), rollbackFailed: false,
        failureKind: 'local_finalize'
      };
    }
    this.startupState = 'ready';
    if (this.hooks && this.hooks.setStartupSyncPending) {
      try { this.hooks.setStartupSyncPending(false); } catch (_e) { /* best effort */ }
    }
    this.flushDeferredAutomaticPushes();
    return result;
  }

  /**
   * Collect all locally dirty tables across both in-memory `dirtyAutomaticTables`
   * and the durable `local_mutation_journal` (F8 / D3 P1-2).
   */
  private collectAllDirtyTables(): string[] {
    const dirty: string[] = this.dirtyAutomaticTables.slice();
    if (this.hooks && this.hooks.pendingMutationTableRevisions) {
      try {
        const revisions: Record<string, number> = this.hooks.pendingMutationTableRevisions();
        const journalTables: string[] = Object.keys(revisions);
        for (let i = 0; i < journalTables.length; i++) {
          const table: string = journalTables[i];
          if ((revisions[table] || 0) > 0 && dirty.indexOf(table) < 0) {
            dirty.push(table);
          }
        }
      } catch (_journalErr) { /* best effort */ }
    }
    return dirty;
  }

  /**
   * F8 / D7: Before a foreground or cloud-event cloud-first pull, push any locally dirty
   * selected tables that satisfy the automatic upload gate so pending local edits cannot be
   * silently overwritten by older cloud rows.
   */
  private pushDirtyTablesBeforeForegroundPull(
    source: 'foreground' | 'cloudEvent' = 'foreground'
  ): Promise<CloudSyncOperationResult> {
    if (!this.bootstrapCompleted || !this.transfersEnabled ||
      !this.automaticUploadAllowed() || this.restorePending ||
      this.restoreUploadBlocked()) {
      return Promise.resolve(this.skippedResult(source));
    }
    const activeSession = ActiveRemoteSessionRegistry.getInstance().getActive();
    if (activeSession !== null && activeSession.protocolConnected) {
      return Promise.resolve(this.skippedResult(source));
    }
    const dirty: string[] = this.collectAllDirtyTables();
    if (dirty.length === 0) {
      return Promise.resolve(this.skippedResult(source));
    }
    const selected: string[] = this.selectedTables();
    const pushable: string[] = dirty.filter((table: string): boolean =>
      (selected.indexOf(table) >= 0 ||
        (table === VNC_CLOUD_TABLE && this.vncPhysicalTableSelected())) &&
      !this.isAutomaticSyncBlocked(table) &&
      !this.selectionReenableBlocked(table) &&
      !this.uploadPausedByReset(table));
    const ordinaryPushable: string[] = pushable.filter((table: string): boolean => table !== VNC_CLOUD_TABLE);
    const vncPushable: boolean = pushable.indexOf(VNC_CLOUD_TABLE) >= 0 &&
      this.vncUploadTables().length > 0;
    if (ordinaryPushable.length === 0 && !vncPushable) {
      return Promise.resolve(this.skippedResult(source));
    }
    const versions: Record<string, number> = {};
    ordinaryPushable.forEach((table: string): void => {
      versions[table] = this.automaticMutationVersions[table] || 1;
    });
    const ordinaryRequest: CloudSyncRequest | null = ordinaryPushable.length === 0 ? null : {
      source: 'automaticPush', direction: 'nativeFirst', tables: snapshotCloudSyncTables(ordinaryPushable)
    };
    const ordinaryJournalRevisions: Record<string, number> =
      this.captureJournalRevisions(ordinaryPushable);
    const pushOrdinary: Promise<CloudSyncOperationResult> = ordinaryRequest === null
      ? Promise.resolve(this.skippedResult(source))
      : this.enqueue(ordinaryRequest).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
        if (!result.ok) { return result; }
        ordinaryPushable.forEach((table: string): void => {
          if (this.tableDeferredByCryptoConflict(table)) { return; }
          this.acknowledgeJournal(table, ordinaryJournalRevisions[table] || 0);
          const currentJournalRevision: number = this.captureJournalRevisions([table])[table] || 0;
          if ((this.automaticMutationVersions[table] || versions[table]) === versions[table] &&
            currentJournalRevision <= 0) { this.clearDirtyTable(table); }
        });
        return result;
      });
    return pushOrdinary.then((ordinaryResult: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
      if (!ordinaryResult.ok) { return Promise.resolve(ordinaryResult); }
      return vncPushable ? this.requestVncStartupPush() : Promise.resolve(this.skippedResult(source));
    });
  }

  requestForegroundPull(): Promise<CloudSyncOperationResult> {
    if (this.startupPull) { return this.startupPull; }
    if (this.startupState !== 'ready') { return this.requestStartupPull(); }
    return this.pushDirtyTablesBeforeForegroundPull('foreground').then(
      (pushResult: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
        if (!pushResult.ok) {
          return Promise.resolve(pushResult);
        }
        return this.requestCloudFirst('foreground').then(
          (result: CloudSyncOperationResult): Promise<CloudSyncOperationResult> =>
            this.requestVncCloudFirst('foreground', result)).then(
          (result: CloudSyncOperationResult): CloudSyncOperationResult =>
            this.flushAfterCloudFirst(result));
      });
  }

  requestCloudEventPull(): Promise<CloudSyncOperationResult> {
    if (this.startupPull) { return this.startupPull; }
    if (this.startupState !== 'ready') { return this.requestStartupPull(); }
    return this.pushDirtyTablesBeforeForegroundPull('cloudEvent').then(
      (pushResult: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
        if (!pushResult.ok) {
          return Promise.resolve(pushResult);
        }
        return this.requestCloudFirst('cloudEvent').then(
          (result: CloudSyncOperationResult): Promise<CloudSyncOperationResult> =>
            this.requestVncCloudFirst('cloudEvent', result)).then(
          (result: CloudSyncOperationResult): CloudSyncOperationResult =>
            this.flushAfterCloudFirst(result));
      });
  }

  /** Startup flushes in finishStartupPull; later pulls release intents deferred by their own apply. */
  private flushAfterCloudFirst(result: CloudSyncOperationResult): CloudSyncOperationResult {
    this.flushDeferredAutomaticPushes();
    return result;
  }

  /** An empty-snapshot decision owns only the confirmed physical tables. */
  requestEmptySnapshotResolution(
    lease: AccountSessionLease, direction: CloudSyncDirection,
    tables: string[], work: EmptySnapshotResolutionWork
  ): Promise<CloudSyncOperationResult> {
    const request: CloudSyncRequest = {
      source: direction === 'nativeFirst' ? 'manualUpload' : 'manualDownload',
      direction,
      tables: tables.filter((table: string, index: number): boolean =>
        table !== '' && tables.indexOf(table) === index),
      resolvingEmptySnapshot: true
    };
    if (request.tables.length === 0 ||
        !accountSessionLeaseEquals(this.currentLease, lease)) {
      return Promise.resolve(this.rejectedResult(request, 'empty_snapshot_changed'));
    }
    return this.enqueue(request, work);
  }

  private emptySnapshotRequestCurrent(
    request: CloudSyncRequest, work: EmptySnapshotResolutionWork
  ): boolean {
    const selected: string[] = this.selection.selectedBusinessTables();
    return !this.restoreResolutionPending() && work.isCurrent() &&
      request.tables.every((table: string): boolean => selected.indexOf(table) >= 0);
  }

  private async executeEmptySnapshotRequest(
    request: CloudSyncRequest, work: EmptySnapshotResolutionWork
  ): Promise<CloudSyncOperationResult> {
    let result: CloudSyncOperationResult = this.skippedResult(request.source);
    for (let i = 0; i < request.tables.length; i++) {
      const table: string = request.tables[i];
      const target: CloudSyncRequest = {
        source: request.source, direction: request.direction, tables: [table]
      };
      if (result.failureKind === 'indeterminate' || result.rollbackFailed) {
        result = combineCloudSyncOperationResults(request.source, result,
          this.rejectedResult(target, result.failureKind));
        continue;
      }
      if (!this.emptySnapshotRequestCurrent(target, work)) {
        result = combineCloudSyncOperationResults(request.source, result,
          this.rejectedResult(target, 'empty_snapshot_changed'));
        continue;
      }
      let outcome: CloudSyncOperationResult;
      try {
        outcome = await work.runTable(table);
      } catch (_error) {
        outcome = this.rejectedResult(target, 'unknown');
      }
      result = combineCloudSyncOperationResults(request.source, result, outcome);
      if (outcome.failureKind === 'indeterminate') { result.failureKind = 'indeterminate'; }
    }
    return result;
  }

  requestManualUpload(
    resolvingEmptySnapshotTables: string[] = [],
    releaseResetBlock: boolean = false
  ): Promise<CloudSyncOperationResult> {
    const base: CloudSyncRequest = this.makeRequest('manualUpload', 'nativeFirst');
    if (resolvingEmptySnapshotTables.length > 0) {
      return Promise.resolve(this.rejectedResult({
        source: 'manualUpload', direction: 'nativeFirst', tables: resolvingEmptySnapshotTables.slice()
      }, 'empty_snapshot_changed'));
    }
    if (!this.transfersEnabled || !this.manualUploadAllowed()) {
      return Promise.resolve(this.rejectedResult(base, 'cloud_service'));
    }
    const resolvingRestore: boolean =
      this.restoreResolutionPending();
    if (!resolvingRestore && !this.runtimeTransferSelectionAvailable()) {
      return Promise.resolve(this.rejectedResult(base, 'no_selection'));
    }
    const restoredTables: string[] | null =
      resolvingRestore
        ? this.restoreTablesForExplicitDecision()
        : [];
    if (restoredTables === null) {
      return Promise.resolve(
        this.restoreResolutionRejected(
          this.rejectedResult(
            base, 'restore_pending')));
    }
    // Tables behind a pending selection re-enable barrier must complete their
    // cloud-first closed loop before any native-first upload, except when the
    // user is deciding restore quarantine for that table. Reset-paused tables
    // are uploaded only when the user
    // explicitly confirmed `releaseResetBlock` (cleared only AFTER upload succeeds).
    const tables: string[] = base.tables.filter(
      (table: string): boolean =>
        (releaseResetBlock || !this.uploadPausedByReset(table)) &&
        (!this.selectionReenableBlocked(table) ||
          (resolvingRestore && restoredTables.indexOf(table) >= 0)));
    const includeVnc: boolean = this.vncPhysicalTableSelected() &&
      !this.isEmptySnapshotSettlementPending(VNC_CLOUD_TABLE) &&
      (releaseResetBlock || !this.uploadPausedByReset(VNC_CLOUD_TABLE)) &&
      (!this.selectionReenableBlocked(VNC_CLOUD_TABLE) ||
        (resolvingRestore && restoredTables.indexOf(VNC_CLOUD_TABLE) >= 0));
    hilog.info(DOMAIN, TAG,
      'manual upload plan ordinary=' + tables.join(',') +
      ' vncSelected=' + this.vncPhysicalTableSelected().toString() +
      ' includeVnc=' + includeVnc.toString() +
      ' restorePending=' + resolvingRestore.toString() +
      ' releaseResetBlock=' + releaseResetBlock.toString());
    // P0-7: Block empty upload plans BEFORE entering enqueueRestoreDecision so a
    // zero-table manual upload can never clear restore quarantine or mark bootstrap done.
    if (tables.length === 0 && !includeVnc) {
      const resetPaused: boolean = !releaseResetBlock &&
        base.tables.some((table: string): boolean =>
          this.uploadPausedByReset(table));
      const allBlocked: CloudSyncOperationResult = {
        ok: false,
        source: 'manualUpload',
        tables: [],
        failedTables: base.tables.slice(),
        rollbackFailed: false,
        failureKind: resetPaused ? 'crypto_reset_pending' :
          (resolvingRestore ? 'no_selection' : 'unknown')
      };
      return Promise.resolve(allBlocked);
    }
    const request: CloudSyncRequest = {
      source: 'manualUpload',
      direction: 'nativeFirst',
      tables
    };
    if (resolvingRestore) {
      return this.enqueueRestoreDecision(
        request,
        includeVnc ? (releaseResetBlock ? this.vncSyncTables() : this.vncUploadTables()) : [],
        restoredTables).then((outcome: CloudSyncOperationResult): CloudSyncOperationResult => {
          if (releaseResetBlock && outcome.ok && this.hooks && this.hooks.releaseCryptoResetUploadBlock) {
            try { this.hooks.releaseCryptoResetUploadBlock(); } catch (_relErr) {}
          }
          return outcome;
        });
    }
    const versions: Record<string, number> = {};
    for (let i = 0; i < request.tables.length; i++) {
      versions[request.tables[i]] = this.automaticMutationVersions[request.tables[i]] || 0;
    }
    const journalRevisions: Record<string, number> = this.captureJournalRevisions(request.tables);
    const finalizeManualUploadOutcome = (outcome: CloudSyncOperationResult): CloudSyncOperationResult => {
      if (releaseResetBlock && outcome.ok && this.hooks && this.hooks.releaseCryptoResetUploadBlock) {
        try { this.hooks.releaseCryptoResetUploadBlock(); } catch (_relErr) {}
      }
      return outcome.ok ? this.completeExplicitBootstrap(outcome, outcome.tables) : outcome;
    };
    const ordinaryPromise: Promise<CloudSyncOperationResult> = request.tables.length === 0
      ? Promise.resolve(this.skippedResult('manualUpload'))
      : this.enqueue(request).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
          for (let i = 0; i < request.tables.length; i++) {
            const table: string = request.tables[i];
            if (result.failedTables.indexOf(table) >= 0) { continue; }
            this.clearAutomaticSyncBlock(table);
            this.acknowledgeJournal(table, journalRevisions[table] || 0);
            const currentJournalRevision: number = this.captureJournalRevisions([table])[table] || 0;
            if ((this.automaticMutationVersions[table] || 0) === versions[table] && currentJournalRevision <= 0) {
              this.clearDirtyTable(table);
            }
          }
          return result;
        });
    return ordinaryPromise.then((result: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
      // The ordinary selector may opt the physical VNC table in, but the
      // VNC request still has to pass through its independent logical scopes.
      // Run it after the ordinary queue item so this explicit operation stays
      // serialized without ever uploading the whole physical table blindly.
      if (includeVnc) {
        return this.requestVncManualUpload(false, false, releaseResetBlock)
          .then((vncResult: CloudSyncOperationResult): CloudSyncOperationResult => {
            const uploadedTables: string[] = snapshotCloudSyncTables(
              result.tables.concat(vncResult.tables));
            const failedTables: string[] = snapshotCloudSyncTables(
              result.failedTables.concat(vncResult.failedTables));
            const firstHasProgress: boolean =
              result.progressCode !== undefined && result.progressCode > 0;
            const secondHasProgress: boolean =
              vncResult.progressCode !== undefined && vncResult.progressCode > 0;
            const combined: CloudSyncOperationResult = {
              ok: failedTables.length === 0 && !result.rollbackFailed &&
                !vncResult.rollbackFailed,
              source: 'manualUpload',
              tables: uploadedTables,
              failedTables,
              rollbackFailed: result.rollbackFailed || vncResult.rollbackFailed,
              failureKind: result.failureKind !== 'none' ? result.failureKind :
                vncResult.failureKind,
              progressCode: firstHasProgress ? result.progressCode :
                (secondHasProgress ? vncResult.progressCode : undefined),
              progressTable: firstHasProgress ? result.progressTable :
                (secondHasProgress ? vncResult.progressTable : undefined),
              businessErrorCode:
                result.businessErrorCode !== undefined && result.businessErrorCode > 0
                  ? result.businessErrorCode
                  : (vncResult.businessErrorCode !== undefined && vncResult.businessErrorCode > 0
                    ? vncResult.businessErrorCode : undefined)
            };
            return finalizeManualUploadOutcome(combined);
          });
      }
      return Promise.resolve(finalizeManualUploadOutcome(result));
    });
  }

  requestManualDownload(): Promise<CloudSyncOperationResult> {
    const request: CloudSyncRequest = this.makeRequest('manualDownload', 'cloudFirst');
    if (!this.transfersEnabled || !this.manualDownloadAllowed()) {
      return Promise.resolve(this.rejectedResult(request, 'cloud_service'));
    }
    const resolvingRestore: boolean =
      this.restoreResolutionPending();
    if (!resolvingRestore && !this.runtimeTransferSelectionAvailable()) {
      return Promise.resolve(this.rejectedResult(request, 'no_selection'));
    }
    const restoredTables: string[] | null =
      resolvingRestore
        ? this.restoreTablesForExplicitDecision()
        : [];
    if (restoredTables === null) {
      return Promise.resolve(
        this.restoreResolutionRejected(
          this.rejectedResult(
            request, 'restore_pending')));
    }
    const includeVnc: boolean = this.vncPhysicalTableSelected() &&
      !this.isEmptySnapshotSettlementPending(VNC_CLOUD_TABLE);
    if (request.tables.length === 0 && !includeVnc) {
      return Promise.resolve(this.rejectedResult(request, 'no_selection'));
    }
    if (resolvingRestore) {
      return this.enqueueRestoreDecision(
        request,
        includeVnc ? this.vncSyncTables() : [],
        restoredTables);
    }
    const versions: Record<string, number> = {};
    for (let i = 0; i < request.tables.length; i++) {
      versions[request.tables[i]] = this.automaticMutationVersions[request.tables[i]] || 0;
    }
    return this.enqueue(request).then((result: CloudSyncOperationResult): Promise<CloudSyncOperationResult> => {
      const compatibleTables: string[] =
        cloudFirstCompatibleTablesAfterOptionalFailure(
          'cloudFirst', result.tables, result.failedTables);
      if (!result.ok && compatibleTables.length === 0) {
        return Promise.resolve(result);
      }
      const completedOrdinary: string[] = result.ok
        ? request.tables.slice() : compatibleTables;
      for (let i = 0; i < completedOrdinary.length; i++) {
        const table: string = completedOrdinary[i];
        this.clearAutomaticSyncBlock(table);
        if ((this.automaticMutationVersions[table] || 0) === versions[table]) { this.clearDirtyTable(table); }
      }
      if (includeVnc) {
        return this.requestVncManualDownload(false).then((vncResult: CloudSyncOperationResult): CloudSyncOperationResult => {
          const combined: CloudSyncOperationResult =
            combineCloudSyncOperationResults(
              'manualDownload', result, vncResult);
          if (!vncResult.ok) {
            // P1-14: A single-table VNC AGC error must not drop explicit bootstrap
            // completion for the already-committed healthy core tables.
            if (completedOrdinary.length > 0) {
              const ordinaryBootstrap: CloudSyncOperationResult =
                this.completeExplicitBootstrap({
                  ok: true,
                  source: 'manualDownload',
                  tables: completedOrdinary.slice(),
                  failedTables: [],
                  rollbackFailed: false,
                  failureKind: 'none'
                }, completedOrdinary);
              if (!ordinaryBootstrap.ok) {
                return combineCloudSyncOperationResults(
                  'manualDownload', combined, ordinaryBootstrap);
              }
            }
            return result.ok ? vncResult : combined;
          }
          const completedTables: string[] = mergeCloudSyncTableLists(
            completedOrdinary, vncResult.tables);
          if (combined.ok) {
            return this.completeExplicitBootstrap(
              combined, resolvingRestore
                ? restoredTables : completedTables);
          }
          const compatibleBootstrap: CloudSyncOperationResult =
            this.completeExplicitBootstrap({
              ok: true,
              source: 'manualDownload',
              tables: completedTables.slice(),
              failedTables: [],
              rollbackFailed: false,
              failureKind: 'none'
            }, completedTables);
          return compatibleBootstrap.ok ? combined :
            combineCloudSyncOperationResults(
              'manualDownload', combined,
              compatibleBootstrap);
        });
      }
      if (result.ok) {
        return Promise.resolve(this.completeExplicitBootstrap(
          result, resolvingRestore
            ? restoredTables : result.tables));
      }
      const compatibleBootstrap: CloudSyncOperationResult =
        this.completeExplicitBootstrap({
          ok: true,
          source: 'manualDownload',
          tables: completedOrdinary.slice(),
          failedTables: [],
          rollbackFailed: false,
          failureKind: 'none'
        }, completedOrdinary);
      return Promise.resolve(compatibleBootstrap.ok ? result :
        combineCloudSyncOperationResults(
          'manualDownload', result,
          compatibleBootstrap));
    });
  }

  private settleRestoreDecisionTables(
    source: 'manualUpload' | 'manualDownload',
    tables: string[],
    versions: Record<string, number>,
    journalRevisions: Record<string, number>
  ): void {
    for (let i = 0; i < tables.length; i++) {
      const table: string = tables[i];
      this.clearAutomaticSyncBlock(table);
      if (source === 'manualUpload') {
        this.acknowledgeJournal(
          table, journalRevisions[table] || 0);
      }
      const currentJournalRevision: number =
        this.captureJournalRevisions(
          [table])[table] || 0;
      if ((this.automaticMutationVersions[table] || 0) ===
        (versions[table] || 0) &&
        (source === 'manualDownload' ||
          currentJournalRevision <= 0)) {
        this.clearDirtyTable(table);
      }
    }
  }

  /**
   * One restore direction is one queue item. Ordinary tables, the independent
   * VNC projection and atomic marker completion therefore share one lease and
   * cannot be interleaved with another upload/download decision.
   */
  private enqueueRestoreDecision(
    ordinaryRequest: CloudSyncRequest,
    vncTables: string[],
    _restoredTables: string[]
  ): Promise<CloudSyncOperationResult> {
    const source: 'manualUpload' |
      'manualDownload' =
      ordinaryRequest.source === 'manualUpload'
        ? 'manualUpload' : 'manualDownload';
    const direction: CloudSyncDirection =
      ordinaryRequest.direction;
    const ordinaryTables: string[] =
      snapshotCloudSyncTables(
        ordinaryRequest.tables);
    const vncRequestTables: string[] =
      snapshotCloudSyncTables(vncTables);
    const allTransferTables: string[] =
      snapshotCloudSyncTables(
        ordinaryTables.concat(
          vncRequestTables));
    const aggregateRequest: CloudSyncRequest = {
      source,
      direction,
      tables: allTransferTables
    };
    if (!this.acceptingRequests ||
      this.currentLease === null ||
      !this.transfersEnabled) {
      return Promise.resolve(
        this.rejectedResult(
          aggregateRequest));
    }
    if (direction === 'nativeFirst' &&
      !this.restoreUploadBarrierOverrideAllowed(
        allTransferTables)) {
      return Promise.resolve(
        this.rejectedResult(
          aggregateRequest,
          'cloud_service'));
    }
    const versions: Record<string, number> = {};
    for (let i = 0;
      i < allTransferTables.length; i++) {
      versions[allTransferTables[i]] =
        this.automaticMutationVersions[
          allTransferTables[i]] || 0;
    }
    const journalRevisions:
      Record<string, number> =
      source === 'manualUpload'
        ? this.captureJournalRevisions(
          allTransferTables)
        : {};
    const lease: AccountSessionLease =
      cloneAccountSessionLease(
        this.currentLease);
    const epoch: number = this.bindingEpoch;
    return new Promise<CloudSyncOperationResult>(
      (resolve: (result:
        CloudSyncOperationResult) => void): void => {
        const run = async (): Promise<void> => {
          const leaseCurrent = (): boolean =>
            this.acceptingRequests &&
            epoch === this.bindingEpoch &&
            accountSessionLeaseEquals(
              this.currentLease, lease);
          if (!leaseCurrent()) {
            resolve(this.rejectedResult(
              aggregateRequest));
            return;
          }
          const legs: CloudSyncRequest[] = [];
          if (ordinaryTables.length > 0) {
            legs.push({
              source, direction,
              tables: ordinaryTables
            });
          }
          if (vncRequestTables.length > 0) {
            legs.push({
              source, direction,
              tables: vncRequestTables
            });
          }
          if (legs.length === 0) {
            resolve(this.rejectedResult(
              aggregateRequest, 'no_selection'));
            return;
          }
          const completedTables: string[] = [];
          for (let i = 0; i < legs.length; i++) {
            if (!this.beginLifecycleOperation(
              legs[i])) {
              resolve(this.rejectedResult(
                legs[i]));
              return;
            }
            const result: CloudSyncOperationResult =
              await this.execute(legs[i]);
            if (!leaseCurrent()) {
              resolve(this.rejectedResult(
                legs[i]));
              return;
            }
            if (!this.finishLifecycleOperation(
              result)) {
              resolve(this.rejectedResult(
                legs[i]));
              return;
            }
            if (result.failureKind ===
              'indeterminate' && this.hooks &&
              this.hooks.settlePendingIndeterminate) {
              this.hooks
                .settlePendingIndeterminate();
            }
            if (!result.ok) {
              resolve(result);
              return;
            }
            this.settleRestoreDecisionTables(
              source, result.tables,
              versions, journalRevisions);
            for (let j = 0;
              j < result.tables.length; j++) {
              if (completedTables.indexOf(
                result.tables[j]) < 0) {
                completedTables.push(
                  result.tables[j]);
              }
            }
          }
          if (!leaseCurrent()) {
            resolve(this.rejectedResult(
              aggregateRequest));
            return;
          }
          const combined: CloudSyncOperationResult = {
            ok: true,
            source,
            tables: completedTables,
            failedTables: [],
            rollbackFailed: false,
            failureKind: 'none'
          };
          // P0-7: Only tables that actually completed transfer may clear their
          // restore quarantine markers; never auto-cover untransferred restoredTables.
          const covered: string[] =
            snapshotCloudSyncTables(completedTables);
          resolve(this.completeExplicitBootstrap(
            combined, covered));
        };
        this.queueTail =
          this.queueTail.then(run, run);
      });
  }

  /**
   * A newly re-enabled table gets an exact cloud-first barrier. CloudStore's
   * durable barrier keeps every native-first path blocked until the caller
   * records this terminal success and completes local promotion.
   */
  requestSelectionReenableCloudFirst(
    table: string
  ): Promise<CloudSyncOperationResult> {
    const request: CloudSyncRequest | null =
      this.selectionReenableRequest(table);
    if (request === null) {
      hilog.warn(DOMAIN, TAG,
        'selection re-enable refused table=' + table +
        ' step=not-selected selected=' + this.selectedTables().join(','));
      return Promise.resolve(this.rejectedResult({
        source: 'selectionReenable',
        direction: 'cloudFirst',
        tables: [table]
      }, 'cloud_service', 'not-selected'));
    }
    return this.enqueue(request);
  }

  /**
   * VNC settings, its durable checkpoint, the required cloud-first and any
   * full before-image rollback occupy one queue item under one account lease.
   * Requests submitted later are appended behind this work and cannot start
   * while a restore is deleting/rebuilding the physical account store.
   */
  runExclusiveVncSelectionMutation(
    work: ExclusiveVncSelectionWork
  ): Promise<boolean> {
    if (!exclusiveVncSelectionAdmissionAllowed(
      this.vncSelectionMutationPending,
      this.restorePending,
      this.acceptingRequests,
      this.currentLease !== null)) {
      return Promise.resolve(false);
    }
    const lease: AccountSessionLease =
      cloneAccountSessionLease(
        this.currentLease as AccountSessionLease);
    const epoch: number = this.bindingEpoch;
    this.vncSelectionMutationPending = true;
    return new Promise<boolean>(
      (resolve: (ok: boolean) => void): void => {
        const run = async (): Promise<void> => {
          if (!this.acceptingRequests ||
            !exclusiveCloudOperationLeaseValid(
              epoch, this.bindingEpoch,
              accountSessionLeaseEquals(
                this.currentLease, lease))) {
            this.vncSelectionMutationPending = false;
            resolve(false);
            return;
          }
          this.exclusiveVncSelectionLease =
            cloneAccountSessionLease(lease);
          try {
            await work(
              cloneAccountSessionLease(lease),
              (table: string):
                Promise<CloudSyncOperationResult> =>
                this
                  .executeExclusiveSelectionCloudFirst(
                    table, lease, epoch));
            resolve(true);
          } catch (err) {
            hilog.error(DOMAIN, TAG,
              'exclusive VNC selection mutation failed: ' +
              JSON.stringify(err));
            resolve(false);
          } finally {
            this.exclusiveVncSelectionLease = null;
            this.vncSelectionMutationPending = false;
          }
        };
        this.queueTail = this.queueTail.then(run, run);
      });
  }

  private selectionReenableRequest(
    table: string
  ): CloudSyncRequest | null {
    let tables: string[] = [];
    if (table === VNC_CLOUD_TABLE) {
      tables = this.vncSyncTables();
    } else {
      tables = this.selectedTables().filter(
        (candidate: string): boolean =>
          candidate === table ||
          (candidate === 'cryptoparams' &&
            table !== 'usersettings'));
    }
    if (tables.indexOf(table) < 0) {
      return null;
    }
    return {
      source: 'selectionReenable',
      direction: 'cloudFirst',
      tables
    };
  }

  private async executeExclusiveSelectionCloudFirst(
    table: string,
    lease: AccountSessionLease,
    epoch: number
  ): Promise<CloudSyncOperationResult> {
    const request: CloudSyncRequest | null =
      this.selectionReenableRequest(table);
    if (request === null ||
      !this.isExclusiveVncSelectionLease(lease) ||
      !exclusiveCloudOperationLeaseValid(
        epoch, this.bindingEpoch, true) ||
      !this.transfersEnabled) {
      return this.rejectedDiagnosed({
        source: 'selectionReenable',
        direction: 'cloudFirst',
        tables: [table]
      }, 'cloud_service', request === null ? 'not-selected' :
        !this.transfersEnabled ? 'transfers-off' : 'account-changed');
    }
    if (!this.beginLifecycleOperation(request)) {
      return this.rejectedDiagnosed(request, 'unknown',
        'phase-' + this.durablePhaseLabel());
    }
    const result: CloudSyncOperationResult =
      await this.execute(request);
    if (!this.isExclusiveVncSelectionLease(lease) ||
      !exclusiveCloudOperationLeaseValid(
        epoch, this.bindingEpoch, true)) {
      return this.rejectedDiagnosed(request, 'unknown', 'account-changed');
    }
    if (!this.finishLifecycleOperation(result)) {
      return this.rejectedDiagnosed(request, 'unknown', 'finish-persist');
    }
    if (result.failureKind === 'indeterminate' &&
      this.hooks &&
      this.hooks.settlePendingIndeterminate) {
      this.hooks.settlePendingIndeterminate();
    }
    return result;
  }

  /** VNC manual operations use the same serialized transfer queue but never
   * inherit the ordinary RDP/RustDesk/SSH selection. */
  requestVncManualUpload(
    finalizeExplicit: boolean = true,
    resolvingEmptySnapshot: boolean = false,
    releaseResetBlock: boolean = false
  ): Promise<CloudSyncOperationResult> {
    const tables: string[] = releaseResetBlock ? this.vncSyncTables() : this.vncUploadTables();
    if (tables.length === 0) { return Promise.resolve(this.skippedResult('manualUpload')); }
    const request: CloudSyncRequest = {
      source: 'manualUpload', direction: 'nativeFirst', tables, resolvingEmptySnapshot
    };
    if (!this.transfersEnabled || !this.manualUploadAllowed(resolvingEmptySnapshot)) {
      return Promise.resolve(this.rejectedResult(request, 'cloud_service'));
    }
    const versions: Record<string, number> = {};
    for (let i = 0; i < tables.length; i++) {
      versions[tables[i]] =
        this.automaticMutationVersions[tables[i]] || 0;
    }
    const journalRevisions: Record<string, number> = this.captureJournalRevisions(tables);
    return this.enqueue(request).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
      if (!result.ok) { return result; }
      for (let i = 0; i < tables.length; i++) {
        this.clearAutomaticSyncBlock(tables[i]);
        this.acknowledgeJournal(tables[i], journalRevisions[tables[i]] || 0);
        const currentJournalRevision: number =
          this.captureJournalRevisions(
            [tables[i]])[tables[i]] || 0;
        if ((this.automaticMutationVersions[tables[i]] || 0) ===
          versions[tables[i]] &&
          currentJournalRevision <= 0) {
          this.clearDirtyTable(tables[i]);
        }
      }
      return finalizeExplicit
        ? this.completeExplicitBootstrap(result, tables)
        : result;
    });
  }

  requestVncManualDownload(
    finalizeExplicit: boolean = true
  ): Promise<CloudSyncOperationResult> {
    const tables: string[] = this.vncSyncTables();
    if (tables.length === 0) { return Promise.resolve(this.skippedResult('manualDownload')); }
    const request: CloudSyncRequest = {
      source: 'manualDownload', direction: 'cloudFirst', tables
    };
    if (!this.transfersEnabled || !this.manualDownloadAllowed()) {
      return Promise.resolve(this.rejectedResult(request, 'cloud_service'));
    }
    const versions: Record<string, number> = {};
    for (let i = 0; i < tables.length; i++) {
      versions[tables[i]] =
        this.automaticMutationVersions[tables[i]] || 0;
    }
    return this.enqueue(request).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
      if (!result.ok) { return result; }
      for (let i = 0; i < tables.length; i++) {
        this.clearAutomaticSyncBlock(tables[i]);
        if ((this.automaticMutationVersions[tables[i]] || 0) ===
          versions[tables[i]]) {
          this.clearDirtyTable(tables[i]);
        }
      }
      return finalizeExplicit
        ? this.completeExplicitBootstrap(result, tables)
        : result;
    });
  }

  requestVncAutomaticPush(recordType: VncRecordType): Promise<CloudSyncOperationResult> {
    if (this.restorePending || this.restoreUploadBlocked()) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    const tables: string[] = this.vncUploadTables();
    if (tables.length === 0) { return Promise.resolve(this.skippedResult('automaticPush')); }
    const version: number = (this.automaticMutationVersions[VNC_CLOUD_TABLE] || 0) + 1;
    this.automaticMutationVersions[VNC_CLOUD_TABLE] = version;
    this.markDirtyTable(VNC_CLOUD_TABLE);
    if (!this.transfersEnabled || !this.automaticUploadAllowed()) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (shouldDeferAutomaticPushDuringBootstrap(this.startupState)) {
      if (this.deferredAutomaticTables.indexOf(VNC_CLOUD_TABLE) < 0) {
        this.deferredAutomaticTables.push(VNC_CLOUD_TABLE);
      }
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (this.isAutomaticSyncBlocked(VNC_CLOUD_TABLE)) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    const journalRevision: number =
      this.captureJournalRevisions([VNC_CLOUD_TABLE])[VNC_CLOUD_TABLE] || 0;
    return this.enqueueAutomaticRequest({
      source: 'automaticPush', direction: 'nativeFirst', tables
    }, VNC_CLOUD_TABLE, version, journalRevision);
  }

  requestVncTableAutomaticPush(forcePhysical: boolean = false): Promise<CloudSyncOperationResult> {
    if (this.restorePending || this.restoreUploadBlocked()) {
      return this.vncAutomaticPushSkipped('restore');
    }
    // A crypto reset may intentionally bypass the logical record-type
    // selection so the reset generation can invalidate every VNC row, but it
    // still must honor the ordinary physical-table selector. The selector is
    // the user's final opt-out from any `vncrecord` transfer.
    if (forcePhysical && !this.vncPhysicalTableSelected()) {
      return this.vncAutomaticPushSkipped('not_selected');
    }
    const tables: string[] = forcePhysical ?
      (this.uploadPausedByReset(VNC_CLOUD_TABLE) ? [] : [VNC_CLOUD_TABLE]) :
      this.vncUploadTables();
    if (tables.length === 0) { return this.vncAutomaticPushSkipped('no_upload_tables'); }
    const version: number = (this.automaticMutationVersions[VNC_CLOUD_TABLE] || 0) + 1;
    this.automaticMutationVersions[VNC_CLOUD_TABLE] = version;
    this.markDirtyTable(VNC_CLOUD_TABLE);
    if (!this.transfersEnabled || !this.automaticUploadAllowed()) {
      if (this.transfersEnabled && this.durableState !== null &&
          shouldDeferAutomaticPushDuringDownload(this.durableState.phase)) {
        if (this.deferredAutomaticTables.indexOf(VNC_CLOUD_TABLE) < 0) {
          this.deferredAutomaticTables.push(VNC_CLOUD_TABLE);
        }
        return this.vncAutomaticPushSkipped('deferred_download');
      }
      return this.vncAutomaticPushSkipped('upload_not_allowed phase=' +
        (this.durableState === null ? 'none' : this.durableState.phase));
    }
    if (shouldDeferAutomaticPushDuringBootstrap(this.startupState)) {
      if (this.deferredAutomaticTables.indexOf(VNC_CLOUD_TABLE) < 0) {
        this.deferredAutomaticTables.push(VNC_CLOUD_TABLE);
      }
      return this.vncAutomaticPushSkipped('deferred_bootstrap');
    }
    // P1-20: Honor table-level automatic sync block (e.g. version_conflict / empty_snapshot / unsafe_payload).
    if (this.isAutomaticSyncBlocked(VNC_CLOUD_TABLE)) {
      return this.vncAutomaticPushSkipped('conflict_blocked');
    }
    const journalRevision: number =
      this.captureJournalRevisions([VNC_CLOUD_TABLE])[VNC_CLOUD_TABLE] || 0;
    return this.enqueueAutomaticRequest({
      source: 'automaticPush', direction: 'nativeFirst', tables
    }, VNC_CLOUD_TABLE, version, journalRevision);
  }

  /** Diagnostic only: VNC deletions (plain-secret purge) must not vanish silently. */
  private vncAutomaticPushSkipped(reason: string): Promise<CloudSyncOperationResult> {
    hilog.info(DOMAIN, TAG, 'vnc automatic push skipped reason=' + reason);
    return Promise.resolve(this.skippedResult('automaticPush'));
  }

  /** Reconcile local VNC projection without fabricating a cloud tombstone. */
  requestVncSelectionReconcile(): Promise<CloudSyncOperationResult> {
    if (this.restorePending || this.restoreUploadBlocked()) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    const tables: string[] = this.vncUploadTables();
    if (tables.length === 0) { return Promise.resolve(this.skippedResult('automaticPush')); }
    const version: number = (this.automaticMutationVersions[VNC_CLOUD_TABLE] || 0) + 1;
    this.automaticMutationVersions[VNC_CLOUD_TABLE] = version;
    this.markDirtyTable(VNC_CLOUD_TABLE);
    if (!this.transfersEnabled || !this.automaticUploadAllowed()) {
      if (this.transfersEnabled && this.durableState !== null &&
          shouldDeferAutomaticPushDuringDownload(this.durableState.phase)) {
        if (this.deferredAutomaticTables.indexOf(VNC_CLOUD_TABLE) < 0) {
          this.deferredAutomaticTables.push(VNC_CLOUD_TABLE);
        }
      }
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (shouldDeferAutomaticPushDuringBootstrap(this.startupState)) {
      if (this.deferredAutomaticTables.indexOf(VNC_CLOUD_TABLE) < 0) {
        this.deferredAutomaticTables.push(VNC_CLOUD_TABLE);
      }
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    // P1-20: Respect automatic sync block on VNC selection reconcile pushes too.
    if (this.isAutomaticSyncBlocked(VNC_CLOUD_TABLE)) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    const journalRevision: number =
      this.captureJournalRevisions([VNC_CLOUD_TABLE])[VNC_CLOUD_TABLE] || 0;
    return this.enqueueAutomaticRequest({ source: 'automaticPush', direction: 'nativeFirst',
      tables }, VNC_CLOUD_TABLE, version, journalRevision);
  }

  requestAutomaticPush(table: string): Promise<CloudSyncOperationResult> {
    if (table === VNC_CLOUD_TABLE) { return this.requestVncTableAutomaticPush(); }
    const selected: string[] = this.selectedTables();
    if (selected.indexOf(table) < 0 || this.restorePending || this.restoreUploadBlocked()) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    const version: number = (this.automaticMutationVersions[table] || 0) + 1;
    this.automaticMutationVersions[table] = version;
    this.markDirtyTable(table);
    // P1-20: Defer bootstrap/download-phase mutations BEFORE rejecting on !automaticUploadAllowed(),
    // so first-launch edits and post-pull repair scrubs are queued instead of silently dropped.
    if (this.transfersEnabled && shouldDeferAutomaticPushDuringBootstrap(this.startupState)) {
      if (this.deferredAutomaticTables.indexOf(table) < 0) {
        this.deferredAutomaticTables.push(table);
      }
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (this.transfersEnabled && this.durableState !== null &&
        shouldDeferAutomaticPushDuringDownload(this.durableState.phase)) {
      if (this.deferredAutomaticTables.indexOf(table) < 0) {
        this.deferredAutomaticTables.push(table);
      }
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (!this.transfersEnabled || !this.automaticUploadAllowed()) {
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (this.isAutomaticSyncBlocked(table)) {
      hilog.warn(DOMAIN, TAG, 'automatic push blocked after cloud conflict table=' + table);
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    if (this.uploadPausedByReset(table)) {
      hilog.info(DOMAIN, TAG, 'automatic push paused after a forgotten-password reset table=' + table);
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    const activeSession = ActiveRemoteSessionRegistry.getInstance().getActive();
    if (activeSession !== null && activeSession.protocolConnected) {
      if (this.deferredAutomaticTables.indexOf(table) < 0) {
        this.deferredAutomaticTables.push(table);
      }
      hilog.info(DOMAIN, TAG, 'defer automatic push during remote session table=' + table);
      return Promise.resolve(this.skippedResult('automaticPush'));
    }
    for (let i = 0; i < this.pendingAutomaticTables.length; i++) {
      if (coalesceAutomaticPush(this.pendingAutomaticTables[i], table)) {
        hilog.info(DOMAIN, TAG, 'coalesce latest mutation for table=' + table);
        return Promise.resolve(this.skippedResult('automaticPush'));
      }
    }
    // Sensitive selected tables always carry their cryptographic parameters first.
    // The snapshot is fixed now, so later selection changes cannot split this pair.
    // Paused reset tables (only sensitive tables and cryptoparams) are left
    // out; a non-sensitive table never needs cryptoparams to upload.
    const tables: string[] = selected.filter((candidate: string): boolean =>
      (candidate === 'cryptoparams' || candidate === table) &&
        !this.uploadPausedByReset(candidate)
    );
    const journalRevision: number = this.captureJournalRevisions([table])[table] || 0;
    return this.enqueueAutomaticRequest({ source: 'automaticPush', direction: 'nativeFirst', tables },
      table, version, journalRevision);
  }

  /** Flushes mutations collected while audio/video had priority. */
  flushDeferredAutomaticPushes(): void {
    if (this.startupState !== 'ready') { return; }
    const activeSession = ActiveRemoteSessionRegistry.getInstance().getActive();
    if (activeSession !== null && activeSession.protocolConnected) { return; }
    const tables: string[] = this.deferredAutomaticTables.slice();
    this.deferredAutomaticTables = [];
    for (let i = 0; i < tables.length; i++) {
      this.requestAutomaticPush(tables[i]);
    }
  }

  private enqueueAutomaticRequest(request: CloudSyncRequest, retryKey: string,
    completedVersion: number = this.automaticMutationVersions[retryKey] || 1,
    coveredJournalRevision: number = this.captureJournalRevisions([retryKey])[retryKey] || 0): Promise<CloudSyncOperationResult> {
    for (let i = 0; i < this.pendingAutomaticTables.length; i++) {
      if (coalesceAutomaticPush(this.pendingAutomaticTables[i], retryKey)) {
        return Promise.resolve(this.skippedResult('automaticPush'));
      }
    }
    this.pendingAutomaticTables.push(retryKey);
    return this.enqueue(request).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
      const index: number = this.pendingAutomaticTables.indexOf(retryKey);
      if (index >= 0) { this.pendingAutomaticTables.splice(index, 1); }
      if (result.ok) {
        // P1-18: If the push was quietly held back by a crypto-contract conflict,
        // keep the mutation journal and dirty flag intact so resolution uploads it.
        if (this.tableDeferredByCryptoConflict(retryKey)) {
          this.automaticRetryAttempts[retryKey] = 0;
          this.removeAutomaticRetry(retryKey);
          return result;
        }
        this.automaticRetryAttempts[retryKey] = 0;
        this.removeAutomaticRetry(retryKey);
        this.acknowledgeJournal(retryKey, coveredJournalRevision);
        const latestVersion: number = this.automaticMutationVersions[retryKey] || completedVersion;
        if (shouldReplayAutomaticPush(completedVersion, latestVersion)) {
          const tables: string[] = this.tablesForAutomaticRetry(retryKey);
          this.enqueueAutomaticRequest({ source: 'automaticPush', direction: 'nativeFirst', tables },
            retryKey, latestVersion, this.captureJournalRevisions([retryKey])[retryKey] || 0);
        } else {
          const currentJournalRevision: number = this.captureJournalRevisions([retryKey])[retryKey] || 0;
          if (currentJournalRevision <= 0) { this.clearDirtyTable(retryKey); }
        }
      } else {
        if (shouldBlockAutomaticRetry(result.failureKind)) {
          this.blockAutomaticSyncTable(retryKey);
          this.removeAutomaticRetry(retryKey);
          hilog.warn(DOMAIN, TAG, 'automatic retry blocked table=' + retryKey +
            ' failure=' + result.failureKind);
        } else {
          const attempt: number = (this.automaticRetryAttempts[retryKey] || 0) + 1;
          this.automaticRetryAttempts[retryKey] = attempt;
          this.persistAutomaticRetry(request, result.failedTables, attempt);
        }
      }
      return result;
    });
  }

  /** Queue a database restore without allowing a concurrent cloud operation. */
  runExclusiveRestore(work: () => Promise<boolean>, restorePrimary: boolean = true): Promise<boolean> {
    if (this.restorePending || !this.acceptingRequests ||
      this.currentLease === null) { return Promise.resolve(false); }
    const lease: AccountSessionLease = cloneAccountSessionLease(this.currentLease);
    const epoch: number = this.bindingEpoch;
    const lifecycleBeforeRestore: CloudSyncDurableState | null =
      !restorePrimary || this.durableState === null ? null :
        cloneCloudSyncDurableState(this.durableState);
    if (restorePrimary && this.durableState !== null) {
      const quarantined: CloudSyncDurableState =
        cloudSyncRestoreQuarantined(this.durableState);
      if (!this.persistDurableCandidate(quarantined)) {
        return Promise.resolve(false);
      }
    }
    this.restorePending = true;
    if (this.hooks) { this.hooks.setRestorePending(true); }
    const releaseQuarantine = (): boolean => {
      if (lifecycleBeforeRestore === null) { return true; }
      if (this.durableState === null) { return false; }
      const released: CloudSyncDurableState = cloudSyncRestoreReleased(
        this.durableState, lifecycleBeforeRestore);
      return this.persistDurableCandidate(released);
    };
    const run = async (): Promise<boolean> => {
      if (!this.acceptingRequests || epoch !== this.bindingEpoch ||
        !accountSessionLeaseEquals(this.currentLease, lease)) {
        return false;
      }
      let restored: boolean = false;
      try {
        restored = await work();
      } catch (_workError) {
        // P2-2: Release restore_quarantine if work() throws so the device is never stranded.
        if (epoch === this.bindingEpoch &&
          accountSessionLeaseEquals(this.currentLease, lease)) {
          releaseQuarantine();
        }
        return false;
      }
      if (epoch !== this.bindingEpoch ||
        !accountSessionLeaseEquals(this.currentLease, lease)) {
        return false;
      }
      if (!restorePrimary) { return restored; }
      if (restored) {
        // P2-2: Only retain restore_quarantine when cloud-synced tables were actually quarantined.
        // Restores that only touched device-local data (e.g. Moonlight-only or dynamicLanHosts-only)
        // must release restore_quarantine immediately so ordinary cloud sync stays healthy.
        const cloudQuarantined: boolean = !this.hooks ||
          !this.hooks.hasPendingCloudRestoreQuarantine
            ? true
            : this.hooks.hasPendingCloudRestoreQuarantine();
        if (!cloudQuarantined) {
          if (!releaseQuarantine()) { return false; }
          return true;
        }
        if (!this.clearAllDirtyIntents()) { return false; }
      } else if (!releaseQuarantine()) {
        return false;
      }
      return restored;
    };
    return new Promise<boolean>((resolve: (value: boolean) => void): void => {
      const execute = async (): Promise<void> => {
        try {
          resolve(await run());
        } catch (_error) {
          resolve(false);
        } finally {
          if (epoch === this.bindingEpoch && accountSessionLeaseEquals(this.currentLease, lease)) {
            this.restorePending = false;
            if (this.hooks) { this.hooks.setRestorePending(false); }
          }
        }
      };
      this.queueTail = this.queueTail.then(execute, execute);
    });
  }

  pendingTableCount(): number {
    return this.pendingAutomaticTables.length;
  }

  private requestCloudFirst(source: CloudSyncSource): Promise<CloudSyncOperationResult> {
    if (!this.transfersEnabled) {
      return Promise.resolve(this.rejectedResult(
        this.makeRequest(source, 'cloudFirst'), 'cloud_service'));
    }
    if (source !== 'manualDownload' && this.restoreUploadBlocked()) {
      return Promise.resolve(this.skippedResult(source));
    }
    if (!this.runtimeTransferSelectionAvailable() &&
        !this.restoreResolutionPending()) {
      return Promise.resolve(this.rejectedResult(
        this.makeRequest(source, 'cloudFirst'), 'no_selection'));
    }
    if (this.pendingPull) { return this.pendingPull; }
    const request: CloudSyncRequest = this.makeRequest(source, 'cloudFirst');
    if (request.tables.length === 0) {
      return Promise.resolve(this.skippedResult(source));
    }
    this.pendingPull = this.enqueue(request).then((result: CloudSyncOperationResult): CloudSyncOperationResult => {
      this.pendingPull = null;
      return result;
    }, (): CloudSyncOperationResult => {
      this.pendingPull = null;
      return {
        ok: false, source, tables: request.tables, failedTables: request.tables.slice(),
        rollbackFailed: false, failureKind: 'unknown'
      };
    });
    return this.pendingPull;
  }

  private makeRequest(source: CloudSyncSource, direction: CloudSyncDirection): CloudSyncRequest {
    const eligible = this.selection.selectedBusinessTables().filter((table: string): boolean =>
      !this.isEmptySnapshotSettlementPending(table));
    let tables: string[] = snapshotCloudSyncTables(eligible).filter((table: string): boolean =>
      table !== VNC_CLOUD_TABLE && !this.isEmptySnapshotSettlementPending(table));
    // A conflict-blocked table must not be pulled automatically either.  An
    // explicit manual upload/download is the only operation allowed to
    // resolve that table and clear its durable block.
    if (direction === 'cloudFirst' && source !== 'manualDownload') {
      tables = tables.filter((table: string): boolean => !this.isAutomaticSyncBlocked(table));
    }
    // D3 P1-2 (F8): Never execute automatic foreground/cloudEvent SYNC_MODE_CLOUD_FIRST
    // over a table that still has unpushed local mutations (e.g., active remote session,
    // recovery_required, or deferred automatic push). Tables paused by a forgotten-password
    // reset remain eligible for cloud download recovery.
    if (direction === 'cloudFirst' && (source === 'foreground' || source === 'cloudEvent')) {
      const stillDirty: string[] = this.collectAllDirtyTables();
      if (stillDirty.length > 0) {
        tables = tables.filter((table: string): boolean =>
          stillDirty.indexOf(table) < 0 || this.uploadPausedByReset(table));
      }
    }
    return { source, direction, tables };
  }

  private selectedTables(): string[] {
    // `vncrecordv2` is visible in the ordinary selector and is transferred by
    // the VNC path so encrypted rows can include cryptoparams when required.
    // There is no longer a second logical-scope selector.
    return snapshotCloudSyncTables(this.selection.selectedBusinessTables())
      .filter((table: string): boolean => table !== VNC_CLOUD_TABLE);
  }

  private vncPhysicalTableSelected(): boolean {
    return this.selection.selectedBusinessTables().indexOf(VNC_CLOUD_TABLE) >= 0;
  }

  private runtimeTransferSelectionAvailable(): boolean {
    return this.selectedTables().length > 0 ||
      this.vncPhysicalTableSelected();
  }

  private vncSyncTables(): string[] {
    if (!this.vncPhysicalTableSelected() || this.isEmptySnapshotSettlementPending(VNC_CLOUD_TABLE)) { return []; }
    const result: string[] = [];
    if (this.vncSelection.needsCrypto(DataCrypto.getInstance().isSetupComplete()) &&
        !this.isEmptySnapshotSettlementPending('cryptoparams')) {
      result.push('cryptoparams');
    }
    result.push(VNC_CLOUD_TABLE);
    return result;
  }

  /**
   * The ordinary physical-table selection controls VNC transfer. A locked
   * device keeps encrypted secret rows opaque; it never replaces them with an
   * empty local projection.
   */
  private vncUploadTables(): string[] {
    if (this.uploadPausedByReset(VNC_CLOUD_TABLE)) { return []; }
    return this.vncSyncTables().filter((table: string): boolean =>
      !this.uploadPausedByReset(table));
  }

  private tablesForAutomaticRetry(retryKey: string): string[] {
    if (this.selectionReenableBlocked(retryKey) || this.uploadPausedByReset(retryKey)) {
      return [];
    }
    if (retryKey === VNC_CLOUD_TABLE) { return this.vncUploadTables(); }
    const selected: string[] = this.selectedTables();
    return selected.filter((candidate: string): boolean =>
      (candidate === 'cryptoparams' || candidate === retryKey) &&
        !this.uploadPausedByReset(candidate));
  }

  /** See CloudSyncCoordinatorHooks.cryptoResetUploadBlocked; unreadable counts as paused. */
  private uploadPausedByReset(table: string): boolean {
    if (!this.hooks || !this.hooks.cryptoResetUploadBlocked) { return false; }
    try {
      return this.hooks.cryptoResetUploadBlocked(table);
    } catch (_error) {
      return true;
    }
  }

  private requestVncStartupPush(): Promise<CloudSyncOperationResult> {
    if (this.restoreUploadBlocked() ||
      this.isAutomaticSyncBlocked(VNC_CLOUD_TABLE) ||
      this.selectionReenableBlocked(
        VNC_CLOUD_TABLE)) {
      return Promise.resolve(this.skippedResult('startup'));
    }
    const tables: string[] = this.vncUploadTables();
    if (tables.length === 0) { return Promise.resolve(this.skippedResult('startup')); }
    const version: number = this.automaticMutationVersions[VNC_CLOUD_TABLE] || 1;
    const journalRevision: number =
      this.captureJournalRevisions([VNC_CLOUD_TABLE])[VNC_CLOUD_TABLE] || 0;
    return this.enqueueAutomaticRequest({ source: 'automaticPush', direction: 'nativeFirst',
      tables }, VNC_CLOUD_TABLE, version, journalRevision);
  }

  private requestVncCloudFirst(source: 'startup' | 'foreground' | 'cloudEvent',
    previous: CloudSyncOperationResult): Promise<CloudSyncOperationResult> {
    const compatibleTables: string[] =
      cloudFirstCompatibleTablesAfterOptionalFailure(
        'cloudFirst', previous.tables, previous.failedTables);
    if (!previous.ok && compatibleTables.length === 0) {
      return Promise.resolve(previous);
    }
    // D3 P1-1: Never run automatic cloudFirst pull on a conflict/D2-blocked VNC table.
    if (this.isAutomaticSyncBlocked(VNC_CLOUD_TABLE)) {
      return Promise.resolve(previous);
    }
    // D3 P1-2 (F8): Never overwrite still-dirty VNC local edits on foreground/cloudEvent pull
    // (unless VNC upload is paused by a forgotten-password reset where cloud download is recovery).
    if ((source === 'foreground' || source === 'cloudEvent') &&
      !this.uploadPausedByReset(VNC_CLOUD_TABLE) &&
      this.collectAllDirtyTables().indexOf(VNC_CLOUD_TABLE) >= 0) {
      return Promise.resolve(previous);
    }
    const tables: string[] = this.vncSyncTables();
    if (tables.length === 0) { return Promise.resolve(previous); }
    return this.enqueue({ source, direction: 'cloudFirst', tables })
      .then((vnc: CloudSyncOperationResult): CloudSyncOperationResult =>
        combineCloudSyncOperationResults(source, previous, vnc));
  }

  private selectionReenableBlocked(
    table: string
  ): boolean {
    if (!this.hooks ||
      !this.hooks.selectionReenableBlocked) {
      return false;
    }
    try {
      return this.hooks.selectionReenableBlocked(table);
    } catch (_error) {
      return true;
    }
  }

  private skippedResult(source: CloudSyncSource): CloudSyncOperationResult {
    return { ok: true, source, tables: [], failedTables: [], rollbackFailed: false, failureKind: 'none' };
  }

  private enqueue(
    request: CloudSyncRequest, emptySnapshotWork?: EmptySnapshotResolutionWork
  ): Promise<CloudSyncOperationResult> {
    recordDiagnosticEvent('data.cloud_sync', 'cloud_sync_requested', 'started',
      0, 0, diagnosticCloudRequestCode(request), 0, request.tables.length);
    if (!this.acceptingRequests || this.currentLease === null ||
      !this.transfersEnabled) {
      return Promise.resolve(this.rejectedDiagnosed(request, 'unknown',
        !this.acceptingRequests ? 'not-accepting' :
          this.currentLease === null ? 'no-account' : 'transfers-off'));
    }
    if (request.direction === 'nativeFirst' &&
      request.tables.some(
        (table: string): boolean =>
          this.selectionReenableBlocked(table)) &&
      !(request.source === 'manualUpload' &&
        request.resolvingEmptySnapshot === true) &&
      !(request.source === 'manualUpload' &&
        this.restoreResolutionPending() &&
        this.restoreUploadBarrierOverrideAllowed(
          request.tables))) {
      return Promise.resolve(
        this.rejectedResult(request, 'cloud_service'));
    }
    const lease: AccountSessionLease = cloneAccountSessionLease(this.currentLease);
    const epoch: number = this.bindingEpoch;
    return new Promise<CloudSyncOperationResult>((resolve: (result: CloudSyncOperationResult) => void): void => {
      const run = async (): Promise<void> => {
        if (!this.acceptingRequests || epoch !== this.bindingEpoch ||
          !accountSessionLeaseEquals(this.currentLease, lease)) {
          resolve(this.rejectedDiagnosed(request, 'unknown',
            !this.acceptingRequests ? 'not-accepting' : 'account-changed'));
          return;
        }
        if (emptySnapshotWork !== undefined &&
            !this.emptySnapshotRequestCurrent(request, emptySnapshotWork)) {
          resolve(this.rejectedResult(request, this.restoreResolutionPending()
            ? 'restore_pending' : 'empty_snapshot_changed'));
          return;
        }
        if (!this.beginLifecycleOperation(request)) {
          resolve(this.rejectedDiagnosed(request, 'unknown',
            'phase-' + this.durablePhaseLabel()));
          return;
        }
        const result: CloudSyncOperationResult = await this.execute(request, emptySnapshotWork);
        if (epoch !== this.bindingEpoch ||
          !accountSessionLeaseEquals(this.currentLease, lease)) {
          resolve(this.rejectedDiagnosed(request, 'unknown', 'account-changed'));
          return;
        }
        if (!this.finishLifecycleOperation(result)) {
          resolve(this.rejectedDiagnosed(request, 'unknown', 'finish-persist'));
          return;
        }
        if (emptySnapshotWork !== undefined) {
          this.finishEmptySnapshotRequest(request, result);
        }
        if (result.failureKind === 'indeterminate' &&
          this.hooks && this.hooks.settlePendingIndeterminate) {
          this.hooks.settlePendingIndeterminate();
        }
        resolve(result);
      };
      this.queueTail = this.queueTail.then(run, run);
    });
  }

  private durablePhaseLabel(): string {
    return this.durableState === null ? 'none' : this.durableState.phase;
  }

  /** Rejection that also names why; selection re-enable refusals are logged
   * because the page otherwise only shows one generic message. */
  private rejectedDiagnosed(request: CloudSyncRequest,
    failureKind: CloudSyncFailureKind, failureStep: string): CloudSyncOperationResult {
    if (request.source === 'selectionReenable') {
      hilog.warn(DOMAIN, TAG, 'selection re-enable refused tables=' +
        request.tables.join(',') + ' step=' + failureStep +
        ' phase=' + this.durablePhaseLabel());
    }
    return this.rejectedResult(request, failureKind, failureStep);
  }

  private rejectedResult(request: CloudSyncRequest,
    failureKind: CloudSyncFailureKind = 'unknown',
    failureStep?: string): CloudSyncOperationResult {
    recordDiagnosticEvent('data.cloud_sync', 'cloud_sync_skipped',
      failureKind === 'no_selection' || failureKind === 'restore_pending' ? 'skipped' : 'failed',
      0, 0, diagnosticCloudFailureCode(failureKind), 0, request.tables.length);
    return {
      ok: false,
      source: request.source,
      tables: request.tables.slice(),
      failedTables: request.tables.slice(),
      rollbackFailed: false,
      failureKind,
      failureStep
    };
  }

  private finishEmptySnapshotRequest(
    request: CloudSyncRequest, result: CloudSyncOperationResult
  ): void {
    const settled: string[] = result.tables.filter((table: string): boolean =>
      result.failedTables.indexOf(table) < 0);
    this.finishRecoveredEmptySnapshotTables(settled);
    if (request.direction === 'cloudFirst' && settled.length > 0 && this.onCloudFirstApplied) {
      try { this.onCloudFirstApplied(settled, request.source); } catch (_error) {}
    }
  }

  finishRecoveredEmptySnapshotTables(tables: string[]): void {
    for (let i = 0; i < tables.length; i++) {
      const table: string = tables[i];
      if (!this.selectionReenableBlocked(table) && !this.uploadPausedByReset(table)) {
        this.clearAutomaticSyncBlock(table);
        this.automaticRetryAttempts[table] = 0;
      }
      if ((this.captureJournalRevisions([table])[table] || 0) <= 0) {
        this.clearDirtyTable(table);
      }
    }
  }

  private async execute(
    request: CloudSyncRequest, emptySnapshotWork?: EmptySnapshotResolutionWork
  ): Promise<CloudSyncOperationResult> {
    const tracksCloudDownload: boolean = request.direction === 'cloudFirst' &&
      this.hooks !== null && this.hooks.setCloudDownloadPending !== undefined;
    if (tracksCloudDownload && this.hooks && this.hooks.setCloudDownloadPending) {
      this.hooks.setCloudDownloadPending(true, emptySnapshotWork !== undefined);
    }
    recordDiagnosticEvent('data.cloud_sync', 'cloud_sync_started', 'started',
      0, 0, diagnosticCloudRequestCode(request), 0, request.tables.length);
    const startedAtMs: number = Date.now();
    try {
      const result: CloudSyncOperationResult = emptySnapshotWork !== undefined
        ? await this.executeEmptySnapshotRequest(request, emptySnapshotWork)
        : await executeCloudSyncRequest(
          request,
          this.executor,
          this.hooks,
          (tables: string[], source?: CloudSyncSource): void => {
            if (this.onCloudFirstApplied) { this.onCloudFirstApplied(tables, source); }
          }
        );
      const durationMs: number = Math.max(0, Date.now() - startedAtMs);
      const diagProgressCode: number =
        result.progressCode !== undefined && Number.isSafeInteger(result.progressCode) &&
        result.progressCode > 0 ? result.progressCode : 0;
      const diagBusinessErrorCode: number =
        result.businessErrorCode !== undefined && Number.isSafeInteger(result.businessErrorCode) &&
        result.businessErrorCode > 0 ? result.businessErrorCode : 0;
      recordDiagnosticEvent('data.cloud_sync', 'cloud_sync_completed',
        result.ok ? 'succeeded' : 'failed', 0, diagProgressCode,
        diagnosticCloudFailureCode(result.failureKind), durationMs,
        result.failedTables.length, diagBusinessErrorCode);
      return result;
    } finally {
      if (tracksCloudDownload && this.hooks && this.hooks.setCloudDownloadPending) {
        this.hooks.setCloudDownloadPending(false, emptySnapshotWork !== undefined);
      }
    }
  }

  private restoreRetryRecord(): void {
    if (this.durableState === null || this.retryTimer >= 0) { return; }
    const records: CloudSyncRetryRecord[] = this.durableState.retryRecords;
    for (let i = 0; i < records.length; i++) {
      if (!isAutomaticRetryRecord(records[i])) { continue; }
      this.retryRecords = upsertAutomaticRetryRecord(this.retryRecords, records[i]);
      this.automaticRetryAttempts[automaticRetryKey(records[i])] = records[i].attempt;
    }
    this.scheduleRetryTimer();
  }

  private restoreDirtyTables(): void {
    if (this.durableState === null) { return; }
    const values: string[] = this.durableState.dirtyTables;
    for (let i = 0; i < values.length; i++) {
      if (this.dirtyAutomaticTables.indexOf(values[i]) < 0) {
        this.dirtyAutomaticTables.push(values[i]);
        this.automaticMutationVersions[values[i]] = 1;
      }
    }
  }

  private restoreConflictTables(): void {
    if (this.durableState === null) { return; }
    const values: string[] = this.durableState.conflictTables;
    for (let i = 0; i < values.length; i++) {
      if (values[i] !== '' && this.blockedAutomaticTables.indexOf(values[i]) < 0) {
        this.blockedAutomaticTables.push(values[i]);
      }
    }
  }

  private writeConflictTables(): void {
    if (!this.syncDurableIntents()) {
      hilog.error(DOMAIN, TAG, 'write conflict tables failed');
    }
  }

  private isEmptySnapshotSettlementPending(table: string): boolean {
    return this.hooks !== null && this.hooks.emptySnapshotSettlementPending !== undefined &&
      this.hooks.emptySnapshotSettlementPending(table);
  }

  private isAutomaticSyncBlocked(table: string): boolean {
    return this.blockedAutomaticTables.indexOf(table) >= 0 ||
      (this.hooks !== null && this.hooks.emptySnapshotBlocked !== undefined &&
        this.hooks.emptySnapshotBlocked(table));
  }

  cryptoSyncWaiting(): boolean {
    if (this.durableState !== null && this.durableState.lastFailureKind === 'crypto_waiting') {
      return true;
    }
    return this.hooks !== null && this.hooks.hasCryptoWaitingTables !== undefined &&
      this.hooks.hasCryptoWaitingTables();
  }

  private tableDeferredByCryptoConflict(table: string): boolean {
    if (table === '' || !this.hooks || !this.hooks.wasTableDeferredByCryptoConflict) {
      return false;
    }
    try {
      return this.hooks.wasTableDeferredByCryptoConflict(table);
    } catch (_err) {
      return false;
    }
  }

  private anyTableDeferredByCryptoConflict(tables: string[]): boolean {
    for (let i = 0; i < tables.length; i++) {
      if (this.tableDeferredByCryptoConflict(tables[i])) { return true; }
    }
    return false;
  }

  clearAutomaticSyncBlocksForTables(tables: string[]): void {
    for (let i = 0; i < tables.length; i++) {
      this.clearAutomaticSyncBlock(tables[i]);
      this.automaticRetryAttempts[tables[i]] = 0;
    }
  }

  private cryptoDependentTables(): string[] {
    const tables: string[] = this.selectedTables().filter(
      (table: string): boolean => cloudTableDependsOnCryptoParams(table));
    if (tables.indexOf(VNC_CLOUD_TABLE) < 0) { tables.push(VNC_CLOUD_TABLE); }
    return tables;
  }

  /**
   * After an unlock: lift a block the last operation left only because a secret
   * was in the clear, once that table is safe (conflicts and tombstones keep
   * theirs), and push only tables that really have pending local changes.
   */
  retryAfterCryptoUnlock(tableIsSafe: (table: string) => boolean): void {
    if (this.durableState === null || !this.acceptingRequests) { return; }
    const lastFailure: CloudSyncFailureKind = this.durableState.lastFailureKind;
    const failed: string[] = this.durableState.failedTables;
    let released: boolean = false;
    if (lastFailure === 'unsafe_payload') {
      for (let i = 0; i < failed.length; i++) {
        if (cloudTableDependsOnCryptoParams(failed[i]) &&
          this.isAutomaticSyncBlocked(failed[i]) && tableIsSafe(failed[i])) {
          this.clearAutomaticSyncBlock(failed[i]);
          released = true;
        }
      }
    }
    const ignored = (_result: CloudSyncOperationResult): void => {};
    const tables: string[] = this.cryptoDependentTables();
    const pushPromises: Array<Promise<CloudSyncOperationResult>> = [];
    for (let i = 0; i < tables.length; i++) {
      this.automaticRetryAttempts[tables[i]] = 0;
      if (!this.isAutomaticSyncBlocked(tables[i]) &&
        (this.captureJournalRevisions([tables[i]])[tables[i]] || 0) > 0) {
        pushPromises.push(this.requestAutomaticPush(tables[i]));
      }
    }
    if (released || lastFailure === 'crypto_waiting') {
      // D3 P2-1: Only trigger cloudEvent pull AFTER all preceding pushes succeed.
      if (pushPromises.length === 0) {
        this.requestCloudEventPull().then(ignored, (): void => {});
      } else {
        void Promise.all(pushPromises).then((results: CloudSyncOperationResult[]): void => {
          if (results.every((r: CloudSyncOperationResult): boolean => r.ok)) {
            this.requestCloudEventPull().then(ignored, (): void => {});
          }
        }, (): void => {});
      }
    }
  }

  /**
   * A parameter conflict was just resolved, so everything it held runs now.
   * Keeping the local password pushes first so the cloud takes it; joining the
   * cloud's pulls first so the cloud's rows win over stale local ones.
   */
  resyncAfterCryptoContractChange(pushFirst: boolean): void {
    const ignored = (_result: CloudSyncOperationResult): void => {};
    // P1-18: Clear stale table blocks once the user explicitly resolves the crypto conflict.
    const affectedTables: string[] = ['cryptoparams'].concat(this.cryptoDependentTables());
    this.clearAutomaticSyncBlocksForTables(affectedTables);
    const pushAll = (): Array<Promise<CloudSyncOperationResult>> => {
      const tables: string[] = ['cryptoparams'].concat(this.cryptoDependentTables());
      const promises: Array<Promise<CloudSyncOperationResult>> = [];
      for (let i = 0; i < tables.length; i++) {
        this.automaticRetryAttempts[tables[i]] = 0;
        promises.push(this.requestAutomaticPush(tables[i]));
      }
      return promises;
    };
    if (pushFirst) {
      // D3 P2-1: Only pull cloudEvent AFTER every push succeeds so failed pushes are never clobbered.
      const promises: Array<Promise<CloudSyncOperationResult>> = pushAll();
      void Promise.all(promises).then((results: CloudSyncOperationResult[]): void => {
        if (results.every((r: CloudSyncOperationResult): boolean => r.ok)) {
          this.requestCloudEventPull().then(ignored, (): void => {});
        }
      }, (): void => {});
    } else {
      this.requestCloudEventPull().then((_result: CloudSyncOperationResult): void => {
        const promises: Array<Promise<CloudSyncOperationResult>> = pushAll();
        void Promise.all(promises).then((): void => {}, (): void => {});
      }, (): void => {
        const promises: Array<Promise<CloudSyncOperationResult>> = pushAll();
        void Promise.all(promises).then((): void => {}, (): void => {});
      });
    }
  }

  /**
   * DAT-06: the user settled every field conflict a version-conflict merge left for this table; lift the block
   * it caused and upload the merged rows.
   */
  releaseTableAfterMergeChoices(table: string): Promise<CloudSyncOperationResult> {
    this.clearAutomaticSyncBlock(table);
    this.automaticRetryAttempts[table] = 0;
    return this.requestAutomaticPush(table);
  }

  private blockAutomaticSyncTable(table: string): void {
    if (table === '' || this.blockedAutomaticTables.indexOf(table) >= 0) { return; }
    this.blockedAutomaticTables.push(table);
    this.writeConflictTables();
  }

  private clearAutomaticSyncBlock(table: string): void {
    const index: number = this.blockedAutomaticTables.indexOf(table);
    if (index < 0) { return; }
    this.blockedAutomaticTables.splice(index, 1);
    this.writeConflictTables();
  }

  /** Journal rows survive a process death even if Preferences could not flush. */
  private restoreMutationJournal(): void {
    if (!this.hooks || !this.hooks.pendingMutationTableRevisions) { return; }
    try {
      const revisions: Record<string, number> = this.hooks.pendingMutationTableRevisions();
      const tables: string[] = Object.keys(revisions);
      for (let i = 0; i < tables.length; i++) {
        const table: string = tables[i];
        const revision: number = revisions[table];
        if (!Number.isFinite(revision) || revision <= 0) { continue; }
        this.journalMutationRevisions[table] = Math.max(this.journalMutationRevisions[table] || 0, revision);
        if (this.dirtyAutomaticTables.indexOf(table) < 0) { this.dirtyAutomaticTables.push(table); }
        this.automaticMutationVersions[table] = Math.max(this.automaticMutationVersions[table] || 0, 1);
      }
      this.writeDirtyTables();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'restore mutation journal ignored: ' + JSON.stringify(err));
    }
  }

  private captureJournalRevisions(tables: string[]): Record<string, number> {
    const result: Record<string, number> = {};
    if (!this.hooks || !this.hooks.pendingMutationTableRevisions) { return result; }
    try {
      const current: Record<string, number> = this.hooks.pendingMutationTableRevisions();
      for (let i = 0; i < tables.length; i++) {
        const table: string = tables[i];
        const revision: number = current[table] || 0;
        if (revision > 0) {
          this.journalMutationRevisions[table] = revision;
          result[table] = revision;
        } else {
          this.journalMutationRevisions[table] = 0;
        }
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'read mutation journal failed: ' + JSON.stringify(err));
    }
    return result;
  }

  private acknowledgeJournal(table: string, revision: number): void {
    if (revision <= 0 || !this.hooks || !this.hooks.acknowledgeMutationJournal) { return; }
    try {
      if (!this.hooks.acknowledgeMutationJournal(table, revision)) {
        hilog.warn(DOMAIN, TAG, 'journal acknowledgement deferred table=' + table);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'journal acknowledgement failed table=' + table + ' err=' + JSON.stringify(err));
    }
  }

  private restoreUploadBlocked(): boolean {
    if (!this.hooks || !this.hooks.hasRestoredNotUploaded) { return false; }
    try {
      return this.hooks.hasRestoredNotUploaded();
    } catch (_e) {
      return true;
    }
  }

  private restoreResolutionPending(): boolean {
    return (this.durableState !== null &&
      this.durableState.phase === 'restore_quarantine') ||
      this.restoreUploadBlocked();
  }

  private restoreTablesForExplicitDecision():
    string[] | null {
    if (!this.hooks ||
      !this.hooks.pendingRestoreTables) {
      return null;
    }
    try {
      const pending: string[] | null =
        this.hooks.pendingRestoreTables();
      if (pending === null) {
        return null;
      }
      return snapshotCloudSyncTables(pending);
    } catch (_error) {
      return null;
    }
  }

  private restoreUploadBarrierOverrideAllowed(
    tables: string[]
  ): boolean {
    const pending: string[] | null =
      this.restoreTablesForExplicitDecision();
    if (pending === null) { return false; }
    for (let i = 0; i < tables.length; i++) {
      if (this.selectionReenableBlocked(tables[i]) &&
        pending.indexOf(tables[i]) < 0) {
        return false;
      }
    }
    return true;
  }

  private restoreResolutionRejected(
    result: CloudSyncOperationResult
  ): CloudSyncOperationResult {
    this.startupState = 'pending';
    return {
      ok: false,
      source: result.source,
      tables: result.tables.slice(),
      failedTables: result.tables.slice(),
      rollbackFailed: false,
      failureKind: 'restore_pending'
    };
  }

  private clearAllDirtyIntents(): boolean {
    this.dirtyAutomaticTables = [];
    this.automaticMutationVersions = {};
    this.journalMutationRevisions = {};
    this.blockedAutomaticTables = [];
    this.deferredAutomaticTables = [];
    this.retryRecords = [];
    this.automaticRetryAttempts = {};
    const persisted: boolean = this.syncDurableIntents();
    this.scheduleRetryTimer();
    return persisted;
  }

  private writeDirtyTables(): void {
    if (!this.syncDurableIntents()) {
      hilog.error(DOMAIN, TAG, 'write dirty tables failed');
    }
  }

  private markDirtyTable(table: string): void {
    if (this.dirtyAutomaticTables.indexOf(table) < 0) {
      this.dirtyAutomaticTables.push(table);
      this.writeDirtyTables();
    }
  }

  private clearDirtyTable(table: string): void {
    const index: number = this.dirtyAutomaticTables.indexOf(table);
    if (index >= 0) {
      this.dirtyAutomaticTables.splice(index, 1);
      this.writeDirtyTables();
    }
  }

  /** Drop a pre-bootstrap automatic intent after the authoritative pull won. */
  private clearAutomaticIntent(table: string): void {
    this.clearDirtyTable(table);
    this.automaticMutationVersions[table] = 0;
    this.journalMutationRevisions[table] = 0;
    this.automaticRetryAttempts[table] = 0;
    const remaining: CloudSyncRetryRecord[] = [];
    for (let i = 0; i < this.retryRecords.length; i++) {
      if (automaticRetryKey(this.retryRecords[i]) !== table) { remaining.push(this.retryRecords[i]); }
    }
    this.retryRecords = remaining;
    this.writeRetryRecords();
    const deferredIndex: number = this.deferredAutomaticTables.indexOf(table);
    if (deferredIndex >= 0) { this.deferredAutomaticTables.splice(deferredIndex, 1); }
  }

  private persistAutomaticRetry(request: CloudSyncRequest, failedTables: string[], attempt: number): void {
    const retryKey: string = automaticRetryKey({
      source: request.source, direction: request.direction, tables: request.tables,
      failedTables, attempt, nextRetryAt: 0
    });
    if (failedTables.length === 0 || attempt > CLOUD_SYNC_MAX_RETRY_ATTEMPTS) {
      this.removeAutomaticRetry(retryKey);
      return;
    }
    const delay: number = nextCloudSyncRetryDelayMs(attempt);
    if (delay < 0) { return; }
    recordDiagnosticEvent('data.cloud_sync', 'cloud_sync_retry', 'retry',
      0, 0, diagnosticCloudRequestCode(request), delay,
      failedTables.length);
    const record: CloudSyncRetryRecord = {
      source: request.source,
      direction: request.direction,
      tables: request.tables.slice(),
      failedTables: failedTables.slice(),
      attempt,
      nextRetryAt:
        this.retryClock.now() + delay
    };
    this.retryRecords = upsertAutomaticRetryRecord(this.retryRecords, record);
    this.writeRetryRecords();
    this.scheduleRetryTimer();
  }

  private removeAutomaticRetry(retryKey: string): void {
    const remaining: CloudSyncRetryRecord[] = [];
    for (let i = 0; i < this.retryRecords.length; i++) {
      if (automaticRetryKey(this.retryRecords[i]) !== retryKey) { remaining.push(this.retryRecords[i]); }
    }
    this.retryRecords = remaining;
    this.writeRetryRecords();
    this.scheduleRetryTimer();
  }

  private writeRetryRecords(): void {
    if (!this.syncDurableIntents()) {
      hilog.error(DOMAIN, TAG, 'persist retry failed');
    }
  }

  private scheduleRetryTimer(): void {
    if (this.retryTimer >= 0) {
      this.retryClock.cancel(this.retryTimer);
      this.retryTimer = -1;
    }
    if (this.retryRecords.length === 0 || !this.transfersEnabled ||
      !this.automaticUploadAllowed()) { return; }
    let earliest: CloudSyncRetryRecord = this.retryRecords[0];
    for (let i = 1; i < this.retryRecords.length; i++) {
      if (this.retryRecords[i].nextRetryAt < earliest.nextRetryAt) { earliest = this.retryRecords[i]; }
    }
    const delay: number =
      Math.max(0, earliest.nextRetryAt -
      this.retryClock.now());
    const timerLease: AccountSessionLease | null = this.currentLease === null
      ? null : cloneAccountSessionLease(this.currentLease);
    const timerEpoch: number = this.bindingEpoch;
    this.retryTimer = this.retryClock.schedule((): void => {
      this.retryTimer = -1;
      if (!this.acceptingRequests || timerLease === null ||
        timerEpoch !== this.bindingEpoch ||
        !accountSessionLeaseEquals(this.currentLease, timerLease)) {
        return;
      }
      const now: number =
        this.retryClock.now();
      const due: CloudSyncRetryRecord[] = [];
      const remaining: CloudSyncRetryRecord[] = [];
      for (let i = 0; i < this.retryRecords.length; i++) {
        if (this.retryRecords[i].nextRetryAt <= now) { due.push(this.retryRecords[i]); }
        else { remaining.push(this.retryRecords[i]); }
      }
      this.retryRecords = remaining;
      this.writeRetryRecords();
      this.scheduleRetryTimer();
      for (let i = 0; i < due.length; i++) {
        const retry: CloudSyncRetryRecord = due[i];
        const retryKey: string = automaticRetryKey(retry);
        if (this.isAutomaticSyncBlocked(retryKey)) {
          this.automaticRetryAttempts[retryKey] = 0;
          continue;
        }
        const tables: string[] = retryKey === VNC_CLOUD_TABLE
          ? retryVncTablesStillSelected(retry.tables, this.vncUploadTables())
          : retryTablesStillSelected(retry.tables, this.selectedTables());
        if (tables.length === 0) {
          this.automaticRetryAttempts[retryKey] = 0;
          continue;
        }
        this.enqueueAutomaticRequest(
          { source: 'automaticPush', direction: retry.direction, tables },
          retryKey
        );
      }
    }, delay);
  }

  private automaticUploadAllowed(): boolean {
    return this.durableState !== null &&
      cloudSyncAutomaticUploadAllowed(this.durableState);
  }

  private manualUploadAllowed(resolvingEmptySnapshot: boolean = false): boolean {
    return this.durableState !== null &&
      cloudSyncManualUploadAllowed(
        this.durableState,
        this.restoreResolutionPending(),
        resolvingEmptySnapshot);
  }

  private manualDownloadAllowed(): boolean {
    return this.durableState !== null &&
      cloudSyncManualDownloadAllowed(
        this.durableState,
        this.restoreResolutionPending());
  }

  private beginLifecycleOperation(request: CloudSyncRequest): boolean {
    if (this.durableState === null) { return false; }
    this.restoreResolutionOperationInFlight = false;
    const resolvingRestore: boolean =
      (request.source === 'manualUpload' ||
        request.source === 'manualDownload') &&
      this.restoreResolutionPending();
    if (request.direction === 'nativeFirst' &&
      (request.source === 'manualUpload'
        ? !this.manualUploadAllowed(request.resolvingEmptySnapshot === true)
        : !this.automaticUploadAllowed())) {
      return false;
    }
    if (request.direction === 'cloudFirst' &&
      (request.source === 'manualDownload'
        ? !this.manualDownloadAllowed()
        : !cloudSyncDownloadAllowed(this.durableState))) {
      return false;
    }
    const next: CloudSyncDurableState = cloudSyncOperationStarted(
      this.durableState, request.source, request.direction, request.tables);
    const persisted: boolean =
      this.persistDurableCandidate(next);
    if (persisted) {
      this.restoreResolutionOperationInFlight =
        resolvingRestore;
    }
    return persisted;
  }

  private finishLifecycleOperation(result: CloudSyncOperationResult): boolean {
    if (this.durableState === null) { return false; }
    const resolvingRestore: boolean =
      this.restoreResolutionOperationInFlight;
    this.restoreResolutionOperationInFlight = false;
    const next: CloudSyncDurableState = resolvingRestore
      ? cloudSyncRestoreResolutionAttemptFinished(
        this.durableState,
        result.ok,
        result.failedTables,
        result.rollbackFailed,
        result.failureKind,
        this.bootstrapCompleted)
      : cloudSyncOperationFinished(
        this.durableState,
        result.ok,
        result.failedTables,
        result.rollbackFailed,
        result.failureKind,
        this.bootstrapCompleted);
    const persisted: boolean = this.persistDurableCandidate(next);
    if (persisted) {
      // D3 P1-1: Keep in-memory blockedAutomaticTables synchronized with durableState.conflictTables
      // so the next markDirtyTable() -> syncDurableIntents() never wipes conflict_blocked back to ready.
      this.blockedAutomaticTables = next.conflictTables.slice();
    }
    return persisted;
  }

  private persistBootstrapCompletion(): boolean {
    if (this.durableState === null) { return false; }
    const next: CloudSyncDurableState =
      cloudSyncBootstrapCompleted(this.durableState);
    return this.persistDurableCandidate(next);
  }

  private syncDurableIntents(): boolean {
    if (this.durableState === null) { return false; }
    const next: CloudSyncDurableState = cloudSyncDurableStateWithIntents(
      this.durableState,
      this.dirtyAutomaticTables,
      this.blockedAutomaticTables,
      this.retryRecords
    );
    return this.persistDurableCandidate(next);
  }

  private persistDurableCandidate(state: CloudSyncDurableState): boolean {
    if (!this.hooks ||
      !this.hooks.persistDurableState) {
      return false;
    }
    try {
      if (!this.hooks.persistDurableState(state)) {
        hilog.error(DOMAIN, TAG,
          'persist cloud lifecycle state rejected phase=' + state.phase +
          ' generation=' + state.generation.toString());
        if (this.durabilityDegradedLocalOnly) {
          this.durableState = state;
          return true;
        }
        return false;
      }
      this.durableState = state;
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG,
        'persist cloud lifecycle state failed: ' + JSON.stringify(err));
      if (this.durabilityDegradedLocalOnly) {
        this.durableState = state;
        return true;
      }
      return false;
    }
  }

  private resetFailedBinding(): void {
    this.bindingEpoch++;
    this.acceptingRequests = false;
    this.executor = null;
    this.onCloudFirstApplied = null;
    this.hooks = null;
    this.currentLease = null;
    this.currentBinding = unboundCloudAccountBinding();
    this.transfersEnabled = false;
    this.durabilityDegradedLocalOnly = false;
    this.durableState = null;
    this.pendingPull = null;
    this.startupPull = null;
    this.pendingAutomaticTables = [];
    this.deferredAutomaticTables = [];
    this.retryRecords = [];
    this.dirtyAutomaticTables = [];
    this.blockedAutomaticTables = [];
    this.automaticRetryAttempts = {};
    this.automaticMutationVersions = {};
    this.journalMutationRevisions = {};
    this.restorePending = false;
    this.restoreResolutionOperationInFlight = false;
    this.vncSelectionMutationPending = false;
    this.exclusiveVncSelectionLease = null;
  }
}
