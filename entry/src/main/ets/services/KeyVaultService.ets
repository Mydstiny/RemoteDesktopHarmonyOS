/**
 * KeyVaultService.ets — 密钥保险库服务 (CloudStore RDB + 端云自动同步)
 */
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SshKey } from '../model/SshKey';
import { TotpEntry } from '../model/TotpEntry';
import {
  CloudSnapshotChangeReason,
  CloudStore,
  SshKeysSnapshotLoadResult,
  TotpSnapshotLoadResult
} from './CloudStore';
import { DataCrypto } from './DataCrypto';
import { shouldPublishSnapshot } from './DataSnapshotRevisionPolicy';
import { rustDeskTunnelKeyUsers } from './rustdesktunnel/RustDeskTunnelKeyUsage';

export interface TotpBatchAddResult {
  savedIds: string[]
  failedCount: number
}

export class KeyVaultService {
  private static instance: KeyVaultService;
  private sshKeys: Map<string, SshKey> = new Map();
  private totpEntries: Map<string, TotpEntry> = new Map();
  private cloud: CloudStore = CloudStore.getInstance();
  private ready: boolean = false;
  // `ready` only means that the service finished wiring itself to CloudStore.
  // Consumers must not treat an empty TOTP map as authoritative until the
  // current account-scoped snapshot has actually been read.
  private totpSnapshotReady: boolean = false;
  private initPromise: Promise<void> | null = null;
  private dataChangeListeners: Array<() => void> = [];
  private localSshKeyObservationAt: Map<string, number> = new Map();
  private localTotpObservationAt: Map<string, number> = new Map();
  private deletedSshKeyAt: Map<string, number> = new Map();
  private deletedTotpAt: Map<string, number> = new Map();
  private lastCloudSnapshotLoadedAt: number = 0;
  private lastPublishedSnapshotSignature: string = '';
  private hasPublishedSnapshot: boolean = false;
  private cryptoStateListenerBound: boolean = false;
  private cloudListenersBound: boolean = false;

  static getInstance(): KeyVaultService {
    if (!KeyVaultService.instance) {
      KeyVaultService.instance = new KeyVaultService();
    }
    return KeyVaultService.instance;
  }

  /** 初始化: 从 CloudStore RDB 恢复数据 */
  async init(context: common.Context): Promise<void> {
    if (this.ready) { return; }
    if (this.initPromise) {
      await this.initPromise;
      return;
    }
    this.initPromise = this.doInit(context);
    await this.initPromise;
  }

  private clearLocalObservationGuards(): void {
    this.localSshKeyObservationAt.clear();
    this.localTotpObservationAt.clear();
    this.deletedSshKeyAt.clear();
    this.deletedTotpAt.clear();
  }

  private scrubInMemorySecretsOnLock(): void {
    this.clearLocalObservationGuards();
    let changed: boolean = false;
    this.sshKeys.forEach((key: SshKey): void => {
      if (key.privateKey !== '') {
        key.privateKey = '';
        changed = true;
      }
    });
    this.totpEntries.forEach((entry: TotpEntry): void => {
      if (entry.secret !== '') {
        entry.secret = '';
        changed = true;
      }
    });
    if (changed) {
      this.emitDataChange(true);
    }
    this.lastPublishedSnapshotSignature = '';
    this.hasPublishedSnapshot = false;
  }

  private async doInit(context: common.Context): Promise<void> {
    try {
      await this.cloud.init(context);
      if (!this.cloudListenersBound) {
        this.cloudListenersBound = true;
        this.cloud.onCloudChange((reason: CloudSnapshotChangeReason) => { this.loadFromCloud(reason); });
        this.cloud.onCryptoReset(() => {
          this.sshKeys.clear();
          this.totpEntries.clear();
          this.totpSnapshotReady = false;
          this.clearLocalObservationGuards();
          this.lastCloudSnapshotLoadedAt = 0;
          this.emitDataChange(true);
          hilog.info(0x0001, 'CloudSync', 'KeyVaultService: 收到加密重置通知, 内存数据已清空');
        });
      }
      if (!this.cryptoStateListenerBound) {
        this.cryptoStateListenerBound = true;
        DataCrypto.getInstance().onStateChange((ready: boolean, configured: boolean): void => {
          if (!ready && configured) {
            this.scrubInMemorySecretsOnLock();
          }
        });
      }
      this.ready = true;
      // 先恢复本地持久化缓存；云服务关闭/失败时也不能把 UI 变成空列表。
      this.loadFromCloud('scope_change');
    } catch (err) {
      this.ready = false;
      this.initPromise = null;
      hilog.error(0x0001, 'CloudSync', "KeyVaultService init 失败: " + JSON.stringify(err));
    }
  }

  private loadFromCloud(reason: CloudSnapshotChangeReason = 'cloud_event'): void {
    const previousTotpSnapshotReady: boolean = this.totpSnapshotReady;
    const authoritative: boolean = reason !== 'cloud_event';
    let contentChanged: boolean = false;
    this.totpSnapshotReady = false;
    if (authoritative) {
      this.clearLocalObservationGuards();
    }
    if (!this.cloud.isReady()) {
      if (previousTotpSnapshotReady) { this.emitDataChange(true); }
      return;
    }
    try {
      const previousSnapshotAt: number = this.lastCloudSnapshotLoadedAt;
      const previousKeys: Map<string, SshKey> = new Map();
      if (!authoritative) {
        this.sshKeys.forEach((key: SshKey, keyId: string): void => { previousKeys.set(keyId, key); });
      }
      const keySnapshot: SshKeysSnapshotLoadResult = this.cloud.loadSshKeysSnapshot();
      if (!keySnapshot.ok) {
        throw new Error('current account SSH key snapshot is unavailable');
      }
      const keys: SshKey[] = keySnapshot.keys;
      hilog.info(0x0001, 'CloudSync', "loadFromCloud: SSH密钥=" + keys.length.toString() + "条");
      this.sshKeys.clear();
      const loadedKeyIds: Set<string> = new Set<string>();
      let normalized: boolean = false;
      for (let i = 0; i < keys.length; i++) {
        const cloudKey: SshKey = keys[i];
        const deletedAt: number = authoritative ? 0 : (this.deletedSshKeyAt.get(cloudKey.id) ?? 0);
        if (!authoritative && deletedAt > previousSnapshotAt) { continue; }
        const localKey: SshKey | undefined = authoritative ? undefined : previousKeys.get(cloudKey.id);
        const observedAt: number = authoritative ? 0 : (this.localSshKeyObservationAt.get(cloudKey.id) ?? 0);
        const next: SshKey = !authoritative && localKey !== undefined && observedAt > previousSnapshotAt
          ? SshKey.fromJSON(localKey.toJSON()) : cloudKey;
        if (localKey !== undefined && (localKey.privateKey !== next.privateKey ||
          localKey.publicKey !== next.publicKey || localKey.comment !== next.comment)) { contentChanged = true; }
        const beforeVersion: number = next.formatVersion;
        next.normalizeFormatMetadata();
        this.sshKeys.set(next.id, next);
        loadedKeyIds.add(next.id);
        if (beforeVersion !== next.formatVersion && this.ready) {
          if (this.cloud.updateSshKey(next)) { normalized = true; }
        }
      }
      if (!authoritative) {
        previousKeys.forEach((key: SshKey, keyId: string): void => {
          const observedAt: number = this.localSshKeyObservationAt.get(keyId) ?? 0;
          const deletedAt: number = this.deletedSshKeyAt.get(keyId) ?? 0;
          if (!loadedKeyIds.has(keyId) && observedAt > previousSnapshotAt && deletedAt <= previousSnapshotAt) {
            this.sshKeys.set(keyId, SshKey.fromJSON(key.toJSON()));
          }
        });
      }
      if (normalized) { this.cloud.pushTable('sshkeys'); }

      const previousEntries: Map<string, TotpEntry> = new Map();
      if (!authoritative) {
        this.totpEntries.forEach((entry: TotpEntry, entryId: string): void => {
          previousEntries.set(entryId, entry);
        });
      }
      const totpSnapshot: TotpSnapshotLoadResult =
        this.cloud.loadTotpEntriesSnapshot();
      if (!totpSnapshot.ok) {
        throw new Error('current account TOTP snapshot is unavailable');
      }
      const entries: TotpEntry[] = totpSnapshot.entries;
      hilog.info(0x0001, 'CloudSync', "loadFromCloud: TOTP=" + entries.length.toString() + "条");
      this.totpEntries.clear();
      const loadedEntryIds: Set<string> = new Set<string>();
      for (let i = 0; i < entries.length; i++) {
        const cloudEntry: TotpEntry = entries[i];
        const deletedAt: number = authoritative ? 0 : (this.deletedTotpAt.get(cloudEntry.id) ?? 0);
        if (!authoritative && deletedAt > previousSnapshotAt) { continue; }
        const localEntry: TotpEntry | undefined = authoritative ? undefined : previousEntries.get(cloudEntry.id);
        const observedAt: number = authoritative ? 0 : (this.localTotpObservationAt.get(cloudEntry.id) ?? 0);
        const next: TotpEntry = !authoritative && localEntry !== undefined && observedAt > previousSnapshotAt
          ? TotpEntry.fromJSON(localEntry.toJSON()) : cloudEntry;
        if (localEntry !== undefined && (localEntry.secret !== next.secret || localEntry.iconUrl !== next.iconUrl)) {
          contentChanged = true;
        }
        this.totpEntries.set(next.id, next);
        loadedEntryIds.add(next.id);
      }
      if (!authoritative) {
        previousEntries.forEach((entry: TotpEntry, entryId: string): void => {
          const observedAt: number = this.localTotpObservationAt.get(entryId) ?? 0;
          const deletedAt: number = this.deletedTotpAt.get(entryId) ?? 0;
          if (!loadedEntryIds.has(entryId) && observedAt > previousSnapshotAt && deletedAt <= previousSnapshotAt) {
            this.totpEntries.set(entryId, TotpEntry.fromJSON(entry.toJSON()));
          }
        });
      }
      this.lastCloudSnapshotLoadedAt = Date.now();
      this.totpSnapshotReady = true;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', "loadFromCloud 失败: " + JSON.stringify(err));
    }
    // Snapshot availability is observable state for references such as the
    // device-local RustDesk peer binding. Wake those consumers even when the
    // loaded entry list is still empty and its visible signature is unchanged.
    this.emitDataChange(authoritative || contentChanged || previousTotpSnapshotReady !== this.totpSnapshotReady);
  }

  isReady(): boolean {
    return this.ready;
  }

  isTotpSnapshotReady(): boolean {
    return this.ready && this.totpSnapshotReady;
  }

  /** Drop decrypted/redacted cache objects before changing account scope. */
  clearForScopeTransition(): void {
    this.sshKeys.clear();
    this.totpEntries.clear();
    this.totpSnapshotReady = false;
    this.localSshKeyObservationAt.clear();
    this.localTotpObservationAt.clear();
    this.deletedSshKeyAt.clear();
    this.deletedTotpAt.clear();
    this.lastCloudSnapshotLoadedAt = 0;
    this.lastPublishedSnapshotSignature = '';
    this.hasPublishedSnapshot = false;
    this.emitDataChange(true);
  }

  /** Reload only after the new scope store has opened successfully. */
  reloadForScopeTransition(): void {
    this.clearForScopeTransition();
    this.loadFromCloud('scope_change');
  }

  async whenReady(): Promise<void> {
    if (this.ready) { return; }
    if (this.initPromise) {
      await this.initPromise;
    }
  }

  onDataChange(callback: () => void): () => void {
    if (this.dataChangeListeners.indexOf(callback) < 0) {
      this.dataChangeListeners.push(callback);
    }
    return (): void => {
      const index: number = this.dataChangeListeners.indexOf(callback);
      if (index >= 0) { this.dataChangeListeners.splice(index, 1); }
    };
  }

  private visibleDataSignature(): string {
    const keys: string[] = [];
    const entries: string[] = [];
    this.sshKeys.forEach((key: SshKey): void => {
      keys.push(JSON.stringify([key.id, key.label, key.keyType, key.fingerprint,
        key.locked, key.lockType, key.formatVersion, key.privateKeyEncrypted, key.createdAt, key.syncVersion,
        (key.privateKey?.length ?? 0) > 0]));
    });
    this.totpEntries.forEach((entry: TotpEntry): void => {
      entries.push(JSON.stringify([entry.id, entry.issuer, entry.account, entry.displayName, entry.algorithm,
        entry.digits, entry.period, entry.locked, entry.lockType, entry.createdAt, entry.syncVersion,
        (entry.secret?.length ?? 0) > 0]));
    });
    keys.sort();
    entries.sort();
    return keys.join('\n') + '\n--totp--\n' + entries.join('\n');
  }

  private emitDataChange(force: boolean = false): void {
    const nextSignature: string = this.visibleDataSignature();
    if (!force && !shouldPublishSnapshot(
      this.hasPublishedSnapshot, this.lastPublishedSnapshotSignature, nextSignature)) {
      hilog.info(0x0001, 'CloudSync', 'KeyVaultService: visible snapshot unchanged');
      return;
    }
    this.lastPublishedSnapshotSignature = nextSignature;
    this.hasPublishedSnapshot = true;
    const listeners: Array<() => void> = this.dataChangeListeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (err) {
        hilog.warn(0x0001, 'CloudSync', 'KeyVaultService listener failed: ' + JSON.stringify(err));
      }
    }
  }

  // ==================== SSH 密钥 CRUD ====================

  getAllSshKeys(): SshKey[] {
    const result: SshKey[] = [];
    this.sshKeys.forEach((k: SshKey) => { result.push(k); });
    result.sort((a: SshKey, b: SshKey) => b.createdAt - a.createdAt);
    return result;
  }

  getSshKey(id: string): SshKey | undefined { return this.sshKeys.get(id); }

  addSshKey(key: SshKey): boolean {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.addSshKey refused: service not ready');
      return false;
    }
    if (!key.id) { key.id = SshKey.generateId(); }
    key.createdAt = Date.now();
    if (!this.cloud.insertSshKey(key)) { return false; }
    this.sshKeys.set(key.id, key);
    this.localSshKeyObservationAt.set(key.id, Date.now());
    this.deletedSshKeyAt.delete(key.id);
    this.cloud.pushTable('sshkeys');
    hilog.info(0x0001, 'CloudSync', "SSH密钥已写入: " + key.label);
    this.emitDataChange();
    return true;
  }

  updateSshKey(key: SshKey, allowExplicitClearPrivateKey: boolean = false): boolean {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.updateSshKey refused: service not ready');
      return false;
    }
    if (!this.sshKeys.has(key.id)) { return false; }
    if (!this.cloud.updateSshKey(key, allowExplicitClearPrivateKey)) { return false; }
    this.sshKeys.set(key.id, key);
    this.localSshKeyObservationAt.set(key.id, Date.now());
    this.deletedSshKeyAt.delete(key.id);
    this.cloud.pushTable('sshkeys');
    this.emitDataChange(true);
    return true;
  }

  removeSshKey(id: string): boolean {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.removeSshKey refused: service not ready');
      return false;
    }
    if (!this.sshKeys.has(id)) { return false; }
    // SSH-over-RustDesk hosts are invisible to the host list this vault otherwise knows about; a key one of them
    // logs in with is not deleted behind its back.
    if (rustDeskTunnelKeyUsers(id) > 0) { return false; }
    if (!this.cloud.deleteSshKey(id)) { return false; }
    const ok: boolean = this.sshKeys.delete(id);
    if (ok) {
      this.localSshKeyObservationAt.delete(id);
      this.deletedSshKeyAt.set(id, Date.now());
      this.cloud.pushTable('sshkeys');
      this.emitDataChange();
    }
    return ok;
  }

  removeSshKeys(ids: string[]): number {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.removeSshKeys refused: service not ready');
      return 0;
    }
    const uniqueIds: Set<string> = new Set<string>();
    ids.forEach((id: string): void => { if (id !== '') { uniqueIds.add(id); } });
    let removed: number = 0;
    for (const id of uniqueIds) {
      if (!this.sshKeys.has(id)) { continue; }
      if (rustDeskTunnelKeyUsers(id) > 0) { continue; }
      if (!this.cloud.deleteSshKey(id)) {
        hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.removeSshKeys: cloud delete failed');
        continue;
      }
      if (this.sshKeys.delete(id)) {
        removed++;
        this.localSshKeyObservationAt.delete(id);
        this.deletedSshKeyAt.set(id, Date.now());
      }
    }
    if (removed > 0) {
      this.cloud.pushTable('sshkeys');
      this.emitDataChange();
    }
    return removed;
  }

  getSshKeyCount(): number { return this.sshKeys.size; }

  // ==================== TOTP 条目 CRUD ====================

  getAllTotpEntries(): TotpEntry[] {
    const result: TotpEntry[] = [];
    this.totpEntries.forEach((e: TotpEntry) => { result.push(e); });
    result.sort((a: TotpEntry, b: TotpEntry) => b.createdAt - a.createdAt);
    return result;
  }

  getTotpEntry(id: string): TotpEntry | undefined { return this.totpEntries.get(id); }

  addTotpEntry(entry: TotpEntry): boolean {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.addTotpEntry refused: service not ready');
      return false;
    }
    if (!entry.id) { entry.id = TotpEntry.generateId(); }
    entry.createdAt = Date.now();
    if (!this.cloud.insertTotpEntry(entry)) { return false; }
    this.totpEntries.set(entry.id, entry);
    this.localTotpObservationAt.set(entry.id, Date.now());
    this.deletedTotpAt.delete(entry.id);
    this.cloud.pushTable('totpentries');
    hilog.info(0x0001, 'CloudSync', "TOTP已写入: " + entry.issuer);
    this.emitDataChange();
    return true;
  }

  /** Batch import with single RDB transaction, one observer notification, and one cloud upload trigger (P2-16). */
  addTotpEntries(entries: TotpEntry[]): TotpBatchAddResult {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.addTotpEntries refused: service not ready');
      return { savedIds: [], failedCount: entries.length };
    }
    if (entries.length === 0) {
      return { savedIds: [], failedCount: 0 };
    }
    const now: number = Date.now();
    const byId: Map<string, TotpEntry> = new Map<string, TotpEntry>();
    for (let i = 0; i < entries.length; i++) {
      const entry: TotpEntry = entries[i];
      if (!entry.id) { entry.id = TotpEntry.generateId(); }
      entry.createdAt = now;
      byId.set(entry.id, entry);
    }
    const savedIds: string[] = this.cloud.insertTotpEntriesBatch(entries);
    const savedSet: Set<string> = new Set<string>(savedIds);
    for (let i = 0; i < savedIds.length; i++) {
      const id: string = savedIds[i];
      const entry: TotpEntry | undefined = byId.get(id);
      if (entry !== undefined) {
        this.totpEntries.set(id, entry);
        this.localTotpObservationAt.set(id, now);
        this.deletedTotpAt.delete(id);
      }
    }
    const failedCount: number = Math.max(0, entries.length - savedSet.size);
    if (savedIds.length > 0) {
      this.cloud.pushTable('totpentries');
      this.emitDataChange();
    }
    return { savedIds, failedCount };
  }

  updateTotpEntry(entry: TotpEntry, allowExplicitClearSecret: boolean = false): boolean {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.updateTotpEntry refused: service not ready');
      return false;
    }
    if (!this.totpEntries.has(entry.id)) { return false; }
    if (!this.cloud.updateTotpEntry(entry, allowExplicitClearSecret)) { return false; }
    this.totpEntries.set(entry.id, entry);
    this.localTotpObservationAt.set(entry.id, Date.now());
    this.deletedTotpAt.delete(entry.id);
    this.cloud.pushTable('totpentries');
    this.emitDataChange(true);
    return true;
  }

  removeTotpEntry(id: string): boolean {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.removeTotpEntry refused: service not ready');
      return false;
    }
    if (!this.totpEntries.has(id)) { return false; }
    if (!this.cloud.deleteTotpEntry(id)) { return false; }
    const ok: boolean = this.totpEntries.delete(id);
    if (ok) {
      this.localTotpObservationAt.delete(id);
      this.deletedTotpAt.set(id, Date.now());
      this.cloud.pushTable('totpentries');
      this.emitDataChange();
    }
    return ok;
  }

  removeTotpEntries(ids: string[]): number {
    if (!this.ready) {
      hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.removeTotpEntries refused: service not ready');
      return 0;
    }
    const uniqueIds: Set<string> = new Set<string>();
    ids.forEach((id: string): void => { if (id !== '') { uniqueIds.add(id); } });
    let removed: number = 0;
    for (const id of uniqueIds) {
      if (!this.totpEntries.has(id)) { continue; }
      if (!this.cloud.deleteTotpEntry(id)) {
        hilog.warn(0x0001, 'CloudSync', 'KeyVaultService.removeTotpEntries: cloud delete failed');
        continue;
      }
      if (this.totpEntries.delete(id)) {
        removed++;
        this.localTotpObservationAt.delete(id);
        this.deletedTotpAt.set(id, Date.now());
      }
    }
    if (removed > 0) {
      this.cloud.pushTable('totpentries');
      this.emitDataChange();
    }
    return removed;
  }

  getTotpCount(): number { return this.totpEntries.size; }

}
