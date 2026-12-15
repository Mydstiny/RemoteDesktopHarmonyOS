import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SshKey } from '../model/SshKey';
import { TotpEntry } from '../model/TotpEntry';
import { AccountSessionLease } from './AccountScopePolicy';
import { ExtensionRepo } from './ExtensionRepo';
import { ScopedRdbRead } from './RdbScopeSession';

export interface SshKeysSnapshotLoadResult {
  ok: boolean;
  keys: SshKey[];
}

export interface TotpSnapshotLoadResult {
  ok: boolean;
  entries: TotpEntry[];
}

interface KeyVaultRepoPorts {
  store: () => relationalStore.RdbStore | null;
  lease: () => AccountSessionLease | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
  readSecret: (scope: ScopedRdbRead, table: string, id: string, field: string, stored: string) => string;
  isCloudDeleted: (rows: relationalStore.ResultSet, deletedIndex: number) => boolean;
}

interface VaultRows<T> {
  ok: boolean;
  entries: T[];
}

export class KeyVaultRepo {
  private readonly ports: KeyVaultRepoPorts;

  constructor(ports: KeyVaultRepoPorts) {
    this.ports = ports;
  }

  loadKeys(decrypt: boolean): SshKeysSnapshotLoadResult {
    const snapshot: VaultRows<SshKey> = this.loadRows<SshKey>('sshkeys',
      (rows: relationalStore.ResultSet, scope: ScopedRdbRead): SshKey => {
        const key: SshKey = this.decodeKey(rows, decrypt, scope);
        scope.requireCurrent();
        const extensions: Record<string, string> = ExtensionRepo.load(scope.store, 'sshkeys', key.id);
        if (extensions['formatversion'] !== undefined) { key.formatVersion = Number(extensions['formatversion']); }
        if (extensions['privatekeyencrypted'] !== undefined) {
          key.privateKeyEncrypted = extensions['privatekeyencrypted'] === '1';
        }
        key.normalizeFormatMetadata();
        return key;
      });
    return { ok: snapshot.ok, keys: snapshot.entries };
  }

  loadTotpEntries(decrypt: boolean): TotpSnapshotLoadResult {
    return this.loadRows<TotpEntry>('totpentries',
      (rows: relationalStore.ResultSet, scope: ScopedRdbRead): TotpEntry => this.decodeTotp(rows, decrypt, scope));
  }

  private loadRows<T>(table: string, decode: (rows: relationalStore.ResultSet, scope: ScopedRdbRead) => T): VaultRows<T> {
    const failed: VaultRows<T> = { ok: false, entries: [] };
    const store: relationalStore.RdbStore | null = this.ports.store();
    const lease: AccountSessionLease | null = this.ports.lease();
    if (store === null || lease === null) { return failed; }
    const isCurrent = (): boolean => this.ports.store() === store && this.ports.isLeaseCurrent(lease);
    const requireCurrent = (): void => {
      if (!isCurrent()) { throw new Error('Vault snapshot scope expired'); }
    };
    const scope: ScopedRdbRead = { store, ownerScopeId: lease.ownerScopeId.trim(), requireCurrent };
    const entries: T[] = [];
    try {
      requireCurrent();
      const predicates = new relationalStore.RdbPredicates(table);
      predicates.equalTo('userid', scope.ownerScopeId);
      predicates.orderByDesc('createdat');
      const rows: relationalStore.ResultSet = store.querySync(predicates);
      try {
        requireCurrent();
        const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          requireCurrent();
          if (!this.ports.isCloudDeleted(rows, deletedIndex)) {
            entries.push(decode(rows, scope));
            requireCurrent();
          }
        }
      } finally {
        rows.close();
      }
      return isCurrent() ? { ok: true, entries } : failed;
    } catch (_error) {
      hilog.error(0x0001, 'KeyVaultRepo', 'Vault snapshot could not be read');
      return failed;
    }
  }

  private decodeKey(rows: relationalStore.ResultSet, decrypt: boolean, scope: ScopedRdbRead): SshKey {
    const text = (column: string): string => rows.getString(rows.getColumnIndex(column));
    const integer = (column: string): number => rows.getLong(rows.getColumnIndex(column));
    const key: SshKey = new SshKey();
    key.id = text('id');
    key.userId = text('userid');
    key.label = text('label');
    key.keyType = integer('keytype');
    key.publicKey = text('publickey');
    const stored: string = text('privatekey');
    key.privateKey = decrypt ? this.ports.readSecret(scope, 'sshkeys', key.id, 'privatekey', stored) : stored;
    key.fingerprint = text('fingerprint');
    key.comment = text('comment');
    key.locked = integer('locked') !== 0;
    key.lockType = integer('locktype');
    key.syncVersion = integer('syncversion');
    key.createdAt = integer('createdat');
    const formatIndex: number = rows.getColumnIndex('formatversion');
    const encryptedIndex: number = rows.getColumnIndex('privatekeyencrypted');
    key.formatVersion = formatIndex >= 0 ? rows.getLong(formatIndex) : 0;
    key.privateKeyEncrypted = encryptedIndex >= 0 && rows.getLong(encryptedIndex) !== 0;
    key.normalizeFormatMetadata();
    return key;
  }

  private decodeTotp(rows: relationalStore.ResultSet, decrypt: boolean, scope: ScopedRdbRead): TotpEntry {
    const text = (column: string): string => {
      const index: number = rows.getColumnIndex(column);
      return decrypt && index < 0 ? '' : rows.getString(index);
    };
    const integer = (column: string): number => rows.getLong(rows.getColumnIndex(column));
    const entry: TotpEntry = new TotpEntry();
    entry.id = text('id');
    entry.userId = text('userid');
    entry.issuer = text('issuer');
    entry.account = text('account');
    entry.displayName = text('displayname');
    const stored: string = text('secret');
    entry.secret = decrypt ? this.ports.readSecret(scope, 'totpentries', entry.id, 'secret', stored) : stored;
    entry.algorithm = integer('algorithm');
    entry.digits = integer('digits');
    entry.period = integer('period');
    // The numeric values and icon retain the same required-column behavior.
    entry.iconUrl = rows.getString(rows.getColumnIndex('iconurl'));
    entry.locked = integer('locked') !== 0;
    entry.lockType = integer('locktype');
    entry.syncVersion = integer('syncversion');
    entry.createdAt = integer('createdat');
    return entry;
  }
}
