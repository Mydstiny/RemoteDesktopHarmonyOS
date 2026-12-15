import { t } from '../../i18n/I18nService';

/**
 * SshShortcutPolicy — the one place that decides what a key means on the SSH page: an app action, terminal input, the
 * input method, or nothing. Pure and platform-free (key codes are the HarmonyOS numbers), so every row of the shortcut
 * matrix is a test. The page only turns events into SshKeyInput and runs the decision.
 *
 * Default keys follow the desktop-terminal convention: Ctrl+Shift+letter belongs to the app, Ctrl+letter, Alt+letter
 * and the function keys belong to the program on the other side.
 */

export type SshShortcutGroup = 'terminal' | 'tabs' | 'panes' | 'view' | 'tools' | 'session';

export interface SshKeyChord {
  code: number;
  ctrl: boolean;
  alt: boolean;
  shift: boolean;
  meta: boolean;
}

export interface SshShortcutDefinition {
  id: string;
  group: SshShortcutGroup;
  /** Canonical chords, the first one is the one menus show. */
  defaults: Array<string>;
  /** Holding the key repeats the action. */
  repeatable: boolean;
  /** On the alternate screen (vim, less, htop) the key goes to the program instead. */
  yieldsToFullScreen: boolean;
}

/** Chords per action id; an empty list means the action has no key. */
export type SshShortcutBindings = Map<string, Array<string>>;

export interface SshShortcutSettings {
  version: number;
  /** Only the actions whose keys differ from the defaults. */
  overrides: Array<SshShortcutOverride>;
  /** Ctrl+C copies while text is selected; otherwise it is the interrupt. */
  smartCopy: boolean;
  /** Ctrl+V pastes at a shell prompt; inside a full-screen program it stays ^V. */
  smartPaste: boolean;
}

export interface SshShortcutOverride {
  id: string;
  chords: Array<string>;
}

/** Where the event came from. `capture` is the native interceptor, which bypasses ArkUI and the input method. */
export type SshKeySource = 'hardware' | 'capture' | 'ime';

export interface SshKeyInput {
  code: number;
  ctrl: boolean;
  alt: boolean;
  shift: boolean;
  meta: boolean;
  repeat: boolean;
  source: SshKeySource;
  /** The event has not been offered to the input method yet (onKeyPreIme). */
  imeStage: boolean;
}

export interface SshKeyContext {
  modalOpen: boolean;
  searchOpen: boolean;
  terminalFocused: boolean;
  connected: boolean;
  /** The input method holds an unfinished composition: every key belongs to it. */
  composing: boolean;
  /** 「输入法输入」 is on: text keys go through the input method. */
  imeMode: boolean;
  fullScreenProgram: boolean;
  hasSelection: boolean;
  searchAvailable: boolean;
  paletteAvailable: boolean;
  paneWorkspace: boolean;
  paneCount: number;
  tabCount: number;
  fullscreenAvailable: boolean;
  fileTransferAvailable: boolean;
  snippetsAvailable: boolean;
  appearanceAvailable: boolean;
  /** Profile option: the old plain Ctrl+F/J/T/W, Alt+digit and F6 keys also work while the terminal has focus. */
  legacyCapture: boolean;
  smartCopy: boolean;
  smartPaste: boolean;
}

export type SshKeyDecisionKind = 'action' | 'terminal' | 'swallow' | 'pass';

export interface SshKeyDecision {
  kind: SshKeyDecisionKind;
  actionId: string;
  /** For tab.select: the zero-based tab. */
  tabIndex: number;
  /** For a swallowed app key: why nothing happened, to tell the user. */
  reason: string;
}

export type SshShortcutConflictLevel = 'none' | 'invalid' | 'action' | 'system' | 'terminal';

export interface SshShortcutConflict {
  level: SshShortcutConflictLevel;
  /** For level `action`: the action that has the chord now. */
  ownerId: string;
  message: string;
}

export const SSH_SHORTCUT_SETTINGS_VERSION: number = 1;
export const SSH_SHORTCUT_MAX_CHORDS: number = 3;
export const SSH_SHORTCUT_TAB_SELECT: string = 'tab.select';

// HarmonyOS key codes (inputKeyCode.d.ts).
const CODE_0: number = 2000;
const CODE_UP: number = 2012;
const CODE_DOWN: number = 2013;
const CODE_LEFT: number = 2014;
const CODE_RIGHT: number = 2015;
const CODE_A: number = 2017;
const CODE_Z: number = 2042;
const CODE_TAB: number = 2049;
const CODE_SPACE: number = 2050;
const CODE_ENTER: number = 2054;
const CODE_PAGE_UP: number = 2068;
const CODE_PAGE_DOWN: number = 2069;
const CODE_ESCAPE: number = 2070;
const CODE_FORWARD_DEL: number = 2071;
const CODE_INSERT: number = 2083;
const CODE_F1: number = 2090;
const CODE_F12: number = 2101;
const CODE_NUMPAD_0: number = 2103;
const CODE_NUMPAD_9: number = 2112;
const CODE_NUMPAD_SUBTRACT: number = 2115;
const CODE_NUMPAD_ADD: number = 2116;
const CODE_NUMPAD_ENTER: number = 2119;
const CODE_EQUALS: number = 2058;
const CODE_MINUS: number = 2057;

interface SshKeyName {
  code: number;
  name: string;
  /** What a key cap shows; empty means the name itself. */
  label: string;
}

const KEY_NAMES: Array<SshKeyName> = [
  { code: CODE_UP, name: 'Up', label: '↑' }, { code: CODE_DOWN, name: 'Down', label: '↓' },
  { code: CODE_LEFT, name: 'Left', label: '←' }, { code: CODE_RIGHT, name: 'Right', label: '→' },
  { code: 2043, name: 'Comma', label: ',' }, { code: 2044, name: 'Period', label: '.' },
  { code: CODE_TAB, name: 'Tab', label: '' }, { code: CODE_SPACE, name: 'Space', label: '' },
  { code: CODE_ENTER, name: 'Enter', label: '' }, { code: 2055, name: 'Backspace', label: '⌫' },
  { code: 2056, name: 'Backquote', label: '`' }, { code: CODE_MINUS, name: 'Minus', label: '-' },
  { code: CODE_EQUALS, name: 'Equal', label: '=' }, { code: 2059, name: 'BracketLeft', label: '[' },
  { code: 2060, name: 'BracketRight', label: ']' }, { code: 2061, name: 'Backslash', label: '\\' },
  { code: 2062, name: 'Semicolon', label: ';' }, { code: 2063, name: 'Quote', label: '\'' },
  { code: 2064, name: 'Slash', label: '/' }, { code: CODE_PAGE_UP, name: 'PageUp', label: 'PgUp' },
  { code: CODE_PAGE_DOWN, name: 'PageDown', label: 'PgDn' }, { code: CODE_ESCAPE, name: 'Escape', label: 'Esc' },
  { code: CODE_FORWARD_DEL, name: 'Delete', label: 'Del' }, { code: 2081, name: 'Home', label: '' },
  { code: 2082, name: 'End', label: '' }, { code: CODE_INSERT, name: 'Insert', label: 'Ins' }
];

export function sshKeyName(code: number): string {
  if (code >= CODE_A && code <= CODE_Z) { return String.fromCharCode(65 + code - CODE_A); }
  if (code >= CODE_0 && code <= CODE_0 + 9) { return String.fromCharCode(48 + code - CODE_0); }
  if (code >= CODE_F1 && code <= CODE_F12) { return 'F' + (code - CODE_F1 + 1).toString(); }
  for (let index: number = 0; index < KEY_NAMES.length; index++) {
    if (KEY_NAMES[index].code === code) { return KEY_NAMES[index].name; }
  }
  return '';
}

function keyCodeForName(name: string): number {
  if (name.length === 1) {
    const unit: number = name.charCodeAt(0);
    if (unit >= 65 && unit <= 90) { return CODE_A + unit - 65; }
    if (unit >= 48 && unit <= 57) { return CODE_0 + unit - 48; }
  }
  if (/^F([1-9]|1[0-2])$/.test(name)) { return CODE_F1 + Number(name.substring(1)) - 1; }
  for (let index: number = 0; index < KEY_NAMES.length; index++) {
    if (KEY_NAMES[index].name === name) { return KEY_NAMES[index].code; }
  }
  return -1;
}

function keyLabelForName(name: string): string {
  for (let index: number = 0; index < KEY_NAMES.length; index++) {
    if (KEY_NAMES[index].name === name) {
      return KEY_NAMES[index].label.length > 0 ? KEY_NAMES[index].label : name;
    }
  }
  return name;
}

export function isSshModifierKeyCode(code: number): boolean {
  return (code >= 2045 && code <= 2048) || code === 2072 || code === 2073 || (code >= 2074 && code <= 2078) ||
    code === 2102 || code === 0;
}

/** A key that types a character: letters, digits, punctuation, Space and the keypad's characters. */
export function isSshTextKeyCode(code: number): boolean {
  return (code >= CODE_0 && code <= CODE_0 + 9) || (code >= CODE_A && code <= 2044) || code === CODE_SPACE ||
    (code >= 2056 && code <= 2066) || (code >= CODE_NUMPAD_0 && code <= 2118) ||
    (code >= 2120 && code <= 2122);
}

/**
 * On the input-method path these reach the terminal through the hidden editor (insert, delete, submit). Every other
 * unmodified key types nothing: once the input method has passed on it, it is terminal input like any other, and
 * leaving Tab or Esc to the page would move the focus out of the terminal.
 */
export function sshKeyBelongsToTextInput(code: number, shift: boolean = false): boolean {
  // The editor does not submit on Shift+Enter, so it would be lost there.
  if (shift && (code === CODE_ENTER || code === CODE_NUMPAD_ENTER)) { return false; }
  return isSshTextKeyCode(code) || isSshModifierKeyCode(code) || code === CODE_ENTER || code === CODE_NUMPAD_ENTER ||
    code === 2055;
}

/** With a modifier the keypad's keys are the main block's: Ctrl+keypad plus is Ctrl+=. */
function chordKeyCode(code: number): number {
  if (code >= CODE_NUMPAD_0 && code <= CODE_NUMPAD_9) { return CODE_0 + code - CODE_NUMPAD_0; }
  if (code === CODE_NUMPAD_ADD) { return CODE_EQUALS; }
  if (code === CODE_NUMPAD_SUBTRACT) { return CODE_MINUS; }
  if (code === CODE_NUMPAD_ENTER) { return CODE_ENTER; }
  return code;
}

export function formatSshChord(chord: SshKeyChord): string {
  const name: string = sshKeyName(chordKeyCode(chord.code));
  if (name.length === 0) { return ''; }
  return (chord.ctrl ? 'Ctrl+' : '') + (chord.alt ? 'Alt+' : '') + (chord.shift ? 'Shift+' : '') +
    (chord.meta ? 'Meta+' : '') + name;
}

/** Canonical form of a stored chord, or '' when it is not one. */
export function normalizeSshChord(value: string): string {
  const parsed: SshKeyChord | null = parseSshChord(value);
  return parsed === null ? '' : formatSshChord(parsed);
}

export function parseSshChord(value: string): SshKeyChord | null {
  if (typeof value !== 'string' || value.length === 0 || value.length > 48) { return null; }
  const parts: Array<string> = value.split('+');
  const result: SshKeyChord = { code: -1, ctrl: false, alt: false, shift: false, meta: false };
  for (let index: number = 0; index < parts.length; index++) {
    const part: string = parts[index];
    if (index === parts.length - 1) { result.code = keyCodeForName(part); }
    else if (part === 'Ctrl') { result.ctrl = true; }
    else if (part === 'Alt') { result.alt = true; }
    else if (part === 'Shift') { result.shift = true; }
    else if (part === 'Meta') { result.meta = true; }
    else { return null; }
  }
  return result.code >= 0 ? result : null;
}

/** Key caps for display, e.g. ['Ctrl', 'Shift', 'F']. */
export function sshChordCaps(value: string): Array<string> {
  const parts: Array<string> = value.length === 0 ? [] : value.split('+');
  return parts.map((part: string, index: number): string =>
    index === parts.length - 1 ? keyLabelForName(part) : part);
}

export function sshChordLabel(value: string): string {
  return sshChordCaps(value).join('+');
}

function define(id: string, group: SshShortcutGroup, defaults: Array<string>, repeatable: boolean = false,
  yieldsToFullScreen: boolean = false): SshShortcutDefinition {
  return { id, group, defaults, repeatable, yieldsToFullScreen };
}

export const SSH_SHORTCUT_DEFINITIONS: Array<SshShortcutDefinition> = [
  define('clipboard.copy', 'terminal', ['Ctrl+Shift+C', 'Ctrl+Insert', 'Meta+C']),
  define('clipboard.paste', 'terminal', ['Ctrl+Shift+V', 'Shift+Insert', 'Meta+V']),
  define('clipboard.copyAll', 'terminal', ['Ctrl+Shift+A']),
  define('search.open', 'terminal', ['Ctrl+Shift+F']),
  define('terminal.clear', 'terminal', ['Ctrl+Shift+K']),
  define('scroll.pageUp', 'terminal', ['Shift+PageUp'], true, true),
  define('scroll.pageDown', 'terminal', ['Shift+PageDown'], true, true),
  define('scroll.lineUp', 'terminal', ['Ctrl+Shift+Up'], true, true),
  define('scroll.lineDown', 'terminal', ['Ctrl+Shift+Down'], true, true),
  define('scroll.top', 'terminal', ['Ctrl+Shift+Home'], false, true),
  define('scroll.bottom', 'terminal', ['Ctrl+Shift+End'], false, true),
  define('input.imeMode', 'terminal', ['Ctrl+Shift+Space']),
  define('tab.new', 'tabs', ['Ctrl+Shift+T']),
  define('tab.close', 'tabs', ['Ctrl+Shift+W']),
  define('tab.next', 'tabs', ['Ctrl+Tab', 'Ctrl+Shift+PageDown'], true),
  define('tab.previous', 'tabs', ['Ctrl+Shift+Tab', 'Ctrl+Shift+PageUp'], true),
  define(SSH_SHORTCUT_TAB_SELECT, 'tabs', []),
  define('pane.splitRight', 'panes', ['Ctrl+Shift+D']),
  define('pane.splitDown', 'panes', ['Ctrl+Shift+E']),
  define('pane.next', 'panes', ['Ctrl+Shift+BracketRight'], true),
  define('pane.previous', 'panes', ['Ctrl+Shift+BracketLeft'], true),
  define('pane.maximize', 'panes', ['Ctrl+Shift+Enter']),
  define('pane.merge', 'panes', []),
  define('pane.grow', 'panes', ['Ctrl+Alt+Right'], true),
  define('pane.shrink', 'panes', ['Ctrl+Alt+Left'], true),
  define('font.increase', 'view', ['Ctrl+Equal', 'Ctrl+Shift+Equal'], true),
  define('font.decrease', 'view', ['Ctrl+Minus'], true),
  define('font.reset', 'view', ['Ctrl+0']),
  define('view.fullscreen', 'view', ['F11']),
  define('view.sidebar', 'view', ['Ctrl+Shift+B']),
  define('view.inspector', 'view', ['Ctrl+Shift+I']),
  define('view.appearance', 'view', ['Ctrl+Comma']),
  define('focus.next', 'view', ['Ctrl+F6'], true),
  define('focus.previous', 'view', ['Ctrl+Shift+F6'], true),
  define('palette.open', 'tools', ['Ctrl+Shift+P']),
  define('shortcuts.open', 'tools', ['Ctrl+Shift+Slash']),
  define('tools.snippets', 'tools', ['Ctrl+Shift+H']),
  define('tools.sftp', 'tools', ['Ctrl+Shift+S']),
  define('tools.transfers', 'tools', ['Ctrl+Shift+Y']),
  define('tools.forwarding', 'tools', ['Ctrl+Shift+L']),
  define('session.reconnect', 'session', ['Ctrl+Shift+R']),
  define('session.quit', 'session', ['Ctrl+Shift+Q'])
];

export function sshShortcutDefinition(id: string): SshShortcutDefinition | null {
  for (let index: number = 0; index < SSH_SHORTCUT_DEFINITIONS.length; index++) {
    if (SSH_SHORTCUT_DEFINITIONS[index].id === id) { return SSH_SHORTCUT_DEFINITIONS[index]; }
  }
  return null;
}

export function sshShortcutTitle(id: string): string {
  switch (id) {
    case 'clipboard.copy': return t('ssh.shortcut.copy', undefined, '复制选中内容');
    case 'clipboard.paste': return t('ssh.shortcut.paste', undefined, '粘贴');
    case 'clipboard.copyAll': return t('ssh.shortcut.copy_all', undefined, '全选并复制');
    case 'search.open': return t('ssh.shortcut.search', undefined, '搜索终端内容');
    case 'terminal.clear': return t('ssh.shortcut.clear', undefined, '清空屏幕与回滚');
    case 'scroll.pageUp': return t('ssh.shortcut.page_up', undefined, '向上翻一页');
    case 'scroll.pageDown': return t('ssh.shortcut.page_down', undefined, '向下翻一页');
    case 'scroll.lineUp': return t('ssh.shortcut.line_up', undefined, '向上滚一行');
    case 'scroll.lineDown': return t('ssh.shortcut.line_down', undefined, '向下滚一行');
    case 'scroll.top': return t('ssh.shortcut.scroll_top', undefined, '滚到最早的内容');
    case 'scroll.bottom': return t('ssh.shortcut.scroll_bottom', undefined, '滚到最新的内容');
    case 'input.imeMode': return t('ssh.shortcut.ime_mode', undefined, '切换输入法输入');
    case 'tab.new': return t('ssh.shortcut.tab_new', undefined, '新建会话');
    case 'tab.close': return t('ssh.shortcut.tab_close', undefined, '关闭当前标签');
    case 'tab.next': return t('ssh.shortcut.tab_next', undefined, '下一个标签');
    case 'tab.previous': return t('ssh.shortcut.tab_previous', undefined, '上一个标签');
    case SSH_SHORTCUT_TAB_SELECT: return t('ssh.shortcut.tab_select', undefined, '切换到第 1–9 个标签');
    case 'pane.splitRight': return t('ssh.shortcut.split_right', undefined, '向右分屏');
    case 'pane.splitDown': return t('ssh.shortcut.split_down', undefined, '向下分屏');
    case 'pane.next': return t('ssh.shortcut.pane_next', undefined, '下一个分屏');
    case 'pane.previous': return t('ssh.shortcut.pane_previous', undefined, '上一个分屏');
    case 'pane.maximize': return t('ssh.shortcut.pane_maximize', undefined, '放大或还原当前分屏');
    case 'pane.merge': return t('ssh.shortcut.pane_merge', undefined, '合并当前分屏');
    case 'pane.grow': return t('ssh.shortcut.pane_grow', undefined, '加大当前分屏');
    case 'pane.shrink': return t('ssh.shortcut.pane_shrink', undefined, '缩小当前分屏');
    case 'font.increase': return t('ssh.shortcut.font_increase', undefined, '放大字号');
    case 'font.decrease': return t('ssh.shortcut.font_decrease', undefined, '缩小字号');
    case 'font.reset': return t('ssh.shortcut.font_reset', undefined, '恢复默认字号');
    case 'view.fullscreen': return t('ssh.shortcut.fullscreen', undefined, '全屏');
    case 'view.sidebar': return t('ssh.shortcut.sidebar', undefined, '显示或收起侧栏');
    case 'view.inspector': return t('ssh.shortcut.inspector', undefined, '显示或收起会话详情');
    case 'view.appearance': return t('ssh.shortcut.appearance', undefined, '终端外观');
    case 'focus.next': return t('ssh.shortcut.focus_next', undefined, '焦点移到下一个区域');
    case 'focus.previous': return t('ssh.shortcut.focus_previous', undefined, '焦点移到上一个区域');
    case 'palette.open': return t('ssh.shortcut.palette', undefined, '命令面板');
    case 'shortcuts.open': return t('ssh.shortcut.help', undefined, '快捷键一览');
    case 'tools.snippets': return t('ssh.shortcut.snippets', undefined, '常用命令');
    case 'tools.sftp': return t('ssh.shortcut.sftp', undefined, '文件传输');
    case 'tools.transfers': return t('ssh.shortcut.transfers', undefined, '传输中心');
    case 'tools.forwarding': return t('ssh.shortcut.forwarding', undefined, '端口转发');
    case 'session.reconnect': return t('ssh.shortcut.reconnect', undefined, '重新连接');
    case 'session.quit': return t('ssh.shortcut.quit', undefined, '断开并返回');
    default: return id;
  }
}

export function sshShortcutGroupTitle(group: SshShortcutGroup): string {
  switch (group) {
    case 'terminal': return t('ssh.shortcut.group_terminal', undefined, '终端');
    case 'tabs': return t('ssh.shortcut.group_tabs', undefined, '标签');
    case 'panes': return t('ssh.shortcut.group_panes', undefined, '分屏');
    case 'view': return t('ssh.shortcut.group_view', undefined, '显示');
    case 'tools': return t('ssh.shortcut.group_tools', undefined, '工具');
    default: return t('ssh.shortcut.group_session', undefined, '会话');
  }
}

export function defaultSshShortcutSettings(): SshShortcutSettings {
  return { version: SSH_SHORTCUT_SETTINGS_VERSION, overrides: [], smartCopy: true, smartPaste: true };
}

/** Anything unreadable falls back to the defaults, one damaged entry does not take the others with it. */
export function decodeSshShortcutSettings(encoded: string): SshShortcutSettings {
  const result: SshShortcutSettings = defaultSshShortcutSettings();
  if (encoded.length === 0 || encoded.length > 16384) { return result; }
  try {
    const record: Record<string, Object> = JSON.parse(encoded) as Record<string, Object>;
    if (record['smartCopy'] === false) { result.smartCopy = false; }
    if (record['smartPaste'] === false) { result.smartPaste = false; }
    const overrides: Object = record['overrides'];
    if (!Array.isArray(overrides)) { return result; }
    const list: Array<Object> = overrides as Array<Object>;
    const seen: Set<string> = new Set<string>();
    for (let index: number = 0; index < list.length; index++) {
      const entry: Record<string, Object> = list[index] as Record<string, Object>;
      const id: string = entry !== null && typeof entry === 'object' && typeof entry['id'] === 'string' ?
        entry['id'] as string : '';
      if (sshShortcutDefinition(id) === null || seen.has(id) || !Array.isArray(entry['chords'])) { continue; }
      const chords: Array<string> = [];
      (entry['chords'] as Array<Object>).forEach((value: Object): void => {
        const chord: string = typeof value === 'string' ? normalizeSshChord(value as string) : '';
        if (chord.length > 0 && chords.indexOf(chord) < 0 && chords.length < SSH_SHORTCUT_MAX_CHORDS) {
          chords.push(chord);
        }
      });
      seen.add(id);
      result.overrides.push({ id, chords });
    }
  } catch (_err) {
    return defaultSshShortcutSettings();
  }
  return result;
}

export function encodeSshShortcutSettings(settings: SshShortcutSettings): string {
  return JSON.stringify(settings);
}

export function resolveSshShortcutBindings(settings: SshShortcutSettings): SshShortcutBindings {
  const result: SshShortcutBindings = new Map<string, Array<string>>();
  SSH_SHORTCUT_DEFINITIONS.forEach((definition: SshShortcutDefinition): void => {
    result.set(definition.id, definition.defaults.slice());
  });
  settings.overrides.forEach((override: SshShortcutOverride): void => {
    result.set(override.id, override.chords.slice());
  });
  // A key the user gave to one action no longer triggers the default it was taken from.
  settings.overrides.forEach((override: SshShortcutOverride): void => {
    override.chords.forEach((chord: string): void => {
      result.forEach((chords: Array<string>, id: string): void => {
        if (id === override.id || isSshShortcutOverridden(settings, id)) { return; }
        const at: number = chords.indexOf(chord);
        if (at >= 0) { chords.splice(at, 1); }
      });
    });
  });
  return result;
}

export function isSshShortcutOverridden(settings: SshShortcutSettings, id: string): boolean {
  return settings.overrides.some((override: SshShortcutOverride): boolean => override.id === id);
}

export function sshShortcutOwner(bindings: SshShortcutBindings, chord: string): string {
  if (chord.length === 0) { return ''; }
  let owner: string = '';
  bindings.forEach((chords: Array<string>, id: string): void => {
    if (owner.length === 0 && chords.indexOf(chord) >= 0) { owner = id; }
  });
  return owner;
}

/** The key a menu shows beside an action, '' when it has none. */
export function sshShortcutPrimaryLabel(bindings: SshShortcutBindings, id: string): string {
  if (id === SSH_SHORTCUT_TAB_SELECT) { return 'Ctrl+Alt+1–9'; }
  const chords: Array<string> | undefined = bindings.get(id);
  return chords === undefined || chords.length === 0 ? '' : sshChordLabel(chords[0]);
}

/** Replace one action's keys. Taking a key from another action removes it there. */
export function withSshShortcutChords(settings: SshShortcutSettings, id: string,
  chords: Array<string>): SshShortcutSettings {
  if (sshShortcutDefinition(id) === null || id === SSH_SHORTCUT_TAB_SELECT) { return settings; }
  const next: SshShortcutSettings = {
    version: SSH_SHORTCUT_SETTINGS_VERSION, overrides: [],
    smartCopy: settings.smartCopy, smartPaste: settings.smartPaste
  };
  const bindings: SshShortcutBindings = resolveSshShortcutBindings(settings);
  const clean: Array<string> = [];
  chords.forEach((value: string): void => {
    const chord: string = normalizeSshChord(value);
    if (chord.length > 0 && clean.indexOf(chord) < 0 && clean.length < SSH_SHORTCUT_MAX_CHORDS) { clean.push(chord); }
  });
  bindings.set(id, clean);
  SSH_SHORTCUT_DEFINITIONS.forEach((definition: SshShortcutDefinition): void => {
    const current: Array<string> = (bindings.get(definition.id) ?? []).filter((chord: string): boolean =>
      definition.id === id || clean.indexOf(chord) < 0);
    if (current.join(' ') !== definition.defaults.join(' ')) {
      next.overrides.push({ id: definition.id, chords: current });
    }
  });
  return next;
}

/** Back to the default keys; a default another action took in the meantime stays with it. */
export function withoutSshShortcutOverride(settings: SshShortcutSettings, id: string): SshShortcutSettings {
  const definition: SshShortcutDefinition | null = sshShortcutDefinition(id);
  if (definition === null) { return settings; }
  return {
    version: SSH_SHORTCUT_SETTINGS_VERSION,
    overrides: settings.overrides.filter((override: SshShortcutOverride): boolean => override.id !== id),
    smartCopy: settings.smartCopy,
    smartPaste: settings.smartPaste
  };
}

const SYSTEM_CHORDS: Array<string> = [
  'Alt+Tab', 'Alt+Shift+Tab', 'Alt+F4', 'Alt+Shift+F4', 'Ctrl+Shift+Escape', 'Ctrl+Alt+Delete'
];

/** What giving `chord` to `actionId` would cost. `invalid` cannot be saved; the others are the user's call. */
export function findSshShortcutConflict(bindings: SshShortcutBindings, actionId: string,
  chordText: string): SshShortcutConflict {
  const chord: SshKeyChord | null = parseSshChord(chordText);
  if (chord === null) {
    return { level: 'invalid', ownerId: '', message: t('ssh.shortcut.conflict_unknown', undefined, '这个按键不能用作快捷键') };
  }
  const canonical: string = formatSshChord(chord);
  const functionKey: boolean = chord.code >= CODE_F1 && chord.code <= CODE_F12;
  const modified: boolean = chord.ctrl || chord.alt || chord.meta;
  const shiftOnly: boolean = chord.shift && !modified;
  const shiftNavigation: boolean = shiftOnly &&
    (chord.code === CODE_PAGE_UP || chord.code === CODE_PAGE_DOWN || chord.code === CODE_INSERT);
  if (!modified && !functionKey && !shiftNavigation) {
    return { level: 'invalid', ownerId: '', message: t('ssh.shortcut.conflict_plain', undefined, '请加上 Ctrl、Alt 等修饰键，否则会影响打字') };
  }
  if (chord.ctrl && chord.alt && !chord.shift && chord.code >= CODE_0 + 1 && chord.code <= CODE_0 + 9) {
    return { level: 'invalid', ownerId: '', message: t('ssh.shortcut.conflict_tabs', undefined, 'Ctrl+Alt+数字 固定用于切换标签') };
  }
  const owner: string = sshShortcutOwner(bindings, canonical);
  if (owner.length > 0 && owner !== actionId) {
    return { level: 'action', ownerId: owner,
      message: t('ssh.shortcut.conflict_action', undefined, '已用于「') + sshShortcutTitle(owner) +
        t('ssh.shortcut.conflict_action_tail', undefined, '」，保存后会改给当前动作') };
  }
  if (chord.meta || SYSTEM_CHORDS.indexOf(canonical) >= 0) {
    return { level: 'system', ownerId: '', message: t('ssh.shortcut.conflict_system', undefined, '鸿蒙系统可能先用掉这个组合，按下时应用收不到') };
  }
  const controlByte: boolean = chord.ctrl && !chord.alt && !chord.shift &&
    ((chord.code >= CODE_A && chord.code <= CODE_Z) || chord.code === CODE_SPACE ||
      (chord.code >= 2059 && chord.code <= 2061) || chord.code === 2064);
  if (controlByte || functionKey && !modified || chord.alt && !chord.ctrl && !chord.meta) {
    return { level: 'terminal', ownerId: '', message: t('ssh.shortcut.conflict_terminal', undefined, '终端里的程序将收不到这个按键') };
  }
  return { level: 'none', ownerId: '', message: '' };
}

/** Every two actions that share a key, so a damaged or hand-edited setting is reported instead of silently losing one. */
export function sshShortcutDuplicates(bindings: SshShortcutBindings): Array<string> {
  const seen: Map<string, string> = new Map<string, string>();
  const result: Array<string> = [];
  bindings.forEach((chords: Array<string>, id: string): void => {
    chords.forEach((chord: string): void => {
      if (seen.has(chord) && seen.get(chord) !== id) { result.push(chord); }
      else { seen.set(chord, id); }
    });
  });
  return result;
}

/** '' when the action can run now, else what to tell the user. */
export function sshShortcutBlockedReason(id: string, context: SshKeyContext): string {
  switch (id) {
    case 'clipboard.copy':
    case 'clipboard.copyAll':
    case 'terminal.clear':
    case 'scroll.pageUp':
    case 'scroll.pageDown':
    case 'scroll.lineUp':
    case 'scroll.lineDown':
    case 'scroll.top':
    case 'scroll.bottom':
    case 'input.imeMode':
      return context.terminalFocused || context.connected ? '' : t('ssh.shortcut.need_session', undefined, '没有打开的终端');
    case 'clipboard.paste':
    case 'tools.forwarding':
      return context.connected ? '' : t('ssh.shortcut.need_connection', undefined, '连接完成后才能使用');
    case 'tools.sftp':
      return context.fileTransferAvailable ? '' : t('ssh.shortcut.need_connection', undefined, '连接完成后才能使用');
    case 'search.open':
      return context.searchAvailable ? '' : t('ssh.shortcut.need_session', undefined, '没有打开的终端');
    case 'palette.open':
      return context.paletteAvailable ? '' : t('ssh.shortcut.unavailable', undefined, '当前不可用');
    case 'tools.snippets':
      return context.snippetsAvailable ? '' : t('ssh.shortcut.unavailable', undefined, '当前不可用');
    case 'view.appearance':
      return context.appearanceAvailable ? '' : t('ssh.shortcut.unavailable', undefined, '当前不可用');
    case 'tab.next':
    case 'tab.previous':
      return context.tabCount > 1 ? '' : t('ssh.shortcut.single_tab', undefined, '只有一个标签');
    case 'tab.close':
      return context.tabCount > 0 ? '' : t('ssh.shortcut.need_session', undefined, '没有打开的终端');
    case 'pane.splitRight':
    case 'pane.splitDown':
    case 'view.sidebar':
    case 'view.inspector':
    case 'focus.next':
    case 'focus.previous':
      return context.paneWorkspace ? '' : t('ssh.shortcut.desktop_only', undefined, '仅在电脑的分屏工作区可用');
    case 'pane.next':
    case 'pane.previous':
    case 'pane.maximize':
    case 'pane.merge':
    case 'pane.grow':
    case 'pane.shrink':
      if (!context.paneWorkspace) { return t('ssh.shortcut.desktop_only', undefined, '仅在电脑的分屏工作区可用'); }
      return context.paneCount > 1 ? '' : t('ssh.shortcut.single_pane', undefined, '当前没有分屏');
    case 'view.fullscreen':
      return context.fullscreenAvailable ? '' : t('ssh.shortcut.window_only', undefined, '仅独立窗口支持全屏');
    default:
      return '';
  }
}

function decide(kind: SshKeyDecisionKind, actionId: string = '', tabIndex: number = -1,
  reason: string = ''): SshKeyDecision {
  return { kind, actionId, tabIndex, reason };
}

function runAction(id: string, input: SshKeyInput, context: SshKeyContext, tabIndex: number = -1): SshKeyDecision {
  const definition: SshShortcutDefinition | null = sshShortcutDefinition(id);
  if (definition !== null && definition.yieldsToFullScreen && context.fullScreenProgram) { return decide('terminal'); }
  if (id === 'view.fullscreen' && !context.fullscreenAvailable) { return decide('terminal'); }
  // A held key must not open a sheet twice or close tab after tab.
  if (input.repeat && (definition === null || !definition.repeatable)) { return decide('swallow'); }
  const reason: string = sshShortcutBlockedReason(id, context);
  // The app's own key never falls through: Ctrl+Shift+D would reach the shell as ^D and log out.
  if (reason.length > 0) { return decide('swallow', id, -1, reason); }
  return decide('action', id, tabIndex);
}

function legacyAction(input: SshKeyInput, context: SshKeyContext): SshKeyDecision | null {
  if (context.terminalFocused && !context.legacyCapture) { return null; }
  const primary: boolean = (input.ctrl || input.meta) && !input.alt && !input.shift;
  if (primary && input.code === CODE_A + 5) { return runAction('search.open', input, context); }
  if (primary && input.code === CODE_A + 9) { return runAction('palette.open', input, context); }
  if (primary && input.code === CODE_A + 19) { return runAction('tab.new', input, context); }
  if (primary && input.code === CODE_A + 22) { return runAction('tab.close', input, context); }
  if (input.alt && !input.ctrl && !input.meta && !input.shift &&
    input.code >= CODE_0 + 1 && input.code <= CODE_0 + 9 && input.code - CODE_0 <= context.tabCount) {
    return input.repeat ? decide('swallow') : decide('action', SSH_SHORTCUT_TAB_SELECT, input.code - CODE_0 - 1);
  }
  if (input.code === CODE_F1 + 5 && !input.ctrl && !input.alt && !input.meta && context.paneWorkspace) {
    return runAction(input.shift ? 'focus.previous' : 'focus.next', input, context);
  }
  return null;
}

/**
 * In 「输入法输入」 the input method sees unmodified keys first (its candidate window needs Enter, Backspace, Esc and the
 * arrows too) and Ctrl+Space, its Chinese/English switch. What it leaves comes back at the second stage, where keys
 * that type nothing go to the terminal and text goes into the hidden editor.
 */
function imeOwnsKey(input: SshKeyInput): boolean {
  if (input.code === CODE_SPACE && input.ctrl && !input.alt && !input.shift) { return true; }
  if (input.ctrl || input.alt) { return false; }
  return input.imeStage || isSshTextKeyCode(input.code);
}

/**
 * What one key press means. Order: local editors and sheets, an unfinished composition, the app's keys, the smart
 * clipboard, Meta (a terminal has none, so it never types a letter), the input method, the terminal.
 */
export function routeSshKey(input: SshKeyInput, context: SshKeyContext,
  bindings: SshShortcutBindings): SshKeyDecision {
  if (context.modalOpen) { return decide('pass'); }
  if (isSshModifierKeyCode(input.code)) { return decide('pass'); }
  if (context.searchOpen) { return routeSshSearchKey(input, context, bindings); }
  if (context.composing && input.source !== 'capture') { return decide('pass'); }
  const chord: string = formatSshChord({ code: input.code, ctrl: input.ctrl, alt: input.alt, shift: input.shift,
    meta: input.meta });
  const owner: string = sshShortcutOwner(bindings, chord);
  if (owner.length > 0) { return runAction(owner, input, context); }
  const digit: number = chordKeyCode(input.code) - CODE_0;
  if (input.ctrl && input.alt && !input.shift && !input.meta && digit >= 1 && digit <= 9) {
    if (digit > context.tabCount || input.repeat) { return decide('swallow'); }
    return decide('action', SSH_SHORTCUT_TAB_SELECT, digit - 1);
  }
  const legacy: SshKeyDecision | null = legacyAction(input, context);
  if (legacy !== null) { return legacy; }
  const plainCtrl: boolean = input.ctrl && !input.alt && !input.shift && !input.meta;
  if (plainCtrl && input.code === CODE_A + 2 && context.smartCopy && context.hasSelection && context.connected) {
    return input.repeat ? decide('swallow') : decide('action', 'clipboard.copy');
  }
  if (plainCtrl && input.code === CODE_A + 21 && context.smartPaste && !context.fullScreenProgram &&
    context.connected) {
    return input.repeat ? decide('swallow') : decide('action', 'clipboard.paste');
  }
  if (input.meta) { return decide('swallow'); }
  if (!context.terminalFocused) { return decide('pass'); }
  if (context.imeMode && input.source !== 'capture' && imeOwnsKey(input)) { return decide('pass'); }
  return decide('terminal');
}

/** Keys while the search bar is open. Everything that is not a search key is text for its field. */
export function routeSshSearchKey(input: SshKeyInput, context: SshKeyContext,
  bindings: SshShortcutBindings): SshKeyDecision {
  if (context.composing) { return decide('pass'); }
  const bare: boolean = !input.ctrl && !input.alt && !input.meta;
  if (bare && input.code === CODE_ESCAPE) { return decide('action', 'search.close'); }
  if (bare && (input.code === CODE_ENTER || input.code === CODE_NUMPAD_ENTER)) {
    return decide('action', input.shift ? 'search.previous' : 'search.next');
  }
  const chord: string = formatSshChord({ code: input.code, ctrl: input.ctrl, alt: input.alt, shift: input.shift,
    meta: input.meta });
  const owner: string = sshShortcutOwner(bindings, chord);
  if (owner === 'search.open') { return input.repeat ? decide('swallow') : decide('action', 'search.focus'); }
  if ((input.ctrl || input.meta) && !input.alt && !input.shift && input.code === CODE_A + 5) {
    return input.repeat ? decide('swallow') : decide('action', 'search.focus');
  }
  // Actions that do not edit text stay reachable from the search field.
  if (owner.length > 0 && owner.indexOf('clipboard.') !== 0 && owner.indexOf('input.') !== 0) {
    return runAction(owner, input, context);
  }
  return decide('pass');
}

/** Actions the command palette lists itself (or that only make sense as a key). */
const PALETTE_OWN_ACTIONS: Array<string> = [
  'tab.new', 'tab.close', 'search.open', 'view.appearance', 'tools.snippets', 'tools.sftp', 'tools.transfers',
  'tools.forwarding', 'palette.open', SSH_SHORTCUT_TAB_SELECT, 'focus.next', 'focus.previous', 'scroll.lineUp',
  'scroll.lineDown', 'scroll.pageUp', 'scroll.pageDown'
];

export function sshShortcutPaletteActions(): Array<SshShortcutDefinition> {
  return SSH_SHORTCUT_DEFINITIONS.filter((definition: SshShortcutDefinition): boolean =>
    PALETTE_OWN_ACTIONS.indexOf(definition.id) < 0);
}

/** Case-insensitive match over the title, the group and the key caps; every word must match. */
export function filterSshShortcuts(bindings: SshShortcutBindings, query: string): Array<SshShortcutDefinition> {
  const words: Array<string> = query.trim().toLowerCase().split(/[\s+]+/).filter((word: string): boolean =>
    word.length > 0);
  return SSH_SHORTCUT_DEFINITIONS.filter((definition: SshShortcutDefinition): boolean => {
    const chords: Array<string> = bindings.get(definition.id) ?? [];
    const text: string = (sshShortcutTitle(definition.id) + ' ' + sshShortcutGroupTitle(definition.group) + ' ' +
      definition.id + ' ' + chords.map((chord: string): string => sshChordLabel(chord)).join(' ') + ' ' +
      sshShortcutPrimaryLabel(bindings, definition.id)).toLowerCase();
    return words.every((word: string): boolean => text.indexOf(word) >= 0);
  });
}

/** Longer than the slowest key-repeat delay: past this, a key seen as still down lost its release (focus moved). */
const KEY_REPEAT_GAP_MS: number = 900;

interface SshHeldKey {
  code: number;
  seenAt: number;
}

/** The stages that can report one key event, in the order it passes them: from the hidden editor out to the page. */
export const SSH_KEY_STAGE_PRE_IME: number = 0;
export const SSH_KEY_STAGE_EDITOR: number = 1;
export const SSH_KEY_STAGE_INNER: number = 2;
export const SSH_KEY_STAGE_OUTER: number = 3;

/**
 * Remembers which keys are down, to tell a held key's repeats from new presses, and recognizes the second delivery of
 * one event (onKeyPreIme and onKeyEvent can both report it, and it bubbles to the page). The system repeats a held key
 * with the timestamp of its first press, so only a report from a later stage is the same event again; one from the
 * same or an earlier stage is the next repeat.
 */
export class SshKeyEventTracker {
  private held: Array<SshHeldKey> = [];
  private lastTimestamp: number = -1;
  private lastCode: number = -1;
  private lastStage: number = -1;
  private lastHandled: boolean = false;
  private lastRepeat: boolean = false;

  /** True when this press is a repeat of a key that is still held. */
  press(code: number, nowMs: number): boolean {
    for (let index: number = 0; index < this.held.length; index++) {
      const key: SshHeldKey = this.held[index];
      if (key.code !== code) { continue; }
      const repeat: boolean = nowMs >= key.seenAt && nowMs - key.seenAt <= KEY_REPEAT_GAP_MS;
      key.seenAt = nowMs;
      return repeat;
    }
    this.held.push({ code, seenAt: nowMs });
    return false;
  }

  release(code: number): void {
    this.held = this.held.filter((key: SshHeldKey): boolean => key.code !== code);
  }

  reset(): void {
    this.held = [];
    this.lastTimestamp = -1;
    this.lastCode = -1;
    this.lastStage = -1;
    this.lastHandled = false;
    this.lastRepeat = false;
  }

  /** Whether this very event already reached an earlier stage. */
  sameEvent(code: number, timestamp: number, stage: number): boolean {
    return timestamp > 0 && timestamp === this.lastTimestamp && code === this.lastCode && stage > this.lastStage;
  }

  handledBefore(code: number, timestamp: number, stage: number): boolean {
    if (!this.lastHandled || !this.sameEvent(code, timestamp, stage)) { return false; }
    this.lastStage = stage;
    return true;
  }

  /** The repeat state of an event, counted once however many stages report it. */
  repeatOf(code: number, timestamp: number, nowMs: number, stage: number): boolean {
    if (this.sameEvent(code, timestamp, stage)) {
      this.lastStage = stage;
      return this.lastRepeat;
    }
    this.lastTimestamp = timestamp;
    this.lastStage = stage;
    this.lastCode = code;
    this.lastHandled = false;
    this.lastRepeat = this.press(code, nowMs);
    return this.lastRepeat;
  }

  markHandled(): void { this.lastHandled = true; }
}
