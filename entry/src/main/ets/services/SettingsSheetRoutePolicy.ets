import { t } from './i18n/I18nService';
export const SETTINGS_SHEET_NONE: number = 0;
export const SETTINGS_SHEET_ACCOUNT: number = 1;
export const SETTINGS_SHEET_ACCENT_COLOR: number = 2;
export const SETTINGS_SHEET_WALLPAPER: number = 3;
export const SETTINGS_SHEET_HALO_COLOR: number = 4;
export const SETTINGS_SHEET_TERMINAL_FG_COLOR: number = 5;
export const SETTINGS_SHEET_TERMINAL_FONT_SIZE: number = 6;
export const SETTINGS_SHEET_POPUP: number = 7;
export const SETTINGS_SHEET_RDP_CREDENTIALS: number = 8;
export const SETTINGS_SHEET_RDP_CREDENTIAL_EDITOR: number = 9;
export const SETTINGS_SHEET_KEY_VAULT: number = 10;
export const SETTINGS_SHEET_FEEDBACK: number = 11;
export const SETTINGS_SHEET_VNC_CONNECTION: number = 12;
export const SETTINGS_SHEET_VNC_TIMEOUT: number = 13;
export const SETTINGS_SHEET_VNC_DISPLAY: number = 14;
export const SETTINGS_SHEET_VNC_SECURITY: number = 15;
export const SETTINGS_SHEET_VNC_TRUST: number = 16;
export const SETTINGS_SHEET_VNC_HOSTS: number = 18;
export const SETTINGS_SHEET_VNC_GATEWAY: number = 19;
export const SETTINGS_SHEET_VNC_INPUT: number = 20;
export const SETTINGS_SHEET_VNC_PERFORMANCE: number = 21;
export const SETTINGS_SHEET_VNC_CLIPBOARD: number = 22;
export const SETTINGS_SHEET_TERMINAL_LINE_SPACING: number = 23;
export const SETTINGS_SHEET_MOONLIGHT_VIDEO: number = 24;
export const SETTINGS_SHEET_MOONLIGHT_AUDIO: number = 25;
export const SETTINGS_SHEET_MOONLIGHT_INPUT: number = 26;
export const SETTINGS_SHEET_MOONLIGHT_NETWORK_SECURITY: number = 27;
export const SETTINGS_SHEET_MOONLIGHT_DIAGNOSTICS: number = 28;
export const SETTINGS_SHEET_MOONLIGHT_TRUST: number = 29;
export const SETTINGS_SHEET_MOONLIGHT_DATA: number = 30;
export const SETTINGS_SHEET_DIAGNOSTIC_LOG: number = 31;
export const SETTINGS_SHEET_VIRTUAL_KEYBOARD: number = 32;
export const SETTINGS_SHEET_VIRTUAL_KEYBOARD_BEHAVIOR: number = 33;
export const SETTINGS_SHEET_VIRTUAL_KEYBOARD_SHORTCUTS: number = 34;
export const SETTINGS_SHEET_VIRTUAL_KEYBOARD_FUNCTIONS: number = 35;
export const SETTINGS_SHEET_SECRET_VISIBILITY: number = 37;
export const SETTINGS_SHEET_REMOTE_WHEEL_DIRECTION: number = 38;
export const SETTINGS_SHEET_REMOTE_PINCH_ZOOM: number = 39;
export const SETTINGS_SHEET_SESSION_CONTROL_BAR: number = 40;
export const SETTINGS_SHEET_HARMONY_SHORTCUT_BLOCKING: number = 41;
export const SETTINGS_SHEET_REMOTE_PORTRAIT_DISPLAY: number = 50;
/** 设置 → 显示与交互 → 触控板鼠标样式: one choice per protocol. */
export const SETTINGS_SHEET_REMOTE_MOUSE_STYLE: number = 60;
/** 设置 › 个性化 › 语言: app UI language preference (device-local, hot-switches all windows). */
export const SETTINGS_SHEET_LANGUAGE: number = 66;
/** 设置 › 数据安全 › 连接鉴权弹窗: per-host pre-connection authentication popup opt-out (device-local). */
export const SETTINGS_SHEET_HOST_AUTH_POPUP: number = 69;

/** 设置 › 通用 › 精简设置: what to keep; 应用 changes the home page. */
export const SETTINGS_SHEET_LITE: number = 72;

export const SETTINGS_PANEL_DISMISS_TO_LEAF_OPEN_MS: number = 360;

export interface MoonlightSettingsRouteSpec {
  mode: number;
  section: string;
  title: string;
  height: number;
  owner: string;
}

export type VirtualKeyboardSettingsSection =
  'system' | 'behavior' | 'shortcuts' | 'functions' | 'harmonyShortcuts';

export interface VirtualKeyboardSettingsRouteSpec {
  mode: number;
  section: VirtualKeyboardSettingsSection;
  title: string;
  height: number;
}

export interface VirtualKeyboardSettingsContentLayout {
  maxContentWidth: number;
  headerHorizontalPadding: number;
  contentHorizontalPadding: number;
  headerTopPadding: number;
  headerBottomPadding: number;
  titleFontSize: number;
  heroPadding: number;
  heroIconSize: number;
  sectionTopMargin: number;
  cardPadding: number;
  cornerRadius: number;
  stackPrimaryActions: boolean;
}

export function moonlightSettingsRouteSpecs(): MoonlightSettingsRouteSpec[] {
  return [
    { mode: SETTINGS_SHEET_MOONLIGHT_VIDEO, section: 'video', title: t('settings.remotesoftkeyboardsettings.bfffd0', undefined, '画面'), height: 820, owner: 'moonlight' },
    { mode: SETTINGS_SHEET_MOONLIGHT_AUDIO, section: 'audio', title: t('settings.settingssheetroutepolicy.461189', undefined, '音频'), height: 620, owner: 'moonlight' },
    { mode: SETTINGS_SHEET_MOONLIGHT_INPUT, section: 'input', title: t('settings.settingssheetroutepolicy.c4584e', undefined, '控制与手柄'), height: 680, owner: 'moonlight' },
    { mode: SETTINGS_SHEET_MOONLIGHT_NETWORK_SECURITY, section: 'networkSecurity', title: t('settings.settingssheetroutepolicy.a9af28', undefined, '网络与安全'), height: 820, owner: 'moonlight' },
    { mode: SETTINGS_SHEET_MOONLIGHT_DIAGNOSTICS, section: 'diagnostics', title: t('settings.settingssheetroutepolicy.e0b478', undefined, '诊断'), height: 560, owner: 'moonlight' },
    { mode: SETTINGS_SHEET_MOONLIGHT_TRUST, section: 'trust', title: t('settings.settingssheetroutepolicy.8ca705', undefined, '配对与信任'), height: 520, owner: 'moonlight' },
    { mode: SETTINGS_SHEET_MOONLIGHT_DATA, section: 'data', title: t('settings.settingssheetroutepolicy.d97701', undefined, '数据管理'), height: 720, owner: 'moonlight' }
  ];
}

export function moonlightSettingsRouteSpec(mode: number): MoonlightSettingsRouteSpec | null {
  const specs: MoonlightSettingsRouteSpec[] = moonlightSettingsRouteSpecs();
  for (let i = 0; i < specs.length; i++) {
    if (specs[i].mode === mode) { return specs[i]; }
  }
  return null;
}

/** Moonlight leaves share one bindSheet owner and use their route density as height. */
export function moonlightSettingsLeafSheetHeight(mode: number): number {
  const spec: MoonlightSettingsRouteSpec | null = moonlightSettingsRouteSpec(mode);
  return spec === null || spec.owner !== 'moonlight' ? 0 : spec.height;
}

/**
 * Content-matched heights for VNC leaf settings hosted by the settings page.
 *
 * The shared VNC scaffold keeps its header/footer fixed and its body scrollable,
 * so compact leaves should not inherit the same near-full-screen height as the
 * display editor. A non-VNC mode returns 0 and keeps the caller's existing
 * FIT_CONTENT behavior.
 */
export function vncSettingsLeafSheetHeight(mode: number): number {
  if (mode === SETTINGS_SHEET_VNC_DISPLAY) { return 700; }
  if (mode === SETTINGS_SHEET_VNC_INPUT) { return 560; }
  if (mode === SETTINGS_SHEET_VNC_TIMEOUT || mode === SETTINGS_SHEET_VNC_PERFORMANCE) { return 470; }
  if (mode === SETTINGS_SHEET_VNC_CONNECTION) { return 420; }
  if (mode === SETTINGS_SHEET_VNC_SECURITY) { return 340; }
  if (mode === SETTINGS_SHEET_VNC_CLIPBOARD) { return 320; }
  if (mode === SETTINGS_SHEET_VNC_TRUST) { return 280; }
  if (mode === SETTINGS_SHEET_VNC_HOSTS || mode === SETTINGS_SHEET_VNC_GATEWAY) { return 260; }
  return 0;
}

export function diagnosticLogSettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_DIAGNOSTIC_LOG ? 740 : 0;
}

export function secretVisibilitySettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_SECRET_VISIBILITY ? 760 : 0;
}

export function hostAuthPopupSettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_HOST_AUTH_POPUP ? 760 : 0;
}

// These four save each change at once, so they no longer reserve room for a 取消/保存 row.
export function remoteWheelDirectionSettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_REMOTE_WHEEL_DIRECTION ? 620 : 0;
}

export function remotePinchZoomSettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_REMOTE_PINCH_ZOOM ? 640 : 0;
}

export function remotePortraitDisplaySettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_REMOTE_PORTRAIT_DISPLAY ? 680 : 0;
}

export function remoteMouseStyleSettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_REMOTE_MOUSE_STYLE ? 560 : 0;
}


export function sessionControlBarSettingsLeafSheetHeight(mode: number): number {
  return mode === SETTINGS_SHEET_SESSION_CONTROL_BAR ? 560 : 0;
}


/**
 * Fit a leaf sheet's preferred height into the live window: split screen, a small PC window or a landscape
 * phone would otherwise push the sheet's header or bottom off screen. The sheets scroll their own content.
 */
export function settingsLeafSheetFitHeight(preferredHeight: number, viewportHeight: number): number {
  if (!Number.isFinite(viewportHeight) || viewportHeight <= 0) { return preferredHeight; }
  const verticalInset: number = viewportHeight < 520 ? 12 : 40;
  return Math.max(1, Math.min(preferredHeight, viewportHeight - verticalInset));
}

export function virtualKeyboardSettingsRouteSpecs(): VirtualKeyboardSettingsRouteSpec[] {
  return [
    {
      mode: SETTINGS_SHEET_VIRTUAL_KEYBOARD,
      section: 'system',
      title: t('settings.search.r25.title', undefined, '系统输入法'),
      height: 620
    },
    {
      mode: SETTINGS_SHEET_VIRTUAL_KEYBOARD_BEHAVIOR,
      section: 'behavior',
      title: t('settings.search.r26.title', undefined, '输入行为'),
      height: 560
    },
    {
      mode: SETTINGS_SHEET_VIRTUAL_KEYBOARD_SHORTCUTS,
      section: 'shortcuts',
      title: t('settings.search.r27.title', undefined, '快捷键平台'),
      height: 520
    },
    {
      mode: SETTINGS_SHEET_VIRTUAL_KEYBOARD_FUNCTIONS,
      section: 'functions',
      title: t('settings.search.r28.title', undefined, '功能键与面板'),
      height: 560
    },
    {
      mode: SETTINGS_SHEET_HARMONY_SHORTCUT_BLOCKING,
      section: 'harmonyShortcuts',
      title: t('settings.search.r29.title', undefined, '屏蔽鸿蒙快捷键'),
      height: 560
    }
  ];
}

export function virtualKeyboardSettingsRouteSpec(mode: number):
  VirtualKeyboardSettingsRouteSpec | null {
  const specs: VirtualKeyboardSettingsRouteSpec[] = virtualKeyboardSettingsRouteSpecs();
  for (let i = 0; i < specs.length; i++) {
    if (specs[i].mode === mode) { return specs[i]; }
  }
  return null;
}

export function isVirtualKeyboardSettingsMode(mode: number): boolean {
  return virtualKeyboardSettingsRouteSpec(mode) !== null;
}

export function virtualKeyboardSettingsLeafSheetHeight(mode: number,
  viewportHeight: number = 0): number {
  const spec: VirtualKeyboardSettingsRouteSpec | null = virtualKeyboardSettingsRouteSpec(mode);
  if (spec === null) { return 0; }
  return settingsLeafSheetFitHeight(spec.height, viewportHeight);
}

export function virtualKeyboardSettingsLeafUsesBottomSheet(mode: number,
  viewportHeight: number, breakpoint: string): boolean {
  if (!isVirtualKeyboardSettingsMode(mode)) { return false; }
  return breakpoint === 'sm' ||
    (Number.isFinite(viewportHeight) && viewportHeight > 0 && viewportHeight < 520);
}

/** Resolve from measured Sheet bounds, including split-screen and freeform windows. */
export function virtualKeyboardSettingsContentLayout(viewportWidth: number,
  viewportHeight: number): VirtualKeyboardSettingsContentLayout {
  const width: number = Number.isFinite(viewportWidth) && viewportWidth > 0 ? viewportWidth : 360;
  const height: number = Number.isFinite(viewportHeight) && viewportHeight > 0 ? viewportHeight : 640;
  const narrow: boolean = width < 360;
  const compact: boolean = width < 520 || height < 480;
  return {
    maxContentWidth: 720,
    headerHorizontalPadding: narrow ? 12 : (compact ? 16 : 22),
    contentHorizontalPadding: narrow ? 12 : (compact ? 16 : 22),
    headerTopPadding: height < 480 ? 10 : 16,
    headerBottomPadding: height < 480 ? 10 : 14,
    titleFontSize: narrow ? 18 : (compact ? 20 : 22),
    heroPadding: narrow ? 12 : (compact ? 14 : 16),
    heroIconSize: narrow ? 42 : (compact ? 44 : 48),
    sectionTopMargin: height < 480 ? 14 : (compact ? 16 : 20),
    cardPadding: narrow ? 12 : (compact ? 14 : 16),
    cornerRadius: height < 480 ? 18 : 28,
    stackPrimaryActions: width < 340
  };
}

export function settingsLeafOpenDelayMs(settingsPanelOpen: boolean): number {
  return settingsPanelOpen ? SETTINGS_PANEL_DISMISS_TO_LEAF_OPEN_MS : 0;
}

export function shouldDelaySettingsLeafOpenForPanel(settingsPanelOpen: boolean): boolean {
  return settingsLeafOpenDelayMs(settingsPanelOpen) > 0;
}

export function settingsLeafSheetUsesSystemCloseButton(): boolean {
  return false;
}
