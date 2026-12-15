/**
 * What a PC session window shows at its top: one choice for while it is windowed and one for while it is
 * fullscreen. Each host remembers its own pair; a host without one follows the global default.
 */
import { SessionChromeForm } from './SessionChromePolicy';
import { t } from './i18n/I18nService';
import { i18nParam } from './i18n/I18nTypes';

/**
 * Windowed: bar = the session bar is the window's title bar (the system keeps its three buttons over its right end);
 * system = the system's title bar and no session bar; buttons = the picture fills the window under the system's
 * three buttons; overlay = the picture fills the window and the session bar comes down from the top edge.
 */
export type SessionWindowedChrome = 'bar' | 'system' | 'buttons' | 'overlay';
/** Fullscreen: edge = the bar comes down from the top edge; pinned = it stays; off = only the system's hover title. */
export type SessionFullscreenChrome = 'edge' | 'pinned' | 'off';

export interface SessionWindowChromeMode {
  windowed: SessionWindowedChrome;
  fullscreen: SessionFullscreenChrome;
}

export const SESSION_WINDOWED_CHROMES: SessionWindowedChrome[] = ['bar', 'system', 'buttons', 'overlay'];
export const SESSION_FULLSCREEN_CHROMES: SessionFullscreenChrome[] = ['edge', 'pinned', 'off'];

export function defaultSessionWindowChromeMode(): SessionWindowChromeMode {
  return { windowed: 'bar', fullscreen: 'edge' };
}

/** What a protocol whose control bar is hidden in settings has always had on PC: the system's title bar only. */
export function hiddenBarSessionWindowChromeMode(): SessionWindowChromeMode {
  return { windowed: 'system', fullscreen: 'off' };
}

export function parseSessionWindowedChrome(raw: string): SessionWindowedChrome | null {
  for (let i: number = 0; i < SESSION_WINDOWED_CHROMES.length; i++) {
    if (SESSION_WINDOWED_CHROMES[i] === raw) { return SESSION_WINDOWED_CHROMES[i]; }
  }
  return null;
}

export function parseSessionFullscreenChrome(raw: string): SessionFullscreenChrome | null {
  for (let i: number = 0; i < SESSION_FULLSCREEN_CHROMES.length; i++) {
    if (SESSION_FULLSCREEN_CHROMES[i] === raw) { return SESSION_FULLSCREEN_CHROMES[i]; }
  }
  return null;
}

export function sameSessionWindowChromeMode(a: SessionWindowChromeMode, b: SessionWindowChromeMode): boolean {
  return a.windowed === b.windowed && a.fullscreen === b.fullscreen;
}

/** The host's own choice first; then a protocol hidden in settings keeps the system's title bar; then the default. */
export function resolveSessionWindowChromeMode(host: SessionWindowChromeMode | null,
  globalDefault: SessionWindowChromeMode, protocolBarHidden: boolean): SessionWindowChromeMode {
  if (host !== null) { return { windowed: host.windowed, fullscreen: host.fullscreen }; }
  if (protocolBarHidden) { return hiddenBarSessionWindowChromeMode(); }
  return { windowed: globalDefault.windowed, fullscreen: globalDefault.fullscreen };
}

/** What the window itself shows for one of its two states. */
export interface SessionWindowDecor {
  /** The page draws the top of the window: the system's title bar is hidden. */
  decorHidden: boolean;
  /** The system's minimize, maximize and close buttons stay on the window. */
  buttonsVisible: boolean;
}

export function sessionWindowDecor(mode: SessionWindowChromeMode, fullscreen: boolean): SessionWindowDecor {
  if (fullscreen) {
    // Fullscreen hides the system's buttons with its title; with no bar the system's hover title is the way out.
    return { decorHidden: mode.fullscreen !== 'off', buttonsVisible: true };
  }
  if (mode.windowed === 'system') { return { decorHidden: false, buttonsVisible: true }; }
  // The overlay bar carries its own minimize and close; 仅系统三键 shows the system's only while the pointer rests
  // in the top-right corner. Either way the picture is not covered all the time.
  return { decorHidden: true, buttonsVisible: mode.windowed === 'bar' };
}

/** What the page draws at the top of a window whose chrome it holds. */
export function sessionChromeFormForMode(mode: SessionWindowChromeMode, fullscreen: boolean): SessionChromeForm {
  if (fullscreen) { return mode.fullscreen === 'off' ? 'none' : 'floating'; }
  if (mode.windowed === 'bar') { return 'title'; }
  return mode.windowed === 'overlay' ? 'floating' : 'none';
}

/** The fullscreen bar starts down and stays down when the host keeps it. */
export function sessionChromePinnedForMode(mode: SessionWindowChromeMode, fullscreen: boolean): boolean {
  return fullscreen && mode.fullscreen === 'pinned';
}

/** Pinning or unpinning the fullscreen bar is the same choice as 常显 / 顶边浮出, so it is kept for the host. */
export function sessionChromeModeAfterPin(mode: SessionWindowChromeMode, pinned: boolean): SessionWindowChromeMode {
  return { windowed: mode.windowed, fullscreen: pinned ? 'pinned' : 'edge' };
}

/**
 * 仅系统三键: the picture fills the window and the system's three buttons come out of the top-right corner on a
 * pane of the bar's glass (they would vanish on a dark or busy picture), with a button that puts them away.
 */
export function sessionChromeButtonsBackdrop(mode: SessionWindowChromeMode, fullscreen: boolean): boolean {
  return !fullscreen && mode.windowed === 'buttons';
}

/** Vp from the top edge, and from the right edge, that count as the corner the buttons come out of. */
export const SESSION_CORNER_EDGE: number = 6;
export const SESSION_CORNER_WIDTH: number = 220;
/** 暂时隐藏 keeps them away this long. */
export const SESSION_CORNER_SNOOZE_MS: number = 60000;
/** After this many 暂时隐藏 on this device, offer to stop showing them at all. */
export const SESSION_CORNER_ASK_AFTER: number = 3;

export function sessionChromeAtCorner(x: number, y: number, width: number): boolean {
  return width > 0 && y <= SESSION_CORNER_EDGE && x >= width - SESSION_CORNER_WIDTH;
}

/** KEYCODE_ESCAPE closes the chooser while it is open, and does not reach the remote. */
export const SESSION_CHROME_PICKER_CLOSE_KEY_CODE: number = 2070;

/** KEYCODE_B: Ctrl+Alt+B opens the chooser on the session's own screen; it never reaches the remote. */
export const SESSION_CHROME_PICKER_KEY_CODE: number = 2018;

export function isSessionChromePickerChord(keyCode: number, ctrl: boolean, alt: boolean, shift: boolean,
  win: boolean): boolean {
  return keyCode === SESSION_CHROME_PICKER_KEY_CODE && ctrl && alt && !shift && !win;
}

export function sessionWindowedChromeLabel(value: SessionWindowedChrome): string {
  if (value === 'system') {
    return t('common.session_window_chrome.windowed_system', undefined, '系统标题栏，无会话栏');
  }
  if (value === 'buttons') {
    return t('common.session_window_chrome.windowed_buttons', undefined, '仅系统三键，画面铺满');
  }
  if (value === 'overlay') {
    return t('common.session_window_chrome.windowed_overlay', undefined, '画面铺满，会话栏顶边浮出');
  }
  return t('common.session_window_chrome.windowed_bar', undefined, '会话栏当标题栏');
}

export function sessionWindowedChromeDetail(value: SessionWindowedChrome): string {
  if (value === 'system') {
    return t('common.session_window_chrome.windowed_system_detail', undefined,
      '保留完整的系统标题栏，画面在标题栏下方。');
  }
  if (value === 'buttons') {
    return t('common.session_window_chrome.windowed_buttons_detail', undefined,
      '画面占满窗口，鼠标在右上角停一下，最小化、最大化和关闭才浮出。');
  }
  if (value === 'overlay') {
    return t('common.session_window_chrome.windowed_overlay_detail', undefined,
      '画面占满窗口，鼠标停在顶边时会话栏浮出。');
  }
  return t('common.session_window_chrome.windowed_bar_detail', undefined,
    '会话栏占标题栏的位置，画面在会话栏下方。');
}

export function sessionFullscreenChromeLabel(value: SessionFullscreenChrome): string {
  if (value === 'pinned') { return t('common.session_window_chrome.fullscreen_pinned', undefined, '常显'); }
  if (value === 'off') { return t('common.session_window_chrome.fullscreen_off', undefined, '关闭'); }
  return t('common.session_window_chrome.fullscreen_edge', undefined, '顶边浮出');
}

export function sessionFullscreenChromeDetail(value: SessionFullscreenChrome): string {
  if (value === 'pinned') {
    return t('common.session_window_chrome.fullscreen_pinned_detail', undefined, '全屏时会话栏一直留在顶部。');
  }
  if (value === 'off') {
    return t('common.session_window_chrome.fullscreen_off_detail', undefined,
      '全屏时不显示会话栏，用系统的悬停标题栏或 F11 退出全屏。');
  }
  return t('common.session_window_chrome.fullscreen_edge_detail', undefined,
    '鼠标在顶边停一下，会话栏浮出，移开后收起。');
}

export function sessionWindowChromeSummary(mode: SessionWindowChromeMode): string {
  return t('common.session_window_chrome.summary', [
    i18nParam('windowed', sessionWindowedChromeLabel(mode.windowed)),
    i18nParam('fullscreen', sessionFullscreenChromeLabel(mode.fullscreen))
  ], '{windowed} · 全屏时{fullscreen}');
}
