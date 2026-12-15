/**
 * 会话工具栏: every adjustable detail of the session rail (phone and Pad) and the session bar (PC), as plain values
 * with their defaults. Pure: the store keeps them, the pages and components read them.
 */
import { t } from './i18n/I18nService';

/** Button names: auto (names when they fit), always, or icons only. Rail and bar alike. */
export type SessionToolbarLabels = 'auto' | 'always' | 'icons';
/** Which edge the phone/Pad rail lives on; 'drag' follows where it was last dragged. */
export type SessionRailSide = 'right' | 'left' | 'drag';
/** The put-away rail's bar: always bright, a quiet grey after a rest, or invisible (a swipe from the edge brings it). */
export type SessionRailHandle = 'bright' | 'dim' | 'hidden';
/** How long the pointer rests on the top edge of a fullscreen PC window before the bar comes down. */
export type SessionEdgeDwell = 'short' | 'standard' | 'long';
/** The PC top-edge handle: a quiet grey after a rest, always bright, or none (the top edge alone). */
export type SessionPcHandle = 'dim' | 'bright' | 'hidden';
/** The keys that open 窗口与会话栏 in a PC session window. */
export type SessionPickerShortcut = 'ctrlAltB' | 'ctrlShiftF11' | 'off';

/** AppStorage and Preferences keys. The first group follows the user to other devices (cloud sync). */
export const SESSION_TOOLBAR_LABELS_KEY: string = 'sessionToolbarLabels';
export const SESSION_RAIL_SIDE_KEY: string = 'sessionRailSide';
export const SESSION_RAIL_AUTO_COLLAPSE_KEY: string = 'sessionRailAutoCollapse';
export const SESSION_RAIL_HANDLE_KEY: string = 'sessionRailHandle';
export const SESSION_TOOLBAR_BUTTONS_KEY: string = 'sessionToolbarButtons';
/** Device-local. */
export const SESSION_RAIL_DRAGGED_SIDE_KEY: string = 'sessionRailDraggedSide';
export const SESSION_PC_EDGE_DWELL_KEY: string = 'sessionPcEdgeDwell';
export const SESSION_PC_HANDLE_KEY: string = 'sessionPcHandle';
export const SESSION_PC_PICKER_SHORTCUT_KEY: string = 'sessionPcPickerShortcut';

export const SESSION_TOOLBAR_SYNCED_KEYS: string[] = [
  SESSION_TOOLBAR_LABELS_KEY, SESSION_RAIL_SIDE_KEY, SESSION_RAIL_AUTO_COLLAPSE_KEY, SESSION_RAIL_HANDLE_KEY,
  SESSION_TOOLBAR_BUTTONS_KEY
];

export const SESSION_RAIL_AUTO_COLLAPSE_CHOICES: number[] = [0, 5, 10, 30];
/** The rail's bar and the PC handle stay bright this long before they rest grey. */
export const SESSION_HANDLE_REST_MS: number = 2500;
/** A drag this far across, in vp, moves a 跟随拖动 rail to the other edge. */
export const SESSION_RAIL_SIDE_DRAG_VP: number = 80;

export function normalizeSessionToolbarLabels(raw: string): SessionToolbarLabels {
  return raw === 'always' || raw === 'icons' ? raw : 'auto';
}

export function normalizeSessionRailSide(raw: string): SessionRailSide {
  return raw === 'left' || raw === 'drag' ? raw : 'right';
}

export function normalizeSessionRailHandle(raw: string): SessionRailHandle {
  return raw === 'bright' || raw === 'hidden' ? raw : 'dim';
}

export function normalizeSessionRailAutoCollapse(seconds: number): number {
  return SESSION_RAIL_AUTO_COLLAPSE_CHOICES.indexOf(seconds) >= 0 ? seconds : 0;
}

export function normalizeSessionEdgeDwell(raw: string): SessionEdgeDwell {
  return raw === 'short' || raw === 'long' ? raw : 'standard';
}

export function normalizeSessionPcHandle(raw: string): SessionPcHandle {
  return raw === 'bright' || raw === 'hidden' ? raw : 'dim';
}

export function normalizeSessionPickerShortcut(raw: string): SessionPickerShortcut {
  return raw === 'ctrlShiftF11' || raw === 'off' ? raw : 'ctrlAltB';
}

export function sessionEdgeDwellMs(dwell: SessionEdgeDwell): number {
  if (dwell === 'short') { return 200; }
  return dwell === 'long' ? 800 : 350;
}

/** The current dwell, as the settings put it in AppStorage. */
export function currentSessionEdgeDwellMs(): number {
  return sessionEdgeDwellMs(normalizeSessionEdgeDwell(AppStorage.get<string>(SESSION_PC_EDGE_DWELL_KEY) ?? ''));
}

/** The edge the rail is on: the fixed choice, or for 跟随拖动 the edge it was last dragged to (right at first). */
export function sessionRailEdge(side: SessionRailSide, draggedSide: string): string {
  if (side === 'drag') { return draggedSide === 'left' ? 'left' : 'right'; }
  return side;
}

/** A 跟随拖动 rail dragged far enough across goes to the other edge; anything else stays. */
export function sessionRailEdgeAfterDrag(side: SessionRailSide, edge: string, offsetX: number): string {
  if (side !== 'drag' || !Number.isFinite(offsetX)) { return edge; }
  if (edge === 'right' && offsetX <= -SESSION_RAIL_SIDE_DRAG_VP) { return 'left'; }
  if (edge === 'left' && offsetX >= SESSION_RAIL_SIDE_DRAG_VP) { return 'right'; }
  return edge;
}

const KEYCODE_B: number = 2018;
const KEYCODE_F11: number = 2100;

/** The key (besides its modifiers) that opens 窗口与会话栏; -1 when the shortcut is off. */
export function sessionPickerKeyCode(shortcut: SessionPickerShortcut): number {
  if (shortcut === 'off') { return -1; }
  return shortcut === 'ctrlShiftF11' ? KEYCODE_F11 : KEYCODE_B;
}

export function sessionPickerChord(shortcut: SessionPickerShortcut, keyCode: number, ctrl: boolean, alt: boolean,
  shift: boolean, win: boolean): boolean {
  if (shortcut === 'off' || keyCode !== sessionPickerKeyCode(shortcut) || !ctrl || win) { return false; }
  return shortcut === 'ctrlShiftF11' ? shift && !alt : alt && !shift;
}

export function sessionPickerShortcutLabel(shortcut: SessionPickerShortcut): string {
  if (shortcut === 'off') { return t('common.session_toolbar.shortcut_off', undefined, '关闭'); }
  return shortcut === 'ctrlShiftF11' ? 'Ctrl+Shift+F11' : 'Ctrl+Alt+B';
}

export function currentSessionPickerShortcut(): SessionPickerShortcut {
  return normalizeSessionPickerShortcut(AppStorage.get<string>(SESSION_PC_PICKER_SHORTCUT_KEY) ?? '');
}

// ---- Buttons: which show and in what order, per protocol, for the rail and the bar together ----

export type SessionToolbarProtocol = 'rdp' | 'rustdesk' | 'vnc' | 'moonlight';
export const SESSION_TOOLBAR_PROTOCOLS: SessionToolbarProtocol[] = ['rdp', 'rustdesk', 'vnc', 'moonlight'];

/** One function of a protocol's toolbar: its id on the phone/Pad rail and on the PC bar ('' where it has none). */
export interface SessionToolbarButtonSpec {
  key: string;
  railId: string;
  barId: string;
  /** Always shown: the way out of the session, and the panel everything else hangs from. */
  locked: boolean;
}

export interface SessionToolbarButtonChoice {
  order: string[];
  hidden: string[];
}

/** Per protocol; a protocol missing here uses its catalog order with nothing hidden. */
export interface SessionToolbarButtonConfig {
  rdp: SessionToolbarButtonChoice;
  rustdesk: SessionToolbarButtonChoice;
  vnc: SessionToolbarButtonChoice;
  moonlight: SessionToolbarButtonChoice;
}

function spec(key: string, railId: string, barId: string, locked: boolean = false): SessionToolbarButtonSpec {
  return { key: key, railId: railId, barId: barId, locked: locked };
}

export function sessionToolbarCatalog(protocol: SessionToolbarProtocol): SessionToolbarButtonSpec[] {
  if (protocol === 'rdp') {
    return [spec('panel', 'panel', '', true), spec('keyboard', 'keyboard', 'rdpKeyboard'),
      spec('shortcuts', '', 'rdpShortcuts'), spec('control', 'control', ''), spec('files', 'files', 'rdpFiles'),
      spec('monitor', '', 'rdpMonitor'), spec('cad', '', 'rdpCad'), spec('refresh', '', 'rdpRefresh'),
      spec('diagnostics', '', 'rdpDiagnostics'), spec('reset', '', 'rdpReset'), spec('screenshot', '', 'rdpScreenshot'),
      spec('disconnect', 'disconnect', '', true)];
  }
  if (protocol === 'rustdesk') {
    return [spec('display', 'display', 'menu:display'), spec('keyboard', 'keyboard', 'menu:keyboard'),
      spec('keyboardMouse', 'keyboardMouse', 'menu:keyboardMouse'), spec('phone', 'phone', 'menu:phone'),
      spec('control', 'control', ''), spec('files', '', 'rdFiles'), spec('diagnostics', '', 'rdDiagnostics'),
      spec('reset', '', 'rdReset'), spec('screenshot', '', 'rdScreenshot'),
      spec('disconnect', 'disconnect', '', true)];
  }
  if (protocol === 'vnc') {
    return [spec('panel', 'panel', '', true), spec('keyboard', 'keyboard', 'keyboard'),
      spec('shortcuts', '', 'shortcuts'), spec('control', 'control', ''), spec('screenshot', '', 'screenshot'),
      spec('display', '', 'display'), spec('wheel', '', 'wheel'), spec('diagnostics', '', 'diagnostics'),
      spec('reset', '', 'reset'),
      spec('disconnect', 'disconnect', '', true)];
  }
  return [spec('panel', 'panel', '', true), spec('keyboard', 'keyboard', 'keyboard'),
    spec('shortcuts', '', 'modifiers'), spec('control', 'control', ''), spec('controller', 'controller', 'controller'),
    spec('resolution', 'resolution', 'resolution'),
    spec('diagnostics', '', 'diagnostics'), spec('reset', '', 'resetCanvas'), spec('screenshot', '', 'screenshot'),
    spec('pip', '', 'pip'), spec('disconnect', 'disconnect', '', true)];
}

export function sessionToolbarButtonLabel(key: string): string {
  if (key === 'panel') { return t('common.session_toolbar.button.panel', undefined, '面板'); }
  if (key === 'keyboard') { return t('common.session_toolbar.button.keyboard', undefined, '键盘'); }
  if (key === 'shortcuts') { return t('common.session_toolbar.button.shortcuts', undefined, '快捷键'); }
  if (key === 'control') { return t('common.session_toolbar.button.control', undefined, '操作方式'); }
  if (key === 'files') { return t('common.session_toolbar.button.files', undefined, '文件'); }
  if (key === 'monitor') { return t('common.session_toolbar.button.monitor', undefined, '显示器切换'); }
  if (key === 'cad') { return 'Ctrl+Alt+Del'; }
  if (key === 'refresh') { return t('common.session_toolbar.button.refresh', undefined, '刷新'); }
  if (key === 'diagnostics') { return t('common.session_toolbar.button.diagnostics', undefined, '性能'); }
  if (key === 'reset') { return t('common.session_toolbar.button.reset', undefined, '复位'); }
  if (key === 'screenshot') { return t('common.session_toolbar.button.screenshot', undefined, '截屏'); }
  if (key === 'disconnect') { return t('common.session_toolbar.button.disconnect', undefined, '断开'); }
  if (key === 'display') { return t('common.session_toolbar.button.display', undefined, '显示'); }
  if (key === 'keyboardMouse') { return t('common.session_toolbar.button.pointer', undefined, '指针'); }
  if (key === 'phone') { return t('common.session_toolbar.button.phone', undefined, '手机'); }
  if (key === 'wheel') { return t('common.session_toolbar.button.wheel', undefined, '滚轮'); }
  if (key === 'controller') { return t('common.session_toolbar.button.controller', undefined, '手柄'); }
  if (key === 'resolution') { return t('common.session_toolbar.button.resolution', undefined, '分辨率'); }
  if (key === 'pip') { return t('common.session_toolbar.button.pip', undefined, '画中画'); }
  return key;
}

/** Where a function shows: 侧栏 · 会话栏, 仅手机与平板, 仅电脑. */
export function sessionToolbarButtonPlaces(item: SessionToolbarButtonSpec): string {
  if (item.railId.length > 0 && item.barId.length > 0) {
    return t('common.session_toolbar.places_both', undefined, '侧栏与电脑会话栏');
  }
  return item.railId.length > 0 ? t('common.session_toolbar.places_rail', undefined, '仅手机与平板侧栏') :
    t('common.session_toolbar.places_bar', undefined, '仅电脑会话栏');
}

function emptyChoice(): SessionToolbarButtonChoice {
  return { order: [], hidden: [] };
}

export function defaultSessionToolbarButtonConfig(): SessionToolbarButtonConfig {
  return { rdp: emptyChoice(), rustdesk: emptyChoice(), vnc: emptyChoice(), moonlight: emptyChoice() };
}

function cleanList(value: Object | undefined | null): string[] {
  const out: string[] = [];
  if (value === undefined || value === null || !Array.isArray(value)) { return out; }
  const items: Object[] = value as Object[];
  for (let i: number = 0; i < items.length && out.length < 64; i++) {
    const item: Object = items[i];
    if (typeof item === 'string' && (item as string).length > 0 && (item as string).length <= 40 &&
      out.indexOf(item as string) < 0) {
      out.push(item as string);
    }
  }
  return out;
}

interface StoredButtonChoice {
  order?: Object;
  hidden?: Object;
}

interface StoredButtonConfig {
  rdp?: StoredButtonChoice;
  rustdesk?: StoredButtonChoice;
  vnc?: StoredButtonChoice;
  moonlight?: StoredButtonChoice;
}

function parseChoice(value: StoredButtonChoice | undefined): SessionToolbarButtonChoice {
  if (value === undefined || value === null) { return emptyChoice(); }
  return { order: cleanList(value.order), hidden: cleanList(value.hidden) };
}

export function parseSessionToolbarButtonConfig(raw: string): SessionToolbarButtonConfig {
  if (raw.length === 0) { return defaultSessionToolbarButtonConfig(); }
  try {
    const value = JSON.parse(raw) as StoredButtonConfig;
    if (value === null || typeof value !== 'object') { return defaultSessionToolbarButtonConfig(); }
    return { rdp: parseChoice(value.rdp), rustdesk: parseChoice(value.rustdesk), vnc: parseChoice(value.vnc),
      moonlight: parseChoice(value.moonlight) };
  } catch (_error) {
    return defaultSessionToolbarButtonConfig();
  }
}

export function encodeSessionToolbarButtonConfig(config: SessionToolbarButtonConfig): string {
  return JSON.stringify(config);
}

export function sessionToolbarChoice(config: SessionToolbarButtonConfig,
  protocol: SessionToolbarProtocol): SessionToolbarButtonChoice {
  if (protocol === 'rdp') { return config.rdp; }
  if (protocol === 'rustdesk') { return config.rustdesk; }
  if (protocol === 'vnc') { return config.vnc; }
  return config.moonlight;
}

export function withSessionToolbarChoice(config: SessionToolbarButtonConfig, protocol: SessionToolbarProtocol,
  choice: SessionToolbarButtonChoice): SessionToolbarButtonConfig {
  const next: SessionToolbarButtonConfig = {
    rdp: config.rdp, rustdesk: config.rustdesk, vnc: config.vnc, moonlight: config.moonlight
  };
  if (protocol === 'rdp') { next.rdp = choice; }
  else if (protocol === 'rustdesk') { next.rustdesk = choice; }
  else if (protocol === 'vnc') { next.vnc = choice; }
  else { next.moonlight = choice; }
  return next;
}

/** The catalog in the user's order: chosen keys first in their order, the rest after in catalog order. */
export function sessionToolbarOrderedCatalog(protocol: SessionToolbarProtocol,
  choice: SessionToolbarButtonChoice): SessionToolbarButtonSpec[] {
  const catalog: SessionToolbarButtonSpec[] = sessionToolbarCatalog(protocol);
  const out: SessionToolbarButtonSpec[] = [];
  for (let i: number = 0; i < choice.order.length; i++) {
    for (let j: number = 0; j < catalog.length; j++) {
      if (catalog[j].key === choice.order[i] && out.indexOf(catalog[j]) < 0) { out.push(catalog[j]); }
    }
  }
  for (let j: number = 0; j < catalog.length; j++) {
    if (out.indexOf(catalog[j]) < 0) { out.push(catalog[j]); }
  }
  return out;
}

export function sessionToolbarButtonHidden(item: SessionToolbarButtonSpec, choice: SessionToolbarButtonChoice): boolean {
  return !item.locked && choice.hidden.indexOf(item.key) >= 0;
}

/**
 * The ids a page is about to show on the rail (`surface` 'rail') or the bar ('bar'), in the order and with the
 * hidden ones taken out as the user chose. Ids the catalog does not know keep their own place.
 */
export function arrangeSessionToolbarIds(protocol: SessionToolbarProtocol, surface: string, ids: string[],
  choice: SessionToolbarButtonChoice): string[] {
  const ordered: SessionToolbarButtonSpec[] = sessionToolbarOrderedCatalog(protocol, choice);
  // Known ids are re-ordered among the places known ids had; ids the catalog does not know keep their own place.
  const slots: boolean[] = [];
  const known: string[] = [];
  const kept: string[] = [];
  for (let i: number = 0; i < ids.length; i++) {
    let found: SessionToolbarButtonSpec | null = null;
    for (let j: number = 0; j < ordered.length; j++) {
      const id: string = surface === 'rail' ? ordered[j].railId : ordered[j].barId;
      if (id === ids[i]) { found = ordered[j]; break; }
    }
    if (found === null) {
      slots.push(false);
      kept.push(ids[i]);
    } else if (!sessionToolbarButtonHidden(found, choice)) {
      slots.push(true);
      known.push(ids[i]);
    }
  }
  known.sort((a: string, b: string): number => rankOf(ordered, surface, a) - rankOf(ordered, surface, b));
  const out: string[] = [];
  let k: number = 0;
  let u: number = 0;
  for (let i: number = 0; i < slots.length; i++) {
    if (slots[i]) { out.push(known[k++]); } else { out.push(kept[u++]); }
  }
  return out;
}

function rankOf(ordered: SessionToolbarButtonSpec[], surface: string, id: string): number {
  for (let j: number = 0; j < ordered.length; j++) {
    if ((surface === 'rail' ? ordered[j].railId : ordered[j].barId) === id) { return j; }
  }
  return ordered.length;
}

/** The current choice for a protocol, as the settings put it in AppStorage. */
export function currentSessionToolbarChoice(protocol: SessionToolbarProtocol): SessionToolbarButtonChoice {
  return sessionToolbarChoice(parseSessionToolbarButtonConfig(AppStorage.get<string>(SESSION_TOOLBAR_BUTTONS_KEY) ?? ''),
    protocol);
}

export interface SessionToolbarIdentified {
  id: string;
}

/** `items` arranged by `arrangeSessionToolbarIds`: the user's order, hidden ones out, unknown ones in their place. */
export function arrangeSessionToolbarItems<T extends SessionToolbarIdentified>(protocol: SessionToolbarProtocol,
  surface: string, items: T[], encodedConfig: string): T[] {
  const choice: SessionToolbarButtonChoice = sessionToolbarChoice(parseSessionToolbarButtonConfig(encodedConfig), protocol);
  if (choice.order.length === 0 && choice.hidden.length === 0) { return items; }
  const ids: string[] = [];
  for (let i: number = 0; i < items.length; i++) { ids.push(items[i].id); }
  const arranged: string[] = arrangeSessionToolbarIds(protocol, surface, ids, choice);
  const out: T[] = [];
  for (let i: number = 0; i < arranged.length; i++) {
    for (let j: number = 0; j < items.length; j++) {
      if (items[j].id === arranged[i]) { out.push(items[j]); break; }
    }
  }
  return out;
}
