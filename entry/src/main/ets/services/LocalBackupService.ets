import { LiteModeStore } from './lite/LiteModeStore';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { picker, fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  CloudStore,
  PortableBackupSnapshot
} from './CloudStore';
import { CloudSyncCoordinator } from './CloudSyncCoordinator';
import { PortableSecretOpener, PortableSecretTranscodeTally } from './BackupManifestV3';
import {
  adaptLocalBackupDocumentForRestore,
  openPortableRestoreSecrets,
  createLocalBackupDocument,
  createLocalBackupRestorePreview,
  LocalBackupDocument,
  LocalBackupValidation,
  localBackupValidationStageCode,
  LOCAL_BACKUP_MAX_BYTES,
  localBackupBytesSha256,
  localBackupDigestHex,
  localBackupSha256,
  portableBackupScopeLeaseAllowed,
  PortableBackupRestorePlan,
  validateLocalBackupDocumentDetailed,
  validateLocalBackupValue
} from './LocalBackupPolicy';
import {
  BackupRestorePreview,
  BackupSensitivityMode
} from './BackupManifestV3';
import {
  backupCryptoContractFromRows,
  backupResetEpochFromRows
} from './BackupCryptoContractPolicy';
import { BoundedDocumentIo, BoundedDocumentIoCode } from './BoundedDocumentIo';
import {
  portableBackupExportAllowed,
  portableBackupRestoreAllowed
} from './CloudLifecycleSafetyPolicy';
import {
  AccountSessionLease, accountSessionLeaseEquals, cloneAccountSessionLease
} from './AccountScopePolicy';
import { CloudMetadataReadResult } from './CloudMetadataSafetyPolicy';
import {
  createLocalBackupRestoreReceipt,
  finishLocalBackupRestoreItems,
  LocalBackupRestoreFence,
  LocalBackupRestoreOutcome,
  LocalBackupRestoreReason,
  LocalBackupRestoreReceipt,
  LocalBackupRestoreSection,
  LocalBackupRestoreSectionResult,
  LocalBackupRestoreSectionState,
  localBackupRestoreCurrentSection,
  localBackupRestoreReceiptPending,
  localBackupRestoreSectionPending,
  localBackupRestoreSectionResult,
  parseLocalBackupRestoreReceipt,
  rejectLocalBackupRestoreItem
} from './LocalBackupRestoreReceipt';
import { readRestorePreference, writeRestorePreference } from './LocalBackupRestorePreferences';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import {
  DecryptedSshProductivityBackupPayload,
  LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_FIELD,
  LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_RECORD,
  LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_TABLE,
  LocalBackupAuxV1,
  LocalBackupSshAuxV1,
  PENDING_SSH_PRODUCTIVITY_AUX_PREFS,
  PendingEncryptedSshProductivityRestore,
  PendingSshProductivityConsumer,
  PendingSshProductivityQueue,
  PendingSshProductivityQueueAppend,
  PendingSshProductivityQueueRecord,
  appendPendingSshProductivityQueue,
  inspectPendingSshProductivityQueue,
  parseDecryptedSshProductivityBackupPayload,
  pendingScopedSshProductivityAuxKey,
  pendingSshProductivityAuxKey,
  pendingSshProductivityHasReceipt,
  serializePendingSshProductivityQueueRecords,
  stripSshProxyProfileHostKeyTrustForRestore
} from './LocalBackupAuxPolicy';
import { SshSnippetV1, SshStartupCommandV1 } from './ssh/productivity/SshProductivityPolicy';
import { DataCrypto } from './DataCrypto';
import { SshProxyProfileStore } from './SshProxyProfileStore';
import { SshForwardingProfileStore } from './SshForwardingProfileStore';
import { SshForwardingProfile } from './SshForwardingPolicy';
import { SshProxyProfileV1, serializeSshProxyProfiles } from './SshProxyProfilePolicy';
import { SshProductivityRestoreResult, SshProductivityStore } from './ssh/productivity/SshProductivityStore';
import { t } from './i18n/I18nService';
import { SystemTransferFiles, SystemTransferStage } from './SystemTransferFiles';
import {
  checkSystemTransferSnapshot,
  SYSTEM_TRANSFER_ENABLED,
  SYSTEM_TRANSFER_VERSION,
  SystemTransferMeta,
  systemTransferRefreshDue
} from './SystemTransferPolicy';

interface BackupFileDigest {
  code: BoundedDocumentIoCode;
  hex: string;
}

const BACKUP_DIGEST_CHUNK_BYTES: number = 256 * 1024;

interface LocalBackupSelection {
  revision: number;
  document: LocalBackupDocument;
  documentFingerprint: string;
  fileDigest: string;
  sourceUri: string;
  operationNonce: string;
  lease: AccountSessionLease;
}

interface LocalBackupReceiptSnapshot {
  receipt: LocalBackupRestoreReceipt;
  persistedText: string;
  lease: AccountSessionLease;
}

function receiptMatchesOperation(receipt: LocalBackupRestoreReceipt, id: string, sequence: number, series: string): boolean {
  return receipt.operationId === id && (receipt.operationSequence ?? 0) === sequence &&
    (receipt.operationSeriesId ?? receipt.operationId) === series;
}

function sectionRetry(section: LocalBackupRestoreSection, reason: LocalBackupRestoreReason = 'storage'):
  LocalBackupRestoreSectionResult {
  return localBackupRestoreSectionResult(section, 'retry', 0, 0, 0, reason);
}

export class LocalBackupService {
  private static instance: LocalBackupService;
  private readonly cloud: CloudStore = CloudStore.getInstance();
  private lastErrorCode: BoundedDocumentIoCode | 'cancelled' | 'invalid_backup' |
    'unsafe_legacy_backup' | 'snapshot_failed' | 'owner_mismatch' |
    'local_scope_required' | 'export_self_check_failed' | 'backup_newer_version' |
    'selection_expired' | 'restore_failed' = 'cancelled';
  /** Failed validation stage of the last export self-check or selected file. */
  private lastErrorStage: string = '';
  /** Format version declared by the last rejected file, 0 when unknown. */
  private lastErrorVersion: number = 0;
  private selectedPreview: BackupRestorePreview | null = null;
  private selectionRevision: number = 0;
  private selection: LocalBackupSelection | null = null;

  static getInstance(): LocalBackupService {
    if (!LocalBackupService.instance) { LocalBackupService.instance = new LocalBackupService(); }
    return LocalBackupService.instance;
  }

  getLastErrorMessage(): string {
    if (this.lastErrorCode === 'cancelled') { return t('cloud_backup.localbackupservice.2269af', undefined, '未选择备份文件'); }
    if (this.lastErrorCode === 'empty') { return t('cloud_backup.localbackupservice.747e58', undefined, '备份文件为空'); }
    if (this.lastErrorCode === 'too_large') { return t('cloud_backup.localbackupservice.1949c6', undefined, '备份文件过大'); }
    if (this.lastErrorCode === 'short_read') { return t('cloud_backup.localbackupservice.915074', undefined, '备份文件读取不完整，请重新选择'); }
    if (this.lastErrorCode === 'short_write') { return t('cloud_backup.localbackupservice.48e5fc', undefined, '备份文件写入不完整，请更换保存位置后重试'); }
    if (this.lastErrorCode === 'invalid_backup') {
      if (this.lastErrorStage === 'json' || this.lastErrorStage === 'shape') {
        return t('cloud_backup.localbackupservice.8c6b60', undefined, '所选文件不是有效的 RemoteDesktop 备份文件');
      }
      if (this.lastErrorVersion === 1 || this.lastErrorVersion === 2) {
        // Old formats are canonicalized by today's code, so a mismatch is
        // more likely an unsupported early build than a damaged file.
        return t('cloud_backup.localbackupservice.f4d2ab', undefined, '该备份来自早期版本（v') + this.lastErrorVersion.toString() +
          t('cloud_backup.localbackupservice.bf0264', undefined, '），包含当前版本无法识别的内容，未写入任何数据（阶段 ') + this.lastErrorStage + t('cloud_backup.localbackupservice.4276a9', undefined, '）');
      }
      if (this.lastErrorStage === 'hash') { return t('cloud_backup.localbackupservice.9c73c9', undefined, '备份文件内容已被修改或损坏，完整性校验失败'); }
      if (this.lastErrorVersion === 3 && (this.lastErrorStage === 'inventory' ||
        this.lastErrorStage === 'columns' || this.lastErrorStage === 'extensions' ||
        this.lastErrorStage === 'manifest')) {
        // Unknown tables, columns or extension keys are what a newer app writes.
        return t('cloud_backup.localbackupservice.1dd809', undefined, '备份包含当前版本无法识别的数据，可能由更新版本的应用生成，请升级后再恢复；未写入任何数据（阶段 ') + this.lastErrorStage +
          t('cloud_backup.localbackupservice.d0bd15', undefined, '）');
      }
      return t('cloud_backup.localbackupservice.ce13f9', undefined, '备份文件未通过校验，未写入任何数据（阶段 ') + this.lastErrorStage + t('cloud_backup.localbackupservice.4276a9', undefined, '）');
    }
    if (this.lastErrorCode === 'backup_newer_version') {
      return t('cloud_backup.localbackupservice.bd3b4d', undefined, '该备份由更新版本的应用生成，请先升级应用后再恢复');
    }
    if (this.lastErrorCode === 'export_self_check_failed') {
      // The document was produced by this app from local data, so a failure
      // here is an app defect, not a problem with the chosen location.
      return t('cloud_backup.localbackupservice.e9ffcf', undefined, '备份生成后自检未通过，未保存任何文件。这是应用自身的问题，请导出诊断日志反馈（阶段 ') + this.lastErrorStage +
        t('cloud_backup.localbackupservice.22f7a2', undefined, '）');
    }
    if (this.lastErrorCode === 'snapshot_failed') {
      return t('cloud_backup.localbackupservice.def345', undefined, '无法读取一致的本地数据，未生成备份文件');
    }
    if (this.lastErrorCode === 'owner_mismatch') {
      return t('cloud_backup.localbackupservice.4693b3', undefined, '备份属于其他账号或其他本机数据，已拒绝导入');
    }
    if (this.lastErrorCode === 'local_scope_required') {
      return t('cloud_backup.localbackupservice.fba4c0', undefined, '本地数据尚未就绪，请重新进入应用后重试');
    }
    if (this.lastErrorCode === 'selection_expired') {
      return t('cloud_backup.localbackupservice.f0dbfe', undefined, '本地数据或备份内容已变化，请重新选择备份文件');
    }
    if (this.lastErrorCode === 'restore_failed') {
      return t('cloud_backup.localbackupservice.fbe72f', undefined, '恢复未完成；数据仍处于隔离状态，请重试或检查诊断信息');
    }
    if (this.lastErrorCode === 'unsafe_legacy_backup') {
      return t('cloud_backup.localbackupservice.e44b64', undefined, '旧版备份未按账号隔离敏感数据，安全备份升级完成前已暂停导出和覆盖恢复');
    }
    return t('cloud_backup.localbackupservice.abc3e0', undefined, '备份文件读写失败，请重试');
  }

  getSelectedPreview(): BackupRestorePreview | null {
    return this.selectedPreview;
  }

  async saveBackup(
    appVersion: string, stagingDirectory: string,
    sensitivityMode: BackupSensitivityMode = 'redacted'
  ): Promise<boolean> {
    hilog.info(0x0001, 'LocalBackupService',
      'backup export start mode=' + sensitivityMode);
    if (!portableBackupExportAllowed()) {
      this.lastErrorCode = 'unsafe_legacy_backup';
      hilog.error(0x0001, 'LocalBackupService',
        'backup export blocked code=' + this.lastErrorCode);
      return false;
    }
    const exportScope = this.cloud.currentScope();
    const exportLease: AccountSessionLease | null =
      this.cloud.currentAccountLease();
    if (!portableBackupScopeLeaseAllowed(exportScope, exportLease)) {
      this.lastErrorCode = 'local_scope_required';
      hilog.error(0x0001, 'LocalBackupService',
        'backup export blocked code=' + this.lastErrorCode);
      return false;
    }
    const now: number = Date.now();
    this.lastErrorStage = '';
    let snapshot: PortableBackupSnapshot;
    try {
      snapshot = this.cloud.createPortableBackupSnapshot();
    } catch (_e) {
      this.lastErrorCode = 'snapshot_failed';
      hilog.error(0x0001, 'LocalBackupService',
        'backup export snapshot failed');
      return false;
    }
    let document: LocalBackupDocument | null = null;
    try {
      const appContext = this.cloud.getAppContext();
      const auxBackup: LocalBackupAuxV1 | undefined =
        this.collectAuxBackupForExport(
          appContext, exportScope.ownerScopeId, snapshot, sensitivityMode);
      document = createLocalBackupDocument(
        snapshot.tables, now, appVersion, snapshot.extensions,
        snapshot.localTables, snapshot.accountScope,
        snapshot.rdbSchemaVersion, snapshot.sourceCryptoConfigured,
        sensitivityMode, auxBackup);
      if (LiteModeStore.getInstance().changed()) { document.liteMode = LiteModeStore.getInstance().exportRaw(); }
    } catch (_e) {
      document = null;
    }
    if (document === null) {
      return this.failExportSelfCheck('create');
    }
    // Validate the generated value without building a second tree from its serialized bytes.
    const selfCheck: LocalBackupValidation = validateLocalBackupValue(document);
    if (selfCheck.document === null) { return this.failExportSelfCheck(selfCheck.stage); }
    const text: string = JSON.stringify(document);
    const bytes: Uint8Array = new util.TextEncoder().encode(text);
    hilog.info(0x0001, 'LocalBackupService',
      'backup document created bytes=' + bytes.length.toString() +
      ' extensions=' + snapshot.extensions.length.toString());
    if (bytes.length > LOCAL_BACKUP_MAX_BYTES) {
      this.lastErrorCode = 'too_large';
      hilog.error(0x0001, 'LocalBackupService',
        'backup export too large bytes=' + bytes.length.toString());
      return false;
    }
    const baseName: string =
      'RemoteDesktop-backup-' + now.toString() + '.json';
    const temporaryPath: string =
      stagingDirectory + '/.' + baseName + '.tmp';
    const readyPath: string = stagingDirectory + '/' + baseName;
    try {
      const expectedDigest: string = localBackupBytesSha256(bytes);
      if (!this.writePrivateStagingFile(temporaryPath, bytes)) {
        hilog.error(0x0001, 'LocalBackupService',
          'backup staging write failed code=' + this.lastErrorCode);
        return false;
      }
      fileIo.renameSync(temporaryPath, readyPath);
      if (!this.verifyFile(readyPath, bytes.length, expectedDigest)) {
        hilog.error(0x0001, 'LocalBackupService',
          'backup staging verify failed code=' + this.lastErrorCode);
        return false;
      }
      hilog.info(0x0001, 'LocalBackupService',
        'backup staging verified');
      const options: picker.DocumentSaveOptions = {
        newFileNames: [baseName]
      };
      const uris: string[] =
        await new picker.DocumentViewPicker().save(options);
      if (uris.length === 0) {
        this.lastErrorCode = 'cancelled';
        hilog.warn(0x0001, 'LocalBackupService',
          'backup document picker cancelled');
        return false;
      }
      if (exportLease === null || !this.cloud.isLeaseCurrent(exportLease)) {
        this.lastErrorCode = 'selection_expired';
        return false;
      }
      const file = fileIo.openSync(
        uris[0], fileIo.OpenMode.CREATE |
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        const written = BoundedDocumentIo.writeFully(file.fd, bytes);
        this.lastErrorCode = written.code;
        if (!written.ok) {
          hilog.error(0x0001, 'LocalBackupService',
            'backup destination write failed code=' + this.lastErrorCode);
          return false;
        }
        fileIo.fsyncSync(file.fd);
      } finally {
        fileIo.closeSync(file);
      }
      if (!this.verifyFile(uris[0], bytes.length, expectedDigest)) {
        hilog.error(0x0001, 'LocalBackupService',
          'backup destination verify failed code=' + this.lastErrorCode);
        return false;
      }
      this.lastErrorCode = 'cancelled';
      hilog.info(0x0001, 'LocalBackupService',
        'backup export complete');
      return true;
    } catch (_e) {
      if (this.lastErrorCode === 'cancelled') {
        this.lastErrorCode = 'io_error';
      }
      hilog.error(0x0001, 'LocalBackupService',
        'backup export exception code=' + this.lastErrorCode);
      return false;
    } finally {
      LocalBackupService.unlinkIfPresent(temporaryPath);
      LocalBackupService.unlinkIfPresent(readyPath);
    }
  }

  private failExportSelfCheck(stage: string): boolean {
    this.lastErrorCode = 'export_self_check_failed';
    this.lastErrorStage = stage;
    hilog.error(0x0001, 'LocalBackupService',
      'backup export self-check failed stage=' + stage);
    // Code -3: the app could not read back its own document; count = stage.
    recordDiagnosticEvent('data.local_store', 'local_backup_export', 'failed',
      0, this.cloud.currentScope().generation, -3, 0,
      localBackupValidationStageCode(stage));
    return false;
  }

  private writePrivateStagingFile(
    path: string, bytes: Uint8Array
  ): boolean {
    const file = fileIo.openSync(
      path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY |
      fileIo.OpenMode.TRUNC);
    try {
      const written = BoundedDocumentIo.writeFully(file.fd, bytes);
      this.lastErrorCode = written.code;
      if (!written.ok) { return false; }
      fileIo.fsyncSync(file.fd);
      return true;
    } finally {
      fileIo.closeSync(file);
    }
  }

  private static digestBackupFile(fd: number, size: number): BackupFileDigest {
    const digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const code: BoundedDocumentIoCode = BoundedDocumentIo.readChunks(fd, size, LOCAL_BACKUP_MAX_BYTES,
      BACKUP_DIGEST_CHUNK_BYTES, (chunk: Uint8Array): void => { digest.updateSync({ data: chunk }); });
    if (code !== 'ok') { return { code, hex: '' }; }
    if (fileIo.statSync(fd).size !== size) { return { code: 'short_read', hex: '' }; }
    return { code: 'ok', hex: localBackupDigestHex(digest.digestSync().data) };
  }

  /** Read the saved bytes in bounded blocks and compare their digest to the validated export. */
  private verifyFile(path: string, expectedSize: number, expectedDigest: string): boolean {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      if (size !== expectedSize) {
        this.lastErrorCode = 'short_write';
        return false;
      }
      const actual: BackupFileDigest = LocalBackupService.digestBackupFile(file.fd, size);
      if (actual.code !== 'ok') {
        this.lastErrorCode = actual.code;
        return false;
      }
      if (actual.hex !== expectedDigest) {
        this.lastErrorCode = 'short_write';
        return false;
      }
      return true;
    } finally {
      fileIo.closeSync(file);
    }
  }

  private static unlinkIfPresent(path: string): void {
    try { fileIo.unlinkSync(path); } catch (_e) {}
  }

  async selectAndValidate(): Promise<LocalBackupDocument | null> {
    this.selectedPreview = null;
    this.selection = null;
    const revision: number = ++this.selectionRevision;
    this.lastErrorStage = '';
    this.lastErrorVersion = 0;
    const selectionScope = this.cloud.currentScope();
    const selectionLease: AccountSessionLease | null = this.cloud.currentAccountLease();
    if (selectionLease === null || !portableBackupScopeLeaseAllowed(selectionScope, selectionLease)) {
      this.lastErrorCode = 'local_scope_required';
      return null;
    }
    const uris: string[] = await new picker.DocumentViewPicker().select();
    if (revision !== this.selectionRevision) { return null; }
    if (!this.cloud.isLeaseCurrent(selectionLease)) {
      this.lastErrorCode = 'selection_expired';
      return null;
    }
    if (uris.length === 0) { this.lastErrorCode = 'cancelled'; return null; }
    return this.selectDocumentAt(uris[0], revision, selectionScope.generation, selectionLease);
  }

  /** Reads, validates and selects one backup file (a picked document or the quarantined system-transfer stage). */
  private selectDocumentAt(uri: string, revision: number, generation: number,
    selectionLease: AccountSessionLease): LocalBackupDocument | null {
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const size: number = fileIo.statSync(file.fd).size;
      const read = BoundedDocumentIo.readFully(file.fd, size, LOCAL_BACKUP_MAX_BYTES);
      if (!read.ok) { this.lastErrorCode = read.code; return null; }
      const validation: LocalBackupValidation =
        validateLocalBackupDocumentDetailed(new util.TextDecoder().decodeToString(read.bytes));
      const document: LocalBackupDocument | null = validation.document;
      this.lastErrorStage = validation.stage;
      this.lastErrorVersion = validation.version;
      this.lastErrorCode = document !== null ? 'cancelled' :
        validation.stage === 'unsupported_version' ? 'backup_newer_version' : 'invalid_backup';
      if (document === null) {
        hilog.error(0x0001, 'LocalBackupService',
          'backup selection rejected stage=' + validation.stage + ' version=' + validation.version.toString());
        recordDiagnosticEvent('data.local_store', 'local_backup_restore', 'failed',
          0, generation, -3, 0, localBackupValidationStageCode(validation.stage));
      } else {
        this.selection = {
          revision, document, lease: selectionLease, sourceUri: uri,
          operationNonce: util.generateRandomUUID(),
          documentFingerprint: localBackupSha256(JSON.stringify(document)),
          fileDigest: localBackupBytesSha256(read.bytes)
        };
        this.selectedPreview = createLocalBackupRestorePreview(document);
      }
      return document;
    } finally { fileIo.closeSync(file); }
  }

  /**
   * DAT-01 step 1 (main process, on going to the background): refreshes the system-transfer outbox with a redacted
   * v3 snapshot of the current account: no secrets, crypto parameters, device trust, tokens or
   * auxiliary data. The document passes the same self-check as an export and the transfer policy before it is
   * written; any failure leaves the previous outbox as it was. Off (no file written) while SYSTEM_TRANSFER_ENABLED
   * is false.
   */
  refreshSystemTransferOutbox(filesDir: string, appVersion: string, now: number = Date.now()): boolean {
    if (!SYSTEM_TRANSFER_ENABLED || !portableBackupExportAllowed()) { return false; }
    const files: SystemTransferFiles = new SystemTransferFiles(filesDir);
    if (!systemTransferRefreshDue(files.outboxCreatedAt(), now)) { return false; }
    const scope = this.cloud.currentScope();
    const lease: AccountSessionLease | null = this.cloud.currentAccountLease();
    if (!portableBackupScopeLeaseAllowed(scope, lease)) { return false; }
    try {
      const snapshot: PortableBackupSnapshot = this.cloud.createPortableBackupSnapshot();
      const document: LocalBackupDocument = createLocalBackupDocument(
        snapshot.tables, now, appVersion, snapshot.extensions, snapshot.localTables, snapshot.accountScope,
        snapshot.rdbSchemaVersion, snapshot.sourceCryptoConfigured, 'redacted', undefined);
      if (validateLocalBackupValue(document).document === null) { return false; }
      const bytes: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(document));
      const meta: SystemTransferMeta = {
        version: SYSTEM_TRANSFER_VERSION, sha256: localBackupBytesSha256(bytes), bytes: bytes.length,
        createdAt: now, accountScope: snapshot.accountScope
      };
      if (!checkSystemTransferSnapshot(new util.TextDecoder().decodeToString(bytes), bytes.length, meta.sha256,
        meta).ok || lease === null || !this.cloud.isLeaseCurrent(lease)) {
        return false;
      }
      return files.writeOutbox(bytes, meta);
    } catch (_error) {
      hilog.error(0x0001, 'LocalBackupService', 'system transfer outbox refresh failed');
      return false;
    }
  }

  /** DAT-01 step 2: whether a quarantined system-transfer file is waiting (an altered or rejected one is removed). */
  systemTransferStageWaiting(filesDir: string): boolean {
    const files: SystemTransferFiles = new SystemTransferFiles(filesDir);
    const stage: SystemTransferStage = files.readStage();
    if (stage.decision === 'discard') { files.clearStage(); }
    return stage.decision === 'offer';
  }

  /**
   * Selects the quarantined system-transfer file exactly like a picked backup, so the restore that follows is
   * restoreDetailed with its receipt, owner (account) and E2EE checks. Nothing is merged here.
   */
  selectSystemTransferStage(filesDir: string): LocalBackupDocument | null {
    this.selectedPreview = null;
    this.selection = null;
    const revision: number = ++this.selectionRevision;
    this.lastErrorStage = '';
    this.lastErrorVersion = 0;
    const scope = this.cloud.currentScope();
    const lease: AccountSessionLease | null = this.cloud.currentAccountLease();
    if (lease === null || !portableBackupScopeLeaseAllowed(scope, lease)) {
      this.lastErrorCode = 'local_scope_required';
      return null;
    }
    const stage: SystemTransferStage = new SystemTransferFiles(filesDir).readStage();
    if (stage.decision !== 'offer') {
      this.lastErrorCode = 'selection_expired';
      return null;
    }
    return this.selectDocumentAt(stage.path, revision, scope.generation, lease);
  }

  discardSystemTransferStage(filesDir: string): boolean {
    return new SystemTransferFiles(filesDir).clearStage();
  }

  private selectedFileMatches(selection: LocalBackupSelection): boolean {
    try {
      const file = fileIo.openSync(selection.sourceUri, fileIo.OpenMode.READ_ONLY);
      try {
        const actual: BackupFileDigest = LocalBackupService.digestBackupFile(file.fd, fileIo.statSync(file.fd).size);
        return actual.code === 'ok' && actual.hex === selection.fileDigest;
      } finally { fileIo.closeSync(file); }
    } catch (_error) { return false; }
  }

  isSelectedDocument(document: LocalBackupDocument): boolean {
    return this.selection !== null && this.selection.document === document &&
      this.cloud.isLeaseCurrent(this.selection.lease);
  }

  getSelectedRestoreReceipt(): LocalBackupRestoreReceipt | null {
    const selection: LocalBackupSelection | null = this.selection;
    return selection === null ? null : this.readRestoreReceipt(selection.fileDigest, selection.lease)?.receipt ?? null;
  }

  pendingRestoreCount(): number {
    const lease: AccountSessionLease | null = this.cloud.currentAccountLease();
    return lease === null ? 0 : this.cloud.countPendingPortableBackupRestores(lease);
  }

  private decodeRestoreReceipt(raw: CloudMetadataReadResult, digest: string,
    lease: AccountSessionLease): LocalBackupReceiptSnapshot | null {
    const receipt: LocalBackupRestoreReceipt | null = raw.state === 'present' ?
      parseLocalBackupRestoreReceipt(raw.value, lease.ownerScopeId, digest) : null;
    return receipt === null ? null : { receipt, persistedText: raw.value, lease: cloneAccountSessionLease(lease) };
  }

  private readRestoreReceipt(digest: string, lease: AccountSessionLease): LocalBackupReceiptSnapshot | null {
    return this.decodeRestoreReceipt(this.cloud.readPortableBackupRestoreReceipt(digest, lease), digest, lease);
  }

  private restoreReceiptIsCurrent(snapshot: LocalBackupReceiptSnapshot, fence: LocalBackupRestoreFence): boolean {
    if (!fence.isCurrent() || !accountSessionLeaseEquals(snapshot.lease, fence.lease)) { return false; }
    const current: CloudMetadataReadResult =
      this.cloud.readPortableBackupRestoreReceipt(snapshot.receipt.fileDigest, snapshot.lease);
    return current.state === 'present' && current.value === snapshot.persistedText && fence.isCurrent();
  }

  async restore(document: LocalBackupDocument, allowLegacyOwnerAdoption: boolean = false,
    openSecret: PortableSecretOpener | null = null,
    tally: PortableSecretTranscodeTally = { opened: 0, unreadable: 0, withheld: 0 }): Promise<boolean> {
    const outcome: LocalBackupRestoreOutcome = await this.restoreDetailed(document, allowLegacyOwnerAdoption,
      openSecret, tally);
    return outcome.receipt !== null && !outcome.stale;
  }

  async restoreDetailed(document: LocalBackupDocument, allowLegacyOwnerAdoption: boolean = false,
    openSecret: PortableSecretOpener | null = null,
    tally: PortableSecretTranscodeTally = { opened: 0, unreadable: 0, withheld: 0 },
    restartCompletedOperationId: string = ''): Promise<LocalBackupRestoreOutcome> {
    const selection: LocalBackupSelection | null = this.selection;
    const currentScope = this.cloud.currentScope();
    if (!portableBackupRestoreAllowed()) {
      this.lastErrorCode = 'unsafe_legacy_backup';
      return { receipt: null, lease: null, stale: false };
    }
    if (selection === null || !portableBackupScopeLeaseAllowed(currentScope, selection.lease) ||
      !this.isSelectedDocument(document) ||
      localBackupSha256(JSON.stringify(document)) !== selection.documentFingerprint) {
      this.lastErrorCode = 'selection_expired';
      return { receipt: null, lease: null, stale: true };
    }
    const lease: AccountSessionLease = selection.lease;
    const fence: LocalBackupRestoreFence = {
      lease,
      isCurrent: (): boolean => selection.revision === this.selectionRevision && this.cloud.isLeaseCurrent(lease)
    };
    const firstRead: CloudMetadataReadResult = this.cloud.readPortableBackupRestoreReceipt(selection.fileDigest, lease);
    const previous: LocalBackupRestoreReceipt | null = firstRead.state === 'present' ?
      parseLocalBackupRestoreReceipt(firstRead.value, lease.ownerScopeId, selection.fileDigest) : null;
    const newOperationId: string = 'portable:' + selection.fileDigest + ':' + selection.operationNonce;
    if (firstRead.state === 'error' || (firstRead.state === 'present' && previous === null)) {
      this.lastErrorCode = 'restore_failed';
      return { receipt: null, lease, stale: false };
    }
    const restart: boolean = previous !== null && restartCompletedOperationId !== '' &&
      previous.operationId === restartCompletedOperationId && !localBackupRestoreReceiptPending(previous);
    if (restartCompletedOperationId !== '' && !restart && previous?.operationId !== newOperationId) {
      this.lastErrorCode = 'selection_expired';
      return { receipt: null, lease, stale: true };
    }
    const primaryNeeded: boolean = previous === null || restart;
    const expectedOperationId: string = primaryNeeded ? newOperationId : previous?.operationId ?? '';
    const operationSequence: number = (previous?.operationSequence ?? 0) + 1;
    const operationSeriesId: string = previous?.operationSeriesId ?? previous?.operationId ?? newOperationId;
    const expectedSequence: number = primaryNeeded ? operationSequence : (previous?.operationSequence ?? 0);
    const sourcePlan: PortableBackupRestorePlan | null = primaryNeeded ?
      adaptLocalBackupDocumentForRestore(document, lease.ownerScopeId, allowLegacyOwnerAdoption) : null;
    if (primaryNeeded && sourcePlan === null) {
      this.lastErrorCode = 'owner_mismatch';
      return { receipt: null, lease, stale: false };
    }
    let selectedFileChanged: boolean = false;
    if (fence.isCurrent()) {
      await CloudSyncCoordinator.getInstance().runExclusiveRestore(async (): Promise<boolean> => {
        if (!fence.isCurrent() ||
          localBackupSha256(JSON.stringify(document)) !== selection.documentFingerprint) {
          return false;
        }
        if (!this.selectedFileMatches(selection)) {
          selectedFileChanged = true;
          return false;
        }
        const current: CloudMetadataReadResult = this.cloud.readPortableBackupRestoreReceipt(selection.fileDigest, lease);
        let snapshot: LocalBackupReceiptSnapshot | null = this.decodeRestoreReceipt(current, selection.fileDigest, lease);
        if (sourcePlan !== null && current.state === firstRead.state && current.value === firstRead.value) {
          const encryptedSsh: string = document.auxBackup?.ssh?.encryptedProductivityPayload ?? '';
          const crypto: DataCrypto = DataCrypto.getInstance();
          if (openSecret !== null && encryptedSsh !== '' && crypto.isSetupComplete() && !crypto.isReady()) {
            return false;
          }
          const plan: PortableBackupRestorePlan = openSecret === null ? sourcePlan :
            openPortableRestoreSecrets(sourcePlan, openSecret, tally);
          const initial = createLocalBackupRestoreReceipt(lease.ownerScopeId, selection.fileDigest,
            this.presentRestoreSections(document), newOperationId, operationSequence, operationSeriesId);
          if (!fence.isCurrent() ||
            !(await this.cloud.mergePortableBackup(plan, lease, initial, restart ? firstRead.value : null))) {
            return false;
          }
          if (!fence.isCurrent()) { return true; }
          snapshot = this.readRestoreReceipt(selection.fileDigest, lease);
        }
        if (snapshot === null || !receiptMatchesOperation(snapshot.receipt,
          expectedOperationId, expectedSequence, operationSeriesId)) { return false; }
        if (fence.isCurrent()) {
          if (primaryNeeded) { this.restoreLiteMode(this.cloud.getAppContext(), document); }
          await this.restoreAuxBackup(this.cloud.getAppContext(), document, snapshot, openSecret, fence);
        }
        return true;
      }, primaryNeeded);
    }
    if (!fence.isCurrent() || selectedFileChanged) {
      if (selection.revision === this.selectionRevision) {
        this.lastErrorCode = 'selection_expired';
        if (selectedFileChanged) {
          this.selection = null;
          this.selectedPreview = null;
        }
      }
      return { receipt: null, lease, stale: true };
    }
    const stored: LocalBackupRestoreReceipt | null = this.readRestoreReceipt(selection.fileDigest, lease)?.receipt ?? null;
    const receipt: LocalBackupRestoreReceipt | null = stored !== null &&
      receiptMatchesOperation(stored, expectedOperationId, expectedSequence, operationSeriesId) ? stored : null;
    this.lastErrorCode = receipt === null ? 'restore_failed' : 'cancelled';
    if (receipt !== null && !localBackupRestoreReceiptPending(receipt) && fence.isCurrent()) {
      this.selection = null;
      this.selectedPreview = null;
    }
    return { receipt, lease, stale: false };
  }

  private presentRestoreSections(document: LocalBackupDocument): LocalBackupRestoreSection[] {
    const present: LocalBackupRestoreSection[] = [];
    const ssh: LocalBackupSshAuxV1 | undefined = document.auxBackup?.ssh;
    if ((ssh?.proxyProfiles?.length ?? 0) > 0) { present.push('ssh_proxy'); }
    if (ssh?.forwardingByHost !== undefined) { present.push('ssh_forwarding'); }
    const encrypted: boolean = (ssh?.encryptedProductivityPayload?.length ?? 0) > 0;
    if (encrypted || (ssh?.snippets?.length ?? 0) > 0) { present.push('ssh_snippets'); }
    if (encrypted || (ssh?.startupCommands?.length ?? 0) > 0) { present.push('ssh_startup'); }
    return present;
  }

  private saveSection(snapshot: LocalBackupReceiptSnapshot, result: LocalBackupRestoreSectionResult,
    fence: LocalBackupRestoreFence): boolean {
    if (!fence.isCurrent() || !accountSessionLeaseEquals(snapshot.lease, fence.lease)) { return false; }
    const receipt: LocalBackupRestoreReceipt = snapshot.receipt;
    const section: LocalBackupRestoreSectionResult = localBackupRestoreCurrentSection(receipt, result.section);
    if (!localBackupRestoreSectionPending(section.state)) { return true; }
    const index: number = receipt.sections.indexOf(section);
    receipt.sections[index] = result;
    try {
      const next: string = JSON.stringify(receipt);
      if (this.cloud.storePortableBackupRestoreProgress(receipt, snapshot.persistedText, snapshot.lease)) {
        // The store verifies this exact serialization after the compare-and-set.
        snapshot.persistedText = next;
        return true;
      }
    } catch (_error) { /* Keep the prior result if recording progress fails. */ }
    receipt.sections[index] = section;
    return false;
  }

  private restoreSection(snapshot: LocalBackupReceiptSnapshot, section: LocalBackupRestoreSection,
    fence: LocalBackupRestoreFence, work: () => LocalBackupRestoreSectionResult): boolean {
    if (!localBackupRestoreSectionPending(localBackupRestoreCurrentSection(snapshot.receipt, section).state)) {
      return fence.isCurrent();
    }
    if (!this.restoreReceiptIsCurrent(snapshot, fence)) { return false; }
    let result: LocalBackupRestoreSectionResult;
    try { result = work(); }
    catch (_error) { result = sectionRetry(section); }
    return this.saveSection(snapshot, result, fence);
  }

  /** WP-7 (D4) & D2 P2-3: Gather optional SSH multi-hop/forwarding/snippets & non-sensitive Diagnostic AI backup data. */
  private collectAuxBackupForExport(
    context: common.Context | null,
    ownerScopeId: string,
    snapshot: PortableBackupSnapshot,
    sensitivityMode: BackupSensitivityMode
  ): LocalBackupAuxV1 | undefined {
    if (context === null) { return undefined; }
    const appCtx: common.Context = context;
    const sshAux: LocalBackupSshAuxV1 = {};
    let hasSsh: boolean = false;
    // D2 P2-3: Restrict host-keyed SSH aux profiles strictly to exported portable remotehosts IDs
    // so device-private LAN host topologies are never leaked into portable backups.
    const exportedHostIds: Set<string> = new Set<string>();
    const exportedHosts: Array<Record<string, string>> = snapshot.tables['remotehosts'] || [];
    for (let i = 0; i < exportedHosts.length; i++) {
      const id: string = (exportedHosts[i]['id'] || '').trim();
      if (id !== '') { exportedHostIds.add(id); }
    }
    try {
      const proxyStore = new SshProxyProfileStore();
      if (proxyStore.init(appCtx)) {
        const proxyProfiles = proxyStore.list().filter((p): boolean =>
          exportedHostIds.has((p.hostId || '').trim()));
        if (proxyProfiles.length > 0) {
          sshAux.proxyProfiles = proxyProfiles;
          hasSsh = true;
        }
      }
    } catch (_err) { /* best effort */ }
    try {
      const fwdStore = new SshForwardingProfileStore();
      if (fwdStore.init(appCtx)) {
        const forwardingByHost: Record<string, SshForwardingProfile[]> = {};
        let fwdCount: number = 0;
        exportedHostIds.forEach((hostId: string): void => {
          const list: SshForwardingProfile[] = fwdStore.load(hostId);
          if (list.length > 0) {
            forwardingByHost[hostId] = list;
            fwdCount++;
          }
        });
        if (fwdCount > 0) {
          sshAux.forwardingByHost = forwardingByHost;
          hasSsh = true;
        }
      }
    } catch (_err) { /* best effort */ }
    // P1-6 / D4: SSH snippets & startup commands are E2EE-protected at rest.
    // Never export in `redacted` mode; in `full` mode, fail closed when E2EE is
    // configured & locked, and encrypt with the master key (`encryptScoped`) when unlocked.
    if (sensitivityMode === 'full') {
      try {
        const crypto: DataCrypto = DataCrypto.getInstance();
        const cryptoConfigured: boolean = snapshot.sourceCryptoConfigured || crypto.isSetupComplete();
        if (cryptoConfigured && !crypto.isReady()) {
          hilog.warn(0x0001, 'LocalBackupService',
            'aux export skipped SSH snippets while E2EE is locked (fail-closed)');
        } else {
          const prodStore = new SshProductivityStore();
          if (prodStore.init(appCtx) && prodStore.isReady()) {
            const snap = prodStore.snapshot();
            const portableStartups: SshStartupCommandV1[] = snap.startupCommands.filter(
              (cmd: SshStartupCommandV1): boolean => exportedHostIds.has((cmd.hostId || '').trim()));
            if (snap.snippets.length > 0 || portableStartups.length > 0) {
              if (cryptoConfigured) {
                const payloadJson: string = JSON.stringify({
                  snippets: snap.snippets,
                  startupCommands: portableStartups
                });
                sshAux.encryptedProductivityPayload = crypto.encryptScoped(
                  ownerScopeId,
                  LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_TABLE,
                  LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_RECORD,
                  LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_FIELD,
                  payloadJson,
                  this.cloud.getVncResetEpoch());
                hasSsh = true;
              } else {
                if (snap.snippets.length > 0) {
                  sshAux.snippets = snap.snippets;
                  hasSsh = true;
                }
                if (portableStartups.length > 0) {
                  sshAux.startupCommands = portableStartups;
                  hasSsh = true;
                }
              }
            }
          }
        }
      } catch (_err) { /* best effort when locked */ }
    }

    if (!hasSsh) { return undefined; }
    const out: LocalBackupAuxV1 = { version: 1 };
    out.ssh = sshAux;
    return out;
  }

  /** What the backed-up device kept (精简设置); a backup of one that kept everything changes nothing here. */
  private restoreLiteMode(context: common.Context | null, document: LocalBackupDocument): void {
    if (context === null || typeof document.liteMode !== 'string') { return; }
    LiteModeStore.getInstance().importRaw(context as common.UIAbilityContext, document.liteMode);
  }

  private async restoreAuxBackup(context: common.Context | null, document: LocalBackupDocument,
    snapshot: LocalBackupReceiptSnapshot, openSecret: PortableSecretOpener | null,
    fence: LocalBackupRestoreFence): Promise<void> {
    if (context === null) {
      for (const result of snapshot.receipt.sections.slice()) {
        if (localBackupRestoreSectionPending(result.state) &&
          !this.saveSection(snapshot, sectionRetry(result.section), fence)) { return; }
      }
      return;
    }
    const aux: LocalBackupAuxV1 | undefined = document.auxBackup;
    const ssh: LocalBackupSshAuxV1 | undefined = aux?.ssh;
    if (!this.restoreSection(snapshot, 'ssh_proxy', fence, (): LocalBackupRestoreSectionResult =>
      this.restoreProxyProfiles(context, ssh?.proxyProfiles ?? [], fence))) { return; }
    if (localBackupRestoreSectionPending(localBackupRestoreCurrentSection(snapshot.receipt, 'ssh_forwarding').state)) {
      const current = (): boolean => this.restoreReceiptIsCurrent(snapshot, fence);
      if (!current()) { return; }
      let result: LocalBackupRestoreSectionResult;
      try { result = await this.restoreForwardingProfiles(context, ssh?.forwardingByHost ?? {}, fence, current); }
      catch (_error) { result = sectionRetry('ssh_forwarding'); }
      if (!current() || !this.saveSection(snapshot, result, fence)) { return; }
    }
    if (ssh !== undefined && !this.restoreProductivity(context, document, ssh, snapshot, openSecret, fence)) { return; }
  }

  private restoreProxyProfiles(context: common.Context, profiles: SshProxyProfileV1[],
    fence: LocalBackupRestoreFence): LocalBackupRestoreSectionResult {
    const result = localBackupRestoreSectionResult('ssh_proxy', 'pending');
    const store = new SshProxyProfileStore();
    if (!store.initForBackupRestore(context, fence)) { return sectionRetry('ssh_proxy'); }
    for (const profile of profiles) {
      if (!fence.isCurrent()) { return sectionRetry('ssh_proxy'); }
      const clean: SshProxyProfileV1 = stripSshProxyProfileHostKeyTrustForRestore(profile);
      const existing: SshProxyProfileV1 | null = store.load(clean.hostId);
      if (existing !== null) {
        const comparable: SshProxyProfileV1 = stripSshProxyProfileHostKeyTrustForRestore(existing);
        comparable.updatedAtMs = clean.updatedAtMs;
        if (serializeSshProxyProfiles([comparable]) === serializeSshProxyProfiles([clean])) { result.existing++; }
        else { rejectLocalBackupRestoreItem(result, 'conflict'); }
      } else if (fence.isCurrent() && store.upsert(clean)) { result.applied++; }
      else { rejectLocalBackupRestoreItem(result, 'storage'); }
    }
    return finishLocalBackupRestoreItems(result);
  }

  private async restoreForwardingProfiles(context: common.Context, profiles: Record<string, SshForwardingProfile[]>,
    fence: LocalBackupRestoreFence, isCurrent: () => boolean): Promise<LocalBackupRestoreSectionResult> {
    const result = localBackupRestoreSectionResult('ssh_forwarding', 'pending');
    const store = new SshForwardingProfileStore();
    if (!store.init(context, fence)) { return sectionRetry('ssh_forwarding'); }
    for (const hostId of Object.keys(profiles)) {
      for (const profile of profiles[hostId]) {
        if (!isCurrent()) { return sectionRetry('ssh_forwarding'); }
        const restored = await store.restore(hostId, profile, isCurrent);
        if (restored === 'existing') { result.existing++; }
        else if (restored === 'applied') { result.applied++; }
        else { rejectLocalBackupRestoreItem(result, restored); }
      }
    }
    return finishLocalBackupRestoreItems(result);
  }

  private restoreProductivity(context: common.Context, document: LocalBackupDocument, ssh: LocalBackupSshAuxV1,
    snapshot: LocalBackupReceiptSnapshot, openSecret: PortableSecretOpener | null, fence: LocalBackupRestoreFence): boolean {
    const receipt: LocalBackupRestoreReceipt = snapshot.receipt;
    const applySnippets: boolean = localBackupRestoreSectionPending(
      localBackupRestoreCurrentSection(receipt, 'ssh_snippets').state);
    const applyStartup: boolean = localBackupRestoreSectionPending(
      localBackupRestoreCurrentSection(receipt, 'ssh_startup').state);
    if (!applySnippets && !applyStartup) { return fence.isCurrent(); }
    if (!this.restoreReceiptIsCurrent(snapshot, fence)) { return false; }

    const saveBoth = (state: LocalBackupRestoreSectionState, reason: LocalBackupRestoreReason): boolean =>
      this.saveSection(snapshot, localBackupRestoreSectionResult('ssh_snippets', state, 0, 0, 0, reason), fence) &&
      this.saveSection(snapshot, localBackupRestoreSectionResult('ssh_startup', state, 0, 0, 0, reason), fence);
    try {
      let snippets: SshSnippetV1[] = ssh.snippets ?? [];
      let startups: SshStartupCommandV1[] = ssh.startupCommands ?? [];
      const cipher: string = ssh.encryptedProductivityPayload ?? '';
      const crypto: DataCrypto = DataCrypto.getInstance();
      if (cipher !== '') {
        if (openSecret === null && receipt.cryptoDecision === 'secrets_withheld') {
          return saveBoth('excluded', '');
        }
        const owner: string = fence.lease.ownerScopeId;
        const sourceOwner: string = document.manifest?.accountScope?.trim() || owner;
        const rows: Array<Record<string, string>> = document.tables['cryptoparams'] ?? [];
        const currentEpoch: number = this.cloud.getVncResetEpoch();
        const savedEpoch: number = backupResetEpochFromRows(rows);
        const epoch: number = savedEpoch > 0 ? savedEpoch : currentEpoch;
        const verifier: string = backupCryptoContractFromRows(rows).verifier.trim();
        const currentVerifier: string = this.cloud.getCryptoParams()?.['verifier']?.trim() ?? '';
        if (openSecret === null && this.pendingContractRevoked(epoch, verifier, currentEpoch, currentVerifier)) {
          return saveBoth('excluded', 'contract_revoked');
        }
        if (openSecret === null && !crypto.isReady()) {
          const entry: PendingEncryptedSshProductivityRestore = { cipher, sourceOwner, resetEpoch: epoch,
            restoreConsumers: [{ storeIdentity: fence.lease.storeIdentity, fileDigest: receipt.fileDigest,
              operationId: receipt.operationId, operationSequence: receipt.operationSequence ?? 0,
              operationSeriesId: receipt.operationSeriesId ?? receipt.operationId }] };
          if (verifier !== '') { entry.verifierFingerprint = verifier; }
          if (!this.restoreReceiptIsCurrent(snapshot, fence)) { return false; }
          const reason: LocalBackupRestoreReason = this.appendPendingEncryptedSshProductivityRestore(context, entry, fence);
          return saveBoth(reason === '' ? 'waiting_unlock' : 'retry', reason);
        }
        const plain: string = openSecret === null ?
          this.decryptEncryptedSshProductivityPayload(crypto, cipher, sourceOwner, owner, epoch, currentEpoch) :
          openSecret(cipher, LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_TABLE, LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_RECORD,
            LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_FIELD);
        const payload: DecryptedSshProductivityBackupPayload | null = parseDecryptedSshProductivityBackupPayload(plain);
        if (payload === null) { return saveBoth('retry', 'unreadable'); }
        snippets = payload.snippets;
        startups = payload.startupCommands;
      }
      if (!this.restoreReceiptIsCurrent(snapshot, fence)) { return false; }
      const result: SshProductivityRestoreResult = this.applySshProductivityLists(
        context, snippets, startups, fence, applySnippets, applyStartup);
      return (!applySnippets || this.saveSection(snapshot, result.snippets, fence)) &&
        (!applyStartup || this.saveSection(snapshot, result.startup, fence));
    } catch (_error) { return saveBoth('retry', 'storage'); }
  }

  /** An explicit encryption reset may discard queued ciphertext for this owner. */
  clearPendingAuxBackup(context: common.Context | null, ownerScopeId: string = ''): void {
    if (context === null) { return; }
    const lease: AccountSessionLease | null = this.cloud.currentAccountLease();
    if (lease === null || (ownerScopeId.trim() !== '' && ownerScopeId.trim() !== lease.ownerScopeId)) { return; }
    const fence: LocalBackupRestoreFence = { lease, isCurrent: (): boolean => this.cloud.isLeaseCurrent(lease) };
    const snippets = localBackupRestoreSectionResult('ssh_snippets', 'excluded', 0, 0, 0, 'contract_revoked');
    const startup = localBackupRestoreSectionResult('ssh_startup', 'excluded', 0, 0, 0, 'contract_revoked');
    this.consumePendingProductivity(context, fence, (_entry: PendingEncryptedSshProductivityRestore,
      snapshot: LocalBackupReceiptSnapshot | null): boolean =>
      snapshot !== null && this.recordQueuedProductivity(snapshot, snippets, startup, fence));
  }

  /** Settle each queued ciphertext against the exact active store instance. */
  settlePendingAuxBackupAfterUnlock(context: common.Context | null): boolean {
    if (context === null) { return false; }
    const crypto: DataCrypto = DataCrypto.getInstance();
    const lease: AccountSessionLease | null = this.cloud.currentAccountLease();
    if (lease === null || !crypto.isReady()) { return false; }
    const fence: LocalBackupRestoreFence = { lease, isCurrent: (): boolean => this.cloud.isLeaseCurrent(lease) };
    const currentEpoch: number = this.cloud.getVncResetEpoch();
    const currentVerifier: string = this.cloud.getCryptoParams()?.['verifier']?.trim() ?? '';
    return this.consumePendingProductivity(context, fence, (entry: PendingEncryptedSshProductivityRestore,
      snapshot: LocalBackupReceiptSnapshot | null): boolean =>
      this.settlePendingProductivity(context, entry, snapshot, crypto, currentEpoch, currentVerifier, fence));
  }

  private consumePendingProductivity(context: common.Context, fence: LocalBackupRestoreFence,
    consume: (entry: PendingEncryptedSshProductivityRestore, snapshot: LocalBackupReceiptSnapshot | null) => boolean): boolean {
    const owner: string = fence.lease.ownerScopeId;
    const deferredOperations: Set<string> = new Set<string>();
    const settle = (entry: PendingEncryptedSshProductivityRestore, snapshot: LocalBackupReceiptSnapshot | null): boolean => {
      if (snapshot === null) { return consume(entry, null); }
      const operationId: string = snapshot.receipt.operationId;
      if (deferredOperations.has(operationId)) { return false; }
      if (consume(entry, snapshot)) { return true; }
      // A legacy entry and a scoped consumer can refer to the same receipt.
      deferredOperations.add(operationId);
      return false;
    };
    const legacySettled: boolean = this.consumePendingProductivityQueue(
      context, fence, pendingSshProductivityAuxKey(owner), settle);
    const scopedSettled: boolean = this.consumePendingProductivityQueue(
      context, fence, pendingScopedSshProductivityAuxKey(owner), settle);
    return legacySettled || scopedSettled;
  }

  private consumePendingProductivityQueue(context: common.Context, fence: LocalBackupRestoreFence,
    key: string,
    consume: (entry: PendingEncryptedSshProductivityRestore, snapshot: LocalBackupReceiptSnapshot | null) => boolean): boolean {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PENDING_SSH_PRODUCTIVITY_AUX_PREFS });
      const raw: string | null = readRestorePreference(prefs, key);
      const queue: PendingSshProductivityQueue = inspectPendingSshProductivityQueue(raw);
      if (raw === null || queue.records === null || !fence.isCurrent()) { return false; }
      const remaining: PendingSshProductivityQueueRecord[] = [];
      let changed: boolean = queue.state === 'valid_empty';
      let legacySettled: boolean = false;
      for (const record of queue.records) {
        if (!fence.isCurrent()) { return false; }
        const entry = record.entry;
        if (entry === null) { remaining.push(record); continue; }
        if (!pendingSshProductivityHasReceipt(entry)) {
          if (consume(entry, null)) { changed = true; }
          else { remaining.push(record); }
          continue;
        }
        // An old digest alone cannot identify all physical DBs that may
        // still have a waiting receipt. Settle only the active DB's v1
        // receipt and retain the opaque ciphertext for another DB to claim.
        const digests: string[] = entry.restoreDigests ?? [];
        for (const digest of digests) {
          const snapshot: LocalBackupReceiptSnapshot | null = this.readRestoreReceipt(digest, fence.lease);
          if (snapshot !== null && snapshot.receipt.operationId === 'portable:' + digest &&
            this.queuedProductivitySections(snapshot.receipt).length > 0 && consume(entry, snapshot)) {
            legacySettled = true;
          }
        }
        const pendingConsumers: PendingSshProductivityConsumer[] = [];
        for (const consumer of entry.restoreConsumers ?? []) {
          if (consumer.storeIdentity === fence.lease.storeIdentity) {
            const snapshot: LocalBackupReceiptSnapshot | null = this.readRestoreReceipt(consumer.fileDigest, fence.lease);
            if (snapshot !== null) {
              const current: LocalBackupRestoreReceipt = snapshot.receipt;
              // Replacing a receipt requires a completed predecessor. This
              // also releases a terminal consumer left by a failed queue flush.
              const superseded: boolean = current.operationId !== consumer.operationId &&
                current.operationSeriesId === consumer.operationSeriesId &&
                (current.operationSequence ?? 0) > consumer.operationSequence;
              if (superseded || (receiptMatchesOperation(current, consumer.operationId,
                consumer.operationSequence, consumer.operationSeriesId) && consume(entry, snapshot))) {
                changed = true;
                continue;
              }
            }
          }
          pendingConsumers.push(consumer);
        }
        if (digests.length > 0 || pendingConsumers.length > 0) {
          if (pendingConsumers.length !== (entry.restoreConsumers?.length ?? 0)) {
            entry.restoreConsumers = pendingConsumers;
            record.raw = entry;
          }
          remaining.push(record);
        }
      }
      if (!fence.isCurrent()) { return false; }
      if (!changed) { return legacySettled; }
      const value: string | null = remaining.length === 0 ? null : serializePendingSshProductivityQueueRecords(remaining);
      return writeRestorePreference(prefs, key, raw, value, fence);
    } catch (_error) { return false; }
  }

  private settlePendingProductivity(context: common.Context, entry: PendingEncryptedSshProductivityRestore,
    snapshot: LocalBackupReceiptSnapshot | null, crypto: DataCrypto, currentEpoch: number, currentVerifier: string,
    fence: LocalBackupRestoreFence): boolean {
    const sections: LocalBackupRestoreSection[] = this.queuedProductivitySections(snapshot?.receipt ?? null);
    if (sections.length === 0) { return true; }
    if (this.pendingContractRevoked(entry.resetEpoch, entry.verifierFingerprint ?? '', currentEpoch, currentVerifier)) {
      if (snapshot === null) { return false; }
      const snippets = localBackupRestoreSectionResult('ssh_snippets', 'excluded', 0, 0, 0, 'contract_revoked');
      const startup = localBackupRestoreSectionResult('ssh_startup', 'excluded', 0, 0, 0, 'contract_revoked');
      return this.recordQueuedProductivity(snapshot, snippets, startup, fence);
    }
    const owner: string = fence.lease.ownerScopeId;
    const plain: string = this.decryptEncryptedSshProductivityPayload(
      crypto, entry.cipher, entry.sourceOwner || owner, owner, entry.resetEpoch, currentEpoch);
    const payload: DecryptedSshProductivityBackupPayload | null = parseDecryptedSshProductivityBackupPayload(plain);
    if (payload === null) {
      this.recordQueuedProductivity(snapshot, sectionRetry('ssh_snippets', 'unreadable'),
        sectionRetry('ssh_startup', 'unreadable'), fence);
      return false;
    }
    if (snapshot !== null && !this.restoreReceiptIsCurrent(snapshot, fence)) { return false; }
    const result: SshProductivityRestoreResult = this.applySshProductivityLists(
      context, payload.snippets, payload.startupCommands, fence,
      sections.indexOf('ssh_snippets') >= 0, sections.indexOf('ssh_startup') >= 0);
    const recorded: boolean = this.recordQueuedProductivity(snapshot, result.snippets, result.startup, fence);
    return recorded && !localBackupRestoreSectionPending(result.snippets.state) &&
      !localBackupRestoreSectionPending(result.startup.state);
  }

  private queuedProductivitySections(receipt: LocalBackupRestoreReceipt | null): LocalBackupRestoreSection[] {
    if (receipt === null) { return ['ssh_snippets', 'ssh_startup']; }
    const sections: LocalBackupRestoreSection[] = [];
    if (localBackupRestoreSectionPending(localBackupRestoreCurrentSection(receipt, 'ssh_snippets').state)) {
      sections.push('ssh_snippets');
    }
    if (localBackupRestoreSectionPending(localBackupRestoreCurrentSection(receipt, 'ssh_startup').state)) {
      sections.push('ssh_startup');
    }
    return sections;
  }

  private recordQueuedProductivity(snapshot: LocalBackupReceiptSnapshot | null,
    snippets: LocalBackupRestoreSectionResult, startup: LocalBackupRestoreSectionResult,
    fence: LocalBackupRestoreFence): boolean {
    return snapshot === null || (this.saveSection(snapshot, snippets, fence) && this.saveSection(snapshot, startup, fence));
  }

  private pendingContractRevoked(sourceEpoch: number, sourceVerifier: string,
    currentEpoch: number, currentVerifier: string): boolean {
    return (sourceEpoch > 0 && currentEpoch > sourceEpoch) ||
      (sourceVerifier !== '' && currentVerifier !== '' && sourceVerifier !== currentVerifier);
  }

  private decryptEncryptedSshProductivityPayload(
    crypto: DataCrypto,
    cipher: string,
    sourceOwner: string,
    currentOwner: string,
    savedEpoch: number,
    currentEpoch: number
  ): string {
    const owners: string[] = sourceOwner !== '' && sourceOwner !== currentOwner
      ? [sourceOwner, currentOwner] : [currentOwner];
    const epochs: number[] = savedEpoch !== currentEpoch
      ? [savedEpoch, currentEpoch] : [savedEpoch];
    for (let o = 0; o < owners.length; o++) {
      for (let e = 0; e < epochs.length; e++) {
        try {
          return crypto.decryptScopedOrLegacy(
            owners[o],
            LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_TABLE,
            LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_RECORD,
            LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_FIELD,
            cipher,
            epochs[e]);
        } catch (_attemptErr) { /* try next owner/epoch pair */ }
      }
    }
    return '';
  }

  private applySshProductivityLists(context: common.Context, snippets: SshSnippetV1[],
    startups: SshStartupCommandV1[], fence: LocalBackupRestoreFence,
    applySnippets: boolean = true, applyStartup: boolean = true): SshProductivityRestoreResult {
    if (snippets.length === 0 && startups.length === 0) {
      return { snippets: localBackupRestoreSectionResult('ssh_snippets', 'missing'),
        startup: localBackupRestoreSectionResult('ssh_startup', 'missing') };
    }
    const store = new SshProductivityStore();
    if (!fence.isCurrent() || !store.init(context, fence) || !store.isReady()) {
      const state = store.unavailableReason() === 'locked' ? 'waiting_unlock' : 'retry';
      const reason: LocalBackupRestoreReason = state === 'retry' ? 'storage' : '';
      return {
        snippets: localBackupRestoreSectionResult('ssh_snippets', snippets.length > 0 ? state : 'missing',
          0, 0, snippets.length, reason),
        startup: localBackupRestoreSectionResult('ssh_startup', startups.length > 0 ? state : 'missing',
          0, 0, startups.length, reason)
      };
    }
    return store.importBackupProductivity(snippets, startups, applySnippets, applyStartup);
  }

  private appendPendingEncryptedSshProductivityRestore(context: common.Context,
    entry: PendingEncryptedSshProductivityRestore, fence: LocalBackupRestoreFence): LocalBackupRestoreReason {
    try {
      if (!fence.isCurrent()) { return 'storage'; }
      const prefs = preferences.getPreferencesSync(context, { name: PENDING_SSH_PRODUCTIVITY_AUX_PREFS });
      const key: string = pendingScopedSshProductivityAuxKey(fence.lease.ownerScopeId);
      const previous: string | null = readRestorePreference(prefs, key);
      const append: PendingSshProductivityQueueAppend = appendPendingSshProductivityQueue(previous, entry);
      if (append.state === 'full') { return 'queue_full'; }
      if (append.state === 'unreadable') { return 'queue_unreadable'; }
      if (append.state === 'duplicate') { return ''; }
      return writeRestorePreference(prefs, key, previous, append.value, fence) ? '' : 'storage';
    } catch (_error) { return 'storage'; }
  }
}
