/**
 * VncHostScopePanelPolicy.ets — how the VNC / Mac session panels show host-follow settings
 * (plan 2026-12-09 §5, M5).
 *
 * MacInspector groups its cards into 显示 / 画质 / 输入 / 声音与剪贴板. Each card header counts the
 * items of that card this host changed on its own; the summary sheet groups by catalog group.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import { t } from '../i18n/I18nService';
import { SHARED_INPUT_KEYS, sharedHostScopeValueText } from './SharedHostScopePolicy';
import {
  VNC_HS_PINCH_ZOOM,
  VNC_HS_CLIPBOARD,
  VNC_HS_COLOR_DEPTH,
  VNC_HS_CONTROL_MODE,
  VNC_HS_CUSTOM_SCALE,
  VNC_HS_DIAGNOSTICS,
  VNC_HS_DISPLAY_SCALE,
  VNC_HS_ENCODING,
  VNC_HS_FRAME_RATE,
  VNC_HS_JPEG_ENABLED,
  VNC_HS_JPEG_QUALITY,
  VNC_HS_LOCAL_CURSOR,
  VNC_HS_MONITOR,
  VNC_HS_PORTRAIT_MODE,
  VNC_HS_QUALITY_PRESET,
  VNC_HS_REVERSE_WHEEL,
  VNC_HS_WHEEL_SPEED
} from './HostSessionSettingCatalog';
import { HostSessionProtocol, HostSessionValue } from './HostSessionSettingPolicy';

export type LayerHostScopeSection = 'display' | 'quality' | 'input' | 'audio_clipboard';

export const LAYER_HOST_SCOPE_SECTIONS: LayerHostScopeSection[] = ['display', 'quality', 'input', 'audio_clipboard'];

/** The items each panel card shows; every registered VNC item is in exactly one card. */
export function layerHostScopeSectionKeys(protocol: HostSessionProtocol, section: LayerHostScopeSection): string[] {
  if (protocol !== 'vnc') { return []; }
  if (section === 'display') {
    return [VNC_HS_DISPLAY_SCALE, VNC_HS_CUSTOM_SCALE, VNC_HS_MONITOR, VNC_HS_PORTRAIT_MODE];
  }
  if (section === 'quality') {
    return [VNC_HS_QUALITY_PRESET, VNC_HS_ENCODING, VNC_HS_COLOR_DEPTH, VNC_HS_FRAME_RATE,
      VNC_HS_JPEG_ENABLED, VNC_HS_JPEG_QUALITY, VNC_HS_LOCAL_CURSOR, VNC_HS_DIAGNOSTICS];
  }
  if (section === 'input') {
    return [VNC_HS_CONTROL_MODE, VNC_HS_REVERSE_WHEEL, VNC_HS_WHEEL_SPEED, VNC_HS_PINCH_ZOOM]
      .concat(SHARED_INPUT_KEYS);
  }
  return [VNC_HS_CLIPBOARD];
}

/** The overridden keys of one card, in card order. */
export function layerHostScopeSectionOverridden(protocol: HostSessionProtocol, section: LayerHostScopeSection,
  overridden: string[]): string[] {
  return layerHostScopeSectionKeys(protocol, section).filter((key: string): boolean => overridden.indexOf(key) >= 0);
}

function onOff(value: HostSessionValue, revision: number): string {
  return value === true ? t('rdp.hostscope.value.on', undefined, '开', revision) :
    t('rdp.hostscope.value.off', undefined, '关', revision);
}

function controlModeText(mode: number, revision: number): string {
  if (mode === 1) { return t('rdp.remotedesktop.580c1a', undefined, '触控', revision); }
  if (mode === 2) { return t('rdp.rdpcontrolcenter.dec974', undefined, '鼠标', revision); }
  return t('rdp.rdpcontrolcenter.d19ab1', undefined, '触控板', revision);
}

/** 画质预设 choices as 设置 and the panel name them. */
export function vncQualityPresetText(preset: string, revision: number): string {
  if (preset === 'speed') { return t('vnc.vncsettingssheet.a5a449', undefined, '极速', revision); }
  if (preset === 'quality') { return t('vnc.vncsettingssheet.82f516', undefined, '质量', revision); }
  if (preset === 'custom') { return t('vnc.vncsettingssheet.c49333', undefined, '自定义', revision); }
  return t('vnc.vncsettingssheet.48bf60', undefined, '均衡', revision);
}

/** 编码偏好 choices as the panel names them. */
export function vncEncodingText(encoding: string, revision: number): string {
  if (encoding === 'zrle') { return 'ZRLE'; }
  if (encoding === 'hextile') { return 'Hextile'; }
  if (encoding === 'tight') { return 'Tight'; }
  if (encoding === 'raw') { return 'RAW'; }
  return t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', revision);
}

/** 色深 choices as the panel names them. */
export function vncColorDepthText(depth: string, revision: number): string {
  if (depth === '32') { return t('vnc.vncsettingssheet.18f118', undefined, '32 位', revision); }
  if (depth === '16') { return t('vnc.vncsettingssheet.998340', undefined, '16 位', revision); }
  if (depth === '8') { return t('vnc.vncsettingssheet.6ae512', undefined, '8 位', revision); }
  return t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', revision);
}

/** 帧率上限 choices as the panel names them (0 = no limit). */
export function vncFrameRateText(fps: number, revision: number): string {
  return fps > 0 ? fps.toString() : t('vnc.vncsettingssheet.09c4fc', undefined, '不限', revision);
}

/** 本地光标 choices as the panel names them. */
export function vncLocalCursorText(mode: string, revision: number): string {
  if (mode === 'arrow') { return t('vnc.vncsettingssheet.890a61', undefined, '箭头', revision); }
  if (mode === 'circle') { return t('vnc.vncsettingssheet.8fba6c', undefined, '圆点', revision); }
  if (mode === 'hidden') { return t('vnc.vncsettingssheet.bb0e7e', undefined, '隐藏', revision); }
  return t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', revision);
}

/** The choices of the panel's 画质 rows, in the order 设置 shows them. */
export const VNC_QUALITY_PRESET_VALUES: string[] = ['speed', 'balanced', 'quality', 'custom'];
export const VNC_ENCODING_VALUES: string[] = ['auto', 'zrle', 'raw', 'hextile', 'tight'];
export const VNC_COLOR_DEPTH_VALUES: string[] = ['auto', '32', '16', '8'];
export const VNC_FRAME_RATE_VALUES: number[] = [15, 30, 60, 0];
export const VNC_LOCAL_CURSOR_VALUES: string[] = ['auto', 'arrow', 'circle', 'hidden'];
/** JPEG 质量 as three steps; 设置 keeps the 0–9 slider. */
export const VNC_JPEG_QUALITY_STEPS: number[] = [3, 6, 9];

/** The step nearest to a 0–9 JPEG quality. */
export function vncJpegQualityStepIndex(quality: number): number {
  let best: number = 0;
  for (let i = 1; i < VNC_JPEG_QUALITY_STEPS.length; i++) {
    if (Math.abs(VNC_JPEG_QUALITY_STEPS[i] - quality) < Math.abs(VNC_JPEG_QUALITY_STEPS[best] - quality)) { best = i; }
  }
  return best;
}

function displayScaleText(value: string, revision: number): string {
  if (value === '100') { return '100%'; }
  if (value === 'integer') { return t('rdp.remotedesktop.58306b', undefined, '整数', revision); }
  if (value === 'custom') { return t('rdp.rdpdisplayprofilepanel.c49333', undefined, '自定义', revision); }
  if (value === 'fill') { return t('vnc.inspector.scale_fill', undefined, '铺满屏幕', revision); }
  return t('rdp.remotedesktop.a4fe59', undefined, '适应', revision);
}

/** The host's own value as the summary sheet words it. */
export function layerHostScopeValueText(protocol: HostSessionProtocol, key: string, value: HostSessionValue,
  revision: number): string {
  const shared: string | null = sharedHostScopeValueText(key, value, revision);
  if (shared !== null) { return shared; }
  if (typeof value === 'boolean') { return onOff(value, revision); }
  if (key === VNC_HS_CONTROL_MODE) {
    return typeof value === 'number' ? controlModeText(value as number, revision) : String(value);
  }
  const text: string = String(value);
  if (key === VNC_HS_DISPLAY_SCALE) { return displayScaleText(text, revision); }
  if (key === VNC_HS_CUSTOM_SCALE || key === VNC_HS_WHEEL_SPEED) { return text + '%'; }
  if (key === VNC_HS_PORTRAIT_MODE) {
    return value === 'portrait' ? t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', revision) :
      t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', revision);
  }
  if (key === VNC_HS_MONITOR && typeof value === 'number') {
    return (value as number) >= 0 ? '#' + ((value as number) + 1).toString() :
      t('rdp.hostscope.value.auto', undefined, '自动', revision);
  }
  if (key === VNC_HS_QUALITY_PRESET) { return vncQualityPresetText(text, revision); }
  if (key === VNC_HS_ENCODING) { return vncEncodingText(text, revision); }
  if (key === VNC_HS_COLOR_DEPTH) { return vncColorDepthText(text, revision); }
  if (key === VNC_HS_FRAME_RATE && typeof value === 'number') { return vncFrameRateText(value as number, revision); }
  if (key === VNC_HS_LOCAL_CURSOR) { return vncLocalCursorText(text, revision); }
  return text;
}
