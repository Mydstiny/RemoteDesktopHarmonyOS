/**
 * SSH-over-RustDesk host records: the two device-local tables, the record shape, validation, the draft rule and the
 * projection that lets the SSH workbench treat a record as an ordinary `ssh` host.
 *
 * Pure policy. `rustdesktunnelhosts` and `rustdesktunnelsecrets` are never registered for cloud sync, backup, device
 * import, export, sharing, continuation or the AI tools (plan 4.5, D3): an older version cannot see them, so it
 * cannot turn them into a direct connection. A record's list id is `rdssh:<recordId>` everywhere a list or a route
 * sees it. CloudStore owns the SQL; the behaviour is RustDeskTunnelTableStore.
 */
import { RemoteHost } from '../../model/RemoteHost';
import { SshProxyProfileV1 } from '../SshProxyProfilePolicy';
import {
  RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST,
  RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT,
  RUSTDESK_TUNNEL_DIRECT_SOURCE,
  RUSTDESK_TUNNEL_HOST_ID_PREFIX,
  RUSTDESK_TUNNEL_PLACEHOLDER_HOST,
  RUSTDESK_TUNNEL_PROJECTED_PROTOCOL,
  RustDeskTunnelRouteInput,
  buildRustDeskTunnelRoute,
  isRustDeskTunnelHostId,
  rustDeskTunnelTargetHostValid,
  validateRustDeskTunnelRoute
} from './RustDeskTunnelRoutePolicy';
import { t } from '../i18n/I18nService';

export const RUSTDESK_TUNNEL_HOSTS_TABLE: string = 'rustdesktunnelhosts';
export const RUSTDESK_TUNNEL_SECRETS_TABLE: string = 'rustdesktunnelsecrets';
/** Tables that must never appear in any sync, backup, export or import list (the isolation guard asserts it). */
export const RUSTDESK_TUNNEL_LOCAL_TABLES: string[] = [RUSTDESK_TUNNEL_HOSTS_TABLE, RUSTDESK_TUNNEL_SECRETS_TABLE];
export const RUSTDESK_TUNNEL_SOURCE_TYPE: string = 'rustdesk_tunnel';
export const RUSTDESK_TUNNEL_SCHEMA_VERSION: number = 1;
export const RUSTDESK_TUNNEL_LINK_KIND_RUSTDESK: string = 'rustdesk';
export const RUSTDESK_TUNNEL_MAX_LABEL_CHARS: number = 64;
export const RUSTDESK_TUNNEL_MAX_USERNAME_CHARS: number = 256;

export interface RustDeskTunnelColumn {
  name: string;
  sqlType: string;
  primaryKey: boolean;
}

function column(name: string, sqlType: string, primaryKey: boolean = false): RustDeskTunnelColumn {
  return { name: name, sqlType: sqlType, primaryKey: primaryKey };
}

export const RUSTDESK_TUNNEL_HOST_COLUMNS: RustDeskTunnelColumn[] = [
  column('id', 'TEXT', true), column('ownerid', 'TEXT'), column('draft', 'INTEGER'), column('label', 'TEXT'),
  column('linkkind', 'TEXT'), column('linkedhostid', 'TEXT'), column('linkedpeerid', 'TEXT'),
  column('linkedsource', 'TEXT'), column('plainack', 'INTEGER'), column('lastsecure', 'TEXT'),
  column('targethost', 'TEXT'), column('targetport', 'INTEGER'), column('username', 'TEXT'),
  column('authkind', 'TEXT'), column('sshkeyid', 'TEXT'), column('hostkeyalgorithm', 'TEXT'),
  column('hostkeyrawbase64', 'TEXT'), column('hostkeyfingerprint', 'TEXT'), column('hostkeytrustedat', 'INTEGER'),
  column('hostkeytrustmode', 'INTEGER'), column('routeidentity', 'TEXT'), column('lastconnected', 'INTEGER'),
  column('lastlatency', 'INTEGER'), column('lasthealth', 'INTEGER'), column('groupid', 'TEXT'),
  column('sortorder', 'INTEGER'), column('schemaversion', 'INTEGER'), column('createdat', 'INTEGER'),
  column('updatedat', 'INTEGER')
];

export const RUSTDESK_TUNNEL_SECRET_COLUMNS: RustDeskTunnelColumn[] = [
  column('hostid', 'TEXT', true), column('ownerid', 'TEXT'), column('password', 'TEXT'),
  column('passphrase', 'TEXT'), column('updatedat', 'INTEGER')
];

function createSql(table: string, columns: RustDeskTunnelColumn[]): string {
  const parts: string[] = [];
  for (let i = 0; i < columns.length; i++) {
    parts.push(columns[i].name + ' ' + columns[i].sqlType + (columns[i].primaryKey ? ' PRIMARY KEY' : ''));
  }
  return 'CREATE TABLE IF NOT EXISTS ' + table + ' (' + parts.join(', ') + ')';
}

export function rustDeskTunnelHostsCreateSql(): string {
  return createSql(RUSTDESK_TUNNEL_HOSTS_TABLE, RUSTDESK_TUNNEL_HOST_COLUMNS);
}

export function rustDeskTunnelSecretsCreateSql(): string {
  return createSql(RUSTDESK_TUNNEL_SECRETS_TABLE, RUSTDESK_TUNNEL_SECRET_COLUMNS);
}

/** True when every expected column exists with the right primary-key flag. */
export function rustDeskTunnelSchemaIsCompatible(actual: RustDeskTunnelColumn[],
  expected: RustDeskTunnelColumn[]): boolean {
  for (let i = 0; i < expected.length; i++) {
    let found: boolean = false;
    for (let j = 0; j < actual.length; j++) {
      if (actual[j].name === expected[i].name) {
        if (actual[j].primaryKey !== expected[i].primaryKey) { return false; }
        found = true;
        break;
      }
    }
    if (!found) { return false; }
  }
  return true;
}

// ---------------------------------------------------------------------------
// Records and ids
// ---------------------------------------------------------------------------

export type RustDeskTunnelLastSecure = '' | 'verified' | 'plain';
export type RustDeskTunnelAuthKind = 'password' | 'publickey';

export interface RustDeskTunnelHostRecord {
  /** The record id, without the list prefix. */
  id: string;
  ownerId: string;
  /** D18: a record written before the first successful authentication; not shown, not exported. */
  draft: boolean;
  label: string;
  linkKind: string;
  /** The RustDesk host (remotehosts id) this tunnel goes through. */
  linkedHostId: string;
  /** The device's RustDesk id (or, for a direct host, its LAN identity), kept to detect a changed device. */
  linkedPeerId: string;
  /** The relay id, or 'direct'. */
  linkedSource: string;
  /** D17: the user accepted sending credentials over an unencrypted channel to this device. */
  plainAck: boolean;
  lastSecure: RustDeskTunnelLastSecure;
  targetHost: string;
  targetPort: number;
  username: string;
  authKind: RustDeskTunnelAuthKind;
  sshKeyId: string;
  hostKeyAlgorithm: string;
  hostKeyRawBase64: string;
  hostKeyFingerprint: string;
  hostKeyTrustedAt: number;
  hostKeyTrustMode: number;
  routeIdentity: string;
  lastConnected: number;
  lastLatency: number;
  lastHealth: number;
  groupId: string;
  sortOrder: number;
  schemaVersion: number;
  createdAt: number;
  updatedAt: number;
}

export function rustDeskTunnelListId(recordId: string): string {
  return RUSTDESK_TUNNEL_HOST_ID_PREFIX + recordId;
}

export function rustDeskTunnelRecordId(listId: string): string {
  return isRustDeskTunnelHostId(listId) ? listId.substring(RUSTDESK_TUNNEL_HOST_ID_PREFIX.length) : '';
}

export function isRustDeskTunnelRecordId(value: string): boolean {
  if (value.length < 4 || value.length > 64) { return false; }
  for (let i = 0; i < value.length; i++) {
    const c: number = value.charCodeAt(i);
    const ok: boolean = (c >= 48 && c <= 57) || (c >= 97 && c <= 122) || c === 95 || c === 45;
    if (!ok) { return false; }
  }
  return true;
}

export function newRustDeskTunnelRecordId(random12: Uint8Array): string {
  if (random12.length !== 12) { return ''; }
  let text: string = '';
  for (let i = 0; i < random12.length; i++) {
    const value: number = random12[i] & 0xff;
    text += (value < 16 ? '0' : '') + value.toString(16);
  }
  return 'rdt' + text;
}

function hasControlCharacter(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const c: number = text.charCodeAt(i);
    if (c < 0x20 || c === 0x7f) { return true; }
  }
  return false;
}

export interface RustDeskTunnelHostInput {
  label: string;
  targetHost: string;
  targetPort: number;
  username: string;
}

export interface RustDeskTunnelValidation {
  ok: boolean;
  /** 'label' | 'target' | 'port' | 'username' | '' */
  field: string;
  message: string;
  label: string;
  targetHost: string;
  targetPort: number;
  username: string;
}

function invalid(field: string, message: string): RustDeskTunnelValidation {
  return { ok: false, field: field, message: message, label: '', targetHost: '', targetPort: 0, username: '' };
}

export function validateRustDeskTunnelHostInput(input: RustDeskTunnelHostInput): RustDeskTunnelValidation {
  const username: string = input.username.trim();
  if (username === '') { return invalid('username', t('rustdesk.rustdesktunnelhostpolicy.027bd7', undefined, '请输入 SSH 用户名')); }
  if (username.length > RUSTDESK_TUNNEL_MAX_USERNAME_CHARS || hasControlCharacter(username)) {
    return invalid('username', t('rustdesk.rustdesktunnelhostpolicy.7b920e', undefined, 'SSH 用户名无效'));
  }
  const targetHost: string = input.targetHost.trim() === '' ? RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST : input.targetHost.trim();
  if (!rustDeskTunnelTargetHostValid(targetHost)) { return invalid('target', t('rustdesk.rustdesktunnelhostpolicy.b40f2b', undefined, '目标主机无效')); }
  const port: number = input.targetPort;
  if (!Number.isInteger(port) || port < 1 || port > 65535) { return invalid('port', t('rustdesk.rustdesktunnelformpolicy.492f8d', undefined, '端口需要是 1 到 65535 的数字')); }
  const label: string = input.label.trim();
  if (hasControlCharacter(label) || label.length > RUSTDESK_TUNNEL_MAX_LABEL_CHARS) {
    return invalid('label', t('rustdesk.rustdesktunnelhostpolicy.7a320d', undefined, '名称无效（最多 64 个字符）'));
  }
  return { ok: true, field: '', message: '', label: label, targetHost: targetHost, targetPort: port, username: username };
}

export function rustDeskTunnelDefaultTarget(): RustDeskTunnelHostInput {
  return { label: '', targetHost: RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST,
    targetPort: RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT, username: '' };
}

/** Whether a row read from the table is complete enough to show and to connect with. */
export function rustDeskTunnelRecordIsUsable(record: RustDeskTunnelHostRecord): boolean {
  if (!isRustDeskTunnelRecordId(record.id) || record.ownerId === '') { return false; }
  if (record.linkKind !== RUSTDESK_TUNNEL_LINK_KIND_RUSTDESK) { return false; }
  if (record.linkedHostId === '' || record.linkedHostId.length > 128 || isRustDeskTunnelHostId(record.linkedHostId)) {
    return false;
  }
  if (record.linkedSource === '' || record.linkedPeerId === '') { return false; }
  if (record.lastSecure !== '' && record.lastSecure !== 'verified' && record.lastSecure !== 'plain') { return false; }
  if (record.authKind !== 'password' && record.authKind !== 'publickey') { return false; }
  const check: RustDeskTunnelValidation = validateRustDeskTunnelHostInput({
    label: record.label, targetHost: record.targetHost, targetPort: record.targetPort, username: record.username
  });
  return check.ok;
}

// ---------------------------------------------------------------------------
// The linked RustDesk device
// ---------------------------------------------------------------------------

/**
 * What the app currently knows about the RustDesk host a tunnel is linked to, resolved by the caller from the
 * RustDesk host, its relay and its Pro account. `null` (see `RustDeskTunnelLinkResolver`) means the device is gone,
 * or its details cannot be read now: the tunnel then has no profile, shows "关联设备已移除" and never falls back.
 */
export interface RustDeskTunnelLinkedDevice {
  peerId: string;
  /** Relay id, or 'direct' for a device reached through its own listener. */
  source: string;
  direct: boolean;
  serverHost: string;
  serverPort: number;
  relayHost: string;
  relayPort: number;
  /** 0 auto, 1 server public key, 2 shared access key. */
  serverKeyMode: number;
  /** Saved relay revision, independent of the key projection while the vault is locked. */
  relayConfigurationRevision?: string;
  /** The RustDesk host logs in by asking its user to accept (no password). */
  requestApproval: boolean;
  deviceName: string;
}

/** Stable linked-device route for a pending local entry. It excludes labels and credentials. */
export function rustDeskTunnelDeviceRouteKey(device: RustDeskTunnelLinkedDevice | null): string {
  if (device === null) { return ''; }
  return JSON.stringify([device.peerId, device.source, String(device.direct), device.serverHost,
    String(device.serverPort), device.relayHost, String(device.relayPort), device.relayConfigurationRevision ?? '',
    String(device.requestApproval)]);
}

export interface RustDeskTunnelLinkResolver {
  resolve(ownerId: string, linkedHostId: string): RustDeskTunnelLinkedDevice | null;
}

/** A changed device or relay is a new identity: the stored pin does not carry over (RT08). */
export function rustDeskTunnelLinkMatchesRecord(record: RustDeskTunnelHostRecord,
  device: RustDeskTunnelLinkedDevice): boolean {
  return record.linkedPeerId === device.peerId && record.linkedSource === device.source;
}

export function rustDeskTunnelRouteInput(record: RustDeskTunnelHostRecord,
  device: RustDeskTunnelLinkedDevice): RustDeskTunnelRouteInput {
  return {
    source: device.direct ? RUSTDESK_TUNNEL_DIRECT_SOURCE : device.source,
    peer: record.linkedPeerId,
    direct: device.direct,
    serverHost: device.serverHost,
    serverPort: device.serverPort,
    relayHost: device.relayHost,
    relayPort: device.relayPort,
    serverKeyMode: device.serverKeyMode,
    peerId: device.direct ? '' : device.peerId,
    targetHost: record.targetHost,
    targetPort: record.targetPort,
    requestApproval: device.requestApproval,
    // D17: the acknowledgement is remembered per host, but a device that was ever verified and now answers
    // unencrypted is asked every time ("设备连接的加密消失了"), whatever was acknowledged before.
    allowUnverifiedLogin: record.plainAck && record.lastSecure !== 'verified',
    allowInteractive: true
  };
}

/**
 * The generated, memory-only profile of a record, or null when the linked device changed since the record was
 * written (a different device is a different identity) or the resulting route is invalid.
 */
export function rustDeskTunnelProfileOf(record: RustDeskTunnelHostRecord,
  device: RustDeskTunnelLinkedDevice | null): SshProxyProfileV1 | null {
  if (device === null || !rustDeskTunnelRecordIsUsable(record) || !rustDeskTunnelLinkMatchesRecord(record, device)) {
    return null;
  }
  const route = buildRustDeskTunnelRoute(rustDeskTunnelRouteInput(record, device));
  if (!validateRustDeskTunnelRoute(route).valid) { return null; }
  return { schemaVersion: 1, hostId: rustDeskTunnelListId(record.id), route: route, updatedAtMs: record.updatedAt };
}

// ---------------------------------------------------------------------------
// Projection (D20)
// ---------------------------------------------------------------------------

/**
 * The SSH-workbench view of a record. `protocol` is `ssh`, so every `=== 'ssh'` branch applies unchanged; the id is
 * `rdssh:<id>`; the address is the placeholder and the port the target port; `sshProxyType` is `legacy_gateway`,
 * which every older reader and the native layer refuse. The real target is not in any field of this object. It is
 * built from the record on demand and is never written to `remotehosts`, `localextensions` or the cloud.
 */
export function projectRustDeskTunnelHost(record: RustDeskTunnelHostRecord, passwordSaved: boolean): RemoteHost {
  const projection: RemoteHost = new RemoteHost();
  projection.id = rustDeskTunnelListId(record.id);
  projection.userId = record.ownerId;
  projection.label = record.label;
  projection.protocol = RUSTDESK_TUNNEL_PROJECTED_PROTOCOL;
  projection.host = RUSTDESK_TUNNEL_PLACEHOLDER_HOST;
  projection.port = record.targetPort;
  projection.username = record.username;
  projection.password = '';
  projection.passwordConfigured = passwordSaved;
  projection.sshUseKey = record.authKind === 'publickey';
  projection.sshKeyId = record.sshKeyId;
  projection.sshProxyType = 'legacy_gateway';
  projection.sshHostKeyAlgorithm = record.hostKeyAlgorithm;
  projection.sshHostKeyRawBase64 = record.hostKeyRawBase64;
  projection.sshHostKeyFingerprintSha256 = record.hostKeyFingerprint;
  projection.sshHostKeyTrustedAt = record.hostKeyTrustedAt;
  projection.sshHostKeyTrustMode = record.hostKeyTrustMode;
  projection.sshHostKeyRouteIdentity = record.routeIdentity;
  projection.groupId = record.groupId;
  projection.sortOrder = record.sortOrder;
  projection.lastConnected = record.lastConnected;
  projection.lastLatency = record.lastLatency;
  projection.lastHealth = record.lastHealth;
  projection.createdAt = record.createdAt;
  projection.sourceType = RUSTDESK_TUNNEL_SOURCE_TYPE;
  return projection;
}

/** `rdssh:<id>` of a host, '' for anything else. */
export function rustDeskTunnelRecordIdForHost(host: RemoteHost): string {
  return host.protocol === RUSTDESK_TUNNEL_PROJECTED_PROTOCOL && host.sourceType === RUSTDESK_TUNNEL_SOURCE_TYPE &&
    isRustDeskTunnelHostId(host.id) ? rustDeskTunnelRecordId(host.id) : '';
}

/**
 * What an edit through the ordinary host-save paths may change (plan 4.5 "updateHost 白名单"): the host key
 * pin, the label, the group and the observed values. Everything else a caller touched is ignored, so
 * SshHostKeyTrustWriter and the list's edit-and-save code keep working without being changed.
 */
export function applyRustDeskTunnelProjectionEdit(current: RustDeskTunnelHostRecord,
  edited: RemoteHost, nowMs: number): RustDeskTunnelHostRecord {
  const trustChanged: boolean = edited.sshHostKeyRawBase64 !== current.hostKeyRawBase64 ||
    edited.sshHostKeyFingerprintSha256 !== current.hostKeyFingerprint ||
    edited.sshHostKeyRouteIdentity !== current.routeIdentity;
  return {
    id: current.id, ownerId: current.ownerId, draft: current.draft, label: edited.label === '' ? current.label : edited.label,
    linkKind: current.linkKind, linkedHostId: current.linkedHostId, linkedPeerId: current.linkedPeerId,
    linkedSource: current.linkedSource, plainAck: current.plainAck, lastSecure: current.lastSecure,
    targetHost: current.targetHost, targetPort: current.targetPort, username: current.username,
    authKind: current.authKind, sshKeyId: current.sshKeyId,
    hostKeyAlgorithm: edited.sshHostKeyAlgorithm, hostKeyRawBase64: edited.sshHostKeyRawBase64,
    hostKeyFingerprint: edited.sshHostKeyFingerprintSha256,
    hostKeyTrustedAt: trustChanged ? edited.sshHostKeyTrustedAt : current.hostKeyTrustedAt,
    hostKeyTrustMode: edited.sshHostKeyTrustMode, routeIdentity: edited.sshHostKeyRouteIdentity,
    lastConnected: edited.lastConnected > current.lastConnected ? edited.lastConnected : current.lastConnected,
    lastLatency: edited.lastLatency, lastHealth: edited.lastHealth,
    groupId: edited.groupId, sortOrder: edited.sortOrder, schemaVersion: RUSTDESK_TUNNEL_SCHEMA_VERSION,
    createdAt: current.createdAt, updatedAt: nowMs
  };
}

// ---------------------------------------------------------------------------
// Saved SSH credentials: master password states (C5)
// ---------------------------------------------------------------------------

/** A saved SSH password or passphrase may be kept only while the record's login stays the same. */
export function rustDeskTunnelEditDropsSecret(before: RustDeskTunnelHostRecord,
  username: string, targetHost: string, targetPort: number, linkedHostId: string): boolean {
  return before.username !== username || before.targetHost !== targetHost || before.targetPort !== targetPort ||
    before.linkedHostId !== linkedHostId;
}

/** Whether an entry point may be offered: Debug build AND the tables are usable (X3: never in Release). */
export function rustDeskTunnelEntryAvailable(debugBuild: boolean, storageReady: boolean): boolean {
  return debugBuild && storageReady;
}
