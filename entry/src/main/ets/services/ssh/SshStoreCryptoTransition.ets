import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { accountSessionLeaseEquals, AccountSessionLease } from '../AccountScopePolicy';
import { CloudStore } from '../CloudStore';
import { CryptoAutoLockService } from '../CryptoAutoLockService';
import { DataCrypto } from '../DataCrypto';
import { setSshStoreRecoveryPending, setSshStoresSuspendedForCrypto, sshStoresSuspendedForCrypto } from './SshStoreCryptoFence';
import {
  sameSshStoreCryptoOrigin, SSH_STORE_CRYPTO_MAX_ROWS, SshStoreCryptoMode, SshStoreCryptoOrigin,
  SshStoreCryptoReceipt, SshStoreCryptoRecovery, SshStoreCryptoSettlement, SshStoreCryptoRow, SshStoreCryptoRowKind, SshStoreCryptoWriter
} from './SshStoreCryptoReceipt';
import {
  createSshCryptoStage, newSshCryptoStagingKey, openSshCryptoStageRow, openSshCryptoStagingKey,
  removeSshCryptoStage, saveSshCryptoStageRow, sshCryptoStageHasExactRows, syncSshCryptoStage, wrapSshCryptoStagingKey
} from './SshStoreCryptoStaging';
import { SshStoreCryptoAccess } from './SshStoreCryptoSharedGate';
import { SshLegacyLogStageCoverage, SshSessionLogStore } from './log/SshSessionLogStore';
import { SshProductivityStore } from './productivity/SshProductivityStore';

let preparation: SshStoreCryptoOrigin | null = null;
interface SshStoreRecovery {
  lease: AccountSessionLease;
  generation: number;
  result: Promise<boolean>;
}

const recoveries: Map<string, SshStoreRecovery> = new Map<string, SshStoreRecovery>();

function interactionCurrent(cloud: CloudStore, lease: AccountSessionLease, generation: number): boolean {
  const crypto: DataCrypto = DataCrypto.getInstance();
  return !CryptoAutoLockService.getInstance().blocksUnlock() &&
    accountSessionLeaseEquals(lease, cloud.currentAccountLease()) &&
    crypto.currentOwnerScopeId() === lease.ownerScopeId && crypto.stateGeneration() === generation;
}

function cleanStage(context: common.Context, cloud: CloudStore, lease: AccountSessionLease,
  origin: SshStoreCryptoOrigin): boolean {
  if (!accountSessionLeaseEquals(lease, cloud.currentAccountLease()) ||
    lease.ownerScopeId !== origin.owner || lease.storeIdentity !== origin.storeIdentity ||
    !sameSshStoreCryptoOrigin(cloud.readSharedSshStoreCryptoGate(lease), origin)) { return false; }
  const receipt: SshStoreCryptoReceipt | null | undefined = cloud.readSshStoreCryptoTransition(lease);
  if (receipt === undefined || (receipt !== null &&
    (!sameSshStoreCryptoOrigin(receipt, origin) || receipt.phase === 'committed'))) { return false; }
  return removeSshCryptoStage(context, origin.id) && cloud.clearSshStoreCryptoTransition(lease, origin);
}

/** The data DEK is used only to read the source. Files are sealed with a fresh SSH-only key. */
export async function prepareSshStoresForKeyChange(context: common.Context,
  mode: SshStoreCryptoMode): Promise<string> {
  const cloud: CloudStore = CloudStore.getInstance();
  const crypto: DataCrypto = DataCrypto.getInstance();
  const lease: AccountSessionLease | null = cloud.currentAccountLease();
  const generation: number = crypto.stateGeneration();
  if (lease === null || !crypto.isReady() || preparation !== null ||
    !(await recoverSshStoreCryptoTransition(context)) || preparation !== null ||
    !crypto.isReady() || !interactionCurrent(cloud, lease, generation)) { return ''; }
  const access: SshStoreCryptoAccess = cloud.sshStoreCryptoAccess(lease);
  if (access !== 'allowed') { return ''; }
  const receipt: SshStoreCryptoReceipt = {
    version: 2, id: util.generateRandomUUID(), owner: lease.ownerScopeId, storeIdentity: lease.storeIdentity,
    mode: mode, phase: 'staging', rows: 0, wrappedKey: '', targetVerifier: ''
  };
  preparation = receipt;
  setSshStoresSuspendedForCrypto(true, receipt.owner);
  let recorded: boolean = false;
  let prepared: boolean = false;
  let key: Uint8Array | null = null;
  try {
    recorded = cloud.saveSshStoreCryptoPreparation(lease, receipt);
    if (!recorded) { return ''; }
    createSshCryptoStage(context, receipt.id);
    const stageKey: Uint8Array = newSshCryptoStagingKey();
    key = stageKey;
    const current = (): boolean => interactionCurrent(cloud, lease, generation) && crypto.isReady() &&
      sameSshStoreCryptoOrigin(cloud.readSharedSshStoreCryptoGate(lease), receipt);
    const write: SshStoreCryptoWriter =
      (kind: SshStoreCryptoRowKind, id: string, value: string, sourceHash: string): boolean => {
      if (!current() || receipt.rows >= SSH_STORE_CRYPTO_MAX_ROWS) { return false; }
      saveSshCryptoStageRow(context, receipt, stageKey, receipt.rows, {
        kind: kind, id: id, value: value, sourceHash: sourceHash
      });
      receipt.rows++;
      return true;
    };
    if (!new SshProductivityStore().stageCryptoTransition(context, write)) { return ''; }
    const logs: SshSessionLogStore = new SshSessionLogStore();
    try {
      if (!(await logs.prepare(context, current)) || !current() ||
        !(await logs.stageCryptoTransition(context, write, current))) { return ''; }
    } finally {
      await logs.release();
    }
    if (!current()) { return ''; }
    syncSshCryptoStage(context, receipt.id);
    receipt.wrappedKey = await wrapSshCryptoStagingKey(receipt, stageKey);
    if (!current()) { return ''; }
    receipt.phase = 'prepared';
    prepared = cloud.saveSshStoreCryptoPreparation(lease, receipt);
    return prepared ? receipt.id : '';
  } catch (_err) {
    return '';
  } finally {
    if (key !== null) { key.fill(0); }
    if (!prepared) {
      if (recorded) { cleanStage(context, cloud, lease, receipt); }
      preparation = null;
      setSshStoresSuspendedForCrypto(false, receipt.owner);
    }
  }
}

async function promoteCommittedStage(context: common.Context, cloud: CloudStore, lease: AccountSessionLease,
  receipt: SshStoreCryptoReceipt): Promise<boolean> {
  const crypto: DataCrypto = DataCrypto.getInstance();
  const generation: number = crypto.stateGeneration();
  const encrypted: boolean = receipt.mode === 'rekey';
  const current = (): boolean => interactionCurrent(cloud, lease, generation) &&
    sameSshStoreCryptoOrigin(cloud.readSharedSshStoreCryptoGate(lease), receipt) &&
    (encrypted
      ? crypto.isSetupComplete() && crypto.keyInstalledForVerifier(receipt.targetVerifier)
      : !crypto.isReady() && !crypto.isSetupComplete() && cloud.getCryptoStatus() === 'disabled');
  const policy: SshStoreCryptoRecovery = cloud.sshStoreCryptoRecoveryPolicy(lease, receipt.id);
  if (!current() || policy === 'blocked') { return false; }

  let key: Uint8Array | null = null;
  const logs: SshSessionLogStore = new SshSessionLogStore();
  try {
    key = await openSshCryptoStagingKey(receipt);
    if (!current() || (policy === 'historical' && !sshCryptoStageHasExactRows(context, receipt))) { return false; }
    if (policy === 'historical' && receipt.rows === 0) {
      // Old versions could commit an empty stage under an unrelated key. Retire only this gate,
      // whether the shared stores were empty or unrecognized by the earlier key.
      return cloud.finishSshStoreCryptoTransition(lease, receipt.id, 'leave_shared_unchanged') &&
        cleanStage(context, cloud, lease, receipt);
    }
    if (!(await logs.prepare(context, current, false, false)) || !current()) { return false; }
    const commands: SshProductivityStore = new SshProductivityStore();
    let settlement: SshStoreCryptoSettlement = policy === 'historical' ? 'proved_historical' : 'publish';
    let stagedCommands: boolean = false;
    let stagedIndex: string | null = null;
    const stagedChunks: Set<string> = new Set<string>();
    // Authenticate and verify the whole source before the first write. A failed later write is retryable
    // because each row accepts the exact source hash or an already published target.
    for (const publish of [false, true]) {
      for (let i: number = 0; i < receipt.rows; i++) {
        if (i > 0 && i % 16 === 0) {
          await new Promise<void>((resolve): void => { setTimeout(resolve, 0); });
        }
        if (!current()) { return false; }
        const row: SshStoreCryptoRow = openSshCryptoStageRow(context, receipt, key, i);
        if (policy === 'historical' && !publish) {
          if (row.kind === 'commands') {
            if (stagedCommands) { return false; }
            stagedCommands = true;
          } else if (row.kind === 'log_index') {
            if (stagedIndex !== null) { return false; }
            stagedIndex = row.value;
          } else {
            if (stagedChunks.has(row.id)) { return false; }
            stagedChunks.add(row.id);
          }
        }
        const saved: boolean = publish
          ? (row.kind === 'commands' ? commands.promoteCryptoTransition(context, lease.ownerScopeId, encrypted, row)
            : logs.promoteCryptoTransition(context, lease.ownerScopeId, encrypted, row))
          : (row.kind === 'commands' ? commands.canPromoteCryptoTransition(context, lease.ownerScopeId, encrypted, row)
            : logs.canPromoteCryptoTransition(context, lease.ownerScopeId, encrypted, row));
        if (!saved) { return false; }
      }
      if (policy === 'historical' && !publish) {
        if (!commands.legacyCryptoStageCoversCommands(context, lease.ownerScopeId, stagedCommands)) { return false; }
        const coverage: SshLegacyLogStageCoverage =
          await logs.legacyCryptoStageCoverage(context, lease.ownerScopeId, stagedIndex, stagedChunks);
        if (!current() || coverage === 'conflict') { return false; }
        if (coverage === 'unclaimed') {
          if (!stagedCommands || receipt.rows !== 1) { return false; }
          // Keep recovery possible for the unrelated or unclaimed S1 logs. The authenticated command
          // still needs its durable write and readback before its original staging data can be removed.
          settlement = 'proved_commands_only';
        }
      }
    }
    return current() && cloud.finishSshStoreCryptoTransition(lease, receipt.id, settlement) &&
      cleanStage(context, cloud, lease, receipt);
  } finally {
    if (key !== null) { key.fill(0); }
    await logs.release();
  }
}

/** Only the origin may abandon a prepared stage, recover a committed stage, or release an orphan gate. */
export function recoverSshStoreCryptoTransition(context: common.Context): Promise<boolean> {
  const cloud: CloudStore = CloudStore.getInstance();
  const lease: AccountSessionLease | null = cloud.currentAccountLease();
  if (lease === null || preparation?.owner === lease.ownerScopeId) { return Promise.resolve(false); }
  const gate: SshStoreCryptoOrigin | null | undefined = cloud.readSharedSshStoreCryptoGate(lease);
  if (gate === undefined || (gate !== null && gate.storeIdentity !== lease.storeIdentity)) {
    setSshStoreRecoveryPending(true, lease.ownerScopeId);
    return Promise.resolve(false);
  }
  const receipt: SshStoreCryptoReceipt | null | undefined = cloud.readSshStoreCryptoTransition(lease);
  setSshStoreRecoveryPending(gate !== null || receipt !== null, lease.ownerScopeId);
  if (receipt === undefined || (receipt !== null && !sameSshStoreCryptoOrigin(gate, receipt))) {
    return Promise.resolve(false);
  }
  if (gate === null) { return Promise.resolve(true); }
  const generation: number = DataCrypto.getInstance().stateGeneration();
  const inFlight: SshStoreRecovery | undefined = recoveries.get(lease.ownerScopeId);
  if (inFlight !== undefined) {
    if (accountSessionLeaseEquals(inFlight.lease, lease) && inFlight.generation === generation) {
      return inFlight.result;
    }
    // A same-owner reopen or unlock must get its own attempt after the stale one releases the gate.
    return inFlight.result.then((): Promise<boolean> => interactionCurrent(cloud, lease, generation)
      ? recoverSshStoreCryptoTransition(context) : Promise.resolve(false));
  }
  setSshStoresSuspendedForCrypto(true, lease.ownerScopeId);
  const recovery: Promise<boolean> = Promise.resolve().then(async (): Promise<boolean> => {
    if (receipt === null || receipt.phase !== 'committed') { return cleanStage(context, cloud, lease, gate); }
    return await promoteCommittedStage(context, cloud, lease, receipt);
  }).catch((): boolean => false).finally((): void => {
    recoveries.delete(lease.ownerScopeId);
    setSshStoresSuspendedForCrypto(false, lease.ownerScopeId);
  });
  recoveries.set(lease.ownerScopeId, { lease: lease, generation: generation, result: recovery });
  return recovery;
}

export function reopenSshStores(context: common.Context, id: string): Promise<boolean> {
  const prepared: SshStoreCryptoOrigin | null = preparation;
  if (prepared === null || id === '' || id !== prepared.id) { return Promise.resolve(false); }
  preparation = null;
  setSshStoresSuspendedForCrypto(false, prepared.owner);
  return recoverSshStoreCryptoTransition(context);
}

export async function encryptSshStoresIfUnlocked(context: common.Context): Promise<void> {
  const cloud: CloudStore = CloudStore.getInstance();
  const lease: AccountSessionLease | null = cloud.currentAccountLease();
  const generation: number = DataCrypto.getInstance().stateGeneration();
  if (lease === null) { return; }
  const current = (): boolean => interactionCurrent(cloud, lease, generation) &&
    !sshStoresSuspendedForCrypto(lease.ownerScopeId);
  if (!(await recoverSshStoreCryptoTransition(context)) || !current()) { return; }
  const logs: SshSessionLogStore = new SshSessionLogStore();
  try {
    new SshProductivityStore().init(context);
    if (await logs.prepare(context) && current()) { logs.init(context); }
  } catch (_err) {
    // Storage failures retain the source bytes and can be retried on unlock.
  } finally {
    await logs.release();
  }
}

/** Commands are per account. The existing reset UI retains its separate cleanup contract. */
export function discardUnreadableSshCommands(context: common.Context): boolean {
  try { return new SshProductivityStore().discardUnreadable(context); } catch (_err) { return false; }
}
