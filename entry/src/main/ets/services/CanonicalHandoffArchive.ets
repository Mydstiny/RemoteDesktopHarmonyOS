import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MOONLIGHT_CLOUD_TABLE, MOONLIGHT_LOCAL_TABLE } from '../model/MoonlightRecord';
import {
  ACCOUNT_CLOUD_STORE_IDENTITY,
  canonicalHandoffArchiveStoreIdentity,
  cryptoParamCloudRecordId,
  DEVICE_LOCAL_OWNER_SCOPE_ID,
  deviceLocalScopeToken,
  legacyScopedCryptoParamRecordId,
  ownerScopeIdForUnionId
} from './AccountScopePolicy';
import { CanonicalHandoffProof, CanonicalHandoffSnapshot } from './CanonicalHandoffSnapshot';
import { rdbInsertSucceeded } from './CloudStoreMutationPolicy';
import { CLOUD_DOWNLOAD_TRANSACTION_KEY, VNC_SELECTION_REENABLE_TRANSACTION_KEY } from './CloudStoreVncLifecycleWiring';
import { MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY } from './MoonlightCloudDeletionPolicy';
import { VNC_CLOUD_TABLE, VNC_LOCAL_TABLE } from './VncRecordPolicy';
import { RUSTDESK_TERMINAL_PEERS_TABLE } from './rustdeskterminal/RustDeskTerminalPinPolicy';
import { RUSTDESK_TUNNEL_HOSTS_TABLE, RUSTDESK_TUNNEL_SECRETS_TABLE } from './rustdesktunnel/RustDeskTunnelHostPolicy';

const LOCAL_METADATA_TABLE: string = 'localmetadata';
export const STORE_OWNER_SCOPE_KEY: string = 'store_owner_scope_id';
export const STORE_IDENTITY_KEY: string = 'store_identity';
export const STORE_PLATFORM_IDENTITY_KEY: string =
  'store_platform_cloud_identity_fingerprint';

/** P1-17 / D1: Marks a hashed owner store populated by canonical cloud store auto-handoff. */
const CANONICAL_HANDOFF_ARCHIVE_KEY: string = 'canonical_handoff_archive_v1';
/** D1 P0-1: Marks a freshly recreated canonical DB whose returning-account archive restore has not yet finished. */
export const CANONICAL_RESTORE_PENDING_KEY: string = 'canonical_restore_pending_v1';
const CANONICAL_VERIFY_GEN_KEY: string = 'canonical_verify_pending_gen_v1';
/** D1 P1-3: Generation id stamped on an archive and recorded in canonical DB inside the restore transaction. */
const CANONICAL_ARCHIVE_GEN_KEY: string = 'canonical_handoff_archive_gen_v1';
const CANONICAL_HANDOFF_DIGEST_ROW_LIMIT: number = 16384;
const CANONICAL_RESTORED_ARCHIVE_GEN_KEY: string = 'canonical_restored_archive_gen_v1';

/**
 * Copy and verify an old owner's canonical database before switching to a
 * fresh handle, and restore a proved archive when its owner returns.
 */
export class CanonicalHandoffArchive {
  private readonly storeTableExists: (rdb: relationalStore.RdbStore, table: string) => boolean;
  private readonly legacyVncCloudTable: string;

  constructor(storeTableExists: (rdb: relationalStore.RdbStore, table: string) => boolean,
    legacyVncCloudTable: string) {
    this.storeTableExists = storeTableExists;
    this.legacyVncCloudTable = legacyVncCloudTable;
  }

  private readonly handoffRows: CanonicalHandoffSnapshot = new CanonicalHandoffSnapshot();

  private isCanonicalHandoffUserTable(name: string): boolean {
    if (name.length === 0) { return false; }
    const lower: string = name.toLowerCase();
    return !lower.startsWith('sqlite_') &&
      !lower.startsWith('rdb_') &&
      !lower.startsWith('naturalbase_') &&
      !lower.startsWith('cloud_') &&
      !lower.startsWith('distributed_');
  }

  private readStoreUserTablesAndDdls(
    rdb: relationalStore.RdbStore
  ): Array<Record<string, string>> {
    const fromTables: string = " FROM sqlite_master WHERE type='table'";
    const expected: number = this.handoffRows.readHandoffCount(rdb, 'SELECT COUNT(*)' + fromTables);
    const result: Array<Record<string, string>> = [];
    const seen: Set<string> = new Set<string>();
    const rows: relationalStore.ResultSet = rdb.querySqlSync('SELECT name, sql' + fromTables);
    try {
      const nameIdx: number = rows.getColumnIndex('name');
      const sqlIdx: number = rows.getColumnIndex('sql');
      if (nameIdx < 0 || sqlIdx < 0) { throw new Error('handoff schema catalog unavailable'); }
      while (rows.goToNextRow()) {
        const name: string = rows.getString(nameIdx);
        const normalized: string = name.toLowerCase();
        if (name === '' || seen.has(normalized)) { throw new Error('handoff schema table invalid'); }
        seen.add(normalized);
        if (!this.isCanonicalHandoffUserTable(name)) { continue; }
        const sql: string = !rows.isColumnNull(sqlIdx) ? rows.getString(sqlIdx) : '';
        if (sql.trim() === '') { throw new Error('handoff schema table DDL missing'); }
        const definition: Record<string, string> = {};
        definition['name'] = name;
        definition['sql'] = sql;
        result.push(definition);
      }
      if (seen.size !== expected) { throw new Error('handoff schema tables incomplete'); }
      return result;
    } finally { rows.close(); }
  }

  private handoffMetadataCopied(key: string, restoring: boolean): boolean {
    return key !== STORE_OWNER_SCOPE_KEY && key !== STORE_IDENTITY_KEY &&
      (!restoring || key !== STORE_PLATFORM_IDENTITY_KEY) &&
      key !== CANONICAL_HANDOFF_ARCHIVE_KEY && key !== CANONICAL_RESTORE_PENDING_KEY &&
      key !== CANONICAL_ARCHIVE_GEN_KEY && key !== CANONICAL_RESTORED_ARCHIVE_GEN_KEY &&
      key !== CANONICAL_VERIFY_GEN_KEY &&
      key !== CLOUD_DOWNLOAD_TRANSACTION_KEY && key !== VNC_SELECTION_REENABLE_TRANSACTION_KEY &&
      key !== MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY;
  }

  private countStoreTableRows(rdb: relationalStore.RdbStore, table: string): number {
    const identifier: string = '"' + table.split('"').join('""') + '"';
    return this.handoffRows.readHandoffCount(rdb, 'SELECT COUNT(*) FROM ' + identifier);
  }

  readStoreMetadataValue(rdb: relationalStore.RdbStore, key: string): string {
    if (!this.storeTableExists(rdb, LOCAL_METADATA_TABLE)) { return ''; }
    let rs: relationalStore.ResultSet | null = null;
    try {
      const pred = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
      pred.equalTo('key', key);
      rs = rdb.querySync(pred);
      if (rs.goToFirstRow()) {
        const idx: number = rs.getColumnIndex('value');
        if (idx < 0 || rs.isColumnNull(idx)) { throw new Error('unreadable store metadata'); }
        return rs.getString(idx);
      }
      return '';
    } finally {
      if (rs !== null) { try { rs.close(); } catch (_ignored) {} }
    }
  }

  private idempotentCreateTableSql(rawSql: string): string {
    const trimmed: string = rawSql.trim();
    if (/^CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+/i.test(trimmed)) {
      return trimmed;
    }
    return trimmed.replace(/^CREATE\s+TABLE\s+/i, 'CREATE TABLE IF NOT EXISTS ');
  }

  /**
   * D1 P0-2 / P0-A: Inspect an unstamped (`store_owner_scope_id === ''`) canonical `remotedesktop.db`
   * from 1.0.7/1.0.8 BEFORE running DDL, identity stamping, or setDistributedTables.
   */
  inspectUnstampedCanonicalStoreOwner(
    context: common.Context,
    rdb: relationalStore.RdbStore,
    expectedOwner: string,
    verifiedUnionId: string
  ): string {
    const targetUnion: string = verifiedUnionId.trim();
    const foreignOwners: Set<string> = new Set<string>();
    let hasLocalRows: boolean = false;
    let hasTargetRows: boolean = false;
    let hasBlankOwnerRows: boolean = false;
    let hasForeignCryptoParams: boolean = false;
    let hasUnscopedCryptoParams: boolean = false;
    const ownerTables: string[] = [
      'remotehosts', 'sshkeys', 'totpentries', 'rustdeskrelays', 'usersettings',
      VNC_CLOUD_TABLE, this.legacyVncCloudTable, 'rdpcredentials', MOONLIGHT_CLOUD_TABLE
    ];
    for (let i = 0; i < ownerTables.length; i++) {
      const table: string = ownerTables[i];
      if (!this.storeTableExists(rdb, table)) { continue; }
      let rs: relationalStore.ResultSet | null = null;
      try {
        rs = rdb.querySync(new relationalStore.RdbPredicates(table));
        const userIdIdx: number = rs.getColumnIndex('userid');
        const deletedIdx: number = rs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rs.goToNextRow()) {
          if (deletedIdx >= 0 && rs.getLong(deletedIdx) === 1) { continue; }
          if (userIdIdx < 0) {
            // 1.0.7/1.0.8 rdpcredentials lacked a userid column; any live row has unverified ownership.
            hasBlankOwnerRows = true;
            continue;
          }
          const rawOwner: string = rs.isColumnNull(userIdIdx) ? '' : rs.getString(userIdIdx).trim();
          if (rawOwner === '') {
            hasBlankOwnerRows = true;
            continue;
          }
          if (rawOwner === 'local' || rawOwner === DEVICE_LOCAL_OWNER_SCOPE_ID) {
            hasLocalRows = true;
          } else if (rawOwner === expectedOwner || (targetUnion !== '' && rawOwner === targetUnion)) {
            hasTargetRows = true;
          } else {
            foreignOwners.add(rawOwner);
          }
        }
      } catch (_err) {
        return 'conflict';
      } finally {
        if (rs !== null) { try { rs.close(); } catch (_ignored) {} }
      }
    }
    if (this.storeTableExists(rdb, 'cryptoparams')) {
      let cryptoRs: relationalStore.ResultSet | null = null;
      try {
        cryptoRs = rdb.querySync(new relationalStore.RdbPredicates('cryptoparams'));
        const idIdx: number = cryptoRs.getColumnIndex('id');
        const keyIdx: number = cryptoRs.getColumnIndex('key');
        const deletedIdx: number = cryptoRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (cryptoRs.goToNextRow()) {
          if (deletedIdx >= 0 && cryptoRs.getLong(deletedIdx) === 1) { continue; }
          const rowId: string = idIdx >= 0 && !cryptoRs.isColumnNull(idIdx) ? cryptoRs.getString(idIdx).trim() : '';
          const rowKey: string = keyIdx >= 0 && !cryptoRs.isColumnNull(keyIdx) ? cryptoRs.getString(keyIdx).trim() : '';
          if (rowId === '' || rowKey === '') { continue; }
          const expectedId: string = cryptoParamCloudRecordId(expectedOwner, rowKey);
          const legacyScopedId: string = legacyScopedCryptoParamRecordId(expectedOwner, rowKey);
          const isV2HexId: boolean = /^[0-9a-f]{32}$/.test(rowId);
          if ((rowId.indexOf('crypto-param|') === 0 && rowId !== legacyScopedId) ||
            (isV2HexId && rowId !== expectedId)) {
            hasForeignCryptoParams = true;
          } else if (rowId.indexOf('crypto-param|') !== 0 && !isV2HexId) {
            hasUnscopedCryptoParams = true;
          }
        }
      } catch (_err) {
        return 'conflict';
      } finally {
        if (cryptoRs !== null) { try { cryptoRs.close(); } catch (_ignored) {} }
      }
    }
    if (foreignOwners.size === 0 && !hasLocalRows && !hasForeignCryptoParams &&
      (!hasBlankOwnerRows && !hasUnscopedCryptoParams || hasTargetRows)) {
      return 'clean';
    }
    if (foreignOwners.size === 1 && !hasTargetRows && !hasLocalRows && !hasForeignCryptoParams) {
      const singleForeign: string = Array.from(foreignOwners)[0];
      const derivedOwner: string = singleForeign.indexOf('owner-') === 0
        ? singleForeign : ownerScopeIdForUnionId(singleForeign);
      return derivedOwner !== '' && derivedOwner !== expectedOwner
        ? 'handoff:' + derivedOwner : 'conflict';
    }
    if (foreignOwners.size === 0 && !hasTargetRows && !hasForeignCryptoParams) {
      if (hasLocalRows) {
        return 'handoff:' + DEVICE_LOCAL_OWNER_SCOPE_ID;
      }
      // Unstamped 1.0.7/1.0.8 DB with only blank-userid rows, legacy rdpcredentials, or unscoped
      // cryptoparams (zero rows proving expectedOwner ownership): hand off to device-local if
      // offline mode was already used on this device, otherwise fail closed ('conflict').
      const localDbPath: string = context.databaseDir + '/rdb/' +
        deviceLocalScopeToken(0).storeIdentity;
      let localDbExists: boolean = false;
      try { localDbExists = fileIo.accessSync(localDbPath); } catch (_e) { localDbExists = false; }
      return localDbExists ? ('handoff:' + DEVICE_LOCAL_OWNER_SCOPE_ID) : 'conflict';
    }
    return 'conflict';
  }

  /**
   * D1 P0-1 / P1-3: True if the given RDB store holds any non-deleted user row across
   * cloud tables, local overlays, or device-local extension/protocol tables.
   */
  private hasAnyCanonicalUserRowsInStore(rdb: relationalStore.RdbStore): boolean {
    const tables: string[] = [
      'usersettings', 'remotehosts', 'rdpcredentials', 'rustdeskrelays',
      'sshkeys', 'totpentries', VNC_CLOUD_TABLE, VNC_LOCAL_TABLE,
      MOONLIGHT_CLOUD_TABLE, MOONLIGHT_LOCAL_TABLE,
      RUSTDESK_TUNNEL_HOSTS_TABLE, RUSTDESK_TUNNEL_SECRETS_TABLE,
      RUSTDESK_TERMINAL_PEERS_TABLE, 'localextensions'
    ];
    for (let i = 0; i < tables.length; i++) {
      const table: string = tables[i];
      if (!this.storeTableExists(rdb, table)) { continue; }
      let rs: relationalStore.ResultSet | null = null;
      try {
        rs = rdb.querySync(new relationalStore.RdbPredicates(table));
        const deletedIdx: number = rs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rs.goToNextRow()) {
          if (deletedIdx >= 0 && rs.getLong(deletedIdx) === 1) { continue; }
          return true;
        }
      } catch (_err) {
        return true;
      } finally {
        if (rs !== null) { try { rs.close(); } catch (_ignored) {} }
      }
    }
    return false;
  }

  /**
   * P1-17 / P0-1 / P1-4 / D1: Atomically copy and verify previous owner A's live data
   * from canonical `remotedesktop.db` into a dedicated `remotedesktop_handoff_<owner>.db`
   * archive (distinct from 1.0.9/1.0.10 `accountStoreIdentity()`), then recreate a clean
   * `remotedesktop.db` stamped for incoming owner B so zero Account A distributed delete
   * tombstones or triggers remain. Three-phase Copy-Verify-Switch-Retain: zero querySync
   * inside beginTransaction().
   */
  async handoffCanonicalStoreFromPreviousOwner(
    context: common.Context,
    canonicalStore: relationalStore.RdbStore,
    previousOwner: string,
    nextOwner: string
  ): Promise<relationalStore.RdbStore | null> {
    const archiveIdentity: string = canonicalHandoffArchiveStoreIdentity(previousOwner);
    if (archiveIdentity.length === 0 || archiveIdentity === ACCOUNT_CLOUD_STORE_IDENTITY) {
      return null;
    }
    let archiveStore: relationalStore.RdbStore | null = null;
    let freshCanonicalStore: relationalStore.RdbStore | null = null;
    let archiveTxOpen: boolean = false;
    let archiveCreated: boolean = false;
    let archiveCopied: boolean = false;
    let freshCanonicalTxOpen: boolean = false;
    try {
      // D1 P0-1: Never overwrite an intact unrestored archive with an empty/unrestored shell!
      const verificationPending: boolean = this.readStoreMetadataValue(canonicalStore, CANONICAL_VERIFY_GEN_KEY) !== '';
      const canonicalRestorePending: boolean = verificationPending ||
        this.readStoreMetadataValue(canonicalStore, CANONICAL_RESTORE_PENDING_KEY) === '1';
      const archivePath: string = context.databaseDir + '/rdb/' + archiveIdentity;
      let existingArchive: boolean = false;
      try { existingArchive = fileIo.accessSync(archivePath); } catch (err) {
        if ((err as BusinessError).code !== 13900002) { return null; }
      }
      if (verificationPending && !existingArchive) { return null; }
      let preserveExistingUnrestoredArchive: boolean = false;
      if (existingArchive &&
        (canonicalRestorePending || !this.hasAnyCanonicalUserRowsInStore(canonicalStore))) {
        let probeArchive: relationalStore.RdbStore | null = null;
        try {
          probeArchive = await relationalStore.getRdbStore(context, {
            name: archiveIdentity,
            securityLevel: relationalStore.SecurityLevel.S1,
            isReadOnly: true
          });
          const probeOwner: string =
            this.readStoreMetadataValue(probeArchive, STORE_OWNER_SCOPE_KEY);
          const probeFlag: string =
            this.readStoreMetadataValue(probeArchive, CANONICAL_HANDOFF_ARCHIVE_KEY);
          if (probeOwner !== previousOwner ||
            (probeFlag !== '1' && (verificationPending || probeFlag !== 'restored'))) { return null; }
          if (probeOwner === previousOwner && probeFlag === '1') {
            preserveExistingUnrestoredArchive = true;
          }
        } catch (_probeErr) {
          // D1 P1-A: Fail closed whenever canonical is unrestored OR empty so a transient
          // archive probe failure can never fall through to delete/overwrite an intact archive.
          return null;
        } finally {
          if (probeArchive !== null) {
            await probeArchive.close();
          }
        }
      }

      const now: number = Date.now();
      const tableDefs: Array<Record<string, string>> = preserveExistingUnrestoredArchive ? [] :
        this.readStoreUserTablesAndDdls(canonicalStore);
      if (!preserveExistingUnrestoredArchive && tableDefs.length === 0) { return null; }
      if (existingArchive && !preserveExistingUnrestoredArchive && !canonicalRestorePending) {
        let staged: relationalStore.RdbStore | null = null;
        try {
          staged = await relationalStore.getRdbStore(context, {
            name: archiveIdentity, securityLevel: relationalStore.SecurityLevel.S1, autoCleanDirtyData: false
          });
          const stagedOwner: string = this.readStoreMetadataValue(staged, STORE_OWNER_SCOPE_KEY);
          const stagedFlag: string = this.readStoreMetadataValue(staged, CANONICAL_HANDOFF_ARCHIVE_KEY);
          if (stagedOwner !== previousOwner && (stagedOwner !== '' || stagedFlag !== '')) { return null; }
          if (stagedFlag === '1') {
            const archiveGen: string = this.readStoreMetadataValue(staged, CANONICAL_ARCHIVE_GEN_KEY);
            const restoredGen: string =
              this.readStoreMetadataValue(canonicalStore, CANONICAL_RESTORED_ARCHIVE_GEN_KEY);
            if (restoredGen !== (archiveGen !== '' ? archiveGen : 'legacy-unversioned')) {
              // A completed but unconsumed archive cannot be replaced just
              // because canonical has some rows. Prove that both copies agree.
              this.verifyCanonicalHandoffArchive(canonicalStore, staged, tableDefs);
              preserveExistingUnrestoredArchive = true;
            }
          } else if (stagedFlag === 'verifying') {
            // A process can exit after copy commit but before readback. Reuse
            // these pages only after re-proving every table against the intact source.
            this.verifyCanonicalHandoffArchive(canonicalStore, staged, tableDefs);
            if (!rdbInsertSucceeded(staged.insertSync(LOCAL_METADATA_TABLE, {
              key: CANONICAL_HANDOFF_ARCHIVE_KEY, value: '1', updatedat: now
            }, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
              this.readStoreMetadataValue(staged, CANONICAL_HANDOFF_ARCHIVE_KEY) !== '1') {
              throw new Error('handoff verified archive marker failed');
            }
            preserveExistingUnrestoredArchive = true;
          } else if (stagedFlag === '') {
            // No receipt can vouch for an unmarked archive. Every user table,
            // including metadata and old schema tables, must be proved empty.
            const archiveTables: Array<Record<string, string>> = this.readStoreUserTablesAndDdls(staged);
            for (const definition of archiveTables) {
              if (this.countStoreTableRows(staged, definition['name']) !== 0) { return null; }
            }
          } else if (stagedFlag !== 'restored') {
            return null;
          }
        } catch (_error) {
          // A failed read or verification cannot establish that the archive
          // is stale. Keep both physical stores and use the scoped fallback.
          hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_ARCHIVE_STAGED_VALIDATION_FAILED');
          return null;
        } finally {
          if (staged !== null) { await staged.close(); }
        }
      }
      if (!preserveExistingUnrestoredArchive) {
        if (existingArchive) {
          // Preflight all source cursors before replacing a previous archive.
          // For a new archive, the same check runs inside its copy transaction.
          for (const definition of tableDefs) {
            this.handoffRows.readStoreTableRowSnapshot(canonicalStore, definition['name'],
              (_row: relationalStore.ValuesBucket): void => {}, false, true);
          }
        }

        // Phase 2: Replace any stale prior handoff archive file so archive DDL matches
        // canonicalStore's current schema verbatim (canonicalStore is untouched until Phase 4).
        if (existingArchive) {
          await relationalStore.deleteRdbStore(context, archiveIdentity);
        }
        archiveStore = await relationalStore.getRdbStore(context, {
          name: archiveIdentity,
          securityLevel: relationalStore.SecurityLevel.S1,
          autoCleanDirtyData: false
        });
        archiveCreated = true;
        for (let i = 0; i < tableDefs.length; i++) {
          await archiveStore.executeSql(this.idempotentCreateTableSql(tableDefs[i]['sql']));
        }
        if (archiveStore.version < canonicalStore.version) {
          archiveStore.version = canonicalStore.version;
        }
        const proofs: Map<string, CanonicalHandoffProof> = new Map<string, CanonicalHandoffProof>();
        let remainingProofRows: number = CANONICAL_HANDOFF_DIGEST_ROW_LIMIT;
        archiveStore.beginTransaction();
        archiveTxOpen = true;
        for (const definition of tableDefs) {
          const table: string = definition['name'];
          const proof: CanonicalHandoffProof | null =
            this.copyCanonicalHandoffTable(canonicalStore, archiveStore, table, false, remainingProofRows);
          if (proof !== null) {
            proofs.set(table, proof);
            remainingProofRows -= proof.rowCount;
          }
        }
        const archiveMetaEntries: Array<Array<string>> = [
          [STORE_OWNER_SCOPE_KEY, previousOwner],
          [STORE_IDENTITY_KEY, archiveIdentity],
          [CANONICAL_HANDOFF_ARCHIVE_KEY, 'verifying'],
          [CANONICAL_ARCHIVE_GEN_KEY, now.toString()]
        ];
        for (let m = 0; m < archiveMetaEntries.length; m++) {
          const metaRow: relationalStore.ValuesBucket = {
            key: archiveMetaEntries[m][0],
            value: archiveMetaEntries[m][1],
            updatedat: now
          };
          if (!rdbInsertSucceeded(archiveStore.insertSync(
            LOCAL_METADATA_TABLE, metaRow,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
            throw new Error('handoff archive metadata write failed');
          }
        }
        archiveStore.commit();
        archiveTxOpen = false;
        archiveCopied = true;

        await archiveStore.close();
        archiveStore = null;
        archiveStore = await relationalStore.getRdbStore(context, {
          name: archiveIdentity,
          securityLevel: relationalStore.SecurityLevel.S1,
          autoCleanDirtyData: false
        });
        // Phase 3: Verify archive ownership and exact row counts outside tx before touching canonical.
        if (this.readStoreMetadataValue(archiveStore, STORE_OWNER_SCOPE_KEY) !== previousOwner ||
            this.readStoreMetadataValue(archiveStore, CANONICAL_HANDOFF_ARCHIVE_KEY) !== 'verifying') {
          throw new Error('handoff archive metadata verification failed');
        }
        this.verifyCanonicalHandoffArchive(canonicalStore, archiveStore, tableDefs, proofs);
        if (!rdbInsertSucceeded(archiveStore.insertSync(LOCAL_METADATA_TABLE, {
          key: CANONICAL_HANDOFF_ARCHIVE_KEY, value: '1', updatedat: now
        }, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('handoff verified archive marker failed');
        }
        await archiveStore.close();
        archiveStore = null;
      }

      // Phase 4: Archive is proven intact on disk; recreate canonical remotedesktop.db cleanly
      // so zero Account A distributed delete triggers or naturalbase_rdb_aux_* tombstones survive.
      await canonicalStore.close();
      await relationalStore.deleteRdbStore(context, ACCOUNT_CLOUD_STORE_IDENTITY);
      freshCanonicalStore = await relationalStore.getRdbStore(context, {
        name: ACCOUNT_CLOUD_STORE_IDENTITY,
        securityLevel: relationalStore.SecurityLevel.S1,
        autoCleanDirtyData: false
      });
      await freshCanonicalStore.executeSql(
        'CREATE TABLE IF NOT EXISTS ' + LOCAL_METADATA_TABLE +
        ' (key TEXT PRIMARY KEY, value TEXT DEFAULT \'\', updatedat INTEGER DEFAULT 0)');
      freshCanonicalStore.beginTransaction();
      freshCanonicalTxOpen = true;
      const nextMetaEntries: Array<Array<string>> = [
        [STORE_OWNER_SCOPE_KEY, nextOwner],
        [STORE_IDENTITY_KEY, ACCOUNT_CLOUD_STORE_IDENTITY],
        [CANONICAL_RESTORE_PENDING_KEY, '1']
      ];
      for (let m = 0; m < nextMetaEntries.length; m++) {
        const metaRow: relationalStore.ValuesBucket = {
          key: nextMetaEntries[m][0],
          value: nextMetaEntries[m][1],
          updatedat: now
        };
        if (!rdbInsertSucceeded(freshCanonicalStore.insertSync(
          LOCAL_METADATA_TABLE, metaRow,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('handoff canonical owner write failed');
        }
      }
      freshCanonicalStore.commit();
      freshCanonicalTxOpen = false;
      hilog.info(0x0001, 'CloudSync',
        'D1 canonical cloud store safely archived previous owner and recreated clean canonical store for incoming account');
      return freshCanonicalStore;
    } catch (_error) {
      if (archiveTxOpen && archiveStore !== null) {
        try {
          archiveStore.rollBack();
          archiveTxOpen = false;
        } catch (_rollbackError) {
          hilog.error(0x0001, 'CloudSync', 'E_CANONICAL_ARCHIVE_ROLLBACK_FAILED');
        }
      }
      if (freshCanonicalTxOpen && freshCanonicalStore !== null) {
        try { freshCanonicalStore.rollBack(); } catch (_rollbackError) {
          hilog.error(0x0001, 'CloudSync', 'E_CANONICAL_RECREATE_ROLLBACK_FAILED');
        }
      }
      if (freshCanonicalStore !== null) {
        try { await freshCanonicalStore.close(); } catch (_closeError) {
          hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_RECREATE_CLOSE_FAILED');
        }
      }
      hilog.error(0x0001, 'CloudSync', 'E_CANONICAL_HANDOFF_FAILED');
      return null;
    } finally {
      let archiveClosed: boolean = true;
      if (archiveStore !== null) {
        try { await archiveStore.close(); } catch (_closeError) {
          archiveClosed = false;
          hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_ARCHIVE_CLOSE_FAILED');
        }
      }
      if (archiveCreated && !archiveCopied && !archiveTxOpen && archiveClosed) {
        // Canonical is still authoritative. Delete only this attempt's
        // unverified artifact after a confirmed rollback and store closure.
        try { await relationalStore.deleteRdbStore(context, archiveIdentity); } catch (_deleteError) {
          hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_ARCHIVE_CLEANUP_FAILED');
        }
      }
    }
  }

  private copyCanonicalHandoffTable(source: relationalStore.RdbStore, target: relationalStore.RdbStore,
    table: string, restoring: boolean, proofBudget: number, targetCols?: Set<string>): CanonicalHandoffProof | null {
    if (target.deleteSync(new relationalStore.RdbPredicates(table)) < 0) {
      throw new Error('handoff target clear failed: ' + table);
    }
    const metadata: boolean = table === LOCAL_METADATA_TABLE;
    let proof: CanonicalHandoffProof | null = this.handoffRows.createHandoffProof(metadata ? 'key' : '');
    this.handoffRows.readStoreTableRowSnapshot(source, table, (row: relationalStore.ValuesBucket): void => {
      if (metadata && (typeof row['key'] !== 'string' || !this.handoffMetadataCopied(row['key'] as string, restoring))) {
        return;
      }
      if (restoring) {
        for (const column of Object.keys(row)) {
          if (targetCols === undefined || !targetCols.has(column)) { throw new Error('archive restore cannot preserve column'); }
        }
      }
      if (!rdbInsertSucceeded(target.insertSync(table, row, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('handoff target insert failed: ' + table);
      }
      if (proof !== null) {
        if (proof.rowCount >= proofBudget) { proof = null; }
        else { this.handoffRows.addHandoffProofRow(proof, row); }
      }
    }, false, true);
    return proof;
  }

  private verifyCanonicalHandoffTable(source: relationalStore.RdbStore, target: relationalStore.RdbStore,
    table: string, restoring: boolean, captured?: CanonicalHandoffProof): void {
    const metadata: boolean = table === LOCAL_METADATA_TABLE;
    const accepts = (row: relationalStore.ValuesBucket): boolean =>
      typeof row['key'] === 'string' && this.handoffMetadataCopied(row['key'] as string, restoring);
    const proof: CanonicalHandoffProof = captured ?? this.handoffRows.createHandoffProof(metadata ? 'key' : '');
    if (captured === undefined) {
      // A cold retry or an oversized table rebuilds just this table's
      // exact multiset of typed row digests, without retaining its payloads.
      this.handoffRows.readStoreTableRowSnapshot(source, table, (row: relationalStore.ValuesBucket): void => {
        if (!metadata || accepts(row)) { this.handoffRows.addHandoffProofRow(proof, row); }
      }, false, true);
    }
    if (metadata) {
      this.handoffRows.verifyHandoffProof(target, table, proof, accepts);
    } else {
      const actual: number = this.countStoreTableRows(target, table);
      if (actual !== proof.rowCount) {
        throw new Error('handoff target row count mismatch: ' + table);
      }
      this.handoffRows.verifyHandoffProof(target, table, proof);
    }
  }

  private verifyCanonicalHandoffArchive(sourceStore: relationalStore.RdbStore,
    archiveStore: relationalStore.RdbStore, tableDefs: Array<Record<string, string>>,
    proofs?: Map<string, CanonicalHandoffProof>): void {
    const archiveDefs: Array<Record<string, string>> = this.readStoreUserTablesAndDdls(archiveStore);
    if (tableDefs.length !== archiveDefs.length || tableDefs.some((definition: Record<string, string>): boolean =>
      !archiveDefs.some((archived: Record<string, string>): boolean => archived['name'] === definition['name'] &&
        this.idempotentCreateTableSql(archived['sql']) === this.idempotentCreateTableSql(definition['sql'])))) {
      throw new Error('handoff archive schema mismatch');
    }
    for (const definition of tableDefs) {
      const table: string = definition['name'];
      this.verifyCanonicalHandoffTable(sourceStore, archiveStore, table, false, proofs?.get(table));
      proofs?.delete(table);
    }
  }

  private readStoreTableColumnSet(rdb: relationalStore.RdbStore, table: string): Set<string> {
    return new Set<string>(this.handoffRows.readHandoffSchemaColumns(rdb, table));
  }

  /**
   * P1-17 / P0-1 / P1-4 / D1 P0-1 / D1 P1-3 round-trip: When owner A logs back in after handing off
   * canonical `remotedesktop.db` to owner B, restore A's verified handoff archive back
   * into canonical `remotedesktop.db` atomically and retain the archive file.
   */
  async restoreArchivedCanonicalStoreIfNeeded(
    context: common.Context,
    canonicalStore: relationalStore.RdbStore,
    ownerScopeId: string
  ): Promise<string> {
    const archiveIdentity: string = canonicalHandoffArchiveStoreIdentity(ownerScopeId);
    if (archiveIdentity.length === 0 || archiveIdentity === ACCOUNT_CLOUD_STORE_IDENTITY) {
      return 'none';
    }
    const archivePath: string = context.databaseDir + '/rdb/' + archiveIdentity;
    let exists: boolean = false;
    try { exists = fileIo.accessSync(archivePath); } catch (err) {
      if ((err as BusinessError).code !== 13900002) { return 'failed'; }
    }
    const verifyGen: string = this.readStoreMetadataValue(canonicalStore, CANONICAL_VERIFY_GEN_KEY);
    if (!exists) { return verifyGen === '' ? 'none' : 'failed'; }

    let archiveStore: relationalStore.RdbStore | null = null;
    let canonicalTxOpen: boolean = false;
    try {
      archiveStore = await relationalStore.getRdbStore(context, {
        name: archiveIdentity,
        securityLevel: relationalStore.SecurityLevel.S1,
        autoCleanDirtyData: false
      });
      const archiveOwner: string =
        this.readStoreMetadataValue(archiveStore, STORE_OWNER_SCOPE_KEY);
      const archiveFlag: string =
        this.readStoreMetadataValue(archiveStore, CANONICAL_HANDOFF_ARCHIVE_KEY);
      if (archiveOwner !== ownerScopeId || archiveFlag !== '1') {
        return verifyGen === '' ? 'none' : 'failed';
      }
      if (archiveStore.version > canonicalStore.version) {
        hilog.warn(0x0001, 'CloudSync',
          'D1 archive schema version (' + archiveStore.version.toString() +
          ') > canonical version (' + canonicalStore.version.toString() + '); fail-closed local-only');
        return 'forward_schema';
      }
      const archiveGen: string =
        this.readStoreMetadataValue(archiveStore, CANONICAL_ARCHIVE_GEN_KEY);
      const restoredGen: string =
        this.readStoreMetadataValue(canonicalStore, CANONICAL_RESTORED_ARCHIVE_GEN_KEY);
      const effectiveGen: string = archiveGen !== '' ? archiveGen : 'legacy-unversioned';
      if (verifyGen !== '' && verifyGen !== effectiveGen) { return 'failed'; }
      if (verifyGen === '' && archiveGen !== '' && archiveGen === restoredGen) {
        try {
          if (!rdbInsertSucceeded(archiveStore.insertSync(LOCAL_METADATA_TABLE, {
            key: CANONICAL_HANDOFF_ARCHIVE_KEY,
            value: 'restored',
            updatedat: Date.now()
          }, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
            this.readStoreMetadataValue(archiveStore, CANONICAL_HANDOFF_ARCHIVE_KEY) !== 'restored') {
            throw new Error('archive restore marker readback failed');
          }
        } catch (_markError) {
          // Canonical already proves this generation was restored. Retain the
          // archive for another idempotent marker repair, never copy it again.
          hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_ARCHIVE_RESTORED_MARKER_PENDING');
        }
        return 'none';
      }
      // D1 P1-3: Never overwrite non-empty canonical data across ANY cloud or local user table.
      if (verifyGen === '' && this.hasAnyCanonicalUserRowsInStore(canonicalStore)) {
        return 'none';
      }
      // Phase 1: Pure read of archive tables & live rows outside tx.
      const tableDefs: Array<Record<string, string>> =
        this.readStoreUserTablesAndDdls(archiveStore);
      if (tableDefs.length === 0) { return 'none'; }
      const now: number = Date.now();
      const proofs: Map<string, CanonicalHandoffProof> = new Map<string, CanonicalHandoffProof>();
      let remainingProofRows: number = CANONICAL_HANDOFF_DIGEST_ROW_LIMIT;
      if (verifyGen === '') {
        // Phase 2: Ensure DDL on canonical outside tx and inspect target columns for safe projection.
        const canonicalColsByTable: Map<string, Set<string>> = new Map<string, Set<string>>();
        for (let i = 0; i < tableDefs.length; i++) {
          const table: string = tableDefs[i]['name'];
          await canonicalStore.executeSql(this.idempotentCreateTableSql(tableDefs[i]['sql']));
          canonicalColsByTable.set(table, this.readStoreTableColumnSet(canonicalStore, table));
        }
        canonicalStore.beginTransaction();
        canonicalTxOpen = true;
        for (const definition of tableDefs) {
          const table: string = definition['name'];
          const proof: CanonicalHandoffProof | null = this.copyCanonicalHandoffTable(
            archiveStore, canonicalStore, table, true, remainingProofRows, canonicalColsByTable.get(table));
          if (proof !== null) {
            proofs.set(table, proof);
            remainingProofRows -= proof.rowCount;
          }
        }
        const metaEntries: Array<Array<string>> = [
          [STORE_OWNER_SCOPE_KEY, ownerScopeId],
          [STORE_IDENTITY_KEY, ACCOUNT_CLOUD_STORE_IDENTITY],
          [CANONICAL_RESTORE_PENDING_KEY, '1'],
          [CANONICAL_VERIFY_GEN_KEY, effectiveGen]
        ];
        for (let m = 0; m < metaEntries.length; m++) {
          const metaRow: relationalStore.ValuesBucket = {
            key: metaEntries[m][0],
            value: metaEntries[m][1],
            updatedat: now
          };
          if (!rdbInsertSucceeded(canonicalStore.insertSync(
            LOCAL_METADATA_TABLE, metaRow,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
            throw new Error('archive restore canonical metadata write failed');
          }
        }
        canonicalStore.commit();
        canonicalTxOpen = false;
      }

      // Phase 3: Verify each persisted table outside the copy transaction.
      for (const definition of tableDefs) {
        const table: string = definition['name'];
        this.verifyCanonicalHandoffTable(archiveStore, canonicalStore, table, true, proofs.get(table));
        proofs.delete(table);
      }
      canonicalStore.beginTransaction();
      canonicalTxOpen = true;
      if (!rdbInsertSucceeded(canonicalStore.insertSync(LOCAL_METADATA_TABLE, {
        key: CANONICAL_RESTORED_ARCHIVE_GEN_KEY, value: effectiveGen, updatedat: now
      }, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('archive restore completion marker failed');
      }
      for (const key of [CANONICAL_VERIFY_GEN_KEY, CANONICAL_RESTORE_PENDING_KEY]) {
        const predicate = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
        predicate.equalTo('key', key);
        if (canonicalStore.deleteSync(predicate) !== 1) { throw new Error('archive restore receipt changed'); }
      }
      canonicalStore.commit();
      canonicalTxOpen = false;
      // Phase 4: Mark archive as restored while retaining the file (Copy-Verify-Switch-Retain).
      const restoredMark: relationalStore.ValuesBucket = {
        key: CANONICAL_HANDOFF_ARCHIVE_KEY,
        value: 'restored',
        updatedat: now
      };
      try {
        if (!rdbInsertSucceeded(archiveStore.insertSync(
          LOCAL_METADATA_TABLE, restoredMark,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
          this.readStoreMetadataValue(archiveStore, CANONICAL_HANDOFF_ARCHIVE_KEY) !== 'restored') {
          throw new Error('archive restore marker readback failed');
        }
      } catch (_markError) {
        hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_ARCHIVE_RESTORED_MARKER_PENDING');
      }
      hilog.info(0x0001, 'CloudSync',
        'D1 restored returning account archive into canonical cloud store');
      return 'restored';
    } catch (_error) {
      if (canonicalTxOpen) {
        try { canonicalStore.rollBack(); } catch (_rollbackError) {
          hilog.error(0x0001, 'CloudSync', 'E_CANONICAL_RESTORE_ROLLBACK_FAILED');
        }
      }
      hilog.error(0x0001, 'CloudSync', 'E_CANONICAL_RESTORE_FAILED');
      // D1 P1-A: An existing archive file on disk that fails to open/read/restore MUST
      // fail closed ('failed') so openScopeStore never clears CANONICAL_RESTORE_PENDING_KEY.
      return 'failed';
    } finally {
      if (archiveStore !== null) {
        try { await archiveStore.close(); } catch (_closeError) {
          hilog.warn(0x0001, 'CloudSync', 'E_CANONICAL_RESTORE_ARCHIVE_CLOSE_FAILED');
        }
      }
    }
  }
}
