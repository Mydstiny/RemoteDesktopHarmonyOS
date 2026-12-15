import { fileIo } from '@kit.CoreFileKit';

/**
 * CoreFileKit readSync/writeSync may complete a short transfer. Backup code
 * must therefore consume/produce the complete document before reporting it
 * as valid or saved.
 */
export type BoundedDocumentIoCode =
  'ok' | 'empty' | 'too_large' | 'short_read' | 'short_write' | 'io_error';

export class BoundedDocumentReadResult {
  ok: boolean = false;
  code: BoundedDocumentIoCode = 'io_error';
  bytes: Uint8Array = new Uint8Array(0);
}

export class BoundedDocumentWriteResult {
  ok: boolean = false;
  code: BoundedDocumentIoCode = 'io_error';
  bytesWritten: number = 0;
}

export const DOCUMENT_IO_CHUNK_BYTES: number = 64 * 1024;

export function validateBoundedDocumentSize(size: number, maxBytes: number): BoundedDocumentIoCode {
  if (!Number.isFinite(size) || size <= 0) { return 'empty'; }
  if (!Number.isFinite(maxBytes) || maxBytes <= 0 || size > maxBytes) { return 'too_large'; }
  return 'ok';
}

export function documentTransferIsComplete(expectedBytes: number, transferredBytes: number): boolean {
  return expectedBytes >= 0 && transferredBytes === expectedBytes;
}

export class BoundedDocumentIo {
  /** The consumer reads a view of one reused buffer before the next read. */
  static readChunks(fd: number, size: number, maxBytes: number, chunkBytes: number,
    consume: (chunk: Uint8Array, offset: number) => void): BoundedDocumentIoCode {
    const sizeCode: BoundedDocumentIoCode = validateBoundedDocumentSize(size, maxBytes);
    if (sizeCode !== 'ok') { return sizeCode; }
    if (!Number.isSafeInteger(chunkBytes) || chunkBytes <= 0) { return 'io_error'; }
    try {
      const buffer: ArrayBuffer = new ArrayBuffer(Math.min(chunkBytes, size));
      const block: Uint8Array = new Uint8Array(buffer);
      let offset: number = 0;
      while (offset < size) {
        const request: number = Math.min(block.length, size - offset);
        const count: number = fileIo.readSync(fd, buffer, { length: request });
        if (count <= 0 || count > request) { return 'short_read'; }
        consume(block.subarray(0, count), offset);
        offset += count;
      }
      return 'ok';
    } catch (_error) {
      return 'io_error';
    }
  }

  static readFully(fd: number, size: number, maxBytes: number): BoundedDocumentReadResult {
    const result = new BoundedDocumentReadResult();
    const sizeCode: BoundedDocumentIoCode = validateBoundedDocumentSize(size, maxBytes);
    if (sizeCode !== 'ok') {
      result.code = sizeCode;
      return result;
    }
    try {
      const all: Uint8Array = new Uint8Array(size);
      result.code = BoundedDocumentIo.readChunks(fd, size, maxBytes, DOCUMENT_IO_CHUNK_BYTES,
        (block: Uint8Array, offset: number): void => { all.set(block, offset); });
      if (result.code === 'ok') {
        result.ok = true;
        result.bytes = all;
      }
    } catch (_error) {
      result.code = 'io_error';
    }
    return result;
  }

  static writeFully(fd: number, bytes: Uint8Array): BoundedDocumentWriteResult {
    const result = new BoundedDocumentWriteResult();
    if (bytes.length === 0) {
      result.code = 'empty';
      return result;
    }
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const request: number = Math.min(DOCUMENT_IO_CHUNK_BYTES, bytes.length - offset);
        const block: Uint8Array = new Uint8Array(request);
        block.set(bytes.subarray(offset, offset + request));
        const written: number = fileIo.writeSync(fd, block.buffer as ArrayBuffer);
        if (written <= 0 || written > request) {
          result.code = 'short_write';
          result.bytesWritten = offset;
          return result;
        }
        offset += written;
      }
      result.ok = documentTransferIsComplete(bytes.length, offset);
      result.code = result.ok ? 'ok' : 'short_write';
      result.bytesWritten = offset;
      return result;
    } catch (_err) {
      result.code = 'io_error';
      return result;
    }
  }
}
