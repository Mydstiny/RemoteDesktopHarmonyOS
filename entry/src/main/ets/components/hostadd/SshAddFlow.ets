import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { sshKeyTypeText } from '../../services/KeyVaultFormPolicy';
import { appUiButtonFill, appUiLayer } from '../../common/AppUiColorPolicy';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppChoiceRow } from '../ui/AppChoiceRow';
import { AppFormField } from '../ui/AppFormField';
import { AppGroup, AppGroupDivider, AppNote } from '../ui/AppGroup';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { HostAddHeader } from './HostAddHeader';
import { HostAddWindowHeight } from './HostAddWindowHeight';
import { resolveHostAddBodyMaxHeight } from '../../services/HostAddSheetLayoutPolicy';
import { RemoteHost } from '../../model/RemoteHost';
import { SshAddBasicFields } from '../../common/SshAddBasicFields';
import { SshKey } from '../../model/SshKey';
import {
  SSH_FILE_CHANNEL_PREFERENCE_OPTIONS,
  SshFileChannelPreference,
  SshFileChannelPreferenceOption
} from '../../services/ssh/sftp/SshFileChannelPolicy';
import { KeyVaultService } from '../../services/KeyVaultService';
import { ModernKeyVaultAddFlow } from '../resourceadd/modern/ModernKeyVaultAddFlow';
import { SshProxyEditor } from '../ssh/SshProxyEditor';
import { SshProxyProfileV1 } from '../../services/SshProxyProfilePolicy';
import {
  SshProxyEditorBuildResult,
  SshProxyEditorValue,
  SshProxyHopDraft,
  applySshProxyProfileToLegacyHost,
  buildSshProxyProfile,
  defaultSshProxyEditorValue
} from '../../services/SshProxyEditorPolicy';
import {
  RustDeskTunnelAddSeed,
  RustDeskTunnelDeviceOption,
  RustDeskTunnelFormCheck,
  RustDeskTunnelFormValues,
  RUSTDESK_TUNNEL_LOCAL_ONLY_NOTE,
  checkRustDeskTunnelForm
} from '../../services/rustdesktunnel/RustDeskTunnelFormPolicy';
import {
  RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST,
  RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT
} from '../../services/rustdesktunnel/RustDeskTunnelRoutePolicy';
import { RustDeskTunnelSecretAccess } from '../../services/rustdesktunnel/RustDeskTunnelSecretAccess';
import { RustDeskTunnelFormSubmit } from '../rustdesktunnel/RustDeskTunnelConfigSheet';
import { RustDeskTunnelSecretRow } from '../rustdesktunnel/RustDeskTunnelSecretRow';
import {
  EndpointAddressResult,
  endpointTransportHost,
  parseEndpointFields,
  parseEndpointPortText
} from '../../services/EndpointAddressPolicy';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

@Component
export struct SshAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop @Watch('onKeysChanged') keys: SshKey[] = [];
  @Prop initialBasicFields: SshAddBasicFields | null = null;
  onBackToProtocols: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** Whether anything differs from how the flow opened. */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onSave: (host: RemoteHost, connectNow: boolean, proxyProfile: SshProxyProfileV1) => void =
    (_host: RemoteHost, _connectNow: boolean, _proxyProfile: SshProxyProfileV1): void => {};
  /**
   * "经 RustDesk 设备" (SSH over RustDesk, Debug builds only): offered only when the page says the entry exists
   * (rustDeskTunnelOptionOffered); in Release the choice, the device list and the copy seed never reach this flow.
   */
  tunnelOffered: boolean = false;
  tunnelDevices: RustDeskTunnelDeviceOption[] = [];
  /** A copy of an existing SSH host: the flow opens in the RustDesk mode with its user name and key reference. */
  tunnelSeed: RustDeskTunnelAddSeed | null = null;
  @Prop secretAccess: string = 'ready';
  /** The page writes the record (draft when it connects) and closes the sheet. */
  onSaveTunnel: (linkedHostId: string, submit: RustDeskTunnelFormSubmit, connectNow: boolean) => void =
    (_linkedHostId: string, _submit: RustDeskTunnelFormSubmit, _connectNow: boolean): void => {};
  onUnlock: () => void = (): void => {};
  onOpenEncryptionSettings: () => void = (): void => {};
  @State step: number = 1;
  @State @Watch('reportDirty') label: string = '';
  @State @Watch('reportDirty') address: string = '';
  @State @Watch('reportDirty') portText: string = '22';
  @State @Watch('reportDirty') username: string = '';
  @State @Watch('reportDirty') useKey: boolean = false;
  @State @Watch('reportDirty') password: string = '';
  @State @Watch('reportDirty') keyId: string = '';
  @State @Watch('reportDirty') passphrase: string = '';
  @State @Watch('reportDirty') proxyEditorValue: SshProxyEditorValue = defaultSshProxyEditorValue();
  @State @Watch('reportDirty') viaRustDesk: boolean = false;
  @State @Watch('reportDirty') deviceHostId: string = '';
  @State @Watch('reportDirty') targetHost: string = RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST;
  @State @Watch('reportDirty') targetPortText: string = RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT.toString();
  @State @Watch('reportDirty') savePassword: boolean = false;
  /** 文件传输方式 (SFTP / SCP fallback); saved per host on this device. */
  @State @Watch('reportDirty') fileChannel: SshFileChannelPreference = 'auto';
  @State tunnelAdvancedOpen: boolean = false;
  /** SSH-09 connection switches (兼容老旧设备 / 压缩传输 / SSH Agent 转发), folded under 「高级」 on step 2; all off. */
  @State connectionAdvancedOpen: boolean = false;
  @State sshLegacyAlgorithms: boolean = false;
  @State sshCompression: boolean = false;
  @State sshAgentForwarding: boolean = false;
  /** Which way the last step change went: forward slides the new step in from the right, back from the left. */
  @State stepForward: boolean = true;
  @State hoverKey: string = '';
  @State pressKey: string = '';
  @State addingKey: boolean = false;
  @State newlyAddedKeys: SshKey[] = [];
  @State errorText: string = '';
  /** A save the page could not complete: its reason shows in the form as well as in the toast. */
  @Prop @Watch('onSaveError') saveError: string = '';
  @Prop @Watch('onSaveError') saveErrorRevision: number = 0;

  /** Pad/PC: the sheet is LARGE, so the flow fills it and the action bar sits at its bottom. */
  @Prop fillSheet: boolean = false;
  /** Pinned layout: the window height and the measured header and action bar bound the scrolling middle. */
  @State private windowHeightVp: number = 0;
  @State private headerHeightVp: number = 0;
  @State private footerHeightVp: number = 0;
  private readonly windowHeight: HostAddWindowHeight = new HostAddWindowHeight();

  private keyVault = KeyVaultService.getInstance();
  private pendingProxyProfile: SshProxyProfileV1 | null = null;

  aboutToDisappear(): void { this.windowHeight.stop(); }

  aboutToAppear(): void {
    this.windowHeight.start(this.getUIContext(), (heightVp: number): void => { this.windowHeightVp = heightVp; });
    this.draftBaseline = this.draftSnapshot();
    const seed: RustDeskTunnelAddSeed | null = this.tunnelSeed;
    if (seed !== null && this.tunnelOffered) {
      this.viaRustDesk = true;
      this.label = seed.label; this.username = seed.username;
      this.useKey = seed.authKind === 'publickey'; this.keyId = seed.sshKeyId;
    }
    if (this.tunnelOffered && this.tunnelDevices.length === 1) { this.deviceHostId = this.tunnelDevices[0].hostId; }
    // The seed is part of what the flow opened with: only the person's own edits count as unsaved.
    this.draftBaseline = this.draftSnapshot();
    const fields = this.initialBasicFields;
    if (fields !== null) {
      this.label = fields.label; this.address = fields.address;
      this.portText = fields.port.toString(); this.username = fields.username;
    }
  }

  private onKeysChanged(): void {
    this.newlyAddedKeys = [];
  }

  private onSaveError(): void {
    if (this.saveError !== '') { this.errorText = this.saveError; }
  }

  /** The fields as the flow opened; a difference is unsaved input (the page asks before throwing it away). */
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

  /**
   * Typed fields only: pick-one choices (password or key, the key, direct or RustDesk, the device, the proxy kind and
   * a hop's auth method, 保存密码) are left out, so a slider tapped on its own loses nothing worth a question.
   */
  private draftSnapshot(): string {
    return JSON.stringify([this.label, this.address, this.portText, this.username, this.password, this.passphrase,
      this.proxyTypedKey(), this.targetHost, this.targetPortText]);
  }

  /** What was typed into the proxy editor (a hop added counts; its generated id and its choices do not). */
  private proxyTypedKey(): string {
    const value: SshProxyEditorValue = this.proxyEditorValue;
    return JSON.stringify([value.proxyHost, value.proxyPortText, value.proxyUsername,
      value.hops.map((hop: SshProxyHopDraft): string => JSON.stringify([hop.label, hop.host, hop.portText,
        hop.username, hop.expectedHostKeyFingerprintSha256]))]);
  }

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private parsedEndpoint(): EndpointAddressResult {
    return parseEndpointFields(this.address, parseEndpointPortText(this.portText));
  }

  private endpointIsAccepted(parsed: EndpointAddressResult): boolean {
    if (!parsed.ok) {
      this.errorText = parsed.error === 'invalid_port' ? t('ssh.sshaddflow.8f1a75', undefined, '端口必须在 1-65535 之间', this.i18nRevision) :
        t('ssh.sshaddflow.dca0f2', undefined, '请输入有效的域名、IPv4 或 IPv6 地址', this.i18nRevision);
      return false;
    }
    return true;
  }

  private buildHost(): RemoteHost | null {
    const parsed: EndpointAddressResult = this.parsedEndpoint();
    if (this.label.trim() === '') { this.errorText = t('ssh.sshaddflow.1502ce', undefined, '请填写名称', this.i18nRevision); return null; }
    if (this.address.trim() === '') { this.errorText = t('ssh.sshaddflow.b695a3', undefined, '请填写主机地址', this.i18nRevision); return null; }
    if (this.username.trim() === '') { this.errorText = t('ssh.sshaddflow.03f3c6', undefined, '请填写 SSH 登录用户名', this.i18nRevision); return null; }
    if (!this.endpointIsAccepted(parsed)) { return null; }
    const port: number = parsed.endpoint.port;
    if (!this.useKey && this.password === '') { this.errorText = t('ssh.sshaddflow.4033c2', undefined, '请输入 SSH 密码', this.i18nRevision); return null; }
    if (this.useKey && this.keyId === '') { this.errorText = t('ssh.sshaddflow.7b3742', undefined, '请选择或导入 SSH 私钥', this.i18nRevision); return null; }
    const host = new RemoteHost();
    host.id = RemoteHost.generateId(); host.protocol = 'ssh'; host.label = this.label.trim();
    host.host = endpointTransportHost(parsed.endpoint); host.port = port; host.username = this.username.trim();
    host.password = this.useKey ? '' : this.password; host.sshUseKey = this.useKey;
    host.sshKeyId = this.useKey ? this.keyId : ''; host.sshKeyPassphrase = this.useKey ? this.passphrase : '';
    host.sshKeyData = ''; host.sshKeyPath = '';
    host.sshFileChannel = this.fileChannel;
    host.sshLegacyAlgorithms = this.sshLegacyAlgorithms;
    host.sshCompression = this.sshCompression;
    // The built-in agent forwards the key this host signs in with: without key authentication it has nothing.
    host.sshAgentForwarding = this.useKey && this.sshAgentForwarding;
    const proxy: SshProxyEditorBuildResult = buildSshProxyProfile(
      host.id, host.host, host.port, this.proxyEditorValue);
    if (!proxy.valid || proxy.profile === null) {
      this.errorText = proxy.message || t('ssh.sshaddflow.ed873d', undefined, '连接方式配置无效', this.i18nRevision);
      return null;
    }
    applySshProxyProfileToLegacyHost(host, proxy.profile);
    this.pendingProxyProfile = proxy.profile;
    return host;
  }

  private tunnelAccess(): RustDeskTunnelSecretAccess {
    if (this.secretAccess === 'ready' || this.secretAccess === 'locked' || this.secretAccess === 'not_configured' ||
      this.secretAccess === 'conflict') {
      return this.secretAccess;
    }
    return 'blocked';
  }

  private selectedDevice(): RustDeskTunnelDeviceOption | undefined {
    return this.tunnelDevices.find((device: RustDeskTunnelDeviceOption): boolean => device.hostId === this.deviceHostId);
  }

  /** Step 1 of the RustDesk mode: the name, the user, a device and a target that parses. */
  private tunnelStepOneProblem(): string {
    if (this.label.trim() === '') { return t('ssh.sshaddflow.1502ce', undefined, '请填写名称', this.i18nRevision); }
    if (this.username.trim() === '') { return t('ssh.sshaddflow.03f3c6', undefined, '请填写 SSH 登录用户名', this.i18nRevision); }
    if (this.selectedDevice() === undefined) { return t('ssh.sshaddflow.0ef056', undefined, '请选择 RustDesk 设备', this.i18nRevision); }
    const device: RustDeskTunnelDeviceOption = this.selectedDevice() as RustDeskTunnelDeviceOption;
    const check: RustDeskTunnelFormCheck = checkRustDeskTunnelForm(this.tunnelValues(), device.name,
      this.tunnelAccess());
    if (!check.ok) {
      if (check.field === 'target' || check.field === 'port') { this.tunnelAdvancedOpen = true; }
      return check.message;
    }
    return '';
  }

  private tunnelValues(): RustDeskTunnelFormValues {
    return {
      label: this.label, username: this.username, authKind: this.useKey ? 'publickey' : 'password',
      sshKeyId: this.useKey ? this.keyId : '', password: this.useKey ? '' : this.password,
      savePassword: this.savePassword, targetHost: this.targetHost, targetPort: this.targetPortText
    };
  }

  /** "保存" / "保存并连接" in the RustDesk mode: the page owns the record, this only checks and hands over. */
  private saveTunnel(connectNow: boolean): void {
    const device: RustDeskTunnelDeviceOption | undefined = this.selectedDevice();
    const problem: string = this.tunnelStepOneProblem();
    if (device === undefined || problem !== '') { this.errorText = problem; return; }
    const values: RustDeskTunnelFormValues = this.tunnelValues();
    const check: RustDeskTunnelFormCheck = checkRustDeskTunnelForm(values, device.name, this.tunnelAccess());
    if (this.useKey && this.keyId === '') { this.errorText = t('ssh.sshaddflow.7b3742', undefined, '请选择或导入 SSH 私钥', this.i18nRevision); return; }
    this.errorText = '';
    this.onSaveTunnel(device.hostId, { values: values, check: check }, connectNow);
  }

  private availableKeys(): SshKey[] {
    const result: SshKey[] = this.keys.slice();
    for (let i = 0; i < this.newlyAddedKeys.length; i++) {
      const key = this.newlyAddedKeys[i];
      if (result.find((item: SshKey): boolean => item.id === key.id) === undefined) { result.push(key); }
    }
    return result;
  }

  private onKeySaved(id: string): void {
    const key = this.keyVault.getAllSshKeys().find((item: SshKey): boolean => item.id === id);
    if (key !== undefined && this.newlyAddedKeys.find((item: SshKey): boolean => item.id === id) === undefined) {
      this.newlyAddedKeys = this.newlyAddedKeys.concat([key]);
    }
    this.useKey = true; this.keyId = id; this.passphrase = ''; this.errorText = ''; this.addingKey = false;
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  /** A row's fill with the hover or press overlay laid over it. */
  private rowFill(key: string, base: string): string {
    if (this.pressKey === key) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoverKey === key) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  /** Steps slide in from the side they come from and the old one fades where it was (all through AppMotion). */
  private stepTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.animation(AppMotion.ease(AppMotion.standard, AppMotion.easeEnter))
        .combine(TransitionEffect.translate({ x: this.stepForward ? 32 : -32 })
          .animation(AppMotion.spring(AppMotion.springStandard()))),
      TransitionEffect.OPACITY.animation(AppMotion.ease(AppMotion.quick, AppMotion.easeExit)));
  }

  private goStep(step: number): void {
    this.stepForward = step > this.step;
    this.step = step;
  }

  private chooseKeyAuth(useKey: boolean): void {
    if (!useKey) { this.useKey = false; return; }
    const keys = this.availableKeys();
    this.useKey = true;
    if (this.keyId === '' && keys.length > 0) {
      this.keyId = keys[0].id;
    }
  }

  private advancedOpen(key: string): boolean {
    return key === 'connectionAdvanced' ? this.connectionAdvancedOpen : this.tunnelAdvancedOpen;
  }

  /**
   * 「高级」: a 44vp row whose chevron turns as the fields below fade in. `key` is a constant naming the section;
   * the open state is read here from `this`, so the row refreshes (a by-value builder argument would not).
   */
  @Builder private advancedToggle(key: string) {
    Row({ space: AppSpace.md }) {
      Text(t('ssh.sshaddflow.c009d0', undefined, '高级', this.i18nRevision)).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .rotate({ angle: this.advancedOpen(key) ? 180 : 0 })
        .animation(AppMotion.spring(AppMotion.springSnappy()))
        .accessibilityLevel('no')
    }
    .width('100%').height(AppSize.minTouchTarget).padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(AppRadius.md).backgroundColor(this.rowFill(key, this.pal().surface))
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(this.advancedOpen(key) ? t('ssh.sshaddflow.8e7e05', undefined, '高级，已展开', this.i18nRevision) : t('ssh.sshaddflow.cbc29c', undefined, '高级，已收起', this.i18nRevision))
    .onHover((isHover: boolean): void => {
      if (isHover) { this.hoverKey = key; } else if (this.hoverKey === key) { this.hoverKey = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressKey = key; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressKey = ''; }
    })
    .onClick((): void => {
      this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
        if (key === 'connectionAdvanced') {
          this.connectionAdvancedOpen = !this.connectionAdvancedOpen;
        } else {
          this.tunnelAdvancedOpen = !this.tunnelAdvancedOpen;
        }
      });
    })
  }

  /** 连接方式: the ordinary choices (direct, proxies, jump host) or a RustDesk device (spec 8a). */
  @Builder private connectionModeRow() {
    Column({ space: AppSpace.sm }) {
      Text(t('ssh.sshaddflow.999365', undefined, '连接方式', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
        .width('100%').accessibilityLevel('no')
      SlidingSegment({
        labels: [t('ssh.sshaddflow.f1484f', undefined, '常规', this.i18nRevision), t('ssh.sshaddflow.87cf69', undefined, '经 RustDesk 设备', this.i18nRevision)], selected: this.viaRustDesk ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('ssh.sshaddflow.999365', undefined, '连接方式', this.i18nRevision),
        onSelect: (index: number): void => { this.viaRustDesk = index === 1; this.errorText = ''; }
      })
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  /** The device (only the current account's RustDesk hosts) and the folded target (spec 8a, 8b). */
  @Builder private deviceChooser() {
    Column({ space: AppSpace.lg }) {
      if (this.tunnelDevices.length === 0) {
        AppBanner({ kind: AppBannerKind.INFO, title: t('ssh.sshaddflow.ede348', undefined, '先添加 RustDesk 主机', this.i18nRevision),
          message: t('ssh.sshaddflow.2c039e', undefined, '这里只能选择当前账号里的 RustDesk 主机。', this.i18nRevision), actionLabel: t('ssh.sshaddflow.838c40', undefined, '添加 RustDesk 主机', this.i18nRevision),
          onAction: (): void => { this.onBackToProtocols(); } })
      } else {
        AppGroup({ title: t('ssh.sshaddflow.1cdc8b', undefined, 'RustDesk 设备', this.i18nRevision) }) {
          ForEach(this.tunnelDevices, (device: RustDeskTunnelDeviceOption, index: number) => {
            if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
            AppChoiceRow({ title: device.name, detail: 'ID ' + device.peerId,
              selected: this.deviceHostId === device.hostId,
              onTap: (): void => { this.deviceHostId = device.hostId; } })
          }, (device: RustDeskTunnelDeviceOption): string =>
            device.hostId + (this.deviceHostId === device.hostId ? ':on' : ''))
        }
        this.advancedToggle('advanced')
        if (this.tunnelAdvancedOpen) {
          Column({ space: AppSpace.lg }) {
            AppFormField({ label: t('ssh.sshaddflow.5bacd4', undefined, '目标主机（在被控端一侧解析，默认 127.0.0.1）', this.i18nRevision), value: this.targetHost,
              placeholder: '127.0.0.1', onChange: (v: string): void => { this.targetHost = v; } })
            AppFormField({ label: t('ssh.sshaddflow.6cbb73', undefined, '端口', this.i18nRevision), value: this.targetPortText, placeholder: '22',
              onChange: (v: string): void => { this.targetPortText = v; } })
          }.width('100%').transition(AppMotion.fadeTransition())
        }
        Text(tr(RUSTDESK_TUNNEL_LOCAL_ONLY_NOTE, this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).width('100%')
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder private errorBanner() {
    if (this.errorText !== '') {
      AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
        .transition(AppMotion.fadeTransition())
    }
  }

  @Builder private stepOne() {
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('ssh.sshkeymanagersheet.1be7ae', undefined, '名称', this.i18nRevision), value: this.label, placeholder: t('ssh.sshaddflow.9338a6', undefined, '例如：生产服务器', this.i18nRevision),
        onChange: (v: string): void => { this.label = v; } })
      if (this.tunnelOffered) {
        this.connectionModeRow()
      }
      if (!this.viaRustDesk) {
        Row({ space: AppSpace.md }) {
          AppFormField({ label: t('ssh.sshaddflow.67d2d7', undefined, '地址', this.i18nRevision), value: this.address, placeholder: t('ssh.sshaddflow.a4dc93', undefined, 'IP 地址或域名', this.i18nRevision),
            onChange: (v: string): void => { this.address = v; } }).layoutWeight(1)
          AppFormField({ label: t('ssh.sshaddflow.6cbb73', undefined, '端口', this.i18nRevision), value: this.portText, placeholder: '22',
            onChange: (v: string): void => { this.portText = v; } }).width(96)
        }.width('100%').alignItems(VerticalAlign.Top)
      }
      AppFormField({ label: t('ssh.sshaddflow.a1aaf3', undefined, '用户名', this.i18nRevision), value: this.username, placeholder: t('ssh.sshaddflow.b10454', undefined, 'SSH 登录用户名', this.i18nRevision),
        onChange: (v: string): void => { this.username = v; } })
      if (this.viaRustDesk) {
        this.deviceChooser()
      } else {
        SshProxyEditor({
          keys: this.availableKeys(),
          onChange: (value: SshProxyEditorValue): void => { this.proxyEditorValue = value; }
        })
      }
    }.width('100%')
  }

  private nextFromStepOne(): void {
    if (this.viaRustDesk) {
      const tunnelProblem: string = this.tunnelStepOneProblem();
      if (tunnelProblem !== '') { this.errorText = tunnelProblem; return; }
      this.errorText = ''; this.goStep(2);
      return;
    }
    const parsed: EndpointAddressResult = this.parsedEndpoint();
    if (this.label.trim() === '') { this.errorText = t('ssh.sshaddflow.1502ce', undefined, '请填写名称', this.i18nRevision); return; }
    if (this.address.trim() === '') { this.errorText = t('ssh.sshaddflow.b695a3', undefined, '请填写主机地址', this.i18nRevision); return; }
    if (this.username.trim() === '') { this.errorText = t('ssh.sshaddflow.03f3c6', undefined, '请填写 SSH 登录用户名', this.i18nRevision); return; }
    if (!this.endpointIsAccepted(parsed)) { return; }
    const port: number = parsed.endpoint.port;
    const proxy: SshProxyEditorBuildResult = buildSshProxyProfile(
      'draft-host', endpointTransportHost(parsed.endpoint), port, this.proxyEditorValue);
    if (!proxy.valid) { this.errorText = proxy.message || t('ssh.sshaddflow.ed873d', undefined, '连接方式配置无效', this.i18nRevision); return; }
    this.errorText = ''; this.goStep(2);
  }



  @Builder private keyList() {
    if (this.availableKeys().length === 0) {
      AppNote({ pal: this.pal(), text: t('ssh.sshaddflow.9feee9', undefined, '密钥保险库为空，请添加或导入 SSH 私钥。', this.i18nRevision) })
    } else {
      AppGroup() {
        ForEach(this.availableKeys(), (key: SshKey, index: number) => {
          if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
          AppChoiceRow({
            title: key.label !== '' ? key.label :
              sshKeyTypeText(key.privateKey, key.publicKey, SshKey.typeLabel(key.keyType)),
            detail: key.fingerprint !== '' ? key.fingerprint :
              sshKeyTypeText(key.privateKey, key.publicKey, SshKey.typeLabel(key.keyType)),
            selected: this.keyId === key.id,
            onTap: (): void => { this.keyId = key.id; }
          })
        }, (key: SshKey): string => key.id + ':' + key.createdAt.toString() + (this.keyId === key.id ? ':on' : ''))
      }
    }
  }

  @Builder private stepTwo() {
    Column({ space: AppSpace.lg }) {
      SlidingSegment({
        labels: [t('ssh.sshaddflow.5f2ebe', undefined, '密码登录', this.i18nRevision), t('ssh.sshaddflow.31aa89', undefined, '密钥登录', this.i18nRevision)], selected: this.useKey ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('ssh.sshaddflow.e92e8f', undefined, '登录方式', this.i18nRevision),
        onSelect: (index: number): void => { this.chooseKeyAuth(index === 1); }
      })
      // Password and key fields swap in place: the old set fades out while the new one fades in over it.
      Stack({ alignContent: Alignment.Top }) {
        if (!this.useKey) {
          Column({ space: AppSpace.lg }) {
            AppFormField({ label: t('ssh.sshkeyinstallsheet.c839a8', undefined, '密码', this.i18nRevision), value: this.password, secure: true,
              placeholder: this.viaRustDesk ? t('ssh.sshaddflow.653154', undefined, 'SSH 密码（可留空，连接时再输）', this.i18nRevision) : t('ssh.sshaddflow.7f1e2e', undefined, 'SSH 登录密码', this.i18nRevision),
              onChange: (v: string): void => { this.password = v; } })
            if (this.viaRustDesk) {
              RustDeskTunnelSecretRow({
                theme: this.theme, accent: this.accentColor, secretAccess: this.secretAccess,
                savePassword: this.savePassword,
                onSavePasswordChange: (checked: boolean): void => { this.savePassword = checked; },
                onUnlock: (): void => { this.onUnlock(); },
                onOpenEncryptionSettings: (): void => { this.onOpenEncryptionSettings(); }
              })
            }
          }.width('100%').transition(AppMotion.fadeTransition())
        } else {
          Column({ space: AppSpace.lg }) {
            this.keyList()
            AppButton({ label: t('ssh.sshaddflow.76e20a', undefined, '添加到 SSH 密钥保险库', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
              symbol: $r('sys.symbol.plus'), onTap: (): void => { this.addingKey = true; } })
            if (!this.viaRustDesk) {
              AppFormField({ label: t('ssh.sshaddflow.ceda44', undefined, '私钥密码（如有）', this.i18nRevision), value: this.passphrase, secure: true,
                placeholder: t('ssh.sshaddflow.2fc361', undefined, '加密私钥的密码', this.i18nRevision), onChange: (v: string): void => { this.passphrase = v; } })
            }
          }.width('100%').transition(AppMotion.fadeTransition())
        }
      }.width('100%')
      if (!this.viaRustDesk) {
        this.fileChannelRow()
        this.advancedToggle('connectionAdvanced')
        if (this.connectionAdvancedOpen) {
          this.connectionOptions()
        }
      }
    }.width('100%')
  }

  /** SSH-09: the host editor's three switches, same wording; saved per host on this device, every one starts off. */
  @Builder private connectionOptions() {
    Column() {
      AppGroup() {
        AppSettingsSwitchRow({
          title: t('ssh.connection_options.legacy_title', undefined, '兼容老旧设备', this.i18nRevision),
          detail: t('ssh.connection_options.legacy_detail', undefined,
            '允许旧的 SHA-1 加密算法，只在老旧路由器、NAS 等连不上时为自己的设备开启', this.i18nRevision),
          isOn: this.sshLegacyAlgorithms,
          onChange: (on: boolean): void => { this.sshLegacyAlgorithms = on; } })
        AppSettingsSwitchRow({
          title: t('ssh.connection_options.compression_title', undefined, '压缩传输', this.i18nRevision),
          detail: t('ssh.connection_options.compression_detail', undefined,
            '登录后用 zlib 压缩数据，适合慢速网络；服务器不支持时自动不压缩', this.i18nRevision),
          isOn: this.sshCompression,
          onChange: (on: boolean): void => { this.sshCompression = on; } })
        AppSettingsSwitchRow({
          title: t('ssh.connection_options.agent_title', undefined, 'SSH Agent 转发', this.i18nRevision),
          detail: this.useKey ?
            t('ssh.connection_options.agent_detail', undefined,
              '远端可借用这台主机的私钥登录其他服务器，私钥不离开本机。远端的管理员在会话期间也能借用，只对可信主机开启',
              this.i18nRevision) :
            t('ssh.connection_options.agent_needs_key', undefined, '需要使用私钥认证', this.i18nRevision),
          isEnabled: this.useKey,
          isOn: this.useKey && this.sshAgentForwarding,
          onChange: (on: boolean): void => { this.sshAgentForwarding = on; } })
      }
    }.width('100%').transition(AppMotion.fadeTransition())
  }

  private fileChannelIndex(): number {
    for (let index = 0; index < SSH_FILE_CHANNEL_PREFERENCE_OPTIONS.length; index++) {
      if (SSH_FILE_CHANNEL_PREFERENCE_OPTIONS[index].value === this.fileChannel) { return index; }
    }
    return 0;
  }

  /** 文件传输方式: SFTP first, SCP / shell fallback for routers and other hosts without an sftp subsystem. */
  @Builder private fileChannelRow() {
    Column({ space: AppSpace.sm }) {
      Text(t('ssh.sshaddflow.9dc864', undefined, '文件传输方式', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
        .width('100%').accessibilityLevel('no')
      SlidingSegment({
        labels: SSH_FILE_CHANNEL_PREFERENCE_OPTIONS.map((option: SshFileChannelPreferenceOption): string => tr(option.label, this.i18nRevision)),
        selected: this.fileChannelIndex(),
        tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('ssh.sshaddflow.9dc864', undefined, '文件传输方式', this.i18nRevision),
        onSelect: (index: number): void => {
          if (index >= 0 && index < SSH_FILE_CHANNEL_PREFERENCE_OPTIONS.length) {
            this.fileChannel = SSH_FILE_CHANNEL_PREFERENCE_OPTIONS[index].value;
          }
        }
      })
      // Same caption style as the route caption above (SshProxyEditor).
      Text(tr(SSH_FILE_CHANNEL_PREFERENCE_OPTIONS[this.fileChannelIndex()].detail, this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ bottom: AppSpace.md })
  }

  /** The bottom action bar: the error and the step's buttons stay in view while the middle scrolls. */
  @Builder private footer() {
    Column({ space: AppSpace.lg }) {
      this.errorBanner()
      if (this.step === 1) {
        AppButton({ label: t('ssh.sshaddflow.ea0ef2', undefined, '下一步', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
          isEnabled: !(this.viaRustDesk && this.tunnelDevices.length === 0),
          onTap: (): void => { this.nextFromStepOne(); } })
      } else {
        Row({ space: AppSpace.md }) {
          AppButton({ label: t('ssh.sshaddflow.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => {
            if (this.viaRustDesk) { this.saveTunnel(false); return; }
            const host = this.buildHost();
            if (host && this.pendingProxyProfile) {
              this.onSave(host, false, this.pendingProxyProfile);
            }
          } }).layoutWeight(1)
          AppButton({ label: t('ssh.sshaddflow.47f418', undefined, '保存并连接', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => {
            if (this.viaRustDesk) { this.saveTunnel(true); return; }
            const host = this.buildHost();
            if (host && this.pendingProxyProfile) {
              this.onSave(host, true, this.pendingProxyProfile);
            }
          } }).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%')
  }

  /** Header and action bar sit outside the scroll; the middle takes what the window leaves (a short step fits). */
  private bodyMaxHeight(): number {
    // A LARGE sheet has a fixed height: the middle takes the rest of it (layoutWeight), not a window share.
    if (this.fillSheet) { return 100000; }
    return resolveHostAddBodyMaxHeight(this.windowHeightVp,
      this.headerHeightVp + this.footerHeightVp + AppSpace.sheetPadding + AppSpace.xxl);
  }

  build() {
    if (this.addingKey) {
      ModernKeyVaultAddFlow({
        resourceKind: 'ssh_key',
        onClose: (): void => { this.addingKey = false; },
        onSaved: (id: string): void => { this.onKeySaved(id); }
      })
    } else {
      Column() {
        Column() {
          HostAddHeader({
            title: t('ssh.sshaddflow.5429e8', undefined, '添加 SSH 主机', this.i18nRevision), step: this.step, steps: 2, stepName: this.step === 1 ? t('ssh.sshaddflow.41654e', undefined, '基础信息', this.i18nRevision) : t('ssh.sshaddflow.d003db', undefined, '登录认证', this.i18nRevision),
            backLabel: this.step === 1 ? t('ssh.sshaddflow.963978', undefined, '返回协议选择', this.i18nRevision) : t('ssh.sshaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision),
            onBack: (): void => { if (this.step === 1) { this.onBackToProtocols(); } else { this.goStep(1); } },
            onClose: (): void => { this.onClose(); }
          })
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
        .onAreaChange((_old: Area, area: Area): void => { this.headerHeightVp = Number(area.height); })
        Scroll() {
          Stack({ alignContent: Alignment.Top }) {
            if (this.step === 1) {
              Column() { this.stepOne() }.width('100%').transition(this.stepTransition())
            } else {
              Column() { this.stepTwo() }.width('100%').transition(this.stepTransition())
            }
          }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
        }
        .width('100%').align(Alignment.Top)
        .layoutWeight(this.fillSheet ? 1 : 0)
        .constraintSize({ maxHeight: this.bodyMaxHeight() })
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        Column() { this.footer() }.width('100%')
          .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.lg })
          .onAreaChange((_old: Area, area: Area): void => { this.footerHeightVp = Number(area.height); })
      }
      // The host-add sheet owns the responsive width on PC. A fixed 900vp
      // child overflows the centered system sheet (roughly 500vp on the
      // current PC profile), clipping the proxy choices and action buttons.
      // Keep the SSH flow inside its parent just like the other host flows.
      .width('100%')
      .height(this.fillSheet ? '100%' : 'auto')
      .padding({ top: AppSpace.sheetPadding, bottom: AppSpace.xxl })
      .backgroundColor(this.pal().sheetBg)
    }
  }
}
