import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  decodeSshShortcutSettings,
  defaultSshShortcutSettings,
  encodeSshShortcutSettings,
  resolveSshShortcutBindings,
  SshShortcutBindings,
  SshShortcutSettings
} from './SshShortcutPolicy';

const PREFERENCES_NAME: string = 'RemoteDesktopAppPrefs';
const SETTINGS_KEY: string = 'sshShortcutsV1';
const IME_MODE_KEY: string = 'sshImeInputMode';
/** Bumped on every change so open terminals and menus show the new keys. */
export const SSH_SHORTCUT_REVISION_KEY: string = 'sshShortcutRevision';
/** 「输入法输入」: text keys of a hardware keyboard go through the input method. */
export const SSH_IME_INPUT_MODE_KEY: string = 'sshImeInputMode';

/** This device's SSH shortcut choices. One copy for every SSH page and window of the process. */
export class SshShortcutStore {
  private static shared: SshShortcutStore = new SshShortcutStore();
  private context: common.Context | null = null;
  private current: SshShortcutSettings = defaultSshShortcutSettings();
  private resolved: SshShortcutBindings = resolveSshShortcutBindings(defaultSshShortcutSettings());

  static getInstance(): SshShortcutStore { return SshShortcutStore.shared; }

  load(context: common.Context): void {
    if (this.context !== null) { return; }
    this.context = context;
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      this.current = decodeSshShortcutSettings(prefs.getSync(SETTINGS_KEY, '') as string);
      AppStorage.setOrCreate<boolean>(SSH_IME_INPUT_MODE_KEY, prefs.getSync(IME_MODE_KEY, false) === true);
    } catch (_err) {
      this.current = defaultSshShortcutSettings();
      AppStorage.setOrCreate<boolean>(SSH_IME_INPUT_MODE_KEY, false);
    }
    this.publish();
  }

  settings(): SshShortcutSettings { return this.current; }
  bindings(): SshShortcutBindings { return this.resolved; }

  save(next: SshShortcutSettings): boolean {
    if (!this.write(SETTINGS_KEY, encodeSshShortcutSettings(next))) { return false; }
    this.current = next;
    this.publish();
    return true;
  }

  saveImeMode(enabled: boolean): void {
    AppStorage.setOrCreate<boolean>(SSH_IME_INPUT_MODE_KEY, enabled);
    this.write(IME_MODE_KEY, enabled);
  }

  private write(key: string, value: preferences.ValueType): boolean {
    if (this.context === null) { return false; }
    try {
      const prefs: preferences.Preferences =
        preferences.getPreferencesSync(this.context, { name: PREFERENCES_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
      return true;
    } catch (_err) {
      return false;
    }
  }

  private publish(): void {
    this.resolved = resolveSshShortcutBindings(this.current);
    AppStorage.setOrCreate<number>(SSH_SHORTCUT_REVISION_KEY,
      (AppStorage.get<number>(SSH_SHORTCUT_REVISION_KEY) ?? 0) + 1);
  }
}
