import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  SshForwardingProfile,
  validateSshForwardingProfiles
} from './SshForwardingPolicy';
import { LocalBackupRestoreFence } from './LocalBackupRestoreReceipt';
import { activeOwnerScopeGeneration, activeOwnerScopeId } from './ActiveOwnerScopeBridge';
import { resolveLegacyPrefsUpgradeOwner } from './LegacyPrefsOwnerMigration';

export const SSH_FORWARDING_PROFILE_PREFERENCES_NAME: string = 'RemoteDesktopSshForwardingProfilePrefs';
const SSH_FORWARDING_PROFILE_KEY_PREFIX: string = 'ssh.forwarding.profiles.v1:';

export interface SshForwardingProfilesEnvelopeV1 {
  schemaVersion: 1;
  profiles: SshForwardingProfile[];
  updatedAtMs: number;
}
export interface SshForwardingPreferenceRead { ok: boolean; value: string; }
export interface SshForwardingPreferenceAdapter {
  read(context: common.Context, storeName: string, key: string): SshForwardingPreferenceRead;
  write(context: common.Context, storeName: string, key: string, value: string,
    isCurrent: () => boolean): Promise<boolean>;
  remove(context: common.Context, storeName: string, key: string): Promise<boolean>;
}

class HarmonySshForwardingPreferenceAdapter implements SshForwardingPreferenceAdapter {
  read(context: common.Context, storeName: string, key: string): SshForwardingPreferenceRead {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: storeName });
      const value: Object = prefs.getSync(key, '') as Object;
      return typeof value === 'string' ? { ok: true, value: value as string } : { ok: false, value: '' };
    } catch (_err) { return { ok: false, value: '' }; }
  }
  async write(context: common.Context, storeName: string, key: string, value: string,
    isCurrent: () => boolean): Promise<boolean> {
    try {
      const prefs = await preferences.getPreferences(context, { name: storeName });
      if (!isCurrent()) { return false; }
      await prefs.put(key, value);
      await prefs.flush();
      return await prefs.get(key, '') === value;
    } catch (_err) { return false; }
  }
  async remove(context: common.Context, storeName: string, key: string): Promise<boolean> {
    try {
      const prefs = await preferences.getPreferences(context, { name: storeName });
      await prefs.delete(key);
      await prefs.flush();
      return await prefs.get(key, '') === '';
    } catch (_err) { return false; }
  }
}

let forwardingPreferenceAdapter: SshForwardingPreferenceAdapter =
  new HarmonySshForwardingPreferenceAdapter();
let forwardingWriteTail: Promise<void> = Promise.resolve();
let forwardingRevision: number = 0;
// Sync readers continue to see the old value while Preferences stages a write before flush.
const forwardingPreviousValues: Map<string, string> = new Map<string, string>();
const forwardingMigrations: Set<string> = new Set<string>();

function queueForwardingWrite<T>(work: () => Promise<T>): Promise<T> {
  const result: Promise<T> = forwardingWriteTail.then(work);
  forwardingWriteTail = result.then((): void => {}, (): void => {});
  return result;
}


export function setSshForwardingPreferenceAdapterForTest(
  adapter: SshForwardingPreferenceAdapter | null
): void {
  forwardingPreferenceAdapter = adapter === null
    ? new HarmonySshForwardingPreferenceAdapter() : adapter;
}

export function forwardingProfilePreferenceKey(ownerHostId: string): string {
  return SSH_FORWARDING_PROFILE_KEY_PREFIX + encodeURIComponent(ownerHostId.trim());
}

function scopedForwardingPreferenceKey(accountScope: string, ownerHostId: string): string {
  return SSH_FORWARDING_PROFILE_KEY_PREFIX + 'scope:' + encodeURIComponent(accountScope) + ':' +
    encodeURIComponent(ownerHostId.trim());
}

const PROFILE_KEYS: string[] = [
  'id', 'mode', 'bindHost', 'bindPort', 'targetHost', 'targetPort', 'maxConnections',
  'enabled', 'startPolicy', 'allowPublicBind', 'minBindPort', 'maxBindPort', 'maxBytes', 'expiresAtMs'
];

function hasOnlyProfileKeys(profile: SshForwardingProfile): boolean {
  const keys: string[] = Object.keys(profile as Object);
  for (let index: number = 0; index < keys.length; index++) {
    if (PROFILE_KEYS.indexOf(keys[index]) < 0) { return false; }
  }
  return true;
}

function validTimestamp(value: number): boolean {
  return Number.isFinite(value) && Number.isInteger(value) && value >= 0;
}

export function serializeSshForwardingProfilesEnvelope(
  envelope: SshForwardingProfilesEnvelopeV1
): string | null {
  const raw: Object = envelope as Object;
  const record: Record<string, Object> = raw as Record<string, Object>;
  const keys: string[] = Object.keys(record);
  if (keys.some((key: string): boolean =>
    ['schemaVersion', 'profiles', 'updatedAtMs'].indexOf(key) < 0) ||
    record['schemaVersion'] !== 1 || !Array.isArray(record['profiles']) ||
    typeof record['updatedAtMs'] !== 'number' || !validTimestamp(record['updatedAtMs'] as number)) {
    return null;
  }
  const profiles: SshForwardingProfile[] = record['profiles'] as SshForwardingProfile[];
  for (let index: number = 0; index < profiles.length; index++) {
    if (!hasOnlyProfileKeys(profiles[index])) { return null; }
  }
  const validation = validateSshForwardingProfiles(profiles);
  if (!validation.valid) { return null; }
  try {
    return JSON.stringify({ schemaVersion: 1, profiles: validation.profiles, updatedAtMs: record['updatedAtMs'] });
  } catch (_err) { return null; }
}

export function deserializeSshForwardingProfilesEnvelope(
  raw: string
): SshForwardingProfilesEnvelopeV1 | null {
  try {
    if (raw.trim().length === 0) {
      return { schemaVersion: 1, profiles: [], updatedAtMs: 0 };
    }
    const parsed: Object = JSON.parse(raw) as Object;
    const record: Record<string, Object> = parsed as Record<string, Object>;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) { return null; }
    const keys: string[] = Object.keys(record);
    if (keys.some((key: string): boolean =>
      ['schemaVersion', 'profiles', 'updatedAtMs'].indexOf(key) < 0) ||
      record['schemaVersion'] !== 1 || !Array.isArray(record['profiles']) ||
      typeof record['updatedAtMs'] !== 'number' || !validTimestamp(record['updatedAtMs'] as number)) {
      return null;
    }
    const profiles: SshForwardingProfile[] = record['profiles'] as SshForwardingProfile[];
    for (let index: number = 0; index < profiles.length; index++) {
      if (!hasOnlyProfileKeys(profiles[index])) { return null; }
    }
    const validation = validateSshForwardingProfiles(profiles);
    return validation.valid ? {
      schemaVersion: 1, profiles: validation.profiles,
      updatedAtMs: record['updatedAtMs'] as number
    } : null;
  } catch (_err) { return null; }
}

interface OwnerState {
  profiles: SshForwardingProfile[];
  scopedRaw: string;
  legacyRaw: string;
  readable: boolean;
}

interface ForwardingOperation {
  context: common.Context;
  adapter: SshForwardingPreferenceAdapter;
  scopeId: string;
  scopeGeneration: number;
  current: () => boolean;
}

export type SshForwardingRestoreResult = 'applied' | 'existing' | 'conflict' | 'storage';

function cloneProfile(profile: SshForwardingProfile): SshForwardingProfile {
  return {
    id: profile.id, mode: profile.mode, bindHost: profile.bindHost, bindPort: profile.bindPort,
    targetHost: profile.targetHost, targetPort: profile.targetPort,
    maxConnections: profile.maxConnections, enabled: profile.enabled,
    startPolicy: profile.startPolicy, allowPublicBind: profile.allowPublicBind,
    minBindPort: profile.minBindPort, maxBindPort: profile.maxBindPort,
    maxBytes: profile.maxBytes, expiresAtMs: profile.expiresAtMs
  };
}

export class SshForwardingProfileStore {
  private context: common.Context | null = null;
  private initialization: number = 0;
  private restoreFence: LocalBackupRestoreFence | null = null;
  private cachedScope: string = '';
  private cachedGeneration: number = -1;
  private cachedRevision: number = -1;
  private readonly owners: Map<string, OwnerState> = new Map<string, OwnerState>();

  init(context: common.Context, restoreFence: LocalBackupRestoreFence | null = null): boolean {
    this.initialization++;
    this.owners.clear();
    this.restoreFence = restoreFence;
    this.context = restoreFence === null || restoreFence.isCurrent() ? context : null;
    return this.context !== null;
  }

  private operation(alsoCurrent: () => boolean): ForwardingOperation | null {
    const context = this.context;
    const fence = this.restoreFence;
    if (context === null || (fence !== null && !fence.isCurrent())) { return null; }
    const scopeId: string = fence?.lease.ownerScopeId ?? activeOwnerScopeId();
    const scopeGeneration: number = activeOwnerScopeGeneration();
    const initialization: number = this.initialization;
    const adapter = forwardingPreferenceAdapter;
    const current = (): boolean => this.initialization === initialization && adapter === forwardingPreferenceAdapter &&
      scopeId === activeOwnerScopeId() && scopeGeneration === activeOwnerScopeGeneration() &&
      (fence === null || fence.isCurrent()) && alsoCurrent();
    return { context, adapter, scopeId, scopeGeneration, current };
  }

  load(ownerHostId: string): SshForwardingProfile[] {
    const owner: string = ownerHostId.trim();
    const operation = this.operation((): boolean => true);
    if (owner === '' || operation === null || !operation.current()) { return []; }
    if (this.cachedScope !== operation.scopeId || this.cachedGeneration !== operation.scopeGeneration ||
      this.cachedRevision !== forwardingRevision) {
      this.owners.clear();
      this.cachedScope = operation.scopeId;
      this.cachedGeneration = operation.scopeGeneration;
      this.cachedRevision = forwardingRevision;
    }
    let state: OwnerState | undefined = this.owners.get(owner);
    const key: string = scopedForwardingPreferenceKey(operation.scopeId, owner);
    if (state === undefined) {
      const loaded: OwnerState | null = this.readOwner(operation, owner, key);
      if (loaded === null) { return []; }
      this.owners.set(owner, loaded);
      state = loaded;
    }
    if (!state.readable) { return []; }
    if (state.legacyRaw !== '') { this.migrateLegacy(operation, owner, key); }
    return state.profiles.map(cloneProfile);
  }

  list(ownerHostId: string): SshForwardingProfile[] { return this.load(ownerHostId); }

  async upsert(ownerHostId: string, profile: SshForwardingProfile,
    alsoCurrent: () => boolean = (): boolean => true): Promise<boolean> {
    const result = await this.writeProfile(ownerHostId, profile, false, alsoCurrent);
    return result === 'applied' || result === 'existing';
  }

  async restore(ownerHostId: string, profile: SshForwardingProfile,
    alsoCurrent: () => boolean): Promise<SshForwardingRestoreResult> {
    return await this.writeProfile(ownerHostId, profile, true, alsoCurrent);
  }

  private async writeProfile(ownerHostId: string, profile: SshForwardingProfile, insertOnly: boolean,
    alsoCurrent: () => boolean): Promise<SshForwardingRestoreResult> {
    const owner: string = ownerHostId.trim();
    const operation = this.operation(alsoCurrent);
    if (operation === null || owner === '' || !hasOnlyProfileKeys(profile)) { return 'storage'; }
    const validation = validateSshForwardingProfiles([profile]);
    if (!validation.valid) { return 'storage'; }
    const candidate: SshForwardingProfile = validation.profiles[0];
    const key: string = scopedForwardingPreferenceKey(operation.scopeId, owner);
    return await queueForwardingWrite(async (): Promise<SshForwardingRestoreResult> => {
      if (!operation.current()) { return 'storage'; }
      const state: OwnerState | null = this.readOwner(operation, owner, key);
      if (state === null || !state.readable) { return 'storage'; }
      const index: number = state.profiles.findIndex((item: SshForwardingProfile): boolean => item.id === candidate.id);
      if (insertOnly && index >= 0) {
        return JSON.stringify(state.profiles[index]) === JSON.stringify(candidate) ? 'existing' : 'conflict';
      }
      const next: SshForwardingProfile[] = state.profiles.slice();
      if (index >= 0) { next[index] = candidate; } else { next.push(candidate); }
      return await this.persist(operation, key, state.scopedRaw, next) ? 'applied' : 'storage';
    });
  }

  async remove(ownerHostId: string, id: string, alsoCurrent: () => boolean = (): boolean => true): Promise<boolean> {
    const profileId: string = id.trim();
    return await this.removeProfiles(ownerHostId,
      (profile: SshForwardingProfile): boolean => profile.id !== profileId, alsoCurrent);
  }

  async clear(ownerHostId: string, alsoCurrent: () => boolean = (): boolean => true): Promise<boolean> {
    return await this.removeProfiles(ownerHostId, (): boolean => false, alsoCurrent);
  }

  private async removeProfiles(ownerHostId: string, keep: (profile: SshForwardingProfile) => boolean,
    alsoCurrent: () => boolean): Promise<boolean> {
    const owner: string = ownerHostId.trim();
    const operation = this.operation(alsoCurrent);
    if (operation === null || owner === '') { return false; }
    const key: string = scopedForwardingPreferenceKey(operation.scopeId, owner);
    return await queueForwardingWrite(async (): Promise<boolean> => {
      if (!operation.current()) { return false; }
      const state: OwnerState | null = this.readOwner(operation, owner, key);
      if (state === null || !state.readable) { return false; }
      const next: SshForwardingProfile[] = state.profiles.filter(keep);
      if (next.length === state.profiles.length) { return true; }
      // A durable empty envelope prevents retained legacy settings from reappearing.
      return await this.persist(operation, key, state.scopedRaw, next);
    });
  }

  private readOwner(operation: ForwardingOperation, owner: string, key: string): OwnerState | null {
    const previous: string | undefined = forwardingPreviousValues.get(key);
    const scopedRead: SshForwardingPreferenceRead = previous === undefined
      ? operation.adapter.read(operation.context, SSH_FORWARDING_PROFILE_PREFERENCES_NAME, key)
      : { ok: true, value: previous };
    if (!scopedRead.ok) { return null; }
    let legacyRaw: string = '';
    if (scopedRead.value.trim() === '' && operation.current() &&
      resolveLegacyPrefsUpgradeOwner(operation.context, operation.scopeId) === operation.scopeId) {
      const legacyRead = operation.adapter.read(operation.context, SSH_FORWARDING_PROFILE_PREFERENCES_NAME,
        forwardingProfilePreferenceKey(owner));
      if (!legacyRead.ok) { return null; }
      legacyRaw = legacyRead.value;
    }
    const parsed = deserializeSshForwardingProfilesEnvelope(legacyRaw !== '' ? legacyRaw : scopedRead.value);
    return { scopedRaw: scopedRead.value, legacyRaw, readable: parsed !== null, profiles: parsed?.profiles ?? [] };
  }

  private migrateLegacy(operation: ForwardingOperation, owner: string, key: string): void {
    if (forwardingMigrations.has(key)) { return; }
    forwardingMigrations.add(key);
    void queueForwardingWrite(async (): Promise<void> => {
      try {
        if (!operation.current()) { return; }
        const state = this.readOwner(operation, owner, key);
        if (state !== null && state.readable && state.legacyRaw.trim() !== '') {
          await this.commit(operation, key, state.scopedRaw, state.legacyRaw);
        }
      } finally {
        forwardingMigrations.delete(key);
      }
    }).catch((): void => {});
  }

  private async persist(operation: ForwardingOperation, key: string, previous: string,
    profiles: SshForwardingProfile[]): Promise<boolean> {
    const snapshot: string | null = serializeSshForwardingProfilesEnvelope({
      schemaVersion: 1, profiles, updatedAtMs: Date.now()
    });
    return snapshot !== null && operation.current() && await this.commit(operation, key, previous, snapshot);
  }

  private async commit(operation: ForwardingOperation, key: string, previous: string,
    next: string): Promise<boolean> {
    if (!operation.current()) { return false; }
    const adapter = operation.adapter;
    const context = operation.context;
    const name: string = SSH_FORWARDING_PROFILE_PREFERENCES_NAME;
    forwardingPreviousValues.set(key, previous);
    try {
      const written: boolean = await adapter.write(context, name, key, next, operation.current);
      const confirmed = adapter.read(context, name, key);
      if (written && operation.current() && confirmed.ok && confirmed.value === next) { return true; }
      if (!confirmed.ok || confirmed.value !== previous) {
        // Restore only the captured account's key while the write lane is still exclusive.
        if (previous === '') { await adapter.remove(context, name, key); }
        else { await adapter.write(context, name, key, previous, (): boolean => true); }
      }
      return false;
    } finally {
      forwardingPreviousValues.delete(key);
      forwardingRevision++;
    }
  }
}
