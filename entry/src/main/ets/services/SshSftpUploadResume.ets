import { taskpool } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { ExtensionLoader } from './ExtensionLoader';
import { SftpFileEntry } from '../types/rdpnapi';
import { SshSftpFileIdentity, sshSftpIdentityMatches, sshSftpOffsetIsValid } from './SshSftpIntegrityPolicy';

export interface SshSftpUploadResumeRequest {
  sessionId: number;
  sessionGeneration: number;
  partialPath: string;
  localPath: string;
  localFd: number;
  sourceIdentity: SshSftpFileIdentity;
  checkpointOffset: number;
  checkpointSize: number;
  checkpointMtime: number;
  canAdoptPartial: boolean;
  isCurrent: () => boolean;
}

export interface SshSftpUploadResumeResult {
  status: 'ready' | 'mismatch' | 'stale' | 'io-error';
  offset: number;
  partialIdentity: SshSftpFileIdentity | null;
  transportGeneration: number;
  transportLost: boolean;
}

const PREFIX_READ_BYTES: number = 256 * 1024;

function regularIdentity(entry: SftpFileEntry): SshSftpFileIdentity | null {
  if (entry.isDirectory || entry.isSymbolicLink || entry.isSpecialFile ||
    !Number.isSafeInteger(entry.size) || entry.size < 0 ||
    !Number.isSafeInteger(entry.mtime) || entry.mtime < 0) { return null; }
  return { size: entry.size, mtime: entry.mtime };
}

async function sourceIsCurrent(request: SshSftpUploadResumeRequest): Promise<boolean> {
  const path = await fileIo.stat(request.localPath);
  if (!request.isCurrent()) { return false; }
  const opened = fileIo.statSync(request.localFd);
  return sshSftpIdentityMatches(request.sourceIdentity, { size: Number(path.size), mtime: Number(path.mtime) }) &&
    sshSftpIdentityMatches(request.sourceIdentity, { size: Number(opened.size), mtime: Number(opened.mtime) });
}

// Preserve the existing seek + sequential read behavior for authorized provider files.
@Concurrent
function readResumeChunk(fd: number, size: number): ArrayBuffer {
  const buffer = new ArrayBuffer(size);
  const count: number = fileIo.readSync(fd, buffer);
  if (!Number.isInteger(count) || count < 0 || count > size) {
    throw new Error('invalid SFTP resume read length');
  }
  return count === size ? buffer : buffer.slice(0, count);
}

export async function readSftpUploadChunk(fd: number, size: number, resumed: boolean): Promise<ArrayBuffer> {
  if (resumed) { return await taskpool.execute(readResumeChunk, fd, size) as ArrayBuffer; }
  const buffer = new ArrayBuffer(size);
  const count: number = await fileIo.read(fd, buffer);
  return count === size ? buffer : buffer.slice(0, Math.max(0, count));
}

@Concurrent
function localSliceMatches(fd: number, remoteData: ArrayBuffer): boolean {
  const remote = new Uint8Array(remoteData);
  let position: number = 0;
  while (position < remote.length) {
    const localBuffer = new ArrayBuffer(remote.length - position);
    const count: number = fileIo.readSync(fd, localBuffer);
    if (!Number.isInteger(count) || count <= 0 || count > localBuffer.byteLength) { return false; }
    const local = new Uint8Array(localBuffer);
    for (let index = 0; index < count; index++) {
      if (local[index] !== remote[position + index]) { return false; }
    }
    position += count;
  }
  return true;
}

/** Reconcile bytes accepted by the server after the last journal checkpoint. */
export async function recoverSshSftpUploadPrefix(loader: ExtensionLoader,
  request: SshSftpUploadResumeRequest): Promise<SshSftpUploadResumeResult> {
  const result: SshSftpUploadResumeResult = {
    status: 'mismatch', offset: request.checkpointOffset, partialIdentity: null,
    transportGeneration: 0, transportLost: false
  };
  if (!request.isCurrent()) { result.status = 'stale'; return result; }
  if (!Number.isSafeInteger(request.checkpointOffset) ||
    !sshSftpOffsetIsValid(request.checkpointOffset, request.sourceIdentity.size)) { return result; }
  try {
    if (!await sourceIsCurrent(request)) { return result; }
    const before = await loader.statRemotePathAsync(
      request.sessionId, request.partialPath, request.sessionGeneration);
    if (!request.isCurrent()) { result.status = 'stale'; return result; }
    result.transportGeneration = before.transportGeneration ?? 0;
    if (before.errorCode < 0 || !Number.isSafeInteger(result.transportGeneration) || result.transportGeneration <= 0) {
      result.status = 'io-error';
      result.transportLost = before.transportLost === true;
      return result;
    }
    if (before.entry === null) {
      if (request.checkpointOffset === 0 && request.checkpointSize < 0 &&
        await sourceIsCurrent(request)) { result.status = 'ready'; }
      return result;
    }

    const identity: SshSftpFileIdentity | null = regularIdentity(before.entry);
    if (!request.canAdoptPartial || identity === null || identity.size < request.checkpointOffset ||
      identity.size > request.sourceIdentity.size || request.checkpointSize > request.checkpointOffset ||
      (request.checkpointMtime >= 0 && identity.mtime < request.checkpointMtime)) { return result; }
    const exactCheckpoint: boolean = request.checkpointSize === request.checkpointOffset &&
      request.checkpointMtime >= 0 && identity.size === request.checkpointOffset;
    if (exactCheckpoint && identity.mtime !== request.checkpointMtime) { return result; }

    // Older page records may have saved acknowledged bytes before their stat.
    // Only a complete byte comparison can reconcile those records.
    if (!exactCheckpoint && identity.size > 0) {
      if (fileIo.lseek(request.localFd, 0) !== 0) { return result; }
      const opened = await loader.openSftpTransferStreamAsync(
        request.sessionId, request.partialPath, false, identity.size, 0, request.sessionGeneration);
      if (opened.errorCode < 0 || opened.streamId <= 0) {
        result.status = 'io-error';
        result.transportLost = opened.transportLost === true;
        return result;
      }
      let matches: boolean = true;
      try {
        let offset: number = 0;
        while (offset < identity.size && request.isCurrent()) {
          const want: number = Math.min(PREFIX_READ_BYTES, identity.size - offset);
          const remote = await loader.readRemoteStreamAsync(
            request.sessionId, opened.streamId, want, request.sessionGeneration);
          if (!request.isCurrent()) { result.status = 'stale'; return result; }
          if (remote.errorCode < 0) {
            result.status = 'io-error';
            result.transportLost = remote.transportLost === true;
            return result;
          }
          matches = remote.data.byteLength === want &&
            (await taskpool.execute(localSliceMatches, request.localFd, remote.data) as boolean);
          if (!request.isCurrent()) { result.status = 'stale'; return result; }
          if (!matches) { break; }
          offset += want;
        }
      } finally {
        const closed = await loader.closeRemoteStreamAsync(
          request.sessionId, opened.streamId, false, request.sessionGeneration);
        if (closed.errorCode < 0) {
          matches = false;
          result.status = 'io-error';
          result.transportLost = closed.transportLost === true;
        }
      }
      if (!matches) { return result; }
    }

    if (!request.isCurrent()) { result.status = 'stale'; return result; }
    if (!await sourceIsCurrent(request)) { return result; }
    const after = await loader.statRemotePathAsync(request.sessionId, request.partialPath, request.sessionGeneration);
    if (!request.isCurrent() || after.transportGeneration !== result.transportGeneration) {
      result.status = 'stale';
      result.transportLost = after.transportLost === true;
      return result;
    }
    if (after.errorCode < 0 || after.entry === null) {
      result.status = 'io-error';
      result.transportLost = after.transportLost === true;
      return result;
    }
    const confirmed: SshSftpFileIdentity | null = regularIdentity(after.entry);
    if (confirmed === null || !sshSftpIdentityMatches(identity, confirmed) ||
      !await sourceIsCurrent(request)) { return result; }
    result.status = 'ready';
    result.offset = identity.size;
    result.partialIdentity = identity;
    return result;
  } catch (_err) {
    result.status = request.isCurrent() ? 'io-error' : 'stale';
    return result;
  }
}
