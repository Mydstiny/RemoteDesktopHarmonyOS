/** Two-step RDP add flow: endpoint first, then an explicit authentication mode. */
import { RdpGraphicsMode } from '../../services/RdpGraphicsModePreference';
import { RdpGraphicsModePicker } from './RdpGraphicsModePicker';
import { RdpTransportPolicy } from '../../services/RdpTransportPreference';
import { RdpTransportPicker } from './RdpTransportPicker';
import { rdpGraphicsModeBuildAllowed } from '../../services/RdpGraphicsModeAvailability';
import { rdpUdpBuildAllowed } from '../../services/RdpUdpAvailability';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { appUiAccentTextOnSurface, appUiButtonFill } from '../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppChoiceRow } from '../ui/AppChoiceRow';
import { AppFormField } from '../ui/AppFormField';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { HostAddHeader } from './HostAddHeader';
import { HostAddWindowHeight } from './HostAddWindowHeight';
import { resolveHostAddBodyMaxHeight } from '../../services/HostAddSheetLayoutPolicy';
import { RdpCredential } from '../../model/RdpCredential';
import {
  RemoteHost,
  RdpAuthMode,
  RdpCredentialStorageMode,
  RdpRestrictedAdminSecretSource,
  normalizeRdpNtlmHash
} from '../../model/RemoteHost';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { DiscoveredRdpHost, rdpLanEndpointKey } from '../../services/RdpLanDiscoveryService';
import {
  EndpointAddressResult,
  endpointTransportHost,
  parseEndpointFields,
  parseEndpointPortText
} from '../../services/EndpointAddressPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** By-reference builder argument, so a caption follows the state it is built from. */
interface CaptionText { text: string }

@Component
export struct RdpAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop @Watch('onCredentialsChanged') credentials: RdpCredential[] = [];
  @Prop lanScanning: boolean = false;
  @Prop lanHosts: DiscoveredRdpHost[] = [];
  @Prop lanStatusText: string = '';
  onBackToProtocols: () => void = (): void => {};
  onAddCredential: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** Whether anything differs from how the flow opened. */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onStartLanScan: (port: number) => void = (_port: number): void => {};
  onStopLanScan: () => void = (): void => {};
  /** graphicsMode is the per-host choice kept on this device; the page writes it once the host row is saved. */
  onSave: (host: RemoteHost, connectNow: boolean, restrictedAdminHash: string, graphicsMode: RdpGraphicsMode,
    transport: RdpTransportPolicy) => void =
    (_host: RemoteHost, _connectNow: boolean, _restrictedAdminHash: string, _graphicsMode: RdpGraphicsMode,
      _transport: RdpTransportPolicy): void => {};
  @State step: number = 1;
  @State @Watch('reportDirty') label: string = '';
  /** The name the last LAN pick filled in (a typed name is not overwritten by the next pick). */
  private lanAutoLabel: string = '';
  @State @Watch('reportDirty') hostAddress: string = '';
  @State @Watch('reportDirty') portText: string = '3389';
  @State @Watch('reportDirty') gatewayAddress: string = '';
  @State @Watch('reportDirty') gatewayPortText: string = '443';
  /** The 虚拟组网 line picked under the address (spec 8); written once the host has its id. */
  @State @Watch('reportDirty') targetServerName: string = '';
  @State @Watch('reportDirty') clientHostname: string = '';
  @State @Watch('reportDirty') graphicsMode: RdpGraphicsMode = 'auto';
  /** UDP choice for this new host (always a direct route here); written once the host row is saved. */
  @State @Watch('reportDirty') transportChoice: RdpTransportPolicy = 'tcp';
  @State @Watch('reportDirty') username: string = '';
  @State @Watch('reportDirty') password: string = '';
  @State @Watch('reportDirty') credentialId: string = '';
  @State @Watch('reportDirty') authMode: RdpAuthMode = 'password';
  @State @Watch('reportDirty') credentialStorageMode: RdpCredentialStorageMode = 'saved';
  @State blankPasswordConfirmed: boolean = false;
  @State restrictedAdminSource: RdpRestrictedAdminSecretSource = 'ntlm_hash';
  @State @Watch('reportDirty') restrictedAdminHash: string = '';
  @State errorText: string = '';
  /** A save the page could not complete: its reason shows in the form as well as in the toast. */
  @Prop @Watch('onSaveError') saveError: string = '';
  @Prop @Watch('onSaveError') saveErrorRevision: number = 0;
  @State credentialsViewRevision: number = 0;
  @State useLanSearch: boolean = false;
  @State @Watch('reportDirty') selectedLanEndpoint: string = '';
  @State lanAddressMode: string = '';
  /** 目标服务器名 / 客户端主机名 / 图形模式 / 传输方式 fold under 高级选项 until asked for. */
  @State showAdvanced: boolean = false;
  @State private advancedHovered: boolean = false;
  @State private advancedPressed: boolean = false;
  /** Bumped when a pick-one choice is refused, so its slider slides back. */
  @State choiceRevision: number = 0;
  /** A save handed to the page: both save buttons show it until the page answers (or a few seconds pass). */
  @State saving: boolean = false;
  /** Pinned layout: the window height and the measured header and action bar bound the scrolling middle. */
  @State private windowHeightVp: number = 0;
  @State private headerHeightVp: number = 0;
  @State private footerHeightVp: number = 0;
  private readonly windowHeight: HostAddWindowHeight = new HostAddWindowHeight();
  private savingTimer: number = -1;
  private awaitingNewCredential: boolean = false;
  private credentialIdsBeforeAdd: string[] = [];

  private onCredentialsChanged(): void {
    this.credentialsViewRevision += 1;
    if (!this.awaitingNewCredential || this.authMode !== 'password' ||
      this.credentialStorageMode !== 'saved') { return; }
    const added: RdpCredential | undefined = this.credentials.find((credential: RdpCredential): boolean =>
      this.credentialIdsBeforeAdd.indexOf(credential.id) < 0);
    if (added === undefined) { return; }
    this.credentialId = added.id;
    this.awaitingNewCredential = false;
    this.credentialIdsBeforeAdd = [];
    this.errorText = '';
  }

  private onSaveError(): void {
    this.stopSaving();
    if (this.saveError !== '') { this.errorText = this.saveError; }
  }

  aboutToDisappear(): void { this.onStopLanScan(); this.stopSaving(); this.windowHeight.stop(); }

  private stopSaving(): void {
    if (this.savingTimer >= 0) { clearTimeout(this.savingTimer); this.savingTimer = -1; }
    this.saving = false;
  }

  /** Hand a built host to the page; a second tap while it is saving does nothing. */
  private save(connectNow: boolean): void {
    if (this.saving) { return; }
    const host: RemoteHost | null = this.buildHost();
    if (host) {
      this.saving = true;
      this.savingTimer = setTimeout((): void => { this.savingTimer = -1; this.saving = false; }, 4000);
      this.onSave(host, connectNow, this.authMode === 'restricted_admin' ? this.restrictedAdminHash : '',
        rdpGraphicsModeBuildAllowed() ? this.graphicsMode : 'auto', this.savedTransport());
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

  /**
   * The typed fields as the flow opened; a difference is unsaved input (the page asks before throwing it away).
   * Pick-one choices (auth mode, storage, graphics, transport, a saved credential or LAN result) are left out: a
   * slider tapped on its own loses nothing worth a question.
   */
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

  private draftSnapshot(): string {
    return JSON.stringify([this.label, this.hostAddress, this.portText, this.gatewayAddress, this.gatewayPortText,
      this.targetServerName, this.clientHostname, this.username, this.password, this.restrictedAdminHash]);
  }

  aboutToAppear(): void {
    this.windowHeight.start(this.getUIContext(), (heightVp: number): void => { this.windowHeightVp = heightVp; });
    this.draftBaseline = this.draftSnapshot();
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private parsedEndpoint(): EndpointAddressResult {
    return parseEndpointFields(this.hostAddress, parseEndpointPortText(this.portText));
  }

  private endpointIsAccepted(parsed: EndpointAddressResult): boolean {
    if (!parsed.ok) {
      this.errorText = parsed.error === 'invalid_port' ? t('rdp.rdpaddflow.8f1a75', undefined, '端口必须在 1-65535 之间', this.i18nRevision) :
        t('rdp.rdpaddflow.dca0f2', undefined, '请输入有效的域名、IPv4 或 IPv6 地址', this.i18nRevision);
      return false;
    }
    if (parsed.endpoint.scope !== '') {
      this.errorText = t('rdp.rdpaddflow.b857e5', undefined, 'RDP 暂不支持链路本地 IPv6 地址，请先使用全局 IPv6 地址', this.i18nRevision);
      return false;
    }
    return true;
  }

  private selectAuthMode(mode: RdpAuthMode): void {
    this.authMode = mode;
    this.errorText = '';
    if (mode !== 'password') {
      this.credentialStorageMode = 'saved';
      this.credentialId = '';
      this.password = '';
    }
    if (mode !== 'blank_password') { this.blankPasswordConfirmed = false; }
    if (mode !== 'restricted_admin') { this.restrictedAdminHash = ''; }
  }

  private selectCredentialStorageMode(mode: RdpCredentialStorageMode): void {
    this.credentialStorageMode = mode;
    this.errorText = '';
    if (mode === 'connect_time') {
      this.username = '';
      this.password = '';
      this.credentialId = '';
      this.awaitingNewCredential = false;
      this.credentialIdsBeforeAdd = [];
    }
  }

  /** A host behind a gateway saves TCP. */
  private savedTransport(): RdpTransportPolicy {
    return !this.useLanSearch && this.gatewayAddress.trim() !== '' ?
      'tcp' : this.transportChoice;
  }

  private buildHost(): RemoteHost | null {
    const parsed: EndpointAddressResult = this.parsedEndpoint();
    if (this.label.trim() === '') { this.errorText = t('rdp.rdpaddflow.a228ca', undefined, '请输入主机名称', this.i18nRevision); return null; }
    if (!this.endpointIsAccepted(parsed)) { return null; }
    const port: number = parsed.endpoint.port;
    const canonicalHost: string = endpointTransportHost(parsed.endpoint);
    if (this.useLanSearch && this.selectedLanEndpoint === '') {
      this.errorText = t('rdp.rdpaddflow.d1b6f0', undefined, '请先选择局域网搜索结果', this.i18nRevision); return null;
    }
    const selectedLanHost: DiscoveredRdpHost | undefined = this.selectedLanHost();
    if (this.useLanSearch && (selectedLanHost === undefined ||
      selectedLanHost.host !== this.hostAddress || selectedLanHost.port !== port)) {
      this.errorText = t('rdp.rdpaddflow.39b0c4', undefined, '局域网搜索结果已变化，请返回并重新选择', this.i18nRevision); return null;
    }
    if (this.useLanSearch && this.lanAddressMode !== 'static' && this.lanAddressMode !== 'dynamic') {
      this.errorText = t('rdp.rdpaddflow.9ce7dd', undefined, '请选择静态 IP 或动态 IP 策略', this.i18nRevision); return null;
    }
    if (this.useLanSearch && this.lanAddressMode === 'dynamic' && selectedLanHost?.dynamicCapable !== true) {
      this.errorText = t('rdp.rdpaddflow.2089d9', undefined, '该主机没有可用于自动更新的稳定证书身份，请选择静态 IP', this.i18nRevision); return null;
    }
    if (this.authMode === 'password') {
      if (this.credentialStorageMode === 'saved' && this.credentialId === '' &&
        (this.username.trim() === '' || this.password === '')) {
        this.errorText = t('rdp.rdpaddflow.203c19', undefined, '请输入账号和密码，或选择 Windows 凭据', this.i18nRevision); return null;
      }
    } else {
      if (this.username.trim() === '') { this.errorText = t('rdp.rdpaddflow.9f6446', undefined, '请输入本地账户或 Restricted Admin 用户名', this.i18nRevision); return null; }
      if (this.authMode === 'blank_password' && !this.blankPasswordConfirmed) {
        this.errorText = t('rdp.rdpaddflow.49f134', undefined, '请确认目标是允许远程登录的空密码本地账户', this.i18nRevision); return null;
      }
      if (this.authMode === 'restricted_admin' && this.restrictedAdminSource === 'ntlm_hash') {
        const normalizedHash: string = normalizeRdpNtlmHash(this.restrictedAdminHash);
        if (normalizedHash === '') { this.errorText = t('rdp.rdpaddflow.ea9148', undefined, 'NTLM Hash 必须是 32 位十六进制字符', this.i18nRevision); return null; }
        this.restrictedAdminHash = normalizedHash;
      }
    }
    let gatewayHost: string = '';
    let gatewayPort: number = 0;
    if (!this.useLanSearch && this.gatewayAddress.trim() !== '') {
      const gateway: EndpointAddressResult =
        parseEndpointFields(this.gatewayAddress.trim(), parseEndpointPortText(this.gatewayPortText));
      if (!gateway.ok || gateway.endpoint.scope !== '') {
        this.errorText = t('rdp.rdpaddflow.invalid_import_gateway', undefined, '网关地址或端口无效', this.i18nRevision);
        return null;
      }
      gatewayHost = endpointTransportHost(gateway.endpoint);
      gatewayPort = gateway.endpoint.port;
    }
    const host = new RemoteHost();
    host.id = RemoteHost.generateId();
    host.protocol = 'rdp';
    host.label = this.label.trim();
    host.host = canonicalHost;
    host.port = port;
    if (gatewayHost !== '') {
      host.gatewayHost = gatewayHost;
      host.gatewayPort = gatewayPort;
      host.rdpEndpointMode = 'microsoft_rd_gateway';
    }
    host.customHostname = this.targetServerName;
    host.rdpClientHostname = this.clientHostname;
    if (this.useLanSearch) {
      host.lanAddressMode = this.lanAddressMode === 'dynamic' ? 'dynamic' : 'static';
      host.lanDiscoveryIdentity = selectedLanHost?.dynamicCapable === true ? selectedLanHost.fingerprintSha256 : '';
      host.lanLastResolvedAt = Date.now();
    }
    host.rdpAuthMode = this.authMode;
    host.rdpCredentialStorageMode = this.credentialStorageMode;
    host.rdpRestrictedAdminSecretSource = this.restrictedAdminSource;
    if (this.authMode === 'password') {
      if (this.credentialStorageMode === 'connect_time') {
        host.username = '';
        host.password = '';
        host.rdpCredentialId = '';
      } else {
        host.username = this.credentialId === '' ? this.username.trim() : '';
        host.password = this.credentialId === '' ? this.password : '';
        host.rdpCredentialId = this.credentialId;
      }
    } else {
      host.username = this.username.trim();
      host.password = '';
      host.rdpCredentialId = '';
    }
    host.normalizeRdpAuthentication();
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

  private authModes(): RdpAuthMode[] { return ['password', 'blank_password', 'restricted_admin']; }

  private selectEndpointSource(lan: boolean): void {
    if (!lan) {
      this.onStopLanScan();
      this.useLanSearch = false;
      this.selectedLanEndpoint = '';
      this.lanAddressMode = '';
      this.errorText = '';
    } else {
      this.useLanSearch = true; this.errorText = '';
    }
  }

  private addressPolicyIndex(): number {
    if (this.lanAddressMode === 'static') { return 0; }
    return this.lanAddressMode === 'dynamic' ? 1 : -1;
  }

  /** 动态 IP (index 1) needs a stable certificate identity. */
  private dynamicPolicyDisabled(): number[] {
    const disabled: number[] = [];
    if (!this.lanDynamicAvailable()) { disabled.push(1); }
    return disabled;
  }

  private dynamicPolicyText(): string {
    return this.lanDynamicAvailable() ? t('rdp.rdpaddflow.014964', undefined, '仅保存在本机；连接前按证书身份自动更新 IP', this.i18nRevision) : t('rdp.rdpaddflow.1627e3', undefined, '未取得稳定证书身份，当前主机不可选', this.i18nRevision);
  }

  @Builder private addressPolicyChoice() {
    Column({ space: AppSpace.sm }) {
      this.sectionTitle(t('rdp.rdpaddflow.542814', undefined, '局域网地址策略（必选）', this.i18nRevision))
      // Nothing is chosen until the user picks: the pill waits off the track's left edge, clipped.
      Column() {
        SlidingSegment({
          labels: [t('rdp.rdpaddflow.d3b0f9', undefined, '静态 IP', this.i18nRevision), t('rdp.rdpaddflow.0afec3', undefined, '动态 IP', this.i18nRevision)],
          selected: this.addressPolicyIndex(),
          revision: this.choiceRevision,
          disabled: this.dynamicPolicyDisabled(),
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('rdp.rdpaddflow.63a19e', undefined, '局域网地址策略', this.i18nRevision),
          onSelect: (index: number): void => {
            if (index === 1 && !this.lanDynamicAvailable()) { this.choiceRevision += 1; return; }
            this.lanAddressMode = index === 1 ? 'dynamic' : 'static'; this.errorText = '';
          }
        })
      }.width('100%').borderRadius(AppRadius.full).clip(true)
      if (this.lanAddressMode === 'static') {
        this.caption({ text: t('rdp.rdpaddflow.29b56e', undefined, '按当前地址保存；正常参与云同步，不自动改地址', this.i18nRevision) })
      } else if (this.lanAddressMode === 'dynamic') {
        this.caption({ text: this.dynamicPolicyText() })
      } else {
        this.caption({ text: t('rdp.rdpaddflow.18ef7f', undefined, '静态 IP：按当前地址保存；正常参与云同步，不自动改地址', this.i18nRevision) })
        this.caption({ text: t('rdp.rdpaddflow.af05fd', undefined, '动态 IP：', this.i18nRevision) + this.dynamicPolicyText() })
      }
    }.width('100%')
  }

  @Builder private endpointSourceChoice() {
    SlidingSegment({
      labels: [t('rdp.rdpaddflow.85f1f8', undefined, '手动填写', this.i18nRevision), t('rdp.rdpaddflow.a40817', undefined, '局域网搜索', this.i18nRevision)],
      selected: this.useLanSearch ? 1 : 0,
      tone: SlidingSegmentTone.ACCENT,
      a11yPrefix: t('rdp.rdpaddflow.d624e3', undefined, '地址来源', this.i18nRevision),
      onSelect: (index: number): void => { this.selectEndpointSource(index === 1); }
    })
  }

  private selectedLanHost(): DiscoveredRdpHost | undefined {
    return this.lanHosts.find((item: DiscoveredRdpHost): boolean =>
      rdpLanEndpointKey(item.host, item.port) === this.selectedLanEndpoint);
  }

  private lanDynamicAvailable(): boolean {
    return this.selectedLanHost()?.dynamicCapable === true;
  }

  private lanHostDetail(item: DiscoveredRdpHost): string {
    const address: string = (item.host.indexOf(':') >= 0 ? '[' + item.host + ']' : item.host) + ':' + item.port.toString();
    if (this.lanScanning) { return address; }
    return address + (item.dynamicCapable ? t('rdp.rdpaddflow.01b116', undefined, ' · 支持动态 IP', this.i18nRevision) : t('rdp.rdpaddflow.b60647', undefined, ' · 仅静态 IP', this.i18nRevision));
  }

  @Builder private lanSearchResults() {
    Column({ space: AppSpace.md }) {
      this.caption({ text: t('rdp.rdpaddflow.f1ab73', undefined, '使用上方当前端口扫描同一局域网；只显示通过 RDP 预检的主机。', this.i18nRevision) })
      AppButton({ label: this.lanScanning ? t('rdp.rdpaddflow.455d87', undefined, '正在搜索…', this.i18nRevision) : t('rdp.rdpaddflow.50dfb3', undefined, '搜索 RDP 主机', this.i18nRevision), kind: AppButtonKind.TONAL,
        symbol: $r('sys.symbol.magnifyingglass'), loading: this.lanScanning, stretch: true,
        onTap: (): void => {
          const port: number = parseEndpointPortText(this.portText);
          if (port === 0) {
            this.errorText = t('rdp.rdpaddflow.dd93a9', undefined, '请先填写 1-65535 之间的扫描端口', this.i18nRevision); return;
          }
          this.onStartLanScan(port);
        } })
      if (this.lanStatusText !== '') {
        this.caption({ text: this.lanStatusText })
      }
      ForEach(this.lanHosts, (item: DiscoveredRdpHost) => {
        Column() {
        AppChoiceRow({ title: item.deviceName, detail: this.lanHostDetail(item), carded: true,
          selected: this.selectedLanEndpoint === rdpLanEndpointKey(item.host, item.port),
          onTap: (): void => {
            this.selectedLanEndpoint = rdpLanEndpointKey(item.host, item.port);
            // A name the user typed stays; only an empty name or one filled in by an earlier pick is replaced.
            if (this.label.trim() === '' || this.label === this.lanAutoLabel) {
              this.label = item.deviceName;
              this.lanAutoLabel = item.deviceName;
            }
            this.hostAddress = item.host;
            this.portText = item.port.toString();
            this.lanAddressMode = '';
            this.errorText = '';
          } })
        }.width('100%').transition(AppMotion.fadeTransition())
      }, (item: DiscoveredRdpHost): string => item.stableId)
    }.width('100%').transition(AppMotion.fadeTransition())
  }

  @Builder private passwordAuthenticationFields() {
    Column({ space: AppSpace.lg }) {
      Column({ space: AppSpace.sm }) {
        this.sectionTitle(t('rdp.rdpaddflow.c17d66', undefined, '账号和密码保存方式', this.i18nRevision))
        SlidingSegment({
          labels: [t('rdp.rdpaddflow.58edc6', undefined, '保存到本地', this.i18nRevision), t('rdp.rdpaddflow.88cb91', undefined, '每次连接输入', this.i18nRevision)],
          selected: this.credentialStorageMode === 'connect_time' ? 1 : 0,
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('rdp.rdpaddflow.c17d66', undefined, '账号和密码保存方式', this.i18nRevision),
          onSelect: (index: number): void => {
            this.selectCredentialStorageMode(index === 1 ? 'connect_time' : 'saved');
          }
        })
      }.width('100%')
      if (this.credentialStorageMode === 'connect_time') {
        Row({ space: AppSpace.md }) {
          SymbolGlyph($r('sys.symbol.lock_fill')).fontSize(AppSize.iconSm)
            .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)]).accessibilityLevel('no')
          Text(t('rdp.rdpaddflow.7a4e00', undefined, '此主机不保存也不引用账号和密码；每次连接时在证书预检前输入，仅用于本次会话。', this.i18nRevision))
            .fontSize(AppType.footnote.size).fontColor(this.pal().text2).lineHeight(AppType.footnote.lineHeight)
            .layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top).padding(AppSpace.lg).borderRadius(AppRadius.lg)
        .backgroundColor(this.pal().surface)
        .transition(AppMotion.fadeTransition())
      } else {
        Column({ space: AppSpace.lg }) {
          SlidingSegment({
            labels: [t('rdp.rdpaddflow.d3ef11', undefined, '账号密码', this.i18nRevision), t('rdp.rdpaddflow.a2d43c', undefined, 'Windows 凭据', this.i18nRevision)],
            selected: this.credentialId === '' ? 0 : 1,
            revision: this.choiceRevision,
            tone: SlidingSegmentTone.ACCENT,
            a11yPrefix: t('rdp.rdpaddflow.de3e2a', undefined, '登录凭据', this.i18nRevision),
            onSelect: (index: number): void => {
              if (index === 0) { this.credentialId = ''; this.errorText = ''; return; }
              // No saved credential yet: open the place to add one instead of doing nothing.
              if (this.credentials.length === 0) { this.choiceRevision += 1; this.onAddCredential(); return; }
              this.credentialId = this.credentials[0].id;
              this.errorText = '';
            }
          })
          if (this.credentialId === '') {
            AppFormField({ label: t('rdp.rdpaddflow.901384', undefined, '账号', this.i18nRevision), value: this.username, placeholder: t('rdp.rdpaddflow.059eb9', undefined, '邮箱、DOMAIN\\user 或本地用户名', this.i18nRevision),
              enterKey: EnterKeyType.Next, onChange: (v: string): void => { this.username = v; } })
            AppFormField({ label: t('rdp.rdpaddflow.c839a8', undefined, '密码', this.i18nRevision), value: this.password, placeholder: t('rdp.rdpaddflow.586e91', undefined, 'Windows 登录密码', this.i18nRevision), secure: true,
              onChange: (v: string): void => { this.password = v; } })
          } else {
            Column({ space: AppSpace.md }) {
              ForEach(this.credentials, (credential: RdpCredential) => {
                AppChoiceRow({ title: credential.displayName(), detail: credential.username, carded: true,
                  selected: this.credentialId === credential.id,
                  onTap: (): void => { this.credentialId = credential.id; } })
              }, (credential: RdpCredential): string => credential.id + ':' + this.credentialsViewRevision.toString())
            }.width('100%').transition(AppMotion.fadeTransition())
          }
          AppButton({ label: t('rdp.rdpaddflow.35c166', undefined, '添加 Windows 凭据', this.i18nRevision), kind: AppButtonKind.TONAL, symbol: $r('sys.symbol.plus'),
            stretch: true,
            onTap: (): void => {
              this.credentialIdsBeforeAdd = this.credentials.map((credential: RdpCredential): string => credential.id);
              this.awaitingNewCredential = true;
              this.onAddCredential();
            } })
        }.width('100%').transition(AppMotion.fadeTransition())
      }
    }.width('100%')
  }

  @Builder private blankPasswordFields() {
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('rdp.rdpaddflow.b014e1', undefined, '本地账户', this.i18nRevision), value: this.username, placeholder: t('rdp.rdpaddflow.1ff69a', undefined, '.\\user 或 HOST\\user', this.i18nRevision),
        onChange: (v: string): void => { this.username = v; } })
      Column({ space: AppSpace.xs }) {
        Text(t('rdp.rdpaddflow.ae14d9', undefined, '密码：空', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text).width('100%')
          .padding({ left: AppSpace.xs })
        this.caption({ text: t('rdp.rdpaddflow.541024', undefined, '目标 Windows 必须允许空密码本地账户通过远程桌面登录；应用不会修改目标机策略。', this.i18nRevision) })
      }.width('100%')
      Column() {
        AppSettingsSwitchRow({ title: t('rdp.rdpaddflow.45820b', undefined, '我确认这是空密码本地账户，且目标机已允许远程登录。', this.i18nRevision),
          isOn: this.blankPasswordConfirmed,
          onChange: (value: boolean): void => { this.blankPasswordConfirmed = value; } })
      }.width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().surface).clip(true)
    }.width('100%').transition(AppMotion.fadeTransition())
  }

  @Builder private restrictedAdminFields() {
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('rdp.rdpaddflow.901384', undefined, '账号', this.i18nRevision), value: this.username, placeholder: t('rdp.rdpaddflow.10f022', undefined, 'DOMAIN\\user 或本地管理员账户', this.i18nRevision),
        enterKey: EnterKeyType.Next, onChange: (v: string): void => { this.username = v; } })
      AppFormField({ label: 'NTLM Hash', value: this.restrictedAdminHash, placeholder: t('rdp.rdpaddflow.3d34f5', undefined, '32 位十六进制 Hash', this.i18nRevision),
        helper: t('rdp.rdpaddflow.123b62', undefined, '凭据来源：账户 NTLM Hash（必填）', this.i18nRevision), secure: true,
        onChange: (v: string): void => { this.restrictedAdminHash = v; } })
      this.caption({ text: t('rdp.rdpaddflow.306d1e', undefined, '目标机需开启 Restricted Admin（DisableRestrictedAdmin=0）。应用不会从「空密码」推导 Hash；Hash 仅加密保存在本机，不会云同步。', this.i18nRevision) })
    }.width('100%').transition(AppMotion.fadeTransition())
  }

  @Builder private header() {
    // Closes from any step, as the SSH flow does (a centred sheet has no other way out).
    HostAddHeader({ title: t('rdp.rdpaddflow.1f6b11', undefined, '添加 RDP 主机', this.i18nRevision), step: this.step, steps: 2,
      stepName: this.step === 1 ? t('rdp.rdpaddflow.41654e', undefined, '基础信息', this.i18nRevision) : t('rdp.rdpaddflow.e0c3a6', undefined, 'Windows 认证', this.i18nRevision),
      backLabel: this.step === 1 ? t('rdp.rdpaddflow.963978', undefined, '返回协议选择', this.i18nRevision) : t('rdp.rdpaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision),
      onBack: (): void => { if (this.step === 1) { this.onBackToProtocols(); } else { this.goToStep(1); } },
      onClose: (): void => { this.onClose(); } })
  }

  @Builder private errorBanner() {
    if (this.errorText !== '') {
      Column() {
        AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
      }.width('100%').transition(AppMotion.fadeTransition())
    }
  }

  @Builder private advancedToggle() {
    Row({ space: AppSpace.sm }) {
      Text(t('rdp.rdpaddflow.378a54', undefined, '高级选项', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
        .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm)
        .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text)])
        .rotate({ angle: this.showAdvanced ? 180 : 0 })
        .animation(AppMotion.spring(AppMotion.springSnappy()))
        .accessibilityLevel('no')
    }
    .height(AppSize.minTouchTarget).padding({ left: AppSpace.md, right: AppSpace.md })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.advancedPressed ? this.pal().pressedOverlay :
      (this.advancedHovered ? this.pal().hoverOverlay : 'rgba(0,0,0,0)'))
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.thin),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .onHover((isHover: boolean): void => { this.advancedHovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.advancedPressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.advancedPressed = false; }
    })
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(t('rdp.rdpaddflow.378a54', undefined, '高级选项', this.i18nRevision))
    .accessibilityDescription(this.showAdvanced ? t('rdp.rdpaddflow.fa83a2', undefined, '已展开', this.i18nRevision) : t('rdp.rdpaddflow.5dd9d5', undefined, '已收起', this.i18nRevision))
    .onClick((): void => {
      this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
        this.showAdvanced = !this.showAdvanced;
      });
    })
  }

  @Builder private stepOne() {
    Column({ space: AppSpace.lg }) {
      this.endpointSourceChoice()
      AppFormField({ label: t('rdp.rdpaddflow.1be7ae', undefined, '名称', this.i18nRevision), value: this.label, placeholder: t('rdp.rdpaddflow.a40cb8', undefined, '例如：办公室电脑', this.i18nRevision), enterKey: EnterKeyType.Next,
        onChange: (v: string): void => { this.label = v; } })
      AppFormField({ label: t('rdp.rdpaddflow.67d2d7', undefined, '地址', this.i18nRevision), value: this.hostAddress, placeholder: t('rdp.rdpaddflow.a4dc93', undefined, 'IP 地址或域名', this.i18nRevision), enterKey: EnterKeyType.Next,
        isEnabled: !this.useLanSearch || this.selectedLanEndpoint === '',
        onChange: (v: string): void => { this.hostAddress = v; } })
      AppFormField({ label: t('rdp.rdpaddflow.6cbb73', undefined, '端口', this.i18nRevision), value: this.portText, placeholder: '3389', inputType: InputType.Number,
        maxLength: 5, isEnabled: !this.useLanSearch || this.selectedLanEndpoint === '',
        onChange: (v: string): void => { this.portText = v; } })
      if (this.useLanSearch) { this.lanSearchResults() }
      this.advancedToggle()
      if (this.showAdvanced) {
        Column({ space: AppSpace.lg }) {
          AppFormField({ label: t('rdp.rdpaddflow.01c508', undefined, '目标服务器名（可选）', this.i18nRevision), value: this.targetServerName, placeholder: t('rdp.rdpaddflow.be8309', undefined, '证书或 DNS 名称', this.i18nRevision),
            onChange: (v: string): void => { this.targetServerName = v; } })
          AppFormField({ label: t('rdp.rdpaddflow.a801c0', undefined, '客户端主机名（可选）', this.i18nRevision), value: this.clientHostname,
            placeholder: t('rdp.rdpaddflow.0ebcbf', undefined, '发送给 Windows 的客户端名称', this.i18nRevision),
            onChange: (v: string): void => { this.clientHostname = v; } })
          if (rdpGraphicsModeBuildAllowed()) {
            RdpGraphicsModePicker({ mode: this.graphicsMode,
              onChange: (mode: RdpGraphicsMode): void => { this.graphicsMode = mode; } })
          }
          if (rdpUdpBuildAllowed()) {
            RdpTransportPicker({ choice: this.transportChoice,
              routeNote: '',
              onChange: (choice: RdpTransportPolicy): void => { this.transportChoice = choice; } })
          }
        }.width('100%').transition(AppMotion.fadeTransition())
      }
    }.width('100%')
  }

  private nextFromStepOne(): void {
    const parsed: EndpointAddressResult = this.parsedEndpoint();
    if (this.label.trim() === '') { this.errorText = t('rdp.rdpaddflow.a228ca', undefined, '请输入主机名称', this.i18nRevision); return; }
    if (!this.endpointIsAccepted(parsed)) { return; }
    if (this.useLanSearch && this.selectedLanEndpoint === '') {
      this.errorText = t('rdp.rdpaddflow.a89232', undefined, '请从局域网搜索结果中选择一台主机', this.i18nRevision); return;
    }
    this.errorText = ''; this.goToStep(2);
  }

  @Builder private stepTwo() {
    Column({ space: AppSpace.lg }) {
      if (this.useLanSearch) { this.addressPolicyChoice() }
      Column({ space: AppSpace.sm }) {
        this.sectionTitle(t('rdp.rdpaddflow.e9492d', undefined, '认证方式', this.i18nRevision))
        SlidingSegment({
          labels: [t('rdp.rdpaddflow.783b00', undefined, '普通密码/凭据', this.i18nRevision), t('rdp.rdpaddflow.de2f3f', undefined, '空密码账户', this.i18nRevision), 'Restricted Admin'],
          selected: Math.max(0, this.authModes().indexOf(this.authMode)),
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('rdp.rdpaddflow.e9492d', undefined, '认证方式', this.i18nRevision),
          onSelect: (index: number): void => { this.selectAuthMode(this.authModes()[index]); }
        })
      }.width('100%')
      if (this.authMode === 'password') {
        this.passwordAuthenticationFields()
      } else if (this.authMode === 'blank_password') {
        this.blankPasswordFields()
      } else {
        this.restrictedAdminFields()
      }
    }.width('100%')
  }

  /** The bottom action bar: the error and the step's buttons stay in view while the middle scrolls. */
  @Builder private footer() {
    Column({ space: AppSpace.lg }) {
      this.errorBanner()
      if (this.step === 1) {
        AppButton({ label: t('rdp.rdpaddflow.ea0ef2', undefined, '下一步', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.nextFromStepOne(); } })
      } else {
        Row({ space: AppSpace.md }) {
          AppButton({ label: t('rdp.rdpaddflow.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: !this.saving, onTap: (): void => { this.save(false); } })
            .layoutWeight(1)
          AppButton({ label: t('rdp.rdpaddflow.47f418', undefined, '保存并连接', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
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
