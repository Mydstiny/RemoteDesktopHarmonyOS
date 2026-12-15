import { appUiAccentInk, appUiButtonFill, appUiOnAccentText, appUiSwitchOnColor, appUiTint } from '../../common/AppUiColorPolicy';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, AppTheme, Palette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { AppButton, AppButtonKind } from '../ui/AppButton';
import { SessionGlassTone, sessionGlass, sessionGlassPalette } from '../../common/SessionGlass';
import { MoonlightInputControlMode } from '../../model/MoonlightModels';
import {
  MoonlightControlCenterLayout,
  moonlightControlCenterLayout
} from '../../services/MoonlightUiPolicy';
import {
  MoonlightDesktopFlipAxis,
  MoonlightDesktopFlipMode,
  MoonlightDesktopFlipState,
  moonlightDesktopFlipState,
  toggleMoonlightDesktopFlipAxis
} from '../../services/MoonlightDesktopFlipPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { HostScopeDot } from '../hostsession/HostScopeDot';
import { HostScopeGroupHeader } from '../hostsession/HostScopeGroupHeader';
import { HostSessionSettingItem, hostSessionCanApplyToAll } from '../../services/hostsession/HostSessionSettingPolicy';
import { RemoteWheelSpeedControl } from '../RemoteWheelSpeedControl';
import { normalizeRemoteWheelSpeed, remoteWheelSpeedLabel } from '../../services/RemoteWheelPreferencePolicy';
import {
  HS_TOUCHPAD_GESTURE,
  MOONLIGHT_HS_PINCH_ZOOM,
  MOONLIGHT_HS_REVERSE_WHEEL,
  MOONLIGHT_HS_WHEEL_SPEED,
  HostSessionSettingCatalog,
  MOONLIGHT_HS_BITRATE,
  MOONLIGHT_HS_DIAGNOSTICS,
  MOONLIGHT_HS_FPS,
  MOONLIGHT_HS_PORTRAIT_MODE,
  MOONLIGHT_HS_RESOLUTION,
  MOONLIGHT_HS_TOUCHPAD_SPEED
} from '../../services/hostsession/HostSessionSettingCatalog';
import {
  MoonlightHostScopeCard,
  moonlightHostScopeCardKeys,
  moonlightHostScopeOwn
} from '../../services/hostsession/MoonlightHostScopePanelPolicy';
import {
  DEFAULT_TOUCHPAD_GESTURE_SCHEME,
  TouchpadGestureScheme,
  normalizeTouchpadGestureScheme,
  touchpadGestureSchemeLabel,
  touchpadGestureSchemeSummary
} from '../../services/TouchGestureTimingPolicy';
import { liquidSwitch } from '../ui/LiquidSwitch';
import { sessionEdgeFade } from '../../common/SessionEdgeFade';

export type MoonlightControlMode = MoonlightInputControlMode;

/** Virtual trackpad speed choices shown in 控制. */
const MOONLIGHT_TOUCHPAD_SPEED_CHOICES: number[] = [0.6, 0.8, 1.0, 1.3, 1.6, 2.0];
/** Live quality choices: up to five each, so they sit on one capsule slider. */
const MOONLIGHT_QUALITY_BITRATES: number[] = [10000, 20000, 40000, 60000, 80000];
const MOONLIGHT_QUALITY_FPS: number[] = [30, 60, 90, 120];
const MOONLIGHT_CONTROL_MODES: MoonlightInputControlMode[] = ['adaptive', 'keyboardMouse', 'trackpad'];
/** After a mode tap the pill waits this long for the page to commit it (键鼠 asks for the keyboard type first). */
const MOONLIGHT_CONTROL_MODE_SETTLE_MS: number = 400;
/** Where a row divider starts: past the row's padding and its 40vp icon block. */
const ROW_DIVIDER_INSET: number = 60;

@Component
export struct MoonlightControlCenter {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @StorageProp('isPadDevice') isPadDevice: boolean = false;
  @Prop viewportWidth: number = 0;
  @Prop viewportHeight: number = 0;
  @Prop hostName: string = '';
  @Prop appName: string = '';
  @Prop durationLabel: string = '00:00';
  @Prop negotiatedSummary: string = t('moonlight.moonlightcontrolcenter.e8231a', undefined, '等待建立串流');
  @Prop controlMode: MoonlightControlMode = 'adaptive';
  @Prop audioAvailable: boolean = false;
  @Prop pipAvailable: boolean = false;
  @Prop controllerAvailable: boolean = false;
  @Prop physicalControllerPathReady: boolean = false;
  @Prop keyboardAvailable: boolean = false;
  @Prop diagnosticsVisible: boolean = false;
  @Prop canvasResetAvailable: boolean = false;
  @Prop desktopFlipAvailable: boolean = false;
  @Prop desktopFlipMode: MoonlightDesktopFlipMode = 'reset';
  // What the Pad and phone rail used to carry itself; the rail now keeps only the panel, keyboard, pointer mode,
  // controller and 断开.
  @Prop railExtras: boolean = false;
  @Prop portraitEnabled: boolean = false;
  @Prop portraitActive: boolean = false;
  onTogglePortrait: () => void = (): void => {};
  onClose: () => void = (): void => {};
  onOpenKeyboard: () => void = (): void => {};
  onOpenModifiers: () => void = (): void => {};
  onOpenController: () => void = (): void => {};
  onControlMode: (mode: MoonlightControlMode) => void = (_mode: MoonlightControlMode): void => {};
  /** Virtual trackpad pointer speed (factor), kept for this host. */
  @Prop touchpadSpeed: number = 1.0;
  onTouchpadSpeed: (speed: number) => void = (_speed: number): void => {};
  /** Touchpad single-finger scheme (设置 › 显示与交互 › 触控板单指手势). */
  @Prop touchpadGestureScheme: TouchpadGestureScheme = DEFAULT_TOUCHPAD_GESTURE_SCHEME;
  onTouchpadGestureScheme: (scheme: TouchpadGestureScheme) => void = (_scheme: TouchpadGestureScheme): void => {};
  /** 滚轮 and 手势缩放 of this host. */
  @Prop pinchZoomEnabled: boolean = false;
  @Prop reverseWheel: boolean = false;
  @Prop wheelSpeed: number = 100;
  onPinchZoom: (on: boolean) => void = (_on: boolean): void => {};
  onReverseWheel: (on: boolean) => void = (_on: boolean): void => {};
  onWheelSpeed: (speed: number) => void = (_speed: number): void => {};
  onEnterPip: () => void = (): void => {};
  onToggleDiagnostics: () => void = (): void => {};
  onResetCanvas: () => void = (): void => {};
  onObserveVideoOrientation: (orientation: number) => void = (_orientation: number): void => {};
  onSetDesktopFlipMode: (mode: MoonlightDesktopFlipMode) => void =
    (_mode: MoonlightDesktopFlipMode): void => {};
  onDisconnect: () => void = (): void => {};
  /** 会话设置跟随主机 (M6): the items this host changed on its own (MOONLIGHT_HS_*) and what to do with them. */
  @Prop scopeOverridden: string[] = [];
  /** Something is only listed in the summary: its row shows although nothing is counted. */
  @Prop scopeSummaryExtra: boolean = false;
  onScopeApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onScopeFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};
  onScopeSummary: () => void = (): void => {};
  /** Live quality: bitrate/resolution/fps are negotiated once, so applying restarts the stream. */
  @Prop qualityBitrateKbps: number = 20000;
  /** 分辨率 on the bar and the rail: the quality card alone. */
  @Prop qualityOnly: boolean = false;
  @Prop qualityResolution: string = 'host';
  @Prop qualityCustomWidth: number = 1920;
  @Prop qualityCustomHeight: number = 1080;
  @State private draftWidth: string = '1920';
  @State private draftHeight: string = '1080';
  @Prop qualityFps: number = 60;
  @Prop qualityMaxFps: number = 60;
  @Prop qualityMaxWidth: number = 1920;
  @Prop qualityMaxHeight: number = 1080;
  @Prop qualityAvailable: boolean = false;
  onApplyQuality: (bitrateKbps: number, resolution: string, fps: number) => void =
    (_b: number, _r: string, _f: number): void => {};
  @State draftBitrateKbps: number = 0;
  @State draftResolution: string = '';
  @State draftFps: number = 0;
  /** Bumped when a mode tap was not committed, so the pill slides back to the mode in force. */
  @State private controlModeRevision: number = 0;
  /** The page's count of control-mode changes it did not make (键鼠 asks for the keyboard type first). */
  @Prop controlModeRefusals: number = 0;
  private controlModeSettleTimer: number = -1;

  aboutToAppear(): void {
    this.draftBitrateKbps = this.qualityBitrateKbps;
    this.draftResolution = this.qualityResolution;
    this.draftWidth = this.qualityCustomWidth.toString();
    this.draftHeight = this.qualityCustomHeight.toString();
    this.draftFps = this.qualityFps;
  }

  aboutToDisappear(): void {
    if (this.controlModeSettleTimer >= 0) { clearTimeout(this.controlModeSettleTimer); this.controlModeSettleTimer = -1; }
  }

  private selectControlMode(index: number): void {
    if (index < 0 || index >= MOONLIGHT_CONTROL_MODES.length) { return; }
    this.onControlMode(MOONLIGHT_CONTROL_MODES[index]);
    if (this.controlModeSettleTimer >= 0) { clearTimeout(this.controlModeSettleTimer); this.controlModeSettleTimer = -1; }
    // 键鼠 waits on the keyboard-type dialog, which takes as long as the user does: the page says when it is refused
    // (controlModeRefusals). The other modes commit at once, so a short check catches a refusal.
    if (MOONLIGHT_CONTROL_MODES[index] === 'keyboardMouse') { return; }
    this.controlModeSettleTimer = setTimeout((): void => {
      this.controlModeSettleTimer = -1;
      this.controlModeRevision += 1;
    }, MOONLIGHT_CONTROL_MODE_SETTLE_MS);
  }

  private fpsDisabled(): number[] {
    const result: number[] = [];
    for (let index: number = 0; index < MOONLIGHT_QUALITY_FPS.length; index++) {
      const value: number = MOONLIGHT_QUALITY_FPS[index];
      if (!this.qualityAvailable || !(this.qualityMaxFps <= 0 || value <= this.qualityMaxFps)) { result.push(index); }
    }
    return result;
  }

  /** Until the stream can renegotiate, every bitrate is shown dimmed. */
  private bitrateDisabled(): number[] {
    const result: number[] = [];
    if (this.qualityAvailable) { return result; }
    for (let index: number = 0; index < MOONLIGHT_QUALITY_BITRATES.length; index++) { result.push(index); }
    return result;
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.thin),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  private qualityChanged(): boolean {
    return this.draftBitrateKbps !== this.qualityBitrateKbps ||
      this.draftResolution !== this.qualityResolution || this.draftFps !== this.qualityFps ||
      (this.draftResolution === 'custom' && (Number(this.draftWidth) !== this.qualityCustomWidth ||
        Number(this.draftHeight) !== this.qualityCustomHeight));
  }

  /** A size the host is asked for has even sides, and no more than the decoder takes. */
  private customSizeValid(): boolean {
    if (this.draftResolution !== 'custom') { return true; }
    const width: number = Number(this.draftWidth);
    const height: number = Number(this.draftHeight);
    return Number.isInteger(width) && Number.isInteger(height) && width % 2 === 0 && height % 2 === 0 &&
      width >= 320 && height >= 240 && width <= (this.qualityMaxWidth > 0 ? Math.min(7680, this.qualityMaxWidth) : 7680) &&
      height <= (this.qualityMaxHeight > 0 ? Math.min(4320, this.qualityMaxHeight) : 4320);
  }

  @Builder private customSizeInput(isWidth: boolean) {
    TextInput({ text: isWidth ? this.draftWidth : this.draftHeight,
      placeholder: isWidth ? t('rdp.rdpdisplayprofilepanel.6395f4', undefined, '宽', this.i18nRevision) :
        t('rdp.rdpdisplayprofilepanel.b096b3', undefined, '高', this.i18nRevision) })
      .type(InputType.Number).maxLength(4).layoutWeight(1).height(AppSize.controlMd)
      .fontSize(AppType.body.size).fontColor(this.pal().text).textAlign(TextAlign.Center)
      .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
      .onChange((value: string): void => {
        if (isWidth) { this.draftWidth = value; } else { this.draftHeight = value; }
      })
  }

  private resolutionAllowed(key: string): boolean {
    if (key === 'host' || key === 'device' || key === 'custom') { return true; }
    const w: number = key === '720p' ? 1280 : key === '1080p' ? 1920 : key === '1440p' ? 2560 : 3840;
    const h: number = key === '720p' ? 720 : key === '1080p' ? 1080 : key === '1440p' ? 1440 : 2160;
    return (this.qualityMaxWidth <= 0 || w <= this.qualityMaxWidth) &&
      (this.qualityMaxHeight <= 0 || h <= this.qualityMaxHeight);
  }

  private pal(): Palette {
    return sessionGlassPalette(this.accentColor, this.gt().dark);
  }

  private layout(): MoonlightControlCenterLayout {
    return moonlightControlCenterLayout(this.isDesktopDevice, this.breakpoint,
      this.isPadDevice, this.viewportWidth, this.viewportHeight);
  }

  private desktopFlipState(): MoonlightDesktopFlipState {
    return moonlightDesktopFlipState(this.desktopFlipMode);
  }

  private toggleDesktopFlipAxis(axis: MoonlightDesktopFlipAxis): void {
    this.onSetDesktopFlipMode(toggleMoonlightDesktopFlipAxis(
      this.desktopFlipMode, axis));
  }

  private cardOwn(card: MoonlightHostScopeCard): string[] {
    return moonlightHostScopeOwn(moonlightHostScopeCardKeys(card), this.scopeOverridden);
  }

  private itemCanApplyAll(key: string): boolean {
    const item: HostSessionSettingItem | null = HostSessionSettingCatalog.getInstance().lookup('moonlight', key);
    return item !== null && hostSessionCanApplyToAll(item);
  }

  /** The 「本机单独 N 项」 capsule of one card. */
  @Builder private cardScope(card: MoonlightHostScopeCard) {
    HostScopeGroupHeader({
      title: '',
      count: this.cardOwn(card).length,
      canApplyAll: this.cardOwn(card).some((key: string): boolean => this.itemCanApplyAll(key)),
      dark: this.gt().dark,
      accentColor: this.accentColor,
      menuOwnerId: 'MoonlightControlCenter:' + card,
      onApplyAll: (): void => {
        this.onScopeApplyAll(this.cardOwn(card).filter((key: string): boolean => this.itemCanApplyAll(key)));
      },
      onFollowGlobal: (): void => { this.onScopeFollowGlobal(this.cardOwn(card)); },
      onOpenSummary: (): void => { this.onScopeSummary(); }
    })
  }

  /** The dot after an item this host changed on its own. */
  @Builder private ownDot(key: string) {
    HostScopeDot({
      visible: this.scopeOverridden.indexOf(key) >= 0, canApplyAll: this.itemCanApplyAll(key), dark: this.gt().dark,
      accentColor: this.accentColor, menuOwnerId: 'MoonlightControlCenter:' + key,
      onApplyAll: (): void => { this.onScopeApplyAll([key]); },
      onFollowGlobal: (): void => { this.onScopeFollowGlobal([key]); }
    })
  }

  private inputSwitchOn(key: string): boolean {
    return key === MOONLIGHT_HS_PINCH_ZOOM ? this.pinchZoomEnabled : this.reverseWheel;
  }

  private onInputSwitch(key: string, on: boolean): void {
    if (on === this.inputSwitchOn(key)) { return; }
    if (key === MOONLIGHT_HS_PINCH_ZOOM) { this.onPinchZoom(on); } else { this.onReverseWheel(on); }
  }

  /** One input switch; reads its state by key, so it follows a reset at once. */
  @Builder private inputSwitchRow(key: string, title: string, detail: string) {
    Row() {
      Column() {
        Row() {
          Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
            .fontFamily(AppTheme.fontFamily)
          this.ownDot(key)
        }.alignItems(VerticalAlign.Center)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: AppSpace.xxs })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.inputSwitchOn(key) })
        .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text))
        .accessibilityText(title)
        .onChange((on: boolean): void => { this.onInputSwitch(key, on); })
    }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
      .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
  }

  /** 手势缩放, 滚轮方向 and 滚轮速度: kept for this host and applied at once. */
  @Builder private wheelAndZoomCard() {
    Column() {
      this.inputSwitchRow(MOONLIGHT_HS_PINCH_ZOOM, t('rdp.rdpcontrolcenter.91ad80', undefined, '手势缩放与平移', this.i18nRevision),
        t('rdp.rdpcontrolcenter.19355a', undefined, '双指张合缩放；放大后双指移动画面，滚动用三指', this.i18nRevision))
      Divider().color(this.pal().divider).margin({ left: AppSpace.lg })
      this.inputSwitchRow(MOONLIGHT_HS_REVERSE_WHEEL, t('rdp.rdpcontrolcenter.cb4e5a', undefined, '反转滚轮方向', this.i18nRevision),
        t('settings.remotesessionwheelpanel.8f5198', undefined, '鼠标滚轮、触控板和三指滑动一起反转', this.i18nRevision))
      Divider().color(this.pal().divider).margin({ left: AppSpace.lg })
      Column({ space: AppSpace.sm }) {
        Row() {
          Row() {
            Text(t('rdp.rdpcontrolcenter.8c423b', undefined, '滚轮速度', this.i18nRevision)).fontSize(AppType.body.size)
              .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
            this.ownDot(MOONLIGHT_HS_WHEEL_SPEED)
          }.layoutWeight(1).alignItems(VerticalAlign.Center)
          Text(remoteWheelSpeedLabel(normalizeRemoteWheelSpeed(this.wheelSpeed))).fontSize(AppType.caption.size)
            .fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
        }.width('100%')
        RemoteWheelSpeedControl({
          speed: this.wheelSpeed,
          protocol: 'moonlight',
          accent: this.accentColor,
          textColor: this.pal().text,
          mutedColor: this.pal().text3,
          onCommit: (speed: number): void => { this.onWheelSpeed(speed); }
        })
      }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2).margin({ top: AppSpace.md })
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  /** 「这台主机的单独设置 · N」. */
  @Builder private scopeSummaryRow() {
    if (this.scopeOverridden.length > 0 || this.scopeSummaryExtra) {
      Row() {
        Text(t('common.host_scope.summary.title', undefined, '这台主机的单独设置', this.i18nRevision))
          .fontSize(AppType.footnote.size).fontColor(this.pal().primary).fontFamily(AppTheme.fontFamily).layoutWeight(1)
        Text(this.scopeOverridden.length > 0 ? this.scopeOverridden.length.toString() : '').fontSize(AppType.footnote.size).fontColor(this.pal().primary)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs).fontColor([this.pal().primary])
          .margin({ left: AppSpace.xs }).accessibilityLevel('no')
      }
      .width('100%').height(AppSize.minTouchTarget).padding({ left: AppSpace.lg, right: AppSpace.lg })
      .margin({ top: AppSpace.sm })
      .borderRadius(AppRadius.lg + 2).backgroundColor(this.pal().primarySoft).alignItems(VerticalAlign.Center)
      .focusable(true).focusBox(this.focusRing())
      .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick((): void => { this.onScopeSummary(); })
    }
  }

  /** A card title with the capsule of the items this host set on its own. */
  @Builder private scopedSectionTitle(card: MoonlightHostScopeCard, title: string, subtitle: string = '') {
    Row() {
      Text(title).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.gt().ink3)
        .fontFamily(AppTheme.fontFamily)
      Text(subtitle).fontSize(AppType.caption.size).fontColor(this.gt().ink3).margin({ left: AppSpace.md })
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      this.cardScope(card)
    }.width('100%').padding({ left: AppSpace.xs }).margin({ top: this.layout().sectionGap, bottom: AppSpace.sm })
      .alignItems(VerticalAlign.Center)
  }

  @Builder private sectionTitle(title: string, subtitle: string = '') {
    Row() {
      Text(title).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.gt().ink3)
        .fontFamily(AppTheme.fontFamily)
      if (subtitle !== '') {
        Text(subtitle).fontSize(AppType.caption.size).fontColor(appUiAccentInk(this.accentColor, this.pal().text))
          .margin({ left: AppSpace.md }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%').padding({ left: AppSpace.xs }).margin({ top: this.layout().sectionGap, bottom: AppSpace.sm })
  }

  @Builder private actionRow(icon: Resource, title: string, detail: string,
    action: () => void, enabled: boolean = true, dangerous: boolean = false, scopeKey: string = '') {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(icon).fontSize(AppSize.iconMd - 1)
          .fontColor([dangerous ? this.pal().danger : (enabled ? this.pal().text : this.pal().text3)])
      }.width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
      Column() {
        Row() {
          Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
            .fontColor(dangerous ? this.pal().danger : (enabled ? this.pal().text : this.pal().text3))
            .fontFamily(AppTheme.fontFamily)
          if (scopeKey !== '') { this.ownDot(scopeKey) }
        }.alignItems(VerticalAlign.Center)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: AppSpace.xxs })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md + 2 })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs + 1).fontColor([this.pal().text3])
    }.width('100%').height(this.layout().rowHeight).constraintSize({ minHeight: AppSize.minTouchTarget })
      .padding({ left: AppSpace.md + 2, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
      .opacity(enabled ? 1 : 0.62)
      .focusable(enabled).focusBox(this.focusRing())
      .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + detail)
      .onClick((): void => { if (enabled) { action(); } })
  }

  /** A choice in a row of six (resolution, trackpad speed): too many for the capsule slider. */
  @Builder private choice(label: string, selected: boolean, action: () => void,
    enabled: boolean = true) {
    Text(label).height(AppSize.controlMd).layoutWeight(1).borderRadius(AppRadius.md)
      .fontSize(AppType.caption.size).maxFontSize(AppType.caption.size).minFontSize(AppType.micro.size)
      .maxLines(1).textAlign(TextAlign.Center).padding({ left: AppSpace.xxs, right: AppSpace.xxs })
      .fontWeight(selected ? AppWeight.semibold : AppWeight.regular)
      .backgroundColor(selected ? appUiButtonFill(this.accentColor) : this.pal().surface)
      .fontColor(selected ? appUiOnAccentText(this.accentColor) : (enabled ? this.pal().text2 : this.pal().text3))
      .animation(AppMotion.ease(AppMotion.quick))
      .responseRegion({ x: 0, y: -AppSpace.xxs, width: '100%', height: AppSize.minTouchTarget })
      .enabled(enabled).opacity(enabled ? 1 : 0.58)
      .focusable(enabled).focusBox(this.focusRing())
      .accessibilityRole(AccessibilityRoleType.RADIO).accessibilityChecked(selected)
      .onClick(action)
  }

  @Builder private toggleRow(icon: Resource, title: string, detail: string,
    value: boolean, action: () => void, scopeKey: string = '') {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(icon).fontSize(AppSize.iconMd - 1)
          .fontColor([value ? appUiAccentInk(this.accentColor, this.pal().text) : this.pal().text])
      }.width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.lg)
        .backgroundColor(value ? appUiTint(this.accentColor, '18') : this.pal().surface)
      Column() {
        Row() {
          Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
          if (scopeKey !== '') { this.ownDot(scopeKey) }
        }.alignItems(VerticalAlign.Center)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: AppSpace.xxs })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md + 2, right: AppSpace.md + 2 })
      Toggle({ type: ToggleType.Switch, isOn: value })
        .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text))
        .onChange((next: boolean): void => {
          // Do not compare with the captured builder value: a retained Toggle
          // can otherwise swallow the second transition after a round trip.
          action();
        })
        .accessibilityText(title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + (value ? t('moonlight.moonlightcontrolcenter.d78cde', undefined, '已开启', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.f62876', undefined, '已关闭', this.i18nRevision)))
    }.width('100%').height(this.layout().rowHeight).constraintSize({ minHeight: AppSize.minTouchTarget })
      .padding({ left: AppSpace.md + 2, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(this.qualityOnly ? t('moonlight.moonlightcontrolcenter.cde9b5', undefined, '分辨率', this.i18nRevision) :
            this.appName || t('moonlight.moonlightcontrolcenter.53d29a', undefined, 'Moonlight 会话', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.bold)
            .fontColor(this.gt().ink).fontFamily(AppTheme.fontFamily)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text((this.hostName || t('moonlight.moonlighthostaddflow.fce106', undefined, '未知主机', this.i18nRevision)) + ' · ' + this.durationLabel + ' · ' + this.negotiatedSummary)
            .fontSize(AppType.caption.size).fontColor(this.gt().ink2).fontFamily(AppTheme.fontFamily)
            .maxLines(2).margin({ top: AppSpace.xxs })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button() { SymbolGlyph($r('sys.symbol.xmark')).fontSize(AppSize.iconXs).fontColor([this.gt().ink2]) }
          .width(AppSize.controlSm).height(AppSize.controlSm).padding(0).borderRadius(AppRadius.full)
          .backgroundColor(this.gt().track)
          .responseRegion({ x: -6, y: -6, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
          .focusBox(this.focusRing())
          .accessibilityText(t('moonlight.moonlightcontrolcenter.735da9', undefined, '关闭面板', this.i18nRevision))
          .onClick((): void => { this.onClose(); })
      }.width('100%').padding({ left: 4 }).alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          if (!this.qualityOnly) {
            this.scopeSummaryRow()
            this.scopedSectionTitle('session', t('moonlight.moonlightcontrolcenter.836ffe', undefined, '会话', this.i18nRevision))
            Column() {
              this.actionRow($r('sys.symbol.rectangle_on_rectangle'), t('moonlight.moonlightcontrolcenter.d2a731', undefined, '画中画', this.i18nRevision),
                this.pipAvailable ? t('moonlight.moonlightcontrolcenter.7d65ee', undefined, '保持串流并进入系统画中画', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.e8f5a4', undefined, '当前窗口或系统能力不支持', this.i18nRevision),
                (): void => { this.onEnterPip(); }, this.pipAvailable)
              Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
              this.actionRow($r('sys.symbol.display'), t('moonlight.moonlightcontrolcenter.4baa1a', undefined, '复位画面', this.i18nRevision),
                this.canvasResetAvailable ? t('moonlight.moonlightcontrolcenter.71c3ee', undefined, '恢复适应窗口的缩放和居中位置', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.e2064a', undefined, '画面已适应窗口', this.i18nRevision),
                (): void => { this.onResetCanvas(); })
              if (this.railExtras && this.portraitEnabled) {
                Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
                this.actionRow($r('sys.symbol.rectangle_rotate'), t('moonlight.moonlightcontrolcenter.3837a3', undefined, '竖屏显示', this.i18nRevision),
                  this.portraitActive ? t('moonlight.moonlightcontrolcenter.183fe3', undefined, '已开启，再点一次恢复横屏', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.826a09', undefined, '把串流画面转成竖向显示', this.i18nRevision),
                  (): void => { this.onTogglePortrait(); }, true, false, MOONLIGHT_HS_PORTRAIT_MODE)
              }
            }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2)
              .border({ width: AppStroke.hairline, color: this.pal().cardBorder })

            if (this.desktopFlipAvailable) {
              this.scopedSectionTitle('flip', t('moonlight.moonlightcontrolcenter.b52ebd', undefined, 'PC 画面翻转', this.i18nRevision), t('moonlight.moonlightcontrolcenter.6426cc', undefined, '本机按主机保存 · 画面方向异常时使用', this.i18nRevision))
              Column() {
                this.toggleRow($r('sys.symbol.rectangle_rotate'), t('moonlight.moonlightcontrolcenter.41b324', undefined, '画面上下翻转', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.3b3b68', undefined, '只调整显示方向，不改变远端输入坐标', this.i18nRevision),
                  this.desktopFlipState().visualFlipY,
                  (): void => { this.toggleDesktopFlipAxis('visual_y'); })
                Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
                this.toggleRow($r('sys.symbol.rectangle_rotate'), t('moonlight.moonlightcontrolcenter.83a66e', undefined, '画面左右翻转', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.3b3b68', undefined, '只调整显示方向，不改变远端输入坐标', this.i18nRevision),
                  this.desktopFlipState().visualFlipX,
                  (): void => { this.toggleDesktopFlipAxis('visual_x'); })
                Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
                this.toggleRow($r('sys.symbol.rectangle_rotate'), t('moonlight.moonlightcontrolcenter.059a3f', undefined, '控制层上下翻转', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.0dc354', undefined, '当画面上下颠倒时同步校正鼠标与触控板方向', this.i18nRevision),
                  this.desktopFlipState().controlFlipY,
                  (): void => { this.toggleDesktopFlipAxis('control_y'); })
                Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
                this.toggleRow($r('sys.symbol.rectangle_rotate'), t('moonlight.moonlightcontrolcenter.0b9cd8', undefined, '控制层左右翻转', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.655bcc', undefined, '当画面左右镜像时同步校正鼠标与触控板方向', this.i18nRevision),
                  this.desktopFlipState().controlFlipX,
                  (): void => { this.toggleDesktopFlipAxis('control_x'); })
                this.actionRow($r('sys.symbol.info_circle'), t('moonlight.moonlightcontrolcenter.4cbbdc', undefined, '日志标记：画面正常', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.4d3073', undefined, '将当前画面状态写入抓取日志', this.i18nRevision), (): void => { this.onObserveVideoOrientation(1); })
                this.actionRow($r('sys.symbol.info_circle'), t('moonlight.moonlightcontrolcenter.81fc33', undefined, '日志标记：上下倒置', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.4d3073', undefined, '将当前画面状态写入抓取日志', this.i18nRevision), (): void => { this.onObserveVideoOrientation(2); })
                this.actionRow($r('sys.symbol.info_circle'), t('moonlight.moonlightcontrolcenter.644c38', undefined, '日志标记：左右镜像', this.i18nRevision),
                  t('moonlight.moonlightcontrolcenter.4d3073', undefined, '将当前画面状态写入抓取日志', this.i18nRevision), (): void => { this.onObserveVideoOrientation(3); })
                if (this.desktopFlipMode !== 'reset') {
                  Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
                  this.actionRow($r('sys.symbol.rectangle_rotate'), t('moonlight.moonlightcontrolcenter.2016f1', undefined, '复位翻转', this.i18nRevision),
                    t('moonlight.moonlightcontrolcenter.8a92b2', undefined, '恢复画面和控制层的默认方向', this.i18nRevision),
                    (): void => { this.onSetDesktopFlipMode('reset'); })
                }
              }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2)
                .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
            }
          }

          this.scopedSectionTitle('quality', t('moonlight.moonlightcontrolcenter.878081', undefined, '画质', this.i18nRevision), t('moonlight.hostscope.quality_subtitle', undefined, '应用后重连', this.i18nRevision))
          Column() {
            Row() {
              Text(t('moonlight.moonlightcontrolcenter.0c124f', undefined, '码率', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
              this.ownDot(MOONLIGHT_HS_BITRATE)
            }.width('100%').alignItems(VerticalAlign.Center)
            Row() {
              SlidingSegment({
                glassTheme: this.gt().dark ? 'dark' : 'light',
                labels: MOONLIGHT_QUALITY_BITRATES.map((kbps: number): string => (kbps / 1000).toString() + 'M'),
                selected: MOONLIGHT_QUALITY_BITRATES.indexOf(this.draftBitrateKbps),
                disabled: this.bitrateDisabled(),
                tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('moonlight.moonlightcontrolcenter.0c124f', undefined, '码率', this.i18nRevision),
                onSelect: (index: number): void => { this.draftBitrateKbps = MOONLIGHT_QUALITY_BITRATES[index]; }
              })
            }.width('100%').margin({ top: AppSpace.sm })
            Row() {
              Text(t('moonlight.moonlightcontrolcenter.cde9b5', undefined, '分辨率', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
              this.ownDot(MOONLIGHT_HS_RESOLUTION)
            }.width('100%').alignItems(VerticalAlign.Center).margin({ top: AppSpace.md + 2 })
            Row({ space: AppSpace.sm }) {
              ForEach(['host', 'device', '720p', '1080p', '1440p', '2160p', 'custom'], (key: string): void => {
                this.choice(key === 'host' ? t('moonlight.moonlightcontrolcenter.3e20d2', undefined, '跟随主机', this.i18nRevision) : key === 'device' ? t('moonlight.moonlightcontrolcenter.8b4c1c', undefined, '本机', this.i18nRevision) :
                  key === 'custom' ? t('moonlight.moonlightsettingspage.c49333', undefined, '自定义', this.i18nRevision) : key,
                  this.draftResolution === key,
                  (): void => { this.draftResolution = key; },
                  this.qualityAvailable && this.resolutionAllowed(key))
              }, (key: string): string => key + '|' + (this.draftResolution === key ? '1' : '0') +
                (this.resolutionAllowed(key) ? 'a' : 'x') + (this.qualityAvailable ? 'q' : 'n'))
            }.width('100%').margin({ top: AppSpace.sm })
            if (this.draftResolution === 'custom') {
              Row({ space: AppSpace.md }) {
                this.customSizeInput(true)
                Text('×').fontSize(AppType.headline.size).fontColor(this.pal().text3).accessibilityLevel('no')
                this.customSizeInput(false)
              }.width('100%').margin({ top: AppSpace.md })
              Text(t('moonlight.customsize.hint', [{ key: 'width', value: (this.qualityMaxWidth > 0 ? Math.min(7680, this.qualityMaxWidth) : 7680).toString() },
                { key: 'height', value: (this.qualityMaxHeight > 0 ? Math.min(4320, this.qualityMaxHeight) : 4320).toString() }],
                '宽高都要是偶数，最大 {width} × {height}。主机的显示器不支持这个尺寸时，画面会缩放。', this.i18nRevision))
                .width('100%').fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
                .fontColor(this.customSizeValid() ? this.pal().text3 : this.pal().danger).margin({ top: AppSpace.sm })
            }
            Row() {
              Text(t('moonlight.moonlightcontrolcenter.7757a0', undefined, '帧率', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
              this.ownDot(MOONLIGHT_HS_FPS)
            }.width('100%').alignItems(VerticalAlign.Center).margin({ top: AppSpace.md + 2 })
            Row() {
              SlidingSegment({
                glassTheme: this.gt().dark ? 'dark' : 'light',
                labels: MOONLIGHT_QUALITY_FPS.map((value: number): string => value.toString() + ' fps'),
                selected: MOONLIGHT_QUALITY_FPS.indexOf(this.draftFps),
                disabled: this.fpsDisabled(),
                tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('moonlight.moonlightcontrolcenter.7757a0', undefined, '帧率', this.i18nRevision),
                onSelect: (index: number): void => { this.draftFps = MOONLIGHT_QUALITY_FPS[index]; }
              })
            }.width('100%').margin({ top: AppSpace.sm })
            Row() {
              AppButton({
                label: this.qualityAvailable ? t('moonlight.moonlightcontrolcenter.a9547e', undefined, '应用并重连', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.d5bd08', undefined, '串流就绪后可调整', this.i18nRevision), kind: AppButtonKind.PRIMARY,
                stretch: true, isEnabled: this.qualityAvailable && this.qualityChanged() && this.customSizeValid(),
                onTap: (): void => {
                  this.onApplyQuality(this.draftBitrateKbps, this.draftResolution === 'custom' ?
                    'custom:' + Number(this.draftWidth).toString() + 'x' + Number(this.draftHeight).toString() :
                    this.draftResolution, this.draftFps);
                }
              })
            }.width('100%').margin({ top: AppSpace.lg })
            Text(t('moonlight.hostscope.quality_note', undefined, '调整会保存到这台主机。Moonlight 只在建立串流时确定码率、分辨率和帧率，所以本机会断开串流后立即重连，主机上的应用保持运行，画面中断约数秒。', this.i18nRevision))
              .width('100%').fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .fontColor(this.pal().text3).margin({ top: AppSpace.md })
          }.width('100%').padding(AppSpace.md + 2)
            .backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
            .margin({ bottom: this.qualityOnly ? AppSpace.xxl + 2 : 0 })

          if (!this.qualityOnly) {
            this.scopedSectionTitle('control', t('moonlight.moonlightcontrolcenter.223826', undefined, '控制', this.i18nRevision))
            Row() {
              SlidingSegment({
                glassTheme: this.gt().dark ? 'dark' : 'light',
                labels: [t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision), t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', this.i18nRevision), t('moonlight.moonlightcontrolcenter.10a6c4', undefined, '虚拟触控板', this.i18nRevision)],
                selected: MOONLIGHT_CONTROL_MODES.indexOf(this.controlMode),
                revision: this.controlModeRevision + this.controlModeRefusals,
                tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('moonlight.moonlightcontrolcenter.c6cef3', undefined, '控制方式', this.i18nRevision),
                onSelect: (index: number): void => { this.selectControlMode(index); },
                // A tap on the current mode reaches the page as before (键鼠 asks for the keyboard type again).
                onReselect: (index: number): void => {
                  if (index >= 0 && index < MOONLIGHT_CONTROL_MODES.length) { this.onControlMode(MOONLIGHT_CONTROL_MODES[index]); }
                }
              })
            }.width('100%')
            Text(this.controlMode === 'adaptive' ?
              t('moonlight.moonlightcontrolcenter.d740e8', undefined, '触摸屏会自动启用虚拟触控板；实体鼠标、触控板或键盘活动会自动切回键鼠。', this.i18nRevision) :
              (this.controlMode === 'keyboardMouse' ?
                t('moonlight.moonlightcontrolcenter.6eae91', undefined, '仅使用实体键盘、鼠标或实体触控板控制远端，触摸画面不移动远端指针。', this.i18nRevision) :
                t('moonlight.moonlightcontrolcenter.074865', undefined, '整块串流画面作为虚拟触控板：单指移动、轻点左键、按住拖动；双指轻点右键、三指轻点中键；双指或三指滑动滚动（画面放大后双指移动画面）。', this.i18nRevision)))
              .width('100%').fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .fontColor(this.pal().text3).margin({ top: AppSpace.sm + 1 })
            if (this.controlMode !== 'keyboardMouse') {
              Row() {
                Text(t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision))
                  .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
                this.ownDot(HS_TOUCHPAD_GESTURE)
              }.width('100%').alignItems(VerticalAlign.Center).margin({ top: AppSpace.md + 2 })
              Row() {
                SlidingSegment({
                  glassTheme: this.gt().dark ? 'dark' : 'light',
                  labels: [
                    touchpadGestureSchemeLabel('hold-drag', this.i18nRevision),
                    touchpadGestureSchemeLabel('one-finger', this.i18nRevision)
                  ],
                  selected: normalizeTouchpadGestureScheme(this.touchpadGestureScheme) === 'one-finger' ? 1 : 0,
                  tone: SlidingSegmentTone.ACCENT, itemHeight: 32,
                  a11yPrefix: t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision),
                  onSelect: (index: number): void => {
                    this.onTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
                  },
                  onReselect: (index: number): void => {
                    this.onTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
                  }
                })
              }.width('100%').margin({ top: AppSpace.sm })
              Text(touchpadGestureSchemeSummary(normalizeTouchpadGestureScheme(this.touchpadGestureScheme), this.i18nRevision))
                .width('100%').fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
                .fontColor(this.pal().text3).margin({ top: AppSpace.xs })
              Row() {
                Row() {
                  Text(t('moonlight.moonlightcontrolcenter.bf3c8c', undefined, '触控板速度', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
                  this.ownDot(MOONLIGHT_HS_TOUCHPAD_SPEED)
                }.layoutWeight(1).alignItems(VerticalAlign.Center)
                Text(this.touchpadSpeed.toFixed(1) + 'x').fontSize(AppType.caption.size).fontColor(this.pal().text3)
                  .fontFamily(AppTheme.fontFamily)
              }.width('100%').margin({ top: AppSpace.md + 2 })
              Row({ space: AppSpace.sm }) {
                ForEach(MOONLIGHT_TOUCHPAD_SPEED_CHOICES, (speed: number): void => {
                  this.choice(speed.toFixed(1) + 'x', !(Math.abs(this.touchpadSpeed - speed) >= 0.01),
                    (): void => { this.onTouchpadSpeed(speed); })
                }, (speed: number): string => speed.toFixed(1) + '|' +
                  (Math.abs(this.touchpadSpeed - speed) < 0.01 ? '1' : '0'))
              }.width('100%').margin({ top: AppSpace.sm })
            }
            this.wheelAndZoomCard()
            Column() {
              this.actionRow($r('sys.symbol.keyboard'), t('moonlight.moonlightcontrolcenter.ac24fc', undefined, '软键盘', this.i18nRevision),
                this.keyboardAvailable ? t('moonlight.moonlightcontrolcenter.2e9dad', undefined, '系统输入法、功能键与修饰键', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.0f5e9b', undefined, '输入通道尚未就绪', this.i18nRevision),
                (): void => { this.onOpenKeyboard(); }, this.keyboardAvailable)
              Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
              this.actionRow($r('sys.symbol.keyboard'), t('moonlight.moonlightcontrolcenter.1b5159', undefined, '修饰键与快捷键', this.i18nRevision), t('moonlight.moonlightcontrolcenter.ac47c6', undefined, '发送 Ctrl、Alt、Win 等修饰键和快捷键', this.i18nRevision),
                (): void => { this.onOpenModifiers(); })
              Divider().color(this.pal().divider).margin({ left: ROW_DIVIDER_INSET })
              this.actionRow($r('sys.symbol.gamecontroller_fill'), t('moonlight.moonlightcontrolcenter.ee8171', undefined, '实体手柄管理', this.i18nRevision),
                this.physicalControllerPathReady ?
                  t('moonlight.moonlightcontrolcenter.8eaade', undefined, '实体手柄检测已就绪，可查看与重新检测', this.i18nRevision) :
                  (this.controllerAvailable ? t('moonlight.moonlightcontrolcenter.2da2c8', undefined, '串流已就绪，等待系统检测手柄', this.i18nRevision) :
                    t('moonlight.moonlightcontrolcenter.602710', undefined, '查看手柄检测和串流通道状态', this.i18nRevision)),
                (): void => { this.onOpenController(); })
            }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2).margin({ top: AppSpace.md })
              .border({ width: AppStroke.hairline, color: this.pal().cardBorder })

            this.scopedSectionTitle('audio', t('moonlight.moonlightcontrolcenter.461189', undefined, '音频', this.i18nRevision))
            Row() {
              Text(this.audioAvailable ? t('moonlight.moonlightcontrolcenter.08313f', undefined, '音量请使用系统媒体音量调节', this.i18nRevision) : t('moonlight.moonlightcontrolcenter.2ef7cc', undefined, '当前会话未启用音频', this.i18nRevision))
                .fontSize(AppType.caption.size).fontColor(this.pal().text3)
                .layoutWeight(1)
            }.width('100%').height(AppSize.controlLg)

            this.scopedSectionTitle('diagnostics', t('moonlight.moonlightcontrolcenter.e0b478', undefined, '诊断', this.i18nRevision))
            Column() {
              this.toggleRow($r('sys.symbol.info_circle'), t('moonlight.moonlightcontrolcenter.7ca204', undefined, '性能监控', this.i18nRevision),
                this.diagnosticsVisible ? t('moonlight.moonlightcontrolcenter.58eb4e', undefined, '已显示，可拖动、展开或复制脱敏数据', this.i18nRevision) :
                  t('moonlight.moonlightcontrolcenter.37e5dd', undefined, '显示实测帧率、码率与输入丢弃计数', this.i18nRevision),
                this.diagnosticsVisible, (): void => { this.onToggleDiagnostics(); }, MOONLIGHT_HS_DIAGNOSTICS)
            }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2)
              .border({ width: AppStroke.hairline, color: this.pal().cardBorder })

            this.sectionTitle(t('moonlight.moonlightcontrolcenter.fcfcc8', undefined, '危险操作', this.i18nRevision))
            Column() {
              this.actionRow($r('sys.symbol.xmark_circle_fill'), t('moonlight.moonlightcontrolcenter.9beae6', undefined, '仅断开本地串流', this.i18nRevision),
                t('moonlight.moonlightcontrolcenter.b33bce', undefined, '主机上的应用继续运行', this.i18nRevision), (): void => { this.onDisconnect(); }, true, true)
            }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.lg + 2)
              .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
              .margin({ bottom: AppSpace.xxl + 2 })
          }
        }.width('100%')
      }.width('100%').scrollBar(BarState.Off).margin({ top: AppSpace.sm }).fadingEdge(true, sessionEdgeFade())
        .constraintSize({ maxHeight: this.layout().bodyMaxHeight })
    }
    .width(this.layout().width)
      .constraintSize({ maxHeight: this.layout().maxHeight })
      .padding({ left: this.layout().horizontalPadding, right: this.layout().horizontalPadding, top: AppSpace.xxl })
    // The sheet supplies the session glass fill.
  }
}
