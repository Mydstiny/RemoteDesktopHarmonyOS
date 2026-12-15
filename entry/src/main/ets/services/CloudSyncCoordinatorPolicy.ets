import {
  CloudSyncDirection,
  cloudPullOrder,
  coreCloudSyncTableNames,
  isolatedCloudFirstTableNames,
  optionalCloudSyncTableNames
} from './CloudSyncPolicy';
import { effectiveCloudSyncTables } from './CloudSyncSelectionPolicy';
import { t } from './i18n/I18nService';

export type CloudSyncSource =
  'startup' | 'foreground' | 'cloudEvent' |
  'automaticPush' | 'manualUpload' |
  'manualDownload' | 'selectionReenable' |
  'localRestore';

export const CLOUD_SYNC_MAX_RETRY_ATTEMPTS: number = 3;
export const CLOUD_SYNC_ACCEPT_TIMEOUT_MS: number = 15000;
export const CLOUD_SYNC_IDLE_TIMEOUT_MS: number = 45000;
export const CLOUD_SYNC_OVERALL_TIMEOUT_MS: number = 180000;

export interface CloudSyncRequest {
  source: CloudSyncSource;
  direction: CloudSyncDirection;
  tables: string[];
  resolvingEmptySnapshot?: boolean;
}

export interface CloudSyncRetryRecord {
  source: CloudSyncSource;
  direction: CloudSyncDirection;
  tables: string[];
  failedTables: string[];
  attempt: number;
  nextRetryAt: number;
}

export type CloudSyncFailureKind =
  'none' | 'version_conflict' | 'empty_snapshot' | 'tombstone_cleanup' |
  'unsafe_payload' | 'cloud_service' | 'network' | 'indeterminate' |
  'restore_pending' | 'no_selection' | 'local_finalize' | 'unknown' |
  'crypto_reset_pending' | 'crypto_waiting' |
  'empty_snapshot_changed' | 'empty_snapshot_finalize' | 'empty_snapshot_unverified';

export type CloudSyncWatchdogTimeoutKind =
  'none' | 'accept_timeout' | 'idle_timeout' | 'overall_timeout';

export interface CloudSyncWatchdogState {
  startedAt: number;
  lastSignalAt: number;
  signalObserved: boolean;
  settled: boolean;
}

export interface CloudSyncCallbackIdentity {
  operationId: number;
  storeInstanceId: number;
  generation: number;
}

/**
 * The first successful cloud-first snapshot is a durable device bootstrap
 * boundary. Automatic native-first uploads are not allowed to cross that
 * boundary, otherwise a newly installed device can publish its local default
 * rows before it has ever observed the shared cloud state.
 */
export type CloudSyncBootstrapState = 'pending' | 'ready';

export function shouldDeferAutomaticPushDuringBootstrap(
  bootstrapState: CloudSyncBootstrapState
): boolean {
  return bootstrapState === 'pending';
}

/**
 * A cloud-first apply can itself produce a local mutation: the VNC plain-secret
 * purge deletes rows while the download still holds the lifecycle. Uploads are
 * not allowed in that phase, so the intent waits for the pull to settle instead
 * of being dropped and re-pulled from the cloud on every start.
 */
export function shouldDeferAutomaticPushDuringDownload(
  lifecyclePhase: string
): boolean {
  return lifecyclePhase === 'bootstrap_in_progress' ||
    lifecyclePhase === 'download_in_progress';
}

export function shouldUseCloudFirstForInitialBootstrap(
  bootstrapCompleted: boolean
): boolean {
  return !bootstrapCompleted;
}

/** Classify native/RDB messages before they reach retry and UI policy. */
export function classifyCloudSyncFailure(message: string): CloudSyncFailureKind {
  const normalized: string = (message || '').toUpperCase();
  if (normalized.indexOf('VERSION_CONFLICT') >= 0 ||
    normalized.indexOf('VERSION CONFLICT') >= 0) {
    return 'version_conflict';
  }
  if (normalized.indexOf('EMPTY_CLOUD_SNAPSHOT') >= 0) { return 'empty_snapshot'; }
  if (normalized.indexOf('TOMBSTONE_CLEANUP') >= 0 ||
    normalized.indexOf('CLEAN_DIRTY_DATA') >= 0) {
    return 'tombstone_cleanup';
  }
  if (normalized.indexOf('UNSAFE_CLOUD_PAYLOAD') >= 0 ||
    normalized.indexOf('PLAINTEXT_SECRET') >= 0) {
    return 'unsafe_payload';
  }
  if (normalized.indexOf('NETWORK') >= 0 || normalized.indexOf('TIMEOUT') >= 0 ||
    normalized.indexOf('OFFLINE') >= 0) {
    return 'network';
  }
  if (normalized.indexOf('CLOUD') >= 0 || normalized.indexOf('SERVICE') >= 0 ||
    normalized.indexOf('148000') >= 0 || normalized.indexOf('801') >= 0) {
    return 'cloud_service';
  }
  return 'unknown';
}

/**
 * A cloudSync call has three independently bounded phases:
 * - the platform must accept the call or emit progress;
 * - an accepted transfer must continue emitting progress;
 * - the whole transfer must eventually reach SYNC_FINISH.
 *
 * A watchdog expiry does not mean that HarmonyOS cancelled the native
 * transfer. The caller must quarantine the physical store until the matching
 * native terminal callback arrives.
 */
export function cloudSyncWatchdogTimeoutKind(
  state: CloudSyncWatchdogState,
  now: number
): CloudSyncWatchdogTimeoutKind {
  if (state.settled) { return 'none'; }
  if (now - state.startedAt >= CLOUD_SYNC_OVERALL_TIMEOUT_MS) {
    return 'overall_timeout';
  }
  if (!state.signalObserved &&
    now - state.startedAt >= CLOUD_SYNC_ACCEPT_TIMEOUT_MS) {
    return 'accept_timeout';
  }
  if (state.signalObserved &&
    now - state.lastSignalAt >= CLOUD_SYNC_IDLE_TIMEOUT_MS) {
    return 'idle_timeout';
  }
  return 'none';
}

export function cloudSyncWatchdogNextDelayMs(
  state: CloudSyncWatchdogState,
  now: number
): number {
  if (state.settled) { return -1; }
  const overallRemaining: number =
    CLOUD_SYNC_OVERALL_TIMEOUT_MS - (now - state.startedAt);
  const phaseRemaining: number = state.signalObserved
    ? CLOUD_SYNC_IDLE_TIMEOUT_MS - (now - state.lastSignalAt)
    : CLOUD_SYNC_ACCEPT_TIMEOUT_MS - (now - state.startedAt);
  return Math.max(1, Math.min(overallRemaining, phaseRemaining));
}

/**
 * Operation id prevents duplicate/older callbacks in one open store from
 * acting; store instance id prevents callbacks from a previous open of the
 * same file; generation prevents callbacks from a previous account session.
 */
export function cloudSyncCallbackIdentityMatches(
  expected: CloudSyncCallbackIdentity,
  candidate: CloudSyncCallbackIdentity
): boolean {
  return expected.operationId > 0 &&
    expected.storeInstanceId > 0 &&
    expected.generation > 0 &&
    candidate.operationId === expected.operationId &&
    candidate.storeInstanceId === expected.storeInstanceId &&
    candidate.generation === expected.generation;
}

/** A suspicious empty result must never replace existing local startup data. */
export function shouldRejectAutomaticEmptyCloudSnapshot(
  source: string,
  direction: CloudSyncDirection,
  beforeVisibleRows: number,
  afterVisibleRows: number,
  authoritativeEmptyProof: boolean = false
): boolean {
  return direction === 'cloudFirst' &&
    (source === 'startup' || source === 'foreground' || source === 'cloudEvent' ||
      source === 'selectionReenable') &&
    beforeVisibleRows > 0 && afterVisibleRows === 0 &&
    !authoritativeEmptyProof;
}

/**
 * Moonlight has a device-local overlay behind its optional physical cloud
 * table. An automatic empty result must be stopped before that overlay is
 * materialized or promoted, otherwise an old local row can recreate a remote
 * deletion in the same cloud-first completion.
 */
export function shouldProtectMoonlightBeforeEmptyCloudMaterialization(
  source: string,
  direction: CloudSyncDirection,
  beforeVisibleRows: number,
  cloudVisibleRows: number
): boolean {
  return shouldRejectAutomaticEmptyCloudSnapshot(
    source, direction, beforeVisibleRows, cloudVisibleRows, false);
}

/**
 * Preserve a completed legacy-table pull when every failed table belongs to
 * the optional rollout set. The result is deliberately empty for a
 * Moonlight-only request: without an independently completed core table there
 * is no compatibility success to commit, so the ordinary rollback contract
 * remains in force.
 */
export function cloudFirstCompatibleTablesAfterOptionalFailure(
  direction: CloudSyncDirection,
  tables: string[],
  failedTables: string[]
): string[] {
  if (direction !== 'cloudFirst' || tables.length === 0 ||
      failedTables.length === 0) {
    return [];
  }
  const isolated: string[] = isolatedCloudFirstTableNames();
  const optional: string[] = optionalCloudSyncTableNames();
  const core: string[] = coreCloudSyncTableNames();
  const failed: string[] = [];
  for (let i = 0; i < failedTables.length; i++) {
    const table: string = failedTables[i];
    if (table === '' || tables.indexOf(table) < 0 ||
        (isolated.indexOf(table) < 0 && optional.indexOf(table) < 0)) {
      return [];
    }
    if (failed.indexOf(table) < 0) { failed.push(table); }
  }
  const completed: string[] = [];
  let completedCore: boolean = false;
  for (let i = 0; i < tables.length; i++) {
    const table: string = tables[i];
    if (failed.indexOf(table) >= 0 || completed.indexOf(table) >= 0) {
      continue;
    }
    completed.push(table);
    if (core.indexOf(table) >= 0 && isolated.indexOf(table) < 0) { completedCore = true; }
  }
  return completedCore ? completed : [];
}

/**
 * Tables whose cloud-first data is durably committed and may therefore
 * advance a pending selection barrier. Optional rollout failures keep the
 * overall result failed, but must not strand successfully applied core tables.
 */
export function cloudFirstTablesForSelectionFinalization(
  ok: boolean,
  tables: string[],
  failedTables: string[]
): string[] {
  return ok ? tables.slice() :
    cloudFirstCompatibleTablesAfterOptionalFailure(
      'cloudFirst', tables, failedTables);
}

/** These failures must stop native-first retries until the user resolves them. */
export function shouldBlockAutomaticRetry(kind: CloudSyncFailureKind): boolean {
  return kind === 'version_conflict' || kind === 'empty_snapshot' ||
    kind === 'tombstone_cleanup' || kind === 'unsafe_payload' ||
    kind === 'restore_pending';
}

export function cloudSyncFailureMessage(kind: CloudSyncFailureKind): string {
  if (kind === 'version_conflict') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.000b36', undefined, '云端版本冲突，已停止自动重试，未继续覆盖本地数据。请先下载并确认云端数据，再重新上传。');
  }
  if (kind === 'empty_snapshot') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.ed6032', undefined, '检测到云端返回空数据，已保留本地数据，本次同步未应用。请确认华为账号和云空间后重试。');
  }
  if (kind === 'tombstone_cleanup') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.13e36a', undefined, '云端删除记录清理未完成，已暂停自动同步。请检查网络后重试。');
  }
  if (kind === 'unsafe_payload') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.37d30f', undefined, '检测到未加密或不完整的敏感云数据，已回滚本次下载并暂停自动同步。请先确认主密码和云端版本。');
  }
  if (kind === 'cloud_service') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.bf3871', undefined, '华为云空间当前不可用，请确认账号、云空间服务和系统云同步开关。');
  }
  if (kind === 'network') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.9f030e', undefined, '云同步未完成，请检查网络后重试。');
  }
  if (kind === 'indeterminate') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.09c129', undefined, '系统云同步超时未返回结果，已暂停本地修改和账号切换，避免迟到的数据覆盖本地内容。应用会在收到最终结果后自动核对；若长时间未恢复，请完全退出后重新打开应用。');
  }
  if (kind === 'restore_pending') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.786892', undefined, '本地恢复的数据尚未确认上传，仍处于隔离状态；首次云端核对和自动上传均未执行。请明确选择保留本地恢复或从云端重新下载。');
  }
  if (kind === 'no_selection') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.0aef94', undefined, '尚未选择可同步的数据类型；未启动云端传输，也未改变现有同步状态。');
  }
  if (kind === 'crypto_waiting') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.e9c9d5', undefined, '部分敏感数据暂未同步：解锁或在「设置 → 数据安全」处理主密码冲突后会继续，其他数据不受影响。');
  }
  if (kind === 'crypto_reset_pending') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.d67d6e', undefined, '主密码已重置：为避免清空云端和其他设备的数据，敏感数据的上传已暂停。') +
      t('cloud_backup.cloudsynccoordinatorpolicy.f112f1', undefined, '可在「云同步」中选择「以本机为准覆盖云端」后再上传。');
  }
  if (kind === 'empty_snapshot_changed') {
    return t('cloud_backup.empty_snapshot_changed', undefined, '空快照保护状态已变化，请核对当前数据范围后重新确认。');
  }
  if (kind === 'empty_snapshot_finalize') {
    return t('cloud_backup.empty_snapshot_finalize', undefined, '云端传输已结束，仍在等待本机结算。自动同步保持暂停，重试原操作即可继续本机结算。');
  }
  if (kind === 'empty_snapshot_unverified') {
    return t('cloud_backup.empty_snapshot_unverified', undefined, '上次传输没有已保存的云端完成回执，相关表仍受保护。请先在华为云空间核对结果。');
  }
  if (kind === 'local_finalize') {
    return t('cloud_backup.cloudsynccoordinatorpolicy.b66b96', undefined, '云端下载已结束，但本地收尾未完成；数据仍受保护，应用会在前台自动重新核对。');
  }
  return t('cloud_backup.cloudsynccoordinatorpolicy.d2417f', undefined, '云同步未完成，数据未确认全部同步，请稍后重试。');
}

/** The originating business table identifies one automatic retry stream. */
export function automaticRetryKey(record: CloudSyncRetryRecord): string {
  for (let i = record.tables.length - 1; i >= 0; i--) {
    if (record.tables[i] !== 'cryptoparams') { return record.tables[i]; }
  }
  return 'cryptoparams';
}

/** Keep one durable retry per originating table without discarding other tables. */
export function upsertAutomaticRetryRecord(
  current: CloudSyncRetryRecord[], next: CloudSyncRetryRecord
): CloudSyncRetryRecord[] {
  const key: string = automaticRetryKey(next);
  const result: CloudSyncRetryRecord[] = [];
  for (let i = 0; i < current.length; i++) {
    if (automaticRetryKey(current[i]) !== key) { result.push(current[i]); }
  }
  result.push(next);
  return result;
}

export function isAutomaticRetryRecord(record: CloudSyncRetryRecord): boolean {
  return record.source === 'automaticPush' && record.direction === 'nativeFirst' &&
    record.tables.length > 0 && record.failedTables.length > 0 &&
    record.attempt >= 1 && record.attempt <= CLOUD_SYNC_MAX_RETRY_ATTEMPTS;
}

/**
 * A retry is a new automatic operation, so it must honor the user's current
 * selection.  A business-table retry is discarded altogether once that table
 * is deselected; cryptoparams never survives by itself for such a retry.
 */
export function retryTablesStillSelected(retryTables: string[], selectedBusinessTables: string[]): string[] {
  const selected: string[] = effectiveCloudSyncTables(selectedBusinessTables);
  let hasRequestedBusinessTable: boolean = false;
  let hasSelectedBusinessTable: boolean = false;
  for (let i = 0; i < retryTables.length; i++) {
    if (retryTables[i] !== 'cryptoparams') {
      hasRequestedBusinessTable = true;
      if (selected.indexOf(retryTables[i]) >= 0) { hasSelectedBusinessTable = true; }
    }
  }
  if (hasRequestedBusinessTable && !hasSelectedBusinessTable) { return []; }
  return retryTables.filter((table: string): boolean => selected.indexOf(table) >= 0);
}

/**
 * VNC uses one physical business table but its selection is kept in a
 * separate logical namespace.  The ordinary selector must never be able to
 * retain or resurrect a VNC retry by accident.
 */
export function retryVncTablesStillSelected(retryTables: string[], selectedVncTables: string[]): string[] {
  const selected: string[] = selectedVncTables.slice();
  const hasVncBusinessTable: boolean = retryTables.indexOf('vncrecordv2') >= 0;
  if (hasVncBusinessTable && selected.indexOf('vncrecordv2') < 0) { return []; }
  return retryTables.filter((table: string): boolean => selected.indexOf(table) >= 0);
}

/**
 * System auto-sync would synchronize every registered distributed table and
 * bypass the application's local table-selection policy. The app therefore
 * explicitly invokes cloudSync through CloudSyncCoordinator.
 */
export function cloudDistributedTableAutoSync(): boolean {
  return false;
}

/** A destructive pull or local restore owns the local RDB until it settles. */
export function cloudLocalMutationAllowed(manualDownloadActive: boolean, localRestoreActive: boolean,
  _startupSyncPending: boolean = false, _bootstrapCompleted: boolean = true,
  cloudDownloadActive: boolean = false, indeterminateTransferActive: boolean = false): boolean {
  // Local edits are independent from the cloud bootstrap. The bootstrap gate
  // only suppresses automatic native-first uploads; otherwise Safety-0 or an
  // unavailable cloud service would make an offline database permanently
  // read-only.
  return !manualDownloadActive && !localRestoreActive &&
    !cloudDownloadActive && !indeterminateTransferActive;
}

/**
 * The platform reports dataChange for rows materialized by this app's own
 * cloud-first transfer. Re-enqueuing that callback creates an endless pull
 * loop, so only an external/idle notification may start another pull. A late
 * indeterminate terminal has its own explicit recovery pull.
 */
export function cloudDataChangeShouldRequestPull(
  cloudDownloadActive: boolean,
  indeterminateTransferActive: boolean,
  nowMs: number = 0,
  lastCloudFirstCompletedAtMs: number = 0,
  selfApplyQuietPeriodMs: number = 3000
): boolean {
  if (cloudDownloadActive || indeterminateTransferActive) { return false; }
  if (lastCloudFirstCompletedAtMs <= 0 || selfApplyQuietPeriodMs <= 0) {
    return true;
  }
  return Number.isSafeInteger(nowMs) &&
    nowMs >= lastCloudFirstCompletedAtMs &&
    nowMs - lastCloudFirstCompletedAtMs >= selfApplyQuietPeriodMs;
}

export function exclusiveVncSelectionAdmissionAllowed(
  mutationPending: boolean,
  restorePending: boolean,
  acceptingRequests: boolean,
  leaseAvailable: boolean
): boolean {
  return !mutationPending && !restorePending &&
    acceptingRequests && leaseAvailable;
}

export function exclusiveCloudOperationLeaseValid(
  capturedEpoch: number,
  currentEpoch: number,
  leaseMatches: boolean
): boolean {
  return capturedEpoch === currentEpoch &&
    leaseMatches;
}

export function cloudSyncBlockedByLocalRestore(
  localRestoreActive: boolean,
  localRestorePending: boolean
): boolean {
  return localRestoreActive ||
    localRestorePending;
}

/** Freeze a user's selection in canonical pull/encryption order for one operation. */
export function snapshotCloudSyncTables(selectedBusinessTables: string[]): string[] {
  const selected: string[] = effectiveCloudSyncTables(selectedBusinessTables);
  // P1-15: Preserve an explicit cryptoparams entry (e.g. VNC encrypted transfer
  // or cryptoparams-only failure tracking) even when vncrecordv2 is not in
  // CLOUD_SYNC_ENCRYPTED_TABLES.
  if (selectedBusinessTables.indexOf('cryptoparams') >= 0 &&
      selected.indexOf('cryptoparams') < 0) {
    selected.unshift('cryptoparams');
  }
  return cloudPullOrder().filter((table: string): boolean => selected.indexOf(table) >= 0);
}

/** Automatic writes may be coalesced only when they target the same table. */
export function coalesceAutomaticPush(pendingTable: string, incomingTable: string): boolean {
  return pendingTable === incomingTable;
}

export function shouldReplayAutomaticPush(completedVersion: number, currentVersion: number): boolean {
  return currentVersion > completedVersion;
}

/**
 * A business-row commit may outlive either mutation-intent backend. Keep the
 * newest revision from the RDB journal and the independent compatibility
 * marker so a repaired cloud runtime can replay the table later.
 */
export function mergeMutationRevisionMaps(
  primary: Record<string, number>,
  compatibility: Record<string, number>
): Record<string, number> {
  const result: Record<string, number> = {};
  const primaryTables: string[] = Object.keys(primary);
  for (let i = 0; i < primaryTables.length; i++) {
    const table: string = primaryTables[i];
    const revision: number = primary[table];
    if (table !== '' && Number.isFinite(revision) && revision > 0) {
      result[table] = Math.floor(revision);
    }
  }
  const compatibilityTables: string[] = Object.keys(compatibility);
  for (let i = 0; i < compatibilityTables.length; i++) {
    const table: string = compatibilityTables[i];
    const revision: number = compatibility[table];
    if (table !== '' && Number.isFinite(revision) &&
      revision > (result[table] || 0)) {
      result[table] = Math.floor(revision);
    }
  }
  return result;
}

/** Clear only the compatibility intent covered by one confirmed upload. */
export function mutationRevisionsAfterAcknowledgement(
  current: Record<string, number>,
  table: string,
  coveredRevision: number
): Record<string, number> {
  const normalized: Record<string, number> =
    mergeMutationRevisionMaps(current, {});
  const result: Record<string, number> = {};
  const tables: string[] = Object.keys(normalized);
  for (let i = 0; i < tables.length; i++) {
    const candidate: string = tables[i];
    if (candidate === table && coveredRevision > 0 &&
      normalized[candidate] <= coveredRevision) {
      continue;
    }
    result[candidate] = normalized[candidate];
  }
  return result;
}

/** Progress.SYNC_FINISH is the only event that confirms the transfer settled. */
export function cloudSyncProgressFinished(schedule: number): boolean {
  return schedule === 2;
}

/** ProgressCode.SUCCESS is meaningful only on the terminal progress event. */
export function cloudSyncProgressSucceeded(schedule: number, code: number): boolean {
  return cloudSyncProgressFinished(schedule) && code === 0;
}

export interface CloudSyncStatisticSnapshot {
  successful: number;
  failed: number;
  remained: number;
}

export interface CloudSyncTableDetailsSnapshot {
  upload: CloudSyncStatisticSnapshot;
  download: CloudSyncStatisticSnapshot;
}

/** A successful code without complete target-table statistics is uncertain. */
export function cloudSyncTargetTableCompleted(
  details: Record<string, CloudSyncTableDetailsSnapshot> | null | undefined,
  table: string
): boolean {
  if (details === null || details === undefined || table.trim().length === 0) { return false; }
  const tableDetails: CloudSyncTableDetailsSnapshot | undefined = details[table];
  if (tableDetails === undefined || tableDetails.upload === undefined ||
    tableDetails.download === undefined) {
    return false;
  }
  const upload: CloudSyncStatisticSnapshot = tableDetails.upload;
  const download: CloudSyncStatisticSnapshot = tableDetails.download;
  return upload.failed === 0 && upload.remained === 0 &&
    download.failed === 0 && download.remained === 0;
}

/** API 23/26 reports the common operational failures through ProgressCode. */
export function classifyCloudSyncProgressCode(code: number): CloudSyncFailureKind {
  if (code === 2 || code === 7) { return 'network'; }
  if (code === 3 || code === 4 || code === 5 || code === 6 || code === 8) {
    return 'cloud_service';
  }
  return code === 0 ? 'none' : 'unknown';
}

/** User-facing bilingual message prioritizing concrete HarmonyOS ProgressCode diagnostics. */
export function cloudSyncProgressFailureMessage(
  progressCode: number,
  table: string,
  fallbackKind: CloudSyncFailureKind
): string {
  if (fallbackKind === 'none') { return ''; }
  if (progressCode < 3 || progressCode > 8 ||
    classifyCloudSyncProgressCode(progressCode) !== fallbackKind) {
    return cloudSyncFailureMessage(fallbackKind);
  }
  const safeTable: string = table.trim().length > 0 ? table.trim() : 'cloud';
  if (progressCode === 7) {
    return t('cloud_backup.cloudsynccoordinatorpolicy.progress_network_strategy', undefined,
      '系统网络策略阻止了云同步（进度码 7），请检查系统云空间网络限制、应用联网权限或切换网络后重试。');
  }
  if (progressCode === 8) {
    return t('cloud_backup.cloudsynccoordinatorpolicy.progress_stop_cloud_sync', undefined,
      '系统已停止云同步（进度码 8），请确认系统设置中的华为云空间同步开关已开启后重试。');
  }
  if (progressCode === 6) {
    return t('cloud_backup.cloudsynccoordinatorpolicy.progress_no_space',
      [{ key: 'table', value: safeTable }],
      '华为云空间拒绝了 {table} 的同步（系统进度码 6：云端空间不足）。其他表的结果已保留；请勿反复覆盖上传。');
  }
  if (progressCode === 5) {
    return t('cloud_backup.cloudsynccoordinatorpolicy.progress_record_limit',
      [{ key: 'table', value: safeTable }],
      '华为云空间中的 {table} 已达到记录上限，其他表的结果已保留。');
  }
  if (progressCode === 4) {
    return t('cloud_backup.cloudsynccoordinatorpolicy.progress_locked_by_others',
      [{ key: 'table', value: safeTable }],
      '华为云空间中的 {table} 正被其他同步任务占用，请稍后重试。');
  }
  if (progressCode === 3) {
    return t('cloud_backup.cloudsynccoordinatorpolicy.progress_cloud_disabled', undefined,
      '系统已关闭华为云空间同步，请在系统设置中启用后重试。');
  }
  return cloudSyncFailureMessage(fallbackKind);
}

export type CloudNetworkStrategyResetResult =
  'default' | 'wifi_cellular_fallback' | 'unchanged';

/**
 * Older releases persisted a Wi-Fi-only app strategy in HarmonyOS datamgr_service,
 * which blocks HarmonyOS PC wired Ethernet and cellular cloud sync with
 * ProgressCode.BLOCKED_BY_NETWORK_STRATEGY (7). Reset to the unrestricted
 * system default first, falling back to explicit [WIFI, CELLULAR] if an OS
 * build rejects the omitted-param reset.
 */
export async function resetCloudNetworkStrategyWithFallback(
  applyDefault: () => Promise<void>,
  applyWifiAndCellular: () => Promise<void>
): Promise<CloudNetworkStrategyResetResult> {
  try {
    await applyDefault();
    return 'default';
  } catch (_defaultErr) {
    try {
      await applyWifiAndCellular();
      return 'wifi_cellular_fallback';
    } catch (_fallbackErr) {
      return 'unchanged';
    }
  }
}

/** Returns -1 after the last allowed retry attempt. */
export function nextCloudSyncRetryDelayMs(attempt: number): number {
  if (attempt === 1) { return 1000; }
  if (attempt === 2) { return 5000; }
  if (attempt === 3) { return 30000; }
  return -1;
}
