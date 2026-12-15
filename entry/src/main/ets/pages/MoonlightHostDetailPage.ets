import { appUiAccentInk, appUiButtonFill, appUiTint } from '../common/AppUiColorPolicy';
import { ColorMetrics, LengthMetrics, router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AppMotion, AppTheme, Palette, themePalette } from '../common/Theme';
import {
  AppElevationLevel, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation
} from '../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppIconButton, AppIconTone } from '../components/ui/AppIconButton';
import { AppFormField } from '../components/ui/AppFormField';
import { AppToastKind, appConfirm, appToast } from '../components/ui/AppFeedback';
import { MoonlightBrandIcon } from '../components/moonlight/MoonlightBrandIcon';
import { LockGateResult, lockGateErrorMessage, showLockGate } from '../components/LockGate';
import {
  MoonlightAppCatalogSurface,
  MoonlightCatalogLaunchHandoff,
  presentMoonlightCatalogLaunchHandoff,
  rejectMoonlightCatalogLaunchHandoff
} from './MoonlightAppCatalogPage';
import { MoonlightSettingsSurface } from './MoonlightSettingsPage';
import { MoonlightAddress, MoonlightHost } from '../model/MoonlightModels';
import { CloudStore } from '../services/CloudStore';
import {
  AccountSessionLease,
  accountSessionLeaseEquals
} from '../services/AccountScopePolicy';
import {
  MoonlightDeletionCommandResult,
  MoonlightDeletionPreview,
  MoonlightDeletionSelectionSnapshot
} from '../services/MoonlightDeletionCommandService';
import {
  MoonlightDeletionRuntime
} from '../services/MoonlightDeletionRuntime';
import {
  MoonlightLocalHostMutationResult,
  MoonlightLocalHostService
} from '../services/MoonlightLocalHostService';
import { MoonlightHostService } from '../services/MoonlightHostService';
import {
  MoonlightHostLocalView,
  MoonlightLocalViewService
} from '../services/MoonlightLocalViewService';
import {
  MoonlightCatalogItem,
  MoonlightRouteIdentity,
  moonlightHostRouteParams,
  moonlightRouteIdentity
} from '../services/MoonlightUiPolicy';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tp } from '../services/i18n/I18nService';

interface MoonlightQuickAction {
  icon: Resource;
  title: string;
  detail: string;
  enabled: boolean;
  /** 解除配对 and 删除: drawn in red so they do not read as ordinary actions. */
  danger: boolean;
  action: () => void;
}

@Entry
@Component
struct MoonlightHostDetailPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @State hostId: string = '';
  @State host: MoonlightHost | null = null;
  @State paired: boolean = false;
  @State cloudSelected: boolean = false;
  @State items: MoonlightCatalogItem[] = [];
  @State loadCode: string = 'loading';
  @State updatedAt: number = 0;
  @State showRenameEditor: boolean = false;
  @State renameValue: string = '';
  @State showCatalogSheet: boolean = false;
  @State catalogDismissAllowed: boolean = true;
  @State showSettingsSheet: boolean = false;
  @State settingsDirty: boolean = false;
  @State sensitiveAccessGranted: boolean = false;
  @State sensitiveAccessChecking: boolean = false;
  private pendingCatalogNavigation: string = '';
  private pendingCatalogLaunch: MoonlightCatalogLaunchHandoff | null = null;
  private authorizedHostId: string = '';
  private readonly viewService: MoonlightLocalViewService =
    new MoonlightLocalViewService(CloudStore.getInstance());
  private readonly hostService: MoonlightLocalHostService =
    new MoonlightLocalHostService(CloudStore.getInstance(), CloudStore.getInstance());
  private readonly deletionRuntime: MoonlightDeletionRuntime =
    MoonlightDeletionRuntime.getInstance();
  private pageActive: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private topSafeHeight(): number {
    return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH;
  }

  aboutToAppear(): void {
    this.pageActive = true;
    const params: Record<string, Object> = router.getParams() as Record<string, Object>;
    const route: MoonlightRouteIdentity = moonlightRouteIdentity(params);
    this.hostId = route.valid ? route.hostId : '';
    this.load();
    if (this.host?.locked === true) { void this.ensureHostAccess(); }
  }

  aboutToDisappear(): void {
    this.pageActive = false;
    this.catalogDismissAllowed = true;
    this.authorizedHostId = '';
    this.sensitiveAccessGranted = false;
    this.sensitiveAccessChecking = false;
  }

  onPageShow(): void {
    if (this.hostId !== '') {
      this.load();
      if (this.host?.locked === true && !this.sensitiveAccessGranted) {
        void this.ensureHostAccess();
      }
    }
  }

  private load(): void {
    if (this.hostId === '') { this.loadCode = 'invalid_route'; return; }
    const store: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = store.currentAccountLease();
    const selection: MoonlightDeletionSelectionSnapshot | null =
      lease === null ? null : store.selectionSnapshot(lease);
    this.cloudSelected = selection !== null && selection.physicalSelected;
    const view: MoonlightHostLocalView = this.viewService.loadHost(this.hostId, Date.now());
    if (!view.ok || view.host === null) {
      this.loadCode = view.code;
      this.host = null;
      this.items = [];
      this.sensitiveAccessGranted = false;
      return;
    }
    this.host = view.host;
    this.paired = view.paired;
    this.items = view.catalogItems;
    this.updatedAt = view.updatedAt;
    this.loadCode = view.code;
    this.sensitiveAccessGranted = view.host.locked !== true ||
      this.authorizedHostId === view.host.id;
  }

  private applyLatestView(view: MoonlightHostLocalView): boolean {
    if (!view.ok || view.host === null || view.host.id !== this.hostId) { return false; }
    this.host = view.host;
    this.paired = view.paired;
    this.items = view.catalogItems;
    this.updatedAt = view.updatedAt;
    this.loadCode = view.code;
    return true;
  }

  /**
   * The legacy route remains registered for old bookmarks and post-save
   * handoffs, so it must enforce the same biometric boundary as HostList.
   * Sensitive host fields are not rendered until this latest-record check has
   * committed successfully.
   */
  private async ensureHostAccess(): Promise<boolean> {
    if (!this.pageActive || this.hostId.trim() === '') { return false; }
    const latest: MoonlightHostLocalView = this.viewService.loadHost(this.hostId, Date.now());
    if (!this.applyLatestView(latest) || latest.host === null) {
      this.sensitiveAccessGranted = false;
      return false;
    }
    if (latest.host.locked !== true) {
      this.authorizedHostId = '';
      this.sensitiveAccessGranted = true;
      return true;
    }
    if (this.authorizedHostId === latest.host.id) {
      this.sensitiveAccessGranted = true;
      return true;
    }
    if (this.sensitiveAccessChecking) { return false; }
    this.sensitiveAccessChecking = true;
    const gate: LockGateResult = await showLockGate(latest.host.displayName, 'biometric');
    this.sensitiveAccessChecking = false;
    if (!this.pageActive || this.hostId !== latest.host.id) { return false; }
    if (!gate.ok) {
      this.sensitiveAccessGranted = false;
      const message: string = lockGateErrorMessage(gate);
      if (message !== '') { appToast(message, AppToastKind.INFO); }
      return false;
    }
    const confirmed: MoonlightHostLocalView =
      this.viewService.loadHost(this.hostId, Date.now());
    if (!this.applyLatestView(confirmed) || confirmed.host === null) {
      this.sensitiveAccessGranted = false;
      return false;
    }
    this.authorizedHostId = confirmed.host.id;
    this.sensitiveAccessGranted = true;
    return true;
  }

  private addressLabel(): string {
    if (this.host === null || this.host.addresses.length === 0) { return t('moonlight.moonlighthostdetailpage.ea5e5b', undefined, '未保存地址', this.i18nRevision); }
    const first: MoonlightAddress = this.host.addresses[0];
    const scope: string = first.scope === undefined ? '' : first.scope;
    const scopedHost: string = first.host + (scope === '' ? '' : '%' + scope);
    return (first.family === 'ipv6' ? '[' + scopedHost + ']' : scopedHost) +
      ':' + first.port.toString();
  }

  private lastUpdateLabel(): string {
    if (this.updatedAt <= 0) { return t('moonlight.moonlighthostdetailpage.f6f6ee', undefined, '尚无更新时间', this.i18nRevision); }
    return new Date(this.updatedAt).toLocaleString();
  }

  private async openCatalog(): Promise<void> {
    if (!await this.ensureHostAccess() || this.host === null || this.hostId.trim() === '') { return; }
    this.catalogDismissAllowed = true;
    this.showCatalogSheet = true;
  }

  private closeCatalogSheet(navigation: string = ''): void {
    this.pendingCatalogNavigation = navigation;
    this.showCatalogSheet = false;
  }

  private handleCatalogSheetDisappear(): void {
    const navigation: string = this.pendingCatalogNavigation;
    const launch: MoonlightCatalogLaunchHandoff | null = this.pendingCatalogLaunch;
    this.pendingCatalogNavigation = '';
    this.pendingCatalogLaunch = null;
    if (navigation === 'launch' && launch !== null) {
      setTimeout((): void => { void this.presentCatalogLaunch(launch); }, 0);
      return;
    }
    if (navigation === '' || !this.pageActive) { return; }
    setTimeout((): void => {
      if (!this.pageActive) { return; }
      if (navigation === 'settings') { void this.openSettings(); }
    }, 0);
  }

  private requestCatalogLaunch(handoff: MoonlightCatalogLaunchHandoff): void {
    if (!this.showCatalogSheet || handoff.hostId !== this.hostId) {
      this.rejectCatalogLaunch(handoff);
      return;
    }
    this.pendingCatalogLaunch = handoff;
    this.closeCatalogSheet('launch');
  }

  private rejectCatalogLaunch(handoff: MoonlightCatalogLaunchHandoff): void {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      rejectMoonlightCatalogLaunchHandoff(context, handoff);
    } catch (_error) {
      // The native owner must still be released if this legacy page loses its
      // UI context during the handoff.
      new MoonlightHostService().disposeOwner(handoff.ownerToken);
    }
  }

  private async presentCatalogLaunch(handoff: MoonlightCatalogLaunchHandoff): Promise<void> {
    let context: common.UIAbilityContext;
    try {
      context = getContext(this) as common.UIAbilityContext;
    } catch (_error) {
      new MoonlightHostService().disposeOwner(handoff.ownerToken);
      return;
    }
    if (!this.pageActive) {
      rejectMoonlightCatalogLaunchHandoff(context, handoff);
      return;
    }
    const opened: boolean = await presentMoonlightCatalogLaunchHandoff(
      context, this.isDesktopDevice, handoff);
    if (opened) { return; }
    rejectMoonlightCatalogLaunchHandoff(context, handoff);
    if (this.pageActive) {
      appToast(t('moonlight.moonlighthostdetailpage.6d3a62', undefined, '无法打开 Moonlight 串流窗口，请重试', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private async openSettings(): Promise<void> {
    if (!await this.ensureHostAccess() ||
        moonlightHostRouteParams(this.hostId) === null || this.host === null) { return; }
    this.showSettingsSheet = true;
  }

  private closeSettingsSheet(): void {
    if (!this.settingsDirty) {
      this.showSettingsSheet = false;
      return;
    }
    appConfirm({
      title: t('moonlight.moonlighthostdetailpage.51b133', undefined, '放弃未保存的 Moonlight 设置？', this.i18nRevision),
      message: t('moonlight.moonlighthostdetailpage.5ed359', undefined, '当前修改只在草稿中，放弃后不会保存。', this.i18nRevision),
      cancelLabel: t('moonlight.moonlighthostdetailpage.3a481b', undefined, '继续编辑', this.i18nRevision), confirmLabel: t('moonlight.moonlighthostdetailpage.1cead0', undefined, '放弃修改', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (confirmed) {
        this.settingsDirty = false;
        this.showSettingsSheet = false;
      }
    });
  }

  @Builder private catalogSheet() {
    MoonlightAppCatalogSurface({
      embedded: true,
      requestedHostId: this.hostId,
      onClose: (): void => { this.closeCatalogSheet(); },
      onOpenSettings: (): void => { this.closeCatalogSheet('settings'); },
      onOpenHostDetail: (): void => { this.closeCatalogSheet(); },
      onDismissAllowedChanged: (allowed: boolean): void => {
        this.catalogDismissAllowed = allowed;
      },
      onLaunchRequested: (handoff: MoonlightCatalogLaunchHandoff): void => {
        this.requestCatalogLaunch(handoff);
      }
    })
  }

  @Builder private settingsSheet() {
    MoonlightSettingsSurface({
      embedded: true,
      requestedSection: 'video',
      requestedHostId: this.hostId,
      onClose: (): void => { this.closeSettingsSheet(); },
      onDirtyChanged: (dirty: boolean): void => { this.settingsDirty = dirty; }
    })
  }

  private async beginRename(): Promise<void> {
    if (!await this.ensureHostAccess() || this.host === null) { return; }
    this.renameValue = this.host.displayName;
    this.showRenameEditor = true;
  }

  private async saveRename(): Promise<void> {
    if (!await this.ensureHostAccess()) { return; }
    const result: MoonlightLocalHostMutationResult =
      this.hostService.updateDisplayName(this.hostId, this.renameValue, Date.now());
    if (!result.ok) {
      appToast(result.errorText || t('moonlight.moonlighthostdetailpage.c90af4', undefined, '主机名称保存失败', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.showRenameEditor = false;
    this.load();
    appToast(result.code === 'pending_local_verification' ?
        t('moonlight.moonlighthostdetailpage.ec1c4f', undefined, '主机名称已保存，正在后台核验', this.i18nRevision) : t('moonlight.moonlighthostdetailpage.98ac03', undefined, '主机名称已保存', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private deletionFailureMessage(code: string): string {
    if (code === 'stale_lease') {
      return t('moonlight.moonlightappcatalogpage.ac1741', undefined, '账号数据已切换，请重新进入页面', this.i18nRevision);
    }
    if (code === 'stale_preview' || code === 'not_found') {
      return t('moonlight.moonlighthostdetailpage.489eba', undefined, '主机数据在确认期间发生变化，请刷新后重新确认', this.i18nRevision);
    }
    if (code === 'read_failed' || code === 'invalid_data') {
      return t('moonlight.moonlighthostdetailpage.05e8df', undefined, '本地主机数据暂时无法读取，请刷新或重启应用后重试', this.i18nRevision);
    }
    if (code === 'local_write_failed') {
      return t('moonlight.moonlighthostdetailpage.37a72f', undefined, '本地主机删除未能保存，请检查设备存储后重试', this.i18nRevision);
    }
    if (code === 'cloud_unavailable') {
      return t('moonlight.moonlighthostdetailpage.aa2cae', undefined, '云端暂不可用；本地主机没有改动，请稍后重试', this.i18nRevision);
    }
    return t('moonlight.moonlighthostdetailpage.0e9d94', undefined, '主机删除未完成，请刷新后重试', this.i18nRevision);
  }

  private async requestDelete(): Promise<void> {
    if (!await this.ensureHostAccess() || this.host === null) { return; }
    const lease: AccountSessionLease | null = this.deletionRuntime.currentLease();
    const capturedHostId: string = this.hostId;
    if (lease === null || !this.deletionRuntime.isLeaseCurrent(lease) ||
        capturedHostId === '') {
      appToast(t('moonlight.moonlightappcatalogpage.ac1741', undefined, '账号数据已切换，请重新进入页面', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const preview: MoonlightDeletionPreview = this.deletionRuntime.preview(
      lease, 'forget_host', capturedHostId);
    if (preview.code !== 'ok') {
      appToast(this.deletionFailureMessage(preview.code), AppToastKind.ERROR);
      return;
    }
    const hostName: string = this.host.displayName;
    const cloudMessage: string = preview.impact.cloudTombstonesRequired > 0 ?
      t('moonlight.moonlighthostdetailpage.0d8f5e', undefined, '主机与配置会先从本机删除；云同步可用后自动同步删除状态。配对信任始终只从本机移除。', this.i18nRevision) :
      t('moonlight.moonlighthostdetailpage.0086a7', undefined, '主机与配置会立即从本机删除，并保留删除标记，防止以后重新启用同步时恢复。', this.i18nRevision);
    appConfirm({
      title: t('moonlight.moonlighthostdetailpage.69a43c', undefined, '删除 Moonlight 主机？', this.i18nRevision),
      message: t('moonlight.moonlighthostdetailpage.6760c8', undefined, '将删除「', this.i18nRevision) + hostName + t('moonlight.moonlighthostdetailpage.1e7d13', undefined, '」在此账号下的主机、', this.i18nRevision) +
        tp('moonlight.host_delete_profile_count', preview.context.profileRecordCount, undefined, '{count} 个应用配置、配对信任和 ', this.i18nRevision) +
        tp('moonlight.host_delete_cache_count', preview.context.appCacheCount, undefined, '{count} 条目录缓存。', this.i18nRevision) + cloudMessage +
        t('moonlight.moonlighthostdetailpage.3b11ac', undefined, '此操作不会删除 Sunshine 主机。', this.i18nRevision),
      confirmLabel: t('moonlight.moonlighthostdetailpage.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      void this.executeDelete(lease, preview, capturedHostId);
    });
  }

  private async executeDelete(lease: AccountSessionLease,
    preview: MoonlightDeletionPreview, capturedHostId: string): Promise<void> {
    const currentLease: AccountSessionLease | null =
      this.deletionRuntime.currentLease();
    if (!this.pageActive || this.hostId !== capturedHostId ||
        currentLease === null || !accountSessionLeaseEquals(currentLease, lease) ||
        !this.deletionRuntime.isLeaseCurrent(lease)) {
      if (this.pageActive) {
        appToast(t('moonlight.moonlighthostdetailpage.92b79c', undefined, '账号或页面状态已变化，未执行删除', this.i18nRevision), AppToastKind.ERROR);
      }
      return;
    }
    const result: MoonlightDeletionCommandResult =
      await this.deletionRuntime.execute(lease, preview);
    if (!this.pageActive) { return; }
    if (!result.ok) {
      const message: string = this.deletionFailureMessage(result.code);
      appToast(message, AppToastKind.ERROR);
      if (result.localCommitted) { this.load(); }
      return;
    }
    appToast(result.code === 'pending_cloud' ?
        t('moonlight.moonlighthostdetailpage.aaa897', undefined, '本机主机已删除；云同步可用后会自动同步删除状态', this.i18nRevision) :
        result.code === 'pending_local_verification' ?
          t('moonlight.moonlighthostdetailpage.fbca04', undefined, '已从本机删除，正在后台核验并同步状态', this.i18nRevision) :
        t('moonlight.moonlighthostdetailpage.cb036b', undefined, 'Moonlight 主机及其本机信任已删除', this.i18nRevision), AppToastKind.SUCCESS);
    router.back();
  }

  private async requestUnpair(): Promise<void> {
    if (!await this.ensureHostAccess() || this.host === null || !this.paired) { return; }
    const lease: AccountSessionLease | null = this.deletionRuntime.currentLease();
    const capturedHostId: string = this.hostId;
    if (lease === null || !this.deletionRuntime.isLeaseCurrent(lease)) {
      appToast(t('moonlight.moonlighthostdetailpage.b0425f', undefined, '账号数据已切换，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const preview: MoonlightDeletionPreview = this.deletionRuntime.preview(
      lease, 'unpair_host', capturedHostId);
    if (preview.code !== 'ok') {
      appToast(this.deletionFailureMessage(preview.code), AppToastKind.ERROR);
      return;
    }
    appConfirm({
      title: t('moonlight.moonlighthostdetailpage.f22464', undefined, '解除与此主机的配对？', this.i18nRevision),
      message: t('moonlight.moonlighthostdetailpage.bf7262', undefined, '将先从本机撤销证书信任，再尽力通知 Sunshine 删除此客户端。', this.i18nRevision) +
        t('moonlight.moonlighthostdetailpage.4f2949', undefined, '主机、应用配置、目录缓存和云端公开数据都会保留；再次连接需要重新输入 PIN。', this.i18nRevision),
      confirmLabel: t('moonlight.moonlighthostdetailpage.3e9d06', undefined, '解除配对', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (confirmed) {
        void this.executeUnpair(lease, preview, capturedHostId);
      }
    });
  }

  private async executeUnpair(lease: AccountSessionLease,
    preview: MoonlightDeletionPreview, capturedHostId: string): Promise<void> {
    const currentLease: AccountSessionLease | null =
      this.deletionRuntime.currentLease();
    if (!this.pageActive || this.hostId !== capturedHostId ||
        currentLease === null || !accountSessionLeaseEquals(currentLease, lease) ||
        !this.deletionRuntime.isLeaseCurrent(lease)) {
      if (this.pageActive) {
        appToast(t('moonlight.moonlighthostdetailpage.cb0cca', undefined, '账号或页面状态已变化，未解除配对', this.i18nRevision), AppToastKind.ERROR);
      }
      return;
    }
    const result: MoonlightDeletionCommandResult =
      await this.deletionRuntime.execute(lease, preview);
    if (!this.pageActive) { return; }
    if (!result.ok) {
      appToast(result.code === 'host_unavailable' ?
          t('moonlight.moonlighthostdetailpage.bf8010', undefined, '主机控制尚未就绪，配对信任保持不变', this.i18nRevision) :
          t('moonlight.moonlighthostdetailpage.ca3e75', undefined, '解除配对失败：', this.i18nRevision) + result.code, AppToastKind.ERROR);
      return;
    }
    this.load();
    appToast(result.code === 'ok_with_remote_warning' ?
        t('moonlight.moonlighthostdetailpage.41003a', undefined, '本机信任已撤销；Sunshine 当前不可达，可稍后在主机端清理客户端', this.i18nRevision) :
        t('moonlight.moonlighthostdetailpage.69735f', undefined, '已解除配对，主机和应用配置均已保留', this.i18nRevision), AppToastKind.SUCCESS);
  }

  @Builder private header() {
    Row() {
      AppIconButton({
        symbol: $r('sys.symbol.chevron_left'), label: t('moonlight.moonlightappcatalogpage.11d024', undefined, '返回', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.minTouchTarget, iconSize: AppSize.iconMd + 1,
        onTap: (): void => { router.back(); }
      })
      Column() {
        Text(t('moonlight.moonlighthostdetailpage.8e1e19', undefined, 'Moonlight 主机', this.i18nRevision)).fontSize(AppType.title2.size).fontWeight(AppWeight.bold)
          .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(t('moonlight.moonlighthostdetailpage.fa2048', undefined, '主机详情、应用目录与配对状态', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .fontFamily(AppTheme.fontFamily).margin({ top: AppSpace.xxs })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.lg })
      AppIconButton({
        symbol: $r('sys.symbol.gearshape_fill'), label: t('moonlight.moonlightappcatalogpage.e959f7', undefined, 'Moonlight 设置', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.minTouchTarget, iconSize: AppSize.iconMd - 1, isEnabled: this.host !== null,
        onTap: (): void => { void this.openSettings(); }
      })
    }.width('100%').padding({ left: AppSpace.xl + 2, right: AppSpace.xl + 2, top: this.topSafeHeight() + AppSpace.md,
      bottom: AppSpace.lg })
  }

  // One object parameter, so a tile follows its state (V1 by-value builder params go stale).
  @Builder private quickAction($$: MoonlightQuickAction) {
    Button() {
      Column({ space: AppSpace.xs }) {
        SymbolGlyph($$.icon).fontSize(AppSize.iconMd + 1)
          .fontColor([!$$.enabled ? this.pal().text3 :
            ($$.danger ? this.pal().danger : appUiAccentInk(this.accentColor, this.pal().text))])
        Text($$.title).fontSize(AppType.caption.size).fontWeight(AppWeight.medium)
          .fontColor(!$$.enabled ? this.pal().text3 : ($$.danger ? this.pal().danger : this.pal().text))
        Text($$.detail).fontSize(AppType.caption.size).fontColor(this.pal().text3).maxLines(2)
          .lineHeight(AppType.caption.lineHeight).textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: AppSpace.xs, right: AppSpace.xs })
      }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
      // Two detail lines fit on a phone's narrow tile, so a row of tiles stays level; large fonts grow the tile.
    }.constraintSize({ minHeight: this.breakpoint === 'sm' ? 92 : 78 }).width('100%').borderRadius(AppRadius.xl)
      .backgroundColor($$.danger ? this.pal().dangerSoft : this.pal().surface)
      .enabled(true).opacity($$.enabled ? 1 : 0.64)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.thin),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityText($$.title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + $$.detail)
      .onClick((): void => {
        if ($$.enabled) { $$.action(); }
        else { appToast($$.detail, AppToastKind.INFO); }
      })
  }

  @Builder private chip(text: string, color: string) {
    Text(text)
      .fontSize(AppType.caption.size).fontColor(color).fontWeight(AppWeight.medium)
      .padding({ left: AppSpace.md + 1, right: AppSpace.md + 1, top: AppSpace.xs + 1, bottom: AppSpace.xs + 1 })
      .backgroundColor(appUiTint(color, '16')).borderRadius(AppRadius.full)
      .margin({ right: AppSpace.sm, bottom: AppSpace.sm })
  }

  @Builder private hostSummary() {
    Column() {
      Row() {
        Stack({ alignContent: Alignment.Center }) {
          MoonlightBrandIcon({ iconSize: AppSize.iconXl + AppSpace.sm, tint: appUiAccentInk(this.accentColor, this.pal().text) })
        }.width(66).height(66).borderRadius(AppRadius.xxl).backgroundColor(this.pal().surface)
        Column() {
          Text(this.host?.displayName || t('moonlight.moonlighthostaddflow.fce106', undefined, '未知主机', this.i18nRevision)).fontSize(AppType.title3.size).fontWeight(AppWeight.bold)
            .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.addressLabel()).fontSize(AppType.caption.size).fontColor(this.pal().text2)
            .fontFamily('monospace').margin({ top: AppSpace.xs })
          Text(this.host?.hostType === 'gamestream' ? 'NVIDIA GameStream' : 'Sunshine')
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: AppSpace.xxs })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.lg + 2 })
        Column() {
          Column().width(AppSpace.md).height(AppSpace.md).borderRadius(AppRadius.full).backgroundColor(this.pal().text3)
          Text(t('moonlight.moonlighthostdetailpage.ede6cc', undefined, '离线 / 未检测', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: AppSpace.xs })
        }.alignItems(HorizontalAlign.End).accessibilityGroup(true)
      }.width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        // These values change after returning from catalog refresh. ArkUI V1
        // freezes primitive @Builder arguments at their first render, so keep
        // the state-dependent chips in the owning builder.
        Text(this.cloudSelected ? t('moonlight.moonlighthostdetailpage.2d76d2', undefined, '此设备已开启云同步', this.i18nRevision) : t('moonlight.moonlighthostdetailpage.f7b539', undefined, '保存在本机', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(appUiAccentInk(this.accentColor, this.pal().text))
          .fontWeight(AppWeight.medium)
          .padding({ left: AppSpace.md + 1, right: AppSpace.md + 1, top: AppSpace.xs + 1, bottom: AppSpace.xs + 1 })
          .backgroundColor(appUiTint(this.accentColor, '16')).borderRadius(AppRadius.full)
          .margin({ right: AppSpace.sm, bottom: AppSpace.sm })
        Text(tp('moonlight.cached_app_count', this.items.length, undefined, '{count} 个缓存应用', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontWeight(AppWeight.medium)
          .padding({ left: AppSpace.md + 1, right: AppSpace.md + 1, top: AppSpace.xs + 1, bottom: AppSpace.xs + 1 })
          .backgroundColor(appUiTint(this.pal().text2, '16')).borderRadius(AppRadius.full)
          .margin({ right: AppSpace.sm, bottom: AppSpace.sm })
        this.chip(t('moonlight.moonlighthostdetailpage.f36823', undefined, '主机控制已接入', this.i18nRevision), this.pal().success)
      }.width('100%').margin({ top: AppSpace.xl })

      Text(t('moonlight.moonlighthostdetailpage.8d8174', undefined, '最近更新：', this.i18nRevision) + this.lastUpdateLabel()).fontSize(AppType.caption.size).fontColor(this.pal().text3)
        .width('100%').margin({ top: AppSpace.xs })
    }.width('100%').padding(AppSpace.xxl).backgroundColor(this.pal().card).borderRadius(AppRadius.xxxl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .shadow(appElevation(AppElevationLevel.LOW, this.theme !== 'light'))
  }

  @Builder private content() {
    Scroll() {
      Column() {
        this.hostSummary()
        Text(t('moonlight.moonlighthostdetailpage.309c0a', undefined, '快捷操作', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text3)
          .width('100%').margin({ top: AppSpace.xxl, bottom: AppSpace.md, left: AppSpace.sm })
        Grid() {
          GridItem() {
            this.quickAction({ icon: $r('sys.symbol.list_bullet'), title: t('moonlight.moonlighthostdetailpage.456202', undefined, '应用', this.i18nRevision), detail: t('moonlight.moonlighthostdetailpage.32d023', undefined, '刷新与启动应用', this.i18nRevision),
              enabled: true, danger: false, action: (): void => { void this.openCatalog(); } })
          }
          GridItem() {
            this.quickAction({ icon: $r('sys.symbol.square_and_pencil'), title: t('moonlight.moonlighthostdetailpage.1cd80f', undefined, '重命名', this.i18nRevision), detail: t('moonlight.moonlighthostdetailpage.61e6e6', undefined, '修改本地显示名称', this.i18nRevision),
              enabled: true, danger: false, action: (): void => { void this.beginRename(); } })
          }
          GridItem() {
            this.quickAction({ icon: $r('sys.symbol.gearshape_fill'), title: t('moonlight.moonlighthostdetailpage.7debf9', undefined, '设置', this.i18nRevision), detail: t('moonlight.moonlighthostdetailpage.01d234', undefined, 'Moonlight 专属设置', this.i18nRevision),
              enabled: true, danger: false, action: (): void => { void this.openSettings(); } })
          }
          if (this.paired) {
            GridItem() {
              this.quickAction({ icon: $r('sys.symbol.lock_open'), title: t('moonlight.moonlighthostdetailpage.3e9d06', undefined, '解除配对', this.i18nRevision), detail: t('moonlight.moonlighthostdetailpage.2897a0', undefined, '保留主机与应用配置', this.i18nRevision),
                enabled: true, danger: true, action: (): void => { void this.requestUnpair(); } })
            }
          }
          GridItem() {
            this.quickAction({ icon: $r('sys.symbol.ohos_trash'), title: t('moonlight.moonlighthostdetailpage.3755f5', undefined, '删除', this.i18nRevision), detail: t('moonlight.moonlighthostdetailpage.80d8f5', undefined, '删除主机及关联配置', this.i18nRevision),
              enabled: true, danger: true, action: (): void => { void this.requestDelete(); } })
          }
        }.columnsTemplate(this.breakpoint === 'sm' ? '1fr 1fr' : '1fr 1fr 1fr')
          .columnsGap(AppSpace.md + 1).rowsGap(AppSpace.md + 1).width('100%')

        if (this.showRenameEditor) {
          Column() {
            AppFormField({
              label: t('moonlight.moonlighthostdetailpage.724fdd', undefined, '本地显示名称', this.i18nRevision), value: this.renameValue, placeholder: t('moonlight.moonlighthostdetailpage.645a00', undefined, '输入主机名称', this.i18nRevision),
              onChange: (value: string): void => { this.renameValue = value; },
              onSubmit: (): void => {
                if (this.renameValue.trim().length > 0 && this.renameValue.trim().length <= 128) {
                  void this.saveRename();
                }
              }
            })
            Row({ space: AppSpace.lg }) {
              AppButton({
                label: t('moonlight.moonlightconnectstageoverlay.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
                onTap: (): void => { this.showRenameEditor = false; }
              }).layoutWeight(1)
              AppButton({
                label: t('moonlight.moonlighthostaddflow.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
                isEnabled: this.renameValue.trim().length > 0 && this.renameValue.trim().length <= 128,
                onTap: (): void => { void this.saveRename(); }
              }).layoutWeight(1)
            }.width('100%').margin({ top: AppSpace.lg })
          }.width('100%').padding(AppSpace.xl).backgroundColor(this.pal().card).borderRadius(AppRadius.xl + 2)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ top: AppSpace.lg })
            .transition(AppMotion.slideUpTransition(AppSpace.md))
        }

        Row() {
          Column() {
            Text(t('moonlight.moonlighthostdetailpage.ea8237', undefined, '应用目录', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
            Text(this.items.length === 0 ? t('moonlight.moonlighthostdetailpage.a36a68', undefined, '本地尚无目录缓存', this.i18nRevision) :
              t('moonlight.moonlighthostdetailpage.b4b123', undefined, '按主机分类，刷新失败不会清空旧目录', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
              .margin({ top: AppSpace.xs })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          AppButton({
            label: t('moonlight.moonlighthostdetailpage.ed2172', undefined, '查看全部', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.SM,
            onTap: (): void => { void this.openCatalog(); }
          })
        }.width('100%').margin({ top: AppSpace.xxxl, bottom: AppSpace.md + 2 })

        if (this.items.length === 0) {
          Column() {
            MoonlightBrandIcon({ iconSize: AppSize.iconXl + AppSpace.xxs, tint: this.pal().text3 })
            Text(t('moonlight.moonlighthostdetailpage.1199b1', undefined, '主机上线后刷新应用目录', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
              .margin({ top: AppSpace.md + 2 })
            Text(t('moonlight.moonlighthostdetailpage.ccfe72', undefined, '不会删除已有主机或应用配置', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
              .margin({ top: AppSpace.xs })
          }.width('100%').height(170).justifyContent(FlexAlign.Center)
            .backgroundColor(this.pal().card).borderRadius(AppRadius.xxl)
        } else {
          Column() {
            ForEach(this.items.slice(0, 4), (item: MoonlightCatalogItem): void => {
              Row() {
                Stack({ alignContent: Alignment.Center }) {
                  MoonlightBrandIcon({ iconSize: AppSize.iconMd + 2, tint: appUiAccentInk(this.accentColor, this.pal().text) })
                }.width(AppSize.minTouchTarget).height(AppSize.minTouchTarget).borderRadius(AppRadius.lg)
                  .backgroundColor(this.pal().surface)
                Column() {
                  Text(item.title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(item.available && !item.stale ? t('moonlight.moonlightappcatalogpage.e91365', undefined, '可用', this.i18nRevision) : t('moonlight.moonlighthostdetailpage.59051c', undefined, '缓存/当前不可用', this.i18nRevision))
                    .fontSize(AppType.caption.size)
                    .fontColor(item.available && !item.stale ? this.pal().success : this.pal().text3)
                    .margin({ top: AppSpace.xxs })
                }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md + 2 })
                SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs + 1).fontColor([this.pal().text3])
              }.width('100%').height(62).padding({ left: AppSpace.md + 2, right: AppSpace.lg })
                .accessibilityGroup(true)
              if (item.id !== this.items[Math.min(this.items.length, 4) - 1].id) {
                Divider().color(this.pal().divider).margin({ left: 64 })
              }
            }, (item: MoonlightCatalogItem): string => item.id + (item.available && !item.stale ? ':ok' : ':off'))
          }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.xxl)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
        }
      }.width('100%').constraintSize({ maxWidth: 1040 })
        .padding({ left: this.breakpoint === 'sm' ? AppSpace.xl + 2 : AppSpace.huge - 4,
          right: this.breakpoint === 'sm' ? AppSpace.xl + 2 : AppSpace.huge - 4, bottom: AppSpace.huge })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
  }

  private sheetOptions(onWillDismiss: (action: DismissSheetAction) => void,
    onDisappear: () => void): SheetOptions {
    // LARGE and as wide as the system gives a centred sheet: the catalog grid inside picks its columns from that.
    return {
      height: SheetSize.LARGE,
      preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
      dragBar: this.breakpoint === 'sm',
      backgroundColor: this.pal().sheetBg,
      blurStyle: BlurStyle.NONE,
      showClose: false,
      maskColor: this.pal().scrim,
      onWillDismiss: onWillDismiss,
      onDisappear: onDisappear
    };
  }

  build() {
    Column() {
      this.header()
      if (this.host === null) {
        Column() {
          if (this.loadCode === 'loading') {
            LoadingProgress().width(AppSize.spinnerLg).height(AppSize.spinnerLg)
              .color(appUiAccentInk(this.accentColor, this.pal().text))
          } else {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill')).fontSize(AppSize.iconXl + AppSpace.md + 2)
              .fontColor([this.pal().warning])
          }
          Text(this.loadCode === 'loading' ? t('moonlight.moonlighthostdetailpage.2209de', undefined, '正在读取本地主机', this.i18nRevision) : t('moonlight.moonlighthostdetailpage.16b952', undefined, '无法打开 Moonlight 主机', this.i18nRevision))
            .fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
            .margin({ top: AppSpace.lg + 2 })
          if (this.loadCode !== 'loading') {
            Text(this.loadCode).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily('monospace')
              .margin({ top: AppSpace.sm })
          }
          Row() {
            AppButton({
              label: t('moonlight.moonlightappcatalogpage.11d024', undefined, '返回', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
              onTap: (): void => { router.back(); }
            })
          }.width(160).margin({ top: AppSpace.xl + 2 })
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.host.locked === true && !this.sensitiveAccessGranted) {
        Column() {
          SymbolGlyph($r('sys.symbol.ohos_lock')).fontSize(AppSize.iconXl + AppSpace.md + 2)
            .fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
          Text(t('moonlight.moonlighthostdetailpage.52a804', undefined, '此 Moonlight 主机已锁定', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.bold)
            .fontColor(this.pal().text).margin({ top: AppSpace.lg + 2 })
          Text(t('moonlight.moonlighthostdetailpage.7ef91f', undefined, '验证身份后才会显示地址、应用目录和主机操作', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: AppSpace.sm })
          Row() {
            AppButton({
              label: this.sensitiveAccessChecking ? t('moonlight.moonlighthostaddflow.36a20a', undefined, '正在验证…', this.i18nRevision) : t('moonlight.moonlighthostdetailpage.2dde10', undefined, '验证身份', this.i18nRevision), kind: AppButtonKind.PRIMARY,
              stretch: true, isEnabled: !this.sensitiveAccessChecking, loading: this.sensitiveAccessChecking,
              onTap: (): void => { void this.ensureHostAccess(); }
            })
          }.width(160).margin({ top: AppSpace.xl + 2 })
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else {
        this.content()
      }
    }.width('100%').height('100%').backgroundColor(this.pal().bg)
      .bindSheet($$this.showCatalogSheet, this.catalogSheet(), this.sheetOptions(
        (action: DismissSheetAction): void => {
          if (!this.catalogDismissAllowed) { return; }
          this.showCatalogSheet = false;
          action.dismiss();
        },
        (): void => {
          this.catalogDismissAllowed = true;
          this.handleCatalogSheetDisappear();
        }))
      .bindSheet($$this.showSettingsSheet, this.settingsSheet(), this.sheetOptions(
        (action: DismissSheetAction): void => {
          if (!this.settingsDirty) { action.dismiss(); }
        },
        (): void => {
          this.showSettingsSheet = false;
          this.settingsDirty = false;
        }))
  }
}
