/**
 * RdpHostScopePanelPolicy.ets — how the RDP 控制中心 shows host-follow settings (plan 2026-12-09 §5, M3).
 *
 * The panel keeps its own cards (控制与显示, RDP 通道, 远端会话参数, 连接); each card's header counts the items
 * of that card this host changed on its own. The summary sheet groups rows by the catalog group instead.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import { t } from '../i18n/I18nService';
import { SHARED_INPUT_KEYS, sharedHostScopeValueText } from './SharedHostScopePolicy';
import {
  HS_AUTO_RECEIVE,
  RDP_HS_AUDIO,
  RDP_HS_AUTH_IDENTITY,
  RDP_HS_CLIPBOARD,
  RDP_HS_COLOR_DEPTH,
  RDP_HS_CONTROL_MODE,
  RDP_HS_DIAGNOSTICS,
  RDP_HS_FOLLOW_WINDOW,
  RDP_HS_GRAPHICS_MODE,
  RDP_HS_LOCAL_VIEW,
  RDP_HS_MIC,
  RDP_HS_MULTI_MONITOR,
  RDP_HS_PINCH_ZOOM,
  RDP_HS_PORTRAIT_FIT,
  RDP_HS_PORTRAIT_FOLLOW,
  RDP_HS_PORTRAIT_MODE,
  RDP_HS_REMOTE_DISPLAY,
  RDP_HS_REVERSE_WHEEL,
  RDP_HS_SHARED_FOLDER,
  RDP_HS_TLS_WITHOUT_NLA,
  RDP_HS_TOUCHPAD_SPEED,
  RDP_HS_TRANSPORT,
  RDP_HS_WHEEL_SPEED
} from './HostSessionSettingCatalog';
import { HostSessionGroup, HostSessionValue } from './HostSessionSettingPolicy';

export type RdpHostScopeCard = 'connection' | 'control' | 'channel' | 'session';

export const RDP_HOST_SCOPE_CARDS: RdpHostScopeCard[] = ['connection', 'control', 'channel', 'session'];

/** The items each 控制中心 card shows; every registered RDP item is on exactly one card. */
export function rdpHostScopeCardKeys(card: RdpHostScopeCard): string[] {
  if (card === 'connection') { return [RDP_HS_TRANSPORT, RDP_HS_GRAPHICS_MODE]; }
  if (card === 'control') {
    return [RDP_HS_CONTROL_MODE, RDP_HS_LOCAL_VIEW, RDP_HS_PINCH_ZOOM, RDP_HS_REVERSE_WHEEL, RDP_HS_WHEEL_SPEED,
      RDP_HS_TOUCHPAD_SPEED, RDP_HS_PORTRAIT_MODE, RDP_HS_PORTRAIT_FOLLOW, RDP_HS_PORTRAIT_FIT]
      .concat(SHARED_INPUT_KEYS);
  }
  if (card === 'channel') { return [RDP_HS_CLIPBOARD, HS_AUTO_RECEIVE, RDP_HS_DIAGNOSTICS]; }
  return [RDP_HS_REMOTE_DISPLAY, RDP_HS_FOLLOW_WINDOW, RDP_HS_MULTI_MONITOR, RDP_HS_COLOR_DEPTH,
    RDP_HS_AUTH_IDENTITY, RDP_HS_TLS_WITHOUT_NLA, RDP_HS_AUDIO, RDP_HS_MIC, RDP_HS_SHARED_FOLDER];
}

/** The overridden keys of one card, in card order. */
export function rdpHostScopeCardOverridden(card: RdpHostScopeCard, overridden: string[]): string[] {
  return rdpHostScopeCardKeys(card).filter((key: string): boolean => overridden.indexOf(key) >= 0);
}

/** A key's dot: shown only while the host has its own value. */
export function rdpHostScopeDotVisible(key: string, overridden: string[]): boolean {
  return overridden.indexOf(key) >= 0;
}

/** 本主机单独设置 / 跟随默认: the subtitle of the Pro 远端显示方案 entry. */
export function rdpDisplaySchemeScopeText(own: boolean, revision: number): string {
  return own ? t('rdp.hostscope.scheme_own', undefined, '本主机单独设置', revision) :
    t('rdp.hostscope.scheme_default', undefined, '跟随默认', revision);
}

export function rdpHostScopeGroupTitle(group: HostSessionGroup, revision: number): string {
  if (group === 'display') { return t('rdp.hostscope.group.display', undefined, '显示', revision); }
  if (group === 'quality') { return t('rdp.hostscope.group.quality', undefined, '画质', revision); }
  if (group === 'input') { return t('rdp.hostscope.group.input', undefined, '输入', revision); }
  if (group === 'audio_clipboard') { return t('rdp.hostscope.group.audio_clipboard', undefined, '声音与剪贴板', revision); }
  if (group === 'network') { return t('rdp.hostscope.group.network', undefined, '网络', revision); }
  return t('rdp.hostscope.group.security', undefined, '安全', revision);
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

/** The host's own value as the summary sheet words it. */
export function rdpHostScopeValueText(key: string, value: HostSessionValue, revision: number): string {
  const shared: string | null = sharedHostScopeValueText(key, value, revision);
  if (shared !== null) { return shared; }
  if (typeof value === 'boolean') { return onOff(value, revision); }
  if (key === RDP_HS_CONTROL_MODE && typeof value === 'number') { return controlModeText(value as number, revision); }
  if (key === RDP_HS_COLOR_DEPTH && typeof value === 'number') {
    return (value as number).toString() + t('rdp.hostscope.value.bits', undefined, ' 位', revision);
  }
  if (key === RDP_HS_MULTI_MONITOR && typeof value === 'number') {
    return (value as number) >= 2 ? (value as number).toString() + t('rdp.hostscope.value.screens', undefined, ' 块屏幕',
      revision) : t('rdp.hostscope.value.single_screen', undefined, '单屏', revision);
  }
  if (key === RDP_HS_WHEEL_SPEED && typeof value === 'number') { return (value as number).toString() + '%'; }
  if (key === RDP_HS_TOUCHPAD_SPEED && typeof value === 'number') { return (value as number).toFixed(1) + 'x'; }
  if (key === RDP_HS_PORTRAIT_MODE) {
    return value === 'portrait' ? t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', revision) :
      t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', revision);
  }
  if (key === RDP_HS_PORTRAIT_FIT) {
    return value === 'fit' ? t('settings.remoteportraitdisplaysetting.rdp_fit_contain', undefined, '完整缩小', revision) :
      t('settings.remoteportraitdisplaysetting.rdp_fit_fill', undefined, '适应竖屏', revision);
  }
  if (key === RDP_HS_LOCAL_VIEW) {
    if (value === 'fit') { return t('rdp.rdpcontrolcenter.6e6e58', undefined, '完整', revision); }
    if (value === 'fill') { return t('rdp.rdpcontrolcenter.7359fb', undefined, '填满', revision); }
    if (value === '100') { return '1:1'; }
    if (value === 'custom') { return t('rdp.rdpdisplayprofilepanel.c49333', undefined, '自定义', revision); }
    return String(value) + '%';
  }
  if (key === RDP_HS_TRANSPORT) {
    return value === 'auto' ? t('rdp.rdptransportpicker.c7ee87', undefined, '自动尝试 UDP（测试版）', revision) :
      t('rdp.rdptransportpicker.2e5bd9', undefined, '仅 TCP', revision);
  }
  return String(value);
}
