/**
 * Moonlight app artwork (Sunshine /appasset) for the catalog: bounded, throttled fetches whose bytes are checked,
 * written atomically under the app sandbox and recorded on the app's cache row. Pure logic over ports so the same
 * code runs in host tests; MoonlightAppArtworkFiles.ets is the device file port.
 */
import { MOONLIGHT_APP_CACHE_MAX_ENTRY_BYTES, MoonlightAppCacheEntry } from '../model/MoonlightAppCache';
import { AccountSessionLease } from './AccountScopePolicy';
import { MoonlightAppCacheService } from './MoonlightAppCacheService';

/** One image: at most 2 MiB, the same bound native applies and the cache row's size limit. */
export const MOONLIGHT_ARTWORK_MAX_BYTES: number = MOONLIGHT_APP_CACHE_MAX_ENTRY_BYTES;
/** At most three artwork reads in flight; the rest wait their turn. */
export const MOONLIGHT_ARTWORK_MAX_CONCURRENCY: number = 3;
/** Waiting fetches beyond this are dropped (a later refresh asks again). */
export const MOONLIGHT_ARTWORK_MAX_QUEUED: number = 64;
export const MOONLIGHT_ARTWORK_DIRECTORY: string = 'moonlight-artwork';

export type MoonlightArtworkKind = 'png' | 'jpeg';
export type MoonlightArtworkCode =
  'ok' | 'already_present' | 'busy' | 'fetch_failed' | 'invalid_image' | 'write_failed' |
  'stale' | 'not_cached';

export interface MoonlightArtworkResult {
  appId: string;
  code: MoonlightArtworkCode;
  path: string;
}

/** PNG (8-byte signature) or JPEG (FF D8 FF) within the size bound; anything else is refused. */
export function moonlightArtworkKind(bytes: Uint8Array): MoonlightArtworkKind | null {
  if (bytes === null || bytes === undefined || bytes.length < 8 || bytes.length > MOONLIGHT_ARTWORK_MAX_BYTES) {
    return null;
  }
  if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47 &&
      bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a) {
    return 'png';
  }
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) { return 'jpeg'; }
  return null;
}

/** <root>/moonlight-artwork/<owner fingerprint>: one directory per account scope. */
export function moonlightArtworkOwnerDirectory(root: string, ownerFingerprint: string): string {
  if (root === '' || !/^[0-9a-f]{64}$/.test(ownerFingerprint)) { return ''; }
  return root + '/' + MOONLIGHT_ARTWORK_DIRECTORY + '/' + ownerFingerprint;
}

/** The cache row id is already owner/host/app scoped (sha256), so it names the file. */
export function moonlightArtworkFileName(entryId: string, kind: MoonlightArtworkKind): string {
  if (!/^[0-9a-f]{64}$/.test(entryId)) { return ''; }
  return entryId + (kind === 'png' ? '.png' : '.jpg');
}

export function moonlightArtworkFileIsOwned(directory: string, path: string): boolean {
  if (directory === '' || !path.startsWith(directory + '/')) { return false; }
  return /^[0-9a-f]{64}\.(png|jpg)$/.test(path.slice(directory.length + 1));
}

/** FIFO admission: at most `limit` tasks run at once, a bounded number wait, the rest are refused. */
export class MoonlightArtworkLimiter {
  private readonly limit: number;
  private readonly maxQueued: number;
  private running: number = 0;
  private readonly waiting: (() => void)[] = [];
  private peak: number = 0;

  constructor(limit: number = MOONLIGHT_ARTWORK_MAX_CONCURRENCY,
    maxQueued: number = MOONLIGHT_ARTWORK_MAX_QUEUED) {
    this.limit = Math.max(1, limit);
    this.maxQueued = Math.max(0, maxQueued);
  }

  /** Highest number of tasks seen running at once. */
  peakRunning(): number { return this.peak; }

  async run<T>(task: () => Promise<T>, refused: T): Promise<T> {
    if (this.running >= this.limit) {
      if (this.waiting.length >= this.maxQueued) { return refused; }
      await new Promise<void>((resolve: () => void): void => { this.waiting.push(resolve); });
    }
    this.running++;
    this.peak = Math.max(this.peak, this.running);
    try {
      return await task();
    } finally {
      this.running--;
      const next: (() => void) | undefined = this.waiting.shift();
      if (next !== undefined) { next(); }
    }
  }
}

/** The cache row the artwork belongs to: its id (owner/host/app scoped sha256) and the host's app id. */
export interface MoonlightArtworkTarget {
  id: string;
  appId: string;
}

export interface MoonlightArtworkFilePort {
  /** Writes the bytes to `<directory>/<name>` through a temporary file and a rename; false on any failure. */
  writeAtomically(directory: string, name: string, bytes: Uint8Array): boolean;
  /** Regular files directly in the directory (names only); [] when it does not exist. */
  list(directory: string): string[];
  remove(path: string): void;
  sha256Hex(bytes: Uint8Array): string;
}

export class MoonlightAppArtworkPipeline {
  private readonly files: MoonlightArtworkFilePort;
  private readonly cache: MoonlightAppCacheService;
  private readonly limiter: MoonlightArtworkLimiter;

  constructor(files: MoonlightArtworkFilePort, cache: MoonlightAppCacheService,
    limiter: MoonlightArtworkLimiter = new MoonlightArtworkLimiter()) {
    this.files = files;
    this.cache = cache;
    this.limiter = limiter;
  }

  /**
   * Fetches one app's artwork through `fetch` (the native /appasset read) under the concurrency limit, checks it,
   * writes it atomically into `directory` and records path, size and SHA-256 on the app's cache row. A file whose
   * row went away (or whose account changed) meanwhile is removed again; a replaced file is removed after commit.
   */
  async fetchAppAsset(lease: AccountSessionLease, hostId: string, entry: MoonlightArtworkTarget,
    directory: string, fetch: () => Promise<ArrayBuffer | null>, nowMs: () => number): Promise<MoonlightArtworkResult> {
    const refused: MoonlightArtworkResult = { appId: entry.appId, code: 'busy', path: '' };
    return this.limiter.run<MoonlightArtworkResult>(async (): Promise<MoonlightArtworkResult> => {
      let buffer: ArrayBuffer | null = null;
      try {
        buffer = await fetch();
      } catch (_error) {
        buffer = null;
      }
      if (buffer === null) { return { appId: entry.appId, code: 'fetch_failed', path: '' }; }
      const bytes: Uint8Array = new Uint8Array(buffer);
      const kind: MoonlightArtworkKind | null = moonlightArtworkKind(bytes);
      const name: string = kind === null ? '' : moonlightArtworkFileName(entry.id, kind);
      if (kind === null || name === '' || directory === '') {
        return { appId: entry.appId, code: 'invalid_image', path: '' };
      }
      const path: string = directory + '/' + name;
      if (!this.files.writeAtomically(directory, name, bytes)) {
        return { appId: entry.appId, code: 'write_failed', path: '' };
      }
      const attached = this.cache.attachArtwork(lease, hostId, entry.id, path, bytes.length,
        this.files.sha256Hex(bytes), nowMs());
      if (!attached.ok) {
        // Nothing references the new file: the row is gone or the account changed.
        if (attached.previousPath !== path) { this.files.remove(path); }
        return { appId: entry.appId, code: attached.code === 'stale_lease' ? 'stale' : 'not_cached', path: '' };
      }
      if (attached.previousPath !== '' && attached.previousPath !== path &&
          moonlightArtworkFileIsOwned(directory, attached.previousPath)) {
        this.files.remove(attached.previousPath);
      }
      return { appId: entry.appId, code: 'ok', path: path };
    }, refused);
  }

  /**
   * Removes files in the account's artwork directory that no cache row of that account references any more
   * (evicted or replaced rows, interrupted writes). Never touches anything outside the directory.
   */
  sweep(directory: string, rows: MoonlightAppCacheEntry[]): number {
    if (directory === '') { return 0; }
    const referenced: Set<string> = new Set<string>();
    rows.forEach((row: MoonlightAppCacheEntry): void => {
      if (row.artworkLocalPath !== '') { referenced.add(row.artworkLocalPath); }
    });
    let removed: number = 0;
    const names: string[] = this.files.list(directory);
    for (let i = 0; i < names.length; i++) {
      const path: string = directory + '/' + names[i];
      if (!referenced.has(path) && (moonlightArtworkFileIsOwned(directory, path) || names[i].endsWith('.tmp'))) {
        this.files.remove(path);
        removed++;
      }
    }
    return removed;
  }
}
