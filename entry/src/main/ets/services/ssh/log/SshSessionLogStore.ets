import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { AccountSessionCoordinator } from '../../AccountSessionCoordinator';
import { DataCrypto } from '../../DataCrypto';
import { CloudStore } from '../../CloudStore';
import { accountSessionLeaseEquals, AccountSessionLease } from '../../AccountScopePolicy';
import { SshStoreCryptoAccess } from '../SshStoreCryptoSharedGate';
import { SshStoreCryptoRow, SshStoreCryptoWriter } from '../SshStoreCryptoReceipt';
import { sshStoreCryptoSourceHash } from '../SshStoreCryptoSource';
import {
  SSH_STORE_PLAIN_PREFIX,
  SshStoreUnavailableReason,
  sshStoresSuspendedForCrypto
} from '../SshStoreCryptoFence';
import {
  addSshSessionLogBookmark,
  appendSshSessionLogRecord,
  continueSshSessionLogSearch,
  createSshSessionLogSearchCursor,
  decodeSshSessionLogDocument,
  emptySshSessionLogDocument,
  encodeSshSessionLogDocument,
  exportSshSessionLog,
  pruneSshSessionLogDocument,
  removeSshSessionLogBookmark,
  searchSshSessionLog,
  SshSessionLogBookmarkV1,
  SshSessionLogChunkV1,
  SshSessionLogDocumentV1,
  SshSessionLogExportResultV1,
  SshSessionLogIdentityV1,
  SshSessionLogRecordV1,
  SshSessionLogSearchCursorV1,
  SshSessionLogSearchHitV1,
  SshSessionLogSettingsV1,
  SSH_SESSION_LOG_SEARCH_WORK_BUDGET
} from './SshSessionLogPolicy';

/**
 * The index contains only chunk metadata/bookmarks/settings. Each chunk is a
 * separately encrypted value, so appending a line does not rewrite a 10 MiB
 * document on the ArkUI thread. Implementations are local-only by contract.
 */
export interface SshSessionLogChunkIndexV1 {
  id: string;
  hostId: string;
  sessionId: number;
  generation: number;
  createdAt: number;
  updatedAt: number;
  byteSize: number;
}

export interface SshSessionLogIndexV1 {
  schemaVersion: number;
  settings: SshSessionLogSettingsV1;
  chunks: Array<SshSessionLogChunkIndexV1>;
  bookmarks: Array<SshSessionLogBookmarkV1>;
}

interface SshSessionLogPendingWriteV1 {
  id: string;
  serialized: string;
  ciphertext: string;
}

type SshLegacyLogOwnership = 'empty' | 'other_owner' | 'possibly_owned' | 'storage_error';
export type SshLegacyLogStageCoverage = 'covered' | 'unclaimed' | 'conflict';

export interface SshSessionLogPersistencePort {
  /** Open/migrate the local-only persistence before synchronous reads/writes. */
  prepare(context: common.Context, ownerScope?: string, crypto?: SshSessionLogCryptoPort,
    current?: () => boolean, allowLegacyPlaintext?: boolean, migrate?: boolean): Promise<boolean>;
  release?(): Promise<void>;
  readLegacyLogOwnership?(context: common.Context, owner: string): Promise<SshLegacyLogOwnership>;
  /** null means absent; undefined means the storage read could not be verified. */
  readIndex(context: common.Context): string | null | undefined;
  writeIndex(context: common.Context, value: string): boolean;
  readChunk(context: common.Context, chunkId: string): string | null | undefined;
  /** Return exact storage row IDs so orphan cleanup addresses the real row. */
  listChunkIds(context: common.Context): Array<string> | null;
  writeChunk(context: common.Context, chunkId: string, value: string): boolean;
  removeChunk(context: common.Context, chunkId: string): boolean;
}

export interface SshSessionLogCryptoPort {
  ready(): boolean;
  configured(): boolean;
  /** Owner scope bound to the current account/device-local session. */
  ownerScope(): string;
  generation?(): number;
  lease?(): AccountSessionLease | null;
  cryptoAccess?(lease: AccountSessionLease): SshStoreCryptoAccess;
  encrypt(value: string): string;
  decrypt(value: string): string;
  /** Optional v3 scoped AEAD encryption/decryption (falls back to encrypt/decrypt in legacy mocks). */
  encryptScoped?(table: string, recordId: string, field: string, value: string): string;
  decryptScoped?(table: string, recordId: string, field: string, value: string): string;
}

export const SSH_SESSION_LOG_DATABASE_NAME: string = 'remotedesktop_ssh_session_log.db';
export const SSH_SESSION_LOG_DATABASE_VERSION: number = 1;
export const SSH_SESSION_LOG_INDEX_TABLE: string = 'sshlogindex';
export const SSH_SESSION_LOG_CHUNK_TABLE: string = 'sshlogchunks';
const SSH_SESSION_LOG_INDEX_ROW_ID: string = 'root';

function normalizedLogOwnerScope(ownerScope: string): string {
  const trimmed: string = ownerScope.trim();
  return trimmed === '' || trimmed === 'local' ? 'device-local' : trimmed;
}

/** Pure deterministic FNV-1a 64-bit hex tag so DB filenames stay short, portable, and kit-free. */
function ownerScopeTag(ownerScope: string): string {
  const normalized: string = normalizedLogOwnerScope(ownerScope);
  let h1: number = 0x811c9dc5;
  let h2: number = 0x9e3779b9;
  for (let i = 0; i < normalized.length; i++) {
    const ch: number = normalized.charCodeAt(i);
    h1 ^= ch;
    h1 = Math.imul(h1, 0x01000193) >>> 0;
    h2 ^= (ch + i) & 0xff;
    h2 = Math.imul(h2, 0x85ebca6b) >>> 0;
  }
  return h1.toString(16).padStart(8, '0') + h2.toString(16).padStart(8, '0');
}

export function sshSessionLogDatabaseNameForOwner(ownerScope: string): string {
  return 'remotedesktop_ssh_session_log_' + ownerScopeTag(ownerScope) + '.db';
}

/**
 * Local-only per-account S3 encrypted RDB adapter (P0-11, D6).
 * Each account gets its own encrypted S3 SQLite file; legacy unowned
 * `remotedesktop_ssh_session_log.db` is migrated ONLY when ownership is proven
 * (`plain:v1:<owner>` or current DEK cleanly decrypts `root`).
 */
class HarmonySshSessionLogPersistence implements SshSessionLogPersistencePort {
  private store: relationalStore.RdbStore | null = null;
  private initialized: boolean = false;
  private openedOwner: string = '';
  private initPromise: Promise<boolean> | null = null;
  private lifecycle: number = 0;
  private legacyCheckedOwners: Set<string> = new Set<string>();

  async prepare(context: common.Context, ownerScope: string = '', crypto?: SshSessionLogCryptoPort,
    current: () => boolean = (): boolean => true, allowLegacyPlaintext: boolean = true,
    migrate: boolean = true): Promise<boolean> {
    const targetOwner: string = normalizedLogOwnerScope(
      ownerScope !== '' ? ownerScope : AccountSessionCoordinator.getInstance().currentScope().ownerScopeId);
    const lifecycle: number = this.lifecycle;
    const stillOpen = (): boolean => this.lifecycle === lifecycle && current();
    while (this.initPromise !== null) { await this.initPromise; }
    if (!stillOpen()) { return false; }
    const opening: Promise<boolean> = this.openAndMigrate(context, targetOwner, crypto, stillOpen, allowLegacyPlaintext, migrate);
    this.initPromise = opening;
    try {
      return await opening;
    } finally {
      if (this.initPromise === opening) { this.initPromise = null; }
    }
  }

  private async openAndMigrate(context: common.Context, targetOwner: string, crypto: SshSessionLogCryptoPort | undefined,
    current: () => boolean, allowLegacyPlaintext: boolean, migrate: boolean): Promise<boolean> {
    if (!this.initialized || this.store === null || this.openedOwner !== targetOwner) {
      if (!(await this.open(context, targetOwner, current))) { return false; }
    }
    const store: relationalStore.RdbStore | null = this.store;
    const storeCurrent = (): boolean => current() && store !== null && this.store === store &&
      this.openedOwner === targetOwner;
    if (!storeCurrent() || store === null) { return false; }
    return (!migrate ||
      await this.maybeMigrateLegacyOwnedRows(context, targetOwner, crypto, store, storeCurrent, allowLegacyPlaintext)) &&
      storeCurrent();
  }

  async release(): Promise<void> {
    this.lifecycle++;
    const store: relationalStore.RdbStore | null = this.detachStore();
    try {
      if (this.initPromise !== null) { await this.initPromise; }
    } finally {
      if (store !== null) { await store.close(); }
    }
  }

  private detachStore(): relationalStore.RdbStore | null {
    const store: relationalStore.RdbStore | null = this.store;
    this.store = null;
    this.initialized = false;
    this.openedOwner = '';
    return store;
  }

  private async open(context: common.Context, targetOwner: string, current: () => boolean): Promise<boolean> {
    const previous: relationalStore.RdbStore | null = this.detachStore();
    if (previous !== null) {
      try { await previous.close(); } catch (_closeError) {}
    }
    if (!current()) { return false; }
    let opened: relationalStore.RdbStore | null = null;
    try {
      const config: relationalStore.StoreConfig = {
        name: sshSessionLogDatabaseNameForOwner(targetOwner),
        securityLevel: relationalStore.SecurityLevel.S3,
        encrypt: true
      };
      const store: relationalStore.RdbStore = await relationalStore.getRdbStore(context, config);
      opened = store;
      if (!current() || store.version > SSH_SESSION_LOG_DATABASE_VERSION) { return false; }
      await store.executeSql(
        'CREATE TABLE IF NOT EXISTS ' + SSH_SESSION_LOG_INDEX_TABLE + ' (' +
        'id TEXT PRIMARY KEY, ciphertext TEXT NOT NULL, updatedat INTEGER NOT NULL)');
      if (!current()) { return false; }
      await store.executeSql(
        'CREATE TABLE IF NOT EXISTS ' + SSH_SESSION_LOG_CHUNK_TABLE + ' (' +
        'id TEXT PRIMARY KEY, ciphertext TEXT NOT NULL, updatedat INTEGER NOT NULL)');
      if (!current()) { return false; }
      await store.executeSql('CREATE INDEX IF NOT EXISTS idx_sshlogchunks_updated ' +
        'ON ' + SSH_SESSION_LOG_CHUNK_TABLE + ' (updatedat)');
      if (!current()) { return false; }
      store.version = SSH_SESSION_LOG_DATABASE_VERSION;
      this.store = store;
      this.openedOwner = targetOwner;
      this.initialized = true;
      opened = null;
      return true;
    } catch (_err) {
      return false;
    } finally {
      if (opened !== null) {
        try { await opened.close(); } catch (_closeError) {}
      }
    }
  }

  private async openExistingLegacyStore(context: common.Context): Promise<relationalStore.RdbStore | null> {
    try {
      if (!(await fileIo.stat(context.databaseDir + '/rdb/' + SSH_SESSION_LOG_DATABASE_NAME)).isFile()) {
        throw new Error('Invalid legacy SSH log path');
      }
    } catch (error) {
      if ((error as BusinessError).code === 13900002) { return null; }
      throw new Error('Legacy SSH log path unavailable');
    }
    // Read-only also prevents a new file if the source disappears after the existence check.
    return await relationalStore.getRdbStore(context, {
      name: SSH_SESSION_LOG_DATABASE_NAME, securityLevel: relationalStore.SecurityLevel.S1, isReadOnly: true
    });
  }

  private async legacyLogTableExists(store: relationalStore.RdbStore, table: string): Promise<boolean> {
    const tables: relationalStore.ResultSet = await store.querySql(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=?", [table]);
    try {
      if (tables.rowCount < 0 || tables.rowCount > 1) { throw new Error('Legacy SSH log schema unavailable'); }
      return tables.rowCount === 1;
    } finally {
      tables.close();
    }
  }

  private async legacyLogTableHasRows(store: relationalStore.RdbStore, table: string): Promise<boolean> {
    if (!await this.legacyLogTableExists(store, table)) { return false; }
    const rows: relationalStore.ResultSet = await store.querySql('SELECT id FROM ' + table + ' LIMIT 1');
    try {
      if (rows.rowCount < 0 || rows.rowCount > 1) { throw new Error('Legacy SSH log inventory unavailable'); }
      return rows.rowCount === 1;
    } finally {
      rows.close();
    }
  }

  async readLegacyLogOwnership(context: common.Context, owner: string): Promise<SshLegacyLogOwnership> {
    let legacy: relationalStore.RdbStore | null = null;
    try {
      legacy = await this.openExistingLegacyStore(context);
      if (legacy === null) { return 'empty'; }
      const root: string | null | undefined = await this.legacyLogTableExists(legacy, SSH_SESSION_LOG_INDEX_TABLE)
        ? await this.readStoreValueAsync(legacy, SSH_SESSION_LOG_INDEX_TABLE, SSH_SESSION_LOG_INDEX_ROW_ID) : null;
      if (root === undefined) { return 'storage_error'; }
      if (root === null) {
        return await this.legacyLogTableHasRows(legacy, SSH_SESSION_LOG_INDEX_TABLE) ||
          await this.legacyLogTableHasRows(legacy, SSH_SESSION_LOG_CHUNK_TABLE) ? 'possibly_owned' : 'empty';
      }
      if (root.startsWith(SSH_STORE_PLAIN_PREFIX)) {
        const plainOwner: string = plainIndexOwner(root).trim();
        const serialized: string = root.slice(root.indexOf('\n') + 1);
        if (plainOwner !== '' && normalizedLogOwnerScope(plainOwner) !== normalizedLogOwnerScope(owner) &&
          decodeIndex(serialized) !== null) { return 'other_owner'; }
      }
      // Without the former DEK an encrypted or malformed root has no reliable owner attribution.
      return 'possibly_owned';
    } catch (_error) {
      return 'storage_error';
    } finally {
      if (legacy !== null) {
        try { await legacy.close(); } catch (_error) { /* The read-only source was never changed. */ }
      }
    }
  }

  /**
   * D6 verified-ownership-only migration from legacy unowned S1 DB into current owner's S3 DB.
   * Never deletes legacy DB and never attributes unverified ciphertext to another account.
   */
  private async maybeMigrateLegacyOwnedRows(context: common.Context, targetOwner: string,
    crypto: SshSessionLogCryptoPort | undefined, store: relationalStore.RdbStore, current: () => boolean,
    allowLegacyPlaintext: boolean): Promise<boolean> {
    if (this.legacyCheckedOwners.has(targetOwner)) { return true; }
    if (!current()) { return false; }
    const existing: string | null | undefined =
      await this.readStoreValueAsync(store, SSH_SESSION_LOG_INDEX_TABLE, SSH_SESSION_LOG_INDEX_ROW_ID);
    if (!current() || existing === undefined) { return false; }
    if (existing !== null) {
      this.legacyCheckedOwners.add(targetOwner);
      return true;
    }
    let legacyStore: relationalStore.RdbStore | null = null;
    try {
      legacyStore = await this.openExistingLegacyStore(context);
      if (!current()) { return false; }
      const hasLegacyIndex: boolean = legacyStore !== null &&
        await this.legacyLogTableExists(legacyStore, SSH_SESSION_LOG_INDEX_TABLE);
      if (!current()) { return false; }
      if (!hasLegacyIndex || legacyStore === null) {
        this.legacyCheckedOwners.add(targetOwner);
        return true;
      }
      const legacyIndex: string | null | undefined =
        await this.readStoreValueAsync(legacyStore, SSH_SESSION_LOG_INDEX_TABLE, SSH_SESSION_LOG_INDEX_ROW_ID);
      if (!current() || legacyIndex === undefined || legacyIndex === '') { return false; }
      if (legacyIndex === null) {
        this.legacyCheckedOwners.add(targetOwner);
        return true;
      }
      let verifiedOwner: boolean = false;
      if (legacyIndex.startsWith(SSH_STORE_PLAIN_PREFIX)) {
        const ownerInPlain: string = normalizedLogOwnerScope(plainIndexOwner(legacyIndex));
        if (ownerInPlain === targetOwner && !allowLegacyPlaintext) { return false; }
        verifiedOwner = ownerInPlain === targetOwner;
      } else if (crypto !== undefined && crypto.ready()) {
        try {
          const decrypted: string = decryptLogPayloadWithLegacyFallback(
            crypto, 'sshlog', SSH_SESSION_LOG_INDEX_ROW_ID, 'index', legacyIndex);
          verifiedOwner = decodeIndex(decrypted) !== null;
        } catch (_decryptErr) {
          verifiedOwner = false;
        }
      } else {
        // Legacy DB has ciphertext while crypto is locked — retry once unlocked.
        return true;
      }
      if (!verifiedOwner) {
        this.legacyCheckedOwners.add(targetOwner);
        return true;
      }
      const legacyChunks: relationalStore.ValuesBucket[] = [];
      const now: number = Date.now();
      let chunkRows: relationalStore.ResultSet | null = null;
      try {
        chunkRows = await legacyStore.query(new relationalStore.RdbPredicates(SSH_SESSION_LOG_CHUNK_TABLE),
          ['id', 'ciphertext']);
        if (!current()) { return false; }
        const idCol: number = chunkRows.getColumnIndex('id');
        const ctCol: number = chunkRows.getColumnIndex('ciphertext');
        let scanned: number = 0;
        while (chunkRows.goToNextRow()) {
          scanned++;
          if (scanned % 32 === 0) {
            await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0); });
            if (!current()) { return false; }
          }
          const chunkId: string = chunkRows.getString(idCol);
          const chunkVal: string = chunkRows.getString(ctCol);
          if (chunkId.length === 0 || chunkVal.length === 0) { continue; }
          if (chunkVal.startsWith(SSH_STORE_PLAIN_PREFIX)) {
            if (!allowLegacyPlaintext) { return false; }
            legacyChunks.push({ id: chunkId, ciphertext: chunkVal, updatedat: now });
          } else if (crypto !== undefined && crypto.ready()) {
            try {
              const dec: string = decryptLogPayloadWithLegacyFallback(
                crypto, 'sshlog', chunkId, 'chunk', chunkVal);
              if (decodeChunk(dec) !== null) {
                legacyChunks.push({ id: chunkId, ciphertext: chunkVal, updatedat: now });
              }
            } catch (_skipForeignChunk) { /* never copy unreadable foreign chunks */ }
          }
        }
      } finally {
        if (chunkRows !== null) { try { chunkRows.close(); } catch (_e) {} }
      }
      if (!current()) { return false; }
      // Check the canonical index after obtaining the writer, so a concurrent
      // initialization or append can never be overwritten by the legacy copy.
      const tx = await store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE });
      let committed: boolean = false;
      try {
        if (!current()) { return false; }
        const predicates = new relationalStore.RdbPredicates(SSH_SESSION_LOG_INDEX_TABLE);
        predicates.equalTo('id', SSH_SESSION_LOG_INDEX_ROW_ID);
        const destination = this.valueFromRows(await tx.query(predicates, ['ciphertext']));
        if (!current() || destination === undefined) { return false; }
        if (destination !== null) {
          this.legacyCheckedOwners.add(targetOwner);
          return true;
        }
        for (const chunk of legacyChunks) {
          const inserted: number = await tx.insert(SSH_SESSION_LOG_CHUNK_TABLE, chunk,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
          if (!current() || inserted < 0) { return false; }
        }
        // Normalize the owner on historical device-local plaintext headers.
        let indexToStore: string = legacyIndex;
        if (legacyIndex.startsWith(SSH_STORE_PLAIN_PREFIX)) {
          const nl: number = legacyIndex.indexOf('\n');
          if (nl >= SSH_STORE_PLAIN_PREFIX.length) {
            indexToStore = SSH_STORE_PLAIN_PREFIX + targetOwner + legacyIndex.slice(nl);
          }
        }
        const inserted: number = await tx.insert(SSH_SESSION_LOG_INDEX_TABLE, {
          id: SSH_SESSION_LOG_INDEX_ROW_ID, ciphertext: indexToStore, updatedat: now
        });
        if (!current() || inserted < 0) { return false; }
        await tx.commit();
        committed = true;
        if (!current()) { return false; }
        this.legacyCheckedOwners.add(targetOwner);
        return true;
      } finally {
        if (!committed) {
          try { await tx.rollback(); } catch (_rollbackError) {}
        }
      }
    } catch (_legacyOpenErr) {
      return false;
    } finally {
      if (legacyStore !== null) {
        try { await legacyStore.close(); } catch (_closeErr) {}
      }
    }
  }

  readIndex(_context: common.Context): string | null | undefined {
    return this.readValue(SSH_SESSION_LOG_INDEX_TABLE, SSH_SESSION_LOG_INDEX_ROW_ID);
  }

  writeIndex(_context: common.Context, value: string): boolean {
    return this.writeValue(SSH_SESSION_LOG_INDEX_TABLE, SSH_SESSION_LOG_INDEX_ROW_ID, value);
  }

  readChunk(_context: common.Context, chunkId: string): string | null | undefined {
    return this.readValue(SSH_SESSION_LOG_CHUNK_TABLE, chunkId);
  }

  listChunkIds(_context: common.Context): Array<string> | null {
    if (!this.initialized || this.store === null) { return null; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = this.store.querySync(
        new relationalStore.RdbPredicates(SSH_SESSION_LOG_CHUNK_TABLE), ['id']);
      const ids: Array<string> = [];
      const idColumn: number = rows.getColumnIndex('id');
      while (rows.goToNextRow()) {
        // Generated logical IDs are bounded, but recovery must not normalize a
        // persisted primary key. Truncating a corrupt/legacy key here makes
        // removeChunk() target a different row and silently leaves the orphan.
        const id: string = rows.getString(idColumn);
        if (id.length > 0) { ids.push(id); }
      }
      return ids.length === rows.rowCount ? ids : null;
    } catch (_err) {
      return null;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_closeError) {}
      }
    }
  }

  writeChunk(_context: common.Context, chunkId: string, value: string): boolean {
    return this.writeValue(SSH_SESSION_LOG_CHUNK_TABLE, chunkId, value);
  }

  removeChunk(_context: common.Context, chunkId: string): boolean {
    return this.removeValue(SSH_SESSION_LOG_CHUNK_TABLE, chunkId);
  }

  private readValue(table: string, id: string): string | null | undefined {
    if (!this.initialized || this.store === null || id.length === 0) { return undefined; }
    return this.readStoreValue(this.store, table, id);
  }

  private readStoreValue(store: relationalStore.RdbStore, table: string, id: string): string | null | undefined {
    try {
      const predicates = new relationalStore.RdbPredicates(table);
      predicates.equalTo('id', id);
      return this.valueFromRows(store.querySync(predicates, ['ciphertext']));
    } catch (_err) {
      return undefined;
    }
  }

  private async readStoreValueAsync(store: relationalStore.RdbStore, table: string, id: string):
    Promise<string | null | undefined> {
    try {
      const predicates = new relationalStore.RdbPredicates(table);
      predicates.equalTo('id', id);
      return this.valueFromRows(await store.query(predicates, ['ciphertext']));
    } catch (_err) {
      return undefined;
    }
  }

  private valueFromRows(rows: relationalStore.ResultSet): string | null | undefined {
    let result: string | null | undefined;
    try {
      if (rows.rowCount === 0) {
        result = null;
      } else if (rows.rowCount === 1 && rows.goToFirstRow()) {
        result = rows.getString(rows.getColumnIndex('ciphertext'));
      }
    } catch (_err) {
      result = undefined;
    } finally {
      try { rows.close(); } catch (_closeError) { result = undefined; }
    }
    return result;
  }

  private writeValue(table: string, id: string, value: string): boolean {
    if (!this.initialized || this.store === null || id.length === 0 || value.length === 0) {
      return false;
    }
    try {
      const bucket: relationalStore.ValuesBucket = {
        id,
        ciphertext: value,
        updatedat: Date.now()
      };
      return this.store.insertSync(table, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE) !== -1;
    } catch (_err) {
      return false;
    }
  }

  private removeValue(table: string, id: string): boolean {
    if (!this.initialized || this.store === null || id.length === 0) { return false; }
    try {
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(table);
      predicates.equalTo('id', id);
      return this.store.deleteSync(predicates) !== -1;
    } catch (_err) {
      return false;
    }
  }
}

function decryptLogPayloadWithLegacyFallback(
  crypto: SshSessionLogCryptoPort,
  table: string,
  recordId: string,
  field: string,
  value: string
): string {
  if (crypto.decryptScoped !== undefined && recordId !== '') {
    try {
      return crypto.decryptScoped(table, recordId, field, value);
    } catch (scopedErr) {
      // Legacy pre-1.3.2 3-part 1:<iv>:<ct> envelopes fall back to legacy decrypt().
      if (value.startsWith('1:')) {
        return crypto.decrypt(value);
      }
      throw scopedErr as Error;
    }
  }
  return crypto.decrypt(value);
}

class DataCryptoSshSessionLogPort implements SshSessionLogCryptoPort {
  ready(): boolean { return DataCrypto.getInstance().isReady(); }
  configured(): boolean { return DataCrypto.getInstance().isSetupComplete(); }
  ownerScope(): string { return AccountSessionCoordinator.getInstance().currentScope().ownerScopeId; }
  generation(): number { return DataCrypto.getInstance().stateGeneration(); }
  lease(): AccountSessionLease | null {
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    return lease !== null && DataCrypto.getInstance().currentOwnerScopeId() === lease.ownerScopeId ? lease : null;
  }
  cryptoAccess(lease: AccountSessionLease): SshStoreCryptoAccess {
    return CloudStore.getInstance().sshStoreCryptoAccess(lease, 'logs');
  }
  encrypt(value: string): string { return DataCrypto.getInstance().encrypt(value); }
  decrypt(value: string): string { return DataCrypto.getInstance().decrypt(value); }
  encryptScoped(table: string, recordId: string, field: string, value: string): string {
    return DataCrypto.getInstance().encryptScoped(this.ownerScope(), table, recordId, field, value, 0);
  }
  decryptScoped(table: string, recordId: string, field: string, value: string): string {
    return DataCrypto.getInstance().decryptScopedOrLegacy(this.ownerScope(), table, recordId, field, value, 0);
  }
}

function cloneDocument(document: SshSessionLogDocumentV1): SshSessionLogDocumentV1 {
  return decodeSshSessionLogDocument(encodeSshSessionLogDocument(document)) ??
    emptySshSessionLogDocument();
}

function encodeChunk(chunk: Object): string {
  return JSON.stringify(chunk);
}

function decodeChunk(raw: string): Object | null {
  try {
    const value: Object = JSON.parse(raw) as Object;
    if (value === null || typeof value !== 'object') { return null; }
    return value;
  } catch (_err) { return null; }
}

function indexFromDocument(document: SshSessionLogDocumentV1): SshSessionLogIndexV1 {
  return {
    schemaVersion: 1,
    settings: document.settings,
    chunks: document.chunks.map((chunk): SshSessionLogChunkIndexV1 => ({
      id: chunk.id,
      hostId: chunk.hostId,
      sessionId: chunk.sessionId,
      generation: chunk.generation,
      createdAt: chunk.createdAt,
      updatedAt: chunk.updatedAt,
      byteSize: chunk.byteSize
    })),
    bookmarks: document.bookmarks
  };
}

function encodeIndex(index: SshSessionLogIndexV1): string {
  return JSON.stringify(index);
}

function decodeIndex(raw: string): SshSessionLogIndexV1 | null {
  try {
    const source: Object = JSON.parse(raw) as Object;
    if (source === null || typeof source !== 'object') { return null; }
    const item = source as SshSessionLogIndexV1;
    if (item.schemaVersion !== 1 || !Array.isArray(item.chunks) ||
      !Array.isArray(item.bookmarks) || item.settings === null ||
      typeof item.settings !== 'object') { return null; }
    return {
      schemaVersion: 1,
      settings: {
        enabled: item.settings.enabled === true,
        paused: item.settings.paused === true,
        redactSensitive: item.settings.redactSensitive !== false,
        retentionDays: item.settings.retentionDays,
        quotaBytes: item.settings.quotaBytes
      },
      chunks: item.chunks.slice(0, 2048).filter(
        (chunk: SshSessionLogChunkIndexV1): boolean => typeof chunk.id === 'string' &&
          chunk.id.length > 0 && typeof chunk.hostId === 'string' && chunk.hostId.length > 0 &&
          chunk.sessionId > 0 && chunk.generation > 0).map(
        (chunk: SshSessionLogChunkIndexV1): SshSessionLogChunkIndexV1 => ({
          id: chunk.id.slice(0, 160), hostId: chunk.hostId.slice(0, 96),
          sessionId: Math.floor(chunk.sessionId), generation: Math.floor(chunk.generation),
          createdAt: Math.max(0, Math.floor(chunk.createdAt)),
          updatedAt: Math.max(0, Math.floor(chunk.updatedAt)),
          byteSize: Math.max(0, Math.floor(chunk.byteSize))
        })),
      bookmarks: item.bookmarks.slice(0, 500) as Array<SshSessionLogBookmarkV1>
    };
  } catch (_err) {
    return null;
  }
}

function plainIndexOwner(stored: string): string {
  const end: number = stored.indexOf('\n');
  return end < 0 ? '' : stored.slice(SSH_STORE_PLAIN_PREFIX.length, end);
}

export class SshSessionLogStore {
  private context: common.Context | null = null;
  private persistence: SshSessionLogPersistencePort;
  private crypto: SshSessionLogCryptoPort;
  private document: SshSessionLogDocumentV1 = emptySshSessionLogDocument();
  private initialized: boolean = false;
  private chunkSerialized: Map<string, string> = new Map<string, string>();
  private chunkCiphertext: Map<string, string> = new Map<string, string>();
  private unreadableChunks: number = 0;
  private persistedIndex: string | null = null;
  private initFailure: SshStoreUnavailableReason = 'storage';
  private boundOwner: string = '';

  constructor(
    persistence: SshSessionLogPersistencePort = new HarmonySshSessionLogPersistence(),
    crypto: SshSessionLogCryptoPort = new DataCryptoSshSessionLogPort()
  ) {
    this.persistence = persistence;
    this.crypto = crypto;
  }

  private preparation: number = 0;
  private preparedCurrent: (() => boolean) | null = null;

  async prepare(context: common.Context, transition?: () => boolean,
    allowLegacyPlaintext: boolean = true, migrate: boolean = true): Promise<boolean> {
    const owner: string = this.crypto.ownerScope();
    const lease: AccountSessionLease | null = this.crypto.lease?.() ?? null;
    if (this.crypto.lease !== undefined && (lease === null || lease.ownerScopeId !== owner)) { return false; }
    const generation: number = this.crypto.generation?.() ?? 0;
    const ready: boolean = this.crypto.ready();
    const configured: boolean = this.crypto.configured();
    const preparation: number = ++this.preparation;
    this.preparedCurrent = null;
    const stillBound = (): boolean => this.preparation === preparation && this.crypto.ownerScope() === owner &&
      (this.crypto.generation?.() ?? 0) === generation && this.crypto.ready() === ready &&
      this.crypto.configured() === configured &&
      (lease === null || accountSessionLeaseEquals(lease, this.crypto.lease?.() ?? null));
    const access: SshStoreCryptoAccess = transition !== undefined ? 'allowed' : this.cryptoAccess();
    const current = (): boolean => stillBound() && (transition !== undefined ? transition() : this.cryptoAccess() === access);
    if (access === 'denied' || !current() || !(await this.persistence.prepare(context, owner, this.crypto, current,
      allowLegacyPlaintext && access === 'allowed', migrate && access === 'allowed')) ||
      !current()) { return false; }
    this.preparedCurrent = stillBound;
    return true;
  }

  async prepareAndInit(context: common.Context): Promise<boolean> {
    const expected: number = this.preparation + 1;
    return await this.prepare(context) && this.preparation === expected && this.init(context);
  }

  async release(): Promise<void> {
    this.preparation++;
    this.preparedCurrent = null;
    this.scrubMemory();
    this.context = null;
    if (this.persistence.release !== undefined) { await this.persistence.release(); }
  }

  private cryptoAccess(): SshStoreCryptoAccess {
    if (this.crypto.lease === undefined) { return 'allowed'; }
    const lease: AccountSessionLease | null = this.crypto.lease();
    return lease === null ? 'denied' : this.crypto.cryptoAccess?.(lease) ?? 'allowed';
  }

  private persistenceCurrent(): boolean {
    return this.preparedCurrent !== null ? this.preparedCurrent() : this.crypto.lease === undefined;
  }

  /** Drops every decrypted log chunk and index from memory on lock or account switch (P0-11). */
  scrubMemory(): void {
    this.document = emptySshSessionLogDocument();
    this.chunkSerialized.clear();
    this.chunkCiphertext.clear();
    this.initialized = false;
    this.boundOwner = '';
    this.persistedIndex = null;
    this.unreadableChunks = 0;
  }

  init(context: common.Context): boolean {
    this.context = context;
    this.document = emptySshSessionLogDocument();
    this.chunkSerialized.clear();
    this.chunkCiphertext.clear();
    this.initialized = false;
    this.unreadableChunks = 0;
    this.initFailure = 'storage';
    const access: SshStoreCryptoAccess = this.cryptoAccess();
    if (!this.persistenceCurrent() || access === 'denied' || sshStoresSuspendedForCrypto(this.crypto.ownerScope())) {
      return false;
    }
    const ready: boolean = this.crypto.ready();
    if (!ready && this.crypto.configured()) {
      this.initFailure = 'locked';
      return false;
    }
    const stored: string | null | undefined = this.persistence.readIndex(context);
    if (stored === undefined) { return false; }
    this.persistedIndex = stored;
    this.boundOwner = normalizedLogOwnerScope(this.crypto.ownerScope());
    if (stored !== null && stored.startsWith(SSH_STORE_PLAIN_PREFIX) &&
      normalizedLogOwnerScope(plainIndexOwner(stored)) !== this.boundOwner) {
      this.initFailure = 'other_account';
      return false;
    }
    if (!ready && (stored === null || !stored.startsWith(SSH_STORE_PLAIN_PREFIX))) {
      this.initFailure = 'off';
      return false;
    }
    if (stored === null) {
      if (access !== 'allowed') { return false; }
      const persistedIds: Array<string> | null = this.persistence.listChunkIds(context);
      if (persistedIds === null || persistedIds.length > 0) { return false; }
      // First use after the crypto store is unlocked: create an empty
      // encrypted index so opt-in logging is immediately available.
      const committed: boolean = this.commit(this.document);
      if (!committed || !this.removeOrphanedChunks(new Set<string>())) {
        this.initialized = false;
        return false;
      }
      return true;
    }
    if (stored.length === 0) {
      this.initFailure = 'unreadable';
      return false;
    }
    if (ready && access === 'legacy' && stored.startsWith(SSH_STORE_PLAIN_PREFIX)) { return false; }
    let indexPlain: string = '';
    let index: SshSessionLogIndexV1 | null = null;
    try {
      indexPlain = this.openStoredIndex(stored);
      index = decodeIndex(indexPlain);
    } catch (_indexError) {
      index = null;
    }
    if (index === null) {
      this.initFailure = 'unreadable';
      return false;
    }
    try {
      const restored = emptySshSessionLogDocument();
      restored.settings = index.settings;
      restored.bookmarks = index.bookmarks;
      const plainChunkIds: Array<string> = [];
      for (let indexPosition: number = 0; indexPosition < index.chunks.length; indexPosition++) {
        const metadata: SshSessionLogChunkIndexV1 = index.chunks[indexPosition];
        const ciphertext: string | null | undefined = this.persistence.readChunk(context, metadata.id);
        if (ciphertext === undefined) { return false; }
        if (ciphertext === null || ciphertext.length === 0) { continue; }
        if (ready && access === 'legacy' && ciphertext.startsWith(SSH_STORE_PLAIN_PREFIX)) { return false; }
        try {
          const chunkObject: Object | null = decodeChunk(this.openStored(ciphertext, metadata.id, 'chunk'));
          if (chunkObject === null) { continue; }
          const chunk = chunkObject as SshSessionLogChunkV1;
          if (chunk.id !== metadata.id || !Array.isArray(chunk.records)) { continue; }
          restored.chunks.push(chunk);
          this.chunkSerialized.set(chunk.id, encodeChunk(chunk));
          this.chunkCiphertext.set(chunk.id, ciphertext);
          if (ciphertext.startsWith(SSH_STORE_PLAIN_PREFIX)) { plainChunkIds.push(chunk.id); }
        } catch (_chunkError) {
          // One corrupt chunk must not hide the remaining sessions. Its row stays;
          // removeOrphanedChunks never deletes what the current key cannot open.
        }
      }
      this.document = pruneSshSessionLogDocument(restored, Date.now());
      this.initialized = true;
      if (ready && (stored.startsWith(SSH_STORE_PLAIN_PREFIX) || plainChunkIds.length > 0) &&
        !this.encryptPlainRows(context, plainChunkIds, indexPlain)) {
        this.initialized = false;
        return false;
      }
      // Repair an index that referenced a missing/corrupt/expired chunk.
      if (encodeIndex(indexFromDocument(this.document)) !== indexPlain) {
        if (!this.commit(this.document)) {
          this.initialized = false;
          return false;
        }
      }
      const retainedIds: Set<string> = new Set<string>();
      this.document.chunks.forEach((chunk: SshSessionLogChunkV1): void => {
        retainedIds.add(chunk.id);
      });
      if (!this.removeOrphanedChunks(retainedIds)) {
        this.initialized = false;
        return false;
      }
      return true;
    } catch (_err) { return false; }
  }

  /** After encryption is turned off the old logs stay readable, but nothing new is recorded. */
  readOnly(): boolean {
    return !this.crypto.ready();
  }

  unavailableReason(): SshStoreUnavailableReason {
    return this.crypto.configured() && !this.crypto.ready() ? 'locked' : this.initFailure;
  }

  unreadableChunkCount(): number {
    return this.unreadableChunks;
  }

  /** Snapshot authenticated log rows incrementally. The source index remains authoritative. */
  async stageCryptoTransition(context: common.Context, write: SshStoreCryptoWriter,
    current: () => boolean, allowLegacyPlaintext: boolean = true): Promise<boolean> {
    if (!current() || !this.persistenceCurrent() || !this.crypto.ready()) { return false; }
    const ids: Array<string> | null = this.persistence.listChunkIds(context);
    if (ids === null) { return false; }
    const stored: string | null | undefined = this.persistence.readIndex(context);
    if (stored === undefined || stored === '') { return false; }
    if (stored === null) { return ids.length === 0; }
    if (!allowLegacyPlaintext && stored.startsWith(SSH_STORE_PLAIN_PREFIX)) { return false; }
    if (stored.startsWith(SSH_STORE_PLAIN_PREFIX) &&
      normalizedLogOwnerScope(plainIndexOwner(stored)) !== normalizedLogOwnerScope(this.crypto.ownerScope())) {
      return true;
    }
    let indexPlain: string;
    let document: SshSessionLogIndexV1 | null;
    try {
      indexPlain = this.openStoredIndex(stored);
      document = decodeIndex(indexPlain);
    } catch (_err) {
      return true; // Leave the unreadable source and its rows in place.
    }
    if (document === null) { return true; }
    const available: Set<string> = new Set<string>(ids);
    for (let i: number = 0; i < document.chunks.length; i++) {
      if (i > 0 && i % 16 === 0) {
        await new Promise<void>((resolve): void => { setTimeout(resolve, 0); });
      }
      if (!current()) { return false; }
      const id: string = document.chunks[i].id;
      if (!available.has(id)) { continue; }
      const value: string | null | undefined = this.persistence.readChunk(context, id);
      if (value === null || value === undefined ||
        (!allowLegacyPlaintext && value.startsWith(SSH_STORE_PLAIN_PREFIX))) { return false; }
      let plain: string;
      try { plain = this.openStored(value, id, 'chunk'); } catch (_err) { continue; }
      if (!write('log_chunk', id, plain, sshStoreCryptoSourceHash(value))) { return false; }
    }
    return write('log_index', '', indexPlain, sshStoreCryptoSourceHash(stored));
  }

  async legacyCryptoStageCoverage(context: common.Context, owner: string, stagedIndex: string | null,
    chunks: Set<string>): Promise<SshLegacyLogStageCoverage> {
    if (!this.persistenceCurrent()) { return 'conflict'; }
    const stored: string | null | undefined = this.persistence.readIndex(context);
    const storedChunks: string[] | null = this.persistence.listChunkIds(context);
    if (stored === undefined || storedChunks === null) { return 'conflict'; }
    if (stored === null) {
      if (stagedIndex !== null || storedChunks.length !== 0 || chunks.size !== 0) { return 'conflict'; }
      const ownership: SshLegacyLogOwnership | undefined = await this.persistence.readLegacyLogOwnership?.(context, owner);
      if (!this.persistenceCurrent()) { return 'conflict'; }
      return ownership === 'empty' || ownership === 'other_owner' ? 'covered' : 'unclaimed';
    }
    if (stagedIndex === null) { return 'conflict'; }
    const index: SshSessionLogIndexV1 | null = decodeIndex(stagedIndex);
    if (index === null) { return 'conflict'; }
    const present: Set<string> = new Set<string>(storedChunks);
    const referenced: Set<string> = new Set<string>();
    for (const metadata of index.chunks) {
      if (!present.has(metadata.id)) { continue; }
      if (!chunks.has(metadata.id)) { return 'conflict'; }
      referenced.add(metadata.id);
    }
    return referenced.size === chunks.size ? 'covered' : 'conflict';
  }

  canPromoteCryptoTransition(context: common.Context, owner: string, encrypted: boolean,
    row: SshStoreCryptoRow): boolean {
    return this.cryptoStageState(context, owner, encrypted, row) !== 'conflict';
  }

  /** Publish chunks before their index under the committed target policy. */
  promoteCryptoTransition(context: common.Context, owner: string, encrypted: boolean,
    row: SshStoreCryptoRow): boolean {
    const state: string = this.cryptoStageState(context, owner, encrypted, row);
    if (state !== 'source') { return state === 'published'; }
    if (row.kind === 'log_chunk') {
      const stored: string = encrypted ? this.sealRow(row.id, 'chunk', row.value) : SSH_STORE_PLAIN_PREFIX + row.value;
      return this.persistence.writeChunk(context, row.id, stored) &&
        this.persistence.readChunk(context, row.id) === stored;
    }
    if (row.kind !== 'log_index' || row.id !== '' || decodeIndex(row.value) === null) { return false; }
    const stored: string = encrypted ? this.sealRow(SSH_SESSION_LOG_INDEX_ROW_ID, 'index', row.value) :
      this.plainIndexValue(row.value);
    return this.persistence.writeIndex(context, stored) && this.persistence.readIndex(context) === stored;
  }

  private cryptoStageState(context: common.Context, owner: string, encrypted: boolean,
    row: SshStoreCryptoRow): string {
    if (!this.persistenceCurrent() || normalizedLogOwnerScope(this.crypto.ownerScope()) !== normalizedLogOwnerScope(owner) ||
      this.crypto.configured() !== encrypted || this.crypto.ready() !== encrypted) { return 'conflict'; }
    const chunk: boolean = row.kind === 'log_chunk';
    if (chunk ? row.id === '' || row.id.length > 160 : row.kind !== 'log_index' || row.id !== '') { return 'conflict'; }
    const stored: string | null | undefined = chunk ? this.persistence.readChunk(context, row.id) : this.persistence.readIndex(context);
    if (stored === undefined) { return 'conflict'; }
    if (stored === null || stored === '') { return 'conflict'; }
    if (sshStoreCryptoSourceHash(stored) === row.sourceHash) { return 'source'; }
    const plain: boolean = stored.startsWith(SSH_STORE_PLAIN_PREFIX);
    if (plain === encrypted || (plain && !chunk &&
      normalizedLogOwnerScope(plainIndexOwner(stored)) !== normalizedLogOwnerScope(owner))) { return 'conflict'; }
    try {
      const published: string = chunk ? this.openStored(stored, row.id, 'chunk') : this.openStoredIndex(stored);
      return published === row.value ? 'published' : 'conflict';
    } catch (_err) {
      return 'conflict';
    }
  }

  /** Remove what no key can open any more, so the feature can start over. */
  discardUnreadable(context: common.Context): boolean {
    if (!this.persistenceCurrent() || this.cryptoAccess() !== 'allowed' ||
      sshStoresSuspendedForCrypto(this.crypto.ownerScope()) || (this.crypto.configured() && !this.crypto.ready())) {
      return false;
    }
    const ids: Array<string> | null = this.persistence.listChunkIds(context);
    if (ids === null) { return false; }
    const stored: string | null | undefined = this.persistence.readIndex(context);
    if (stored === undefined) { return false; }
    for (let index: number = 0; index < ids.length; index++) {
      const value: string | null | undefined = this.persistence.readChunk(context, ids[index]);
      if (value === undefined) { return false; }
      if (value !== null && value.startsWith(SSH_STORE_PLAIN_PREFIX)) { continue; }
      if (!this.persistence.removeChunk(context, ids[index])) { return false; }
    }
    if (!this.crypto.configured() && stored !== null && stored.startsWith(SSH_STORE_PLAIN_PREFIX)) { return true; }
    const empty: string = encodeIndex(indexFromDocument(emptySshSessionLogDocument()));
    const encoded: string = this.crypto.ready() ? this.sealRow(SSH_SESSION_LOG_INDEX_ROW_ID, 'index', empty) :
      this.plainIndexValue(empty);
    return this.persistence.writeIndex(context, encoded);
  }

  isReady(): boolean {
    return this.initialized && this.context !== null && this.persistenceCurrent() &&
      !sshStoresSuspendedForCrypto(this.boundOwner) && this.boundOwner === this.crypto.ownerScope() &&
      (this.crypto.ready() || !this.crypto.configured());
  }

  snapshot(): SshSessionLogDocumentV1 {
    if (!this.isReady()) { return emptySshSessionLogDocument(); }
    return cloneDocument(this.document);
  }

  /**
   * ArkUI only needs settings and chunk counts. Keep durable record payloads
   * out of observable page state so an open log sheet cannot clone up to the
   * full local quota after every buffered output flush.
   */
  pageSnapshot(): SshSessionLogDocumentV1 {
    if (!this.isReady()) { return emptySshSessionLogDocument(); }
    return {
      schemaVersion: this.document.schemaVersion,
      settings: this.settingsSnapshot(),
      bookmarks: [],
      chunks: this.document.chunks.map((chunk): SshSessionLogChunkV1 => ({
        id: chunk.id,
        hostId: chunk.hostId,
        sessionId: chunk.sessionId,
        generation: chunk.generation,
        createdAt: chunk.createdAt,
        updatedAt: chunk.updatedAt,
        byteSize: chunk.byteSize,
        records: []
      }))
    };
  }

  settingsSnapshot(): SshSessionLogSettingsV1 {
    if (!this.isReady()) { return emptySshSessionLogDocument().settings; }
    const settings: SshSessionLogSettingsV1 = this.document.settings;
    return {
      enabled: settings.enabled,
      paused: settings.paused,
      redactSensitive: settings.redactSensitive,
      retentionDays: settings.retentionDays,
      quotaBytes: settings.quotaBytes
    };
  }

  private refreshIndexBeforeMutation(): boolean {
    const context: common.Context | null = this.context;
    if (context === null || !this.isReady()) { return false; }
    const stored: string | null | undefined = this.persistence.readIndex(context);
    // Another terminal or deletion worker can have advanced the index since
    // this page opened it. Apply this mutation to the latest document.
    if (stored === null || stored === undefined) { return false; }
    return stored === this.persistedIndex || this.init(context);
  }

  setSettings(settings: SshSessionLogSettingsV1): boolean {
    if (!this.refreshIndexBeforeMutation()) { return false; }
    const next: SshSessionLogDocumentV1 = cloneDocument(this.document);
    next.settings = settings;
    if (!settings.enabled) { next.settings.paused = false; }
    return this.commit(next);
  }

  append(record: SshSessionLogRecordV1, nowMs: number = Date.now()): boolean {
    if (!this.refreshIndexBeforeMutation() || this.readOnly() || !this.document.settings.enabled ||
      this.document.settings.paused) {
      return false;
    }
    const next: SshSessionLogDocumentV1 = appendSshSessionLogRecord(
      this.document, record, nowMs);
    if (next === this.document) { return false; }
    return this.commitAppend(next);
  }

  addBookmark(identity: SshSessionLogIdentityV1, recordId: string, note: string,
    pinned: boolean = true, nowMs: number = Date.now()): boolean {
    if (!this.refreshIndexBeforeMutation()) { return false; }
    const next: SshSessionLogDocumentV1 | null = addSshSessionLogBookmark(
      this.document, identity, recordId, note, pinned, nowMs);
    return next !== null && this.commit(next);
  }

  removeBookmark(bookmarkId: string): boolean {
    if (!this.refreshIndexBeforeMutation()) { return false; }
    return this.commit(removeSshSessionLogBookmark(this.document, bookmarkId));
  }

  search(query: string, hostId: string = '', identity?: SshSessionLogIdentityV1):
    Array<SshSessionLogSearchHitV1> {
    if (!this.isReady()) { return []; }
    return searchSshSessionLog(this.document, query, hostId, identity);
  }

  /** Yield after bounded scan slices so a 10 MiB miss cannot monopolize ArkUI. */
  searchAsync(query: string, hostId: string = '', identity?: SshSessionLogIdentityV1,
    shouldContinue?: () => boolean):
    Promise<Array<SshSessionLogSearchHitV1>> {
    if (!this.isReady()) { return Promise.resolve([]); }
    const document: SshSessionLogDocumentV1 = this.document;
    let cursor: SshSessionLogSearchCursorV1 = createSshSessionLogSearchCursor(
      document, query, hostId, identity);
    return new Promise<Array<SshSessionLogSearchHitV1>>((resolve): void => {
      const advance = (): void => {
        // D2 P3-2: Re-verify ready state and document identity on every async slice so
        // E2EE lock or account switch mid-search never emits decrypted log hits.
        if (!this.isReady() || this.document !== document ||
          (shouldContinue !== undefined && !shouldContinue())) {
          resolve([]);
          return;
        }
        cursor = continueSshSessionLogSearch(
          document, cursor, SSH_SESSION_LOG_SEARCH_WORK_BUDGET);
        if (cursor.done) {
          resolve(cursor.results);
          return;
        }
        setTimeout(advance, 0);
      };
      advance();
    });
  }

  export(hostId: string, identity?: SshSessionLogIdentityV1, redact: boolean = true):
    SshSessionLogExportResultV1 {
    if (!this.isReady()) {
      return { ok: false, text: '', recordCount: 0, redactedCount: 0, truncated: false };
    }
    return exportSshSessionLog(this.document, hostId, identity, redact);
  }

  clearHost(hostId: string): boolean {
    return this.clearHostThrough(hostId, Number.MAX_SAFE_INTEGER);
  }

  /** Retire only the deleted host's history that was already present at deletion. */
  clearHostThrough(hostId: string, deletedAt: number): boolean {
    const normalized: string = hostId.trim();
    if (normalized === '' || !Number.isSafeInteger(deletedAt) || deletedAt <= 0 ||
      !this.refreshIndexBeforeMutation() || this.context === null) { return false; }
    const next: SshSessionLogDocumentV1 = cloneDocument(this.document);
    next.chunks = next.chunks.filter((chunk): boolean => chunk.hostId !== normalized || chunk.createdAt > deletedAt);
    next.bookmarks = next.bookmarks.filter((bookmark): boolean =>
      bookmark.hostId !== normalized || bookmark.createdAt > deletedAt);
    const changed: boolean = next.chunks.length !== this.document.chunks.length ||
      next.bookmarks.length !== this.document.bookmarks.length;
    if ((changed && !this.commit(next)) || this.persistedIndex === null ||
      this.persistence.readIndex(this.context) !== this.persistedIndex) { return false; }
    const retainedIds: Set<string> = new Set(next.chunks.map((chunk: SshSessionLogChunkV1): string => chunk.id));
    return this.removeOrphanedChunks(retainedIds);
  }

  clearAll(): boolean {
    if (!this.refreshIndexBeforeMutation()) { return false; }
    if (!this.commit(emptySshSessionLogDocument()) || this.context === null) { return false; }
    // Asked for by the user, so this also takes the rows the current key cannot open.
    const ids: Array<string> | null = this.persistence.listChunkIds(this.context);
    if (ids === null) { return false; }
    for (let index: number = 0; index < ids.length; index++) {
      if (!this.persistence.removeChunk(this.context, ids[index])) { return false; }
    }
    this.unreadableChunks = 0;
    return true;
  }

  private commit(nextDocument: SshSessionLogDocumentV1): boolean {
    const normalized: SshSessionLogDocumentV1 = decodeSshSessionLogDocument(
      encodeSshSessionLogDocument(nextDocument)) ?? emptySshSessionLogDocument();
    return this.commitPrepared(normalized);
  }

  private commitAppend(nextDocument: SshSessionLogDocumentV1): boolean {
    // Incremental append preserves old chunk references. A changed object with
    // an old immutable id would overwrite data visible through the old index,
    // so reject that collision instead of weakening restart consistency.
    const oldChunks: Map<string, SshSessionLogChunkV1> =
      new Map<string, SshSessionLogChunkV1>();
    for (let index: number = 0; index < this.document.chunks.length; index++) {
      const chunk: SshSessionLogChunkV1 = this.document.chunks[index];
      oldChunks.set(chunk.id, chunk);
    }
    for (let index: number = 0; index < nextDocument.chunks.length; index++) {
      const chunk: SshSessionLogChunkV1 = nextDocument.chunks[index];
      const oldChunk: SshSessionLogChunkV1 | undefined = oldChunks.get(chunk.id);
      if (oldChunk !== undefined && oldChunk !== chunk) { return false; }
    }
    return this.commitPrepared(nextDocument);
  }

  private commitPrepared(normalized: SshSessionLogDocumentV1): boolean {
    if (this.context === null || !this.persistenceCurrent() || this.cryptoAccess() === 'denied' ||
      sshStoresSuspendedForCrypto(this.crypto.ownerScope())) { return false; }
    const ready: boolean = this.crypto.ready();
    if (!ready && this.crypto.configured()) { return false; }
    const context: common.Context = this.context;
    const nextIds: Set<string> = new Set<string>();
    const writes: Array<SshSessionLogPendingWriteV1> = [];
    const writtenIds: Array<string> = [];
    try {
      for (let index: number = 0; index < normalized.chunks.length; index++) {
        const chunk = normalized.chunks[index];
        nextIds.add(chunk.id);
        // Chunk ids are immutable. A cached id is therefore an unchanged row;
        // do not stringify its records merely to rediscover that fact.
        if (this.chunkSerialized.has(chunk.id)) { continue; }
        if (!ready) { return false; }
        const serialized: string = encodeChunk(chunk);
        const ciphertext: string = this.sealRow(chunk.id, 'chunk', serialized);
        if (ciphertext.length === 0 || ciphertext === serialized) { return false; }
        writes.push({ id: chunk.id, serialized, ciphertext });
      }
      // Write data first. If the index update fails, the old index remains
      // authoritative and every newly written row is rolled back immediately.
      // A real process stop between these operations is cleaned on next init.
      for (let index: number = 0; index < writes.length; index++) {
        const item = writes[index];
        if (!this.persistence.writeChunk(context, item.id, item.ciphertext)) {
          this.rollbackPendingChunks(writtenIds);
          return false;
        }
        writtenIds.push(item.id);
      }
      const indexPlain: string = encodeIndex(indexFromDocument(normalized));
      const indexCiphertext: string = ready ? this.sealRow(SSH_SESSION_LOG_INDEX_ROW_ID, 'index', indexPlain) :
        this.plainIndexValue(indexPlain);
      if (indexCiphertext.length === 0 || indexCiphertext === indexPlain ||
        !this.persistence.writeIndex(context, indexCiphertext)) {
        this.rollbackPendingChunks(writtenIds);
        return false;
      }
      this.persistedIndex = indexCiphertext;
      const oldIds: string[] = [];
      this.document.chunks.forEach((chunk): void => { oldIds.push(chunk.id); });
      oldIds.forEach((id: string): void => {
        if (!nextIds.has(id)) {
          this.persistence.removeChunk(context, id);
          this.chunkSerialized.delete(id);
          this.chunkCiphertext.delete(id);
        }
      });
      writes.forEach((item): void => {
        this.chunkSerialized.set(item.id, item.serialized);
        this.chunkCiphertext.set(item.id, item.ciphertext);
      });
      this.document = normalized;
      this.initialized = true;
      return true;
    } catch (_err) {
      this.rollbackPendingChunks(writtenIds);
      return false;
    }
  }

  private rollbackPendingChunks(chunkIds: Array<string>): void {
    if (this.context === null) { return; }
    for (let index: number = 0; index < chunkIds.length; index++) {
      this.persistence.removeChunk(this.context, chunkIds[index]);
      this.chunkSerialized.delete(chunkIds[index]);
      this.chunkCiphertext.delete(chunkIds[index]);
    }
  }

  private plainIndexValue(indexPlain: string): string {
    return SSH_STORE_PLAIN_PREFIX + this.crypto.ownerScope() + '\n' + indexPlain;
  }

  private sealRow(recordId: string, field: string, plain: string): string {
    if (this.crypto.encryptScoped !== undefined) {
      return this.crypto.encryptScoped('sshlog', recordId, field, plain);
    }
    return this.crypto.encrypt(plain);
  }

  private openStoredIndex(stored: string): string {
    if (!stored.startsWith(SSH_STORE_PLAIN_PREFIX)) {
      return this.openStored(stored, SSH_SESSION_LOG_INDEX_ROW_ID, 'index');
    }
    return stored.slice(stored.indexOf('\n') + 1);
  }

  private openStored(value: string, recordId: string = '', field: string = 'chunk'): string {
    if (value.startsWith(SSH_STORE_PLAIN_PREFIX)) {
      return value.slice(SSH_STORE_PLAIN_PREFIX.length);
    }
    if (!this.crypto.ready()) { throw new Error('SSH log storage locked'); }
    return decryptLogPayloadWithLegacyFallback(this.crypto, 'sshlog', recordId, field, value);
  }

  /** Chunks first, index last. Each row stays readable whichever form it is in. */
  private encryptPlainRows(context: common.Context, chunkIds: Array<string>,
    indexPlain: string): boolean {
    for (let index: number = 0; index < chunkIds.length; index++) {
      const id: string = chunkIds[index];
      const stored: string = this.chunkCiphertext.get(id) ?? '';
      const plain: string = stored.slice(SSH_STORE_PLAIN_PREFIX.length);
      const ciphertext: string = this.sealRow(id, 'chunk', plain);
      if (ciphertext.length === 0 || ciphertext === plain ||
        !this.persistence.writeChunk(context, id, ciphertext)) { return false; }
      this.chunkCiphertext.set(id, ciphertext);
    }
    const indexCiphertext: string = this.sealRow(SSH_SESSION_LOG_INDEX_ROW_ID, 'index', indexPlain);
    if (indexCiphertext.length === 0 || indexCiphertext === indexPlain ||
      !this.persistence.writeIndex(context, indexCiphertext)) { return false; }
    this.persistedIndex = indexCiphertext;
    return true;
  }

  /**
   * A row that fails to authenticate is user data under a key this device may no
   * longer have, not debris from an interrupted write: only a readable row is an orphan.
   */
  private removeOrphanedChunks(retainedIds: Set<string>): boolean {
    if (this.context === null || !this.persistenceCurrent()) { return false; }
    const access: SshStoreCryptoAccess = this.cryptoAccess();
    if (access === 'denied') { return false; }
    this.unreadableChunks = 0;
    const persistedIds: Array<string> | null = this.persistence.listChunkIds(this.context);
    if (persistedIds === null) { return false; }
    for (let index: number = 0; index < persistedIds.length; index++) {
      const id: string = persistedIds[index];
      if (retainedIds.has(id)) { continue; }
      const value: string | null | undefined = this.persistence.readChunk(this.context, id);
      if (value === undefined) { return false; }
      if (value === null || (access === 'legacy' && value.startsWith(SSH_STORE_PLAIN_PREFIX))) { continue; }
      try {
        this.openStored(value, id, 'chunk');
      } catch (_chunkError) {
        this.unreadableChunks++;
        continue;
      }
      if (!this.persistence.removeChunk(this.context, id)) { return false; }
      this.chunkSerialized.delete(id);
      this.chunkCiphertext.delete(id);
    }
    return true;
  }
}
