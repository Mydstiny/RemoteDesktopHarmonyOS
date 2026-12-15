/**
 * HostSessionGlobalDefaults.ets — the global defaults of host-follow session settings (plan 2026-12-09 §9.1).
 *
 * The existing global keys stay where they are: Preferences `RemoteDesktopAppPrefs` with an AppStorage mirror (the
 * pattern of `persistSessionPref`). Only the global settings page and 「应用到所有主机」 write through here; session
 * pages write host overrides instead (§9.3).
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostSessionGlobalDefaultsPort, HostSessionGlobalReader, HostSessionValue } from './HostSessionSettingPolicy';

export const HOST_SESSION_GLOBAL_PREFS_NAME: string = 'RemoteDesktopAppPrefs';
const DOMAIN: number = 0x0001;
const TAG: string = 'HostSessionGlobals';

function primitive(raw: Object | null | undefined): HostSessionValue | undefined {
  if (typeof raw === 'boolean' || typeof raw === 'number' || typeof raw === 'string') {
    return raw as HostSessionValue;
  }
  return undefined;
}

/**
 * A global default kept outside RemoteDesktopAppPrefs (M5): the VNC settings record, the Mac ⌘ key, the HarmonyOS
 * Link client preferences. Catalog items address it as `<source>:<field>` (hostSessionSourceGlobalKey).
 */
export interface HostSessionGlobalSource {
  read(field: string): HostSessionValue | undefined;
  write(field: string, value: HostSessionValue): boolean;
  /** A reader for one pass over many fields; a source kept as one record loads it once (M6). */
  snapshot?(): HostSessionGlobalFieldReader;
}

export interface HostSessionGlobalFieldReader {
  read(field: string): HostSessionValue | undefined;
}

/** One per process, registered when the override store is configured (HostSessionOverrideRuntime). */
const GLOBAL_SOURCES: Map<string, HostSessionGlobalSource> = new Map<string, HostSessionGlobalSource>();

export function registerHostSessionGlobalSource(source: string, port: HostSessionGlobalSource): void {
  if (source.trim() === '' || source.indexOf(':') >= 0) { return; }
  GLOBAL_SOURCES.set(source, port);
}

interface SourceField {
  port: HostSessionGlobalSource;
  field: string;
}

/** One read pass: each source's snapshot is taken on its first key and kept for the pass. */
class GlobalDefaultsSnapshot implements HostSessionGlobalReader {
  private readonly owner: HostSessionGlobalDefaults;
  private readonly readers: Map<string, HostSessionGlobalFieldReader> = new Map<string, HostSessionGlobalFieldReader>();

  constructor(owner: HostSessionGlobalDefaults) {
    this.owner = owner;
  }

  read(globalKey: string): HostSessionValue | undefined {
    const source: SourceField | null = sourceFieldOf(globalKey);
    if (source === null || source.port.snapshot === undefined) { return this.owner.read(globalKey); }
    const name: string = globalKey.substring(0, globalKey.indexOf(':'));
    try {
      let reader: HostSessionGlobalFieldReader | undefined = this.readers.get(name);
      if (reader === undefined) {
        reader = source.port.snapshot();
        this.readers.set(name, reader);
      }
      return reader.read(source.field);
    } catch (_error) {
      return undefined;
    }
  }
}

function sourceFieldOf(globalKey: string): SourceField | null {
  const colon: number = globalKey.indexOf(':');
  if (colon <= 0) { return null; }
  const port: HostSessionGlobalSource | undefined = GLOBAL_SOURCES.get(globalKey.substring(0, colon));
  if (port === undefined) { return null; }
  return { port: port, field: globalKey.substring(colon + 1) };
}

export class HostSessionGlobalDefaults implements HostSessionGlobalDefaultsPort {
  private readonly context: common.Context;

  constructor(context: common.Context) {
    this.context = context;
  }

  /** Preferences first (the persisted truth), then the AppStorage mirror; undefined when neither has the key. */
  read(globalKey: string): HostSessionValue | undefined {
    if (globalKey === '') { return undefined; }
    const source: SourceField | null = sourceFieldOf(globalKey);
    if (source !== null) {
      try { return source.port.read(source.field); } catch (_error) { return undefined; }
    }
    try {
      const prefs: preferences.Preferences =
        preferences.getPreferencesSync(this.context, { name: HOST_SESSION_GLOBAL_PREFS_NAME });
      if (prefs.hasSync(globalKey)) {
        const stored: HostSessionValue | undefined = primitive(prefs.getSync(globalKey, '') as Object);
        if (stored !== undefined) { return stored; }
      }
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'global default read failed');
    }
    return primitive(AppStorage.get<Object>(globalKey));
  }

  snapshot(): HostSessionGlobalReader {
    return new GlobalDefaultsSnapshot(this);
  }

  /** Writes Preferences and the AppStorage mirror; the mirror is updated only after the write is flushed. */
  write(globalKey: string, value: HostSessionValue): boolean {
    if (globalKey === '') { return false; }
    const source: SourceField | null = sourceFieldOf(globalKey);
    if (source !== null) {
      try { return source.port.write(source.field, value); } catch (_error) { return false; }
    }
    try {
      const prefs: preferences.Preferences =
        preferences.getPreferencesSync(this.context, { name: HOST_SESSION_GLOBAL_PREFS_NAME });
      prefs.putSync(globalKey, value);
      prefs.flushSync();
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'global default write failed');
      return false;
    }
    AppStorage.setOrCreate(globalKey, value);
    return true;
  }
}
