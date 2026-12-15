/**
 * The behaviour of the two tunnel tables, independent of the SQL engine so host tests can drive it with an
 * in-memory port. CloudStore supplies the real port (every statement filtered by owner id), the crypto port
 * (`encryptScoped`) and the facts about the master password.
 *
 * Rules kept here (plan 4.5 and the shared encryption rules C1-C7):
 *  - a draft row (D18) is written before the first authentication and is invisible to every list; it becomes a
 *    real host on success, and is deleted on failure, cancellation or at start-up;
 *  - saved SSH passwords exist only with a configured master password; without one nothing is saved and a leftover
 *    row is removed on its next read;
 *  - with the master password locked, in conflict or in a lifecycle transition, reads are empty and writes are
 *    refused and NO row is deleted (the state may resolve either way); a locked store is answered with "unlock
 *    first", never with "password lost";
 *  - a row that can never be valid again (decryption fails while unlocked) is removed;
 *  - changing the login (user, target, linked device) drops the saved secrets and the pinned host key.
 * The master-password state machine is rustDeskTunnelSecretAccess.
 */
import { RemoteHost } from '../../model/RemoteHost';
import {
  RustDeskTunnelCryptoFacts,
  RustDeskTunnelSecretAccess,
  rustDeskTunnelSecretAccess,
  rustDeskTunnelSecretWriteRefusal
} from './RustDeskTunnelSecretAccess';
import {
  RUSTDESK_TUNNEL_SCHEMA_VERSION,
  RustDeskTunnelHostRecord,
  RustDeskTunnelLastSecure,
  applyRustDeskTunnelProjectionEdit,
  rustDeskTunnelEditDropsSecret,
  rustDeskTunnelRecordIsUsable
} from './RustDeskTunnelHostPolicy';
import { t } from '../i18n/I18nService';

export interface RustDeskTunnelSecretRow {
  hostId: string;
  ownerId: string;
  /** encryptScoped ciphertext of the SSH password; '' when none. */
  password: string;
  /** encryptScoped ciphertext of the SSH key passphrase; '' when none. */
  passphrase: string;
  updatedAt: number;
}

/** What the engine must provide. Every method that takes an owner id must filter by it. */
export interface RustDeskTunnelStorePort {
  hostRows(ownerId: string): RustDeskTunnelHostRecord[];
  hostRow(ownerId: string, id: string): RustDeskTunnelHostRecord | null;
  insertHost(record: RustDeskTunnelHostRecord): boolean;
  updateHost(ownerId: string, record: RustDeskTunnelHostRecord): number;
  deleteHost(ownerId: string, id: string): number;
  deleteDraftHosts(ownerId: string): string[];
  secretRow(ownerId: string, hostId: string): RustDeskTunnelSecretRow | null;
  upsertSecret(row: RustDeskTunnelSecretRow): boolean;
  deleteSecret(ownerId: string, hostId: string): number;
  begin(): void;
  commit(): void;
  rollback(): void;
}

export type RustDeskTunnelSecretField = 'password' | 'passphrase';

export interface RustDeskTunnelCryptoPort {
  encrypt: (ownerId: string, hostId: string, field: RustDeskTunnelSecretField, plaintext: string) => string;
  decrypt: (ownerId: string, hostId: string, field: RustDeskTunnelSecretField, ciphertext: string) => string;
  isEncrypted: (text: string) => boolean;
}

export interface RustDeskTunnelStoreContext {
  ownerId: () => string;
  /** '' when local writes are allowed; otherwise the reason (storage down, restore in progress, ...). */
  writeRefusal: () => string;
  facts: () => RustDeskTunnelCryptoFacts;
}

export type RustDeskTunnelStoreCode =
  'ok' | 'not_ready' | 'invalid' | 'not_found' | 'unlock_required' | 'blocked' | 'write_failed';

export interface RustDeskTunnelStoreResult {
  ok: boolean;
  code: RustDeskTunnelStoreCode;
  message: string;
}

export type RustDeskTunnelSecretStatus =
  'ready' | 'none' | 'not_configured' | 'locked' | 'conflict' | 'blocked' | 'invalid';

export interface RustDeskTunnelSecretLoad {
  status: RustDeskTunnelSecretStatus;
  password: string;
  passphrase: string;
}

function done(): RustDeskTunnelStoreResult {
  return { ok: true, code: 'ok', message: '' };
}

function refused(code: RustDeskTunnelStoreCode, message: string): RustDeskTunnelStoreResult {
  return { ok: false, code: code, message: message };
}

function emptyLoad(status: RustDeskTunnelSecretStatus): RustDeskTunnelSecretLoad {
  return { status: status, password: '', passphrase: '' };
}

function cloneRecord(record: RustDeskTunnelHostRecord): RustDeskTunnelHostRecord {
  return {
    id: record.id, ownerId: record.ownerId, draft: record.draft, label: record.label, linkKind: record.linkKind,
    linkedHostId: record.linkedHostId, linkedPeerId: record.linkedPeerId, linkedSource: record.linkedSource,
    plainAck: record.plainAck, lastSecure: record.lastSecure, targetHost: record.targetHost,
    targetPort: record.targetPort, username: record.username, authKind: record.authKind, sshKeyId: record.sshKeyId,
    hostKeyAlgorithm: record.hostKeyAlgorithm, hostKeyRawBase64: record.hostKeyRawBase64,
    hostKeyFingerprint: record.hostKeyFingerprint, hostKeyTrustedAt: record.hostKeyTrustedAt,
    hostKeyTrustMode: record.hostKeyTrustMode, routeIdentity: record.routeIdentity,
    lastConnected: record.lastConnected, lastLatency: record.lastLatency, lastHealth: record.lastHealth,
    groupId: record.groupId, sortOrder: record.sortOrder, schemaVersion: record.schemaVersion,
    createdAt: record.createdAt, updatedAt: record.updatedAt
  };
}

export class RustDeskTunnelTableStore {
  private readonly port: RustDeskTunnelStorePort;
  private readonly crypto: RustDeskTunnelCryptoPort;
  private readonly context: RustDeskTunnelStoreContext;

  constructor(port: RustDeskTunnelStorePort, crypto: RustDeskTunnelCryptoPort, context: RustDeskTunnelStoreContext) {
    this.port = port;
    this.crypto = crypto;
    this.context = context;
  }

  access(): RustDeskTunnelSecretAccess {
    return rustDeskTunnelSecretAccess(this.context.facts());
  }

  private secretRefusal(access: RustDeskTunnelSecretAccess): RustDeskTunnelStoreResult {
    const code: RustDeskTunnelStoreCode = access === 'conflict' || access === 'blocked' ? 'blocked' : 'unlock_required';
    return refused(code, rustDeskTunnelSecretWriteRefusal(access));
  }

  /** The current owner's usable rows. A draft is shown only when asked for; a damaged row is skipped. */
  hosts(includeDrafts: boolean = false): RustDeskTunnelHostRecord[] {
    const owner: string = this.context.ownerId();
    const result: RustDeskTunnelHostRecord[] = [];
    const rows: RustDeskTunnelHostRecord[] = this.port.hostRows(owner);
    for (let i = 0; i < rows.length; i++) {
      if (rows[i].ownerId !== owner || !rustDeskTunnelRecordIsUsable(rows[i])) { continue; }
      if (rows[i].draft && !includeDrafts) { continue; }
      result.push(rows[i]);
    }
    return result;
  }

  host(id: string, includeDrafts: boolean = false): RustDeskTunnelHostRecord | null {
    if (id === '') { return null; }
    const owner: string = this.context.ownerId();
    const row: RustDeskTunnelHostRecord | null = this.port.hostRow(owner, id);
    if (row === null || row.ownerId !== owner || !rustDeskTunnelRecordIsUsable(row)) { return null; }
    return row.draft && !includeDrafts ? null : row;
  }

  /** Host record ids that have a saved SSH secret row. Nothing is decrypted, nothing is deleted. */
  savedSecretHostIds(): string[] {
    const owner: string = this.context.ownerId();
    const ids: string[] = [];
    const hosts: RustDeskTunnelHostRecord[] = this.hosts(true);
    for (let i = 0; i < hosts.length; i++) {
      const row: RustDeskTunnelSecretRow | null = this.port.secretRow(owner, hosts[i].id);
      if (row !== null && row.ownerId === owner && (row.password !== '' || row.passphrase !== '')) {
        ids.push(hosts[i].id);
      }
    }
    return ids;
  }

  private runInTransaction(work: () => void): boolean {
    try {
      this.port.begin();
      work();
      this.port.commit();
      return true;
    } catch (_error) {
      try { this.port.rollback(); } catch (_ignored) {}
      return false;
    }
  }

  private encryptSecrets(ownerId: string, hostId: string, password: string,
    passphrase: string): RustDeskTunnelSecretRow | null {
    try {
      return {
        hostId: hostId, ownerId: ownerId,
        password: password === '' ? '' : this.crypto.encrypt(ownerId, hostId, 'password', password),
        passphrase: passphrase === '' ? '' : this.crypto.encrypt(ownerId, hostId, 'passphrase', passphrase),
        updatedAt: 0
      };
    } catch (_error) {
      return null;
    }
  }

  /**
   * Writes a new record. A draft (D18) carries no secrets: the SSH password stays in the form until the first
   * authentication succeeded.
   */
  add(record: RustDeskTunnelHostRecord): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    if (record.ownerId !== this.context.ownerId() || !rustDeskTunnelRecordIsUsable(record)) {
      return refused('invalid', t('rustdesk.rustdesktunneltablestore.59fbf4', undefined, '主机信息无效'));
    }
    const written: boolean = this.runInTransaction((): void => {
      if (!this.port.insertHost(record)) { throw new Error('host insert'); }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试'));
  }

  /** A successful authentication: the draft becomes a host. */
  promote(id: string, nowMs: number): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const current: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (current === null) { return refused('not_found', t('rustdesk.shared.52f25c', undefined, '主机不存在')); }
    if (!current.draft) { return done(); }
    const next: RustDeskTunnelHostRecord = cloneRecord(current);
    next.draft = false;
    next.updatedAt = nowMs;
    const written: boolean = this.runInTransaction((): void => {
      if (this.port.updateHost(current.ownerId, next) !== 1) { throw new Error('promote'); }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试'));
  }

  /** Failure, cancellation or "give up": a draft and its secrets are deleted. A real host is never touched. */
  abandonDraft(id: string): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const current: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (current === null) { return done(); }
    if (!current.draft) { return refused('invalid', t('rustdesk.rustdesktunneltablestore.304827', undefined, '主机已保存，不是草稿')); }
    const written: boolean = this.runInTransaction((): void => {
      this.port.deleteSecret(current.ownerId, current.id);
      this.port.deleteHost(current.ownerId, current.id);
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.51d3cb', undefined, '操作失败，请重试'));
  }

  /** Start-up cleanup (Q19): every draft of the current owner goes, with whatever secrets it had. */
  purgeDrafts(): number {
    if (this.context.writeRefusal() !== '') { return 0; }
    const owner: string = this.context.ownerId();
    let removed: string[] = [];
    const ok: boolean = this.runInTransaction((): void => {
      removed = this.port.deleteDraftHosts(owner);
      for (let i = 0; i < removed.length; i++) { this.port.deleteSecret(owner, removed[i]); }
    });
    return ok ? removed.length : 0;
  }

  /**
   * Edits the visible fields. A change of the user name, the target or the linked host removes the saved secrets
   * (they belonged to the old login); a changed target or linked device also clears the pinned host key and the
   * security memory, because it is a different identity (RT08).
   */
  update(updated: RustDeskTunnelHostRecord): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const current: RustDeskTunnelHostRecord | null = this.host(updated.id, true);
    if (current === null) { return refused('not_found', t('rustdesk.shared.52f25c', undefined, '主机不存在')); }
    const next: RustDeskTunnelHostRecord = cloneRecord(current);
    next.label = updated.label;
    next.username = updated.username;
    next.authKind = updated.authKind;
    next.sshKeyId = updated.sshKeyId;
    next.targetHost = updated.targetHost;
    next.targetPort = updated.targetPort;
    next.linkedHostId = updated.linkedHostId;
    next.linkedPeerId = updated.linkedPeerId;
    next.linkedSource = updated.linkedSource;
    next.groupId = updated.groupId;
    next.sortOrder = updated.sortOrder;
    next.updatedAt = updated.updatedAt;
    next.schemaVersion = RUSTDESK_TUNNEL_SCHEMA_VERSION;
    const identityChanged: boolean = current.targetHost !== next.targetHost || current.targetPort !== next.targetPort ||
      current.linkedPeerId !== next.linkedPeerId || current.linkedSource !== next.linkedSource;
    if (identityChanged) {
      next.hostKeyAlgorithm = '';
      next.hostKeyRawBase64 = '';
      next.hostKeyFingerprint = '';
      next.hostKeyTrustedAt = 0;
      next.hostKeyTrustMode = 0;
      next.routeIdentity = '';
      next.lastSecure = '';
      next.plainAck = false;
    }
    if (!rustDeskTunnelRecordIsUsable(next)) { return refused('invalid', t('rustdesk.rustdesktunneltablestore.59fbf4', undefined, '主机信息无效')); }
    const dropsSecret: boolean = rustDeskTunnelEditDropsSecret(
      current, next.username, next.targetHost, next.targetPort, next.linkedHostId);
    const written: boolean = this.runInTransaction((): void => {
      if (this.port.updateHost(current.ownerId, next) !== 1) { throw new Error('host update'); }
      if (dropsSecret) { this.port.deleteSecret(current.ownerId, current.id); }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试'));
  }

  /**
   * The ordinary save paths (SshHostKeyTrustWriter, the list's edit code) hand over a whole host. Only the
   * white-listed fields are taken from it; everything else, including the address, is ignored.
   */
  applyProjection(edited: RemoteHost, id: string, nowMs: number): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const current: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (current === null) { return refused('not_found', t('rustdesk.shared.52f25c', undefined, '主机不存在')); }
    const next: RustDeskTunnelHostRecord = applyRustDeskTunnelProjectionEdit(current, edited, nowMs);
    if (!rustDeskTunnelRecordIsUsable(next)) { return refused('invalid', t('rustdesk.rustdesktunneltablestore.59fbf4', undefined, '主机信息无效')); }
    const written: boolean = this.runInTransaction((): void => {
      if (this.port.updateHost(current.ownerId, next) !== 1) { throw new Error('projection update'); }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试'));
  }

  /** The device channel's security memory (D17): `plainAck` only goes from false to true by an explicit act. */
  setSecurityObservation(id: string, lastSecure: RustDeskTunnelLastSecure, plainAck: boolean,
    nowMs: number): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const current: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (current === null) { return refused('not_found', t('rustdesk.shared.52f25c', undefined, '主机不存在')); }
    const next: RustDeskTunnelHostRecord = cloneRecord(current);
    // A device that was ever verified keeps that memory: a later "plain" must keep being noticed.
    next.lastSecure = current.lastSecure === 'verified' && lastSecure === 'plain' ? 'verified' : lastSecure;
    next.plainAck = plainAck;
    next.updatedAt = nowMs;
    const written: boolean = this.runInTransaction((): void => {
      if (this.port.updateHost(current.ownerId, next) !== 1) { throw new Error('security update'); }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试'));
  }

  saveSecret(id: string, password: string, passphrase: string, nowMs: number): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const access: RustDeskTunnelSecretAccess = this.access();
    if (access !== 'ready') { return this.secretRefusal(access); }
    const host: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (host === null || (password === '' && passphrase === '')) { return refused('invalid', t('rustdesk.rustdesktunneltablestore.77e1ac', undefined, '没有可保存的内容')); }
    const row: RustDeskTunnelSecretRow | null = this.encryptSecrets(host.ownerId, host.id, password, passphrase);
    if (row === null) { return refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试')); }
    row.updatedAt = nowMs;
    const written: boolean = this.runInTransaction((): void => {
      if (!this.port.upsertSecret(row)) { throw new Error('secret upsert'); }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.18b4e2', undefined, '保存失败，请重试'));
  }

  loadSecret(id: string): RustDeskTunnelSecretLoad {
    if (id === '') { return emptyLoad('none'); }
    const access: RustDeskTunnelSecretAccess = this.access();
    if (access === 'conflict' || access === 'blocked') { return emptyLoad(access); }
    const host: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (host === null) { return emptyLoad('none'); }
    const row: RustDeskTunnelSecretRow | null = this.port.secretRow(host.ownerId, host.id);
    if (row === null) { return emptyLoad(access === 'not_configured' ? 'not_configured' : 'none'); }
    if (access === 'not_configured') {
      this.removeRowIfAllowed(host);
      return emptyLoad('not_configured');
    }
    if (access === 'locked') { return emptyLoad('locked'); }
    try {
      let password: string = '';
      let passphrase: string = '';
      if (row.password !== '') {
        if (!this.crypto.isEncrypted(row.password)) { throw new Error('not ciphertext'); }
        password = this.crypto.decrypt(host.ownerId, host.id, 'password', row.password);
        if (password === '') { throw new Error('empty'); }
      }
      if (row.passphrase !== '') {
        if (!this.crypto.isEncrypted(row.passphrase)) { throw new Error('not ciphertext'); }
        passphrase = this.crypto.decrypt(host.ownerId, host.id, 'passphrase', row.passphrase);
        if (passphrase === '') { throw new Error('empty'); }
      }
      if (password === '' && passphrase === '') { return emptyLoad('none'); }
      return { status: 'ready', password: password, passphrase: passphrase };
    } catch (_error) {
      this.removeRowIfAllowed(host);
      return emptyLoad('invalid');
    }
  }

  private removeRowIfAllowed(host: RustDeskTunnelHostRecord): void {
    if (this.context.writeRefusal() !== '') { return; }
    try { this.port.deleteSecret(host.ownerId, host.id); } catch (_error) {}
  }

  /** "Forget the saved password" works in every master-password state. */
  forgetSecret(id: string): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const current: RustDeskTunnelHostRecord | null = this.host(id, true);
    if (current === null) { return refused('not_found', t('rustdesk.shared.52f25c', undefined, '主机不存在')); }
    const written: boolean = this.runInTransaction((): void => {
      this.port.deleteSecret(current.ownerId, current.id);
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.51d3cb', undefined, '操作失败，请重试'));
  }

  remove(ids: string[]): RustDeskTunnelStoreResult {
    const gate: string = this.context.writeRefusal();
    if (gate !== '') { return refused('not_ready', gate); }
    const owner: string = this.context.ownerId();
    const written: boolean = this.runInTransaction((): void => {
      for (let i = 0; i < ids.length; i++) {
        this.port.deleteSecret(owner, ids[i]);
        this.port.deleteHost(owner, ids[i]);
      }
    });
    return written ? done() : refused('write_failed', t('rustdesk.rustdesktunneltablestore.a5eae0', undefined, '删除失败，请重试'));
  }

  /** Observation write (last connected, latency, health). Never touches a draft or a secret. */
  observe(id: string, lastConnected: number, lastLatency: number, lastHealth: number): boolean {
    if (this.context.writeRefusal() !== '') { return false; }
    const current: RustDeskTunnelHostRecord | null = this.host(id, false);
    if (current === null) { return false; }
    const next: RustDeskTunnelHostRecord = cloneRecord(current);
    if (lastConnected > 0) { next.lastConnected = lastConnected; }
    // A value the caller does not know is passed as 0 (latency) / -1 (health): the stored one stays.
    if (lastLatency > 0) { next.lastLatency = lastLatency; }
    if (lastHealth >= 0) { next.lastHealth = lastHealth; }
    return this.port.updateHost(current.ownerId, next) === 1;
  }
}
