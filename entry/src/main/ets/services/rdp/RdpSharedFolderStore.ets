import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  RDP_SHARED_FOLDER_FEATURE_EPOCH_MS,
  RdpSharedFolderConfig,
  defaultRdpSharedFolderConfig,
  legacyRdpSharedFolderConfig,
  parseRdpSharedFolderConfig,
  serializeRdpSharedFolderConfig
} from '../../model/RdpSharedFolderConfig';

const PREFS_NAME: string = 'RdpSharedFolderPrefs';
const KEY_PREFIX: string = 'host.v1:';
/** URI of the app's own 下载/<应用名> folder from the DOWNLOAD-mode picker. */
const APP_ROOT_URI_KEY: string = 'appRootUri';

export interface RdpSharedFolderResolved {
  config: RdpSharedFolderConfig;
  /** True when no record exists and the old global switch applies. */
  legacy: boolean;
}

/**
 * Device-local per-host settings. Keyed by account scope and host id; never in
 * RemoteHost, cloud sync or a backup (the folder grant only exists here).
 */
export class RdpSharedFolderStore {
  private static key(owner: string, hostId: string): string {
    if (hostId.trim().length === 0) { return ''; }
    return KEY_PREFIX + owner + ':' + hostId;
  }

  private static prefs(context: common.Context): preferences.Preferences {
    return preferences.getPreferencesSync(context, { name: PREFS_NAME });
  }

  /**
   * `createdAtMs`: hosts created before 共享文件夹 existed and never set here follow the old global switch;
   * any later host (added here or synced from another device) starts switched off.
   */
  static resolve(context: common.Context, owner: string, hostId: string, globalEnabled: boolean,
    globalName: string, createdAtMs: number): RdpSharedFolderResolved {
    const key: string = RdpSharedFolderStore.key(owner, hostId);
    if (key.length > 0) {
      try {
        const value: preferences.ValueType = RdpSharedFolderStore.prefs(context).getSync(key, '');
        const config: RdpSharedFolderConfig | null =
          typeof value === 'string' ? parseRdpSharedFolderConfig(value as string) : null;
        if (config !== null) { return { config: config, legacy: false }; }
      } catch (_err) { /* fall back to legacy */ }
    }
    if (Number.isFinite(createdAtMs) && createdAtMs >= RDP_SHARED_FOLDER_FEATURE_EPOCH_MS) {
      return { config: defaultRdpSharedFolderConfig(), legacy: false };
    }
    return { config: legacyRdpSharedFolderConfig(globalEnabled, globalName), legacy: true };
  }

  /** The host has its own 共享文件夹 record on this device (not the default or the old global switch). */
  static hasRecord(context: common.Context, owner: string, hostId: string): boolean {
    const key: string = RdpSharedFolderStore.key(owner, hostId);
    if (key.length === 0) { return false; }
    try {
      const value: preferences.ValueType = RdpSharedFolderStore.prefs(context).getSync(key, '');
      return typeof value === 'string' && parseRdpSharedFolderConfig(value as string) !== null;
    } catch (_err) {
      return false;
    }
  }

  static save(context: common.Context, owner: string, hostId: string, config: RdpSharedFolderConfig): boolean {
    const key: string = RdpSharedFolderStore.key(owner, hostId);
    if (key.length === 0) { return false; }
    try {
      const store: preferences.Preferences = RdpSharedFolderStore.prefs(context);
      store.putSync(key, serializeRdpSharedFolderConfig(config));
      store.flush();
      return true;
    } catch (err) {
      hilog.warn(0x0001, 'RdpSharedFolder', 'save failed');
      return false;
    }
  }

  static remove(context: common.Context, owner: string, hostId: string): void {
    const key: string = RdpSharedFolderStore.key(owner, hostId);
    if (key.length === 0) { return; }
    try {
      const store: preferences.Preferences = RdpSharedFolderStore.prefs(context);
      store.deleteSync(key);
      store.flush();
    } catch (_err) { /* best effort */ }
  }

  static appRootUri(context: common.Context): string {
    try {
      const value: preferences.ValueType = RdpSharedFolderStore.prefs(context).getSync(APP_ROOT_URI_KEY, '');
      return typeof value === 'string' ? value as string : '';
    } catch (_err) {
      return '';
    }
  }

  static setAppRootUri(context: common.Context, uri: string): void {
    try {
      const store: preferences.Preferences = RdpSharedFolderStore.prefs(context);
      if (uri.length === 0) { store.deleteSync(APP_ROOT_URI_KEY); } else { store.putSync(APP_ROOT_URI_KEY, uri); }
      store.flush();
    } catch (_err) { /* best effort */ }
  }
}
