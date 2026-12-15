/**
 * The session bar: one bar that is the window's title bar while windowed and a floating capsule while fullscreen.
 * Nothing here knows a protocol; a session describes itself with a quality line and a list of actions.
 */
import { t } from './i18n/I18nService';

/**
 * legacy: the protocol's old toolbar. title: the bar replaces the window title bar. floating: a capsule that comes
 * down from the top edge (fullscreen, or windowed when the picture fills the window). none: the page holds the
 * window's chrome but draws no bar at all (the system's title bar or buttons are the way around).
 */
export type SessionChromeForm = 'legacy' | 'title' | 'floating' | 'none';

export const SESSION_TITLE_BAR_HEIGHT: number = 40;
/** Distance in vp from the top of a fullscreen window that counts as pushing against the edge. */
export const SESSION_CHROME_EDGE: number = 2;
/** The pointer rests on the edge this long before the bar comes down, so reaching for the remote menu bar does not. */
export const SESSION_CHROME_DWELL_MS: number = 350;
export const SESSION_CHROME_LEAVE_MS: number = 1200;

export function sessionChromeForm(usesSessionBar: boolean, connected: boolean, ownWindow: boolean,
  customTitle: boolean, fullscreen: boolean): SessionChromeForm {
  if (!usesSessionBar || !connected || !ownWindow || !customTitle) { return 'legacy'; }
  return fullscreen ? 'floating' : 'title';
}

/** The same, once the page holds the window's chrome: the host's chosen mode decides what is drawn. */
export function sessionChromeFormWithMode(usesSessionBar: boolean, connected: boolean, ownWindow: boolean,
  chromeHeld: boolean, modeForm: SessionChromeForm): SessionChromeForm {
  if (!usesSessionBar || !connected || !ownWindow || !chromeHeld) { return 'legacy'; }
  return modeForm;
}

/** Vp a panel that hangs under the bar starts below the top of the page: none without a bar of the page's own. */
export function sessionChromePanelTopFor(form: SessionChromeForm): number {
  if (form === 'legacy' || form === 'none') { return 0; }
  return SESSION_TITLE_BAR_HEIGHT + (form === 'floating' ? 16 : 6);
}

/** Vp the picture leaves free at the top for the bar. The floating bar covers the picture instead. */
export function sessionChromeTopInset(form: SessionChromeForm): number {
  return form === 'title' ? SESSION_TITLE_BAR_HEIGHT : 0;
}

export type SessionQualityTone = 'good' | 'warn' | 'bad' | 'quiet';

export interface SessionQuality {
  tone: SessionQualityTone;
  text: string;
}

/** A session with no link statistics of its own says only that it is up. */
export function plainSessionQuality(viewOnly: boolean): SessionQuality {
  return { tone: 'quiet', text: viewOnly ? t('common.sessionchromepolicy.b5cc99', undefined, '仅观看') : t('common.sessionchromepolicy.65fe35', undefined, '已连接') };
}

export interface SessionBarAction {
  id: string;
  label: string;
  symbol: Resource;
  active: boolean;
}

/** How many of the bar's actions fit in `available` vp; the rest go under 更多, which needs `moreWidth` itself. */
export function sessionChromeFit(widths: Array<number>, available: number, moreWidth: number): number {
  let total: number = 0;
  for (let i: number = 0; i < widths.length; i++) { total += widths[i]; }
  if (total <= available) { return widths.length; }
  let used: number = moreWidth;
  let count: number = 0;
  for (let i: number = 0; i < widths.length; i++) {
    if (used + widths[i] > available) { break; }
    used += widths[i];
    count++;
  }
  return count;
}

export interface SessionChromeActionFit {
  /** How many actions show on the bar; the rest go under 更多. */
  count: number;
  /** They show as icons only (their names are on hover and for accessibility). */
  compact: boolean;
}

/**
 * How `count` actions fit in `available` vp: all with their names when they fit; otherwise as many as fit, as icons
 * when that shows more of them than names would. 更多 takes `moreWidth` whenever something goes under it, or always
 * when it carries entries of its own (`moreAlways`).
 */
export function sessionChromeActionFit(count: number, labelWidth: number, iconWidth: number, available: number,
  moreWidth: number, moreAlways: boolean, labels: string = 'auto'): SessionChromeActionFit {
  const room: number = moreAlways ? available - moreWidth : available;
  const extraMore: number = moreAlways ? 0 : moreWidth;
  const labelled: Array<number> = [];
  const icons: Array<number> = [];
  for (let i: number = 0; i < count; i++) { labelled.push(labelWidth); icons.push(iconWidth); }
  // 会话工具栏 › 按钮文字: always names, or icons only, whatever the room.
  if (labels === 'icons') { return { count: sessionChromeFit(icons, room, extraMore), compact: true }; }
  const withNames: number = sessionChromeFit(labelled, room, extraMore);
  if (withNames >= count || labels === 'always') { return { count: withNames, compact: false }; }
  const asIcons: number = sessionChromeFit(icons, room, extraMore);
  return asIcons > withNames ? { count: asIcons, compact: true } : { count: withNames, compact: false };
}

/** Whether a pointer at `y` vp inside a fullscreen picture is pushing against the top edge. */
export function sessionChromeAtEdge(y: number): boolean {
  return y <= SESSION_CHROME_EDGE;
}
