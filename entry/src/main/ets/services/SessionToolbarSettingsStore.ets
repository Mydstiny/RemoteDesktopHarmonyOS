/**
 * Keeps the 会话工具栏 values: Preferences on this device, AppStorage for the pages and components that read them
 * live, and the cloud for the keys that follow the user (button names, the phone/Pad rail, the buttons).
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { CloudStore } from './CloudStore';
import {
  SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY, SessionWindowChromeModeStore, encodeSessionWindowChromeMode
} from './SessionWindowChromeModeStore';
import {
  SESSION_PC_EDGE_DWELL_KEY, SESSION_PC_HANDLE_KEY, SESSION_PC_PICKER_SHORTCUT_KEY, SESSION_RAIL_AUTO_COLLAPSE_KEY,
  SESSION_RAIL_DRAGGED_SIDE_KEY, SESSION_RAIL_HANDLE_KEY, SESSION_RAIL_SIDE_KEY, SESSION_TOOLBAR_BUTTONS_KEY,
  SESSION_TOOLBAR_LABELS_KEY, SESSION_TOOLBAR_SYNCED_KEYS
} from './SessionToolbarSettings';

const PREFS_NAME: string = 'RemoteDesktopAppPrefs';
const STRING_KEYS: string[] = [
  SESSION_TOOLBAR_LABELS_KEY, SESSION_RAIL_SIDE_KEY, SESSION_RAIL_HANDLE_KEY, SESSION_TOOLBAR_BUTTONS_KEY,
  SESSION_RAIL_DRAGGED_SIDE_KEY, SESSION_PC_EDGE_DWELL_KEY, SESSION_PC_HANDLE_KEY, SESSION_PC_PICKER_SHORTCUT_KEY
];

export class SessionToolbarSettingsStore {
  private static instance: SessionToolbarSettingsStore | null = null;
  private loaded: boolean = false;

  static getInstance(): SessionToolbarSettingsStore {
    if (SessionToolbarSettingsStore.instance === null) {
      SessionToolbarSettingsStore.instance = new SessionToolbarSettingsStore();
    }
    return SessionToolbarSettingsStore.instance;
  }

  /** Puts the saved values into AppStorage once per process, before any session reads them. */
  ensureLoaded(context: common.Context): void {
    if (this.loaded) { return; }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      for (let i: number = 0; i < STRING_KEYS.length; i++) {
        const raw = prefs.getSync(STRING_KEYS[i], '');
        AppStorage.setOrCreate<string>(STRING_KEYS[i], typeof raw === 'string' ? raw : '');
      }
      const seconds = prefs.getSync(SESSION_RAIL_AUTO_COLLAPSE_KEY, 0);
      AppStorage.setOrCreate<number>(SESSION_RAIL_AUTO_COLLAPSE_KEY, typeof seconds === 'number' ? seconds : 0);
      // The PC window default, so summaries and open windows read it without asking Preferences again.
      const windowStore: SessionWindowChromeModeStore = SessionWindowChromeModeStore.getInstance();
      AppStorage.setOrCreate<string>(SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY,
        encodeSessionWindowChromeMode(windowStore.readDefault(context)));
      this.loaded = true;
    } catch (_error) {
      // AppStorage keeps whatever it has; the components fall back to the defaults.
    }
  }

  readString(key: string): string {
    return AppStorage.get<string>(key) ?? '';
  }

  readNumber(key: string): number {
    return AppStorage.get<number>(key) ?? 0;
  }

  /** Saves on this device and, for the keys that follow the user, in the cloud. False when this device's save failed. */
  write(context: common.Context, key: string, value: string | number): boolean {
    if (typeof value === 'number') {
      AppStorage.setOrCreate<number>(key, value);
    } else {
      AppStorage.setOrCreate<string>(key, value);
    }
    let saved: boolean = false;
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
      saved = true;
    } catch (_error) {
      saved = false;
    }
    if (SESSION_TOOLBAR_SYNCED_KEYS.indexOf(key) >= 0) {
      try { CloudStore.getInstance().upsertUserSetting(key, value); } catch (_error) {}
    }
    return saved;
  }
}
