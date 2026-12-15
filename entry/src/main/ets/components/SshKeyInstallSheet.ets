/**
 * SshKeyInstallSheet.ets — 安装 SSH 公钥到远端主机
 *
 * 流程:
 *   1. 选择目标 SSH Host (从主机列表)
 *   2. 显示认证方式 (密码/旧密钥)
 *   3. locked Host/Key → showLockGate
 *   4. 安装公钥 → 验证新密钥 → 可选切换 Host
 */
import { requestCryptoUnlock } from '../services/CryptoUnlockCoordinator';
import { common } from '@kit.AbilityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { RemoteHost } from '../model/RemoteHost';
import { SshKey } from '../model/SshKey';
import { Palette, AppTheme, themePalette } from '../common/Theme';
import { showLockGate, lockGateErrorMessage } from './LockGate';
import { appUiSwitchOnColor, appUiAccentInk, appUiOnAccentText, appUiTint } from '../common/AppUiColorPolicy';
import { ExtensionLoader, SshNativeOperationPromise } from '../services/ExtensionLoader';
import { DataCrypto } from '../services/DataCrypto';
import { HostSyncService } from '../services/HostSyncService';
import { KeyVaultService } from '../services/KeyVaultService';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { formatUserAtHost } from '../services/EndpointAddressPolicy';
import { SshPublicKeyInstallResult, SshAuthTestResult } from '../types/rdpnapi';
import { SshProxyProfileStore } from '../services/SshProxyProfileStore';
import { SshProxyRuntimePlan, resolveSshProxyRuntimePlan } from
  '../services/SshProxyRuntimePolicy';
import {
  buildSshOperationSessionConfig,
  SshOperationConfigResult,
  SshOperationTargetAuth
} from '../services/SshOperationConfigPolicy';
import {
  SshOperationRouteSecretResult,
  SshOperationRouteSecretScope,
  SshOperationRouteSecretService
} from '../services/SshOperationRouteSecretService';
import { AppToastKind, appToast } from './ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { liquidSwitch } from './ui/LiquidSwitch';

interface SshKeyInstallHostView {
  id: string;
  label: string;
  host: string;
  port: number;
  username: string;
  locked: boolean;
  passwordConfigured: boolean;
  keyConfigured: boolean;
}

interface SshKeyInstallTargetView {
  label: string;
  locked: boolean;
}

@Component
export struct SshKeyInstallSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop targetKeyId: string;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('remoteDesktopBgFlag') @Watch('onAppBackgroundChange')
  appInBackground: boolean = false;
  onComplete?: () => void;

  @State hosts: SshKeyInstallHostView[] = [];
  @State selectedHostId: string = '';
  @State installing: boolean = false;
  @State verifying: boolean = false;
  @State installResult: SshPublicKeyInstallResult | null = null;
  @State verifyResult: SshAuthTestResult | null = null;
  @State hostSwitchSaveError: string = '';
  @State step: number = 0; // 0=select host, 1=install, 2=verify, 3=done
  @State switchToNewKey: boolean = true;
  /** The key has a passphrase: it cannot be verified here, so verification is skipped and the host is not switched. */
  @State verifySkipped: boolean = false;
  /** Bumped by 取消 and 返回: an install still finishing in the background no longer touches the sheet. */
  private installGeneration: number = 0;
  @State hostViewRevision: number = 0;

  private loader: ExtensionLoader = ExtensionLoader.getInstance();
  private hostSync: HostSyncService = HostSyncService.getInstance();
  private kvs: KeyVaultService = KeyVaultService.getInstance();
  private proxyProfiles: SshProxyProfileStore = new SshProxyProfileStore();
  private proxyProfilesReady: boolean = false;
  private operationId: number = 0;
  private hostDataUnsubscribe: (() => void) | null = null;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }

  private onAppBackgroundChange(): void {
    if (this.appInBackground) {
      SshOperationRouteSecretService.getInstance().clearAll();
    }
  }

  aboutToAppear(): void {
    this.proxyProfilesReady = this.proxyProfiles.init(getContext(this) as common.Context);
    this.loadHosts();
    if (!this.hostDataUnsubscribe) {
      this.hostDataUnsubscribe = this.hostSync.onDataChange((): void => {
        this.loadHosts();
      });
    }
  }

  aboutToDisappear(): void {
    this.installGeneration++;
    this.installing = false;
    this.verifying = false;
    this.cancelOperation();
    if (this.hostDataUnsubscribe) {
      this.hostDataUnsubscribe();
      this.hostDataUnsubscribe = null;
    }
  }

  private cancelOperation(): void {
    if (this.operationId > 0) {
      this.loader.cancelSshOperation(this.operationId);
      this.operationId = 0;
    }
  }

  /** 取消 while installing or verifying: stop the operation and go back to the host choice. */
  private cancelInstall(): void {
    const verifying: boolean = this.verifying;
    this.cancelOperation();
    this.installing = false;
    this.verifying = false;
    this.backToHostChoice();
    appToast(verifying ? t('ssh.sshkeyinstallsheet.e17dc6', undefined, '已取消验证；公钥已写入这台主机', this.i18nRevision) : t('ssh.sshkeyinstallsheet.08fc62', undefined, '已取消安装', this.i18nRevision), AppToastKind.INFO);
  }

  private backToHostChoice(): void {
    this.installGeneration++;
    this.step = 0;
    this.installResult = null;
    this.verifyResult = null;
    this.verifySkipped = false;
    this.hostSwitchSaveError = '';
  }

  private loadHosts(): void {
    const selectedId: string = this.selectedHostId;
    const allHosts: RemoteHost[] = this.hostSync.getAllHosts();
    this.hosts = allHosts.filter((host: RemoteHost): boolean => host.protocol === 'ssh')
      .map((host: RemoteHost): SshKeyInstallHostView => ({
        id: host.id,
        label: host.label,
        host: host.host,
        port: host.port,
        username: host.username,
        locked: host.locked,
        passwordConfigured: host.passwordConfigured || host.password.length > 0,
        keyConfigured: host.sshKeyId !== '' || host.sshKeyDataConfigured ||
          host.sshKeyData.length > 0
      }));
    this.hostViewRevision += 1;
    if (selectedId !== '') {
      const refreshed: SshKeyInstallHostView | undefined = this.hosts.find(
        (host: SshKeyInstallHostView): boolean => host.id === selectedId);
      this.selectedHostId = refreshed === undefined ? '' : refreshed.id;
      if (refreshed === undefined && this.step === 0 && !this.installing) {
        appToast(t('ssh.sshkeyinstallsheet.155d2e', undefined, '所选 SSH 主机已被删除，请重新选择', this.i18nRevision), AppToastKind.ERROR);
      }
    }
  }

  private targetEncrypted(): boolean {
    const key: SshKey | undefined = this.kvs.getSshKey(this.targetKeyId);
    return key !== undefined && key.privateKeyEncrypted;
  }

  private targetView(): SshKeyInstallTargetView | null {
    const key: SshKey | undefined = this.kvs.getSshKey(this.targetKeyId);
    return key === undefined ? null : { label: key.label, locked: key.locked };
  }

  private sha256Hex(value: string): string {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: new util.TextEncoder().encode(value) });
    const bytes: Uint8Array = md.digestSync().data;
    let result: string = '';
    for (let index = 0; index < bytes.length; index++) {
      result += bytes[index].toString(16).padStart(2, '0');
    }
    return result;
  }

  private hostOperationIdentity(host: RemoteHost): string {
    return this.sha256Hex('ssh-key-install-host:v1\u0000' +
      JSON.stringify(host.toJSON()) + '\u0000' + host.runtimeSecretStateSignature());
  }

  private targetKeyOperationIdentity(key: SshKey): string {
    return this.sha256Hex('ssh-key-install-target:v1\u0000' +
      JSON.stringify(key.toJSON()));
  }

  // ====== 安装流程 ======
  private async doInstall(): Promise<void> {
    if (this.installing) { return; }
    const selectedView: SshKeyInstallHostView | undefined = this.hosts.find(
      (host: SshKeyInstallHostView): boolean => host.id === this.selectedHostId);
    if (selectedView === undefined) {
      appToast(t('ssh.sshkeyinstallsheet.c9571f', undefined, '请选择目标主机', this.i18nRevision), AppToastKind.ERROR);
      return;
    }

    this.installing = true;
    const generation: number = ++this.installGeneration;
    let begun: boolean = false;
    try {
      // 鉴权
      if (selectedView.locked) {
        const r = await showLockGate(selectedView.label, 'biometric');
        if (generation !== this.installGeneration) { return; }
        if (!r.ok) { const m = lockGateErrorMessage(r); if (m !== '') { appToast(m, AppToastKind.ERROR); } return; }
      }
      const targetView: SshKeyInstallTargetView | null = this.targetView();
      if (targetView === null) {
        appToast(t('ssh.sshkeyinstallsheet.6435b6', undefined, '所选 SSH 密钥已不存在，请重新选择', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      if (targetView.locked) {
        const r = await showLockGate(targetView.label, 'biometric');
        if (generation !== this.installGeneration) { return; }
        if (!r.ok) { const m = lockGateErrorMessage(r); if (m !== '') { appToast(m, AppToastKind.ERROR); } return; }
      }

      const crypto: DataCrypto = DataCrypto.getInstance();
      if (crypto.isSetupComplete() && !crypto.isReady()) {
        appToast(t('ssh.sshkeyinstallsheet.87c3a6', undefined, '本地加密仓库已锁定，请先解锁后重试', this.i18nRevision), AppToastKind.ERROR);
        void requestCryptoUnlock(this.getUIContext(), getContext(this) as common.Context, t('ssh.sshkeyinstallsheet.e0422a', undefined, '解锁后可继续此操作。', this.i18nRevision));
        return;
      }
      const host: RemoteHost | undefined = this.hostSync.getHost(this.selectedHostId);
      const targetKey: SshKey | undefined = this.kvs.getSshKey(this.targetKeyId);
      if (host === undefined || host.protocol !== 'ssh') {
        appToast(t('ssh.sshkeyinstallsheet.cf734f', undefined, '所选 SSH 主机已变化，请重新选择', this.i18nRevision), AppToastKind.ERROR);
        this.loadHosts();
        return;
      }
      if (targetKey === undefined) {
        appToast(t('ssh.sshkeyinstallsheet.6435b6', undefined, '所选 SSH 密钥已不存在，请重新选择', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      if ((host.locked && !selectedView.locked) || (targetKey.locked && !targetView.locked)) {
        appToast(t('ssh.sshkeyinstallsheet.1a99d6', undefined, '安全锁状态已变化，请重新验证后重试', this.i18nRevision), AppToastKind.ERROR);
        this.loadHosts();
        return;
      }

      // 校验公钥
      if (!this.loader.validatePublicKeyForAuthorizedKeys(targetKey.publicKey)) {
        appToast(t('ssh.sshkeyinstallsheet.bdbed5', undefined, '这把密钥的公钥无效，无法安装', this.i18nRevision), AppToastKind.ERROR);
        return;
      }

      let authPrivateKey: string = '';
      let authPassphrase: string = '';
      if (host.sshUseKey) {
        authPassphrase = host.sshKeyPassphrase;
        if (host.sshKeyId !== '') {
          const authKey: SshKey | undefined = this.kvs.getSshKey(host.sshKeyId);
          if (authKey === undefined || authKey.privateKey === '') {
            appToast(t('ssh.sshkeyinstallsheet.a3b307', undefined, '当前主机的认证私钥不可用，请检查密钥保险库', this.i18nRevision), AppToastKind.ERROR);
            return;
          }
          authPrivateKey = authKey.privateKey;
        } else {
          authPrivateKey = host.sshKeyData;
        }
        if (authPrivateKey === '') {
          appToast(t('ssh.sshkeyinstallsheet.27bd47', undefined, '当前主机的认证私钥不可用，请先解锁或重新配置', this.i18nRevision), AppToastKind.ERROR);
          return;
        }
        if (host.sshKeyPassphraseConfigured && authPassphrase === '') {
          appToast(t('ssh.sshkeyinstallsheet.18769a', undefined, '当前私钥密码不可用，请先解锁后重试', this.i18nRevision), AppToastKind.ERROR);
          return;
        }
      } else if (host.password === '') {
        appToast(host.passwordConfigured ?
          t('ssh.sshkeyinstallsheet.7b5fa5', undefined, '服务器密码不可用，请先解锁后重试', this.i18nRevision) : t('ssh.sshkeyinstallsheet.2f44c7', undefined, '当前主机未配置服务器密码', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      if (targetKey.privateKey === '') {
        appToast(t('ssh.sshkeyinstallsheet.7286c8', undefined, '所选 SSH 私钥不可用，请先解锁后重试', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      if (!this.proxyProfilesReady) {
        appToast(t('ssh.sshkeyinstallsheet.520869', undefined, 'SSH 连接方式存储不可读，请重新打开后重试', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      const plan: SshProxyRuntimePlan = resolveSshProxyRuntimePlan(
        host, this.proxyProfiles.load(host.id));
      const currentScope = AccountSessionCoordinator.getInstance().currentScope();
      const routeScope: SshOperationRouteSecretScope = {
        ownerScopeId: currentScope.ownerScopeId,
        storeIdentity: currentScope.storeIdentity,
        accountGeneration: currentScope.generation
      };
      const routeSecrets: SshOperationRouteSecretResult =
        SshOperationRouteSecretService.getInstance().resolve(host, plan, '', routeScope);
      if (!routeSecrets.ok) {
        const retryHint: string =
          routeSecrets.code === 'E-SSH-OPERATION-HOP-INTERACTIVE-NONREPLAYABLE' ? '' :
            t('ssh.sshkeyinstallsheet.cbbc57', undefined, '；请先连接一次这台主机（完成跳板机验证），再在 60 秒内重试', this.i18nRevision);
        appToast(routeSecrets.message + retryHint, AppToastKind.ERROR);
        return;
      }
      const installAuth: SshOperationTargetAuth = {
        authMethod: host.sshUseKey ? 'publickey' : 'password',
        password: host.sshUseKey ? '' : host.password,
        privateKeyPem: authPrivateKey,
        privateKeyPassphrase: host.sshUseKey ? authPassphrase : '',
        keyboardInteractiveResponses: []
      };
      const installConfig: SshOperationConfigResult = buildSshOperationSessionConfig(
        host, plan, 'install', installAuth, routeSecrets.secrets);
      if (!installConfig.ok || installConfig.config === null) {
        appToast(installConfig.message, AppToastKind.ERROR);
        return;
      }
      const verifyAuth: SshOperationTargetAuth = {
        authMethod: 'publickey', password: '', privateKeyPem: targetKey.privateKey,
        privateKeyPassphrase: '', keyboardInteractiveResponses: []
      };
      const verifyConfig: SshOperationConfigResult = buildSshOperationSessionConfig(
        host, plan, 'key_auth', verifyAuth, routeSecrets.secrets);
      if (!verifyConfig.ok || verifyConfig.config === null) {
        appToast(verifyConfig.message, AppToastKind.ERROR);
        return;
      }
      const hostOperationIdentity: string = this.hostOperationIdentity(host);
      const targetKeyOperationIdentity: string = this.targetKeyOperationIdentity(targetKey);

      begun = true;
      this.step = 1;
      this.installResult = null;
      this.verifyResult = null;
      this.verifySkipped = false;
      this.hostSwitchSaveError = '';

      const installOperation: SshNativeOperationPromise<SshPublicKeyInstallResult> =
        this.loader.installSshPublicKeyOperationAsync(
          installConfig.config, targetKey.publicKey, 60000);
      this.operationId = installOperation.operationId;
      const result: SshPublicKeyInstallResult = await installOperation;
      if (this.operationId === installOperation.operationId) { this.operationId = 0; }
      if (generation !== this.installGeneration) { return; }
      this.installResult = result;

      if (result['ok'] && targetKey.privateKeyEncrypted) {
        // The new key has a passphrase this sheet does not ask for: it cannot log in here to verify itself, so
        // verification is skipped and the host keeps its current sign-in.
        this.verifySkipped = true;
        this.step = 3;
      } else if (result['ok']) {
        // 安装成功 → 验证新密钥
        this.step = 2;
        this.verifying = true;

        const verifyOperation: SshNativeOperationPromise<SshAuthTestResult> =
          this.loader.testSshKeyAuthOperationAsync(verifyConfig.config, 45000);
        this.operationId = verifyOperation.operationId;
        const testResult: SshAuthTestResult = await verifyOperation;
        if (this.operationId === verifyOperation.operationId) { this.operationId = 0; }
        if (generation !== this.installGeneration) { return; }
        this.verifyResult = testResult;
        this.verifying = false;

        if (testResult['ok'] && this.switchToNewKey) {
          // 验证跨越异步边界。提交前必须重新读取主机和目标密钥，并确认
          // 整个操作身份未变化，避免把已删除或已替换的 key ID 写回主机。
          const currentCrypto: DataCrypto = DataCrypto.getInstance();
          if (currentCrypto.isSetupComplete() && !currentCrypto.isReady()) {
            this.hostSwitchSaveError =
              t('ssh.sshkeyinstallsheet.d3b9ee', undefined, '新密钥已安装并验证成功，但本地加密仓库已锁定；未保存认证方式。', this.i18nRevision);
            this.step = 3;
            return;
          }
          const latestHost: RemoteHost | undefined = this.hostSync.getHost(host.id);
          const latestTargetKey: SshKey | undefined = this.kvs.getSshKey(targetKey.id);
          if (latestHost === undefined || latestTargetKey === undefined ||
            this.selectedHostId !== host.id || this.targetKeyId !== targetKey.id ||
            this.hostOperationIdentity(latestHost) !== hostOperationIdentity ||
            this.targetKeyOperationIdentity(latestTargetKey) !== targetKeyOperationIdentity) {
            this.hostSwitchSaveError =
              t('ssh.sshkeyinstallsheet.057863', undefined, '新密钥已安装并验证成功，但主机或密钥配置已变化；未保存认证方式，请重新打开后确认。', this.i18nRevision);
            this.step = 3;
            return;
          }
          const updated: RemoteHost = latestHost.runtimeClone();
          updated.sshUseKey = true;
          updated.password = '';
          updated.passwordConfigured = false;
          updated.sshKeyId = latestTargetKey.id;
          updated.sshKeyData = '';
          updated.sshKeyDataConfigured = false;
          updated.sshKeyPassphrase = '';
          updated.sshKeyPassphraseConfigured = false;
          updated.sshKeyPath = 'KeyVault: ' + latestTargetKey.label;
          if (!this.hostSync.updateHost(updated)) {
            this.hostSwitchSaveError = t('ssh.sshkeyinstallsheet.c40082', undefined, '新密钥已安装并验证成功，但主机认证方式未能保存；请返回主机编辑页重试。', this.i18nRevision);
            appToast(this.hostSwitchSaveError, AppToastKind.ERROR);
          }
        }

        this.step = 3;
      }
    } catch (err) {
      if (generation !== this.installGeneration) { return; }
      if (this.verifying) {
        // The install had already succeeded: this was the verification failing.
        this.verifying = false;
        const failed: SshAuthTestResult = { ok: false, code: -1, message: t('ssh.sshkeyinstallsheet.21f1ae', undefined, '验证时出错，请重试', this.i18nRevision) };
        this.verifyResult = failed;
        this.step = 3;
      } else if (begun) {
        this.installResult = {
          ok: false, alreadyInstalled: false, verified: false, code: -99,
          message: t('ssh.sshkeyinstallsheet.edb41f', undefined, '安装时出错，请检查网络和主机后重试', this.i18nRevision)
        };
      }
    } finally {
      if (generation === this.installGeneration) {
        this.cancelOperation();
        this.installing = false;
      }
    }
  }

  // ====== Host 列表项 ======
  @Builder hostItem(host: SshKeyInstallHostView) {
    Row() {
      Column() {
        Text(host.label).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(this.pal().text).fontFamily(this.font()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(formatUserAtHost(host.username, host.host, host.port))
          .fontSize(11).fontColor(this.pal().text3).maxLines(1)
        // 认证方式
        Row() {
          if (host.passwordConfigured) {
            Text(t('ssh.sshkeyinstallsheet.c839a8', undefined, '密码', this.i18nRevision)).fontSize(10).fontColor(this.pal().success)
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .borderRadius(3).backgroundColor(appUiTint(this.pal().success, '18'))
          }
          if (host.keyConfigured) {
            Text(t('ssh.sshkeyinstallsheet.0d1965', undefined, '密钥', this.i18nRevision)).fontSize(10).fontColor(appUiAccentInk(this.accentColor, this.pal().text))
              .padding({ left: 4, right: 4, top: 1, bottom: 1 })
              .borderRadius(3).backgroundColor(appUiTint(this.accentColor, '18'))
              .margin({ left: 4 })
          }
          if (host.locked) {
            SymbolGlyph($r('sys.symbol.ohos_lock')).fontSize(10).fontColor([appUiAccentInk(this.accentColor, this.pal().text)]).margin({ left: 4 })
          }
        }.margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)

      if (this.selectedHostId === host.id) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
          .fontSize(20).fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
      } else {
        Column().width(20).height(20).borderRadius(10)
          .border({ width: 2, color: this.pal().text3, style: BorderStyle.Solid })
      }
    }
    .width('100%').padding(12).borderRadius(10)
    .backgroundColor(this.selectedHostId === host.id
      ? appUiTint(this.accentColor, '12') : this.pal().card)
    .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
    .onClick(() => { this.selectedHostId = host.id; })
  }

  build() {
    Column() {
      if (this.step === 0) {
        // ====== 选择主机 ======
        Text(t('ssh.sshkeyinstallsheet.b58852', undefined, '选择目标 SSH 主机，公钥将写入 ~/.ssh/authorized_keys', this.i18nRevision))
          .fontSize(12).fontColor(this.pal().text3).fontFamily(this.font())
          .margin({ bottom: 14 }).width('100%')

        if (this.hosts.length === 0) {
          Column() {
            Text(t('ssh.sshkeyinstallsheet.bec18c', undefined, '还没有 SSH 主机', this.i18nRevision)).fontSize(14).fontColor(this.pal().text2)
              .fontFamily(this.font()).margin({ bottom: 6 })
            Text(t('ssh.sshkeyinstallsheet.318ea8', undefined, '先在「远程主机」里添加一台 SSH 主机，再回来安装公钥', this.i18nRevision))
              .fontSize(12).fontColor(this.pal().text3).textAlign(TextAlign.Center)
          }.width('100%').padding(24).justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column() {
              ForEach(this.hosts, (host: SshKeyInstallHostView) => {
                this.hostItem(host)
                Blank().height(6)
              }, (host: SshKeyInstallHostView) => host.id + ':' + this.hostViewRevision.toString())
            }.width('100%')
          }.constraintSize({ maxHeight: 240 }).scrollBar(BarState.Off)
        }

        // The option comes before the button it changes.
        Row() {
          Text(this.targetEncrypted() ? t('ssh.sshkeyinstallsheet.751666', undefined, '这把密钥设有密码，安装后不会自动切换主机的登录方式', this.i18nRevision) :
            t('ssh.sshkeyinstallsheet.5c068b', undefined, '安装成功后，这台主机改用新密钥登录', this.i18nRevision))
            .fontSize(11).fontColor(this.pal().text3).fontFamily(this.font()).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.switchToNewKey && !this.targetEncrypted() })
              .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text)))
            .enabled(!this.targetEncrypted())
            .onChange((v: boolean) => { this.switchToNewKey = v; })
            .margin({ left: 8 })
        }.width('100%').margin({ top: 12 })

        Button(t('ssh.sshkeyinstallsheet.ccccb5', undefined, '安装公钥', this.i18nRevision)).width('100%').height(40).fontSize(14).fontWeight(FontWeight.Medium)
          .backgroundColor(this.selectedHostId !== '' ? this.accentColor : this.pal().surface)
          .fontColor(this.selectedHostId !== '' ? appUiOnAccentText(this.accentColor) : this.pal().text3)
          .borderRadius(10).margin({ top: 10 })
          .enabled(this.selectedHostId !== '' && !this.installing)
          .onClick(() => { this.doInstall(); })
      } else {
        // ====== 安装进度 ======
        Column() {
          // Step indicators
          Row() {
            this.stepDot(1, this.step >= 1 ? (this.installResult ? (this.installResult['ok'] ? 'done' : 'fail') : 'active') : 'pending', t('ssh.sshkeyinstallsheet.087db6', undefined, '安装', this.i18nRevision))
            this.stepLine(1)
            this.stepDot(2, this.verifySkipped ? 'pending' :
              (this.step >= 2 ? (this.verifyResult ? (this.verifyResult['ok'] ? 'done' : 'fail') : 'active') : 'pending'), t('ssh.sshkeyinstallsheet.80144e', undefined, '验证', this.i18nRevision))
            this.stepLine(2)
            this.stepDot(3, this.step >= 3 ?
              (this.hostSwitchSaveError === '' ? 'done' : 'fail') : 'pending', t('ssh.sshkeyinstallsheet.33246f', undefined, '完成', this.i18nRevision))
          }.width('100%').justifyContent(FlexAlign.Center).margin({ bottom: 16 })

          if (this.installResult !== null) {
            Column() {
              Row() {
                SymbolGlyph(this.installResult['ok'] ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.xmark_circle'))
                  .fontSize(18).fontColor([this.installResult['ok'] ? this.pal().success : this.pal().danger])
                Text(this.installResult['ok'] ? t('ssh.sshkeyinstallsheet.055c68', undefined, '安装成功', this.i18nRevision) : t('ssh.sshkeyinstallsheet.31d1bb', undefined, '安装失败', this.i18nRevision))
                  .fontSize(14).fontWeight(FontWeight.Medium)
                  .fontColor(this.installResult['ok'] ? this.pal().success : this.pal().danger)
                  .fontFamily(this.font()).margin({ left: 6 })
              }.margin({ bottom: 6 })
              Text(this.installResult['message'])
                .fontSize(11).fontColor(this.pal().text3).maxLines(4)
            }.width('100%').padding(12).borderRadius(10)
            .backgroundColor(this.pal().card).margin({ bottom: 8 })
          }

          if (this.verifyResult !== null) {
            Column() {
              Row() {
                SymbolGlyph(this.verifyResult['ok'] ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.xmark_circle'))
                  .fontSize(18).fontColor([this.verifyResult['ok'] ? this.pal().success : this.pal().danger])
                Text(this.verifyResult['ok'] ? t('ssh.sshkeyinstallsheet.7dc0b6', undefined, '新密钥验证成功', this.i18nRevision) : t('ssh.sshkeyinstallsheet.31231e', undefined, '验证失败', this.i18nRevision))
                  .fontSize(14).fontWeight(FontWeight.Medium)
                  .fontColor(this.verifyResult['ok'] ? this.pal().success : this.pal().danger)
                  .fontFamily(this.font()).margin({ left: 6 })
              }.margin({ bottom: 4 })
              if (!this.verifyResult['ok']) {
                Text(t('ssh.sshkeyinstallsheet.bcc659', undefined, '公钥已写入但新密钥无法登录。请检查服务器配置。', this.i18nRevision))
                  .fontSize(11).fontColor(this.pal().text2).maxLines(3)
              }
            }.width('100%').padding(12).borderRadius(10)
            .backgroundColor(this.pal().card).margin({ bottom: 8 })
          }

          if (this.verifySkipped) {
            Text(t('ssh.sshkeyinstallsheet.d721a2', undefined, '这把密钥设有密码，无法在这里验证登录，已跳过验证；主机仍用原来的方式登录。要改用新密钥，请在主机编辑里选择它并填写密码。', this.i18nRevision))
              .fontSize(12).fontColor(this.pal().text2).lineHeight(18)
              .width('100%').padding(12).borderRadius(10)
              .backgroundColor(this.pal().card).margin({ bottom: 8 })
          }

          if (this.hostSwitchSaveError !== '') {
            Text(this.hostSwitchSaveError)
              .fontSize(11).fontColor(this.pal().danger).maxLines(4)
              .width('100%').padding(12).borderRadius(10)
              .backgroundColor(this.pal().card).margin({ bottom: 8 })
          }

          if (this.installing || this.verifying) {
            LoadingProgress().width(32).height(32).color(this.accentColor)
            Button(t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision)).width('100%').height(40).fontSize(14)
              .backgroundColor(this.pal().surface).fontColor(this.pal().text2).borderRadius(10)
              .margin({ top: 12 })
              .onClick(() => { this.cancelInstall(); })
          } else if (this.step < 3) {
            // A failed install or verification is not a dead end: retry, or go back to choose another host.
            Row() {
              Button(t('ssh.sshkeyinstallsheet.11d024', undefined, '返回', this.i18nRevision)).layoutWeight(1).height(40).fontSize(14)
                .backgroundColor(this.pal().surface).fontColor(this.pal().text2).borderRadius(10)
                .onClick(() => { this.backToHostChoice(); })
              Button(t('ssh.sshkeyinstallsheet.e2d53a', undefined, '重试', this.i18nRevision)).layoutWeight(1).height(40).fontSize(14).fontWeight(FontWeight.Medium)
                .backgroundColor(this.accentColor).fontColor(appUiOnAccentText(this.accentColor)).borderRadius(10)
                .margin({ left: 10 })
                .onClick(() => { void this.doInstall(); })
            }.width('100%').margin({ top: 12 })
          }

          if (this.step >= 3 && this.verifyResult !== null && !this.verifyResult['ok']) {
            // A failed verification can be run again; the public key is already on the host.
            Button(t('ssh.sshkeyinstallsheet.2a7e74', undefined, '重新安装并验证', this.i18nRevision)).width('100%').height(40).fontSize(14)
              .backgroundColor(this.pal().surface).fontColor(appUiAccentInk(this.accentColor, this.pal().text)).borderRadius(10)
              .margin({ top: 12 })
              .onClick(() => { void this.doInstall(); })
          }

          if (this.step >= 3) {
            Button(this.hostSwitchSaveError === '' ? t('ssh.sshkeyinstallsheet.33246f', undefined, '完成', this.i18nRevision) : t('ssh.sshkeyinstallsheet.5517ac', undefined, '关闭（配置未保存）', this.i18nRevision))
              .width('100%').height(40).fontSize(14).fontWeight(FontWeight.Medium)
              .backgroundColor(this.accentColor).fontColor(appUiOnAccentText(this.accentColor)).borderRadius(10)
              .margin({ top: 12 })
              .onClick(() => { if (this.onComplete) { this.onComplete(); } })
          }
        }
      }
    }
    .width('100%')
  }

  @Builder stepDot(num: number, status: string, label: string) {
    Column() {
      if (status === 'active') {
        Stack() {
          Column().width(28).height(28).borderRadius(14).backgroundColor(this.accentColor)
          Text(num.toString()).fontSize(12).fontWeight(FontWeight.Bold).fontColor(appUiOnAccentText(this.accentColor))
        }.width(28).height(28)
      } else if (status === 'done') {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([this.pal().success])
          .width(28).height(28)
      } else if (status === 'fail') {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([this.pal().danger])
          .width(28).height(28)
      } else {
        Stack() {
          Column().width(28).height(28).borderRadius(14)
            .border({ width: 2, color: this.pal().text3, style: BorderStyle.Solid })
          Text(num.toString()).fontSize(12).fontColor(this.pal().text3)
        }.width(28).height(28)
      }
      Text(label).fontSize(10).fontColor(this.pal().text3).margin({ top: 4 })
    }
  }

  @Builder stepLine(idx: number) {
    Column()
      .width(32).height(2)
      .backgroundColor(this.step > idx ? this.accentColor : appUiTint(this.pal().text3, '44'))
      .margin({ left: 4, right: 4, bottom: 16 })
  }
}
