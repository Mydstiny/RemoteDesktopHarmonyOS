/**
 * MoonlightHostSessionLayer.ets — the host layer of the Moonlight settings (plan 2026-12-09 §4, §9.11, M6).
 *
 * The account's settings record (MoonlightSettingsLocalService) stays the global default. A host keeps only the items
 * it changed in HostSessionOverrideStore; this module turns them into the `host` layer resolveEffectiveMoonlightSettings
 * already knows (account settings → host layer → per-app profile → capability adjustments), and turns an edited
 * settings draft back into items.
 *
 * 分辨率 is one item for four linked fields (resolutionMode, adaptiveResolution, customWidth, customHeight), so a later
 * change of the global resolution never mixes with the host's own. It is stored as `mode|adaptive|width|height`.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import {
  MoonlightAdaptiveResolution, MoonlightResolutionMode, MoonlightSettings,
  moonlightInputControlMode, moonlightKeyboardTarget
} from '../../model/MoonlightModels';
import { MoonlightSettingsLayer, moonlightLayerSettingsValue, moonlightLayerSettingsWithValue } from '../MoonlightSettingsPolicy';
import { HOST_SESSION_GLOBAL_SOURCE_MOONLIGHT, MOONLIGHT_HS_RESOLUTION, hostSessionBuiltinItems } from './HostSessionSettingCatalog';
import { HostSessionSettingItem, HostSessionValue } from './HostSessionSettingPolicy';

/** The field name of 分辨率 in the `moonlightSettings` global source (not a path of the record). */
export const MOONLIGHT_RESOLUTION_FIELD: string = 'video.resolution';
const RESOLUTION_PATHS: string[] =
  ['video.resolutionMode', 'video.adaptiveResolution', 'video.customWidth', 'video.customHeight'];
const RESOLUTION_MODES: string[] = ['host', '720p', '1080p', '1440p', '2160p', 'custom'];
const ADAPTIVE_MODES: string[] = ['host', 'device', 'off'];

/** The resolution a host keeps. */
export interface MoonlightHostResolution {
  mode: MoonlightResolutionMode;
  adaptive: MoonlightAdaptiveResolution;
  width: number;
  height: number;
}

function cloneSettings(settings: MoonlightSettings): MoonlightSettings {
  return JSON.parse(JSON.stringify(settings)) as MoonlightSettings;
}

/** `mode|adaptive|width|height` of the settings' resolution. */
export function encodeMoonlightResolution(settings: MoonlightSettings): string {
  const video = settings.video;
  const adaptive: string = video.adaptiveResolution === undefined ?
    (video.resolutionMode === 'host' ? 'host' : 'off') : video.adaptiveResolution;
  return video.resolutionMode + '|' + adaptive + '|' + video.customWidth.toString() + '|' + video.customHeight.toString();
}

/** null for a value this version cannot use. */
export function parseMoonlightResolution(value: string): MoonlightHostResolution | null {
  const parts: string[] = value.split('|');
  if (parts.length !== 4 || RESOLUTION_MODES.indexOf(parts[0]) < 0 || ADAPTIVE_MODES.indexOf(parts[1]) < 0) { return null; }
  const width: number = Number(parts[2]);
  const height: number = Number(parts[3]);
  if (!Number.isSafeInteger(width) || width < 320 || width > 7680 ||
    !Number.isSafeInteger(height) || height < 240 || height > 4320) { return null; }
  return {
    mode: parts[0] as MoonlightResolutionMode, adaptive: parts[1] as MoonlightAdaptiveResolution,
    width: width, height: height
  };
}

/** The settings-record field an item overrides ('' when it lives elsewhere: portrait, flip, trackpad speed). */
export function moonlightHostItemField(item: HostSessionSettingItem): string {
  const prefix: string = HOST_SESSION_GLOBAL_SOURCE_MOONLIGHT + ':';
  return item.protocol === 'moonlight' && item.globalKey.startsWith(prefix) ? item.globalKey.substring(prefix.length) : '';
}

/** The items that override the settings record, in catalog order. */
export function moonlightHostSettingItems(): HostSessionSettingItem[] {
  return hostSessionBuiltinItems().filter((item: HostSessionSettingItem): boolean => moonlightHostItemField(item) !== '');
}

/** One field of the record as an item value; undefined for an unknown field. */
export function moonlightSettingsFieldValue(settings: MoonlightSettings, field: string): HostSessionValue | undefined {
  if (field === MOONLIGHT_RESOLUTION_FIELD) { return encodeMoonlightResolution(settings); }
  if (field === 'input.controlMode') { return moonlightInputControlMode(settings.input.controlMode, settings.input.touchMode); }
  if (field === 'input.keyboardTarget') { return moonlightKeyboardTarget(settings.input.keyboardTarget); }
  const value: Object | undefined = moonlightLayerSettingsValue(settings, field);
  if (typeof value === 'boolean' || typeof value === 'number' || typeof value === 'string') {
    return value as HostSessionValue;
  }
  return undefined;
}

/** The settings with one field changed; null when the field or value cannot be used. */
export function moonlightSettingsWithField(settings: MoonlightSettings, field: string,
  value: HostSessionValue): MoonlightSettings | null {
  const next: MoonlightSettings = cloneSettings(settings);
  if (field === MOONLIGHT_RESOLUTION_FIELD) {
    const resolution: MoonlightHostResolution | null =
      typeof value === 'string' ? parseMoonlightResolution(value as string) : null;
    if (resolution === null) { return null; }
    next.video.resolutionMode = resolution.mode;
    next.video.adaptiveResolution = resolution.adaptive;
    next.video.customWidth = resolution.width;
    next.video.customHeight = resolution.height;
    return next;
  }
  return moonlightLayerSettingsWithValue(next, field, value) ? next : null;
}

/** The host layer over the account settings; null when the host changed nothing. */
export function moonlightHostLayerFrom(base: MoonlightSettings,
  own: Map<string, HostSessionValue>): MoonlightSettingsLayer | null {
  let values: MoonlightSettings = cloneSettings(base);
  let paths: string[] = [];
  const items: HostSessionSettingItem[] = moonlightHostSettingItems();
  for (let i = 0; i < items.length; i++) {
    const value: HostSessionValue | undefined = own.get(items[i].key);
    if (value === undefined) { continue; }
    const field: string = moonlightHostItemField(items[i]);
    const next: MoonlightSettings | null = moonlightSettingsWithField(values, field, value);
    if (next === null) { continue; }
    values = next;
    paths = paths.concat(items[i].key === MOONLIGHT_HS_RESOLUTION ? RESOLUTION_PATHS : [field]);
  }
  return paths.length === 0 ? null : { scope: 'host', values: values, overriddenPaths: paths };
}

/**
 * The same choice on the page: following the host or this device, the sizes are only what was probed when it was
 * picked, so a size that differs is not a change the user made.
 */
function sameFieldValue(field: string, before: HostSessionValue | undefined, after: HostSessionValue): boolean {
  if (before === after) { return true; }
  if (field !== MOONLIGHT_RESOLUTION_FIELD || typeof before !== 'string' || typeof after !== 'string') { return false; }
  const left: MoonlightHostResolution | null = parseMoonlightResolution(before as string);
  const right: MoonlightHostResolution | null = parseMoonlightResolution(after as string);
  return left !== null && right !== null && left.adaptive !== 'off' && left.adaptive === right.adaptive &&
    left.mode === right.mode;
}

/** The items whose value differs between two settings (what an edited draft changes). */
export function moonlightHostSettingChanges(before: MoonlightSettings,
  after: MoonlightSettings): Map<string, HostSessionValue> {
  const changes: Map<string, HostSessionValue> = new Map<string, HostSessionValue>();
  const items: HostSessionSettingItem[] = moonlightHostSettingItems();
  for (let i = 0; i < items.length; i++) {
    const field: string = moonlightHostItemField(items[i]);
    const value: HostSessionValue | undefined = moonlightSettingsFieldValue(after, field);
    if (value !== undefined && !sameFieldValue(field, moonlightSettingsFieldValue(before, field), value)) {
      changes.set(items[i].key, value);
    }
  }
  return changes;
}

/** `target` with the fields of `keys` taken from `source` (a reset or 应用到所有主机 keeps the rest of the draft). */
export function moonlightSettingsTakingKeys(target: MoonlightSettings, source: MoonlightSettings,
  keys: string[]): MoonlightSettings {
  let next: MoonlightSettings = cloneSettings(target);
  const items: HostSessionSettingItem[] = moonlightHostSettingItems();
  for (let i = 0; i < items.length; i++) {
    if (keys.indexOf(items[i].key) < 0) { continue; }
    const field: string = moonlightHostItemField(items[i]);
    const value: HostSessionValue | undefined = moonlightSettingsFieldValue(source, field);
    const taken: MoonlightSettings | null = value === undefined ? null : moonlightSettingsWithField(next, field, value);
    if (taken !== null) { next = taken; }
  }
  return next;
}
