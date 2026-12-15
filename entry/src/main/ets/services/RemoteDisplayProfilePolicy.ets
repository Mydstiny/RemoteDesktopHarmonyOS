import { t } from './i18n/I18nService';
/**
 * Versioned contract for remote display choices.
 *
 * Remote geometry, RDP Windows DPI, and the local canvas transform are kept
 * in separate fields on purpose.  This module is pure so migration and
 * normalization tests do not need a live session or Preferences instance.
 */

export const REMOTE_DISPLAY_PROFILE_SCHEMA_VERSION: number = 1;
export const REMOTE_DISPLAY_MIN_EDGE: number = 200;
export const REMOTE_DISPLAY_MAX_EDGE: number = 8192;
export const RDP_DESKTOP_SCALE_MIN: number = 100;
export const RDP_DESKTOP_SCALE_MAX: number = 500;

export type RemoteDisplayProtocol = 'rdp' | 'rustdesk';
export type RemoteDisplayDeviceScope = 'phone' | 'tablet' | 'pc' | 'unknown';
export type RemoteDisplayOrientationScope = 'landscape' | 'portrait' | 'any';
export type RemoteDisplayResolutionMode = 'auto' | 'preset' | 'custom';
export type RdpDesktopScaleMode = 'auto' | 'preset' | 'custom';
export type RdpDeviceScaleMode = 'auto' | 'fixed';

export interface RemoteDisplayResolutionProfile {
  mode: RemoteDisplayResolutionMode;
  presetId: string;
  width: number;
  height: number;
}

export interface RdpScaleProfile {
  desktopMode: RdpDesktopScaleMode;
  desktopPercent: number;
  deviceMode: RdpDeviceScaleMode;
  devicePercent: number;
}

export interface RemoteDisplayProfile {
  schemaVersion: number;
  profileId: string;
  hostId: string;
  protocol: RemoteDisplayProtocol;
  targetDisplay: number;
  deviceScope: RemoteDisplayDeviceScope;
  displayScope: string;
  orientationScope: RemoteDisplayOrientationScope;
  resolution: RemoteDisplayResolutionProfile;
  rdpScale: RdpScaleProfile;
  localViewMode: string;
  localViewCustomPercent: number;
  /** PC session window sizing for a manual resolution; absent in profiles saved before it existed. */
  windowSizing?: string;
  /** Last explicitly saved settings default adopted by this host. */
  rdpDefaultsRevision?: number;
  /**
   * Fields this host set on its own (Q1, plan 2026-12-09 §9.4): `resolution`, `rdpScale`, `windowSizing`,
   * `localView`. Only the other fields follow the 设置 default. Absent in profiles saved before host-follow settings:
   * those count as all explicit, so upgrading freezes what every host had.
   */
  explicitFields?: string[];
  createdAt: number;
  updatedAt: number;
}

/** The profile fields a host can set on its own; `localView` is the local 显示缩放 (localViewMode + percent). */
export const RDP_DISPLAY_EXPLICIT_FIELDS: string[] = ['resolution', 'rdpScale', 'windowSizing', 'localView'];
/** The fields the 远端显示方案 panel edits (and 设为所有主机默认 hands to the default). */
export const RDP_DISPLAY_SCHEME_FIELDS: string[] = ['resolution', 'rdpScale', 'windowSizing'];
/**
 * RustDesk's 显示器与分辨率 scheme (M4): requested resolution and window sizing. The chosen remote display
 * (targetDisplay) is a monitor index of that peer and always stays the host's own; it never comes from a default.
 */
export const RUSTDESK_DISPLAY_SCHEME_FIELDS: string[] = ['resolution', 'windowSizing'];

/** The scheme fields of a protocol's display profile. */
export function remoteDisplaySchemeFields(protocol: string): string[] {
  return protocol === 'rustdesk' ? RUSTDESK_DISPLAY_SCHEME_FIELDS.slice() : RDP_DISPLAY_SCHEME_FIELDS.slice();
}

/** The explicit fields of a profile, with a missing list (saved before host-follow) meaning all of them. */
export function remoteDisplayExplicitFields(profile: RemoteDisplayProfile): string[] {
  if (profile.explicitFields === undefined || profile.explicitFields === null ||
    !Array.isArray(profile.explicitFields)) {
    return RDP_DISPLAY_EXPLICIT_FIELDS.slice();
  }
  return RDP_DISPLAY_EXPLICIT_FIELDS.filter((field: string): boolean =>
    (profile.explicitFields as string[]).indexOf(field) >= 0);
}

/** The global 本地显示缩放 a host follows (设置 › 显示缩放). */
export interface RemoteDisplayLocalViewDefault {
  mode: string;
  percent: number;
}

function windowSizingOf(value: string | undefined): string {
  return value === 'fitScaled' || value === 'fitPixels' ? value : 'default';
}

/**
 * Explicit fields of a profile saved before host-follow settings (no `explicitFields`), decided once at upgrade (Q1,
 * lead decision 2026-12-10): a field the host never changed — its value equals the default it would follow now (the
 * saved 设置 default, else the built-in default; local view: the global 显示缩放) — follows; only a field that differs
 * becomes the host's own.
 */
export function legacyRemoteDisplayExplicitFields(profile: RemoteDisplayProfile, defaults: RemoteDisplayProfile | null,
  local: RemoteDisplayLocalViewDefault | null): string[] {
  const base: RemoteDisplayProfile = defaults !== null && defaults.protocol === profile.protocol ? defaults :
    defaultRemoteDisplayProfile(profile.hostId, profile.protocol);
  const explicit: string[] = [];
  const r: RemoteDisplayResolutionProfile = profile.resolution;
  const d: RemoteDisplayResolutionProfile = base.resolution;
  const sameResolution: boolean = r.mode === d.mode && (r.mode === 'auto' ||
    (r.presetId === d.presetId && r.width === d.width && r.height === d.height));
  if (!sameResolution) { explicit.push('resolution'); }
  const sc: RdpScaleProfile = profile.rdpScale;
  const ds: RdpScaleProfile = base.rdpScale;
  if (sc.desktopMode !== ds.desktopMode || sc.desktopPercent !== ds.desktopPercent ||
    sc.deviceMode !== ds.deviceMode || sc.devicePercent !== ds.devicePercent) { explicit.push('rdpScale'); }
  if (windowSizingOf(profile.windowSizing) !== windowSizingOf(base.windowSizing)) { explicit.push('windowSizing'); }
  const localMode: string = local !== null ? local.mode : 'fit';
  const localPercent: number = local !== null ? local.percent : 100;
  if (profile.localViewMode !== localMode ||
    (localMode === 'custom' && Math.round(profile.localViewCustomPercent) !== Math.round(localPercent))) {
    explicit.push('localView');
  }
  return RDP_DISPLAY_EXPLICIT_FIELDS.filter((field: string): boolean => explicit.indexOf(field) >= 0);
}

/** A field list with `fields` added (true) or removed (false), in canonical order. */
export function withRemoteDisplayExplicitFields(current: string[], fields: string[], explicit: boolean): string[] {
  return RDP_DISPLAY_EXPLICIT_FIELDS.filter((field: string): boolean => {
    const touched: boolean = fields.indexOf(field) >= 0;
    if (touched) { return explicit; }
    return current.indexOf(field) >= 0;
  });
}

export interface RemoteDisplayGeometryValidation {
  accepted: boolean;
  width: number;
  height: number;
  reason: string;
  code?: 'accepted' | 'invalid_range' | 'odd_width';
}

function finite(value: number): boolean {
  return Number.isFinite(value);
}

function integer(value: number): boolean {
  return Number.isSafeInteger(value);
}

function clampInteger(value: number, minimum: number, maximum: number, fallback: number): number {
  if (!finite(value)) { return fallback; }
  const rounded: number = Math.round(value);
  return Math.max(minimum, Math.min(maximum, rounded));
}

function normalizeEvenEdge(value: number, fallback: number): number {
  const bounded: number = clampInteger(value, REMOTE_DISPLAY_MIN_EDGE, REMOTE_DISPLAY_MAX_EDGE, fallback);
  return bounded % 2 === 0 ? bounded : bounded - 1;
}

function normalizeProtocol(value: string): RemoteDisplayProtocol {
  return value === 'rustdesk' ? 'rustdesk' : 'rdp';
}

function normalizeDeviceScope(value: string): RemoteDisplayDeviceScope {
  if (value === 'phone' || value === 'tablet' || value === 'pc') { return value; }
  return 'unknown';
}

function normalizeOrientationScope(value: string): RemoteDisplayOrientationScope {
  if (value === 'landscape' || value === 'portrait') { return value; }
  return 'any';
}

function normalizeDeviceScalePercent(value: number, fallback: number = 100): number {
  if (value === 140 || value === 180 || value === 100) { return value; }
  return fallback === 140 || fallback === 180 ? fallback : 100;
}

export function normalizeRdpDeviceScalePercent(value: number, fallback: number = 100): number {
  return normalizeDeviceScalePercent(value, fallback);
}

export function normalizeRdpDesktopScalePercent(value: number, fallback: number = 100): number {
  return clampInteger(value, RDP_DESKTOP_SCALE_MIN, RDP_DESKTOP_SCALE_MAX,
    clampInteger(fallback, RDP_DESKTOP_SCALE_MIN, RDP_DESKTOP_SCALE_MAX, 100));
}

export function isRdpDeviceScalePercent(value: number): boolean {
  return value === 100 || value === 140 || value === 180;
}

export function validateRemoteDisplayGeometry(width: number, height: number,
  fallbackWidth: number = 1920, fallbackHeight: number = 1080): RemoteDisplayGeometryValidation {
  if (!integer(width) || !integer(height) || width < REMOTE_DISPLAY_MIN_EDGE ||
      width > REMOTE_DISPLAY_MAX_EDGE || height < REMOTE_DISPLAY_MIN_EDGE ||
      height > REMOTE_DISPLAY_MAX_EDGE) {
    return { accepted: false, width: normalizeEvenEdge(fallbackWidth, 1920),
      height: clampInteger(fallbackHeight, REMOTE_DISPLAY_MIN_EDGE, REMOTE_DISPLAY_MAX_EDGE, 1080),
      reason: t('settings.remotedisplayprofilepolicy.c5ed39', undefined, '尺寸必须为 200–8192 的整数'), code: 'invalid_range' };
  }
  if (width % 2 !== 0) {
    return { accepted: false, width: width - 1, height,
      reason: t('settings.remotedisplayprofilepolicy.dd1fa2', undefined, '宽度必须为偶数'), code: 'odd_width' };
  }
  return { accepted: true, width, height, reason: 'accepted', code: 'accepted' };
}

export function normalizeRemoteDisplayGeometry(width: number, height: number): RemoteDisplayGeometryValidation {
  const normalizedWidth: number = normalizeEvenEdge(width, 1920);
  const normalizedHeight: number = clampInteger(height, REMOTE_DISPLAY_MIN_EDGE,
    REMOTE_DISPLAY_MAX_EDGE, 1080);
  return {
    accepted: finite(width) && finite(height),
    width: normalizedWidth,
    height: normalizedHeight,
    reason: finite(width) && finite(height) ? 'normalized' : 'invalid_number'
  };
}

export function defaultRemoteDisplayProfile(hostId: string, protocol: string,
  profileId: string = 'default', nowMs: number = 0): RemoteDisplayProfile {
  const now: number = finite(nowMs) && nowMs >= 0 ? nowMs : 0;
  return {
    schemaVersion: REMOTE_DISPLAY_PROFILE_SCHEMA_VERSION,
    profileId,
    hostId,
    protocol: normalizeProtocol(protocol),
    targetDisplay: -1,
    deviceScope: 'unknown',
    displayScope: 'default',
    orientationScope: 'any',
    resolution: { mode: 'auto', presetId: 'auto', width: 1920, height: 1080 },
    rdpScale: { desktopMode: 'auto', desktopPercent: 100, deviceMode: 'auto', devicePercent: 100 },
    localViewMode: 'fit',
    localViewCustomPercent: 100,
    windowSizing: 'default',
    // A new profile follows the 设置 default in every field until the host sets one (Q1).
    explicitFields: [],
    createdAt: now,
    updatedAt: now
  };
}

/**
 * Migrate the released RDP fields into the versioned model.  The legacy
 * values remain valid inputs; unknown or damaged values deliberately become
 * free Auto/100% choices rather than a protected custom request.
 */
export function migrateLegacyRdpDisplayProfile(hostId: string, resolutionId: string,
  legacyPreset: number, remoteUiScale: string, deviceScope: string = 'unknown',
  displayScope: string = 'default', nowMs: number = 0): RemoteDisplayProfile {
  const profile: RemoteDisplayProfile = defaultRemoteDisplayProfile(hostId, 'rdp', 'default', nowMs);
  profile.deviceScope = normalizeDeviceScope(deviceScope);
  profile.displayScope = displayScope.trim().length > 0 ? displayScope.trim() : 'default';
  let id: string = resolutionId;
  if (id.length === 0 || (id !== 'auto' && id.indexOf('x') < 1)) {
    id = legacyPreset === 2 ? '2560x1440' : legacyPreset === 3 ? '3840x2160' :
      legacyPreset === 1 ? '1920x1080' : 'auto';
  }
  if (id === 'auto') {
    profile.resolution = { mode: 'auto', presetId: 'auto', width: 1920, height: 1080 };
  } else {
    const parts: string[] = id.split('x');
    const width: number = parts.length > 0 ? Number(parts[0]) : 1920;
    const height: number = parts.length > 1 ? Number(parts[1]) : 1080;
    const checked: RemoteDisplayGeometryValidation = validateRemoteDisplayGeometry(width, height);
    profile.resolution = checked.accepted ?
      { mode: 'preset', presetId: id, width: checked.width, height: checked.height } :
      { mode: 'auto', presetId: 'auto', width: 1920, height: 1080 };
  }
  if (remoteUiScale === '100' || remoteUiScale === '140' || remoteUiScale === '180') {
    profile.rdpScale = {
      desktopMode: 'preset', desktopPercent: Number(remoteUiScale),
      deviceMode: 'fixed', devicePercent: normalizeDeviceScalePercent(Number(remoteUiScale))
    };
  }
  return profile;
}

export function resolveRdpScaleProfile(desktopMode: string, desktopPercent: number,
  deviceMode: string, devicePercent: number): RdpScaleProfile {
  const normalizedDesktop: number = normalizeRdpDesktopScalePercent(desktopPercent);
  const normalizedDevice: number = normalizeDeviceScalePercent(devicePercent);
  return {
    desktopMode: desktopMode === 'custom' || desktopMode === 'preset' ? desktopMode : 'auto',
    desktopPercent: normalizedDesktop,
    deviceMode: deviceMode === 'fixed' ? 'fixed' : 'auto',
    devicePercent: normalizedDevice
  };
}

export function remoteDisplayRequestStateLabel(state: string): string {
  switch (state) {
    case 'accepted': return t('settings.remotedisplayprofilepolicy.ca47a2', undefined, '已接受');
    case 'queued': return t('settings.remotedisplayprofilepolicy.4dcbbc', undefined, '排队中');
    case 'applied': return t('settings.remotedisplayprofilepolicy.c99c69', undefined, '已应用');
    case 'server_adjusted': return t('settings.remotedisplayprofilepolicy.4c93ae', undefined, '远端已调整');
    case 'rejected': return t('settings.remotedisplayprofilepolicy.16f6a3', undefined, '远端拒绝');
    case 'not_ready': return t('settings.remotedisplayprofilepolicy.8aaad7', undefined, '尚未就绪');
    case 'unsupported': return t('settings.remotedisplayprofilepolicy.ef8274', undefined, '不支持');
    case 'timeout': return t('settings.remotedisplayprofilepolicy.f9c7f6', undefined, '等待超时');
    default: return t('settings.remotedisplayprofilepolicy.6cad6a', undefined, '未应用');
  }
}

/** Windows scale steps every user gets (RDPEDISP DeviceScaleFactor values). */
export const RDP_FREE_DESKTOP_SCALES: number[] = [100, 140, 180];
export function isRdpFreeDesktopScale(percent: number): boolean {
  return RDP_FREE_DESKTOP_SCALES.indexOf(percent) >= 0;
}

// Preserve supported scales from legacy profiles, but never offer custom controls.
export function rdpDesktopScaleSelection(mode: string, percent: number): string {
  return (mode === 'preset' || mode === 'custom') && isRdpFreeDesktopScale(percent) ?
    percent.toString() : 'auto';
}

export function rdpResolutionSelection(id: string): string {
  return id === 'custom' ? 'auto' : id;
}

/** Label of the custom size, e.g. 2560 × 1600. */
export function remoteDisplaySizeLabel(width: number, height: number): string {
  return Math.round(width).toString() + ' × ' + Math.round(height).toString();
}

/** Aspect ratio in the usual short form (16:10, 21:9 …), or W:H reduced when it is not a common one. */
export function remoteDisplayAspectLabel(width: number, height: number): string {
  if (!finite(width) || !finite(height) || width <= 0 || height <= 0) { return ''; }
  const ratio: number = width / height;
  const known: string[] = ['16:9', '16:10', '3:2', '4:3', '5:4', '21:9', '32:9', '1:1'];
  for (const item of known) {
    const parts: string[] = item.split(':');
    // Relative tolerance: ultrawide 3440 × 1440 is sold as 21:9; 16:10 and 3:2 still stay apart.
    const target: number = Number(parts[0]) / Number(parts[1]);
    if (Math.abs(ratio - target) / target < 0.025) { return item; }
  }
  let a: number = Math.round(width);
  let b: number = Math.round(height);
  while (b !== 0) { const t: number = b; b = a % b; a = t; }
  return Math.round(width / a).toString() + ':' + Math.round(height / a).toString();
}

/** Summarize only the choices this build can apply. */
export function rdpDisplayProfileSummary(resolutionId: string, presetLabel: string,
  scaleMode: string, scalePercent: number): string {
  const size: string = rdpResolutionSelection(resolutionId) === 'auto' ?
    t('settings.remotedisplayprofilepolicy.2484f5', undefined, '自适应') : presetLabel;
  const selection: string = rdpDesktopScaleSelection(scaleMode, scalePercent);
  const scale: string = selection === 'auto' ? t('settings.virtualkeyboardsettingssheet.4afad8', undefined, '自动') :
    selection === '100' ? t('settings.remotedisplayprofilepolicy.8beedd', undefined, '标准') :
    selection === '140' ? t('settings.remotedisplayprofilepolicy.0889c3', undefined, '大') :
    t('settings.remotedisplayprofilepolicy.7a5c60', undefined, '特大');
  return size + t('settings.remotedisplayprofilepolicy.1fd1b4', undefined, ' · Windows 缩放 ') + scale;
}
