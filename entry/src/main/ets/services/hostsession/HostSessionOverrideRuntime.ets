/**
 * HostSessionOverrideRuntime.ets — production ports of HostSessionOverrideStore.
 *
 * synced → CloudStore usersettings of the current account; device → Preferences `HostSessionOverrides`;
 * globals → HostSessionGlobalDefaults; owner → the active owner scope (same id RemoteDisplayProfileStore uses).
 * Callers get the configured singleton from `hostSessionOverrides(context)`.
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AccountSessionLease } from '../AccountScopePolicy';
import { activeOwnerScopeId } from '../ActiveOwnerScopeBridge';
import { CloudStore } from '../CloudStore';
import { HostSessionGlobalDefaults } from './HostSessionGlobalDefaults';
import { CloudUserSettingValue } from '../CloudSyncSettingsPolicy';
import {
  HostSessionDevicePort, HostSessionOverrideStore, HostSessionSyncedEntry, HostSessionSyncedPort
} from './HostSessionOverrideStore';
import { HOST_SESSION_DEVICE_STORE_NAME } from './HostSessionSettingPolicy';
import { registerMoonlightHostSessionAdapters } from './MoonlightHostSessionAdapters';
import { registerRdpHostSessionAdapters } from './RdpHostSessionAdapters';
import { registerRustDeskHostSessionAdapters } from './RustDeskHostSessionAdapters';
import { registerSharedHostSessionAdapters } from './SharedHostSessionAdapters';
import { registerVncHostSessionAdapters } from './VncHostSessionAdapters';

const DOMAIN: number = 0x0001;
const TAG: string = 'HostSessionOverrides';

class CloudUserSettingsPort implements HostSessionSyncedPort {
  captureScope(): () => boolean {
    const cloud: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = cloud.currentAccountLease();
    return (): boolean => lease !== null && cloud.isLeaseCurrent(lease);
  }

  all(): Record<string, string | number | boolean> { return CloudStore.getInstance().loadUserSettings(); }

  put(key: string, value: string): boolean { return CloudStore.getInstance().upsertUserSetting(key, value); }

  putAll(entries: HostSessionSyncedEntry[]): boolean {
    const batch: Array<[string, CloudUserSettingValue]> = [];
    for (let i = 0; i < entries.length; i++) {
      const pair: [string, CloudUserSettingValue] = [entries[i].key, entries[i].value];
      batch.push(pair);
    }
    return CloudStore.getInstance().upsertUserSettingsBatch(batch);
  }
}

class PreferencesDevicePort implements HostSessionDevicePort {
  private readonly context: common.Context;

  constructor(context: common.Context) {
    this.context = context;
  }

  private prefs(): preferences.Preferences {
    return preferences.getPreferencesSync(this.context, { name: HOST_SESSION_DEVICE_STORE_NAME });
  }

  all(): Record<string, string> {
    const result: Record<string, string> = {};
    try {
      const raw: Record<string, Object> = this.prefs().getAllSync() as Record<string, Object>;
      const keys: string[] = Object.keys(raw);
      for (let i = 0; i < keys.length; i++) {
        const value: Object = raw[keys[i]];
        if (typeof value === 'string') { result[keys[i]] = value as string; }
      }
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'device overrides read failed');
    }
    return result;
  }

  put(key: string, value: string): boolean {
    try {
      const prefs: preferences.Preferences = this.prefs();
      prefs.putSync(key, value);
      prefs.flushSync();
      return true;
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'device override write failed');
      return false;
    }
  }

  remove(keys: string[]): boolean {
    try {
      const prefs: preferences.Preferences = this.prefs();
      for (let i = 0; i < keys.length; i++) { prefs.deleteSync(keys[i]); }
      prefs.flushSync();
      return true;
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'device override removal failed');
      return false;
    }
  }
}

let configuredPreferencesDir: string = '';

function preferencesDirOf(context: common.Context): string {
  try {
    return context.preferencesDir;
  } catch (_error) {
    return '';
  }
}

/**
 * The app's override store, wired to production storage on first use.
 *
 * `context` must be the UIAbility (or page) context: its Preferences directory is the one `RemoteDesktopAppPrefs` and
 * `HostSessionOverrides` live in (`.../haps/entry/preferences`). An ApplicationContext resolves to a different
 * directory, so global defaults would be read from an empty file. The first caller's context is kept; a later caller
 * whose context points to another Preferences directory is logged.
 */
export function hostSessionOverrides(context: common.Context): HostSessionOverrideStore {
  const store: HostSessionOverrideStore = HostSessionOverrideStore.getInstance();
  if (store.isConfigured()) {
    const dir: string = preferencesDirOf(context);
    if (dir !== '' && configuredPreferencesDir !== '' && dir !== configuredPreferencesDir) {
      hilog.warn(DOMAIN, TAG, 'hostSessionOverrides called with a context of another preferences directory; ' +
        'pass the UIAbility context');
    }
  } else {
    configuredPreferencesDir = preferencesDirOf(context);
    const appContext: common.Context = context;
    store.configure({
      synced: new CloudUserSettingsPort(),
      device: new PreferencesDevicePort(appContext),
      globals: new HostSessionGlobalDefaults(appContext),
      ownerScopeId: (): string => activeOwnerScopeId()
    });
    registerRdpHostSessionAdapters(appContext, store.settingCatalog());
    registerRustDeskHostSessionAdapters(store.settingCatalog());
    registerVncHostSessionAdapters(appContext, store.settingCatalog());
    registerMoonlightHostSessionAdapters(appContext, store.settingCatalog());
    registerSharedHostSessionAdapters(appContext, store.settingCatalog());
  }
  return store;
}
