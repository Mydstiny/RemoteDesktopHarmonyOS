import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MOONLIGHT_APP_CACHE_TABLE, MOONLIGHT_CLOUD_TABLE, MOONLIGHT_LOCAL_TABLE } from '../model/MoonlightRecord';
import { safeError } from '../utils/SafeLogger';
import { AccountSessionLease } from './AccountScopePolicy';
import { rdbInsertSucceeded } from './CloudStoreMutationPolicy';
import { DataCrypto } from './DataCrypto';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import {
  MOONLIGHT_APP_CACHE_SCHEMA,
  MOONLIGHT_LOCAL_RECORD_SCHEMA,
  MOONLIGHT_OWNER_STORE_SCHEMA_VERSION,
  MOONLIGHT_RECORD_SCHEMA,
  MOONLIGHT_SCHEMA_MIGRATION_ID,
  MoonlightStorageColumn,
  moonlightAppCacheTableCreateSql,
  moonlightCloudTableCreateSql,
  moonlightLocalTableCreateSql,
  moonlightOwnerStoreVersionAfterMigration,
  moonlightStorageSchemaFingerprint,
  moonlightStorageSchemaIsCompatible,
  moonlightStorageSchemaContractIsExact
} from './MoonlightStoragePolicy';
import { VNC_CLOUD_TABLE, VNC_RECORD_COLUMNS } from './VncRecordPolicy';
import {
  RUSTDESK_TERMINAL_PEER_COLUMNS,
  RUSTDESK_TERMINAL_PEERS_TABLE,
  RustDeskTerminalPinColumn,
  rustDeskTerminalPeersCreateSql,
  rustDeskTerminalPinSchemaIsCompatible
} from './rustdeskterminal/RustDeskTerminalPinPolicy';
import {
  RUSTDESK_TUNNEL_HOSTS_TABLE,
  RUSTDESK_TUNNEL_HOST_COLUMNS,
  RUSTDESK_TUNNEL_SECRETS_TABLE,
  RUSTDESK_TUNNEL_SECRET_COLUMNS,
  RustDeskTunnelColumn,
  rustDeskTunnelHostsCreateSql,
  rustDeskTunnelSchemaIsCompatible,
  rustDeskTunnelSecretsCreateSql
} from './rustdesktunnel/RustDeskTunnelHostPolicy';

const ACCOUNT_STORE_SCHEMA_VERSION: number = MOONLIGHT_OWNER_STORE_SCHEMA_VERSION;
const MIGRATION_RECEIPT_TABLE: string = 'migrationreceipts';
const LEGACY_VNC_CLOUD_RECORD_TABLE: string = 'vncrecord';
const VNC_CLOUD_TABLE_RENAME_KEY: string = 'vnc_cloud_table_rename_v1';
const DDL_FINGERPRINT_KEY: string = 'store_schema_ddl_fingerprint';
const LOCAL_QUERY_INDEXES: string[] = [
  'CREATE INDEX IF NOT EXISTS idx_localextensions_table_record ON localextensions(tablename, recordid)',
  'CREATE INDEX IF NOT EXISTS idx_localmutationjournal_table_revision ON localmutationjournal(tablename, revision)',
  'CREATE INDEX IF NOT EXISTS idx_vnclocalrecords_owner_type_record ON vnclocalrecords(userid, recordtype, ownerid)',
  'CREATE INDEX IF NOT EXISTS idx_remotehosts_owner_protocol ON remotehosts(userid, protocol)'
];

interface StoreDdlFingerprint {
  schemaCookie: number;
  columns: Record<string, string[]>;
}

export interface RdbScopeSchemaMetadata {
  readLocalMetadataStrict: (key: string) => string;
  writeLocalMetadata: (key: string, value: string) => boolean;
}

/** Schema and optional readiness for one physical RDB opened by the current account. */
export class RdbScopeSchema {
  forwardCompatibleSchemaLocalOnly: boolean = false;
  moonlightStorageReady: boolean = false;
  moonlightSchemaReceiptReady: boolean = false;
  moonlightCloudRegistrationError: string = '';
  rustDeskTunnelStorageReady: boolean = false;
  rustDeskTerminalPinStorageReady: boolean = false;
  private schemaStep: string = '';
  private readonly liveColumns: Map<string, string[]> = new Map();
  private inspectedColumns: Record<string, string[]> = {};
  private ddlFingerprint: string = '';
  private readonly store: relationalStore.RdbStore | null;
  private readonly currentLease: AccountSessionLease | null;
  private readonly scopeGeneration: number;

  constructor(store: relationalStore.RdbStore | null, currentLease: AccountSessionLease | null,
    scopeGeneration: number) {
    this.store = store;
    this.currentLease = currentLease;
    this.scopeGeneration = scopeGeneration;
  }

  static tableColumns(store: relationalStore.RdbStore | null, table: string): string[] {
    const schema: MoonlightStorageColumn[] = RdbScopeSchema.tableSchema(store, table);
    const result: string[] = [];
    for (let i = 0; i < schema.length; i++) {
      result.push(schema[i].name);
    }
    return result;
  }

  private static tableSchema(store: relationalStore.RdbStore | null, table: string): MoonlightStorageColumn[] {
    if (!store) { throw new Error('RDB store unavailable'); }
    let rows: relationalStore.ResultSet | null = null;
    const result: MoonlightStorageColumn[] = [];
    try {
      rows = store.querySqlSync(
        'PRAGMA table_info(' + table + ')');
      const nameIndex: number = rows.getColumnIndex('name');
      const typeIndex: number = rows.getColumnIndex('type');
      const primaryKeyIndex: number = rows.getColumnIndex('pk');
      if (nameIndex < 0 || typeIndex < 0 || primaryKeyIndex < 0) {
        throw new Error('RDB table_info shape unavailable');
      }
      while (rows.goToNextRow()) {
        result.push({
          name: rows.getString(nameIndex),
          sqlType: rows.getString(typeIndex).trim().toUpperCase(),
          primaryKey: rows.getLong(primaryKeyIndex) > 0
        });
      }
      return result;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }
  }

  static tableExists(store: relationalStore.RdbStore | null, table: string): boolean {
    if (!store) { throw new Error('RDB store unavailable'); }
    const rows: relationalStore.ResultSet = store.querySqlSync(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='" + table + "'");
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  private schemaCookie(store: relationalStore.RdbStore): number {
    const rows: relationalStore.ResultSet = store.querySqlSync('PRAGMA schema_version');
    try {
      const index: number = rows.getColumnIndex('schema_version');
      return index >= 0 && rows.goToFirstRow() ? rows.getLong(index) : -1;
    } finally {
      rows.close();
    }
  }

  private loadDdlFingerprint(store: relationalStore.RdbStore): void {
    this.liveColumns.clear();
    this.inspectedColumns = {};
    this.ddlFingerprint = '';
    if (store.version !== ACCOUNT_STORE_SCHEMA_VERSION) { return; }
    try {
      const cookie: number = this.schemaCookie(store);
      if (!Number.isSafeInteger(cookie) || cookie < 0) { return; }
      const rows: relationalStore.ResultSet = store.querySqlSync(
        'SELECT value FROM localmetadata WHERE key = ?', [DDL_FINGERPRINT_KEY]);
      let raw: string = '';
      try {
        if (rows.goToFirstRow()) { raw = rows.getString(rows.getColumnIndex('value')); }
      } finally {
        rows.close();
      }
      if (raw === '') { return; }
      const saved: StoreDdlFingerprint = JSON.parse(raw) as StoreDdlFingerprint;
      if (saved.schemaCookie !== cookie || saved.columns === null || typeof saved.columns !== 'object') { return; }
      const tables: string[] = Object.keys(saved.columns);
      const inspected: Record<string, string[]> = {};
      for (let i: number = 0; i < tables.length; i++) {
        const name: string = tables[i];
        const columns: string[] = saved.columns[name];
        if (!/^[a-z][a-z0-9_]*$/.test(name) || !Array.isArray(columns) ||
          columns.some((column: string): boolean => !/^[a-z][a-z0-9_]*$/.test(column))) { return; }
        inspected[name] = columns;
      }
      this.inspectedColumns = inspected;
      this.ddlFingerprint = raw;
    } catch (_unavailable) {
      // A fresh database, unreadable marker or unavailable PRAGMA uses normal column checks.
    }
  }

  private async prepareLocalQueryIndexes(store: relationalStore.RdbStore): Promise<void> {
    for (let i: number = 0; i < LOCAL_QUERY_INDEXES.length; i++) {
      try {
        // Ordinary indexes optimize this SQLite file without modifying cloud columns or constraints.
        await store.executeSql(LOCAL_QUERY_INDEXES[i]);
      } catch (_unavailable) {
        hilog.warn(0x0001, 'CloudSync', 'Optional SQLite query index unavailable');
      }
    }
  }

  private saveDdlFingerprint(store: relationalStore.RdbStore): void {
    if (store.version !== ACCOUNT_STORE_SCHEMA_VERSION) { return; }
    try {
      const schemaCookie: number = this.schemaCookie(store);
      if (!Number.isSafeInteger(schemaCookie) || schemaCookie < 0) { return; }
      const record: StoreDdlFingerprint = { schemaCookie, columns: this.inspectedColumns };
      const value: string = JSON.stringify(record);
      if (this.ddlFingerprint === value) { return; }
      const bucket: relationalStore.ValuesBucket = { key: DDL_FINGERPRINT_KEY, value, updatedat: Date.now() };
      if (!rdbInsertSucceeded(store.insertSync('localmetadata', bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        hilog.warn(0x0001, 'CloudSync', 'SQLite column fingerprint was not saved');
      }
    } catch (_unavailable) {
      hilog.warn(0x0001, 'CloudSync', 'SQLite column fingerprint was not saved');
    }
  }

  private async ensureColumn(table: string, columnDefinition: string): Promise<void> {
    if (!this.store) { throw new Error('RDB store unavailable'); }
    const separator: number = columnDefinition.indexOf(' ');
    const column: string = separator < 0
      ? columnDefinition : columnDefinition.substring(0, separator);
    if (column.length === 0) { throw new Error('empty schema column'); }
    const inspected: string[] = this.inspectedColumns[table] ?? [];
    if (inspected.indexOf(column) >= 0) { return; }
    let columns: string[] | undefined = this.liveColumns.get(table);
    if (columns === undefined) {
      this.schemaStep = 'ensureColumn:PRAGMA:' + table;
      columns = RdbScopeSchema.tableColumns(this.store, table);
      this.liveColumns.set(table, columns);
    }
    if (columns.indexOf(column) < 0) {
      this.schemaStep = 'ensureColumn:ALTER:' + table + '.' + column;
      await this.store.executeSql('ALTER TABLE ' + table + ' ADD COLUMN ' + columnDefinition);
      columns.push(column);
    }
    inspected.push(column);
    this.inspectedColumns[table] = inspected;
  }

  private async ensureMoonlightColumns(table: string,
    expected: MoonlightStorageColumn[]): Promise<void> {
    const actualNames: string[] = RdbScopeSchema.tableColumns(this.store, table);
    for (let i = 0; i < expected.length; i++) {
      if (actualNames.indexOf(expected[i].name) >= 0) { continue; }
      if (expected[i].primaryKey) {
        throw new Error('Moonlight legacy table is missing primary key ' +
          table + '.' + expected[i].name);
      }
      await this.ensureColumn(table,
        expected[i].name + ' ' + expected[i].sqlType);
    }
  }

  private rustDeskTunnelTableSchema(table: string): RustDeskTunnelColumn[] {
    const columns: MoonlightStorageColumn[] = RdbScopeSchema.tableSchema(this.store, table);
    const result: RustDeskTunnelColumn[] = [];
    for (let i = 0; i < columns.length; i++) {
      result.push({ name: columns[i].name, sqlType: columns[i].sqlType, primaryKey: columns[i].primaryKey });
    }
    return result;
  }

  private rustDeskTerminalPinTableSchema(): RustDeskTerminalPinColumn[] {
    const columns: MoonlightStorageColumn[] = RdbScopeSchema.tableSchema(this.store, RUSTDESK_TERMINAL_PEERS_TABLE);
    const result: RustDeskTerminalPinColumn[] = [];
    for (let i = 0; i < columns.length; i++) {
      result.push({ name: columns[i].name, sqlType: columns[i].sqlType, primaryKey: columns[i].primaryKey });
    }
    return result;
  }

  private async ensureRustDeskTunnelColumns(table: string, expected: RustDeskTunnelColumn[]): Promise<void> {
    const actualNames: string[] = RdbScopeSchema.tableColumns(this.store, table);
    for (let i = 0; i < expected.length; i++) {
      if (actualNames.indexOf(expected[i].name) >= 0) { continue; }
      if (expected[i].primaryKey) {
        throw new Error('RustDesk tunnel table is missing primary key ' + table + '.' + expected[i].name);
      }
      await this.ensureColumn(table, expected[i].name + ' ' + expected[i].sqlType);
    }
  }

  static writeMoonlightSchemaReceipt(store: relationalStore.RdbStore | null,
    lease: AccountSessionLease | null): boolean {
    if (store === null || lease === null) { return false; }
    const now: number = Date.now();
    const receiptId: string = MOONLIGHT_SCHEMA_MIGRATION_ID + ':' +
      lease.ownerScopeId;
    const sourceFingerprint: string =
      moonlightStorageSchemaFingerprint();
    const bucket: relationalStore.ValuesBucket = {
      id: receiptId,
      migrationid: MOONLIGHT_SCHEMA_MIGRATION_ID,
      sourcestore: lease.storeIdentity,
      sourcefingerprint: sourceFingerprint,
      targetowner: lease.ownerScopeId,
      targetstore: lease.storeIdentity,
      status: 'completed',
      countsjson: '{"cloudColumns":19,"localColumns":20,"cacheColumns":16}',
      errordetail: '',
      startedat: now,
      updatedat: now,
      completedat: now
    };
    let rows: relationalStore.ResultSet | null = null;
    try {
      if (!rdbInsertSucceeded(store.insertSync(
        MIGRATION_RECEIPT_TABLE, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        return false;
      }
      const predicates = new relationalStore.RdbPredicates(
        MIGRATION_RECEIPT_TABLE);
      predicates.equalTo('id', receiptId);
      rows = store.querySync(predicates);
      if (!rows.goToFirstRow()) { return false; }
      return rows.getString(rows.getColumnIndex('migrationid')) ===
          MOONLIGHT_SCHEMA_MIGRATION_ID &&
        rows.getString(rows.getColumnIndex('sourcefingerprint')) ===
          sourceFingerprint &&
        rows.getString(rows.getColumnIndex('targetowner')) ===
          lease.ownerScopeId &&
        rows.getString(rows.getColumnIndex('targetstore')) ===
          lease.storeIdentity &&
        rows.getString(rows.getColumnIndex('status')) === 'completed';
    } catch (_error) {
      return false;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }
  }

  /** Retain the current version until every required schema step succeeds. */
  async createTables(metadata: RdbScopeSchemaMetadata): Promise<void> {
    const schemaStartedAt: number = Date.now();
    recordDiagnosticEvent('data.local_store', 'local_store_schema', 'started',
      0, this.scopeGeneration);
    if (!this.store) {
      recordDiagnosticEvent('data.local_store', 'local_store_schema', 'skipped',
        0, this.scopeGeneration, -1,
        Math.max(0, Date.now() - schemaStartedAt));
      return;
    }
    const currentVersion: number = this.store.version;
    let moonlightCloudTableReady: boolean = false;
    let moonlightLocalTableReady: boolean = false;
    let moonlightAppCacheTableReady: boolean = false;
    if (currentVersion > ACCOUNT_STORE_SCHEMA_VERSION) {
      // A newer app may have added columns or tables that this build does not
      // understand. Opening the RDB read/write against the known column subset
      // is forward-compatible; mutating its schema or registering it to cloud
      // is not. Preserve every row and run this physical store local-only.
      this.forwardCompatibleSchemaLocalOnly = true;
      this.moonlightStorageReady = false;
      this.rustDeskTunnelStorageReady = false;
      this.rustDeskTerminalPinStorageReady = false;
      this.moonlightSchemaReceiptReady = false;
      this.moonlightCloudRegistrationError =
        'newer local schema preserved without cloud registration';
      hilog.warn(0x0001, 'CloudSync',
        '检测到更高版本数据结构 version=' +
        currentVersion.toString() +
        '；保留数据并以本地兼容模式打开');
      recordDiagnosticEvent('data.local_store', 'local_store_schema', 'succeeded',
        0, this.scopeGeneration, currentVersion,
        Math.max(0, Date.now() - schemaStartedAt));
      return;
    }
    // 平台约束（已真机验证）: OpenHarmony RDB 服务在 beginTransaction() 内执行
    // DDL (CREATE/ALTER) 不会物化表, 后续 ALTER 报 14800021 "no such table"。
    // 因此 schema 迁移不包手动事务; 所有 DDL 均幂等 (IF NOT EXISTS + 列检测),
    // 中途失败重跑可自愈, 不再依赖事务回滚保证原子性。
    try {
      this.loadDdlFingerprint(this.store);
      this.schemaStep = 'create:remotehosts';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS remotehosts (
          id TEXT PRIMARY KEY,
          userid TEXT,
          label TEXT,
          protocol TEXT,
          host TEXT,
          port INTEGER,
          username TEXT,
          password TEXT,
          passward TEXT,
          customhostname TEXT,
          sshusekey INTEGER,
          sshkeypath TEXT,
          sshkeydata TEXT,
          sshkeypassphrase TEXT,
          sshkeyid TEXT,
          sshhostkeyalgorithm TEXT,
          sshhostkeyfingerprintsha256 TEXT,
          sshhostkeyrawbase64 TEXT,
          sshhostkeytrustedat INTEGER,
          sshhostkeytrustmode INTEGER,
          rdpcertificatefingerprintsha256 TEXT,
          rdpcertificatesubject TEXT,
          rdpcertificateissuer TEXT,
          rdpcertificatecommonname TEXT,
          rdpcertificatenotbeforems INTEGER,
          rdpcertificatenotafterms INTEGER,
          rdpcertificatetrustedat INTEGER,
          rdpcertificatetrustmode INTEGER,
          rdpcertificateallowuntrustedroot INTEGER,
          rdpcertificateallowhostmismatch INTEGER,
          rdpcertificaterouteidentity TEXT,
          rdpgatewaycertificatefingerprintsha256 TEXT,
          rdpgatewaycertificatesubject TEXT,
          rdpgatewaycertificateissuer TEXT,
          rdpgatewaycertificatecommonname TEXT,
          rdpgatewaycertificatenotbeforems INTEGER,
          rdpgatewaycertificatenotafterms INTEGER,
          rdpgatewaycertificatetrustedat INTEGER,
          rdpgatewaycertificatetrustmode INTEGER,
          rdpgatewaycertificateallowuntrustedroot INTEGER,
          rdpgatewaycertificateallowhostmismatch INTEGER,
          rdpgatewaycertificaterouteidentity TEXT,
          proxyhost TEXT,
          proxyport INTEGER,
          proxyusername TEXT,
          gatewayhost TEXT,
          gatewayport INTEGER,
          displayconfig TEXT,
          locked INTEGER,
          locktype INTEGER,
          isfavorite INTEGER,
          groupid TEXT,
          sortorder INTEGER,
          icon TEXT,
          lastconnected INTEGER,
          lasthealth INTEGER,
          lastlatency INTEGER,
          syncversion INTEGER,
          rustdeskrelayid TEXT,
          rustdeskaccountid TEXT,
          rustdeskpasswordmode INTEGER,
          rustdeskauthmode TEXT,
          rustdeskdirectenabled INTEGER,
          rustdeskdirecthost TEXT,
          rustdeskdirectport INTEGER,
          rdpcredentialid TEXT,
          sourcetype TEXT,
          rustdeskproaccountid TEXT,
          rustdeskpropeerid TEXT,
          rustdeskproplatform TEXT,
          rustdeskpromanaged INTEGER,
          rustdeskprolastseenat INTEGER,
          rustdeskprosyncerror TEXT,
          createdat INTEGER,
          updatedat INTEGER
        )
      `);
      await this.ensureColumn('remotehosts', 'sshkeypassphrase TEXT');
      await this.ensureColumn('remotehosts', 'sshkeyid TEXT');
      // 迁移: T-210 SSH host key trust 字段 (2026-06-23)
      const hostKeyCols: string[] = [
        'sshhostkeyalgorithm TEXT',
        'sshhostkeyfingerprintsha256 TEXT',
        'sshhostkeyrawbase64 TEXT',
        'sshhostkeytrustedat INTEGER',
        'sshhostkeytrustmode INTEGER',
        'rdpcertificatefingerprintsha256 TEXT',
        'rdpcertificatesubject TEXT',
        'rdpcertificateissuer TEXT',
        'rdpcertificatecommonname TEXT',
        'rdpcertificatenotbeforems INTEGER',
        'rdpcertificatenotafterms INTEGER',
        'rdpcertificatetrustedat INTEGER',
        'rdpcertificatetrustmode INTEGER',
        'rdpcertificateallowuntrustedroot INTEGER',
        'rdpcertificateallowhostmismatch INTEGER',
        'rdpcertificaterouteidentity TEXT',
        'rdpgatewaycertificatefingerprintsha256 TEXT',
        'rdpgatewaycertificatesubject TEXT',
        'rdpgatewaycertificateissuer TEXT',
        'rdpgatewaycertificatecommonname TEXT',
        'rdpgatewaycertificatenotbeforems INTEGER',
        'rdpgatewaycertificatenotafterms INTEGER',
        'rdpgatewaycertificatetrustedat INTEGER',
        'rdpgatewaycertificatetrustmode INTEGER',
        'rdpgatewaycertificateallowuntrustedroot INTEGER',
        'rdpgatewaycertificateallowhostmismatch INTEGER',
        'rdpgatewaycertificaterouteidentity TEXT'
      ];
      for (const colDef of hostKeyCols) {
        await this.ensureColumn('remotehosts', colDef);
      }
      this.schemaStep = 'create:rdpcredentials';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS rdpcredentials (
          id TEXT PRIMARY KEY,
          userid TEXT,
          label TEXT,
          username TEXT,
          password TEXT,
          createdat INTEGER,
          updatedat INTEGER
        )
      `);
      await this.ensureColumn('rdpcredentials', 'userid TEXT');
      this.schemaStep = 'create:sshkeys';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS sshkeys (
          id TEXT PRIMARY KEY,
          userid TEXT,
          label TEXT,
          keytype INTEGER,
          publickey TEXT,
          privatekey TEXT,
          fingerprint TEXT,
          comment TEXT,
          locked INTEGER,
          locktype INTEGER,
          syncversion INTEGER,
          createdat INTEGER,
          updatedat INTEGER,
          formatversion INTEGER,
          privatekeyencrypted INTEGER
        )
      `);
      await this.ensureColumn('sshkeys', 'formatversion INTEGER');
      await this.ensureColumn('sshkeys', 'privatekeyencrypted INTEGER');
      this.schemaStep = 'create:totpentries';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS totpentries (
          id TEXT PRIMARY KEY,
          userid TEXT,
          issuer TEXT,
          account TEXT,
          displayname TEXT,
          secret TEXT,
          algorithm INTEGER,
          digits INTEGER,
          period INTEGER,
          iconurl TEXT,
          locked INTEGER,
          locktype INTEGER,
          syncversion INTEGER,
          createdat INTEGER,
          updatedat INTEGER
        )
      `);
      await this.ensureColumn('totpentries', 'displayname TEXT');
      // 密码学参数表 (盐值+验证器, 云同步以实现跨设备解密)
      this.schemaStep = 'create:cryptoparams';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS cryptoparams (
          id TEXT PRIMARY KEY,
          key TEXT,
          value TEXT
        )
      `);
      this.schemaStep = 'create:usersettings';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS usersettings (
          id TEXT PRIMARY KEY,
          userid TEXT,
          key TEXT,
          value TEXT,
          payload TEXT,
          schemaversion INTEGER,
          updatedat INTEGER
        )
      `);
      await this.ensureColumn('remotehosts', 'passward TEXT');
      await this.ensureColumn('usersettings', 'payload TEXT');
      await this.ensureColumn('usersettings', 'schemaversion INTEGER');
      // RustDesk 中继服务器配置表 (本地缓存, 云同步通过 cryptoparams)
      this.schemaStep = 'create:rustdeskrelays';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS rustdeskrelays (
          id TEXT PRIMARY KEY,
          userid TEXT,
          idserver TEXT,
          idserverport INTEGER,
          relayserver TEXT,
          relayport INTEGER,
          apiserver TEXT,
          apiusername TEXT,
          apipassword TEXT,
          key TEXT,
          healthstatus TEXT,
          healthlatency INTEGER,
          healthcheckedat INTEGER,
          apiloginstatus TEXT,
          accountsjson TEXT,
          syncversion INTEGER,
          createdat INTEGER,
          updatedat INTEGER
        )
      `);
      // VNC owns exactly one cloud table. Logical settings, hosts, gateways,
      // secrets and trust rows are separated by recordtype; no existing protocol
      // table is extended with VNC-specific fields.
      this.schemaStep = 'create:' + VNC_CLOUD_TABLE;
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS ${VNC_CLOUD_TABLE} (
          id TEXT PRIMARY KEY,
          userid TEXT,
          recordtype TEXT,
          ownerid TEXT,
          ownertype TEXT,
          secretkind TEXT,
          payload TEXT,
          ciphertext TEXT,
          envelopeversion INTEGER,
          cryptoversion INTEGER,
          keyversion INTEGER,
          aadversion INTEGER,
          payloadhashsha256 TEXT,
          syncversion INTEGER,
          schemaversion INTEGER,
          resetepoch INTEGER,
          createdat INTEGER,
          updatedat INTEGER,
          deletedat INTEGER
        )
      `);
      // P2-9: Create localmetadata BEFORE VNC rename migration so readLocalMetadataStrict /
      // writeLocalMetadata never hit "no such table: localmetadata" on a fresh or legacy DB.
      this.schemaStep = 'create:localmetadata';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS localmetadata (
          key TEXT PRIMARY KEY,
          value TEXT,
          updatedat INTEGER
        )
      `);
      // One-time rename migration: old `vncrecord` rows (created before the
      // AGC cloud table was recreated with a primary key) move into the new
      // table name. Use explicit VNC_RECORD_COLUMNS instead of SELECT * to stay
      // immune to column-order differences across releases (P2-9).
      try {
        if (RdbScopeSchema.tableExists(this.store, LEGACY_VNC_CLOUD_RECORD_TABLE)) {
          if (metadata.readLocalMetadataStrict(
            VNC_CLOUD_TABLE_RENAME_KEY) !== '1') {
            this.schemaStep = 'migrate:' + VNC_CLOUD_TABLE;
            const explicitVncCols: string = VNC_RECORD_COLUMNS.join(', ');
            await this.store.executeSql(
              'INSERT OR IGNORE INTO ' + VNC_CLOUD_TABLE +
              ' (' + explicitVncCols + ') SELECT ' + explicitVncCols +
              ' FROM ' + LEGACY_VNC_CLOUD_RECORD_TABLE);
            if (!metadata.writeLocalMetadata(
              VNC_CLOUD_TABLE_RENAME_KEY, '1')) {
              throw new Error(
                'VNC cloud table rename marker write failed');
            }
          }
        }
      } catch (vncRenameError) {
        // The old table is copy-only input and is never deleted here. Keep all
        // non-VNC data available and retry the idempotent VNC copy later.
        hilog.warn(0x0001, 'CloudSync',
          'VNC旧表重命名迁移已延后，源表保持不变: ' +
          safeError(vncRenameError));
      }
      await this.ensureColumn('rustdeskrelays', 'accountsjson TEXT');
      await this.ensureColumn('rustdeskrelays', 'updatedat INTEGER');
      await this.ensureColumn('remotehosts', 'rustdeskrelayid TEXT');
      await this.ensureColumn('remotehosts', 'rustdeskaccountid TEXT');
      await this.ensureColumn('remotehosts', 'rustdeskpasswordmode INTEGER');
      // 迁移: RustDesk 直连字段 (2026-06-23 引入, 旧库/新库都必须与 hostToBucket 对齐)
      const rustDeskDirectCols: string[] = [
        'rustdeskdirectenabled INTEGER',
        'rustdeskdirecthost TEXT',
        'rustdeskdirectport INTEGER'
      ];
      for (const colDef of rustDeskDirectCols) {
        await this.ensureColumn('remotehosts', colDef);
      }
      await this.ensureColumn('remotehosts', 'rdpcredentialid TEXT');
      await this.ensureColumn('remotehosts', 'rustdeskauthmode TEXT');
      const rustDeskProCols: string[] = [
        'sourcetype TEXT',
        'rustdeskproaccountid TEXT',
        'rustdeskpropeerid TEXT',
        'rustdeskproplatform TEXT',
        'rustdeskpromanaged INTEGER',
        'rustdeskprolastseenat INTEGER',
        'rustdeskprosyncerror TEXT'
      ];
      for (const colDef of rustDeskProCols) {
        await this.ensureColumn('remotehosts', colDef);
      }
      // 本地扩展表不参与 setDistributedTables；它保存云表没有的字段。
      this.schemaStep = 'create:localextensions';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS localextensions (
          id TEXT PRIMARY KEY,
          tablename TEXT,
          recordid TEXT,
          payload TEXT,
          updatedat INTEGER
        )
      `);
      // Device-local recovery state. These tables are never registered as cloud
      // tables, so the existing Huawei schema remains unchanged.
      this.schemaStep = 'create:localmutationjournal';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS localmutationjournal (
          id TEXT PRIMARY KEY,
          tablename TEXT,
          recordid TEXT,
          operation TEXT,
          revision INTEGER,
          createdat INTEGER,
          updatedat INTEGER
        )
      `);
      this.schemaStep = 'create:migrationreceipts';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS migrationreceipts (
          id TEXT PRIMARY KEY,
          migrationid TEXT,
          sourcestore TEXT,
          sourcefingerprint TEXT,
          targetowner TEXT,
          targetstore TEXT,
          status TEXT,
          countsjson TEXT,
          errordetail TEXT,
          startedat INTEGER,
          updatedat INTEGER,
          completedat INTEGER
        )
      `);
      this.schemaStep = 'create:migrationquarantine';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS migrationquarantine (
          id TEXT PRIMARY KEY,
          migrationid TEXT,
          tablename TEXT,
          recordid TEXT,
          reason TEXT,
          payloadhashsha256 TEXT,
          payloadciphertext TEXT,
          redactedsummary TEXT,
          createdat INTEGER
        )
      `);
      // Moonlight gets one optional distributed envelope table, one permanently
      // local source-of-truth overlay, and one rebuildable local cache. Only the
      // first table may be registered, and its registration is isolated from
      // the already-deployed eight-table baseline.
      this.moonlightStorageReady = false;
      try {
        if (!moonlightStorageSchemaContractIsExact()) {
          throw new Error('Moonlight in-memory schema contract mismatch');
        }
        this.schemaStep = 'create:' + MOONLIGHT_CLOUD_TABLE;
        await this.store.executeSql(moonlightCloudTableCreateSql());
        this.schemaStep = 'create:' + MOONLIGHT_LOCAL_TABLE;
        await this.store.executeSql(moonlightLocalTableCreateSql());
        this.schemaStep = 'create:' + MOONLIGHT_APP_CACHE_TABLE;
        await this.store.executeSql(moonlightAppCacheTableCreateSql());
        this.schemaStep = 'repair:' + MOONLIGHT_CLOUD_TABLE;
        await this.ensureMoonlightColumns(
          MOONLIGHT_CLOUD_TABLE, MOONLIGHT_RECORD_SCHEMA);
        this.schemaStep = 'repair:' + MOONLIGHT_LOCAL_TABLE;
        await this.ensureMoonlightColumns(
          MOONLIGHT_LOCAL_TABLE, MOONLIGHT_LOCAL_RECORD_SCHEMA);
        this.schemaStep = 'repair:' + MOONLIGHT_APP_CACHE_TABLE;
        await this.ensureMoonlightColumns(
          MOONLIGHT_APP_CACHE_TABLE, MOONLIGHT_APP_CACHE_SCHEMA);
        this.schemaStep = 'verify:moonlight-schema';
        moonlightCloudTableReady = moonlightStorageSchemaIsCompatible(
          RdbScopeSchema.tableSchema(this.store, MOONLIGHT_CLOUD_TABLE), MOONLIGHT_RECORD_SCHEMA);
        moonlightLocalTableReady = moonlightStorageSchemaIsCompatible(
          RdbScopeSchema.tableSchema(this.store, MOONLIGHT_LOCAL_TABLE), MOONLIGHT_LOCAL_RECORD_SCHEMA);
        moonlightAppCacheTableReady = moonlightStorageSchemaIsCompatible(
          RdbScopeSchema.tableSchema(this.store, MOONLIGHT_APP_CACHE_TABLE), MOONLIGHT_APP_CACHE_SCHEMA);
        if (!moonlightCloudTableReady || !moonlightLocalTableReady ||
            !moonlightAppCacheTableReady) {
          throw new Error(
            'Moonlight table is missing a required v1 column/type/primary-key contract');
        }
        this.moonlightStorageReady = true;
        this.moonlightCloudRegistrationError = '';
      } catch (moonlightSchemaError) {
        // Moonlight is an additive v5 feature. Keep the v4 owner data and its
        // eight cloud registrations operational if a prerelease Moonlight table
        // has an incompatible shape or this optional DDL cannot be admitted.
        this.moonlightStorageReady = false;
        this.moonlightSchemaReceiptReady = false;
        this.moonlightCloudRegistrationError =
          'Moonlight local schema unavailable: ' +
          DataCrypto.errDetail(moonlightSchemaError);
        hilog.error(0x0001, 'CloudSync',
          'Moonlight optional schema isolated; legacy account data remains usable');
      }
      // Device-local VNC rows never enter setDistributedTables. They are used
      // for non-syncable caches and local key/trust mirrors only.
      this.schemaStep = 'create:vnclocalrecords';
      await this.store.executeSql(`
        CREATE TABLE IF NOT EXISTS vnclocalrecords (
          id TEXT PRIMARY KEY,
          userid TEXT,
          recordtype TEXT,
          ownerid TEXT,
          ownertype TEXT,
          secretkind TEXT,
          payload TEXT,
          ciphertext TEXT,
          envelopeversion INTEGER,
          cryptoversion INTEGER,
          keyversion INTEGER,
          aadversion INTEGER,
          payloadhashsha256 TEXT,
          syncversion INTEGER,
          schemaversion INTEGER,
          resetepoch INTEGER,
          createdat INTEGER,
          updatedat INTEGER,
          deletedat INTEGER,
          localonly INTEGER
        )
      `);
      // SSH over RustDesk: two device-local tables: never in setDistributedTables, the backup
      // tables, the device-import list or any cloud table. Idempotent DDL, no schema-version change, so an older
      // build keeps the store in normal mode and never sees them. A failure here hides the feature and nothing else.
      this.rustDeskTunnelStorageReady = false;
      try {
        this.schemaStep = 'create:' + RUSTDESK_TUNNEL_HOSTS_TABLE;
        await this.store.executeSql(rustDeskTunnelHostsCreateSql());
        this.schemaStep = 'create:' + RUSTDESK_TUNNEL_SECRETS_TABLE;
        await this.store.executeSql(rustDeskTunnelSecretsCreateSql());
        this.schemaStep = 'repair:' + RUSTDESK_TUNNEL_HOSTS_TABLE;
        await this.ensureRustDeskTunnelColumns(RUSTDESK_TUNNEL_HOSTS_TABLE, RUSTDESK_TUNNEL_HOST_COLUMNS);
        this.schemaStep = 'repair:' + RUSTDESK_TUNNEL_SECRETS_TABLE;
        await this.ensureRustDeskTunnelColumns(RUSTDESK_TUNNEL_SECRETS_TABLE, RUSTDESK_TUNNEL_SECRET_COLUMNS);
        this.schemaStep = 'verify:rustdesk-tunnel-schema';
        this.rustDeskTunnelStorageReady =
          rustDeskTunnelSchemaIsCompatible(this.rustDeskTunnelTableSchema(RUSTDESK_TUNNEL_HOSTS_TABLE),
            RUSTDESK_TUNNEL_HOST_COLUMNS) &&
          rustDeskTunnelSchemaIsCompatible(this.rustDeskTunnelTableSchema(RUSTDESK_TUNNEL_SECRETS_TABLE),
            RUSTDESK_TUNNEL_SECRET_COLUMNS);
      } catch (tunnelSchemaError) {
        this.rustDeskTunnelStorageReady = false;
        hilog.error(0x0001, 'CloudSync',
          'RustDesk tunnel local tables isolated; every other store is unaffected: ' +
          DataCrypto.errDetail(tunnelSchemaError));
      }
      // The native terminal's device identity records: one device-local table like the tunnel's, never in
      // setDistributedTables, the backup tables, the device-import list or any cloud table. Idempotent DDL, no
      // schema-version change. A failure here leaves every pin unreadable, which the terminal treats as "do not
      // connect" (never as a first use), and nothing else.
      this.rustDeskTerminalPinStorageReady = false;
      try {
        this.schemaStep = 'create:' + RUSTDESK_TERMINAL_PEERS_TABLE;
        await this.store.executeSql(rustDeskTerminalPeersCreateSql());
        this.schemaStep = 'verify:rustdesk-terminal-pin-schema';
        this.rustDeskTerminalPinStorageReady =
          rustDeskTerminalPinSchemaIsCompatible(this.rustDeskTerminalPinTableSchema(), RUSTDESK_TERMINAL_PEER_COLUMNS);
      } catch (terminalPinSchemaError) {
        this.rustDeskTerminalPinStorageReady = false;
        hilog.error(0x0001, 'CloudSync',
          'RustDesk terminal pin table isolated; every other store is unaffected: ' +
          DataCrypto.errDetail(terminalPinSchemaError));
      }
      // Version 5 is a completion receipt, not merely evidence that the three
      // idempotent CREATE statements were attempted. A v4 install keeps its
      // version and all core data if any optional table/shape/receipt step
      // fails; the next start retries without DROP/DELETE/ALTER.
      if (this.moonlightStorageReady) {
        this.schemaStep = 'receipt:moonlight-schema';
        this.moonlightSchemaReceiptReady =
          RdbScopeSchema.writeMoonlightSchemaReceipt(this.store, this.currentLease);
      }
      const completedVersion: number =
        moonlightOwnerStoreVersionAfterMigration(
          currentVersion,
          moonlightCloudTableReady,
          moonlightLocalTableReady,
          moonlightAppCacheTableReady,
          this.moonlightSchemaReceiptReady);
      if (completedVersion > currentVersion) {
        this.schemaStep = 'setVersion';
        this.store.version = completedVersion;
      } else if (completedVersion === ACCOUNT_STORE_SCHEMA_VERSION &&
          this.moonlightStorageReady &&
          this.moonlightSchemaReceiptReady) {
        this.schemaStep = 'versionReady';
      } else {
        this.schemaStep = 'preserveVersion';
        hilog.warn(0x0001, 'CloudSync',
          'Moonlight v5 schema incomplete; preserved owner-store version=' +
          currentVersion.toString());
      }
      await this.prepareLocalQueryIndexes(this.store);
      this.saveDdlFingerprint(this.store);
      recordDiagnosticEvent('data.local_store', 'local_store_schema', 'succeeded',
        0, this.scopeGeneration,
        this.store === null ? -1 : this.store.version,
        Math.max(0, Date.now() - schemaStartedAt));
    } catch (err) {
      const detail: string = DataCrypto.errDetail(err);
      hilog.error(0x0001, 'CloudSync',
        'createTables failed at step[' + this.schemaStep + ']: ' + detail);
      recordDiagnosticEvent('data.local_store', 'local_store_schema', 'failed',
        0, this.scopeGeneration, -1,
        Math.max(0, Date.now() - schemaStartedAt));
      throw new Error('schema migration failed at step[' + this.schemaStep + ']: ' + detail);
    }
  }
}
