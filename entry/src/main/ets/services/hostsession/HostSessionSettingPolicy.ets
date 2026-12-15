/**
 * HostSessionSettingPolicy.ets — pure logic of 会话设置跟随主机 (plan 2026-12-09 §9).
 *
 * Every session setting a host can change on its own is an item: protocol, key, group, scope (synced with the
 * host or kept on this device), value type and the global default it inherits. A host stores only the items it
 * changed (a sparse override layer); the effective value is override ?? global default ?? built-in fallback, so a
 * new global value reaches exactly the hosts that never changed that item (Q1).
 *
 * No `@kit` import: Node host tests load this file directly (scripts/tests/test_host_session_settings_policy.cjs).
 */

export type HostSessionProtocol = 'rdp' | 'rustdesk' | 'vnc' | 'moonlight';
export type HostSessionGroup = 'display' | 'quality' | 'input' | 'audio_clipboard' | 'network' | 'security';
export type HostSessionScope = 'synced' | 'device';
/** `number`: a finite decimal (e.g. a 1.2x speed) kept within min/max. */
export type HostSessionValueType = 'bool' | 'int' | 'number' | 'string';
export type HostSessionValue = boolean | number | string;
/** Same scopes as RemoteDisplayProfileStore (phone / tablet / pc). */
export type HostSessionDeviceScope = 'phone' | 'tablet' | 'pc' | 'unknown';
export type HostSessionSource = 'override' | 'global' | 'fallback';

export const HOST_SESSION_PROTOCOLS: HostSessionProtocol[] = ['rdp', 'rustdesk', 'vnc', 'moonlight'];
export const HOST_SESSION_GROUPS: HostSessionGroup[] =
  ['display', 'quality', 'input', 'audio_clipboard', 'network', 'security'];
export const HOST_SESSION_DEVICE_SCOPES: HostSessionDeviceScope[] = ['phone', 'tablet', 'pc', 'unknown'];

/** usersettings key prefix of synced overrides; also listed in CloudSyncSettingsPolicy. */
export const HOST_SESSION_SYNCED_PREFIX: string = 'host.session.v1.';
/** Preferences file of the device-scoped overrides. */
export const HOST_SESSION_DEVICE_STORE_NAME: string = 'HostSessionOverrides';
export const HOST_SESSION_DEVICE_KEY_VERSION: string = 'v1';
const HOST_SESSION_MIGRATION_KEY_PREFIX: string = 'migration|v1|';
const MAX_STRING_VALUE: number = 1024;
const MAX_ID_LENGTH: number = 256;
const ITEM_KEY_PATTERN: RegExp = new RegExp('^[A-Za-z][A-Za-z0-9_]{0,63}$');

export interface HostSessionSettingItem {
  protocol: HostSessionProtocol;
  /** Item key inside the protocol: letters, digits and '_' (no '.' or '|', both are key separators). */
  key: string;
  group: HostSessionGroup;
  scope: HostSessionScope;
  valueType: HostSessionValueType;
  /** Existing global key in RemoteDesktopAppPrefs / AppStorage; '' = no global default (Q7 TLS). */
  globalKey: string;
  fallback: HostSessionValue;
  /** 「应用到所有主机」; must be false when globalKey is ''. */
  allowApplyAll: boolean;
  labelKey: string;
  labelFallback: string;
  min?: number;
  max?: number;
  allowedStrings?: string[];
  allowedNumbers?: number[];
  /** Longest string value (a serialized list); MAX_STRING_VALUE when unset. */
  maxLength?: number;
  /** Adapter id of an existing per-host store (§9.4); the store keeps the value, the catalog only indexes it. */
  external?: string;
  /** Q6 「本机设置」 badge: a device-scoped item that follows this device, shown with LocalDeviceBadge. */
  localBadge?: boolean;
  /**
   * Only listed in 「这台主机的单独设置」 and reset one by one there: never counted, and left alone by group and whole-host
   * resets (an existing store registered as it is, M7: keyboard type, window chrome, window restore).
   */
  summaryOnly?: boolean;
}

export interface HostSessionResolution {
  value: HostSessionValue;
  overridden: boolean;
  source: HostSessionSource;
}

/** A parsed stored value: a set value, or the tombstone a reset leaves on the synced row. */
export interface HostSessionEnvelope {
  deleted: boolean;
  /** Raw stored value; only meaningful when deleted is false. Normalize with the item before use. */
  value: HostSessionValue;
  at: number;
}

export interface HostSessionSyncedKeyParts {
  protocol: HostSessionProtocol;
  hostId: string;
  itemKey: string;
}

export interface HostSessionDeviceKeyParts {
  ownerScopeId: string;
  protocol: HostSessionProtocol;
  hostId: string;
  deviceScope: HostSessionDeviceScope;
  itemKey: string;
}

/** Reads global defaults. */
export interface HostSessionGlobalReader {
  read(globalKey: string): HostSessionValue | undefined;
}

/** Global default storage: RemoteDesktopAppPrefs + AppStorage mirror in production (HostSessionGlobalDefaults). */
export interface HostSessionGlobalDefaultsPort extends HostSessionGlobalReader {
  write(globalKey: string, value: HostSessionValue): boolean;
  /** A reader for one pass over many keys: a source kept as one record is loaded once (M6). */
  snapshot?(): HostSessionGlobalReader;
}

export function isHostSessionProtocol(value: string): boolean {
  return HOST_SESSION_PROTOCOLS.indexOf(value as HostSessionProtocol) >= 0;
}

export function isHostSessionGroup(value: string): boolean {
  return HOST_SESSION_GROUPS.indexOf(value as HostSessionGroup) >= 0;
}

export function isHostSessionDeviceScope(value: string): boolean {
  return HOST_SESSION_DEVICE_SCOPES.indexOf(value as HostSessionDeviceScope) >= 0;
}

function validId(value: string): boolean {
  return typeof value === 'string' && value.trim().length > 0 && value.length <= MAX_ID_LENGTH &&
    value.trim() === value;
}

export function isValidHostSessionItemKey(key: string): boolean {
  return typeof key === 'string' && ITEM_KEY_PATTERN.test(key);
}

/**
 * Host ids keep every character: encodeURIComponent, plus '.' so the synced key splits unambiguously. '' when the id
 * cannot be encoded (a lone UTF-16 surrogate makes encodeURIComponent throw); every key builder then gives ''.
 */
export function encodeHostSessionId(id: string): string {
  try {
    return encodeURIComponent(id).split('.').join('%2E');
  } catch (_error) {
    return '';
  }
}

export function decodeHostSessionId(encoded: string): string | null {
  try {
    return decodeURIComponent(encoded);
  } catch (_error) {
    return null;
  }
}

/** Why an item cannot be registered; '' when it is valid. */
export function hostSessionItemProblem(item: HostSessionSettingItem): string {
  if (!isHostSessionProtocol(item.protocol)) { return 'protocol'; }
  if (!isValidHostSessionItemKey(item.key)) { return 'key'; }
  if (!isHostSessionGroup(item.group)) { return 'group'; }
  if (item.scope !== 'synced' && item.scope !== 'device') { return 'scope'; }
  if (item.valueType !== 'bool' && item.valueType !== 'int' && item.valueType !== 'number' &&
    item.valueType !== 'string') { return 'valueType'; }
  if (typeof item.globalKey !== 'string' || item.globalKey !== item.globalKey.trim()) { return 'globalKey'; }
  // An external store (§9.4) keeps its own global default (e.g. rdp-defaults display profile), so it may apply to all.
  if (item.globalKey === '' && item.allowApplyAll && item.external === undefined) { return 'applyAllWithoutGlobal'; }
  if (item.min !== undefined && item.max !== undefined && item.min > item.max) { return 'range'; }
  if (normalizeHostSessionValue(item, item.fallback) === null) { return 'fallback'; }
  if (typeof item.labelKey !== 'string' || item.labelKey === '') { return 'label'; }
  if (item.external !== undefined && item.external.trim() === '') { return 'external'; }
  return '';
}

/** The value as the item accepts it, or null (wrong type, out of range, not allowed). */
export function normalizeHostSessionValue(item: HostSessionSettingItem,
  raw: Object | null | undefined): HostSessionValue | null {
  if (raw === null || raw === undefined) { return null; }
  if (item.valueType === 'bool') {
    return typeof raw === 'boolean' ? raw as boolean : null;
  }
  if (item.valueType === 'int') {
    if (typeof raw !== 'number') { return null; }
    const n: number = raw as number;
    if (!Number.isSafeInteger(n)) { return null; }
    if (item.min !== undefined && n < item.min) { return null; }
    if (item.max !== undefined && n > item.max) { return null; }
    if (item.allowedNumbers !== undefined && item.allowedNumbers.indexOf(n) < 0) { return null; }
    return n;
  }
  if (item.valueType === 'number') {
    if (typeof raw !== 'number') { return null; }
    const f: number = raw as number;
    if (!Number.isFinite(f)) { return null; }
    if (item.min !== undefined && f < item.min) { return null; }
    if (item.max !== undefined && f > item.max) { return null; }
    return f;
  }
  if (typeof raw !== 'string') { return null; }
  const s: string = raw as string;
  if (s.length > (item.maxLength ?? MAX_STRING_VALUE)) { return null; }
  if (item.allowedStrings !== undefined && item.allowedStrings.indexOf(s) < 0) { return null; }
  return s;
}

/** override (valid, not deleted) → global default (item has a globalKey, value valid) → fallback. */
export function resolveHostSessionSetting(item: HostSessionSettingItem, override: HostSessionEnvelope | null,
  globalRaw: Object | null | undefined): HostSessionResolution {
  if (override !== null && !override.deleted) {
    const value: HostSessionValue | null = normalizeHostSessionValue(item, override.value);
    if (value !== null) { return { value: value, overridden: true, source: 'override' }; }
  }
  if (item.globalKey !== '') {
    const global: HostSessionValue | null = normalizeHostSessionValue(item, globalRaw);
    if (global !== null) { return { value: global, overridden: false, source: 'global' }; }
  }
  return { value: item.fallback, overridden: false, source: 'fallback' };
}

/** Whether a stored envelope counts as an override for this item (set, not deleted, valid value). */
export function hostSessionEnvelopeOverrides(item: HostSessionSettingItem, envelope: HostSessionEnvelope | null): boolean {
  return envelope !== null && !envelope.deleted && normalizeHostSessionValue(item, envelope.value) !== null;
}

/** Applying to all hosts needs a global default to write (Q7 items have none); external stores write their own. */
export function hostSessionCanApplyToAll(item: HostSessionSettingItem): boolean {
  return item.allowApplyAll && (item.globalKey !== '' || item.external !== undefined);
}

// ---- storage keys ----

/** SSH-over-RustDesk tunnel hosts stay in this device's tables; their settings follow them (M7). */
const TUNNEL_HOST_PREFIX: string = 'rdssh:';

export function hostSessionHostDeviceOnly(hostId: string): boolean {
  return typeof hostId === 'string' &&
    hostId.startsWith(TUNNEL_HOST_PREFIX);
}

/** '' when the id cannot be encoded. */
export function hostSessionSyncedHostPrefix(protocol: HostSessionProtocol, hostId: string): string {
  const encoded: string = encodeHostSessionId(hostId);
  return encoded === '' ? '' : HOST_SESSION_SYNCED_PREFIX + protocol + '.' + encoded + '.';
}

/** `host.session.v1.<protocol>.<encoded hostId>.<itemKey>`; '' for an invalid id or key. */
export function hostSessionSyncedKey(protocol: HostSessionProtocol, hostId: string, itemKey: string): string {
  if (!isHostSessionProtocol(protocol) || !validId(hostId) || !isValidHostSessionItemKey(itemKey) ||
    hostSessionHostDeviceOnly(hostId)) { return ''; }
  const prefix: string = hostSessionSyncedHostPrefix(protocol, hostId);
  return prefix === '' ? '' : prefix + itemKey;
}

export function parseHostSessionSyncedKey(key: string): HostSessionSyncedKeyParts | null {
  if (typeof key !== 'string' || !key.startsWith(HOST_SESSION_SYNCED_PREFIX)) { return null; }
  const parts: string[] = key.substring(HOST_SESSION_SYNCED_PREFIX.length).split('.');
  if (parts.length !== 3 || !isHostSessionProtocol(parts[0]) || parts[1] === '' ||
    !isValidHostSessionItemKey(parts[2])) { return null; }
  const hostId: string | null = decodeHostSessionId(parts[1]);
  if (hostId === null || !validId(hostId) || encodeHostSessionId(hostId) !== parts[1]) { return null; }
  return { protocol: parts[0] as HostSessionProtocol, hostId: hostId, itemKey: parts[2] };
}

/** Owner and host part of a device key: every device scope and item of one host share it; '' when not encodable. */
export function hostSessionDeviceHostPrefix(ownerScopeId: string, protocol: HostSessionProtocol, hostId: string): string {
  const owner: string = encodeHostSessionId(ownerScopeId);
  const host: string = encodeHostSessionId(hostId);
  if (owner === '' || host === '') { return ''; }
  return HOST_SESSION_DEVICE_KEY_VERSION + '|' + owner + '|' + protocol + '|' + host + '|';
}

/** `v1|<owner>|<protocol>|<hostId>|<deviceScope>|<itemKey>`, owner and host id encoded; '' when invalid. */
export function hostSessionDeviceKey(ownerScopeId: string, protocol: HostSessionProtocol, hostId: string,
  deviceScope: HostSessionDeviceScope, itemKey: string): string {
  if (!validId(ownerScopeId) || !isHostSessionProtocol(protocol) || !validId(hostId) ||
    !isHostSessionDeviceScope(deviceScope) || !isValidHostSessionItemKey(itemKey)) { return ''; }
  const prefix: string = hostSessionDeviceHostPrefix(ownerScopeId, protocol, hostId);
  return prefix === '' ? '' : prefix + deviceScope + '|' + itemKey;
}

export function parseHostSessionDeviceKey(key: string): HostSessionDeviceKeyParts | null {
  if (typeof key !== 'string') { return null; }
  const parts: string[] = key.split('|');
  if (parts.length !== 6 || parts[0] !== HOST_SESSION_DEVICE_KEY_VERSION || !isHostSessionProtocol(parts[2]) ||
    !isHostSessionDeviceScope(parts[4]) || !isValidHostSessionItemKey(parts[5])) { return null; }
  const owner: string | null = decodeHostSessionId(parts[1]);
  const hostId: string | null = decodeHostSessionId(parts[3]);
  if (owner === null || hostId === null || !validId(owner) || !validId(hostId)) { return null; }
  return {
    ownerScopeId: owner, protocol: parts[2] as HostSessionProtocol, hostId: hostId,
    deviceScope: parts[4] as HostSessionDeviceScope, itemKey: parts[5]
  };
}

// ---- value envelopes ----

function validAt(at: number): boolean {
  return typeof at === 'number' && Number.isSafeInteger(at) && at >= 0;
}

/** `{"v":<value>,"at":<ms>}`. */
export function serializeHostSessionValue(value: HostSessionValue, at: number): string {
  const record: Record<string, Object> = {};
  record['v'] = value;
  record['at'] = validAt(at) ? at : 0;
  return JSON.stringify(record);
}

/** `{"deleted":true,"at":<ms>}`: a reset that also reaches other devices. */
export function serializeHostSessionTombstone(at: number): string {
  const record: Record<string, Object> = {};
  record['deleted'] = true;
  record['at'] = validAt(at) ? at : 0;
  return JSON.stringify(record);
}

export function parseHostSessionEnvelope(raw: Object | null | undefined): HostSessionEnvelope | null {
  if (typeof raw !== 'string') { return null; }
  let parsed: Object | null = null;
  try {
    parsed = JSON.parse(raw as string) as Object;
  } catch (_error) {
    return null;
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) { return null; }
  const record: Record<string, Object> = parsed as Record<string, Object>;
  const atRaw: Object | undefined = record['at'];
  const at: number = typeof atRaw === 'number' && validAt(atRaw as number) ? atRaw as number : -1;
  if (at < 0) { return null; }
  if (record['deleted'] === true) { return { deleted: true, value: '', at: at }; }
  const v: Object | undefined = record['v'];
  if (typeof v === 'boolean' || typeof v === 'number' || typeof v === 'string') {
    return { deleted: false, value: v as HostSessionValue, at: at };
  }
  return null;
}

// ---- migration (§3.3) ----

/** Device-store key that marks one migration as done for one owner; '' when not encodable. */
export function hostSessionMigrationMarkerKey(ownerScopeId: string, migrationId: string): string {
  const owner: string = encodeHostSessionId(ownerScopeId);
  const id: string = encodeHostSessionId(migrationId);
  if (owner === '' || id === '') { return ''; }
  return HOST_SESSION_MIGRATION_KEY_PREFIX + owner + '|' + id;
}

/** VNC hosts are addressed both as `<id>` and `vnc:<id>`; every other protocol has one form. */
export function hostSessionHostIdForms(protocol: HostSessionProtocol, hostId: string): string[] {
  const id: string = hostId.trim();
  if (id === '') { return []; }
  if (protocol !== 'vnc') { return [id]; }
  const bare: string = id.startsWith('vnc:') ? id.substring(4) : id;
  return bare === '' ? [] : [bare, 'vnc:' + bare];
}

/**
 * The one id a host's rows are written and read under (M5): VNC uses the bare record id (`<id>`, as VncHostService,
 * MacClarityStore and the offline import know it) whatever form the caller holds; other protocols keep theirs.
 */
export function hostSessionCanonicalHostId(protocol: HostSessionProtocol, hostId: string): string {
  if (protocol !== 'vnc' || typeof hostId !== 'string') { return hostId; }
  return hostId.startsWith('vnc:') && hostId.length > 4 ? hostId.substring(4) : hostId;
}

/** The protocols whose rows belong to a host of this protocol: its own. */
export function hostSessionProtocolsOfHost(protocol: HostSessionProtocol): HostSessionProtocol[] {
  return [protocol];
}

export function isHostSessionMigrationMarkerKey(key: string): boolean {
  return typeof key === 'string' && key.startsWith(HOST_SESSION_MIGRATION_KEY_PREFIX);
}

/**
 * The envelope a migration writes for one host item, or null when it must not write: the host already has a row
 * (a value or a tombstone — the user's later choice wins, and running the migration twice changes nothing) or the
 * legacy value is not valid for the item.
 */
export function hostSessionMigrationWrite(item: HostSessionSettingItem, existingRaw: Object | null | undefined,
  legacy: Object | null | undefined, at: number): string | null {
  if (parseHostSessionEnvelope(existingRaw) !== null) { return null; }
  const value: HostSessionValue | null = normalizeHostSessionValue(item, legacy);
  if (value === null) { return null; }
  return serializeHostSessionValue(value, at);
}
