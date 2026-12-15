/**
 * RustDeskHostScopePanelPolicy.ets — how the RustDesk session menus show host-follow settings (plan 2026-12-09 §5,
 * M4).
 *
 * The 「显示与画质」 menu groups its rows into 显示 / 画质 / 安全 / 声音与剪贴板; the 「指针与键盘」 menu is the
 * 输入 group. Each section header counts the items of that section this host changed on its own (显示我的光标 is a
 * 画质 item in the catalog but sits in 指针与键盘, so it counts there). The summary sheet groups by catalog group.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import { t } from '../i18n/I18nService';
import { SHARED_INPUT_KEYS, sharedHostScopeValueText } from './SharedHostScopePolicy';
import {
  HS_AUTO_RECEIVE,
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
  RUSTDESK_HS_PHONE_ORIENTATION,
  RUSTDESK_HS_PINCH_ZOOM,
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
} from './HostSessionSettingCatalog';
import { HostSessionValue } from './HostSessionSettingPolicy';

export type RustDeskHostScopeSection = 'display' | 'quality' | 'security' | 'audio_clipboard' | 'input';

export const RUSTDESK_HOST_SCOPE_SECTIONS: RustDeskHostScopeSection[] =
  ['display', 'quality', 'security', 'audio_clipboard', 'input'];

/** The items each menu section shows; every registered RustDesk item is in exactly one section. */
export function rustDeskHostScopeSectionKeys(section: RustDeskHostScopeSection): string[] {
  if (section === 'display') {
    return [RUSTDESK_HS_LOCAL_VIEW, RUSTDESK_HS_REMOTE_DISPLAY, RUSTDESK_HS_FOLLOW_WINDOW, RUSTDESK_HS_PORTRAIT_MODE,
      RUSTDESK_HS_DESKTOP_FLIP, RUSTDESK_HS_PHONE_ORIENTATION];
  }
  if (section === 'quality') {
    return [RUSTDESK_HS_IMAGE_QUALITY, RUSTDESK_HS_QUALITY_MORE, RUSTDESK_HS_FPS, RUSTDESK_HS_CODEC,
      RUSTDESK_HS_DIAGNOSTICS];
  }
  if (section === 'security') { return [RUSTDESK_HS_PRIVACY]; }
  if (section === 'audio_clipboard') {
    return [RUSTDESK_HS_AUDIO, RUSTDESK_HS_MIC, RUSTDESK_HS_CLIPBOARD, RUSTDESK_HS_FILE_PASTE, HS_AUTO_RECEIVE];
  }
  return [RUSTDESK_HS_CONTROL_MODE, RUSTDESK_HS_BROWSE_MODE, RUSTDESK_HS_LOCAL_CURSOR, RUSTDESK_HS_RELATIVE_MOUSE,
    RUSTDESK_HS_SWAP_BUTTONS, RUSTDESK_HS_TOUCHPAD_SPEED, RUSTDESK_HS_REVERSE_WHEEL, RUSTDESK_HS_WHEEL_SPEED,
    RUSTDESK_HS_WHEEL_FOLLOWS_KEYBOARD, RUSTDESK_HS_PINCH_ZOOM].concat(SHARED_INPUT_KEYS);
}

/** The overridden keys of one section, in section order. */
export function rustDeskHostScopeSectionOverridden(section: RustDeskHostScopeSection, overridden: string[]): string[] {
  return rustDeskHostScopeSectionKeys(section).filter((key: string): boolean => overridden.indexOf(key) >= 0);
}

/** The section title as the menu shows it. */
export function rustDeskHostScopeSectionTitle(section: RustDeskHostScopeSection, revision: number): string {
  if (section === 'display') { return t('rdp.hostscope.group.display', undefined, '显示', revision); }
  if (section === 'quality') { return t('rdp.hostscope.group.quality', undefined, '画质', revision); }
  if (section === 'security') { return t('rdp.hostscope.group.security', undefined, '安全', revision); }
  if (section === 'audio_clipboard') {
    return t('rdp.hostscope.group.audio_clipboard', undefined, '声音与剪贴板', revision);
  }
  return t('rdp.hostscope.group.input', undefined, '输入', revision);
}

function onOff(value: HostSessionValue, revision: number): string {
  return value === true ? t('rdp.hostscope.value.on', undefined, '开', revision) :
    t('rdp.hostscope.value.off', undefined, '关', revision);
}

function controlModeText(mode: number, revision: number): string {
  if (mode === 1) { return t('rdp.rdpcontrolcenter.3f2ef3', undefined, '直接触控', revision); }
  if (mode === 2) { return t('rdp.rdpcontrolcenter.dec974', undefined, '鼠标', revision); }
  return t('rdp.rdpcontrolcenter.d19ab1', undefined, '触控板', revision);
}

const CODEC_NAMES: string[] = ['', 'VP8', 'VP9', 'AV1', 'H.264', 'H.265'];

function qualityText(quality: number, revision: number): string {
  if (quality === 0) { return t('rdp.hostscope.value.quality_low', undefined, '速度优先', revision); }
  if (quality === 1) { return t('rdp.hostscope.value.quality_balanced', undefined, '平衡', revision); }
  if (quality === 2) { return t('rdp.hostscope.value.quality_best', undefined, '画质优先', revision); }
  const percent: number = Math.round(quality / 256);
  return t('rdp.rdpdisplayprofilepanel.c49333', undefined, '自定义', revision) + ' ' + percent.toString() + '%';
}

/** The host's own value as the summary sheet words it. */
export function rustDeskHostScopeValueText(key: string, value: HostSessionValue, revision: number): string {
  const shared: string | null = sharedHostScopeValueText(key, value, revision);
  if (shared !== null) { return shared; }
  if (typeof value === 'boolean') {
    if (key === RUSTDESK_HS_PHONE_ORIENTATION) {
      return value ? t('rdp.hostscope.value.orientation_follow', undefined, '跟随设备', revision) :
        t('rdp.hostscope.value.orientation_landscape', undefined, '横屏', revision);
    }
    return onOff(value, revision);
  }
  if (key === RUSTDESK_HS_CONTROL_MODE && typeof value === 'number') {
    return controlModeText(value as number, revision);
  }
  if (key === RUSTDESK_HS_IMAGE_QUALITY && typeof value === 'number') {
    return qualityText(value as number, revision);
  }
  if (key === RUSTDESK_HS_FPS && typeof value === 'number') {
    return (value as number) > 0 ? (value as number).toString() + ' FPS' :
      t('rdp.hostscope.value.auto', undefined, '自动', revision);
  }
  if (key === RUSTDESK_HS_CODEC && typeof value === 'number') {
    const codec: number = value as number;
    return codec > 0 && codec < CODEC_NAMES.length ? CODEC_NAMES[codec] :
      t('rdp.hostscope.value.auto', undefined, '自动', revision);
  }
  if (key === RUSTDESK_HS_WHEEL_SPEED && typeof value === 'number') { return (value as number).toString() + '%'; }
  if (key === RUSTDESK_HS_TOUCHPAD_SPEED && typeof value === 'number') { return (value as number).toFixed(1) + 'x'; }
  if (key === RUSTDESK_HS_PORTRAIT_MODE) {
    return value === 'portrait' ? t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', revision) :
      t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', revision);
  }
  if (key === RUSTDESK_HS_DESKTOP_FLIP) {
    return value === 'reset' ? t('rdp.hostscope.value.off', undefined, '关', revision) :
      t('rdp.hostscope.value.flipped', undefined, '已翻转', revision);
  }
  if (key === RUSTDESK_HS_LOCAL_VIEW) {
    if (value === 'fit') { return t('rdp.rdpcontrolcenter.6e6e58', undefined, '完整', revision); }
    if (value === 'fill') { return t('rdp.rdpcontrolcenter.7359fb', undefined, '填满', revision); }
    if (value === '100') { return '1:1'; }
    if (value === 'custom') { return t('rdp.rdpdisplayprofilepanel.c49333', undefined, '自定义', revision); }
    return String(value) + '%';
  }
  return String(value);
}
