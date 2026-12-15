/**
 * KeyVaultPage.ets — 密钥保险库页面 v3 (官方图标按钮 + 滑动删除动画)
 *
 * 内嵌 HdsTabs: SSH 密钥 / 2FA 验证器
 * 非 @Entry, 作为 HostListPage 的第三个 Tab 内容。
 */
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { SshKey, SshKeyType } from '../model/SshKey';
import { ExtensionLoader } from '../services/ExtensionLoader';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { GeneratedSshKeyPair, SshPrivateKeyInfo } from '../types/rdpnapi';
import { TotpAlgorithm, TotpEntry } from '../model/TotpEntry';
import { KeyVaultService } from '../services/KeyVaultService';
import { SshKeyImportService, SshKeyImportResult, sshKeyTypeFromNative } from '../services/SshKeyImportService';
import { TotpEngine } from '../services/TotpEngine';
import { SshKeyCard } from '../components/SshKeyCard';
import { SshKeyManagerSheet, SshKeyPassphraseSubSheet } from '../components/SshKeyManagerSheet';
import { SshKeyInstallSheet } from '../components/SshKeyInstallSheet';
import { HostSyncService } from '../services/HostSyncService';
import {
  rustDeskTunnelDeletableKeyIds,
  rustDeskTunnelKeyInUseMessage,
  rustDeskTunnelKeysInUseMessage,
  rustDeskTunnelKeyStalePassphraseUsers,
  rustDeskTunnelKeyUsers
} from '../services/rustdesktunnel/RustDeskTunnelKeyUsage';
import { RemoteHost } from '../model/RemoteHost';
import { TotpCodeCard } from '../components/TotpCodeCard';
import { QrCodeScanner } from '../components/QrCodeScanner';
import { LockGateResult, showLockGate, lockGateErrorMessage } from '../components/LockGate';
import { Palette, AppTheme, AppMotion, themePalette } from '../common/Theme';
import {
  AppElevationLevel, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation
} from '../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppIconButton, AppIconTone } from '../components/ui/AppIconButton';
import { AppToastKind, appConfirm, appToast } from '../components/ui/AppFeedback';
import { SlidingSegment, SlidingSegmentTone } from '../components/SlidingSegment';
import { AppSheetHeader } from '../components/AppSheetHeader';
import { SshKeyDataSource, TotpEntryDataSource } from '../datasources/DataSources';
import { resolveFabAddStyle } from '../services/FabAddStylePolicy';
import { ResourceFabPicker } from '../components/resourceadd/ResourceFabPicker';
import { ModernKeyVaultAddFlow } from '../components/resourceadd/modern/ModernKeyVaultAddFlow';
import {
  beginKeyVaultExternalPicker,
  endKeyVaultExternalPicker,
  keyVaultPickerExplainsBackground,
  keyVaultPickerStaleOnReturn
} from '../services/KeyVaultPickerGuard';
import { appUiAccentInk, appUiButtonFill, appUiOnAccentText } from '../common/AppUiColorPolicy';
import { MAX_TOTP_IMPORT_ENTRIES, TotpImportResult, TotpImportService } from '../services/TotpImportService';
import { KeyboardStableBox } from '../components/ui/KeyboardStableBox';
import {
  keyVaultBatchDeleteMessage,
  normalizeTotpSecret,
  totpImportSummary,
  totpSecretProblem
} from '../services/KeyVaultFormPolicy';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tp } from '../services/i18n/I18nService';


/** One object argument, so the empty state refreshes when the tab changes (plain values do not). */
interface KvEmptyStateArgs {
  symbol: Resource;
  title: string;
  hint: string;
}

interface KvFormFieldArgs {
  label: string;
  hint: string;
  value: string;
  onChange: (v: string) => void;
}
@Component
export struct KeyVaultPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  /** The AI entry, the same on every tab: shown while the account may use the assistant; a tap asks the host page
   * (which owns the AI island) to open it. */
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @Link @Watch('onInnerTabChange') keyVaultInnerTab: number;
  @Prop @Watch('onAddTrigger') addTrigger: number = 0;
  @Prop hideTabBar: boolean = false;
  @StorageProp('totpLocked') @Watch('onTotpLockChange') totpPageLocked: boolean = false;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('hostAddMode') fabAddStyle: string = 'modern';
  @State showAddTab: number = 0;
  /** Bumped when the 2FA tab is refused (verification failed): the tab pill slides back to SSH 密钥. */
  @State innerTabRevision: number = 0;
  /** One unlock for this page, shared with 设置 (turning the protection on or off resets it). */
  @StorageLink('totpUnlocked') @Watch('onTotpLockChange') totpUnlocked: boolean = false;
  /** The 2FA page locks again as soon as the app goes to the background. */
  @StorageProp('remoteDesktopBgFlag') @Watch('onAppBackground') appInBackground: boolean = false;
  /** A save or a confirmed close is closing the sheet (onWillDismiss lets it through). */
  private keyVaultSheetClosing: boolean = false;
  /** The modern add flow and the passphrase sheet hold unsaved input (they report it). */
  private modernFlowDirty: boolean = false;
  private passphraseSheetDirty: boolean = false;
  /** Counts sheet dismissals: a 放弃 question answered after its sheet went away does nothing. */
  private keyVaultSheetDismissCount: number = 0;
  @State selectionMode: boolean = false;
  // 统一 Sheet: 单 bindSheet + mode 切换内容 (KeyVaultPage 非 @Entry, 限 1 个 bindSheet)
  @State showSheet: boolean = false;
  @State sheetMode: number = 0; // 0=classic form, 1/5=legacy choice, 2-4=manage, 6=isolated modern add flow, 7=TOTP name
  @State modernResourceKind: string = 'ssh_key';
  @State sheetKey: SshKey = new SshKey();
  @State selectedIds: Set<string> = new Set();
  @State editingSshKey: SshKey = new SshKey();
  @State editingTotpEntry: TotpEntry = new TotpEntry();
  @State editingTotpName: string = '';
  @State sshKeys: SshKey[] = [];
  @State totpEntries: TotpEntry[] = [];
  @State keyViewRevision: number = 0;
  @State totpViewRevision: number = 0;
  private sshKeyDataSource: SshKeyDataSource = new SshKeyDataSource();
  private totpEntryDataSource: TotpEntryDataSource = new TotpEntryDataSource();
  @State showQrScan: boolean = false;
  // SSH 表单
  @State formLabel: string = '';
  @State formKeyType: number = SshKeyType.ED25519;
  @State formComment: string = '';
  @State formPasteKey: string = '';
  @State formFileName: string = '';
  @State formMode: number = 0; // 0=paste, 1=generate
  // TOTP 表单
  @State formIssuer: string = '';
  @State formAccount: string = '';
  @State formSecret: string = '';
  @State formOtpAuthUri: string = '';
  /** Kept from a parsed otpauth URI (SHA256/SHA512 accounts would get wrong codes as SHA1). */
  @State formAlgorithm: number = TotpAlgorithm.SHA1;
  @State formError: string = '';
  @State savingKey: boolean = false;
  @State passphraseRemoveMode: boolean = false;
  @State pageViewportHeight: number = 0;
  @State formDigits: number = 6;
  @State formPeriod: number = 30;
  private kvs: KeyVaultService = KeyVaultService.getInstance();
  private loader: ExtensionLoader = ExtensionLoader.getInstance();
  private sshKeyImporter: SshKeyImportService = new SshKeyImportService();
  private totpImporter: TotpImportService = new TotpImportService();
  private dataUnsubscribe: (() => void) | null = null;
  private pageActive: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }

  private topSafeHeightVp(): number {
    return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH;
  }

  private titleBarHeight(): number {
    return this.topSafeHeightVp() + (this.hideTabBar ? 64 : 96);
  }

  private titleOffsetY(): number {
    return 8;
  }

  aboutToAppear(): void {
    this.pageActive = true;
    this.registerDataRefreshListener();
    this.load();
    this.kvs.whenReady().then((): void => {
      if (this.pageActive) { this.load(); }
    });
  }

  onPageShow(): void { this.load(); }

  private onInnerTabChange(): void {
    // A selection belongs to one list: switching between SSH 密钥 and 2FA ends it.
    if (this.selectionMode) {
      this.selectionMode = false;
      this.selectedIds = new Set<string>();
    }
  }

  private onAppBackground(): void {
    if (this.appInBackground) {
      // A scan or a file picker sends the app to the background too: those keep the page unlocked (for a while).
      if (!keyVaultPickerExplainsBackground()) { this.totpUnlocked = false; }
    } else if (keyVaultPickerStaleOnReturn()) {
      // Back with a picker that has been gone longer than the grace period: lock now, it may never return.
      this.totpUnlocked = false;
    }
  }

  /** Closes the sheet after a save or a confirmed question (onWillDismiss lets it through). */
  private closeKeyVaultSheet(): void {
    if (!this.showSheet) { return; }
    this.keyVaultSheetClosing = true;
    this.showSheet = false;
  }

  /** What closing the sheet now would throw away ('' when nothing). */
  private keyVaultSheetUnsavedLabel(): string {
    if (!this.showSheet || this.keyVaultSheetClosing) { return ''; }
    if (this.sheetMode === 0) {
      const ssh: boolean = this.formLabel.trim() !== '' || this.formComment.trim() !== '' ||
        this.formPasteKey.trim() !== '' || this.formFileName !== '';
      const totp: boolean = this.formIssuer.trim() !== '' || this.formAccount.trim() !== '' ||
        this.formSecret.trim() !== '' || this.formOtpAuthUri.trim() !== '';
      if (ssh) { return t('keyvault_crypto.totpcodecard.0d1965', undefined, '密钥', this.i18nRevision); }
      if (totp) { return t('keyvault_crypto.keyvaultpage.62cc88', undefined, '2FA 账户', this.i18nRevision); }
      return '';
    }
    if (this.sheetMode === 6 && this.modernFlowDirty) { return t('keyvault_crypto.keyvaultpage.163aec', undefined, '内容', this.i18nRevision); }
    if (this.sheetMode === 4 && this.passphraseSheetDirty) { return t('keyvault_crypto.keyvaultpage.3c219c', undefined, '密码', this.i18nRevision); }
    if (this.sheetMode === 7 && this.editingTotpName.trim() !== this.editingTotpEntry.displayName.trim()) { return t('keyvault_crypto.keyvaultpage.1be7ae', undefined, '名称', this.i18nRevision); }
    return '';
  }

  /** Asks before throwing away unsaved input; `proceed` runs when nothing is lost or the user agrees. */
  private confirmDiscardKeyVaultSheet(proceed: () => void): void {
    const label: string = this.keyVaultSheetUnsavedLabel();
    if (label === '') { proceed(); return; }
    const dismissCount: number = this.keyVaultSheetDismissCount;
    appConfirm({
      title: t('keyvault_crypto.keyvaultpage.0b9052', undefined, '放弃未保存的', this.i18nRevision) + label + t('common.punct.question', undefined, '？'),
      message: t('keyvault_crypto.keyvaultpage.09f458', undefined, '填写的内容还没有保存，放弃后不会保留。', this.i18nRevision),
      cancelLabel: t('keyvault_crypto.keyvaultpage.3a481b', undefined, '继续编辑', this.i18nRevision), confirmLabel: t('keyvault_crypto.keyvaultpage.b8a81b', undefined, '放弃', this.i18nRevision), destructive: true
    }).then((discard: boolean): void => {
      if (!discard) { return; }
      // The sheet closed some other way meanwhile: nothing left to close.
      if (this.keyVaultSheetDismissCount !== dismissCount || !this.showSheet) { return; }
      this.modernFlowDirty = false;
      this.passphraseSheetDirty = false;
      proceed();
    });
  }

  /** ✕ / 取消: the same question as a swipe-down. */
  private closeKeyVaultSheetByUser(): void {
    this.confirmDiscardKeyVaultSheet((): void => { this.closeKeyVaultSheet(); });
  }

  /** The 2FA page locked again (background, or protection turned on): a selection made while unlocked ends. */
  private onTotpLockChange(): void {
    if (this.totpListLocked() && this.keyVaultInnerTab === 1 && this.selectionMode) {
      this.selectionMode = false;
      this.selectedIds = new Set<string>();
    }
  }

  private totpListLocked(): boolean {
    return this.totpPageLocked && !this.totpUnlocked;
  }

  aboutToDisappear(): void {
    this.pageActive = false;
    if (this.dataUnsubscribe) {
      this.dataUnsubscribe();
      this.dataUnsubscribe = null;
    }
  }

  private registerDataRefreshListener(): void {
    if (!this.dataUnsubscribe) {
      this.dataUnsubscribe = this.kvs.onDataChange((): void => {
        this.load();
      });
    }
  }

  onAddTrigger(): void {
    if (this.addTrigger > 0) { this.openAddFlow(); }
  }

  /** The 「+」: the add flow for the tab on show (「+」 is the one way to add, the empty list has no button of its own). */
  private openAddFlow(): void {
    const modern: boolean = resolveFabAddStyle(this.fabAddStyle, this.isDesktopDevice) === 'modern';
    if (this.keyVaultInnerTab === 1) {
      this.resetTotpForm();
      this.showAddTab = 1;
      this.modernResourceKind = 'totp';
      this.sheetMode = modern ? 6 : 0;
      this.keyVaultSheetClosing = false;
      this.showSheet = true;
    } else {
      this.resetSshForm();
      this.showAddTab = 0;
      this.modernResourceKind = 'ssh_key';
      this.sheetMode = modern ? 6 : 0;
      this.keyVaultSheetClosing = false;
      this.showSheet = true;
    }
  }

  // ==================== SSH 锁操作 (单对象绑定) ====================
  private async toggleSshLock(key: SshKey): Promise<void> {
    // Locking protects the key, so it needs no verification; unlocking does.
    if (key.locked) {
      const r: LockGateResult = await showLockGate(key.label, 'biometric');
      if (!r.ok) {
        const msg: string = lockGateErrorMessage(r);
        if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
        return;
      }
    }
    key.locked = !key.locked;
    key.lockType = key.locked ? 2 : 0;
    if (!this.kvs.updateSshKey(key)) {
      key.locked = !key.locked;
      key.lockType = key.locked ? 2 : 0;
      this.load();
      appToast(t('keyvault_crypto.keyvaultpage.86cbd0', undefined, '没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.load();
    appToast(key.locked ? t('keyvault_crypto.totpcodecard.3cc7a5', undefined, '已锁定', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.59c3ed', undefined, '已解锁', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private async handleSshEdit(key: SshKey): Promise<void> {
    if (key.locked) {
      const r = await showLockGate(key.label, 'biometric');
      if (!r.ok) {
        const msg: string = lockGateErrorMessage(r);
        if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
        return;
      }
    }
    // 打开管理 Sheet (统一Sheet模式)
    this.sheetKey = key;
    this.sheetMode = 2;
    this.keyVaultSheetClosing = false;
    this.showSheet = true;
  }

  private handleTotpEdit(entry: TotpEntry): void {
    if (this.totpPageLocked && !this.totpUnlocked) {
      appToast(t('keyvault_crypto.keyvaultpage.d52ee3', undefined, '请先验证身份', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    // Edit a snapshot so a cancelled Sheet never mutates the live card.
    this.editingTotpEntry = TotpEntry.fromJSON(entry.toJSON());
    this.editingTotpName = entry.displayName;
    this.sheetMode = 7;
    this.keyVaultSheetClosing = false;
    this.showSheet = true;
  }

  private saveTotpName(): void {
    const updated: TotpEntry = TotpEntry.fromJSON(this.editingTotpEntry.toJSON());
    updated.displayName = this.editingTotpName.trim();
    if (!this.kvs.updateTotpEntry(updated)) {
      appToast(t('keyvault_crypto.keyvaultpage.a12156', undefined, '2FA 名称保存失败', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.closeKeyVaultSheet();
    this.editingTotpEntry = new TotpEntry();
    this.editingTotpName = '';
    this.load();
    appToast(t('keyvault_crypto.keyvaultpage.447d34', undefined, '2FA 名称已保存', this.i18nRevision), AppToastKind.SUCCESS);
  }

  // SshKeyManagerSheet 回调: 保存更新；false 时面板提示没有保存
  private onKeyManagerChange(updated: SshKey): boolean {
    if (!this.kvs.updateSshKey(updated)) { return false; }
    this.load();
    // 同步当前 Sheet 显示的密钥，让公钥/指纹/类型立即刷新
    this.sheetKey = updated;
    return true;
  }

  // SshKeyManagerSheet 回调: 删除
  private onKeyManagerDelete(keyId: string): void {
    if (this.keyInUseByRustDeskTunnel(keyId)) { return; }
    this.closeKeyVaultSheet();
    this.reportDeleted(this.kvs.removeSshKey(keyId), t('keyvault_crypto.keyvaultpage.d7879f', undefined, '已删除密钥', this.i18nRevision));
  }

  /** SSH-over-RustDesk hosts use stored keys too; say so instead of deleting a key one of them logs in with. */
  private keyInUseByRustDeskTunnel(keyId: string): boolean {
    const users: number = rustDeskTunnelKeyUsers(keyId);
    if (users === 0) { return false; }
    appToast(rustDeskTunnelKeyInUseMessage(users), AppToastKind.ERROR);
    return true;
  }

  private reportDeleted(ok: boolean, message: string): void {
    if (ok) { this.load(); }
    appToast(ok ? message : t('keyvault_crypto.keyvaultpage.8435ea', undefined, '没有删除，请重试', this.i18nRevision), ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
  }

  // SshKeyManagerSheet 回调: 安装到主机
  private onKeyManagerInstall(key: SshKey): void {
    this.sheetKey = key;
    this.sheetMode = 3;
    this.keyVaultSheetClosing = false;
    this.showSheet = true;
  }

  private onKeyManagerPassphrase(key: SshKey, remove: boolean): void {
    this.sheetKey = key;
    this.passphraseRemoveMode = remove;
    this.sheetMode = 4;
    this.keyVaultSheetClosing = false;
    this.showSheet = true;
  }

  private async deleteSshKeyItem(key: SshKey): Promise<void> {
    if (this.keyInUseByRustDeskTunnel(key.id)) { return; }
    if (key.locked) {
      const r = await showLockGate(key.label, 'biometric');
      if (!r.ok) { const msg = lockGateErrorMessage(r); if (msg !== '') { appToast(msg, AppToastKind.ERROR); } return; }
    }
    appConfirm({
      title: t('keyvault_crypto.keyvaultpage.3c06ab', undefined, '确认删除', this.i18nRevision), message: t('keyvault_crypto.keyvaultpage.52ca41', undefined, '确定要删除密钥「', this.i18nRevision) + key.label + t('keyvault_crypto.keyvaultpage.e0ce49', undefined, '」吗？此操作不可恢复。', this.i18nRevision),
      confirmLabel: t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (confirmed) { this.reportDeleted(this.kvs.removeSshKey(key.id), t('keyvault_crypto.keyvaultpage.d7879f', undefined, '已删除密钥', this.i18nRevision)); }
    });
  }

  // ==================== 滑动操作 Builder ====================

  // SSH 右滑: 编辑 + 上锁 — 48vp rounded squares like the host cards, each with a screen-reader label
  @Builder editLockRow(key: SshKey) {
    Row({ space: AppSpace.xs }) {
      Button() {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(AppSize.iconSm + 2)
          .fontColor([appUiOnAccentText(this.pal().editColor)])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(this.pal().editColor)
      .accessibilityText(t('keyvault_crypto.keyvaultpage.a7f814', undefined, '编辑', this.i18nRevision))
      .onClick(() => { this.handleSshEdit(key); })

      Button() {
        SymbolGlyph(key.locked ? $r('sys.symbol.lock_open') : $r('sys.symbol.ohos_lock'))
          .fontSize(AppSize.iconSm + 2)
          .fontColor([key.locked ? appUiOnAccentText(this.pal().success) : appUiOnAccentText(this.accentColor)])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(key.locked ? this.pal().success : appUiButtonFill(this.accentColor))
      .accessibilityText(key.locked ? t('keyvault_crypto.cryptolockedbanner.eb7cf7', undefined, '解锁', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.c640b9', undefined, '上锁', this.i18nRevision))
      .onClick(() => { this.toggleSshLock(key); })
    }
    .height('100%').alignItems(VerticalAlign.Center)
  }

  // TOTP 右滑: 仅编辑 — 页面级锁, 无单对象锁
  @Builder totpEditLockRow(entry: TotpEntry) {
    Row() {
      Button() {
        SymbolGlyph($r('sys.symbol.square_and_pencil'))
          .fontSize(AppSize.iconSm + 2)
          .fontColor([appUiOnAccentText(this.pal().editColor)])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(this.pal().editColor)
      .accessibilityText(t('keyvault_crypto.totpcodecard.1cd80f', undefined, '重命名', this.i18nRevision))
      .onClick(() => {
        this.handleTotpEdit(entry);
      })
    }
    .height('100%').alignItems(VerticalAlign.Center)
  }

  // 左滑: 删除按钮 — the host cards' 60×60 square; one symbol effect (bounce), none under reduce motion
  @Builder swipeDeleteButton(onDelete: () => void) {
    Column() {
      SymbolGlyph($r('sys.symbol.ohos_trash'))
        .fontSize(AppSize.iconLg)
        .fontColor([appUiOnAccentText(this.pal().danger)])
        .symbolEffect(new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP), AppMotion.loopAllowed())
        .accessibilityLevel('no')
      Text(t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision))
        .fontSize(AppType.caption.size)
        .fontColor(appUiOnAccentText(this.pal().danger))
        .margin({ top: AppSpace.xxs })
        .maxFontScale(AppType.denseMaxFontScale)
    }
    .width(60).height(60)
    .justifyContent(FlexAlign.Center)
    .borderRadius(AppRadius.xl)
    .backgroundColor(this.pal().danger)
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision))
    .onClick(() => { onDelete(); })
  }

  @Builder deleteBtnSsh(key: SshKey) {
    this.swipeDeleteButton((): void => { void this.deleteSshKeyItem(key); })
  }

  @Builder deleteBtnTotp(entry: TotpEntry) {
    this.swipeDeleteButton((): void => { void this.deleteTotpItem(entry); })
  }

  private async deleteTotpItem(entry: TotpEntry): Promise<void> {
      if (this.totpPageLocked && !this.totpUnlocked) {
        appToast(t('keyvault_crypto.keyvaultpage.d52ee3', undefined, '请先验证身份', this.i18nRevision), AppToastKind.INFO);
        return;
      }
      if (entry.locked) {
        const gate: LockGateResult = await showLockGate(entry.displayLabel() || '2FA', 'biometric');
        if (!gate.ok) {
          const msg: string = lockGateErrorMessage(gate);
          if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
          return;
        }
      }
      const label: string = entry.displayLabel() || '2FA';
      appConfirm({
        title: t('keyvault_crypto.keyvaultpage.3c06ab', undefined, '确认删除', this.i18nRevision),
        message: t('keyvault_crypto.keyvaultpage.b5496b', undefined, '确定要删除「', this.i18nRevision) + label + t('keyvault_crypto.keyvaultpage.e0ce49', undefined, '」吗？此操作不可恢复。', this.i18nRevision),
        confirmLabel: t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision), destructive: true
      }).then((confirmed: boolean): void => {
        if (confirmed) { this.reportDeleted(this.kvs.removeTotpEntry(entry.id), t('keyvault_crypto.keyvaultpage.24f89c', undefined, '已删除 2FA 账户', this.i18nRevision)); }
      });
  }

  /** An entry locked on its own (it can arrive locked through sync): the card verified, this unlocks it. */
  private unlockTotpEntry(entry: TotpEntry): void {
    const updated: TotpEntry = TotpEntry.fromJSON(entry.toJSON());
    updated.locked = false;
    if (!this.kvs.updateTotpEntry(updated)) {
      appToast(t('keyvault_crypto.keyvaultpage.f62153', undefined, '没有解锁，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.load();
    appToast(t('keyvault_crypto.keyvaultpage.59c3ed', undefined, '已解锁', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private beginSelection(id: string): void {
    this.selectionMode = true;
    this.selectedIds = new Set<string>([id]);
  }

  private load(): void {
    this.sshKeys = this.kvs.getAllSshKeys();
    this.totpEntries = this.kvs.getAllTotpEntries();
    this.sshKeyDataSource.replaceAll(this.sshKeys);
    this.totpEntryDataSource.replaceAll(this.totpEntries);
    this.keyViewRevision += 1;
    this.totpViewRevision += 1;
  }

  // ==================== 批量选择 ====================
  private toggleSelect(id: string, checked: boolean): void {
    const next: Set<string> = new Set(this.selectedIds);
    if (checked) { next.add(id); } else { next.delete(id); }
    this.selectedIds = next;
  }

  /** The ids of the tab on show, read when needed: a sync can change the list while multi-select is open. */
  private selectableIds(): string[] {
    return this.keyVaultInnerTab === 0 ? this.sshKeys.map((k: SshKey) => k.id) :
      this.totpEntries.map((e: TotpEntry) => e.id);
  }

  private allSelected(): boolean {
    const ids: string[] = this.selectableIds();
    return ids.length > 0 && ids.every((id: string) => this.selectedIds.has(id));
  }

  /** The multi-select bar: the host list's capsule bar, with 44vp touch areas. */
  @Builder selectionToolbar() {
    Row({ space: AppSpace.md }) {
      AppButton({
        label: this.allSelected() ? t('keyvault_crypto.keyvaultpage.78fe5b', undefined, '取消全选', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.3e44b2', undefined, '全选', this.i18nRevision), kind: AppButtonKind.TONAL,
        buttonSize: AppButtonSize.SM,
        symbol: this.allSelected() ? $r('sys.symbol.checkmark_square_fill') :
          $r('sys.symbol.checkmark_square'),
        onTap: (): void => {
          if (this.allSelected()) { this.selectedIds = new Set(); }
          else { this.selectedIds = new Set(this.selectableIds()); }
        }
      })
      Text(t('keyvault_crypto.keyvaultpage.17f328', undefined, '已选 ', this.i18nRevision) + this.selectedIds.size)
        .fontSize(AppType.body.size).fontColor(this.pal().text2).fontFamily(this.font()).layoutWeight(1)
        .textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
      if (this.selectedIds.size > 0) {
        AppButton({
          label: t('keyvault_crypto.keyvaultpage.75ccbb', undefined, '删除(', this.i18nRevision) + this.selectedIds.size + ')', kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM,
          symbol: $r('sys.symbol.trash'),
          onTap: (): void => { this.doBatchDelete(); }
        })
          .transition(AppMotion.fadeScaleTransition())
      }
      AppIconButton({
        symbol: $r('sys.symbol.xmark'), label: t('keyvault_crypto.keyvaultpage.43a121', undefined, '取消多选', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.controlSm, iconSize: AppSize.iconSm,
        onTap: (): void => {
          animateTo(AppMotion.ease(AppMotion.quick), () => {
            this.selectionMode = false; this.selectedIds = new Set();
          });
        }
      })
    }
    .width('100%').padding(AppSpace.sm)
    .borderRadius(AppRadius.full).backgroundColor(this.pal().card).backgroundBlurStyle(BlurStyle.Regular)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
    .shadow(appElevation(AppElevationLevel.LOW, this.theme !== 'light'))
    .transition(AppMotion.reduced() ? TransitionEffect.OPACITY.animation({ duration: 0 }) :
      TransitionEffect.translate({ y: -AppSpace.xl }).combine(TransitionEffect.OPACITY)
        .animation(AppMotion.ease(AppMotion.quick)))
  }

  /** Selected entries that are locked on their own, read now (a sync can lock one while the dialog is open). */
  private lockedSelectionCount(ids: string[], ssh: boolean): number {
    return ssh ? this.kvs.getAllSshKeys().filter((key: SshKey): boolean => ids.indexOf(key.id) >= 0 && key.locked).length :
      this.kvs.getAllTotpEntries().filter((entry: TotpEntry): boolean => ids.indexOf(entry.id) >= 0 && entry.locked).length;
  }

  private doBatchDelete(): void {
    const ids: string[] = Array.from(this.selectedIds);
    if (ids.length === 0) { return; }
    const ssh: boolean = this.keyVaultInnerTab === 0;
    if (!ssh && this.totpListLocked()) {
      appToast(t('keyvault_crypto.keyvaultpage.d52ee3', undefined, '请先验证身份', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    appConfirm({
      title: t('keyvault_crypto.keyvaultpage.362aed', undefined, '批量删除', this.i18nRevision),
      message: keyVaultBatchDeleteMessage(ids.length, this.lockedSelectionCount(ids, ssh), ssh),
      confirmLabel: t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then(async (confirmed: boolean): Promise<void> => {
      if (!confirmed) { return; }
      // Locked keys and entries are protected as they are when deleted one by one: one verification covers them.
      const lockedNow: number = this.lockedSelectionCount(ids, ssh);
      if (!ssh && this.totpListLocked()) {
        appToast(t('keyvault_crypto.keyvaultpage.d52ee3', undefined, '请先验证身份', this.i18nRevision), AppToastKind.INFO);
        return;
      }
      if (lockedNow > 0) {
        const gate: LockGateResult = await showLockGate(t('keyvault_crypto.keyvaultpage.b0228f', undefined, '删除 ', this.i18nRevision) + lockedNow.toString() + (ssh ? t('keyvault_crypto.keyvaultpage.d3b4d3', undefined, ' 把已锁定的密钥', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.917ffb', undefined, ' 个已锁定的 2FA 账户', this.i18nRevision)), 'biometric');
        if (!gate.ok) {
          const msg: string = lockGateErrorMessage(gate);
          if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
          return;
        }
      }
      // Keys an SSH-over-RustDesk host logs in with stay (the service refuses them too); say how many.
      const keptByTunnel: number = ssh ? ids.length - rustDeskTunnelDeletableKeyIds(ids).length : 0;
      const before: number = ssh ? this.kvs.getAllSshKeys().length : this.kvs.getAllTotpEntries().length;
      if (ssh) { this.kvs.removeSshKeys(ids); } else { this.kvs.removeTotpEntries(ids); }
      const after: number = ssh ? this.kvs.getAllSshKeys().length : this.kvs.getAllTotpEntries().length;
      const removed: number = Math.max(0, before - after);
      this.selectionMode = false;
      this.selectedIds = new Set<string>();
      this.load();
      appToast((removed === ids.length ? t('keyvault_crypto.keyvaultpage.782de2', undefined, '已删除 ', this.i18nRevision) + removed.toString() + t('keyvault_crypto.keyvaultpage.12de8e', undefined, ' 项', this.i18nRevision) :
          t('keyvault_crypto.keyvaultpage.782de2', undefined, '已删除 ', this.i18nRevision) + removed.toString() + t('keyvault_crypto.keyvaultpage.33897e', undefined, ' 项，', this.i18nRevision) + (ids.length - removed).toString() + t('keyvault_crypto.keyvaultpage.9e0118', undefined, ' 项没有删除', this.i18nRevision)) +
          (keptByTunnel > 0 ? t('common.punct.stop_sep', undefined, '。', this.i18nRevision) + rustDeskTunnelKeysInUseMessage(keptByTunnel) : ''),
        removed === ids.length ? AppToastKind.SUCCESS : AppToastKind.ERROR,
        keptByTunnel > 0 ? 3200 : 0);
    });
  }

  // ==================== SSH 表单 ====================
  private resetSshForm(): void {
    this.formError = '';
    this.editingSshKey = new SshKey();
    this.formLabel = ''; this.formKeyType = SshKeyType.ED25519;
    this.formComment = ''; this.formPasteKey = ''; this.formFileName = ''; this.formMode = 0;
  }

  private async importSshKeyFile(): Promise<void> {
    const result: SshKeyImportResult | null = await this.sshKeyImporter.pickAndInspect();
    if (result === null) { return; }
    if (!result.ok || result.key === null) {
      appToast(result.error || t('keyvault_crypto.modernkeyvaultaddflow.b47b15', undefined, '私钥文件不可用', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const imported: SshKey = result.key;
    this.formPasteKey = imported.privateKey;
    this.formFileName = result.fileName;
    this.formKeyType = imported.keyType;
    if (this.formLabel.trim() === '') { this.formLabel = imported.label; }
    this.formMode = 0;
    appToast(t('keyvault_crypto.keyvaultpage.3a0432', undefined, '私钥已读取，请保存到密钥保险库', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private async doAddSshKey(): Promise<void> {
    if (this.savingKey) { return; }
    this.savingKey = true;
    try {
      await this.saveSshKeyForm();
    } finally {
      this.savingKey = false;
    }
  }

  private async saveSshKeyForm(): Promise<void> {
    if (this.formLabel.trim() === '') {
      appToast(t('keyvault_crypto.modernkeyvaultaddflow.353441', undefined, '请输入密钥名称', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const isEdit: boolean = this.editingSshKey.id !== '';
    const pasteKey: string = this.formPasteKey.trim();
    if (!isEdit && this.formMode === 0 && pasteKey === '') {
      appToast(t('keyvault_crypto.keyvaultpage.70d90b', undefined, '请粘贴私钥内容', this.i18nRevision), AppToastKind.ERROR);
      return;
    }

    const account: AccountSessionCoordinator = AccountSessionCoordinator.getInstance();
    const originalScope = account.currentScope();
    const mode: number = this.formMode;
    const label: string = this.formLabel.trim();
    const comment: string = this.formComment.trim();
    const keyType: SshKeyType = this.formKeyType as SshKeyType;
    const editedId: string = this.editingSshKey.id;
    const dismissCount: number = this.keyVaultSheetDismissCount;
    const sheetWasOpen: boolean = this.showSheet;
    const isCurrent = (): boolean => {
      const scope = account.currentScope();
      return this.pageActive && dismissCount === this.keyVaultSheetDismissCount &&
        (!sheetWasOpen || this.showSheet) && scope.ownerScopeId === originalScope.ownerScopeId &&
        scope.generation === originalScope.generation && this.formMode === mode && this.formLabel.trim() === label &&
        this.formComment.trim() === comment && this.formKeyType === keyType && this.editingSshKey.id === editedId &&
        this.formPasteKey.trim() === pasteKey;
    };
    const key: SshKey = new SshKey();
    if (isEdit) {
      // 编辑模式: 继承原有不可变字段
      key.id = this.editingSshKey.id;
      key.privateKey = this.editingSshKey.privateKey;
      key.publicKey = this.editingSshKey.publicKey;
      key.fingerprint = this.editingSshKey.fingerprint;
      key.createdAt = this.editingSshKey.createdAt;
      key.syncVersion = this.editingSshKey.syncVersion;
      key.locked = this.editingSshKey.locked;
      key.lockType = this.editingSshKey.lockType;
      key.userId = this.editingSshKey.userId;
      key.formatVersion = this.editingSshKey.formatVersion;
      key.privateKeyEncrypted = this.editingSshKey.privateKeyEncrypted;
    } else {
      key.id = SshKey.generateId();
    }
    key.label = this.formLabel.trim();
    key.keyType = this.formKeyType as SshKeyType;
    key.comment = this.formComment.trim();

    if (this.formMode === 0 && pasteKey !== '' && pasteKey !== '(HUKS encrypted)') {
      // 粘贴模式 — 使用 native inspectSshPrivateKey 提取真实公钥/fingerprint
      const info: SshPrivateKeyInfo =
        await this.loader.inspectSshPrivateKeyAsync(pasteKey, '');
      if (!isCurrent()) { return; }
      if (!info['ok']) {
        if (info['encrypted']) {
          key.privateKey = pasteKey;
          key.publicKey = '';
          key.fingerprint = '';
          key.privateKeyEncrypted = true;
          key.formatVersion = 1;
          // Encrypted PEM: the type is read from its header. An encrypted PKCS#8 key hides it until the passphrase
          // is entered in 密钥管理 (that save inspects it again); the cards show 类型待识别 until then.
          if (key.privateKey.indexOf('BEGIN RSA PRIVATE KEY') >= 0) { key.keyType = SshKeyType.RSA; }
          else if (key.privateKey.indexOf('BEGIN EC PRIVATE KEY') >= 0) { key.keyType = SshKeyType.ECDSA; }
        } else {
          appToast(t('keyvault_crypto.keyvaultpage.4536a6', undefined, '私钥无法识别：', this.i18nRevision) + (info['error'] || t('keyvault_crypto.keyvaultpage.a0d8a0', undefined, '请确认粘贴的是完整的 OpenSSH 私钥', this.i18nRevision)), AppToastKind.ERROR);
          return;
        }
      } else {
        key.privateKey = pasteKey;
        key.publicKey = info['publicKeyOpenSsh'];
        key.fingerprint = info['fingerprintSha256'];
        key.privateKeyEncrypted = info['encrypted'];
        key.formatVersion = 1;
        // The detected type, not the chip's default.
        key.keyType = info['keyType'] !== '' ? sshKeyTypeFromNative(info['keyType']) : key.keyType;
      }
    } else if (!isEdit) {
      const keyTypeStr: string = key.keyType === SshKeyType.RSA ? 'rsa' : 'ed25519';
      const bits: number = key.keyType === SshKeyType.RSA ? 4096 : 256;
      const result: GeneratedSshKeyPair =
        await this.loader.generateSshKeyPairAsync(keyTypeStr, bits, key.comment, '');
      if (!isCurrent()) { return; }
      if (!result['ok']) {
        appToast(t('keyvault_crypto.keyvaultpage.0a4a5d', undefined, '密钥没有生成：', this.i18nRevision) + (result['error'] || t('keyvault_crypto.keyvaultpage.f74140', undefined, '请重试', this.i18nRevision)), AppToastKind.ERROR);
        return;
      }
      key.privateKey = result['privateKeyPem'];
      key.publicKey = result['publicKeyOpenSsh'];
      key.fingerprint = result['fingerprintSha256'];
      key.privateKeyEncrypted = false;
      key.formatVersion = 1;
    }

    const ok: boolean = isEdit ? this.kvs.updateSshKey(key) : this.kvs.addSshKey(key);
    if (!ok) {
      appToast(t('keyvault_crypto.keyvaultpage.28d170', undefined, '密钥没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.closeKeyVaultSheet();
    this.editingSshKey = new SshKey();
    this.resetSshForm();
    this.load();
    appToast(isEdit ? t('keyvault_crypto.keyvaultpage.d5680c', undefined, '密钥已更新', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.8216e0', undefined, '密钥已保存', this.i18nRevision), AppToastKind.SUCCESS);
  }

  // ==================== TOTP 表单 ====================
  private resetTotpForm(): void {
    this.formIssuer = ''; this.formAccount = ''; this.formSecret = ''; this.formOtpAuthUri = '';
    this.formDigits = 6; this.formPeriod = 30; this.formAlgorithm = TotpAlgorithm.SHA1; this.formError = '';
  }

  private existingTotpSecrets(): string[] {
    return this.kvs.getAllTotpEntries().map((entry: TotpEntry): string => normalizeTotpSecret(entry.secret));
  }

  private doAddTotp(): void {
    if (this.formIssuer.trim() === '') {
      this.formError = t('keyvault_crypto.modernkeyvaultaddflow.327983', undefined, '请填写发行方，例如 GitHub', this.i18nRevision);
      return;
    }
    const secret: string = normalizeTotpSecret(this.formSecret);
    const problem: string = totpSecretProblem(secret, this.existingTotpSecrets());
    if (problem !== '') {
      this.formError = problem;
      return;
    }
    const entry: TotpEntry = new TotpEntry();
    entry.id = TotpEntry.generateId();
    entry.issuer = this.formIssuer.trim();
    entry.account = this.formAccount.trim();
    entry.secret = secret;
    entry.digits = this.formDigits;
    entry.period = this.formPeriod;
    // The algorithm a parsed otpauth URI asked for; SHA1 when typed in by hand.
    entry.algorithm = this.formAlgorithm as TotpAlgorithm;

    if (!this.kvs.addTotpEntry(entry)) {
      this.formError = t('keyvault_crypto.keyvaultpage.f50fc5', undefined, '2FA 没有保存，请重试', this.i18nRevision);
      return;
    }
    this.closeKeyVaultSheet();
    this.resetTotpForm();
    this.load();
    appToast(t('keyvault_crypto.keyvaultpage.468873', undefined, '2FA 已添加', this.i18nRevision), AppToastKind.SUCCESS);
  }

  // TOTP 导入：与全新添加流程同一个解析器（ATSF、TXT、JSON、CSV，按 UTF-8 读取）
  private async importTotpFile(): Promise<void> {
    beginKeyVaultExternalPicker();
    let result: TotpImportResult | null = null;
    try {
      result = await this.totpImporter.pickAndParse();
    } finally {
      endKeyVaultExternalPicker();
    }
    if (result === null) { return; }
    this.importTotpResult(result);
  }

  /** File imports and Google Authenticator migration codes add every new, valid account. */
  private importTotpResult(result: TotpImportResult): void {
    if (!result.ok) {
      appToast(result.error || t('keyvault_crypto.keyvaultpage.611e56', undefined, '文件无法导入', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    // P2-16: O(N) Set deduplication + bounded batch + single-transaction RDB insert.
    const knownSet: Set<string> = new Set<string>(this.existingTotpSecrets());
    const batch: TotpEntry[] = [];
    const totalCount: number = Math.min(result.entries.length, MAX_TOTP_IMPORT_ENTRIES);
    for (let i = 0; i < totalCount; i++) {
      const entry: TotpEntry = result.entries[i];
      const secret: string = normalizeTotpSecret(entry.secret);
      if (knownSet.has(secret) || totpSecretProblem(secret, []) !== '') { continue; }
      entry.secret = secret;
      knownSet.add(secret);
      batch.push(entry);
    }
    let imported: number = 0;
    if (batch.length > 0) {
      imported = this.kvs.addTotpEntries(batch).savedIds.length;
    }
    this.load();
    // A Google Authenticator export names its batch (迁移码 1/3) and any skipped HOTP accounts.
    const source: string = result.formatCode === 'google_authenticator'
      ? result.fileName + t('keyvault_crypto.keyvaultpage.source_sep', undefined, '：', this.i18nRevision)
      : '';
    appToast(source + totpImportSummary(imported, result.entries.length - imported),
      imported > 0 ? AppToastKind.SUCCESS : AppToastKind.ERROR);
    if (imported > 0) { this.closeKeyVaultSheet(); }
  }

  private onQrScanned(entry: TotpEntry): void {
    this.showQrScan = false;
    const secret: string = normalizeTotpSecret(entry.secret);
    const problem: string = totpSecretProblem(secret, this.existingTotpSecrets());
    if (problem !== '') {
      appToast(problem, AppToastKind.ERROR);
      return;
    }
    entry.secret = secret;
    if (!this.kvs.addTotpEntry(entry)) {
      appToast(t('keyvault_crypto.keyvaultpage.f50fc5', undefined, '2FA 没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    // The form the scan was started from is done too.
    this.closeKeyVaultSheet();
    this.resetTotpForm();
    this.load();
    appToast(t('keyvault_crypto.keyvaultpage.468873', undefined, '2FA 已添加', this.i18nRevision), AppToastKind.SUCCESS);
  }

  /** The 2FA page's own verification (the locked page's button). */
  private async verifyTotpPage(): Promise<void> {
    const r = await showLockGate(t('keyvault_crypto.keyvaultpage.8c6421', undefined, 'TOTP 隐私保护已开启，请验证系统身份', this.i18nRevision), 'biometric');
    if (r.ok) { this.totpUnlocked = true; }
    else {
      const msg: string = lockGateErrorMessage(r);
      if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
    }
  }

  /** A card entering the list: a short fade and rise, as on the host list (none under reduce motion). */
  private vaultListItemEnter(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation(AppMotion.ease(AppMotion.standard, AppMotion.easeEnter))
      .combine(TransitionEffect.translate({ y: AppSpace.lg }).animation(AppMotion.spring()));
  }

  /** A card leaving the list: a fade with a short slide to the start, the way a swipe-delete goes. */
  private vaultListItemExit(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation(AppMotion.ease(AppMotion.quick, AppMotion.easeExit))
      .combine(TransitionEffect.translate({ x: -AppSpace.huge }).combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }))
        .animation(AppMotion.spring(AppMotion.springSnappy())));
  }

  /** An empty list: what is missing and a hint that 「+」 adds it. */
  @Builder vaultEmptyState($$: KvEmptyStateArgs) {
    Column() {
      SymbolGlyph($$.symbol).fontSize(48).fontColor([this.pal().text3]).accessibilityLevel('no')
      Text($$.title)
        .fontSize(AppType.headline.size).lineHeight(AppType.headline.lineHeight).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text).fontFamily(this.font())
        .margin({ top: AppSpace.xl })
      Text($$.hint)
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight + 2).fontColor(this.pal().text3)
        .fontFamily(this.font()).textAlign(TextAlign.Center)
        .margin({ top: AppSpace.sm })
    }.width('100%').constraintSize({ minHeight: 400 }).justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .transition(AppMotion.fadeTransition())
  }

  build() {
    Stack() {
      // 内容列表 — bg直接附着在List上, 与主机页一致
      List({ space: AppSpace.md }) {
        // 顶栏占位: 跟随真实系统避让区, 与渐变玻璃层高度一致
        ListItem() { Column().height(this.titleBarHeight() + AppSpace.md) }

        // 选择工具栏 (never over a locked 2FA page)
        if (this.selectionMode && !(this.keyVaultInnerTab === 1 && this.totpListLocked())) {
          ListItem() {
            this.selectionToolbar()
          }
        }

        // SSH 密钥列表
        if (this.keyVaultInnerTab === 0) {
          if (this.sshKeys.length === 0) {
            ListItem() {
              this.vaultEmptyState({ symbol: $r('sys.symbol.key_fill'), title: t('keyvault_crypto.keyvaultpage.7c3da5', undefined, '还没有 SSH 密钥', this.i18nRevision),
                hint: t('keyvault_crypto.keyvaultpage.977b23', undefined, '添加 SSH 密钥后会显示在这里', this.i18nRevision) })
            }
          } else {
            LazyForEach(this.sshKeyDataSource, (key: SshKey) => {
              ListItem() {
                SshKeyCard({
                  sshKey: key,
                  showCheckbox: this.selectionMode,
                  checkboxSelected: this.selectedIds.has(key.id),
                  onCheckChange: (v: boolean) => { this.toggleSelect(key.id, v); },
                  onEdit: () => { this.handleSshEdit(key); },
                  onToggleLock: () => { this.toggleSshLock(key); },
                  onSelect: () => { this.beginSelection(key.id); },
                  onDelete: () => { this.deleteSshKeyItem(key); }
                })
              }
              .gesture(
                LongPressGesture().onAction(() => {
                  if (!this.selectionMode) {
                    animateTo(AppMotion.ease(AppMotion.standard), () => {
                      this.selectionMode = true; this.selectedIds = new Set(); this.selectedIds.add(key.id);
                    });
                  }
                })
              )
              .onClick(() => {
                if (this.selectionMode) { this.toggleSelect(key.id, !this.selectedIds.has(key.id)); }
              })
              .swipeAction((this.selectionMode || this.isDesktopDevice) ? {
                start: { builder: () => {} }, end: { builder: () => {} }, edgeEffect: SwipeEdgeEffect.Spring
              } : {
                start: { builder: () => { this.editLockRow(key); } },
                end: { builder: () => { this.deleteBtnSsh(key); } },
                edgeEffect: SwipeEdgeEffect.Spring
              })
              .transition(TransitionEffect.asymmetric(this.vaultListItemEnter(), this.vaultListItemExit()))
            }, (key: SshKey) => key.id + ':' + this.keyViewRevision.toString())
          }
        }

        // 2FA 验证器列表
        if (this.keyVaultInnerTab === 1) {
          if (this.totpPageLocked && !this.totpUnlocked) {
            ListItem() {
              Column() {
                SymbolGlyph($r('sys.symbol.ohos_lock'))
                  .fontSize(48).fontColor([this.pal().text3]).accessibilityLevel('no')
                Text(t('keyvault_crypto.keyvaultpage.08885e', undefined, '2FA 已锁定', this.i18nRevision))
                  .fontSize(AppType.headline.size).lineHeight(AppType.headline.lineHeight).fontWeight(AppWeight.bold)
                  .fontColor(this.pal().text).fontFamily(this.font()).margin({ top: AppSpace.xl, bottom: AppSpace.sm })
                Text(t('keyvault_crypto.keyvaultpage.117b17', undefined, '验证身份后查看', this.i18nRevision))
                  .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
                  .fontFamily(this.font()).textAlign(TextAlign.Center)
                  .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl }).margin({ bottom: AppSpace.xxl })
                AppButton({
                  label: t('keyvault_crypto.keyvaultpage.2dde10', undefined, '验证身份', this.i18nRevision), kind: AppButtonKind.PRIMARY, symbol: $r('sys.symbol.ohos_lock'),
                  onTap: (): void => { void this.verifyTotpPage(); }
                })
              }.width('100%').constraintSize({ minHeight: 400 }).justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .transition(AppMotion.fadeTransition())
            }
          } else if (this.totpEntries.length === 0) {
            ListItem() {
              this.vaultEmptyState({ symbol: $r('sys.symbol.checkmark_shield'), title: t('keyvault_crypto.keyvaultpage.f266ea', undefined, '还没有 2FA 验证器', this.i18nRevision),
                hint: t('keyvault_crypto.keyvaultpage.3e75e5', undefined, '添加 2FA 验证器后会显示在这里', this.i18nRevision) })
            }
          } else {
            LazyForEach(this.totpEntryDataSource, (entry: TotpEntry) => {
              ListItem() {
                TotpCodeCard({
                  entry: entry,
                  pageLocked: this.totpPageLocked && !this.totpUnlocked,
                  showCheckbox: this.selectionMode,
                  checkboxSelected: this.selectedIds.has(entry.id),
                  onCheckChange: (v: boolean) => { this.toggleSelect(entry.id, v); },
                  onUnlock: () => { this.unlockTotpEntry(entry); },
                  onRename: () => { this.handleTotpEdit(entry); },
                  onSelect: () => { this.beginSelection(entry.id); },
                  onDelete: () => { void this.deleteTotpItem(entry); }
                })
              }
              .gesture(
                LongPressGesture().onAction(() => {
                  if (!this.selectionMode) {
                    animateTo(AppMotion.ease(AppMotion.standard), () => {
                      this.selectionMode = true; this.selectedIds = new Set(); this.selectedIds.add(entry.id);
                    });
                  }
                })
              )
              .onClick(() => {
                if (this.selectionMode) { this.toggleSelect(entry.id, !this.selectedIds.has(entry.id)); }
              })
              .swipeAction((this.selectionMode || this.isDesktopDevice) ? {
                start: { builder: () => {} }, end: { builder: () => {} }, edgeEffect: SwipeEdgeEffect.Spring
              } : {
                start: { builder: () => { this.totpEditLockRow(entry); } },
                end: { builder: () => { this.deleteBtnTotp(entry); } },
                edgeEffect: SwipeEdgeEffect.Spring
              })
              .transition(TransitionEffect.asymmetric(this.vaultListItemEnter(), this.vaultListItemExit()))
            }, (entry: TotpEntry) => entry.id + ':' + this.totpViewRevision.toString())
          }
        }

        // 底部 FAB 占位
        ListItem() { Column().height(140) }
      }
      .width('100%').height('100%')
      .padding({ left: AppSpace.xl, right: AppSpace.xl, top: 0, bottom: 0 })
      .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .overlay(this.TitleBarOverlay(), { align: Alignment.Top })
    }
    .width('100%').height('100%')
    .onAreaChange((_old: Area, next: Area): void => {
      const height: number = next.height as number;
      if (Number.isFinite(height) && height > 0 && Math.abs(height - this.pageViewportHeight) >= 1) {
        this.pageViewportHeight = height;
      }
    })
    // KeyVaultPage 非 @Entry — 单 bindSheet + sheetMode 切换 (参考 HostListPage @Entry 的 settings Builder 内多子 Sheet 模式)
    .bindSheet($$this.showSheet, this.unifiedSheetKeyboardStable(), {
      height: SheetSize.FIT_CONTENT,
      preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
      dragBar: this.sheetMode !== 1 && this.sheetMode !== 5 && this.sheetMode !== 6,
      backgroundColor: this.pal().sheetBg, blurStyle: BlurStyle.NONE, showClose: false,
      onWillDismiss: (action: DismissSheetAction): void => {
        // closeKeyVaultSheet (a save, or a close already confirmed) also arrives here: it goes straight through.
        if (this.keyVaultSheetClosing || this.keyVaultSheetUnsavedLabel() === '') {
          this.keyVaultSheetClosing = true;
          action.dismiss();
          return;
        }
        this.confirmDiscardKeyVaultSheet((): void => { this.keyVaultSheetClosing = true; action.dismiss(); });
      },
      onWillSpringBackWhenDismiss: (action: SpringBackAction): void => {
        // Stay up while the question is asked; otherwise no bounce before the one exit animation.
        if (!this.keyVaultSheetClosing && this.keyVaultSheetUnsavedLabel() !== '') { action.springBack(); }
      },
      onDisappear: () => {
        this.keyVaultSheetClosing = false;
        this.keyVaultSheetDismissCount++;
        this.modernFlowDirty = false;
        this.passphraseSheetDirty = false;
        if (this.sheetMode === 0) { this.resetSshForm(); this.resetTotpForm(); }
        else { this.load(); }
      }
    })
  }

  // ==================== 统一 Sheet Builder ====================
  @Builder unifiedSheetKeyboardStable() {
    KeyboardStableBox() { this.unifiedSheet() }
  }

  @Builder unifiedSheet() {
    if (this.sheetMode === 0) {
      this.addFormWrapper()
    } else if (this.sheetMode === 1) {
      this.addChoiceWrapper()
    } else if (this.sheetMode === 2) {
      this.manageWrapper()
    } else if (this.sheetMode === 3) {
      this.installWrapper()
    } else if (this.sheetMode === 4) {
      this.passphraseWrapper()
    } else if (this.sheetMode === 5) {
      this.totpChoiceWrapper()
    } else if (this.sheetMode === 6) {
      ModernKeyVaultAddFlow({
        resourceKind: this.modernResourceKind,
        viewportHeight: this.pageViewportHeight,
        onClose: (): void => { this.closeKeyVaultSheetByUser(); },
        onDirtyChange: (dirty: boolean): void => { this.modernFlowDirty = dirty; },
        // Saved: the flow closes right after, with nothing left to lose.
        onSaved: (_resourceId: string): void => { this.modernFlowDirty = false; this.load(); }
      })
    } else if (this.sheetMode === 7) {
      this.totpNameEditWrapper()
    }
  }

  @Builder addFormWrapper() {
    Column() {
      Text(this.showAddTab === 0
        ? (this.editingSshKey.id !== '' ? t('keyvault_crypto.keyvaultpage.90b27a', undefined, '编辑 SSH 密钥', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.24712f', undefined, '添加 SSH 密钥', this.i18nRevision))
        : t('keyvault_crypto.keyvaultpage.a61a72', undefined, '添加 2FA 验证器', this.i18nRevision))
        .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.bold)
        .fontColor(this.pal().text).margin({ bottom: AppSpace.md + 2 }).width('100%').fontFamily(this.font())
      Scroll() {
        Column() {
          if (this.showAddTab === 0) { this.sshFormSheet() }
          if (this.showAddTab === 1) { this.totpFormSheet() }
        }.width('100%')
      }
      .constraintSize({ maxHeight: 400 }).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).width('100%')
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxxl, bottom: AppSpace.huge + AppSpace.md })
    .width('100%')
    .constraintSize({ maxWidth: 760 })
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxl)
    .backgroundColor(this.pal().sheetBg).backgroundBlurStyle(BlurStyle.Regular)
  }

  @Builder addChoiceWrapper() {
    ResourceFabPicker({
      kind: 'ssh_key',
      onSelect: (option: string): void => {
        this.resetSshForm(); this.showAddTab = 0; this.sheetMode = 0;
        if (option === 'generate') { this.formMode = 1; }
        else {
          this.formMode = 0;
          if (option === 'file') { void this.importSshKeyFile(); }
        }
      },
      onClose: (): void => { this.closeKeyVaultSheetByUser(); }
    })
  }

  private parseOtpAuthInput(): void {
    const parsed: TotpEntry | null = TotpEngine.parseOtpAuthUri(this.formOtpAuthUri.trim());
    if (parsed === null) {
      appToast(t('keyvault_crypto.modernkeyvaultaddflow.7ce634', undefined, 'otpauth URI 无效，请检查格式', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.formIssuer = parsed.issuer;
    this.formAccount = parsed.account;
    this.formSecret = parsed.secret;
    this.formDigits = parsed.digits;
    this.formPeriod = parsed.period;
    this.formAlgorithm = parsed.algorithm;
    this.formError = '';
    appToast(t('keyvault_crypto.keyvaultpage.66380f', undefined, '配置已解析，请确认后保存', this.i18nRevision), AppToastKind.SUCCESS);
  }

  @Builder totpChoiceWrapper() {
    ResourceFabPicker({
      kind: 'totp',
      onSelect: (option: string): void => {
        this.resetTotpForm(); this.showAddTab = 1;
        if (option === 'scan') { this.closeKeyVaultSheet(); this.showQrScan = true; }
        else { this.sheetMode = 0; }
      },
      onClose: (): void => { this.closeKeyVaultSheetByUser(); }
    })
  }

  @Builder manageWrapper() {
    Column() {
      this.keyManagerSheet()
    }
    .width('100%')
    .constraintSize({ maxWidth: 760 })
  }

  @Builder installWrapper() {
    Column() {
      this.installSheetWrapper()
    }
    .width('100%')
    .constraintSize({ maxWidth: 760 })
  }

  @Builder passphraseWrapper() {
    Column() {
      AppSheetHeader({
        title: this.passphraseRemoveMode ? t('keyvault_crypto.keyvaultpage.4404f0', undefined, '移除密钥密码', this.i18nRevision) : this.sheetKey.privateKeyEncrypted ? t('keyvault_crypto.keyvaultpage.c005cc', undefined, '修改密钥密码', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.b32975', undefined, '设置密钥密码', this.i18nRevision),
        closeLabel: t('keyvault_crypto.keyvaultpage.11d024', undefined, '返回', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => {
          // Typed passphrases are dropped on the way back: the same question as closing.
          this.confirmDiscardKeyVaultSheet((): void => { this.passphraseSheetDirty = false; this.sheetMode = 2; });
        }
      })

      SshKeyPassphraseSubSheet({
        sshKey: this.sheetKey,
        removeMode: this.passphraseRemoveMode,
        onDirtyChange: (dirty: boolean): void => { this.passphraseSheetDirty = dirty; },
        onComplete: (newPrivateKey: string, newEncrypted: boolean) => {
          const updated: SshKey = new SshKey();
          updated.id = this.sheetKey.id;
          updated.label = this.sheetKey.label;
          updated.comment = this.sheetKey.comment;
          updated.keyType = this.sheetKey.keyType;
          updated.privateKey = newPrivateKey;
          updated.publicKey = this.sheetKey.publicKey;
          updated.fingerprint = this.sheetKey.fingerprint;
          updated.locked = this.sheetKey.locked;
          updated.lockType = this.sheetKey.lockType;
          updated.createdAt = this.sheetKey.createdAt;
          updated.syncVersion = this.sheetKey.syncVersion;
          updated.userId = this.sheetKey.userId;
          updated.formatVersion = this.sheetKey.formatVersion;
          updated.privateKeyEncrypted = newEncrypted;
          // The result is OpenSSH format, whose header carries the public key: fill a record that had none
          // (an encrypted PKCS#8 import shows 类型待识别 until then). Reading the header needs no passphrase.
          if (updated.publicKey === '') {
            const info: SshPrivateKeyInfo = this.loader.inspectSshPrivateKey(newPrivateKey, '');
            if (info.ok && info.publicKeyOpenSsh !== '') {
              updated.publicKey = info.publicKeyOpenSsh;
              updated.fingerprint = info.fingerprintSha256;
              updated.keyType = sshKeyTypeFromNative(info.keyType);
            }
          }
          if (!this.onKeyManagerChange(updated)) {
            appToast(t('keyvault_crypto.keyvaultpage.eade8c', undefined, '密码没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
            return;
          }
          // Saved: the typed passphrases are no longer at stake.
          this.passphraseSheetDirty = false;
          this.sheetKey = updated;
          this.sheetMode = 2;
          appToast(this.passphraseChangedMessage(updated, newEncrypted), AppToastKind.SUCCESS, 3200);
        }
      })
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxxl, bottom: AppSpace.huge + AppSpace.md })
    .width('100%')
    .constraintSize({ maxWidth: 760 })
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxl)
    .backgroundColor(this.pal().sheetBg).backgroundBlurStyle(BlurStyle.Regular)
    .border(this.breakpoint === 'sm'
      ? { width: 0, color: Color.Transparent, style: BorderStyle.Solid }
      : { width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  @Builder totpNameEditWrapper() {
    Column() {
      AppSheetHeader({
        title: t('keyvault_crypto.keyvaultpage.9ac73e', undefined, '编辑 2FA 名称', this.i18nRevision), closeLabel: t('keyvault_crypto.cryptounlockdialog.4d0b46', undefined, '取消', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => { this.closeKeyVaultSheetByUser(); }
      })

      this._f({ label: t('keyvault_crypto.keyvaultpage.8e759b', undefined, '显示名称（可选）', this.i18nRevision), hint: t('keyvault_crypto.keyvaultpage.4d1d5b', undefined, '例如：公司 GitHub', this.i18nRevision), value: this.editingTotpName, onChange: (v: string) => { this.editingTotpName = v; } })

      Column() {
        if (this.editingTotpEntry.issuer !== '') {
          Text(t('keyvault_crypto.keyvaultpage.01cfe0', undefined, '发行方：', this.i18nRevision) + this.editingTotpEntry.issuer)
            .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.editingTotpEntry.account !== '') {
          Text(t('keyvault_crypto.keyvaultpage.c1bc41', undefined, '账户：', this.i18nRevision) + this.editingTotpEntry.account)
            .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font())
            .margin({ top: AppSpace.xs }).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.width('100%').padding({ left: AppSpace.md + 2, right: AppSpace.md + 2, top: AppSpace.md, bottom: AppSpace.md })
        .backgroundColor(this.pal().surface).borderRadius(AppRadius.sm)
        .margin({ bottom: AppSpace.lg + 2 })

      AppButton({
        label: t('keyvault_crypto.keyvaultpage.056421', undefined, '保存名称', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
        onTap: (): void => { this.saveTotpName(); }
      }).width('100%')
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxxl, bottom: AppSpace.huge + AppSpace.md })
    .width('100%')
    .constraintSize({ maxWidth: 760 })
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxl)
    .backgroundColor(this.pal().sheetBg).backgroundBlurStyle(BlurStyle.Regular)
  }

  /** After a passphrase change: hosts that saved the old passphrase for this key need the new one. */
  private passphraseChangedMessage(key: SshKey, encrypted: boolean): string {
    const done: string = this.passphraseRemoveMode ? t('keyvault_crypto.keyvaultpage.01cb82', undefined, '已移除密码', this.i18nRevision) : encrypted ? t('keyvault_crypto.keyvaultpage.eb5719', undefined, '密码已更新', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.9b2d87', undefined, '密码已设置', this.i18nRevision);
    const stale: number = HostSyncService.getInstance().getAllHosts().filter((host: RemoteHost): boolean =>
      host.sshKeyId === key.id && host.sshKeyPassphraseConfigured).length +
      rustDeskTunnelKeyStalePassphraseUsers(key.id);
    return stale > 0 ? done + t('keyvault_crypto.keyvaultpage.19863c', undefined, '。有 ', this.i18nRevision) + tp('keyvault_crypto.stale_passphrase_hosts', stale, undefined, '{count} 台主机保存了旧密码，请在主机编辑里更新', this.i18nRevision) : done;
  }

  /** SSH 密钥 / 2FA 验证器: 2FA asks for verification first when its protection is on; a refusal slides back. */
  private async selectInnerTab(index: number): Promise<void> {
    if (index === 0) {
      this.closeKeyVaultSheet(); this.keyVaultInnerTab = 0;
      return;
    }
    if (this.totpPageLocked && !this.totpUnlocked) {
      const r = await showLockGate(t('keyvault_crypto.keyvaultpage.8c6421', undefined, 'TOTP 隐私保护已开启，请验证系统身份', this.i18nRevision), 'biometric');
      if (r.ok) { this.closeKeyVaultSheet(); this.totpUnlocked = true; this.keyVaultInnerTab = 1; }
      else {
        const msg: string = lockGateErrorMessage(r);
        if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
        this.keyVaultInnerTab = 0;
        this.innerTabRevision++;
      }
    } else {
      this.closeKeyVaultSheet(); this.keyVaultInnerTab = 1;
    }
  }

  /** The tab slider: two equal options, each wide enough for the longer label at the dense text scale. */
  private innerTabBarWidth(): number {
    let longestTextVp: number = 0;
    const uiContext = this.getUIContext();
    [t('keyvault_crypto.keyvaultpage.ed89a7', undefined, 'SSH 密钥', this.i18nRevision), t('keyvault_crypto.keyvaultpage.4d075d', undefined, '2FA 验证器', this.i18nRevision)].forEach((label: string): void => {
      const measuredPx: number = uiContext.getMeasureUtils().measureText({
        textContent: label,
        fontSize: AppType.footnote.size,
        fontWeight: AppWeight.semibold,
        fontFamily: this.font()
      });
      longestTextVp = Math.max(longestTextVp, uiContext.px2vp(measuredPx));
    });
    // Each option: the label with a 16vp margin either side; the track adds its 3vp inset and 2vp gap.
    return Math.max(168, Math.ceil(longestTextVp + AppSpace.xl * 2) * 2 + 8);
  }

  /** 沉浸顶栏 (参照设置页: 常驻透明overlay, 无模糊切换) */
  @Builder TitleBarOverlay() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Row().width('100%').height(this.topSafeHeightVp() + this.titleOffsetY())
        Row() {
          Text(t('keyvault_crypto.keyvaultpage.093486', undefined, '密钥保险库', this.i18nRevision)).fontSize(AppType.title1.size).fontWeight(AppWeight.bold)
            .fontColor(this.pal().text).fontFamily(this.font()).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').constraintSize({ minHeight: AppSize.controlMd + AppSpace.md })
          .padding({ left: AppSpace.md, right: AppSpace.md, bottom: AppSpace.md })

        // 居中悬浮 Tab 栏 (xl 由侧边栏控制, 隐藏此栏): the shared capsule slider, as wide as its labels need
        if (!this.hideTabBar) {
          Row() {
            Column() {
              SlidingSegment({
                labels: [t('keyvault_crypto.keyvaultpage.ed89a7', undefined, 'SSH 密钥', this.i18nRevision), t('keyvault_crypto.keyvaultpage.4d075d', undefined, '2FA 验证器', this.i18nRevision)],
                selected: this.keyVaultInnerTab,
                revision: this.innerTabRevision,
                tone: SlidingSegmentTone.NEUTRAL,
                itemHeight: AppSize.controlSm,
                onSelect: (index: number): void => { void this.selectInnerTab(index); }
              })
            }
            .width(this.innerTabBarWidth())
            .borderRadius(AppRadius.full).backgroundBlurStyle(BlurStyle.Regular).clip(true)
          }
          .width('100%').justifyContent(FlexAlign.Center)
          .padding({ top: AppSpace.md })
        }
      }.width('100%')
      .backgroundColor(Color.Transparent)
    }
    .width('100%')
    .height(this.titleBarHeight())
    .hitTestBehavior(HitTestMode.Transparent)
  }

  // addFormWrapper() 已替换 keyVaultAddSheet() — 见统一 Sheet Builder 区域

  // ==================== SSH 添加表单 Sheet ====================
  @Builder sshFormSheet() {
    Column() {
      // 模式切换 (仅添加时显示, 编辑时不显示)
      if (this.editingSshKey.id === '') {
        Column() {
          SlidingSegment({
            labels: [t('keyvault_crypto.modernkeyvaultaddflow.6cf50b', undefined, '粘贴私钥', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.9f9beb', undefined, '生成新密钥', this.i18nRevision)], selected: this.formMode, tone: SlidingSegmentTone.NEUTRAL,
            onSelect: (index: number): void => { this.formMode = index; }
          })
        }.width('100%').margin({ bottom: AppSpace.lg + 2 })
      }

      this._f({ label: t('keyvault_crypto.keyvaultpage.1be7ae', undefined, '名称', this.i18nRevision), hint: t('keyvault_crypto.keyvaultpage.d032a9', undefined, '如 myserver-key', this.i18nRevision), value: this.formLabel, onChange: (v: string) => { this.formLabel = v; } })

      // 密钥类型: chosen when generating; a pasted key's type is read from the key itself
      if (this.formMode === 1 && this.editingSshKey.id === '') {
        Row({ space: AppSpace.lg }) {
          Text(t('keyvault_crypto.modernkeyvaultaddflow.2e0cec', undefined, '密钥类型', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text).fontFamily(this.font())
          Column() {
            SlidingSegment({
              labels: ['ED25519', 'RSA'], selected: this.formKeyType === SshKeyType.RSA ? 1 : 0,
              tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('keyvault_crypto.modernkeyvaultaddflow.2e0cec', undefined, '密钥类型', this.i18nRevision),
              onSelect: (index: number): void => { this.formKeyType = index === 1 ? SshKeyType.RSA : SshKeyType.ED25519; }
            })
          }.layoutWeight(1)
        }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget }).margin({ bottom: AppSpace.md + 2 })
      }

      // 私钥内容 (仅粘贴模式 formMode=0 或编辑模式显示)
      if (this.formMode === 0 || this.editingSshKey.id !== '') {
        Column() {
          if (this.editingSshKey.id === '') {
            AppButton({
              label: this.formFileName === '' ? t('keyvault_crypto.keyvaultpage.71ce3b', undefined, '从文件导入私钥', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.e5e054', undefined, '重新选择私钥文件', this.i18nRevision), kind: AppButtonKind.TONAL,
              buttonSize: AppButtonSize.SM, stretch: true,
              onTap: (): void => { void this.importSshKeyFile(); }
            }).width('100%').margin({ bottom: AppSpace.md })
            if (this.formFileName !== '') {
              Text(t('keyvault_crypto.keyvaultpage.df2d1e', undefined, '已读取：', this.i18nRevision) + this.formFileName).fontSize(AppType.caption.size).fontColor(this.pal().text3)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%').margin({ bottom: AppSpace.sm })
            }
          }
          Text(t('keyvault_crypto.keyvaultpage.2e4c3b', undefined, '私钥内容', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ bottom: AppSpace.xs })
          // Several lines: a single-line field would drop the PEM line breaks.
          TextArea({ placeholder: t('keyvault_crypto.keyvaultpage.c8d773', undefined, '粘贴 OpenSSH 格式私钥…', this.i18nRevision), text: this.formPasteKey })
            .height(100).backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
            .fontColor(this.pal().text).placeholderColor(this.pal().text3)
            .fontFamily('monospace').fontSize(AppType.caption.size)
            .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md + 2, bottom: AppSpace.md + 2 })
            .accessibilityDescription(t('keyvault_crypto.keyvaultpage.2e4c3b', undefined, '私钥内容', this.i18nRevision))
            .onChange((v: string) => { this.formPasteKey = v; this.formFileName = ''; })
        }.width('100%').margin({ bottom: AppSpace.md + 2 })
      }

      // 编辑时显示公钥
      if (this.editingSshKey.id !== '') {
        Column() {
          Text(t('keyvault_crypto.keyvaultpage.b6965e', undefined, '公钥', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ bottom: AppSpace.xs })
          Text(this.editingSshKey.publicKey || t('keyvault_crypto.keyvaultpage.3f8325', undefined, '（无）', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3)
            .fontFamily('monospace').maxLines(3)
            .padding({ left: AppSpace.md + 2, right: AppSpace.md + 2, top: AppSpace.md, bottom: AppSpace.md })
            .backgroundColor(this.pal().surface).borderRadius(AppRadius.sm).width('100%')
        }.width('100%').margin({ bottom: AppSpace.md + 2 })
      }

      if (this.editingSshKey.id !== '') {
        Column() {
          Text(t('keyvault_crypto.keyvaultpage.3852a0', undefined, '指纹', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ bottom: AppSpace.xs })
          Text(this.editingSshKey.fingerprint || t('keyvault_crypto.keyvaultpage.3f8325', undefined, '（无）', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3)
            .fontFamily('monospace').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').margin({ bottom: AppSpace.md + 2 })
      }

      this._f({ label: t('keyvault_crypto.keyvaultpage.e03614', undefined, '备注', this.i18nRevision), hint: t('keyvault_crypto.keyvaultpage.2dfe06', undefined, '如 server@example.com', this.i18nRevision), value: this.formComment, onChange: (v: string) => { this.formComment = v; } })

      AppButton({
        label: this.savingKey ? (this.formMode === 1 && this.editingSshKey.id === '' ? t('keyvault_crypto.modernkeyvaultaddflow.3a98de', undefined, '正在生成…', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.6644f0', undefined, '正在保存…', this.i18nRevision)) :
          (this.editingSshKey.id !== '' ? t('keyvault_crypto.keyvaultpage.60b4ae', undefined, '保存修改', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.fadf24', undefined, '保存', this.i18nRevision)),
        kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
        loading: this.savingKey, isEnabled: !this.savingKey,
        onTap: (): void => { void this.doAddSshKey(); }
      }).width('100%').margin({ top: AppSpace.lg })
    }
  }

  // ==================== TOTP 添加表单 Sheet ====================
  @Builder totpFormSheet() {
    Column() {
      // 扫码按钮 (相机图标). PC has no camera scanner.
      if (!this.isDesktopDevice) {
        Button() {
          Row() {
            SymbolGlyph($r('sys.symbol.camera_fill'))
              .fontSize(AppSize.iconSm)
              .fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
            Text(t('keyvault_crypto.modernkeyvaultaddflow.58acc4', undefined, '扫描二维码', this.i18nRevision)).fontSize(AppType.footnote.size)
              .fontColor(appUiAccentInk(this.accentColor, this.pal().text))
              .margin({ left: AppSpace.sm })
          }
        }
        .width('100%').height(AppSize.minTouchTarget)
        .backgroundColor(this.pal().surface)
        .borderRadius(AppRadius.md).margin({ bottom: AppSpace.lg })
        .focusBox({
          margin: LengthMetrics.vp(AppStroke.focus),
          strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
          strokeWidth: LengthMetrics.vp(AppStroke.focus)
        })
        .onClick(() => { this.showQrScan = true; })
        .bindSheet($$this.showQrScan, this.qrScanSheetKeyboardStable(), {
          height: SheetSize.FIT_CONTENT,
          preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
          dragBar: false,
          backgroundColor: this.pal().sheetBg, blurStyle: BlurStyle.NONE, showClose: false
        })
      }

      // 导入文件
      AppButton({
        label: t('keyvault_crypto.keyvaultpage.b40751', undefined, '导入文件（ATSF、TXT、JSON、CSV）', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
        onTap: (): void => { void this.importTotpFile(); }
      }).width('100%').margin({ bottom: AppSpace.lg })

      Text(t('keyvault_crypto.keyvaultpage.37484d', undefined, '— 或手动输入 —', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
        .width('100%').textAlign(TextAlign.Center).margin({ bottom: AppSpace.lg })

      this._f({ label: t('keyvault_crypto.keyvaultpage.cc75fe', undefined, 'otpauth URI（可选）', this.i18nRevision), hint: 'otpauth://totp/…', value: this.formOtpAuthUri, onChange: (v: string) => { this.formOtpAuthUri = v; } })
      AppButton({
        label: t('keyvault_crypto.keyvaultpage.5722b4', undefined, '解析 otpauth URI', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM, stretch: true,
        onTap: (): void => { this.parseOtpAuthInput(); }
      }).width('100%').margin({ bottom: AppSpace.lg })

      this._f({ label: t('keyvault_crypto.keyvaultpage.383003', undefined, '发行方（Issuer）', this.i18nRevision), hint: t('keyvault_crypto.keyvaultpage.711c8b', undefined, '如 GitHub', this.i18nRevision), value: this.formIssuer, onChange: (v: string) => { this.formIssuer = v; this.formError = ''; } })
      this._f({ label: t('keyvault_crypto.keyvaultpage.8c1732', undefined, '账户名（可选）', this.i18nRevision), hint: t('keyvault_crypto.keyvaultpage.fbef15', undefined, '如 user@example.com', this.i18nRevision), value: this.formAccount, onChange: (v: string) => { this.formAccount = v; } })
      this._f({ label: t('keyvault_crypto.keyvaultpage.8cadf1', undefined, '密钥（Secret）', this.i18nRevision), hint: t('keyvault_crypto.modernkeyvaultaddflow.01f384', undefined, 'Base32 字符串', this.i18nRevision), value: this.formSecret, onChange: (v: string) => { this.formSecret = v; this.formError = ''; } })

      Row({ space: AppSpace.lg }) {
        Column() {
          Text(t('keyvault_crypto.modernkeyvaultaddflow.ff25c5', undefined, '验证码位数', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ bottom: AppSpace.xs })
          SlidingSegment({
            labels: [t('keyvault_crypto.modernkeyvaultaddflow.a62639', undefined, '6 位', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.6ae512', undefined, '8 位', this.i18nRevision)], selected: this.formDigits === 8 ? 1 : 0,
            tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('keyvault_crypto.modernkeyvaultaddflow.ff25c5', undefined, '验证码位数', this.i18nRevision),
            onSelect: (index: number): void => { this.formDigits = index === 1 ? 8 : 6; }
          })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column() {
          Text(t('keyvault_crypto.keyvaultpage.c31851', undefined, '时间间隔', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ bottom: AppSpace.xs })
          SlidingSegment({
            labels: ['30s', '60s'], selected: this.formPeriod === 60 ? 1 : 0,
            tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('keyvault_crypto.keyvaultpage.c31851', undefined, '时间间隔', this.i18nRevision),
            onSelect: (index: number): void => { this.formPeriod = index === 1 ? 60 : 30; }
          })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').margin({ bottom: AppSpace.lg })

      if (this.formAlgorithm !== TotpAlgorithm.SHA1) {
        Text(t('keyvault_crypto.keyvaultpage.08fc7a', undefined, '算法：', this.i18nRevision) + TotpEntry.algoLabel(this.formAlgorithm as TotpAlgorithm) + t('keyvault_crypto.keyvaultpage.430e47', undefined, '（来自 otpauth 配置）', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).width('100%')
      }
      if (this.formError !== '') {
        Text(this.formError).fontSize(AppType.caption.size).fontColor(this.pal().danger).width('100%')
          .margin({ top: AppSpace.sm })
      }
      AppButton({
        label: t('keyvault_crypto.keyvaultpage.94191c', undefined, '添加', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
        onTap: (): void => { this.doAddTotp(); }
      }).width('100%').margin({ top: AppSpace.lg })
    }
  }

  // 扫码 Sheet — 1:1 复制 sheetBuilder 结构
  @Builder qrScanSheetKeyboardStable() {
    KeyboardStableBox() { this.qrScanSheet() }
  }

  @Builder qrScanSheet() {
    Column() {
      Text(t('keyvault_crypto.keyvaultpage.a129d1', undefined, '扫码添加', this.i18nRevision))
        .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.bold)
        .fontColor(this.pal().text).margin({ bottom: AppSpace.md + 2 }).width('100%').fontFamily(this.font())
      Scroll() {
        Column() {
          QrCodeScanner({ showTitle: false, onScanned: (entry: TotpEntry) => { this.onQrScanned(entry); },
            onScannedMany: (result: TotpImportResult): void => {
              this.showQrScan = false;
              this.importTotpResult(result);
            } })
          Blank().height(AppSpace.xl)
        }.width('100%')
      }
      .constraintSize({ maxHeight: 400 })
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxxl, bottom: AppSpace.huge + AppSpace.md })
    .width('100%')
    .borderRadius(this.breakpoint === 'sm' ? 0 : AppRadius.xxl)
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .shadow(appElevation(this.breakpoint === 'sm' ? AppElevationLevel.NONE : AppElevationLevel.MID, this.theme !== 'light'))
    .border(this.breakpoint === 'sm'
      ? { width: 0, color: Color.Transparent, style: BorderStyle.Solid }
      : { width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  // ==================== 安装到主机 Sheet ====================
  @Builder installSheetWrapper() {
    Column() {
      Text(this.sheetKey.label !== '' ? t('keyvault_crypto.keyvaultpage.a9bdaf', undefined, '安装公钥到主机', this.i18nRevision) : t('keyvault_crypto.keyvaultpage.1b41b8', undefined, '生成并安装到主机', this.i18nRevision))
        .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.bold)
        .fontColor(this.pal().text).fontFamily(this.font())
        .margin({ bottom: AppSpace.lg + 2 }).width('100%')
      SshKeyInstallSheet({
        targetKeyId: this.sheetKey.id,
        onComplete: () => { this.closeKeyVaultSheet(); this.load(); }
      })
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxxl, bottom: AppSpace.huge + AppSpace.md })
    .width('100%')
    .constraintSize({ maxWidth: 760 })
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxl)
    .backgroundColor(this.pal().sheetBg).backgroundBlurStyle(BlurStyle.Regular)
    .border(this.breakpoint === 'sm'
      ? { width: 0, color: Color.Transparent, style: BorderStyle.Solid }
      : { width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  // ==================== SSH 密钥管理 Sheet ====================
  @Builder keyManagerSheet() {
    Column() {
      Text(t('keyvault_crypto.keyvaultpage.25c51c', undefined, '密钥管理', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.bold)
        .fontColor(this.pal().text).fontFamily(this.font())
        .margin({ bottom: AppSpace.lg + 2 }).width('100%')
      SshKeyManagerSheet({
        sshKey: this.sheetKey,
        viewportHeight: this.pageViewportHeight,
        onChange: (updated: SshKey): boolean => this.onKeyManagerChange(updated),
        onDelete: (keyId: string) => { this.onKeyManagerDelete(keyId); },
        onInstallToHost: (key: SshKey) => {
          this.sheetKey = key; this.sheetMode = 3;
        },
        onManagePassphrase: (key: SshKey, remove: boolean) => {
          this.onKeyManagerPassphrase(key, remove);
        }
      })
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxxl, bottom: AppSpace.huge + AppSpace.md })
    .width('100%')
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxl)
    .backgroundColor(this.pal().sheetBg).backgroundBlurStyle(BlurStyle.Regular)
    .border(this.breakpoint === 'sm'
      ? { width: 0, color: Color.Transparent, style: BorderStyle.Solid }
      : { width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  // ==================== 表单辅助 ====================
  /** One object argument: a @Builder refreshes it when the value changes in code (plain values do not). */
  @Builder _f(args: KvFormFieldArgs) {
    Column() {
      Text(args.label).fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ bottom: AppSpace.xs })
        .fontFamily(this.font())
      TextInput({ placeholder: args.hint, text: args.value }).height(AppSize.minTouchTarget)
        .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
        .fontColor(this.pal().text).placeholderColor(this.pal().text3).fontFamily(this.font())
        .fontSize(AppType.body.size).padding({ left: AppSpace.lg, right: AppSpace.lg }).onChange(args.onChange)
        .accessibilityDescription(args.label)
    }.width('100%').margin({ bottom: AppSpace.md + 2 })
  }
}
