import { relationalStore } from '@kit.ArkData';
import { localBackupSha256, localBackupBytesSha256 } from './LocalBackupPolicy';

export interface CanonicalHandoffProof {
  rowCount: number;
  columns: string[];
  counts: Map<string, number>;
  subsetKey: string;
  expectedKeys: Set<string>;
}

/** Typed source rows and order-independent read-back checks shared by archive and restore. */
export class CanonicalHandoffSnapshot {
  readStoreTableRowSnapshot(
    rdb: relationalStore.RdbStore,
    table: string,
    visit?: (row: relationalStore.ValuesBucket) => void,
    includeCloudDeleted: boolean = false,
    verifySourceCount: boolean = false
  ): Array<relationalStore.ValuesBucket> {
    const schemaColumns: string[] = this.readHandoffSchemaColumns(rdb, table);
    const physicalDeletedFlag: boolean = schemaColumns.indexOf(relationalStore.Field.DELETED_FLAG_FIELD) >= 0;
    const columns: string[] = schemaColumns.filter((name: string): boolean => !name.startsWith('#_'));
    const rows: Array<relationalStore.ValuesBucket> = [];
    if (columns.length === 0) { throw new Error('handoff schema unreadable'); }
    let expectedLiveRows: number = -1;
    if (verifySourceCount) {
      const identifier: string = '"' + table.split('"').join('""') + '"';
      // Distributed tombstones exposed only in a predicate cursor are
      // absent from the base table. An actual flag column must be filtered.
      const filter: string = physicalDeletedFlag ? ' WHERE COALESCE("' +
        relationalStore.Field.DELETED_FLAG_FIELD + '", 0) = 0' : '';
      expectedLiveRows = this.readHandoffCount(rdb, 'SELECT COUNT(*) FROM ' + identifier + filter);
    }
    let rs: relationalStore.ResultSet | null = null;
    try {
      rs = rdb.querySync(new relationalStore.RdbPredicates(table));
      const deletedFlagIndex: number =
        rs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const colIndexes: number[] = [];
      for (let c = 0; c < columns.length; c++) {
        colIndexes.push(rs.getColumnIndex(columns[c]));
      }
      const count: number = rs.rowCount;
      if (includeCloudDeleted && (!Number.isInteger(count) || count < 0)) {
        throw new Error('row selection unavailable');
      }
      let visited: number = 0;
      let liveRows: number = 0;
      while (rs.goToNextRow()) {
        visited++;
        const deletedFlag: number = deletedFlagIndex < 0 || rs.isColumnNull(deletedFlagIndex)
          ? 0 : rs.getLong(deletedFlagIndex);
        // Canonical handoff skips protocol tombstones. A rollback witness can
        // include their exact IDs and values without being able to reinsert them.
        if (deletedFlag === 0) { liveRows++; }
        else if (!includeCloudDeleted) { continue; }
        const bucket: relationalStore.ValuesBucket = {};
        if (includeCloudDeleted) { bucket[relationalStore.Field.DELETED_FLAG_FIELD] = deletedFlag; }
        for (let c = 0; c < columns.length; c++) {
          const idx: number = colIndexes[c];
          if (idx < 0) { throw new Error('handoff column unavailable'); }
          const value = rs.getValue(idx);
          if (typeof value === 'number' && (!Number.isFinite(value) ||
            (Number.isInteger(value) && !Number.isSafeInteger(value)))) {
            throw new Error('handoff numeric precision unsupported');
          }
          if (value !== null && typeof value !== 'number' && typeof value !== 'string' &&
            !(value instanceof Uint8Array)) {
            throw new Error('handoff value type unsupported');
          }
          bucket[columns[c]] = value;
        }
        if (visit !== undefined) { visit(bucket); }
        else { rows.push(bucket); }
      }
      if (includeCloudDeleted && visited !== count) { throw new Error('row selection incomplete'); }
      if (verifySourceCount && liveRows !== expectedLiveRows) { throw new Error('handoff source rows incomplete'); }
    } finally {
      if (rs !== null) { try { rs.close(); } catch (_ignored) {} }
    }
    return rows;
  }

  readHandoffCount(rdb: relationalStore.RdbStore, sql: string,
    bindings: Array<relationalStore.ValueType> = []): number {
    const count: relationalStore.ResultSet = rdb.querySqlSync(sql, bindings);
    try {
      if (!count.goToFirstRow() || count.isColumnNull(0)) { throw new Error('handoff independent count missing'); }
      const value: number = count.getLong(0);
      if (!Number.isSafeInteger(value) || value < 0) { throw new Error('handoff independent count unavailable'); }
      return value;
    } finally { count.close(); }
  }

  readHandoffSchemaColumns(rdb: relationalStore.RdbStore, table: string): string[] {
    const expected: number = this.readHandoffCount(rdb, 'SELECT COUNT(*) FROM pragma_table_info(?)', [table]);
    const identifier: string = '"' + table.split('"').join('""') + '"';
    const info: relationalStore.ResultSet = rdb.querySqlSync('PRAGMA table_info(' + identifier + ')');
    const columns: string[] = [];
    const unique: Set<string> = new Set<string>();
    try {
      const index: number = info.getColumnIndex('name');
      if (index < 0) { throw new Error('handoff schema column name unavailable'); }
      while (info.goToNextRow()) {
        const name: string = info.getString(index);
        if (name === '' || unique.has(name.toLowerCase())) { throw new Error('handoff schema column invalid'); }
        columns.push(name);
        unique.add(name.toLowerCase());
      }
      if (expected === 0 || columns.length !== expected) { throw new Error('handoff schema columns incomplete'); }
      return columns;
    } finally { info.close(); }
  }

  private handoffRowDigest(row: relationalStore.ValuesBucket, columns: string[]): string {
    const fields: string[] = [];
    for (const column of columns) {
      const value = row[column];
      if (value === undefined) { throw new Error('handoff verification missing column'); }
      if (value instanceof Uint8Array) {
        fields.push(JSON.stringify([column, 'blob', localBackupBytesSha256(value)]));
      } else {
        fields.push(JSON.stringify([column, typeof value, JSON.stringify(value)]));
      }
    }
    return localBackupSha256(JSON.stringify(fields));
  }

  createHandoffProof(subsetKey: string = ''): CanonicalHandoffProof {
    return { rowCount: 0, columns: [], counts: new Map<string, number>(), subsetKey, expectedKeys: new Set<string>() };
  }

  addHandoffProofRow(proof: CanonicalHandoffProof, row: relationalStore.ValuesBucket): void {
    if (proof.rowCount === 0) { proof.columns = Object.keys(row).sort(); }
    if (proof.subsetKey !== '') { proof.expectedKeys.add(row[proof.subsetKey] as string); }
    const digest: string = this.handoffRowDigest(row, proof.columns);
    proof.counts.set(digest, (proof.counts.get(digest) ?? 0) + 1);
    proof.rowCount++;
  }

  verifyHandoffProof(rdb: relationalStore.RdbStore, table: string, proof: CanonicalHandoffProof,
    copiedMetadata?: (row: relationalStore.ValuesBucket) => boolean): void {
    if (proof.rowCount === 0 && copiedMetadata === undefined) { return; }
    this.readStoreTableRowSnapshot(rdb, table, (row: relationalStore.ValuesBucket): void => {
      if (copiedMetadata !== undefined && !copiedMetadata(row)) { return; }
      if (proof.subsetKey !== '' && !proof.expectedKeys.has(row[proof.subsetKey] as string)) {
        if (copiedMetadata !== undefined) { throw new Error('handoff archive extra metadata'); }
        return;
      }
      const digest: string = this.handoffRowDigest(row, proof.columns);
      const remaining: number = proof.counts.get(digest) ?? 0;
      if (remaining === 0) { throw new Error('handoff row content mismatch'); }
      if (remaining === 1) { proof.counts.delete(digest); }
      else { proof.counts.set(digest, remaining - 1); }
    }, false, copiedMetadata !== undefined);
    if (proof.counts.size !== 0) { throw new Error('handoff row missing'); }
  }

  verifyHandoffRows(rdb: relationalStore.RdbStore, table: string,
    expected: Array<relationalStore.ValuesBucket>, subsetKey?: string): void {
    const proof: CanonicalHandoffProof = this.createHandoffProof(subsetKey ?? '');
    for (const row of expected) { this.addHandoffProofRow(proof, row); }
    this.verifyHandoffProof(rdb, table, proof);
  }
}
