import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { deviceInfo } from '@kit.BasicServicesKit';
import { CloudStore } from './CloudStore';
import { activeOwnerScopeId, subscribeActiveOwnerScopeChange } from './ActiveOwnerScopeBridge';
import { legacyPrefsMigrationEligible, markLegacyPrefsStoreMigrated } from './LegacyPrefsOwnerMigration';
import {
  cloudUserSettingIsSyncable,
  CloudUserSettingValue
} from './CloudSyncSettingsPolicy';
import {
  SSH_LEGACY_FONT_SIZE_KEY,
  SSH_LEGACY_FOREGROUND_COLOR_KEY,
  SSH_LEGACY_LINE_SPACING_KEY,
  SSH_SETTINGS_SCHEMA_VERSION,
  SSH_SETTINGS_SCHEMA_VERSION_KEY,
  SSH_SESSION_LOCALE_KEY,
  SSH_TERMINAL_FONT_SIZE_KEY,
  SSH_TERMINAL_FOREGROUND_COLOR_KEY,
  SSH_TERMINAL_LINE_SPACING_KEY,
  SshTerminalAppearance,
  defaultSshTerminalAppearance,
  hasSshTerminalAppearanceCloudSettings,
  normalizeSshSessionLocale,
  sshSessionLocalePreferenceKey,
  normalizeSshTerminalLineSpacing,
  normalizeSshTerminalFontSize,
  normalizeSshTerminalForegroundColor,
  resolveSshTerminalAppearance,
  resolveSshTerminalAppearanceFromCloudSettings,
  isValidSshTerminalFontSize,
  sshDefaultTerminalFontSizeForDevice,
  SSH_DEFAULT_TERMINAL_FONT_SIZE,
  SSH_DEFAULT_TERMINAL_FOREGROUND_COLOR,
  SSH_DEFAULT_TERMINAL_LINE_SPACING,
  SSH_FORMER_DEFAULT_FOREGROUND_COLOR,
  SSH_FORMER_DEFAULT_LINE_SPACING,
  SSH_PROMPT_AT_BOTTOM_KEY
} from './SshSettingsPolicy';

const SSH_PREFERENCES_NAME: string = 'RemoteDesktopAppPrefs';
/** Set once the former default green has been replaced by the new default; a colour chosen after that stays. */
const SSH_NEW_LOOK_APPLIED_KEY: string = 'sshTerminalNewLookV2';
const SSH_FONT_DEVICE_DEFAULT_MIGRATED_KEY: string = 'sshTerminalFontDeviceDefaultV1';

/** Owns global SSH terminal/session preferences without owning host trust data. */
export class SshSettingsService {
  private static instance: SshSettingsService;
  private values: SshTerminalAppearance = defaultSshTerminalAppearance();
  private sessionLocale: string = '';
  private context: common.Context | null = null;
  private initialized: boolean = false;
  private boundOwner: string = '';
  private scopeListenerBound: boolean = false;

  static getInstance(): SshSettingsService {
    if (!SshSettingsService.instance) {
      SshSettingsService.instance = new SshSettingsService();
    }
    return SshSettingsService.instance;
  }

  private scopedPrefKey(owner: string, baseKey: string): string {
    return baseKey + ':scope:' + owner;
  }

  init(context: common.Context): SshTerminalAppearance {
    this.context = context;
    if (!this.scopeListenerBound) {
      this.scopeListenerBound = true;
      subscribeActiveOwnerScopeChange((): void => {
        if (this.context !== null) {
          this.init(this.context);
        }
      });
    }
    const owner: string = activeOwnerScopeId();
    this.boundOwner = owner;
    try {
      const prefs = preferences.getPreferencesSync(context, { name: SSH_PREFERENCES_NAME });
      const colorKey: string = this.scopedPrefKey(owner, SSH_TERMINAL_FOREGROUND_COLOR_KEY);
      const fontKey: string = this.scopedPrefKey(owner, SSH_TERMINAL_FONT_SIZE_KEY);
      const spacingKey: string = this.scopedPrefKey(owner, SSH_TERMINAL_LINE_SPACING_KEY);
      const localeKey: string = this.scopedPrefKey(owner, SSH_SESSION_LOCALE_KEY);
      let storedPreferredColor: Object = prefs.getSync(colorKey, '') as Object;
      let storedPreferredFontSize: Object = prefs.getSync(fontKey, 0) as Object;
      let storedPreferredLineSpacing: Object = prefs.getSync(spacingKey, 0) as Object;
      let storedSessionLocale: Object = prefs.getSync(localeKey, '') as Object;
      let storedLegacyColor: Object = '';
      let storedLegacyFontSize: Object = 0;
      let storedLegacyLineSpacing: Object = 0;
      let migratedLegacyPrefs: boolean = false;
      if ((storedPreferredColor === '' && storedPreferredFontSize === 0 && storedPreferredLineSpacing === 0) &&
        legacyPrefsMigrationEligible(context, 'ssh_settings_v1', owner)) {
        storedPreferredColor = prefs.getSync(SSH_TERMINAL_FOREGROUND_COLOR_KEY, '') as Object;
        storedLegacyColor = prefs.getSync(SSH_LEGACY_FOREGROUND_COLOR_KEY, '') as Object;
        storedPreferredFontSize = prefs.getSync(SSH_TERMINAL_FONT_SIZE_KEY, 0) as Object;
        storedLegacyFontSize = prefs.getSync(SSH_LEGACY_FONT_SIZE_KEY, 0) as Object;
        storedPreferredLineSpacing = prefs.getSync(SSH_TERMINAL_LINE_SPACING_KEY, 0) as Object;
        storedLegacyLineSpacing = prefs.getSync(SSH_LEGACY_LINE_SPACING_KEY, 0) as Object;
        storedSessionLocale = prefs.getSync(SSH_SESSION_LOCALE_KEY, '') as Object;
        migratedLegacyPrefs = true;
      }
      const preferredColor: string = typeof storedPreferredColor === 'string' ? storedPreferredColor as string : '';
      const legacyColor: string = typeof storedLegacyColor === 'string' ? storedLegacyColor as string : '';
      const preferredFontSize: number = typeof storedPreferredFontSize === 'number'
        ? storedPreferredFontSize as number : 0;
      const legacyFontSize: number = typeof storedLegacyFontSize === 'number'
        ? storedLegacyFontSize as number : 0;
      const preferredLineSpacing: number = typeof storedPreferredLineSpacing === 'number'
        ? storedPreferredLineSpacing as number : 0;
      const legacyLineSpacing: number = typeof storedLegacyLineSpacing === 'number'
        ? storedLegacyLineSpacing as number : 0;
      this.values = resolveSshTerminalAppearance(
        preferredColor, legacyColor, preferredFontSize, legacyFontSize,
        preferredLineSpacing, legacyLineSpacing);
      // Read the system device type directly; UI breakpoint flags may not be set yet.
      const deviceType: string = deviceInfo.deviceType;
      const deviceFontSize: number = sshDefaultTerminalFontSizeForDevice(
        deviceType === '2in1' || deviceType === 'pc' || (AppStorage.get<boolean>('isDesktopDevice') ?? false),
        deviceType === 'tablet');
      // Never chosen by the user: use the device default instead of the PC-sized 18.
      // Earlier builds also persisted that 18 on first run, so once per device a stored 18
      // on a phone or tablet is treated as that old default and moved to the device size.
      const migratedKey: string = this.scopedPrefKey(owner, SSH_FONT_DEVICE_DEFAULT_MIGRATED_KEY);
      const migrated: boolean = (prefs.getSync(migratedKey, false) as boolean) ||
        (prefs.getSync(SSH_FONT_DEVICE_DEFAULT_MIGRATED_KEY, false) as boolean);
      if ((!isValidSshTerminalFontSize(preferredFontSize) && !isValidSshTerminalFontSize(legacyFontSize)) ||
        (!migrated && this.values.fontSize === SSH_DEFAULT_TERMINAL_FONT_SIZE)) {
        this.values.fontSize = deviceFontSize;
      }
      if (!migrated) {
        prefs.putSync(migratedKey, true);
        prefs.putSync(SSH_FONT_DEVICE_DEFAULT_MIGRATED_KEY, true);
      }
      AppStorage.setOrCreate<boolean>(SSH_PROMPT_AT_BOTTOM_KEY, prefs.getSync(SSH_PROMPT_AT_BOTTOM_KEY, false) === true);
      const newLookKey: string = this.scopedPrefKey(owner, SSH_NEW_LOOK_APPLIED_KEY);
      if (!(prefs.getSync(newLookKey, false) as boolean)) {
        if (this.values.foregroundColor.toUpperCase() === SSH_FORMER_DEFAULT_FOREGROUND_COLOR) {
          this.values.foregroundColor = SSH_DEFAULT_TERMINAL_FOREGROUND_COLOR;
        }
        if (Math.abs(this.values.lineSpacing - SSH_FORMER_DEFAULT_LINE_SPACING) < 0.001) {
          this.values.lineSpacing = SSH_DEFAULT_TERMINAL_LINE_SPACING;
        }
        prefs.putSync(newLookKey, true);
      }
      this.sessionLocale = normalizeSshSessionLocale(
        typeof storedSessionLocale === 'string' ? storedSessionLocale as string : '');
      this.writeRuntimeAndLocal(prefs);
      // D1 P2-3 / D3 P2-5: Mark legacy migration complete strictly AFTER scoped keys are persisted & flushed.
      if (migratedLegacyPrefs) {
        const verifiedColor: Object = prefs.getSync(colorKey, '') as Object;
        if (typeof verifiedColor === 'string' && verifiedColor === this.values.foregroundColor) {
          markLegacyPrefsStoreMigrated(context, 'ssh_settings_v1', owner);
        }
      }
    } catch (_e) {
      this.values = defaultSshTerminalAppearance();
      this.sessionLocale = '';
      this.writeRuntimeAndLocal(null);
    }
    this.initialized = true;
    return this.get();
  }

  get(): SshTerminalAppearance {
    return {
      foregroundColor: this.values.foregroundColor,
      fontSize: this.values.fontSize,
      lineSpacing: this.values.lineSpacing
    };
  }

  isInitialized(): boolean {
    return this.initialized;
  }

  getSshSessionLocale(hostId: string = ''): string {
    const trimmedHost: string = hostId.trim();
    if (trimmedHost.length === 0) {
      const globalKey: string = sshSessionLocalePreferenceKey('');
      const runtimeLocale: Object = AppStorage.get<string>(globalKey) as Object;
      if (typeof runtimeLocale === 'string') {
        return normalizeSshSessionLocale(runtimeLocale as string);
      }
      return this.sessionLocale;
    }
    // D3 P2-5: Scope per-host session locale by active owner to prevent cross-account bleed.
    const owner: string = activeOwnerScopeId();
    const baseKey: string = sshSessionLocalePreferenceKey(trimmedHost);
    const scopedKey: string = this.scopedPrefKey(owner, baseKey);
    const runtimeLocale: Object = AppStorage.get<string>(scopedKey) as Object;
    if (typeof runtimeLocale === 'string') {
      return normalizeSshSessionLocale(runtimeLocale as string);
    }
    try {
      const prefs = this.context === null ? null :
        preferences.getPreferencesSync(this.context, { name: SSH_PREFERENCES_NAME });
      if (prefs === null) { return ''; }
      let storedLocale: Object = prefs.getSync(scopedKey, '') as Object;
      if ((typeof storedLocale !== 'string' || (storedLocale as string) === '') &&
        this.context !== null &&
        legacyPrefsMigrationEligible(this.context, 'ssh_host_locale_v1:' + trimmedHost, owner)) {
        const legacyLocale: Object = prefs.getSync(baseKey, '') as Object;
        if (typeof legacyLocale === 'string' && (legacyLocale as string) !== '') {
          prefs.putSync(scopedKey, legacyLocale as string);
          prefs.flushSync();
          if (prefs.getSync(scopedKey, '') === legacyLocale) {
            markLegacyPrefsStoreMigrated(this.context, 'ssh_host_locale_v1:' + trimmedHost, owner);
            storedLocale = legacyLocale;
          }
        } else {
          markLegacyPrefsStoreMigrated(this.context, 'ssh_host_locale_v1:' + trimmedHost, owner);
        }
      }
      const normalized: string = normalizeSshSessionLocale(
        typeof storedLocale === 'string' ? storedLocale as string : '');
      AppStorage.setOrCreate(scopedKey, normalized);
      return normalized;
    } catch (_e) {
      return '';
    }
  }

  /** Locale is device-local because available locales are a property of the target server. */
  saveSshSessionLocale(value: string, hostId: string = ''): string {
    const normalized: string = normalizeSshSessionLocale(value);
    const trimmedHost: string = hostId.trim();
    if (trimmedHost.length === 0) {
      this.sessionLocale = normalized;
      this.writeRuntimeAndLocal(null);
      return this.sessionLocale;
    }
    const owner: string = activeOwnerScopeId();
    const scopedKey: string = this.scopedPrefKey(owner, sshSessionLocalePreferenceKey(trimmedHost));
    AppStorage.setOrCreate(scopedKey, normalized);
    try {
      const prefs = this.context === null ? null :
        preferences.getPreferencesSync(this.context, { name: SSH_PREFERENCES_NAME });
      if (prefs !== null) {
        prefs.putSync(scopedKey, normalized);
        prefs.flushSync();
      }
    } catch (_e) { /* AppStorage remains authoritative for the active process. */ }
    return normalized;
  }

  /** D3 P3-2: Clean up per-host session locale on host deletion. */
  clearHostSessionLocale(hostId: string): void {
    const trimmedHost: string = hostId.trim();
    if (trimmedHost.length === 0) { return; }
    const owner: string = activeOwnerScopeId();
    const scopedKey: string = this.scopedPrefKey(owner, sshSessionLocalePreferenceKey(trimmedHost));
    AppStorage.setOrCreate(scopedKey, '');
    try {
      const prefs = this.context === null ? null :
        preferences.getPreferencesSync(this.context, { name: SSH_PREFERENCES_NAME });
      if (prefs !== null && prefs.hasSync(scopedKey)) {
        prefs.deleteSync(scopedKey);
        prefs.flushSync();
      }
    } catch (_e) { /* best effort */ }
  }

  saveForegroundColor(value: string): string {
    this.syncValuesFromRuntime();
    this.values.foregroundColor = normalizeSshTerminalForegroundColor(value);
    this.writeRuntimeAndLocal(null);
    this.publishCloudSetting(SSH_TERMINAL_FOREGROUND_COLOR_KEY, this.values.foregroundColor);
    this.publishCloudSetting(SSH_LEGACY_FOREGROUND_COLOR_KEY, this.values.foregroundColor);
    return this.values.foregroundColor;
  }

  saveFontSize(value: number): number {
    this.syncValuesFromRuntime();
    this.values.fontSize = normalizeSshTerminalFontSize(value);
    this.writeRuntimeAndLocal(null);
    this.publishCloudSetting(SSH_TERMINAL_FONT_SIZE_KEY, this.values.fontSize);
    this.publishCloudSetting(SSH_LEGACY_FONT_SIZE_KEY, this.values.fontSize);
    return this.values.fontSize;
  }

  savePromptAtBottom(value: boolean): boolean {
    if (this.context === null) { return false; }
    try {
      const prefs = preferences.getPreferencesSync(this.context, { name: SSH_PREFERENCES_NAME });
      prefs.putSync(SSH_PROMPT_AT_BOTTOM_KEY, value);
      prefs.flushSync();
      AppStorage.setOrCreate<boolean>(SSH_PROMPT_AT_BOTTOM_KEY, value);
      return true;
    } catch (_err) {
      return false;
    }
  }

  saveLineSpacing(value: number): number {
    this.syncValuesFromRuntime();
    this.values.lineSpacing = normalizeSshTerminalLineSpacing(value);
    this.writeRuntimeAndLocal(null);
    this.publishCloudSetting(SSH_TERMINAL_LINE_SPACING_KEY, this.values.lineSpacing);
    this.publishCloudSetting(SSH_LEGACY_LINE_SPACING_KEY, this.values.lineSpacing);
    return this.values.lineSpacing;
  }

  /** Apply cloud values with the namespaced key taking precedence over legacy data. */
  applyCloudSettings(settings: Record<string, CloudUserSettingValue>): void {
    if (!hasSshTerminalAppearanceCloudSettings(settings)) { return; }
    this.syncValuesFromRuntime();
    this.values = resolveSshTerminalAppearanceFromCloudSettings(settings, this.values);
    this.writeRuntimeAndLocal(null);
  }

  /** CloudStore can apply a usersettings event before this singleton receives a UI callback. */
  private syncValuesFromRuntime(): void {
    const runtimePreferredColor: Object = AppStorage.get<string>(SSH_TERMINAL_FOREGROUND_COLOR_KEY) as Object;
    const runtimeLegacyColor: Object = AppStorage.get<string>(SSH_LEGACY_FOREGROUND_COLOR_KEY) as Object;
    const runtimePreferredFontSize: Object = AppStorage.get<number>(SSH_TERMINAL_FONT_SIZE_KEY) as Object;
    const runtimeLegacyFontSize: Object = AppStorage.get<number>(SSH_LEGACY_FONT_SIZE_KEY) as Object;
    const runtimePreferredLineSpacing: Object = AppStorage.get<number>(SSH_TERMINAL_LINE_SPACING_KEY) as Object;
    const runtimeLegacyLineSpacing: Object = AppStorage.get<number>(SSH_LEGACY_LINE_SPACING_KEY) as Object;
    this.values = resolveSshTerminalAppearance(
      typeof runtimePreferredColor === 'string' ? runtimePreferredColor as string : '',
      typeof runtimeLegacyColor === 'string' ? runtimeLegacyColor as string : '',
      typeof runtimePreferredFontSize === 'number' ? runtimePreferredFontSize as number : 0,
      typeof runtimeLegacyFontSize === 'number' ? runtimeLegacyFontSize as number : 0,
      typeof runtimePreferredLineSpacing === 'number' ? runtimePreferredLineSpacing as number : 0,
      typeof runtimeLegacyLineSpacing === 'number' ? runtimeLegacyLineSpacing as number : 0
    );
  }

  private writeRuntimeAndLocal(existingPrefs: preferences.Preferences | null): void {
    AppStorage.setOrCreate(SSH_TERMINAL_FOREGROUND_COLOR_KEY, this.values.foregroundColor);
    AppStorage.setOrCreate(SSH_TERMINAL_FONT_SIZE_KEY, this.values.fontSize);
    AppStorage.setOrCreate(SSH_TERMINAL_LINE_SPACING_KEY, this.values.lineSpacing);
    AppStorage.setOrCreate(SSH_SESSION_LOCALE_KEY, this.sessionLocale);
    // Keep aliases synchronized for older releases during the migration cycle.
    AppStorage.setOrCreate(SSH_LEGACY_FOREGROUND_COLOR_KEY, this.values.foregroundColor);
    AppStorage.setOrCreate(SSH_LEGACY_FONT_SIZE_KEY, this.values.fontSize);
    AppStorage.setOrCreate(SSH_LEGACY_LINE_SPACING_KEY, this.values.lineSpacing);
    try {
      const prefs = existingPrefs ?? (this.context === null ? null :
        preferences.getPreferencesSync(this.context, { name: SSH_PREFERENCES_NAME }));
      if (prefs === null) { return; }
      const owner: string = this.boundOwner !== '' ? this.boundOwner : activeOwnerScopeId();
      prefs.putSync(this.scopedPrefKey(owner, SSH_TERMINAL_FOREGROUND_COLOR_KEY), this.values.foregroundColor);
      prefs.putSync(this.scopedPrefKey(owner, SSH_TERMINAL_FONT_SIZE_KEY), this.values.fontSize);
      prefs.putSync(this.scopedPrefKey(owner, SSH_TERMINAL_LINE_SPACING_KEY), this.values.lineSpacing);
      prefs.putSync(this.scopedPrefKey(owner, SSH_SESSION_LOCALE_KEY), this.sessionLocale);
      prefs.putSync(SSH_SETTINGS_SCHEMA_VERSION_KEY, SSH_SETTINGS_SCHEMA_VERSION);
      prefs.flushSync();
    } catch (_e) { /* AppStorage remains usable if local persistence is unavailable. */ }
  }

  private publishCloudSetting(key: string, value: CloudUserSettingValue): void {
    if (!cloudUserSettingIsSyncable(key)) { return; }
    try {
      CloudStore.getInstance().upsertUserSetting(key, value);
    } catch (_e) { /* Cloud sync is best effort and cannot block local SSH use. */ }
  }
}
