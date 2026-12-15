/**
 * Where files received from the remote end up on this device. Received copies always land in the app's private
 * area first (kept 7 days); the mode decides how they reach the user's own files.
 */
export type TransferReceiveSaveMode = 'folder' | 'askAfter' | 'askBefore';

/** Sub-folder of 下载/<应用名> that receives files in 'folder' mode unless the user picked another folder. */
export const TRANSFER_RECEIVE_SUBFOLDER: string = '来自电脑';

export function parseTransferReceiveSaveMode(value: string): TransferReceiveSaveMode {
  return value === 'askAfter' || value === 'askBefore' ? value : 'folder';
}

/**
 * A name that is not taken yet: 「a.txt」, then 「a (1).txt」, 「a (2).txt」…; a name without an extension or one
 * that starts with a dot keeps the counter at the end. '' when 999 names are taken.
 */
export function transferUniqueName(name: string, taken: (candidate: string) => boolean): string {
  if (!taken(name)) { return name; }
  const dot: number = name.lastIndexOf('.');
  const stem: string = dot > 0 ? name.substring(0, dot) : name;
  const ext: string = dot > 0 ? name.substring(dot) : '';
  for (let n: number = 1; n < 1000; n++) {
    const candidate: string = stem + ' (' + n.toString() + ')' + ext;
    if (!taken(candidate)) { return candidate; }
  }
  return '';
}

/** A received item is a top-level file or folder root (not an entry nested in a received folder). */
export function transferReceivedIsRoot(name: string, relativePath: string | undefined): boolean {
  const relative: string = relativePath !== undefined && relativePath.length > 0 ? relativePath : name;
  return relative.indexOf('/') < 0;
}
