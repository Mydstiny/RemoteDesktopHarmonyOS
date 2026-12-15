import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppChoiceRow } from '../ui/AppChoiceRow';
import { AppFormField } from '../ui/AppFormField';
import { AppGroup, AppGroupDivider } from '../ui/AppGroup';
import { AppSettingsActionRow } from '../AppSettingsActionRow';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { HostAddHeader } from './HostAddHeader';
import { HostAddWindowHeight } from './HostAddWindowHeight';
import { resolveHostAddBodyMaxHeight } from '../../services/HostAddSheetLayoutPolicy';
import { RemoteHost } from '../../model/RemoteHost';
import { RustDeskRelayConfig } from '../../model/RustDeskRelayConfig';
import { DiscoveredRustDeskPeer } from '../../services/RustDeskLanDiscoveryService';
import { RustDeskTargetDevice } from '../../services/RemoteOrientationPolicy';
import {
  cloneRustDeskHostAddDraft,
  RustDeskHostAddDraft
} from '../../services/RustDeskHostAddHandoff';
import {
  EndpointAddressResult,
  endpointTransportHost,
  parseEndpointFields,
  parseEndpointPortText
} from '../../services/EndpointAddressPolicy';
import { rustDeskAddControlIdError } from '../../services/RustDeskHostConfigPolicy';
import { rustDeskTransportLabel } from '../../services/RustDeskTransportEndpointPolicy';

import { t, tp, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** By-reference builder argument, so a caption follows the state it is built from. */
interface CaptionText { text: string }

@Component
export struct RustDeskAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop relays: RustDeskRelayConfig[] = [];
  @Prop lanScanning: boolean = false;
  @Prop lanPeers: DiscoveredRustDeskPeer[] = [];
  @Prop defaultDirectPort: number = 21118;
  @Prop initialDraft: RustDeskHostAddDraft | null = null;
  @Prop @Watch('onInitialDraftChanged')
  initialDraftRevision: number = 0;
  onBackToProtocols: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** Whether anything differs from how the flow opened. */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onStartLanScan: () => void = (): void => {};
  onManageRelays: (draft: RustDeskHostAddDraft) => void =
    (_draft: RustDeskHostAddDraft): void => {};
  onOpenTotpBinding: (draft: RustDeskHostAddDraft) => void =
    (_draft: RustDeskHostAddDraft): void => {};
  onSave: (host: RemoteHost, connectNow: boolean) => void =
    (_host: RemoteHost, _connectNow: boolean): void => {};
  /** A RustDesk ID typed elsewhere (精简设置's quick connect, a received share): the flow opens in ID mode with it. */
  prefillId: string = '';
  @State step: number = 1;
  @State @Watch('reportDirty') direct: boolean = false;
  @State @Watch('reportDirty') useLan: boolean = false;
  @State @Watch('reportDirty') selectedLanPeerId: string = '';
  @State lanAddressMode: string = '';
  @State @Watch('reportDirty') label: string = '';
  /** The name the last LAN pick filled in (a typed name is not overwritten by the next pick). */
  private lanAutoLabel: string = '';
  @State @Watch('reportDirty') controlId: string = '';
  @State @Watch('reportDirty') directHost: string = '';
  @State @Watch('reportDirty') directPortText: string = '21118';
  @State @Watch('reportDirty') relayId: string = '';
  @State @Watch('reportDirty') password: string = '';
  @State @Watch('reportDirty') passwordMode: number = 0;
  @State @Watch('reportDirty') totpEntryId: string = '';
  @State totpAutoSubmit: boolean = false;
  @State errorText: string = '';
  /** A save the page could not complete: its reason shows in the form as well as in the toast. */
  @Prop @Watch('onSaveError') saveError: string = '';
  @Prop @Watch('onSaveError') saveErrorRevision: number = 0;
  @State @Watch('reportDirty') targetDevice: RustDeskTargetDevice = 'computer';
  @State phoneChoiceVersion: number = 0;
  @State @Watch('reportDirty') adaptiveOrientation: boolean = false;
  /** A save handed to the page: both save buttons show it until the page answers (or a few seconds pass). */
  @State saving: boolean = false;
  /** Pinned layout: the window height and the measured header and action bar bound the scrolling middle. */
  @State private windowHeightVp: number = 0;
  @State private headerHeightVp: number = 0;
  @State private footerHeightVp: number = 0;
  private readonly windowHeight: HostAddWindowHeight = new HostAddWindowHeight();
  private savingTimer: number = -1;

  aboutToAppear(): void {
    this.windowHeight.start(this.getUIContext(), (heightVp: number): void => { this.windowHeightVp = heightVp; });
    this.directPortText = this.defaultDirectPort.toString();
    // A draft resumed after 管理中继 is still unsaved: compare with the empty form, not with the draft.
    this.draftBaseline = this.draftSnapshot();
    if (this.initialDraft !== null) {
      this.applyDraft(this.initialDraft);
    } else if (this.prefillId !== '') {
      this.direct = false;
      this.useLan = false;
      this.controlId = this.prefillId;
    }
  }

  private draftSnapshot(): string {
    // Typed fields only: pick-one choices (relay or direct, relay, LAN result, password kind, 2FA entry, target device,
    // orientation) are left out, so a slider tapped on its own loses nothing worth a question.
    return JSON.stringify([this.label, this.controlId, this.directHost, this.directPortText, this.password]);
  }
  private onSaveError(): void {
    this.stopSaving();
    if (this.saveError !== '') { this.errorText = this.saveError; }
  }

  aboutToDisappear(): void { this.stopSaving(); this.windowHeight.stop(); }

  private stopSaving(): void {
    if (this.savingTimer >= 0) { clearTimeout(this.savingTimer); this.savingTimer = -1; }
    this.saving = false;
  }

  /** Hand a built host to the page; a second tap while it is saving does nothing. */
  private save(connectNow: boolean): void {
    if (this.saving) { return; }
    const host = this.buildHost();
    if (host) {
      this.saving = true;
      this.savingTimer = setTimeout((): void => { this.savingTimer = -1; this.saving = false; }, 4000);
      this.onSave(host, connectNow);
    }
  }

  /** Steps slide sideways: step 1 sits to the left of step 2. */
  private goToStep(step: number): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => { this.step = step; });
  }

  private stepTransition(offset: number): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.quick, curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ x: offset }).animation({ curve: AppMotion.springStandard() }));
  }

  private selectTarget(target: RustDeskTargetDevice): void {
    this.targetDevice = target;
    this.phoneChoiceVersion = target === 'phone' ? 1 : 0;
    if (target === 'computer') { this.adaptiveOrientation = false; }
  }

  private selectManualAddress(): void {
    this.useLan = false; this.selectedLanPeerId = ''; this.lanAddressMode = '';
  }

  /** 局域网搜索: picking it (or 重试搜索) clears the last pick and scans again. */
  private startLanSearch(): void {
    this.useLan = true; this.selectedLanPeerId = ''; this.lanAddressMode = ''; this.onStartLanScan();
  }

  /** The empty form; a difference is unsaved input (the page asks before throwing it away). */
  private draftBaseline: string = '';
  private draftDirty: boolean = false;

  private reportDirty(): void {
    if (this.draftBaseline === '') { return; }
    const dirty: boolean = this.draftSnapshot() !== this.draftBaseline;
    if (dirty !== this.draftDirty) {
      this.draftDirty = dirty;
      this.onDirtyChange(dirty);
    }
  }

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private onInitialDraftChanged(): void {
    if (this.initialDraft !== null) {
      this.applyDraft(this.initialDraft);
    }
  }

  private applyDraft(source: RustDeskHostAddDraft): void {
    const draft: RustDeskHostAddDraft =
      cloneRustDeskHostAddDraft(source);
    this.step = draft.step;
    this.direct = draft.direct;
    this.useLan = draft.useLan;
    this.selectedLanPeerId = draft.selectedLanPeerId;
    this.lanAddressMode = draft.lanAddressMode;
    this.label = draft.label;
    this.controlId = draft.controlId;
    this.directHost = draft.directHost;
    this.directPortText = draft.directPortText;
    this.relayId = draft.relayId;
    this.password = draft.password;
    this.passwordMode = draft.passwordMode;
    this.totpEntryId = draft.totpEntryId;
    this.totpAutoSubmit = draft.totpAutoSubmit && draft.totpEntryId !== '';
    this.targetDevice = draft.targetDevice;
    this.phoneChoiceVersion = draft.phoneChoiceVersion;
    this.adaptiveOrientation = draft.adaptiveOrientation;
    this.errorText = '';
  }

  private currentDraft(): RustDeskHostAddDraft {
    const draft = new RustDeskHostAddDraft();
    draft.step = this.step;
    draft.direct = this.direct;
    draft.useLan = this.useLan;
    draft.selectedLanPeerId = this.selectedLanPeerId;
    draft.lanAddressMode = this.lanAddressMode;
    draft.label = this.label;
    draft.controlId = this.controlId;
    draft.directHost = this.directHost;
    draft.directPortText = this.directPortText;
    draft.relayId = this.relayId;
    draft.password = this.password;
    draft.passwordMode = this.passwordMode;
    draft.totpEntryId = this.totpEntryId;
    draft.totpAutoSubmit = this.totpAutoSubmit && this.totpEntryId !== '';
    draft.targetDevice = this.targetDevice;
    draft.phoneChoiceVersion = this.phoneChoiceVersion;
    draft.adaptiveOrientation = this.adaptiveOrientation;
    return draft;
  }

  private manageRelays(): void {
    this.errorText = '';
    this.onManageRelays(this.currentDraft());
  }

  private selectedRelay(): RustDeskRelayConfig | undefined {
    return this.relays.find((relay: RustDeskRelayConfig): boolean => relay.id === this.relayId);
  }

  private parsedDirectEndpoint(): EndpointAddressResult {
    return parseEndpointFields(this.directHost, parseEndpointPortText(this.directPortText));
  }

  private buildHost(): RemoteHost | null {
    const directEndpoint: EndpointAddressResult = this.parsedDirectEndpoint();
    if (this.label.trim() === '') { this.errorText = t('rustdesk.rustdeskaddflow.a228ca', undefined, '请输入主机名称', this.i18nRevision); return null; }
    const controlIdError: string = rustDeskAddControlIdError(
      this.direct, this.useLan, this.controlId);
    if (controlIdError !== '') { this.errorText = controlIdError; return null; }
    if (this.direct && !directEndpoint.ok) {
      this.errorText = directEndpoint.error === 'invalid_port' ? t('rustdesk.rustdeskaddflow.8f1a75', undefined, '端口必须在 1-65535 之间', this.i18nRevision) :
        t('rustdesk.rustdeskaddflow.1d564b', undefined, '请输入有效的直连域名、IPv4 或 IPv6 地址', this.i18nRevision);
      return null;
    }
    if (this.direct && directEndpoint.endpoint.scope !== '') {
      this.errorText = t('rustdesk.rustdeskaddflow.3cfdcd', undefined, 'RustDesk 链路本地 IPv6 尚未完成网卡作用域验证，请先使用全局 IPv6 地址', this.i18nRevision);
      return null;
    }
    if (this.direct && this.password === '') { this.errorText = t('rustdesk.rustdeskaddflow.7eac8f', undefined, '直连只支持设备密码，请输入密码', this.i18nRevision); return null; }
    if (this.direct && this.useLan && this.lanAddressMode !== 'static' &&
      this.lanAddressMode !== 'dynamic') {
      this.errorText = t('rustdesk.rustdeskaddflow.9ce7dd', undefined, '请选择静态 IP 或动态 IP 策略', this.i18nRevision); return null;
    }
    if (this.direct && this.useLan &&
      this.controlId.trim() !== this.selectedLanPeerId.trim()) {
      this.errorText = t('rustdesk.rustdeskaddflow.d8b55a', undefined, '局域网设备身份已变化，请返回并重新选择', this.i18nRevision); return null;
    }
    const relay: RustDeskRelayConfig | undefined = this.selectedRelay();
    if (!this.direct && relay === undefined) { this.errorText = t('rustdesk.rustdeskaddflow.271f49', undefined, '请选择中继服务器', this.i18nRevision); return null; }
    const host = new RemoteHost();
    host.id = RemoteHost.generateId(); host.protocol = 'rustdesk'; host.label = this.label.trim();
    host.customHostname = this.controlId.trim(); host.password = this.password;
    host.rustdeskPasswordMode = this.passwordMode; host.rustdeskAuthMode = 'password';
    host.rustdeskTotpEntryId = this.totpEntryId;
    host.rustdeskTotpAutoSubmit = this.totpAutoSubmit && this.totpEntryId !== '';
    host.rustdeskDirectEnabled = this.direct;
    host.rustdeskTargetDevice = this.targetDevice;
    host.rustdeskPhoneChoiceVersion = this.targetDevice === 'phone' && this.phoneChoiceVersion === 1 ? 1 : 0;
    host.rustdeskAdaptiveOrientation = this.targetDevice === 'phone' && this.adaptiveOrientation;
    if (this.direct) {
      const canonicalHost: string = endpointTransportHost(directEndpoint.endpoint);
      const port: number = directEndpoint.endpoint.port;
      host.host = canonicalHost; host.port = port;
      host.rustdeskDirectHost = canonicalHost; host.rustdeskDirectPort = port; host.rustdeskRelayId = '';
      if (this.useLan) {
        host.lanAddressMode = this.lanAddressMode === 'dynamic' ? 'dynamic' : 'static';
        host.lanDiscoveryIdentity = this.selectedLanPeerId.trim();
        host.lanLastResolvedAt = Date.now();
      }
    } else if (relay !== undefined) {
      host.host = relay.idServer; host.port = relay.idServerPort; host.rustdeskRelayId = relay.id;
      host.rustdeskDirectHost = ''; host.rustdeskDirectPort = this.defaultDirectPort;
    }
    return host;
  }


  @Builder private sectionTitle(title: string) {
    Text(title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
      .width('100%').padding({ left: AppSpace.xs })
  }

  @Builder private caption($$: CaptionText) {
    Text($$.text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
      .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
  }

  @Builder private header() {
    HostAddHeader({ title: t('rustdesk.rustdeskaddflow.838c40', undefined, '添加 RustDesk 主机', this.i18nRevision), step: this.step, steps: 2,
      stepName: this.step === 1 ? t('rustdesk.rustdeskaddflow.10b501', undefined, '连接模式', this.i18nRevision) : t('rustdesk.rustdeskaddflow.8b67ce', undefined, '主机与认证', this.i18nRevision),
      backLabel: this.step === 1 ? t('rustdesk.rustdeskaddflow.963978', undefined, '返回协议选择', this.i18nRevision) : t('rustdesk.rustdeskaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision),
      onBack: (): void => { if (this.step === 1) { this.onBackToProtocols(); } else { this.goToStep(this.step - 1); } },
      onClose: (): void => { this.onClose(); } })
  }

  @Builder private modeChoice() {
    Column({ space: AppSpace.sm }) {
      SlidingSegment({
        labels: [t('rustdesk.rustdeskaddflow.4c0bd6', undefined, '中继连接', this.i18nRevision), t('rustdesk.rustdeskaddflow.5e40e6', undefined, '虚拟组网或局域网', this.i18nRevision)],
        selected: this.direct ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT,
        a11yPrefix: t('rustdesk.rustdeskaddflow.10b501', undefined, '连接模式', this.i18nRevision),
        onSelect: (index: number): void => { this.direct = index === 1; }
      })
      this.caption({ text: this.direct ? t('rustdesk.rustdeskaddflow.6275e2', undefined, 'IP 地址或域名 + 端口', this.i18nRevision) : t('rustdesk.rustdeskaddflow.b6329f', undefined, '通过已配置服务器连接', this.i18nRevision) })
    }.width('100%')
  }

  @Builder private targetChoice() {
    Column({ space: AppSpace.sm }) {
      this.sectionTitle(t('rustdesk.rustdeskaddflow.317d8a', undefined, '控制目标', this.i18nRevision))
      SlidingSegment({
        labels: [t('rustdesk.rustdeskaddflow.638a8d', undefined, '控制电脑', this.i18nRevision), t('rustdesk.rustdeskaddflow.cf9f97', undefined, '控制手机', this.i18nRevision)],
        selected: this.targetDevice === 'phone' ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT,
        a11yPrefix: t('rustdesk.rustdeskaddflow.317d8a', undefined, '控制目标', this.i18nRevision),
        onSelect: (index: number): void => { this.selectTarget(index === 1 ? 'phone' : 'computer'); }
      })
      this.caption({ text: this.targetDevice === 'phone' ? t('rustdesk.rustdeskaddflow.146371', undefined, 'Android / iPhone / 平板', this.i18nRevision) : 'Windows / macOS / Linux' })
    }.width('100%')
  }

  @Builder private addressPolicyChoice() {
    Column({ space: AppSpace.sm }) {
      this.sectionTitle(t('rustdesk.rustdeskaddflow.542814', undefined, '局域网地址策略（必选）', this.i18nRevision))
      // Nothing is chosen until the user picks: the pill waits off the track's left edge, clipped.
      Column() {
        SlidingSegment({
          labels: [t('rustdesk.rustdeskaddflow.d3b0f9', undefined, '静态 IP', this.i18nRevision), t('rustdesk.rustdeskaddflow.0afec3', undefined, '动态 IP', this.i18nRevision)],
          selected: this.lanAddressMode === 'static' ? 0 : (this.lanAddressMode === 'dynamic' ? 1 : -1),
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('rustdesk.rustdeskaddflow.63a19e', undefined, '局域网地址策略', this.i18nRevision),
          onSelect: (index: number): void => {
            this.lanAddressMode = index === 1 ? 'dynamic' : 'static'; this.errorText = '';
          }
        })
      }.width('100%').borderRadius(AppRadius.full).clip(true)
      if (this.lanAddressMode === 'static') {
        this.caption({ text: t('rustdesk.rustdeskaddflow.29b56e', undefined, '按当前地址保存；正常参与云同步，不自动改地址', this.i18nRevision) })
      } else if (this.lanAddressMode === 'dynamic') {
        this.caption({ text: t('rustdesk.rustdeskaddflow.69a546', undefined, '仅保存在本机；连接前按 RustDesk ID 自动更新 IP', this.i18nRevision) })
      } else {
        this.caption({ text: t('rustdesk.rustdeskaddflow.18ef7f', undefined, '静态 IP：按当前地址保存；正常参与云同步，不自动改地址', this.i18nRevision) })
        this.caption({ text: t('rustdesk.rustdeskaddflow.782ba8', undefined, '动态 IP：仅保存在本机；连接前按 RustDesk ID 自动更新 IP', this.i18nRevision) })
      }
    }.width('100%')
  }

  private relayDetail(relay: RustDeskRelayConfig): string {
    return relay.relayServer.trim() === '' ? t('rustdesk.rustdeskaddflow.10ea50', undefined, '中继：由 ID 服务器自动分配', this.i18nRevision) :
      rustDeskTransportLabel(relay.relayServer.trim(), relay.relayPort);
  }

  @Builder private relayChoice() {
    if (this.relays.length === 0) {
      Column({ space: AppSpace.lg }) {
        Text(t('rustdesk.rustdeskaddflow.b9055c', undefined, '还没有中继服务器，请先到中继目录添加。', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text2)
          .width('100%').textAlign(TextAlign.Center)
        AppButton({ label: t('rustdesk.rustdeskaddflow.703da7', undefined, '前往中继目录', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
          onTap: (): void => { this.manageRelays(); } })
      }.width('100%').padding(AppSpace.xl).borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
      .transition(AppMotion.fadeTransition())
    } else {
      Column({ space: AppSpace.md }) {
        ForEach(this.relays, (relay: RustDeskRelayConfig) => {
          Column() {
            AppChoiceRow({ title: relay.displayName(), detail: this.relayDetail(relay), carded: true,
              selected: this.relayId === relay.id,
              onTap: (): void => { this.relayId = relay.id; } })
          }.width('100%').transition(AppMotion.fadeTransition())
        }, (relay: RustDeskRelayConfig): string => relay.id + ':' + relay.updatedAt.toString())
        AppButton({ label: t('rustdesk.rustdeskaddflow.427a95', undefined, '管理中继服务器', this.i18nRevision), kind: AppButtonKind.TEXT, symbol: $r('sys.symbol.gearshape_fill'),
          onTap: (): void => { this.manageRelays(); } })
      }.width('100%').alignItems(HorizontalAlign.Start).transition(AppMotion.fadeTransition())
    }
  }

  @Builder private directChoice() {
    Column({ space: AppSpace.lg }) {
      AppBanner({ kind: AppBannerKind.WARNING, message: t('rustdesk.rustdeskaddflow.097c9f', undefined, '直连仅支持设备密码，不能请求被控端批准。', this.i18nRevision) })
      SlidingSegment({
        labels: [t('rustdesk.rustdeskaddflow.b47682', undefined, '手动地址', this.i18nRevision), t('rustdesk.rustdeskaddflow.a40817', undefined, '局域网搜索', this.i18nRevision)],
        selected: this.useLan ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT,
        a11yPrefix: t('rustdesk.rustdeskaddflow.d624e3', undefined, '地址来源', this.i18nRevision),
        onSelect: (index: number): void => {
          if (index === 1) { this.startLanSearch(); } else { this.selectManualAddress(); }
        }
      })
      this.caption({ text: this.useLan ?
        t('rustdesk.rustdeskaddflow.62ce3f', undefined, '局域网搜索只适用于同一局域网（UDP 21119 广播）。虚拟组网或 VPN 里的设备搜索不到，请改用「手动地址」。', this.i18nRevision) :
        t('rustdesk.rustdeskaddflow.6c93e3', undefined, '手动地址适用于局域网 IP、虚拟组网 IP、VPN 或域名。使用虚拟组网时请填写对端的虚拟 IP，不要填写 RustDesk ID；', this.i18nRevision) +
          t('rustdesk.rustdeskaddflow.b3b6a0', undefined, '端口默认 21118，对端 RustDesk 需开启「允许 IP 直接访问」。', this.i18nRevision) })
      if (this.useLan) {
        Column({ space: AppSpace.md }) {
          if (this.lanScanning) {
            Row({ space: AppSpace.md }) {
              LoadingProgress().width(AppSize.iconMd).height(AppSize.iconMd)
                .color(appUiButtonFill(this.accentColor)).accessibilityLevel('no')
              Text(t('rustdesk.rustdeskaddflow.0042ff', undefined, '正在搜索同一局域网设备… 已发现 ', this.i18nRevision) + this.lanPeers.length.toString() + t('rustdesk.rustdeskaddflow.3ff725', undefined, ' 台', this.i18nRevision))
                .fontSize(AppType.footnote.size).fontColor(this.pal().text2).layoutWeight(1)
            }.width('100%').padding({ left: AppSpace.xs })
          } else {
            Row({ space: AppSpace.md }) {
              Text(this.lanPeers.length === 0 ? t('rustdesk.rustdeskaddflow.041b4e', undefined, '暂未发现设备，可重试搜索', this.i18nRevision) :
                t('rustdesk.rustdeskaddflow.9cbd70', undefined, '发现 ', this.i18nRevision) + tp('rustdesk.lan_found_device_count', this.lanPeers.length, undefined, '{count} 台设备，请选择一台', this.i18nRevision))
                .fontSize(AppType.footnote.size).fontColor(this.pal().text2).layoutWeight(1)
              AppButton({ label: t('rustdesk.rustdeskaddflow.623673', undefined, '重试搜索', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
                symbol: $r('sys.symbol.arrow_clockwise'), onTap: (): void => { this.startLanSearch(); } })
            }.width('100%').padding({ left: AppSpace.xs })
          }
          ForEach(this.lanPeers, (peer: DiscoveredRustDeskPeer) => {
            Column() {
              AppChoiceRow({ title: peer.deviceName, detail: peer.peerId + ' · ' + peer.host, carded: true,
                selected: this.selectedLanPeerId === peer.peerId,
                onTap: (): void => {
                  this.selectedLanPeerId = peer.peerId; this.controlId = peer.peerId;
                  // A name the user typed stays; only an empty name or one filled in by an earlier pick is replaced.
                  if (this.label.trim() === '' || this.label === this.lanAutoLabel) {
                    this.label = peer.deviceName; this.lanAutoLabel = peer.deviceName;
                  }
                  this.directHost = peer.host; this.directPortText = peer.port.toString();
                  this.lanAddressMode = '';
                } })
            }.width('100%').transition(AppMotion.fadeTransition())
          }, (peer: DiscoveredRustDeskPeer): string => peer.peerId)
        }.width('100%').transition(AppMotion.fadeTransition())
      }
    }.width('100%').transition(AppMotion.fadeTransition())
  }

  @Builder private errorBanner() {
    if (this.errorText !== '') {
      Column() {
        AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
      }.width('100%').transition(AppMotion.fadeTransition())
    }
  }

  @Builder private stepOne() {
    Column({ space: AppSpace.lg }) {
      this.modeChoice()
      if (!this.direct) {
        this.relayChoice()
      } else {
        this.directChoice()
      }
    }.width('100%')
  }

  private nextFromStepOne(): void {
    if (!this.direct && this.selectedRelay() === undefined) { this.errorText = t('rustdesk.rustdeskaddflow.271f49', undefined, '请选择中继服务器', this.i18nRevision); return; }
    if (this.direct && this.useLan && this.selectedLanPeerId === '') {
      this.errorText = t('rustdesk.rustdeskaddflow.319820', undefined, '请先选择一台已发现的设备', this.i18nRevision); return;
    }
    this.errorText = ''; this.goToStep(2);
  }

  @Builder private totpRows() {
    AppSettingsActionRow({ title: t('rustdesk.rustdeskaddflow.dbd56b', undefined, 'RustDesk 2FA 验证器（可选）', this.i18nRevision),
      detail: this.totpEntryId === '' ? t('rustdesk.rustdeskaddflow.264fdd', undefined, '未绑定，点击选择本机验证器', this.i18nRevision) : t('rustdesk.rustdeskaddflow.643152', undefined, '已绑定本机验证器', this.i18nRevision),
      onAction: (): void => { this.onOpenTotpBinding(this.currentDraft()); } })
    if (this.totpEntryId !== '') {
      AppGroupDivider({ pal: this.pal() })
      AppSettingsSwitchRow({ title: t('rustdesk.rustdeskaddflow.f6398e', undefined, '连接时自动生成并填写', this.i18nRevision), detail: t('rustdesk.rustdeskaddflow.723620', undefined, '仅保存条目 ID，连接前仍需系统身份认证', this.i18nRevision),
        isOn: this.totpAutoSubmit,
        onChange: (on: boolean): void => { this.totpAutoSubmit = this.totpEntryId !== '' && on; } })
    }
  }

  @Builder private stepTwo() {
    Column({ space: AppSpace.lg }) {
      if (this.direct && this.useLan) { this.addressPolicyChoice() }
      AppFormField({ label: t('rustdesk.rustdeskaddflow.1be7ae', undefined, '名称', this.i18nRevision), value: this.label, placeholder: t('rustdesk.rustdeskaddflow.a40cb8', undefined, '例如：办公室电脑', this.i18nRevision), enterKey: EnterKeyType.Next,
        onChange: (v: string): void => { this.label = v; } })
      AppFormField({
        label: this.direct ? (this.useLan ? t('rustdesk.rustdeskaddflow.be380f', undefined, '控制 ID（发现身份）', this.i18nRevision) : t('rustdesk.rustdeskaddflow.97e56c', undefined, '控制 ID（可选）', this.i18nRevision)) : t('rustdesk.rustdeskaddflow.f473ae', undefined, '控制 ID', this.i18nRevision),
        value: this.controlId,
        placeholder: this.direct ? (this.useLan ? t('rustdesk.rustdeskaddflow.fd2ee4', undefined, '来自局域网搜索', this.i18nRevision) : t('rustdesk.rustdeskaddflow.c762b7', undefined, '直连可留空；使用 IP/域名连接', this.i18nRevision)) : t('rustdesk.rustdeskaddflow.20ce63', undefined, 'RustDesk 设备 ID', this.i18nRevision),
        helper: this.direct && this.useLan ?
          t('rustdesk.rustdeskaddflow.cf0290', undefined, '控制 ID、直连 IP 和端口来自已选择的搜索结果；如需修改，请返回重新选择或改用手动配置。', this.i18nRevision) : '',
        isEnabled: !this.useLan,
        onChange: (v: string): void => { this.controlId = v; } })
      this.targetChoice()
      AppGroup() {
        AppSettingsSwitchRow({ title: t('rustdesk.rustdeskaddflow.73fe00', undefined, '自适应翻转', this.i18nRevision),
          detail: this.targetDevice === 'phone' ? t('rustdesk.rustdeskaddflow.2254eb', undefined, '根据手机方向切换本机窗口，默认关闭', this.i18nRevision) : t('rustdesk.rustdeskaddflow.60aed5', undefined, '仅控制手机时可用', this.i18nRevision),
          isOn: this.adaptiveOrientation, isEnabled: this.targetDevice === 'phone',
          onChange: (on: boolean): void => {
            this.adaptiveOrientation = this.targetDevice === 'phone' && on;
          } })
      }
      if (this.direct) {
        Column({ space: AppSpace.lg }) {
          AppFormField({ label: t('rustdesk.rustdeskaddflow.67e680', undefined, '直连地址', this.i18nRevision), value: this.directHost, placeholder: t('rustdesk.rustdeskaddflow.f69548', undefined, '局域网 IP、虚拟组网 IP 或域名', this.i18nRevision),
            enterKey: EnterKeyType.Next, isEnabled: !this.useLan,
            onChange: (v: string): void => { this.directHost = v; } })
          AppFormField({ label: t('rustdesk.rustdeskaddflow.05d26a', undefined, '直连端口', this.i18nRevision), value: this.directPortText, placeholder: this.defaultDirectPort.toString(),
            inputType: InputType.Number, maxLength: 5, isEnabled: !this.useLan,
            onChange: (v: string): void => { this.directPortText = v; } })
        }.width('100%')
      }
      AppFormField({ label: this.direct ? t('rustdesk.rustdeskaddflow.6d077c', undefined, '设备密码', this.i18nRevision) : t('rustdesk.rustdeskaddflow.d7bed8', undefined, '设备密码（可选）', this.i18nRevision), value: this.password,
        placeholder: this.direct ? t('rustdesk.rustdeskaddflow.41991c', undefined, '直连必须填写', this.i18nRevision) : t('rustdesk.rustdeskaddflow.49fea8', undefined, '留空时连接前选择密码或请求批准', this.i18nRevision), secure: true,
        onChange: (v: string): void => { this.password = v; } })
      SlidingSegment({
        labels: [t('rustdesk.rustdeskaddflow.8e61cb', undefined, '一次性密码', this.i18nRevision), t('rustdesk.rustdeskaddflow.d0c02d', undefined, '永久密码', this.i18nRevision)],
        selected: this.passwordMode === 1 ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT,
        a11yPrefix: t('rustdesk.rustdeskaddflow.84f399', undefined, '密码类型', this.i18nRevision),
        onSelect: (index: number): void => { this.passwordMode = index === 1 ? 1 : 0; }
      })
      AppGroup() {
        this.totpRows()
      }
    }.width('100%')
  }

  /** The bottom action bar: the error and the step's buttons stay in view while the middle scrolls. */
  @Builder private footer() {
    Column({ space: AppSpace.lg }) {
      this.errorBanner()
      if (this.step === 1) {
        AppButton({ label: t('rustdesk.rustdeskaddflow.ea0ef2', undefined, '下一步', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.nextFromStepOne(); } })
      } else {
        Row({ space: AppSpace.md }) {
          AppButton({ label: t('rustdesk.rustdeskaddflow.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: !this.saving, onTap: (): void => { this.save(false); } })
            .layoutWeight(1)
          AppButton({ label: t('rustdesk.rustdeskaddflow.47f418', undefined, '保存并连接', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            loading: this.saving, onTap: (): void => { this.save(true); } })
            .layoutWeight(2)
        }.width('100%')
      }
    }.width('100%')
  }

  /** Header and action bar sit outside the scroll; the middle takes what the window leaves (a short step fits). */
  private bodyMaxHeight(): number {
    return resolveHostAddBodyMaxHeight(this.windowHeightVp,
      this.headerHeightVp + this.footerHeightVp + AppSpace.sheetPadding + AppSpace.xxl);
  }

  build() {
    Column() {
      Column() { this.header() }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
        .onAreaChange((_old: Area, area: Area): void => { this.headerHeightVp = Number(area.height); })
      Scroll() {
        // Both steps share one cell, so the outgoing step slides out over the incoming one instead of stacking.
        Stack({ alignContent: Alignment.Top }) {
          if (this.step === 1) {
            Column() { this.stepOne() }.width('100%').transition(this.stepTransition(-AppSpace.huge))
          } else {
            Column() { this.stepTwo() }.width('100%').transition(this.stepTransition(AppSpace.huge))
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
      }
      .width('100%').align(Alignment.Top)
      .constraintSize({ maxHeight: this.bodyMaxHeight() })
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      Column() { this.footer() }.width('100%')
        .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.lg })
        .onAreaChange((_old: Area, area: Area): void => { this.footerHeightVp = Number(area.height); })
    }.width('100%')
    .padding({ top: AppSpace.sheetPadding, bottom: AppSpace.xxl })
    .backgroundColor(this.pal().sheetBg)
  }
}
