/**
 * VncSettingsPage — VNC 专属设置、主机和网关管理。
 *
 * 该页面不读取 HostSyncService、RemoteHost、RustDesk relay 或普通
 * usersettings。它只通过 VNC 自己的 service 访问 vncrecordv2 overlay。
 *
 * The VNC defaults themselves are edited in VncSettingsSheet (主设置页 → VNC); this page only lists hosts and links to
 * the gateway directory and the certificate trust manager. The old inline defaults and gateway forms were never shown
 * (VNC-014) and are gone.
 */
import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { VncSettingsService } from '../services/VncSettingsService';
import { VncHostService, VncHostView } from '../services/VncHostService';
import { VncGatewayService, VncGatewayView } from '../services/VncGatewayService';
import { VncTrustView } from '../services/VncTrustService';
import { VncHostValues } from '../services/VncModelPolicy';
import { Palette, AppTheme, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { VncAddFlow } from '../components/hostadd/VncAddFlow';
import { VncCertificateTrustManagerSheet } from '../components/VncCertificateTrustManagerSheet';
import { buildVncTrustDirectory, VncTrustDirectoryItem } from '../services/VncTrustEndpointDirectory';
import { SETTINGS_PANEL_DISMISS_TO_LEAF_OPEN_MS } from '../services/SettingsSheetRoutePolicy';
import { RemoteSessionConnectionIntent } from '../services/RemoteSessionConnectionIntent';
import { VncSessionCredentialHandoff } from '../services/VncSessionCredentialHandoff';
import { SecretPresentationStore } from '../services/SecretPresentationPolicy';
import { SecretEditMutationKind } from '../services/SecretEditMutationPolicy';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppIconButton, AppIconTone } from '../components/ui/AppIconButton';
import { AppNote } from '../components/ui/AppGroup';
import { appConfirm, appSheetOptions, appToast, AppToastKind } from '../components/ui/AppFeedback';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tp } from '../services/i18n/I18nService';

@Entry
@Component
export struct VncSettingsPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';

  @State hosts: VncHostView[] = [];
  @State gateways: VncGatewayView[] = [];
  @State showTrustManagerSheet: boolean = false;
  @State hostFlowVisible: boolean = false;
  @State hostFlowEditingId: string = '';
  @State hostFlowHost: VncHostView | null = null;
  @State pendingHostFlowConnectId: string = '';
  @State pendingHostFlowGatewayDirectory: boolean = false;
  @State revision: number = 0;

  private readonly settings: VncSettingsService = VncSettingsService.getInstance();
  private readonly hostService: VncHostService = VncHostService.getInstance();
  private readonly gatewayService: VncGatewayService = VncGatewayService.getInstance();
  private readonly secretPresentation: SecretPresentationStore = SecretPresentationStore.getInstance();
  private settingsUnsubscribe: (() => void) | null = null;
  private hostUnsubscribe: (() => void) | null = null;
  private gatewayUnsubscribe: (() => void) | null = null;
  private pageActive: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }

  private topSafeHeightVp(): number {
    return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH;
  }

  aboutToAppear(): void {
    this.pageActive = true;
    const context: common.Context = getContext(this) as common.Context;
    this.secretPresentation.init(context);
    this.settings.init(context);
    this.hostService.init(context);
    this.gatewayService.init(context);
    this.bindListeners();
    this.load();
  }

  onPageShow(): void { this.load(); }

  aboutToDisappear(): void {
    this.pageActive = false;
    if (this.settingsUnsubscribe) { this.settingsUnsubscribe(); this.settingsUnsubscribe = null; }
    if (this.hostUnsubscribe) { this.hostUnsubscribe(); this.hostUnsubscribe = null; }
    if (this.gatewayUnsubscribe) { this.gatewayUnsubscribe(); this.gatewayUnsubscribe = null; }
  }

  private bindListeners(): void {
    if (this.settingsUnsubscribe === null) {
      this.settingsUnsubscribe = this.settings.onChange((): void => {
        if (this.pageActive) { this.load(); }
      });
    }
    if (this.hostUnsubscribe === null) {
      this.hostUnsubscribe = this.hostService.onChange((): void => {
        if (this.pageActive) { this.loadHosts(); }
      });
    }
    if (this.gatewayUnsubscribe === null) {
      this.gatewayUnsubscribe = this.gatewayService.onChange((): void => {
        if (this.pageActive) { this.loadGateways(); }
      });
    }
  }

  private load(): void {
    this.loadHosts();
    this.loadGateways();
  }

  private loadHosts(): void {
    // Mac 高性能 hosts belong to their own Pro entry (host list and its editor), not to VNC settings.
    this.hosts = this.hostService.list().filter((host: VncHostView): boolean => host.connectionMode !== 'apple_hp');
    this.revision += 1;
  }

  private loadGateways(): void {
    this.gateways = this.gatewayService.list();
    this.revision += 1;
  }

  private deleteHost(host: VncHostView): void {
    void appConfirm({
      title: t('vnc.vncsettingspage.7710ea', undefined, '删除 VNC 主机', this.i18nRevision), message: t('vnc.vncsettingspage.017540', undefined, '确定删除「', this.i18nRevision) + host.label + t('vnc.vncsettingspage.861fc1', undefined, '」吗？已保存的密码也会一起删除。', this.i18nRevision),
      confirmLabel: t('vnc.vncsettingspage.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      if (this.hostService.remove(host.id)) {
        this.loadHosts();
      } else {
        appToast(t('vnc.vncsettingspage.wp5_delete_failed', undefined, '删除 VNC 主机失败，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
      }
    });
  }

  private connectHost(host: VncHostView): void {
    this.openVncSession(host);
  }

  private openVncSession(host: VncHostView): void {
    // The settings page is not an authentication owner on any device class.
    // HostList owns lock, certificate and password preflight before either
    // Phone/Pad navigation or PC independent-window staging can begin.
    if (!RemoteSessionConnectionIntent.getInstance().put('vnc', host.id)) {
      appToast(t('vnc.vncsettingspage.72915e', undefined, 'VNC 连接请求无效，请重新选择主机', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    void router.back();
  }

  private openHostFlow(host: VncHostView | null = null): void {
    this.hostFlowHost = host;
    this.hostFlowEditingId = host === null ? '' : host.id;
    this.pendingHostFlowConnectId = '';
    this.pendingHostFlowGatewayDirectory = false;
    this.hostFlowVisible = true;
  }

  private saveHostFromFlow(values: VncHostValues, password: string, connectNow: boolean,
    plainStorageConfirmed: boolean = false,
    passwordMutation: SecretEditMutationKind = 'keep'): void {
    if (!this.hostService.isReady()) {
      appToast(t('vnc.vncsettingspage.49f363', undefined, 'VNC 数据还在准备，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const result = this.hostService.save(values, this.hostFlowEditingId, password,
      plainStorageConfirmed, passwordMutation);
    if (!result.ok) {
      appToast(result.message || t('vnc.vncsettingspage.a9b624', undefined, 'VNC 主机保存失败', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    if (connectNow && !values.rememberPassword && password.length > 0) {
      VncSessionCredentialHandoff.getInstance().put(
        this.hostService.currentUserId(), result.id, password);
    }
    this.pendingHostFlowConnectId = connectNow ? result.id : '';
    appToast(connectNow ? t('vnc.vncsettingspage.3d0eed', undefined, 'VNC 主机已保存，正在准备连接', this.i18nRevision) :
      (this.hostFlowEditingId === '' ? t('vnc.vncsettingspage.7e5c13', undefined, 'VNC 主机已保存', this.i18nRevision) : t('vnc.vncsettingspage.c98b6e', undefined, 'VNC 主机已更新', this.i18nRevision)), AppToastKind.SUCCESS);
    this.hostFlowVisible = false;
  }

  private finishHostFlowDismiss(): void {
    const pendingId: string = this.pendingHostFlowConnectId;
    const openGatewayDirectory: boolean = this.pendingHostFlowGatewayDirectory;
    this.pendingHostFlowConnectId = '';
    this.pendingHostFlowGatewayDirectory = false;
    this.hostFlowVisible = false;
    this.hostFlowEditingId = '';
    this.hostFlowHost = null;
    this.loadHosts();
    if (pendingId !== '') { this.connectHostById(pendingId); }
    if (openGatewayDirectory) {
      setTimeout((): void => {
        if (this.pageActive) { this.openGatewayDirectory(); }
      }, SETTINGS_PANEL_DISMISS_TO_LEAF_OPEN_MS);
    }
  }

  private connectHostById(id: string): void {
    const host: VncHostView | null = this.hostService.find(id);
    if (host !== null) { this.connectHost(host); }
  }

  private openGatewayDirectory(): void {
    router.replaceUrl({
      url: 'pages/HostListPage',
      params: { openVncGateway: true, vncRelayRequestId: Date.now().toString() }
    });
  }

  @Builder private hostFlowContent() {
    VncAddFlow({
      gateways: this.gatewayService.list(),
      initialHost: this.hostFlowHost,
      editingId: this.hostFlowEditingId,
      onBackToProtocols: (): void => { this.hostFlowVisible = false; },
      onClose: (): void => { this.hostFlowVisible = false; },
      onOpenSettings: (): void => {
        this.hostFlowVisible = false;
        this.pendingHostFlowGatewayDirectory = true;
      },
      onSave: (values: VncHostValues, password: string, connectNow: boolean,
        plainStorageConfirmed: boolean, passwordMutation: SecretEditMutationKind): void => {
        this.saveHostFromFlow(values, password, connectNow, plainStorageConfirmed,
          passwordMutation);
      }
    })
  }

  @Builder private header() {
    Row({ space: AppSpace.md }) {
      AppIconButton({ symbol: $r('sys.symbol.chevron_left'), label: t('vnc.vncsheetscaffold.11d024', undefined, '返回', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.minTouchTarget, onTap: (): void => { router.back(); } })
      Text(t('vnc.vncsettingspage.d6cfee', undefined, 'VNC 数据管理', this.i18nRevision)).fontSize(AppType.title2.size).lineHeight(AppType.title2.lineHeight)
        .fontWeight(AppWeight.bold).fontColor(this.pal().text).fontFamily(this.font()).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').padding({
      top: this.topSafeHeightVp() + AppSpace.md, left: AppSpace.xl, right: AppSpace.xl, bottom: AppSpace.md
    })
  }

  @Builder private cardTitle(title: string, subtitle: string) {
    Column({ space: AppSpace.xs }) {
      Text(title).fontSize(AppType.headline.size).lineHeight(AppType.headline.lineHeight)
        .fontWeight(AppWeight.semibold).fontColor(this.pal().text).fontFamily(this.font())
      Text(subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.pal().text2).fontFamily(this.font())
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ bottom: AppSpace.lg })
  }

  @Builder private hostCard(host: VncHostView) {
    Column({ space: AppSpace.md }) {
      Row({ space: AppSpace.md }) {
        Column({ space: AppSpace.xxs }) {
          Text(host.label).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
            .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(this.font())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(host.host + ':' + host.port.toString() + ' · ' + host.transport)
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(host.passwordConfigured ? t('vnc.vncsettingspage.dd47d5', undefined, '密码已保存', this.i18nRevision) : t('vnc.vncsettingspage.eb0094', undefined, '未设置密码', this.i18nRevision)).fontSize(AppType.caption.size)
          .fontColor(host.passwordConfigured ? this.pal().success : this.pal().text3)
      }.width('100%')
      Row({ space: AppSpace.md }) {
        AppButton({ label: t('vnc.vncsettingspage.3755f5', undefined, '删除', this.i18nRevision), kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM,
          a11yLabel: t('vnc.vncsettingspage.b0228f', undefined, '删除 ', this.i18nRevision) + host.label, onTap: (): void => { this.deleteHost(host); } })
        Blank()
        AppButton({ label: t('vnc.vncsettingspage.a7f814', undefined, '编辑', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
          a11yLabel: t('vnc.vncsettingspage.fda22a', undefined, '编辑 ', this.i18nRevision) + host.label, onTap: (): void => { this.openHostFlow(host); } })
        AppButton({ label: t('vnc.vncsettingspage.7328de', undefined, '连接', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.SM,
          a11yLabel: t('vnc.vncsettingspage.be8aec', undefined, '连接 ', this.i18nRevision) + host.label, onTap: (): void => { this.connectHost(host); } })
      }.width('100%')
    }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
      .margin({ bottom: AppSpace.md })
  }

  @Builder private hostCardSection() {
    Column() {
      Row({ space: AppSpace.md }) {
        Text(t('vnc.vnccertificatetrustmanagersh.210c40', undefined, 'VNC 主机', this.i18nRevision)).fontSize(AppType.headline.size).lineHeight(AppType.headline.lineHeight)
          .fontWeight(AppWeight.semibold).fontColor(this.pal().text).fontFamily(this.font()).layoutWeight(1)
        AppButton({ label: t('vnc.vncsettingspage.94191c', undefined, '添加', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
          symbol: $r('sys.symbol.plus'), a11yLabel: t('vnc.vncaddflow.92251c', undefined, '添加 VNC 主机', this.i18nRevision), onTap: (): void => { this.openHostFlow(); } })
      }.width('100%').margin({ bottom: AppSpace.lg })
      Text(t('vnc.vncsettingspage.393714', undefined, 'VNC 主机的密码、显示偏好和连接方式不与其他协议共用。', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight)
        .width('100%').margin({ bottom: AppSpace.lg })
      if (this.hosts.length === 0) {
        Column({ space: AppSpace.lg }) {
          SymbolGlyph($r('sys.symbol.display')).fontSize(AppSize.iconXl).fontColor([this.pal().text3])
            .accessibilityLevel('no')
          Text(t('vnc.vncsettingspage.74cd84', undefined, '还没有 VNC 主机', this.i18nRevision)).fontSize(AppType.footnote.size)
            .lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2).textAlign(TextAlign.Center)
        }.width('100%').padding({ top: AppSpace.md, bottom: AppSpace.md })
      } else {
        ForEach(this.hosts, (host: VncHostView) => { this.hostCard(host); },
          (host: VncHostView): string => host.id + ':' + this.revision.toString())
      }
    }.width('100%').padding(AppSpace.cardPadding).borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  @Builder private gatewayDirectorySection() {
    Column() {
      this.cardTitle('VNC Gateway', t('vnc.vncsettingspage.19291d', undefined, 'VNC 网关在「中继服务器」页统一管理', this.i18nRevision))
      Text(this.gateways.length === 0 ? t('vnc.vncsettingspage.966f6e', undefined, '暂无 VNC 网关', this.i18nRevision) :
        t('vnc.vncsettingspage.b49934', undefined, '当前有 ', this.i18nRevision) + tp('vnc.gateway_count_note', this.gateways.length, undefined, '{count} 个 VNC 网关，与 RustDesk 中继分开管理', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight)
        .width('100%').margin({ bottom: AppSpace.lg })
      AppButton({ label: t('vnc.vncsettingspage.f617b2', undefined, '前往中继服务器', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
        onTap: (): void => { this.openGatewayDirectory(); } })
    }.width('100%').padding(AppSpace.cardPadding).borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  private openTrustManager(): void {
    this.showTrustManagerSheet = true;
  }

  private recheckTrust(trust: VncTrustView, selectedHostId: string): void {
    const directory: VncTrustDirectoryItem[] = buildVncTrustDirectory([trust], this.hostService.list(), this.gatewayService.list());
    const directoryItem: VncTrustDirectoryItem | undefined = directory[0];
    if (directoryItem === undefined || directoryItem.selectedHostId === '' ||
      directoryItem.selectedHostId !== selectedHostId || directoryItem.status !== 'current') {
      appToast(t('vnc.vncsettingspage.3dcd03', undefined, 'VNC 地址已变化或无法唯一定位，请从当前主机重新检查', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const host: VncHostView | null = this.hostService.find(selectedHostId);
    if (host === null) {
      appToast(t('vnc.vncsettingspage.400b19', undefined, '找不到当前账号下的 VNC 地址，请先确认主机或网关仍存在', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.showTrustManagerSheet = false;
    setTimeout((): void => {
      if (this.pageActive) {
        this.connectHost(host);
      }
    }, 360);
  }

  @Builder private trustCardSection() {
    Column() {
      this.cardTitle(t('vnc.vnccertificatetrustmanagersh.642747', undefined, 'VNC TLS 证书信任', this.i18nRevision), t('vnc.vncsettingspage.e0d0f7', undefined, '统一在数据安全中查看、忘记和重新检查', this.i18nRevision))
      Text(t('vnc.vncsettingspage.9b24e4', undefined, '主机与网关的信任记录按地址分别保存；从云端恢复的只是待确认记录，本机的确认状态不会上传。', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight)
        .width('100%').margin({ bottom: AppSpace.lg })
      AppButton({ label: t('vnc.vncsettingssheet.65c283', undefined, '打开 VNC TLS 证书信任管理', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
        onTap: (): void => { this.openTrustManager(); } })
    }.width('100%').padding(AppSpace.cardPadding).borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: AppSpace.sectionGap }) {
          AppNote({ pal: this.pal(), text: t('vnc.vncsettingspage.b87a87', undefined, 'VNC 主机、网关与信任记录在这里单独管理；默认设置请从主设置页的 VNC 分组进入。', this.i18nRevision) })
          this.hostCardSection()
          this.gatewayDirectorySection()
          this.trustCardSection()
          Text(t('vnc.vncsettingspage.345277', undefined, '首次连接的 TLS/VeNCrypt 指纹必须由你确认；从云端恢复的记录不会自动变成信任。', this.i18nRevision))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
            .fontFamily(this.font()).width('100%')
            .padding({ left: AppSpace.xs, right: AppSpace.xs, bottom: AppSpace.xxl })
        }.width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, bottom: AppSpace.xxxl })
      }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
      // One sheet per node: bound beside the host flow on the Column, the closed one dismissed the other.
      .bindSheet($$this.showTrustManagerSheet, this.trustManagerSheet(), appSheetOptions(this.pal(), this.breakpoint, {
        onDisappear: (): void => { this.showTrustManagerSheet = false; }
      }))
    }.width('100%').height('100%').backgroundColor(this.pal().bg)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .bindSheet($$this.hostFlowVisible, this.hostFlowContent(), appSheetOptions(this.pal(), this.breakpoint, {
        keyboardAvoidMode: SheetKeyboardAvoidMode.RESIZE_ONLY,
        onDisappear: (): void => { this.finishHostFlowDismiss(); }
      }))
  }

  @Builder private trustManagerSheet() {
    VncCertificateTrustManagerSheet({
      onClose: (): void => { this.showTrustManagerSheet = false; },
      onRecheck: (trust: VncTrustView, hostId: string): void => { this.recheckTrust(trust, hostId); }
    })
  }
}
