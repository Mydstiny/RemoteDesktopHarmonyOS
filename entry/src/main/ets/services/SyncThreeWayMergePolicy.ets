/**
 * SyncThreeWayMergePolicy — DAT-06 field-level three-way merge of a cloud table after a version conflict.
 *
 * The base is what this device and the cloud last agreed on (written after every successful push or pull):
 * one short digest per field, never the value itself, so it holds no copy of a secret. A field is dirty on a
 * side when its digest differs from the base. Fields changed on one side only are taken from that side; a
 * field both sides changed to different values is a conflict the user settles. Without a base the table keeps
 * its old behaviour (the caller blocks it as before). Everything is deterministic: ids and fields are visited
 * in sorted order and the result depends only on the three inputs.
 */

export const SYNC_MERGE_BASE_VERSION: number = 1;
/** A row-level conflict: one side deleted the row, the other changed it. */
export const SYNC_MERGE_ROW_FIELD: string = '*';

export type SyncFieldDigest = (value: string) => string;

/**
 * Change detection only (53-bit cyrb53 over UTF-16 code units, hex). The base never stores a value, and a
 * field's digest is compared only with the same field's digest; it is not a security boundary (secret fields
 * hold ciphertext, or the user's consented plaintext that the same database already stores).
 */
export function syncFieldDigest(value: string): string {
  let h1: number = 0xdeadbeef ^ value.length;
  let h2: number = 0x41c6ce57 ^ value.length;
  for (let i = 0; i < value.length; i++) {
    const ch: number = value.charCodeAt(i);
    h1 = Math.imul(h1 ^ ch, 2654435761);
    h2 = Math.imul(h2 ^ ch, 1597334677);
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
  return (4294967296 * (2097151 & h2) + (h1 >>> 0)).toString(16);
}

export interface SyncMergeConflict {
  recordId: string;
  field: string;
  /** The value on this device ('' with localPresent false when the row was deleted here). */
  local: string;
  remote: string;
  localPresent: boolean;
  remotePresent: boolean;
}

export interface SyncTableMerge {
  /** Rows to write (full rows), sorted by id; only rows whose merged value differs from the current table. */
  upserts: Array<Record<string, string>>;
  /** Ids to delete from the table. */
  deletes: string[];
  conflicts: SyncMergeConflict[];
  /** Fields taken from the cloud and kept from this device without a conflict. */
  takenRemote: number;
  keptLocal: number;
}

export type SyncConflictChoice = 'local' | 'remote';

/** The stored base: per record id, per field, a digest of the agreed value. */
export interface SyncMergeBase {
  version: number;
  rows: Record<string, Record<string, string>>;
}

function sortedKeys(record: Record<string, string>): string[] {
  return Object.keys(record).sort();
}

function unionSorted(a: string[], b: string[]): string[] {
  const all: Set<string> = new Set<string>();
  a.forEach((value: string): void => { all.add(value); });
  b.forEach((value: string): void => { all.add(value); });
  return Array.from(all).sort();
}

/** Separates a JSON column from its member: 'displayconfig' + SEP + 'theme'. Never part of a column name. */
const JSON_MEMBER_SEP: string = '\u0001';

function plainObject(text: string): Record<string, Object> | null {
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) { return null; }
    return parsed as Record<string, Object>;
  } catch (_error) {
    return null;
  }
}

/**
 * Object-valued JSON columns (displayconfig) merge member by member: two devices changing different display
 * settings of the same host do not conflict. A value that is not a JSON object stays one field.
 */
export function flattenSyncRow(row: Record<string, string>, jsonColumns: string[]): Record<string, string> {
  const out: Record<string, string> = {};
  const keys: string[] = Object.keys(row);
  for (let i = 0; i < keys.length; i++) {
    const key: string = keys[i];
    const object: Record<string, Object> | null = jsonColumns.indexOf(key) >= 0 ? plainObject(row[key]) : null;
    if (object === null) {
      out[key] = row[key];
      continue;
    }
    out[key + JSON_MEMBER_SEP] = '{}';
    const members: string[] = Object.keys(object);
    for (let m = 0; m < members.length; m++) {
      out[key + JSON_MEMBER_SEP + members[m]] = JSON.stringify(object[members[m]]);
    }
  }
  return out;
}

export function unflattenSyncRow(row: Record<string, string>, jsonColumns: string[]): Record<string, string> {
  const out: Record<string, string> = {};
  const objects: Map<string, Record<string, Object>> = new Map<string, Record<string, Object>>();
  const keys: string[] = sortedKeys(row);
  for (let i = 0; i < keys.length; i++) {
    const key: string = keys[i];
    const at: number = key.indexOf(JSON_MEMBER_SEP);
    if (at < 0) {
      out[key] = row[key];
      continue;
    }
    const column: string = key.substring(0, at);
    const member: string = key.substring(at + JSON_MEMBER_SEP.length);
    if (jsonColumns.indexOf(column) < 0) { continue; }
    if (!objects.has(column)) { objects.set(column, {}); }
    if (member !== '' && row[key] !== '') {
      (objects.get(column) as Record<string, Object>)[member] = JSON.parse(row[key]) as Object;
    }
  }
  objects.forEach((value: Record<string, Object>, column: string): void => {
    out[column] = JSON.stringify(value);
  });
  return out;
}

export function syncMergeBaseFromRows(rows: Array<Record<string, string>>, idColumn: string,
  ignored: string[], digest: SyncFieldDigest, jsonColumns: string[] = []): SyncMergeBase {
  const base: SyncMergeBase = { version: SYNC_MERGE_BASE_VERSION, rows: {} };
  for (let i = 0; i < rows.length; i++) {
    const id: string = rows[i][idColumn] || '';
    if (id === '') { continue; }
    const flat: Record<string, string> = flattenSyncRow(rows[i], jsonColumns);
    const fields: Record<string, string> = {};
    const keys: string[] = sortedKeys(flat);
    for (let k = 0; k < keys.length; k++) {
      if (ignored.indexOf(keys[k]) >= 0) { continue; }
      fields[keys[k]] = digest(flat[keys[k]]);
    }
    base.rows[id] = fields;
  }
  return base;
}

export function parseSyncMergeBase(text: string): SyncMergeBase | null {
  if (text === '') { return null; }
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) { return null; }
    const source: Record<string, Object> = parsed as Record<string, Object>;
    if (source['version'] !== SYNC_MERGE_BASE_VERSION) { return null; }
    const rows: Object = source['rows'];
    if (rows === null || rows === undefined || typeof rows !== 'object' || Array.isArray(rows)) { return null; }
    const out: Record<string, Record<string, string>> = {};
    const record: Record<string, Object> = rows as Record<string, Object>;
    const ids: string[] = Object.keys(record);
    for (let i = 0; i < ids.length; i++) {
      const fields: Object = record[ids[i]];
      if (fields === null || typeof fields !== 'object' || Array.isArray(fields)) { return null; }
      const values: Record<string, Object> = fields as Record<string, Object>;
      const clean: Record<string, string> = {};
      const names: string[] = Object.keys(values);
      for (let k = 0; k < names.length; k++) {
        if (typeof values[names[k]] !== 'string') { return null; }
        clean[names[k]] = values[names[k]] as string;
      }
      out[ids[i]] = clean;
    }
    return { version: SYNC_MERGE_BASE_VERSION, rows: out };
  } catch (_error) {
    return null;
  }
}

function indexRows(rows: Array<Record<string, string>>, idColumn: string,
  jsonColumns: string[]): Map<string, Record<string, string>> {
  const map: Map<string, Record<string, string>> = new Map<string, Record<string, string>>();
  for (let i = 0; i < rows.length; i++) {
    const id: string = rows[i][idColumn] || '';
    if (id !== '') { map.set(id, flattenSyncRow(rows[i], jsonColumns)); }
  }
  return map;
}

/** Newer bookkeeping value: numerically when both are numbers, otherwise by text. */
function newerValue(a: string | undefined, b: string | undefined): string {
  if (a === undefined) { return b as string; }
  if (b === undefined) { return a; }
  const na: number = Number(a);
  const nb: number = Number(b);
  if (a !== '' && b !== '' && Number.isFinite(na) && Number.isFinite(nb)) { return na >= nb ? a : b; }
  return a >= b ? a : b;
}

function sameRow(a: Record<string, string> | undefined, b: Record<string, string>): boolean {
  if (a === undefined) { return false; }
  const keys: string[] = unionSorted(Object.keys(a), Object.keys(b));
  return keys.every((key: string): boolean => (a[key] ?? '') === (b[key] ?? ''));
}

function rowChanged(row: Record<string, string>, base: Record<string, string>, ignored: string[],
  digest: SyncFieldDigest): boolean {
  const keys: string[] = unionSorted(Object.keys(row), Object.keys(base));
  for (let i = 0; i < keys.length; i++) {
    if (ignored.indexOf(keys[i]) >= 0) { continue; }
    if (digest(row[keys[i]] ?? '') !== (base[keys[i]] ?? digest(''))) { return true; }
  }
  return false;
}

/**
 * The merge of local (this device before the pull) and remote (the table after the pull) against base.
 * current is what the table holds now (normally remote), so only real changes are written. Ignored columns
 * (bookkeeping such as updatedat) follow the side whose content won, or the newer value on a tie.
 */
export function threeWayMergeTable(base: SyncMergeBase, local: Array<Record<string, string>>,
  remote: Array<Record<string, string>>, current: Array<Record<string, string>>, idColumn: string,
  ignored: string[], digest: SyncFieldDigest, jsonColumns: string[] = []): SyncTableMerge {
  const result: SyncTableMerge = { upserts: [], deletes: [], conflicts: [], takenRemote: 0, keptLocal: 0 };
  const localRows: Map<string, Record<string, string>> = indexRows(local, idColumn, jsonColumns);
  const remoteRows: Map<string, Record<string, string>> = indexRows(remote, idColumn, jsonColumns);
  const currentRows: Map<string, Record<string, string>> = indexRows(current, idColumn, jsonColumns);
  const ids: string[] = unionSorted(unionSorted(Array.from(localRows.keys()), Array.from(remoteRows.keys())),
    Object.keys(base.rows));
  const emptyDigest: string = digest('');
  for (let i = 0; i < ids.length; i++) {
    const id: string = ids[i];
    const b: Record<string, string> | undefined = base.rows[id];
    const l: Record<string, string> | undefined = localRows.get(id);
    const r: Record<string, string> | undefined = remoteRows.get(id);
    let merged: Record<string, string> | null = null;
    if (l === undefined && r === undefined) {
      merged = null;
    } else if (l === undefined || r === undefined) {
      const present: Record<string, string> = (l ?? r) as Record<string, string>;
      if (b === undefined) {
        // New on one side only.
        merged = present;
        if (l !== undefined) { result.keptLocal++; } else { result.takenRemote++; }
      } else if (!rowChanged(present, b, ignored, digest)) {
        // The other side deleted it and this one did not touch it.
        merged = null;
      } else {
        result.conflicts.push({
          recordId: id, field: SYNC_MERGE_ROW_FIELD, local: '', remote: '',
          localPresent: l !== undefined, remotePresent: r !== undefined
        });
        // Until settled the row is kept (nothing is deleted before the user chooses).
        merged = present;
      }
    } else {
      const lr: Record<string, string> = l as Record<string, string>;
      const rr: Record<string, string> = r as Record<string, string>;
      const row: Record<string, string> = {};
      let localWon: boolean = false;
      let remoteWon: boolean = false;
      const fields: string[] = unionSorted(Object.keys(lr), Object.keys(rr));
      for (let f = 0; f < fields.length; f++) {
        const field: string = fields[f];
        if (ignored.indexOf(field) >= 0) { continue; }
        const lv: string = lr[field] ?? '';
        const rv: string = rr[field] ?? '';
        const dl: string = digest(lv);
        const dr: string = digest(rv);
        const db: string | undefined = b === undefined ? undefined : (b[field] ?? emptyDigest);
        if (dl === dr) {
          row[field] = lr[field] !== undefined ? lv : rv;
        } else if (db !== undefined && dl === db) {
          row[field] = rv;
          remoteWon = true;
          result.takenRemote++;
        } else if (db !== undefined && dr === db) {
          row[field] = lv;
          localWon = true;
          result.keptLocal++;
        } else {
          result.conflicts.push({
            recordId: id, field: field, local: lv, remote: rv, localPresent: true, remotePresent: true
          });
          row[field] = lv;
          localWon = true;
        }
      }
      for (let g = 0; g < ignored.length; g++) {
        const field: string = ignored[g];
        const lv: string | undefined = lr[field];
        const rv: string | undefined = rr[field];
        if (lv === undefined && rv === undefined) { continue; }
        if (localWon && !remoteWon) {
          row[field] = lv ?? (rv as string);
        } else if (remoteWon && !localWon) {
          row[field] = rv ?? (lv as string);
        } else {
          row[field] = newerValue(lv, rv);
        }
      }
      merged = row;
    }
    const now: Record<string, string> | undefined = currentRows.get(id);
    if (merged === null) {
      if (now !== undefined) { result.deletes.push(id); }
    } else if (!sameRow(now, merged)) {
      result.upserts.push(unflattenSyncRow(merged, jsonColumns));
    }
  }
  return result;
}

/** The key a conflict is chosen by. */
export function syncConflictKey(conflict: SyncMergeConflict): string {
  return conflict.recordId + '\u0000' + conflict.field;
}

/**
 * Applies the user's choices to the row as it is now. Returns the row to write, or null when the row is to be
 * deleted (a row-level conflict settled for the side that deleted it).
 */
export function applySyncConflictChoice(row: Record<string, string> | null, conflict: SyncMergeConflict,
  choice: SyncConflictChoice, jsonColumns: string[] = []): Record<string, string> | null {
  if (conflict.field === SYNC_MERGE_ROW_FIELD) {
    const keepPresent: boolean = choice === 'local' ? conflict.localPresent : conflict.remotePresent;
    return keepPresent ? row : null;
  }
  if (row === null) { return null; }
  const flat: Record<string, string> = flattenSyncRow(row, jsonColumns);
  flat[conflict.field] = choice === 'local' ? conflict.local : conflict.remote;
  return unflattenSyncRow(flat, jsonColumns);
}

/** The column a conflict field belongs to ('displayconfig' for a display setting), and the member ('' if none). */
export function syncConflictColumn(field: string): string[] {
  const at: number = field.indexOf(JSON_MEMBER_SEP);
  return at < 0 ? [field, ''] : [field.substring(0, at), field.substring(at + JSON_MEMBER_SEP.length)];
}

export function serializeSyncConflicts(conflicts: SyncMergeConflict[]): string {
  return JSON.stringify(conflicts.map((c: SyncMergeConflict): SyncMergeConflict => {
    return {
      recordId: c.recordId, field: c.field, local: c.local, remote: c.remote,
      localPresent: c.localPresent, remotePresent: c.remotePresent
    };
  }));
}

export function parseSyncConflicts(text: string): SyncMergeConflict[] {
  if (text === '') { return []; }
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (!Array.isArray(parsed)) { return []; }
    const items: Object[] = parsed as Object[];
    const out: SyncMergeConflict[] = [];
    for (let i = 0; i < items.length; i++) {
      const c: Record<string, Object> = items[i] as Record<string, Object>;
      if (c === null || typeof c['recordId'] !== 'string' || typeof c['field'] !== 'string' ||
        typeof c['local'] !== 'string' || typeof c['remote'] !== 'string' ||
        typeof c['localPresent'] !== 'boolean' || typeof c['remotePresent'] !== 'boolean') {
        return [];
      }
      out.push({
        recordId: c['recordId'] as string, field: c['field'] as string, local: c['local'] as string,
        remote: c['remote'] as string, localPresent: c['localPresent'] as boolean,
        remotePresent: c['remotePresent'] as boolean
      });
    }
    return out;
  } catch (_error) {
    return [];
  }
}
