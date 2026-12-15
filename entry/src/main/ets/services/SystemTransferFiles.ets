/**
 * SystemTransferFiles — file side of the D-023 system transfer (DAT-01). Used by the main process (outbox
 * refresh, inbox consumption) and by EntryBackupAbility (outbox check, inbox staging). It reads and writes
 * only its own files under filesDir/system_transfer: never the database, never a key. Every file is written
 * to a temporary name, synced and renamed; the marker that makes a staged file visible is written last.
 */
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BoundedDocumentIo, BoundedDocumentReadResult } from './BoundedDocumentIo';
import { localBackupBytesSha256 } from './LocalBackupPolicy';
import {
  checkSystemTransferSnapshot,
  parseSystemTransferMeta,
  SYSTEM_TRANSFER_INBOX_DIR,
  SYSTEM_TRANSFER_MARKER_NAME,
  SYSTEM_TRANSFER_MAX_BYTES,
  SYSTEM_TRANSFER_META_NAME,
  SYSTEM_TRANSFER_OUTBOX_DIR,
  SYSTEM_TRANSFER_SNAPSHOT_NAME,
  SYSTEM_TRANSFER_VERSION,
  SystemTransferCheck,
  SystemTransferMarker,
  SystemTransferMeta,
  systemTransferMarkerText,
  systemTransferMetaText,
  SystemTransferRejection,
  SystemTransferStageDecision,
  systemTransferStageDecision
} from './SystemTransferPolicy';

const META_MAX_BYTES: number = 4096;
const SEARCH_MAX_DEPTH: number = 8;

export interface SystemTransferStage {
  decision: SystemTransferStageDecision;
  path: string;
}

class FileRead {
  bytes: Uint8Array = new Uint8Array(0);
  ok: boolean = false;
}

export class SystemTransferFiles {
  private readonly filesDir: string;

  constructor(filesDir: string) {
    this.filesDir = filesDir;
  }

  outboxSnapshotPath(): string { return this.filesDir + '/' + SYSTEM_TRANSFER_OUTBOX_DIR + '/' + SYSTEM_TRANSFER_SNAPSHOT_NAME; }
  outboxMetaPath(): string { return this.filesDir + '/' + SYSTEM_TRANSFER_OUTBOX_DIR + '/' + SYSTEM_TRANSFER_META_NAME; }
  inboxSnapshotPath(): string { return this.filesDir + '/' + SYSTEM_TRANSFER_INBOX_DIR + '/' + SYSTEM_TRANSFER_SNAPSHOT_NAME; }
  inboxMarkerPath(): string { return this.filesDir + '/' + SYSTEM_TRANSFER_INBOX_DIR + '/' + SYSTEM_TRANSFER_MARKER_NAME; }

  /**
   * Main process: replaces the outbox. The meta goes first so that a death between the two renames leaves a
   * snapshot without a matching meta, which onBackup rejects instead of packaging.
   */
  writeOutbox(bytes: Uint8Array, meta: SystemTransferMeta): boolean {
    if (bytes.length === 0 || bytes.length !== meta.bytes) { return false; }
    if (!this.ensureDir(this.filesDir + '/' + SYSTEM_TRANSFER_OUTBOX_DIR)) { return false; }
    if (!SystemTransferFiles.remove(this.outboxMetaPath())) { return false; }
    return this.writeAtomic(this.outboxSnapshotPath(), bytes) &&
      this.writeAtomic(this.outboxMetaPath(), new util.TextEncoder().encodeInto(systemTransferMetaText(meta)));
  }

  /** onBackup: the outbox as it would leave, judged by its bytes, digest and the policy alone. */
  verifyOutbox(): SystemTransferCheck {
    return this.verifyPair(this.outboxSnapshotPath(), this.outboxMetaPath());
  }

  /** Last outbox refresh time, 0 when none is readable. */
  outboxCreatedAt(): number {
    const meta: SystemTransferMeta | null = this.readMeta(this.outboxMetaPath());
    return meta === null ? 0 : meta.createdAt;
  }

  clearOutbox(): boolean {
    return SystemTransferFiles.remove(this.outboxMetaPath()) && SystemTransferFiles.remove(this.outboxSnapshotPath()) &&
      SystemTransferFiles.remove(this.outboxSnapshotPath() + '.tmp') && SystemTransferFiles.remove(this.outboxMetaPath() + '.tmp');
  }

  /**
   * onRestore: finds the restored pair under backupDir, checks it, and quarantines it in the inbox. A stage that
   * is already waiting stays offered until the new file is complete: the old marker is removed only right before
   * the new file takes its place, and the new marker is written last. The restored copies are removed either way.
   */
  stageRestored(backupDir: string, now: number, sourceVersionCode: number): SystemTransferMarker {
    const snapshot: string = SystemTransferFiles.find(backupDir, SYSTEM_TRANSFER_SNAPSHOT_NAME, 0);
    const metaPath: string = SystemTransferFiles.find(backupDir, SYSTEM_TRANSFER_META_NAME, 0);
    let marker: SystemTransferMarker = this.rejected('meta', now, sourceVersionCode);
    try {
      if (snapshot === '' || metaPath === '') { return this.recordRejection(marker); }
      // One read: the bytes checked are exactly the bytes staged.
      const meta: SystemTransferMeta | null = this.readMeta(metaPath);
      const read: FileRead = SystemTransferFiles.readBounded(snapshot, SYSTEM_TRANSFER_MAX_BYTES);
      if (!read.ok || meta === null) {
        marker = this.rejected(meta === null ? 'meta' : 'size', now, sourceVersionCode);
        return this.recordRejection(marker);
      }
      const check: SystemTransferCheck = checkSystemTransferSnapshot(
        new util.TextDecoder().decodeToString(read.bytes), read.bytes.length, localBackupBytesSha256(read.bytes), meta);
      if (!check.ok) {
        marker = this.rejected(check.reason, now, sourceVersionCode);
        return this.recordRejection(marker);
      }
      if (!this.ensureDir(this.filesDir + '/' + SYSTEM_TRANSFER_INBOX_DIR)) {
        marker = this.rejected('meta', now, sourceVersionCode);
        return marker;
      }
      const target: string = this.inboxSnapshotPath();
      const incoming: string = target + '.incoming';
      if (!this.writeFile(incoming, read.bytes)) {
        SystemTransferFiles.remove(incoming);
        return this.rejected('size', now, sourceVersionCode);
      }
      marker = {
        version: SYSTEM_TRANSFER_VERSION, state: 'staged', sha256: meta.sha256, bytes: meta.bytes,
        stagedAt: now, sourceVersionCode: sourceVersionCode, reason: 'none'
      };
      // From here until the new marker exists, a start finds a file without a marker and discards it.
      if (!SystemTransferFiles.remove(this.inboxMarkerPath())) {
        SystemTransferFiles.remove(incoming);
        return this.rejected('meta', now, sourceVersionCode);
      }
      fileIo.renameSync(incoming, target);
      if (!this.writeAtomic(this.inboxMarkerPath(),
        new util.TextEncoder().encodeInto(systemTransferMarkerText(marker)))) {
        return this.rejected('meta', now, sourceVersionCode);
      }
      return marker;
    } catch (_error) {
      return this.rejected('meta', now, sourceVersionCode);
    } finally {
      if (snapshot !== '') { SystemTransferFiles.remove(snapshot); }
      if (metaPath !== '') { SystemTransferFiles.remove(metaPath); }
    }
  }

  /** Main process: what the inbox holds and what to do with it. */
  readStage(): SystemTransferStage {
    const markerRead: FileRead = SystemTransferFiles.readBounded(this.inboxMarkerPath(), META_MAX_BYTES);
    const markerText: string = markerRead.ok ? new util.TextDecoder().decodeToString(markerRead.bytes) : '';
    const file: FileRead = SystemTransferFiles.readBounded(this.inboxSnapshotPath(), SYSTEM_TRANSFER_MAX_BYTES);
    const digest: string = file.ok ? localBackupBytesSha256(file.bytes) : '';
    return {
      decision: systemTransferStageDecision(markerText, file.ok ? file.bytes.length : 0, digest),
      path: this.inboxSnapshotPath()
    };
  }

  /** Marker first, so a death half-way leaves a file without a marker, which the next start discards. */
  clearStage(): boolean {
    return SystemTransferFiles.remove(this.inboxMarkerPath()) &&
      SystemTransferFiles.remove(this.inboxSnapshotPath()) &&
      SystemTransferFiles.remove(this.inboxSnapshotPath() + '.incoming') &&
      SystemTransferFiles.remove(this.inboxMarkerPath() + '.tmp');
  }

  private rejected(reason: SystemTransferRejection, now: number, sourceVersionCode: number): SystemTransferMarker {
    return {
      version: SYSTEM_TRANSFER_VERSION, state: 'rejected', sha256: '', bytes: 0, stagedAt: now,
      sourceVersionCode: sourceVersionCode, reason: reason
    };
  }

  /** A rejection is noted only when nothing is waiting; a stage that is waiting is never replaced by one. */
  private recordRejection(marker: SystemTransferMarker): SystemTransferMarker {
    if (this.readStage().decision === 'offer') { return marker; }
    if (this.ensureDir(this.filesDir + '/' + SYSTEM_TRANSFER_INBOX_DIR)) {
      SystemTransferFiles.remove(this.inboxSnapshotPath());
      this.writeAtomic(this.inboxMarkerPath(), new util.TextEncoder().encodeInto(systemTransferMarkerText(marker)));
    }
    return marker;
  }

  private verifyPair(snapshotPath: string, metaPath: string): SystemTransferCheck {
    const meta: SystemTransferMeta | null = this.readMeta(metaPath);
    const read: FileRead = SystemTransferFiles.readBounded(snapshotPath, SYSTEM_TRANSFER_MAX_BYTES);
    if (!read.ok) { return { ok: false, reason: meta === null ? 'meta' : 'size', document: null }; }
    return checkSystemTransferSnapshot(new util.TextDecoder().decodeToString(read.bytes), read.bytes.length,
      localBackupBytesSha256(read.bytes), meta);
  }

  private readMeta(path: string): SystemTransferMeta | null {
    const read: FileRead = SystemTransferFiles.readBounded(path, META_MAX_BYTES);
    return read.ok ? parseSystemTransferMeta(new util.TextDecoder().decodeToString(read.bytes)) : null;
  }

  private ensureDir(path: string): boolean {
    try {
      if (!fileIo.accessSync(path)) { fileIo.mkdirSync(path, true); }
      return true;
    } catch (_error) {
      return false;
    }
  }

  private writeAtomic(path: string, bytes: Uint8Array): boolean {
    const temporary: string = path + '.tmp';
    if (!this.writeFile(temporary, bytes)) {
      SystemTransferFiles.remove(temporary);
      return false;
    }
    try {
      fileIo.renameSync(temporary, path);
      return true;
    } catch (_error) {
      SystemTransferFiles.remove(temporary);
      return false;
    }
  }

  private writeFile(path: string, bytes: Uint8Array): boolean {
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        if (!BoundedDocumentIo.writeFully(file.fd, bytes).ok) { return false; }
        fileIo.fsyncSync(file.fd);
        return true;
      } finally {
        fileIo.closeSync(file);
      }
    } catch (_error) {
      return false;
    }
  }

  private static readBounded(path: string, maxBytes: number): FileRead {
    const result: FileRead = new FileRead();
    try {
      if (!fileIo.accessSync(path)) { return result; }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      try {
        const read: BoundedDocumentReadResult =
          BoundedDocumentIo.readFully(file.fd, fileIo.statSync(file.fd).size, maxBytes);
        result.ok = read.ok;
        result.bytes = read.bytes;
      } finally {
        fileIo.closeSync(file);
      }
    } catch (_error) {
      result.ok = false;
    }
    return result;
  }

  /** True when the path no longer exists. */
  private static remove(path: string): boolean {
    try {
      if (fileIo.accessSync(path)) { fileIo.unlinkSync(path); }
      return true;
    } catch (_error) {
      return false;
    }
  }

  private static find(dir: string, name: string, depth: number): string {
    if (depth > SEARCH_MAX_DEPTH) { return ''; }
    try {
      if (!fileIo.accessSync(dir)) { return ''; }
      const entries: string[] = fileIo.listFileSync(dir);
      entries.sort();
      for (let i = 0; i < entries.length; i++) {
        const path: string = dir + '/' + entries[i];
        if (fileIo.statSync(path).isDirectory()) {
          const found: string = SystemTransferFiles.find(path, name, depth + 1);
          if (found !== '') { return found; }
        } else if (entries[i] === name) {
          return path;
        }
      }
    } catch (_error) {
      return '';
    }
    return '';
  }
}
