import { t } from './i18n/I18nService';
/**
 * RemoteSoftKeyboardLayout.ets — Windows 与 Mac 实体键盘配列（ANSI）的键位与尺寸
 *
 * 所有坐标以 u 为单位（1u = 一个字母键宽）。键码沿用 HarmonyOS keyCode，与
 * rdp_keymap.h、rustdesk_ffi connector.rs 和组合键面板使用同一命名空间。
 * Windows 65+F 与 Mac 紧凑配列在全部设备上可用。
 */

export type RemoteSoftKeyboardFamily = 'windows' | 'mac';
export type RemoteSoftKeyboardLayoutId = '65f' | 'mac';
export type RemoteSoftKeyboardDeviceClass = 'phone' | 'pad' | 'pc';
/** '' 普通键；ctrl/alt/shift/win 远端修饰键；fn 本机 Fn 层，不发送。 */
export type RemoteSoftKeyModifier = '' | 'ctrl' | 'alt' | 'shift' | 'win' | 'fn';

export interface RemoteSoftKeyDef {
  id: string;
  label: string;
  /** 键帽放不下 label 时用的符号写法（⌫、⇧…）；'' 表示没有。 */
  shortLabel: string;
  /** Shift 上档字符，键帽左上角小字；'' 表示没有。 */
  shiftLabel: string;
  keyCode: number;
  /** Fn 层键码；0 表示 Fn 不改变这个键。 */
  fnKeyCode: number;
  fnLabel: string;
  modifier: RemoteSoftKeyModifier;
  repeatable: boolean;
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface RemoteSoftKeyboardLayout {
  id: RemoteSoftKeyboardLayoutId;
  family: RemoteSoftKeyboardFamily;
  label: string;
  widthU: number;
  heightU: number;
  keys: Array<RemoteSoftKeyDef>;
}

export interface RemoteSoftKeyboardMetrics {
  layoutId: RemoteSoftKeyboardLayoutId;
  /** 请求的配列放不下时为 true，界面提示窗口变宽后恢复。 */
  fellBack: boolean;
  unitW: number;
  unitH: number;
  /** 键区宽高（vp），不含标题栏和内边距。 */
  width: number;
  height: number;
}

/** Windows 配列，小到大。 */
export const REMOTE_SOFT_KEYBOARD_LAYOUT_IDS: Array<RemoteSoftKeyboardLayoutId> = ['65f'];
/** Mac 配列，小到大。 */
export const REMOTE_SOFT_KEYBOARD_MAC_LAYOUT_IDS: Array<RemoteSoftKeyboardLayoutId> = ['mac'];
/** 标题栏与上下内边距，参与高度预算。 */
export const REMOTE_SOFT_KEYBOARD_CHROME_HEIGHT: number = 46;
export const REMOTE_SOFT_KEYBOARD_SIDE_PADDING: number = 6;

// HarmonyOS keyCode
const KC_GRAVE = 2056;
const KC_MINUS = 2057;
const KC_EQUALS = 2058;
const KC_LEFT_BRACKET = 2059;
const KC_RIGHT_BRACKET = 2060;
const KC_BACKSLASH = 2061;
const KC_SEMICOLON = 2062;
const KC_APOSTROPHE = 2063;
const KC_SLASH = 2064;
const KC_COMMA = 2043;
const KC_PERIOD = 2044;
const KC_BACKSPACE = 2055;
const KC_TAB = 2049;
const KC_CAPS_LOCK = 2074;
const KC_ENTER = 2054;
const KC_SPACE = 2050;
const KC_SHIFT_LEFT = 2047;
const KC_SHIFT_RIGHT = 2048;
const KC_CTRL_LEFT = 2072;
const KC_CTRL_RIGHT = 2073;
const KC_ALT_LEFT = 2045;
const KC_ALT_RIGHT = 2046;
const KC_META_LEFT = 2076;
const KC_META_RIGHT = 2077;
const KC_MENU = 2067;
const KC_ESCAPE = 2070;
const KC_F1 = 2090;
const KC_SYSRQ = 2079;
const KC_SCROLL_LOCK = 2075;
const KC_BREAK = 2080;
const KC_INSERT = 2083;
const KC_HOME = 2081;
const KC_PAGE_UP = 2068;
const KC_FORWARD_DEL = 2071;
const KC_END = 2082;
const KC_PAGE_DOWN = 2069;
const KC_UP = 2012;
const KC_DOWN = 2013;
const KC_LEFT = 2014;
const KC_RIGHT = 2015;
const KC_NUM_LOCK = 2102;

/** Keys a held finger repeats: not modifiers, lock keys, Win/Menu, PrtSc or Pause. */
const NON_REPEATING: Array<number> = [KC_CAPS_LOCK, KC_NUM_LOCK, KC_SCROLL_LOCK, KC_SYSRQ, KC_BREAK, KC_MENU,
  KC_META_LEFT, KC_META_RIGHT, KC_ESCAPE];

/** Symbol legends for keys whose word does not fit a narrow key (also used for Fn-layer legends). */
export function shortLabelFor(label: string): string {
  if (label === 'Backspace' || label === 'delete') { return '⌫'; }
  if (label === 'Enter') { return '↵'; }
  if (label === 'return') { return '↩'; }
  if (label === 'Shift' || label === 'shift') { return '⇧'; }
  if (label === 'Tab' || label === 'tab') { return '⇥'; }
  if (label === 'Caps' || label === 'caps lock') { return '⇪'; }
  if (label === 'control') { return '⌃'; }
  if (label === 'option') { return '⌥'; }
  if (label === 'command') { return '⌘'; }
  if (label === 'clear') { return '⌧'; }
  if (label === 'PrtSc') { return 'Prt'; }
  if (label === 'ScrLk') { return 'Scr'; }
  if (label === 'Pause') { return 'Pse'; }
  if (label === 'Menu') { return '☰'; }
  if (label === 'Space') { return ''; }
  return '';
}

class RowBuilder {
  private keys: Array<RemoteSoftKeyDef>;
  private x: number;
  private y: number;

  constructor(keys: Array<RemoteSoftKeyDef>, y: number) {
    this.keys = keys;
    this.x = 0;
    this.y = y;
  }

  at(x: number): RowBuilder {
    this.x = x;
    return this;
  }

  gap(w: number): RowBuilder {
    this.x += w;
    return this;
  }

  key(id: string, label: string, keyCode: number, w: number = 1, shiftLabel: string = ''): RowBuilder {
    return this.add(id, label, keyCode, w, 1, shiftLabel, '');
  }

  tall(id: string, label: string, keyCode: number): RowBuilder {
    return this.add(id, label, keyCode, 1, 2, '', '');
  }

  mod(id: string, label: string, keyCode: number, w: number, modifier: RemoteSoftKeyModifier): RowBuilder {
    return this.add(id, label, keyCode, w, 1, '', modifier);
  }

  private add(id: string, label: string, keyCode: number, w: number, h: number, shiftLabel: string,
    modifier: RemoteSoftKeyModifier): RowBuilder {
    const repeatable: boolean = modifier === '' && NON_REPEATING.indexOf(keyCode) < 0;
    this.keys.push({ id, label, shortLabel: shortLabelFor(label), shiftLabel, keyCode, fnKeyCode: 0, fnLabel: '',
      modifier, repeatable, x: this.x, y: this.y, w, h });
    this.x += w;
    return this;
  }

  /** Mac's half-height ↑/↓ pair sharing one 1u column. */
  halfPair(upId: string, upLabel: string, upCode: number, downId: string, downLabel: string,
    downCode: number): RowBuilder {
    this.keys.push({ id: upId, label: upLabel, shortLabel: '', shiftLabel: '', keyCode: upCode, fnKeyCode: 0,
      fnLabel: '', modifier: '', repeatable: true, x: this.x, y: this.y, w: 1, h: 0.5 });
    this.keys.push({ id: downId, label: downLabel, shortLabel: '', shiftLabel: '', keyCode: downCode, fnKeyCode: 0,
      fnLabel: '', modifier: '', repeatable: true, x: this.x, y: this.y + 0.5, w: 1, h: 0.5 });
    this.x += 1;
    return this;
  }
}

function letter(ch: string): number {
  return 2017 + ch.charCodeAt(0) - 'A'.charCodeAt(0);
}

function digit(n: number): number {
  return 2000 + n;
}

function lettersRow(row: RowBuilder, letters: string): RowBuilder {
  for (let index = 0; index < letters.length; index++) {
    const ch: string = letters.charAt(index);
    row.key('Key' + ch, ch, letter(ch));
  }
  return row;
}

/** F1–F12 spread over `span` u; 15u without gaps gives each key 15/13 u alongside Esc. */
function functionRow(row: RowBuilder, groupGaps: boolean, span: number): RowBuilder {
  if (groupGaps) {
    row.key('Escape', 'Esc', KC_ESCAPE).gap(1);
    for (let index = 0; index < 12; index++) {
      row.key('F' + (index + 1).toString(), 'F' + (index + 1).toString(), KC_F1 + index);
      if (index === 3 || index === 7) { row.gap(0.5); }
    }
    return row;
  }
  const w: number = span / 13;
  row.key('Escape', 'Esc', KC_ESCAPE, w);
  for (let index = 0; index < 12; index++) {
    row.key('F' + (index + 1).toString(), 'F' + (index + 1).toString(), KC_F1 + index, w);
  }
  return row;
}

function numberRow(row: RowBuilder): RowBuilder {
  const shifted: Array<string> = ['!', '@', '#', '$', '%', '^', '&', '*', '('];
  row.key('Backquote', '`', KC_GRAVE, 1, '~');
  for (let n = 1; n <= 9; n++) {
    row.key('Digit' + n.toString(), n.toString(), digit(n), 1, shifted[n - 1]);
  }
  return row.key('Digit0', '0', digit(0), 1, ')')
    .key('Minus', '-', KC_MINUS, 1, '_')
    .key('Equal', '=', KC_EQUALS, 1, '+')
    .key('Backspace', 'Backspace', KC_BACKSPACE, 2);
}

function qRow(row: RowBuilder): RowBuilder {
  row.key('Tab', 'Tab', KC_TAB, 1.5);
  return lettersRow(row, 'QWERTYUIOP')
    .key('BracketLeft', '[', KC_LEFT_BRACKET, 1, '{')
    .key('BracketRight', ']', KC_RIGHT_BRACKET, 1, '}')
    .key('Backslash', '\\', KC_BACKSLASH, 1.5, '|');
}

function aRow(row: RowBuilder): RowBuilder {
  row.key('CapsLock', 'Caps', KC_CAPS_LOCK, 1.75);
  return lettersRow(row, 'ASDFGHJKL')
    .key('Semicolon', ';', KC_SEMICOLON, 1, ':')
    .key('Quote', '\'', KC_APOSTROPHE, 1, '"')
    .key('Enter', 'Enter', KC_ENTER, 2.25);
}

function zRow(row: RowBuilder, rightShiftW: number): RowBuilder {
  row.mod('ShiftLeft', 'Shift', KC_SHIFT_LEFT, 2.25, 'shift');
  return lettersRow(row, 'ZXCVBNM')
    .key('Comma', ',', KC_COMMA, 1, '<')
    .key('Period', '.', KC_PERIOD, 1, '>')
    .key('Slash', '/', KC_SLASH, 1, '?')
    .mod('ShiftRight', 'Shift', KC_SHIFT_RIGHT, rightShiftW, 'shift');
}

/** Full-size bottom row: both Win keys and Menu, 15u. */
function compactBottomRow(row: RowBuilder): RowBuilder {
  return row.mod('ControlLeft', 'Ctrl', KC_CTRL_LEFT, 1.25, 'ctrl')
    .mod('MetaLeft', 'Win', KC_META_LEFT, 1.25, 'win')
    .mod('AltLeft', 'Alt', KC_ALT_LEFT, 1.25, 'alt')
    .key('Space', 'Space', KC_SPACE, 6.25)
    .mod('AltRight', 'Alt', KC_ALT_RIGHT, 1, 'alt')
    .mod('Fn', 'Fn', 0, 1, 'fn')
    .mod('ControlRight', 'Ctrl', KC_CTRL_RIGHT, 1, 'ctrl')
    .key('ArrowLeft', '←', KC_LEFT)
    .key('ArrowDown', '↓', KC_DOWN)
    .key('ArrowRight', '→', KC_RIGHT);
}

function setFn(keys: Array<RemoteSoftKeyDef>, id: string, fnKeyCode: number, fnLabel: string): void {
  for (const key of keys) {
    if (key.id === id) {
      key.fnKeyCode = fnKeyCode;
      key.fnLabel = fnLabel;
      return;
    }
  }
}

function layout65F(): RemoteSoftKeyboardLayout {
  const keys: Array<RemoteSoftKeyDef> = [];
  functionRow(new RowBuilder(keys, 0), false, 15).key('PrintScreen', 'PrtSc', KC_SYSRQ);
  numberRow(new RowBuilder(keys, 1)).key('Delete', 'Del', KC_FORWARD_DEL);
  qRow(new RowBuilder(keys, 2)).key('Home', 'Home', KC_HOME);
  aRow(new RowBuilder(keys, 3)).key('PageUp', 'PgUp', KC_PAGE_UP);
  zRow(new RowBuilder(keys, 4), 1.75).key('ArrowUp', '↑', KC_UP).key('PageDown', 'PgDn', KC_PAGE_DOWN);
  compactBottomRow(new RowBuilder(keys, 5));
  setFn(keys, 'Delete', KC_INSERT, 'Ins');
  setFn(keys, 'Home', KC_END, 'End');
  setFn(keys, 'PrintScreen', KC_BREAK, 'Pause');
  setFn(keys, 'PageUp', KC_SCROLL_LOCK, 'ScrLk');
  setFn(keys, 'ControlRight', KC_MENU, 'Menu');
  return { id: '65f', family: 'windows', label: '65% + F', widthU: 16, heightU: 6, keys };
}

// Mac ANSI compact keyboard
function macNumberRow(row: RowBuilder): RowBuilder {
  const shifted: Array<string> = ['!', '@', '#', '$', '%', '^', '&', '*', '('];
  row.key('Backquote', '`', KC_GRAVE, 1, '~');
  for (let n = 1; n <= 9; n++) {
    row.key('Digit' + n.toString(), n.toString(), digit(n), 1, shifted[n - 1]);
  }
  return row.key('Digit0', '0', digit(0), 1, ')')
    .key('Minus', '-', KC_MINUS, 1, '_')
    .key('Equal', '=', KC_EQUALS, 1, '+')
    .key('Backspace', 'delete', KC_BACKSPACE, 1.5);
}

function macQRow(row: RowBuilder): RowBuilder {
  row.key('Tab', 'tab', KC_TAB, 1.5);
  return lettersRow(row, 'QWERTYUIOP')
    .key('BracketLeft', '[', KC_LEFT_BRACKET, 1, '{')
    .key('BracketRight', ']', KC_RIGHT_BRACKET, 1, '}')
    .key('Backslash', '\\', KC_BACKSLASH, 1, '|');
}

function macARow(row: RowBuilder): RowBuilder {
  row.key('CapsLock', 'caps lock', KC_CAPS_LOCK, 1.75);
  return lettersRow(row, 'ASDFGHJKL')
    .key('Semicolon', ';', KC_SEMICOLON, 1, ':')
    .key('Quote', '\'', KC_APOSTROPHE, 1, '"')
    .key('Enter', 'return', KC_ENTER, 1.75);
}

function macZRow(row: RowBuilder): RowBuilder {
  row.mod('ShiftLeft', 'shift', KC_SHIFT_LEFT, 2.25, 'shift');
  return lettersRow(row, 'ZXCVBNM')
    .key('Comma', ',', KC_COMMA, 1, '<')
    .key('Period', '.', KC_PERIOD, 1, '>')
    .key('Slash', '/', KC_SLASH, 1, '?')
    .mod('ShiftRight', 'shift', KC_SHIFT_RIGHT, 2.25, 'shift');
}

/** fn on a Mac turns delete into forward delete and the arrows into Home/End/PgUp/PgDn. */
function macFnLayer(keys: Array<RemoteSoftKeyDef>): void {
  setFn(keys, 'Backspace', KC_FORWARD_DEL, '⌦');
  setFn(keys, 'ArrowLeft', KC_HOME, 'Home');
  setFn(keys, 'ArrowRight', KC_END, 'End');
  setFn(keys, 'ArrowUp', KC_PAGE_UP, 'PgUp');
  setFn(keys, 'ArrowDown', KC_PAGE_DOWN, 'PgDn');
}

function layoutMac(): RemoteSoftKeyboardLayout {
  const keys: Array<RemoteSoftKeyDef> = [];
  const top: RowBuilder = new RowBuilder(keys, 0).key('Escape', 'esc', KC_ESCAPE, 1.5);
  for (let index = 0; index < 12; index++) {
    top.key('F' + (index + 1).toString(), 'F' + (index + 1).toString(), KC_F1 + index, 13 / 12);
  }
  macNumberRow(new RowBuilder(keys, 1));
  macQRow(new RowBuilder(keys, 2));
  macARow(new RowBuilder(keys, 3));
  macZRow(new RowBuilder(keys, 4));
  new RowBuilder(keys, 5).mod('Fn', 'fn', 0, 1, 'fn')
    .mod('ControlLeft', 'control', KC_CTRL_LEFT, 1, 'ctrl')
    .mod('AltLeft', 'option', KC_ALT_LEFT, 1, 'alt')
    .mod('MetaLeft', 'command', KC_META_LEFT, 1.25, 'win')
    .key('Space', 'Space', KC_SPACE, 5)
    .mod('MetaRight', 'command', KC_META_RIGHT, 1.25, 'win')
    .mod('AltRight', 'option', KC_ALT_RIGHT, 1, 'alt')
    .key('ArrowLeft', '←', KC_LEFT)
    .halfPair('ArrowUp', '↑', KC_UP, 'ArrowDown', '↓', KC_DOWN)
    .key('ArrowRight', '→', KC_RIGHT);
  macFnLayer(keys);
  return { id: 'mac', family: 'mac', label: t('settings.remotesoftkeyboardlayout.713dc9', undefined, 'Mac 紧凑'), widthU: 14.5, heightU: 6, keys };
}

export function normalizeRemoteSoftKeyboardFamily(value: string): RemoteSoftKeyboardFamily {
  return value === 'mac' ? 'mac' : 'windows';
}

export function remoteSoftKeyboardFamilyLabel(family: RemoteSoftKeyboardFamily): string {
  return family === 'mac' ? t('settings.virtualkeyboardsettingssheet.f388a7', undefined, 'Mac 键盘') : t('settings.remotesoftkeyboardlayout.399cc2', undefined, 'Windows 键盘');
}

export function remoteSoftKeyboardFamilyLayouts(family: RemoteSoftKeyboardFamily): Array<RemoteSoftKeyboardLayoutId> {
  return family === 'mac' ? REMOTE_SOFT_KEYBOARD_MAC_LAYOUT_IDS.slice() : REMOTE_SOFT_KEYBOARD_LAYOUT_IDS.slice();
}

export function remoteSoftKeyboardFreeLayout(family: RemoteSoftKeyboardFamily): RemoteSoftKeyboardLayoutId {
  return family === 'mac' ? 'mac' : '65f';
}

export function remoteSoftKeyboardLayoutFamily(id: RemoteSoftKeyboardLayoutId): RemoteSoftKeyboardFamily {
  return id === 'mac' ? 'mac' : 'windows';
}

export function normalizeRemoteSoftKeyboardLayoutId(value: string,
  family: RemoteSoftKeyboardFamily = 'windows'): RemoteSoftKeyboardLayoutId {
  for (const id of remoteSoftKeyboardFamilyLayouts(family)) {
    if (id === value) { return id; }
  }
  return remoteSoftKeyboardFreeLayout(family);
}

export function remoteSoftKeyboardLayout(id: RemoteSoftKeyboardLayoutId): RemoteSoftKeyboardLayout {
  return id === 'mac' ? layoutMac() : layout65F();
}

/** Ignore unknown layout IDs from older settings and retain the keyboard family. */
export function remoteSoftKeyboardRequestedLayout(stored: string,
  family: RemoteSoftKeyboardFamily = 'windows'): RemoteSoftKeyboardLayoutId {
  return normalizeRemoteSoftKeyboardLayoutId(stored, family);
}

function finiteOr(value: number, fallback: number): number {
  return Number.isFinite(value) && value > 0 ? value : fallback;
}

function maxUnit(deviceClass: RemoteSoftKeyboardDeviceClass): number {
  if (deviceClass === 'pc') { return 60; }
  return deviceClass === 'pad' ? 56 : 52;
}

function minUnit(deviceClass: RemoteSoftKeyboardDeviceClass): number {
  return deviceClass === 'phone' ? 22 : 30;
}

/** Share of the session height the keyboard may take. */
export function remoteSoftKeyboardHeightFraction(deviceClass: RemoteSoftKeyboardDeviceClass,
  viewportWidth: number, viewportHeight: number): number {
  return deviceClass === 'phone' && viewportWidth > viewportHeight ? 0.55 : 0.45;
}

/**
 * Size the requested layout for the space available. A layout whose keys would get narrower than the
 * device minimum falls back to the next smaller one of its family; the compact one is always shown. Key
 * height follows the width (0.9u, 30–48vp) and is then capped by the height budget, never below 24vp.
 */
export function resolveRemoteSoftKeyboardMetrics(requested: RemoteSoftKeyboardLayoutId,
  availableWidth: number, viewportWidth: number, viewportHeight: number,
  deviceClass: RemoteSoftKeyboardDeviceClass): RemoteSoftKeyboardMetrics {
  const width: number = Math.max(1, finiteOr(availableWidth, 360) - REMOTE_SOFT_KEYBOARD_SIDE_PADDING * 2);
  const family: RemoteSoftKeyboardFamily = remoteSoftKeyboardLayoutFamily(requested);
  const order: Array<RemoteSoftKeyboardLayoutId> = remoteSoftKeyboardFamilyLayouts(family).reverse();
  let chosen: RemoteSoftKeyboardLayoutId = remoteSoftKeyboardFreeLayout(family);
  for (let index = Math.max(0, order.indexOf(requested)); index < order.length; index++) {
    const candidate: RemoteSoftKeyboardLayout = remoteSoftKeyboardLayout(order[index]);
    if (width / candidate.widthU >= minUnit(deviceClass)) {
      chosen = order[index];
      break;
    }
  }
  const layout: RemoteSoftKeyboardLayout = remoteSoftKeyboardLayout(chosen);
  const unitW: number = Math.min(maxUnit(deviceClass), width / layout.widthU);
  // Narrow floating scales (50% / 30% on Pad/PC) scale the height floor with key width so keys stay
  // proportional instead of turning into tall narrow strips; phone docked layout keeps its 30/24vp floor.
  const floorH: number = deviceClass === 'phone' ? 30 : Math.max(16, Math.min(30, unitW * 0.95));
  let unitH: number = Math.max(floorH, Math.min(48, unitW * 0.9));
  const budget: number = finiteOr(viewportHeight, 640) *
    remoteSoftKeyboardHeightFraction(deviceClass, finiteOr(viewportWidth, 360), finiteOr(viewportHeight, 640)) -
    REMOTE_SOFT_KEYBOARD_CHROME_HEIGHT;
  const minBudgetH: number = deviceClass === 'phone' ? 24 : Math.max(16, Math.min(24, unitW * 0.9));
  unitH = Math.max(minBudgetH, Math.min(unitH, budget / layout.heightU));
  return { layoutId: chosen, fellBack: chosen !== requested, unitW, unitH,
    width: unitW * layout.widthU, height: unitH * layout.heightU };
}

// ============================================================
// 键帽文字：放不下时换符号写法并缩小字号，绝不溢出键框
// ============================================================

export interface RemoteSoftKeyLegend {
  text: string;
  fontSize: number;
  shiftFontSize: number;
  /** Shift 上档字符只在两行放得下时显示。 */
  showShift: boolean;
}

/** Rough advance of `text` at `fontSize` vp: narrow Latin, wide symbols and CJK. */
export function remoteSoftLegendWidth(text: string, fontSize: number): number {
  let units: number = 0;
  for (let index = 0; index < text.length; index++) {
    const code: number = text.charCodeAt(index);
    if (code === 32) { units += 0.3; }
    else if (code < 128) { units += code >= 65 && code <= 90 ? 0.68 : 0.58; }
    else { units += 1; }
  }
  return units * fontSize;
}

/** Fit a key's legend into its box: the word, else its symbol, at the largest size that fits (6–15vp). */
export function resolveRemoteSoftKeyLegend(label: string, shortLabel: string, shiftLabel: string,
  keyWidth: number, keyHeight: number, unitW: number, unitH: number): RemoteSoftKeyLegend {
  const innerW: number = Math.max(1, keyWidth - 2);
  const innerH: number = Math.max(1, keyHeight - 2);
  const base: number = Math.max(8, Math.min(15, Math.min(unitW * 0.34, unitH * 0.42)));
  let text: string = label;
  if (shortLabel.length > 0 && remoteSoftLegendWidth(label, Math.min(base, 10)) > innerW) { text = shortLabel; }
  let fontSize: number = Math.min(base, innerH * 0.72);
  // Words like Home/PgUp in a 1u key on a 360vp phone need 6vp; the press bubble shows them large.
  while (fontSize > 6 && remoteSoftLegendWidth(text, fontSize) > innerW) { fontSize -= 0.5; }
  fontSize = Math.max(6, fontSize);
  const shiftFontSize: number = Math.max(6, fontSize * 0.72);
  const showShift: boolean = shiftLabel.length > 0 && innerH >= (fontSize + shiftFontSize) * 1.2 &&
    remoteSoftLegendWidth(shiftLabel, shiftFontSize) <= innerW;
  return { text, fontSize, shiftFontSize, showShift };
}

/** The keyCode a key sends with the local Fn layer on or off. */
export function remoteSoftKeyCode(key: RemoteSoftKeyDef, fnActive: boolean): number {
  return fnActive && key.fnKeyCode > 0 ? key.fnKeyCode : key.keyCode;
}

export function remoteSoftKeyboardLayoutLabel(id: RemoteSoftKeyboardLayoutId): string {
  return remoteSoftKeyboardLayout(id).label;
}

export const REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY: string = 'remoteSoftKeyboardLiftCanvas';
export const REMOTE_SOFT_KEYBOARD_SCALES: Array<number> = [1, 0.85, 0.7, 0.5, 0.3];

/** Bumped on every saved soft keyboard preference so open keyboards and cards reload. */
export const REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY: string = 'remoteSoftKeyboardSettingsRevision';

export function remoteSoftKeyboardLayoutKey(deviceClass: RemoteSoftKeyboardDeviceClass,
  family: RemoteSoftKeyboardFamily = 'windows'): string {
  return (family === 'mac' ? 'remoteSoftKeyboardMacLayout.' : 'remoteSoftKeyboardLayout.') + deviceClass;
}

export function remoteSoftKeyboardFloatingKey(deviceClass: RemoteSoftKeyboardDeviceClass): string {
  return 'remoteSoftKeyboardFloating.' + deviceClass;
}

export function remoteSoftKeyboardScaleKey(deviceClass: RemoteSoftKeyboardDeviceClass): string {
  return 'remoteSoftKeyboardScale.' + deviceClass;
}

export function normalizeRemoteSoftKeyboardScale(value: number): number {
  for (const scale of REMOTE_SOFT_KEYBOARD_SCALES) {
    if (Math.abs(scale - value) < 0.01) { return scale; }
  }
  return 1;
}

/** 100% → 85% → 70% → 50% → 30% → 100%. */
export function nextRemoteSoftKeyboardScale(value: number): number {
  const index: number = REMOTE_SOFT_KEYBOARD_SCALES.indexOf(normalizeRemoteSoftKeyboardScale(value));
  return REMOTE_SOFT_KEYBOARD_SCALES[(index + 1) % REMOTE_SOFT_KEYBOARD_SCALES.length];
}

/** Floating is a Pad/PC choice; the phone keyboard always docks at the bottom. */
export function remoteSoftKeyboardFloatingAllowed(deviceClass: RemoteSoftKeyboardDeviceClass): boolean {
  return deviceClass !== 'phone';
}

export function normalizeRemoteSoftKeyboardDeviceClass(value: string): RemoteSoftKeyboardDeviceClass {
  return value === 'pc' || value === 'pad' ? value : 'phone';
}
