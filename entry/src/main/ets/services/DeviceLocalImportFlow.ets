import { cryptoContractParamsFromRows } from './CryptoContractPolicy';
import { migrateAfterCryptoUnlock, requestCryptoUnlock, requestForeignContractKey } from './CryptoUnlockCoordinator';
import { DataCrypto } from './DataCrypto';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AccountScopeToken } from './AccountScopePolicy';
import { AppCloneContext } from './AppCloneContext';
import { CloudStore } from './CloudStore';
import { CloudSyncCoordinator } from './CloudSyncCoordinator';
import {
  DeviceLocalImportCounts,
  DeviceLocalImportPreparation,
  deviceLocalImportSummary,
  deviceLocalImportTotal,
  PortableBackupRestorePlan
} from './LocalBackupPolicy';
import { AppToastKind, appConfirm, appToast } from '../components/ui/AppFeedback';
import { t, tp } from './i18n/I18nService';

const PREFS_NAME: string = 'RemoteDesktopAppPrefs';
/** Per account: 'imported' | 'declined' | 'encrypted'; any answer stops the sign-in prompt. */
const PROMPT_KEY_PREFIX: string = 'deviceLocalImportPrompt.';
/** First account the offline data was imported into; other accounts are never prompted. */
const CLAIMED_OWNER_KEY: string = 'deviceLocalImportClaimedOwner';
const BOOTSTRAP_WAIT_MS: number = 30000;

function bootstrapPendingMessage(): string {
  return t('cloud_backup.devicelocalimportflow.bootstrap_pending', undefined,
    '华为云空间首次核对尚未完成，请稍后再导入本机离线数据');
}

function settingsHintMessage(): string {
  return t('cloud_backup.devicelocalimportflow.settings_hint', undefined,
    '可随时在「设置 → 账号管理」中导入本机离线数据');
}

function encryptedOfflineMessage(): string {
  return t('cloud_backup.devicelocalimportflow.encrypted_message', undefined,
    '本机离线数据开启了主密码加密，需要当时的主密码才能把密码、私钥和 2FA 转入华为账号。\n\n' +
    '请先退出账号，在离线模式下关闭数据加密，再登录并在「设置 → 账号管理」中导入。离线数据保持不变。');
}

export interface DeviceLocalImportUi {
  cancelColor: string;
  confirmColor: string;
  uiContext: UIContext;
  /** Called after rows were committed, so the page reloads its lists. */
  onImported: () => void;
}

/**
 * Copies data saved in offline mode into the signed-in Huawei account after the
 * user confirms, then uploads it. The offline store is only read; signing out
 * returns to exactly the offline data that existed before.
 */
export class DeviceLocalImportFlow {
  private static instance: DeviceLocalImportFlow | null = null;
  private busy: boolean = false;
  private offeredOwners: string[] = [];

  static getInstance(): DeviceLocalImportFlow {
    if (DeviceLocalImportFlow.instance === null) {
      DeviceLocalImportFlow.instance = new DeviceLocalImportFlow();
    }
    return DeviceLocalImportFlow.instance;
  }

  /** Asks once per account after sign-in; the settings entry stays available afterwards. */
  async offerAfterSignIn(context: common.Context, ui: DeviceLocalImportUi): Promise<void> {
    const owner: string = this.signedInOwner();
    if (owner === '' || this.busy || this.offeredOwners.indexOf(owner) >= 0) { return; }
    const claimedOwner: string = this.readPref(context, CLAIMED_OWNER_KEY);
    if (this.readPref(context, PROMPT_KEY_PREFIX + owner) !== '' ||
      (claimedOwner !== '' && claimedOwner !== owner)) {
      return;
    }
    this.busy = true;
    try {
      // Not settled yet: ask again on a later page show instead of racing the cloud-first pull.
      if (!(await this.waitForCloudBootstrap(owner)) || this.signedInOwner() !== owner) { return; }
      let preparation: DeviceLocalImportPreparation =
        await CloudStore.getInstance().prepareDeviceLocalImport();
      if (preparation.ownerScopeId !== owner || this.signedInOwner() !== owner ||
        preparation.state === 'unavailable') {
        return;
      }
      this.offeredOwners.push(owner);
      if (preparation.state === 'encrypted') {
        this.writePref(context, PROMPT_KEY_PREFIX + owner, 'encrypted');
        preparation = await this.prepareEncrypted(preparation, ui);
        if (this.signedInOwner() !== owner) { return; }
      }
      if (preparation.state !== 'ready' || preparation.plan === null || preparation.counts === null) {
        return;
      }
      // P1-10: An E2EE-enabled account must unlock before importing unencrypted offline rows
      // so mergePortableBackup seals them directly in the atomic restore transaction.
      const activeCrypto: DataCrypto = DataCrypto.getInstance();
      if (activeCrypto.isSetupComplete() && !activeCrypto.isReady()) {
        if (!(await requestCryptoUnlock(ui.uiContext, this.appContextForUnlock(ui),
          t('cloud_backup.devicelocalimportflow.a7946d', undefined, '解锁账号的加密数据后，才能转入离线数据')))) {
          appToast(settingsHintMessage(), AppToastKind.INFO);
          return;
        }
      }
      if (!(await this.confirm(preparation.counts, false, ui, preparation.skippedSecrets))) {
        this.writePref(context, PROMPT_KEY_PREFIX + owner, 'declined');
        appToast(settingsHintMessage(), AppToastKind.INFO);
        return;
      }
      await this.execute(context, owner, preparation.plan, preparation.counts, ui);
    } catch (error) {
      hilog.warn(0x0001, 'DeviceLocalImport', 'sign-in offer failed: ' + JSON.stringify(error));
    } finally {
      this.busy = false;
    }
  }

  /** Settings entry: always available while signed in, also after the prompt was declined. */
  async importFromSettings(context: common.Context, ui: DeviceLocalImportUi): Promise<void> {
    const owner: string = this.signedInOwner();
    if (owner === '') {
      appToast(t('cloud_backup.devicelocalimportflow.19344c', undefined, '请先登录华为账号'), AppToastKind.INFO);
      return;
    }
    if (this.busy) {
      appToast(t('cloud_backup.devicelocalimportflow.c6d5d2', undefined, '正在处理本机离线数据，请稍候'), AppToastKind.INFO);
      return;
    }
    if (!this.cloudBootstrapSettled()) {
      appToast(bootstrapPendingMessage(), AppToastKind.INFO);
      return;
    }
    this.busy = true;
    try {
      let preparation: DeviceLocalImportPreparation =
        await CloudStore.getInstance().prepareDeviceLocalImport();
      if (preparation.ownerScopeId !== owner || this.signedInOwner() !== owner) { return; }
      if (preparation.state === 'absent' || preparation.state === 'empty') {
        appToast(t('cloud_backup.devicelocalimportflow.017900', undefined, '本机没有需要导入的离线数据'), AppToastKind.INFO);
        return;
      }
      if (preparation.state === 'encrypted') {
        preparation = await this.prepareEncrypted(preparation, ui);
        if (preparation.state === 'encrypted' || this.signedInOwner() !== owner) { return; }
      }
      if (preparation.state !== 'ready' || preparation.plan === null || preparation.counts === null) {
        appToast(t('cloud_backup.devicelocalimportflow.df19d3', undefined, '本机离线数据暂时无法读取，请稍后重试'), AppToastKind.ERROR);
        return;
      }
      const activeCrypto: DataCrypto = DataCrypto.getInstance();
      if (activeCrypto.isSetupComplete() && !activeCrypto.isReady()) {
        if (!(await requestCryptoUnlock(ui.uiContext, this.appContextForUnlock(ui),
          t('cloud_backup.devicelocalimportflow.a7946d', undefined, '解锁账号的加密数据后，才能转入离线数据')))) {
          return;
        }
      }
      const claimedOwner: string = this.readPref(context, CLAIMED_OWNER_KEY);
      if (!(await this.confirm(preparation.counts, claimedOwner !== '' && claimedOwner !== owner, ui,
        preparation.skippedSecrets))) {
        return;
      }
      await this.execute(context, owner, preparation.plan, preparation.counts, ui);
    } catch (error) {
      hilog.warn(0x0001, 'DeviceLocalImport', 'settings import failed: ' + JSON.stringify(error));
    } finally {
      this.busy = false;
    }
  }

  private async execute(context: common.Context, owner: string, plan: PortableBackupRestorePlan,
    counts: DeviceLocalImportCounts, ui: DeviceLocalImportUi): Promise<void> {
    const cloud: CloudStore = CloudStore.getInstance();
    let merged: boolean = false;
    try {
      if (this.signedInOwner() === owner && this.cloudBootstrapSettled()) {
        merged = await CloudSyncCoordinator.getInstance().runExclusiveRestore(
          (): Promise<boolean> => cloud.mergePortableBackup(plan));
      }
    } catch (error) {
      hilog.warn(0x0001, 'DeviceLocalImport', 'merge failed: ' + JSON.stringify(error));
    }
    if (!merged) {
      appToast(t('cloud_backup.devicelocalimportflow.c9ac81', undefined, '导入未完成，账号数据和本机离线数据都没有改动；') + settingsHintMessage(), AppToastKind.ERROR);
      return;
    }
    this.writePref(context, PROMPT_KEY_PREFIX + owner, 'imported');
    if (this.readPref(context, CLAIMED_OWNER_KEY) === '') { this.writePref(context, CLAIMED_OWNER_KEY, owner); }
    hilog.info(0x0001, 'DeviceLocalImport', 'imported rows=' + deviceLocalImportTotal(counts).toString() +
      ' skippedExisting=' + counts.skippedExisting.toString() +
      ' skippedForeign=' + counts.skippedForeign.toString());
    // Safety net (mergePortableBackup already seals in-tx when DEK is ready); pass context for SSH stores.
    if (DataCrypto.getInstance().isReady()) { await migrateAfterCryptoUnlock(context); }
    try { ui.onImported(); } catch (_refreshError) {}
    const imported: string = t('cloud_backup.devicelocalimportflow.b3099a', undefined, '已导入 ') + deviceLocalImportSummary(counts);
    if (!cloud.isCloudAvailable() || cloud.requiresCloudServiceGuidance()) {
      appToast(imported + t('cloud_backup.devicelocalimportflow.9f68ad', undefined, '；云同步可用后请在「设置 → 云同步」中上传'), AppToastKind.SUCCESS);
      return;
    }
    appToast(imported + t('cloud_backup.devicelocalimportflow.e31e73', undefined, '，正在上传到华为云空间…'), AppToastKind.INFO);
    const uploaded: boolean = await cloud.uploadAllToCloud();
    appToast(uploaded ? t('cloud_backup.devicelocalimportflow.29fbfe', undefined, '本机离线数据已导入并上传到华为云空间') :
        imported + t('cloud_backup.devicelocalimportflow.5e00bc', undefined, '；上传未完成，可在「设置 → 云同步」中重新上传'), uploaded ? AppToastKind.SUCCESS : AppToastKind.ERROR);
  }

  private appContextForUnlock(ui: DeviceLocalImportUi): common.Context {
    return ui.uiContext.getHostContext() as common.Context;
  }

  /** Asks for the offline store's password and reads it again; declined, it stays 'encrypted'. */
  private async prepareEncrypted(preparation: DeviceLocalImportPreparation,
    ui: DeviceLocalImportUi): Promise<DeviceLocalImportPreparation> {
    const params: Record<string, string> | null =
      cryptoContractParamsFromRows(preparation.sourceCryptoRows ?? []);
    if (params === null) {
      await this.showNotice(t('cloud_backup.devicelocalimportflow.5c855d', undefined, '本机离线数据已加密'), encryptedOfflineMessage(), ui);
      return preparation;
    }
    // Opened values must meet the account's key before the upload that follows the import.
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (crypto.isSetupComplete() && !crypto.isReady() && !(await requestCryptoUnlock(ui.uiContext,
      this.appContextForUnlock(ui), t('cloud_backup.devicelocalimportflow.a7946d', undefined, '解锁账号的加密数据后，才能转入离线数据')))) {
      appToast(settingsHintMessage(), AppToastKind.INFO);
      return preparation;
    }
    const key: Uint8Array | null = await requestForeignContractKey(ui.uiContext, t('cloud_backup.devicelocalimportflow.a46292', undefined, '离线数据的主密码'),
      t('cloud_backup.devicelocalimportflow.302f4b', undefined, '只用来打开本机离线数据，不会保存，也不会改动账号的主密码。'),
      params, 'device-local');
    if (key === null) {
      appToast(settingsHintMessage(), AppToastKind.INFO);
      return preparation;
    }
    try {
      return await CloudStore.getInstance().prepareDeviceLocalImport(
        (value: string, table: string, recordId: string, fieldName: string): string =>
          DataCrypto.getInstance().decryptWithForeignKey(key, value, table, recordId, fieldName));
    } finally {
      key.fill(0);
    }
  }

  private async confirm(counts: DeviceLocalImportCounts, otherAccountClaimed: boolean,
    ui: DeviceLocalImportUi, skipped: number | undefined): Promise<boolean> {
    const openedSecrets: boolean = skipped !== undefined;
    const skippedSecrets: number = skipped ?? 0;
    const lines: string[] = [
      t('cloud_backup.devicelocalimportflow.606e70', undefined, '检测到你在离线模式下保存的数据：') + deviceLocalImportSummary(counts) + t('common.punct.stop_sep', undefined, '。'),
      t('cloud_backup.devicelocalimportflow.3b3c6b', undefined, '导入后会合并到当前华为账号并上传到华为云空间。本机离线数据保持不变，退出账号后仍可使用。'),
      t('cloud_backup.devicelocalimportflow.104b17', undefined, 'SSH 主机指纹、RDP 证书和 VNC 明文密码授权在首次连接时需要重新确认。')
    ];
    if (counts.lanHosts > 0) {
      lines.push(t('cloud_backup.devicelocalimportflow.502973', undefined, '仅本机主机只导入到这台设备的账号数据中，不会上传到云端。'));
    }
    if (counts.moonlight > 0) {
      lines.push(t('cloud_backup.devicelocalimportflow.7dc74b', undefined, 'Moonlight 主机导入后需要重新配对。'));
    }
    if (counts.skippedExisting > 0) {
      lines.push(t('cloud_backup.devicelocalimportflow.4acf02', undefined, '账号中已有的 ') + tp('cloud_backup.import_existing_kept', counts.skippedExisting, undefined, '{count} 项保持不变，不会被覆盖。'));
    }
    if (openedSecrets && !DataCrypto.getInstance().isSetupComplete()) {
      lines.push(t('cloud_backup.devicelocalimportflow.16aa1d', undefined, '当前账号没有启用端到端加密，离线数据里的密码类内容转入后不再受主密码保护。'));
    }
    if (skippedSecrets > 0) {
      lines.push(tp('cloud_backup.import_encrypted_skipped', skippedSecrets, undefined, '{count} 项加密内容无法转入（如 VNC 密码或已损坏的内容），需要重新填写。'));
    }
    if (otherAccountClaimed) {
      lines.push(t('cloud_backup.devicelocalimportflow.6282ad', undefined, '注意：这些离线数据已经导入过另一个华为账号，再次导入后两个账号各有一份。'));
    }
    return appConfirm({
      title: t('cloud_backup.devicelocalimportflow.2c61ef', undefined, '导入本机离线数据？'),
      message: lines.join('\n\n'),
      cancelLabel: t('cloud_backup.devicelocalimportflow.041b3a', undefined, '暂不导入'),
      confirmLabel: t('cloud_backup.devicelocalimportflow.be253e', undefined, '导入并上传'),
      uiContext: ui.uiContext
    });
  }

  private async showNotice(title: string, message: string, ui: DeviceLocalImportUi): Promise<void> {
    try {
      await promptAction.showDialog({
        title: title, message: message, buttons: [{ text: t('cloud_backup.devicelocalimportflow.cb63c6', undefined, '知道了'), color: ui.confirmColor }]
      });
    } catch (_dismissed) {}
  }

  /**
   * Importing before the first cloud-first pull finishes would let the explicit
   * upload push offline rows ahead of the account's cloud copy. Without cloud the
   * import stays local and quarantined until the user picks a direction.
   */
  private cloudBootstrapSettled(): boolean {
    const cloud: CloudStore = CloudStore.getInstance();
    return !cloud.isCloudAvailable() || cloud.hasCloudBootstrapCompleted();
  }

  /** The first cloud-first pull runs after the home page appears; give it a moment to settle. */
  private async waitForCloudBootstrap(owner: string): Promise<boolean> {
    const startedAt: number = Date.now();
    while (!this.cloudBootstrapSettled() && this.signedInOwner() === owner &&
      Date.now() - startedAt < BOOTSTRAP_WAIT_MS) {
      await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 1000); });
    }
    return this.cloudBootstrapSettled();
  }

  private signedInOwner(): string {
    if (AppCloneContext.getInstance().isLocalOnly()) { return ''; }
    const scope: AccountScopeToken = CloudStore.getInstance().currentScope();
    return scope.kind === 'huawei_account' ? scope.ownerScopeId.trim() : '';
  }

  private readPref(context: common.Context, key: string): string {
    try {
      const value: preferences.ValueType =
        preferences.getPreferencesSync(context, { name: PREFS_NAME }).getSync(key, '');
      return typeof value === 'string' ? value : '';
    } catch (_error) {
      return '';
    }
  }

  private writePref(context: common.Context, key: string, value: string): void {
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
    } catch (error) {
      hilog.warn(0x0001, 'DeviceLocalImport', 'preference write failed: ' + JSON.stringify(error));
    }
  }
}
