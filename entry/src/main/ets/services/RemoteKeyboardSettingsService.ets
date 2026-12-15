import { RemotePreferencePort, RemotePreferenceScalar, writeRemoteKeyboardPreferences } from './RemoteKeyboardPreferencesTransaction';
import { LOCAL_KEYBOARD_KIND_STORAGE_KEY, normalizeLocalKeyboardPreference } from './RemotePhysicalKeyboardPolicy';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { settings } from '@kit.BasicServicesKit';
import { inputMethod, InputMethodSubtype } from '@kit.IMEKit';
import {
  DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE,
  normalizeRemoteSoftModifierTapMode,
  REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY
} from './RemoteSoftKeyboardInputPolicy';
import {
  normalizeRemoteSoftKeyboardLayoutId,
  normalizeRemoteSoftKeyboardScale,
  REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY,
  REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY,
  RemoteSoftKeyboardDeviceClass,
  remoteSoftKeyboardFloatingKey,
  remoteSoftKeyboardLayoutKey,
  remoteSoftKeyboardScaleKey
} from './RemoteSoftKeyboardLayout';
import {
  defaultRemoteKeyboardBehavior, freshRemoteKeyboardBehavior, RemoteKeyboardAutoOpenPolicy, RemoteKeyboardBehavior,
  RemoteKeyboardInputIntent,
  normalizeRemoteKeyboardAutoOpenPolicy, normalizeRemoteKeyboardInputIntent,
  normalizeRemoteKeyboardPlacement, normalizeRemoteKeyboardGap,
  REMOTE_KEYBOARD_BEHAVIOR_VERSION_KEY, REMOTE_KEYBOARD_AUTO_OPEN_POLICY_KEY,
  REMOTE_KEYBOARD_INPUT_INTENT_KEY, REMOTE_KEYBOARD_AVOIDANCE_ENABLED_KEY,
  REMOTE_KEYBOARD_PLACEMENT_KEY, REMOTE_KEYBOARD_GAP_KEY, REMOTE_KEYBOARD_SCREEN_AVOIDANCE_ASKED_KEY
} from './RemoteTextInputPolicy';
import {
  decodeRemoteCustomShortcuts,
  encodeRemoteCustomShortcuts,
  RemoteCustomShortcut,
  REMOTE_CUSTOM_SHORTCUT_STORAGE_KEY
} from './RemoteCustomShortcutPolicy';
import {
  defaultRemoteKeyboardPreferences,
  normalizeRemoteKeyboardPreferences,
  normalizeRemoteShortcutPlatform,
  RemoteKeyboardPreferences,
  RemoteShortcutPlatform,
  REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY,
  REMOTE_KEYBOARD_AUTO_OPEN_ON_REMOTE_CLICK_KEY,
  REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY,
  REMOTE_KEYBOARD_PREFERENCES_NAME,
  REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY,
  REMOTE_KEYBOARD_SIMPLE_MODE_KEY
} from './RemoteKeyboardSettingsPolicy';
import {
  decodeHarmonyShortcutBlockingPreferences,
  disabledHarmonyShortcutBlockingPreferences,
  encodeHarmonyShortcutBlockingPreferences,
  HarmonyShortcutBlockingPreferences,
  HarmonyShortcutDeviceClass,
  HarmonyShortcutProtocol,
  HarmonyShortcutStorageTransactionPort,
  HARMONY_VOLUME_KEY_FORWARD_DEFAULT,
  HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY,
  mutateHarmonyShortcutBlockingPreferences,
  readHarmonyShortcutBlockingPreferences,
  HARMONY_SHORTCUT_BLOCKING_STORAGE_KEY
} from './HarmonyShortcutBlockingPolicy';

export interface RemoteSystemInputMethodInfo {
  bundleName: string;
  inputMethodId: string;
  label: string;
  current: boolean;
  enabled: boolean;
  subtypeSummary: string;
}
export interface RemoteSystemInputMethodSnapshot {
  available: boolean;
  currentLabel: string;
  currentSubtype: string;
  methods: Array<RemoteSystemInputMethodInfo>;
  error: string;
}

function inputMethodKey(method: inputMethod.InputMethodProperty): string {
  return method.name + ':' + method.id;
}

function inputMethodLabel(method: inputMethod.InputMethodProperty): string {
  const label: string = method.label ?? '';
  return label.trim().length > 0 ? label.trim() : method.name;
}

function subtypeLabel(subtype: InputMethodSubtype): string {
  const label: string = subtype.label ?? '';
  if (label.trim().length > 0) { return label.trim(); }
  if (subtype.locale.trim().length > 0) { return subtype.locale.trim(); }
  if (subtype.language.trim().length > 0) { return subtype.language.trim(); }
  return subtype.name;
}

function emptySystemSnapshot(error: string = ''): RemoteSystemInputMethodSnapshot {
  return {
    available: false,
    currentLabel: '',
    currentSubtype: '',
    methods: [],
    error
  };
}

class HarmonyShortcutPreferencesPort implements HarmonyShortcutStorageTransactionPort {
  private readonly values: preferences.Preferences;

  constructor(values: preferences.Preferences) {
    this.values = values;
  }

  has(key: string): boolean { return this.values.hasSync(key); }

  get(key: string, fallback: string): string {
    return this.values.getSync(key, fallback) as string;
  }

  put(key: string, value: string): void { this.values.putSync(key, value); }

  delete(key: string): void { this.values.deleteSync(key); }

  flush(): void { this.values.flushSync(); }

  publish(key: string, value: string): void {
    AppStorage.setOrCreate<string>(key, value);
  }
}

class RemoteKeyboardPreferencesPort implements RemotePreferencePort {
  private readonly prefs: preferences.Preferences;
  constructor(prefs: preferences.Preferences) { this.prefs = prefs; }
  has(key: string): boolean { return this.prefs.hasSync(key); }
  get(key: string): RemotePreferenceScalar { return this.prefs.getSync(key, '') as RemotePreferenceScalar; }
  put(key: string, value: RemotePreferenceScalar): void { this.prefs.putSync(key, value); }
  delete(key: string): void { this.prefs.deleteSync(key); }
  flush(): void { this.prefs.flushSync(); }
}

export class RemoteKeyboardSettingsService {
  private static instance: RemoteKeyboardSettingsService | null = null;
  private appContext: common.Context | null = null;
  private lastPreferences: RemoteKeyboardPreferences | null = null;
  private preferencesReadFailed: boolean = false;
  private futurePreferencesVersion: boolean = false;
  private preferencesWriteFault: boolean = false;

  private copyPreferences(values: RemoteKeyboardPreferences): RemoteKeyboardPreferences {
    return normalizeRemoteKeyboardPreferences(values.shortcutPlatform, values.simpleKeyboardEnabled,
      values.functionKeysVisible, values.closePanelAfterShortcut, values.behavior);
  }

  static getInstance(): RemoteKeyboardSettingsService {
    if (RemoteKeyboardSettingsService.instance === null) {
      RemoteKeyboardSettingsService.instance = new RemoteKeyboardSettingsService();
    }
    return RemoteKeyboardSettingsService.instance;
  }

  init(context: common.Context): RemoteKeyboardPreferences {
    this.appContext = context;
    const values: RemoteKeyboardPreferences = this.loadPreferences(context);
    this.publish(values);
    const harmonyShortcutBlocking: HarmonyShortcutBlockingPreferences | null =
      this.tryLoadHarmonyShortcutBlocking(context);
    if (harmonyShortcutBlocking !== null) {
      this.publishHarmonyShortcutBlocking(harmonyShortcutBlocking);
    }
    this.loadVolumeKeyForward(context);
    this.loadLocalKeyboardPreference(context);
    this.loadSoftKeyboardPreferences(context);
    this.applySimpleKeyboardMode(values.simpleKeyboardEnabled);
    return values;
  }

  /** Local keyboard kind ('auto' | 'pc' | 'mac'); published to AppStorage. */
  loadLocalKeyboardPreference(context?: common.Context): string {
    const activeContext: common.Context | null = context ?? this.appContext;
    let value: string = AppStorage.get<string>(LOCAL_KEYBOARD_KIND_STORAGE_KEY) ?? 'auto';
    if (activeContext !== null) {
      try {
        const prefs: preferences.Preferences = preferences.getPreferencesSync(
          activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
        value = prefs.getSync(LOCAL_KEYBOARD_KIND_STORAGE_KEY, 'auto') as string;
      } catch (_error) { /* keep the runtime value */ }
    }
    const normalized: string = normalizeLocalKeyboardPreference(value);
    AppStorage.setOrCreate<string>(LOCAL_KEYBOARD_KIND_STORAGE_KEY, normalized);
    return normalized;
  }

  saveLocalKeyboardPreference(value: string, context?: common.Context): boolean {
    const normalized: string = normalizeLocalKeyboardPreference(value);
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return false; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      prefs.putSync(LOCAL_KEYBOARD_KIND_STORAGE_KEY, normalized);
      prefs.flushSync();
    } catch (_error) {
      return false;
    }
    AppStorage.setOrCreate<string>(LOCAL_KEYBOARD_KIND_STORAGE_KEY, normalized);
    return true;
  }

  /** Volume and media keys go to the remote (off by default: they control this device); published to AppStorage. */
  loadVolumeKeyForward(context?: common.Context): boolean {
    const activeContext: common.Context | null = context ?? this.appContext;
    let enabled: boolean = AppStorage.get<boolean>(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY) ??
      HARMONY_VOLUME_KEY_FORWARD_DEFAULT;
    if (activeContext !== null) {
      try {
        const prefs: preferences.Preferences = preferences.getPreferencesSync(
          activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
        enabled = prefs.getSync(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY, HARMONY_VOLUME_KEY_FORWARD_DEFAULT) === true;
      } catch (_error) {
        // Keep the runtime value.
      }
    }
    AppStorage.setOrCreate<boolean>(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY, enabled);
    return enabled;
  }

  saveVolumeKeyForward(enabled: boolean, context?: common.Context): boolean {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return false; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      prefs.putSync(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY, enabled);
      prefs.flushSync();
    } catch (_error) {
      return false;
    }
    AppStorage.setOrCreate<boolean>(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY, enabled);
    return true;
  }

  loadHarmonyShortcutBlocking(
    context?: common.Context
  ): HarmonyShortcutBlockingPreferences {
    const loaded: HarmonyShortcutBlockingPreferences | null =
      this.tryLoadHarmonyShortcutBlocking(context);
    if (loaded !== null) { return loaded; }
    const runtimeEncoded: string | undefined =
      AppStorage.get<string>(HARMONY_SHORTCUT_BLOCKING_STORAGE_KEY);
    return runtimeEncoded === undefined ? disabledHarmonyShortcutBlockingPreferences() :
      decodeHarmonyShortcutBlockingPreferences(runtimeEncoded);
  }

  private tryLoadHarmonyShortcutBlocking(
    context?: common.Context
  ): HarmonyShortcutBlockingPreferences | null {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return null; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      return readHarmonyShortcutBlockingPreferences(
        new HarmonyShortcutPreferencesPort(prefs));
    } catch (_error) {
      return null;
    }
  }

  setHarmonyShortcutBlockingPreference(
    deviceClass: HarmonyShortcutDeviceClass,
    protocol: HarmonyShortcutProtocol,
    enabled: boolean,
    context?: common.Context
  ): HarmonyShortcutBlockingPreferences | null {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return null; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      return mutateHarmonyShortcutBlockingPreferences(
        new HarmonyShortcutPreferencesPort(prefs), deviceClass, protocol, enabled);
    } catch (_error) {
      return null;
    }
  }

  setHarmonyShortcutDeviceBlocking(
    deviceClass: HarmonyShortcutDeviceClass,
    enabled: boolean,
    context?: common.Context
  ): HarmonyShortcutBlockingPreferences | null {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return null; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      return mutateHarmonyShortcutBlockingPreferences(
        new HarmonyShortcutPreferencesPort(prefs), deviceClass, null, enabled);
    } catch (_error) {
      return null;
    }
  }

  loadPreferences(context?: common.Context): RemoteKeyboardPreferences {
    const defaults: RemoteKeyboardPreferences = defaultRemoteKeyboardPreferences();
    if (this.preferencesWriteFault) { this.preferencesReadFailed = true; return this.copyPreferences(this.lastPreferences ?? defaults); }
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return defaults; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      // The old click switch is read only to migrate a device that never saved a behavior version.
      const legacyClick: boolean = prefs.getSync(REMOTE_KEYBOARD_AUTO_OPEN_ON_REMOTE_CLICK_KEY, false) === true;
      const version: number = prefs.getSync(REMOTE_KEYBOARD_BEHAVIOR_VERSION_KEY, 0) as number;
      this.futurePreferencesVersion = version !== 0 && version !== 1;
      // No version and no old switch: never saved here, so the current default applies instead of an old choice.
      const behavior: RemoteKeyboardBehavior = version === 0 ?
        (prefs.hasSync(REMOTE_KEYBOARD_AUTO_OPEN_ON_REMOTE_CLICK_KEY) ?
          defaultRemoteKeyboardBehavior(legacyClick) : freshRemoteKeyboardBehavior()) : {
        version: 1,
        autoOpenPolicy: version === 1 ? normalizeRemoteKeyboardAutoOpenPolicy(
          prefs.getSync(REMOTE_KEYBOARD_AUTO_OPEN_POLICY_KEY, 'off') as string) : 'off',
        inputIntent: normalizeRemoteKeyboardInputIntent(prefs.getSync(REMOTE_KEYBOARD_INPUT_INTENT_KEY,
          'automatic') as string),
        avoidanceEnabled: prefs.getSync(REMOTE_KEYBOARD_AVOIDANCE_ENABLED_KEY, true) === true,
        placement: normalizeRemoteKeyboardPlacement(prefs.getSync(REMOTE_KEYBOARD_PLACEMENT_KEY,
          'nearKeyboard') as string),
        gapVp: normalizeRemoteKeyboardGap(prefs.getSync(REMOTE_KEYBOARD_GAP_KEY, 16) as number)
      };
      const loaded: RemoteKeyboardPreferences = normalizeRemoteKeyboardPreferences(
        prefs.getSync(REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY,
          defaults.shortcutPlatform) as string,
        prefs.getSync(REMOTE_KEYBOARD_SIMPLE_MODE_KEY,
          defaults.simpleKeyboardEnabled) as boolean,
        prefs.getSync(REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY,
          defaults.functionKeysVisible) as boolean,
        prefs.getSync(REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY,
          defaults.closePanelAfterShortcut) as boolean,
        behavior
      );
      this.lastPreferences = this.copyPreferences(loaded);
      this.preferencesReadFailed = false;
      return loaded;
    } catch (_error) {
      this.preferencesReadFailed = true;
      return this.copyPreferences(this.lastPreferences ?? defaults);
    }
  }

  /**
   * 屏幕避让 alone: whether a keyboard (the system IME or a Windows/Mac soft keyboard) moves the remote picture.
   * Every other keyboard preference is kept.
   */
  saveScreenAvoidance(enabled: boolean, context?: common.Context): boolean {
    const current: RemoteKeyboardPreferences = this.loadPreferences(context);
    if (this.preferencesReadFailed || this.futurePreferencesVersion) { return false; }
    const behavior: RemoteKeyboardBehavior = current.behavior ??
      defaultRemoteKeyboardBehavior();
    current.behavior = { version: behavior.version, autoOpenPolicy: behavior.autoOpenPolicy,
      inputIntent: behavior.inputIntent, avoidanceEnabled: enabled, placement: behavior.placement, gapVp: behavior.gapVp };
    return this.savePreferences(current, context);
  }

  saveAutoOpenPolicy(policy: RemoteKeyboardAutoOpenPolicy, context?: common.Context): boolean {
    const current: RemoteKeyboardPreferences = this.loadPreferences(context);
    if (this.preferencesReadFailed || this.futurePreferencesVersion) { return false; }
    const behavior: RemoteKeyboardBehavior = current.behavior ??
      defaultRemoteKeyboardBehavior();
    current.behavior = { version: behavior.version, autoOpenPolicy: policy, inputIntent: behavior.inputIntent,
      avoidanceEnabled: behavior.avoidanceEnabled, placement: behavior.placement, gapVp: behavior.gapVp };
    return this.savePreferences(current, context);
  }

  /** Device-local one-time flags and the keyboard used last; none of them is part of the saved preferences. */
  deviceValue(key: string, fallback: string | boolean, context?: common.Context): string | boolean {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return fallback; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      return prefs.getSync(key, fallback) as string | boolean;
    } catch (_error) { return fallback; }
  }

  saveDeviceValue(key: string, value: string | boolean, context?: common.Context): void {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
    } catch (_error) { /* read back as the fallback next time */ }
  }

  /** 键盘 alone (自动 / 虚拟键盘 / 实体键盘), chosen apart from the pointer; every other preference is kept. */
  saveInputIntent(intent: RemoteKeyboardInputIntent, context?: common.Context): boolean {
    const current: RemoteKeyboardPreferences = this.loadPreferences(context);
    if (this.preferencesReadFailed || this.futurePreferencesVersion) { return false; }
    const behavior: RemoteKeyboardBehavior = current.behavior ??
      defaultRemoteKeyboardBehavior();
    current.behavior = { version: behavior.version, autoOpenPolicy: behavior.autoOpenPolicy,
      inputIntent: normalizeRemoteKeyboardInputIntent(intent), avoidanceEnabled: behavior.avoidanceEnabled,
      placement: behavior.placement, gapVp: behavior.gapVp };
    return this.savePreferences(current, context);
  }

  /** Whether the one-time 屏幕避让 question was already asked on this device. Unreadable counts as asked. */
  screenAvoidanceAsked(context?: common.Context): boolean {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return true; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      return prefs.getSync(REMOTE_KEYBOARD_SCREEN_AVOIDANCE_ASKED_KEY, false) === true;
    } catch (_error) { return true; }
  }

  markScreenAvoidanceAsked(context?: common.Context): void {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      prefs.putSync(REMOTE_KEYBOARD_SCREEN_AVOIDANCE_ASKED_KEY, true);
      prefs.flushSync();
    } catch (_error) { /* asked again next time */ }
  }

  savePreferences(values: RemoteKeyboardPreferences,
    context?: common.Context): boolean {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return false; }
    const current: RemoteKeyboardPreferences = this.loadPreferences(activeContext);
    if (this.preferencesReadFailed || this.futurePreferencesVersion) { return false; }
    const suppliedBehavior: RemoteKeyboardBehavior | undefined = values.behavior ?? current.behavior;
    const normalized: RemoteKeyboardPreferences = normalizeRemoteKeyboardPreferences(
      values.shortcutPlatform,
      values.simpleKeyboardEnabled,
      values.functionKeysVisible,
      values.closePanelAfterShortcut,
      suppliedBehavior
    );
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      const behavior: RemoteKeyboardBehavior = normalized.behavior ?? defaultRemoteKeyboardBehavior();
      const result = writeRemoteKeyboardPreferences(new RemoteKeyboardPreferencesPort(prefs), [
        { key: REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY, value: normalized.shortcutPlatform },
        { key: REMOTE_KEYBOARD_SIMPLE_MODE_KEY, value: normalized.simpleKeyboardEnabled },
        { key: REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY, value: normalized.functionKeysVisible },
        { key: REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY, value: normalized.closePanelAfterShortcut },
        { key: REMOTE_KEYBOARD_AUTO_OPEN_POLICY_KEY, value: behavior.autoOpenPolicy },
        { key: REMOTE_KEYBOARD_INPUT_INTENT_KEY, value: behavior.inputIntent },
        { key: REMOTE_KEYBOARD_AVOIDANCE_ENABLED_KEY, value: behavior.avoidanceEnabled },
        { key: REMOTE_KEYBOARD_PLACEMENT_KEY, value: behavior.placement },
        { key: REMOTE_KEYBOARD_GAP_KEY, value: behavior.gapVp },
        { key: REMOTE_KEYBOARD_BEHAVIOR_VERSION_KEY, value: 1 }
      ]);
      if (!result.ok) { this.preferencesWriteFault = !result.rollbackSucceeded; return false; }
      this.publish(normalized);
      this.lastPreferences = this.copyPreferences(normalized);
      this.applySimpleKeyboardMode(normalized.simpleKeyboardEnabled);
      return true;
    } catch (_error) {
      return false;
    }
  }

  saveShortcutPlatform(platform: RemoteShortcutPlatform,
    context?: common.Context): boolean {
    const current: RemoteKeyboardPreferences = this.loadPreferences(context);
    current.shortcutPlatform = normalizeRemoteShortcutPlatform(platform);
    return this.savePreferences(current, context);
  }

  /** Windows 软键盘：每类设备的配列、浮动与缩放，以及画面上移开关；published to AppStorage. */
  loadSoftKeyboardPreferences(context?: common.Context): void {
    const activeContext: common.Context | null = context ?? this.appContext;
    let prefs: preferences.Preferences | null = null;
    if (activeContext !== null) {
      try {
        prefs = preferences.getPreferencesSync(activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      } catch (_error) { prefs = null; }
    }
    const classes: Array<RemoteSoftKeyboardDeviceClass> = ['phone', 'pad', 'pc'];
    for (const deviceClass of classes) {
      const layoutKey: string = remoteSoftKeyboardLayoutKey(deviceClass);
      const macLayoutKey: string = remoteSoftKeyboardLayoutKey(deviceClass, 'mac');
      let macLayout: string = AppStorage.get<string>(macLayoutKey) ?? 'mac';
      const floatingKey: string = remoteSoftKeyboardFloatingKey(deviceClass);
      const scaleKey: string = remoteSoftKeyboardScaleKey(deviceClass);
      let layout: string = AppStorage.get<string>(layoutKey) ?? '65f';
      let floating: boolean = AppStorage.get<boolean>(floatingKey) ?? false;
      let scale: number = AppStorage.get<number>(scaleKey) ?? 1;
      if (prefs !== null) {
        try {
          layout = prefs.getSync(layoutKey, layout) as string;
          macLayout = prefs.getSync(macLayoutKey, macLayout) as string;
          floating = prefs.getSync(floatingKey, floating) === true;
          scale = prefs.getSync(scaleKey, scale) as number;
        } catch (_error) { /* keep the runtime values */ }
      }
      AppStorage.setOrCreate<string>(layoutKey, normalizeRemoteSoftKeyboardLayoutId(layout));
      AppStorage.setOrCreate<string>(macLayoutKey, normalizeRemoteSoftKeyboardLayoutId(macLayout, 'mac'));
      AppStorage.setOrCreate<boolean>(floatingKey, floating);
      AppStorage.setOrCreate<number>(scaleKey, normalizeRemoteSoftKeyboardScale(scale));
    }
    let lift: boolean = AppStorage.get<boolean>(REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY) ?? false;
    let modifierTapMode: string = AppStorage.get<string>(REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY) ??
      DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE;
    if (prefs !== null) {
      try {
        lift = prefs.getSync(REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY, lift) === true;
        modifierTapMode = prefs.getSync(REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY, modifierTapMode) as string;
      } catch (_error) { /* keep */ }
    }
    AppStorage.setOrCreate<boolean>(REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY, lift);
    AppStorage.setOrCreate<string>(REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY,
      normalizeRemoteSoftModifierTapMode(modifierTapMode));
  }

  /** Store one soft keyboard preference; AppStorage is updated even when the write fails. */
  saveSoftKeyboardPreference(key: string, value: string | number | boolean, context?: common.Context): boolean {
    if (typeof value === 'string') { AppStorage.setOrCreate<string>(key, value); }
    else if (typeof value === 'number') { AppStorage.setOrCreate<number>(key, value); }
    else { AppStorage.setOrCreate<boolean>(key, value); }
    AppStorage.setOrCreate<number>(REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY,
      (AppStorage.get<number>(REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY) ?? 0) + 1);
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return false; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }

  loadCustomShortcuts(context?: common.Context): Array<RemoteCustomShortcut> {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return []; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      return decodeRemoteCustomShortcuts(
        prefs.getSync(REMOTE_CUSTOM_SHORTCUT_STORAGE_KEY, '') as string);
    } catch (_error) {
      return [];
    }
  }

  saveCustomShortcuts(shortcuts: Array<RemoteCustomShortcut>,
    context?: common.Context): boolean {
    const activeContext: common.Context | null = context ?? this.appContext;
    if (activeContext === null) { return false; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(
        activeContext, { name: REMOTE_KEYBOARD_PREFERENCES_NAME });
      prefs.putSync(REMOTE_CUSTOM_SHORTCUT_STORAGE_KEY,
        encodeRemoteCustomShortcuts(shortcuts));
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }

  private publish(values: RemoteKeyboardPreferences): void {
    const behavior: RemoteKeyboardBehavior = values.behavior ?? defaultRemoteKeyboardBehavior();
    AppStorage.setOrCreate<string>(REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY,
      values.shortcutPlatform);
    AppStorage.setOrCreate<boolean>(REMOTE_KEYBOARD_SIMPLE_MODE_KEY,
      values.simpleKeyboardEnabled);
    AppStorage.setOrCreate<boolean>(REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY,
      values.functionKeysVisible);
    AppStorage.setOrCreate<boolean>(REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY,
      values.closePanelAfterShortcut);
    AppStorage.setOrCreate<string>(REMOTE_KEYBOARD_AUTO_OPEN_POLICY_KEY, behavior.autoOpenPolicy);
    AppStorage.setOrCreate<string>(REMOTE_KEYBOARD_INPUT_INTENT_KEY, behavior.inputIntent);
    AppStorage.setOrCreate<boolean>(REMOTE_KEYBOARD_AVOIDANCE_ENABLED_KEY, behavior.avoidanceEnabled);
    AppStorage.setOrCreate<string>(REMOTE_KEYBOARD_PLACEMENT_KEY, behavior.placement);
    AppStorage.setOrCreate<number>(REMOTE_KEYBOARD_GAP_KEY, behavior.gapVp);
  }

  private publishHarmonyShortcutBlocking(
    values: HarmonyShortcutBlockingPreferences
  ): void {
    AppStorage.setOrCreate<string>(HARMONY_SHORTCUT_BLOCKING_STORAGE_KEY,
      encodeHarmonyShortcutBlockingPreferences(values));
  }

  private applySimpleKeyboardMode(enabled: boolean): void {
    try {
      inputMethod.setSimpleKeyboardEnabled(enabled);
    } catch (_error) {
      // Some form factors do not expose a software keyboard. The preference
      // remains valid and is applied again when a supported window attaches.
    }
  }

  async readSystemInputMethods(): Promise<RemoteSystemInputMethodSnapshot> {
    try {
      const current: inputMethod.InputMethodProperty = inputMethod.getCurrentInputMethod();
      const currentSubtype: InputMethodSubtype = inputMethod.getCurrentInputMethodSubtype();
      const setting: inputMethod.InputMethodSetting = inputMethod.getSetting();
      const enabledMethods: Array<inputMethod.InputMethodProperty> =
        await setting.getInputMethods(true);
      const allMethods: Array<inputMethod.InputMethodProperty> =
        await setting.getAllInputMethods();
      const enabledKeys: Array<string> = enabledMethods.map(
        (method: inputMethod.InputMethodProperty): string => inputMethodKey(method));
      const currentKey: string = inputMethodKey(current);
      const methods: Array<RemoteSystemInputMethodInfo> = [];
      for (let index: number = 0; index < allMethods.length; index++) {
        const method: inputMethod.InputMethodProperty = allMethods[index];
        let subtypeSummary: string = '';
        try {
          const subtypes: Array<InputMethodSubtype> =
            await setting.listInputMethodSubtype(method);
          const labels: Array<string> = subtypes.map(
            (subtype: InputMethodSubtype): string => subtypeLabel(subtype));
          subtypeSummary = labels.join(' · ');
        } catch (_error) {
          subtypeSummary = '';
        }
        methods.push({
          bundleName: method.name,
          inputMethodId: method.id,
          label: inputMethodLabel(method),
          current: inputMethodKey(method) === currentKey,
          enabled: enabledKeys.indexOf(inputMethodKey(method)) >= 0,
          subtypeSummary
        });
      }
      return {
        available: true,
        currentLabel: inputMethodLabel(current),
        currentSubtype: subtypeLabel(currentSubtype),
        methods,
        error: ''
      };
    } catch (error) {
      return emptySystemSnapshot(JSON.stringify(error));
    }
  }

  openSystemInputMethodSettings(context: common.UIAbilityContext): boolean {
    try {
      settings.openInputMethodSettings(context);
      return true;
    } catch (_error) {
      return false;
    }
  }

  openSystemInputMethodDetail(context: common.UIAbilityContext,
    method: RemoteSystemInputMethodInfo): boolean {
    if (method.bundleName.trim().length === 0 ||
      method.inputMethodId.trim().length === 0) { return false; }
    try {
      settings.openInputMethodDetail(context, method.bundleName, method.inputMethodId);
      return true;
    } catch (_error) {
      return false;
    }
  }
}
