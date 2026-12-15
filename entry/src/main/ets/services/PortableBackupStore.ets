import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MOONLIGHT_LOCAL_TABLE } from '../model/MoonlightRecord';
import { RustDeskAccountJSON } from '../model/RustDeskAccount';
import { VncRecord } from '../model/VncRecord';
import { safeError } from '../utils/SafeLogger';
import {
  AccountScopeToken,
  AccountSessionLease,
  accountSessionLeaseEquals,
  cloneAccountSessionLease
} from './AccountScopePolicy';
import { BackupCryptoRestoreDecision } from './BackupCryptoContractPolicy';
import { CloudMetadataReadResult } from './CloudMetadataSafetyPolicy';
import { RESTORED_NOT_UPLOADED_KEY, RESTORED_NOT_UPLOADED_TABLE_PREFIX } from './CloudStoreRestoreResolutionWiring';
import { rdbInsertSucceeded, rdbSingleRowAffected } from './CloudStoreMutationPolicy';
import { classifyCryptoEnvelope } from './CryptoEnvelopePolicy';
import { DataCrypto } from './DataCrypto';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import { DYNAMIC_LAN_HOST_EXTENSION_TABLE, lanLocalExtensionMayEnterPortableBackup } from './LanHostAddressPolicy';
import {
  localBackupExtensionOwnerTable,
  localBackupLocalExtensionColumns,
  localBackupLocalTableColumns,
  localBackupLocalTableNames,
  portableBackupScopeLeaseAllowed,
  PortableBackupRestorePlan
} from './LocalBackupPolicy';
import {
  LocalBackupRestoreReceipt,
  localBackupRestoreDigestValid,
  localBackupRestoreReceiptKey,
  localBackupRestoreReceiptPending,
  localBackupRestoreReceiptPrefix,
  parseLocalBackupRestoreReceipt
} from './LocalBackupRestoreReceipt';
import { MOONLIGHT_RESTORE_QUARANTINE_KEY, moonlightBackupRowsRequireCloudActivation } from './MoonlightBackupPolicy';
import { connectTimeRdpHostIdsFromRows } from './RdpSessionCredentialPolicy';
import {
  VNC_AAD_VERSION,
  VNC_CLOUD_TABLE,
  VNC_CRYPTO_VERSION,
  VNC_KEY_VERSION,
  VNC_LOCAL_TABLE,
  VNC_SECRET_ENVELOPE_VERSION,
  vncCanonicalJson,
  vncPayloadHashSha256,
  vncPayloadObject,
  vncRecordFromCloudRow,
  vncRecordToCloudRow
} from './VncRecordPolicy';
import { decodePlainVncSecret, vncSecretStorageModeFromPayload } from './VncSecretStoragePolicy';

export const PORTABLE_RESTORE_CORRUPT_PAYLOAD: string = 'E_BACKUP_SEAL_CORRUPT_PAYLOAD';
export const PORTABLE_RESTORE_SEAL_FAILED: string = 'E_BACKUP_SEAL_FAILED';

export interface PortableBackupSnapshot {
  accountScope: string;
  rdbSchemaVersion: number;
  sourceCryptoConfigured: boolean;
  tables: Record<string, Array<Record<string, string>>>;
  extensions: Array<Record<string, string>>;
  localTables: Record<string, Array<Record<string, string>>>;
}

export interface PortableExtensionPreRead {
  existingOwners: Set<string>;
  existingConnectTimeHostIds: Set<string>;
  existingPayloads: Map<string, string>;
  existingPhysicalHostIds: Set<string>;
  existingHostMetadata: Map<string, Record<string, string>>;
}

interface PortablePrimaryRestoreMergeContext {
  requireRestoreTransaction: () => void;
  fullBackup: boolean;
  cryptoDecision: BackupCryptoRestoreDecision;
  targetResetEpoch: number;
  effectiveResetEpoch: number;
  inserted: Set<string> | null;
  mergeableSettingIds: Set<string> | null;
  dynamicLanHosts: Array<Record<string, string>>;
  extensionPreRead: PortableExtensionPreRead;
}

export interface PortablePrimaryRestoreMergeResult {
  appliedRows: number;
  moonlightQuarantined: boolean;
}

interface PortablePrimaryRestorePorts {
  cloudTables: string[];
  mergeRows: (requireRestoreTransaction: () => void, table: string, rows: Array<Record<string, string>>,
    inserted: Set<string> | null, mergedOwners: Set<string>, mergedConnectTimeHostIds: Set<string>,
    targetResetEpoch: number, mergeableSettingIds: Set<string> | null,
    extensionPreRead: PortableExtensionPreRead, replaceDirectly: boolean) => number;
  mergeExtensions: (requireRestoreTransaction: () => void, rows: Array<Record<string, string>>,
    connectTimeHostIds: string[], inserted: Set<string> | null, extensionPreRead: PortableExtensionPreRead,
    mergedOwners: Set<string>, mergedConnectTimeHostIds: Set<string>) => number;
  insertDynamicLanHosts: (requireRestoreTransaction: () => void, rows: Array<Record<string, string>>,
    extensionPreRead: PortableExtensionPreRead, mergedOwners: Set<string>) => number;
  recordTableMutation: (requireRestoreTransaction: () => void, table: string, action: string) => boolean;
  writeMetadata: (key: string, value: string) => boolean;
  bumpNonSecretVncResetEpoch: (requireRestoreTransaction: () => void, localEpoch: number, targetEpoch: number) => void;
  clearCryptoSecrets: (requireRestoreTransaction: () => void) => void;
}

interface PortableBackupStorePorts {
  store: () => relationalStore.RdbStore | null;
  scope: () => AccountScopeToken;
  lease: () => AccountSessionLease | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
  metadataTable: string;
  readMetadataState: (store: relationalStore.RdbStore, key: string) => CloudMetadataReadResult;
  cloudTableInventory: () => string[];
  moonlightStorageReady: () => boolean;
  exportCloudRows: (table: string, store: relationalStore.RdbStore, owner: string) => Array<Record<string, string>>;
  exportLocalRows: (table: string, columns: string[], store: relationalStore.RdbStore | null,
    owner: string) => Array<Record<string, string>>;
  extensionOwnerExists: (table: string, id: string, store: relationalStore.RdbStore, owner: string) => boolean;
  readCryptoStatus: () => string;
  localExtensionKeyIsSensitive: (table: string, key: string) => boolean;
  dynamicLanHostAadTable: string;
  deviceLocalHostSecretKeys: string[];
  primaryRestore: PortablePrimaryRestorePorts;
  stripSupersededEncryptedVncCloudRows: (tables: Record<string, Array<Record<string, string>>>,
    localTables: Record<string, Array<Record<string, string>>>) => void;
  commitTrackedTransaction: (store: relationalStore.RdbStore) => void;
  rollbackTrackedTransaction: (store: relationalStore.RdbStore, lease: AccountSessionLease) => void;
}

export class PortableBackupStore {
  private readonly io: PortableBackupStorePorts;

  constructor(io: PortableBackupStorePorts) {
    this.io = io;
  }

  /** Capture all portable sections synchronously under the lease that opened the read transaction. */
  createSnapshot(): PortableBackupSnapshot {
    const backupStartedAt: number = Date.now();
    const scope: AccountScopeToken = this.io.scope();
    const store: relationalStore.RdbStore | null = this.io.store();
    const currentLease: AccountSessionLease | null = this.io.lease();
    recordDiagnosticEvent('data.local_store', 'local_backup_export', 'started', 0, scope.generation);
    if (store === null || currentLease === null || !portableBackupScopeLeaseAllowed(scope, currentLease)) {
      recordDiagnosticEvent('data.local_store', 'local_backup_export', 'failed',
        0, scope.generation, -1, Math.max(0, Date.now() - backupStartedAt));
      throw new Error('portable backup requires an active local scope lease');
    }
    const lease: AccountSessionLease = cloneAccountSessionLease(currentLease);
    const owner: string = scope.ownerScopeId.trim();
    let committed: boolean = false;
    try {
      store.beginTransaction();
      const tables: Record<string, Array<Record<string, string>>> = this.exportAllTableRows(store, owner);
      const localTables: Record<string, Array<Record<string, string>>> = this.exportAllLocalTableRows(store, owner);
      // Crypto status is read through the existing facade. Check its store before calling it.
      this.requireCurrentScope(store, lease);
      const cryptoStatus: string = this.io.readCryptoStatus();
      if (cryptoStatus === 'read_error') { throw new Error('portable backup crypto status unreadable'); }
      const sourceCryptoConfigured: boolean = cryptoStatus === 'active';
      // D2 P0-2: An explicit plain local VNC mirror can supersede stale cloud ciphertext.
      if (!sourceCryptoConfigured) {
        this.io.stripSupersededEncryptedVncCloudRows(tables, localTables);
      }
      const snapshot: PortableBackupSnapshot = {
        accountScope: owner,
        rdbSchemaVersion: store.version,
        sourceCryptoConfigured,
        tables,
        extensions: this.exportLocalExtensionRows(store, owner),
        localTables
      };
      this.requireCurrentScope(store, lease);
      this.io.commitTrackedTransaction(store);
      committed = true;
      this.requireCurrentScope(store, lease);
      let rowCount: number = 0;
      const tableNames: string[] = Object.keys(snapshot.tables);
      for (let index: number = 0; index < tableNames.length; index++) {
        rowCount += snapshot.tables[tableNames[index]].length;
      }
      recordDiagnosticEvent('data.local_store', 'local_backup_export', 'succeeded',
        0, scope.generation, snapshot.rdbSchemaVersion, Math.max(0, Date.now() - backupStartedAt), rowCount);
      return snapshot;
    } catch (err) {
      if (!committed) {
        try { this.io.rollbackTrackedTransaction(store, lease); } catch (_rollbackError) {}
      }
      recordDiagnosticEvent('data.local_store', 'local_backup_export', 'failed',
        0, this.io.scope().generation, -2, Math.max(0, Date.now() - backupStartedAt));
      throw new Error('portable backup snapshot failed — ' + safeError(err));
    }
  }

  private requireCurrentScope(store: relationalStore.RdbStore, lease: AccountSessionLease): void {
    const currentLease: AccountSessionLease | null = this.io.lease();
    if (this.io.store() !== store || !accountSessionLeaseEquals(currentLease, lease) ||
      !portableBackupScopeLeaseAllowed(this.io.scope(), currentLease)) {
      throw new Error('portable backup scope lease changed');
    }
  }

  exportAllTableRows(store: relationalStore.RdbStore | null, owner: string): Record<string, Array<Record<string, string>>> {
    if (store === null) {
      throw new Error('portable backup store unavailable');
    }
    const snapshot: Record<string, Array<Record<string, string>>> = {};
    const inventory: string[] = this.io.cloudTableInventory();
    for (let i = 0; i < inventory.length; i++) {
      snapshot[inventory[i]] = this.io.exportCloudRows(inventory[i], store, owner);
    }
    return snapshot;
  }

  exportLocalExtensionRows(store: relationalStore.RdbStore | null, owner: string): Array<Record<string, string>> {
    const result: Array<Record<string, string>> = [];
    if (store === null) {
      throw new Error('portable backup store unavailable');
    }
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = store.querySync(
        new relationalStore.RdbPredicates('localextensions'));
      const columns: string[] = localBackupLocalExtensionColumns();
      while (rows.goToNextRow()) {
        const row: Record<string, string> = {};
        for (let i = 0; i < columns.length; i++) {
          const index: number = rows.getColumnIndex(columns[i]);
          if (index >= 0 && !rows.isColumnNull(index)) { row[columns[i]] = rows.getString(index); }
        }
        const extensionTable: string = row['tablename'] || '';
        const recordId: string = row['recordid'] || '';
        if (!lanLocalExtensionMayEnterPortableBackup(extensionTable)) {
          // Dynamic discovery records are deliberately bound to this device.
          // They must neither query a non-existent owner table nor travel in
          // a portable backup to another device.
          continue;
        }
        const ownerTable: string =
          localBackupExtensionOwnerTable(extensionTable);
        // Historical deletes could leave a non-distributed extension behind.
        // It has no restorable owner and must not make the entire portable
        // backup unusable. Keep the local row untouched; omit it only from the
        // exported snapshot and retain strict import validation.
        if (recordId !== '' && ownerTable !== '' &&
          !this.io.extensionOwnerExists(ownerTable, recordId, store, owner)) {
          hilog.warn(0x0001, 'LocalBackup',
            'portable backup skipped orphan extension table=' +
            extensionTable + ' ownerTable=' + ownerTable);
          continue;
        }
        result.push(row);
      }
      result.sort((a: Record<string, string>, b: Record<string, string>): number =>
        (a['id'] || '').localeCompare(b['id'] || ''));
    } catch (err) {
      throw new Error(
        'portable backup local extension export failed — ' +
        safeError(err));
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return result;
  }

  exportAllLocalTableRows(store: relationalStore.RdbStore | null, owner: string): Record<string, Array<Record<string, string>>> {
    const snapshot: Record<string, Array<Record<string, string>>> = {};
    const names: string[] = localBackupLocalTableNames();
    for (let i = 0; i < names.length; i++) {
      if (names[i] === MOONLIGHT_LOCAL_TABLE &&
          !this.io.moonlightStorageReady()) {
        continue;
      }
      snapshot[names[i]] = this.io.exportLocalRows(names[i], localBackupLocalTableColumns(names[i]), store, owner);
    }
    return snapshot;
  }

  private cloneStringRecord(source: Record<string, string>): Record<string, string> {
    const out: Record<string, string> = {};
    const keys: string[] = Object.keys(source);
    for (let i = 0; i < keys.length; i++) {
      out[keys[i]] = source[keys[i]];
    }
    return out;
  }

  private parsePortableRelayAccounts(raw: string): RustDeskAccountJSON[] {
    let parsed: Object;
    try {
      parsed = JSON.parse(raw) as Object;
    } catch (_error) {
      throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
    }
    if (!Array.isArray(parsed)) {
      throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
    }
    const accounts: RustDeskAccountJSON[] = parsed as RustDeskAccountJSON[];
    for (let i = 0; i < accounts.length; i++) {
      const account: RustDeskAccountJSON = accounts[i];
      if (account === null || typeof account !== 'object' || Array.isArray(account) ||
        (account.password !== undefined && typeof account.password !== 'string') ||
        (account.password && account.id !== undefined && typeof account.id !== 'string')) {
        throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
      }
    }
    return accounts;
  }

  parsePortableExtensionPayload(raw: string | undefined, table: string): Record<string, string> {
    let parsed: Object | null;
    try {
      parsed = JSON.parse(raw || '{}') as Object | null;
    } catch (_error) {
      throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
    }
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
    }
    const payload: Record<string, string> = parsed as Record<string, string>;
    const keys: string[] = Object.keys(payload);
    for (let i = 0; i < keys.length; i++) {
      const key: string = keys[i];
      if (this.io.localExtensionKeyIsSensitive(table, key) && typeof payload[key] !== 'string') {
        throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
      }
    }
    return payload;
  }

  /**
   * P1-10 / P2-7: Encrypts plaintext or legacy_v1 secrets in a portable restore plan
   * purely in memory before beginTransaction(), eliminating any plaintext window in
   * SQLite and preventing purgePlainVncSecretsFromCloudTable from deleting restored
   * VNC passwords on E2EE-enabled accounts.
   */
  sealPortablePlanInMemory(
    plan: PortableBackupRestorePlan,
    crypto: DataCrypto,
    owner: string,
    resetEpoch: number
  ): PortableBackupRestorePlan {
    const sealValue = (table: string, recordId: string, field: string, value: string): string => {
      if (value === '') { return value; }
      const kind = classifyCryptoEnvelope(value);
      if (kind === 'scoped_v3') { return value; }
      if (kind !== 'plaintext' && kind !== 'legacy_v1') {
        throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
      }
      let sealed: string;
      try {
        sealed = crypto.migrateValueToScopedV3(owner, table, recordId, field, value, resetEpoch);
      } catch (_error) {
        throw new Error(PORTABLE_RESTORE_SEAL_FAILED);
      }
      if (classifyCryptoEnvelope(sealed) !== 'scoped_v3') {
        throw new Error(PORTABLE_RESTORE_SEAL_FAILED);
      }
      return sealed;
    };
    const sealVncRow = (row: Record<string, string>): Record<string, string> => {
      const copy: Record<string, string> = this.cloneStringRecord(row);
      const record: VncRecord = vncRecordFromCloudRow(copy);
      if (record.recordType !== 'secret' || record.deletedAt > 0) {
        return copy;
      }
      const mode: string = vncSecretStorageModeFromPayload(record.payload);
      if (mode === 'encrypted_v3') {
        if (classifyCryptoEnvelope(record.ciphertext) !== 'scoped_v3') {
          throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
        }
        return copy;
      }
      const metadata: Record<string, Object> | null = vncPayloadObject(record.payload);
      if (metadata === null || (mode !== 'plain_explicit_v1' &&
        (mode !== 'encrypted_v2' || classifyCryptoEnvelope(record.ciphertext) !== 'vnc_v2'))) {
        throw new Error(PORTABLE_RESTORE_CORRUPT_PAYLOAD);
      }
      let plaintext: string;
      try {
        plaintext = mode === 'plain_explicit_v1'
          ? (decodePlainVncSecret(record.ciphertext) || '')
          : crypto.decryptLegacyVncFieldV2('remotedesktop|vnc', VNC_CLOUD_TABLE, record.id,
            'ciphertext', record.ciphertext);
      } catch (_error) {
        throw new Error(PORTABLE_RESTORE_SEAL_FAILED);
      }
      if (plaintext === '') { throw new Error(PORTABLE_RESTORE_SEAL_FAILED); }
      metadata['storageMode'] = 'encrypted_v3';
      record.payload = vncCanonicalJson(metadata);
      record.resetEpoch = resetEpoch;
      try {
        record.ciphertext = crypto.encryptVncFieldV3(
          owner, VNC_CLOUD_TABLE, record.id, 'ciphertext', plaintext, resetEpoch,
          record.schemaVersion > 0 ? record.schemaVersion : 1);
      } catch (_error) {
        throw new Error(PORTABLE_RESTORE_SEAL_FAILED);
      }
      if (classifyCryptoEnvelope(record.ciphertext) !== 'scoped_v3') {
        throw new Error(PORTABLE_RESTORE_SEAL_FAILED);
      }
      record.envelopeVersion = VNC_SECRET_ENVELOPE_VERSION;
      record.cryptoVersion = VNC_CRYPTO_VERSION;
      record.keyVersion = VNC_KEY_VERSION;
      record.aadVersion = VNC_AAD_VERSION;
      record.payloadHashSha256 = vncPayloadHashSha256(record.payload);
      const sealed: Record<string, string> = vncRecordToCloudRow(record);
      if (copy['localonly'] !== undefined) { sealed['localonly'] = copy['localonly']; }
      return sealed;
    };

    const nextTables: Record<string, Array<Record<string, string>>> = {};
    const tableNames: string[] = Object.keys(plan.tables);
    for (let t = 0; t < tableNames.length; t++) {
      const table: string = tableNames[t];
      const srcRows: Array<Record<string, string>> = plan.tables[table] || [];
      const outRows: Array<Record<string, string>> = [];
      for (let i = 0; i < srcRows.length; i++) {
        if (table === VNC_CLOUD_TABLE) {
          outRows.push(sealVncRow(srcRows[i]));
          continue;
        }
        const row: Record<string, string> = this.cloneStringRecord(srcRows[i]);
        const id: string = row['id'] || '';
        if (id !== '') {
          if (table === 'remotehosts') {
            const legacyPwd: string = row['password'] || '';
            const canonicalPwd: string = row['passward'] || '';
            if (canonicalPwd === '' && legacyPwd !== '') {
              row['passward'] = sealValue('remotehosts', id, 'passward', legacyPwd);
              row['password'] = '';
            } else {
              if (row['passward'] !== undefined) {
                row['passward'] = sealValue('remotehosts', id, 'passward', row['passward']);
              }
              if (legacyPwd !== '') { row['password'] = ''; }
            }
            if (row['sshkeydata'] !== undefined) {
              row['sshkeydata'] = sealValue('remotehosts', id, 'sshkeydata', row['sshkeydata']);
            }
            if (row['sshkeypassphrase'] !== undefined) {
              row['sshkeypassphrase'] = sealValue('remotehosts', id, 'sshkeypassphrase', row['sshkeypassphrase']);
            }
          } else if (table === 'rdpcredentials' && row['password'] !== undefined) {
            row['password'] = sealValue('rdpcredentials', id, 'password', row['password']);
          } else if (table === 'sshkeys' && row['privatekey'] !== undefined) {
            row['privatekey'] = sealValue('sshkeys', id, 'privatekey', row['privatekey']);
          } else if (table === 'totpentries' && row['secret'] !== undefined) {
            row['secret'] = sealValue('totpentries', id, 'secret', row['secret']);
          } else if (table === 'rustdeskrelays') {
            if (row['apipassword'] !== undefined) {
              row['apipassword'] = sealValue('rustdeskrelays', id, 'apipassword', row['apipassword']);
            }
            if (row['key'] !== undefined) {
              row['key'] = sealValue('rustdeskrelays', id, 'key', row['key']);
            }
            if (row['accountsjson'] && row['accountsjson'] !== '') {
              const accounts: RustDeskAccountJSON[] = this.parsePortableRelayAccounts(row['accountsjson']);
              let changedAccounts: boolean = false;
              for (let a = 0; a < accounts.length; a++) {
                if (accounts[a].password) {
                  if (!accounts[a].id) { accounts[a].id = util.generateRandomUUID(); }
                  const nextPwd: string = sealValue(
                    'rustdeskrelays', id, 'accounts/' + accounts[a].id + '/password', accounts[a].password);
                  if (nextPwd !== accounts[a].password) {
                    accounts[a].password = nextPwd;
                    changedAccounts = true;
                  }
                }
              }
              if (changedAccounts) { row['accountsjson'] = JSON.stringify(accounts); }
            }
          }
        }
        outRows.push(row);
      }
      nextTables[table] = outRows;
    }

    const nextLocalTables: Record<string, Array<Record<string, string>>> = {};
    const localNames: string[] = Object.keys(plan.localTables);
    for (let t = 0; t < localNames.length; t++) {
      const table: string = localNames[t];
      const srcRows: Array<Record<string, string>> = plan.localTables[table] || [];
      if (table === VNC_LOCAL_TABLE) {
        const outRows: Array<Record<string, string>> = [];
        for (let i = 0; i < srcRows.length; i++) {
          outRows.push(sealVncRow(srcRows[i]));
        }
        nextLocalTables[table] = outRows;
      } else {
        nextLocalTables[table] = srcRows;
      }
    }

    const nextExtensions: Array<Record<string, string>> = [];
    for (let i = 0; i < plan.extensions.length; i++) {
      const extRow: Record<string, string> = this.cloneStringRecord(plan.extensions[i]);
      const extTable: string = extRow['tablename'] || '';
      const extRecordId: string = extRow['recordid'] || '';
      if ((extTable === 'remotehosts' || extTable === DYNAMIC_LAN_HOST_EXTENSION_TABLE) && extRecordId !== '') {
        const payload: Record<string, string> = this.parsePortableExtensionPayload(extRow['payload'], extTable);
        const aadTable: string = extTable === 'remotehosts'
          ? 'localextensions/remotehosts' : this.io.dynamicLanHostAadTable;
        const pKeys: string[] = Object.keys(payload);
        let payloadChanged: boolean = false;
        for (let k = 0; k < pKeys.length; k++) {
          const pKey: string = pKeys[k];
          if (this.io.localExtensionKeyIsSensitive(extTable, pKey) && payload[pKey] !== '') {
            const sealed: string = sealValue(aadTable, extRecordId, pKey, payload[pKey]);
            if (sealed !== payload[pKey]) {
              payload[pKey] = sealed;
              payloadChanged = true;
            }
          }
        }
        if (payloadChanged) { extRow['payload'] = JSON.stringify(payload); }
      }
      nextExtensions.push(extRow);
    }

    const nextDynamicLanHosts: Array<Record<string, string>> | undefined =
      plan.dynamicLanHosts !== undefined ? [] : undefined;
    if (plan.dynamicLanHosts !== undefined && nextDynamicLanHosts !== undefined) {
      for (let i = 0; i < plan.dynamicLanHosts.length; i++) {
        const dynRow: Record<string, string> = this.cloneStringRecord(plan.dynamicLanHosts[i]);
        const dynRecordId: string = dynRow['recordid'] || '';
        if (dynRecordId !== '') {
          const payload: Record<string, string> =
            this.parsePortableExtensionPayload(dynRow['payload'], DYNAMIC_LAN_HOST_EXTENSION_TABLE);
          let payloadChanged: boolean = false;
          for (let k = 0; k < this.io.deviceLocalHostSecretKeys.length; k++) {
            const pKey: string = this.io.deviceLocalHostSecretKeys[k];
            const rawVal: string = payload[pKey] || '';
            if (rawVal !== '') {
              const sealed: string = sealValue(this.io.dynamicLanHostAadTable, dynRecordId, pKey, rawVal);
              if (sealed !== rawVal) {
                payload[pKey] = sealed;
                payloadChanged = true;
              }
            }
          }
          if (payloadChanged) { dynRow['payload'] = JSON.stringify(payload); }
        }
        nextDynamicLanHosts.push(dynRow);
      }
    }

    return {
      sourceFormatVersion: plan.sourceFormatVersion,
      sourceAccountScope: plan.sourceAccountScope,
      targetAccountScope: plan.targetAccountScope,
      legacyOwnerAdopted: plan.legacyOwnerAdopted,
      restoreMode: plan.restoreMode,
      sensitivityMode: plan.sensitivityMode,
      presentTables: plan.presentTables,
      tables: nextTables,
      extensionsPresent: plan.extensionsPresent,
      extensions: nextExtensions,
      presentLocalTables: plan.presentLocalTables,
      localTables: nextLocalTables,
      quarantinedRows: plan.quarantinedRows,
      insertOnly: plan.insertOnly,
      mergeableSettingIds: plan.mergeableSettingIds,
      dynamicLanHosts: nextDynamicLanHosts
    };
  }

  /**
   * P2-1 / I-05 TOCTOU guard: returns true if a portable restore/import plan carries any
   * secret field that is plaintext or cannot be verified as a supported envelope
   * before writing with an unavailable target key.
   */
  portablePlanHasUnsealedSecrets(plan: PortableBackupRestorePlan): boolean {
    const isUnsealed = (value: string | undefined): boolean => {
      if (value === undefined || value === '') { return false; }
      if (typeof value !== 'string') { return true; }
      const kind = classifyCryptoEnvelope(value);
      return kind !== 'legacy_v1' && kind !== 'scoped_v3';
    };
    const vncRowIsUnsealed = (row: Record<string, string>): boolean => {
      const record: VncRecord = vncRecordFromCloudRow(row);
      if (record.recordType !== 'secret' || record.deletedAt > 0) { return false; }
      const mode: string = vncSecretStorageModeFromPayload(record.payload);
      const kind = classifyCryptoEnvelope(record.ciphertext);
      return !((mode === 'encrypted_v3' && kind === 'scoped_v3') ||
        (mode === 'encrypted_v2' && kind === 'vnc_v2'));
    };
    const hostRows: Array<Record<string, string>> = plan.tables['remotehosts'] || [];
    for (let i = 0; i < hostRows.length; i++) {
      if (isUnsealed(hostRows[i]['passward']) || isUnsealed(hostRows[i]['password']) ||
        isUnsealed(hostRows[i]['sshkeydata']) || isUnsealed(hostRows[i]['sshkeypassphrase'])) {
        return true;
      }
    }
    const credRows: Array<Record<string, string>> = plan.tables['rdpcredentials'] || [];
    for (let i = 0; i < credRows.length; i++) {
      if (isUnsealed(credRows[i]['password'])) { return true; }
    }
    const keyRows: Array<Record<string, string>> = plan.tables['sshkeys'] || [];
    for (let i = 0; i < keyRows.length; i++) {
      if (isUnsealed(keyRows[i]['privatekey'])) { return true; }
    }
    const totpRows: Array<Record<string, string>> = plan.tables['totpentries'] || [];
    for (let i = 0; i < totpRows.length; i++) {
      if (isUnsealed(totpRows[i]['secret'])) { return true; }
    }
    const relayRows: Array<Record<string, string>> = plan.tables['rustdeskrelays'] || [];
    for (let i = 0; i < relayRows.length; i++) {
      if (isUnsealed(relayRows[i]['apipassword']) || isUnsealed(relayRows[i]['key'])) { return true; }
      if (relayRows[i]['accountsjson'] && relayRows[i]['accountsjson'] !== '') {
        try {
          const accounts: RustDeskAccountJSON[] = this.parsePortableRelayAccounts(relayRows[i]['accountsjson']);
          for (let a = 0; a < accounts.length; a++) {
            if (isUnsealed(accounts[a].password)) { return true; }
          }
        } catch (_error) { return true; }
      }
    }
    const vncCloudRows: Array<Record<string, string>> = plan.tables[VNC_CLOUD_TABLE] || [];
    for (let i = 0; i < vncCloudRows.length; i++) {
      if (vncRowIsUnsealed(vncCloudRows[i])) { return true; }
    }
    const vncLocalRows: Array<Record<string, string>> = plan.localTables[VNC_LOCAL_TABLE] || [];
    for (let i = 0; i < vncLocalRows.length; i++) {
      if (vncRowIsUnsealed(vncLocalRows[i])) { return true; }
    }
    for (let i = 0; i < plan.extensions.length; i++) {
      const extTable: string = plan.extensions[i]['tablename'] || '';
      if (extTable !== 'remotehosts' && extTable !== DYNAMIC_LAN_HOST_EXTENSION_TABLE) { continue; }
      try {
        const payload: Record<string, string> =
          this.parsePortableExtensionPayload(plan.extensions[i]['payload'], extTable);
        const pKeys: string[] = Object.keys(payload);
        for (let k = 0; k < pKeys.length; k++) {
          if (this.io.localExtensionKeyIsSensitive(extTable, pKeys[k]) && isUnsealed(payload[pKeys[k]])) {
            return true;
          }
        }
      } catch (_error) { return true; }
    }
    const dynHosts: Array<Record<string, string>> = plan.dynamicLanHosts || [];
    for (let i = 0; i < dynHosts.length; i++) {
      try {
        const payload: Record<string, string> =
          this.parsePortableExtensionPayload(dynHosts[i]['payload'], DYNAMIC_LAN_HOST_EXTENSION_TABLE);
        for (let k = 0; k < this.io.deviceLocalHostSecretKeys.length; k++) {
          if (isUnsealed(payload[this.io.deviceLocalHostSecretKeys[k]])) { return true; }
        }
      } catch (_error) { return true; }
    }
    return false;
  }

  /** Apply the prepared business rows and quarantine markers to the caller's active restore transaction. */
  applyPrimaryRestoreRows(plan: PortableBackupRestorePlan,
    context: PortablePrimaryRestoreMergeContext): PortablePrimaryRestoreMergeResult {
    const io: PortablePrimaryRestorePorts = this.io.primaryRestore;
    const requireRestoreTransaction: () => void = context.requireRestoreTransaction;
    const mergedOwners: Set<string> = new Set<string>();
    const mergedConnectTimeHostIds: Set<string> = new Set<string>();
    const quarantineTable = (table: string, operation: string): boolean => {
      requireRestoreTransaction();
      if (!io.recordTableMutation(requireRestoreTransaction, table, operation)) { return false; }
      requireRestoreTransaction();
      return io.writeMetadata(RESTORED_NOT_UPLOADED_TABLE_PREFIX + table, '1');
    };
    let appliedRows: number = 0;
    let moonlightQuarantined: boolean = false;
    requireRestoreTransaction();
    if (context.cryptoDecision === 'adopt' && context.effectiveResetEpoch > context.targetResetEpoch) {
      io.bumpNonSecretVncResetEpoch(requireRestoreTransaction, context.targetResetEpoch, context.effectiveResetEpoch);
    }
    let cloudQuarantineChanged: number = 0;
    for (let i = 0; i < plan.presentTables.length; i++) {
      requireRestoreTransaction();
      const table: string = plan.presentTables[i];
      if (io.cloudTables.indexOf(table) < 0 ||
        (table === 'cryptoparams' && !context.fullBackup)) {
        throw new Error(
          'portable restore table is not mergeable: ' + table);
      }
      const rows: Array<Record<string, string>> =
        plan.tables[table] || [];
      if (rows.length === 0) { continue; }
      const replaceCryptoDirectly: boolean = table === 'cryptoparams' && context.cryptoDecision === 'adopt';
      if (replaceCryptoDirectly) {
        io.clearCryptoSecrets(requireRestoreTransaction);
      }
      const tableChanged: number = io.mergeRows(
        requireRestoreTransaction, table, rows, context.inserted, mergedOwners, mergedConnectTimeHostIds,
        context.effectiveResetEpoch, context.mergeableSettingIds, context.extensionPreRead, replaceCryptoDirectly);
      appliedRows += tableChanged;
      cloudQuarantineChanged += tableChanged;
      if (tableChanged > 0) {
        if (!quarantineTable(table, 'portable_restore_merge')) {
          throw new Error(
            'portable restore table quarantine failed: ' + table);
        }
      }
    }
    if (plan.extensionsPresent) {
      requireRestoreTransaction();
      const connectTimeHostIds: string[] = connectTimeRdpHostIdsFromRows(
        plan.tables['remotehosts'] || []);
      const extensionChanged: number =
        io.mergeExtensions(
          requireRestoreTransaction, plan.extensions, connectTimeHostIds, context.inserted,
          context.extensionPreRead, mergedOwners, mergedConnectTimeHostIds);
      appliedRows += extensionChanged;
      cloudQuarantineChanged += extensionChanged;
      if (extensionChanged > 0) {
        const extensionTables: string[] = [];
        for (let i = 0; i < plan.extensions.length; i++) {
          const table: string =
            plan.extensions[i]['tablename'] || '';
          if (io.cloudTables.indexOf(table) >= 0 &&
            extensionTables.indexOf(table) < 0) {
            extensionTables.push(table);
          }
        }
        for (let i = 0; i < extensionTables.length; i++) {
          if (!quarantineTable(extensionTables[i], 'portable_restore_extension_merge')) {
            throw new Error(
              'portable extension quarantine failed: ' +
              extensionTables[i]);
          }
        }
      }
    }
    for (let i = 0;
      i < plan.presentLocalTables.length; i++) {
      requireRestoreTransaction();
      const table: string = plan.presentLocalTables[i];
      if (localBackupLocalTableNames().indexOf(table) < 0) {
        throw new Error(
          'portable local table is not mergeable: ' + table);
      }
      const localChanged: number = io.mergeRows(
        requireRestoreTransaction, table, plan.localTables[table] || [], context.inserted, mergedOwners,
        mergedConnectTimeHostIds, context.effectiveResetEpoch, null, context.extensionPreRead, false);
      appliedRows += localChanged;
      if (localChanged > 0 && table === VNC_LOCAL_TABLE) {
        cloudQuarantineChanged += localChanged;
        if (!quarantineTable(VNC_CLOUD_TABLE, 'portable_restore_local_vnc_merge')) {
          throw new Error(
            'portable local VNC quarantine failed');
        }
      }
      const moonlightActivationRequired: boolean =
        localChanged > 0 && table === MOONLIGHT_LOCAL_TABLE &&
        moonlightBackupRowsRequireCloudActivation(
          plan.localTables[table] || []);
      if (moonlightActivationRequired) {
        requireRestoreTransaction();
        if (!io.writeMetadata(MOONLIGHT_RESTORE_QUARANTINE_KEY, '1')) {
          throw new Error('portable Moonlight restore quarantine failed');
        }
        moonlightQuarantined = true;
      }
    }
    requireRestoreTransaction();
    appliedRows += io.insertDynamicLanHosts(
      requireRestoreTransaction, context.dynamicLanHosts, context.extensionPreRead, mergedOwners);
    requireRestoreTransaction();
    if (cloudQuarantineChanged > 0 && !io.writeMetadata(
      RESTORED_NOT_UPLOADED_KEY, '1')) {
      throw new Error(
        'portable restore quarantine marker failed');
    }
    return { appliedRows, moonlightQuarantined };
  }

  readRestoreReceipt(digest: string, lease: AccountSessionLease): CloudMetadataReadResult {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (store === null || !this.receiptStoreIsCurrent(store, lease) || !localBackupRestoreDigestValid(digest)) {
      return { state: 'error', value: '' };
    }
    const result: CloudMetadataReadResult =
      this.io.readMetadataState(store, localBackupRestoreReceiptKey(lease.ownerScopeId, digest));
    return this.receiptStoreIsCurrent(store, lease) ? result : { state: 'error', value: '' };
  }

  storeRestoreProgress(receipt: LocalBackupRestoreReceipt, previous: string, lease: AccountSessionLease): boolean {
    const text: string = JSON.stringify(receipt);
    const earlier: LocalBackupRestoreReceipt | null =
      parseLocalBackupRestoreReceipt(previous, lease.ownerScopeId, receipt.fileDigest);
    const store: relationalStore.RdbStore | null = this.io.store();
    if (store === null || !this.receiptStoreIsCurrent(store, lease) || earlier === null ||
      earlier.operationId !== receipt.operationId || earlier.operationSequence !== receipt.operationSequence ||
      earlier.operationSeriesId !== receipt.operationSeriesId ||
      parseLocalBackupRestoreReceipt(text, lease.ownerScopeId, receipt.fileDigest) === null) {
      return false;
    }
    const key: string = localBackupRestoreReceiptKey(lease.ownerScopeId, receipt.fileDigest);
    try {
      const progress: relationalStore.ValuesBucket = { value: text, updatedat: Date.now() };
      if (!this.compareAndSetReceipt(store, key, previous, progress) ||
        !this.receiptStoreIsCurrent(store, lease)) { return false; }
      const readback: CloudMetadataReadResult = this.readRestoreReceipt(receipt.fileDigest, lease);
      return readback.state === 'present' && readback.value === text;
    } catch (_error) { return false; }
  }

  countPendingRestores(lease: AccountSessionLease): number {
    const store: relationalStore.RdbStore | null = this.io.store();
    if (store === null || !this.receiptStoreIsCurrent(store, lease)) { return 0; }
    const prefix: string = localBackupRestoreReceiptPrefix(lease.ownerScopeId);
    let rows: relationalStore.ResultSet | null = null;
    let count: number = 0;
    try {
      const matches = new relationalStore.RdbPredicates(this.io.metadataTable);
      matches.beginsWith('key', prefix);
      rows = store.querySync(matches, ['key', 'value']);
      const keyColumn: number = rows.getColumnIndex('key');
      const valueColumn: number = rows.getColumnIndex('value');
      while (rows.goToNextRow()) {
        const key: string = rows.getString(keyColumn);
        if (!key.startsWith(prefix)) { continue; }
        const digest: string = key.slice(prefix.length);
        // The parser uses an empty expected digest for callers without a receipt key.
        const receipt: LocalBackupRestoreReceipt | null = localBackupRestoreDigestValid(digest)
          ? parseLocalBackupRestoreReceipt(rows.getString(valueColumn), lease.ownerScopeId, digest) : null;
        if (receipt === null || localBackupRestoreReceiptPending(receipt)) { count++; }
      }
    } catch (_error) { return 0; }
    finally { if (rows !== null) { rows.close(); } }
    return this.receiptStoreIsCurrent(store, lease) ? count : 0;
  }

  /** Decide whether a new primary restore may attempt its in-transaction receipt write. */
  admitRestoreReceipt(receipt: LocalBackupRestoreReceipt | null,
    lease: AccountSessionLease | null, completedReceipt: string | null): boolean {
    if (receipt === null) { return true; }
    if (lease === null || receipt.ownerScopeId !== lease.ownerScopeId) { return false; }
    const current: CloudMetadataReadResult = this.readRestoreReceipt(receipt.fileDigest, lease);
    if (completedReceipt === null) {
      return current.state === 'absent' &&
        receipt.operationSequence === 1 && receipt.operationSeriesId === receipt.operationId;
    }
    const previous: LocalBackupRestoreReceipt | null =
      parseLocalBackupRestoreReceipt(completedReceipt, lease.ownerScopeId, receipt.fileDigest);
    return current.state === 'present' && current.value === completedReceipt && previous !== null &&
      previous.operationId !== receipt.operationId && !localBackupRestoreReceiptPending(previous) &&
      receipt.operationSequence === (previous.operationSequence ?? 0) + 1 &&
      receipt.operationSeriesId === (previous.operationSeriesId ?? previous.operationId);
  }

  /** Persist the primary receipt on the caller's uncommitted restore transaction. */
  writePrimaryRestoreReceipt(store: relationalStore.RdbStore, lease: AccountSessionLease | null,
    receipt: LocalBackupRestoreReceipt, previous: string | null): void {
    const key: string = localBackupRestoreReceiptKey(receipt.ownerScopeId, receipt.fileDigest);
    const text: string = JSON.stringify(receipt);
    if (lease === null || !this.receiptStoreIsCurrent(store, lease) ||
      parseLocalBackupRestoreReceipt(text, lease.ownerScopeId, receipt.fileDigest) === null) {
      throw new Error('portable restore receipt commit failed');
    }
    const bucket: relationalStore.ValuesBucket = { key, value: text, updatedat: Date.now() };
    if (previous === null) {
      if (!rdbInsertSucceeded(store.insertSync(this.io.metadataTable, bucket))) {
        throw new Error('portable restore receipt insert failed');
      }
    } else if (!this.compareAndSetReceipt(store, key, previous, bucket)) {
      throw new Error('portable restore receipt replacement failed');
    }
  }

  private compareAndSetReceipt(store: relationalStore.RdbStore, key: string, previous: string,
    values: relationalStore.ValuesBucket): boolean {
    const match = new relationalStore.RdbPredicates(this.io.metadataTable);
    match.equalTo('key', key);
    match.equalTo('value', previous);
    return rdbSingleRowAffected(store.updateSync(values, match));
  }

  private receiptStoreIsCurrent(store: relationalStore.RdbStore, lease: AccountSessionLease): boolean {
    return this.io.store() === store && this.io.isLeaseCurrent(lease);
  }
}
