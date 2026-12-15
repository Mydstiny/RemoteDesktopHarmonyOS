/**
 * Device-local virtual-keyboard preferences and the transport-safe shortcut
 * catalog shared by every graphical remote-session surface.
 */
import {
  defaultRemoteKeyboardBehavior, normalizeRemoteKeyboardBehavior, RemoteKeyboardBehavior
} from './RemoteTextInputPolicy';
import { t } from './i18n/I18nService';

export type RemoteShortcutPlatform = 'windows' | 'macos';
export type RemoteShortcutCategory = 'editing' | 'system' | 'navigation' | 'desktop' | 'capture';

export interface RemoteShortcutPreset {
  id: string;
  label: string;
  chord: string;
  category: RemoteShortcutCategory;
  keyCodes: Array<number>;
  dangerous: boolean;
}

export interface RemoteKeyboardPreferences {
  shortcutPlatform: RemoteShortcutPlatform;
  simpleKeyboardEnabled: boolean;
  functionKeysVisible: boolean;
  closePanelAfterShortcut: boolean;
  behavior?: RemoteKeyboardBehavior;
}

export const REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY: string = 'remoteShortcutPlatformMode';
export const REMOTE_KEYBOARD_SIMPLE_MODE_KEY: string = 'remoteSimpleKeyboardEnabled';
export const REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY: string = 'remoteFunctionKeysVisible';
export const REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY: string = 'remoteShortcutCloseAfterSend';
export const REMOTE_KEYBOARD_AUTO_OPEN_ON_REMOTE_CLICK_KEY: string =
  'remoteKeyboardAutoOpenOnRemoteClick';
export const REMOTE_KEYBOARD_PREFERENCES_NAME: string = 'RemoteDesktopAppPrefs';
/** RustDesk FFI marker: send this Harmony key through explicit macOS Map mode. */
export const RUSTDESK_EXPLICIT_MACOS_MAP_FLAG: number = 0x20000;

const CTRL: number = 2072;
const ALT: number = 2045;
const SHIFT: number = 2047;
const META: number = 2076;
const TAB: number = 2049;
const SPACE: number = 2050;
const ESC: number = 2070;
const FORWARD_DELETE: number = 2071;
const PRINT_SCREEN: number = 2079;
const LEFT: number = 2014;
const RIGHT: number = 2015;
const UP: number = 2012;
const DOWN: number = 2013;
const BACKSPACE: number = 2055;
const ENTER: number = 2054;
const PERIOD: number = 2044;
const GRAVE: number = 2056;
const MINUS: number = 2057;
const EQUAL: number = 2058;
const F3: number = 2092;
const F4: number = 2093;
const F5: number = 2094;
const F11: number = 2100;
const F2: number = 2091;
const LEFT_BRACKET: number = 2059;
const RIGHT_BRACKET: number = 2060;
const COMMA: number = 2043;

function letter(value: string): number {
  const normalized: string = value.trim().toUpperCase();
  if (normalized.length !== 1) { return 0; }
  const code: number = normalized.charCodeAt(0);
  return code >= 65 && code <= 90 ? 2017 + code - 65 : 0;
}

function digit(value: number): number {
  return value >= 0 && value <= 9 ? 2000 + value : 0;
}

function shortcut(id: string, label: string, chord: string,
  category: RemoteShortcutCategory, keyCodes: Array<number>,
  dangerous: boolean = false): RemoteShortcutPreset {
  return { id, label, chord, category, keyCodes, dangerous };
}

function commonEditing(modifier: number, modifierLabel: string,
  redoKey: number, redoChord: string): Array<RemoteShortcutPreset> {
  return [
    shortcut('copy', t('settings.virtualkeyboardsettingssheet.4edd1d', undefined, '复制'), modifierLabel + '+C', 'editing', [modifier, letter('C')]),
    shortcut('cut', t('settings.remotekeyboardsettingspolicy.29b653', undefined, '剪切'), modifierLabel + '+X', 'editing', [modifier, letter('X')]),
    shortcut('paste', t('settings.remotekeyboardsettingspolicy.de7fb7', undefined, '粘贴'), modifierLabel + '+V', 'editing', [modifier, letter('V')]),
    shortcut('delete', t('settings.remotekeyboardsettingspolicy.7d27fa', undefined, '向前删除'), 'Delete', 'editing', [FORWARD_DELETE]),
    shortcut('undo', t('settings.remotekeyboardsettingspolicy.9fcefd', undefined, '撤销'), modifierLabel + '+Z', 'editing', [modifier, letter('Z')]),
    shortcut('redo', t('settings.remotekeyboardsettingspolicy.1238f0', undefined, '重做'), redoChord, 'editing', redoKey === letter('Z') ?
      [modifier, SHIFT, redoKey] : [modifier, redoKey]),
    shortcut('selectAll', t('settings.remotekeyboardsettingspolicy.3e44b2', undefined, '全选'), modifierLabel + '+A', 'editing', [modifier, letter('A')]),
    shortcut('save', t('settings.virtualkeyboardsettingssheet.fadf24', undefined, '保存'), modifierLabel + '+S', 'editing', [modifier, letter('S')]),
    shortcut('find', t('settings.remotekeyboardsettingspolicy.6cb005', undefined, '查找'), modifierLabel + '+F', 'editing', [modifier, letter('F')]),
    shortcut('print', t('settings.remotekeyboardsettingspolicy.3c977d', undefined, '打印'), modifierLabel + '+P', 'editing', [modifier, letter('P')]),
    shortcut('new', t('settings.remotekeyboardsettingspolicy.0cda8d', undefined, '新建'), modifierLabel + '+N', 'editing', [modifier, letter('N')]),
    shortcut('open', t('settings.remotesoftkeyboardsettings.65fc81', undefined, '打开'), modifierLabel + '+O', 'editing', [modifier, letter('O')]),
    shortcut('closeDocument', t('settings.remotekeyboardsettingspolicy.8afc6f', undefined, '关闭标签/窗口'), modifierLabel + '+W', 'editing',
      [modifier, letter('W')]),
    shortcut('bold', t('settings.remotekeyboardsettingspolicy.67c6b7', undefined, '粗体'), modifierLabel + '+B', 'editing', [modifier, letter('B')]),
    shortcut('italic', t('settings.remotekeyboardsettingspolicy.af5a2c', undefined, '斜体'), modifierLabel + '+I', 'editing', [modifier, letter('I')]),
    shortcut('underline', t('settings.remotekeyboardsettingspolicy.9bc18a', undefined, '下划线'), modifierLabel + '+U', 'editing', [modifier, letter('U')])
  ];
}

function windowsShortcuts(): Array<RemoteShortcutPreset> {
  const result: Array<RemoteShortcutPreset> = commonEditing(CTRL, 'Ctrl', letter('Y'), 'Ctrl+Y');
  result.push(
    shortcut('winRedoAlternate', t('settings.remotekeyboardsettingspolicy.25dbc9', undefined, '重做（兼容）'), 'Ctrl+Shift+Z', 'editing',
      [CTRL, SHIFT, letter('Z')]),
    shortcut('winStart', t('settings.remotekeyboardsettingspolicy.5b0091', undefined, '开始菜单'), 'Win', 'system', [META]),
    shortcut('winSwitchApps', t('settings.remotekeyboardsettingspolicy.d4ab10', undefined, '切换应用'), 'Alt+Tab', 'system', [ALT, TAB]),
    shortcut('winSwitchAppsReverse', t('settings.remotekeyboardsettingspolicy.5d1a72', undefined, '反向切换应用'), 'Alt+Shift+Tab', 'system',
      [ALT, SHIFT, TAB]),
    shortcut('winCloseWindow', t('settings.remotekeyboardsettingspolicy.51daef', undefined, '关闭窗口'), 'Alt+F4', 'system', [ALT, F4]),
    shortcut('winTaskManager', t('settings.remotekeyboardsettingspolicy.b4b155', undefined, '任务管理器'), 'Ctrl+Shift+Esc', 'system', [CTRL, SHIFT, ESC]),
    shortcut('winPersistentSwitcher', t('settings.remotekeyboardsettingspolicy.5cc70e', undefined, '保持任务切换器'), 'Ctrl+Alt+Tab', 'system', [CTRL, ALT, TAB]),
    shortcut('winCycleWindows', t('settings.remotekeyboardsettingspolicy.1ba7af', undefined, '按打开顺序切换窗口'), 'Alt+Esc', 'system', [ALT, ESC]),
    shortcut('winSecurity', t('settings.remotekeyboardsettingspolicy.b4a337', undefined, '安全选项'), 'Ctrl+Alt+Del', 'system',
      [CTRL, ALT, FORWARD_DELETE], true),
    shortcut('winRun', t('settings.remotekeyboardsettingspolicy.0c3acd', undefined, '运行'), 'Win+R', 'system', [META, letter('R')]),
    shortcut('winExplorer', t('settings.remotekeyboardsettingspolicy.9796bf', undefined, '文件资源管理器'), 'Win+E', 'system', [META, letter('E')]),
    shortcut('winSettings', t('settings.remotekeyboardsettingspolicy.e976ea', undefined, '系统设置'), 'Win+I', 'system', [META, letter('I')]),
    shortcut('winSearch', t('settings.remotekeyboardsettingspolicy.1be674', undefined, '系统搜索'), 'Win+S', 'system', [META, letter('S')]),
    shortcut('winQuickLink', t('settings.remotekeyboardsettingspolicy.f31edc', undefined, '快捷链接菜单'), 'Win+X', 'system', [META, letter('X')]),
    shortcut('winNotifications', t('settings.remotekeyboardsettingspolicy.d3d59c', undefined, '通知中心'), 'Win+N', 'system', [META, letter('N')]),
    shortcut('winQuickSettings', t('settings.remotekeyboardsettingspolicy.78f0c1', undefined, '快速设置'), 'Win+A', 'system', [META, letter('A')]),
    shortcut('winSnapLayouts', t('settings.remotekeyboardsettingspolicy.fec764', undefined, '贴靠布局'), 'Win+Z', 'system', [META, letter('Z')]),
    shortcut('winVoiceTyping', t('settings.remotekeyboardsettingspolicy.978896', undefined, '语音输入'), 'Win+H', 'system', [META, letter('H')]),
    shortcut('winWidgets', t('settings.remotekeyboardsettingspolicy.f74efb', undefined, '小组件'), 'Win+W', 'system', [META, letter('W')]),
    shortcut('winClipboard', t('settings.remotekeyboardsettingspolicy.b377bb', undefined, '剪贴板历史'), 'Win+V', 'system', [META, letter('V')]),
    shortcut('winEmoji', t('settings.remotekeyboardsettingspolicy.4340ce', undefined, '表情与符号'), 'Win+.', 'system', [META, PERIOD]),
    shortcut('winProject', t('settings.remotekeyboardsettingspolicy.816348', undefined, '投影模式'), 'Win+P', 'system', [META, letter('P')]),
    shortcut('winConnect', t('settings.remotekeyboardsettingspolicy.82bb35', undefined, '连接无线显示器'), 'Win+K', 'system', [META, letter('K')]),
    shortcut('winAccessibility', t('settings.remotekeyboardsettingspolicy.6d38f6', undefined, '辅助功能'), 'Win+U', 'system', [META, letter('U')]),
    shortcut('winGraphicsReset', t('settings.remotekeyboardsettingspolicy.30069c', undefined, '重置图形驱动'), 'Win+Ctrl+Shift+B', 'system',
      [META, CTRL, SHIFT, letter('B')]),
    shortcut('winWindowMenu', t('settings.remotekeyboardsettingspolicy.82a07d', undefined, '窗口系统菜单'), 'Alt+Space', 'system', [ALT, SPACE]),
    shortcut('winLock', t('settings.remotekeyboardsettingspolicy.e927f7', undefined, '锁定电脑'), 'Win+L', 'system', [META, letter('L')], true),
    shortcut('winDesktop', t('settings.remotekeyboardsettingspolicy.f58f73', undefined, '显示桌面'), 'Win+D', 'desktop', [META, letter('D')]),
    shortcut('winMinimizeAll', t('settings.remotekeyboardsettingspolicy.99b87e', undefined, '最小化所有窗口'), 'Win+M', 'desktop', [META, letter('M')]),
    shortcut('winRestoreAll', t('settings.remotekeyboardsettingspolicy.c51375', undefined, '还原最小化窗口'), 'Win+Shift+M', 'desktop',
      [META, SHIFT, letter('M')]),
    shortcut('winTaskView', t('settings.remotekeyboardsettingspolicy.f04871', undefined, '任务视图'), 'Win+Tab', 'desktop', [META, TAB]),
    shortcut('winSnapLeft', t('settings.remotekeyboardsettingspolicy.1c9cef', undefined, '窗口贴靠左侧'), 'Win+←', 'desktop', [META, LEFT]),
    shortcut('winSnapRight', t('settings.remotekeyboardsettingspolicy.8f7f7c', undefined, '窗口贴靠右侧'), 'Win+→', 'desktop', [META, RIGHT]),
    shortcut('winMaximize', t('settings.remotekeyboardsettingspolicy.55c0e0', undefined, '最大化窗口'), 'Win+↑', 'desktop', [META, UP]),
    shortcut('winRestoreMinimize', t('settings.remotekeyboardsettingspolicy.cc5bae', undefined, '还原/最小化窗口'), 'Win+↓', 'desktop', [META, DOWN]),
    shortcut('winMinimizeOthers', t('settings.remotekeyboardsettingspolicy.68abb0', undefined, '最小化其他窗口'), 'Win+Home', 'desktop', [META, 2081]),
    shortcut('winMoveMonitorLeft', t('settings.remotekeyboardsettingspolicy.5b73ab', undefined, '移到左侧显示器'), 'Win+Shift+←', 'desktop',
      [META, SHIFT, LEFT]),
    shortcut('winMoveMonitorRight', t('settings.remotekeyboardsettingspolicy.39de8c', undefined, '移到右侧显示器'), 'Win+Shift+→', 'desktop',
      [META, SHIFT, RIGHT]),
    shortcut('winVerticalMaximize', t('settings.remotekeyboardsettingspolicy.2f9945', undefined, '垂直最大化窗口'), 'Win+Shift+↑', 'desktop',
      [META, SHIFT, UP]),
    shortcut('winNewDesktop', t('settings.remotekeyboardsettingspolicy.e700e4', undefined, '新建桌面'), 'Win+Ctrl+D', 'desktop', [META, CTRL, letter('D')]),
    shortcut('winCloseDesktop', t('settings.remotekeyboardsettingspolicy.75a265', undefined, '关闭桌面'), 'Win+Ctrl+F4', 'desktop', [META, CTRL, F4]),
    shortcut('winPreviousDesktop', t('settings.remotekeyboardsettingspolicy.76a439', undefined, '上一个桌面'), 'Win+Ctrl+←', 'desktop', [META, CTRL, LEFT]),
    shortcut('winNextDesktop', t('settings.remotekeyboardsettingspolicy.dbdb0b', undefined, '下一个桌面'), 'Win+Ctrl+→', 'desktop', [META, CTRL, RIGHT]),
    shortcut('winTaskbar1', t('settings.remotekeyboardsettingspolicy.973e8d', undefined, '打开任务栏应用 1'), 'Win+1', 'desktop', [META, digit(1)]),
    shortcut('winTaskbar2', t('settings.remotekeyboardsettingspolicy.59c2e6', undefined, '打开任务栏应用 2'), 'Win+2', 'desktop', [META, digit(2)]),
    shortcut('winTaskbar3', t('settings.remotekeyboardsettingspolicy.618724', undefined, '打开任务栏应用 3'), 'Win+3', 'desktop', [META, digit(3)]),
    shortcut('winTaskbar4', t('settings.remotekeyboardsettingspolicy.e932f9', undefined, '打开任务栏应用 4'), 'Win+4', 'desktop', [META, digit(4)]),
    shortcut('winPreviousTab', t('settings.remotekeyboardsettingspolicy.44b96b', undefined, '上一个标签'), 'Ctrl+Shift+Tab', 'navigation', [CTRL, SHIFT, TAB]),
    shortcut('winNextTab', t('settings.remotekeyboardsettingspolicy.ff3949', undefined, '下一个标签'), 'Ctrl+Tab', 'navigation', [CTRL, TAB]),
    shortcut('winNewTab', t('settings.remotekeyboardsettingspolicy.616054', undefined, '新建标签'), 'Ctrl+T', 'navigation', [CTRL, letter('T')]),
    shortcut('winReopenTab', t('settings.remotekeyboardsettingspolicy.023e8c', undefined, '恢复关闭的标签'), 'Ctrl+Shift+T', 'navigation',
      [CTRL, SHIFT, letter('T')]),
    shortcut('winAddress', t('settings.remotekeyboardsettingspolicy.c79924', undefined, '定位地址栏'), 'Ctrl+L', 'navigation', [CTRL, letter('L')]),
    shortcut('winHistory', t('settings.remotekeyboardsettingspolicy.ecaee1', undefined, '打开历史记录'), 'Ctrl+H', 'navigation', [CTRL, letter('H')]),
    shortcut('winDownloads', t('settings.remotekeyboardsettingspolicy.d0caed', undefined, '打开下载内容'), 'Ctrl+J', 'navigation', [CTRL, letter('J')]),
    shortcut('winRename', t('settings.remotekeyboardsettingspolicy.815e6a', undefined, '重命名所选项目'), 'F2', 'navigation', [F2]),
    shortcut('winNewFolder', t('settings.remotekeyboardsettingspolicy.95cf3c', undefined, '新建文件夹'), 'Ctrl+Shift+N', 'navigation',
      [CTRL, SHIFT, letter('N')]),
    shortcut('winProperties', t('settings.remotekeyboardsettingspolicy.c84af0', undefined, '显示属性'), 'Alt+Enter', 'navigation', [ALT, ENTER]),
    shortcut('winPermanentDelete', t('settings.remotekeyboardsettingspolicy.a7fadb', undefined, '永久删除'), 'Shift+Delete', 'navigation',
      [SHIFT, FORWARD_DELETE], true),
    shortcut('winFindNext', t('settings.remotekeyboardsettingspolicy.d9a676', undefined, '查找下一个'), 'F3', 'navigation', [F3]),
    shortcut('winBack', t('settings.remotekeyboardsettingspolicy.4cf4c1', undefined, '后退'), 'Alt+←', 'navigation', [ALT, LEFT]),
    shortcut('winForward', t('settings.remotekeyboardsettingspolicy.320ffe', undefined, '前进'), 'Alt+→', 'navigation', [ALT, RIGHT]),
    shortcut('winTaskbarLast', t('settings.remotekeyboardsettingspolicy.861f15', undefined, '跳到任务栏末项'), 'Win+T', 'navigation', [META, letter('T')]),
    shortcut('winRefresh', t('settings.remotekeyboardsettingspolicy.38108e', undefined, '刷新'), 'F5', 'navigation', [F5]),
    shortcut('winFullscreen', t('settings.remotekeyboardsettingspolicy.93c44f', undefined, '全屏'), 'F11', 'navigation', [F11]),
    shortcut('winCaptureArea', t('settings.remotekeyboardsettingspolicy.16162f', undefined, '区域截图'), 'Win+Shift+S', 'capture', [META, SHIFT, letter('S')]),
    shortcut('winPrintScreen', t('settings.remotekeyboardsettingspolicy.9e749b', undefined, '截取全屏'), 'PrtSc', 'capture', [PRINT_SCREEN]),
    shortcut('winCaptureWindow', t('settings.remotekeyboardsettingspolicy.dccfdc', undefined, '截取当前窗口'), 'Alt+PrtSc', 'capture', [ALT, PRINT_SCREEN]),
    shortcut('winGameBar', t('settings.remotekeyboardsettingspolicy.f29bef', undefined, '游戏栏'), 'Win+G', 'capture', [META, letter('G')]),
    shortcut('winRecord', t('settings.remotekeyboardsettingspolicy.b8cbcc', undefined, '开始/停止录屏'), 'Win+Alt+R', 'capture', [META, ALT, letter('R')])
  );
  return result;
}

function macShortcuts(): Array<RemoteShortcutPreset> {
  const result: Array<RemoteShortcutPreset> = commonEditing(META, 'Cmd', letter('Z'), 'Cmd+Shift+Z');
  result.push(
    shortcut('macPasteMatchStyle', t('settings.remotekeyboardsettingspolicy.031e73', undefined, '粘贴并匹配样式'), 'Option+Shift+Cmd+V', 'editing',
      [ALT, SHIFT, META, letter('V')]),
    shortcut('macSwitchApps', t('settings.remotekeyboardsettingspolicy.d4ab10', undefined, '切换应用'), 'Cmd+Tab', 'system', [META, TAB]),
    shortcut('macSwitchAppsReverse', t('settings.remotekeyboardsettingspolicy.5d1a72', undefined, '反向切换应用'), 'Cmd+Shift+Tab', 'system',
      [META, SHIFT, TAB]),
    shortcut('macSwitchWindows', t('settings.remotekeyboardsettingspolicy.34c269', undefined, '切换同一应用窗口'), 'Cmd+`', 'system', [META, GRAVE]),
    shortcut('macQuitApp', t('settings.remotekeyboardsettingspolicy.f6548d', undefined, '退出应用'), 'Cmd+Q', 'system', [META, letter('Q')], true),
    shortcut('macForceQuit', t('settings.remotekeyboardsettingspolicy.011264', undefined, '强制退出'), 'Cmd+Option+Esc', 'system', [META, ALT, ESC], true),
    shortcut('macMinimize', t('settings.remotekeyboardsettingspolicy.47cc00', undefined, '最小化窗口'), 'Cmd+M', 'system', [META, letter('M')]),
    shortcut('macHideApp', t('settings.remotekeyboardsettingspolicy.cbaf1d', undefined, '隐藏应用'), 'Cmd+H', 'system', [META, letter('H')]),
    shortcut('macHideOthers', t('settings.remotekeyboardsettingspolicy.89ee15', undefined, '隐藏其他应用'), 'Option+Cmd+H', 'system',
      [ALT, META, letter('H')]),
    shortcut('macSpotlight', t('settings.remotekeyboardsettingspolicy.69b490', undefined, '聚焦搜索'), 'Cmd+Space', 'system', [META, SPACE]),
    shortcut('macFullscreen', t('settings.remotekeyboardsettingspolicy.84bca3', undefined, '进入/退出全屏'), 'Ctrl+Cmd+F', 'system',
      [CTRL, META, letter('F')]),
    shortcut('macLock', t('settings.remotekeyboardsettingspolicy.13143e', undefined, '锁定屏幕'), 'Ctrl+Cmd+Q', 'system', [CTRL, META, letter('Q')], true),
    shortcut('macPreferences', t('settings.remotekeyboardsettingspolicy.0c79c2', undefined, '应用设置'), 'Cmd+,', 'system', [META, COMMA]),
    shortcut('macLogout', t('settings.remotekeyboardsettingspolicy.094774', undefined, '退出登录'), 'Shift+Cmd+Q', 'system',
      [SHIFT, META, letter('Q')], true),
    shortcut('macMissionControl', t('settings.remotekeyboardsettingspolicy.8f70eb', undefined, '调度中心'), 'Ctrl+↑', 'desktop', [CTRL, UP]),
    shortcut('macAppExpose', t('settings.remotekeyboardsettingspolicy.d3ca06', undefined, '应用窗口'), 'Ctrl+↓', 'desktop', [CTRL, DOWN]),
    shortcut('macPreviousDesktop', t('settings.remotekeyboardsettingspolicy.a5748a', undefined, '上一个空间'), 'Ctrl+←', 'desktop', [CTRL, LEFT]),
    shortcut('macNextDesktop', t('settings.remotekeyboardsettingspolicy.6c27d2', undefined, '下一个空间'), 'Ctrl+→', 'desktop', [CTRL, RIGHT]),
    shortcut('macNewFolder', t('settings.remotekeyboardsettingspolicy.95cf3c', undefined, '新建文件夹'), 'Shift+Cmd+N', 'system', [SHIFT, META, letter('N')]),
    shortcut('macGetInfo', t('settings.remotekeyboardsettingspolicy.d3eda1', undefined, '显示简介'), 'Cmd+I', 'system', [META, letter('I')]),
    shortcut('macMoveTrash', t('settings.remotekeyboardsettingspolicy.e25762', undefined, '移到废纸篓'), 'Cmd+Delete', 'system', [META, BACKSPACE], true),
    shortcut('macQuickLook', t('settings.remotekeyboardsettingspolicy.9e6162', undefined, '快速查看'), 'Space', 'navigation', [SPACE]),
    shortcut('macRename', t('settings.remotekeyboardsettingspolicy.1cd80f', undefined, '重命名'), 'Enter', 'navigation', [ENTER]),
    shortcut('macDuplicate', t('settings.remotekeyboardsettingspolicy.eeb9c9', undefined, '制作副本'), 'Cmd+D', 'navigation', [META, letter('D')]),
    shortcut('macGoFolder', t('settings.remotekeyboardsettingspolicy.ee8663', undefined, '前往文件夹'), 'Shift+Cmd+G', 'navigation', [SHIFT, META, letter('G')]),
    shortcut('macPreviousTab', t('settings.remotekeyboardsettingspolicy.44b96b', undefined, '上一个标签'), 'Shift+Cmd+[', 'navigation',
      [SHIFT, META, LEFT_BRACKET]),
    shortcut('macNextTab', t('settings.remotekeyboardsettingspolicy.ff3949', undefined, '下一个标签'), 'Shift+Cmd+]', 'navigation',
      [SHIFT, META, RIGHT_BRACKET]),
    shortcut('macNewTab', t('settings.remotekeyboardsettingspolicy.616054', undefined, '新建标签'), 'Cmd+T', 'navigation', [META, letter('T')]),
    shortcut('macReopenTab', t('settings.remotekeyboardsettingspolicy.023e8c', undefined, '恢复关闭的标签'), 'Cmd+Shift+T', 'navigation',
      [META, SHIFT, letter('T')]),
    shortcut('macAddress', t('settings.remotekeyboardsettingspolicy.c79924', undefined, '定位地址栏'), 'Cmd+L', 'navigation', [META, letter('L')]),
    shortcut('macHistory', t('settings.remotekeyboardsettingspolicy.ecaee1', undefined, '打开历史记录'), 'Cmd+Y', 'navigation', [META, letter('Y')]),
    shortcut('macDownloads', t('settings.remotekeyboardsettingspolicy.d0caed', undefined, '打开下载内容'), 'Option+Cmd+L', 'navigation',
      [ALT, META, letter('L')]),
    shortcut('macBack', t('settings.remotekeyboardsettingspolicy.4cf4c1', undefined, '后退'), 'Cmd+[', 'navigation', [META, LEFT_BRACKET]),
    shortcut('macForward', t('settings.remotekeyboardsettingspolicy.320ffe', undefined, '前进'), 'Cmd+]', 'navigation', [META, RIGHT_BRACKET]),
    shortcut('macLineStart', t('settings.remotekeyboardsettingspolicy.48e29d', undefined, '行首'), 'Cmd+←', 'navigation', [META, LEFT]),
    shortcut('macLineEnd', t('settings.remotekeyboardsettingspolicy.38713a', undefined, '行尾'), 'Cmd+→', 'navigation', [META, RIGHT]),
    shortcut('macZoomIn', t('settings.remotekeyboardsettingspolicy.d7f48a', undefined, '放大'), 'Cmd+=', 'navigation', [META, EQUAL]),
    shortcut('macZoomOut', t('settings.remotekeyboardsettingspolicy.11f851', undefined, '缩小'), 'Cmd+-', 'navigation', [META, MINUS]),
    shortcut('macCaptureFull', t('settings.remotekeyboardsettingspolicy.9e749b', undefined, '截取全屏'), 'Shift+Cmd+3', 'capture', [SHIFT, META, digit(3)]),
    shortcut('macCaptureArea', t('settings.remotekeyboardsettingspolicy.43d01b', undefined, '选区截图'), 'Shift+Cmd+4', 'capture', [SHIFT, META, digit(4)]),
    shortcut('macCaptureToolbar', t('settings.remotekeyboardsettingspolicy.f58c8e', undefined, '截图工具栏'), 'Shift+Cmd+5', 'capture', [SHIFT, META, digit(5)]),
    shortcut('macCaptureClipboard', t('settings.remotekeyboardsettingspolicy.870f6e', undefined, '全屏截图到剪贴板'), 'Ctrl+Shift+Cmd+3', 'capture',
      [CTRL, SHIFT, META, digit(3)]),
    shortcut('macAreaClipboard', t('settings.remotekeyboardsettingspolicy.34ea97', undefined, '选区截图到剪贴板'), 'Ctrl+Shift+Cmd+4', 'capture',
      [CTRL, SHIFT, META, digit(4)])
  );
  return result;
}

export function normalizeRemoteShortcutPlatform(value: string): RemoteShortcutPlatform {
  const normalized: string = value.trim().toLowerCase();
  return normalized === 'macos' || normalized === 'mac' || normalized === 'command' ?
    'macos' : 'windows';
}

export function remoteShortcutTransportKeyCode(protocol: string,
  platform: RemoteShortcutPlatform, keyCode: number): number {
  if (protocol !== 'rustdesk' || platform !== 'macos' || keyCode <= 0) {
    return keyCode;
  }
  return keyCode | RUSTDESK_EXPLICIT_MACOS_MAP_FLAG;
}

export function defaultRemoteKeyboardPreferences(): RemoteKeyboardPreferences {
  return {
    shortcutPlatform: 'windows',
    simpleKeyboardEnabled: false,
    functionKeysVisible: true,
    closePanelAfterShortcut: false,
    behavior: defaultRemoteKeyboardBehavior()
  };
}

export function normalizeRemoteKeyboardPreferences(
  shortcutPlatform: string,
  simpleKeyboardEnabled: boolean,
  functionKeysVisible: boolean,
  closePanelAfterShortcut: boolean,
  behavior?: RemoteKeyboardBehavior
): RemoteKeyboardPreferences {
  const normalized: RemoteKeyboardBehavior = normalizeRemoteKeyboardBehavior(behavior);
  return {
    shortcutPlatform: normalizeRemoteShortcutPlatform(shortcutPlatform),
    simpleKeyboardEnabled,
    functionKeysVisible,
    closePanelAfterShortcut,
    behavior: normalized
  };
}

export function remoteShortcutCategories(): Array<RemoteShortcutCategory> {
  return ['editing', 'system', 'navigation', 'desktop', 'capture'];
}

export function remoteShortcutCategoryLabel(category: RemoteShortcutCategory): string {
  if (category === 'editing') { return t('settings.virtualkeyboardsettingssheet.a7f814', undefined, '编辑'); }
  if (category === 'system') { return t('settings.remotekeyboardsettingspolicy.8cabb5', undefined, '系统与窗口'); }
  if (category === 'navigation') { return t('settings.virtualkeyboardsettingssheet.c7ed24', undefined, '导航'); }
  if (category === 'desktop') { return t('settings.remotekeyboardsettingspolicy.03d311', undefined, '桌面与空间'); }
  return t('settings.remotekeyboardsettingspolicy.49830b', undefined, '截图');
}

export function remoteShortcutPresets(
  platform: RemoteShortcutPlatform,
  category?: RemoteShortcutCategory
): Array<RemoteShortcutPreset> {
  const source: Array<RemoteShortcutPreset> = platform === 'macos' ?
    macShortcuts() : windowsShortcuts();
  if (category === undefined) { return source; }
  return source.filter((item: RemoteShortcutPreset): boolean => item.category === category);
}

/**
 * ArkUI retains ForEach children while their identity is unchanged. Windows
 * and macOS intentionally share semantic preset ids such as `copy`, so the
 * platform must participate in the render identity or a platform switch can
 * leave the old chord label and click payload mounted.
 */
export function remoteShortcutPresetRenderKey(platform: RemoteShortcutPlatform,
  item: RemoteShortcutPreset): string {
  return platform + ':' + item.id;
}
