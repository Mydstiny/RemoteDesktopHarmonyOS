import { RemoteSessionInputOwner, withRemoteInputDialog } from '../../services/RemoteSessionInputOwner';
import { AppTheme, Palette } from '../../common/Theme';
import { SessionGlassTone, sessionGlass, sessionGlassPalette } from '../../common/SessionGlass';
import { RdpActionRow, RdpChoiceChip, RdpMetricRow, RdpSectionTitle, RdpToggleRow } from './RdpControlCenterParts';
import { RdpScopeDot, RdpScopeSectionTitle } from './RdpControlCenterParts';
import { rdpResolutionSelection } from '../../services/RemoteDisplayProfilePolicy';
import { SessionTrafficView } from '../../services/SessionTrafficSampler';
import { SessionTrafficHud } from '../SessionTrafficHud';
import { RdpRenderStats } from '../../types/rdpnapi';
import { RdpTransportPolicy } from '../../services/RdpTransportPreference';
import {
  RDP_GRAPHICS_MODES,
  RdpGraphicsMode,
  rdpGraphicsModeDetail,
  rdpGraphicsModeLabel
} from '../../services/RdpGraphicsModePreference';
import { rdpTransportStatusFor } from '../../services/RdpTransportPolicy';
import { EMPTY_RDP_RENDER_STATS } from '../RdpDiagnosticsHud';
import { rustDeskTouchpadSpeedOptions } from '../../services/RemoteSessionTopBarPolicy';
import { RemoteWheelSpeedControl } from '../RemoteWheelSpeedControl';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import {
  DEFAULT_TOUCHPAD_GESTURE_SCHEME,
  TouchpadGestureScheme,
  normalizeTouchpadGestureScheme,
  touchpadGestureSchemeLabel,
  touchpadGestureSchemeSummary
} from '../../services/TouchGestureTimingPolicy';
import { KeyboardStableBox } from '../ui/KeyboardStableBox';
import {
  normalizeRemoteWheelSpeed,
  remoteWheelSessionSpeedChoices,
  remoteWheelSpeedLabel
} from '../../services/RemoteWheelPreferencePolicy';
import {
  rdpResolutionAspectAssessment,
  rdpResolutionLabel,
  rdpResolutionPresetsForSurface,
  RdpResolutionAspectAssessment,
  RemoteResolutionPreset
} from '../../services/RemoteResolutionPresetPolicy';
import {
  RDP_SESSION_CONTROL_ACCENT,
  RdpSessionPerformanceSummary,
  rdpSessionPerformanceSummary
} from '../../services/RdpSessionSidebarPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { i18nParam } from '../../services/i18n/I18nTypes';
import {
  HS_AUTO_RECEIVE,
  HS_KEYBOARD_INTENT,
  HS_TOUCHPAD_GESTURE,
  RDP_HS_AUDIO,
  RDP_HS_AUTH_IDENTITY,
  RDP_HS_CLIPBOARD,
  RDP_HS_COLOR_DEPTH,
  RDP_HS_CONTROL_MODE,
  RDP_HS_DIAGNOSTICS,
  RDP_HS_FOLLOW_WINDOW,
  RDP_HS_GRAPHICS_MODE,
  RDP_HS_LOCAL_VIEW,
  RDP_HS_MIC,
  RDP_HS_PINCH_ZOOM,
  RDP_HS_PORTRAIT_FIT,
  RDP_HS_PORTRAIT_FOLLOW,
  RDP_HS_PORTRAIT_MODE,
  RDP_HS_REVERSE_WHEEL,
  RDP_HS_SHARED_FOLDER,
  RDP_HS_TLS_WITHOUT_NLA,
  RDP_HS_TOUCHPAD_SPEED,
  RDP_HS_TRANSPORT,
  RDP_HS_WHEEL_SPEED
} from '../../services/hostsession/HostSessionSettingCatalog';
import { liquidSwitch } from '../ui/LiquidSwitch';
import { sessionEdgeFade } from '../../common/SessionEdgeFade';

function durationUs(value: number): string {
  if (!Number.isFinite(value) || value <= 0) { return '—'; }
  return value >= 1000 ? (value / 1000).toFixed(1) + ' ms' : Math.round(value).toString() + ' μs';
}

@Component
export struct RdpControlCenter {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @Prop hostName: string = '';
  @Prop transportPolicy: RdpTransportPolicy = 'tcp';
  @Prop tcpRecovery: boolean = false;
  @Prop transportPausedUntil: number = 0;
  /** The build lets the user turn UDP on (Debug, or a release configured for it); otherwise the choice is hidden. */
  @Prop transportVisible: boolean = false;
  /** Why this route cannot use UDP; empty when it can. */
  @Prop transportRouteNote: string = '';
  onTransportRetry: () => void = (): void => {};
  @Prop transportConnectedAt: number = 0;
  onTransportPolicy: (policy: RdpTransportPolicy) => void = (_policy: RdpTransportPolicy): void => {};
  /** The build honours 图形模式 (Debug, or a release configured for it); otherwise the section is hidden. */
  @Prop graphicsModeVisible: boolean = false;
  /** The host's password is entered at connect time: the session cannot reconnect itself, the list has to. */
  @Prop graphicsReconnectNeedsPassword: boolean = false;
  /** The mode saved for this host (applies from the next connection). */
  @Prop graphicsMode: RdpGraphicsMode = 'auto';
  /** The mode the running session actually connected with. */
  @Prop graphicsModeHonoured: RdpGraphicsMode = 'auto';
  onGraphicsMode: (mode: RdpGraphicsMode) => void = (_mode: RdpGraphicsMode): void => {};
  /** Saves the mode for this host and reconnects at once. */
  onGraphicsModeReconnect: (mode: RdpGraphicsMode) => void = (_mode: RdpGraphicsMode): void => {};
  @Prop connectedLabel: string = t('rdp.rdpcontrolcenter.65fe35', undefined, '已连接');
  @Prop traffic: SessionTrafficView = new SessionTrafficView();
  @Prop stats: RdpRenderStats = EMPTY_RDP_RENDER_STATS;
  @Prop controlMode: number = 0;
  /** 键盘, chosen apart from the pointer: 'automatic' | 'virtual' | 'physical'. */
  @Prop keyboardIntent: string = 'automatic';
  @Prop clipboardEnabled: boolean = true;
  @Prop clipboardReady: boolean = false;
  @Prop clipboardAutoReceive: boolean = false;
  onClipboardAutoReceive: (enabled: boolean) => void = (_enabled: boolean): void => {};
  @Prop diagnosticsEnabled: boolean = false;
  @Prop displayScaleMode: string = 'fit';
  @Prop canvasZoomEnabled: boolean = false;
  @Prop canvasResetAvailable: boolean = false;
  /**
   * Parent-owned repaint fence for selection controls. The control center is
   * retained while its sheet stays open; a monotonic fence prevents ArkUI
   * from keeping a stale choice visual after a live setting changes.
   */
  @Prop selectionRevision: number = 0;
  @Prop reverseWheel: boolean = false;
  /** The RDP wheel speed (percent): changed here it is kept for this host and applies at once. */
  @Prop wheelSpeed: number = 100;
  /** RDP 触控板速度 (factor): the virtual touchpad's pointer and two/three-finger scroll speed. */
  @Prop touchpadSpeed: number = 1.0;
  /** Touchpad single-finger scheme (设置 › 显示与交互 › 触控板单指手势). */
  @Prop touchpadGestureScheme: TouchpadGestureScheme = DEFAULT_TOUCHPAD_GESTURE_SCHEME;
  @Prop resolutionId: string = 'auto';
  @Prop customWidth: number = 1920;
  @Prop customHeight: number = 1080;
  @Prop surfaceWidthPx: number = 0;
  @Prop surfaceHeightPx: number = 0;
  @Prop remoteUiScale: string = 'auto';
  @Prop remoteUiScaleSummary: string = t('rdp.rdpcontrolcenter.647311', undefined, '调整 Windows 字体与控件；与本地画面缩放相互独立');
  /** PC 自适应 renegotiates with every window size (off: the whole screen's size, scaled into the window). */
  @Prop followWindow: boolean = false;
  @Prop colorDepth: number = 32;
  @Prop audioEnabled: boolean = true;
  /** 麦克风: whether the local microphone goes to the remote (live mute when this connection opened it). */
  @Prop micEnabled: boolean = false;
  @Prop micDetail: string = '';
  @Prop driveEnabled: boolean = true;
  @Prop @Watch('onDriveNameChange') driveName: string = 'RemoteDesktop';
  @Prop authIdentityMode: number = 1;
  @Prop tlsWithoutNla: boolean = false;
  /** Host-follow settings (plan 2026-12-09 §5): keys this host set on its own, and those 应用到所有主机 may take. */
  @Prop hostScopeOverridden: string[] = [];
  @Prop hostScopeApplyAll: string[] = [];
  onHostScopeFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};
  onHostScopeApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onHostScopeSummary: () => void = (): void => {};
  @State private driveNameDraft: string = 'RemoteDesktop';
  onClose: () => void = (): void => {};
  onOpenKeyboard: () => void = (): void => {};
  onOpenShortcuts: () => void = (): void => {};
  onOpenSoftKeyboard: () => void = (): void => {};
  onCtrlAltDel: () => void = (): void => {};
  onRefresh: () => void = (): void => {};
  // What the Pad and phone rail used to carry itself; the rail now keeps only the panel, keyboard, pointer mode
  // and 断开.
  @Prop railExtras: boolean = false;
  @Prop screenshotVisible: boolean = false;
  @Prop portraitEnabled: boolean = false;
  @Prop portraitActive: boolean = false;
  /** 竖屏显示 › RDP: 'default' | 'portrait' | 'follow', and 'fill' | 'fit'. Shown while `portraitEnabled`. */
  @Prop portraitOrientation: string = 'default';
  @Prop portraitFit: string = 'fill';
  onPortraitOrientation: (choice: string) => void = (_choice: string): void => {};
  onPortraitFit: (fit: string) => void = (_fit: string): void => {};
  onFileTransfer: () => void = (): void => {};
  onScreenshot: () => void = (): void => {};
  onTogglePortrait: () => void = (): void => {};
  onControlMode: (mode: number) => void = (_mode: number): void => {};
  onKeyboardIntent: (intent: string) => void = (_intent: string): void => {};
  onClipboard: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onDiagnostics: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onDisplayScale: (mode: string) => void = (_mode: string): void => {};
  onCanvasZoom: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onResetCanvas: () => void = (): void => {};
  onReverseWheel: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onWheelSpeed: (speed: number) => void = (_speed: number): void => {};
  onTouchpadSpeed: (speed: number) => void = (_speed: number): void => {};
  onTouchpadGestureScheme: (scheme: TouchpadGestureScheme) => void = (_scheme: TouchpadGestureScheme): void => {};
  onResolution: (id: string) => void = (_id: string): void => {};
  onRemoteUiScale: (value: string) => void = (_value: string): void => {};
  onFollowWindow: (on: boolean) => void = (_on: boolean): void => {};
  onColorDepth: (depth: number) => void = (_depth: number): void => {};
  onAudio: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onMic: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onDrive: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onDriveName: (name: string) => void = (_name: string): void => {};
  onAuthIdentityMode: (mode: number) => void = (_mode: number): void => {};
  onTlsWithoutNla: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onDisconnect: () => void = (): void => {};

  private pal(): Palette { return sessionGlassPalette(this.accentColor, this.gt().dark); }

  private scopeOwn(key: string): boolean { return this.hostScopeOverridden.indexOf(key) >= 0; }

  private scopeApplyAll(key: string): boolean { return this.hostScopeApplyAll.indexOf(key) >= 0; }

  /** 这台主机的单独设置: the panel-wide entry to every item this host set on its own. */
  @Builder private hostScopeEntry() {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.slider_horizontal_2')).fontSize(16).fontColor([this.pal().text2])
      Column({ space: 2 }) {
        Text(t('common.host_scope.summary.title', undefined, '这台主机的单独设置', this.i18nRevision))
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
        Text(this.hostScopeOverridden.length > 0 ?
          t('rdp.hostscope.entry_count', [i18nParam('count', this.hostScopeOverridden.length)],
            '{count} 项只对这台主机生效', this.i18nRevision) :
          t('rdp.hostscope.entry_none', undefined, '全部跟随全局设置', this.i18nRevision))
          .fontSize(10).fontColor(this.pal().text3).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([this.pal().text3])
    }
    .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 10, top: 8, bottom: 8 })
    .borderRadius(12).backgroundColor(this.pal().card).border({ width: 0.5, color: this.pal().cardBorder })
    .margin({ top: 10 })
    .accessibilityGroup(true)
    .onClick((): void => { this.onHostScopeSummary(); })
  }

  private panelWidth(): number {
    if (this.breakpoint === 'sm') { return 268; }
    if (this.isDesktopDevice) { return 420; }
    return 370;
  }

  private perf(): RdpSessionPerformanceSummary {
    return rdpSessionPerformanceSummary(this.stats.lastRenderResult,
      this.stats.lastRemoteUpdateAgeMs, this.stats.queueP95Us, this.stats.gfxChannelConnected);
  }

  /** The policy's colours are tuned for the dark toolbar; on the glass the quiet and failing ones need more ink. */
  private perfColor(): string {
    const color: string = this.perf().color;
    return color === RDP_SESSION_CONTROL_ACCENT ? color : (color === '#FF6B6B' ? this.pal().danger : this.gt().ink2);
  }

  private controlModeLabel(): string {
    if (this.controlMode === 1) { return t('rdp.rdpcontrolcenter.3f2ef3', undefined, '直接触控', this.i18nRevision); }
    if (this.controlMode === 2) { return t('rdp.rdpcontrolcenter.dec974', undefined, '鼠标', this.i18nRevision); }
    return t('rdp.rdpcontrolcenter.d19ab1', undefined, '触控板', this.i18nRevision);
  }

  private orderedResolutionPresets(): RemoteResolutionPreset[] {
    return rdpResolutionPresetsForSurface(this.surfaceWidthPx, this.surfaceHeightPx);
  }

  /** Free sessions connect a saved custom size as 自适应, so that is what the chips show. */
  private resolutionSelected(): string { return rdpResolutionSelection(this.resolutionId); }

  private resolutionSelectionSummary(): string {
    const assessment: RdpResolutionAspectAssessment = rdpResolutionAspectAssessment(
      this.resolutionSelected(), this.surfaceWidthPx, this.surfaceHeightPx, this.customWidth, this.customHeight);
    if (assessment.followsWindow) {
      return this.isDesktopDevice ? (this.followWindow ? t('rdp.rdpcontrolcenter.59e5cc', undefined, '跟随当前窗口，自动协商，完整适应时不产生比例黑边', this.i18nRevision) :
        t('rdp.rdpcontrolcenter.09dac6', undefined, '按整块屏幕的分辨率，窗口里按比例完整显示', this.i18nRevision)) :
        t('rdp.rdpcontrolcenter.10163b', undefined, '下次连接时适应设备画面；手机与平板不会随窗口实时调整', this.i18nRevision);
    }
    if (assessment.avoidsRatioBars) {
      return this.resolutionName() + t('rdp.rdpcontrolcenter.650a71', undefined, ' · 与当前窗口比例匹配', this.i18nRevision);
    }
    if (this.displayScaleMode === 'fill') {
      return this.resolutionName() + t('rdp.rdpcontrolcenter.a88524', undefined, ' · 已填满窗口并居中裁边，可拖动查看', this.i18nRevision);
    }
    return this.resolutionName() + t('rdp.rdpcontrolcenter.128321', undefined, ' · 与当前窗口比例相差 ', this.i18nRevision) +
      assessment.aspectGapPercent.toFixed(1) + t('rdp.rdpcontrolcenter.c2c25f', undefined, '%，可改用自适应或「填满」', this.i18nRevision);
  }

  private resolutionName(): string {
    return this.resolutionSelected() === 'custom' ?
      this.customWidth.toString() + ' × ' + this.customHeight.toString() : rdpResolutionLabel(this.resolutionSelected());
  }

  private onDriveNameChange(): void { this.driveNameDraft = this.driveName; }

  aboutToAppear(): void { this.driveNameDraft = this.driveName; }

  @Builder private followWindowRow() {
    RdpToggleRow({
      title: t('rdp.rdpcontrolcenter.8e0e36', undefined, '分辨率跟随窗口', this.i18nRevision),
      detail: this.followWindow ? t('rdp.rdpcontrolcenter.42b58a', undefined, '窗口大小一变，远端分辨率随之改变', this.i18nRevision) : t('rdp.rdpcontrolcenter.a4d7c3', undefined, '关闭：远端用整块屏幕的分辨率，窗口缩放时按比例显示', this.i18nRevision),
      value: this.followWindow,
      scopeOverridden: this.scopeOwn(RDP_HS_FOLLOW_WINDOW), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_FOLLOW_WINDOW),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_FOLLOW_WINDOW,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_FOLLOW_WINDOW]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_FOLLOW_WINDOW]); },
          onToggle: (on: boolean): void => { this.onFollowWindow(on); }
    })
  }

  /** 滚轮速度: the session's short list of speeds, the same value as 设置 › 远程滚轮 › RDP. */
  @Builder private wheelSpeedRow() {
    Column({ space: 8 }) {
      Row() {
        Text(t('rdp.rdpcontrolcenter.8c423b', undefined, '滚轮速度', this.i18nRevision)).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
          .fontFamily(AppTheme.fontFamily)
        RdpScopeDot({ itemKey: RDP_HS_WHEEL_SPEED, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        Blank()
        Text(remoteWheelSpeedLabel(normalizeRemoteWheelSpeed(this.wheelSpeed))).fontSize(12)
          .fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
      }.width('100%')
      RemoteWheelSpeedControl({
        speed: this.wheelSpeed,
        protocol: 'rdp',
        accent: this.accentColor,
        textColor: this.pal().text,
        mutedColor: this.pal().text3,
        onCommit: (speed: number): void => { this.onWheelSpeed(speed); }
      })
      Scroll() {
        Row({ space: 6 }) {
          ForEach(remoteWheelSessionSpeedChoices('rdp'), (speed: number): void => {
            RdpChoiceChip({
              label: speed.toString() + '%',
              selected: normalizeRemoteWheelSpeed(this.wheelSpeed) === speed,
              onSelect: (): void => { this.onWheelSpeed(speed); }
            })
          }, (speed: number): string => speed.toString() + '|' + this.selectionRevision.toString() + '|' +
            (normalizeRemoteWheelSpeed(this.wheelSpeed) === speed ? '1' : '0'))
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      Text(t('rdp.rdpcontrolcenter.cb1d11', undefined, '鼠标滚轮、实体触控板和双指、三指滑动都按这个速度滚动', this.i18nRevision)).fontSize(10).fontColor(this.pal().text3)
        .fontFamily(AppTheme.fontFamily).width('100%')
    }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
  }

  /** 触控板速度: only shown in touchpad mode, where it moves the pointer and scrolls. */
  @Builder private touchpadSpeedRow() {
    Column({ space: 8 }) {
      Row() {
        Text(t('rdp.rdpcontrolcenter.bf3c8c', undefined, '触控板速度', this.i18nRevision)).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
          .fontFamily(AppTheme.fontFamily)
        RdpScopeDot({ itemKey: RDP_HS_TOUCHPAD_SPEED, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        Blank()
        Text(this.touchpadSpeed.toFixed(1) + 'x').fontSize(12)
          .fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
      }.width('100%')
      Scroll() {
        Row({ space: 6 }) {
          ForEach(rustDeskTouchpadSpeedOptions(), (speed: number): void => {
            RdpChoiceChip({
              label: speed.toFixed(1) + 'x',
              selected: !(Math.abs(this.touchpadSpeed - speed) >= 0.01),
              onSelect: (): void => { this.onTouchpadSpeed(speed); }
            })
          }, (speed: number): string => speed.toFixed(1) + '|' + this.selectionRevision.toString() + '|' +
            (Math.abs(this.touchpadSpeed - speed) < 0.01 ? '1' : '0'))
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      Text(t('rdp.rdpcontrolcenter.96f9f7', undefined, '单指移动光标和双指、三指滚动都按这个速度', this.i18nRevision)).fontSize(10).fontColor(this.pal().text3)
        .fontFamily(AppTheme.fontFamily).width('100%')
    }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
  }

  /** 触控板单指手势: switches between traditional hold-to-drag and AVNC-style single-finger gestures. */
  @Builder private touchpadGestureSchemeRow() {
    Column({ space: 8 }) {
      Row() {
        Text(t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision))
          .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
          .fontFamily(AppTheme.fontFamily)
        RdpScopeDot({ itemKey: HS_TOUCHPAD_GESTURE, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
      }.width('100%').alignItems(VerticalAlign.Center)
      SlidingSegment({
        glassTheme: this.gt().dark ? 'dark' : 'light',
        labels: [
          touchpadGestureSchemeLabel('hold-drag', this.i18nRevision),
          touchpadGestureSchemeLabel('one-finger', this.i18nRevision)
        ],
        selected: normalizeTouchpadGestureScheme(this.touchpadGestureScheme) === 'one-finger' ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT,
        itemHeight: 32,
        a11yPrefix: t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision),
        onSelect: (index: number): void => {
          this.onTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
        },
        onReselect: (index: number): void => {
          this.onTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
        }
      })
      Text(touchpadGestureSchemeSummary(normalizeTouchpadGestureScheme(this.touchpadGestureScheme), this.i18nRevision))
        .fontSize(10).fontColor(this.pal().text3)
        .fontFamily(AppTheme.fontFamily).width('100%')
    }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
  }

  @Builder private quickActions() {
    Column() {
      RdpActionRow({
        icon: $r('sys.symbol.keyboard'),
        title: t('rdp.rdpcontrolcenter.ac24fc', undefined, '软键盘', this.i18nRevision),
        detail: t('rdp.rdpcontrolcenter.312898', undefined, '输入文字并发送功能键', this.i18nRevision),
        onAction: this.onOpenKeyboard
      })
      Divider().color(this.pal().divider).margin({ left: 58 })
      RdpActionRow({
        icon: $r('sys.symbol.keyboard'),
        title: t('rdp.rdpcontrolcenter.399cc2', undefined, 'Windows 键盘', this.i18nRevision),
        detail: t('rdp.rdpcontrolcenter.e41e6e', undefined, '实体键盘布局，修饰键单击锁一次、长按常驻或按住组合', this.i18nRevision),
        onAction: this.onOpenSoftKeyboard
      })
      Divider().color(this.pal().divider).margin({ left: 58 })
      RdpActionRow({
        icon: $r('sys.symbol.keyboard'),
        title: t('rdp.rdpcontrolcenter.cdb784', undefined, '组合键与功能键', this.i18nRevision),
        detail: t('rdp.rdpcontrolcenter.223275', undefined, 'Windows / macOS 目录及自定义组合', this.i18nRevision),
        onAction: this.onOpenShortcuts
      })
      Divider().color(this.pal().divider).margin({ left: 58 })
      RdpActionRow({
        icon: $r('sys.symbol.exclamationmark_triangle'),
        title: 'Ctrl + Alt + Del',
        detail: t('rdp.rdpcontrolcenter.277cee', undefined, '向远端 Windows 发送 Ctrl+Alt+Del', this.i18nRevision),
        onAction: this.onCtrlAltDel
      })
      Divider().color(this.pal().divider).margin({ left: 58 })
      RdpActionRow({ icon: $r('sys.symbol.bolt_fill'), title: t('rdp.rdpcontrolcenter.4d7b31', undefined, '刷新远端画面', this.i18nRevision), detail: t('rdp.rdpcontrolcenter.cc7358', undefined, '请求一次完整重绘', this.i18nRevision), onAction: this.onRefresh })
      if (this.railExtras) {
        Divider().color(this.pal().divider).margin({ left: 58 })
        RdpActionRow({ icon: $r('sys.symbol.folder'), title: t('rdp.rdpcontrolcenter.c3111e', undefined, '文件传输', this.i18nRevision), detail: t('rdp.rdpcontrolcenter.22e0d8', undefined, '在本机与远端之间收发文件', this.i18nRevision),
          onAction: this.onFileTransfer })
        if (this.screenshotVisible) {
          Divider().color(this.pal().divider).margin({ left: 58 })
          RdpActionRow({ icon: $r('sys.symbol.camera_fill'), title: t('rdp.rdpcontrolcenter.9bed17', undefined, '截屏', this.i18nRevision), detail: t('rdp.rdpcontrolcenter.b4dcc0', undefined, '保存当前画面', this.i18nRevision),
            onAction: this.onScreenshot })
        }
        if (this.portraitEnabled) {
          Divider().color(this.pal().divider).margin({ left: 58 })
          RdpActionRow({ icon: $r('sys.symbol.rectangle_rotate'), title: t('rdp.rdpcontrolcenter.3837a3', undefined, '竖屏显示', this.i18nRevision),
            detail: this.portraitActive ? t('rdp.rdpcontrolcenter.183fe3', undefined, '已开启，再点一次恢复横屏', this.i18nRevision) : t('rdp.rdpcontrolcenter.ef0c53', undefined, '把远端画面转成竖向显示', this.i18nRevision),
            onAction: this.onTogglePortrait })
        }
      }
    }.width('100%').backgroundColor(this.pal().card).borderRadius(14)
      .border({ width: 0.5, color: this.pal().cardBorder })
  }

  @Builder private performanceCard() {
    Column() {
        Row() {
          Column().width(8).height(8).borderRadius(4).backgroundColor(this.perfColor())
          Text(this.perf().status).fontSize(12).fontWeight(FontWeight.Bold)
            .fontColor(this.perfColor()).margin({ left: 7 })
          Blank()
          Text(this.perf().transport).fontSize(10).fontColor(RDP_SESSION_CONTROL_ACCENT)
        }.width('100%').margin({ bottom: 6 })
        RdpMetricRow({ label: t('rdp.rdpdiagnosticshud.14b6b3', undefined, '传输', this.i18nRevision), value: rdpTransportStatusFor(this.stats.udp, this.tcpRecovery,
          this.transportPausedUntil, this.transportConnectedAt) })
        RdpMetricRow({ label: t('rdp.rdpdiagnosticshud.c29b58', undefined, '远端更新年龄', this.i18nRevision), value: this.perf().frameAge })
        RdpMetricRow({ label: t('rdp.rdpcontrolcenter.b64ed9', undefined, '送显队列 P95', this.i18nRevision), value: this.perf().queueP95 })
        RdpMetricRow({
          label: t('rdp.rdpcontrolcenter.063838', undefined, '上传 / 绘制 / Swap', this.i18nRevision),
          value: durationUs(this.stats.uploadP95Us) + ' / ' + durationUs(this.stats.drawP95Us) + ' / ' + durationUs(this.stats.swapP95Us)
        })
        RdpMetricRow({
          label: t('rdp.rdpcontrolcenter.03927c', undefined, '桌面尺寸', this.i18nRevision),
          value: this.stats.desktopWidth.toString() + ' × ' + this.stats.desktopHeight.toString()
        })
        RdpMetricRow({
          label: t('rdp.rdpdiagnosticshud.7593ed', undefined, '动态布局', this.i18nRevision),
          value: this.stats.displayControlDisabled ? t('rdp.rdpcontrolcenter.b75281', undefined, '本次已降级', this.i18nRevision) : (this.stats.displayControlReady ? t('rdp.rdpcontrolcenter.cff4c4', undefined, '可用 · ', this.i18nRevision) + this.stats.displayLastResult : t('rdp.rdpcontrolcenter.ba220f', undefined, '未协商', this.i18nRevision)),
          color: this.stats.displayControlDisabled ? this.pal().danger : ''
        })
        RdpMetricRow({ label: t('rdp.rdpcontrolcenter.fb66a5', undefined, '远端界面比例', this.i18nRevision), value: this.stats.displayScaleFactor.toString() + '%' })
        RdpMetricRow({
          label: t('rdp.rdpcontrolcenter.de5cc1', undefined, '送显 / 替换 / 拒绝', this.i18nRevision),
          value: this.stats.pumpRendered.toString() + ' / ' + this.stats.pumpReplaced.toString() + ' / ' + this.stats.pumpRejected.toString()
        })
        RdpMetricRow({
          label: t('rdp.rdpcontrolcenter.e041a4', undefined, '输入队列 / 峰值', this.i18nRevision),
          value: this.stats.inputQueueDepth.toString() + ' / ' + this.stats.inputQueueMax.toString()
        })
        RdpMetricRow({
          label: t('rdp.rdpcontrolcenter.68178e', undefined, '输入失败 / 网络失败', this.i18nRevision),
          value: this.stats.inputPostFailures.toString() + ' / ' + this.stats.networkCheckFailures.toString(),
          color: this.stats.inputPostFailures + this.stats.networkCheckFailures > 0 ? this.pal().danger : ''
        })
    }.width('100%').padding(12).backgroundColor(this.pal().card).borderRadius(14)
      .border({ width: 0.5, color: this.pal().cardBorder })
  }

  /** 竖屏显示 on a phone: the direction and whether Windows takes the portrait size, saved like 设置 › 竖屏显示. */
  @Builder private portraitCard() {
    Column() {
      Row({ space: 6 }) {
        Text(t('rdp.rdpcontrolcenter.3837a3', undefined, '竖屏显示', this.i18nRevision)).fontSize(11)
          .fontColor(this.pal().text3).constraintSize({ minWidth: 30, maxWidth: 64 }).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        RdpChoiceChip({
          label: t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', this.i18nRevision),
          selected: this.portraitOrientation !== 'portrait' && this.portraitOrientation !== 'follow',
          onSelect: (): void => { this.onPortraitOrientation('default'); }
        })
        RdpChoiceChip({
          label: t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', this.i18nRevision),
          selected: this.portraitOrientation === 'portrait',
          onSelect: (): void => { this.onPortraitOrientation('portrait'); }
        })
        RdpChoiceChip({
          label: t('settings.remoteportraitdisplaysetting.rdp_follow', undefined, '跟随旋转', this.i18nRevision),
          selected: this.portraitOrientation === 'follow',
          onSelect: (): void => { this.onPortraitOrientation('follow'); }
        })
        RdpScopeDot({ itemKey: RDP_HS_PORTRAIT_MODE, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        RdpScopeDot({ itemKey: RDP_HS_PORTRAIT_FOLLOW, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
      }.width('100%').padding(10).alignItems(VerticalAlign.Center)
      Divider().color(this.pal().divider)
      Row({ space: 6 }) {
        Text(t('settings.remoteportraitdisplaysetting.rdp_fit', undefined, '竖屏画面', this.i18nRevision)).fontSize(11)
          .fontColor(this.pal().text3).constraintSize({ minWidth: 30, maxWidth: 64 }).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        RdpChoiceChip({
          label: t('settings.remoteportraitdisplaysetting.rdp_fit_fill', undefined, '适应竖屏', this.i18nRevision),
          selected: this.portraitFit !== 'fit',
          onSelect: (): void => { this.onPortraitFit('fill'); }
        })
        RdpChoiceChip({
          label: t('settings.remoteportraitdisplaysetting.rdp_fit_contain', undefined, '完整缩小', this.i18nRevision),
          selected: this.portraitFit === 'fit',
          onSelect: (): void => { this.onPortraitFit('fit'); }
        })
        RdpScopeDot({ itemKey: RDP_HS_PORTRAIT_FIT, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
      }.width('100%').padding(10).alignItems(VerticalAlign.Center)
      Text(this.portraitFit === 'fit' ?
        t('settings.remoteportraitdisplaysetting.rdp_fit_contain_note', undefined, '远端桌面保持横向，按比例缩小后完整显示。', this.i18nRevision) :
        t('settings.remoteportraitdisplaysetting.rdp_fit_fill_note', undefined, 'Windows 改用竖向桌面，画面撑满手机；切换方向时远端窗口会重新排列。', this.i18nRevision))
        .fontSize(9).fontColor(this.pal().text3).width('100%').padding({ left: 12, right: 12, bottom: 10 })
    }.width('100%').backgroundColor(this.pal().card).borderRadius(14)
      .border({ width: 0.5, color: this.pal().cardBorder }).margin({ top: 8 })
  }

  @Builder private liveControlCard() {
    Column() {
        Row({ space: 6 }) {
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.d19ab1', undefined, '触控板', this.i18nRevision),
            selected: this.controlMode === 0,
            onSelect: (): void => { this.onControlMode(0); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.3f2ef3', undefined, '直接触控', this.i18nRevision),
            selected: this.controlMode === 1,
            onSelect: (): void => { this.onControlMode(1); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.dec974', undefined, '鼠标', this.i18nRevision),
            selected: this.controlMode === 2,
            onSelect: (): void => { this.onControlMode(2); }
          })
          RdpScopeDot({ itemKey: RDP_HS_CONTROL_MODE, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        }.width('100%').padding(10).alignItems(VerticalAlign.Center)
        Divider().color(this.pal().divider)
        // 键盘 apart from the pointer: a physical keyboard with the touchpad, or the soft keyboard with a mouse.
        Row({ space: 6 }) {
          Text(t('rdp.rdpcontrolcenter.e2766f', undefined, '键盘', this.i18nRevision)).fontSize(11).fontColor(this.pal().text3)
            .constraintSize({ minWidth: 30, maxWidth: 64 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.4afad8', undefined, '自动', this.i18nRevision),
            selected: this.keyboardIntent === 'automatic',
            onSelect: (): void => { this.onKeyboardIntent('automatic'); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.5a66a3', undefined, '虚拟', this.i18nRevision),
            selected: this.keyboardIntent === 'virtual',
            onSelect: (): void => { this.onKeyboardIntent('virtual'); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.b296a7', undefined, '实体', this.i18nRevision),
            selected: this.keyboardIntent === 'physical',
            onSelect: (): void => { this.onKeyboardIntent('physical'); }
          })
          RdpScopeDot({ itemKey: HS_KEYBOARD_INTENT, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
            onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
            onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        }.width('100%').padding(10).alignItems(VerticalAlign.Center)
        Divider().color(this.pal().divider)
        Row({ space: 6 }) {
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.6e6e58', undefined, '完整', this.i18nRevision),
            selected: this.displayScaleMode === 'fit',
            onSelect: (): void => { this.onDisplayScale('fit'); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.7359fb', undefined, '填满', this.i18nRevision),
            selected: this.displayScaleMode === 'fill',
            onSelect: (): void => { this.onDisplayScale('fill'); }
          })
          RdpChoiceChip({
            label: '1:1',
            selected: this.displayScaleMode === '100',
            onSelect: (): void => { this.onDisplayScale('100'); }
          })
          RdpChoiceChip({
            label: '125%',
            selected: this.displayScaleMode === '125',
            onSelect: (): void => { this.onDisplayScale('125'); }
          })
          RdpScopeDot({ itemKey: RDP_HS_LOCAL_VIEW, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        }.width('100%').padding({ left: 10, right: 10, top: 10, bottom: 4 }).alignItems(VerticalAlign.Center)
        Text(this.displayScaleMode === 'fill' ?
          t('rdp.rdpcontrolcenter.686ac8', undefined, '填满窗口不拉伸画面；比例不同时会居中裁边，可拖动画面查看', this.i18nRevision) :
          (this.displayScaleMode === 'fit' ? t('rdp.rdpcontrolcenter.897695', undefined, '完整显示远端桌面；自适应分辨率可同时避免比例黑边', this.i18nRevision) :
            t('rdp.rdpcontrolcenter.25f091', undefined, '1:1 与百分比只缩放本机画面，不改变远端分辨率', this.i18nRevision)))
          .fontSize(9).fontColor(this.pal().text3).width('100%')
          .padding({ left: 12, right: 12, bottom: 8 })
        Divider().color(this.pal().divider)
        RdpToggleRow({
          title: t('rdp.rdpcontrolcenter.91ad80', undefined, '手势缩放与平移', this.i18nRevision),
          detail: t('rdp.rdpcontrolcenter.19355a', undefined, '双指张合缩放；放大后双指移动画面，滚动用三指', this.i18nRevision),
          value: this.canvasZoomEnabled,
          scopeOverridden: this.scopeOwn(RDP_HS_PINCH_ZOOM), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_PINCH_ZOOM),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_PINCH_ZOOM,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_PINCH_ZOOM]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_PINCH_ZOOM]); },
          onToggle: this.onCanvasZoom
        })
        Divider().color(this.pal().divider).margin({ left: 12 })
        RdpActionRow({
          icon: $r('sys.symbol.display'),
          title: t('rdp.rdpcontrolcenter.4baa1a', undefined, '复位画面', this.i18nRevision),
          detail: this.canvasResetAvailable ? t('rdp.rdpcontrolcenter.c239d5', undefined, '恢复默认缩放并居中；已是默认缩放时切换为完整显示', this.i18nRevision) :
            t('rdp.rdpcontrolcenter.59e26e', undefined, '画面已完整显示；点按可重新同步画面尺寸', this.i18nRevision),
          onAction: this.onResetCanvas
        })
        Divider().color(this.pal().divider).margin({ left: 12 })
        RdpToggleRow({
          title: t('rdp.rdpcontrolcenter.cb4e5a', undefined, '反转滚轮方向', this.i18nRevision),
          detail: t('rdp.rdpcontrolcenter.91e9d0', undefined, '立即同步到当前 RDP 会话输入', this.i18nRevision),
          value: this.reverseWheel,
          scopeOverridden: this.scopeOwn(RDP_HS_REVERSE_WHEEL), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_REVERSE_WHEEL),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_REVERSE_WHEEL,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_REVERSE_WHEEL]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_REVERSE_WHEEL]); },
          onToggle: this.onReverseWheel
        })
        Divider().color(this.pal().divider).margin({ left: 12 })
        this.wheelSpeedRow()
        if (this.controlMode === 0) {
          Divider().color(this.pal().divider).margin({ left: 12 })
          this.touchpadGestureSchemeRow()
          Divider().color(this.pal().divider).margin({ left: 12 })
          this.touchpadSpeedRow()
        }
    }.width('100%').backgroundColor(this.pal().card).borderRadius(14)
      .border({ width: 0.5, color: this.pal().cardBorder })
  }

  @Builder private channelCard() {
    Column() {
        RdpToggleRow({
          title: t('rdp.rdpcontrolcenter.bdf3ca', undefined, '剪贴板同步', this.i18nRevision),
          detail: this.clipboardEnabled ? (this.clipboardReady ? t('rdp.rdpcontrolcenter.d37290', undefined, '当前已允许双向文本同步', this.i18nRevision) : t('rdp.rdpcontrolcenter.63dcc1', undefined, '偏好已保存，本次未协商通道，重连后生效', this.i18nRevision)) : t('rdp.rdpcontrolcenter.52bf14', undefined, '当前连接已立即停止同步；重新开启可能需要重连', this.i18nRevision),
          value: this.clipboardEnabled,
          scopeOverridden: this.scopeOwn(RDP_HS_CLIPBOARD), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_CLIPBOARD),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_CLIPBOARD,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_CLIPBOARD]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_CLIPBOARD]); },
          onToggle: this.onClipboard
        })
        if (this.clipboardEnabled) {
          Divider().color(this.pal().divider).margin({ left: 12 })
          RdpToggleRow({
            title: t('rdp.rdpcontrolcenter.2eaf91', undefined, '自动接收文件和图片', this.i18nRevision),
            detail: this.isDesktopDevice ? t('rdp.rdpcontrolcenter.0d0c37', undefined, '开启后，远端复制的图片和 50 MB 以内的文件会自动下载到本机；关闭时由你点按接收。文本始终自动同步。', this.i18nRevision) :
              t('rdp.rdpcontrolcenter.f99ea1', undefined, '开启后，远端复制的图片会自动下载到本机；关闭时由你点按接收。文本始终自动同步。', this.i18nRevision),
            value: this.clipboardAutoReceive,
            scopeOverridden: this.scopeOwn(HS_AUTO_RECEIVE), scopeCanApplyAll: this.scopeApplyAll(HS_AUTO_RECEIVE),
            scopeOwnerId: 'RdpControlCenter:' + HS_AUTO_RECEIVE,
            onScopeApplyAll: (): void => { this.onHostScopeApplyAll([HS_AUTO_RECEIVE]); },
            onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([HS_AUTO_RECEIVE]); },
            onToggle: this.onClipboardAutoReceive
          })
        }
        Divider().color(this.pal().divider).margin({ left: 12 })
        RdpToggleRow({
          title: t('rdp.rdpcontrolcenter.e888b3', undefined, '悬浮性能监视器', this.i18nRevision),
          detail: t('rdp.rdpcontrolcenter.d10dcb', undefined, '控制面板关闭后继续显示可拖动指标卡', this.i18nRevision),
          value: this.diagnosticsEnabled,
          scopeOverridden: this.scopeOwn(RDP_HS_DIAGNOSTICS), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_DIAGNOSTICS),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_DIAGNOSTICS,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_DIAGNOSTICS]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_DIAGNOSTICS]); },
          onToggle: this.onDiagnostics
        })
    }.width('100%').backgroundColor(this.pal().card).borderRadius(14)
      .border({ width: 0.5, color: this.pal().cardBorder })
  }

  @Builder private reconnectCard() {
    Column() {
        Text(t('rdp.rdpcontrolcenter.5a0cac', undefined, 'Windows 远端分辨率', this.i18nRevision)).fontSize(11).fontColor(this.pal().text2)
          .width('100%').margin({ bottom: 6 })
        Scroll() {
          Row({ space: 6 }) {
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.2278f1', undefined, '自适应（推荐）', this.i18nRevision),
              selected: this.resolutionSelected() === 'auto',
              onSelect: (): void => { this.onResolution('auto'); }
            })
            ForEach(this.orderedResolutionPresets(), (preset: RemoteResolutionPreset): void => {
              RdpChoiceChip({
                label: preset.label,
                selected: this.resolutionSelected() === preset.id,
                onSelect: (): void => { this.onResolution(preset.id); }
              })
            }, (preset: RemoteResolutionPreset): string => preset.id)
          }
        }.width('100%').height(38).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        Text(this.resolutionSelectionSummary()).fontSize(9)
          .fontColor(this.pal().text3).width('100%').margin({ top: 5, bottom: 10 })
        if (this.isDesktopDevice && this.resolutionSelected() === 'auto') {
          this.followWindowRow()
        }
        Divider().color(this.pal().divider)
        Text(t('rdp.rdpcontrolcenter.3032dc', undefined, '远端界面大小', this.i18nRevision)).fontSize(11).fontColor(this.pal().text2)
          .width('100%').margin({ top: 10, bottom: 6 })
        Scroll() {
          Row({ space: 6 }) {
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.4afad8', undefined, '自动', this.i18nRevision),
              selected: this.remoteUiScale === 'auto',
              onSelect: (): void => { this.onRemoteUiScale('auto'); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.8beedd', undefined, '标准', this.i18nRevision),
              selected: this.remoteUiScale === '100',
              onSelect: (): void => { this.onRemoteUiScale('100'); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.0889c3', undefined, '大', this.i18nRevision),
              selected: this.remoteUiScale === '140',
              onSelect: (): void => { this.onRemoteUiScale('140'); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.7a5c60', undefined, '特大', this.i18nRevision),
              selected: this.remoteUiScale === '180',
              onSelect: (): void => { this.onRemoteUiScale('180'); }
            })
          }
        }.width('100%').height(38).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        Text(this.remoteUiScaleSummary).fontSize(9)
          .fontColor(this.pal().text3).width('100%').margin({ top: 5, bottom: 10 })
        Divider().color(this.pal().divider)
        Row() {
          Text(t('rdp.rdpcontrolcenter.d226bb', undefined, '色彩深度', this.i18nRevision)).fontSize(11).fontColor(this.pal().text2)
          RdpScopeDot({ itemKey: RDP_HS_COLOR_DEPTH, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        }.width('100%').margin({ top: 10, bottom: 6 }).alignItems(VerticalAlign.Center)
        Row({ space: 6 }) {
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.998340', undefined, '16 位', this.i18nRevision),
            selected: this.colorDepth === 16,
            onSelect: (): void => { this.onColorDepth(16); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.3a94a3', undefined, '24 位', this.i18nRevision),
            selected: this.colorDepth === 24,
            onSelect: (): void => { this.onColorDepth(24); }
          })
          RdpChoiceChip({
            label: t('rdp.rdpcontrolcenter.18f118', undefined, '32 位', this.i18nRevision),
            selected: this.colorDepth === 32,
            onSelect: (): void => { this.onColorDepth(32); }
          })
        }.width('100%')
        Divider().color(this.pal().divider).margin({ top: 10 })
        Row() {
          Text(t('rdp.rdpcontrolcenter.6173db', undefined, '登录身份格式', this.i18nRevision)).fontSize(11).fontColor(this.pal().text2)
          RdpScopeDot({ itemKey: RDP_HS_AUTH_IDENTITY, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
        }.width('100%').margin({ top: 10, bottom: 6 }).alignItems(VerticalAlign.Center)
        Scroll() {
          Row({ space: 6 }) {
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.07566c', undefined, 'MSA 前缀', this.i18nRevision),
              selected: this.authIdentityMode === 0,
              onSelect: (): void => { this.onAuthIdentityMode(0); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.cb78b4', undefined, 'MSA 域', this.i18nRevision),
              selected: this.authIdentityMode === 1,
              onSelect: (): void => { this.onAuthIdentityMode(1); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.78d063', undefined, '仅邮箱', this.i18nRevision),
              selected: this.authIdentityMode === 2,
              onSelect: (): void => { this.onAuthIdentityMode(2); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.444557', undefined, 'AAD 前缀', this.i18nRevision),
              selected: this.authIdentityMode === 3,
              onSelect: (): void => { this.onAuthIdentityMode(3); }
            })
            RdpChoiceChip({
              label: t('rdp.rdpcontrolcenter.8499a8', undefined, 'AAD 域', this.i18nRevision),
              selected: this.authIdentityMode === 4,
              onSelect: (): void => { this.onAuthIdentityMode(4); }
            })
          }
        }.width('100%').height(38).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        Divider().color(this.pal().divider).margin({ top: 10 })
        RdpToggleRow({
          title: t('rdp.rdpcontrolcenter.5e8a9a', undefined, 'TLS 兼容登录', this.i18nRevision),
          detail: t('rdp.hostscope.tls_detail', undefined, '只对这台主机生效。仅用于已取消强制 NLA 的可信 Windows，安全性较低', this.i18nRevision),
          value: this.tlsWithoutNla,
          scopeOverridden: this.scopeOwn(RDP_HS_TLS_WITHOUT_NLA), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_TLS_WITHOUT_NLA),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_TLS_WITHOUT_NLA,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_TLS_WITHOUT_NLA]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_TLS_WITHOUT_NLA]); },
          onToggle: this.onTlsWithoutNla
        })
        Divider().color(this.pal().divider).margin({ left: 12 })
        RdpToggleRow({ title: t('rdp.rdpcontrolcenter.759c46', undefined, '远端音频', this.i18nRevision), detail: t('rdp.rdpcontrolcenter.2b5b82', undefined, '下次连接生效', this.i18nRevision), value: this.audioEnabled,
          scopeOverridden: this.scopeOwn(RDP_HS_AUDIO), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_AUDIO),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_AUDIO,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_AUDIO]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_AUDIO]); },
          onToggle: this.onAudio })
        Divider().color(this.pal().divider).margin({ left: 12 })
        RdpToggleRow({ title: t('rdp.rdpcontrolcenter.bbefc7', undefined, '麦克风', this.i18nRevision), detail: this.micDetail, value: this.micEnabled,
          scopeOverridden: this.scopeOwn(RDP_HS_MIC), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_MIC),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_MIC,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_MIC]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_MIC]); },
          onToggle: this.onMic })
        Divider().color(this.pal().divider).margin({ left: 12 })
        RdpToggleRow({ title: t('rdp.rdpcontrolcenter.08df9d', undefined, '共享文件夹', this.i18nRevision), detail: this.driveEnabled ? '\\\\tsclient\\' + this.driveNameDraft : t('rdp.sharedfolder.cc_detail', undefined, '立即生效，Windows 上能打开这台设备的文件夹', this.i18nRevision), value: this.driveEnabled,
          scopeOverridden: this.scopeOwn(RDP_HS_SHARED_FOLDER), scopeCanApplyAll: this.scopeApplyAll(RDP_HS_SHARED_FOLDER),
          scopeOwnerId: 'RdpControlCenter:' + RDP_HS_SHARED_FOLDER,
          onScopeApplyAll: (): void => { this.onHostScopeApplyAll([RDP_HS_SHARED_FOLDER]); },
          onScopeFollowGlobal: (): void => { this.onHostScopeFollowGlobal([RDP_HS_SHARED_FOLDER]); },
          onToggle: this.onDrive })
        if (this.driveEnabled) {
          TextInput({ text: this.driveNameDraft, placeholder: 'RemoteD' })
            .maxLength(7)
            .height(40).fontSize(12).fontColor(this.pal().text)
            .backgroundColor(this.pal().surface).borderRadius(10)
            .margin({ left: 12, right: 12, bottom: 12 })
            .onChange((value: string): void => { this.driveNameDraft = value; })
            .onSubmit((_enterKey: EnterKeyType): void => { this.onDriveName(this.driveNameDraft); })
            .onBlur((): void => { this.onDriveName(this.driveNameDraft); })
        }
    }.width('100%').padding({ left: 12, right: 12, top: 12 })
      .backgroundColor(this.pal().card).borderRadius(14)
      .border({ width: 0.5, color: this.pal().cardBorder })
  }

  @Builder private transportChoices() {
    if (this.transportVisible) {
      Row() {
        RdpSectionTitle({ title: t('rdp.rdptransportpicker.e659fd', undefined, '传输方式', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.107868', undefined, '下次连接生效', this.i18nRevision) })
          .layoutWeight(1)
        RdpScopeDot({ itemKey: RDP_HS_TRANSPORT, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
      }.width('100%').alignItems(VerticalAlign.Bottom)
      Row({ space: 6 }) {
        RdpChoiceChip({ label: t('rdp.rdptransportpicker.2e5bd9', undefined, '仅 TCP', this.i18nRevision), selected: this.transportPolicy === 'tcp',
          onSelect: (): void => { this.onTransportPolicy('tcp'); } })
        RdpChoiceChip({ label: t('rdp.rdptransportpicker.c7ee87', undefined, '自动尝试 UDP（测试版）', this.i18nRevision), selected: this.transportPolicy === 'auto',
          onSelect: (): void => { if (this.transportRouteNote === '') { this.onTransportPolicy('auto'); } } })
          .opacity(this.transportRouteNote === '' ? 1 : 0.4)
      }.width('100%')
      Text((this.transportRouteNote !== '' ? this.transportRouteNote :
        t('rdp.rdptransportpicker.1854df', undefined, '直连且服务器支持时尝试 UDP，不行就自动用 TCP。', this.i18nRevision)) + t('rdp.rdpcontrolcenter.d30949', undefined, '只在本设备对这台主机生效。', this.i18nRevision))
        .fontSize(10).fontColor(this.pal().text3).margin({ top: 6, bottom: this.transportPausedUntil > Date.now() ? 6 : 10 })
      if (this.transportPausedUntil > Date.now()) {
        RdpChoiceChip({ label: t('rdp.rdpcontrolcenter.517d6e', undefined, '重新尝试 UDP', this.i18nRevision), selected: false, onSelect: (): void => { this.onTransportRetry(); } })
          .margin({ bottom: 10 })
      }
    }
  }

  @Builder private graphicsModeChoices() {
    if (this.graphicsModeVisible) {
      Row() {
        RdpSectionTitle({ title: t('rdp.rdpgraphicsmodepicker.e9e315', undefined, '图形模式（实验）', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.8dab4d', undefined, '重新连接后生效', this.i18nRevision) })
          .layoutWeight(1)
        RdpScopeDot({ itemKey: RDP_HS_GRAPHICS_MODE, overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
          onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
          onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
      }.width('100%').alignItems(VerticalAlign.Bottom)
      Row({ space: 6 }) {
        ForEach(RDP_GRAPHICS_MODES, (mode: RdpGraphicsMode): void => {
          RdpChoiceChip({ label: rdpGraphicsModeLabel(mode), selected: this.graphicsMode === mode,
            onSelect: (): void => { this.onGraphicsMode(mode); } })
        }, (mode: RdpGraphicsMode): string => mode)
      }.width('100%')
      Text(rdpGraphicsModeDetail(this.graphicsMode) + t('rdp.rdpcontrolcenter.c79b63', undefined, '只在本设备对这台主机生效，不进入云同步和备份。', this.i18nRevision))
        .fontSize(10).fontColor(this.pal().text3).margin({ top: 6, bottom: 4 })
      if (this.graphicsMode === 'classic' && this.colorDepth !== 32) {
        Text(t('rdp.rdpcontrolcenter.fe595a', undefined, '经典 RemoteFX 需要 32 位色深，当前色深为 ', this.i18nRevision) + this.colorDepth.toString() +
          t('rdp.rdpcontrolcenter.914ec9', undefined, ' 位，服务器可能改用位图更新。', this.i18nRevision)).fontSize(10).fontColor(this.pal().text3).margin({ bottom: 4 })
      }
      if (this.graphicsMode !== this.graphicsModeHonoured) {
        Text(t('rdp.rdpcontrolcenter.a0e09c', undefined, '这次连接使用「', this.i18nRevision) + rdpGraphicsModeLabel(this.graphicsModeHonoured) + t('rdp.rdpcontrolcenter.ea34da', undefined, '」，重新连接后改用「', this.i18nRevision) +
          rdpGraphicsModeLabel(this.graphicsMode) + t('common.punct.corner_quote_stop', undefined, '」。', this.i18nRevision)).fontSize(10).fontColor(this.pal().text2)
          .margin({ bottom: 6 })
        if (this.graphicsReconnectNeedsPassword) {
          Text(t('rdp.rdpcontrolcenter.8e181f', undefined, '这台主机的密码不保存，不能在会话内重连。已保存的图形模式会在下次从主机列表连接时生效。', this.i18nRevision))
            .fontSize(10).fontColor(this.pal().text2).margin({ bottom: 6 })
        } else {
          RdpActionRow({
            icon: $r('sys.symbol.arrow_clockwise'),
            title: t('rdp.rdpcontrolcenter.db728f', undefined, '立即重连', this.i18nRevision),
            detail: t('rdp.rdpcontrolcenter.095793', undefined, '以「', this.i18nRevision) + rdpGraphicsModeLabel(this.graphicsMode) + t('rdp.rdpcontrolcenter.d43837', undefined, '」图形模式重新连接', this.i18nRevision),
            onAction: (): void => { this.onGraphicsModeReconnect(this.graphicsMode); }
          })
        }
      } else if (this.graphicsModeHonoured !== 'compat') {
        RdpActionRow({
          icon: $r('sys.symbol.arrow_clockwise'),
          title: this.graphicsReconnectNeedsPassword ? t('rdp.rdpcontrolcenter.709182', undefined, '画面异常？下次改用兼容模式', this.i18nRevision) : t('rdp.rdpcontrolcenter.78d89d', undefined, '画面异常？改用兼容模式重连', this.i18nRevision),
          detail: this.graphicsReconnectNeedsPassword ?
            t('rdp.rdpcontrolcenter.a16d55', undefined, '这台主机的密码不保存：保存后请回到主机列表重新连接', this.i18nRevision) : t('rdp.rdpcontrolcenter.f8c0af', undefined, '只对这台主机生效，流畅度可能下降', this.i18nRevision),
          onAction: (): void => { this.onGraphicsModeReconnect('compat'); }
        })
      }
      if (this.stats.gfxEvidence !== undefined && this.stats.gfxEvidence.fallbackConsumed) {
        Text(t('rdp.rdpcontrolcenter.969712', undefined, '已切换为兼容图形模式：上一次连接这台主机时图形通道失败。', this.i18nRevision)).fontSize(10)
          .fontColor(this.pal().text3).margin({ top: 6, bottom: 4 })
      }
      Column().height(8)
    }
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(this.hostName || 'Windows').fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(this.gt().ink).fontFamily(AppTheme.fontFamily)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Circle().width(7).height(7).fill(this.gt().good)
            Text('RDP · ' + this.connectedLabel + ' · ' + this.controlModeLabel()).fontSize(12).fontColor(this.gt().ink2)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ left: 6 }).layoutWeight(1)
          }.margin({ top: 3 }).alignItems(VerticalAlign.Center)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button() { SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2]) }
          .width(30).height(30).padding(0).borderRadius(15).backgroundColor(this.gt().track).margin({ left: 8 })
          .onClick(this.onClose).accessibilityText(t('rdp.rdpcontrolcenter.06df58', undefined, '关闭 RDP 控制中心', this.i18nRevision))
      }.width('100%').padding({ left: 4 }).alignItems(VerticalAlign.Center)
      this.hostScopeEntry()
      Scroll() {
        Column() {
          RdpSectionTitle({ title: t('rdp.rdpcontrolcenter.309c0a', undefined, '快捷操作', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision) })
          this.quickActions()
          this.transportChoices()
          this.graphicsModeChoices()
          RdpSectionTitle({ title: t('rdp.rdpcontrolcenter.289eb8', undefined, '性能监视', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.bd1ab1', undefined, '实时', this.i18nRevision) })
          this.performanceCard()
          SessionTrafficHud({ traffic: this.traffic, expanded: true, light: !this.gt().dark }).padding(12)
          RdpScopeSectionTitle({
            overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
            onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
            onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); },
            onOpenSummary: (): void => { this.onHostScopeSummary(); },
             card: 'control', title: t('rdp.rdpcontrolcenter.a9f5ce', undefined, '控制与显示', this.i18nRevision),
            activation: t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision) })
          this.liveControlCard()
          if (this.portraitEnabled) {
            this.portraitCard()
          }
          RdpScopeSectionTitle({
            overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
            onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
            onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); },
            onOpenSummary: (): void => { this.onHostScopeSummary(); },
            card: 'channel',
            title: t('rdp.rdpcontrolcenter.ba4da8', undefined, 'RDP 通道', this.i18nRevision),
            activation: this.clipboardEnabled && !this.clipboardReady ? t('rdp.rdpcontrolcenter.839ee9', undefined, '重连后生效', this.i18nRevision) : t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision)
          })
          this.channelCard()
          RdpScopeSectionTitle({
            overridden: this.hostScopeOverridden, applyAll: this.hostScopeApplyAll,
            onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
            onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); },
            onOpenSummary: (): void => { this.onHostScopeSummary(); },
            card: 'session',
            title: t('rdp.rdpcontrolcenter.fd4aa6', undefined, '远端会话参数', this.i18nRevision),
            activation: this.isDesktopDevice && this.stats.displayControlReady ? t('rdp.rdpcontrolcenter.6df001', undefined, '分辨率可实时生效', this.i18nRevision) : t('rdp.rdpcontrolcenter.839ee9', undefined, '重连后生效', this.i18nRevision)
          })
          this.reconnectCard()
          RdpSectionTitle({ title: t('rdp.rdpcontrolcenter.cd7a90', undefined, '连接操作', this.i18nRevision) })
          Column() {
            RdpActionRow({
              icon: $r('sys.symbol.xmark_circle_fill'),
              title: t('rdp.rdpcontrolcenter.fc977f', undefined, '断开 RDP 会话', this.i18nRevision),
              detail: t('rdp.rdpcontrolcenter.0fa7a0', undefined, '仅断开当前客户端连接', this.i18nRevision),
              onAction: this.onDisconnect,
              dangerous: true
            })
          }.width('100%').backgroundColor(this.pal().card).borderRadius(14)
            .border({ width: 0.5, color: this.pal().cardBorder })
          Column().height(20)
        }.width('100%')
      }.layoutWeight(1).width('100%').scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).fadingEdge(true, sessionEdgeFade())
        .margin({ top: 4 })
    }
    .width(this.panelWidth()).height('100%')
    .padding({ left: 12, right: 12, top: 14 })
    .borderRadius(24)
    // The same light frosted glass as the rail and the session panel.
    .backgroundEffect(this.gt().effect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .shadow(this.gt().shadow)
    // HitTestMode.Block targets only this container and suppresses its
    // descendants. The hierarchy variant keeps buttons/Scroll interactive
    // and prevents the same pointer transaction reaching the remote canvas.
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }
}
