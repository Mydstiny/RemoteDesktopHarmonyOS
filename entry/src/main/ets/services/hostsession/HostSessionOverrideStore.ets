/**
 * HostSessionOverrideStore.ets — the per-host override layer of 会话设置跟随主机 (plan 2026-12-09 §9).
 *
 * Two backends, picked by the item's scope:
 * - synced: one usersettings row per host item, `host.session.v1.<protocol>.<hostId>.<itemKey>` → `{"v","at"}`; a reset
 *   writes `{"deleted":true,"at"}` so it reaches other devices. Conflicts follow CloudStore's usersettings sync: the
 *   last pushed row wins, like `pro.proxy.`; `at` is informational and not used to merge. The account is isolated by
 *   usersettings.userid (CloudStore).
 * - device: Preferences file `HostSessionOverrides`, `v1|<owner>|<protocol>|<hostId>|<deviceScope>|<itemKey>`; a
 *   reset deletes the key.
 *
 * Only the item a host changed is stored; everything else follows the global default (Q1). 「应用到所有主机」 writes
 * the global default and clears this host's own value; other hosts keep theirs (§8).
 *
 * Ports are injected (HostSessionOverrideRuntime wires production), so the store has no `@kit` import and Node tests
 * drive it directly.
 */
import {
  HOST_SESSION_SYNCED_PREFIX,
  HostSessionDeviceKeyParts,
  HostSessionDeviceScope,
  HostSessionEnvelope,
  HostSessionGlobalDefaultsPort,
  HostSessionGlobalReader,
  HostSessionGroup,
  HostSessionProtocol,
  HostSessionResolution,
  HostSessionSettingItem,
  HostSessionSyncedKeyParts,
  HostSessionValue,
  hostSessionCanApplyToAll,
  hostSessionDeviceHostPrefix,
  hostSessionDeviceKey,
  hostSessionHostIdForms,
  hostSessionProtocolsOfHost,
  hostSessionSyncedKey,
  isHostSessionMigrationMarkerKey,
  normalizeHostSessionValue,
  parseHostSessionDeviceKey,
  parseHostSessionEnvelope,
  parseHostSessionSyncedKey,
  resolveHostSessionSetting,
  serializeHostSessionTombstone,
  serializeHostSessionValue,
  hostSessionHostDeviceOnly,
  hostSessionCanonicalHostId
} from './HostSessionSettingPolicy';
import { HostSessionExternalAdapter, HostSessionHostRef, HostSessionSettingCatalog } from './HostSessionSettingCatalog';

/** The usersettings rows of the current account (CloudStore.loadUserSettings / upsertUserSetting). */
export interface HostSessionSyncedPort {
  /** Returns a check that stays true while the account captured now is still current. */
  captureScope?(): () => boolean;
  all(): Record<string, string | number | boolean>;
  put(key: string, value: string): boolean;
  /** Several rows in one transaction (CloudStore.upsertUserSettingsBatch); all or nothing. */
  putAll(entries: HostSessionSyncedEntry[]): boolean;
}

export interface HostSessionSyncedEntry {
  key: string;
  value: string;
}

/** The device Preferences file `HostSessionOverrides`. */
export interface HostSessionDevicePort {
  all(): Record<string, string>;
  put(key: string, value: string): boolean;
  remove(keys: string[]): boolean;
}

export interface HostSessionStorePorts {
  synced: HostSessionSyncedPort;
  device: HostSessionDevicePort;
  globals: HostSessionGlobalDefaultsPort;
  /** Owner scope of the device keys: the active account scope ('device-local' signed out). */
  ownerScopeId: () => string;
  now?: () => number;
  catalog?: HostSessionSettingCatalog;
}

export type HostSessionChangeKind = 'set' | 'reset' | 'apply_all' | 'clear_host' | 'copy_host';

export interface HostSessionChange {
  kind: HostSessionChangeKind;
  protocol: HostSessionProtocol;
  hostId: string;
  /** Item keys touched; empty for clear/copy of a whole host. */
  keys: string[];
}

export type HostSessionChangeListener = (change: HostSessionChange) => void;

/** Result of clearHost / copyHost: rows written or removed, and steps that failed (0 = complete). */
export interface HostSessionBulkResult {
  changed: number;
  failures: number;
}

class NoopSyncedPort implements HostSessionSyncedPort {
  all(): Record<string, string | number | boolean> { return {}; }
  put(_key: string, _value: string): boolean { return false; }
  putAll(_entries: HostSessionSyncedEntry[]): boolean { return false; }
}

class NoopDevicePort implements HostSessionDevicePort {
  all(): Record<string, string> { return {}; }
  put(_key: string, _value: string): boolean { return false; }
  remove(_keys: string[]): boolean { return false; }
}

/** Reads no global default: for passes that only ask what a host set on its own. */
class NoGlobals implements HostSessionGlobalReader {
  read(_globalKey: string): HostSessionValue | undefined { return undefined; }
}

const NO_GLOBALS: HostSessionGlobalReader = new NoGlobals();

class NoopGlobalPort implements HostSessionGlobalDefaultsPort {
  read(_globalKey: string): HostSessionValue | undefined { return undefined; }
  write(_globalKey: string, _value: HostSessionValue): boolean { return false; }
}

export class HostSessionOverrideStore {
  private static instance: HostSessionOverrideStore | null = null;
  private synced: HostSessionSyncedPort = new NoopSyncedPort();
  private device: HostSessionDevicePort = new NoopDevicePort();
  private globals: HostSessionGlobalDefaultsPort = new NoopGlobalPort();
  private owner: () => string = (): string => 'device-local';
  private clock: () => number = (): number => Date.now();
  private catalog: HostSessionSettingCatalog = HostSessionSettingCatalog.getInstance();
  private configured: boolean = false;
  private listeners: HostSessionChangeListener[] = [];

  static getInstance(): HostSessionOverrideStore {
    if (HostSessionOverrideStore.instance === null) {
      HostSessionOverrideStore.instance = new HostSessionOverrideStore();
    }
    return HostSessionOverrideStore.instance;
  }

  /** A store of its own (tests); the app uses getInstance(). */
  static create(ports: HostSessionStorePorts): HostSessionOverrideStore {
    const store: HostSessionOverrideStore = new HostSessionOverrideStore();
    store.configure(ports);
    return store;
  }

  configure(ports: HostSessionStorePorts): void {
    this.synced = ports.synced;
    this.device = ports.device;
    this.globals = ports.globals;
    this.owner = ports.ownerScopeId;
    if (ports.now !== undefined) { this.clock = ports.now; }
    if (ports.catalog !== undefined) { this.catalog = ports.catalog; }
    this.configured = true;
  }

  isConfigured(): boolean {
    return this.configured;
  }

  settingCatalog(): HostSessionSettingCatalog {
    return this.catalog;
  }

  onChange(listener: HostSessionChangeListener): () => void {
    if (this.listeners.indexOf(listener) < 0) { this.listeners.push(listener); }
    return (): void => {
      const index: number = this.listeners.indexOf(listener);
      if (index >= 0) { this.listeners.splice(index, 1); }
    };
  }

  // ---- reads ----

  /** Effective value of one item for one host; null for an item that is not registered. */
  resolve(protocol: HostSessionProtocol, hostId: string, key: string,
    deviceScope: HostSessionDeviceScope): HostSessionResolution | null {
    const item: HostSessionSettingItem | null = this.catalog.lookup(protocol, key);
    if (item === null) { return null; }
    return this.resolveItem(item, hostId, deviceScope, this.readSynced(), this.readDevice());
  }

  /** Every registered item of the protocol, read once from each backend (connect-time snapshot, §3.2). */
  resolveAll(protocol: HostSessionProtocol, hostId: string,
    deviceScope: HostSessionDeviceScope): Map<string, HostSessionResolution> {
    const result: Map<string, HostSessionResolution> = new Map<string, HostSessionResolution>();
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const device: Record<string, string> = this.readDevice();
    const items: HostSessionSettingItem[] = this.catalog.list(protocol);
    const globals: HostSessionGlobalReader = this.globalSnapshot();
    for (let i = 0; i < items.length; i++) {
      result.set(items[i].key, this.resolveItem(items[i], hostId, deviceScope, synced, device, globals));
    }
    return result;
  }

  /**
   * The values this host keeps on its own in the layer (external stores left out), by item key. Reads no global
   * default, so the Moonlight launch can lay them over the settings record it already loaded (M6).
   */
  ownValues(protocol: HostSessionProtocol, hostId: string,
    deviceScope: HostSessionDeviceScope): Map<string, HostSessionValue> {
    return this.ownValuesFrom(protocol, hostId, deviceScope, this.readSynced(), this.readDevice());
  }

  /** ownValues of several hosts, reading each backend once. */
  ownValuesOfHosts(protocol: HostSessionProtocol, hostIds: string[],
    deviceScope: HostSessionDeviceScope): Map<string, Map<string, HostSessionValue>> {
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const device: Record<string, string> = this.readDevice();
    const result: Map<string, Map<string, HostSessionValue>> = new Map<string, Map<string, HostSessionValue>>();
    for (let i = 0; i < hostIds.length; i++) {
      result.set(hostIds[i], this.ownValuesFrom(protocol, hostIds[i], deviceScope, synced, device));
    }
    return result;
  }

  private ownValuesFrom(protocol: HostSessionProtocol, hostId: string, deviceScope: HostSessionDeviceScope,
    synced: Record<string, string | number | boolean>, device: Record<string, string>): Map<string, HostSessionValue> {
    const result: Map<string, HostSessionValue> = new Map<string, HostSessionValue>();
    const items: HostSessionSettingItem[] = this.catalog.list(protocol);
    for (let i = 0; i < items.length; i++) {
      if (items[i].external !== undefined) { continue; }
      const resolution: HostSessionResolution =
        this.resolveItem(items[i], hostId, deviceScope, synced, device, NO_GLOBALS);
      if (resolution.overridden) { result.set(items[i].key, resolution.value); }
    }
    return result;
  }

  isOverridden(protocol: HostSessionProtocol, hostId: string, key: string, deviceScope: HostSessionDeviceScope): boolean {
    const resolution: HostSessionResolution | null = this.resolve(protocol, hostId, key, deviceScope);
    return resolution !== null && resolution.overridden;
  }

  /** Keys this host changed on its own, in catalog order; optionally only one group. Summary-only items are left out. */
  overriddenKeys(protocol: HostSessionProtocol, hostId: string, deviceScope: HostSessionDeviceScope,
    group?: HostSessionGroup): string[] {
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const device: Record<string, string> = this.readDevice();
    const items: HostSessionSettingItem[] = group === undefined ? this.catalog.list(protocol) :
      this.catalog.listByGroup(protocol, group);
    const keys: string[] = [];
    for (let i = 0; i < items.length; i++) {
      if (items[i].summaryOnly === true) { continue; }
      if (this.resolveItem(items[i], hostId, deviceScope, synced, device, NO_GLOBALS).overridden) { keys.push(items[i].key); }
    }
    return keys;
  }

  /** The summary-only items this host has (existing per-host stores): listed in the summary, never counted. */
  summaryOnlyKeys(protocol: HostSessionProtocol, hostId: string, deviceScope: HostSessionDeviceScope): string[] {
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const device: Record<string, string> = this.readDevice();
    return this.catalog.list(protocol).filter((item: HostSessionSettingItem): boolean => item.summaryOnly === true &&
      this.resolveItem(item, hostId, deviceScope, synced, device, NO_GLOBALS).overridden)
      .map((item: HostSessionSettingItem): string => item.key);
  }

  /** overriddenKeys of several hosts, reading each backend once; hosts that follow everything are left out. */
  overriddenKeysOfHosts(protocol: HostSessionProtocol, hostIds: string[],
    deviceScope: HostSessionDeviceScope): Map<string, string[]> {
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const device: Record<string, string> = this.readDevice();
    const items: HostSessionSettingItem[] = this.catalog.list(protocol);
    const result: Map<string, string[]> = new Map<string, string[]>();
    for (let h = 0; h < hostIds.length; h++) {
      const keys: string[] = [];
      for (let i = 0; i < items.length; i++) {
        if (items[i].summaryOnly === true) { continue; }
        if (this.resolveItem(items[i], hostIds[h], deviceScope, synced, device, NO_GLOBALS).overridden) {
          keys.push(items[i].key);
        }
      }
      if (keys.length > 0) { result.set(hostIds[h], keys); }
    }
    return result;
  }

  // ---- writes ----

  /** Saves a host's own value; false for an unknown/external item, an invalid value or a failed write. */
  set(protocol: HostSessionProtocol, hostId: string, key: string, deviceScope: HostSessionDeviceScope,
    value: HostSessionValue): boolean {
    const item: HostSessionSettingItem | null = this.catalog.lookup(protocol, key);
    if (item === null || item.external !== undefined) { return false; }
    const normalized: HostSessionValue | null = normalizeHostSessionValue(item, value);
    if (normalized === null) { return false; }
    const storageKey: string = this.storageKey(item, hostId, deviceScope);
    if (storageKey === '') { return false; }
    // Already this host's own value: nothing to write (an explicit pick equal to the global still is an override).
    const existing: HostSessionEnvelope | null = parseHostSessionEnvelope(this.syncedFor(item, hostId) ?
      this.readSynced()[storageKey] : this.readDevice()[storageKey]);
    if (existing !== null && !existing.deleted && normalizeHostSessionValue(item, existing.value) === normalized) {
      return true;
    }
    const payload: string = serializeHostSessionValue(normalized, this.now());
    const ok: boolean = this.syncedFor(item, hostId) ? this.putSynced(storageKey, payload) :
      this.putDevice(storageKey, payload);
    if (ok) { this.emit('set', protocol, hostId, [key]); }
    return ok;
  }

  /** 恢复跟随全局 for one item. True when nothing is left to reset. */
  resetKey(protocol: HostSessionProtocol, hostId: string, key: string, deviceScope: HostSessionDeviceScope): boolean {
    const item: HostSessionSettingItem | null = this.catalog.lookup(protocol, key);
    if (item === null) { return false; }
    const ok: boolean = this.resetItems([item], hostId, deviceScope);
    if (ok) { this.emit('reset', protocol, hostId, [key]); }
    return ok;
  }

  resetGroup(protocol: HostSessionProtocol, hostId: string, group: HostSessionGroup,
    deviceScope: HostSessionDeviceScope): boolean {
    const items: HostSessionSettingItem[] = this.catalog.listByGroup(protocol, group)
      .filter((item: HostSessionSettingItem): boolean => item.summaryOnly !== true);
    const ok: boolean = this.resetItems(items, hostId, deviceScope);
    this.emit('reset', protocol, hostId, items.map((item: HostSessionSettingItem): string => item.key));
    return ok;
  }

  resetAll(protocol: HostSessionProtocol, hostId: string, deviceScope: HostSessionDeviceScope): boolean {
    const items: HostSessionSettingItem[] = this.catalog.list(protocol)
      .filter((item: HostSessionSettingItem): boolean => item.summaryOnly !== true);
    const ok: boolean = this.resetItems(items, hostId, deviceScope);
    this.emit('reset', protocol, hostId, items.map((item: HostSessionSettingItem): string => item.key));
    return ok;
  }

  /**
   * 应用到所有主机: the host's current value becomes the global default, and this host's own value is cleared so it
   * follows again. Other hosts' own values stay (§8). False for items without a global default (Q7).
   */
  applyToAll(protocol: HostSessionProtocol, hostId: string, key: string, deviceScope: HostSessionDeviceScope): boolean {
    const item: HostSessionSettingItem | null = this.catalog.lookup(protocol, key);
    if (item === null || !hostSessionCanApplyToAll(item)) { return false; }
    if (item.external !== undefined) {
      const adapter: HostSessionExternalAdapter | null = this.catalog.external(item.external);
      if (adapter === null) { return false; }
      const ok: boolean = this.safely((): boolean => adapter.applyToAll(this.hostRef(item, hostId, deviceScope), key));
      if (ok) { this.emit('apply_all', protocol, hostId, [key]); }
      return ok;
    }
    const resolution: HostSessionResolution =
      this.resolveItem(item, hostId, deviceScope, this.readSynced(), this.readDevice());
    if (!this.writeGlobal(item.globalKey, resolution.value)) { return false; }
    const cleared: boolean = this.resetItems([item], hostId, deviceScope);
    this.emit('apply_all', protocol, hostId, [key]);
    return cleared;
  }

  /**
   * Host deleted: tombstones its synced rows and removes its device keys (every device scope of the owner) for the
   * host's protocol and cos, under every id form of the host (VNC: `<id>` and `vnc:<id>`), and asks the external
   * adapters of those protocols that declare `clear`.
   */
  clearHost(protocol: HostSessionProtocol, hostId: string, ownerScopeId?: string): HostSessionBulkResult {
    const result: HostSessionBulkResult = { changed: 0, failures: 0 };
    const forms: string[] = hostSessionHostIdForms(protocol, hostId);
    if (forms.length === 0) { return result; }
    const protocols: HostSessionProtocol[] = hostSessionProtocolsOfHost(protocol);
    const owner: string = this.ownerOr(ownerScopeId);
    const stillCurrent: () => boolean = this.captureScope();
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const tombstone: string = serializeHostSessionTombstone(this.now());
    const entries: HostSessionSyncedEntry[] = [];
    const syncedKeys: string[] = Object.keys(synced);
    for (let i = 0; i < syncedKeys.length; i++) {
      const parts: HostSessionSyncedKeyParts | null = parseHostSessionSyncedKey(syncedKeys[i]);
      if (parts === null || forms.indexOf(parts.hostId) < 0 || protocols.indexOf(parts.protocol) < 0) { continue; }
      const envelope: HostSessionEnvelope | null = parseHostSessionEnvelope(synced[syncedKeys[i]]);
      if (envelope !== null && envelope.deleted) { continue; }
      entries.push({ key: syncedKeys[i], value: tombstone });
    }
    if (entries.length > 0) {
      if (!stillCurrent()) { result.failures++; return result; }
      if (this.putSyncedAll(entries)) { result.changed += entries.length; } else { result.failures++; }
    }
    const deviceKeys: string[] = this.deviceKeysOfHost(owner, protocols, forms);
    if (deviceKeys.length > 0) {
      if (this.removeDevice(deviceKeys)) { result.changed += deviceKeys.length; } else { result.failures++; }
    }
    this.forEachExternal(protocols, (adapter: HostSessionExternalAdapter, itemProtocol: HostSessionProtocol): void => {
      if (adapter.clear === undefined) { return; }
      for (let f = 0; f < forms.length; f++) {
        const id: string = forms[f];
        if (!this.safely((): boolean => adapter.clear?.(owner, itemProtocol, id) === true)) { result.failures++; }
      }
    });
    for (let p = 0; p < protocols.length; p++) {
      for (let f = 0; f < forms.length; f++) { this.emit('clear_host', protocols[p], forms[f], []); }
    }
    return result;
  }

  /**
   * 主机副本: copies the source's own values (both backends, every device scope of the owner) of the host's protocol
   * and cos to the target, id form by id form, except the security group, which stays with the source.
   */
  copyHost(protocol: HostSessionProtocol, sourceHostId: string, targetHostId: string,
    ownerScopeId?: string): HostSessionBulkResult {
    const result: HostSessionBulkResult = { changed: 0, failures: 0 };
    const sources: string[] = hostSessionHostIdForms(protocol, sourceHostId);
    const targets: string[] = hostSessionHostIdForms(protocol, targetHostId);
    if (sources.length === 0 || sources.length !== targets.length || sources[0] === targets[0]) { return result; }
    const protocols: HostSessionProtocol[] = hostSessionProtocolsOfHost(protocol);
    const owner: string = this.ownerOr(ownerScopeId);
    const stillCurrent: () => boolean = this.captureScope();
    const at: number = this.now();
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const syncedKeys: string[] = Object.keys(synced);
    const entries: HostSessionSyncedEntry[] = [];
    for (let i = 0; i < syncedKeys.length; i++) {
      const parts: HostSessionSyncedKeyParts | null = parseHostSessionSyncedKey(syncedKeys[i]);
      if (parts === null || protocols.indexOf(parts.protocol) < 0) { continue; }
      const form: number = sources.indexOf(parts.hostId);
      if (form < 0) { continue; }
      const envelope: HostSessionEnvelope | null = parseHostSessionEnvelope(synced[syncedKeys[i]]);
      if (envelope === null || envelope.deleted || this.staysWithSource(parts.protocol, parts.itemKey)) { continue; }
      const key: string = hostSessionSyncedKey(parts.protocol, targets[form], parts.itemKey);
      if (key === '') { result.failures++; continue; }
      entries.push({ key: key, value: serializeHostSessionValue(envelope.value, at) });
    }
    if (entries.length > 0) {
      if (!stillCurrent()) { result.failures++; return result; }
      if (this.putSyncedAll(entries)) { result.changed += entries.length; } else { result.failures++; }
    }
    const device: Record<string, string> = this.readDevice();
    const deviceKeys: string[] = this.deviceKeysOfHost(owner, protocols, sources);
    for (let i = 0; i < deviceKeys.length; i++) {
      const parts: HostSessionDeviceKeyParts | null = parseHostSessionDeviceKey(deviceKeys[i]);
      const envelope: HostSessionEnvelope | null = parseHostSessionEnvelope(device[deviceKeys[i]]);
      if (parts === null || envelope === null || envelope.deleted ||
        this.staysWithSource(parts.protocol, parts.itemKey)) { continue; }
      const form: number = sources.indexOf(parts.hostId);
      if (form < 0) { continue; }
      const key: string = hostSessionDeviceKey(owner, parts.protocol, targets[form], parts.deviceScope, parts.itemKey);
      if (key === '') { result.failures++; continue; }
      if (this.putDevice(key, serializeHostSessionValue(envelope.value, at))) { result.changed++; }
      else { result.failures++; }
    }
    this.forEachExternal(protocols, (adapter: HostSessionExternalAdapter, itemProtocol: HostSessionProtocol): void => {
      if (adapter.copy === undefined) { return; }
      for (let f = 0; f < sources.length; f++) {
        const from: string = sources[f];
        const to: string = targets[f];
        if (!this.safely((): boolean => adapter.copy?.(owner, itemProtocol, from, to) === true)) { result.failures++; }
      }
    });
    for (let p = 0; p < protocols.length; p++) {
      for (let f = 0; f < targets.length; f++) { this.emit('copy_host', protocols[p], targets[f], []); }
    }
    return result;
  }

  /**
   * One-time migration of an existing per-host value into the layer (§3.3). Writes only when the host has no row for
   * the item yet, so it is idempotent and never overwrites a later user choice. True when written.
   */
  migrateValue(protocol: HostSessionProtocol, hostId: string, key: string, deviceScope: HostSessionDeviceScope,
    legacy: Object | null | undefined): boolean {
    const item: HostSessionSettingItem | null = this.catalog.lookup(protocol, key);
    if (item === null || item.external !== undefined) { return false; }
    const storageKey: string = this.storageKey(item, hostId, deviceScope);
    if (storageKey === '') { return false; }
    const existing: Object | undefined = this.syncedFor(item, hostId) ? this.readSynced()[storageKey] :
      this.readDevice()[storageKey];
    if (parseHostSessionEnvelope(existing) !== null) { return false; }
    const value: HostSessionValue | null = normalizeHostSessionValue(item, legacy);
    if (value === null) { return false; }
    const payload: string = serializeHostSessionValue(value, this.now());
    return this.syncedFor(item, hostId) ? this.putSynced(storageKey, payload) : this.putDevice(storageKey, payload);
  }

  /** Whether a migration already ran for the owner (marker kept in the device store). */
  migrationDone(markerKey: string): boolean {
    return isHostSessionMigrationMarkerKey(markerKey) && this.readDevice()[markerKey] !== undefined;
  }

  markMigrationDone(markerKey: string): boolean {
    if (!isHostSessionMigrationMarkerKey(markerKey)) { return false; }
    return this.putDevice(markerKey, serializeHostSessionValue(true, this.now()));
  }

  // ---- internals ----

  /** Trust decisions (the security group, e.g. Q7 TLS) stay with the source host, like HostDuplicateLocalSettings. */
  private staysWithSource(protocol: HostSessionProtocol, itemKey: string): boolean {
    const item: HostSessionSettingItem | null = this.catalog.lookup(protocol, itemKey);
    return item !== null && item.group === 'security';
  }

  private ownerOr(ownerScopeId?: string): string {
    return ownerScopeId !== undefined && ownerScopeId.trim() !== '' ? ownerScopeId.trim() : this.ownerId();
  }

  private now(): number {
    try {
      const value: number = this.clock();
      return Number.isSafeInteger(value) && value >= 0 ? value : 0;
    } catch (_error) {
      return 0;
    }
  }

  private ownerId(): string {
    try {
      const owner: string = this.owner().trim();
      return owner === '' ? 'device-local' : owner;
    } catch (_error) {
      return 'device-local';
    }
  }

  private captureScope(): () => boolean {
    try {
      const check: (() => boolean) | undefined = this.synced.captureScope?.();
      return check === undefined ? (): boolean => true : check;
    } catch (_error) {
      return (): boolean => false;
    }
  }

  private readSynced(): Record<string, string | number | boolean> {
    try {
      const rows: Record<string, string | number | boolean> = this.synced.all();
      return rows === null || rows === undefined ? {} : rows;
    } catch (_error) {
      return {};
    }
  }

  private readDevice(): Record<string, string> {
    try {
      const rows: Record<string, string> = this.device.all();
      return rows === null || rows === undefined ? {} : rows;
    } catch (_error) {
      return {};
    }
  }

  private safely(step: () => boolean): boolean {
    try {
      return step();
    } catch (_error) {
      return false;
    }
  }

  private hostRef(item: HostSessionSettingItem, hostId: string, deviceScope: HostSessionDeviceScope): HostSessionHostRef {
    return {
      ownerScopeId: this.ownerId(), protocol: item.protocol, hostId: hostSessionCanonicalHostId(item.protocol, hostId),
      deviceScope: deviceScope
    };
  }

  /** Synced backend for this host's item: a synced item, unless the host keeps everything on the device (SSH over RustDesk). */
  private syncedFor(item: HostSessionSettingItem, hostId: string): boolean {
    return item.scope === 'synced' && !hostSessionHostDeviceOnly(hostId);
  }

  /** VNC rows always use the bare id (hostSessionCanonicalHostId), whichever form the caller holds (M5). */
  private storageKey(item: HostSessionSettingItem, hostId: string, deviceScope: HostSessionDeviceScope): string {
    const id: string = hostSessionCanonicalHostId(item.protocol, hostId);
    return this.syncedFor(item, id) ? hostSessionSyncedKey(item.protocol, id, item.key) :
      hostSessionDeviceKey(this.ownerId(), item.protocol, id, deviceScope, item.key);
  }

  private resolveItem(item: HostSessionSettingItem, hostId: string, deviceScope: HostSessionDeviceScope,
    synced: Record<string, string | number | boolean>, device: Record<string, string>,
    globals: HostSessionGlobalReader = this.globals): HostSessionResolution {
    const globalRaw: HostSessionValue | undefined = item.globalKey === '' ? undefined :
      this.readGlobal(item.globalKey, globals);
    if (item.external !== undefined) {
      const fallback: HostSessionResolution = resolveHostSessionSetting(item, null, globalRaw);
      const adapter: HostSessionExternalAdapter | null = this.catalog.external(item.external);
      if (adapter === null) { return fallback; }
      const ref: HostSessionHostRef = this.hostRef(item, hostId, deviceScope);
      let overridden: boolean = false;
      try { overridden = adapter.isOverridden(ref, item.key); } catch (_error) { overridden = false; }
      if (!overridden) { return fallback; }
      let own: HostSessionValue | undefined = undefined;
      try { own = adapter.read?.(ref, item.key); } catch (_error) { own = undefined; }
      const value: HostSessionValue | null = normalizeHostSessionValue(item, own);
      return { value: value === null ? fallback.value : value, overridden: true, source: 'override' };
    }
    const storageKey: string = this.storageKey(item, hostId, deviceScope);
    const raw: Object | undefined = storageKey === '' ? undefined :
      (this.syncedFor(item, hostId) ? synced[storageKey] : device[storageKey]);
    return resolveHostSessionSetting(item, parseHostSessionEnvelope(raw), globalRaw);
  }

  private putSynced(key: string, value: string): boolean {
    try { return this.synced.put(key, value); } catch (_error) { return false; }
  }

  private putSyncedAll(entries: HostSessionSyncedEntry[]): boolean {
    if (entries.length === 1) { return this.putSynced(entries[0].key, entries[0].value); }
    try { return this.synced.putAll(entries); } catch (_error) { return false; }
  }

  private putDevice(key: string, value: string): boolean {
    try { return this.device.put(key, value); } catch (_error) { return false; }
  }

  private removeDevice(keys: string[]): boolean {
    try { return this.device.remove(keys); } catch (_error) { return false; }
  }

  private writeGlobal(globalKey: string, value: HostSessionValue): boolean {
    try { return this.globals.write(globalKey, value); } catch (_error) { return false; }
  }

  private readGlobal(globalKey: string, globals: HostSessionGlobalReader): HostSessionValue | undefined {
    try {
      return globals.read(globalKey);
    } catch (_error) {
      return undefined;
    }
  }

  private globalSnapshot(): HostSessionGlobalReader {
    try {
      return this.globals.snapshot?.() ?? this.globals;
    } catch (_error) {
      return this.globals;
    }
  }

  private resetItems(items: HostSessionSettingItem[], hostId: string, deviceScope: HostSessionDeviceScope): boolean {
    let ok: boolean = true;
    const synced: Record<string, string | number | boolean> = this.readSynced();
    const device: Record<string, string> = this.readDevice();
    const deviceRemovals: string[] = [];
    const tombstones: HostSessionSyncedEntry[] = [];
    const at: number = this.now();
    for (let i = 0; i < items.length; i++) {
      const item: HostSessionSettingItem = items[i];
      if (item.external !== undefined) {
        const adapter: HostSessionExternalAdapter | null = this.catalog.external(item.external);
        if (adapter === null) { continue; }
        const ref: HostSessionHostRef = this.hostRef(item, hostId, deviceScope);
        if (this.safely((): boolean => adapter.isOverridden(ref, item.key)) &&
          !this.safely((): boolean => adapter.reset(ref, item.key))) { ok = false; }
        continue;
      }
      const key: string = this.storageKey(item, hostId, deviceScope);
      if (key === '') { ok = false; continue; }
      if (this.syncedFor(item, hostId)) {
        const envelope: HostSessionEnvelope | null = parseHostSessionEnvelope(synced[key]);
        // A row that is absent or already a tombstone needs nothing; an invalid row is replaced by a tombstone.
        if (synced[key] === undefined || (envelope !== null && envelope.deleted)) { continue; }
        tombstones.push({ key: key, value: serializeHostSessionTombstone(at) });
      } else if (device[key] !== undefined) {
        deviceRemovals.push(key);
      }
    }
    if (tombstones.length > 0 && !this.putSyncedAll(tombstones)) { ok = false; }
    if (deviceRemovals.length > 0 && !this.removeDevice(deviceRemovals)) { ok = false; }
    return ok;
  }

  private deviceKeysOfHost(owner: string, protocols: HostSessionProtocol[], hostIds: string[]): string[] {
    const keys: string[] = Object.keys(this.readDevice());
    const result: string[] = [];
    for (let p = 0; p < protocols.length; p++) {
      for (let h = 0; h < hostIds.length; h++) {
        const prefix: string = hostSessionDeviceHostPrefix(owner, protocols[p], hostIds[h]);
        if (prefix === '') { continue; }
        for (let i = 0; i < keys.length; i++) {
          if (keys[i].startsWith(prefix) && parseHostSessionDeviceKey(keys[i]) !== null) { result.push(keys[i]); }
        }
      }
    }
    return result;
  }

  /** Each external adapter once per protocol: only items of `protocols`, only adapters that declare that protocol. */
  private forEachExternal(protocols: HostSessionProtocol[],
    step: (adapter: HostSessionExternalAdapter, protocol: HostSessionProtocol) => void): void {
    const seen: string[] = [];
    const items: HostSessionSettingItem[] = this.catalog.all();
    for (let i = 0; i < items.length; i++) {
      const adapterId: string | undefined = items[i].external;
      if (adapterId === undefined || protocols.indexOf(items[i].protocol) < 0) { continue; }
      const mark: string = adapterId + '|' + items[i].protocol;
      if (seen.indexOf(mark) >= 0) { continue; }
      seen.push(mark);
      const adapter: HostSessionExternalAdapter | null = this.catalog.external(adapterId);
      if (adapter !== null && adapter.protocols.indexOf(items[i].protocol) >= 0) { step(adapter, items[i].protocol); }
    }
  }

  private emit(kind: HostSessionChangeKind, protocol: HostSessionProtocol, hostId: string, keys: string[]): void {
    const change: HostSessionChange = { kind: kind, protocol: protocol, hostId: hostId, keys: keys };
    const snapshot: HostSessionChangeListener[] = this.listeners.slice();
    for (let i = 0; i < snapshot.length; i++) {
      try { snapshot[i](change); } catch (_error) { /* isolate subscribers */ }
    }
  }
}

/** True for a usersettings key owned by this layer. */
export function isHostSessionSyncedSettingKey(key: string): boolean {
  return typeof key === 'string' && key.startsWith(HOST_SESSION_SYNCED_PREFIX);
}
