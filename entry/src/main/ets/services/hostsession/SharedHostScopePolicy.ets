/**
 * SharedHostScopePolicy.ets — how the panels word the items several protocols share (plan 2026-12-09 §9.12, M7):
 * touchpad gesture, keyboard, shortcuts, auto-receive, and the per-host stores registered as they are.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import { t } from '../i18n/I18nService';
import { i18nParam } from '../i18n/I18nTypes';
import { decodeRemoteCustomShortcuts } from '../RemoteCustomShortcutPolicy';
import { touchpadGestureSchemeLabel } from '../TouchGestureTimingPolicy';
import {
  HS_AUTO_RECEIVE,
  HS_CUSTOM_SHORTCUTS,
  HS_KEYBOARD_INTENT,
  HS_KEYBOARD_LAYOUT,
  HS_SCREEN_AVOIDANCE,
  HS_SHORTCUT_PLATFORM,
  HS_TOUCHPAD_GESTURE,
  HS_WINDOW_CHROME,
  HS_WINDOW_RESTORE
} from './HostSessionSettingCatalog';
import { HostSessionValue } from './HostSessionSettingPolicy';

/** The shared items a panel's input card counts. */
export const SHARED_INPUT_KEYS: string[] = [HS_TOUCHPAD_GESTURE, HS_KEYBOARD_INTENT, HS_SCREEN_AVOIDANCE,
  HS_SHORTCUT_PLATFORM, HS_CUSTOM_SHORTCUTS];

function yesNo(value: HostSessionValue, revision: number): string {
  return value === true ? t('rdp.hostscope.value.on', undefined, '开', revision) :
    t('rdp.hostscope.value.off', undefined, '关', revision);
}

function keyboardIntentText(value: HostSessionValue, revision: number): string {
  if (value === 'physical') { return t('rdp.remotedesktop.469554', undefined, '实体键盘', revision); }
  if (value === 'virtual') { return t('rdp.remotedesktop.8654a9', undefined, '软键盘', revision); }
  return t('rdp.remotedesktop.edf7ec', undefined, '自动（检测到实体键盘即用）', revision);
}

/** The host's own value of a shared item as the summary words it; null for any other item. */
export function sharedHostScopeValueText(key: string, value: HostSessionValue, revision: number): string | null {
  if (key === HS_TOUCHPAD_GESTURE) {
    return touchpadGestureSchemeLabel(value === 'one-finger' ? 'one-finger' : 'hold-drag', revision);
  }
  if (key === HS_KEYBOARD_INTENT) { return keyboardIntentText(value, revision); }
  if (key === HS_SCREEN_AVOIDANCE || key === HS_AUTO_RECEIVE) { return yesNo(value, revision); }
  if (key === HS_SHORTCUT_PLATFORM || key === HS_KEYBOARD_LAYOUT) {
    return value === 'macos' ? 'macOS' : 'Windows';
  }
  if (key === HS_CUSTOM_SHORTCUTS) {
    const count: number = typeof value === 'string' ? decodeRemoteCustomShortcuts(value as string).length : 0;
    return t('common.host_scope.value.shortcut_count', [i18nParam('count', count)], '{count} 个', revision);
  }
  if (key === HS_WINDOW_CHROME) { return typeof value === 'string' ? value as string : ''; }
  if (key === HS_WINDOW_RESTORE) {
    if (value === 'restore') { return t('common.session_window_restore.mode_restore', undefined, '总是恢复', revision); }
    return t('common.session_window_restore.mode_never', undefined, '不恢复', revision);
  }
  return null;
}
