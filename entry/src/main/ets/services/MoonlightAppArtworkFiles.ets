import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo } from '@kit.CoreFileKit';
import { MoonlightArtworkFilePort } from './MoonlightAppArtworkPolicy';

function ensureDirectory(path: string): boolean {
  try {
    if (fileIo.accessSync(path)) { return fileIo.lstatSync(path).isDirectory(); }
    fileIo.mkdirSync(path, true);
    return fileIo.lstatSync(path).isDirectory();
  } catch (_error) {
    return false;
  }
}

/**
 * Device file port for Moonlight artwork. The sandbox has no hard links, so the atomic step is write + fsync of a
 * `.tmp` sibling followed by rename over the final name; readers only ever see a complete image or none.
 */
export class MoonlightAppArtworkFiles implements MoonlightArtworkFilePort {
  writeAtomically(directory: string, name: string, bytes: Uint8Array): boolean {
    if (!ensureDirectory(directory)) { return false; }
    const temporary: string = directory + '/' + name + '.tmp';
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(temporary,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.NOFOLLOW);
      let written: number = 0;
      while (written < bytes.byteLength) {
        const count: number = fileIo.writeSync(file.fd, bytes.slice(written).buffer as ArrayBuffer);
        if (count <= 0 || count > bytes.byteLength - written) { throw new Error('artwork_write_failed'); }
        written += count;
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = null;
      fileIo.renameSync(temporary, directory + '/' + name);
      return true;
    } catch (_error) {
      if (file !== null) {
        try { fileIo.closeSync(file); } catch (_ignored) {}
      }
      try { fileIo.unlinkSync(temporary); } catch (_ignored) {}
      return false;
    }
  }

  list(directory: string): string[] {
    try {
      if (!fileIo.accessSync(directory)) { return []; }
      return fileIo.listFileSync(directory).filter((name: string): boolean => {
        try { return fileIo.lstatSync(directory + '/' + name).isFile(); } catch (_error) { return false; }
      });
    } catch (_error) {
      return [];
    }
  }

  remove(path: string): void {
    try { fileIo.unlinkSync(path); } catch (_error) {}
  }

  sha256Hex(bytes: Uint8Array): string {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: bytes });
    const digest: Uint8Array = md.digestSync().data;
    let result: string = '';
    for (let index = 0; index < digest.length; index++) {
      result += digest[index].toString(16).padStart(2, '0');
    }
    return result;
  }
}
