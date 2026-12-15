/**
 * The behaviour of the terminal's identity records, independent of the SQL engine so host tests can drive it with an
 * in-memory port. Rules (plan 4.7, D7, P15):
 *  - three answers to "what is recorded": nothing, a key, or "could not read" (the engine failed, the store is not
 *    ready, the row is damaged). The third is never answered with the first: an unreadable record must not turn into
 *    a first use that trusts a stranger;
 *  - recording never replaces a different key: a changed identity is stopped by the native layer before a credential
 *    is sent, and only an explicit reset removes the record;
 *  - every statement is for the current account; another account's records cannot be read, replaced or removed;
 *  - writes are refused while the account's local data is being processed (restore, lifecycle change).
 */
import {
  RUSTDESK_TERMINAL_PIN_SOURCE_DEFAULT,
  isRustDeskTerminalIdentityKey,
  isRustDeskTerminalPinPart
} from './RustDeskTerminalPinPolicy';
import { t } from '../i18n/I18nService';

export interface RustDeskTerminalPinRow {
  ownerId: string;
  source: string;
  peerId: string;
  /** 64 lower-case hex digits. */
  peerPk: string;
  pinnedAt: number;
}

/** What the engine must provide. Every method filters by the owner id; any engine failure throws. */
export interface RustDeskTerminalPinPort {
  row(ownerId: string, source: string, peerId: string): RustDeskTerminalPinRow | null;
  rows(ownerId: string): RustDeskTerminalPinRow[];
  upsert(row: RustDeskTerminalPinRow): boolean;
  remove(ownerId: string, source: string, peerId: string): number;
}

export interface RustDeskTerminalPinContext {
  ownerId: () => string;
  /** '' when local writes are allowed; otherwise the reason. */
  writeRefusal: () => string;
}

export type RustDeskTerminalPinStatus = 'none' | 'pinned' | 'unavailable';

export class RustDeskTerminalPinRead {
  status: RustDeskTerminalPinStatus = 'unavailable';
  /** The recorded key when status is 'pinned', else ''. */
  key: string = '';
  pinnedAt: number = 0;
}

export type RustDeskTerminalPinWriteCode = 'ok' | 'invalid' | 'refused' | 'conflict' | 'failed';

export interface RustDeskTerminalPinWrite {
  ok: boolean;
  code: RustDeskTerminalPinWriteCode;
  message: string;
}

function done(): RustDeskTerminalPinWrite {
  return { ok: true, code: 'ok', message: '' };
}

function refused(code: RustDeskTerminalPinWriteCode, message: string): RustDeskTerminalPinWrite {
  return { ok: false, code: code, message: message };
}

function readOf(status: RustDeskTerminalPinStatus, key: string, pinnedAt: number): RustDeskTerminalPinRead {
  const result: RustDeskTerminalPinRead = new RustDeskTerminalPinRead();
  result.status = status;
  result.key = key;
  result.pinnedAt = pinnedAt;
  return result;
}

export class RustDeskTerminalPinStore {
  private readonly port: RustDeskTerminalPinPort | null;
  private readonly context: RustDeskTerminalPinContext;

  /** `port` is null when the storage is not ready: every read is then "unavailable", every write refused. */
  constructor(port: RustDeskTerminalPinPort | null, context: RustDeskTerminalPinContext) {
    this.port = port;
    this.context = context;
  }

  read(source: string, peerId: string): RustDeskTerminalPinRead {
    if (this.port === null || !isRustDeskTerminalPinPart(source) || !isRustDeskTerminalPinPart(peerId)) {
      return readOf('unavailable', '', 0);
    }
    const owner: string = this.context.ownerId();
    if (owner === '') { return readOf('unavailable', '', 0); }
    try {
      const row: RustDeskTerminalPinRow | null = this.port.row(owner, source, peerId);
      if (row === null) { return readOf('none', '', 0); }
      // A row of another account or with a damaged key is not "nothing recorded".
      if (row.ownerId !== owner || !isRustDeskTerminalIdentityKey(row.peerPk)) { return readOf('unavailable', '', 0); }
      return readOf('pinned', row.peerPk, row.pinnedAt);
    } catch (_error) {
      return readOf('unavailable', '', 0);
    }
  }

  /** The device's current account's records (for the management page and the cleanup after a host is deleted). */
  list(): RustDeskTerminalPinRow[] {
    if (this.port === null) { return []; }
    const owner: string = this.context.ownerId();
    if (owner === '') { return []; }
    try {
      return this.port.rows(owner).filter((row: RustDeskTerminalPinRow): boolean =>
        row.ownerId === owner && isRustDeskTerminalIdentityKey(row.peerPk));
    } catch (_error) {
      return [];
    }
  }

  /** First use: keep the key. The same key again is fine; a different one is never written over the record. */
  record(source: string, peerId: string, key: string, nowMs: number): RustDeskTerminalPinWrite {
    if (!isRustDeskTerminalPinPart(source) || !isRustDeskTerminalPinPart(peerId) || !isRustDeskTerminalIdentityKey(key)) {
      return refused('invalid', t('rustdesk.rustdeskterminalidentityserv.c07b00', undefined, '设备身份无效'));
    }
    const gate: string = this.writeGate();
    if (gate !== '') { return refused('refused', gate); }
    const owner: string = this.context.ownerId();
    const port: RustDeskTerminalPinPort = this.port as RustDeskTerminalPinPort;
    try {
      const existing: RustDeskTerminalPinRow | null = port.row(owner, source, peerId);
      if (existing !== null) {
        if (existing.ownerId === owner && existing.peerPk === key) { return done(); }
        return refused('conflict', t('rustdesk.rustdeskterminalpinstore.b95eb7', undefined, '已有不同的设备身份记录'));
      }
      return port.upsert({ ownerId: owner, source: source, peerId: peerId, peerPk: key, pinnedAt: nowMs })
        ? done() : refused('failed', t('rustdesk.rustdeskterminalpinstore.0d289c', undefined, '无法记录设备身份'));
    } catch (_error) {
      return refused('failed', t('rustdesk.rustdeskterminalpinstore.0d289c', undefined, '无法记录设备身份'));
    }
  }

  /** The explicit reset: the record goes, the next terminal is a first use again. */
  reset(source: string, peerId: string): RustDeskTerminalPinWrite {
    if (!isRustDeskTerminalPinPart(source) || !isRustDeskTerminalPinPart(peerId)) {
      return refused('invalid', t('rustdesk.rustdeskterminalidentityserv.c07b00', undefined, '设备身份无效'));
    }
    const gate: string = this.writeGate();
    if (gate !== '') { return refused('refused', gate); }
    try {
      (this.port as RustDeskTerminalPinPort).remove(this.context.ownerId(), source, peerId);
      return done();
    } catch (_error) {
      return refused('failed', t('rustdesk.rustdeskterminalpinstore.60b1fc', undefined, '无法重置设备身份'));
    }
  }

  private writeGate(): string {
    if (this.port === null) { return t('rustdesk.rustdeskterminalpinstore.57e6b5', undefined, '设备身份记录暂时不可用'); }
    if (this.context.ownerId() === '') { return t('rustdesk.rustdeskterminalpinstore.57e6b5', undefined, '设备身份记录暂时不可用'); }
    return this.context.writeRefusal();
  }
}

export { RUSTDESK_TERMINAL_PIN_SOURCE_DEFAULT };
