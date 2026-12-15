import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  MOONLIGHT_LOCAL_TABLE,
  MOONLIGHT_RECORD_COLUMNS,
  MoonlightRecord,
  moonlightLocalOnlyFlagIsValid,
  moonlightRecordFromCloudRow
} from '../model/MoonlightRecord';
import { safeError } from '../utils/SafeLogger';
import { AccountSessionLease, cloneAccountSessionLease } from './AccountScopePolicy';
import { MoonlightRecordValidation, moonlightValidateRecord } from './MoonlightRecordPolicy';
import { MoonlightRepositoryReadResult } from './MoonlightRepository';

interface MoonlightLocalReadScope {
  store: relationalStore.RdbStore;
  lease: AccountSessionLease;
  isCurrent: () => boolean;
}

interface MoonlightLocalReadQuarantine {
  recordId: string;
  reason: string;
  payloadHashSha256: string;
}

export interface MoonlightLocalReadSnapshot {
  lease: AccountSessionLease;
  records: MoonlightRecord[];
  quarantines: MoonlightLocalReadQuarantine[];
  isCurrent: () => boolean;
}

interface MoonlightRepoPorts {
  store: () => relationalStore.RdbStore | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
}

export function moonlightRecordFromStoredRow(rows: relationalStore.ResultSet): MoonlightRecord {
  const source: Record<string, string> = {};
  for (let i = 0; i < MOONLIGHT_RECORD_COLUMNS.length; i++) {
    const key: string = MOONLIGHT_RECORD_COLUMNS[i];
    const index: number = rows.getColumnIndex(key);
    if (index >= 0 && !rows.isColumnNull(index)) {
      source[key] = rows.getString(index);
    }
  }
  return moonlightRecordFromCloudRow(source);
}

function readLocalOnlyFlag(rows: relationalStore.ResultSet): number {
  const index: number = rows.getColumnIndex('localonly');
  return index < 0 || rows.isColumnNull(index) ? -1 : rows.getLong(index);
}

function decodeOwnedRecord(rows: relationalStore.ResultSet, ownerScopeId: string): MoonlightRecord | null {
  const record: MoonlightRecord = moonlightRecordFromStoredRow(rows);
  return record.userId === ownerScopeId ? record : null;
}

export class MoonlightRepo {
  private readonly io: MoonlightRepoPorts;

  constructor(io: MoonlightRepoPorts) {
    this.io = io;
  }

  private captureScope(lease: AccountSessionLease): MoonlightLocalReadScope | null {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (store === null) { return null; }
    const captured: AccountSessionLease = cloneAccountSessionLease(lease);
    const isCurrent = (): boolean => this.io.store() === store && this.io.isLeaseCurrent(captured);
    if (!isCurrent()) { return null; }
    return { store, lease: captured, isCurrent };
  }

  readLocalRecord(lease: AccountSessionLease, id: string): MoonlightRepositoryReadResult {
    const failed: MoonlightRepositoryReadResult = { ok: false, record: null, localOnly: 1 };
    const scope: MoonlightLocalReadScope | null = this.captureScope(lease);
    if (scope === null || id.trim() === '') { return failed; }
    try {
      const result: MoonlightRepositoryReadResult | null =
        this.queryLocalPoint<MoonlightRepositoryReadResult>(scope, id,
          (rows: relationalStore.ResultSet): MoonlightRepositoryReadResult | null => {
            const record: MoonlightRecord | null = decodeOwnedRecord(rows, scope.lease.ownerScopeId);
            if (record === null) { return null; }
            if (!moonlightValidateRecord(record).valid) { return failed; }
            const localOnly: number = readLocalOnlyFlag(rows);
            return moonlightLocalOnlyFlagIsValid(localOnly) ? { ok: true, record, localOnly } : failed;
          });
      if (!scope.isCurrent()) { return failed; }
      return result === null ? { ok: true, record: null, localOnly: 1 } : result;
    } catch (_error) {
      return failed;
    }
  }

  findLocalRecordRaw(lease: AccountSessionLease, id: string): MoonlightRecord | null {
    const scope: MoonlightLocalReadScope | null = this.captureScope(lease);
    if (scope === null) { return null; }
    return this.queryLocalPoint<MoonlightRecord>(scope, id,
      (rows: relationalStore.ResultSet): MoonlightRecord | null => decodeOwnedRecord(rows, scope.lease.ownerScopeId));
  }

  findLocalOnlyFlag(lease: AccountSessionLease, id: string): number {
    const scope: MoonlightLocalReadScope | null = this.captureScope(lease);
    if (scope === null) { return -1; }
    return this.queryLocalPoint<number>(scope, id, (rows: relationalStore.ResultSet): number => {
      const userIndex: number = rows.getColumnIndex('userid');
      if (userIndex < 0 || rows.isColumnNull(userIndex) ||
        rows.getString(userIndex) !== scope.lease.ownerScopeId) { return -1; }
      return readLocalOnlyFlag(rows);
    }) ?? -1;
  }

  private queryLocalPoint<T>(scope: MoonlightLocalReadScope, id: string,
    read: (rows: relationalStore.ResultSet) => T | null): T | null {
    if (!scope.isCurrent()) { return null; }
    const predicates = new relationalStore.RdbPredicates(MOONLIGHT_LOCAL_TABLE);
    predicates.equalTo('id', id);
    const rows: relationalStore.ResultSet = scope.store.querySync(predicates);
    let result: T | null = null;
    try {
      if (scope.isCurrent() && rows.goToFirstRow() && scope.isCurrent()) {
        result = read(rows);
      }
    } finally {
      rows.close();
    }
    return scope.isCurrent() ? result : null;
  }

  loadLocalRecords(lease: AccountSessionLease, includeDeleted: boolean): MoonlightLocalReadSnapshot | null {
    const scope: MoonlightLocalReadScope | null = this.captureScope(lease);
    if (scope === null) { return null; }
    const records: MoonlightRecord[] = [];
    const quarantines: MoonlightLocalReadQuarantine[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(MOONLIGHT_LOCAL_TABLE);
      predicates.equalTo('userid', scope.lease.ownerScopeId);
      predicates.orderByDesc('updatedat');
      rows = scope.store.querySync(predicates);
      if (!scope.isCurrent()) { return null; }
      while (rows.goToNextRow()) {
        if (!scope.isCurrent()) { return null; }
        try {
          const record: MoonlightRecord = moonlightRecordFromStoredRow(rows);
          const localOnly: number = readLocalOnlyFlag(rows);
          const validation: MoonlightRecordValidation = moonlightValidateRecord(record);
          if (!validation.valid || record.userId !== scope.lease.ownerScopeId ||
            !moonlightLocalOnlyFlagIsValid(localOnly)) {
            quarantines.push({
              recordId: record.id.trim() === '' ? 'invalid-local-row-' + quarantines.length.toString() : record.id,
              reason: !validation.valid ? validation.reason :
                record.userId !== scope.lease.ownerScopeId ? 'owner_mismatch' : 'invalid_localonly',
              payloadHashSha256: /^[0-9a-f]{64}$/.test(record.payloadHashSha256) ? record.payloadHashSha256 : ''
            });
            continue;
          }
          if (includeDeleted || record.deletedAt === 0) { records.push(record); }
        } catch (error) {
          quarantines.push({
            recordId: 'unreadable-local-row-' + quarantines.length.toString(),
            reason: 'row_decode_failed',
            payloadHashSha256: ''
          });
          hilog.warn(0x0001, 'CloudSync', '[CloudStore] isolated unreadable Moonlight local row: ' + safeError(error));
        }
      }
    } catch (error) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] load Moonlight local records failed: ' + safeError(error));
      return null;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }
    return scope.isCurrent() ? { lease: scope.lease, records, quarantines, isCurrent: scope.isCurrent } : null;
  }
}
