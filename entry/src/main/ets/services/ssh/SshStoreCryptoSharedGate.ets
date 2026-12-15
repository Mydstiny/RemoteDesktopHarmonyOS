import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { sameSshStoreCryptoOrigin, SshStoreCryptoOrigin, validSshStoreCryptoId } from './SshStoreCryptoReceipt';

const GATE_PREFERENCES: string = 'RemoteDesktopSshCryptoRecovery';
const OWNER_GATE_PREFIX: string = 'ssh.crypto.gate.v1.';

/** Device-wide Preferences are shared by both stores for an owner. */
export function readSshStoreCryptoSharedGate(context: common.Context, owner: string):
  SshStoreCryptoOrigin | null | undefined {
  if (owner.length === 0) { return undefined; }
  try {
    const prefs = preferences.getPreferencesSync(context, { name: GATE_PREFERENCES });
    const raw: preferences.ValueType = prefs.getSync(OWNER_GATE_PREFIX + owner, '');
    if (raw === '') { return null; }
    if (typeof raw !== 'string') { return undefined; }
    const gate: SshStoreCryptoOrigin = JSON.parse(raw) as SshStoreCryptoOrigin;
    if (gate.owner !== owner || typeof gate.storeIdentity !== 'string' || gate.storeIdentity.length === 0 ||
      typeof gate.id !== 'string' || !validSshStoreCryptoId(gate.id)) { return undefined; }
    return { id: gate.id, owner: gate.owner, storeIdentity: gate.storeIdentity };
  } catch (_error) {
    return undefined;
  }
}

function writeGate(context: common.Context, owner: string, raw: string, restoreOnFailure: string = ''): boolean {
  const key: string = OWNER_GATE_PREFIX + owner;
  let prefs: preferences.Preferences | null = null;
  try {
    prefs = preferences.getPreferencesSync(context, { name: GATE_PREFERENCES });
    prefs.putSync(key, raw);
    prefs.flushSync();
    if (prefs.getSync(key, '') === raw) { return true; }
  } catch (_error) { /* The write is not confirmed. */ }
  if (prefs !== null && restoreOnFailure !== '') {
    // A failed flush can still leave the unpublished empty value in the Preferences cache.
    try { prefs.putSync(key, restoreOnFailure); } catch (_error) { /* Disk recovery retries this gate. */ }
  }
  return false;
}

export function acquireSshStoreCryptoSharedGate(context: common.Context, origin: SshStoreCryptoOrigin): boolean {
  if (readSshStoreCryptoSharedGate(context, origin.owner) !== null) { return false; }
  const gate: SshStoreCryptoOrigin = { id: origin.id, owner: origin.owner, storeIdentity: origin.storeIdentity };
  return writeGate(context, origin.owner, JSON.stringify(gate));
}

export function releaseSshStoreCryptoSharedGate(context: common.Context, origin: SshStoreCryptoOrigin): boolean {
  const gate: SshStoreCryptoOrigin | null | undefined = readSshStoreCryptoSharedGate(context, origin.owner);
  return gate === null || (gate !== undefined && sameSshStoreCryptoOrigin(gate, origin) &&
    writeGate(context, origin.owner, '', JSON.stringify(gate)));
}

const OWNER_EFFECTIVE_PREFIX: string = 'ssh.crypto.effective.v1.';
export const SSH_STORE_PLAIN_CONTRACT: string = 'plain';

export type SshStoreCryptoAccess = 'allowed' | 'legacy' | 'denied';
export type SshStoreContractTarget = 'commands' | 'logs' | 'both';

export interface SshStoreEffectiveContract extends SshStoreCryptoOrigin {
  contract: string;
}

export interface SshStoreContractPublication extends SshStoreEffectiveContract {
  previousId: string;
  target?: SshStoreContractTarget;
}

export interface SshStoreEffectiveContracts extends SshStoreCryptoOrigin {
  version: number;
  commands: SshStoreEffectiveContract | null;
  logs: SshStoreEffectiveContract | null;
}

function validEffectiveContract(entry: SshStoreEffectiveContract, owner: string): boolean {
  return entry !== null && typeof entry === 'object' &&
    entry.owner === owner && typeof entry.id === 'string' && validSshStoreCryptoId(entry.id) &&
    typeof entry.storeIdentity === 'string' && entry.storeIdentity.length > 0 &&
    typeof entry.contract === 'string' && (entry.contract === SSH_STORE_PLAIN_CONTRACT ||
      /^[0-9a-f]{64}$/.test(entry.contract));
}

export function parseSshStoreContractPublication(raw: string, owner: string): SshStoreContractPublication | undefined {
  try {
    const entry: SshStoreContractPublication = JSON.parse(raw) as SshStoreContractPublication;
    if (validEffectiveContract(entry, owner) && typeof entry.previousId === 'string' &&
      (entry.target === undefined || entry.target === 'commands' || entry.target === 'logs' || entry.target === 'both')) {
      return entry;
    }
  } catch (_error) {}
  return undefined;
}

function parseSshStoreEffectiveContracts(raw: preferences.ValueType, owner: string):
  SshStoreEffectiveContracts | null | undefined {
  if (raw === '') { return null; }
  if (typeof raw !== 'string') { return undefined; }
  try {
    const record: SshStoreEffectiveContracts = JSON.parse(raw) as SshStoreEffectiveContracts;
    if (record === null || typeof record !== 'object') { return undefined; }
    if (record.version === 2) {
      if (record.owner !== owner || typeof record.id !== 'string' || !validSshStoreCryptoId(record.id) ||
        typeof record.storeIdentity !== 'string' || record.storeIdentity.length === 0 ||
        (record.commands !== null && !validEffectiveContract(record.commands, owner)) ||
        (record.logs !== null && !validEffectiveContract(record.logs, owner))) { return undefined; }
      if (!sameSshStoreCryptoOrigin(record.commands, record) && !sameSshStoreCryptoOrigin(record.logs, record)) {
        return undefined;
      }
      return record;
    }
    if (record.version !== undefined) { return undefined; }
    const entry: SshStoreEffectiveContract = JSON.parse(raw) as SshStoreEffectiveContract;
    if (validEffectiveContract(entry, owner)) {
      return { version: 2, id: entry.id, owner: entry.owner, storeIdentity: entry.storeIdentity, commands: entry, logs: entry };
    }
  } catch (_error) {}
  return undefined;
}

export function readSshStoreEffectiveContracts(context: common.Context, owner: string):
  SshStoreEffectiveContracts | null | undefined {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: GATE_PREFERENCES });
    return parseSshStoreEffectiveContracts(prefs.getSync(OWNER_EFFECTIVE_PREFIX + owner, ''), owner);
  } catch (_error) { return undefined; }
}

const uncertainContractWrites: Set<string> = new Set<string>();

function sameEffectiveContract(left: SshStoreEffectiveContract | null, right: SshStoreEffectiveContract): boolean {
  return left !== null && sameSshStoreCryptoOrigin(left, right) && left.contract === right.contract;
}

/** Publish one or both stores atomically. Closing the temporary gate cannot erase their effective policies. */
export function publishSshStoreEffectiveContract(context: common.Context, entry: SshStoreEffectiveContract,
  previousId: string, target: SshStoreContractTarget = 'both'): boolean {
  const key: string = OWNER_EFFECTIVE_PREFIX + entry.owner;
  let prefs: preferences.Preferences | null = null;
  let prior: preferences.ValueType = '';
  let attempted: boolean = false;
  try {
    prefs = preferences.getPreferencesSync(context, { name: GATE_PREFERENCES });
    prior = prefs.getSync(key, '');
    const current: SshStoreEffectiveContracts | null | undefined = parseSshStoreEffectiveContracts(prior, entry.owner);
    if (current === undefined || (current?.id !== entry.id && (current?.id ?? '') !== previousId)) { return false; }
    if (current?.id === entry.id && (!sameSshStoreCryptoOrigin(current, entry) ||
      (target !== 'logs' && !sameEffectiveContract(current.commands, entry)) ||
      (target !== 'commands' && !sameEffectiveContract(current.logs, entry)))) { return false; }
    const published: SshStoreEffectiveContract = {
      id: entry.id, owner: entry.owner, storeIdentity: entry.storeIdentity, contract: entry.contract
    };
    const record: SshStoreEffectiveContracts = {
      version: 2, id: entry.id, owner: entry.owner, storeIdentity: entry.storeIdentity,
      commands: target === 'logs' ? current?.commands ?? null : published,
      logs: target === 'commands' ? current?.logs ?? null : published
    };
    // Preserve the older single-entry representation when both policies were published together.
    const raw: string = JSON.stringify(target === 'both' ? published : record);
    uncertainContractWrites.add(entry.owner);
    attempted = true;
    prefs.putSync(key, raw);
    prefs.flushSync();
    if (prefs.getSync(key, '') !== raw) { throw new Error('SSH contract readback failed'); }
    uncertainContractWrites.delete(entry.owner);
    return true;
  } catch (_error) {
    if (attempted && prefs !== null) {
      try { prefs.putSync(key, prior); } catch (_undoError) {}
    }
    return false;
  }
}

export function sshStoreContractWriteUncertain(owner: string): boolean {
  return uncertainContractWrites.has(owner);
}
