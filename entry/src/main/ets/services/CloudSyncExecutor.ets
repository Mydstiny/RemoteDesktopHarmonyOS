import { cloudData, relationalStore } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { safeError } from '../utils/SafeLogger';
import { CloudSyncRetryClock, SystemCloudSyncRetryClock } from './CloudSyncClock';
import {
  CLOUD_SYNC_ACCEPT_TIMEOUT_MS,
  CLOUD_SYNC_IDLE_TIMEOUT_MS,
  CLOUD_SYNC_OVERALL_TIMEOUT_MS,
  CloudNetworkStrategyResetResult,
  CloudSyncFailureKind,
  CloudSyncWatchdogState,
  CloudSyncWatchdogTimeoutKind,
  classifyCloudSyncProgressCode,
  cloudDistributedTableAutoSync,
  cloudSyncProgressFinished,
  cloudSyncProgressSucceeded,
  cloudSyncTargetTableCompleted,
  cloudSyncWatchdogNextDelayMs,
  cloudSyncWatchdogTimeoutKind,
  resetCloudNetworkStrategyWithFallback
} from './CloudSyncCoordinatorPolicy';
import { CloudDistributedRegistrationPlan, cloudDistributedRegistrationPlan, CloudSyncDirection } from './CloudSyncPolicy';
import { EmptySnapshotTerminalOutcome } from './CloudSyncTerminalReceipts';

interface CloudSyncTableRequest {
  store: relationalStore.RdbStore;
  table: string;
  direction: CloudSyncDirection;
  label: string;
  resolvingEmptySnapshot: boolean;
}

interface CloudSyncTransferHooks {
  isCurrent: () => boolean;
  markIndeterminate: () => boolean;
  lateTerminal: (outcome: EmptySnapshotTerminalOutcome) => void;
  finishFailure: (message: string, kind: CloudSyncFailureKind) => void;
  recordFailure: (message: string, kind?: CloudSyncFailureKind) => void;
  recordSuccess: () => void;
  reportProgressFailure: (code: number, blockedByNetworkStrategy: boolean) => void;
  reportBusinessError: (code: number, acceptedError?: BusinessError) => void;
}

interface CloudSyncOptionalRegistrationHooks {
  isCurrent: () => boolean;
  accept: () => boolean;
  optionalFailed: (code: number, message: string) => void;
  baselineRecoveryFailed: (error: Object) => void;
}

function businessErrorCode(error: BusinessError | undefined): number {
  return error !== undefined && error !== null && typeof error.code === 'number' &&
    Number.isSafeInteger(error.code) && error.code > 0 ? error.code : 0;
}

/** One platform call and its timers. Native completion and local settlement are separate. */
export class CloudSyncTableTransfer {
  private readonly request: CloudSyncTableRequest;
  private readonly clock: CloudSyncRetryClock;
  private readonly watchdog: CloudSyncWatchdogState;
  private watchdogTimer: number = -1;

  constructor(request: CloudSyncTableRequest, clock: CloudSyncRetryClock) {
    this.request = request;
    this.clock = clock;
    const startedAt: number = clock.now();
    this.watchdog = { startedAt, lastSignalAt: startedAt, signalObserved: false, settled: false };
  }

  isSettled(): boolean {
    return this.watchdog.settled;
  }

  finish(): boolean {
    if (this.watchdog.settled) { return false; }
    this.watchdog.settled = true;
    this.clearWatchdog();
    return true;
  }

  private clearWatchdog(): void {
    if (this.watchdogTimer >= 0) {
      this.clock.cancel(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
  }

  private armWatchdog(hooks: CloudSyncTransferHooks): void {
    this.clearWatchdog();
    if (this.isSettled()) { return; }
    const delay: number = cloudSyncWatchdogNextDelayMs(this.watchdog, this.clock.now());
    if (delay < 0) { return; }
    this.watchdogTimer = this.clock.schedule((): void => {
      this.watchdogTimer = -1;
      if (this.isSettled()) { return; }
      const kind: CloudSyncWatchdogTimeoutKind = cloudSyncWatchdogTimeoutKind(this.watchdog, this.clock.now());
      if (kind === 'none') {
        this.armWatchdog(hooks);
        return;
      }
      if (!hooks.markIndeterminate()) {
        hooks.finishFailure('WATCHDOG_' + kind.toUpperCase() + ' stale operation', 'unknown');
        return;
      }
      hooks.finishFailure(
        'WATCHDOG_' + kind.toUpperCase() +
        ' acceptMs=' + CLOUD_SYNC_ACCEPT_TIMEOUT_MS.toString() +
        ' idleMs=' + CLOUD_SYNC_IDLE_TIMEOUT_MS.toString() +
        ' overallMs=' + CLOUD_SYNC_OVERALL_TIMEOUT_MS.toString(),
        'indeterminate');
    }, delay);
  }

  private signalWatchdog(hooks: CloudSyncTransferHooks): void {
    if (this.isSettled()) { return; }
    this.watchdog.signalObserved = true;
    this.watchdog.lastSignalAt = this.clock.now();
    this.armWatchdog(hooks);
  }

  private onProgress(progress: relationalStore.ProgressDetails, hooks: CloudSyncTransferHooks): void {
    const table: string = this.request.table;
    const label: string = this.request.label;
    const nativeFirst: boolean = this.request.direction === 'nativeFirst';
    const requiresExactUploadProof: boolean = this.request.resolvingEmptySnapshot && nativeFirst;
    if (this.isSettled()) {
      if (progress && cloudSyncProgressFinished(progress.schedule as number)) {
        const schedule: number = progress.schedule as number;
        const code: number = progress.code as number;
        let outcome: EmptySnapshotTerminalOutcome = 'unknown';
        if (Number.isSafeInteger(code) && code > 0) { outcome = 'failed'; }
        if (cloudSyncProgressSucceeded(schedule, code) &&
            cloudSyncTargetTableCompleted(progress.details, table)) { outcome = 'acknowledged'; }
        hooks.lateTerminal(outcome);
      }
      return;
    }
    if (!hooks.isCurrent()) {
      hooks.finishFailure('stale account lease', 'unknown');
      return;
    }
    if (!progress) {
      hooks.markIndeterminate();
      hooks.finishFailure('progress details missing', 'indeterminate');
      return;
    }
    const schedule: number = progress.schedule as number;
    const rawCode: number = progress.code as number;
    const code: number = Number.isSafeInteger(rawCode) && rawCode >= 0 ? rawCode : -1;
    this.signalWatchdog(hooks);
    hilog.info(0x0001, 'CloudSync', label + ' progress table=' + table +
      ' schedule=' + schedule.toString() + ' code=' + code.toString());
    if (!cloudSyncProgressFinished(schedule)) { return; }
    if (code < 0 && requiresExactUploadProof) {
      hooks.recordFailure('terminal cloud result code unavailable', 'empty_snapshot_unverified');
      return;
    }
    const details: relationalStore.TableDetails | undefined = progress.details ? progress.details[table] : undefined;
    const statistic: relationalStore.Statistic | undefined = details === undefined ? undefined :
      (nativeFirst ? details.upload : details.download);
    if (statistic !== undefined) {
      hilog.info(0x0001, 'CloudSync', label + ' terminal statistics table=' + table +
        ' total=' + statistic.total.toString() + ' successful=' + statistic.successful.toString() +
        ' failed=' + statistic.failed.toString() + ' remained=' + statistic.remained.toString());
    }
    this.clearWatchdog();
    if (!cloudSyncProgressSucceeded(schedule, code)) {
      hooks.reportProgressFailure(code, code === relationalStore.ProgressCode.BLOCKED_BY_NETWORK_STRATEGY);
      hooks.recordFailure('progressCode=' + code.toString(), classifyCloudSyncProgressCode(code));
      return;
    }
    if (!cloudSyncTargetTableCompleted(progress.details, table)) {
      hooks.recordFailure('target table progress statistics incomplete',
        requiresExactUploadProof ? 'empty_snapshot_unverified' : 'unknown');
      return;
    }
    hooks.recordSuccess();
  }

  private onAcceptance(error: BusinessError | undefined, hooks: CloudSyncTransferHooks): void {
    if (this.isSettled()) {
      if (error) { hooks.lateTerminal('failed'); }
      return;
    }
    if (!hooks.isCurrent()) {
      hooks.finishFailure('stale account lease', 'unknown');
      return;
    }
    if (error) {
      this.clearWatchdog();
      hooks.reportBusinessError(businessErrorCode(error), error);
      hooks.recordFailure('code=' + error.code.toString() + ' msg=' + error.message);
      return;
    }
    // The acceptance callback precedes terminal progress and says nothing about applied rows.
    this.signalWatchdog(hooks);
    hilog.info(0x0001, 'CloudSync', this.request.label + ' accepted table=' + this.request.table);
  }

  start(hooks: CloudSyncTransferHooks): void {
    const mode: relationalStore.SyncMode = this.request.direction === 'cloudFirst'
      ? relationalStore.SyncMode.SYNC_MODE_CLOUD_FIRST
      : relationalStore.SyncMode.SYNC_MODE_NATIVE_FIRST;
    this.armWatchdog(hooks);
    try {
      this.request.store.cloudSync(mode, [this.request.table],
        (progress: relationalStore.ProgressDetails): void => this.onProgress(progress, hooks),
        (error: BusinessError | undefined): void => this.onAcceptance(error, hooks));
    } catch (error) {
      this.clearWatchdog();
      hooks.reportBusinessError(businessErrorCode(error as BusinessError));
      hooks.recordFailure('exception=' + safeError(error));
    }
  }
}

/** Physical cloud calls for an account-selected RDB. Scheduling and local transactions stay with their owners. */
export class CloudSyncExecutor {
  private readonly clock: CloudSyncRetryClock;
  private readonly registrationPlan: CloudDistributedRegistrationPlan = cloudDistributedRegistrationPlan();
  private operationSequence: number = 0;

  constructor(clock: CloudSyncRetryClock = new SystemCloudSyncRetryClock()) {
    this.clock = clock;
  }

  nextOperationId(): number {
    return ++this.operationSequence;
  }

  createTableTransfer(request: CloudSyncTableRequest): CloudSyncTableTransfer {
    return new CloudSyncTableTransfer(request, this.clock);
  }

  private registerTables(store: relationalStore.RdbStore, tables: string[]): Promise<void> {
    return store.setDistributedTables(tables, relationalStore.DistributedType.DISTRIBUTED_CLOUD,
      { autoSync: cloudDistributedTableAutoSync() });
  }

  registerBaseline(store: relationalStore.RdbStore): Promise<void> {
    return this.registerTables(store, this.registrationPlan.baseline);
  }

  async registerOptionalSuperset(store: relationalStore.RdbStore, hooks: CloudSyncOptionalRegistrationHooks): Promise<boolean> {
    try {
      // Register the superset even if the SDK implements table registration as replacement.
      await this.registerTables(store, this.registrationPlan.optionalSuperset);
      return hooks.accept();
    } catch (error) {
      const problem: BusinessError = error as BusinessError;
      const code: number = problem && typeof problem.code === 'number' ? problem.code : 0;
      const message: string = problem && typeof problem.message === 'string' ? problem.message : safeError(error);
      if (hooks.isCurrent()) {
        hooks.optionalFailed(code, message);
        // If the optional registration failed, reassert the already deployed tables before settling.
        try {
          await this.registerBaseline(store);
        } catch (baselineError) {
          hooks.baselineRecoveryFailed(baselineError);
        }
      }
      return false;
    }
  }

  async resetNetworkStrategy(): Promise<CloudNetworkStrategyResetResult> {
    const mode: CloudNetworkStrategyResetResult = await resetCloudNetworkStrategyWithFallback(
      async (): Promise<void> => {
        try {
          await cloudData.setCloudStrategy(cloudData.StrategyType.NETWORK);
        } catch (err) {
          hilog.warn(0x0001, 'CloudSync',
            'setCloudStrategy(default) 失败，尝试回退 WIFI+CELLULAR: ' + safeError(err));
          throw err as Error;
        }
      },
      async (): Promise<void> => {
        try {
          await cloudData.setCloudStrategy(cloudData.StrategyType.NETWORK,
            [cloudData.NetWorkStrategy.WIFI, cloudData.NetWorkStrategy.CELLULAR]);
        } catch (err) {
          hilog.warn(0x0001, 'CloudSync',
            'setCloudStrategy(WIFI+CELLULAR) 回退失败: ' + safeError(err));
          throw err as Error;
        }
      }
    );
    if (mode === 'unchanged') {
      hilog.warn(0x0001, 'CloudSync',
        'setCloudStrategy: 恢复默认网络策略失败，保留系统现有策略');
    } else {
      hilog.info(0x0001, 'CloudSync',
        '云策略: ' + (mode === 'default' ? 'default (unrestricted)' : 'WIFI+CELLULAR fallback'));
    }
    return mode;
  }
}
