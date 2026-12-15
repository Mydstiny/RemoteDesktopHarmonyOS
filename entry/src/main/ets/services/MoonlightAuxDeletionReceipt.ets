import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { AccountSessionLease } from './AccountScopePolicy';

export interface MoonlightAuxArtwork {
  path: string;
  stamp: string;
}

export interface MoonlightAuxDeletionReceipt {
  version: number;
  operationId: string;
  ownerScopeId: string;
  storeIdentity: string;
  deletedAt: number;
  hostIds: string[];
  artwork: MoonlightAuxArtwork[];
}

export interface MoonlightAuxDeletionEntry {
  receipt: MoonlightAuxDeletionReceipt;
  value: string;
}

export const MOONLIGHT_AUX_DELETION_PREFIX: string = 'moonlight_aux_deletion_v1:';

export function parseMoonlightAuxDeletionReceipt(value: string, operationId: string,
  lease: AccountSessionLease): MoonlightAuxDeletionReceipt | null {
  try {
    const receipt: MoonlightAuxDeletionReceipt = JSON.parse(value) as MoonlightAuxDeletionReceipt;
    if (receipt === null || receipt.version !== 1 || receipt.operationId !== operationId ||
      !/^[0-9a-f-]{36}$/.test(operationId) || receipt.ownerScopeId !== lease.ownerScopeId ||
      receipt.storeIdentity !== lease.storeIdentity || !Number.isSafeInteger(receipt.deletedAt) ||
      receipt.deletedAt <= 0 || !Array.isArray(receipt.hostIds) || !Array.isArray(receipt.artwork)) {
      return null;
    }
    if (receipt.hostIds.some((id: string): boolean =>
      typeof id !== 'string' || id === '' || id.trim() !== id || id.length > 128) ||
      receipt.artwork.some((item: MoonlightAuxArtwork): boolean =>
        item === null || typeof item.path !== 'string' || item.path.length > 1024 ||
        typeof item.stamp !== 'string' || !/^[0-9]+:[0-9]+:[0-9]+:[0-9]+$/.test(item.stamp))) {
      return null;
    }
    return receipt;
  } catch (_error) { return null; }
}

/** null means absent or outside the private regular-file cache boundary. */
export function moonlightAuxArtworkStamp(context: common.Context, path: string): string | null {
  const roots: string[] = [context.cacheDir, context.filesDir];
  const root: string | undefined = roots.find((directory: string): boolean =>
    directory !== '' && path.startsWith(directory + '/'));
  if (root === undefined || path.length > 1024) { return null; }
  const segments: string[] = path.slice(root.length + 1).split('/');
  let current: string = root;
  try {
    for (let i = 0; i < segments.length; i++) {
      const segment: string = segments[i];
      if (segment === '' || segment === '.' || segment === '..') { return null; }
      current += '/' + segment;
      const stat: fileIo.Stat = fileIo.lstatSync(current);
      if (stat.isSymbolicLink()) { return null; }
      if (i + 1 < segments.length) {
        if (!stat.isDirectory()) { return null; }
        continue;
      }
      if (!stat.isFile() || stat.mtimeNs === undefined || stat.ctimeNs === undefined) { return null; }
      return stat.ino.toString() + ':' + stat.size.toString() + ':' + stat.mtimeNs.toString() + ':' +
        stat.ctimeNs.toString();
    }
  } catch (error) {
    if ((error as BusinessError).code !== 13900002) { throw new Error('Moonlight artwork metadata unavailable'); }
  }
  return null;
}
