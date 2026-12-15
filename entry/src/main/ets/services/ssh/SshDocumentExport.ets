import { taskpool } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { BoundedDocumentIo, BoundedDocumentIoCode } from '../BoundedDocumentIo';
import { shouldScrubFailedSshSessionLogExport } from './log/SshSessionLogPolicy';

export type SshDocumentExportResult = BoundedDocumentIoCode | 'stale';

@Concurrent
function writeSshDocument(fd: number, buffer: ArrayBuffer): BoundedDocumentIoCode {
  const bytes = new Uint8Array(buffer);
  try {
    const result = BoundedDocumentIo.writeFully(fd, bytes);
    if (!result.ok) { return result.code; }
    fileIo.fsyncSync(fd);
    return 'ok';
  } finally {
    bytes.fill(0);
  }
}

/** The provider descriptor stays open until the worker has finished, including on cancellation. */
export async function saveSshDocument(uri: string, bytes: Uint8Array, forLog: boolean,
  isCurrent: () => boolean): Promise<SshDocumentExportResult> {
  let output: fileIo.File | null = null;
  let durable: boolean = false;
  try {
    if (!isCurrent()) { return 'stale'; }
    const access: number = forLog ? fileIo.OpenMode.READ_WRITE : fileIo.OpenMode.WRITE_ONLY;
    output = await fileIo.open(uri, access | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    if (!isCurrent()) { return 'stale'; }
    const buffer: ArrayBuffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength
      ? bytes.buffer as ArrayBuffer : bytes.slice().buffer as ArrayBuffer;
    const result = await taskpool.execute(writeSshDocument, output.fd, buffer) as BoundedDocumentIoCode;
    if (!isCurrent()) { return 'stale'; }
    durable = result === 'ok';
    return result;
  } finally {
    if (bytes.byteLength > 0) { bytes.fill(0); }
    if (output !== null) {
      try {
        if (shouldScrubFailedSshSessionLogExport(true, durable)) {
          // Truncate the exact open file, even if the URI now resolves differently.
          await fileIo.truncate(output.fd, 0);
          await fileIo.fsync(output.fd);
        }
      } finally {
        await fileIo.close(output);
      }
    }
  }
}
