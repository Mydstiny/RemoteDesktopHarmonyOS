import { common } from '@kit.AbilityKit';
import { normalizeRemoteWindowSizingMode } from './RemoteWindowSizingPolicy';
import { preferences } from '@kit.ArkData';
import {
  RemoteDisplayDeviceScope,
  RemoteDisplayOrientationScope,
  RemoteDisplayProfile,
  RemoteDisplayProtocol,
  isRdpDeviceScalePercent,
  normalizeRdpDesktopScalePercent,
  remoteDisplayExplicitFields,
  legacyRemoteDisplayExplicitFields,
  RemoteDisplayLocalViewDefault,
  validateRemoteDisplayGeometry
} from './RemoteDisplayProfilePolicy';

export const REMOTE_DISPLAY_PROFILE_STORAGE_NAME: string = 'RemoteDesktopAppPrefs';
export const REMOTE_DISPLAY_PROFILE_STORAGE_KEY_PREFIX: string = 'remoteDisplayProfile.v1:';
export const REMOTE_DISPLAY_PROFILE_LEGACY_MIGRATION_KEY_PREFIX: string =
  'remoteDisplayProfile.v1:legacy-migration:';
export const RDP_DISPLAY_DEFAULTS_KEY_PREFIX: string = 'remoteDisplayProfile.v1:rdp-defaults:';
export const RDP_DISPLAY_DEFAULTS_HOST_ID: string = 'settings-default';
export const RUSTDESK_DISPLAY_DEFAULTS_KEY_PREFIX: string = 'remoteDisplayProfile.v1:rustdesk-defaults:';
const RDP_DISPLAY_DEFAULTS_LEGACY_GUARD_KEY: string = 'remoteDisplayProfile.v1:explicit-defaults';

export interface RemoteDisplayProfileScope {
  ownerScopeId: string;
  hostId: string;
  protocol: RemoteDisplayProtocol;
  deviceScope: RemoteDisplayDeviceScope;
  displayScope: string;
  orientationScope: RemoteDisplayOrientationScope;
}

export interface RemoteDisplayProfileMigrationScope {
  ownerScopeId: string;
  deviceScope: RemoteDisplayDeviceScope;
}

export interface RemoteDisplayProfileEnvelopeV1 {
  schemaVersion: 1;
  profile: RemoteDisplayProfile;
}

export interface RemoteDisplayProfilePreferenceRead {
  ok: boolean;
  value: string;
}

export interface RemoteDisplayDefaultsRead {
  ok: boolean;
  profile: RemoteDisplayProfile | null;
}

export interface RemoteDisplayProfilePreferenceAdapter {
  read(context: common.Context, storeName: string, key: string): RemoteDisplayProfilePreferenceRead;
  write(context: common.Context, storeName: string, key: string, value: string): boolean;
  remove(context: common.Context, storeName: string, key: string): boolean;
}

class HarmonyRemoteDisplayProfilePreferenceAdapter implements RemoteDisplayProfilePreferenceAdapter {
  read(context: common.Context, storeName: string, key: string): RemoteDisplayProfilePreferenceRead {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: storeName });
      const raw: Object = prefs.getSync(key, '') as Object;
      return typeof raw === 'string' ? { ok: true, value: raw as string } : { ok: false, value: '' };
    } catch (_error) {
      return { ok: false, value: '' };
    }
  }

  write(context: common.Context, storeName: string, key: string, value: string): boolean {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: storeName });
      prefs.putSync(key, value);
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }

  remove(context: common.Context, storeName: string, key: string): boolean {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: storeName });
      prefs.deleteSync(key);
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }
}

let remoteDisplayProfilePreferenceAdapter: RemoteDisplayProfilePreferenceAdapter =
  new HarmonyRemoteDisplayProfilePreferenceAdapter();

export function setRemoteDisplayProfilePreferenceAdapterForTest(
  adapter: RemoteDisplayProfilePreferenceAdapter | null
): void {
  remoteDisplayProfilePreferenceAdapter = adapter === null ?
    new HarmonyRemoteDisplayProfilePreferenceAdapter() : adapter;
}

function nonEmpty(value: string, maximum: number): boolean {
  return typeof value === 'string' && value.trim().length > 0 && value.trim().length <= maximum;
}

function validTimestamp(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

function validDeviceScope(value: string): boolean {
  return value === 'phone' || value === 'tablet' || value === 'pc' || value === 'unknown';
}

function validOrientationScope(value: string): boolean {
  return value === 'landscape' || value === 'portrait' || value === 'any';
}

function validProfileScope(scope: RemoteDisplayProfileScope): boolean {
  return nonEmpty(scope.ownerScopeId, 256) && nonEmpty(scope.hostId, 256) &&
    (scope.protocol === 'rdp' || scope.protocol === 'rustdesk') &&
    validDeviceScope(scope.deviceScope) && nonEmpty(scope.displayScope, 128) &&
    validOrientationScope(scope.orientationScope);
}

function validMigrationScope(scope: RemoteDisplayProfileMigrationScope): boolean {
  return nonEmpty(scope.ownerScopeId, 256) && validDeviceScope(scope.deviceScope);
}

function validResolutionMode(value: string): boolean {
  return value === 'auto' || value === 'preset' || value === 'custom';
}

function validDesktopScaleMode(value: string): boolean {
  return value === 'auto' || value === 'preset' || value === 'custom';
}

function validDeviceScaleMode(value: string): boolean {
  return value === 'auto' || value === 'fixed';
}

function cloneProfile(profile: RemoteDisplayProfile): RemoteDisplayProfile {
  return {
    schemaVersion: 1,
    profileId: profile.profileId,
    hostId: profile.hostId,
    protocol: profile.protocol,
    targetDisplay: profile.targetDisplay,
    deviceScope: profile.deviceScope,
    displayScope: profile.displayScope,
    orientationScope: profile.orientationScope,
    resolution: {
      mode: profile.resolution.mode,
      presetId: profile.resolution.presetId,
      width: profile.resolution.width,
      height: profile.resolution.height
    },
    rdpScale: {
      desktopMode: profile.rdpScale.desktopMode,
      desktopPercent: profile.rdpScale.desktopPercent,
      deviceMode: profile.rdpScale.deviceMode,
      devicePercent: profile.rdpScale.devicePercent
    },
    localViewMode: profile.localViewMode,
    localViewCustomPercent: profile.localViewCustomPercent,
    windowSizing: normalizeRemoteWindowSizingMode(profile.windowSizing),
    rdpDefaultsRevision: profile.rdpDefaultsRevision ?? 0,
    explicitFields: profile.explicitFields === undefined || profile.explicitFields === null ? undefined :
      remoteDisplayExplicitFields(profile),
    createdAt: profile.createdAt,
    updatedAt: profile.updatedAt
  };
}

export function normalizeRemoteDisplayProfile(profile: RemoteDisplayProfile): RemoteDisplayProfile | null {
  const raw: Object = profile as Object;
  if (profile === null || typeof profile !== 'object' || Array.isArray(raw)) {
    return null;
  }
  const record: Record<string, Object> = raw as Record<string, Object>;
  const rawResolution: Object = record['resolution'];
  const rawScale: Object = record['rdpScale'];
  if (rawResolution === null || typeof rawResolution !== 'object' || Array.isArray(rawResolution) ||
      rawScale === null || typeof rawScale !== 'object' || Array.isArray(rawScale)) {
    return null;
  }
  if (profile.schemaVersion !== 1 ||
      !nonEmpty(profile.profileId, 128) || !nonEmpty(profile.hostId, 256) ||
      (profile.protocol !== 'rdp' && profile.protocol !== 'rustdesk') ||
      !Number.isSafeInteger(profile.targetDisplay) || profile.targetDisplay < -1 ||
      !validDeviceScope(profile.deviceScope) || !nonEmpty(profile.displayScope, 128) ||
      !validOrientationScope(profile.orientationScope) || !validResolutionMode(profile.resolution.mode) ||
      !nonEmpty(profile.resolution.presetId, 128) ||
      !validDesktopScaleMode(profile.rdpScale.desktopMode) ||
      !validDeviceScaleMode(profile.rdpScale.deviceMode) ||
      !validTimestamp(profile.createdAt) || !validTimestamp(profile.updatedAt) ||
      profile.updatedAt < profile.createdAt || !nonEmpty(profile.localViewMode, 32) ||
      !Number.isFinite(profile.localViewCustomPercent)) {
    return null;
  }
  if (profile.rdpDefaultsRevision !== undefined && !validTimestamp(profile.rdpDefaultsRevision)) {
    return null;
  }
  const geometry = validateRemoteDisplayGeometry(profile.resolution.width, profile.resolution.height);
  if (!geometry.accepted || !Number.isSafeInteger(profile.resolution.width) ||
      !Number.isSafeInteger(profile.resolution.height) ||
      profile.rdpScale.desktopPercent !== normalizeRdpDesktopScalePercent(profile.rdpScale.desktopPercent) ||
      !isRdpDeviceScalePercent(profile.rdpScale.devicePercent)) {
    return null;
  }
  return cloneProfile(profile);
}

export function remoteDisplayProfileStorageKey(scope: RemoteDisplayProfileScope): string {
  const parts: string[] = [
    scope.ownerScopeId.trim(), scope.hostId.trim(), scope.protocol, scope.deviceScope,
    scope.displayScope.trim(), scope.orientationScope
  ];
  return REMOTE_DISPLAY_PROFILE_STORAGE_KEY_PREFIX + encodeURIComponent(parts.join('|'));
}

export function remoteDisplayProfileLegacyMigrationKey(
  scope: RemoteDisplayProfileMigrationScope
): string {
  return REMOTE_DISPLAY_PROFILE_LEGACY_MIGRATION_KEY_PREFIX + encodeURIComponent(
    scope.ownerScopeId.trim() + '|' + scope.deviceScope);
}

export function rdpDisplayDefaultsStorageKey(scope: RemoteDisplayProfileMigrationScope): string {
  return RDP_DISPLAY_DEFAULTS_KEY_PREFIX + encodeURIComponent(
    scope.ownerScopeId.trim() + '|' + scope.deviceScope);
}

/** RustDesk 显示器与分辨率 defaults (M4): 设为所有主机默认 writes them; hosts that never chose their own follow. */
export function rustDeskDisplayDefaultsStorageKey(scope: RemoteDisplayProfileMigrationScope): string {
  return RUSTDESK_DISPLAY_DEFAULTS_KEY_PREFIX + encodeURIComponent(
    scope.ownerScopeId.trim() + '|' + scope.deviceScope);
}

/** The defaults key of a protocol's display profile. */
export function remoteDisplayDefaultsStorageKey(protocol: RemoteDisplayProtocol,
  scope: RemoteDisplayProfileMigrationScope): string {
  return protocol === 'rustdesk' ? rustDeskDisplayDefaultsStorageKey(scope) : rdpDisplayDefaultsStorageKey(scope);
}

/**
 * The 设置 default reaches the fields this host never set on its own (Q1): explicit fields keep the host's value,
 * the others take the default's. A profile saved before host-follow settings has no `explicitFields` and counts as
 * all explicit (the upgrade freezes it); the result always carries the list it was decided with.
 */
export function adoptRdpDisplayDefaults(profile: RemoteDisplayProfile,
  defaults: RemoteDisplayProfile | null): RemoteDisplayProfile {
  return adoptRemoteDisplayDefaults(profile, defaults);
}

/**
 * Both protocols (M4): a profile adopts only its own protocol's default (RustDesk never takes an RDP default), and
 * RustDesk has no Windows scale; its chosen remote display stays the host's own.
 */
export function adoptRemoteDisplayDefaults(profile: RemoteDisplayProfile,
  defaults: RemoteDisplayProfile | null): RemoteDisplayProfile {
  const result: RemoteDisplayProfile = cloneProfile(profile);
  const explicit: string[] = remoteDisplayExplicitFields(result);
  result.explicitFields = explicit;
  if (defaults === null || defaults.protocol !== result.protocol) { return result; }
  const snapshot: RemoteDisplayProfile = cloneProfile(defaults);
  if (explicit.indexOf('resolution') < 0) { result.resolution = snapshot.resolution; }
  if (result.protocol === 'rdp' && explicit.indexOf('rdpScale') < 0) { result.rdpScale = snapshot.rdpScale; }
  if (explicit.indexOf('windowSizing') < 0) { result.windowSizing = snapshot.windowSizing; }
  result.rdpDefaultsRevision = snapshot.updatedAt;
  return result;
}

export function serializeRemoteDisplayProfileEnvelope(
  profile: RemoteDisplayProfile
): string | null {
  const normalized: RemoteDisplayProfile | null = normalizeRemoteDisplayProfile(profile);
  if (normalized === null) { return null; }
  try {
    return JSON.stringify({ schemaVersion: 1, profile: normalized });
  } catch (_error) {
    return null;
  }
}

export function deserializeRemoteDisplayProfileEnvelope(
  raw: string
): RemoteDisplayProfile | null {
  try {
    if (raw.trim().length === 0) { return null; }
    const parsed: Object = JSON.parse(raw) as Object;
    const record: Record<string, Object> = parsed as Record<string, Object>;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed) ||
        record['schemaVersion'] !== 1 || record['profile'] === null ||
        typeof record['profile'] !== 'object') {
      return null;
    }
    return normalizeRemoteDisplayProfile(record['profile'] as RemoteDisplayProfile);
  } catch (_error) {
    return null;
  }
}

interface CachedProfile {
  readable: boolean;
  profile: RemoteDisplayProfile | null;
}

export class RemoteDisplayProfileStore {
  private context: common.Context | null = null;
  private initialized: boolean = false;
  private readonly cache: Map<string, CachedProfile> = new Map<string, CachedProfile>();
  private readonly legacyFallbackBlocked: Set<string> = new Set<string>();

  init(context: common.Context): boolean {
    this.context = context;
    this.initialized = true;
    this.cache.clear();
    this.legacyFallbackBlocked.clear();
    return true;
  }

  readRdpDefaults(scope: RemoteDisplayProfileMigrationScope): RemoteDisplayDefaultsRead {
    return this.readDisplayDefaults('rdp', scope);
  }

  /** The saved default of a protocol's display profile (`rdp-defaults` / `rustdesk-defaults`). */
  readDisplayDefaults(protocol: RemoteDisplayProtocol,
    scope: RemoteDisplayProfileMigrationScope): RemoteDisplayDefaultsRead {
    if (!this.initialized || this.context === null || !validMigrationScope(scope)) {
      return { ok: false, profile: null };
    }
    const read: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, remoteDisplayDefaultsStorageKey(protocol, scope));
    if (!read.ok) { return { ok: false, profile: null }; }
    const profile: RemoteDisplayProfile | null = deserializeRemoteDisplayProfileEnvelope(read.value);
    const matching: boolean = profile !== null && profile.hostId === RDP_DISPLAY_DEFAULTS_HOST_ID &&
      profile.protocol === protocol && profile.deviceScope === scope.deviceScope && profile.updatedAt > 0;
    return { ok: true, profile: matching ? profile : null };
  }

  loadRdpDefaults(scope: RemoteDisplayProfileMigrationScope): RemoteDisplayProfile | null {
    return this.readRdpDefaults(scope).profile;
  }

  loadDisplayDefaults(protocol: RemoteDisplayProtocol,
    scope: RemoteDisplayProfileMigrationScope): RemoteDisplayProfile | null {
    return this.readDisplayDefaults(protocol, scope).profile;
  }

  /** Saves a protocol's display default; RDP keeps its legacy-seed guard (saveRdpDefaults). */
  saveDisplayDefaults(protocol: RemoteDisplayProtocol, scope: RemoteDisplayProfileMigrationScope,
    profile: RemoteDisplayProfile): boolean {
    if (protocol === 'rdp') { return this.saveRdpDefaults(scope, profile); }
    if (!this.initialized || this.context === null || !validMigrationScope(scope) ||
        profile.hostId !== RDP_DISPLAY_DEFAULTS_HOST_ID || profile.protocol !== protocol ||
        profile.deviceScope !== scope.deviceScope) { return false; }
    const key: string = remoteDisplayDefaultsStorageKey(protocol, scope);
    const previousRead: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key);
    if (!previousRead.ok) { return false; }
    const previous: RemoteDisplayProfile | null = deserializeRemoteDisplayProfileEnvelope(previousRead.value);
    const snapshot: RemoteDisplayProfile = cloneProfile(profile);
    snapshot.targetDisplay = -1;
    snapshot.explicitFields = [];
    snapshot.updatedAt = Math.max(1, snapshot.updatedAt, (previous?.updatedAt ?? 0) + 1);
    const serialized: string | null = serializeRemoteDisplayProfileEnvelope(snapshot);
    if (serialized === null) { return false; }
    return remoteDisplayProfilePreferenceAdapter.write(this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key,
      serialized);
  }

  saveRdpDefaults(scope: RemoteDisplayProfileMigrationScope, profile: RemoteDisplayProfile): boolean {
    if (!this.initialized || this.context === null || !validMigrationScope(scope) ||
        profile.hostId !== RDP_DISPLAY_DEFAULTS_HOST_ID || profile.protocol !== 'rdp' ||
        profile.deviceScope !== scope.deviceScope) { return false; }
    const previousRead: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, rdpDisplayDefaultsStorageKey(scope));
    if (!previousRead.ok) { return false; }
    const previous: RemoteDisplayProfile | null = deserializeRemoteDisplayProfileEnvelope(previousRead.value);
    const snapshot: RemoteDisplayProfile = cloneProfile(profile);
    snapshot.updatedAt = Math.max(1, snapshot.updatedAt, (previous?.updatedAt ?? 0) + 1);
    const serialized: string | null = serializeRemoteDisplayProfileEnvelope(snapshot);
    const ownerGuardKey: string = RDP_DISPLAY_DEFAULTS_LEGACY_GUARD_KEY + ':' + scope.ownerScopeId;
    if (serialized === null ||
      !remoteDisplayProfilePreferenceAdapter.write(
        this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, ownerGuardKey, '1') ||
      !remoteDisplayProfilePreferenceAdapter.write(
        this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME,
        RDP_DISPLAY_DEFAULTS_LEGACY_GUARD_KEY, scope.ownerScopeId)) { return false; }
    return remoteDisplayProfilePreferenceAdapter.write(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, rdpDisplayDefaultsStorageKey(scope), serialized);
  }

  load(scope: RemoteDisplayProfileScope): RemoteDisplayProfile | null {
    if (!this.initialized || this.context === null || !validProfileScope(scope)) {
      return null;
    }
    const key: string = remoteDisplayProfileStorageKey(scope);
    const cached: CachedProfile | undefined = this.cache.get(key);
    if (cached !== undefined) {
      return cached.profile === null ? null : cloneProfile(cached.profile);
    }
    const read: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key);
    if (!read.ok) {
      this.cache.set(key, { readable: false, profile: null });
      return null;
    }
    const profile: RemoteDisplayProfile | null = deserializeRemoteDisplayProfileEnvelope(read.value);
    if (profile === null || profile.protocol !== scope.protocol ||
        profile.hostId !== scope.hostId.trim() ||
        profile.deviceScope !== scope.deviceScope || profile.displayScope !== scope.displayScope ||
        profile.orientationScope !== scope.orientationScope) {
      this.cache.set(key, { readable: profile === null, profile: null });
      return null;
    }
    // A profile saved before host-follow settings decides its explicit fields once, against today's defaults, and
    // keeps them (written back, so a later default change cannot turn an untouched field into the host's own).
    // RustDesk (M4) follows the same rule against its own default (built-in before anything was saved).
    if (profile.explicitFields === undefined || profile.explicitFields === null) {
      const defaults: RemoteDisplayProfile | null = this.loadDisplayDefaults(profile.protocol, {
        ownerScopeId: scope.ownerScopeId, deviceScope: scope.deviceScope
      });
      profile.explicitFields = legacyRemoteDisplayExplicitFields(profile, defaults, this.globalLocalView());
      const migrated: string | null = serializeRemoteDisplayProfileEnvelope(profile);
      if (migrated !== null) {
        remoteDisplayProfilePreferenceAdapter.write(this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key, migrated);
      }
    }
    this.cache.set(key, { readable: true, profile });
    return cloneProfile(profile);
  }

  /** The global 显示缩放 (RemoteDesktopAppPrefs), what a host that never chose its own local view follows. */
  private globalLocalView(): RemoteDisplayLocalViewDefault {
    try {
      const prefs = preferences.getPreferencesSync(this.context as common.Context,
        { name: REMOTE_DISPLAY_PROFILE_STORAGE_NAME });
      const mode: Object = prefs.getSync('remoteDisplayScaleMode', 'fit') as Object;
      const percent: Object = prefs.getSync('remoteDisplayCustomScalePercent', 100) as Object;
      return {
        mode: typeof mode === 'string' && mode !== '' ? mode as string : 'fit',
        percent: typeof percent === 'number' ? percent as number : 100
      };
    } catch (_error) {
      return { mode: 'fit', percent: 100 };
    }
  }

  upsert(scope: RemoteDisplayProfileScope, profile: RemoteDisplayProfile): boolean {
    if (!this.initialized || this.context === null || !validProfileScope(scope) ||
      profile.protocol !== scope.protocol || profile.hostId !== scope.hostId.trim() ||
        profile.deviceScope !== scope.deviceScope || profile.displayScope !== scope.displayScope ||
        profile.orientationScope !== scope.orientationScope) {
      return false;
    }
    const snapshot: string | null = serializeRemoteDisplayProfileEnvelope(profile);
    if (snapshot === null) { return false; }
    const key: string = remoteDisplayProfileStorageKey(scope);
    if (!remoteDisplayProfilePreferenceAdapter.write(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key, snapshot)) {
      return false;
    }
    this.cache.set(key, { readable: true, profile: deserializeRemoteDisplayProfileEnvelope(snapshot) });
    return true;
  }

  /**
   * Legacy global display preferences may seed exactly one scoped profile per
   * account/device.  Once consumed, a newly seen host starts from safe Auto
   * defaults instead of inheriting another host's last global values.
   */
  legacyFallbackConsumed(scope: RemoteDisplayProfileMigrationScope): boolean {
    if (!this.initialized || this.context === null || !validMigrationScope(scope)) {
      return true;
    }
    // Explicit settings edits are isolated by owner scope. Also keep the cross-account guard
    // so another owner's legacy UI mirrors are never mistaken for an unowned upgrade seed (P1-23).
    const ownerGuardKey: string = RDP_DISPLAY_DEFAULTS_LEGACY_GUARD_KEY + ':' + scope.ownerScopeId;
    const ownerExplicit: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, ownerGuardKey);
    if (!ownerExplicit.ok || ownerExplicit.value === '1') { return true; }
    const explicit: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME,
      RDP_DISPLAY_DEFAULTS_LEGACY_GUARD_KEY);
    if (!explicit.ok || explicit.value === '1' ||
      (explicit.value !== '' && explicit.value !== scope.ownerScopeId)) { return true; }
    const key: string = remoteDisplayProfileLegacyMigrationKey(scope);
    if (this.legacyFallbackBlocked.has(key)) {
      return true;
    }
    const read: RemoteDisplayProfilePreferenceRead = remoteDisplayProfilePreferenceAdapter.read(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key);
    if (!read.ok) {
      this.legacyFallbackBlocked.add(key);
      return true;
    }
    return read.value === '1';
  }

  markLegacyFallbackConsumed(scope: RemoteDisplayProfileMigrationScope): boolean {
    if (!this.initialized || this.context === null || !validMigrationScope(scope)) {
      return false;
    }
    const key: string = remoteDisplayProfileLegacyMigrationKey(scope);
    if (this.legacyFallbackBlocked.has(key)) {
      return false;
    }
    const written: boolean = remoteDisplayProfilePreferenceAdapter.write(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key, '1');
    if (!written) {
      // A failed marker write means the legacy value cannot be safely claimed.
      // Keep this scope fail-closed for the rest of the process.
      this.legacyFallbackBlocked.add(key);
    }
    return written;
  }

  tryClaimLegacyFallback(scope: RemoteDisplayProfileMigrationScope): boolean {
    if (this.legacyFallbackConsumed(scope)) {
      return false;
    }
    return this.markLegacyFallbackConsumed(scope);
  }

  remove(scope: RemoteDisplayProfileScope): boolean {
    if (!this.initialized || this.context === null || !validProfileScope(scope)) { return false; }
    const key: string = remoteDisplayProfileStorageKey(scope);
    if (!remoteDisplayProfilePreferenceAdapter.remove(
      this.context, REMOTE_DISPLAY_PROFILE_STORAGE_NAME, key)) {
      return false;
    }
    this.cache.delete(key);
    return true;
  }
}

/** D3 P3-2: Remove all per-device/display/orientation profiles stored for a deleted host under ownerScopeId. */
export function clearRemoteDisplayProfilesForHost(
  context: common.Context,
  ownerScopeId: string,
  hostId: string
): void {
  const owner: string = ownerScopeId.trim();
  const host: string = hostId.trim();
  if (owner.length === 0 || host.length === 0) { return; }
  const prefix: string = REMOTE_DISPLAY_PROFILE_STORAGE_KEY_PREFIX +
    encodeURIComponent(owner + '|' + host + '|');
  try {
    const prefs = preferences.getPreferencesSync(context, { name: REMOTE_DISPLAY_PROFILE_STORAGE_NAME });
    const all: Record<string, Object> = prefs.getAllSync() as Record<string, Object>;
    const keys: string[] = Object.keys(all);
    let removed: boolean = false;
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].startsWith(prefix)) {
        prefs.deleteSync(keys[i]);
        removed = true;
      }
    }
    if (removed) { prefs.flushSync(); }
  } catch (_error) { /* best effort cleanup */ }
}

/**
 * 主机副本: write every per-device/display/orientation profile of sourceHostId again under targetHostId (same
 * owner). Returns false when the preferences could not be read or a profile could not be written.
 */
export function copyRemoteDisplayProfilesForHost(
  context: common.Context,
  ownerScopeId: string,
  sourceHostId: string,
  targetHostId: string
): boolean {
  const owner: string = ownerScopeId.trim();
  const source: string = sourceHostId.trim();
  const target: string = targetHostId.trim();
  if (owner.length === 0 || source.length === 0 || target.length === 0 || source === target) { return false; }
  const prefix: string = REMOTE_DISPLAY_PROFILE_STORAGE_KEY_PREFIX +
    encodeURIComponent(owner + '|' + source + '|');
  try {
    const prefs = preferences.getPreferencesSync(context, { name: REMOTE_DISPLAY_PROFILE_STORAGE_NAME });
    const all: Record<string, Object> = prefs.getAllSync() as Record<string, Object>;
    const keys: string[] = Object.keys(all);
    let written: boolean = false;
    let complete: boolean = true;
    for (let i = 0; i < keys.length; i++) {
      if (!keys[i].startsWith(prefix)) { continue; }
      const raw: Object = all[keys[i]];
      if (typeof raw !== 'string') { continue; }
      const profile: RemoteDisplayProfile | null = deserializeRemoteDisplayProfileEnvelope(raw as string);
      if (profile === null || profile.hostId !== source) { continue; }
      profile.hostId = target;
      const scope: RemoteDisplayProfileScope = {
        ownerScopeId: owner, hostId: target, protocol: profile.protocol, deviceScope: profile.deviceScope,
        displayScope: profile.displayScope, orientationScope: profile.orientationScope
      };
      const snapshot: string | null = serializeRemoteDisplayProfileEnvelope(profile);
      if (snapshot === null) { complete = false; continue; }
      prefs.putSync(remoteDisplayProfileStorageKey(scope), snapshot);
      written = true;
    }
    if (written) { prefs.flushSync(); }
    return complete;
  } catch (_error) {
    return false;
  }
}
