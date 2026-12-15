import { RemoteSessionCapabilities, resolveSessionCapabilities } from './RemoteSessionCapabilityPolicy';
import { t } from './i18n/I18nService';

export type RemoteTopBarDeviceClass = 'pc' | 'pad' | 'phone';

/** Legacy PC-only preference retained for compatibility; new code uses protocol keys below. */
export const PC_SESSION_TOP_BAR_HIDDEN_KEY: string = 'pcSessionTopBarHidden';

export const REMOTE_SESSION_CONTROL_BAR_HIDDEN_RDP_KEY: string =
  'remoteSessionControlBarHiddenRdp';
export const REMOTE_SESSION_CONTROL_BAR_HIDDEN_RUSTDESK_KEY: string =
  'remoteSessionControlBarHiddenRustDesk';
export const REMOTE_SESSION_CONTROL_BAR_HIDDEN_VNC_KEY: string =
  'remoteSessionControlBarHiddenVnc';
export const REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY: string =
  'remoteSessionControlBarHiddenMoonlight';
export const REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY: string =
  'remoteSessionQuickExitDisabled';

export interface RemoteSessionControlBarVisibility {
  rdpHidden: boolean;
  rustDeskHidden: boolean;
  vncHidden: boolean;
  moonlightHidden: boolean;
}

export interface RemoteSessionControlBarPreferenceUpdate {
  values: RemoteSessionControlBarVisibility;
  touched: RemoteSessionControlBarVisibility;
}

export interface RemoteSessionControlBarPreferencePresence {
  rustDeskPresent: boolean;
  vncPresent: boolean;
}

export interface RemoteSessionBooleanPreferencePort {
  has: (key: string) => boolean;
  read: (key: string, fallback: boolean) => boolean;
  put: (key: string, value: boolean) => void;
  remove: (key: string) => void;
  flush: () => void;
}

interface RemoteSessionBooleanPreferenceSnapshot {
  key: string;
  present: boolean;
  value: boolean;
}

export interface RemoteSessionQuickExitRestoreState {
  quickExitDisabled: boolean;
  visibility: RemoteSessionControlBarVisibility;
}

/** Keep the already-published AppStorage value when disk Preferences cannot
 * be read. This makes a transient storage error fail safe for an open window. */
export function resolveRemoteSessionQuickExitRestore(
  visibility: RemoteSessionControlBarVisibility,
  preferenceReadable: boolean,
  storedQuickExitDisabled: boolean,
  currentQuickExitDisabled: boolean
): RemoteSessionQuickExitRestoreState {
  const quickExitDisabled: boolean = preferenceReadable ?
    storedQuickExitDisabled : currentQuickExitDisabled;
  return {
    quickExitDisabled,
    visibility: protectRemoteSessionControlBarVisibility(
      visibility, quickExitDisabled)
  };
}

/** Persist the protection bit and its four visibility invariants as one
 * compensating transaction. A partial put/flush failure restores both values
 * and original key presence before returning failure to the UI. */
export function commitRemoteSessionQuickExitPreference(
  port: RemoteSessionBooleanPreferencePort,
  quickExitDisabled: boolean
): boolean {
  const keys: string[] = [
    REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY,
    REMOTE_SESSION_CONTROL_BAR_HIDDEN_RDP_KEY,
    REMOTE_SESSION_CONTROL_BAR_HIDDEN_RUSTDESK_KEY,
    REMOTE_SESSION_CONTROL_BAR_HIDDEN_VNC_KEY,
    REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY
  ];
  const snapshot: RemoteSessionBooleanPreferenceSnapshot[] = [];
  try {
    for (let index: number = 0; index < keys.length; index++) {
      const key: string = keys[index];
      snapshot.push({
        key,
        present: port.has(key),
        value: port.read(key, false)
      });
    }
  } catch (_readError) {
    return false;
  }
  try {
    port.put(REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY, quickExitDisabled);
    if (quickExitDisabled) {
      for (let index: number = 1; index < keys.length; index++) {
        port.put(keys[index], false);
      }
    }
    port.flush();
    return true;
  } catch (_writeError) {
    try {
      for (let index: number = 0; index < snapshot.length; index++) {
        const item: RemoteSessionBooleanPreferenceSnapshot = snapshot[index];
        if (item.present) {
          port.put(item.key, item.value);
        } else {
          port.remove(item.key);
        }
      }
      port.flush();
    } catch (_rollbackError) { /* Caller retains the last confirmed UI state. */ }
    return false;
  }
}

/** When shortcut exit is disabled, every graphical session must retain its
 * app-owned disconnect affordance regardless of an older hide preference. */
export function protectRemoteSessionControlBarVisibility(
  visibility: RemoteSessionControlBarVisibility,
  quickExitDisabled: boolean
): RemoteSessionControlBarVisibility {
  if (!quickExitDisabled) {
    return {
      rdpHidden: visibility.rdpHidden,
      rustDeskHidden: visibility.rustDeskHidden,
      vncHidden: visibility.vncHidden,
      moonlightHidden: visibility.moonlightHidden
    };
  }
  return {
    rdpHidden: false,
    rustDeskHidden: false,
    vncHidden: false,
    moonlightHidden: false
  };
}

/** Preserve the existing PC keyboard safety guard while making the user
 * preference apply to Back gestures/keys on every device class. */
export function shouldConsumeRemoteSessionBack(
  quickExitDisabled: boolean,
  sessionActive: boolean,
  platformSafetyGuard: boolean = false
): boolean {
  return sessionActive && (quickExitDisabled || platformSafetyGuard);
}

export function remoteSessionShortcutExitAllowed(
  quickExitDisabled: boolean,
  sessionActive: boolean
): boolean {
  return !quickExitDisabled || !sessionActive;
}

/** Native Sheets receive Back/mask/swipe before the page receives Back.
 * Explicit button-driven and lifecycle-driven closes have already recorded a
 * transition reason and must remain allowed. */
export function remoteSessionInteractiveDismissAllowed(
  quickExitDisabled: boolean,
  sessionActive: boolean,
  explicitTransition: boolean
): boolean {
  return explicitTransition || !shouldConsumeRemoteSessionBack(
    quickExitDisabled, sessionActive);
}

export type RemoteTopBarMenuId = 'control' | 'display' | 'desktopFlip' |
  'keyboardMouse' | 'chat' | 'voice' | 'record';

export type RemoteSessionPrimaryActionId = 'pin' | 'control' | 'display' |
  'desktopFlip' | 'keyboardMouse' | 'keyboard' | 'fileTransfer' |
  'portrait' | 'diagnostics' | 'disconnect';

export type RustDeskTopBarSubMenuId = 'viewScale' | 'remoteDisplay' |
  'resolution' | 'windowSizing' | 'imageQuality' | 'frameRate' | 'codec' | 'touchpadSpeed' | 'wheelSpeed' |
  'virtualDisplay';

export interface RustDeskTopBarSubMenuState {
  active: RustDeskTopBarSubMenuId | '';
  pinned: boolean;
}

export type RustDeskTopBarSubMenuEvent = 'hover-enter' | 'menu-leave' | 'click' | 'reset';

export type RemoteKeyboardSidebarAction = 'choose' | 'close';

const RUSTDESK_PRIMARY_ACTION_IDS: RemoteSessionPrimaryActionId[] = [
  'pin', 'control', 'display', 'keyboardMouse', 'keyboard',
  'fileTransfer', 'diagnostics', 'disconnect'
];

const RUSTDESK_PC_PRIMARY_ACTION_IDS: RemoteSessionPrimaryActionId[] = [
  'pin', 'control', 'display', 'desktopFlip', 'keyboardMouse', 'keyboard',
  'fileTransfer', 'diagnostics', 'disconnect'
];

/** Every RustDesk toolbar row that represents a set of choices, rather than an action or toggle. */
export function rustDeskTopBarSubMenuForItem(itemId: string): RustDeskTopBarSubMenuId | '' {
  if (itemId === 'viewScale') { return 'viewScale'; }
  if (itemId === 'remoteDisplay') { return 'remoteDisplay'; }
  if (itemId === 'resolution') { return 'resolution'; }
  if (itemId === 'imageQuality') { return 'imageQuality'; }
  if (itemId === 'frameRate') { return 'frameRate'; }
  if (itemId === 'windowSizing') { return 'windowSizing'; }
  if (itemId === 'codec') { return 'codec'; }
  if (itemId === 'touchpadSpeed') { return 'touchpadSpeed'; }
  if (itemId === 'wheelSpeed') { return 'wheelSpeed'; }
  if (itemId === 'virtualDisplay') { return 'virtualDisplay'; }
  return '';
}

/** A mouse hover and an explicit click must expose the same secondary choice surface. */
export function shouldOpenRustDeskTopBarSubMenu(
  subMenu: RustDeskTopBarSubMenuId | '', hovered: boolean, clicked: boolean): boolean {
  return subMenu.length > 0 && (hovered || clicked);
}

export function reduceRustDeskTopBarSubMenuState(
  state: RustDeskTopBarSubMenuState,
  itemId: string,
  event: RustDeskTopBarSubMenuEvent
): RustDeskTopBarSubMenuState {
  if (event === 'reset' || (event === 'menu-leave' && !state.pinned)) {
    return { active: '', pinned: false };
  }
  if (event === 'menu-leave') {
    return state;
  }
  const subMenu: RustDeskTopBarSubMenuId | '' = rustDeskTopBarSubMenuForItem(itemId);
  if (subMenu.length === 0) {
    return state;
  }
  if (event === 'hover-enter') {
    return state.pinned ? state : { active: subMenu, pinned: false };
  }
  if (state.active === subMenu && state.pinned) {
    return { active: '', pinned: false };
  }
  return { active: subMenu, pinned: true };
}

/** One RustDesk session control mode as the 鼠标与触控 menu lists it. */
export interface RustDeskSessionControlModeChoice {
  mode: number;
  label: string;
}

/** 0 = touchpad, 1 = direct touch, 2 = keyboard/mouse: the order of 设置 and RDP's 控制与显示. */
export function rustDeskSessionControlModeChoices(): RustDeskSessionControlModeChoice[] {
  return [
    { mode: 0, label: t('common.remotesessiontopbarpolicy.d19ab1', undefined, '触控板') },
    { mode: 1, label: t('common.remotesessiontopbar.3f2ef3', undefined, '直接触控') },
    { mode: 2, label: t('common.remotesessiontopbarpolicy.dec974', undefined, '鼠标') }
  ];
}

/**
 * The mode the session actually uses. An Android peer under explicit phone
 * control only takes absolute touches, so it is always direct touch whatever
 * was saved; anything out of range falls back to the touchpad default.
 */
export function rustDeskSessionControlMode(savedMode: number, explicitPhone: boolean): number {
  if (explicitPhone) { return 1; }
  return savedMode === 1 || savedMode === 2 ? savedMode : 0;
}

export function rustDeskSessionControlModeLabel(mode: number): string {
  const choice: RustDeskSessionControlModeChoice | undefined = rustDeskSessionControlModeChoices()
    .find((item: RustDeskSessionControlModeChoice): boolean => item.mode === mode);
  return choice === undefined ? t('common.remotesessiontopbarpolicy.d19ab1', undefined, '触控板') : choice.label;
}

/**
 * 触控板速度 sits right under the mode choice while the finger is the
 * touchpad. It stays in the menu in the other modes too: it also scales a
 * physical touchpad's scrolling and the phone-axis pan there.
 */
export function rustDeskTouchpadSpeedLeadsMenu(savedMode: number, explicitPhone: boolean): boolean {
  return rustDeskSessionControlMode(savedMode, explicitPhone) === 0;
}

export function rustDeskTouchpadSpeedOptions(): number[] {
  return [0.4, 0.6, 0.8, 1.0, 1.2, 1.4, 1.6, 1.8, 2.0, 2.2];
}

export interface RemoteTopBarContext {
  protocol: string;
  isDesktopDevice: boolean;
  isPadDevice: boolean;
  breakpoint: string;
  rustdeskControlMode: number;
  physicalKeyboardMouseConnected: boolean;
}

export interface RemoteTopBarLayout {
  deviceClass: RemoteTopBarDeviceClass;
  iconSize: number;
  itemGap: number;
  topOffset: number;
  maxVisibleButtons: number;
  menuWidth: number;
}

export interface RemoteTopBarActionAvailability {
  enabled: boolean;
  reason: string;
}

/**
 * Shared collapsed edge-rail geometry and gesture thresholds.
 *
 * The visual handle stays deliberately narrow and translucent, while its
 * parent keeps a larger touch target.  This mirrors HarmonyOS edge affordances
 * without requesting the privileged SYSTEM_FLOAT_WINDOW capability.
 */
export const REMOTE_SESSION_COLLAPSED_RAIL_WIDTH: number = 22;
export const REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH: number = 40;
export const REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT: number = 72;
export const REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND: string =
  'rgba(248,250,252,0.52)';
export const REMOTE_SESSION_COLLAPSED_RAIL_ICON: string =
  'rgba(36,40,48,0.72)';
export const REMOTE_SESSION_COLLAPSED_RAIL_BORDER: string =
  'rgba(255,255,255,0.48)';
/** PC equivalent of the right-edge affordance, rotated onto the top edge. */
export const REMOTE_SESSION_COLLAPSED_TOP_WIDTH: number = 72;
export const REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT: number = 40;
export const REMOTE_SESSION_COLLAPSED_TOP_HEIGHT: number = 22;

export function remoteSessionControlBarHidden(protocol: string,
  visibility: RemoteSessionControlBarVisibility): boolean {
  if (protocol === 'rdp') { return visibility.rdpHidden; }
  if (protocol === 'rustdesk') { return visibility.rustDeskHidden; }
  if (protocol === 'vnc') { return visibility.vncHidden; }
  if (protocol === 'moonlight') { return visibility.moonlightHidden; }
  return false;
}

export function shouldDismissRemoteSessionControlSheet(
  controlBarHidden: boolean,
  sheetVisible: boolean,
  sheetMode: string
): boolean {
  return controlBarHidden && sheetVisible && sheetMode === 'control';
}

export function remoteSessionControlBarSelectionSummary(
  visibility: RemoteSessionControlBarVisibility,
  quickExitDisabled: boolean = false): string {
  if (quickExitDisabled) { return t('common.remotesessiontopbarpolicy.292a5e', undefined, '快捷退出已关闭 · 全部显示'); }
  const hiddenLabels: string[] = [];
  if (visibility.rdpHidden) { hiddenLabels.push('RDP'); }
  if (visibility.rustDeskHidden) { hiddenLabels.push('RustDesk'); }
  if (visibility.vncHidden) { hiddenLabels.push('VNC'); }
  if (visibility.moonlightHidden) { hiddenLabels.push('Moonlight'); }
  return hiddenLabels.length === 0 ? t('common.remotesessiontopbarpolicy.3c8da6', undefined, '全部显示') : t('common.remotesessiontopbarpolicy.821ee3', undefined, '已隐藏：') + hiddenLabels.join(t('common.punct.enum_sep', undefined, '、'));
}

/** Merge a settings-sheet draft without reverting protocols changed after it opened. */
export function applyRemoteSessionControlBarPreferenceUpdate(
  current: RemoteSessionControlBarVisibility,
  update: RemoteSessionControlBarPreferenceUpdate
): RemoteSessionControlBarVisibility {
  return {
    rdpHidden: update.touched.rdpHidden ? update.values.rdpHidden : current.rdpHidden,
    rustDeskHidden: update.touched.rustDeskHidden ?
      update.values.rustDeskHidden : current.rustDeskHidden,
    vncHidden: update.touched.vncHidden ? update.values.vncHidden : current.vncHidden,
    moonlightHidden: update.touched.moonlightHidden ?
      update.values.moonlightHidden : current.moonlightHidden
  };
}

export function resolveRemoteSessionControlBarVisibility(
  stored: RemoteSessionControlBarVisibility,
  presence: RemoteSessionControlBarPreferencePresence,
  legacyPcHidden: boolean): RemoteSessionControlBarVisibility {
  return {
    rdpHidden: stored.rdpHidden,
    rustDeskHidden: presence.rustDeskPresent ? stored.rustDeskHidden : legacyPcHidden,
    vncHidden: presence.vncPresent ? stored.vncHidden : legacyPcHidden,
    moonlightHidden: stored.moonlightHidden
  };
}

export function remoteSessionRailDragOffset(offsetX: number): number {
  if (!Number.isFinite(offsetX) || offsetX <= 0) {
    return 0;
  }
  // Keep enough of every edge rail visible while previewing the collapse
  // gesture.  The previous 72vp cap could translate a phone rail completely
  // outside its parent before the gesture ended.
  return Math.min(28, offsetX);
}

export function remoteSessionRailShouldCollapse(offsetX: number,
  velocityX: number, offsetY: number = 0): boolean {
  const safeOffset: number = Number.isFinite(offsetX) ? offsetX : 0;
  const safeVelocity: number = Number.isFinite(velocityX) ? velocityX : 0;
  const safeOffsetY: number = Number.isFinite(offsetY) ? offsetY : 0;
  if (Math.abs(safeOffsetY) > Math.abs(safeOffset)) {
    return false;
  }
  return safeOffset >= 24 || safeVelocity >= 720;
}

/**
 * The system IME and the unified shortcut panel are one user-facing keyboard
 * surface.  Protocol pages still keep separate ArkUI state for those owners,
 * so the toolbar must fold every legacy flag before deciding whether its
 * keyboard affordance opens the chooser or closes the active surface.
 */
export function remoteKeyboardSurfaceOpen(
  virtualKeyboardOpen: boolean,
  modifierPanelOpen: boolean,
  shortcutPanelOpen: boolean = false
): boolean {
  return virtualKeyboardOpen || modifierPanelOpen || shortcutPanelOpen;
}

export function remoteKeyboardSidebarAction(
  virtualKeyboardOpen: boolean,
  modifierPanelOpen: boolean,
  shortcutPanelOpen: boolean = false
): RemoteKeyboardSidebarAction {
  return remoteKeyboardSurfaceOpen(
    virtualKeyboardOpen, modifierPanelOpen, shortcutPanelOpen) ? 'close' : 'choose';
}

const RUSTDESK_DISABLED_REASONS: Record<string, string> = {
  'relativeMouse': '当前 RustDesk 连接不支持相对鼠标模式',
  'screenshot': '暂不支持截屏',
  'textChat': '暂不支持文字聊天',
  'voiceCall': '暂不支持语音通话',
  'recordSession': '暂不支持录制',
  'resolutionSettings': '远端显示器信息尚未同步完成',
  'virtualDisplay': '虚拟显示器只支持已安装 RustDesk 且带虚拟显示驱动的 Windows 被控端',
  'remoteCamera': '暂不支持查看摄像头',
  'terminal': '暂不支持 RustDesk 终端',
  'tcpTunnel': '暂不支持 TCP 隧道',
  'lockRemote': '暂不支持锁定远程电脑',
  'reverseAccess': '暂不支持反转访问方向',
  'blockRemoteInput': '暂不支持阻止远端用户输入',
  'restartRemote': '暂不支持重启远程电脑'
};

export function remoteTopBarDeviceClass(isDesktopDevice: boolean, _breakpoint: string,
  isPadDevice: boolean): RemoteTopBarDeviceClass {
  if (isDesktopDevice) {
    return 'pc';
  }
  if (isPadDevice) {
    return 'pad';
  }
  return 'phone';
}

export function shouldShowRustDeskTopBar(
  protocol: string,
  isDesktopDevice: boolean,
  breakpoint: string,
  rustdeskControlMode: number,
  physicalKeyboardMouseConnected: boolean,
  isPadDevice: boolean,
  pcSessionTopBarHidden: boolean = false
): boolean {
  return protocol === 'rustdesk';
}

/** RustDesk retains its protocol-owned persistent toolbar shell. */
export function shouldShowRemoteSessionTopBar(protocol: string): boolean {
  return protocol === 'rustdesk';
}

/** Keep the compatibility entrypoint aligned with the persistent mobile rail. */
export function shouldUseRustDeskEdgeRail(protocol: string, isDesktopDevice: boolean,
  breakpoint: string, rustdeskControlMode: number, isPadDevice: boolean): boolean {
  return protocol === 'rustdesk' && !isDesktopDevice;
}

/** Phone and Pad always use a right rail; PC always uses a top bar. */
/** The Phone/Pad session rail's width: its buttons plus 6 vp a side (the AI orb rests just inside it). */
export function remoteSessionEdgeRailWidth(iconSize: number): number {
  return iconSize + 12;
}

export function shouldUseRemoteSessionEdgeRail(protocol: string,
  isDesktopDevice: boolean): boolean {
  return shouldShowRemoteSessionTopBar(protocol) && !isDesktopDevice;
}

/** Keep the desktop workaround out of the shared Phone/Pad edge rail. */
export function remoteSessionPrimaryActionIds(protocol: string,
  deviceClass: RemoteTopBarDeviceClass = 'phone',
  rustDeskPhoneTarget: boolean = false, portraitEnabled: boolean = false): RemoteSessionPrimaryActionId[] {
  if (protocol !== 'rustdesk') { return []; }
  const actions: RemoteSessionPrimaryActionId[] = deviceClass === 'pc' && !rustDeskPhoneTarget ?
    RUSTDESK_PC_PRIMARY_ACTION_IDS.slice() : RUSTDESK_PRIMARY_ACTION_IDS.slice();
  if (portraitEnabled && !(deviceClass === 'pc' && !rustDeskPhoneTarget)) {
    actions.splice(Math.max(0, actions.length - 1), 0, 'portrait');
  }
  return actions;
}

export function remoteTopBarLayout(isDesktopDevice: boolean, breakpoint: string,
  isPadDevice: boolean): RemoteTopBarLayout {
  const deviceClass: RemoteTopBarDeviceClass = remoteTopBarDeviceClass(isDesktopDevice, breakpoint, isPadDevice);
  if (deviceClass === 'pc') {
    if (breakpoint !== 'xl') {
      return { deviceClass, iconSize: 36, itemGap: 3, topOffset: 0, maxVisibleButtons: 9, menuWidth: 320 };
    }
    return { deviceClass, iconSize: 44, itemGap: 8, topOffset: 0, maxVisibleButtons: 9, menuWidth: 360 };
  }
  if (deviceClass === 'pad') {
    return { deviceClass, iconSize: 44, itemGap: 8, topOffset: 8, maxVisibleButtons: 8, menuWidth: 340 };
  }
  return { deviceClass, iconSize: 40, itemGap: 6, topOffset: 6, maxVisibleButtons: 8, menuWidth: 300 };
}

export function remoteSessionActionAvailability(actionId: string, protocol: string,
  capabilities: RemoteSessionCapabilities): RemoteTopBarActionAvailability {
  if (protocol === 'rustdesk') {
    return rustDeskActionAvailability(actionId, capabilities);
  }
  if (protocol !== 'rdp') {
    return { enabled: false, reason: t('common.remotesessiontopbarpolicy.c924e8', undefined, '当前协议不支持该会话工具栏操作') };
  }
  if (actionId === 'fileTransfer') { return fileTransferAvailability(capabilities); }
  if (actionId === 'toggleClipboard') { return capabilities.clipboardSend; }
  if (actionId === 'disconnect' || actionId === 'refreshFrame' || actionId === 'toggleFullscreen' ||
      actionId === 'ctrlAltDel' || actionId === 'toggleKeyboard' || actionId === 'toggleSoftKeyboard' ||
      actionId === 'toggleModifiers' || actionId === 'displaySettings' ||
      actionId === 'keyboardMouseSettings') {
    return capabilities.connect;
  }
  return { enabled: false, reason: t('common.remotesessiontopbarpolicy.492a9d', undefined, 'RDP 当前未提供该操作') };
}

/** The file panel opens when either direction works (an RDP shared folder can receive while clipboard sending is off). */
export function fileTransferAvailability(capabilities: RemoteSessionCapabilities): RemoteTopBarActionAvailability {
  return capabilities.fileUpload.enabled ? capabilities.fileUpload :
    capabilities.fileDownload.enabled ? capabilities.fileDownload : capabilities.fileUpload;
}

function knownRustDeskCapabilities(): RemoteSessionCapabilities {
  return resolveSessionCapabilities({
    protocol: 'rustdesk', connected: true, rdpDriveMounted: false, rdpClipboardEnabled: true,
    rdpClipboardReady: false, sftpConnected: false,
    rustDeskVerifiedPeer: true, rustDeskInboundClipboard: true, rustDeskTransferConfirmed: true,
    vncClipboardEnabled: false, vncClipboardReady: false, vncViewOnly: true
  });
}

export function rustDeskActionAvailability(actionId: string,
  capabilities: RemoteSessionCapabilities = knownRustDeskCapabilities()): RemoteTopBarActionAvailability {
  if (actionId === 'fileTransfer') {
    return fileTransferAvailability(capabilities);
  }
  if (actionId === 'toggleFilePaste') {
    return capabilities.fileUpload;
  }
  if (actionId === 'toggleClipboard') {
    return capabilities.clipboardSend;
  }
  if (actionId === 'disconnect' || actionId === 'refreshFrame' || actionId === 'ctrlAltDel' ||
    actionId === 'toggleFullscreen' || actionId === 'toggleKeyboard' || actionId === 'toggleModifiers' ||
    actionId === 'toggleSoftKeyboard' ||
    actionId === 'displaySettings' ||
    actionId === 'rotateDisplay' ||
    actionId === 'desktopFlip' ||
    actionId === 'keyboardMouseSettings' || actionId === 'browseMode' ||
    actionId === 'togglePrivacyMode' || actionId === 'toggleAudio' || actionId === 'toggleVoiceCall' ||
    actionId === 'sessionScreenshot') {
    return capabilities.connect;
  }
  // SSH over RustDesk (Debug builds): needs a connected session, like the other session actions.
  if (actionId === 'rustDeskSsh') {
    return capabilities.connect;
  }
  // The native RustDesk terminal (Debug builds): the same rule.
  if (actionId === 'rustDeskTerminal') {
    return capabilities.connect;
  }
  if (actionId === 'diagnostics') {
    return capabilities.connect;
  }
  if (actionId === 'resolutionSettings') {
    return capabilities.multiDisplay;
  }
  const reason: string = RUSTDESK_DISABLED_REASONS[actionId] ?? t('common.remotesessiontopbarpolicy.ad30b5', undefined, '当前版本暂不支持这项 RustDesk 功能');
  return { enabled: false, reason };
}

export function rustDeskTopBarAutoCollapseDelayMs(pinned: boolean, menuOpen: boolean): number {
  if (pinned || menuOpen) {
    return 0;
  }
  return 5000;
}

export function protocolPreferenceOwner(key: string): string {
  if (key.startsWith('rustdesk')) {
    return 'rustdesk';
  }
  if (key.startsWith('rdp')) {
    return 'rdp';
  }
  return 'shared';
}
