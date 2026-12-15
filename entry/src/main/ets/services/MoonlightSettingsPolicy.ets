import {
  defaultMoonlightSettings,
  MoonlightEffectiveSettings,
  moonlightInputOverridesAreValid,
  MoonlightProfile,
  MoonlightSettings,
  MoonlightSettingsAdjustment,
  moonlightSettingsAreValid,
  moonlightStreamOverridesAreValid
} from '../model/MoonlightModels';
import { MoonlightEffectiveCapabilities } from './MoonlightCapabilityPolicy';
import { moonlightMutableFieldPaths } from './MoonlightRecordPolicy';

export type MoonlightSettingsLayerScope = 'host' | 'profile' | 'session';

export interface MoonlightSettingsLayer {
  scope: MoonlightSettingsLayerScope;
  values: MoonlightSettings;
  overriddenPaths: string[];
}

export interface MoonlightProductDecoderCapability {
  available: boolean;
  maxWidth: number;
  maxHeight: number;
  maxFps: number;
}

export interface MoonlightProductDecoderCapabilities {
  h264: MoonlightProductDecoderCapability;
  hevc: MoonlightProductDecoderCapability;
  av1: MoonlightProductDecoderCapability;
}

const PROFILE_PATH_PREFIXES: string[] = ['video.', 'input.'];
const SESSION_BLOCKED_PATHS: string[] = [
  'security.identityStorage', 'security.blockCertificateChanges', 'network.allowLegacySha1'
];

function cloneSettings(settings: MoonlightSettings): MoonlightSettings {
  return JSON.parse(JSON.stringify(settings)) as MoonlightSettings;
}

function valueAtPath(root: Object, path: string): Object | undefined {
  const parts: string[] = path.split('.');
  let current: Object = root;
  for (let i = 0; i < parts.length; i++) {
    if (current === null || Array.isArray(current) || typeof current !== 'object') { return undefined; }
    const values = current as Record<string, Object>;
    const next: Object | undefined = values[parts[i]];
    if (next === undefined) { return undefined; }
    current = next;
  }
  return current;
}

function setValueAtPath(root: Object, path: string, value: Object): boolean {
  const parts: string[] = path.split('.');
  let current: Object = root;
  for (let i = 0; i < parts.length - 1; i++) {
    if (current === null || Array.isArray(current) || typeof current !== 'object') { return false; }
    const values = current as Record<string, Object>;
    const next: Object | undefined = values[parts[i]];
    if (next === undefined || next === null || Array.isArray(next) || typeof next !== 'object') {
      return false;
    }
    current = next;
  }
  if (current === null || Array.isArray(current) || typeof current !== 'object') { return false; }
  (current as Record<string, Object>)[parts[parts.length - 1]] = value;
  return true;
}

function pathAllowedForLayer(path: string, scope: MoonlightSettingsLayerScope): boolean {
  if (moonlightMutableFieldPaths('settings').indexOf(path) < 0) { return false; }
  if (scope === 'host') { return true; }
  if (scope === 'session') { return SESSION_BLOCKED_PATHS.indexOf(path) < 0; }
  for (let i = 0; i < PROFILE_PATH_PREFIXES.length; i++) {
    if (path.startsWith(PROFILE_PATH_PREFIXES[i])) { return true; }
  }
  return false;
}

function applyLayer(
  target: MoonlightSettings, layer: MoonlightSettingsLayer,
  adjustments: MoonlightSettingsAdjustment[]
): void {
  const seen: string[] = [];
  for (let i = 0; i < layer.overriddenPaths.length; i++) {
    const path: string = layer.overriddenPaths[i];
    if (seen.indexOf(path) >= 0) { continue; }
    seen.push(path);
    if (!pathAllowedForLayer(path, layer.scope)) {
      adjustments.push({
        path: path, requested: '', effective: '', reason: 'override_not_allowed_for_' + layer.scope
      });
      continue;
    }
    const value: Object | undefined = valueAtPath(layer.values as Object, path);
    if (value === undefined || !setValueAtPath(target as Object, path, value)) {
      adjustments.push({ path: path, requested: '', effective: '', reason: 'override_value_missing' });
    }
  }
}

function layeredRequestedSettings(globalSettings: MoonlightSettings,
  hostLayer: MoonlightSettingsLayer | null, profileLayer: MoonlightSettingsLayer | null): MoonlightSettings {
  const ignored: MoonlightSettingsAdjustment[] = [];
  const requested: MoonlightSettings = moonlightSettingsAreValid(globalSettings) ?
    cloneSettings(globalSettings) : defaultMoonlightSettings();
  if (hostLayer !== null) { applyLayer(requested, hostLayer, ignored); }
  if (profileLayer !== null) { applyLayer(requested, profileLayer, ignored); }
  return moonlightSettingsAreValid(requested) ? requested : defaultMoonlightSettings();
}

/** One field of the settings by its record path; undefined when there is none (host-follow items, M6). */
export function moonlightLayerSettingsValue(settings: MoonlightSettings, path: string): Object | undefined {
  return valueAtPath(settings as Object, path);
}

/** Puts one mutable field into `target` by its record path; false for a path that is not a setting. */
export function moonlightLayerSettingsWithValue(target: MoonlightSettings, path: string, value: Object): boolean {
  return moonlightMutableFieldPaths('settings').indexOf(path) >= 0 && setValueAtPath(target as Object, path, value);
}

/** The account settings with a host's own values on top, before any device or host capability limit. */
export function moonlightSettingsWithHostLayer(globalSettings: MoonlightSettings,
  hostLayer: MoonlightSettingsLayer | null): MoonlightSettings {
  return hostLayer === null ? globalSettings : layeredRequestedSettings(globalSettings, hostLayer, null);
}

/**
 * The saved per-app profile (one host's game) as a `profile` settings layer over the account-wide settings. Only
 * stream and input overrides that are present become overridden paths, so a field left unset keeps inheriting the
 * global value. A profile that does not validate is ignored as a whole rather than partially applied.
 * `scalingMode` is a legacy field: display scale belongs to the app's common display settings and is not layered.
 */
export function moonlightProfileSettingsLayer(base: MoonlightSettings,
  profile: MoonlightProfile | null): MoonlightSettingsLayer | null {
  if (profile === null || profile === undefined || typeof profile !== 'object' ||
      !moonlightStreamOverridesAreValid(profile.streamOverrides) ||
      !moonlightInputOverridesAreValid(profile.inputOverrides)) {
    return null;
  }
  const values: MoonlightSettings = moonlightSettingsAreValid(base) ? cloneSettings(base) :
    defaultMoonlightSettings();
  const paths: string[] = [];
  const stream = profile.streamOverrides;
  const input = profile.inputOverrides;
  if (stream.codecPreference !== undefined) {
    values.video.codecPreference = stream.codecPreference; paths.push('video.codecPreference');
  }
  if (stream.resolutionMode !== undefined) {
    values.video.resolutionMode = stream.resolutionMode; paths.push('video.resolutionMode');
  }
  if (stream.adaptiveResolution !== undefined) {
    values.video.adaptiveResolution = stream.adaptiveResolution; paths.push('video.adaptiveResolution');
  }
  if (stream.customWidth !== undefined) {
    values.video.customWidth = stream.customWidth; paths.push('video.customWidth');
  }
  if (stream.customHeight !== undefined) {
    values.video.customHeight = stream.customHeight; paths.push('video.customHeight');
  }
  if (stream.fps !== undefined) { values.video.fps = stream.fps; paths.push('video.fps'); }
  if (stream.bitrateKbps !== undefined) {
    values.video.bitrateKbps = stream.bitrateKbps; paths.push('video.bitrateKbps');
  }
  if (stream.hdr !== undefined) { values.video.hdr = stream.hdr; paths.push('video.hdr'); }
  if (stream.latencyMode !== undefined) {
    values.video.latencyMode = stream.latencyMode; paths.push('video.latencyMode');
  }
  if (input.touchMode !== undefined) { values.input.touchMode = input.touchMode; paths.push('input.touchMode'); }
  if (input.captureKeyboard !== undefined) {
    values.input.captureKeyboard = input.captureKeyboard; paths.push('input.captureKeyboard');
  }
  if (input.controllerSlot !== undefined) {
    values.input.controllerSlot = input.controllerSlot; paths.push('input.controllerSlot');
  }
  return paths.length === 0 ? null : { scope: 'profile', values: values, overriddenPaths: paths };
}

function valueText(value: Object): string {
  if (typeof value === 'string') { return value as string; }
  return JSON.stringify(value);
}

function addAdjustment(
  adjustments: MoonlightSettingsAdjustment[], path: string,
  requested: Object, effective: Object, reason: string
): void {
  adjustments.push({
    path: path,
    requested: valueText(requested),
    effective: valueText(effective),
    reason: reason
  });
}

/** Automatic codec order: the most efficient codec first. Callers only list codecs this device decodes. */
export const MOONLIGHT_AUTO_CODEC_ORDER: string[] = ['av1', 'hevc', 'h264'];

function bestCodec(capabilities: MoonlightEffectiveCapabilities): string {
  for (let i = 0; i < MOONLIGHT_AUTO_CODEC_ORDER.length; i++) {
    if (capabilities.codecs.indexOf(MOONLIGHT_AUTO_CODEC_ORDER[i] as 'h264') >= 0) {
      return MOONLIGHT_AUTO_CODEC_ORDER[i];
    }
  }
  return capabilities.codecs.length > 0 ? capabilities.codecs[0] : 'h264';
}

function bestResolution(capabilities: MoonlightEffectiveCapabilities): string {
  const order: string[] = ['2160p', '1440p', '1080p', '720p', 'host'];
  for (let i = 0; i < order.length; i++) {
    if (capabilities.resolutions.indexOf(order[i] as 'host') >= 0) { return order[i]; }
  }
  return 'host';
}

function applyCapabilities(
  requested: MoonlightSettings,
  capabilities: MoonlightEffectiveCapabilities,
  adjustments: MoonlightSettingsAdjustment[]
): MoonlightSettings {
  const effective: MoonlightSettings = cloneSettings(requested);
  const requestedCodec: string = requested.video.codecPreference;
  if (requestedCodec === 'auto') {
    effective.video.codecPreference = bestCodec(capabilities) as 'h264';
    addAdjustment(adjustments, 'video.codecPreference', requestedCodec,
      effective.video.codecPreference, 'auto_selected_from_capability_intersection');
  } else if (capabilities.codecs.indexOf(requested.video.codecPreference) < 0) {
    effective.video.codecPreference = bestCodec(capabilities) as 'h264';
    addAdjustment(adjustments, 'video.codecPreference', requestedCodec,
      effective.video.codecPreference, 'requested_codec_unavailable');
  }

  if (capabilities.resolutions.indexOf(requested.video.resolutionMode) < 0) {
    effective.video.resolutionMode = bestResolution(capabilities) as 'host';
    addAdjustment(adjustments, 'video.resolutionMode', requested.video.resolutionMode,
      effective.video.resolutionMode, 'requested_resolution_unavailable');
  }
  if (capabilities.maxWidth > 0 && effective.video.customWidth > capabilities.maxWidth) {
    effective.video.customWidth = capabilities.maxWidth;
    addAdjustment(adjustments, 'video.customWidth', requested.video.customWidth,
      effective.video.customWidth, 'device_or_host_width_limit');
  }
  if (capabilities.maxHeight > 0 && effective.video.customHeight > capabilities.maxHeight) {
    effective.video.customHeight = capabilities.maxHeight;
    addAdjustment(adjustments, 'video.customHeight', requested.video.customHeight,
      effective.video.customHeight, 'device_or_host_height_limit');
  }
  if (capabilities.maxFps > 0 && effective.video.fps > capabilities.maxFps) {
    effective.video.fps = capabilities.maxFps;
    addAdjustment(adjustments, 'video.fps', requested.video.fps,
      effective.video.fps, 'device_or_host_fps_limit');
  }
  if (effective.video.hdr && !capabilities.hdr) {
    effective.video.hdr = false;
    addAdjustment(adjustments, 'video.hdr', true, false, 'hdr_pipeline_unavailable');
  }
  if (effective.video.yuv444 && !capabilities.yuv444) {
    effective.video.yuv444 = false;
    addAdjustment(adjustments, 'video.yuv444', true, false, 'yuv444_pipeline_unavailable');
  }
  if (capabilities.audioChannels.indexOf(effective.audio.channels) < 0) {
    const fallback: string = capabilities.audioChannels.indexOf('stereo') >= 0 ? 'stereo' : 'stereo';
    effective.audio.channels = fallback as 'stereo';
    addAdjustment(adjustments, 'audio.channels', requested.audio.channels,
      effective.audio.channels, 'requested_audio_layout_unavailable');
  }
  if (effective.input.touchMode === 'relativeMouse' && !capabilities.relativePointer) {
    effective.input.touchMode = 'absoluteMouse';
    addAdjustment(adjustments, 'input.touchMode', 'relativeMouse', 'absoluteMouse',
      'relative_pointer_unavailable');
  }
  if (effective.input.enableRumble && !capabilities.controllerRumble) {
    effective.input.enableRumble = false;
    addAdjustment(adjustments, 'input.enableRumble', true, false, 'controller_feedback_unavailable');
  }
  return effective;
}

export function resolveEffectiveMoonlightSettings(
  globalSettings: MoonlightSettings,
  hostLayer: MoonlightSettingsLayer | null,
  profileLayer: MoonlightSettingsLayer | null,
  sessionLayer: MoonlightSettingsLayer | null,
  capabilities: MoonlightEffectiveCapabilities
): MoonlightEffectiveSettings {
  const adjustments: MoonlightSettingsAdjustment[] = [];
  const requested: MoonlightSettings = moonlightSettingsAreValid(globalSettings) ?
    cloneSettings(globalSettings) : defaultMoonlightSettings();
  if (!moonlightSettingsAreValid(globalSettings)) {
    adjustments.push({
      path: '*', requested: 'invalid_global_settings', effective: 'safe_defaults',
      reason: 'invalid_global_settings'
    });
  }
  if (hostLayer !== null) { applyLayer(requested, hostLayer, adjustments); }
  if (profileLayer !== null) { applyLayer(requested, profileLayer, adjustments); }
  if (sessionLayer !== null) { applyLayer(requested, sessionLayer, adjustments); }
  if (!moonlightSettingsAreValid(requested)) {
    adjustments.push({
      path: '*', requested: 'invalid_layer_result', effective: 'safe_defaults',
      reason: 'invalid_override_value'
    });
    const safe: MoonlightSettings = defaultMoonlightSettings();
    return { requested: safe, effective: applyCapabilities(safe, capabilities, adjustments),
      adjustments: adjustments };
  }
  return {
    requested: cloneSettings(requested),
    effective: applyCapabilities(requested, capabilities, adjustments),
    adjustments: adjustments
  };
}

/**
 * Product truth for the currently shipped HarmonyOS media/input runtime.
 * Keep this projection conservative until a real device probe is carried in
 * the launch lease. User intent remains in `requested`; only `effective` is
 * allowed to reach host launch, NAPI and common-c.
 */
function safeProductDecoderCapabilities(): MoonlightProductDecoderCapabilities {
  return {
    h264: { available: true, maxWidth: 1920, maxHeight: 1080, maxFps: 60 },
    hevc: { available: false, maxWidth: 0, maxHeight: 0, maxFps: 0 },
    av1: { available: false, maxWidth: 0, maxHeight: 0, maxFps: 0 }
  };
}

function productCodecCapability(capabilities: MoonlightProductDecoderCapabilities,
  codec: string): MoonlightProductDecoderCapability {
  if (codec === 'hevc') { return capabilities.hevc; }
  if (codec === 'av1') { return capabilities.av1; }
  return capabilities.h264;
}

function requestedPixels(settings: MoonlightSettings): number[] {
  const mode: string = settings.video.resolutionMode;
  if (mode === '720p') { return [1280, 720]; }
  if (mode === '1080p') { return [1920, 1080]; }
  if (mode === '1440p') { return [2560, 1440]; }
  if (mode === '2160p') { return [3840, 2160]; }
  if (mode === 'custom') { return [settings.video.customWidth, settings.video.customHeight]; }
  return [0, 0];
}

/**
 * The automatic codec: AV1, then HEVC, then H.264, among the codecs this device decodes in hardware. A codec whose
 * hardware decoder cannot reach the requested resolution or frame rate is passed over while a later one can; when
 * none can, the first decodable one in that order is used and the resolution is clipped as before.
 */
export function moonlightAutoProductCodec(capabilities: MoonlightProductDecoderCapabilities,
  settings: MoonlightSettings): string {
  const pixels: number[] = requestedPixels(settings);
  let first: string = '';
  for (let i = 0; i < MOONLIGHT_AUTO_CODEC_ORDER.length; i++) {
    const codec: string = MOONLIGHT_AUTO_CODEC_ORDER[i];
    const capability: MoonlightProductDecoderCapability = productCodecCapability(capabilities, codec);
    if (!capability.available) { continue; }
    if (first === '') { first = codec; }
    const fits: boolean = capability.maxWidth >= pixels[0] && capability.maxHeight >= pixels[1] &&
      (capability.maxFps <= 0 || capability.maxFps >= settings.video.fps);
    if (fits) { return codec; }
  }
  return first === '' ? 'h264' : first;
}

function decoderAvailableOnHost(capability: MoonlightProductDecoderCapability, supported: boolean):
  MoonlightProductDecoderCapability {
  return {
    available: capability.available && supported, maxWidth: capability.maxWidth,
    maxHeight: capability.maxHeight, maxFps: capability.maxFps
  };
}

export function resolveMoonlightHostProductSettings(settings: MoonlightSettings,
  decoderCapabilities: MoonlightProductDecoderCapabilities, supportedVideoCodecMask: number):
  MoonlightEffectiveSettings | null {
  if (!Number.isSafeInteger(supportedVideoCodecMask) || supportedVideoCodecMask < 0 ||
    supportedVideoCodecMask > 0x10101 || (supportedVideoCodecMask & ~0x10101) !== 0) { return null; }
  const common: MoonlightProductDecoderCapabilities = {
    h264: decoderAvailableOnHost(decoderCapabilities.h264, (supportedVideoCodecMask & 0x1) !== 0),
    hevc: decoderAvailableOnHost(decoderCapabilities.hevc, (supportedVideoCodecMask & 0x100) !== 0),
    av1: decoderAvailableOnHost(decoderCapabilities.av1, (supportedVideoCodecMask & 0x10000) !== 0)
  };
  if (!common.h264.available && !common.hevc.available && !common.av1.available) { return null; }
  const requested: string = settings.video.codecPreference;
  if (requested !== 'auto' && !productCodecCapability(common, requested).available) { return null; }
  return resolveMoonlightProductSettings(settings, common);
}

export function resolveMoonlightProductSettings(
  settings: MoonlightSettings,
  decoderCapabilities: MoonlightProductDecoderCapabilities = safeProductDecoderCapabilities(),
  hostLayer: MoonlightSettingsLayer | null = null,
  profileLayer: MoonlightSettingsLayer | null = null
): MoonlightEffectiveSettings {
  // The codec, and so the decoder ceiling, follows the layered request: a game's saved profile can ask for another
  // codec or resolution than the account-wide settings.
  const layered: MoonlightSettings = layeredRequestedSettings(settings, hostLayer, profileLayer);
  const codecs: ('h264' | 'hevc' | 'av1')[] = [];
  if (decoderCapabilities.h264.available) { codecs.push('h264'); }
  if (decoderCapabilities.hevc.available) { codecs.push('hevc'); }
  if (decoderCapabilities.av1.available) { codecs.push('av1'); }
  if (codecs.length === 0) { codecs.push('h264'); }
  const autoCodec: string = moonlightAutoProductCodec(decoderCapabilities, layered);
  const explicitCodec: boolean = layered.video.codecPreference !== 'auto' &&
    codecs.indexOf(layered.video.codecPreference as 'h264') >= 0;
  const selectedCodec: string = explicitCodec ? layered.video.codecPreference :
    (codecs.indexOf(autoCodec as 'h264') >= 0 ? autoCodec : codecs[0]);
  const selectedCapability: MoonlightProductDecoderCapability =
    productCodecCapability(decoderCapabilities, selectedCodec);
  const maxWidth: number = selectedCapability.maxWidth >= 320 ?
    Math.min(7680, selectedCapability.maxWidth) : 1920;
  const maxHeight: number = selectedCapability.maxHeight >= 240 ?
    Math.min(4320, selectedCapability.maxHeight) : 1080;
  const maxFps: number = selectedCapability.maxFps >= 30 ?
    Math.min(240, selectedCapability.maxFps) : 60;
  const resolutions: ('host' | '720p' | '1080p' | '1440p' | '2160p' | 'custom')[] = ['host'];
  if (maxWidth >= 1280 && maxHeight >= 720) { resolutions.push('720p'); }
  if (maxWidth >= 1920 && maxHeight >= 1080) { resolutions.push('1080p'); }
  if (maxWidth >= 2560 && maxHeight >= 1440) { resolutions.push('1440p'); }
  if (maxWidth >= 3840 && maxHeight >= 2160) { resolutions.push('2160p'); }
  resolutions.push('custom');
  const capabilities: MoonlightEffectiveCapabilities = {
    codecs: codecs,
    resolutions: resolutions,
    audioChannels: ['stereo'],
    hdr: false,
    yuv444: false,
    relativePointer: false,
    gameControllerInput: true,
    controllerRumble: false,
    pip: false,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    maxFps: maxFps,
    hostControlReady: true,
    streamingTransportReady: true,
    reasons: []
  };
  const resolved: MoonlightEffectiveSettings = resolveEffectiveMoonlightSettings(
    settings, hostLayer, profileLayer, null, capabilities);
  // The ceiling above belongs to selectedCodec; an automatic or unavailable codec request resolves to exactly it.
  if (!explicitCodec && resolved.effective.video.codecPreference !== selectedCodec) {
    resolved.effective.video.codecPreference = selectedCodec as 'h264';
    for (let i = 0; i < resolved.adjustments.length; i++) {
      if (resolved.adjustments[i].path === 'video.codecPreference') {
        resolved.adjustments[i].effective = selectedCodec;
      }
    }
  }
  // `required` stream encryption reaches the native runtime unchanged. It offers encrypted audio and video and,
  // once the RTSP handshake has run, stops the connection when the host did not enable both (fail closed); it is
  // never silently weakened to `auto` here.
  if (resolved.effective.video.latencyMode !== 'lowLatency') {
    addAdjustment(resolved.adjustments, 'video.latencyMode',
      resolved.requested.video.latencyMode, 'lowLatency', 'product_low_latency_only');
    resolved.effective.video.latencyMode = 'lowLatency';
  }
  // The single product controller mapper currently owns Sunshine slot 0. Keep
  // Auto and explicit slot choices as durable intent, but never advertise a
  // different slot in the launch bitmap until the mapper itself is multi-slot.
  if (resolved.effective.input.controllerSlot !== 0) {
    addAdjustment(resolved.adjustments, 'input.controllerSlot',
      resolved.requested.input.controllerSlot, 0, 'product_controller_slot_zero');
    resolved.effective.input.controllerSlot = 0;
  }
  if (resolved.effective.input.forwardSystemShortcuts) {
    addAdjustment(resolved.adjustments, 'input.forwardSystemShortcuts', true, false,
      'product_system_shortcuts_unavailable');
    resolved.effective.input.forwardSystemShortcuts = false;
  }
  // The current Surface lifecycle keeps the one common-c connection alive,
  // drops video while no render target exists, then requests a fresh frame on
  // rebind. A persisted legacy `pause` value must not imply a second behavior.
  if (resolved.effective.background.noSurfaceVideo !== 'drop') {
    addAdjustment(resolved.adjustments, 'background.noSurfaceVideo',
      resolved.requested.background.noSurfaceVideo, 'drop',
      'product_no_surface_drop_only');
    resolved.effective.background.noSurfaceVideo = 'drop';
  }
  // Session diagnostics currently expose a bounded low-frequency snapshot and
  // sanitized copy action. Verbose native logging is not a product capability.
  if (resolved.effective.diagnostics.logLevel !== 'error') {
    addAdjustment(resolved.adjustments, 'diagnostics.logLevel',
      resolved.requested.diagnostics.logLevel, 'error',
      'product_verbose_logging_unavailable');
    resolved.effective.diagnostics.logLevel = 'error';
  }
  return resolved;
}

/**
 * The single automatic step down after the decoder failed on an automatically chosen codec before the first frame:
 * the failed codec and every codec ranked above it are taken out and the automatic choice runs again over what this
 * device still decodes (AV1 -> HEVC -> H.264). null when the codec was the user's explicit choice or nothing is left.
 */
export function moonlightCodecFallbackSettings(snapshot: MoonlightEffectiveSettings,
  decoderCapabilities: MoonlightProductDecoderCapabilities): MoonlightEffectiveSettings | null {
  if (!moonlightEffectiveSettingsAreValid(snapshot) || snapshot.requested.video.codecPreference !== 'auto') {
    return null;
  }
  const failed: string = snapshot.effective.video.codecPreference;
  const failedRank: number = MOONLIGHT_AUTO_CODEC_ORDER.indexOf(failed);
  if (failedRank < 0) { return null; }
  const unavailable: MoonlightProductDecoderCapability = { available: false, maxWidth: 0, maxHeight: 0, maxFps: 0 };
  const below = (codec: string, capability: MoonlightProductDecoderCapability): MoonlightProductDecoderCapability =>
    MOONLIGHT_AUTO_CODEC_ORDER.indexOf(codec) > failedRank ? capability : unavailable;
  const reduced: MoonlightProductDecoderCapabilities = {
    h264: below('h264', decoderCapabilities.h264),
    hevc: below('hevc', decoderCapabilities.hevc),
    av1: below('av1', decoderCapabilities.av1)
  };
  if (!reduced.h264.available && !reduced.hevc.available && !reduced.av1.available) { return null; }
  const next: MoonlightEffectiveSettings = resolveMoonlightProductSettings(snapshot.requested, reduced);
  const nextCodec: string = next.effective.video.codecPreference;
  if (nextCodec === failed || MOONLIGHT_AUTO_CODEC_ORDER.indexOf(nextCodec) <= failedRank) { return null; }
  if (next.adjustments.length < 64) {
    addAdjustment(next.adjustments, 'video.codecPreference', failed, nextCodec, 'decoder_failed_codec_fallback');
  }
  return moonlightEffectiveSettingsAreValid(next) ? next : null;
}

function adjustmentIsValid(value: MoonlightSettingsAdjustment): boolean {
  return value !== undefined && value !== null && typeof value === 'object' &&
    typeof value.path === 'string' && value.path.length > 0 && value.path.length <= 128 &&
    typeof value.requested === 'string' && value.requested.length <= 256 &&
    typeof value.effective === 'string' && value.effective.length <= 256 &&
    typeof value.reason === 'string' && value.reason.length > 0 && value.reason.length <= 128;
}

export function moonlightEffectiveSettingsAreValid(value: MoonlightEffectiveSettings): boolean {
  if (value === undefined || value === null || typeof value !== 'object' ||
      !moonlightSettingsAreValid(value.requested) ||
      !moonlightSettingsAreValid(value.effective) ||
      !Array.isArray(value.adjustments) || value.adjustments.length > 64) {
    return false;
  }
  for (let index: number = 0; index < value.adjustments.length; index++) {
    if (!adjustmentIsValid(value.adjustments[index])) { return false; }
  }
  return true;
}

export function encodeMoonlightEffectiveSettings(value: MoonlightEffectiveSettings): string {
  if (!moonlightEffectiveSettingsAreValid(value)) { return ''; }
  const encoded: string = JSON.stringify(value);
  return encoded.length > 0 && encoded.length <= 32768 ? encoded : '';
}

export function decodeMoonlightEffectiveSettings(encoded: string): MoonlightEffectiveSettings | null {
  if (typeof encoded !== 'string' || encoded.length === 0 || encoded.length > 32768) { return null; }
  try {
    const value: MoonlightEffectiveSettings = JSON.parse(encoded) as MoonlightEffectiveSettings;
    return moonlightEffectiveSettingsAreValid(value) ? value : null;
  } catch (_) {
    return null;
  }
}
