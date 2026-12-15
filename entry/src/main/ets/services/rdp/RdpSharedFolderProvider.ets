import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RdpSharedFolderStore } from './RdpSharedFolderStore';

const TAG: string = 'RdpSharedFolder';
const DOMAIN: number = 0x0001;
const FOLDER_SELECTION_SYSCAP: string = 'SystemCapability.FileManagement.UserFileService.FolderSelection';
const FOLDER_AUTHORIZATION_SYSCAP: string = 'SystemCapability.FileManagement.AppFileService.FolderAuthorization';
/** Sub-folder created inside 下载/<应用名>; fixed so every language finds the same folder. */
export const RDP_APP_SHARED_SUBFOLDER: string = '共享给电脑';
export const RDP_SHARED_LIST_LIMIT: number = 500;

export type RdpFolderGrantCode = '' | 'E-SHARE-CANCELLED' | 'E-SHARE-PICKER' | 'E-SHARE-PERMISSION' |
  'E-SHARE-NO-PATH' | 'E-SHARE-MKDIR' | 'E-SHARE-UNSUPPORTED';

export interface RdpFolderGrant {
  ok: boolean;
  uri: string;
  path: string;
  label: string;
  code: RdpFolderGrantCode;
}

export interface RdpSharedEntry {
  name: string;
  isDirectory: boolean;
  size: number;
  modifiedMs: number;
}

export interface RdpSharedListing {
  ok: boolean;
  entries: RdpSharedEntry[];
  /** Entries beyond the limit were left out. */
  truncated: boolean;
  total: number;
}

function grantFailure(code: RdpFolderGrantCode): RdpFolderGrant {
  return { ok: false, uri: '', path: '', label: '', code: code };
}

function policyFor(uri: string): fileShare.PolicyInfo {
  const mode: number = fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE |
    fileShare.OperationMode.CREATE_MODE | fileShare.OperationMode.DELETE_MODE |
    fileShare.OperationMode.RENAME_MODE;
  return { uri: uri, operationMode: mode };
}

/**
 * The folder picker grants read and write only (sandbox mode 3); persisting the wider mode above is refused
 * with 13900001, which made every picked folder fail with E-SHARE-PERMISSION. Read/write covers creating,
 * renaming and deleting inside the folder.
 */
function readWritePolicyFor(uri: string): fileShare.PolicyInfo {
  return { uri: uri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE };
}

/** Persists and activates the widest grant the system accepts; false when neither is accepted. */
async function persistGrant(uri: string): Promise<boolean> {
  for (const policy of [policyFor(uri), readWritePolicyFor(uri)]) {
    try {
      await fileShare.persistPermission([policy]);
      await fileShare.activatePermission([policy]);
      return true;
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'persist mode=%{public}d refused code=%{public}s', policy.operationMode,
        String((err as BusinessError).code));
    }
  }
  return false;
}

export function rdpPathFromUri(uri: string): string {
  try {
    return new fileUri.FileUri(uri).path;
  } catch (_err) {
    return '';
  }
}

function labelOf(uri: string): string {
  const normalized: string = decodeURIComponent(uri).replace(/\\/g, '/').replace(/\/$/, '');
  const slash: number = normalized.lastIndexOf('/');
  return slash >= 0 ? normalized.substring(slash + 1) : normalized;
}

function isWritableDirectory(path: string): boolean {
  if (path.length === 0) { return false; }
  try {
    return fileIo.accessSync(path, fileIo.AccessModeType.EXIST) && fileIo.statSync(path).isDirectory();
  } catch (_err) {
    return false;
  }
}

/** Re-arms a persisted grant after a restart. Missing persistence is fine when the path is already readable. */
async function activate(uri: string): Promise<boolean> {
  for (const policy of [policyFor(uri), readWritePolicyFor(uri)]) {
    try {
      const persisted: boolean[] = await fileShare.checkPersistentPermission([policy]);
      if (persisted.length > 0 && persisted[0]) {
        await fileShare.activatePermission([policy]);
        break;
      }
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'activate mode=%{public}d skipped code=%{public}s', policy.operationMode,
        String((err as BusinessError).code));
    }
  }
  return isWritableDirectory(rdpPathFromUri(uri));
}

async function persist(uri: string): Promise<void> {
  try {
    await fileShare.persistPermission([policyFor(uri)]);
    await fileShare.activatePermission([policyFor(uri)]);
  } catch (err) {
    // The DOWNLOAD-mode folder is already persistent for this app; persisting again may be refused.
    hilog.info(DOMAIN, TAG, 'persist skipped code=%{public}s', String((err as BusinessError).code));
  }
}

@Concurrent
function scanSharedFolder(path: string, limit: number): RdpSharedListing {
  const entries: RdpSharedEntry[] = [];
  const compare = (a: RdpSharedEntry, b: RdpSharedEntry): number => {
    if (a.modifiedMs !== b.modifiedMs) { return a.modifiedMs - b.modifiedMs; }
    if (a.isDirectory !== b.isDirectory) { return a.isDirectory ? 1 : -1; }
    return a.name === b.name ? 0 : a.name < b.name ? 1 : -1;
  };
  const swap = (a: number, b: number): void => {
    const previous: RdpSharedEntry = entries[a];
    entries[a] = entries[b];
    entries[b] = previous;
  };
  let total: number = 0;
  const names: string[] = fileIo.listFileSync(path);
  for (let i: number = 0; i < names.length; i++) {
    const name: string = names[i];
    if (name.startsWith('.')) { continue; }
    let stat: fileIo.Stat;
    try {
      stat = fileIo.statSync(path + '/' + name);
    } catch (_vanished) {
      continue;
    }
    total++;
    if (limit === 0) { continue; }
    const entry: RdpSharedEntry = { name, isDirectory: stat.isDirectory(), size: stat.size, modifiedMs: stat.mtime * 1000 };
    if (entries.length < limit) {
      // Keep the least recent of the selected entries at the root.
      let index: number = entries.length;
      entries.push(entry);
      while (index > 0) {
        const parent: number = Math.floor((index - 1) / 2);
        if (compare(entries[index], entries[parent]) >= 0) { break; }
        swap(index, parent);
        index = parent;
      }
    } else if (compare(entry, entries[0]) > 0) {
      entries[0] = entry;
      let index: number = 0;
      while (index * 2 + 1 < entries.length) {
        const left: number = index * 2 + 1;
        const right: number = left + 1;
        const earlier: number = right < entries.length && compare(entries[right], entries[left]) < 0 ? right : left;
        if (compare(entries[index], entries[earlier]) <= 0) { break; }
        swap(index, earlier);
        index = earlier;
      }
    }
  }
  entries.sort((a: RdpSharedEntry, b: RdpSharedEntry): number => compare(b, a));
  return { ok: true, entries, truncated: total > entries.length, total };
}

export class RdpSharedFolderProvider {
  /** 选择文件夹 needs folder selection plus persistent grants (PC/2in1, and newer tablets/phones). */
  static canPickFolder(): boolean {
    try {
      return canIUse(FOLDER_SELECTION_SYSCAP) && canIUse(FOLDER_AUTHORIZATION_SYSCAP);
    } catch (_err) {
      return false;
    }
  }

  /**
   * 下载/<应用名>/共享给电脑. Without `interactive` only a folder granted before is
   * returned; with it, the system DOWNLOAD picker creates 下载/<应用名> the first time.
   */
  static async appSharedFolder(context: common.UIAbilityContext, interactive: boolean): Promise<RdpFolderGrant> {
    return RdpSharedFolderProvider.appSubfolder(context, interactive, RDP_APP_SHARED_SUBFOLDER);
  }

  /** 下载/<应用名>/<subfolder>, created on demand; the same one-time DOWNLOAD grant as 共享给电脑. */
  static async appSubfolder(context: common.UIAbilityContext, interactive: boolean, subfolder: string): Promise<RdpFolderGrant> {
    let rootUri: string = RdpSharedFolderStore.appRootUri(context);
    let rootPath: string = '';
    if (rootUri.length > 0 && await activate(rootUri)) {
      rootPath = rdpPathFromUri(rootUri);
    } else if (!interactive) {
      return grantFailure('E-SHARE-PERMISSION');
    } else {
      try {
        const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
        options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
        const uris: string[] = await new picker.DocumentViewPicker(context).save(options);
        if (uris.length === 0 || uris[0].trim().length === 0) { return grantFailure('E-SHARE-CANCELLED'); }
        rootUri = uris[0].trim();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'download picker failed code=%{public}s', String((err as BusinessError).code));
        return grantFailure('E-SHARE-PICKER');
      }
      await persist(rootUri);
      rootPath = rdpPathFromUri(rootUri);
      if (!isWritableDirectory(rootPath)) { return grantFailure('E-SHARE-NO-PATH'); }
      RdpSharedFolderStore.setAppRootUri(context, rootUri);
    }
    const path: string = rootPath + '/' + subfolder;
    if (!isWritableDirectory(path)) {
      try {
        fileIo.mkdirSync(path);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'mkdir failed code=%{public}s', String((err as BusinessError).code));
        return grantFailure('E-SHARE-MKDIR');
      }
    }
    // The system names the folder by bundle; show the user-facing sub-folder only.
    return { ok: true, uri: rootUri, path: path, label: subfolder, code: '' };
  }

  /** 选择文件夹…: folder picker plus a persistent read/write grant. */
  static async pickFolder(context: common.UIAbilityContext): Promise<RdpFolderGrant> {
    if (!RdpSharedFolderProvider.canPickFolder()) { return grantFailure('E-SHARE-UNSUPPORTED'); }
    let uri: string = '';
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris: string[] = await new picker.DocumentViewPicker(context).select(options);
      if (uris.length === 0 || uris[0].trim().length === 0) { return grantFailure('E-SHARE-CANCELLED'); }
      uri = uris[0].trim();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'folder picker failed code=%{public}s', String((err as BusinessError).code));
      return grantFailure('E-SHARE-PICKER');
    }
    if (!await persistGrant(uri)) {
      hilog.warn(DOMAIN, TAG, 'persist failed for every mode');
      return grantFailure('E-SHARE-PERMISSION');
    }
    const path: string = rdpPathFromUri(uri);
    if (!isWritableDirectory(path)) { return grantFailure('E-SHARE-NO-PATH'); }
    return { ok: true, uri: uri, path: path, label: labelOf(uri), code: '' };
  }

  /** Before connecting: the picked folder's grant, re-armed. */
  static async pickedFolder(uri: string): Promise<RdpFolderGrant> {
    if (uri.length === 0) { return grantFailure('E-SHARE-PERMISSION'); }
    if (!await activate(uri)) { return grantFailure('E-SHARE-PERMISSION'); }
    return { ok: true, uri: uri, path: rdpPathFromUri(uri), label: labelOf(uri), code: '' };
  }

  static async revoke(uri: string): Promise<void> {
    if (uri.length === 0) { return; }
    for (const policy of [policyFor(uri), readWritePolicyFor(uri)]) {
      try { await fileShare.revokePermission([policy]); return; } catch (_err) { /* try the narrower grant */ }
    }
  }

  /** Scan the full directory off the UI thread and return its newest visible entries. */
  static async list(path: string, limit: number = RDP_SHARED_LIST_LIMIT): Promise<RdpSharedListing> {
    if (path !== '') {
      const capped: number = Number.isFinite(limit) ? Math.max(0, Math.min(RDP_SHARED_LIST_LIMIT, Math.floor(limit))) :
        RDP_SHARED_LIST_LIMIT;
      try {
        return await taskpool.execute(scanSharedFolder, path, capped) as RdpSharedListing;
      } catch (_unavailable) {
        // A grant can expire or a directory can be removed before the task starts.
      }
    }
    return { ok: false, entries: [], truncated: false, total: 0 };
  }
}
