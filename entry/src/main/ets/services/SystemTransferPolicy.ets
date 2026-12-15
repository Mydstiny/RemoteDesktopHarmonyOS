/**
 * SystemTransferPolicy — D-023 two-step system transfer (phone clone / 换机迁移), DAT-01.
 *
 * Step 1 (old device): the main process, which has the account scope and an open store, writes a portable
 * v3 snapshot in redacted mode to the outbox. EntryBackupAbility.onBackup (a separate process that may run
 * while the app was never unlocked) only re-verifies that file; it never opens the database, never derives
 * or uses a key and never adds anything. A file that fails is removed, so nothing is packaged.
 * Step 2 (new device): onRestore moves the restored file into a quarantine inbox and marks it. Nothing is
 * merged there. The main process later offers it and restores it through LocalBackupService.restoreDetailed,
 * which applies the receipt, account (owner) and E2EE checks of an ordinary portable restore.
 *
 * What may travel: redacted v3 only, so no passwords, private keys, 2FA, VNC secrets, crypto parameters or
 * verifier, device trust, plaintext consent, login/session tokens or auxiliary data (SSH productivity).
 */
import { BackupManifestV3 } from './BackupManifestV3';
import {
  LocalBackupDocument,
  LocalBackupValidation,
  validateLocalBackupDocumentDetailed
} from './LocalBackupPolicy';

/**
 * Mirrors backup_config.json allowToBackupRestore. D-023: the system path stays off until two real devices
 * have proven a phone clone end to end; until then neither side runs.
 */
export const SYSTEM_TRANSFER_ENABLED: boolean = false;

export const SYSTEM_TRANSFER_VERSION: number = 1;
/** Relative to filesDir. Only the outbox is listed in backup_config includes. */
export const SYSTEM_TRANSFER_OUTBOX_DIR: string = 'system_transfer/outbox';
export const SYSTEM_TRANSFER_INBOX_DIR: string = 'system_transfer/inbox';
export const SYSTEM_TRANSFER_SNAPSHOT_NAME: string = 'rd-system-transfer-v3.json';
export const SYSTEM_TRANSFER_META_NAME: string = 'rd-system-transfer-v3.meta.json';
export const SYSTEM_TRANSFER_MARKER_NAME: string = 'marker.json';
/** The main process refreshes the outbox at most this often when it goes to the background. */
export const SYSTEM_TRANSFER_REFRESH_INTERVAL_MS: number = 6 * 60 * 60 * 1000;
/** Same ceiling as a portable backup file. */
export const SYSTEM_TRANSFER_MAX_BYTES: number = 32 * 1024 * 1024;

export interface SystemTransferMeta {
  version: number;
  sha256: string;
  bytes: number;
  createdAt: number;
  accountScope: string;
}

export type SystemTransferRejection =
  'none' | 'meta' | 'size' | 'digest' | 'document' | 'version' | 'mode' | 'trust' | 'crypto' | 'aux' |
  'secrets' | 'scope';

export interface SystemTransferCheck {
  ok: boolean;
  reason: SystemTransferRejection;
  document: LocalBackupDocument | null;
}

export type SystemTransferStageState = 'staged' | 'rejected';

/** Written last, after the staged file is complete; the main process trusts nothing without it. */
export interface SystemTransferMarker {
  version: number;
  state: SystemTransferStageState;
  sha256: string;
  bytes: number;
  stagedAt: number;
  sourceVersionCode: number;
  reason: SystemTransferRejection;
}

export type SystemTransferStageDecision = 'none' | 'offer' | 'discard';

function isRecord(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && typeof value === 'object' && !Array.isArray(value);
}

const SHA256_HEX: RegExp = new RegExp('^[0-9a-f]{64}$');

export function systemTransferMetaText(meta: SystemTransferMeta): string {
  return JSON.stringify({
    version: meta.version, sha256: meta.sha256, bytes: meta.bytes, createdAt: meta.createdAt,
    accountScope: meta.accountScope
  });
}

export function parseSystemTransferMeta(text: string): SystemTransferMeta | null {
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (!isRecord(parsed)) { return null; }
    const source: Record<string, Object> = parsed as Record<string, Object>;
    const meta: SystemTransferMeta = {
      version: source['version'] as number,
      sha256: source['sha256'] as string,
      bytes: source['bytes'] as number,
      createdAt: source['createdAt'] as number,
      accountScope: source['accountScope'] as string
    };
    if (meta.version !== SYSTEM_TRANSFER_VERSION || typeof meta.sha256 !== 'string' ||
      !SHA256_HEX.test(meta.sha256) || !Number.isSafeInteger(meta.bytes) || meta.bytes <= 0 ||
      meta.bytes > SYSTEM_TRANSFER_MAX_BYTES || !Number.isFinite(meta.createdAt) ||
      typeof meta.accountScope !== 'string' || meta.accountScope.trim() === '') {
      return null;
    }
    return meta;
  } catch (_error) {
    return null;
  }
}

function reject(reason: SystemTransferRejection): SystemTransferCheck {
  return { ok: false, reason: reason, document: null };
}

// Defence in depth behind redactPortableBackupData: a secret column with a value fails the file.
const TRANSFER_SECRET_COLUMNS: Record<string, string[]> = {
  'remotehosts': ['password', 'passward', 'sshkeydata', 'sshkeypassphrase'],
  'rdpcredentials': ['password'],
  'sshkeys': ['privatekey'],
  'totpentries': ['secret'],
  'rustdeskrelays': ['apipassword', 'key']
};

function carriesSecretValues(document: LocalBackupDocument): boolean {
  const tables: string[] = Object.keys(TRANSFER_SECRET_COLUMNS);
  for (let t = 0; t < tables.length; t++) {
    const rows: Array<Record<string, string>> = document.tables[tables[t]] || [];
    const columns: string[] = TRANSFER_SECRET_COLUMNS[tables[t]];
    for (let r = 0; r < rows.length; r++) {
      for (let c = 0; c < columns.length; c++) {
        const value: string | undefined = rows[r][columns[c]];
        if (typeof value === 'string' && value !== '') { return true; }
      }
    }
  }
  return (document.tables['cryptoparams'] || []).length > 0;
}

/**
 * Whether a snapshot may leave (onBackup) or be staged (onRestore): its bytes match the meta, it validates as
 * a portable backup and it is redacted v3 with nothing device-bound or secret. digest is the SHA-256 of the
 * exact bytes the caller read.
 */
export function checkSystemTransferSnapshot(text: string, byteLength: number, digest: string,
  meta: SystemTransferMeta | null): SystemTransferCheck {
  if (meta === null) { return reject('meta'); }
  if (byteLength <= 0 || byteLength > SYSTEM_TRANSFER_MAX_BYTES || byteLength !== meta.bytes) {
    return reject('size');
  }
  if (digest !== meta.sha256) { return reject('digest'); }
  const validation: LocalBackupValidation = validateLocalBackupDocumentDetailed(text);
  const document: LocalBackupDocument | null = validation.document;
  if (document === null) { return reject('document'); }
  if (document.version !== 3 || document.manifest === undefined) { return reject('version'); }
  const manifest: BackupManifestV3 = document.manifest as BackupManifestV3;
  if (manifest.crypto.mode !== 'redacted') { return reject('mode'); }
  if (manifest.trust.deviceTrustIncluded || manifest.trust.plaintextConsentIncluded ||
    manifest.trust.loginTokensIncluded || manifest.trust.vncTrustCandidatesIncluded === true ||
    manifest.trust.vncLocalConfirmationMarkerIncluded === true) {
    return reject('trust');
  }
  if (manifest.crypto.verifierIncluded) { return reject('crypto'); }
  if (document.auxBackup !== undefined || document.cosPresets !== undefined) { return reject('aux'); }
  if (carriesSecretValues(document)) { return reject('secrets'); }
  if (manifest.accountScope !== meta.accountScope) { return reject('scope'); }
  return { ok: true, reason: 'none', document: document };
}

export function systemTransferMarkerText(marker: SystemTransferMarker): string {
  return JSON.stringify({
    version: marker.version, state: marker.state, sha256: marker.sha256, bytes: marker.bytes,
    stagedAt: marker.stagedAt, sourceVersionCode: marker.sourceVersionCode, reason: marker.reason
  });
}

export function parseSystemTransferMarker(text: string): SystemTransferMarker | null {
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (!isRecord(parsed)) { return null; }
    const source: Record<string, Object> = parsed as Record<string, Object>;
    const marker: SystemTransferMarker = {
      version: source['version'] as number,
      state: source['state'] as SystemTransferStageState,
      sha256: source['sha256'] as string,
      bytes: source['bytes'] as number,
      stagedAt: source['stagedAt'] as number,
      sourceVersionCode: source['sourceVersionCode'] as number,
      reason: source['reason'] as SystemTransferRejection
    };
    if (marker.version !== SYSTEM_TRANSFER_VERSION ||
      (marker.state !== 'staged' && marker.state !== 'rejected') ||
      typeof marker.sha256 !== 'string' || !Number.isSafeInteger(marker.bytes) ||
      !Number.isFinite(marker.stagedAt) || !Number.isFinite(marker.sourceVersionCode) ||
      typeof marker.reason !== 'string') {
      return null;
    }
    if (marker.state === 'staged' && (!SHA256_HEX.test(marker.sha256) || marker.bytes <= 0)) { return null; }
    return marker;
  } catch (_error) {
    return null;
  }
}

/**
 * What the main process does with the inbox at start: offer a staged file whose bytes still match its
 * marker; discard a rejected, unreadable or altered stage; nothing when there is no marker. A staged file
 * without a marker is an interrupted onRestore and is discarded as well (fileDigest '' means "missing").
 */
export function systemTransferStageDecision(markerText: string, fileBytes: number,
  fileDigest: string): SystemTransferStageDecision {
  if (markerText === '') { return fileDigest === '' ? 'none' : 'discard'; }
  const marker: SystemTransferMarker | null = parseSystemTransferMarker(markerText);
  if (marker === null || marker.state !== 'staged') { return 'discard'; }
  return fileDigest !== '' && fileBytes === marker.bytes && fileDigest === marker.sha256 ? 'offer' : 'discard';
}

export function systemTransferRefreshDue(lastCreatedAt: number, now: number): boolean {
  return !Number.isFinite(lastCreatedAt) || lastCreatedAt <= 0 || now < lastCreatedAt ||
    now - lastCreatedAt >= SYSTEM_TRANSFER_REFRESH_INTERVAL_MS;
}
