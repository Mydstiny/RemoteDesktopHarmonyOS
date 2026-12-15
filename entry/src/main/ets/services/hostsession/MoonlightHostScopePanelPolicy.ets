/**
 * MoonlightHostScopePanelPolicy.ets — how the Moonlight control center and the host's settings page show host-follow
 * settings (plan 2026-12-09 §5, M6).
 *
 * The control center's cards (会话 / PC 画面翻转 / 画质 / 控制 / 音频 / 诊断) and the settings page's sections each
 * count the items this host changed on its own; the summary groups by catalog group and lists all of them.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import { t } from '../i18n/I18nService';
import { sharedHostScopeValueText } from './SharedHostScopePolicy';
import {
  HS_CUSTOM_SHORTCUTS,
  HS_TOUCHPAD_GESTURE,
  HS_WINDOW_CHROME,
  MOONLIGHT_HS_PINCH_ZOOM,
  MOONLIGHT_HS_REVERSE_WHEEL,
  MOONLIGHT_HS_WHEEL_SPEED,
  MOONLIGHT_HS_ADDRESS_FAMILY,
  MOONLIGHT_HS_AUDIO,
  MOONLIGHT_HS_AUTO_RECONNECT,
  MOONLIGHT_HS_BACKGROUND_AUDIO,
  MOONLIGHT_HS_BITRATE,
  MOONLIGHT_HS_CAPTURE_KEYBOARD,
  MOONLIGHT_HS_CODEC,
  MOONLIGHT_HS_CONTROL_MODE,
  MOONLIGHT_HS_DESKTOP_FLIP,
  MOONLIGHT_HS_DIAGNOSTICS,
  MOONLIGHT_HS_ENCRYPTION,
  MOONLIGHT_HS_FPS,
  MOONLIGHT_HS_KEYBOARD_TARGET,
  MOONLIGHT_HS_METERED_NETWORK,
  MOONLIGHT_HS_PLAY_ON_HOST,
  MOONLIGHT_HS_PORTRAIT_MODE,
  MOONLIGHT_HS_RECONNECT_BUDGET,
  MOONLIGHT_HS_RESOLUTION,
  MOONLIGHT_HS_TOUCHPAD_SPEED
} from './HostSessionSettingCatalog';
import { HostSessionValue } from './HostSessionSettingPolicy';
import { MoonlightHostResolution, parseMoonlightResolution } from './MoonlightHostSessionLayer';

export type MoonlightHostScopeCard = 'session' | 'flip' | 'quality' | 'control' | 'audio' | 'diagnostics';
/** The sections of the settings page that edit a host (配对与信任 and 数据管理 belong to the account). */
export type MoonlightHostScopeSection = 'video' | 'audio' | 'input' | 'networkSecurity' | 'diagnostics';

export const MOONLIGHT_HOST_SCOPE_CARDS: MoonlightHostScopeCard[] =
  ['session', 'flip', 'quality', 'control', 'audio', 'diagnostics'];
export const MOONLIGHT_HOST_SCOPE_SECTIONS: MoonlightHostScopeSection[] =
  ['video', 'audio', 'input', 'networkSecurity', 'diagnostics'];

/** What a change needs the next stream for; the rest applies to the running one. */
export const MOONLIGHT_LIVE_KEYS: string[] = [
  MOONLIGHT_HS_CONTROL_MODE, MOONLIGHT_HS_KEYBOARD_TARGET, MOONLIGHT_HS_TOUCHPAD_SPEED, MOONLIGHT_HS_DIAGNOSTICS,
  MOONLIGHT_HS_PORTRAIT_MODE, MOONLIGHT_HS_DESKTOP_FLIP, MOONLIGHT_HS_REVERSE_WHEEL, MOONLIGHT_HS_WHEEL_SPEED,
  MOONLIGHT_HS_PINCH_ZOOM, HS_TOUCHPAD_GESTURE, HS_CUSTOM_SHORTCUTS, HS_WINDOW_CHROME
];

/** The items each control-center card counts; the network items only show in the summary. */
export function moonlightHostScopeCardKeys(card: MoonlightHostScopeCard): string[] {
  if (card === 'session') { return [MOONLIGHT_HS_PORTRAIT_MODE]; }
  if (card === 'flip') { return [MOONLIGHT_HS_DESKTOP_FLIP]; }
  if (card === 'quality') {
    return [MOONLIGHT_HS_BITRATE, MOONLIGHT_HS_RESOLUTION, MOONLIGHT_HS_FPS, MOONLIGHT_HS_CODEC];
  }
  if (card === 'control') {
    return [MOONLIGHT_HS_CONTROL_MODE, MOONLIGHT_HS_KEYBOARD_TARGET, MOONLIGHT_HS_CAPTURE_KEYBOARD,
      MOONLIGHT_HS_TOUCHPAD_SPEED, MOONLIGHT_HS_REVERSE_WHEEL, MOONLIGHT_HS_WHEEL_SPEED, MOONLIGHT_HS_PINCH_ZOOM,
      HS_TOUCHPAD_GESTURE, HS_CUSTOM_SHORTCUTS];
  }
  if (card === 'audio') { return [MOONLIGHT_HS_AUDIO, MOONLIGHT_HS_PLAY_ON_HOST, MOONLIGHT_HS_BACKGROUND_AUDIO]; }
  return [MOONLIGHT_HS_DIAGNOSTICS];
}

/** The items each settings-page section edits. */
export function moonlightHostScopeSectionKeys(section: string): string[] {
  if (section === 'video') {
    return [MOONLIGHT_HS_BITRATE, MOONLIGHT_HS_FPS, MOONLIGHT_HS_CODEC, MOONLIGHT_HS_RESOLUTION];
  }
  if (section === 'audio') { return moonlightHostScopeCardKeys('audio'); }
  if (section === 'input') {
    return [MOONLIGHT_HS_CONTROL_MODE, MOONLIGHT_HS_KEYBOARD_TARGET, MOONLIGHT_HS_CAPTURE_KEYBOARD];
  }
  if (section === 'networkSecurity') {
    return [MOONLIGHT_HS_ADDRESS_FAMILY, MOONLIGHT_HS_METERED_NETWORK, MOONLIGHT_HS_AUTO_RECONNECT,
      MOONLIGHT_HS_RECONNECT_BUDGET, MOONLIGHT_HS_ENCRYPTION];
  }
  return section === 'diagnostics' ? [MOONLIGHT_HS_DIAGNOSTICS] : [];
}

/** Those of `keys` this host changed on its own, in card order. */
export function moonlightHostScopeOwn(keys: string[], overridden: string[]): string[] {
  return keys.filter((key: string): boolean => overridden.indexOf(key) >= 0);
}

/** Whether changing these items back needs the next connection. */
export function moonlightHostScopeNeedsReconnect(keys: string[]): boolean {
  return keys.some((key: string): boolean => MOONLIGHT_LIVE_KEYS.indexOf(key) < 0);
}

function resolutionText(value: string, revision: number): string {
  const resolution: MoonlightHostResolution | null = parseMoonlightResolution(value);
  if (resolution === null) { return value; }
  if (resolution.adaptive === 'host') {
    return t('moonlight.moonlightsettingspage.c47477', undefined, '适配远端', revision);
  }
  if (resolution.adaptive === 'device') {
    return t('moonlight.moonlightappcatalogpage.28250d', undefined, '适配当前设备', revision);
  }
  if (resolution.mode === 'custom') { return resolution.width.toString() + '×' + resolution.height.toString(); }
  if (resolution.mode === 'host') { return t('moonlight.moonlightcontrolcenter.3e20d2', undefined, '跟随主机', revision); }
  return resolution.mode === '2160p' ? '4K' : resolution.mode;
}

function choiceText(key: string, text: string, revision: number): string {
  if (key === MOONLIGHT_HS_CONTROL_MODE) {
    if (text === 'keyboardMouse') { return t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', revision); }
    if (text === 'trackpad') { return t('moonlight.moonlightcontrolcenter.10a6c4', undefined, '虚拟触控板', revision); }
    return t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', revision);
  }
  if (key === MOONLIGHT_HS_KEYBOARD_TARGET) {
    if (text === 'windows') { return 'Windows'; }
    if (text === 'macos') { return 'macOS'; }
    return t('moonlight.moonlightsettingspage.dd515c', undefined, '待选择', revision);
  }
  if (key === MOONLIGHT_HS_CODEC) {
    if (text === 'h264') { return 'H.264'; }
    if (text === 'hevc') { return 'H.265 / HEVC'; }
    if (text === 'av1') { return 'AV1'; }
    return t('moonlight.moonlightlaunchsheet.4afad8', undefined, '自动', revision);
  }
  if (key === MOONLIGHT_HS_ADDRESS_FAMILY) {
    if (text === 'ipv4') { return 'IPv4'; }
    if (text === 'ipv6') { return 'IPv6'; }
    return t('moonlight.moonlightlaunchsheet.4afad8', undefined, '自动', revision);
  }
  if (key === MOONLIGHT_HS_METERED_NETWORK) {
    if (text === 'allow') { return t('moonlight.moonlightsettingspage.2c28b7', undefined, '始终允许', revision); }
    if (text === 'deny') { return t('moonlight.moonlightsettingspage.572daa', undefined, '禁止串流', revision); }
    return t('moonlight.moonlightsettingspage.393704', undefined, '每次询问', revision);
  }
  if (key === MOONLIGHT_HS_ENCRYPTION) {
    if (text === 'required') {
      return t('moonlight.moonlightsettingspage.stream_encryption_required', undefined, '要求加密', revision);
    }
    if (text === 'compatible') { return t('moonlight.moonlightsettingspage.396047', undefined, '兼容旧主机', revision); }
    return t('moonlight.moonlightsettingspage.ca3da1', undefined, '自动协商', revision);
  }
  if (key === MOONLIGHT_HS_PORTRAIT_MODE) {
    return text === 'portrait' ? t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', revision) :
      t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', revision);
  }
  if (key === MOONLIGHT_HS_DESKTOP_FLIP) { return t('rdp.hostscope.value.flipped', undefined, '已翻转', revision); }
  return text;
}

/** The host's own value as the summary words it. */
export function moonlightHostScopeValueText(key: string, value: HostSessionValue, revision: number): string {
  const shared: string | null = sharedHostScopeValueText(key, value, revision);
  if (shared !== null) { return shared; }
  if (typeof value === 'boolean') {
    return value ? t('rdp.hostscope.value.on', undefined, '开', revision) :
      t('rdp.hostscope.value.off', undefined, '关', revision);
  }
  if (typeof value === 'number') {
    if (key === MOONLIGHT_HS_BITRATE) { return (value / 1000).toString() + ' Mbps'; }
    if (key === MOONLIGHT_HS_FPS) { return value.toString() + ' FPS'; }
    if (key === MOONLIGHT_HS_WHEEL_SPEED) { return value.toString() + '%'; }
    if (key === MOONLIGHT_HS_TOUCHPAD_SPEED) { return value.toFixed(1) + 'x'; }
    if (key === MOONLIGHT_HS_RECONNECT_BUDGET) {
      return (value / 1000).toString() + t('moonlight.moonlighthostaddflow.d9ad50', undefined, ' 秒', revision);
    }
    return value.toString();
  }
  return key === MOONLIGHT_HS_RESOLUTION ? resolutionText(value, revision) : choiceText(key, value, revision);
}
