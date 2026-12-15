/**
 * Per-host RDP 共享文件夹 (\\tsclient\<name>) settings. Device-local: the folder
 * grant belongs to this device, so the record never syncs.
 *
 * A host with no stored record is a legacy host: it follows the old global
 * 文件共享盘 switch and name and shares the per-session temporary folder (user
 * decision 2026-12-02, keep existing behaviour). New hosts store an explicit
 * record that starts switched off.
 */

export type RdpSharedFolderSource = 'appShared' | 'picked' | 'sessionTemp';

/**
 * RDP-20: a further folder of the same host, always picked in 文件管理 (persistent grant), shared next to the main
 * folder as its own \\tsclient\<remoteName>. Read-write like the main folder: by user decision there is no
 * read-only mount.
 */
export interface RdpSharedFolderExtra {
  uri: string;
  label: string;
  /** Requested Windows name; '' = derived from the label. The effective name comes from rdpShareRemoteNames. */
  remoteName: string;
}

export interface RdpSharedFolderConfig {
  enabled: boolean;
  source: RdpSharedFolderSource;
  /** Picked folder URI (source 'picked'); '' otherwise. */
  uri: string;
  /** Display name of the picked folder. */
  label: string;
  /** Name shown on Windows as \\tsclient\<remoteName>; '' = default for the source. */
  remoteName: string;
  /** RDP-20: further picked folders shared with the main one; [] for every older record. */
  extraFolders: RdpSharedFolderExtra[];
}

/** At most this many further folders (four shares in all, well inside RDPDR's device list). */
export const RDP_SHARED_FOLDER_MAX_EXTRA: number = 3;

export const RDP_SHARED_FOLDER_LEGACY_NAME: string = 'RemoteDesktop';
/** 2026-12-03 00:00 +08:00 (first build with 共享文件夹): hosts created from then on never follow the old global switch. */
export const RDP_SHARED_FOLDER_FEATURE_EPOCH_MS: number = 1796227200000;
export const RDP_SHARED_FOLDER_APP_NAME: string = 'HarmonyOS';

export function defaultRdpSharedFolderConfig(): RdpSharedFolderConfig {
  return { enabled: false, source: 'appShared', uri: '', label: '', remoteName: '', extraFolders: [] };
}

/** What a host without a stored record does: the old global switch, the temporary folder. */
export function legacyRdpSharedFolderConfig(globalEnabled: boolean, globalName: string): RdpSharedFolderConfig {
  return {
    enabled: globalEnabled, source: 'sessionTemp', uri: '', label: '',
    remoteName: globalName.trim().length > 0 ? globalName.trim() : RDP_SHARED_FOLDER_LEGACY_NAME,
    extraFolders: []
  };
}

function isSource(value: Object | undefined | null): boolean {
  return value === 'appShared' || value === 'picked' || value === 'sessionTemp';
}

function boundedText(value: Object | undefined | null, max: number): string {
  if (typeof value !== 'string') { return ''; }
  const text: string = (value as string).trim();
  return text.length <= max ? text : '';
}

/** '' (no record) returns null so callers can tell a legacy host apart. */
export function parseRdpSharedFolderConfig(text: string): RdpSharedFolderConfig | null {
  if (text.length === 0) { return null; }
  try {
    const raw: Object = JSON.parse(text) as Object;
    if (raw === null || typeof raw !== 'object') { return null; }
    const record: Record<string, Object> = raw as Record<string, Object>;
    const config: RdpSharedFolderConfig = defaultRdpSharedFolderConfig();
    config.enabled = record['enabled'] === true;
    if (isSource(record['source'])) { config.source = record['source'] as RdpSharedFolderSource; }
    config.uri = boundedText(record['uri'], 4096);
    config.label = boundedText(record['label'], 256);
    config.remoteName = boundedText(record['remoteName'], 64);
    if (config.source === 'picked' && config.uri.length === 0) { config.source = 'appShared'; }
    config.extraFolders = parseExtraFolders(record['extraFolders']);
    return config;
  } catch (_err) {
    return null;
  }
}

/** Picked folders only, each URI once and not the main folder's, at most RDP_SHARED_FOLDER_MAX_EXTRA. */
function parseExtraFolders(value: Object | undefined | null): RdpSharedFolderExtra[] {
  const result: RdpSharedFolderExtra[] = [];
  if (!Array.isArray(value)) { return result; }
  const items: Object[] = value as Object[];
  for (let i = 0; i < items.length && result.length < RDP_SHARED_FOLDER_MAX_EXTRA; i++) {
    const item: Object = items[i];
    if (item === null || typeof item !== 'object') { continue; }
    const record: Record<string, Object> = item as Record<string, Object>;
    const uri: string = boundedText(record['uri'], 4096);
    if (uri.length === 0 || result.some((extra: RdpSharedFolderExtra): boolean => extra.uri === uri)) { continue; }
    result.push({ uri: uri, label: boundedText(record['label'], 256), remoteName: boundedText(record['remoteName'], 64) });
  }
  return result;
}

export function serializeRdpSharedFolderConfig(config: RdpSharedFolderConfig): string {
  return JSON.stringify(config);
}

export function cloneRdpSharedFolderConfig(config: RdpSharedFolderConfig): RdpSharedFolderConfig {
  return {
    enabled: config.enabled, source: config.source, uri: config.uri, label: config.label,
    remoteName: config.remoteName,
    extraFolders: (config.extraFolders ?? []).map((extra: RdpSharedFolderExtra): RdpSharedFolderExtra =>
      ({ uri: extra.uri, label: extra.label, remoteName: extra.remoteName }))
  };
}

/**
 * Windows names a redirected drive and its \\tsclient share after the RDPDR
 * PreferredDosName: 7 ASCII characters plus the terminator. A longer name only
 * shows its first 7 characters, so \\tsclient\RemoteDesktop never existed and
 * the share was \\tsclient\RemoteD.
 */
export const RDP_SHARE_NAME_MAX_LENGTH: number = 7;

/**
 * Windows-side share name: letters, digits, `_` and `-` only, at most
 * RDP_SHARE_NAME_MAX_LENGTH characters (the native side applies the same rule).
 * Spaces, dots and slashes become `_`; anything else is dropped.
 */
export function sanitizeRdpShareName(input: string, fallback: string): string {
  const name: string = rdpShareNameCharacters(input);
  return name.length > 0 ? name : rdpShareNameCharacters(fallback);
}

function rdpShareNameCharacters(input: string): string {
  let out: string = '';
  for (let i: number = 0; i < input.length && out.length < RDP_SHARE_NAME_MAX_LENGTH; i++) {
    const c: string = input.charAt(i);
    if (/[A-Za-z0-9_-]/.test(c)) {
      out += c;
    } else if (c === ' ' || c === '.' || c === '/') {
      out += '_';
    }
  }
  return out.replace(/^_+|_+$/g, '');
}

/** The name the remote sees for this config. */
export function rdpShareRemoteName(config: RdpSharedFolderConfig): string {
  const fallback: string = config.source === 'sessionTemp' ? RDP_SHARED_FOLDER_LEGACY_NAME :
    (config.source === 'picked' ? sanitizeRdpShareName(config.label, RDP_SHARED_FOLDER_APP_NAME) :
      RDP_SHARED_FOLDER_APP_NAME);
  return sanitizeRdpShareName(config.remoteName, fallback);
}

/**
 * Windows names of the main folder and each further folder, in that order. Windows compares share names without
 * case and keeps only 7 characters, so two folders called 「Project A」 and 「Project B」 would both become
 * \\tsclient\Project and one would hide the other. A clash keeps the earlier name and gives the later one a digit
 * (Project → Projec2), staying inside 7 characters.
 */
export function rdpShareRemoteNames(config: RdpSharedFolderConfig): string[] {
  const names: string[] = [rdpShareRemoteName(config)];
  const taken: Set<string> = new Set<string>([names[0].toLowerCase()]);
  const extras: RdpSharedFolderExtra[] = config.extraFolders ?? [];
  for (let i = 0; i < extras.length && i < RDP_SHARED_FOLDER_MAX_EXTRA; i++) {
    const extra: RdpSharedFolderExtra = extras[i];
    const base: string = sanitizeRdpShareName(extra.remoteName,
      sanitizeRdpShareName(extra.label, 'Folder'));
    names.push(uniqueShareName(base.length > 0 ? base : 'Folder', taken));
  }
  return names;
}

function uniqueShareName(base: string, taken: Set<string>): string {
  if (!taken.has(base.toLowerCase())) {
    taken.add(base.toLowerCase());
    return base;
  }
  for (let n = 2; n < 100; n++) {
    const suffix: string = n.toString();
    const candidate: string = base.substring(0, RDP_SHARE_NAME_MAX_LENGTH - suffix.length) + suffix;
    if (!taken.has(candidate.toLowerCase())) {
      taken.add(candidate.toLowerCase());
      return candidate;
    }
  }
  return base;
}

/**
 * The further folders the session shares next to the main one: name/path pairs for the native drive list
 * (`rdDriveExtras`), with the unique Windows names of rdpShareRemoteNames. `paths[i]` is the local path of
 * `config.extraFolders[i]`, '' when its grant is gone; such a folder is left out and the others keep their names.
 */
export function rdpShareExtraDrivePairs(config: RdpSharedFolderConfig, paths: string[]): string[] {
  const names: string[] = rdpShareRemoteNames(config);
  const pairs: string[] = [];
  const extras: RdpSharedFolderExtra[] = config.extraFolders ?? [];
  for (let i = 0; i < extras.length && i < RDP_SHARED_FOLDER_MAX_EXTRA; i++) {
    const path: string = i < paths.length ? paths[i] : '';
    if (path.length === 0 || !path.startsWith('/')) { continue; }
    pairs.push(names[i + 1], path);
  }
  return pairs;
}

/** `net use` line the user can paste on Windows to get a drive letter. */
export function rdpShareMapCommand(remoteName: string, driveLetter: string): string {
  const letter: string = /^[D-Zd-z]$/.test(driveLetter) ? driveLetter.toUpperCase() : 'S';
  return 'net use ' + letter + ': \\\\tsclient\\' + remoteName + ' /persistent:no';
}

/** UNC path shown in the session panel. */
export function rdpShareUncPath(remoteName: string): string {
  return '\\\\tsclient\\' + remoteName;
}

const RDP_SHARE_PUBLIC_ROOT: string = '/storage/Users/currentUser/';
const RDP_SHARE_DOCS_URI_PREFIX: string = 'file://docs';

/**
 * The folder as the 文件管理 app lists it under 「我的平板/我的手机/我的电脑」, e.g.
 * 「Download › com.example.remotedesktop › 共享给电脑」 (the system names the app folder after the bundle).
 * '' for a folder outside the user's public files, such as the app's private temp folder.
 */
export function rdpShareFileManagerPath(path: string): string {
  if (!path.startsWith(RDP_SHARE_PUBLIC_ROOT)) { return ''; }
  return path.substring(RDP_SHARE_PUBLIC_ROOT.length).split('/')
    .filter((part: string): boolean => part.length > 0).join(' › ');
}

/** The file://docs URI 文件管理 opens the folder at; '' when the folder is not in the user's public files. */
export function rdpShareFolderUri(path: string): string {
  return rdpShareFileManagerPath(path).length > 0 ? RDP_SHARE_DOCS_URI_PREFIX + path : '';
}

/** The local path of a file://docs URI from the system picker; '' for any other URI. */
export function rdpSharePathFromDocsUri(uri: string): string {
  if (!uri.startsWith(RDP_SHARE_DOCS_URI_PREFIX + '/')) { return ''; }
  const raw: string = uri.substring(RDP_SHARE_DOCS_URI_PREFIX.length);
  try { return decodeURIComponent(raw); } catch (_err) { return raw; }
}
