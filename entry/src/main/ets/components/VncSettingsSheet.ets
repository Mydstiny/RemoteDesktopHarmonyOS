import { liquidSlider } from './ui/LiquidSlider';
import { Binding, UIUtils } from '@kit.ArkUI';
import { appUiAccentTextOnSurface, appUiButtonFill, appUiSwitchOnColor } from '../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { SlidingSegment, SlidingSegmentTone } from './SlidingSegment';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppBanner, AppBannerKind } from './ui/AppBanner';
import { AppChoiceRow } from './ui/AppChoiceRow';
import { AppFormField } from './ui/AppFormField';
import { AppToastKind, appConfirm, appToast } from './ui/AppFeedback';
import { common } from '@kit.AbilityKit';
import { DataCrypto } from '../services/DataCrypto';
import { VncSettingsService } from '../services/VncSettingsService';
import { VncGatewayService, VncGatewayView } from '../services/VncGatewayService';
import { isSelectableVncDefaultGateway, VncSelectableGateway } from '../services/VncHostDefaultsPolicy';
import {
  VncSettingsValues,
  VncTransport,
  VncScalingMode,
  VncSecurityPolicy,
  VncDisplayScaleMode,
  VncImageQualityPreset,
  VncPreferredEncoding,
  VncColorDepth,
  VncLocalCursorMode,
  defaultVncSettings
} from '../services/VncModelPolicy';
import {
  SETTINGS_SHEET_VNC_CLIPBOARD,
  SETTINGS_SHEET_VNC_CONNECTION,
  SETTINGS_SHEET_VNC_DISPLAY,
  SETTINGS_SHEET_VNC_GATEWAY,
  SETTINGS_SHEET_VNC_HOSTS,
  SETTINGS_SHEET_VNC_INPUT,
  SETTINGS_SHEET_VNC_PERFORMANCE,
  SETTINGS_SHEET_VNC_SECURITY,
  SETTINGS_SHEET_VNC_TIMEOUT,
  SETTINGS_SHEET_VNC_TRUST
} from '../services/SettingsSheetRoutePolicy';
import { Palette, themePalette } from '../common/Theme';
import { VncSheetScaffold } from './vnc/VncSheetScaffold';
import { VNC_REVERSE_WHEEL_KEY } from '../services/RemoteWheelPreferencePolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** The stored values behind each capsule slider, in option order. */
const VNC_SCALE_MODES: string[] = ['fit', '100', 'integer', 'custom'];
const VNC_SCALE_SCALING: string[] = ['fit', 'one_to_one', 'integer', 'fit'];
const VNC_QUALITY_PRESETS: string[] = ['speed', 'balanced', 'quality', 'custom'];
const VNC_ENCODINGS: string[] = ['auto', 'zrle', 'raw', 'hextile', 'tight'];
const VNC_COLOR_DEPTHS: string[] = ['auto', '32', '16', '8'];
const VNC_FRAME_RATES: number[] = [15, 30, 60, 0];
const VNC_CURSOR_MODES: string[] = ['auto', 'arrow', 'circle', 'hidden'];
const VNC_REFRESH_MS: number[] = [250, 500, 1000];
const VNC_SECURITY_POLICIES: string[] = ['secure_only', 'trusted_network', 'allow_plaintext'];

/**
 * A leaf VNC settings surface hosted by HostListPage's single bindSheet.
 *
 * This component owns only VNC settings. Trust records are managed by the
 * shared certificate manager opened through the callback below. Host and gateway
 * management deliberately returns to their owning directories through the
 * callbacks instead of nesting another sheet or touching RustDesk state.
 */
@Component
export struct VncSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageLink(VNC_REVERSE_WHEEL_KEY) vncReverseWheelPreference: boolean = false;
  @Prop mode: number = SETTINGS_SHEET_VNC_CONNECTION;
  onClose: () => void = (): void => {};
  onOpenHostManager: () => void = (): void => {};
  onOpenGatewayManager: () => void = (): void => {};
  onOpenTrustManager: () => void = (): void => {};
  onSaved: () => void = (): void => {};
  onReverseWheelSaved: (reverse: boolean) => boolean = (_reverse: boolean): boolean => true;
  onDirtyChanged: (dirty: boolean) => void = (_dirty: boolean): void => {};

  @State defaultTransport: VncTransport = 'direct_tcp';
  @State defaultPortText: string = '5900';
  @State connectTimeoutText: string = '10000';
  @State authTimeoutText: string = '15000';
  @State firstFrameTimeoutText: string = '15000';
  @State viewOnly: boolean = false;
  @State controlMode: number = 0;
  @State showDiagnostics: boolean = false;
  @State scalingMode: VncScalingMode = 'fit';
  @State displayScaleMode: VncDisplayScaleMode = 'fit';
  @State customScalePercent: number = 100;
  @State imageQualityPreset: VncImageQualityPreset = 'balanced';
  @State preferredEncoding: VncPreferredEncoding = 'auto';
  @State colorDepth: VncColorDepth = 'auto';
  @State frameRateLimit: number = 30;
  @State jpegQuality: number = 6;
  @State jpegEnabled: boolean = false;
  @State localCursorMode: VncLocalCursorMode = 'auto';
  @State touchpadSpeed: number = 100;
  @State reverseWheel: boolean = false;
  @State swapMouseButtons: boolean = false;
  @State diagnosticsExpanded: boolean = false;
  @State diagnosticsRefreshMs: number = 500;
  @State diagnosticsMetricMask: number = 63;
  @State clipboardEnabled: boolean = false;
  @State securityPolicy: VncSecurityPolicy = 'secure_only';
  @State defaultGatewayId: string = '';
  @State syncPreferences: boolean = true;
  @State syncHosts: boolean = true;
  @State syncGateways: boolean = true;
  @State syncSecrets: boolean = false;
  @State syncTrust: boolean = false;
  @State gateways: VncGatewayView[] = [];
  @State cryptoReady: boolean = false;
  @State errorText: string = '';
  @State dirty: boolean = false;
  @State saving: boolean = false;

  private readonly settings: VncSettingsService = VncSettingsService.getInstance();
  private readonly gatewayService: VncGatewayService = VncGatewayService.getInstance();
  private settingsUnsubscribe: (() => void) | null = null;
  private gatewayUnsubscribe: (() => void) | null = null;
  private cryptoUnsubscribe: (() => void) | null = null;
  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  aboutToAppear(): void {
    const context: common.Context = getContext(this) as common.Context;
    this.settings.init(context);
    this.gatewayService.init(context);
    this.settingsUnsubscribe = this.settings.onChange((): void => { this.load(); });
    this.gatewayUnsubscribe = this.gatewayService.onChange((): void => { this.loadGateways(); });
    this.cryptoUnsubscribe = DataCrypto.getInstance().onStateChange((_ready: boolean, _configured: boolean): void => {
      this.cryptoReady = DataCrypto.getInstance().isReady();
    });
    this.load();
    this.loadGateways();
  }

  aboutToDisappear(): void {
    if (this.settingsUnsubscribe) { this.settingsUnsubscribe(); this.settingsUnsubscribe = null; }
    if (this.gatewayUnsubscribe) { this.gatewayUnsubscribe(); this.gatewayUnsubscribe = null; }
    if (this.cryptoUnsubscribe) { this.cryptoUnsubscribe(); this.cryptoUnsubscribe = null; }
  }

  private load(): void {
    const values: VncSettingsValues = this.settings.get();
    this.defaultTransport = values.defaultTransport === 'direct_tcp' ||
      values.defaultTransport === 'ultravnc_repeater' ? values.defaultTransport : 'direct_tcp';
    this.defaultPortText = values.defaultPort.toString();
    this.connectTimeoutText = values.connectTimeoutMs.toString();
    this.authTimeoutText = values.authTimeoutMs.toString();
    this.firstFrameTimeoutText = values.firstFrameTimeoutMs.toString();
    this.viewOnly = values.viewOnly;
    this.controlMode = values.controlMode;
    this.showDiagnostics = values.showDiagnostics;
    this.scalingMode = values.scalingMode;
    this.displayScaleMode = values.displayScaleMode;
    this.customScalePercent = values.customScalePercent;
    this.imageQualityPreset = values.imageQualityPreset;
    this.preferredEncoding = values.preferredEncoding;
    this.colorDepth = values.colorDepth;
    this.frameRateLimit = values.frameRateLimit;
    this.jpegQuality = values.jpegQuality;
    this.jpegEnabled = values.jpegEnabled;
    this.localCursorMode = values.localCursorMode;
    this.touchpadSpeed = values.touchpadSpeed;
    this.reverseWheel = this.vncReverseWheelPreference;
    this.swapMouseButtons = values.swapMouseButtons;
    this.diagnosticsExpanded = values.diagnosticsExpanded;
    this.diagnosticsRefreshMs = values.diagnosticsRefreshMs;
    this.diagnosticsMetricMask = values.diagnosticsMetricMask;
    this.clipboardEnabled = values.clipboardEnabled;
    this.securityPolicy = values.securityPolicy;
    this.defaultGatewayId = values.defaultGatewayId;
    this.syncPreferences = values.syncPreferences;
    this.syncHosts = values.syncHosts;
    this.syncGateways = values.syncGateways;
    this.syncSecrets = values.syncSecrets;
    this.syncTrust = values.syncTrust;
    this.cryptoReady = DataCrypto.getInstance().isReady();
    this.dirty = false;
    this.onDirtyChanged(false);
  }

  private markDirty(): void {
    if (!this.dirty) {
      this.dirty = true;
      this.onDirtyChanged(true);
    }
  }

  private loadGateways(): void {
    this.gateways = this.gatewayService.list();
  }

  private selectableGateways(): VncGatewayView[] {
    return this.gateways.filter((gateway: VncGatewayView): boolean => {
      const selectable: VncSelectableGateway = {
        id: gateway.id, userId: gateway.userId, transport: gateway.transport,
        repeaterMode: gateway.repeaterMode, enabled: gateway.enabled
      };
      return isSelectableVncDefaultGateway(selectable, this.gatewayService.currentUserId());
    });
  }

  private numberValue(text: string, fallback: number): number {
    const value: number = Number(text);
    return Number.isFinite(value) ? Math.floor(value) : fallback;
  }

  private settingsValues(): VncSettingsValues {
    const defaults: VncSettingsValues = defaultVncSettings();
    return {
      defaultTransport: this.defaultTransport,
      defaultPort: this.numberValue(this.defaultPortText, defaults.defaultPort),
      connectTimeoutMs: this.numberValue(this.connectTimeoutText, defaults.connectTimeoutMs),
      authTimeoutMs: this.numberValue(this.authTimeoutText, defaults.authTimeoutMs),
      firstFrameTimeoutMs: this.numberValue(this.firstFrameTimeoutText, defaults.firstFrameTimeoutMs),
      viewOnly: this.viewOnly,
      controlMode: this.controlMode,
      showDiagnostics: this.showDiagnostics,
      scalingMode: this.scalingMode,
      displayScaleMode: this.displayScaleMode,
      customScalePercent: this.customScalePercent,
      imageQualityPreset: this.imageQualityPreset,
      preferredEncoding: this.preferredEncoding,
      colorDepth: this.colorDepth,
      frameRateLimit: this.frameRateLimit,
      jpegQuality: this.jpegQuality,
      jpegEnabled: this.jpegEnabled,
      localCursorMode: this.localCursorMode,
      touchpadSpeed: this.touchpadSpeed,
      reverseWheel: this.reverseWheel,
      swapMouseButtons: this.swapMouseButtons,
      diagnosticsExpanded: this.diagnosticsExpanded,
      diagnosticsRefreshMs: this.diagnosticsRefreshMs,
      diagnosticsMetricMask: this.diagnosticsMetricMask,
      clipboardEnabled: this.clipboardEnabled,
      securityPolicy: this.securityPolicy,
      defaultGatewayId: this.defaultGatewayId.trim(),
      repeaterMode: 'mode12',
      syncPreferences: this.syncPreferences,
      syncHosts: this.syncHosts,
      syncGateways: this.syncGateways,
      syncSecrets: this.syncSecrets,
      syncTrust: this.syncTrust
    };
  }

  private save(): void {
    if (!this.dirty || this.saving) { return; }
    this.errorText = '';
    const current: VncSettingsValues = this.settings.get();
    const needsSecretConfirmation: boolean = this.syncSecrets && !current.syncSecrets;
    const needsTrustConfirmation: boolean = this.syncTrust && !current.syncTrust;
    const needsPlaintextConfirmation: boolean = this.securityPolicy === 'allow_plaintext' &&
      current.securityPolicy !== 'allow_plaintext';
    if (needsSecretConfirmation || needsTrustConfirmation || needsPlaintextConfirmation) {
      let message: string = '';
      if (needsSecretConfirmation) {
        const crypto: DataCrypto = DataCrypto.getInstance();
        message += crypto.isReady()
          ? t('vnc.vncsettingssheet.e27442', undefined, 'VNC 密码和网关令牌加密后保存到 VNC 同步数据。', this.i18nRevision)
          : crypto.isSetupComplete()
            ? t('vnc.vncsettingssheet.bf9156', undefined, '应用加密已锁定。现有加密数据会保留；新凭据可关闭「记住密码」后临时使用。', this.i18nRevision)
            : t('vnc.vncsettingssheet.a8e796', undefined, '应用加密未启用。明确选择记住密码的 VNC 凭据可能以未加密形式保存并进入 VNC 云同步数据，请确认风险。', this.i18nRevision);
      }
      if (needsTrustConfirmation) {
        message += (message === '' ? '' : '\n') + t('vnc.vncsettingssheet.8abd61', undefined, '信任指纹只同步记录，不会自动信任新设备。', this.i18nRevision);
      }
      if (needsPlaintextConfirmation) {
        message += (message === '' ? '' : '\n') + t('vnc.vncsettingssheet.65514f', undefined, '允许明文连接可能暴露密码和屏幕内容，请确认当前网络可信。', this.i18nRevision);
      }
      // 取消, back and tapping outside keep every edit in the draft so the user can change the risky one and save again.
      void appConfirm({
        title: t('vnc.vncsettingssheet.fc9cbb', undefined, '确认 VNC 安全设置', this.i18nRevision),
        message: message,
        confirmLabel: t('vnc.vncsettingssheet.706df2', undefined, '确认保存', this.i18nRevision),
        destructive: this.needsDangerousConfirmation(needsPlaintextConfirmation)
      }).then((confirmed: boolean): void => {
        if (confirmed) {
          void this.persistSettings();
        }
      });
      return;
    }
    void this.persistSettings();
  }

  private needsDangerousConfirmation(needsPlaintextConfirmation: boolean): boolean {
    return needsPlaintextConfirmation;
  }

  private async persistSettings(): Promise<void> {
    this.saving = true;
    try {
      // VncSettingsService emits synchronously and load() replaces this draft,
      // so capture the requested device-local value before saving. Keep the
      // legacy payload field unchanged: it is migration input for old builds,
      // not the authoritative per-device preference.
      const requestedReverseWheel: boolean = this.reverseWheel;
      const values: VncSettingsValues = this.settingsValues();
      values.reverseWheel = this.settings.get().reverseWheel;
      const result = await this.settings.save(values);
      if (!result.ok) {
        this.errorText = result.message;
        return;
      }
      if (!this.onReverseWheelSaved(requestedReverseWheel)) {
        this.errorText = t('vnc.vncsettingssheet.018d95', undefined, 'VNC 设置已保存，但滚轮方向偏好写入失败，请重试', this.i18nRevision);
        this.reverseWheel = requestedReverseWheel;
        this.dirty = true;
        this.onDirtyChanged(true);
        return;
      }
      this.vncReverseWheelPreference = requestedReverseWheel;
      this.reverseWheel = requestedReverseWheel;
      this.dirty = false;
      this.onDirtyChanged(false);
      appToast(t('vnc.vncsettingssheet.2f21ab', undefined, 'VNC 设置已保存', this.i18nRevision), AppToastKind.SUCCESS);
      this.onSaved();
    } finally {
      this.saving = false;
    }
  }

  private title(): string {
    if (this.mode === SETTINGS_SHEET_VNC_CONNECTION) { return t('vnc.vncsettingssheet.242a43', undefined, '连接默认值', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_TIMEOUT) { return t('vnc.vncsettingssheet.c06cea', undefined, '超时与连接行为', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_DISPLAY) { return t('vnc.vncsettingssheet.3f2cc2', undefined, '显示与画面', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_INPUT) { return t('vnc.vncsettingssheet.874745', undefined, '输入与光标', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_PERFORMANCE) { return t('vnc.vncsettingssheet.93167f', undefined, '性能监视看板', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_CLIPBOARD) { return t('vnc.vncsettingssheet.6415a1', undefined, 'VNC 剪贴板', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_SECURITY) { return t('vnc.vncsettingssheet.11a500', undefined, '安全策略与 TLS', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_TRUST) { return t('vnc.vncsettingssheet.f96fab', undefined, '证书与信任', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_HOSTS) { return t('vnc.vncsettingssheet.24ab41', undefined, 'VNC 主机管理', this.i18nRevision); }
    return t('vnc.vncsettingssheet.95a2db', undefined, 'VNC 网关管理', this.i18nRevision);
  }

  private subtitle(): string {
    return this.plainSubtitle();
  }

  /** What each sheet is for, in plain words without internal names. */
  private plainSubtitle(): string {
    if (this.mode === SETTINGS_SHEET_VNC_CONNECTION) { return t('vnc.vncsettingssheet.60daba', undefined, '连接 VNC 主机时默认使用的方式和端口', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_TIMEOUT) { return t('vnc.vncsettingssheet.69621b', undefined, '连接、认证和等待第一帧画面的时间上限', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_DISPLAY) { return t('vnc.vncsettingssheet.c26e27', undefined, '远程画面在本机的缩放方式和画质', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_INPUT) { return t('vnc.vncsettingssheet.6a6469', undefined, '鼠标与键盘默认可用，可按需切换只读', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_PERFORMANCE) { return t('vnc.vncsettingssheet.dd7ad9', undefined, '连接时显示帧率、送显和卡顿情况', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_CLIPBOARD) { return t('vnc.vncsettingssheet.1a3ee6', undefined, '只控制 VNC 的文本剪贴板', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_SECURITY) { return t('vnc.vncsettingssheet.fb0957', undefined, '连接时对加密的要求', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_TRUST) { return t('vnc.vncsettingssheet.8d9aae', undefined, '已信任的 VNC 服务器证书和指纹', this.i18nRevision); }
    if (this.mode === SETTINGS_SHEET_VNC_HOSTS) { return t('vnc.vncsettingssheet.c2fb57', undefined, '管理保存的 VNC 主机', this.i18nRevision); }
    return t('vnc.vncsettingssheet.5412c1', undefined, '管理 VNC 网关（Repeater）', this.i18nRevision);
  }

  /** A small caption above a group of choices. */
  @Builder private sectionLabel(text: string, top: number = 0) {
    Text(text).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontWeight(AppWeight.medium)
      .fontColor(this.pal().text2).width('100%').margin({ top: top, bottom: AppSpace.md })
  }

  /** An explanation under a group. */
  @Builder private note(text: string, bottom: number = AppSpace.lg) {
    Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
      .fontColor(this.pal().text2).width('100%').margin({ bottom: bottom })
  }

  /** `problem` is read while rendering, so its hint follows the typed text. */
  @Builder private field(label: string, placeholder: string, value: string, onChange: (value: string) => void,
    numeric: boolean = false, problem: () => string = (): string => '') {
    Column() {
      AppFormField({
        label: label,
        placeholder: placeholder,
        value: value,
        error: problem(),
        inputType: numeric ? InputType.Number : InputType.Normal,
        onChange: onChange
      })
    }.width('100%').margin({ bottom: AppSpace.lg })
  }

  private portProblem(): string {
    const value: number = Number(this.defaultPortText);
    return this.defaultPortText.trim() === '' || !Number.isInteger(value) || value < 1 || value > 65535 ?
      t('vnc.vncsettingssheet.0dfd30', undefined, '端口需在 1–65535 之间', this.i18nRevision) : '';
  }

  private timeoutProblem(text: string): string {
    const value: number = Number(text);
    return text.trim() === '' || !Number.isFinite(value) || value < 1000 ? t('vnc.vncsettingssheet.b87364', undefined, '不能小于 1000 毫秒', this.i18nRevision) : '';
  }

  /** A pick-one group: the capsule slider with the accent pill. `selected` is a binding so the pill follows a reload. */
  @Builder private segment(title: string, labels: string[], selected: Binding<number>,
    onSelect: (index: number) => void, bottom: number = AppSpace.lg) {
    Column() {
      SlidingSegment({ labels: labels, selected: selected.value, tone: SlidingSegmentTone.ACCENT, a11yPrefix: title,
        onSelect: onSelect })
    }.width('100%').margin({ bottom: bottom })
  }

  /** The option index of a stored value (the services normalise values, so a miss falls back to the first). */
  private textIndex(values: string[], value: string): number {
    return Math.max(0, values.indexOf(value));
  }

  private numberIndex(values: number[], value: number): number {
    return Math.max(0, values.indexOf(value));
  }

  /** `value` is a binding so the switch follows a reload of the draft (a builder parameter is passed by value). */
  @Builder private toggle(title: string, detail: string, value: Binding<boolean>, onChange: (value: boolean) => void) {
    Column() {
      AppSettingsSwitchRow({ title: title, detail: detail, isOn: value.value, onChange: onChange })
    }
    .width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).clip(true)
    .margin({ bottom: AppSpace.md })
  }

  /** A labelled slider with its value on the right; `value` is a binding so the number follows the drag. */
  @Builder private slider(label: string, value: Binding<number>, suffix: string, min: number, max: number,
    step: number, onChange: (value: number) => void) {
    Row() {
      Text(label).fontSize(AppType.footnote.size).fontColor(this.pal().text2).layoutWeight(1)
      Text(value.value.toString() + suffix).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
        .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
    }.width('100%')
    Slider({ style: SliderStyle.OutSet, value: value.value, min: min, max: max, step: step })
      .contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
      .accessibilityText(label)
      .onChange(onChange)
      .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget }).margin({ bottom: AppSpace.md })
  }

  @Builder private connectionContent() {
    Column() {
      this.sectionLabel(t('vnc.vncsettingssheet.6ca0ac', undefined, '默认传输', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.6ca0ac', undefined, '默认传输', this.i18nRevision), [t('vnc.vncdiagnosticshud.a1f653', undefined, 'TCP 直连', this.i18nRevision), 'Repeater'], UIUtils.makeBinding<number>(
        (): number => this.defaultTransport === 'ultravnc_repeater' ? 1 : 0), (index: number): void => {
        this.defaultTransport = index === 1 ? 'ultravnc_repeater' : 'direct_tcp'; this.markDirty();
      })
      this.field(t('vnc.vncsettingssheet.8ee35f', undefined, '默认端口', this.i18nRevision), '5900', this.defaultPortText, (value: string): void => {
        this.defaultPortText = value; this.markDirty();
      }, true, (): string => this.portProblem())
      if (this.defaultTransport === 'ultravnc_repeater') {
        this.defaultGatewayChoices()
      }
      this.note(t('vnc.vncsettingssheet.67ef26', undefined, 'WebSocket 网关和 SSH 隧道暂未开放，服务端就绪后会提供。', this.i18nRevision), 0)
    }.width('100%')
  }

  @Builder private defaultGatewayChoices() {
    Column() {
      this.sectionLabel(t('vnc.vncsettingssheet.e44b01', undefined, '默认网关', this.i18nRevision), AppSpace.xxs)
      if (this.selectableGateways().length === 0) {
        AppBanner({ kind: AppBannerKind.WARNING, message: t('vnc.vncsettingssheet.83ea4a', undefined, '当前账号还没有可用的网关，请先添加并启用。', this.i18nRevision) })
          .margin({ bottom: AppSpace.md })
        AppButton({ label: t('vnc.vncsettingssheet.92f0b2', undefined, '打开网关管理', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
          onTap: (): void => { this.onOpenGatewayManager(); } })
      } else {
        Column({ space: AppSpace.sm }) {
          // The key carries the selection: AppChoiceRow's `selected` is fixed when the row is built.
          ForEach(this.selectableGateways(), (gateway: VncGatewayView) => {
            AppChoiceRow({
              title: gateway.label === '' ? gateway.host : gateway.label,
              detail: gateway.host + ':' + gateway.port.toString(),
              selected: this.defaultGatewayId === gateway.id,
              carded: true,
              onTap: (): void => {
                this.defaultGatewayId = gateway.id;
                this.markDirty();
              }
            })
          }, (gateway: VncGatewayView): string => gateway.id + ':' + gateway.updatedAt.toString() +
            (this.defaultGatewayId === gateway.id ? ':on' : ''))
        }.width('100%')
      }
    }.width('100%').margin({ bottom: AppSpace.lg })
  }

  @Builder private timeoutContent() {
    Column() {
      this.field(t('vnc.vncsettingssheet.ec6931', undefined, '连接超时（毫秒）', this.i18nRevision), '10000', this.connectTimeoutText, (value: string): void => {
        this.connectTimeoutText = value; this.markDirty();
      }, true, (): string => this.timeoutProblem(this.connectTimeoutText))
      this.field(t('vnc.vncsettingssheet.6f0cbd', undefined, '认证超时（毫秒）', this.i18nRevision), '15000', this.authTimeoutText, (value: string): void => {
        this.authTimeoutText = value; this.markDirty();
      }, true, (): string => this.timeoutProblem(this.authTimeoutText))
      this.field(t('vnc.vncsettingssheet.35258e', undefined, '首帧超时（毫秒）', this.i18nRevision), '15000', this.firstFrameTimeoutText, (value: string): void => {
        this.firstFrameTimeoutText = value; this.markDirty();
      }, true, (): string => this.timeoutProblem(this.firstFrameTimeoutText))
      this.note(t('vnc.vncsettingssheet.d70392', undefined, '最小值为 1000 毫秒。连接失败只结束当前 VNC 会话，不改变其他协议的重试策略。', this.i18nRevision))
    }.width('100%')
  }

  @Builder private displayContent() {
    Column() {
      this.sectionLabel(t('vnc.vncsettingssheet.44606b', undefined, '本地缩放', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.44606b', undefined, '本地缩放', this.i18nRevision), [t('vnc.vncsettingssheet.1516b7', undefined, '适应窗口', this.i18nRevision), '100%', t('vnc.vncsettingssheet.ea843b', undefined, '整数倍率', this.i18nRevision), t('vnc.vncsettingssheet.c49333', undefined, '自定义', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.textIndex(VNC_SCALE_MODES, this.displayScaleMode)), (index: number): void => {
        this.displayScaleMode = VNC_SCALE_MODES[index] as VncDisplayScaleMode;
        this.scalingMode = VNC_SCALE_SCALING[index] as VncScalingMode;
        this.markDirty();
      }, AppSpace.md)
      if (this.displayScaleMode === 'custom') {
        this.slider(t('vnc.vncsettingssheet.d49e65', undefined, '缩放比例', this.i18nRevision), UIUtils.makeBinding<number>((): number => this.customScalePercent), '%', 50, 300, 5,
          (value: number): void => { this.customScalePercent = Math.round(value); this.markDirty(); })
      }
      Row({ space: AppSpace.lg }) {
        Column({ space: AppSpace.xxs }) {
          Text(t('vnc.vncsettingssheet.68e76b', undefined, '远端分辨率', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text)
          Text(t('vnc.vncsettingssheet.ba5a4e', undefined, '连接后由 VNC 服务器报告，实际值显示在性能看板', this.i18nRevision))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
          .borderRadius(AppRadius.sm).backgroundColor(this.pal().surface)
      }.width('100%').margin({ bottom: AppSpace.md }).accessibilityGroup(true)
      this.note(t('vnc.vncsettingssheet.87a7c7', undefined, 'macOS 标准 VNC 会报告当前远端分辨率，但本应用不能强制改变它。请在 Mac「系统设置 → 显示器」中调整远端分辨率。', this.i18nRevision))

      this.sectionLabel(t('vnc.vncsettingssheet.7448a3', undefined, '画质预设', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.7448a3', undefined, '画质预设', this.i18nRevision), [t('vnc.vncsettingssheet.a5a449', undefined, '极速', this.i18nRevision), t('vnc.vncsettingssheet.48bf60', undefined, '均衡', this.i18nRevision), t('vnc.vncsettingssheet.82f516', undefined, '质量', this.i18nRevision), t('vnc.vncsettingssheet.c49333', undefined, '自定义', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.textIndex(VNC_QUALITY_PRESETS, this.imageQualityPreset)), (index: number): void => {
        this.imageQualityPreset = VNC_QUALITY_PRESETS[index] as VncImageQualityPreset; this.markDirty();
      }, AppSpace.md)
      this.note(t('vnc.vncsettingssheet.006214', undefined, '色深选「自动」时，极速和超过约 420 万像素的均衡档使用 8 位色；连接较老的服务端（包括 macOS 屏幕共享）会自动改用 16 位色，避免连不上。画质档和手动选的 16/32 位保持原样。', this.i18nRevision))

      this.sectionLabel(t('vnc.vncsettingssheet.9a39a9', undefined, '编码偏好', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.9a39a9', undefined, '编码偏好', this.i18nRevision), [t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', this.i18nRevision), 'ZRLE', 'RAW', 'Hextile', t('vnc.vncsettingssheet.a27ec0', undefined, 'Tight 无损', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.textIndex(VNC_ENCODINGS, this.preferredEncoding)), (index: number): void => {
        this.preferredEncoding = VNC_ENCODINGS[index] as VncPreferredEncoding; this.markDirty();
      }, AppSpace.md)
      this.note(t('vnc.vncsettingssheet.d7b664', undefined, '自动模式依次请求 ZRLE、Hextile，服务器也可使用 RAW/CopyRect。Tight 默认无损；开启 JPEG 后可减少照片和视频的传输量。看板显示实际收到的编码。', this.i18nRevision))
      if (this.preferredEncoding === 'tight') {
        this.toggle(t('vnc.vncsettingssheet.17f0ed', undefined, 'JPEG 有损压缩', this.i18nRevision), t('vnc.vncsettingssheet.f66502', undefined, '只在 Tight 和 16/32 位色下请求；服务器可能忽略质量建议。关闭后使用无损 Tight。', this.i18nRevision),
          UIUtils.makeBinding<boolean>((): boolean => this.jpegEnabled),
          (value: boolean): void => { this.jpegEnabled = value; this.markDirty(); })
        if (this.jpegEnabled) {
          this.slider(t('vnc.vncsettingssheet.9c87fc', undefined, 'JPEG 质量请求', this.i18nRevision), UIUtils.makeBinding<number>((): number => this.jpegQuality), ' / 9', 0, 9, 1,
            (value: number): void => { this.jpegQuality = Math.round(value); this.markDirty(); })
          this.note(t('vnc.vncsettingssheet.842f38', undefined, '数值越高，质量建议越高；8 位色使用无损编码。', this.i18nRevision))
        }
      }

      this.sectionLabel(t('vnc.vncsettingssheet.f79e99', undefined, '色深', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.f79e99', undefined, '色深', this.i18nRevision), [t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', this.i18nRevision), t('vnc.vncsettingssheet.18f118', undefined, '32 位', this.i18nRevision), t('vnc.vncsettingssheet.998340', undefined, '16 位', this.i18nRevision), t('vnc.vncsettingssheet.6ae512', undefined, '8 位', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.textIndex(VNC_COLOR_DEPTHS, this.colorDepth)), (index: number): void => {
        this.colorDepth = VNC_COLOR_DEPTHS[index] as VncColorDepth; this.markDirty();
      })

      this.sectionLabel(t('vnc.vncdiagnosticshud.dc812f', undefined, '帧率上限', this.i18nRevision))
      this.segment(t('vnc.vncdiagnosticshud.dc812f', undefined, '帧率上限', this.i18nRevision), ['15', '30', '60', t('vnc.vncsettingssheet.09c4fc', undefined, '不限', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.numberIndex(VNC_FRAME_RATES, this.frameRateLimit)), (index: number): void => {
        this.frameRateLimit = VNC_FRAME_RATES[index]; this.markDirty();
      })
    }.width('100%')
  }

  @Builder private inputContent() {
    Column() {
      this.toggle(t('vnc.vncsettingssheet.698fbc', undefined, '只读连接', this.i18nRevision), t('vnc.vncsettingssheet.c7d18a', undefined, '开启后禁止 VNC 键盘、鼠标和触控输入', this.i18nRevision),
        UIUtils.makeBinding<boolean>((): boolean => this.viewOnly),
        (value: boolean): void => { this.viewOnly = value; this.markDirty(); })
      this.sectionLabel(t('vnc.vncsettingssheet.3bf904', undefined, '默认控制模式', this.i18nRevision), AppSpace.md)
      this.segment(t('vnc.vncsettingssheet.3bf904', undefined, '默认控制模式', this.i18nRevision), [t('vnc.vncsessiontoolbar.d19ab1', undefined, '触控板', this.i18nRevision), t('vnc.vncsettingssheet.3f2ef3', undefined, '直接触控', this.i18nRevision), t('vnc.vncsettingssheet.8756d8', undefined, '键盘鼠标', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.controlMode === 1 || this.controlMode === 2 ? this.controlMode : 0), (index: number): void => {
        this.controlMode = index; this.markDirty();
      })

      this.sectionLabel(t('vnc.vncsettingssheet.c7e8f4', undefined, '本地光标', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.c7e8f4', undefined, '本地光标', this.i18nRevision), [t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', this.i18nRevision), t('vnc.vncsettingssheet.890a61', undefined, '箭头', this.i18nRevision), t('vnc.vncsettingssheet.8fba6c', undefined, '圆点', this.i18nRevision), t('vnc.vncsettingssheet.bb0e7e', undefined, '隐藏', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.textIndex(VNC_CURSOR_MODES, this.localCursorMode)), (index: number): void => {
        this.localCursorMode = VNC_CURSOR_MODES[index] as VncLocalCursorMode; this.markDirty();
      }, AppSpace.md)
      this.note(t('vnc.vncsettingssheet.6a14dd', undefined, '「自动」跟随「显示与交互 > 触控板鼠标样式」里的 VNC 选项。服务器没有下发光标形状时，「隐藏」会改用圆点，避免鼠标位置完全不可见。', this.i18nRevision))

      this.slider(t('vnc.vncsettingssheet.bf3c8c', undefined, '触控板速度', this.i18nRevision), UIUtils.makeBinding<number>((): number => this.touchpadSpeed), '%', 50, 200, 5,
        (value: number): void => { this.touchpadSpeed = Math.round(value); this.markDirty(); })
      this.toggle(t('vnc.vncsettingssheet.cb4e5a', undefined, '反转滚轮方向', this.i18nRevision), t('vnc.vncsettingssheet.ea8277', undefined, '与「显示与交互 > 远程滚轮」中的 VNC 共用；滚轮速度也在那里调', this.i18nRevision),
        UIUtils.makeBinding<boolean>((): boolean => this.reverseWheel),
        (value: boolean): void => { this.reverseWheel = value; this.markDirty(); })
      this.toggle(t('vnc.vncsettingssheet.2d0391', undefined, '交换左右键', this.i18nRevision), t('vnc.vncsettingssheet.36f9ce', undefined, '左键与右键互换，只作用于 VNC', this.i18nRevision),
        UIUtils.makeBinding<boolean>((): boolean => this.swapMouseButtons),
        (value: boolean): void => { this.swapMouseButtons = value; this.markDirty(); })
    }.width('100%')
  }

  @Builder private performanceContent() {
    Column() {
      this.toggle(t('vnc.vncsettingssheet.8ffad5', undefined, '显示性能监视看板', this.i18nRevision), t('vnc.vncsettingssheet.224848', undefined, '连接后显示帧率、送显、停滞、分辨率和编码实况', this.i18nRevision),
        UIUtils.makeBinding<boolean>((): boolean => this.showDiagnostics),
        (value: boolean): void => { this.showDiagnostics = value; this.markDirty(); })
      this.toggle(t('vnc.vncsettingssheet.5670be', undefined, '连接后默认展开', this.i18nRevision), t('vnc.vncsettingssheet.63b96b', undefined, '关闭时仅显示可拖动的 FPS 胶囊', this.i18nRevision),
        UIUtils.makeBinding<boolean>((): boolean => this.diagnosticsExpanded),
        (value: boolean): void => { this.diagnosticsExpanded = value; this.markDirty(); })
      this.sectionLabel(t('vnc.vncsettingssheet.042400', undefined, '采样频率', this.i18nRevision), AppSpace.md)
      this.segment(t('vnc.vncsettingssheet.042400', undefined, '采样频率', this.i18nRevision), ['250 ms', '500 ms', '1000 ms'], UIUtils.makeBinding<number>(
        (): number => this.numberIndex(VNC_REFRESH_MS, this.diagnosticsRefreshMs)), (index: number): void => {
        this.diagnosticsRefreshMs = VNC_REFRESH_MS[index]; this.markDirty();
      })
      this.sectionLabel(t('vnc.vncsettingssheet.e4b11f', undefined, '指标范围', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.e4b11f', undefined, '指标范围', this.i18nRevision), [t('vnc.vncsettingssheet.ffe630', undefined, '核心指标', this.i18nRevision), t('vnc.vncsettingssheet.423045', undefined, '完整指标', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.diagnosticsMetricMask === 31 ? 0 : 1), (index: number): void => {
        this.diagnosticsMetricMask = index === 0 ? 31 : 63; this.markDirty();
      }, AppSpace.md)
      this.note(t('vnc.vncsettingssheet.17e070', undefined, '性能看板使用 VNC 独立开关和采样频率，不读取 RustDesk Pro 看板设置。', this.i18nRevision))
    }.width('100%')
  }

  @Builder private clipboardContent() {
    Column() {
      this.toggle(t('vnc.vncsettingssheet.3ab743', undefined, '文本剪贴板', this.i18nRevision), t('vnc.vncsettingssheet.f38596', undefined, '服务器支持剪贴板时同步纯文本，默认关闭', this.i18nRevision),
        UIUtils.makeBinding<boolean>((): boolean => this.clipboardEnabled),
        (value: boolean): void => { this.clipboardEnabled = value; this.markDirty(); })
      this.note(t('vnc.vncsettingssheet.1bbe74', undefined, '该开关不启用文件粘贴，不读取 RustDesk 或 RDP 的剪贴板设置。服务器不支持剪贴板时会保持关闭。', this.i18nRevision))
    }.width('100%')
  }

  @Builder private securityContent() {
    Column() {
      this.sectionLabel(t('vnc.vncsettingssheet.d2cbf3', undefined, '连接安全策略', this.i18nRevision))
      this.segment(t('vnc.vncsettingssheet.d2cbf3', undefined, '连接安全策略', this.i18nRevision), [t('vnc.vncsettingssheet.bf7943', undefined, '仅加密', this.i18nRevision), t('vnc.vncsettingssheet.3e9025', undefined, '可信网络', this.i18nRevision), t('vnc.vncsettingssheet.455470', undefined, '允许明文', this.i18nRevision)], UIUtils.makeBinding<number>(
        (): number => this.textIndex(VNC_SECURITY_POLICIES, this.securityPolicy)), (index: number): void => {
        this.securityPolicy = VNC_SECURITY_POLICIES[index] as VncSecurityPolicy; this.markDirty();
      })
      if (this.securityPolicy === 'allow_plaintext') {
        AppBanner({ kind: AppBannerKind.WARNING, message: t('vnc.vncsettingssheet.ca198c', undefined, '允许明文只适合受控网络，连接卡片会明确标出风险。', this.i18nRevision) })
          .margin({ bottom: AppSpace.lg })
      } else {
        Text(this.securityPolicy === 'secure_only'
          ? t('vnc.vncsettingssheet.87fadb', undefined, '只接受 TLS 或已信任公钥的 RSA-AES 加密连接；都不满足时连接失败，不会发送密码。', this.i18nRevision)
          : t('vnc.vncsettingssheet.c280df', undefined, '允许可信局域网使用明文，但仍建议优先启用 TLS。', this.i18nRevision))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).width('100%').margin({ bottom: AppSpace.lg })
      }
    }.width('100%')
  }

  @Builder private trustContent() {
    Column() {
      this.note(t('vnc.vncsettingssheet.ca701f', undefined, 'VNC TLS 证书信任由「数据安全」中的统一管理器维护。云恢复记录不会自动转为本机信任。', this.i18nRevision))
      AppButton({ label: t('vnc.vncsettingssheet.65c283', undefined, '打开 VNC TLS 证书信任管理', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
        onTap: (): void => { this.onOpenTrustManager(); } })
      Column() {
        this.note(t('vnc.vncsettingssheet.795426', undefined, '也可以从设置里的「数据安全」打开同一个管理器。', this.i18nRevision), 0)
      }.width('100%').margin({ top: AppSpace.md })
    }.width('100%')
  }

  @Builder private directoryContent(hosts: boolean) {
    Column() {
      Text(hosts ? t('vnc.vncsettingssheet.d6c347', undefined, '在 VNC 主机目录里添加、编辑、删除和连接主机。', this.i18nRevision) : t('vnc.vncsettingssheet.ad68b6', undefined, '在「中继服务器」页添加、编辑网关并测试连通性。', this.i18nRevision))
        .fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.pal().text2)
        .width('100%').margin({ bottom: AppSpace.lg })
      AppButton({ label: hosts ? t('vnc.vncsettingssheet.d3ee9a', undefined, '打开 VNC 主机目录', this.i18nRevision) : t('vnc.vncsettingssheet.e59fc5', undefined, '打开中继服务器目录', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
        onTap: (): void => { if (hosts) { this.onOpenHostManager(); } else { this.onOpenGatewayManager(); } } })
    }.width('100%')
  }

  private hasSaveAction(): boolean {
    return this.mode === SETTINGS_SHEET_VNC_CONNECTION ||
      this.mode === SETTINGS_SHEET_VNC_TIMEOUT ||
      this.mode === SETTINGS_SHEET_VNC_DISPLAY ||
      this.mode === SETTINGS_SHEET_VNC_INPUT ||
      this.mode === SETTINGS_SHEET_VNC_PERFORMANCE ||
      this.mode === SETTINGS_SHEET_VNC_CLIPBOARD ||
      this.mode === SETTINGS_SHEET_VNC_SECURITY;
  }

  @Builder private sheetBody() {
    Column() {
      if (this.mode === SETTINGS_SHEET_VNC_CONNECTION) {
        this.connectionContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_TIMEOUT) {
        this.timeoutContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_DISPLAY) {
        this.displayContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_INPUT) {
        this.inputContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_PERFORMANCE) {
        this.performanceContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_CLIPBOARD) {
        this.clipboardContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_SECURITY) {
        this.securityContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_TRUST) {
        this.trustContent()
      } else if (this.mode === SETTINGS_SHEET_VNC_HOSTS) {
        this.directoryContent(true)
      } else {
        this.directoryContent(false)
      }
      if (this.errorText !== '') {
        AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText }).margin({ top: AppSpace.lg })
      }
    }.width('100%')
  }

  @Builder private saveFooter() {
    AppButton({
      label: this.saving ? t('vnc.vncsettingssheet.6644f0', undefined, '正在保存…', this.i18nRevision) : t('vnc.vncsettingssheet.fadf24', undefined, '保存', this.i18nRevision),
      kind: AppButtonKind.PRIMARY,
      buttonSize: AppButtonSize.LG,
      stretch: true,
      loading: this.saving,
      isEnabled: this.dirty && !this.saving,
      onTap: (): void => { this.save(); }
    }).layoutWeight(1)
  }

  build() {
    VncSheetScaffold({
      title: this.title(),
      subtitle: this.subtitle(),
      showFooter: this.hasSaveAction(),
      onLeadingAction: (): void => { this.onClose(); },
      contentBuilder: (): void => { this.sheetBody(); },
      footerBuilder: (): void => { this.saveFooter(); }
    })
  }
}
