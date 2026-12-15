/**
 * VncHostSessionMigration.ets — one-time moves of VNC host-record values into the override
 * layer, and the VNC host editor's bridge to it (plan 2026-12-09 M5, §3.3, §9.10).
 *
 * A value equal to the 设置 default never becomes the host's own: it proves no choice.
 * - VNC 缩放: a host whose editor switch 「此主机单独设置缩放」 (displayOverrideEnabled + scalingMode, device-local host
 *   personalization; old records without the field read as on) was on gets that scaling as its own 显示缩放 for this
 *   device type, when it differs from the default. From then on the layer is the only source; the editor reads and
 *   writes the layer (vncEditorDisplayLayerWrite).
 * - VNC 剪贴板: the host record's switch becomes the host's own when it differs from the default. Otherwise
 *   nothing is written: a synced "follows" row could overwrite a choice made on another device and not pulled yet.
 *
 * A marker per owner, host and device type keeps each from running again after the user resets the item.
 * No `@kit` import: Node host tests load this file directly.
 */
import { HostSessionOverrideStore } from './HostSessionOverrideStore';
import {
  VNC_HS_CLIPBOARD,
  VNC_HS_DISPLAY_SCALE
} from './HostSessionSettingCatalog';
import {
  HostSessionDeviceScope,
  HostSessionProtocol,
  HostSessionResolution,
  HostSessionValue,
  hostSessionCanonicalHostId,
  hostSessionMigrationMarkerKey
} from './HostSessionSettingPolicy';
import { vncDisplayScaleFromHostScaling, vncHostScalingFromDisplayScale } from '../VncSessionSettingsPolicy';

/** The VNC host personalization fields the migration reads. */
export interface VncLegacyDisplayOverride {
  displayOverrideEnabled: boolean;
  scalingMode: string;
}

export function vncDisplayOverrideMarker(ownerScopeId: string, hostId: string, scope: HostSessionDeviceScope): string {
  return hostSessionMigrationMarkerKey(ownerScopeId,
    'vnc-display-override|' + hostSessionCanonicalHostId('vnc', hostId) + '|' + scope);
}

/** Runs once per owner, host and device type; true when it ran now. */
export function migrateVncHostDisplayOverride(store: HostSessionOverrideStore, ownerScopeId: string, hostId: string,
  legacy: VncLegacyDisplayOverride, scope: HostSessionDeviceScope): boolean {
  if (!store.isConfigured() || hostId.trim() === '') { return false; }
  const marker: string = vncDisplayOverrideMarker(ownerScopeId, hostId, scope);
  if (marker === '' || store.migrationDone(marker)) { return false; }
  const scale: string = vncDisplayScaleFromHostScaling(legacy.scalingMode);
  if (legacy.displayOverrideEnabled && differsFromDefault(store, 'vnc', hostId, VNC_HS_DISPLAY_SCALE, scope, scale)) {
    store.migrateValue('vnc', hostId, VNC_HS_DISPLAY_SCALE, scope, scale);
  }
  store.markMigrationDone(marker);
  return true;
}

export function vncClipboardMarker(ownerScopeId: string, hostId: string): string {
  return hostSessionMigrationMarkerKey(ownerScopeId, 'vnc-clipboard|' + hostSessionCanonicalHostId('vnc', hostId));
}

/** The host record's clipboard switch, once per owner and host; true when it ran now. */
export function migrateVncHostClipboard(store: HostSessionOverrideStore, ownerScopeId: string, hostId: string,
  clipboardEnabled: boolean, scope: HostSessionDeviceScope): boolean {
  if (!store.isConfigured() || hostId.trim() === '') { return false; }
  const marker: string = vncClipboardMarker(ownerScopeId, hostId);
  if (marker === '' || store.migrationDone(marker)) { return false; }
  if (differsFromDefault(store, 'vnc', hostId, VNC_HS_CLIPBOARD, scope, clipboardEnabled)) {
    store.migrateValue('vnc', hostId, VNC_HS_CLIPBOARD, scope, clipboardEnabled);
  }
  store.markMigrationDone(marker);
  return true;
}

/** The VNC host record fields that move into the layer. */
export interface VncLegacyHostFields extends VncLegacyDisplayOverride {
  clipboardEnabled: boolean;
}

/** Every VNC move of one host; readers of the layer (session, background, host editor) run this first. */
export function migrateVncHostFields(store: HostSessionOverrideStore, ownerScopeId: string, hostId: string,
  legacy: VncLegacyHostFields, scope: HostSessionDeviceScope): void {
  migrateVncHostDisplayOverride(store, ownerScopeId, hostId, legacy, scope);
  migrateVncHostClipboard(store, ownerScopeId, hostId, legacy.clipboardEnabled, scope);
}

/**
 * Whether a record value is something other than what the host would follow: without a row the effective value is the
 * 设置 default (or the built-in one).
 */
function differsFromDefault(store: HostSessionOverrideStore, protocol: HostSessionProtocol, hostId: string, key: string,
  scope: HostSessionDeviceScope, value: HostSessionValue): boolean {
  const effective: HostSessionResolution | null = store.resolve(protocol, hostId, key, scope);
  return effective === null || effective.value !== value;
}

/** What the host editor shows for 「此主机单独设置缩放」 / 缩放模式: the layer for this device type. */
export interface VncEditorDisplayState {
  overrideEnabled: boolean;
  scalingMode: string;
}

export function vncEditorDisplayStateFromLayer(resolution: HostSessionResolution | null,
  fallbackScaling: string): VncEditorDisplayState {
  if (resolution === null || !resolution.overridden || typeof resolution.value !== 'string') {
    return { overrideEnabled: false, scalingMode: fallbackScaling };
  }
  return { overrideEnabled: true, scalingMode: vncHostScalingFromDisplayScale(resolution.value as string) };
}

/** 'none' (nothing changed in the editor), 'reset' (follow the default again) or 'set' with the new value. */
export interface VncEditorDisplayWrite {
  kind: 'none' | 'reset' | 'set';
  value: string;
}

/**
 * The layer write after the host editor saved. Only a change made in the editor is written, so a host's 自定义
 * (custom percent) scale, which the editor cannot show, survives an unrelated edit.
 */
export function vncEditorDisplayLayerWrite(loaded: VncEditorDisplayState, enabled: boolean,
  scalingMode: string): VncEditorDisplayWrite {
  if (!enabled) { return { kind: loaded.overrideEnabled ? 'reset' : 'none', value: '' }; }
  if (loaded.overrideEnabled && vncDisplayScaleFromHostScaling(loaded.scalingMode) ===
    vncDisplayScaleFromHostScaling(scalingMode)) {
    return { kind: 'none', value: '' };
  }
  return { kind: 'set', value: vncDisplayScaleFromHostScaling(scalingMode) };
}

/** Applies vncEditorDisplayLayerWrite; true when nothing failed. */
export function applyVncEditorDisplayWrite(store: HostSessionOverrideStore, hostId: string,
  write: VncEditorDisplayWrite, scope: HostSessionDeviceScope): boolean {
  if (!store.isConfigured() || hostId.trim() === '' || write.kind === 'none') { return true; }
  if (write.kind === 'reset') { return store.resetKey('vnc', hostId, VNC_HS_DISPLAY_SCALE, scope); }
  return store.set('vnc', hostId, VNC_HS_DISPLAY_SCALE, scope, write.value);
}
