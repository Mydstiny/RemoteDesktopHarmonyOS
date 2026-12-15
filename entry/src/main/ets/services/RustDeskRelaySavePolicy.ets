import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { RustDeskAccount } from '../model/RustDeskAccount';
import { RustDeskRelayConfig } from '../model/RustDeskRelayConfig';
import {
  DataMutationCode,
  DataMutationResult,
  DataMutationStage
} from './DataMutationResult';
import {
  RustDeskRelayKeyMode,
  resolveRustDeskRelayKey
} from './RustDeskRelayKeyPolicy';
import { t } from './i18n/I18nService';

export type RustDeskRelaySaveRecovery =
  'none' | 'retry' | 'unlock' | 'wait_for_restore' | 'reload' |
  'review_account' | 'review_fields';

export type RustDeskRelayCloudSyncState =
  'not_configured' | 'pending' | 'completed' | 'failed';

export class RustDeskRelayCloudSyncOutcome {
  state: RustDeskRelayCloudSyncState = 'not_configured';
  failureKind: string = '';
}

export class RustDeskRelaySaveResult {
  ok: boolean = false;
  attemptId: string = '';
  relayId: string = '';
  relayIdFingerprint: string = '';
  stage: DataMutationStage = 'committing';
  code: DataMutationCode = 'local_write_failed';
  message: string = '';
  recovery: RustDeskRelaySaveRecovery = 'retry';
  localCommitted: boolean = false;
  cloudSyncRequested: boolean = false;
  cloudSyncState: RustDeskRelayCloudSyncState =
    'not_configured';
  cloudSyncFailureKind: string = '';

  static fromMutation(
    attemptId: string,
    relayId: string,
    mutation: DataMutationResult,
    cloudSyncRequested: boolean = false
  ): RustDeskRelaySaveResult {
    const result = new RustDeskRelaySaveResult();
    result.ok = mutation.ok;
    result.attemptId = attemptId;
    result.relayId = relayId;
    result.relayIdFingerprint = rustDeskRelayIdFingerprint(relayId);
    result.stage = mutation.stage;
    result.code = mutation.code;
    result.message = rustDeskRelaySaveMessage(mutation.code, mutation.message);
    result.recovery = mutation.stage === 'validating'
      ? 'review_fields' : rustDeskRelaySaveRecoveryForCode(mutation.code);
    result.localCommitted = mutation.localCommitted;
    result.cloudSyncRequested = mutation.ok && cloudSyncRequested;
    result.cloudSyncState = mutation.ok && cloudSyncRequested
      ? 'pending' : 'not_configured';
    return result;
  }

  applyCloudSyncState(
    state: RustDeskRelayCloudSyncState,
    failureKind: string = ''
  ): RustDeskRelaySaveResult {
    this.cloudSyncState = state;
    this.cloudSyncRequested =
      state === 'pending' || state === 'completed' ||
      state === 'failed';
    this.cloudSyncFailureKind =
      state === 'failed' ? failureKind : '';
    return this;
  }

  diagnosticSummary(): string {
    return 'attempt=' + this.attemptId + ' relay=' + this.relayIdFingerprint +
      ' stage=' + this.stage + ' code=' + this.code + ' committed=' +
      this.localCommitted.toString() + ' cloud=' +
      this.cloudSyncState +
      (this.cloudSyncFailureKind === ''
        ? '' : ' cloud_failure=' + this.cloudSyncFailureKind);
  }
}

export function rustDeskRelayCloudSyncMessage(
  state: RustDeskRelayCloudSyncState
): string {
  switch (state) {
    case 'completed': return t('rustdesk.rustdeskrelaysavepolicy.48ed23', undefined, '云端上传已完成');
    case 'pending': return t('rustdesk.rustdeskrelaysavepolicy.99d483', undefined, '本地已保存，云端上传待处理；应用会自动重试');
    case 'failed': return t('rustdesk.rustdeskrelaysavepolicy.1da967', undefined, '本地已保存，云端上传失败；可立即重试');
    default: return t('rustdesk.rustdeskrelaysavepolicy.e62a9e', undefined, '本地已保存；当前账号没有开启这类数据的云同步');
  }
}

export function rustDeskRelaySaveRecoveryForCode(
  code: DataMutationCode
): RustDeskRelaySaveRecovery {
  switch (code) {
    case 'unlock_required':
    case 'crypto_lifecycle_blocked':
      return 'unlock';
    case 'restore_in_progress':
      return 'wait_for_restore';
    case 'invalid_data':
      return 'review_account';
    case 'readback_not_found':
    case 'readback_mismatch':
      return 'reload';
    case 'ok':
    case 'unchanged':
      return 'none';
    default:
      return 'retry';
  }
}

export function rustDeskRelaySaveMessage(
  code: DataMutationCode,
  detail: string = ''
): string {
  if (detail.trim().length > 0) { return detail; }
  switch (code) {
    case 'not_ready': return t('rustdesk.rustdeskrelaysavepolicy.ad6097', undefined, '本地数据库正在准备，请稍后重试。');
    case 'unlock_required': return t('rustdesk.rustdeskrelaysavepolicy.7eb1d9', undefined, '加密数据已锁定，请先解锁后再保存。');
    case 'crypto_lifecycle_blocked': return t('rustdesk.rustdeskrelaysavepolicy.23bf31', undefined, '加密数据还没准备好，请先解锁或完成恢复。');
    case 'restore_in_progress': return t('rustdesk.rustdeskrelaysavepolicy.9ee1ee', undefined, '数据恢复正在进行，草稿已保留，请稍后重试。');
    case 'invalid_data': return t('rustdesk.rustdeskrelaysavepolicy.21658b', undefined, '该中继属于其他账号，请切回原账号或重新添加。');
    case 'metadata_write_failed': return t('rustdesk.rustdeskrelaysavepolicy.8c4de0', undefined, '保存已撤销：中继模式配置写入失败，请重试。');
    case 'journal_write_failed': return t('rustdesk.rustdeskrelaysavepolicy.00203e', undefined, '保存已撤销：本机同步记录写入失败，请重试。');
    case 'readback_not_found': return t('rustdesk.rustdeskrelaysavepolicy.4c0372', undefined, '服务器已保存，但读不到刚保存的记录；请重新载入后重试。');
    case 'readback_mismatch': return t('rustdesk.rustdeskrelaysavepolicy.35fa14', undefined, '服务器已保存，但保存后核对不一致；请重新载入后重试。');
    case 'local_write_failed': return t('rustdesk.rustdeskrelaysavepolicy.3e7c00', undefined, '本地数据库写入失败，未保存该服务器。');
    case 'not_found': return t('rustdesk.rustdeskrelaysavepolicy.60635a', undefined, '要编辑的服务器已不存在，请重新载入列表。');
    default: return code === 'ok' ? '' : t('rustdesk.rustdeskrelaysavepolicy.03a6ff', undefined, '服务器保存未完成，请重试。');
  }
}

export function rustDeskRelayIdFingerprint(relayId: string): string {
  if (relayId.trim().length === 0) { return 'none'; }
  const md = cryptoFramework.createMd('SHA256');
  md.updateSync({ data: new util.TextEncoder().encode(
    'RemoteDeskHarmonyOS:rustdesk-relay:v1:' + relayId.trim()) });
  const digest: Uint8Array = new Uint8Array(md.digestSync().data);
  let result: string = '';
  for (let i = 0; i < digest.length && i < 6; i++) {
    result += digest[i].toString(16).padStart(2, '0');
  }
  return result;
}

function accountsMatch(expected: RustDeskAccount[], actual: RustDeskAccount[]): boolean {
  if (expected.length !== actual.length) { return false; }
  for (let i = 0; i < expected.length; i++) {
    const left: RustDeskAccount = expected[i];
    const right: RustDeskAccount = actual[i];
    if (left.id !== right.id || left.relayId !== right.relayId ||
      left.username !== right.username || left.password !== right.password ||
      left.loginStatus !== right.loginStatus || left.lastLoginAt !== right.lastLoginAt ||
      left.createdAt !== right.createdAt) {
      return false;
    }
  }
  return true;
}

/**
 * The relay table stores the credential text without a dedicated keymode
 * column: shared `-k` values carry their mode inside the storage envelope,
 * while public-key values come back as `auto`. Mode comparison must therefore
 * be semantic, not string-based: when either side is `auto`, infer the mode
 * from the credential itself and compare with the explicit side.
 */
export function relayKeyModeSemanticallyMatches(
  expectedMode: RustDeskRelayKeyMode,
  actualMode: RustDeskRelayKeyMode,
  key: string
): boolean {
  if (expectedMode === actualMode) { return true; }
  const expectedExplicit: boolean =
    expectedMode === 'server_public_key' || expectedMode === 'shared_access_key';
  const actualExplicit: boolean =
    actualMode === 'server_public_key' || actualMode === 'shared_access_key';
  if (expectedExplicit && actualMode === 'auto') {
    return resolveRustDeskRelayKey(key, 'auto', false).mode === expectedMode;
  }
  if (actualExplicit && expectedMode === 'auto') {
    return resolveRustDeskRelayKey(key, 'auto', false).mode === actualMode;
  }
  return false;
}

/**
 * Exact post-commit verification without serializing or logging a secret-bearing
 * relay object. createdAt is excluded because RDB owns it for a first insert.
 */
export function rustDeskRelayReadbackMatches(
  expected: RustDeskRelayConfig,
  actual: RustDeskRelayConfig
): boolean {
  return expected.id === actual.id &&
    expected.userId === actual.userId &&
    expected.idServer === actual.idServer &&
    expected.idServerPort === actual.idServerPort &&
    expected.relayServer === actual.relayServer &&
    expected.relayPort === actual.relayPort &&
    expected.apiServer === actual.apiServer &&
    expected.apiUsername === actual.apiUsername &&
    expected.apiPassword === actual.apiPassword &&
    expected.key === actual.key &&
    relayKeyModeSemanticallyMatches(expected.keyMode, actual.keyMode, expected.key) &&
    expected.controlPlaneProfile === actual.controlPlaneProfile &&
    expected.healthStatus === actual.healthStatus &&
    expected.healthLatency === actual.healthLatency &&
    expected.healthCheckedAt === actual.healthCheckedAt &&
    expected.apiLoginStatus === actual.apiLoginStatus &&
    expected.syncVersion === actual.syncVersion &&
    expected.updatedAt === actual.updatedAt &&
    accountsMatch(expected.accounts, actual.accounts);
}

/** Stable-ID retries are idempotent only for the same configuration payload. */
export function rustDeskRelayCreatePayloadMatches(
  expected: RustDeskRelayConfig,
  actual: RustDeskRelayConfig
): boolean {
  return expected.id === actual.id &&
    expected.idServer === actual.idServer &&
    expected.idServerPort === actual.idServerPort &&
    expected.relayServer === actual.relayServer &&
    expected.relayPort === actual.relayPort &&
    expected.apiServer === actual.apiServer &&
    expected.key === actual.key &&
    relayKeyModeSemanticallyMatches(expected.keyMode, actual.keyMode, expected.key) &&
    expected.controlPlaneProfile ===
      actual.controlPlaneProfile;
}
