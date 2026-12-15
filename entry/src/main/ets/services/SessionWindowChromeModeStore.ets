/**
 * Device-local memory of the PC session window chrome: one global default, and each host's own choice scoped by
 * account owner, host and protocol like the host's keyboard binding. Nothing here syncs to the cloud.
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  SessionFullscreenChrome, SessionWindowChromeMode, SessionWindowedChrome, defaultSessionWindowChromeMode,
  parseSessionFullscreenChrome, parseSessionWindowedChrome
} from './SessionWindowChromeMode';

const PREFS_NAME: string = 'RemoteDesktopAppPrefs';
const DEFAULT_KEY: string = 'sessionWindowChromeDefault.v1';
const HOST_KEY_PREFIX: string = 'sessionWindowChrome.v1:';
/** Settings and open session windows hear a changed default through this AppStorage key (the encoded mode). */
export const SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY: string = 'sessionWindowChromeDefault';
const CORNER_BUTTONS_KEY: string = 'sessionWindowCornerButtons.v1';
const CORNER_SNOOZE_COUNT_KEY: string = 'sessionWindowCornerSnoozes.v1';
/** 仅系统三键: whether the buttons come out of the top-right corner ('off' when the user put them away for good). */
export const SESSION_WINDOW_CORNER_BUTTONS_STORAGE_KEY: string = 'sessionWindowCornerButtons';

export interface SessionWindowChromeScope {
  owner: string;
  hostId: string;
  protocol: string;
}

interface StoredSessionWindowChromeMode {
  schema: number;
  windowed: string;
  fullscreen: string;
  /** The host's name when the choice was made, for 会话工具栏 › 按主机的单独设置. */
  label?: string;
}

/** A host that may have a choice of its own: VNC hosts as `vnc:<id>`, as their sessions name them. */
export interface SessionToolbarHostRef {
  hostId: string;
  protocol: string;
  label: string;
}

/** A host with a choice of its own, as 会话工具栏 lists it. */
export interface SessionWindowChromeHostEntry {
  hostId: string;
  protocol: string;
  label: string;
  mode: SessionWindowChromeMode;
}

export function encodeSessionWindowChromeMode(mode: SessionWindowChromeMode, label: string = ''): string {
  const stored: StoredSessionWindowChromeMode = { schema: 1, windowed: mode.windowed, fullscreen: mode.fullscreen };
  if (label.length > 0) { stored.label = label.slice(0, 80); }
  return JSON.stringify(stored);
}

function decodeLabel(raw: string): string {
  try {
    const value = JSON.parse(raw) as StoredSessionWindowChromeMode;
    return value !== null && typeof value.label === 'string' ? value.label : '';
  } catch (_error) {
    return '';
  }
}

/** The owner, host and protocol a host key names, or null for any other key. */
export function parseSessionWindowChromeHostKey(key: string): SessionWindowChromeScope | null {
  if (!key.startsWith(HOST_KEY_PREFIX)) { return null; }
  const parts: string[] = key.slice(HOST_KEY_PREFIX.length).split(':');
  if (parts.length !== 3) { return null; }
  try {
    return {
      owner: decodeURIComponent(parts[0]), hostId: decodeURIComponent(parts[1]), protocol: decodeURIComponent(parts[2])
    };
  } catch (_error) {
    return null;
  }
}

export function decodeSessionWindowChromeMode(raw: string): SessionWindowChromeMode | null {
  if (raw.length === 0) { return null; }
  try {
    const value = JSON.parse(raw) as StoredSessionWindowChromeMode;
    if (value === null || value.schema !== 1 || typeof value.windowed !== 'string' ||
      typeof value.fullscreen !== 'string') {
      return null;
    }
    const windowed: SessionWindowedChrome | null = parseSessionWindowedChrome(value.windowed);
    const fullscreen: SessionFullscreenChrome | null = parseSessionFullscreenChrome(value.fullscreen);
    if (windowed === null || fullscreen === null) { return null; }
    return { windowed: windowed, fullscreen: fullscreen };
  } catch (_error) {
    return null;
  }
}

export function sessionWindowChromeHostKey(scope: SessionWindowChromeScope): string {
  if (scope.owner.trim() === '' || scope.hostId.trim() === '' || scope.protocol.trim() === '') { return ''; }
  return HOST_KEY_PREFIX + [scope.owner, scope.hostId, scope.protocol]
    .map((value: string): string => encodeURIComponent(value)).join(':');
}

export class SessionWindowChromeModeStore {
  private static instance: SessionWindowChromeModeStore | null = null;

  static getInstance(): SessionWindowChromeModeStore {
    if (SessionWindowChromeModeStore.instance === null) {
      SessionWindowChromeModeStore.instance = new SessionWindowChromeModeStore();
    }
    return SessionWindowChromeModeStore.instance;
  }

  private readString(context: common.Context, key: string): string {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      const raw = prefs.getSync(key, '');
      return typeof raw === 'string' ? raw : '';
    } catch (_error) {
      return '';
    }
  }

  private writeString(context: common.Context, key: string, value: string | null): boolean {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      if (value === null) { prefs.deleteSync(key); } else { prefs.putSync(key, value); }
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }

  readDefault(context: common.Context): SessionWindowChromeMode {
    const mode: SessionWindowChromeMode | null = decodeSessionWindowChromeMode(this.readString(context, DEFAULT_KEY));
    return mode !== null ? mode : defaultSessionWindowChromeMode();
  }

  writeDefault(context: common.Context, mode: SessionWindowChromeMode): boolean {
    const encoded: string = encodeSessionWindowChromeMode(mode);
    if (!this.writeString(context, DEFAULT_KEY, encoded)) { return false; }
    AppStorage.setOrCreate<string>(SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY, encoded);
    return true;
  }

  /** 仅系统三键: true while the buttons come out of the top-right corner (the default). */
  readCornerButtonsEnabled(context: common.Context): boolean {
    return this.readString(context, CORNER_BUTTONS_KEY) !== 'off';
  }

  writeCornerButtonsEnabled(context: common.Context, enabled: boolean): boolean {
    if (!this.writeString(context, CORNER_BUTTONS_KEY, enabled ? null : 'off')) { return false; }
    this.writeString(context, CORNER_SNOOZE_COUNT_KEY, null);
    AppStorage.setOrCreate<string>(SESSION_WINDOW_CORNER_BUTTONS_STORAGE_KEY, enabled ? 'on' : 'off');
    return true;
  }

  /** Counts one 暂时隐藏 on this device and returns how many there have been since the last answer. */
  noteCornerSnooze(context: common.Context): number {
    const parsed: number = Number.parseInt(this.readString(context, CORNER_SNOOZE_COUNT_KEY), 10);
    const count: number = (Number.isFinite(parsed) && parsed > 0 ? parsed : 0) + 1;
    this.writeString(context, CORNER_SNOOZE_COUNT_KEY, count.toString());
    return count;
  }

  resetCornerSnoozes(context: common.Context): void {
    this.writeString(context, CORNER_SNOOZE_COUNT_KEY, null);
  }

  /** The host's own choice, or null when it follows the default. */
  readHost(context: common.Context, scope: SessionWindowChromeScope): SessionWindowChromeMode | null {
    const key: string = sessionWindowChromeHostKey(scope);
    return key === '' ? null : decodeSessionWindowChromeMode(this.readString(context, key));
  }

  /** null forgets the host's choice, so it follows the default again. `label` names the host in the settings list. */
  writeHost(context: common.Context, scope: SessionWindowChromeScope, mode: SessionWindowChromeMode | null,
    label: string = ''): boolean {
    const key: string = sessionWindowChromeHostKey(scope);
    if (key === '') { return false; }
    return this.writeString(context, key, mode === null ? null : encodeSessionWindowChromeMode(mode, label));
  }

  /** Every host of `owner` with a choice of its own, in name order. */
  listHosts(context: common.Context, owner: string): SessionWindowChromeHostEntry[] {
    const out: SessionWindowChromeHostEntry[] = [];
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      const all: Record<string, preferences.ValueType> = prefs.getAllSync() as Record<string, preferences.ValueType>;
      const keys: string[] = Object.keys(all);
      for (let i: number = 0; i < keys.length; i++) {
        const scope: SessionWindowChromeScope | null = parseSessionWindowChromeHostKey(keys[i]);
        const raw = all[keys[i]];
        if (scope === null || scope.owner !== owner || typeof raw !== 'string') { continue; }
        const mode: SessionWindowChromeMode | null = decodeSessionWindowChromeMode(raw as string);
        if (mode === null) { continue; }
        out.push({ hostId: scope.hostId, protocol: scope.protocol, label: decodeLabel(raw as string), mode: mode });
      }
    } catch (_error) {
      return out;
    }
    out.sort((a: SessionWindowChromeHostEntry, b: SessionWindowChromeHostEntry): number =>
      (a.label || a.hostId).localeCompare(b.label || b.hostId));
    return out;
  }

  /** A deleted host's choice goes with it, for one protocol or for all of them. */
  clearHost(context: common.Context, owner: string, hostId: string, protocol: string = ''): void {
    const protocols: string[] = protocol.trim() !== '' ? [protocol.trim()] :
      ['rdp', 'vnc', 'rustdesk', 'moonlight'];
    for (let i: number = 0; i < protocols.length; i++) {
      this.writeHost(context, { owner: owner.trim(), hostId: hostId.trim(), protocol: protocols[i] }, null);
    }
  }
}
