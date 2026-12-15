import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DataCrypto } from '../../DataCrypto';
import { CloudStore } from '../../CloudStore';
import { AccountSessionLease } from '../../AccountScopePolicy';
import { SshStoreCryptoAccess } from '../SshStoreCryptoSharedGate';
import { SshStoreCryptoRow, SshStoreCryptoWriter } from '../SshStoreCryptoReceipt';
import { sshStoreCryptoSourceHash } from '../SshStoreCryptoSource';
import { AccountSessionCoordinator } from '../../AccountSessionCoordinator';
import {
  LocalBackupRestoreFence,
  LocalBackupRestoreReason,
  LocalBackupRestoreSectionResult,
  localBackupRestoreSectionResult
} from '../../LocalBackupRestoreReceipt';
import {
  SSH_STORE_PLAIN_PREFIX,
  SshStoreUnavailableReason,
  sshStoresSuspendedForCrypto
} from '../SshStoreCryptoFence';
import {
  appendSshHistory,
  decodeSshProductivityDocument,
  emptySshProductivityDocument,
  encodeSshProductivityDocument,
  normalizeSshSnippet,
  SSH_PRODUCTIVITY_MAX_SNIPPETS,
  SshCommandHistoryV1,
  SshProductivityDocumentV1,
  SshSnippetV1,
  SshStartupCommandV1,
  sshSnippetAllowedAsStartup
} from './SshProductivityPolicy';

export const SSH_PRODUCTIVITY_PREFERENCES_NAME: string = 'RemoteDesktopSshProductivityPrefs';
export const SSH_PRODUCTIVITY_PREFERENCES_KEY: string = 'ssh.productivity.encrypted.v1';
export const SSH_PRODUCTIVITY_LEGACY_CLAIM_KEY: string =
  'ssh.productivity.legacy.claim.v1';

export interface SshProductivityPersistencePort {
  read(context: common.Context, key: string): string | null;
  write(context: common.Context, key: string, value: string): boolean;
  /** Buffered adapters flush and verify a value before it can be treated as durable. */
  confirm?(context: common.Context, key: string, value: string): boolean;
}

export interface SshProductivityCryptoPort {
  ready(): boolean;
  configured(): boolean;
  generation(): number;
  isProtected(value: string): boolean;
  encrypt(value: string): string;
  decrypt(value: string): string;
}

export interface SshProductivityScopeFence {
  ownerScopeId: string;
  generation: number;
  storeInstanceId?: number;
}

export interface SshProductivityScopePort {
  current(): SshProductivityScopeFence;
  cryptoAccess?(owner: string): SshStoreCryptoAccess;
}

export type SshProductivitySettingKind =
  'history' | 'completion' | 'notification' | 'shell';

class HarmonySshProductivityPersistence implements SshProductivityPersistencePort {
  read(context: common.Context, key: string): string | null {
    try {
      const prefs = preferences.getPreferencesSync(context, {
        name: SSH_PRODUCTIVITY_PREFERENCES_NAME
      });
      const value: Object = prefs.getSync(key, '') as Object;
      return typeof value === 'string' ? value as string : null;
    } catch (_err) { return null; }
  }

  write(context: common.Context, key: string, value: string): boolean {
    let prefs: preferences.Preferences | null = null;
    let prior: preferences.ValueType = '';
    let captured: boolean = false;
    try {
      prefs = preferences.getPreferencesSync(context, { name: SSH_PRODUCTIVITY_PREFERENCES_NAME });
      prior = prefs.getSync(key, '');
      captured = true;
      prefs.putSync(key, value);
      prefs.flushSync();
      if (prefs.getSync(key, '') === value) { return true; }
    } catch (_err) { /* The new value is not confirmed. */ }
    if (prefs !== null && captured) {
      try {
        prefs.putSync(key, prior);
        prefs.flushSync();
        if (prefs.getSync(key, '') !== prior) { return false; }
      } catch (_err) { /* The caller retains the source and stage for retry. */ }
    }
    return false;
  }

  confirm(context: common.Context, key: string, value: string): boolean {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: SSH_PRODUCTIVITY_PREFERENCES_NAME });
      if (prefs.getSync(key, '') !== value) { return false; }
      prefs.flushSync();
      return prefs.getSync(key, '') === value;
    } catch (_err) { return false; }
  }
}

class DataCryptoSshProductivityPort implements SshProductivityCryptoPort {
  ready(): boolean { return DataCrypto.getInstance().isReady(); }
  configured(): boolean { return DataCrypto.getInstance().isSetupComplete(); }
  generation(): number { return DataCrypto.getInstance().stateGeneration(); }
  isProtected(value: string): boolean { return DataCrypto.getInstance().isEncrypted(value); }
  encrypt(value: string): string { return DataCrypto.getInstance().encrypt(value); }
  decrypt(value: string): string { return DataCrypto.getInstance().decrypt(value); }
}

class AccountSshProductivityScopePort implements SshProductivityScopePort {
  current(): SshProductivityScopeFence {
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    return { ownerScopeId: scope.ownerScopeId, generation: scope.generation, storeInstanceId: lease?.storeInstanceId };
  }

  cryptoAccess(owner: string): SshStoreCryptoAccess {
    const cloud: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = cloud.currentAccountLease();
    return lease !== null && lease.ownerScopeId === owner ? cloud.sshStoreCryptoAccess(lease, 'commands') : 'denied';
  }
}

export interface SshProductivityRestoreResult {
  snippets: LocalBackupRestoreSectionResult;
  startup: LocalBackupRestoreSectionResult;
}

function rejectRestoreItem(result: LocalBackupRestoreSectionResult, reason: LocalBackupRestoreReason): void {
  result.state = 'retry';
  result.rejected++;
  if (result.reason === '') { result.reason = reason; }
}

function sameRestoreSnippet(left: SshSnippetV1, right: SshSnippetV1): boolean {
  return left.title === right.title && left.description === right.description && left.template === right.template &&
    left.scope === right.scope && left.scopeId === right.scopeId && left.insertOnly === right.insertOnly &&
    JSON.stringify(left.variables) === JSON.stringify(right.variables);
}

function finishRestoreItems(result: LocalBackupRestoreSectionResult, saved: boolean): void {
  if (!saved && result.applied > 0) {
    result.rejected += result.applied;
    result.applied = 0;
    result.reason = 'storage';
    result.state = 'retry';
  } else if (result.rejected === 0) {
    result.state = result.applied > 0 ? 'committed' : result.existing > 0 ? 'existing' : 'missing';
  }
}

export class SshProductivityStore {
  private context: common.Context | null = null;
  private persistence: SshProductivityPersistencePort;
  private crypto: SshProductivityCryptoPort;
  private scope: SshProductivityScopePort;
  private document: SshProductivityDocumentV1 = emptySshProductivityDocument();
  private initialized: boolean = false;
  private persistedCiphertext: string = '';
  private storageKey: string = '';
  private boundOwnerScopeId: string = '';
  private boundScopeGeneration: number = 0;
  private boundStoreInstanceId: number | undefined;
  private boundCryptoGeneration: number = -1;
  private boundCryptoConfigured: boolean = false;
  private restoreFence: LocalBackupRestoreFence | null = null;
  private initFailure: SshStoreUnavailableReason = 'storage';

  constructor(persistence: SshProductivityPersistencePort = new HarmonySshProductivityPersistence(),
    crypto: SshProductivityCryptoPort = new DataCryptoSshProductivityPort(),
    scope: SshProductivityScopePort = new AccountSshProductivityScopePort()) {
    this.persistence = persistence;
    this.crypto = crypto;
    this.scope = scope;
  }

  init(context: common.Context, restoreFence: LocalBackupRestoreFence | null = null): boolean {
    this.restoreFence = restoreFence;
    this.initFailure = 'storage';
    this.clearSensitiveState();
    const owner: string = this.scope.current().ownerScopeId;
    const access: SshStoreCryptoAccess = this.scope.cryptoAccess?.(owner) ?? 'allowed';
    return !sshStoresSuspendedForCrypto(owner) && access !== 'denied' &&
      this.openStorage(context, access === 'allowed');
  }

  private openStorage(context: common.Context, allowLegacyPlaintext: boolean, upgradePlaintext: boolean = true): boolean {
    this.clearSensitiveState();
    const currentScope: SshProductivityScopeFence = this.scope.current();
    if (currentScope.ownerScopeId.trim().length === 0 || currentScope.generation <= 0 ||
      !this.storageAvailable() || !this.restoreWriteAllowed(currentScope)) { return false; }
    this.context = context;
    this.boundOwnerScopeId = currentScope.ownerScopeId.trim();
    this.boundScopeGeneration = currentScope.generation;
    this.boundStoreInstanceId = currentScope.storeInstanceId;
    this.boundCryptoGeneration = this.crypto.generation();
    this.boundCryptoConfigured = this.crypto.configured();
    this.storageKey = this.storageKeyForOwner(this.boundOwnerScopeId);
    let stored: string | null = this.persistence.read(context, this.storageKey);
    if (stored === null) { return false; }
    const rawLegacyClaim: string | null = this.persistence.read(
      context, SSH_PRODUCTIVITY_LEGACY_CLAIM_KEY);
    if (rawLegacyClaim === null) { return false; }
    let legacyClaim: string = this.normalizeLegacyClaim(rawLegacyClaim);
    if (stored.length === 0 && !allowLegacyPlaintext) { return false; }
    if (stored.length === 0) {
      // One-time compatibility migration. A protected legacy payload can be
      // claimed only when the current account DEK authenticates it. Once
      // claimed, other accounts must initialize their own empty encrypted slot.
      const legacy: string | null = this.persistence.read(
        context, SSH_PRODUCTIVITY_PREFERENCES_KEY);
      if (legacy === null) { return false; }
      if (legacy.length > 0 && this.crypto.isProtected(legacy) &&
        (legacyClaim.length === 0 || legacyClaim === this.boundOwnerScopeId)) {
        if (!this.crypto.ready()) { return false; }
        try {
          const migrated: SshProductivityDocumentV1 | null =
            decodeSshProductivityDocument(this.crypto.decrypt(legacy));
          if (migrated === null) { return false; }
          const migratedCiphertext: string = this.crypto.encrypt(
            encodeSshProductivityDocument(migrated));
          if (migratedCiphertext.length === 0 || !this.crypto.isProtected(migratedCiphertext) ||
            !this.writeRestorable(context, this.storageKey, migratedCiphertext)) {
            return false;
          }
          if (legacyClaim !== this.boundOwnerScopeId &&
            !this.writeRestorable(context, SSH_PRODUCTIVITY_LEGACY_CLAIM_KEY,
              this.boundOwnerScopeId)) {
            // The scoped ciphertext is already durable. Leave initialization
            // closed so the same owner retries the claim before another owner
            // can consider the unclaimed legacy payload.
            return false;
          }
          legacyClaim = this.boundOwnerScopeId;
          stored = migratedCiphertext;
        } catch (_err) {
          // Never create an empty owner slot over a recoverable legacy value.
          return false;
        }
      }
    }
    if (stored.length === 0) {
      try {
        const encrypted: string = this.encodeStored(this.document);
        if (encrypted.length === 0 ||
          !this.writeRestorable(context, this.storageKey, encrypted)) {
          return false;
        }
        this.persistedCiphertext = encrypted;
        this.initialized = true;
        return true;
      } catch (_err) { return false; }
    }
    try {
      let decoded: SshProductivityDocumentV1 | null = null;
      try {
        decoded = this.decodeStored(stored);
      } catch (_decodeError) {
        decoded = null;
      }
      if (decoded === null) {
        this.initFailure = 'unreadable';
        return false;
      }
      if (this.crypto.ready() && stored.startsWith(SSH_STORE_PLAIN_PREFIX) && !allowLegacyPlaintext) {
        return false;
      }
      // Enabling app encryption upgrades this owner's plaintext slot only
      // after the encrypted replacement has been durably written.
      if (upgradePlaintext && this.crypto.ready() && !this.crypto.isProtected(stored)) {
        const encrypted: string = this.encodeStored(decoded);
        if (!this.writeRestorable(context, this.storageKey, encrypted)) { return false; }
        stored = encrypted;
      }
      this.document = decoded;
      this.persistedCiphertext = stored;
      if (legacyClaim.length === 0 && !this.repairLegacyClaim(context)) {
        return false;
      }
      this.initialized = true;
      return true;
    } catch (_err) { return false; }
  }

  unavailableReason(): SshStoreUnavailableReason {
    return this.crypto.configured() && !this.crypto.ready() ? 'locked' : this.initFailure;
  }

  /** Snapshot the authorized document through the encrypted staging writer. */
  stageCryptoTransition(context: common.Context, write: SshStoreCryptoWriter, allowLegacyPlaintext: boolean = true): boolean {
    if (!this.crypto.ready()) { return false; }
    this.initFailure = 'storage';
    try {
      if (!this.openStorage(context, allowLegacyPlaintext, false)) { return this.unavailableReason() === 'unreadable'; }
      return write('commands', '', encodeSshProductivityDocument(this.document),
        sshStoreCryptoSourceHash(this.persistedCiphertext));
    } finally {
      this.clearSensitiveState();
    }
  }

  legacyCryptoStageCoversCommands(context: common.Context, owner: string, staged: boolean): boolean {
    const store: string | null = this.persistence.read(context, this.storageKeyForOwner(owner));
    if (store === null) { return false; }
    if (store !== '') { return staged; }
    return !staged && this.persistence.read(context, SSH_PRODUCTIVITY_PREFERENCES_KEY) === '';
  }

  canPromoteCryptoTransition(context: common.Context, owner: string, encrypted: boolean,
    row: SshStoreCryptoRow): boolean {
    const stored: string | null = this.persistence.read(context, this.storageKeyForOwner(owner));
    return this.cryptoStageState(owner, encrypted, row, stored) !== 'conflict';
  }

  /** The main transaction has already committed the target policy. */
  promoteCryptoTransition(context: common.Context, owner: string, encrypted: boolean,
    row: SshStoreCryptoRow): boolean {
    const key: string = this.storageKeyForOwner(owner);
    const before: string | null = this.persistence.read(context, key);
    const state: string = this.cryptoStageState(owner, encrypted, row, before);
    if (before === null || state === 'conflict') { return false; }
    if (state === 'published') {
      return this.persistence.confirm === undefined ? this.persistence.read(context, key) === before :
        this.persistence.confirm(context, key, before);
    }
    const doc: SshProductivityDocumentV1 | null = decodeSshProductivityDocument(row.value);
    if (doc === null) { return false; }
    const stored: string = this.encodeStored(doc);
    return this.persistence.write(context, key, stored) && this.persistence.read(context, key) === stored;
  }

  private cryptoStageState(owner: string, encrypted: boolean,
    row: SshStoreCryptoRow, stored: string | null): string {
    if (row.kind !== 'commands' || row.id !== '' || this.scope.current().ownerScopeId.trim() !== owner ||
      this.crypto.configured() !== encrypted || this.crypto.ready() !== encrypted ||
      stored === null || stored === '') { return 'conflict'; }
    if (sshStoreCryptoSourceHash(stored) === row.sourceHash) { return 'source'; }
    // A write completed on an earlier pass can have a fresh IV. Accept only the exact staged document.
    if (this.crypto.isProtected(stored) !== encrypted) { return 'conflict'; }
    try {
      const published: SshProductivityDocumentV1 | null = this.decodeStored(stored);
      return published !== null && encodeSshProductivityDocument(published) === row.value ? 'published' : 'conflict';
    } catch (_err) {
      return 'conflict';
    }
  }

  /** Remove this owner's ciphertext that no key can open any more, so the store can start over. */
  discardUnreadable(context: common.Context): boolean {
    const scope: SshProductivityScopeFence = this.scope.current();
    const key: string = this.storageKeyForOwner(scope.ownerScopeId);
    if (key.length === 0) { return false; }
    const stored: string | null = this.persistence.read(context, key);
    if (stored === null) { return false; }
    if (sshStoresSuspendedForCrypto(scope.ownerScopeId) ||
      (this.scope.cryptoAccess?.(scope.ownerScopeId) ?? 'allowed') !== 'allowed' ||
      (this.crypto.configured() && !this.crypto.ready())) { return false; }
    return (!this.crypto.configured() && stored.startsWith(SSH_STORE_PLAIN_PREFIX)) ||
      this.persistence.write(context, key, this.encodeStored(emptySshProductivityDocument()));
  }

  isReady(): boolean {
    if (sshStoresSuspendedForCrypto(this.boundOwnerScopeId) || !this.initialized || this.context === null || !this.storageAvailable() ||
      this.crypto.generation() !== this.boundCryptoGeneration ||
      this.crypto.configured() !== this.boundCryptoConfigured) { return false; }
    const currentScope: SshProductivityScopeFence = this.scope.current();
    return this.restoreWriteAllowed(currentScope) && currentScope.ownerScopeId.trim() === this.boundOwnerScopeId &&
      currentScope.generation === this.boundScopeGeneration && currentScope.storeInstanceId === this.boundStoreInstanceId;
  }

  private restoreWriteAllowed(scope: SshProductivityScopeFence): boolean {
    const fence: LocalBackupRestoreFence | null = this.restoreFence;
    return fence === null || (scope.ownerScopeId.trim() === fence.lease.ownerScopeId &&
      scope.generation === fence.lease.generation && fence.isCurrent());
  }

  private writeRestorable(context: common.Context, key: string, value: string): boolean {
    return this.restoreWriteAllowed(this.scope.current()) &&
      this.persistence.write(context, key, value);
  }

  snapshot(): SshProductivityDocumentV1 {
    if (!this.isReady()) { return emptySshProductivityDocument(); }
    return decodeSshProductivityDocument(encodeSshProductivityDocument(this.document)) ??
      emptySshProductivityDocument();
  }

  /** Explicit cold-path refresh used when a Sheet opens in another window.
   * Keystroke and shell-output hot paths must keep snapshot() memory-only. */
  refreshLatest(): boolean {
    return this.readLatestDocument() !== null;
  }

  clearSensitiveState(): void {
    this.context = null;
    this.document = emptySshProductivityDocument();
    this.initialized = false;
    this.persistedCiphertext = '';
    this.storageKey = '';
    this.boundOwnerScopeId = '';
    this.boundScopeGeneration = 0;
    this.boundStoreInstanceId = undefined;
    this.boundCryptoGeneration = -1;
    this.boundCryptoConfigured = false;
  }

  upsertSnippet(snippet: SshSnippetV1): boolean {
    const normalized: SshSnippetV1 | null = normalizeSshSnippet(snippet);
    if (!this.isReady() || normalized === null) { return false; }
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    if (next === null) { return false; }
    const index: number = next.snippets.findIndex(
      (item: SshSnippetV1): boolean => item.id === normalized.id);
    if (index >= 0) { next.snippets[index] = normalized; }
    else {
      if (next.snippets.length >= SSH_PRODUCTIVITY_MAX_SNIPPETS) { return false; }
      next.snippets.push(normalized);
    }
    return this.commit(next);
  }

  removeSnippet(snippetId: string): boolean {
    if (!this.isReady()) { return false; }
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    if (next === null) { return false; }
    next.snippets = next.snippets.filter(
      (item: SshSnippetV1): boolean => item.id !== snippetId.trim());
    next.startupCommands = next.startupCommands.filter(
      (item: SshStartupCommandV1): boolean => item.snippetId !== snippetId.trim());
    return this.commit(next);
  }

  appendHistory(record: SshCommandHistoryV1): boolean {
    if (!this.isReady()) { return false; }
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    return next !== null && this.commit(appendSshHistory(next, record));
  }

  updateHistoryExitCode(historyId: string, exitCode: number | null): boolean {
    if (!this.isReady()) { return false; }
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    if (next === null) { return false; }
    const index: number = next.history.findIndex(
      (item: SshCommandHistoryV1): boolean => item.id === historyId.trim());
    if (index < 0) { return false; }
    next.history[index].exitCode = exitCode === null || !Number.isFinite(exitCode) ? null :
      Math.floor(exitCode);
    return this.commit(next);
  }

  setSetting(kind: SshProductivitySettingKind, enabled: boolean): boolean {
    if (!this.isReady()) { return false; }
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    if (next === null) { return false; }
    if (kind === 'history') { next.settings.historyEnabled = enabled; }
    else if (kind === 'completion') { next.settings.completionEnabled = enabled; }
    else if (kind === 'notification') {
      next.settings.completionNotificationEnabled = enabled;
    } else { next.settings.shellIntegrationEnabled = enabled; }
    return this.commit(next);
  }

  setStartupCommand(command: SshStartupCommandV1): boolean {
    if (!this.isReady() || command.hostId.trim().length === 0 ||
      command.snippetId.trim().length === 0) { return false; }
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    if (next === null) { return false; }
    const snippet: SshSnippetV1 | undefined = next.snippets.find(
      (item: SshSnippetV1): boolean => item.id === command.snippetId.trim());
    if (command.enabled && !sshSnippetAllowedAsStartup(snippet)) { return false; }
    next.startupCommands = next.startupCommands.filter(
      (item: SshStartupCommandV1): boolean => item.hostId !== command.hostId.trim());
    if (command.enabled) {
      next.startupCommands.push({
        hostId: command.hostId.trim(),
        snippetId: command.snippetId.trim(),
        enabled: true
      });
    }
    return this.commit(next);
  }

  /** Add only missing rows. A startup command may not bind to a conflicting local snippet. */
  importBackupProductivity(snippets: SshSnippetV1[], startups: SshStartupCommandV1[],
    restoreSnippets: boolean = true, restoreStartup: boolean = true): SshProductivityRestoreResult {
    const result: SshProductivityRestoreResult = {
      snippets: localBackupRestoreSectionResult('ssh_snippets', 'missing'),
      startup: localBackupRestoreSectionResult('ssh_startup', 'missing')
    };
    const next: SshProductivityDocumentV1 | null = this.readLatestDocument();
    if (next === null) {
      if (restoreSnippets && snippets.length > 0) {
        result.snippets = localBackupRestoreSectionResult('ssh_snippets', 'retry', 0, 0, snippets.length, 'storage');
      }
      if (restoreStartup && startups.length > 0) {
        result.startup = localBackupRestoreSectionResult('ssh_startup', 'retry', 0, 0, startups.length, 'storage');
      }
      return result;
    }
    const snippetById: Map<string, SshSnippetV1> = new Map<string, SshSnippetV1>();
    for (const snippet of next.snippets) { snippetById.set(snippet.id, snippet); }
    const conflictingSnippets: Set<string> = new Set<string>();
    for (const incoming of snippets) {
      const snippet: SshSnippetV1 | null = normalizeSshSnippet(incoming);
      if (snippet === null) {
        if (restoreSnippets) { rejectRestoreItem(result.snippets, 'unreadable'); }
        continue;
      }
      const existing: SshSnippetV1 | undefined = snippetById.get(snippet.id);
      if (existing !== undefined && !sameRestoreSnippet(existing, snippet)) {
        conflictingSnippets.add(snippet.id);
        if (restoreSnippets) { rejectRestoreItem(result.snippets, 'conflict'); }
      } else if (restoreSnippets) {
        if (existing !== undefined) {
          result.snippets.existing++;
        } else if (next.snippets.length >= SSH_PRODUCTIVITY_MAX_SNIPPETS) {
          rejectRestoreItem(result.snippets, 'capacity');
        } else {
          next.snippets.push(snippet);
          snippetById.set(snippet.id, snippet);
          result.snippets.applied++;
        }
      }
    }
    if (restoreStartup) {
      const commandByHost: Map<string, SshStartupCommandV1> = new Map<string, SshStartupCommandV1>();
      for (const command of next.startupCommands) { commandByHost.set(command.hostId, command); }
      for (const incoming of startups) {
        const hostId: string = incoming.hostId.trim();
        const snippetId: string = incoming.snippetId.trim();
        const existing: SshStartupCommandV1 | undefined = commandByHost.get(hostId);
        if (hostId === '' || hostId.length > 96 || snippetId === '' || snippetId.length > 96) {
          rejectRestoreItem(result.startup, 'unreadable');
        } else if (existing !== undefined) {
          if (existing.snippetId !== snippetId || existing.enabled !== incoming.enabled) {
            rejectRestoreItem(result.startup, 'conflict');
          } else if (conflictingSnippets.has(snippetId)) {
            rejectRestoreItem(result.startup, 'missing_dependency');
          } else {
            result.startup.existing++;
          }
        } else if (!incoming.enabled) {
          result.startup.existing++;
        } else if (conflictingSnippets.has(snippetId) || !sshSnippetAllowedAsStartup(snippetById.get(snippetId))) {
          rejectRestoreItem(result.startup, 'missing_dependency');
        } else if (next.startupCommands.length >= 200) {
          rejectRestoreItem(result.startup, 'capacity');
        } else {
          const command: SshStartupCommandV1 = { hostId, snippetId, enabled: true };
          next.startupCommands.push(command);
          commandByHost.set(hostId, command);
          result.startup.applied++;
        }
      }
    }
    let saved: boolean = true;
    if (result.snippets.applied + result.startup.applied > 0) {
      const expected: string = encodeSshProductivityDocument(next);
      saved = this.commit(next);
      const actual: SshProductivityDocumentV1 | null = saved ? this.readLatestDocument() : null;
      saved = actual !== null && encodeSshProductivityDocument(actual) === expected;
    }
    finishRestoreItems(result.snippets, saved);
    finishRestoreItems(result.startup, saved);
    return result;
  }

  /** Every mutation rebases on the latest owner-scoped document. Preference I/O
   * and mutation are synchronous on ArkUI's JS thread, so two open terminal
   * windows cannot overwrite each other's older in-memory snapshot. */
  private readLatestDocument(): SshProductivityDocumentV1 | null {
    if (!this.isReady() || this.context === null ||
      this.scope.cryptoAccess?.(this.boundOwnerScopeId) === 'denied') { return null; }
    try {
      const stored: string | null = this.persistence.read(this.context, this.storageKey);
      if (stored === null || stored.length === 0) {
        this.clearSensitiveState();
        return null;
      }
      if (this.crypto.isProtected(this.persistedCiphertext) && !this.crypto.isProtected(stored)) {
        this.clearSensitiveState();
        return null;
      }
      const decoded: SshProductivityDocumentV1 | null =
        this.decodeStored(stored);
      if (decoded === null) {
        this.clearSensitiveState();
        return null;
      }
      this.document = decoded;
      this.persistedCiphertext = stored;
      return decodeSshProductivityDocument(encodeSshProductivityDocument(decoded));
    } catch (_err) {
      this.clearSensitiveState();
      return null;
    }
  }

  private commit(next: SshProductivityDocumentV1): boolean {
    if (!this.isReady() || this.scope.cryptoAccess?.(this.boundOwnerScopeId) === 'denied') { return false; }
    const normalized: SshProductivityDocumentV1 | null =
      decodeSshProductivityDocument(encodeSshProductivityDocument(next));
    if (normalized === null) { return false; }
    try {
      const encrypted: string = this.encodeStored(normalized);
      if (encrypted.length === 0 ||
        !this.writeRestorable(this.context as common.Context, this.storageKey, encrypted)) {
        if (this.persistedCiphertext.length > 0) {
          this.writeRestorable(this.context as common.Context, this.storageKey,
            this.persistedCiphertext);
        }
        return false;
      }
      this.document = normalized;
      this.persistedCiphertext = encrypted;
      return true;
    } catch (_err) { return false; }
  }

  private storageKeyForOwner(ownerScopeId: string): string {
    const suffix: string = ownerScopeId.trim().replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 96);
    return suffix.length === 0 ? '' : SSH_PRODUCTIVITY_PREFERENCES_KEY + '.' + suffix;
  }

  private storageAvailable(): boolean {
    return this.crypto.ready() || !this.crypto.configured();
  }

  private encodeStored(document: SshProductivityDocumentV1): string {
    const encoded: string = encodeSshProductivityDocument(document);
    if (this.crypto.ready()) {
      const encrypted: string = this.crypto.encrypt(encoded);
      if (encrypted.length === 0 || !this.crypto.isProtected(encrypted)) {
        throw new Error('SSH command encryption failed');
      }
      return encrypted;
    }
    if (this.crypto.configured()) { throw new Error('SSH command storage locked'); }
    return SSH_STORE_PLAIN_PREFIX + encoded;
  }

  private decodeStored(stored: string): SshProductivityDocumentV1 | null {
    if (this.crypto.isProtected(stored)) {
      return this.crypto.ready() ? decodeSshProductivityDocument(this.crypto.decrypt(stored)) : null;
    }
    if (!stored.startsWith(SSH_STORE_PLAIN_PREFIX) || !this.storageAvailable()) { return null; }
    return decodeSshProductivityDocument(stored.slice(SSH_STORE_PLAIN_PREFIX.length));
  }

  private normalizeLegacyClaim(value: string): string {
    const normalized: string = value.trim();
    if (normalized.length === 0) { return ''; }
    if (normalized.length > 96 || !/^[A-Za-z0-9._-]+$/.test(normalized)) {
      // A malformed local marker is treated as already claimed. It may skip
      // legacy recovery, but can never disclose the legacy document.
      return '!invalid-legacy-claim!';
    }
    return normalized;
  }

  private repairLegacyClaim(context: common.Context): boolean {
    const legacy: string | null = this.persistence.read(
      context, SSH_PRODUCTIVITY_PREFERENCES_KEY);
    if (legacy === null) { return false; }
    if (legacy.length === 0 || !this.crypto.isProtected(legacy)) { return true; }
    try {
      const decoded: SshProductivityDocumentV1 | null =
        decodeSshProductivityDocument(this.crypto.decrypt(legacy));
      if (decoded === null) { return true; }
      return this.writeRestorable(context, SSH_PRODUCTIVITY_LEGACY_CLAIM_KEY,
        this.boundOwnerScopeId);
    } catch (_err) {
      // An existing scoped slot remains usable when an unrelated account's
      // legacy ciphertext cannot be authenticated with the current DEK.
      return true;
    }
  }
}
