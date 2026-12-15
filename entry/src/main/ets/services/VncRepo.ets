import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { VncRecord, VncRecordType } from '../model/VncRecord';
import { safeError } from '../utils/SafeLogger';
import { AccountSessionLease } from './AccountScopePolicy';
import { rdbInsertSucceeded } from './CloudStoreMutationPolicy';
import {
  VNC_CLOUD_TABLE,
  VNC_LOCAL_TABLE,
  VNC_RECORD_COLUMNS,
  vncRecordContainsDevicePrivateEndpoint,
  vncRecordFromCloudRow,
  vncRecordIdentity,
  vncRecordIsScopeTombstone,
  vncRecordIsValid,
  vncRecordToCloudRow,
  vncRecordWins
} from './VncRecordPolicy';

interface VncReadScope {
  store: relationalStore.RdbStore;
  ownerScopeId: string;
  isCurrent: () => boolean;
}

interface VncRepoPorts {
  store: () => relationalStore.RdbStore | null;
  lease: () => AccountSessionLease | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
  readResetEpoch: (store: relationalStore.RdbStore, owner: string) => number;
  cloudTableSelected: () => boolean;
  recordTypeSelected: (type: VncRecordType) => boolean;
  secretsAllowed: () => boolean;
}

export function vncRecordReadResetEpoch(value: string): number {
  const epoch: number = Number(value);
  return Number.isFinite(epoch) && epoch >= 0 ? Math.floor(epoch) : 0;
}

export function vncResultColumnIndexes(rows: relationalStore.ResultSet): number[] {
  return VNC_RECORD_COLUMNS.map((column: string): number => rows.getColumnIndex(column));
}

export function vncRecordFromIndexedResult(rows: relationalStore.ResultSet, indexes: number[]): VncRecord {
  const source: Record<string, string> = {};
  for (let i = 0; i < VNC_RECORD_COLUMNS.length; i++) {
    const index: number = indexes[i];
    if (index >= 0 && !rows.isColumnNull(index)) { source[VNC_RECORD_COLUMNS[i]] = rows.getString(index); }
  }
  return vncRecordFromCloudRow(source);
}

function vncPrivateOwnerKey(record: VncRecord): string {
  if (record.deletedAt > 0 ||
    (record.recordType !== 'host' && record.recordType !== 'gateway') ||
    !vncRecordContainsDevicePrivateEndpoint(record)) {
    return '';
  }
  return record.recordType + '|' + record.id;
}

function vncCompanionOwnerKey(record: VncRecord): string {
  if (record.ownerType !== 'host' && record.ownerType !== 'gateway') { return ''; }
  return record.ownerType + '|' + record.ownerId;
}

export function vncPrivateOwnerKeys(records: VncRecord[]): Set<string> {
  const result: Set<string> = new Set<string>();
  for (let i = 0; i < records.length; i++) {
    const key: string = vncPrivateOwnerKey(records[i]);
    if (key !== '') { result.add(key); }
  }
  return result;
}

export function vncRecordIsBoundToPrivateOwner(record: VncRecord,
  privateOwners: Set<string>): boolean {
  const direct: string = vncPrivateOwnerKey(record);
  if (direct !== '' && privateOwners.has(direct)) { return true; }
  const companion: string = vncCompanionOwnerKey(record);
  return companion !== '' && privateOwners.has(companion);
}

export class VncRepo {
  private readonly io: VncRepoPorts;

  constructor(io: VncRepoPorts) {
    this.io = io;
  }

  private captureScope(userId: string): VncReadScope | null {
    const store: relationalStore.RdbStore | null = this.io.store();
    const lease: AccountSessionLease | null = this.io.lease();
    if (store === null || lease === null) { return null; }
    const ownerScopeId: string = lease.ownerScopeId.trim();
    const requestedOwner: string = userId.trim();
    if (requestedOwner !== '' && requestedOwner !== ownerScopeId) { return null; }
    const isCurrent = (): boolean => this.io.store() === store && this.io.isLeaseCurrent(lease);
    return isCurrent() ? { store, ownerScopeId, isCurrent } : null;
  }

  /** Internal point reads include logical tombstones and bypass sync selection. */
  findRecord(table: string, userId: string, id: string): VncRecord | null {
    const scope: VncReadScope | null = this.captureScope(userId);
    if (scope === null || userId.trim() !== scope.ownerScopeId || id === '') { return null; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(table);
      predicates.equalTo('id', id);
      predicates.equalTo('userid', userId);
      rows = scope.store.querySync(predicates);
      if (!scope.isCurrent()) { return null; }
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (!scope.isCurrent()) { return null; }
        if (deletedIndex >= 0 && rows.getLong(deletedIndex) !== 0) { continue; }
        const record: VncRecord = vncRecordFromIndexedResult(rows, vncResultColumnIndexes(rows));
        if (!scope.isCurrent() || !vncRecordIsValid(record)) { return null; }
        const epoch: number = this.io.readResetEpoch(scope.store, scope.ownerScopeId);
        return scope.isCurrent() && record.resetEpoch === epoch ? record : null;
      }
    } catch (_error) {
      return null;
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return null;
  }

  static recordBucket(record: VncRecord, localOnly: boolean): relationalStore.ValuesBucket {
    const source: Record<string, string> = vncRecordToCloudRow(record);
    const bucket: relationalStore.ValuesBucket = {};
    for (let i = 0; i < VNC_RECORD_COLUMNS.length; i++) {
      const column: string = VNC_RECORD_COLUMNS[i];
      const value: string = source[column];
      if (['envelopeversion', 'cryptoversion', 'keyversion', 'aadversion', 'syncversion',
        'schemaversion', 'resetepoch', 'createdat', 'updatedat', 'deletedat'].indexOf(column) >= 0) {
        bucket[column] = Number(value);
      } else {
        bucket[column] = value;
      }
    }
    if (localOnly) { bucket['localonly'] = 1; }
    return bucket;
  }

  /** The caller owns the store transaction and applies the cloud metadata before this write. */
  static writeRecordBucket(store: relationalStore.RdbStore, localOnly: boolean,
    bucket: relationalStore.ValuesBucket): boolean {
    const table: string = localOnly ? VNC_LOCAL_TABLE : VNC_CLOUD_TABLE;
    return rdbInsertSucceeded(store.insertSync(table, bucket,
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
  }

  loadTable(table: string, includeDeleted: boolean, userId: string = '',
    applySelection: boolean = true, id: string = ''): VncRecord[] {
    const scope: VncReadScope | null = this.captureScope(userId);
    if (scope === null) { return []; }
    const resetEpoch: number = this.io.readResetEpoch(scope.store, scope.ownerScopeId);
    return this.readTable(scope, resetEpoch, table, includeDeleted, applySelection, id);
  }

  private readTable(scope: VncReadScope, resetEpoch: number, table: string, includeDeleted: boolean,
    applySelection: boolean, id: string): VncRecord[] {
    if (!scope.isCurrent()) { return []; }
    const result: VncRecord[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(table);
      predicates.equalTo('userid', scope.ownerScopeId);
      if (id !== '') { predicates.equalTo('id', id); }
      predicates.orderByDesc('updatedat');
      rows = scope.store.querySync(predicates);
      if (!scope.isCurrent()) { return []; }
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const indexes: number[] = vncResultColumnIndexes(rows);
      while (rows.goToNextRow()) {
        if (!scope.isCurrent()) { return []; }
        if (deletedIndex >= 0 && rows.getLong(deletedIndex) !== 0) { continue; }
        const record: VncRecord = vncRecordFromIndexedResult(rows, indexes);
        if (!scope.isCurrent()) { return []; }
        if (record.resetEpoch !== resetEpoch || !vncRecordIsValid(record) ||
          record.id === '' || (!includeDeleted && record.deletedAt > 0)) { continue; }
        if (table === VNC_CLOUD_TABLE && vncRecordContainsDevicePrivateEndpoint(record)) {
          // Quarantine old cloud rows containing an interface-scoped endpoint in place.
          continue;
        }
        if (table === VNC_CLOUD_TABLE && applySelection) {
          if (!this.io.cloudTableSelected()) { continue; }
          const selected: boolean = this.io.recordTypeSelected(record.recordType);
          const secretAllowed: boolean = record.recordType !== 'secret' || this.io.secretsAllowed();
          if (!selected || !secretAllowed) { continue; }
        }
        result.push(record);
      }
    } catch (error) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] load VNC records failed: ' + safeError(error));
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return scope.isCurrent() ? result : [];
  }

  /** Project both mirrors using the same database lease and reset epoch. */
  mergeRecords(includeDeleted: boolean, userId: string = '', applySelection: boolean = true,
    id: string = ''): VncRecord[] {
    const scope: VncReadScope | null = this.captureScope(userId);
    if (scope === null) { return []; }
    const resetEpoch: number = this.io.readResetEpoch(scope.store, scope.ownerScopeId);
    const cloudRows: VncRecord[] = this.readTable(scope, resetEpoch, VNC_CLOUD_TABLE, true, applySelection, id);
    const localRows: VncRecord[] = this.readTable(scope, resetEpoch, VNC_LOCAL_TABLE, true, applySelection, id);
    if (!scope.isCurrent()) { return []; }
    const privateOwners: Set<string> = vncPrivateOwnerKeys(localRows);
    const merged: Map<string, VncRecord> = new Map<string, VncRecord>();
    for (let i = 0; i < cloudRows.length; i++) {
      if (vncRecordIsBoundToPrivateOwner(cloudRows[i], privateOwners)) { continue; }
      merged.set(vncRecordIdentity(cloudRows[i].userId, cloudRows[i].id), cloudRows[i]);
    }
    for (let i = 0; i < localRows.length; i++) {
      if (!scope.isCurrent()) { return []; }
      const local: VncRecord = localRows[i];
      const identity: string = vncRecordIdentity(local.userId, local.id);
      const cloud: VncRecord | undefined = merged.get(identity);
      if (cloud === undefined) {
        merged.set(identity, local);
        continue;
      }
      // A cloud row cannot replace the logical owner or record type of a local row.
      if (cloud.recordType !== local.recordType || cloud.ownerId !== local.ownerId ||
        cloud.ownerType !== local.ownerType || cloud.secretKind !== local.secretKind) {
        merged.set(identity, local);
        continue;
      }
      // The old scope retraction marker is separate from a user deletion.
      if (vncRecordIsScopeTombstone(cloud) && local.deletedAt <= 0) {
        merged.set(identity, local);
        continue;
      }
      const localOnlyScope: boolean = applySelection && !this.io.recordTypeSelected(local.recordType);
      if (localOnlyScope || vncRecordWins(local, cloud)) { merged.set(identity, local); }
    }
    const result: VncRecord[] = [];
    merged.forEach((record: VncRecord): void => {
      if (record.id !== '' && (includeDeleted || record.deletedAt <= 0)) { result.push(record); }
    });
    result.sort((left: VncRecord, right: VncRecord): number => right.updatedAt - left.updatedAt);
    return scope.isCurrent() ? result : [];
  }
}
