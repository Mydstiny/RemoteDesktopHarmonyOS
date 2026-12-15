import { relationalStore } from '@kit.ArkData';
import { RUSTDESK_TERMINAL_PEERS_TABLE } from './RustDeskTerminalPinPolicy';
import { RustDeskTerminalPinPort, RustDeskTerminalPinRow } from './RustDeskTerminalPinStore';

/** What CloudStore lends to the port: the open store (null when the pin storage is unavailable). */
export interface RustDeskTerminalPinSqlHost {
  store: () => relationalStore.RdbStore | null;
}

function closeQuietly(rows: relationalStore.ResultSet | null): void {
  if (rows !== null) {
    try { rows.close(); } catch (_ignored) {}
  }
}

/**
 * The SQL of `rustdeskterminalpeers`. Every query, update and delete is filtered by `ownerid`: the verified accounts
 * share one database file. None of these statements writes a sync journal entry: the table is device-local.
 */
export class CloudStoreRustDeskTerminalPinPort implements RustDeskTerminalPinPort {
  private readonly host: RustDeskTerminalPinSqlHost;

  constructor(host: RustDeskTerminalPinSqlHost) {
    this.host = host;
  }

  private open(): relationalStore.RdbStore {
    const store: relationalStore.RdbStore | null = this.host.store();
    if (store === null) { throw new Error('RustDesk terminal pin store unavailable'); }
    return store;
  }

  private rowFrom(rows: relationalStore.ResultSet): RustDeskTerminalPinRow {
    const pinnedIndex: number = rows.getColumnIndex('pinnedat');
    return {
      ownerId: rows.getString(rows.getColumnIndex('ownerid')),
      source: rows.getString(rows.getColumnIndex('source')),
      peerId: rows.getString(rows.getColumnIndex('peerid')),
      peerPk: rows.getString(rows.getColumnIndex('peerpk')),
      pinnedAt: pinnedIndex < 0 || rows.isColumnNull(pinnedIndex) ? 0 : rows.getLong(pinnedIndex)
    };
  }

  row(ownerId: string, source: string, peerId: string): RustDeskTerminalPinRow | null {
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(RUSTDESK_TERMINAL_PEERS_TABLE);
      predicates.equalTo('ownerid', ownerId);
      predicates.equalTo('source', source);
      predicates.equalTo('peerid', peerId);
      rows = this.open().querySync(predicates);
      return rows.goToFirstRow() ? this.rowFrom(rows) : null;
    } finally {
      closeQuietly(rows);
    }
  }

  rows(ownerId: string): RustDeskTerminalPinRow[] {
    const result: RustDeskTerminalPinRow[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(RUSTDESK_TERMINAL_PEERS_TABLE);
      predicates.equalTo('ownerid', ownerId);
      rows = this.open().querySync(predicates);
      while (rows.goToNextRow()) { result.push(this.rowFrom(rows)); }
    } finally {
      closeQuietly(rows);
    }
    return result;
  }

  upsert(row: RustDeskTerminalPinRow): boolean {
    const bucket: relationalStore.ValuesBucket = {
      ownerid: row.ownerId, source: row.source, peerid: row.peerId, peerpk: row.peerPk, pinnedat: row.pinnedAt
    };
    return this.open().insertSync(RUSTDESK_TERMINAL_PEERS_TABLE, bucket,
      relationalStore.ConflictResolution.ON_CONFLICT_ABORT) !== -1;
  }

  remove(ownerId: string, source: string, peerId: string): number {
    const predicates = new relationalStore.RdbPredicates(RUSTDESK_TERMINAL_PEERS_TABLE);
    predicates.equalTo('ownerid', ownerId);
    predicates.equalTo('source', source);
    predicates.equalTo('peerid', peerId);
    return this.open().deleteSync(predicates);
  }
}
