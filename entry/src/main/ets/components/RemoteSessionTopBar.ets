import { appUiButtonFill, appUiButtonText, appUiTint } from '../common/AppUiColorPolicy';
import { SessionGlassTone, sessionGlass, sessionPanelTransition } from '../common/SessionGlass';
import { remoteKeyboardButtonAction } from '../services/RemoteKeyboardEntryPolicy';
import { SessionRailScroll } from './SessionRailScroll';
import { HostScopeGroupHeader } from './hostsession/HostScopeGroupHeader';
import { HostScopeDot } from './hostsession/HostScopeDot';
import {
  RustDeskHostScopeSection,
  rustDeskHostScopeSectionOverridden,
  rustDeskHostScopeSectionTitle
} from '../services/hostsession/RustDeskHostScopePanelPolicy';
import {
  HS_AUTO_RECEIVE,
  HS_KEYBOARD_INTENT,
  HS_SCREEN_AVOIDANCE,
  HS_TOUCHPAD_GESTURE,
  RUSTDESK_HS_AUDIO,
  RUSTDESK_HS_BROWSE_MODE,
  RUSTDESK_HS_CLIPBOARD,
  RUSTDESK_HS_CODEC,
  RUSTDESK_HS_CONTROL_MODE,
  RUSTDESK_HS_DESKTOP_FLIP,
  RUSTDESK_HS_DIAGNOSTICS,
  RUSTDESK_HS_FILE_PASTE,
  RUSTDESK_HS_FOLLOW_WINDOW,
  RUSTDESK_HS_FPS,
  RUSTDESK_HS_IMAGE_QUALITY,
  RUSTDESK_HS_LOCAL_CURSOR,
  RUSTDESK_HS_LOCAL_VIEW,
  RUSTDESK_HS_MIC,
  RUSTDESK_HS_PORTRAIT_MODE,
  RUSTDESK_HS_PRIVACY,
  RUSTDESK_HS_QUALITY_MORE,
  RUSTDESK_HS_RELATIVE_MOUSE,
  RUSTDESK_HS_REMOTE_DISPLAY,
  RUSTDESK_HS_REVERSE_WHEEL,
  RUSTDESK_HS_SWAP_BUTTONS,
  RUSTDESK_HS_TOUCHPAD_SPEED,
  RUSTDESK_HS_WHEEL_FOLLOWS_KEYBOARD,
  RUSTDESK_HS_WHEEL_SPEED
} from '../services/hostsession/HostSessionSettingCatalog';
import { SessionRail, SessionRailItem } from './session/SessionRail';
import { SlidingSegment, SlidingSegmentTone } from './SlidingSegment';
import {
  DEFAULT_TOUCHPAD_GESTURE_SCHEME,
  TouchpadGestureScheme,
  normalizeTouchpadGestureScheme,
  touchpadGestureSchemeLabel,
  touchpadGestureSchemeSummary
} from '../services/TouchGestureTimingPolicy';
import { RemoteSessionInputOwner } from '../services/RemoteSessionInputOwner';
import {
  normalizeRemoteWindowSizingMode,
  REMOTE_WINDOW_SIZING_MODES,
  RemoteWindowSizingMode,
  remoteWindowSizingDescription,
  remoteWindowSizingLabel
} from '../services/RemoteWindowSizingPolicy';
import {
  normalizeRustDeskFps,
  RUSTDESK_FPS_CHOICES,
  rustDeskFpsChoiceLabel,
  rustDeskFpsLockedByQuality
} from '../services/RustDeskFrameRatePolicy';
import {
  RUSTDESK_CUSTOM_QUALITY_MORE_CHOICES,
  RUSTDESK_CUSTOM_QUALITY_STANDARD_CHOICES,
  RUSTDESK_CUSTOM_STANDARD_FPS_CAP,
  RUSTDESK_QUALITY_BALANCED,
  RUSTDESK_QUALITY_BEST,
  RUSTDESK_QUALITY_LOW,
  isRustDeskCustomQuality,
  isRustDeskMaxImageQuality,
  rustDeskCustomQualityPercent,
  rustDeskCustomQualityValue,
  rustDeskEffectiveImageQuality,
  rustDeskImageQualityDetail,
  rustDeskImageQualityLabel
} from '../services/RustDeskImageQualityPolicy';
import { curves } from '@kit.ArkUI';
import {
  REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND,
  REMOTE_SESSION_COLLAPSED_RAIL_BORDER,
  REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT,
  REMOTE_SESSION_COLLAPSED_RAIL_ICON,
  REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH,
  REMOTE_SESSION_COLLAPSED_RAIL_WIDTH,
  REMOTE_SESSION_COLLAPSED_TOP_HEIGHT,
  REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT,
  REMOTE_SESSION_COLLAPSED_TOP_WIDTH,
  RemoteSessionPrimaryActionId,
  RustDeskTopBarSubMenuId,
  RustDeskTopBarSubMenuState,
  RemoteTopBarLayout,
  remoteKeyboardSidebarAction,
  remoteKeyboardSurfaceOpen,
  remoteSessionPrimaryActionIds,
  remoteSessionRailDragOffset,
  remoteSessionRailShouldCollapse,
  rustDeskTopBarAutoCollapseDelayMs,
  rustDeskTopBarSubMenuForItem,
  reduceRustDeskTopBarSubMenuState,
  rustDeskTouchpadSpeedOptions,
  rustDeskSessionControlMode,
  rustDeskSessionControlModeChoices,
  RustDeskSessionControlModeChoice,
  rustDeskTouchpadSpeedLeadsMenu,
  remoteSessionActionAvailability,
  remoteSessionEdgeRailWidth
} from '../services/RemoteSessionTopBarPolicy';
import { RemoteSessionCapabilities } from '../services/RemoteSessionCapabilityPolicy';
import { RemoteWheelSpeedControl } from './RemoteWheelSpeedControl';
import {
  normalizeRemoteWheelSpeed,
  remoteWheelSessionSpeedChoices,
  remoteWheelSpeedLabel
} from '../services/RemoteWheelPreferencePolicy';
import {
  RustDeskDisplayCapabilities,
  RustDeskDisplayInfo,
  RustDeskDisplayResolution
} from '../types/rdpnapi';
import { RustDeskDisplaySwitchState } from '../services/RustDeskDisplaySwitchPolicy';
import {
  rustDeskDesktopFlipState,
  toggleRustDeskDesktopFlipAxis,
  RustDeskDesktopFlipAxis,
  RustDeskDesktopFlipMode,
  RustDeskDesktopFlipState
} from '../services/RustDeskDesktopFlipPolicy';
import {
  remoteSessionSidebarAnchoredMenuTop,
  remoteSessionSidebarCanvasHeight,
  remoteSessionSidebarMenuMaxHeight,
  remoteSessionSidebarMenuWidth,
  remoteSessionSidebarVisibleRailHeight
} from '../services/RemoteSessionSidebarLayoutPolicy';
import {
  RemotePortraitSidebarHeightMode,
  remotePortraitSidebarHeightPx,
  normalizeRemotePortraitSidebarHeightMode
} from '../services/RemotePortraitSidebarPolicy';
import { RustDeskPrivacyImplChoice, rustDeskPrivacyImplChoices } from '../services/RustDeskLiveOptionsPolicy';
import { rustDeskSshSessionEntryOffered } from '../services/rustdesktunnel/RustDeskTunnelSessionEntry';
import { rustDeskTerminalSessionEntryOffered } from '../services/rustdeskterminal/RustDeskTerminalSessionEntry';
import { rustDeskVoiceCallOn, rustDeskVoiceMenuLabel } from '../services/MicrophoneRedirect';
import { common } from '@kit.AbilityKit';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import {
  SESSION_RAIL_DRAGGED_SIDE_KEY, SESSION_RAIL_SIDE_KEY, SESSION_TOOLBAR_BUTTONS_KEY, arrangeSessionToolbarItems,
  normalizeSessionRailSide, sessionRailEdge, sessionRailEdgeAfterDrag
} from '../services/SessionToolbarSettings';
import { SessionToolbarSettingsStore } from '../services/SessionToolbarSettingsStore';
import { liquidSwitch } from './ui/LiquidSwitch';

const EMPTY_RUSTDESK_DISPLAY_CAPABILITIES: RustDeskDisplayCapabilities = {
  supported: false,
  currentDisplay: 0,
  switchGeneration: 0,
  readySwitchGeneration: 0,
  pendingDisplay: -1,
    confirmedDisplay: -1,
    inputBlocked: false,
    multiCanvasPreviewSupported: false,
    multiCanvasPreviewMaxDisplays: 2,
    multiCanvasPreviewActive: false,
    multiCanvasPreviewDisplay: -1,
  width: 0,
  height: 0,
  originalWidth: 0,
  originalHeight: 0,
  scaleMilli: 1000,
  geometryEpoch: 0,
  resolutions: [],
  displays: []
};

const EMPTY_RUSTDESK_DISPLAY_SWITCH_STATE: RustDeskDisplaySwitchState = {
  generation: 0,
  pendingDisplay: -1,
  startedAtMs: 0,
  inputBlocked: false,
  timeoutNotified: false
};

const EMPTY_RUSTDESK_DISPLAY_RESOLUTION: RustDeskDisplayResolution = {
  width: 0,
  height: 0
};

export interface RemoteSessionTopBarActions {
  onPhoneAction: (action: number) => void;
  onPhoneOrientation: (enabled: boolean) => void;
  onDisconnect: () => void;
  onHideTopBar: () => void;
  onRefreshFrame: () => void;
  /** Independent session window: enter or leave immersive fullscreen (same as F11). */
  onToggleFullscreen: () => void;
  onOpenKeyboard: () => void;
  /** 屏幕避让: whether a keyboard moves the picture (all remote desktop sessions). */
  onToggleScreenAvoidance: () => void;
  onOpenModifiers: () => void;
  /** 'windows' | 'mac' 软键盘（实体键盘布局）：点按开关。 */
  onOpenSoftKeyboard: (family: string) => void;
  /** 长按软键盘菜单项：打开该软键盘的设置卡片。 */
  onEditSoftKeyboard: (family: string) => void;
  onCloseKeyboardSurface: () => void;
  onQuickOpenKeyboard: () => void;
  onOpenFileTransfer: () => void;
  onCtrlAltDel: () => void;
  onLockRemote: () => void;
  /** SSH over RustDesk (Debug builds): leave the session for the host list's "SSH 连接" of this device. */
  onOpenRustDeskSsh: () => void;
  /** RustDesk native terminal (Debug builds): leave the session for the host list's "RustDesk 终端" of this device. */
  onOpenRustDeskTerminal: () => void;
  /** 截屏给 AI 看 (Pro). */
  /** impl: 0 the peer's default (or, for off, the one that is on); else 模式 1 / 模式 2 as rustDeskPrivacyImplChoices. */
  onTogglePrivacy: (on: boolean, impl: number) => void;
  /** Plug a Windows peer's virtual display in or out (display -1 with on=false: all of them). */
  onToggleRustDeskVirtualDisplay: (display: number, on: boolean) => void;
  onToggleAudio: (on: boolean) => void;
  /** RustDesk 语音对讲: request (true) or hang up (false). */
  onToggleVoiceCall: (on: boolean) => void;
  onToggleClipboard: (on: boolean) => void;
  onToggleFilePaste: (on: boolean) => void;
  onToggleAutoReceive: (on: boolean) => void;
  onSetViewScaleMode: (mode: string) => void;
  onResetCanvasTransform: () => void;
  onRotateRemoteDisplay: () => void;
  onTogglePortraitDisplay: () => void;
  onObserveVideoOrientation: (orientation: number) => void;
  onSetRustDeskDesktopFlipMode: (mode: RustDeskDesktopFlipMode) => void;
  onOpenRustDeskResolution: () => void;
  onSelectRustDeskDisplay: (display: number) => void;
  onSetRustDeskDisplayResolution: (width: number, height: number) => void;
  /** PC 「匹配本机屏幕」: while the resolution is 自动 the peer's resolution follows the local screen. */
  onSetRustDeskFollowWindow: (on: boolean) => void;
  onSetRustDeskImageQuality: (quality: number) => void;
  /** 「更高画质」: custom quality above 100% and above 30 FPS. Off by default. */
  onSetRustDeskQualityMore: (on: boolean) => void;
  /** 最高画质 one tap: on = 「更高画质」 on and custom 2000%; off returns to 画质优先. */
  onSetRustDeskMaxQuality: (on: boolean) => void;
  /** RustDesk frame-rate choice: 0 follows the quality tier; quality-first stays 30 FPS. */
  onSetRustDeskFps: (fps: number) => void;
  /** PC independent window: default, or fit the window to the chosen remote resolution. */
  onSetRemoteWindowSizing: (mode: string) => void;
  onSetRustDeskCodec: (codec: number) => void;
  onToggleShowLocalCursor: (on: boolean) => void;
  onToggleBrowseMode: (on: boolean) => void;
  onToggleRelativeMouse: (on: boolean) => void;
  onToggleReverseWheel: (on: boolean) => void;
  onToggleWheelDirectionFollowsKeyboard: (on: boolean) => void;
  onToggleSwapMouseButtons: (on: boolean) => void;
  onSetTouchpadSpeed: (speed: number) => void;
  onSetTouchpadGestureScheme: (scheme: TouchpadGestureScheme) => void;
  /** 控制模式 (0 touchpad, 1 direct touch, 2 keyboard/mouse): the same setting as 设置 › RustDesk 控制模式. */
  onSetControlMode: (mode: number) => void;
  /** 键盘 apart from the pointer: 'automatic' | 'virtual' | 'physical'. */
  onSetKeyboardIntent: (intent: string) => void;
  /** 滚轮速度 (percent): the same setting as 设置 › 远程滚轮 for this protocol. */
  onSetWheelSpeed: (speed: number) => void;
  onToggleDiagnostics: (on: boolean) => void;
  onUnsupported: (actionId: string, reason: string) => void;
  /** 会话设置跟随主机 (M4): 恢复跟随全局 / 应用到所有主机 for these items of this host, and the summary sheet. */
  onHostScopeFollowGlobal: (keys: string[]) => void;
  onHostScopeApplyAll: (keys: string[]) => void;
  onHostScopeSummary: () => void;
}

@Component
export struct RemoteSessionTopBar {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  private localInputToken: number = 0;
  private publishInputOwner(): void {
    if (this.activeMenu.length > 0) {
      if (this.localInputToken === 0) { this.localInputToken = this.sessionInputOwner.acquire('topbar-menu'); }
      else { this.sessionInputOwner.invalidate(); }
    } else {
      this.sessionInputOwner.release(this.localInputToken); this.localInputToken = 0;
    }
  }
  @Prop protocol: string = 'rustdesk';
  @Prop explicitPhone: boolean = false;
  /** Pad and phone: the shared glass rail in place of the old icon rail; the menus are the same. */
  @Prop glassRail: boolean = false;
  /**
   * PC: the page's session bar stands in for this toolbar. Only the menus are drawn, at the right under that bar
   * (`sessionBarTop` vp down); the page opens one with `menuRequest` ('display#3': the name, then a serial so the
   * same menu can be asked for twice) and hears which is open through `onMenuChange`.
   */
  @Prop sessionBar: boolean = false;
  @Prop sessionBarTop: number = 46;
  @Prop @Watch('onMenuRequest') menuRequest: string = '';
  onMenuChange: (menu: string) => void = (_menu: string): void => {};
  @Prop phoneStatus: string = '';
  @Prop phoneCapabilities: number = 0;
  @Prop phoneAdaptiveOrientation: boolean = false;
  @Prop layout: RemoteTopBarLayout = {
    deviceClass: 'pc',
    iconSize: 44,
    itemGap: 8,
    topOffset: 0,
    maxVisibleButtons: 9,
    menuWidth: 360
  };
  @Prop @Watch('onEdgeRailChanged') edgeRail: boolean = false;
  @Prop privacyMode: boolean = false;
  /** The privacy implementations the peer lists (bit n-1 for code n) and the one that is on (0 none or default). */
  @Prop privacyImplMask: number = 0;
  @Prop privacyActiveImpl: number = 0;
  /** A Windows peer's virtual display driver (0 none, 1 rustdesk_idd, 2 amyuni_idd) and what is plugged in. */
  @Prop virtualDisplayImpl: number = 0;
  @Prop virtualDisplayMask: number = 0;
  @Prop amyuniVirtualDisplayCount: number = 0;
  @Prop audioEnabled: boolean = true;
  /** RustDesk 语音对讲 is offered (an official RustDesk peer) and its state (getRustDeskVoiceCallState). */
  @Prop voiceCallSupported: boolean = false;
  @Prop voiceCallState: number = 0;
  @Prop clipboardEnabled: boolean = true;
  @Prop filePasteEnabled: boolean = true;
  /** PC only: files the remote copies come on their own instead of waiting for a tap. */
  @Prop autoReceiveVisible: boolean = false;
  @Prop autoReceiveEnabled: boolean = false;
  @Prop viewScaleMode: string = 'fit';
  @Prop imageQuality: number = 1;
  /** 「更高画质」 is on (custom above 100% and above 30 FPS). */
  @Prop qualityMoreEnabled: boolean = false;
  /** RustDesk frame-rate choice (0 = tier default). */
  @Prop rustDeskFps: number = 0;
  /** Window sizing is offered (PC independent window); manual tells whether a resolution was chosen. */
  @Prop windowSizingAvailable: boolean = false;
  /** The session runs in its own window, which can be made fullscreen. */
  @Prop fullscreenAvailable: boolean = false;
  @Prop windowSizingMode: string = 'default';
  @Prop windowSizingManual: boolean = false;
  /** Physical pixels shown per remote pixel, percent; -1 when unknown. */
  @Prop localScalePercent: number = -1;
  @Prop codec: number = 0;
  @Prop showLocalCursor: boolean = true;
  @Prop browseMode: boolean = false;
  @Prop relativeMouseMode: boolean = false;
  @Prop reverseWheel: boolean = false;
  @Prop wheelDirectionFollowsKeyboard: boolean = true;
  @Prop swapMouseButtons: boolean = false;
  @Prop touchpadSpeed: number = 1.0;
  /** Touchpad single-finger scheme (设置 › 显示与交互 › 触控板单指手势). */
  @Prop touchpadGestureScheme: TouchpadGestureScheme = DEFAULT_TOUCHPAD_GESTURE_SCHEME;
  /** The saved RustDesk control mode; explicitPhone overrides it with direct touch. */
  @Prop controlMode: number = 0;
  @Prop keyboardIntent: string = 'automatic';
  @Prop wheelSpeed: number = 100;
  @Prop portraitDisplayEnabled: boolean = false;
  @Prop portraitDisplayActive: boolean = false;
  @Prop portraitSidebarHeightMode: RemotePortraitSidebarHeightMode = 'auto';
  @Prop @Watch('onRustDeskPhoneTargetChange') rustDeskPhoneTarget: boolean = false;
  @Prop rustDeskDesktopFlipMode: RustDeskDesktopFlipMode = 'reset';
  @Prop @Watch('onKeyboardSurfaceChange') keyboardOpen: boolean = false;
  @Prop screenAvoidance: boolean = true;
  @Prop @Watch('onKeyboardSurfaceChange') softKeyboardOpen: boolean = false;
  /** 'windows' | 'mac': which soft keyboard is open. */
  @Prop softKeyboardFamily: string = 'windows';
  @Prop @Watch('onKeyboardSurfaceChange') shortcutsOpen: boolean = false;
  @Prop diagnosticsEnabled: boolean = false;
  /** Pro 截屏给 AI 看 is on for this session; otherwise the menu keeps the disabled 截屏 placeholder. */
  @Prop screenshotAvailable: boolean = false;
  @Prop canvasResetAvailable: boolean = false;
  @Prop rustDeskDisplayCapabilities: RustDeskDisplayCapabilities = EMPTY_RUSTDESK_DISPLAY_CAPABILITIES;
  @Prop rustDeskDisplaySwitchState: RustDeskDisplaySwitchState = EMPTY_RUSTDESK_DISPLAY_SWITCH_STATE;
  @Prop pendingDisplayResolution: RustDeskDisplayResolution = EMPTY_RUSTDESK_DISPLAY_RESOLUTION;
  @Prop rustDeskFollowWindowAvailable: boolean = false;
  @Prop rustDeskFollowWindow: boolean = false;
  /** RustDesk host-follow settings (M4): the menus show section headers and dots only while this is true. */
  @Prop hostScopeActive: boolean = false;
  /** Item keys this host set on its own, and those of them that may be applied to all hosts. */
  @Prop hostScopeOverridden: string[] = [];
  /** Something is only listed in the summary: its entry shows although nothing is counted. */
  @Prop hostScopeSummaryExtra: boolean = false;
  @Prop hostScopeApplyAll: string[] = [];
  @Prop capabilities: RemoteSessionCapabilities = {
    connect: { enabled: false, reason: t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接') },
    clipboardSend: { enabled: false, reason: t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接') },
    clipboardReceive: { enabled: false, reason: t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接') },
    fileUpload: { enabled: false, reason: t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接') },
    fileDownload: { enabled: false, reason: t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接') },
    multiDisplay: { enabled: false, reason: t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接') }
  };
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** 会话工具栏: the phone/Pad rail's edge and the rail buttons. */
  @StorageProp(SESSION_RAIL_SIDE_KEY) railSideSetting: string = 'right';
  @StorageProp(SESSION_RAIL_DRAGGED_SIDE_KEY) railDraggedSide: string = '';
  @StorageProp(SESSION_TOOLBAR_BUTTONS_KEY) toolbarButtons: string = '';
  /** The AI orb keeps clear of the rail while it is open, and may use the edge while it is only the handle. */
  @State private collapsed: boolean = false;
  @State private pinned: boolean = false;
  @State @Watch('publishInputOwner') private activeMenu: string = '';
  @State @Watch('publishInputOwner') private activeSubMenu: string = '';
  @State private subMenuPinned: boolean = false;
  @State private menuItemRenderRevision: number = 0;
  @State private railSwipeX: number = 0;
  @State private viewportWidth: number = 360;
  @State private viewportHeight: number = 640;
  private autoCollapseTimer: number = -1;

  actions: RemoteSessionTopBarActions = {
    onPhoneAction: (_action: number): void => {},
    onPhoneOrientation: (_enabled: boolean): void => {},
    onDisconnect: (): void => {},
    onHideTopBar: (): void => {},
    onRefreshFrame: (): void => {},
    onToggleFullscreen: (): void => {},
    onOpenKeyboard: (): void => {},
    onToggleScreenAvoidance: (): void => {},
    onOpenModifiers: (): void => {},
    onOpenSoftKeyboard: (_family: string): void => {},
    onEditSoftKeyboard: (_family: string): void => {},
    onCloseKeyboardSurface: (): void => {},
    onQuickOpenKeyboard: (): void => {},
    onOpenFileTransfer: (): void => {},
    onCtrlAltDel: (): void => {},
    onLockRemote: (): void => {},
    onOpenRustDeskSsh: (): void => {},
    onOpenRustDeskTerminal: (): void => {},
    onTogglePrivacy: (_on: boolean, _impl: number): void => {},
    onToggleRustDeskVirtualDisplay: (_display: number, _on: boolean): void => {},
    onToggleAudio: (_on: boolean): void => {},
    onToggleVoiceCall: (_on: boolean): void => {},
    onToggleClipboard: (_on: boolean): void => {},
    onToggleFilePaste: (_on: boolean): void => {},
    onToggleAutoReceive: (_on: boolean): void => {},
    onSetViewScaleMode: (_mode: string): void => {},
    onResetCanvasTransform: (): void => {},
    onRotateRemoteDisplay: (): void => {},
    onTogglePortraitDisplay: (): void => {},
    onObserveVideoOrientation: (_orientation: number): void => {},
    onSetRustDeskDesktopFlipMode: (_mode: RustDeskDesktopFlipMode): void => {},
    onOpenRustDeskResolution: (): void => {},
    onSelectRustDeskDisplay: (_display: number): void => {},
    onSetRustDeskDisplayResolution: (_width: number, _height: number): void => {},
    onSetRustDeskFollowWindow: (_on: boolean): void => {},
    onSetRustDeskImageQuality: (_quality: number): void => {},
    onSetRustDeskQualityMore: (_on: boolean): void => {},
    onSetRustDeskMaxQuality: (_on: boolean): void => {},
    onSetRustDeskFps: (_fps: number): void => {},
    onSetRemoteWindowSizing: (_mode: string): void => {},
    onSetRustDeskCodec: (_codec: number): void => {},
    onToggleShowLocalCursor: (_on: boolean): void => {},
    onToggleBrowseMode: (_on: boolean): void => {},
    onToggleRelativeMouse: (_on: boolean): void => {},
    onToggleReverseWheel: (_on: boolean): void => {},
    onToggleWheelDirectionFollowsKeyboard: (_on: boolean): void => {},
    onToggleSwapMouseButtons: (_on: boolean): void => {},
    onSetTouchpadSpeed: (_speed: number): void => {},
    onSetTouchpadGestureScheme: (_scheme: TouchpadGestureScheme): void => {},
    onSetControlMode: (_mode: number): void => {},
    onSetKeyboardIntent: (_intent: string): void => {},
    onSetWheelSpeed: (_speed: number): void => {},
    onToggleDiagnostics: (_on: boolean): void => {},
    onUnsupported: (_actionId: string, _reason: string): void => {},
    onHostScopeFollowGlobal: (_keys: string[]): void => {},
    onHostScopeApplyAll: (_keys: string[]): void => {},
    onHostScopeSummary: (): void => {}
  };

  private runAction(actionId: string, action: () => void): void {
    this.noteUserActivity();
    const availability = remoteSessionActionAvailability(
      actionId, this.protocol, this.capabilities);
    if (!availability.enabled) {
      this.actions.onUnsupported(actionId, availability.reason);
      return;
    }
    if (actionId === 'fileTransfer') {
      this.closeMenus();
    }
    this.sessionInputOwner.runAction(action);
  }

  private toggleMenu(menu: string): void {
    this.resetSubMenu();
    this.activeMenu = this.activeMenu === menu ? '' : menu;
    this.onMenuChange(this.activeMenu);
    this.scheduleAutoCollapse();
  }

  onMenuRequest(): void {
    const at: number = this.menuRequest.indexOf('#');
    if (!this.sessionBar || at <= 0) { return; }
    this.toggleMenu(this.menuRequest.substring(0, at));
  }

  private desktopFlipState(): RustDeskDesktopFlipState {
    return rustDeskDesktopFlipState(this.rustDeskDesktopFlipMode);
  }

  private toggleDesktopFlipAxis(axis: RustDeskDesktopFlipAxis): void {
    this.actions.onSetRustDeskDesktopFlipMode(toggleRustDeskDesktopFlipAxis(
      this.rustDeskDesktopFlipMode, axis));
  }

  private closeMenus(): void {
    this.activeMenu = '';
    this.onMenuChange('');
    this.resetSubMenu();
    this.scheduleAutoCollapse();
  }

  private keyboardSurfaceOpen(): boolean {
    return remoteKeyboardSurfaceOpen(this.keyboardOpen || this.softKeyboardOpen, this.shortcutsOpen);
  }

  private activateKeyboardAffordance(): void {
    if (remoteKeyboardSidebarAction(this.keyboardOpen || this.softKeyboardOpen, this.shortcutsOpen) === 'close') {
      this.closeMenus();
      this.actions.onCloseKeyboardSurface();
      return;
    }
    if (remoteKeyboardButtonAction(this.layout.deviceClass, false, this.activeMenu === 'keyboard') === 'open') {
      this.closeMenus();
      this.actions.onQuickOpenKeyboard();
      return;
    }
    this.toggleMenu('keyboard');
  }

  private clearAutoCollapseTimer(): void {
    if (this.autoCollapseTimer >= 0) {
      clearTimeout(this.autoCollapseTimer);
      this.autoCollapseTimer = -1;
    }
  }

  private resetRailSwipe(): void {
    animateTo({ duration: 220, curve: curves.responsiveSpringMotion() }, (): void => {
      this.railSwipeX = 0;
    });
  }

  private updateRailSwipe(event: GestureEvent): void {
    if (Math.abs(event.offsetX) < Math.abs(event.offsetY)) { return; }
    this.railSwipeX = remoteSessionRailDragOffset(event.offsetX);
  }

  private finishRailSwipe(event: GestureEvent): void {
    const collapse: boolean = remoteSessionRailShouldCollapse(
      event.offsetX, event.velocityX, event.offsetY);
    this.resetRailSwipe();
    if (!collapse) { return; }
    this.closeMenus();
    animateTo({ duration: 180, curve: curves.responsiveSpringMotion() }, (): void => {
      this.collapsed = true;
    });
  }

  private scheduleAutoCollapse(): void {
    this.clearAutoCollapseTimer();
    // The glass rail has no pin: it stays out until it is put away, as on the other protocols.
    if (this.collapsed || (this.edgeRail && this.glassRail) || this.sessionBar) {
      return;
    }
    const delayMs: number = rustDeskTopBarAutoCollapseDelayMs(this.pinned,
      this.activeMenu.length > 0 || this.keyboardSurfaceOpen());
    if (delayMs <= 0) {
      return;
    }
    this.autoCollapseTimer = setTimeout((): void => {
      if (!this.pinned && this.activeMenu.length === 0 && !this.keyboardSurfaceOpen()) {
        this.collapsed = true;
      }
      this.clearAutoCollapseTimer();
    }, delayMs);
  }

  private noteUserActivity(): void {
    if (!this.collapsed) {
      this.scheduleAutoCollapse();
    }
  }


  private onKeyboardSurfaceChange(): void {
    this.scheduleAutoCollapse();
  }

  private onRustDeskPhoneTargetChange(): void {
    if (this.rustDeskPhoneTarget && this.activeMenu === 'desktopFlip') {
      this.closeMenus();
    }
  }

  private onEdgeRailChanged(): void {
    this.clearAutoCollapseTimer();
    this.activeMenu = '';
    this.resetSubMenu();
    this.collapsed = false;
    this.pinned = false;
    this.scheduleAutoCollapse();
  }

  aboutToAppear(): void {
    this.collapsed = false;
    this.activeMenu = '';
    this.resetSubMenu();
    this.scheduleAutoCollapse();
  }

  aboutToDisappear(): void {
    this.sessionInputOwner.release(this.localInputToken); this.localInputToken = 0;
    this.clearAutoCollapseTimer();
  }

  /**
   * The bar's width for exactly the buttons primaryActionButtons draws (the same list, portrait and AI included).
   * Capping it at maxVisibleButtons let the PC bar (nine tools plus the AI) draw past its own frame.
   */
  private toolbarWidth(): number {
    const actionCount: number = remoteSessionPrimaryActionIds(
      this.protocol, this.layout.deviceClass, this.rustDeskPhoneTarget, this.portraitDisplayEnabled).length +
      (this.protocol === 'rustdesk' && this.explicitPhone ? 1 : 0);
    const count: number = Math.max(1, actionCount);
    return count * this.layout.iconSize + (count + 1) * this.layout.itemGap;
  }

  private effectiveMenuWidth(): number {
    return this.edgeRail ? this.sidebarMenuWidth() : this.layout.menuWidth;
  }

  private menuLeft(width: number = this.effectiveMenuWidth()): number {
    if (this.edgeRail || this.sessionBar) {
      // On a left-edge rail the menus open to its right.
      return this.railOnLeft() ? this.edgeRailWidth() + this.layout.itemGap : 0;
    }
    const fullWidth: number = this.toolbarWidth();
    return Math.max(0, (fullWidth - width) / 2);
  }

  private menuTop(): number {
    return this.edgeRail || this.sessionBar ? 0 : this.layout.iconSize + 12;
  }

  private keyboardMenuHeight(): number {
    return this.menuHeaderHeight() + this.menuPadding() * 2 + this.menuItemHeight() * 5 + 24;
  }

  private keyboardButtonIndex(): number {
    const actions: RemoteSessionPrimaryActionId[] = remoteSessionPrimaryActionIds(
      this.protocol, this.layout.deviceClass, this.rustDeskPhoneTarget, false);
    const index: number = actions.indexOf('keyboard');
    return index >= 0 ? index : 0;
  }

  private keyboardMenuLeft(): number {
    if (this.edgeRail || this.sessionBar) {
      return this.railOnLeft() ? this.edgeRailWidth() + this.layout.itemGap : 0;
    }
    const width: number = this.effectiveMenuWidth();
    const anchorCenter: number = this.layout.itemGap +
      this.keyboardButtonIndex() * (this.layout.iconSize + this.layout.itemGap) +
      this.layout.iconSize / 2;
    const maxLeft: number = Math.max(0, this.toolbarWidth() - width);
    return Math.max(0, Math.min(anchorCenter - width / 2, maxLeft));
  }

  private keyboardMenuTop(): number {
    if (!this.edgeRail) {
      return this.menuTop();
    }
    const anchorTop: number = this.edgeRailOffsetY() + 6 +
      this.keyboardButtonIndex() * (this.layout.iconSize + this.layout.itemGap);
    return remoteSessionSidebarAnchoredMenuTop(this.viewportHeight, anchorTop,
      this.layout.iconSize, this.keyboardMenuHeight());
  }

  private edgeRailWidth(): number {
    return remoteSessionEdgeRailWidth(this.layout.iconSize);
  }

  private sidebarMenuWidth(): number {
    return remoteSessionSidebarMenuWidth(this.viewportWidth, this.layout.menuWidth,
      this.edgeRailWidth(), this.layout.itemGap);
  }

  private sidebarMenuMaxHeight(): number {
    return remoteSessionSidebarMenuMaxHeight(this.viewportHeight,
      this.sessionBar ? this.sessionBarTop + 12 : this.menuTop());
  }

  private edgeRailButtonCount(): number {
    return remoteSessionPrimaryActionIds(
      this.protocol, this.layout.deviceClass, this.rustDeskPhoneTarget, false).length +
      (this.protocol === 'rustdesk' && this.explicitPhone ? 1 : 0);
  }

  private edgeRailHeight(): number {
    const buttonCount: number = this.edgeRailButtonCount();
    return buttonCount * this.layout.iconSize +
      Math.max(0, buttonCount - 1) * this.layout.itemGap + 12 +
      this.layout.itemGap + 30;
  }

  private edgeRailCanvasHeight(): number {
    const available: number = remoteSessionSidebarCanvasHeight(this.viewportHeight);
    if (!this.portraitDisplayActive) { return available; }
    return remotePortraitSidebarHeightPx(
      normalizeRemotePortraitSidebarHeightMode(this.portraitSidebarHeightMode),
      available, this.edgeRailHeight());
  }

  private edgeRailVisibleHeight(): number {
    return remoteSessionSidebarVisibleRailHeight(this.viewportHeight, this.edgeRailHeight());
  }

  private edgeRailOffsetY(): number {
    return Math.max(0, (this.edgeRailCanvasHeight() - this.edgeRailVisibleHeight()) / 2);
  }

  private collapsedEdgeRailHeight(): number {
    return Math.max(1, Math.min(REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT,
      this.edgeRailCanvasHeight()));
  }

  private compactMenu(): boolean {
    return this.layout.deviceClass === 'phone' || this.viewportHeight < 440;
  }

  private menuItemHeight(): number {
    return this.compactMenu() ? 38 : 44;
  }

  private menuFontSize(): number {
    if (this.layout.deviceClass === 'pc') { return 15; }
    return this.compactMenu() ? 13 : 14;
  }

  private menuPadding(): number {
    return this.compactMenu() ? 8 : 12;
  }

  private menuHeaderHeight(): number {
    return this.compactMenu() ? 40 : 44;
  }

  private menuScrollMaxHeight(): number {
    return Math.max(1, this.sidebarMenuMaxHeight() - this.menuHeaderHeight());
  }

  private privacyChoices(): RustDeskPrivacyImplChoice[] {
    return rustDeskPrivacyImplChoices(this.privacyImplMask);
  }

  /** This implementation is the one on (an answer without an implementation counts for the first one). */
  private privacyChoiceOn(code: number): boolean {
    if (!this.privacyMode) { return false; }
    const choices: RustDeskPrivacyImplChoice[] = this.privacyChoices();
    const active: number = this.privacyActiveImpl > 0 ? this.privacyActiveImpl :
      (choices.length > 0 ? choices[0].code : 0);
    return active === code;
  }

  /** Everything the 显示 menu's rows show: a change rebuilds them (their ticks are passed by value). */
  private displayMenuSignature(): string {
    const caps: RustDeskDisplayCapabilities = this.rustDeskDisplayCapabilities;
    const flags: string = (this.privacyMode ? '1' : '0') + (this.audioEnabled ? '1' : '0') +
      (this.filePasteEnabled ? '1' : '0') + (this.autoReceiveVisible ? '1' : '0') +
      (this.autoReceiveEnabled ? '1' : '0') + (this.canvasResetAvailable ? '1' : '0') +
      this.privacyImplMask.toString() + '/' + this.privacyActiveImpl.toString();
    // Every other row that takes its tick or visibility by value (剪贴板同步, 语音通话, 匹配本机屏幕, 旋转).
    const byValue: string = (this.clipboardEnabled ? 'c' : '-') +
      (this.voiceCallSupported ? 'v' + this.voiceCallState.toString() : '-') +
      (this.rustDeskFollowWindow ? 'f' : '-') + (this.rustDeskFollowWindowAvailable ? 'a' : '-') +
      (this.rustDeskPhoneTarget ? 'p' : '-');
    return 'display|' + byValue + '|' + this.activeSubMenu + '|' + this.viewScaleMode + '|' + this.imageQuality.toString() +
      (this.qualityMoreEnabled ? 'm' : '') + '|' +
      this.rustDeskFps.toString() + '|' + this.windowSizingMode + (this.windowSizingAvailable ? '1' : '0') +
      (this.windowSizingManual ? '1' : '0') + '|' +
      this.codec.toString() + '|' + flags + '|' + this.localScalePercent.toString() + '|' +
      this.virtualDisplayImpl.toString() + '|' + this.virtualDisplayMask.toString() + '|' +
      this.amyuniVirtualDisplayCount.toString() + '|' + caps.currentDisplay.toString() + '|' +
      caps.pendingDisplay.toString() + '|' + caps.width.toString() + 'x' + caps.height.toString() + '|' +
      caps.displays.length.toString() + '|' + caps.resolutions.length.toString() + '|' +
      this.pendingDisplayResolution.width.toString() + 'x' + this.pendingDisplayResolution.height.toString() + '|' +
      this.hostScopeSignature();
  }

  /** Rebuilds a menu when its host-follow marks change (rows take their marks by value). */
  private hostScopeSignature(liveKey: string = ''): string {
    return (this.hostScopeActive ? 'hs:' : '') +
      this.hostScopeOverridden.filter((key: string): boolean => key !== liveKey).join(',') + (this.hostScopeSummaryExtra ? '+' : '');
  }

  /** Section headers, dots and the summary entry show in RustDesk sessions that keep host settings. */
  private hostScopeShown(): boolean {
    return this.hostScopeActive && this.protocol === 'rustdesk';
  }

  /** The item key a row marks, or '' outside RustDesk host-follow sessions. */
  private hostKey(key: string): string {
    return this.hostScopeShown() ? key : '';
  }

  private hostScopeDotVisible(key: string): boolean {
    return key !== '' && this.hostScopeOverridden.indexOf(key) >= 0;
  }

  private keyboardMouseMenuSignature(): string {
    const flags: string = (this.showLocalCursor ? '1' : '0') + (this.browseMode ? '1' : '0') +
      (this.relativeMouseMode ? '1' : '0') + (this.reverseWheel ? '1' : '0') +
      (this.wheelDirectionFollowsKeyboard ? '1' : '0') + (this.swapMouseButtons ? '1' : '0');
    // The control mode and the phone lock are part of it: a changed mode
    // rebuilds the menu, so its check mark never lags the live mode.
    return 'mouse|' + this.activeSubMenu + '|' + flags + '|' + this.keyboardIntent + '|' + this.touchpadSpeed.toString() + '|' +
      this.wheelSpeed.toString() + '|mode' +
      rustDeskSessionControlMode(this.controlMode, this.explicitPhone).toString() +
      (this.explicitPhone ? 'p' : '') + '|' +
      // Not the touchpad gesture, nor its host-follow mark: touchpadGestureSchemeMenuEntry reads both live, and a menu
      // rebuilt under the finger would replace its sliding segment instead of letting the pill travel.
      this.hostScopeSignature(HS_TOUCHPAD_GESTURE);
  }

  private qualityLabel(value: number): string {
    return rustDeskImageQualityLabel(value, this.qualityMoreEnabled);
  }

  /** The value actually sent (a custom percent above 100% falls back to 100% with 「更高画质」 off). */
  private effectiveQuality(): number {
    return rustDeskEffectiveImageQuality(this.imageQuality, this.qualityMoreEnabled);
  }

  private customFpsCapped(): boolean {
    return isRustDeskCustomQuality(this.effectiveQuality()) && !this.qualityMoreEnabled;
  }

  private viewScaleLabel(): string {
    if (this.viewScaleMode === 'fit') { return t('common.remotesessiontopbar.1516b7', undefined, '适应窗口', this.i18nRevision); }
    if (this.viewScaleMode === 'fill') { return t('common.remotesessiontopbar.8e6f58', undefined, '填满窗口', this.i18nRevision); }
    if (this.viewScaleMode === 'custom') { return t('common.colorpickersheet.c49333', undefined, '自定义', this.i18nRevision); }
    return this.viewScaleMode + '%';
  }

  private codecLabel(value: number): string {
    if (value === 1) { return 'VP8'; }
    if (value === 2) { return 'VP9'; }
    if (value === 3) { return 'AV1'; }
    if (value === 4) { return 'H.264'; }
    if (value === 5) { return 'H.265'; }
    return t('common.state.auto', undefined, '自动', this.i18nRevision);
  }

  private hasRustDeskDisplayData(): boolean {
    return this.rustDeskDisplayCapabilities.supported &&
      (this.rustDeskDisplayCapabilities.displays.length > 0 ||
        this.rustDeskDisplayCapabilities.resolutions.length > 0);
  }

  private rustDeskDisplaySwitchPending(): boolean {
    return this.rustDeskDisplaySwitchState.inputBlocked ||
      this.rustDeskDisplayCapabilities.inputBlocked ||
      this.rustDeskDisplayCapabilities.pendingDisplay >= 0;
  }

  private rustDeskDisplayTarget(): number {
    if (this.rustDeskDisplaySwitchState.inputBlocked &&
      this.rustDeskDisplaySwitchState.pendingDisplay >= 0) {
      return this.rustDeskDisplaySwitchState.pendingDisplay;
    }
    if (this.rustDeskDisplayCapabilities.pendingDisplay >= 0) {
      return this.rustDeskDisplayCapabilities.pendingDisplay;
    }
    return this.rustDeskDisplayCapabilities.currentDisplay;
  }

  private rustDeskDisplayInfo(displayId: number): RustDeskDisplayInfo | null {
    for (const display of this.rustDeskDisplayCapabilities.displays) {
      if (display.display === displayId) {
        return display;
      }
    }
    return null;
  }

  private rustDeskDisplayLabel(display: RustDeskDisplayInfo | null, displayId: number): string {
    if (display !== null && display.name.trim().length > 0) {
      return display.name;
    }
    return t('common.remotesessiontopbar.1ddb73', undefined, '显示器 ', this.i18nRevision) + (displayId + 1).toString();
  }

  private rustDeskDisplaySizeLabel(display: RustDeskDisplayInfo | null): string {
    if (display === null) {
      return '';
    }
    const width: number = display.width > 0 ? display.width : display.originalWidth;
    const height: number = display.height > 0 ? display.height : display.originalHeight;
    return width > 0 && height > 0 ? width.toString() + ' × ' + height.toString() : '';
  }

  private rustDeskDisplayResolutionLabel(resolution: RustDeskDisplayResolution): string {
    return resolution.width.toString() + ' × ' + resolution.height.toString();
  }

  private currentRustDeskDisplayLabel(): string {
    const displayId: number = this.rustDeskDisplayCapabilities.currentDisplay;
    return this.rustDeskDisplayLabel(this.rustDeskDisplayInfo(displayId), displayId);
  }

  private displaySwitchStatusLabel(): string {
    const target: number = this.rustDeskDisplayTarget();
    if (this.rustDeskDisplaySwitchPending()) {
      return t('common.remotesessiontopbar.17eeeb', undefined, '正在切换到 ', this.i18nRevision) + this.rustDeskDisplayLabel(this.rustDeskDisplayInfo(target), target);
    }
    return t('common.remotesessiontopbar.23ef9f', undefined, '当前：', this.i18nRevision) + this.currentRustDeskDisplayLabel();
  }

  private displayResolutionStatusLabel(): string {
    if (this.pendingDisplayResolution.width > 0 && this.pendingDisplayResolution.height > 0) {
      return t('common.remotesessiontopbar.69469b', undefined, '待应用：', this.i18nRevision) + this.rustDeskDisplayResolutionLabel(this.pendingDisplayResolution);
    }
    if (this.rustDeskDisplayCapabilities.width > 0 && this.rustDeskDisplayCapabilities.height > 0) {
      return this.rustDeskDisplayCapabilities.width.toString() + ' × ' +
        this.rustDeskDisplayCapabilities.height.toString();
    }
    return t('common.remotesessiontopbar.fe3d28', undefined, '分辨率读取中', this.i18nRevision);
  }

  private isRustDeskDisplaySelected(displayId: number): boolean {
    return displayId === this.rustDeskDisplayTarget();
  }

  private isRustDeskDisplayCurrent(displayId: number): boolean {
    return displayId === this.rustDeskDisplayCapabilities.currentDisplay;
  }

  private isRustDeskDisplayPending(displayId: number): boolean {
    return this.isRustDeskDisplaySelected(displayId) && this.rustDeskDisplaySwitchPending() &&
      !this.isRustDeskDisplayCurrent(displayId);
  }

  private isRustDeskDisplayResolutionSelected(resolution: RustDeskDisplayResolution): boolean {
    if (this.pendingDisplayResolution.width > 0 && this.pendingDisplayResolution.height > 0) {
      return resolution.width === this.pendingDisplayResolution.width &&
        resolution.height === this.pendingDisplayResolution.height;
    }
    return resolution.width === this.rustDeskDisplayCapabilities.width &&
      resolution.height === this.rustDeskDisplayCapabilities.height;
  }

  @Builder
  private iconButton(icon: Resource, bgColor: string, action: () => void, fontSize?: number,
    accessibilityLabel: string = t('common.remotesessiontopbar.286d39', undefined, 'RustDesk 会话工具栏操作'), longAction: () => void = action) {
    Button() {
      SymbolGlyph(icon)
        .fontSize(fontSize ?? 20)
        .fontColor([Color.White])
    }
      .width(this.layout.iconSize)
      .height(this.layout.iconSize)
      .backgroundColor(bgColor)
      .borderRadius(10)
      .padding(0)
      .focusable(false)
      .focusOnTouch(false)
      .accessibilityText(accessibilityLabel)
      .onClick((): void => {
        this.noteUserActivity();
        action();
      })
      .gesture(LongPressGesture({ duration: 500 }).onAction((): void => {
        this.noteUserActivity();
        longAction();
      }))
  }

  // Sub-menus open on click only: hovering must not expand them (PC pointer users found that disorienting).
  private openSubMenu(itemId: string): void {
    const next: RustDeskTopBarSubMenuState = reduceRustDeskTopBarSubMenuState(
      { active: this.activeSubMenu as RustDeskTopBarSubMenuId | '', pinned: this.subMenuPinned },
      itemId, 'click');
    this.activeSubMenu = next.active;
    this.subMenuPinned = next.pinned;
    this.noteUserActivity();
  }

  private onExpandableMenuHover(isHover: boolean): void {
    if (isHover) { return; }
    const next: RustDeskTopBarSubMenuState = reduceRustDeskTopBarSubMenuState(
      { active: this.activeSubMenu as RustDeskTopBarSubMenuId | '', pinned: this.subMenuPinned },
      '', 'menu-leave');
    this.activeSubMenu = next.active;
    this.subMenuPinned = next.pinned;
  }

  private resetSubMenu(): void {
    const next: RustDeskTopBarSubMenuState = reduceRustDeskTopBarSubMenuState(
      { active: this.activeSubMenu as RustDeskTopBarSubMenuId | '', pinned: this.subMenuPinned },
      '', 'reset');
    this.activeSubMenu = next.active;
    this.subMenuPinned = next.pinned;
  }

  @Builder
  private subMenuItem(label: string, status: string, actionId: string, itemId: string, hostKey: string = '') {
    Row() {
      Blank().width(30)
      Column() {
        Row() {
          Text(label)
            .fontSize(this.menuFontSize())
            .fontColor(remoteSessionActionAvailability(
              actionId, this.protocol, this.capabilities).enabled ? this.gt().ink : this.gt().ink3)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          if (hostKey !== '') { this.hostScopeItemDot(hostKey) }
        }
        if (status.length > 0) {
          Text(status).fontSize(11).fontColor(this.gt().ink2).margin({ top: 2 })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph(this.activeSubMenu === rustDeskTopBarSubMenuForItem(itemId) ?
        $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
        .fontSize(14).fontColor([this.gt().ink2])
    }
    .width('100%')
    .height(status.length > 0 ? this.menuItemHeight() + 8 : this.menuItemHeight())
    .padding({ left: 8, right: 8 })
    .borderRadius(6)
    .focusable(false)
    .focusOnTouch(false)
    .onClick((): void => {
      this.runAction(actionId, (): void => { this.openSubMenu(itemId); });
    })
  }

  /** The 6 vp dot of a row this host set on its own; its menu offers 应用到所有主机 / 恢复跟随全局. */
  @Builder
  private hostScopeItemDot(key: string) {
    HostScopeDot({
      visible: this.hostScopeDotVisible(key),
      canApplyAll: this.hostScopeApplyAll.indexOf(key) >= 0,
      dark: this.glassTheme === 'dark',
      accentColor: this.accentColor,
      menuOwnerId: 'RemoteSessionTopBar:hostScope:' + key,
      onApplyAll: (): void => { this.actions.onHostScopeApplyAll([key]); },
      onFollowGlobal: (): void => { this.actions.onHostScopeFollowGlobal([key]); }
    })
  }

  /** A section title with the 「本机单独 N 项」 capsule (HostScopeGroupHeader), in RustDesk host-follow sessions. */
  @Builder
  private hostScopeSection(section: RustDeskHostScopeSection) {
    if (this.hostScopeShown()) {
      HostScopeGroupHeader({
        title: rustDeskHostScopeSectionTitle(section, this.i18nRevision),
        count: rustDeskHostScopeSectionOverridden(section, this.hostScopeOverridden).length,
        canApplyAll: rustDeskHostScopeSectionOverridden(section, this.hostScopeOverridden)
          .some((key: string): boolean => this.hostScopeApplyAll.indexOf(key) >= 0),
        dark: this.glassTheme === 'dark',
        accentColor: this.accentColor,
        menuOwnerId: 'RemoteSessionTopBar:hostScope:' + section,
        onApplyAll: (): void => {
          this.actions.onHostScopeApplyAll(rustDeskHostScopeSectionOverridden(section, this.hostScopeOverridden)
            .filter((key: string): boolean => this.hostScopeApplyAll.indexOf(key) >= 0));
        },
        onFollowGlobal: (): void => {
          this.actions.onHostScopeFollowGlobal(rustDeskHostScopeSectionOverridden(section, this.hostScopeOverridden));
        },
        onOpenSummary: (): void => {
          this.closeMenus();
          this.actions.onHostScopeSummary();
        }
      })
        .padding({ left: 8, right: 4, top: 4 })
    }
  }

  /** 「这台主机的单独设置」 at the top of a menu, while the host has any. */
  @Builder
  private hostScopeSummaryEntry() {
    if (this.hostScopeShown() && (this.hostScopeOverridden.length > 0 || this.hostScopeSummaryExtra)) {
      // The row takes its count by value, so it is rebuilt when the count changes.
      ForEach([this.hostScopeOverridden.length], (count: number): void => {
        this.menuItem(t('common.host_scope.action.open_summary', undefined, '这台主机的单独设置', this.i18nRevision) +
          (count > 0 ? ' · ' + count.toString() : ''), 'displaySettings', (): void => {
          this.closeMenus();
          this.actions.onHostScopeSummary();
        })
      }, (count: number): string => 'scope-summary-' + count.toString())
    }
  }

  @Builder
  private menuItem(label: string, actionId: string, action: () => void, checked?: boolean, hostKey: string = '') {
    Row() {
      if (checked === undefined) {
        Blank().width(30)
      } else if (checked) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .width(30)
          .fontSize(16)
          .fontColor([this.accentColor])
      } else {
        Blank().width(30)
      }
      Row() {
        Text(label)
          .fontSize(this.menuFontSize())
          .fontColor(remoteSessionActionAvailability(
            actionId, this.protocol, this.capabilities).enabled ? this.gt().ink : this.gt().ink3)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
        if (hostKey !== '') { this.hostScopeItemDot(hostKey) }
      }.layoutWeight(1)
    }
    .width('100%')
    .height(this.menuItemHeight())
    .padding({ left: 8, right: 8 })
    .borderRadius(6)
    .focusable(false)
    .focusOnTouch(false)
    .id('remote-session-menu-item|' + actionId + '|' + label + '|' +
      (checked === undefined ? 'none' : (checked ? '1' : '0')) + '|' +
      this.menuItemRenderRevision.toString())
    .onClick((): void => {
      this.runAction(actionId, action);
      this.menuItemRenderRevision++;
    })
  }

  /** Tap opens or closes this soft keyboard; a long press opens its settings card. */
  @Builder
  private softKeyboardMenuItem(family: string, label: string) {
    Row() {
      if (this.softKeyboardOpen && this.softKeyboardFamily === family) {
        SymbolGlyph($r('sys.symbol.checkmark')).width(30).fontSize(16).fontColor([this.accentColor])
      } else {
        Blank().width(30)
      }
      Text(this.softKeyboardOpen && this.softKeyboardFamily === family ? t('common.remotesessiontopbar.c70d01', undefined, '关闭 ', this.i18nRevision) + label : label)
        .fontSize(this.menuFontSize())
        .fontColor(remoteSessionActionAvailability('toggleSoftKeyboard', this.protocol, this.capabilities).enabled ?
          this.gt().ink : this.gt().ink3)
        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      SymbolGlyph($r('sys.symbol.gearshape_fill')).fontSize(13).fontColor([this.gt().ink3])
    }
    .width('100%')
    .height(this.menuItemHeight())
    .padding({ left: 8, right: 8 })
    .borderRadius(6)
    .focusable(false)
    .focusOnTouch(false)
    .id('remote-session-menu-item|softKeyboard|' + family + '|' +
      (this.softKeyboardOpen && this.softKeyboardFamily === family ? '1' : '0') + '|' +
      this.menuItemRenderRevision.toString())
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 500 }).onAction((): void => {
        this.closeMenus();
        this.runAction('toggleSoftKeyboard', (): void => { this.actions.onEditSoftKeyboard(family); });
      }),
      TapGesture({ count: 1 }).onAction((): void => {
        this.closeMenus();
        this.runAction('toggleSoftKeyboard', (): void => { this.actions.onOpenSoftKeyboard(family); });
        this.menuItemRenderRevision++;
      })))
    .accessibilityText(label + t('common.remotesessiontopbar.baaa52', undefined, '，点按打开，长按设置', this.i18nRevision))
  }

  @Builder
  private menuHeader(title: string, icon: Resource) {
    Row() {
      SymbolGlyph(icon).fontSize(18).fontColor([this.accentColor])
      Text(title).fontSize(this.compactMenu() ? 14 : 16).fontWeight(FontWeight.Bold)
        .fontColor(this.gt().ink).margin({ left: 8 }).layoutWeight(1)
      Button() {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2])
      }
      .width(30).height(30).padding(0).borderRadius(15)
      .backgroundColor(this.gt().track)
      .focusable(false).focusOnTouch(false)
      .accessibilityText(t('common.action.close', undefined, '关闭', this.i18nRevision) + ' ' + title)
      .onClick((): void => { this.closeMenus(); })
    }
    .width('100%').height(this.menuHeaderHeight())
    .padding({ left: this.menuPadding(), right: this.menuPadding() })
    .border({ width: { bottom: 0.5 }, color: this.gt().hairline })
  }

  @Builder
  private phoneButton(label: string, action: number) {
    Button(label).width('100%').height(this.menuItemHeight())
      .fontSize(15).fontColor(this.gt().ink).backgroundColor(Color.Transparent)
      .enabled((this.phoneCapabilities & 3) === 3 && !this.browseMode &&
        (action !== 0 || (this.phoneCapabilities & 4) !== 0))
      .onClick((): void => { this.noteUserActivity(); this.actions.onPhoneAction(action); })
  }

  @Builder
  private phoneMenu() {
    Column() {
      this.menuHeader(t('common.remotesessiontopbar.fb6075', undefined, '手机操作', this.i18nRevision), $r('sys.symbol.gearshape_fill'))
      SessionRailScroll({ maxHeight: this.menuScrollMaxHeight() }) {
        Column() {
          Text(this.phoneStatus).fontSize(12).fontColor(this.gt().ink2).width('100%').padding(8)
          this.phoneButton(t('common.action.back', undefined, '返回', this.i18nRevision), 0)
          this.phoneButton(t('common.remotesessiontopbar.25c408', undefined, '主页', this.i18nRevision), 1)
          this.phoneButton(t('common.remotesessiontopbar.08f74c', undefined, '最近应用', this.i18nRevision), 2)
          this.phoneButton(t('common.remotesessiontopbar.c6930d', undefined, '音量 +', this.i18nRevision), 4)
          this.phoneButton(t('common.remotesessiontopbar.8a0182', undefined, '音量 −', this.i18nRevision), 6)
          this.phoneButton(t('common.remotesessiontopbar.7296c0', undefined, '电源菜单', this.i18nRevision), 8)
          if (this.layout.deviceClass !== 'pc') {
            Button(this.phoneAdaptiveOrientation ? t('common.remotesessiontopbar.f7b440', undefined, '方向：跟随设备', this.i18nRevision) : t('common.remotesessiontopbar.73e175', undefined, '方向：横屏', this.i18nRevision))
              .width('100%').height(this.menuItemHeight()).fontSize(15)
              .onClick((): void => {
                this.actions.onPhoneOrientation(!this.phoneAdaptiveOrientation);
                this.noteUserActivity();
              })
          }
          Text(t('common.remotesessiontopbar.1d7c94', undefined, '缩放只改变本地画布。方向选择会保存到这台主机。', this.i18nRevision))
            .fontSize(12).fontColor(this.gt().ink2).width('100%').padding(8)
        }.width('100%').padding(this.menuPadding())
      }
    }.width(this.effectiveMenuWidth())
      .constraintSize({ maxHeight: this.sidebarMenuMaxHeight() })
      .backgroundEffect(this.gt().menuEffect)
      .linearGradient(this.gt().sheen)
      .border(this.gt().rim)
      .borderRadius(20).clip(true)
      .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
      .position({ x: this.menuLeft(), y: this.menuTop() })
      .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }

  @Builder
  private controlMenu() {
    Column() {
      this.menuHeader(t('common.remotesessiontopbar.83bb03', undefined, '会话控制', this.i18nRevision), $r('sys.symbol.gearshape_fill'))
      SessionRailScroll({ maxHeight: this.menuScrollMaxHeight() }) {
        Column() {
          this.menuItem(t('common.remotesessiontopbar.71e251', undefined, '发送剪贴板按键', this.i18nRevision), 'toggleClipboard', (): void => {
            this.actions.onToggleClipboard(!this.clipboardEnabled);
          }, this.clipboardEnabled, this.hostKey(RUSTDESK_HS_CLIPBOARD))
          this.menuItem(t('common.remotesessiontopbar.9de8f9', undefined, '传输文件', this.i18nRevision), 'fileTransfer', (): void => {
            this.runAction('fileTransfer', (): void => { this.actions.onOpenFileTransfer(); });
          })
          this.menuItem(t('common.remotesessiontopbar.8398e0', undefined, '插入 Ctrl + Alt + Del', this.i18nRevision), 'ctrlAltDel', (): void => { this.actions.onCtrlAltDel(); })
          this.menuItem(t('common.remotesessiontopbar.2faccc', undefined, '刷新画面', this.i18nRevision), 'refreshFrame', (): void => { this.actions.onRefreshFrame(); })
          if ((this.edgeRail && this.glassRail) || this.sessionBar) {
            // What the old rail and toolbar carried as buttons of their own.
            this.menuItem(t('common.remotesessiontopbar.289eb8', undefined, '性能监视', this.i18nRevision), 'diagnostics', (): void => {
              this.actions.onToggleDiagnostics(!this.diagnosticsEnabled);
            }, this.diagnosticsEnabled, this.hostKey(RUSTDESK_HS_DIAGNOSTICS))
            if (this.portraitDisplayEnabled) {
              this.menuItem(t('common.remotesessiontopbar.3837a3', undefined, '竖屏显示', this.i18nRevision), 'portrait', (): void => { this.actions.onTogglePortraitDisplay(); },
                this.portraitDisplayActive, this.hostKey(RUSTDESK_HS_PORTRAIT_MODE))
            }
          }
          if (this.sessionBar && this.layout.deviceClass === 'pc' && !this.rustDeskPhoneTarget) {
            this.menuItem(t('common.remotesessiontopbar.466d5c', undefined, '画面翻转…', this.i18nRevision), 'displaySettings', (): void => { this.toggleMenu('desktopFlip'); },
              undefined, this.hostKey(RUSTDESK_HS_DESKTOP_FLIP))
          }
          if (this.fullscreenAvailable) {
            this.menuItem(t('common.remotesessiontopbar.9d961b', undefined, '全屏 / 退出全屏（F11）', this.i18nRevision), 'toggleFullscreen', (): void => {
              this.actions.onToggleFullscreen();
            })
          }
          if (this.protocol === 'rustdesk') {
            this.menuItem(t('common.remotesessiontopbar.d8fea7', undefined, '锁定远程电脑', this.i18nRevision), 'lockRemote', (): void => { this.actions.onLockRemote(); })
            this.menuItem(t('common.remotesessiontopbar.9bed17', undefined, '截屏', this.i18nRevision), 'screenshot', (): void => {})
            this.menuItem(t('common.remotesessiontopbar.3dfd76', undefined, '文字聊天', this.i18nRevision), 'textChat', (): void => {})
            this.menuItem(t('common.remotesessiontopbar.f5a66a', undefined, '语音通话', this.i18nRevision), 'voiceCall', (): void => {})
            this.menuItem(t('common.remotesessiontopbar.fe3e8e', undefined, '录制', this.i18nRevision), 'recordSession', (): void => {})
            if (rustDeskSshSessionEntryOffered()) {
              this.menuItem(t('common.remotesessiontopbar.384a41', undefined, 'SSH 连接', this.i18nRevision), 'rustDeskSsh', (): void => {
                this.runAction('rustDeskSsh', (): void => { this.actions.onOpenRustDeskSsh(); });
              })
            }
            if (rustDeskTerminalSessionEntryOffered()) {
              this.menuItem(t('common.remotesessiontopbar.93a689', undefined, 'RustDesk 终端', this.i18nRevision), 'rustDeskTerminal', (): void => {
                this.runAction('rustDeskTerminal', (): void => { this.actions.onOpenRustDeskTerminal(); });
              })
            }
          }
        }
        .width('100%').padding(this.menuPadding())
      }
    }
    .width(this.effectiveMenuWidth())
    .constraintSize({ maxHeight: this.sidebarMenuMaxHeight() })
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .borderRadius(20).clip(true)
    .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
    .position({ x: this.menuLeft(), y: this.menuTop() })
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }

  @Builder
  private displayRootMenuContent() {
    this.hostScopeSummaryEntry()
    this.hostScopeSection('display')
    this.subMenuItem(t('common.remotesessiontopbar.12e2ed', undefined, '缩放', this.i18nRevision), this.viewScaleLabel(), 'displaySettings', 'viewScale',
      this.hostKey(RUSTDESK_HS_LOCAL_VIEW))
    if (this.activeSubMenu === 'viewScale') {
      this.viewScaleSubMenuContent()
    }
    this.menuItem(this.canvasResetAvailable ? t('common.remotesessiontopbar.63a868', undefined, '复位画面（已缩放）', this.i18nRevision) : t('common.remotesessiontopbar.4baa1a', undefined, '复位画面', this.i18nRevision),
      'displaySettings', (): void => { this.actions.onResetCanvasTransform(); })
    if (this.protocol === 'rustdesk') {
      if (this.rustDeskPhoneTarget) {
        this.menuItem(t('common.remotesessiontopbar.f4a43f', undefined, '旋转远端画面（顺时针 90°）', this.i18nRevision), 'rotateDisplay', (): void => {
          this.actions.onRotateRemoteDisplay();
        })
      }
      if (this.hasRustDeskDisplayData()) {
        if (this.rustDeskDisplayCapabilities.displays.length > 0) {
          this.subMenuItem(t('common.remotesessiontopbar.aa5c72', undefined, '远端显示器', this.i18nRevision), this.displaySwitchStatusLabel(),
            'displaySettings', 'remoteDisplay')
          if (this.activeSubMenu === 'remoteDisplay') {
            this.remoteDisplaySubMenuContent()
          }
        }
        if (this.rustDeskDisplayCapabilities.resolutions.length > 0) {
          this.subMenuItem(t('common.remotesessiontopbar.cde9b5', undefined, '分辨率', this.i18nRevision), this.displayResolutionStatusLabel(),
            'displaySettings', 'resolution', this.hostKey(RUSTDESK_HS_REMOTE_DISPLAY))
          if (this.activeSubMenu === 'resolution') {
            this.resolutionSubMenuContent()
          }
        }
        if (this.windowSizingAvailable) {
          this.subMenuItem(t('common.remotesessiontopbar.a59994', undefined, '窗口大小', this.i18nRevision), remoteWindowSizingLabel(this.windowSizingMode),
            'displaySettings', 'windowSizing')
          if (this.activeSubMenu === 'windowSizing') {
            this.windowSizingSubMenuContent()
          }
        }
        this.menuItem(t('common.remotesessiontopbar.8fb668', undefined, '打开完整显示器与分辨率面板', this.i18nRevision), 'resolutionSettings', (): void => {
          this.actions.onOpenRustDeskResolution();
        })
      } else {
        this.menuItem(t('common.remotesessiontopbar.edf2c8', undefined, '显示器与分辨率', this.i18nRevision), 'resolutionSettings', (): void => {
          this.actions.onOpenRustDeskResolution();
        }, undefined, this.hostKey(RUSTDESK_HS_REMOTE_DISPLAY))
      }
      this.hostScopeSection('quality')
      this.maxQualityRow()
      this.subMenuItem(t('common.remotesessiontopbar.878081', undefined, '画质', this.i18nRevision), this.qualityLabel(this.imageQuality),
        'displaySettings', 'imageQuality', this.hostKey(RUSTDESK_HS_IMAGE_QUALITY))
      if (this.activeSubMenu === 'imageQuality') {
        this.imageQualitySubMenuContent()
      }
      this.subMenuItem(t('common.remotesessiontopbar.7757a0', undefined, '帧率', this.i18nRevision), rustDeskFpsLockedByQuality(this.effectiveQuality()) ? t('common.remotesessiontopbar.132ab2', undefined, '固定 30', this.i18nRevision) :
        (this.customFpsCapped() && this.rustDeskFps > RUSTDESK_CUSTOM_STANDARD_FPS_CAP ? t('common.remotesessiontopbar.d52cd6', undefined, '最高 30', this.i18nRevision) :
          rustDeskFpsChoiceLabel(this.rustDeskFps)), 'displaySettings', 'frameRate', this.hostKey(RUSTDESK_HS_FPS))
      if (this.activeSubMenu === 'frameRate') {
        this.frameRateSubMenuContent()
      }
      this.subMenuItem(t('common.remotesessiontopbar.48bef4', undefined, '编解码', this.i18nRevision), this.codecLabel(this.codec),
        'displaySettings', 'codec', this.hostKey(RUSTDESK_HS_CODEC))
      if (this.activeSubMenu === 'codec') {
        this.codecSubMenuContent()
      }
      if (this.virtualDisplayImpl > 0) {
        this.subMenuItem(t('common.remotesessiontopbar.2ce629', undefined, '虚拟显示器', this.i18nRevision), this.virtualDisplayStatusLabel(), 'displaySettings', 'virtualDisplay')
        if (this.activeSubMenu === 'virtualDisplay') {
          this.virtualDisplaySubMenuContent()
        }
      } else {
        // Shown greyed with its reason: only Windows peers with RustDesk installed and a virtual display driver.
        this.menuItem(t('common.remotesessiontopbar.2ce629', undefined, '虚拟显示器', this.i18nRevision), 'virtualDisplay', (): void => {})
      }
      this.hostScopeSection('security')
      if (this.privacyChoices().length >= 2) {
        // As the official client: each implementation the peer offers (模式 1, 模式 2) is asked by its own key.
        ForEach(this.privacyChoices(), (choice: RustDeskPrivacyImplChoice): void => {
          this.menuItem(choice.label, 'togglePrivacyMode', (): void => {
            const on: boolean = !this.privacyChoiceOn(choice.code);
            this.actions.onTogglePrivacy(on, choice.code);
          }, this.privacyChoiceOn(choice.code))
        }, (choice: RustDeskPrivacyImplChoice): string => 'privacy-' + choice.code.toString() + '|' +
          (this.privacyChoiceOn(choice.code) ? '1' : '0'))
      } else {
        this.menuItem(t('common.remotesessiontopbar.54d260', undefined, '隐私模式', this.i18nRevision), 'togglePrivacyMode', (): void => {
          this.actions.onTogglePrivacy(!this.privacyMode, 0);
        }, this.privacyMode, this.hostKey(RUSTDESK_HS_PRIVACY))
      }
      this.hostScopeSection('audio_clipboard')
      this.menuItem(t('common.remotesessiontopbar.759c46', undefined, '远端音频', this.i18nRevision), 'toggleAudio', (): void => {
        this.actions.onToggleAudio(!this.audioEnabled);
      }, this.audioEnabled, this.hostKey(RUSTDESK_HS_AUDIO))
      if (this.voiceCallSupported) {
        this.menuItem(rustDeskVoiceMenuLabel(this.voiceCallState), 'toggleVoiceCall', (): void => {
          this.actions.onToggleVoiceCall(!rustDeskVoiceCallOn(this.voiceCallState));
        }, rustDeskVoiceCallOn(this.voiceCallState), this.hostKey(RUSTDESK_HS_MIC))
      }
      if (this.hostScopeShown()) {
        // 剪贴板同步 joins the group (it stays in 会话控制 as well).
        this.menuItem(t('rdp.rdpcontrolcenter.bdf3ca', undefined, '剪贴板同步', this.i18nRevision), 'toggleClipboard', (): void => {
          this.actions.onToggleClipboard(!this.clipboardEnabled);
        }, this.clipboardEnabled, this.hostKey(RUSTDESK_HS_CLIPBOARD))
      }
      this.menuItem(t('common.remotesessiontopbar.db36dc', undefined, '允许复制粘贴文件', this.i18nRevision), 'toggleFilePaste', (): void => {
        this.actions.onToggleFilePaste(!this.filePasteEnabled);
      }, this.filePasteEnabled, this.hostKey(RUSTDESK_HS_FILE_PASTE))
      if (this.autoReceiveVisible && this.filePasteEnabled) {
        this.menuItem(t('common.remotesessiontopbar.551401', undefined, '自动接收远端文件', this.i18nRevision), 'toggleFilePaste', (): void => {
          this.actions.onToggleAutoReceive(!this.autoReceiveEnabled);
        }, this.autoReceiveEnabled, this.hostKey(HS_AUTO_RECEIVE))
      }
    }
  }

  @Builder
  private viewScaleSubMenuContent() {
    this.menuItem(t('common.remotesessiontopbar.1516b7', undefined, '适应窗口', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('fit');
    }, this.viewScaleMode === 'fit')
    this.menuItem(t('common.remotesessiontopbar.357709', undefined, '填满窗口（可能裁边）', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('fill');
    }, this.viewScaleMode === 'fill')
    this.menuItem('100%', 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('100');
    }, this.viewScaleMode === '100')
    this.menuItem('125%', 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('125');
    }, this.viewScaleMode === '125')
    this.menuItem('150%', 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('150');
    }, this.viewScaleMode === '150')
    this.menuItem('175%', 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('175');
    }, this.viewScaleMode === '175')
    this.menuItem('200%', 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('200');
    }, this.viewScaleMode === '200')
    this.menuItem(t('common.remotesessiontopbar.4c5e28', undefined, '自定义缩放', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetViewScaleMode('custom');
    }, this.viewScaleMode === 'custom')
  }

  @Builder
  private remoteDisplaySubMenuContent() {
    ForEach(this.rustDeskDisplayCapabilities.displays,
      (display: RustDeskDisplayInfo): void => {
        Row() {
          if (this.isRustDeskDisplaySelected(display.display)) {
            SymbolGlyph($r('sys.symbol.checkmark')).width(30).fontSize(16)
              .fontColor([this.accentColor])
          } else {
            Blank().width(30)
          }
          Column() {
            Text(this.rustDeskDisplayLabel(display, display.display)).fontSize(this.menuFontSize())
              .fontColor(display.online ? this.gt().ink : this.gt().ink3).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.rustDeskDisplaySizeLabel(display)).fontSize(11).fontColor(this.gt().ink2)
              .margin({ top: 2 })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          if (this.isRustDeskDisplayPending(display.display)) {
            Text(t('common.remotesessiontopbar.72421a', undefined, '切换中', this.i18nRevision)).fontSize(11).fontColor(this.accentColor)
          }
        }
        .width('100%').height(this.menuItemHeight() + 8).padding({ left: 8, right: 8 })
        .borderRadius(6).opacity(display.online ? 1 : 0.55)
        .onClick((): void => {
          this.noteUserActivity();
          if (!display.online) {
            this.actions.onUnsupported('displaySettings', t('common.remotesessiontopbar.7e7ece', undefined, '该远端显示器当前离线', this.i18nRevision));
            return;
          }
          this.actions.onSelectRustDeskDisplay(display.display);
        })
      }, (display: RustDeskDisplayInfo): string => display.display.toString())
  }

  @Builder
  private resolutionSubMenuContent() {
    if (this.rustDeskFollowWindowAvailable) {
      this.menuItem(t('common.remotesessiontopbar.c21c97', undefined, '匹配本机屏幕', this.i18nRevision), 'displaySettings', (): void => {
        this.actions.onSetRustDeskFollowWindow(!this.rustDeskFollowWindow);
      }, this.rustDeskFollowWindow, this.hostKey(RUSTDESK_HS_FOLLOW_WINDOW))
    }
    ForEach(this.rustDeskDisplayCapabilities.resolutions,
      (resolution: RustDeskDisplayResolution): void => {
        this.menuItem(this.rustDeskDisplayResolutionLabel(resolution), 'displaySettings', (): void => {
          if (!this.rustDeskDisplaySwitchPending()) {
            this.actions.onSetRustDeskDisplayResolution(resolution.width, resolution.height);
          }
        }, this.isRustDeskDisplayResolutionSelected(resolution))
      }, (resolution: RustDeskDisplayResolution): string =>
        resolution.width.toString() + 'x' + resolution.height.toString())
  }

  @Builder
  private windowSizingSubMenuContent() {
    ForEach(REMOTE_WINDOW_SIZING_MODES, (mode: RemoteWindowSizingMode): void => {
      this.menuItem(remoteWindowSizingLabel(mode), 'displaySettings', (): void => {
        this.actions.onSetRemoteWindowSizing(mode);
      }, normalizeRemoteWindowSizingMode(this.windowSizingMode) === mode)
    }, (mode: RemoteWindowSizingMode): string => 'window-sizing-' + mode)
    this.menuNote(this.windowSizingManual ? remoteWindowSizingDescription(this.windowSizingMode) :
      t('common.remotesessiontopbar.5b4794', undefined, '先在「分辨率」中手动选择远端分辨率，窗口才会按它调整', this.i18nRevision))
  }

  @Builder
  private imageQualitySubMenuContent() {
    // Tiers are the peer's Low / Balanced / Best (0.5x / 0.67x / 1.5x its base bitrate); custom is a percent of
    // twice the base (official custom_image_quality). Text sharpness also depends on remote resolution, local
    // scaling and 4:2:0 chroma.
    this.menuItem(t('common.remotesessiontopbar.797553', undefined, '速度优先（约 0.5 倍码率）', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetRustDeskImageQuality(RUSTDESK_QUALITY_LOW);
    }, this.effectiveQuality() === RUSTDESK_QUALITY_LOW)
    this.menuItem(t('common.remotesessiontopbar.25ca1b', undefined, '平衡（约 0.67 倍码率）', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetRustDeskImageQuality(RUSTDESK_QUALITY_BALANCED);
    }, this.effectiveQuality() === RUSTDESK_QUALITY_BALANCED)
    this.menuItem(t('common.remotesessiontopbar.a370a4', undefined, '画质优先（约 1.5 倍 · 固定 30 帧）', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetRustDeskImageQuality(RUSTDESK_QUALITY_BEST);
    }, this.effectiveQuality() === RUSTDESK_QUALITY_BEST)
    this.customQualitySection()
    if (this.localScalePercent > 0 && this.localScalePercent < 100) {
      this.menuNote(t('common.remotesessiontopbar.2a093b', undefined, '窗口显示尺寸约为远端分辨率的 ', this.i18nRevision) + this.localScalePercent.toString() + '%')
    }
  }

  /** 自定义 percents (official custom image quality), then the 「更高画质」 switch that unlocks up to 2000%. */
  @Builder
  private customQualitySection() {
    Column({ space: 6 }) {
      Row() {
        Text(t('common.colorpickersheet.c49333', undefined, '自定义', this.i18nRevision)).fontSize(this.menuFontSize()).fontColor(this.gt().ink).layoutWeight(1)
        if (isRustDeskCustomQuality(this.effectiveQuality())) {
          Text(rustDeskCustomQualityPercent(this.effectiveQuality()).toString() + '%')
            .fontSize(12).fontColor(this.accentColor).fontWeight(FontWeight.Medium)
        }
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(RUSTDESK_CUSTOM_QUALITY_STANDARD_CHOICES, (percent: number): void => {
          this.customQualityChip(percent)
        }, (percent: number): string => 'q' + percent.toString() + '|' + this.effectiveQuality().toString())
        if (this.qualityMoreEnabled) {
          ForEach(RUSTDESK_CUSTOM_QUALITY_MORE_CHOICES, (percent: number): void => {
            this.customQualityChip(percent)
          }, (percent: number): string => 'q' + percent.toString() + '|' + this.effectiveQuality().toString())
        }
      }.width('100%')
      Row() {
        Column() {
          Row() {
            Text(t('common.remotesessiontopbar.72f3e5', undefined, '更高画质', this.i18nRevision)).fontSize(this.menuFontSize()).fontColor(this.gt().ink)
            if (this.hostScopeShown()) { this.hostScopeItemDot(RUSTDESK_HS_QUALITY_MORE) }
          }
          Text(t('common.remotesessiontopbar.6bc463', undefined, '自定义可到 2000%（约 40 倍码率），帧率可到 60', this.i18nRevision)).fontSize(11).fontColor(this.gt().ink2)
            .maxLines(2).margin({ top: 2 })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.qualityMoreEnabled })
          .contentModifier(liquidSwitch(this.accentColor))
          .selectedColor(this.accentColor)
          .onChange((on: boolean): void => {
            this.runAction('displaySettings', (): void => { this.actions.onSetRustDeskQualityMore(on); });
          })
          .accessibilityText(t('common.remotesessiontopbar.e4ecb0', undefined, '更高画质，', this.i18nRevision) + (this.qualityMoreEnabled ? t('common.state.on', undefined, '已开启', this.i18nRevision) : t('common.state.off', undefined, '已关闭', this.i18nRevision)))
      }.width('100%').padding({ top: 4 })
      Text(rustDeskImageQualityDetail(this.imageQuality, this.qualityMoreEnabled))
        .fontSize(11).fontColor(this.gt().ink2).width('100%')
    }
    .width('100%')
    .padding({ left: 38, right: 8, top: 6, bottom: 8 })
  }

  @Builder
  private customQualityChip(percent: number) {
    Text(percent.toString() + '%')
      .fontSize(12)
      .fontColor(rustDeskCustomQualityPercent(this.effectiveQuality()) === percent ? Color.White : this.gt().ink)
      .backgroundColor(rustDeskCustomQualityPercent(this.effectiveQuality()) === percent ?
        this.accentColor : this.gt().track)
      .borderRadius(8)
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .margin({ right: 6, bottom: 6 })
      .accessibilityText(t('common.remotesessiontopbar.de9e9e', undefined, '自定义画质 ', this.i18nRevision) + percent.toString() + '%' +
        (rustDeskCustomQualityPercent(this.effectiveQuality()) === percent ? t('common.remotesessiontopbar.b4f8be', undefined, '，已选择', this.i18nRevision) : ''))
      .onClick((): void => {
        this.runAction('displaySettings', (): void => {
          this.actions.onSetRustDeskImageQuality(rustDeskCustomQualityValue(percent));
        });
      })
  }

  /** 最高画质 one tap, right above 画质: the strongest the peer can encode (custom 2000%, about 40x). */
  @Builder
  private maxQualityRow() {
    Row() {
      SymbolGlyph($r('sys.symbol.bolt_fill')).width(30).fontSize(16)
        .fontColor([isRustDeskMaxImageQuality(this.imageQuality, this.qualityMoreEnabled) ?
          this.accentColor : this.gt().ink2])
      Column() {
        Text(t('common.remotesessiontopbar.3c3e73', undefined, '最高画质', this.i18nRevision)).fontSize(this.menuFontSize()).fontColor(this.gt().ink)
          .fontWeight(isRustDeskMaxImageQuality(this.imageQuality, this.qualityMoreEnabled) ?
            FontWeight.Medium : FontWeight.Normal)
        Text(t('common.remotesessiontopbar.805178', undefined, '一键拉满：约 40 倍码率，适合局域网或高带宽', this.i18nRevision)).fontSize(11).fontColor(this.gt().ink2)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch,
        isOn: isRustDeskMaxImageQuality(this.imageQuality, this.qualityMoreEnabled) })
        .contentModifier(liquidSwitch(this.accentColor))
        .selectedColor(this.accentColor)
        .onChange((on: boolean): void => {
          this.runAction('displaySettings', (): void => { this.actions.onSetRustDeskMaxQuality(on); });
        })
        .accessibilityText(t('common.remotesessiontopbar.1dd790', undefined, '最高画质，', this.i18nRevision) +
          (isRustDeskMaxImageQuality(this.imageQuality, this.qualityMoreEnabled) ? t('common.state.on', undefined, '已开启', this.i18nRevision) : t('common.state.off', undefined, '已关闭', this.i18nRevision)))
    }
    .width('100%')
    .height(this.menuItemHeight() + 10)
    .padding({ left: 8, right: 8 })
    .borderRadius(8)
    .backgroundColor(isRustDeskMaxImageQuality(this.imageQuality, this.qualityMoreEnabled) ?
      appUiTint(this.accentColor, '14') : Color.Transparent)
  }

  @Builder
  private frameRateSubMenuContent() {
    // Quality-first pairs Best with 30 FPS like official RustDesk clients:
    // the peer's bitrate does not grow with the frame rate.
    if (rustDeskFpsLockedByQuality(this.effectiveQuality())) {
      this.menuNote(t('common.remotesessiontopbar.51b4a7', undefined, '画质优先固定 30 帧；切到其他画质后可调整帧率', this.i18nRevision))
    } else {
      ForEach(RUSTDESK_FPS_CHOICES, (fps: number) => {
        this.menuItem(rustDeskFpsChoiceLabel(fps), 'displaySettings', (): void => {
          this.actions.onSetRustDeskFps(fps);
        }, normalizeRustDeskFps(this.rustDeskFps) === fps)
      }, (fps: number): string => 'fps-' + fps.toString())
      if (this.customFpsCapped()) {
        this.menuNote(t('common.remotesessiontopbar.6c057b', undefined, '自定义画质未开「更高画质」时最高 30 帧', this.i18nRevision))
      } else {
        this.menuNote(t('common.remotesessiontopbar.09efca', undefined, '帧率越高越流畅，但同样码率下每帧更模糊', this.i18nRevision))
      }
    }
  }

  @Builder
  private menuNote(text: string) {
    Text(text)
      .fontSize(11)
      .fontColor(this.gt().ink2)
      .width('100%')
      .padding({ left: 38, right: 8, top: 2, bottom: 4 })
  }

  /** How many virtual displays are plugged in on the peer. */
  private virtualDisplayCount(): number {
    if (this.virtualDisplayImpl === 2) { return Math.max(0, this.amyuniVirtualDisplayCount); }
    let count: number = 0;
    for (let index = 1; index <= 4; index++) {
      if ((this.virtualDisplayMask & (1 << index)) !== 0) { count++; }
    }
    return count;
  }

  private virtualDisplayStatusLabel(): string {
    const count: number = this.virtualDisplayCount();
    return count > 0 ? t('common.remotesessiontopbar.7d3408', undefined, '已插入 ', this.i18nRevision) + count.toString() + t('common.remotesessiontopbar.6ee50f', undefined, ' 个', this.i18nRevision) : t('common.remotesessiontopbar.95f4ee', undefined, '未插入', this.i18nRevision);
  }

  @Builder
  private virtualDisplaySubMenuContent() {
    if (this.virtualDisplayImpl === 1) {
      // RustDesk's own driver: four slots, each switched on and off by itself.
      ForEach([1, 2, 3, 4], (index: number): void => {
        this.menuItem(t('common.remotesessiontopbar.261470', undefined, '虚拟显示器 ', this.i18nRevision) + index.toString(), 'displaySettings', (): void => {
          this.actions.onToggleRustDeskVirtualDisplay(index, (this.virtualDisplayMask & (1 << index)) === 0);
        }, (this.virtualDisplayMask & (1 << index)) !== 0)
      }, (index: number): string => 'vd-' + index.toString() + '-' +
        ((this.virtualDisplayMask & (1 << index)) !== 0 ? 'on' : 'off'))
    } else {
      // Amyuni's driver: plug one more in, or one out (at most four).
      if (this.amyuniVirtualDisplayCount < 4) {
        this.menuItem(t('common.remotesessiontopbar.03e94f', undefined, '添加一个虚拟显示器', this.i18nRevision), 'displaySettings', (): void => {
          this.actions.onToggleRustDeskVirtualDisplay(0, true);
        })
      }
      if (this.amyuniVirtualDisplayCount > 0) {
        this.menuItem(t('common.remotesessiontopbar.8e80c9', undefined, '移除一个虚拟显示器', this.i18nRevision), 'displaySettings', (): void => {
          this.actions.onToggleRustDeskVirtualDisplay(0, false);
        })
      }
    }
    if (this.virtualDisplayCount() > 0) {
      this.menuItem(t('common.remotesessiontopbar.6c30df', undefined, '拔出全部虚拟显示器', this.i18nRevision), 'displaySettings', (): void => {
        this.actions.onToggleRustDeskVirtualDisplay(-1, false);
      })
    }
    this.menuNote(t('common.remotesessiontopbar.1894b5', undefined, '插入后在「远端显示器」里切换到它；最后一个连接断开后远端会自动拔出', this.i18nRevision))
  }

  @Builder
  private codecSubMenuContent() {
    this.menuItem(t('common.state.auto', undefined, '自动', this.i18nRevision), 'displaySettings', (): void => {
      this.actions.onSetRustDeskCodec(0);
    }, this.codec === 0)
    this.menuItem('VP8', 'displaySettings', (): void => {
      this.actions.onSetRustDeskCodec(1);
    }, this.codec === 1)
    this.menuItem('VP9', 'displaySettings', (): void => {
      this.actions.onSetRustDeskCodec(2);
    }, this.codec === 2)
    this.menuItem('AV1', 'displaySettings', (): void => {
      this.actions.onSetRustDeskCodec(3);
    }, this.codec === 3)
    this.menuItem('H.264', 'displaySettings', (): void => {
      this.actions.onSetRustDeskCodec(4);
    }, this.codec === 4)
    this.menuItem('H.265', 'displaySettings', (): void => {
      this.actions.onSetRustDeskCodec(5);
    }, this.codec === 5)
  }

  @Builder
  private displayMenu() {
    Column() {
      this.menuHeader(t('common.remotesessiontopbar.620ce1', undefined, '显示与画质', this.i18nRevision), $r('sys.symbol.display'))
      SessionRailScroll({ maxHeight: this.menuScrollMaxHeight() }) {
        Column() {
          // The rows take their ticks by value: rebuild them whenever a value they show changes.
          ForEach([this.displayMenuSignature()], (_signature: string): void => {
            this.displayRootMenuContent()
          }, (signature: string): string => signature)
        }.width('100%').padding(this.menuPadding())
      }
    }
    .width(this.effectiveMenuWidth())
    .constraintSize({ maxHeight: this.sidebarMenuMaxHeight() })
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .borderRadius(20).clip(true)
    .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
    .position({ x: this.menuLeft(), y: this.menuTop() })
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .onHover((isHover: boolean): void => { this.onExpandableMenuHover(isHover); })
  }

  @Builder
  private desktopFlipMenu() {
    Column() {
      this.menuHeader(t('common.remotesessiontopbar.c04290', undefined, '画面翻转', this.i18nRevision), $r('sys.symbol.rectangle_rotate'))
      Column() {
        this.menuItem(t('common.remotesessiontopbar.41b324', undefined, '画面上下翻转', this.i18nRevision), 'desktopFlip', (): void => {
          this.toggleDesktopFlipAxis('visual_y');
        }, this.desktopFlipState().visualFlipY)
        this.menuItem(t('common.remotesessiontopbar.83a66e', undefined, '画面左右翻转', this.i18nRevision), 'desktopFlip', (): void => {
          this.toggleDesktopFlipAxis('visual_x');
        }, this.desktopFlipState().visualFlipX)
        this.menuItem(t('common.remotesessiontopbar.059a3f', undefined, '控制层上下翻转', this.i18nRevision), 'desktopFlip', (): void => {
          this.toggleDesktopFlipAxis('control_y');
        }, this.desktopFlipState().controlFlipY)
        this.menuItem(t('common.remotesessiontopbar.0b9cd8', undefined, '控制层左右翻转', this.i18nRevision), 'desktopFlip', (): void => {
          this.toggleDesktopFlipAxis('control_x');
        }, this.desktopFlipState().controlFlipX)
        this.menuItem(t('common.remotesessiontopbar.52a5c3', undefined, '复位', this.i18nRevision), 'desktopFlip', (): void => {
          this.actions.onSetRustDeskDesktopFlipMode('reset');
        }, this.rustDeskDesktopFlipMode === 'reset')
        this.menuItem(t('common.remotesessiontopbar.4cbbdc', undefined, '日志标记：画面正常', this.i18nRevision), 'desktopFlip', (): void => {
          this.actions.onObserveVideoOrientation(1);
        })
        this.menuItem(t('common.remotesessiontopbar.81fc33', undefined, '日志标记：上下倒置', this.i18nRevision), 'desktopFlip', (): void => {
          this.actions.onObserveVideoOrientation(2);
        })
        this.menuItem(t('common.remotesessiontopbar.644c38', undefined, '日志标记：左右镜像', this.i18nRevision), 'desktopFlip', (): void => {
          this.actions.onObserveVideoOrientation(3);
        })
      }
      .width('100%').padding(this.menuPadding())
    }
    .width(260)
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .borderRadius(20).clip(true)
    .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
    .position({ x: this.menuLeft(260), y: this.menuTop() })
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }

  @Builder
  private keyboardMenu() {
    Column() {
      this.menuHeader(t('common.remotesessiontopbar.e2766f', undefined, '键盘', this.i18nRevision), $r('sys.symbol.keyboard'))
      Column() {
        this.menuItem(this.keyboardOpen ? t('common.remotesessiontopbar.c34855', undefined, '关闭软键盘', this.i18nRevision) : t('common.remotesessiontopbar.c35584', undefined, '打开软键盘', this.i18nRevision),
          'toggleKeyboard', (): void => {
            this.closeMenus();
            this.actions.onOpenKeyboard();
          }, this.keyboardOpen)
        this.softKeyboardMenuItem('windows', t('common.remotesessiontopbar.399cc2', undefined, 'Windows 键盘', this.i18nRevision))
        this.softKeyboardMenuItem('mac', t('common.remotesessiontopbar.f388a7', undefined, 'Mac 键盘', this.i18nRevision))
        this.menuItem(this.shortcutsOpen ? t('common.remotesessiontopbar.d69c7e', undefined, '关闭组合键与功能键', this.i18nRevision) : t('common.remotemodifierpanel.cdb784', undefined, '组合键与功能键', this.i18nRevision),
          'toggleModifiers', (): void => {
            this.closeMenus();
            this.actions.onOpenModifiers();
          }, this.shortcutsOpen)
        // A check mark, like the other toggles: the picture moves above the keyboard.
        this.menuItem(t('common.remotesessiontopbar.053ded', undefined, '屏幕避让：键盘弹出时上移画面', this.i18nRevision), 'toggleKeyboard', (): void => {
          this.closeMenus();
          this.actions.onToggleScreenAvoidance();
        }, this.screenAvoidance, this.hostKey(HS_SCREEN_AVOIDANCE))
        Text(t('common.remotesessiontopbar.b93937', undefined, '长按 Windows / Mac 键盘可修改配列、位置与画面跟随', this.i18nRevision))
          .fontSize(10).fontColor(this.gt().ink2).width('100%').height(24).padding({ left: 38, right: 8 })
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%').padding(this.menuPadding())
    }
    .width(this.effectiveMenuWidth())
    .constraintSize({ maxHeight: this.sidebarMenuMaxHeight() })
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .borderRadius(20).clip(true)
    .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
    .position({ x: this.keyboardMenuLeft(), y: this.keyboardMenuTop() })
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }

  @Builder
  private keyboardMouseRootMenuContent() {
    if (this.protocol === 'rustdesk') {
      this.hostScopeSummaryEntry()
      this.hostScopeSection('input')
      this.menuNote(t('common.remotesessiontopbar.6066ab', undefined, '控制模式', this.i18nRevision))
      if (this.explicitPhone) {
        this.menuItem(t('common.remotesessiontopbar.3f2ef3', undefined, '直接触控', this.i18nRevision), 'keyboardMouseSettings', (): void => {
          this.actions.onSetControlMode(1);
        }, true)
        this.menuNote(t('common.remotesessiontopbar.e678c3', undefined, '控制安卓设备时固定为直接触控', this.i18nRevision))
      } else {
        ForEach(rustDeskSessionControlModeChoices(), (choice: RustDeskSessionControlModeChoice): void => {
          this.menuItem(choice.label, 'keyboardMouseSettings', (): void => {
            this.actions.onSetControlMode(choice.mode);
          }, rustDeskSessionControlMode(this.controlMode, false) === choice.mode,
            rustDeskSessionControlMode(this.controlMode, false) === choice.mode ? this.hostKey(RUSTDESK_HS_CONTROL_MODE) : '')
        }, (choice: RustDeskSessionControlModeChoice): string =>
          'mode-' + choice.mode.toString() + '-' + this.controlMode.toString())
      }
      if (rustDeskTouchpadSpeedLeadsMenu(this.controlMode, this.explicitPhone)) {
        this.touchpadGestureSchemeMenuEntry()
        this.touchpadSpeedMenuEntry()
      }
      this.menuNote(t('common.remotesessiontopbar.e2766f', undefined, '键盘', this.i18nRevision))
      this.menuItem(t('common.remotesessiontopbar.edf7ec', undefined, '自动（检测到实体键盘即用）', this.i18nRevision), 'keyboardMouseSettings', (): void => {
        this.actions.onSetKeyboardIntent('automatic');
      }, this.keyboardIntent === 'automatic', this.keyboardIntent === 'automatic' ? this.hostKey(HS_KEYBOARD_INTENT) : '')
      this.menuItem(t('common.remotesessiontopbar.ac24fc', undefined, '软键盘', this.i18nRevision), 'keyboardMouseSettings', (): void => {
        this.actions.onSetKeyboardIntent('virtual');
      }, this.keyboardIntent === 'virtual', this.keyboardIntent === 'virtual' ? this.hostKey(HS_KEYBOARD_INTENT) : '')
      this.menuItem(t('common.remotesessiontopbar.469554', undefined, '实体键盘', this.i18nRevision), 'keyboardMouseSettings', (): void => {
        this.actions.onSetKeyboardIntent('physical');
      }, this.keyboardIntent === 'physical', this.keyboardIntent === 'physical' ? this.hostKey(HS_KEYBOARD_INTENT) : '')
      Divider().color(this.gt().hairline).margin({ top: 4, bottom: 4, left: 38 })
      this.menuItem(t('common.remotesessiontopbar.0af64d', undefined, '浏览模式', this.i18nRevision), 'browseMode', (): void => {
        this.actions.onToggleBrowseMode(!this.browseMode);
      }, this.browseMode, this.hostKey(RUSTDESK_HS_BROWSE_MODE))
      this.menuItem(t('common.remotesessiontopbar.6092ae', undefined, '显示我的光标', this.i18nRevision), 'keyboardMouseSettings', (): void => {
        this.actions.onToggleShowLocalCursor(!this.showLocalCursor);
      }, this.showLocalCursor, this.hostKey(RUSTDESK_HS_LOCAL_CURSOR))
      this.menuItem(t('common.remotesessiontopbar.7fc5a7', undefined, '相对鼠标模式', this.i18nRevision), 'relativeMouse', (): void => {
        this.actions.onToggleRelativeMouse(!this.relativeMouseMode);
      }, this.relativeMouseMode, this.hostKey(RUSTDESK_HS_RELATIVE_MOUSE))
      this.menuItem(t('common.remotesessiontopbar.de5c9f', undefined, '滚轮方向跟随键盘映射', this.i18nRevision), 'keyboardMouseSettings', (): void => {
        this.actions.onToggleWheelDirectionFollowsKeyboard(!this.wheelDirectionFollowsKeyboard);
      }, this.wheelDirectionFollowsKeyboard, this.hostKey(RUSTDESK_HS_WHEEL_FOLLOWS_KEYBOARD))
    }
    this.menuItem(t('common.remotesessiontopbar.0a94c1', undefined, '远程滚轮反向', this.i18nRevision), 'keyboardMouseSettings', (): void => {
      this.actions.onToggleReverseWheel(!this.reverseWheel);
    }, this.reverseWheel, this.hostKey(RUSTDESK_HS_REVERSE_WHEEL))
    this.subMenuItem(t('common.remotesessiontopbar.8c423b', undefined, '滚轮速度', this.i18nRevision), remoteWheelSpeedLabel(normalizeRemoteWheelSpeed(this.wheelSpeed, this.protocol)),
      'keyboardMouseSettings', 'wheelSpeed', this.hostKey(RUSTDESK_HS_WHEEL_SPEED))
    if (this.activeSubMenu === 'wheelSpeed') {
      this.wheelSpeedSubMenuContent()
    }
    if (this.protocol === 'rustdesk') {
      this.menuItem(t('common.remotesessiontopbar.2b1d63', undefined, '交换鼠标左右键', this.i18nRevision), 'keyboardMouseSettings', (): void => {
        this.actions.onToggleSwapMouseButtons(!this.swapMouseButtons);
      }, this.swapMouseButtons, this.hostKey(RUSTDESK_HS_SWAP_BUTTONS))
      if (!rustDeskTouchpadSpeedLeadsMenu(this.controlMode, this.explicitPhone)) {
        this.touchpadSpeedMenuEntry()
        if (!this.explicitPhone) {
          this.touchpadGestureSchemeMenuEntry()
        }
      }
    }
  }

  @Builder
  private touchpadGestureSchemeMenuEntry() {
    Column({ space: 6 }) {
      Row() {
        Text(t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision))
          .fontSize(11).fontColor(this.gt().ink2)
        if (this.hostScopeShown()) { this.hostScopeItemDot(HS_TOUCHPAD_GESTURE) }
      }.width('100%').alignItems(VerticalAlign.Center)
      SlidingSegment({
        glassTheme: this.gt().dark ? 'dark' : 'light',
        labels: [
          touchpadGestureSchemeLabel('hold-drag', this.i18nRevision),
          touchpadGestureSchemeLabel('one-finger', this.i18nRevision)
        ],
        selected: normalizeTouchpadGestureScheme(this.touchpadGestureScheme) === 'one-finger' ? 1 : 0,
        tone: SlidingSegmentTone.NEUTRAL,
        itemHeight: 32,
        trackColor: this.gt().track,
        pillColor: this.gt().chipOn,
        inkColor: this.gt().ink,
        ink2Color: this.gt().ink2,
        a11yPrefix: t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision),
        onSelect: (index: number): void => {
          this.actions.onSetTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
        },
        onReselect: (index: number): void => {
          this.actions.onSetTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
        }
      })
      Text(touchpadGestureSchemeSummary(normalizeTouchpadGestureScheme(this.touchpadGestureScheme), this.i18nRevision))
        .fontSize(10).fontColor(this.gt().ink2).lineHeight(14).width('100%')
    }.width('100%').padding({ left: 10, right: 10, top: 6, bottom: 8 })
  }

  @Builder
  private touchpadSpeedMenuEntry() {
    this.subMenuItem(t('common.remotesessiontopbar.bf3c8c', undefined, '触控板速度', this.i18nRevision), this.touchpadSpeed.toFixed(1) + 'x',
      'keyboardMouseSettings', 'touchpadSpeed', this.hostKey(RUSTDESK_HS_TOUCHPAD_SPEED))
    if (this.activeSubMenu === 'touchpadSpeed') {
      this.touchpadSpeedSubMenuContent()
    }
  }

  @Builder
  private wheelSpeedSubMenuContent() {
    Column() {
      RemoteWheelSpeedControl({
        speed: this.wheelSpeed,
        protocol: this.protocol,
        accent: this.accentColor,
        onCommit: (speed: number): void => { this.actions.onSetWheelSpeed(speed); }
      })
    }.width('100%').padding({ left: this.menuPadding(), right: this.menuPadding(), top: 6, bottom: 6 })
    ForEach(remoteWheelSessionSpeedChoices(this.protocol), (speed: number): void => {
      this.menuItem(remoteWheelSpeedLabel(speed), 'keyboardMouseSettings', (): void => {
        this.actions.onSetWheelSpeed(speed);
      }, normalizeRemoteWheelSpeed(this.wheelSpeed, this.protocol) === speed)
    }, (speed: number): string => 'wheel-' + speed.toString())
  }

  @Builder
  private touchpadSpeedSubMenuContent() {
    ForEach(rustDeskTouchpadSpeedOptions(), (speed: number): void => {
      this.menuItem((Math.abs(speed - 1.0) < 0.05 ? t('common.remotesessiontopbar.b6f276', undefined, '标准 ', this.i18nRevision) : '') +
        speed.toFixed(1) + 'x', 'keyboardMouseSettings', (): void => {
        this.actions.onSetTouchpadSpeed(speed);
      }, Math.abs(this.touchpadSpeed - speed) < 0.05)
    }, (speed: number): string => speed.toFixed(1))
  }

  @Builder
  private keyboardMouseMenu() {
    Column() {
      this.menuHeader(t('common.remotesessiontopbar.8de3ba', undefined, '指针与键盘', this.i18nRevision), $r('sys.symbol.mouse'))
      SessionRailScroll({ maxHeight: this.menuScrollMaxHeight() }) {
        Column() {
          ForEach([this.keyboardMouseMenuSignature()], (_signature: string): void => {
            this.keyboardMouseRootMenuContent()
          }, (signature: string): string => signature)
        }.width('100%').padding(this.menuPadding())
      }
    }
    .width(this.effectiveMenuWidth())
    .constraintSize({ maxHeight: this.sidebarMenuMaxHeight() })
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .borderRadius(20).clip(true)
    .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
    .position({ x: this.menuLeft(), y: this.menuTop() })
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .onHover((isHover: boolean): void => { this.onExpandableMenuHover(isHover); })
  }

  @Builder
  private chatMenu() {
    Column() {
      this.menuItem(t('common.remotesessiontopbar.3dfd76', undefined, '文字聊天', this.i18nRevision), 'textChat', (): void => {})
      this.menuItem(t('common.remotesessiontopbar.f5a66a', undefined, '语音通话', this.i18nRevision), 'voiceCall', (): void => {})
    }
    .width(180)
    .padding(12)
    .backgroundEffect(this.gt().menuEffect)
    .border(this.gt().rim)
    .borderRadius(14)
    .shadow(this.gt().menuShadow)
    .transition(sessionPanelTransition(this.sessionBar ? 0 : 24, this.sessionBar ? -14 : 0))
    .position({ x: this.menuLeft(180), y: this.menuTop() })
  }

  @Builder
  private primaryActionButton(actionId: RemoteSessionPrimaryActionId) {
    if (actionId === 'pin') {
      this.iconButton(this.pinned ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'),
        this.pinned ? '#3A3A3A' : this.accentColor, (): void => {
          this.pinned = !this.pinned;
          this.scheduleAutoCollapse();
        }, 18, this.pinned ? t('common.remotesessiontopbar.52ee3e', undefined, '取消固定会话工具栏', this.i18nRevision) : t('common.remotesessiontopbar.b0c292', undefined, '固定会话工具栏', this.i18nRevision))
    } else if (actionId === 'control') {
      this.iconButton($r('sys.symbol.gearshape_fill'), this.accentColor,
        (): void => { this.toggleMenu('control'); }, 18, t('common.remotesessiontopbar.7d43a2', undefined, '打开会话控制', this.i18nRevision))
    } else if (actionId === 'display') {
      this.iconButton($r('sys.symbol.display'),
        this.canvasResetAvailable ? '#2A9D8F' : this.accentColor,
        (): void => { this.toggleMenu('display'); }, 18,
        this.canvasResetAvailable ? t('common.remotesessiontopbar.7fd7c4', undefined, '打开显示与画质，画面可复位', this.i18nRevision) : t('common.remotesessiontopbar.f038d3', undefined, '打开显示与画质', this.i18nRevision))
    } else if (actionId === 'desktopFlip') {
      this.iconButton($r('sys.symbol.rectangle_rotate'),
        this.rustDeskDesktopFlipMode === 'reset' ? this.accentColor : '#2A9D8F',
        (): void => { this.toggleMenu('desktopFlip'); }, 18, t('common.remotesessiontopbar.54972f', undefined, '打开画面翻转选项', this.i18nRevision))
    } else if (actionId === 'portrait') {
      this.iconButton($r('sys.symbol.rectangle_rotate'),
        this.portraitDisplayActive ? '#2A9D8F' : this.accentColor,
        (): void => { this.actions.onTogglePortraitDisplay(); }, 18,
        this.portraitDisplayActive ? t('common.remotesessiontopbar.84e0de', undefined, '竖屏显示，已开启', this.i18nRevision) : t('common.remotesessiontopbar.43b869', undefined, '竖屏显示，已关闭', this.i18nRevision))
    } else if (actionId === 'keyboardMouse') {
      this.iconButton($r('sys.symbol.mouse'), this.accentColor,
        (): void => { this.toggleMenu('keyboardMouse'); }, 18, t('common.remotesessiontopbar.af1c9b', undefined, '打开鼠标与触控设置', this.i18nRevision))
    } else if (actionId === 'keyboard') {
      this.iconButton($r('sys.symbol.keyboard'),
        this.keyboardSurfaceOpen() ? '#2A9D8F' : this.accentColor,
        (): void => { this.activateKeyboardAffordance(); }, 18,
        this.keyboardSurfaceOpen() ? t('common.remotesessiontopbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) : (this.layout.deviceClass === 'pc' ? t('common.remotesessiontopbar.8d8b0d', undefined, '选择软键盘或组合键', this.i18nRevision) :
          t('common.remotesessiontopbar.42c7a6', undefined, '打开键盘，长按选择键盘或组合键', this.i18nRevision)),
        (): void => { this.toggleMenu('keyboard'); })
    } else if (actionId === 'fileTransfer') {
      this.iconButton($r('sys.symbol.doc'), this.accentColor, (): void => {
        this.runAction('fileTransfer', (): void => { this.actions.onOpenFileTransfer(); });
      }, 18, t('common.remotesessiontopbar.bb5984', undefined, '发送文件', this.i18nRevision))
    } else if (actionId === 'diagnostics') {
      this.iconButton($r('sys.symbol.performance'),
        this.diagnosticsEnabled ? '#2A9D8F' : this.accentColor, (): void => {
          this.runAction('diagnostics', (): void => {
            this.actions.onToggleDiagnostics(!this.diagnosticsEnabled);
          });
        }, 18, this.diagnosticsEnabled ? t('common.remotesessiontopbar.076838', undefined, '关闭性能面板', this.i18nRevision) : t('common.remotesessiontopbar.20e98f', undefined, '打开性能面板', this.i18nRevision))
    } else {
      this.iconButton($r('sys.symbol.xmark_circle_fill'), '#FF5353',
        (): void => { this.actions.onDisconnect(); }, 18, t('common.remotesessiontopbar.7414ce', undefined, '断开 RustDesk 会话', this.i18nRevision))
    }
  }

  private primaryActionRenderKey(actionId: RemoteSessionPrimaryActionId): string {
    // Several primary buttons derive their label/colour from parent @Prop
    // state. Include that visible state in the ForEach key so a retained
    // toolbar node cannot keep a stale action presentation.
    return actionId + '|' + (this.keyboardOpen ? '1' : '0') + (this.softKeyboardOpen ? '1' : '0') + '|' +
      (this.shortcutsOpen ? '1' : '0') + '|' + (this.diagnosticsEnabled ? '1' : '0') + '|' +
      (this.pinned ? '1' : '0') + '|' + (this.canvasResetAvailable ? '1' : '0') + '|' +
      this.rustDeskDesktopFlipMode + '|' + this.accentColor + '|' +
      (this.rustDeskPhoneTarget ? '1' : '0') + '|' + this.protocol + '|' +
      (this.capabilities.connect.enabled ? '1' : '0') + '|' +
      (this.capabilities.fileUpload.enabled ? '1' : '0') + '|' +
      (this.capabilities.clipboardSend.enabled ? '1' : '0') + '|' +
      (this.portraitDisplayEnabled ? '1' : '0') + '|' +
      (this.portraitDisplayActive ? '1' : '0');
  }

  @Builder
  private primaryActionButtons(vertical: boolean) {
    if (vertical) {
      Column({ space: this.layout.itemGap }) {
        ForEach(remoteSessionPrimaryActionIds(
          this.protocol, this.layout.deviceClass, this.rustDeskPhoneTarget,
          this.portraitDisplayEnabled),
          (actionId: RemoteSessionPrimaryActionId): void => {
            this.primaryActionButton(actionId)
          }, (actionId: RemoteSessionPrimaryActionId): string =>
            this.primaryActionRenderKey(actionId))
        if (this.protocol === 'rustdesk' && this.explicitPhone) {
          this.iconButton($r('sys.symbol.gearshape_fill'), this.accentColor,
            (): void => { this.toggleMenu('phone'); }, 18, t('common.remotesessiontopbar.6d5efc', undefined, '打开手机操作', this.i18nRevision))
        }
      }
    } else {
      Row({ space: this.layout.itemGap }) {
        ForEach(remoteSessionPrimaryActionIds(
          this.protocol, this.layout.deviceClass, this.rustDeskPhoneTarget,
          this.portraitDisplayEnabled),
          (actionId: RemoteSessionPrimaryActionId): void => {
            this.primaryActionButton(actionId)
          }, (actionId: RemoteSessionPrimaryActionId): string =>
            this.primaryActionRenderKey(actionId))
        if (this.protocol === 'rustdesk' && this.explicitPhone) {
          this.iconButton($r('sys.symbol.gearshape_fill'), this.accentColor,
            (): void => { this.toggleMenu('phone'); }, 18, t('common.remotesessiontopbar.6d5efc', undefined, '打开手机操作', this.i18nRevision))
        }
      }
    }
  }

  @Builder
  private toolbarBody() {
    Stack() {
      Row() {
        this.primaryActionButtons(false)
      }
      .height(this.layout.iconSize + 12)
      .padding({ left: this.layout.itemGap, right: this.layout.itemGap })
      .backgroundColor('rgba(255,255,255,0.94)')
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 10, bottomRight: 10 })
      .shadow({ radius: 10, color: 'rgba(0,0,0,0.24)', offsetY: 2 })
      .position({ x: 0, y: 0 })

      Row() {
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(16)
          .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
        Text(t('common.remotesessiontopbar.5d5815', undefined, '收起', this.i18nRevision))
          .fontSize(10)
          .fontColor(REMOTE_SESSION_COLLAPSED_RAIL_ICON)
          .margin({ left: 4 })
      }
      .height(28)
      .padding({ left: 10, right: 10 })
      .backgroundColor('rgba(255,255,255,0.92)')
      .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 7, bottomRight: 7 })
      .position({ x: Math.max(0, this.toolbarWidth() / 2 - 32), y: this.layout.iconSize + 8 })
      .onClick((): void => {
        this.collapsed = true;
        this.closeMenus();
      })

      if (this.protocol === 'rustdesk' && this.explicitPhone && this.activeMenu === 'phone') {
        this.phoneMenu()
      }
      if (this.activeMenu === 'control') {
        this.controlMenu()
      }
      if (this.activeMenu === 'display') {
        this.displayMenu()
      }
      if (this.activeMenu === 'desktopFlip' && this.layout.deviceClass === 'pc' &&
        !this.rustDeskPhoneTarget) {
        this.desktopFlipMenu()
      }
      if (this.activeMenu === 'keyboardMouse') {
        this.keyboardMouseMenu()
      }
      if (this.activeMenu === 'keyboard') {
        this.keyboardMenu()
      }
      if (this.activeMenu === 'chat') {
        this.chatMenu()
      }
    }
    .width(this.toolbarWidth())
    .height(520)
    .onHover((isHover: boolean): void => {
      if (isHover) {
        this.noteUserActivity();
      } else {
        this.scheduleAutoCollapse();
      }
    })
  }

  @Builder
  private edgeRailBody() {
    Stack() {
      Column() {
        SessionRailScroll({ maxHeight: this.edgeRailVisibleHeight() }) {
          Column() {
            this.primaryActionButtons(true)
            Blank().height(this.layout.itemGap)
            Row() {
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
              Text(t('common.remotesessiontopbar.5d5815', undefined, '收起', this.i18nRevision)).fontSize(10)
                .fontColor(REMOTE_SESSION_COLLAPSED_RAIL_ICON).margin({ left: 4 })
            }
            .height(30)
            .width(this.edgeRailWidth() - 12)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('rgba(255,255,255,0.92)')
            .borderRadius(7)
            .accessibilityText(t('common.remotesessiontopbar.226986', undefined, '收起会话贴边栏', this.i18nRevision))
            .onClick((): void => {
              this.collapsed = true;
              this.closeMenus();
            })
          }
          .width('100%').padding(6)
        }
      }
      .width(this.edgeRailWidth())
      .height(this.edgeRailVisibleHeight())
      .clip(true)
      .backgroundColor('rgba(255,255,255,0.94)')
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .borderRadius({ topLeft: 10, bottomLeft: 10, topRight: 0, bottomRight: 0 })
      .shadow({ radius: 10, color: 'rgba(0,0,0,0.24)', offsetX: -2 })
      .position({ x: this.effectiveMenuWidth() + this.layout.itemGap, y: this.edgeRailOffsetY() })
      .parallelGesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 5 })
        .onActionUpdate((event: GestureEvent): void => { this.updateRailSwipe(event); })
        .onActionEnd((event: GestureEvent): void => { this.finishRailSwipe(event); })
        .onActionCancel((): void => { this.resetRailSwipe(); }))
      .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)

      if (this.protocol === 'rustdesk' && this.explicitPhone && this.activeMenu === 'phone') {
        this.phoneMenu()
      }
      if (this.activeMenu === 'control') {
        this.controlMenu()
      }
      if (this.activeMenu === 'display') {
        this.displayMenu()
      }
      if (this.activeMenu === 'desktopFlip' && this.layout.deviceClass === 'pc' &&
        !this.rustDeskPhoneTarget) {
        this.desktopFlipMenu()
      }
      if (this.activeMenu === 'keyboardMouse') {
        this.keyboardMouseMenu()
      }
      if (this.activeMenu === 'keyboard') {
        this.keyboardMenu()
      }
      if (this.activeMenu === 'chat') {
        this.chatMenu()
      }
    }
    .width(this.effectiveMenuWidth() + this.edgeRailWidth() + this.layout.itemGap)
    .height(this.edgeRailCanvasHeight())
    .position({ x: '100%', y: '50%' })
    .markAnchor({ x: '100%', y: '50%' })
    .translate({ x: this.railSwipeX })
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  private edgeRailHandle() {
    Stack() {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_left'))
          .fontSize(15)
          .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
      }
      .width(REMOTE_SESSION_COLLAPSED_RAIL_WIDTH)
      .height(this.collapsedEdgeRailHeight())
      .justifyContent(FlexAlign.Center)
      .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .borderRadius({ topLeft: 10, bottomLeft: 10, topRight: 0, bottomRight: 0 })
      .shadow({ radius: 6, color: 'rgba(0,0,0,0.14)', offsetX: -1 })
      .position({
        x: REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH -
          REMOTE_SESSION_COLLAPSED_RAIL_WIDTH,
        y: 0
      })
    }
    .width(REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH)
    .height(this.collapsedEdgeRailHeight())
    .focusable(false).focusOnTouch(false)
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .accessibilityText(this.keyboardSurfaceOpen() ? t('common.remotesessiontopbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) : t('common.remotesessiontopbar.c9fee3', undefined, '展开会话贴边栏', this.i18nRevision))
    .position({ x: '100%', y: '50%' })
    .markAnchor({ x: '100%', y: '50%' })
    .onClick((): void => {
      if (this.keyboardSurfaceOpen()) {
        this.actions.onCloseKeyboardSurface();
        return;
      }
      this.collapsed = false;
      this.scheduleAutoCollapse();
    })
  }

  private runGlassRailItem(id: string): void {
    if (id === 'disconnect') {
      this.actions.onDisconnect();
    } else {
      this.toggleMenu(id);
    }
  }

  private glassRailItems(): Array<SessionRailItem> {
    const items: Array<SessionRailItem> = [
      { id: 'control', label: t('common.macinspector.836ffe', undefined, '会话', this.i18nRevision), symbol: $r('sys.symbol.slider_horizontal_2'), danger: false, dotColor: '' },
      { id: 'display', label: t('common.macinspector.71b677', undefined, '显示', this.i18nRevision), symbol: $r('sys.symbol.display'), danger: false, dotColor: '' },
      { id: 'keyboard', label: t('common.remotesessiontopbar.e2766f', undefined, '键盘', this.i18nRevision), symbol: $r('sys.symbol.keyboard'), danger: false,
        dotColor: this.keyboardSurfaceOpen() ? this.accentColor : '' },
      { id: 'keyboardMouse', label: t('common.remotesessiontopbar.d77b6f', undefined, '指针', this.i18nRevision), symbol: $r('sys.symbol.arrow_up_left'), danger: false, dotColor: '' }
    ];
    if (this.protocol === 'rustdesk' && this.explicitPhone) {
      items.push({ id: 'phone', label: t('common.remotesessiontopbar.9c01ad', undefined, '手机', this.i18nRevision), symbol: $r('sys.symbol.gearshape_fill'), danger: false, dotColor: '' });
    }
    items.push({ id: 'disconnect', label: t('common.action.disconnect', undefined, '断开', this.i18nRevision), symbol: $r('sys.symbol.xmark_circle_fill'), danger: true,
      dotColor: '' });
    return arrangeSessionToolbarItems<SessionRailItem>('rustdesk', 'rail', items, this.toolbarButtons);
  }

  /** The phone/Pad rail is on the left edge: the rail and its menus are mirrored. */
  private railOnLeft(): boolean {
    return this.edgeRail && this.glassRail &&
      sessionRailEdge(normalizeSessionRailSide(this.railSideSetting), this.railDraggedSide) === 'left';
  }

  private onRailDrag(offsetX: number): void {
    const edge: string = sessionRailEdge(normalizeSessionRailSide(this.railSideSetting), this.railDraggedSide);
    const next: string = sessionRailEdgeAfterDrag(normalizeSessionRailSide(this.railSideSetting), edge, offsetX);
    if (next !== edge) {
      SessionToolbarSettingsStore.getInstance().write(getContext(this) as common.Context, SESSION_RAIL_DRAGGED_SIDE_KEY,
        next);
    }
  }

  @Builder
  private glassEdgeRail() {
    Stack({ alignContent: this.railOnLeft() ? Alignment.Start : Alignment.End }) {
      SessionRail({
        items: this.glassRailItems(),
        collapsed: this.collapsed,
        side: this.railOnLeft() ? 'left' : 'right',
        holdOpen: this.activeMenu.length > 0 || this.keyboardSurfaceOpen(),
        onDrag: (offsetX: number, _offsetY: number): void => { this.onRailDrag(offsetX); },
        sessionWord: 'RustDesk',
        onItem: (id: string): void => { this.runGlassRailItem(id); },
        onExpand: (): void => {
          if (this.keyboardSurfaceOpen()) {
            this.actions.onCloseKeyboardSurface();
            return;
          }
          this.collapsed = false;
        },
        onCollapse: (): void => {
          this.collapsed = true;
          this.closeMenus();
        }
      })
      if (!this.collapsed) {
        if (this.protocol === 'rustdesk' && this.explicitPhone && this.activeMenu === 'phone') {
          this.phoneMenu()
        }
        if (this.activeMenu === 'control') {
          this.controlMenu()
        }
        if (this.activeMenu === 'display') {
          this.displayMenu()
        }
        if (this.activeMenu === 'keyboardMouse') {
          this.keyboardMouseMenu()
        }
        if (this.activeMenu === 'keyboard') {
          this.keyboardMenu()
        }
      }
    }
    .width(this.effectiveMenuWidth() + this.edgeRailWidth() + this.layout.itemGap)
    .height(this.edgeRailCanvasHeight())
    .position({ x: this.railOnLeft() ? 0 : '100%', y: '50%' })
    .markAnchor({ x: this.railOnLeft() ? 0 : '100%', y: '50%' })
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  private topBarHandle() {
    Stack() {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(15)
          .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
      }
      .width(REMOTE_SESSION_COLLAPSED_TOP_WIDTH)
      .height(REMOTE_SESSION_COLLAPSED_TOP_HEIGHT)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 10, bottomRight: 10 })
      .shadow({ radius: 6, color: 'rgba(0,0,0,0.14)', offsetY: 1 })
      .position({ x: 0, y: 0 })
    }
    .width(REMOTE_SESSION_COLLAPSED_TOP_WIDTH)
    .height(REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT)
    .focusable(false).focusOnTouch(false)
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .accessibilityText(this.keyboardSurfaceOpen() ? t('common.remotesessiontopbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) : t('common.remotesessiontopbar.a1fb4c', undefined, '展开会话顶栏', this.i18nRevision))
    .onClick((): void => {
      if (this.keyboardSurfaceOpen()) {
        this.actions.onCloseKeyboardSurface();
        return;
      }
      this.collapsed = false;
      this.scheduleAutoCollapse();
    })
  }

  /** The menus alone, hanging at the right under the page's session bar. */
  @Builder
  private sessionBarMenus() {
    Stack() {
      if (this.protocol === 'rustdesk' && this.explicitPhone && this.activeMenu === 'phone') {
        this.phoneMenu()
      }
      if (this.activeMenu === 'control') {
        this.controlMenu()
      }
      if (this.activeMenu === 'display') {
        this.displayMenu()
      }
      if (this.activeMenu === 'desktopFlip' && this.layout.deviceClass === 'pc' && !this.rustDeskPhoneTarget) {
        this.desktopFlipMenu()
      }
      if (this.activeMenu === 'keyboardMouse') {
        this.keyboardMouseMenu()
      }
      if (this.activeMenu === 'keyboard') {
        this.keyboardMenu()
      }
      if (this.activeMenu === 'chat') {
        this.chatMenu()
      }
    }
    .width(this.effectiveMenuWidth())
    .height(Math.max(1, this.viewportHeight - this.sessionBarTop - 12))
    .margin({ top: this.sessionBarTop, right: 12 })
    .hitTestBehavior(HitTestMode.Transparent)
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.sessionBar && !this.edgeRail) {
        this.sessionBarMenus()
      } else if (this.edgeRail && this.glassRail) {
        this.glassEdgeRail()
      } else if (this.edgeRail) {
        if (this.collapsed) {
          this.edgeRailHandle()
        } else {
          this.edgeRailBody()
        }
      } else {
        Stack({ alignContent: Alignment.Top }) {
          if (this.collapsed) {
            this.topBarHandle()
          } else {
            this.toolbarBody()
          }
        }
        .width('100%')
        .height(this.collapsed ? REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT : 540)
        .position({ x: 0, y: 0 })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .onAreaChange((_old: Area, next: Area): void => {
      const width: number = next.width as number;
      const height: number = next.height as number;
      if (Number.isFinite(width) && width > 0) { this.viewportWidth = width; }
      if (Number.isFinite(height) && height > 0) { this.viewportHeight = height; }
    })
  }
}
