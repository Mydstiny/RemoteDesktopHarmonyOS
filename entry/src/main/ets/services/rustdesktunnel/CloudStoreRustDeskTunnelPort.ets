import { relationalStore } from '@kit.ArkData';
import {
  RUSTDESK_TUNNEL_HOSTS_TABLE,
  RUSTDESK_TUNNEL_SCHEMA_VERSION,
  RUSTDESK_TUNNEL_SECRETS_TABLE,
  RustDeskTunnelAuthKind,
  RustDeskTunnelHostRecord,
  RustDeskTunnelLastSecure
} from './RustDeskTunnelHostPolicy';
import { RustDeskTunnelSecretRow, RustDeskTunnelStorePort } from './RustDeskTunnelTableStore';

/** What CloudStore lends to the port: the open store (null when the tunnel storage is unavailable) and its transaction. */
export interface RustDeskTunnelSqlHost {
  store: () => relationalStore.RdbStore | null;
  begin: () => void;
  commit: () => void;
  rollback: () => void;
}

function closeQuietly(rows: relationalStore.ResultSet | null): void {
  if (rows !== null) {
    try { rows.close(); } catch (_ignored) {}
  }
}

/**
 * The SQL of the two tunnel tables. Every query, update and delete is filtered by `ownerid`: the verified accounts
 * share one database file, so an unfiltered statement would reach another account's rows. None of these statements
 * writes a sync journal entry: the tables are device-local.
 */
export class CloudStoreRustDeskTunnelPort implements RustDeskTunnelStorePort {
  private readonly host: RustDeskTunnelSqlHost;

  constructor(host: RustDeskTunnelSqlHost) {
    this.host = host;
  }

  private open(): relationalStore.RdbStore {
    const store: relationalStore.RdbStore | null = this.host.store();
    if (store === null) { throw new Error('RustDesk tunnel store unavailable'); }
    return store;
  }

  private recordFromRow(rows: relationalStore.ResultSet): RustDeskTunnelHostRecord | null {
    try {
      const str = (name: string): string => {
        const index: number = rows.getColumnIndex(name);
        return index < 0 || rows.isColumnNull(index) ? '' : rows.getString(index);
      };
      const num = (name: string): number => {
        const index: number = rows.getColumnIndex(name);
        return index < 0 || rows.isColumnNull(index) ? 0 : rows.getLong(index);
      };
      const authKind: RustDeskTunnelAuthKind = str('authkind') === 'publickey' ? 'publickey' : 'password';
      const secure: string = str('lastsecure');
      const lastSecure: RustDeskTunnelLastSecure = secure === 'verified' ? 'verified' : (secure === 'plain' ? 'plain' : '');
      return {
        id: str('id'), ownerId: str('ownerid'), draft: num('draft') === 1, label: str('label'),
        linkKind: str('linkkind'), linkedHostId: str('linkedhostid'), linkedPeerId: str('linkedpeerid'),
        linkedSource: str('linkedsource'), plainAck: num('plainack') === 1, lastSecure: lastSecure,
        targetHost: str('targethost'), targetPort: num('targetport'), username: str('username'),
        authKind: authKind, sshKeyId: str('sshkeyid'), hostKeyAlgorithm: str('hostkeyalgorithm'),
        hostKeyRawBase64: str('hostkeyrawbase64'), hostKeyFingerprint: str('hostkeyfingerprint'),
        hostKeyTrustedAt: num('hostkeytrustedat'), hostKeyTrustMode: num('hostkeytrustmode'),
        routeIdentity: str('routeidentity'), lastConnected: num('lastconnected'), lastLatency: num('lastlatency'),
        lastHealth: num('lasthealth'), groupId: str('groupid'), sortOrder: num('sortorder'),
        schemaVersion: num('schemaversion'), createdAt: num('createdat'), updatedAt: num('updatedat')
      };
    } catch (_error) {
      return null;
    }
  }

  hostRows(ownerId: string): RustDeskTunnelHostRecord[] {
    const result: RustDeskTunnelHostRecord[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_HOSTS_TABLE);
      predicates.equalTo('ownerid', ownerId);
      rows = this.open().querySync(predicates);
      while (rows.goToNextRow()) {
        const record: RustDeskTunnelHostRecord | null = this.recordFromRow(rows);
        if (record !== null) { result.push(record); }
      }
    } finally {
      closeQuietly(rows);
    }
    return result;
  }

  hostRow(ownerId: string, id: string): RustDeskTunnelHostRecord | null {
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_HOSTS_TABLE);
      predicates.equalTo('id', id);
      predicates.equalTo('ownerid', ownerId);
      rows = this.open().querySync(predicates);
      return rows.goToFirstRow() ? this.recordFromRow(rows) : null;
    } finally {
      closeQuietly(rows);
    }
  }

  private hostBucket(record: RustDeskTunnelHostRecord): relationalStore.ValuesBucket {
    return {
      id: record.id, ownerid: record.ownerId, draft: record.draft ? 1 : 0, label: record.label,
      linkkind: record.linkKind, linkedhostid: record.linkedHostId, linkedpeerid: record.linkedPeerId,
      linkedsource: record.linkedSource, plainack: record.plainAck ? 1 : 0, lastsecure: record.lastSecure,
      targethost: record.targetHost, targetport: record.targetPort, username: record.username,
      authkind: record.authKind, sshkeyid: record.sshKeyId, hostkeyalgorithm: record.hostKeyAlgorithm,
      hostkeyrawbase64: record.hostKeyRawBase64, hostkeyfingerprint: record.hostKeyFingerprint,
      hostkeytrustedat: record.hostKeyTrustedAt, hostkeytrustmode: record.hostKeyTrustMode,
      routeidentity: record.routeIdentity, lastconnected: record.lastConnected, lastlatency: record.lastLatency,
      lasthealth: record.lastHealth, groupid: record.groupId, sortorder: record.sortOrder,
      schemaversion: RUSTDESK_TUNNEL_SCHEMA_VERSION, createdat: record.createdAt, updatedat: record.updatedAt
    };
  }

  insertHost(record: RustDeskTunnelHostRecord): boolean {
    return this.open().insertSync(RUSTDESK_TUNNEL_HOSTS_TABLE, this.hostBucket(record),
      relationalStore.ConflictResolution.ON_CONFLICT_ABORT) !== -1;
  }

  updateHost(ownerId: string, record: RustDeskTunnelHostRecord): number {
    const predicates = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_HOSTS_TABLE);
    predicates.equalTo('id', record.id);
    predicates.equalTo('ownerid', ownerId);
    return this.open().updateSync(this.hostBucket(record), predicates);
  }

  deleteHost(ownerId: string, id: string): number {
    const predicates = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_HOSTS_TABLE);
    predicates.equalTo('id', id);
    predicates.equalTo('ownerid', ownerId);
    return this.open().deleteSync(predicates);
  }

  /** Deletes the owner's draft rows and returns their ids (so the caller can remove their secrets too). */
  deleteDraftHosts(ownerId: string): string[] {
    const ids: string[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const select = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_HOSTS_TABLE);
      select.equalTo('ownerid', ownerId);
      select.equalTo('draft', 1);
      rows = this.open().querySync(select, ['id']);
      while (rows.goToNextRow()) { ids.push(rows.getString(rows.getColumnIndex('id'))); }
    } finally {
      closeQuietly(rows);
    }
    const remove = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_HOSTS_TABLE);
    remove.equalTo('ownerid', ownerId);
    remove.equalTo('draft', 1);
    this.open().deleteSync(remove);
    return ids;
  }

  private secretFromRow(rows: relationalStore.ResultSet): RustDeskTunnelSecretRow {
    const text = (name: string): string => {
      const index: number = rows.getColumnIndex(name);
      return index < 0 || rows.isColumnNull(index) ? '' : rows.getString(index);
    };
    const updatedIndex: number = rows.getColumnIndex('updatedat');
    return {
      hostId: text('hostid'), ownerId: text('ownerid'), password: text('password'), passphrase: text('passphrase'),
      updatedAt: updatedIndex < 0 || rows.isColumnNull(updatedIndex) ? 0 : rows.getLong(updatedIndex)
    };
  }

  secretRow(ownerId: string, hostId: string): RustDeskTunnelSecretRow | null {
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_SECRETS_TABLE);
      predicates.equalTo('hostid', hostId);
      predicates.equalTo('ownerid', ownerId);
      rows = this.open().querySync(predicates);
      return rows.goToFirstRow() ? this.secretFromRow(rows) : null;
    } finally {
      closeQuietly(rows);
    }
  }

  upsertSecret(row: RustDeskTunnelSecretRow): boolean {
    const bucket: relationalStore.ValuesBucket = {
      hostid: row.hostId, ownerid: row.ownerId, password: row.password, passphrase: row.passphrase,
      updatedat: row.updatedAt
    };
    return this.open().insertSync(RUSTDESK_TUNNEL_SECRETS_TABLE, bucket,
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE) !== -1;
  }

  deleteSecret(ownerId: string, hostId: string): number {
    const predicates = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_SECRETS_TABLE);
    predicates.equalTo('hostid', hostId);
    predicates.equalTo('ownerid', ownerId);
    return this.open().deleteSync(predicates);
  }

  begin(): void {
    this.host.begin();
  }

  commit(): void {
    this.host.commit();
  }

  rollback(): void {
    this.host.rollback();
  }
}
