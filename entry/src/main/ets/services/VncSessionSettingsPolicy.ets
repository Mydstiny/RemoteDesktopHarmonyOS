import {
  VncColorDepth,
  VncDisplayScaleMode,
  VncHostValues,
  VncImageQualityPreset,
  VncLocalCursorMode,
  VncPreferredEncoding,
  VncScalingMode,
  VncSecurityPolicy,
  VncSettingsValues
} from './VncModelPolicy';

export interface EffectiveVncSessionSettings {
  viewOnly: boolean;
  clipboardEnabled: boolean;
  securityPolicy: VncSecurityPolicy;
  tls: boolean;
  controlMode: number;
  displayScaleMode: VncDisplayScaleMode;
  customScalePercent: number;
  imageQualityPreset: VncImageQualityPreset;
  preferredEncoding: VncPreferredEncoding;
  colorDepth: VncColorDepth;
  frameRateLimit: number;
  jpegQuality: number;
  jpegEnabled: boolean;
  localCursorMode: VncLocalCursorMode;
  touchpadSpeed: number;
  reverseWheel: boolean;
  swapMouseButtons: boolean;
  showDiagnostics: boolean;
  diagnosticsExpanded: boolean;
  diagnosticsRefreshMs: number;
  diagnosticsMetricMask: number;
}

function displayModeFromHost(host: VncHostValues): VncDisplayScaleMode {
  if (host.scalingMode === 'integer') { return 'integer'; }
  if (host.scalingMode === 'one_to_one' || host.scalingMode === 'pan') { return '100'; }
  return 'fit';
}

/** Resolve one immutable VNC-only preference snapshot at route entry. */
export function resolveEffectiveVncSessionSettings(settings: VncSettingsValues,
  host: VncHostValues): EffectiveVncSessionSettings {
  return {
    viewOnly: host.viewOnly,
    clipboardEnabled: host.clipboardEnabled,
    securityPolicy: host.securityPolicy,
    tls: host.tls,
    controlMode: settings.controlMode,
    displayScaleMode: host.displayOverrideEnabled ?
      displayModeFromHost(host) : settings.displayScaleMode,
    customScalePercent: settings.customScalePercent,
    imageQualityPreset: settings.imageQualityPreset,
    preferredEncoding: settings.preferredEncoding,
    colorDepth: settings.colorDepth,
    frameRateLimit: settings.frameRateLimit,
    jpegQuality: settings.jpegQuality,
    jpegEnabled: settings.jpegEnabled,
    localCursorMode: settings.localCursorMode,
    touchpadSpeed: settings.touchpadSpeed,
    reverseWheel: settings.reverseWheel,
    swapMouseButtons: settings.swapMouseButtons,
    showDiagnostics: settings.showDiagnostics,
    diagnosticsExpanded: settings.diagnosticsExpanded,
    diagnosticsRefreshMs: settings.diagnosticsRefreshMs,
    diagnosticsMetricMask: settings.diagnosticsMetricMask
  };
}

// ---- 会话设置跟随主机 (plan 2026-12-09 M5) ----

/** The VNC settings fields a host can change on its own; HostSessionSettingCatalog addresses them `vncSettings:<field>`. */
export const VNC_SESSION_DEFAULT_FIELDS: string[] = ['displayScaleMode', 'customScalePercent', 'imageQualityPreset',
  'preferredEncoding', 'colorDepth', 'frameRateLimit', 'jpegQuality', 'jpegEnabled', 'localCursorMode',
  'showDiagnostics', 'controlMode', 'clipboardEnabled'];

/** One field of the global VNC settings as the override layer reads it; undefined for a field it does not know. */
export function vncSettingsSessionDefault(values: VncSettingsValues, field: string): boolean | number | string | undefined {
  if (field === 'displayScaleMode') { return values.displayScaleMode; }
  if (field === 'customScalePercent') { return values.customScalePercent; }
  if (field === 'imageQualityPreset') { return values.imageQualityPreset; }
  if (field === 'preferredEncoding') { return values.preferredEncoding; }
  if (field === 'colorDepth') { return values.colorDepth; }
  if (field === 'frameRateLimit') { return values.frameRateLimit; }
  if (field === 'jpegQuality') { return values.jpegQuality; }
  if (field === 'jpegEnabled') { return values.jpegEnabled; }
  if (field === 'localCursorMode') { return values.localCursorMode; }
  if (field === 'showDiagnostics') { return values.showDiagnostics; }
  if (field === 'controlMode') { return values.controlMode; }
  if (field === 'clipboardEnabled') { return values.clipboardEnabled; }
  return undefined;
}

/**
 * The global VNC settings with one field changed (「应用到所有主机」), or null when the field or value does not fit.
 * The display scale also keeps the legacy `scalingMode` in step, as the old session cycle did.
 */
export function vncSettingsWithSessionDefault(values: VncSettingsValues, field: string,
  value: boolean | number | string): VncSettingsValues | null {
  const next: VncSettingsValues = copyVncSettingsValues(values);
  if (field === 'displayScaleMode' && (value === 'fit' || value === '100' || value === 'integer' || value === 'custom')) {
    next.displayScaleMode = value as VncDisplayScaleMode;
    next.scalingMode = value === '100' ? 'one_to_one' : (value === 'integer' ? 'integer' : 'fit');
  } else if (field === 'customScalePercent' && typeof value === 'number') {
    next.customScalePercent = value as number;
  } else if (field === 'imageQualityPreset' && typeof value === 'string') {
    next.imageQualityPreset = value as VncImageQualityPreset;
  } else if (field === 'preferredEncoding' && typeof value === 'string') {
    next.preferredEncoding = value as VncPreferredEncoding;
  } else if (field === 'colorDepth' && typeof value === 'string') {
    next.colorDepth = value as VncColorDepth;
  } else if (field === 'frameRateLimit' && typeof value === 'number') {
    next.frameRateLimit = value as number;
  } else if (field === 'jpegQuality' && typeof value === 'number') {
    next.jpegQuality = value as number;
  } else if (field === 'jpegEnabled' && typeof value === 'boolean') {
    next.jpegEnabled = value as boolean;
  } else if (field === 'localCursorMode' && typeof value === 'string') {
    next.localCursorMode = value as VncLocalCursorMode;
  } else if (field === 'showDiagnostics' && typeof value === 'boolean') {
    next.showDiagnostics = value as boolean;
  } else if (field === 'controlMode' && typeof value === 'number') {
    next.controlMode = value as number;
  } else if (field === 'clipboardEnabled' && typeof value === 'boolean') {
    next.clipboardEnabled = value as boolean;
  } else {
    return null;
  }
  return next;
}

export function copyVncSettingsValues(v: VncSettingsValues): VncSettingsValues {
  return {
    defaultTransport: v.defaultTransport, defaultPort: v.defaultPort, connectTimeoutMs: v.connectTimeoutMs,
    authTimeoutMs: v.authTimeoutMs, firstFrameTimeoutMs: v.firstFrameTimeoutMs, viewOnly: v.viewOnly,
    controlMode: v.controlMode, showDiagnostics: v.showDiagnostics, scalingMode: v.scalingMode,
    displayScaleMode: v.displayScaleMode, customScalePercent: v.customScalePercent,
    imageQualityPreset: v.imageQualityPreset, preferredEncoding: v.preferredEncoding, colorDepth: v.colorDepth,
    frameRateLimit: v.frameRateLimit, jpegQuality: v.jpegQuality, jpegEnabled: v.jpegEnabled,
    localCursorMode: v.localCursorMode, touchpadSpeed: v.touchpadSpeed, reverseWheel: v.reverseWheel,
    swapMouseButtons: v.swapMouseButtons, diagnosticsExpanded: v.diagnosticsExpanded,
    diagnosticsRefreshMs: v.diagnosticsRefreshMs, diagnosticsMetricMask: v.diagnosticsMetricMask,
    clipboardEnabled: v.clipboardEnabled, securityPolicy: v.securityPolicy, defaultGatewayId: v.defaultGatewayId,
    repeaterMode: v.repeaterMode, syncPreferences: v.syncPreferences, syncHosts: v.syncHosts,
    syncGateways: v.syncGateways, syncSecrets: v.syncSecrets, syncTrust: v.syncTrust
  };
}

/** A resolved host-follow value (host's own ?? 设置 default ?? built-in) as the snapshot carries it. */
export type VncHostLayerValue = boolean | number | string;

function layerString(layer: Map<string, VncHostLayerValue>, key: string, fallback: string): string {
  const value: VncHostLayerValue | undefined = layer.get(key);
  return typeof value === 'string' ? value as string : fallback;
}

function layerNumber(layer: Map<string, VncHostLayerValue>, key: string, fallback: number): number {
  const value: VncHostLayerValue | undefined = layer.get(key);
  return typeof value === 'number' ? value as number : fallback;
}

function layerBool(layer: Map<string, VncHostLayerValue>, key: string, fallback: boolean): boolean {
  const value: VncHostLayerValue | undefined = layer.get(key);
  return typeof value === 'boolean' ? value as boolean : fallback;
}

/**
 * The route-entry snapshot with the host-follow values (item keys of HostSessionSettingCatalog VNC_HS_*) laid over
 * it. The layer already resolved each item (host's own ?? 设置 default), so the host record's display override is
 * not consulted again here: it moved into the layer once (VncHostSessionMigration).
 */
export function applyVncHostLayer(effective: EffectiveVncSessionSettings,
  layer: Map<string, VncHostLayerValue>): EffectiveVncSessionSettings {
  const display: string = layerString(layer, 'displayScale', effective.displayScaleMode);
  const preset: string = layerString(layer, 'qualityPreset', effective.imageQualityPreset);
  const encoding: string = layerString(layer, 'preferredEncoding', effective.preferredEncoding);
  const depth: string = layerString(layer, 'colorDepth', effective.colorDepth);
  const cursor: string = layerString(layer, 'localCursorMode', effective.localCursorMode);
  return {
    viewOnly: effective.viewOnly,
    clipboardEnabled: layerBool(layer, 'clipboardEnabled', effective.clipboardEnabled),
    securityPolicy: effective.securityPolicy,
    tls: effective.tls,
    controlMode: Math.max(0, Math.min(2, Math.floor(layerNumber(layer, 'controlMode', effective.controlMode)))),
    displayScaleMode: display === '100' || display === 'integer' || display === 'custom' ?
      display as VncDisplayScaleMode : 'fit',
    customScalePercent: layerNumber(layer, 'customScalePercent', effective.customScalePercent),
    imageQualityPreset: preset === 'speed' || preset === 'quality' || preset === 'custom' ?
      preset as VncImageQualityPreset : 'balanced',
    preferredEncoding: encoding === 'zrle' || encoding === 'hextile' || encoding === 'tight' || encoding === 'raw' ?
      encoding as VncPreferredEncoding : 'auto',
    colorDepth: depth === '32' || depth === '16' || depth === '8' ? depth as VncColorDepth : 'auto',
    frameRateLimit: layerNumber(layer, 'frameRateLimit', effective.frameRateLimit),
    jpegQuality: layerNumber(layer, 'jpegQuality', effective.jpegQuality),
    jpegEnabled: layerBool(layer, 'jpegEnabled', effective.jpegEnabled),
    localCursorMode: cursor === 'arrow' || cursor === 'circle' || cursor === 'hidden' ?
      cursor as VncLocalCursorMode : 'auto',
    touchpadSpeed: effective.touchpadSpeed,
    reverseWheel: effective.reverseWheel,
    swapMouseButtons: effective.swapMouseButtons,
    showDiagnostics: layerBool(layer, 'showDiagnostics', effective.showDiagnostics),
    diagnosticsExpanded: effective.diagnosticsExpanded,
    diagnosticsRefreshMs: effective.diagnosticsRefreshMs,
    diagnosticsMetricMask: effective.diagnosticsMetricMask
  };
}

/** The legacy host display override as the layer's 显示缩放 value (the migration and the host editor use it). */
export function vncDisplayScaleFromHostScaling(scaling: string): string {
  if (scaling === 'integer') { return 'integer'; }
  if (scaling === 'one_to_one' || scaling === 'pan') { return '100'; }
  return 'fit';
}

/** The host editor's 缩放模式 for a layer 显示缩放 value ('custom' has no editor choice and reads as fit). */
export function vncHostScalingFromDisplayScale(display: string): VncScalingMode {
  if (display === 'integer') { return 'integer'; }
  if (display === '100') { return 'one_to_one'; }
  return 'fit';
}
