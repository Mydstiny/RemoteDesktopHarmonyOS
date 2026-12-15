/**
 * HarmonyI18nBridge.ets — HarmonyOS NEXT (API 23 ~ API 26) lifecycle & system bridge for i18n.
 *
 * Responsibilities:
 *  - Device-local persistence in `RemoteDesktopAppPrefs` under `appLanguagePref` (D7: never cloud-synced).
 *  - Early synchronous init in both `EntryAbility.onCreate` and `RemoteSessionAbility.onCreate`
 *    (handles multiton session windows and Continuation cold-starts).
 *  - Post-`loadContent` sync with `ApplicationContext.setLanguage` (SDK requirement: after loadContent).
 *  - Persisting OS preferred language via `i18n.System.setAppPreferredLanguage` ('default' for system).
 *  - Propagating reactive revision via `AppStorage('appLocaleRevision')` so all open windows hot-refresh
 *    without interrupting live remote sessions.
 */
import { common, Configuration } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  I18N_PREF_KEY,
  I18N_STORAGE_DIRECTION_KEY,
  I18N_STORAGE_LOCALE_KEY,
  I18N_STORAGE_PREF_KEY,
  I18N_STORAGE_REVISION_KEY
} from './I18nManifest.generated';
import { resolveEffectiveLocale, sanitizeLanguagePreference } from './I18nLocaleMatcher';
import { I18nService } from './I18nService';
import { HarmonyRawfileCatalogLoader } from './HarmonyRawfileCatalogLoader';
import { LANGUAGE_PREF_SYSTEM, LanguagePreference, LocaleCode, LocaleDescriptor } from './I18nTypes';

const DOMAIN: number = 0x0018;
const TAG: string = 'HarmonyI18nBridge';
const APP_PREFS_NAME: string = 'RemoteDesktopAppPrefs';

export class HarmonyI18nBridge {
  private static initialized: boolean = false;
  /** Tracks whether ApplicationContext.setLanguage() has been invoked in this process lifetime. */
  private static appContextLanguageOverridden: boolean = false;

  /**
   * Read the true OS system language safely (API 23+ compatible).
   * Always queries `i18n.System.getSystemLanguage()` FIRST because `config.language`
   * reflects the app's overridden language once `setLanguage()` has been called.
   */
  static readSystemLanguage(config?: Configuration): string {
    try {
      const lang: string = i18n.System.getSystemLanguage();
      if (typeof lang === 'string' && lang.trim().length > 0) {
        return lang.trim();
      }
    } catch (_err) {
      // Fallback to Configuration below
    }
    if (config !== undefined && typeof config.language === 'string' && config.language.trim().length > 0) {
      return config.language.trim();
    }
    return 'zh-CN';
  }

  /** Read device-local language preference synchronously from RemoteDesktopAppPrefs. */
  static readStoredPreference(context: common.Context): LanguagePreference {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: APP_PREFS_NAME });
      const raw: string = prefs.getSync(I18N_PREF_KEY, LANGUAGE_PREF_SYSTEM) as string;
      return sanitizeLanguagePreference(typeof raw === 'string' ? raw : LANGUAGE_PREF_SYSTEM);
    } catch (_err) {
      return LANGUAGE_PREF_SYSTEM;
    }
  }

  /**
   * Call synchronously inside EntryAbility.onCreate AND RemoteSessionAbility.onCreate
   * before any page or toast resolves strings.
   */
  static initEarly(context: common.Context, config?: Configuration): LocaleCode {
    const service: I18nService = I18nService.getInstance();
    if (!HarmonyI18nBridge.initialized) {
      service.registerPartitionedLoader(new HarmonyRawfileCatalogLoader(context.getApplicationContext()));
      HarmonyI18nBridge.initialized = true;
    }
    const pref: LanguagePreference = HarmonyI18nBridge.readStoredPreference(context);
    const sysLang: string = HarmonyI18nBridge.readSystemLanguage(config);
    const resolved: LocaleCode = service.applyPreference(pref, sysLang);
    HarmonyI18nBridge.syncAppStorage(service);
    hilog.info(DOMAIN, TAG, 'initEarly pref=%{public}s sys=%{public}s resolved=%{public}s',
      pref, sysLang, resolved);
    return resolved;
  }

  /**
   * Call on the main thread AFTER `windowStage.loadContent()` succeeds.
   * Per API 26 SDK contract, `ApplicationContext.setLanguage()` must run after content loads.
   */
  static applyRuntimeLanguage(context: common.Context): void {
    const service: I18nService = I18nService.getInstance();
    const pref: LanguagePreference = service.preference();
    const desc: LocaleDescriptor = service.descriptor();
    try {
      if (pref !== LANGUAGE_PREF_SYSTEM) {
        context.getApplicationContext().setLanguage(desc.preferredLangTag);
        HarmonyI18nBridge.appContextLanguageOverridden = true;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'applyRuntimeLanguage setLanguage failed: %{public}s', JSON.stringify(err));
    }
  }

  /**
   * Persist user selection from Settings › Appearance › Language and immediately hot-refresh
   * all open windows (EntryAbility + every active RemoteSessionAbility) without disconnecting.
   */
  static setUserPreference(context: common.Context, pref: LanguagePreference): boolean {
    const safePref: LanguagePreference = sanitizeLanguagePreference(pref);
    const service: I18nService = I18nService.getInstance();
    try {
      const prefs = preferences.getPreferencesSync(context, { name: APP_PREFS_NAME });
      prefs.putSync(I18N_PREF_KEY, safePref);
      prefs.flushSync();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'failed to persist language preference: %{public}s', JSON.stringify(err));
      return false;
    }

    const sysLang: string = HarmonyI18nBridge.readSystemLanguage();
    const resolved: LocaleCode = resolveEffectiveLocale(safePref, sysLang);
    const desc: LocaleDescriptor = service.descriptor(resolved);

    // 1. Persist OS-level app preferred language for future cold starts and OS permission dialogs.
    try {
      const osTag: string = safePref === LANGUAGE_PREF_SYSTEM ? 'default' : desc.preferredLangTag;
      i18n.System.setAppPreferredLanguage(osTag);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setAppPreferredLanguage failed: %{public}s', JSON.stringify(err));
    }

    // 2. Apply to running process resourceManager ($r('app.string.*') and localized media).
    // WP-4d (P3-8): When switching back to 'system' after an explicit override in the same process,
    // attempt to clear the ApplicationContext language override ('default'); if the platform rejects
    // 'default', apply the resolved system tag and keep tracking onSystemConfigurationUpdate.
    if (safePref !== LANGUAGE_PREF_SYSTEM) {
      try {
        context.getApplicationContext().setLanguage(desc.preferredLangTag);
        HarmonyI18nBridge.appContextLanguageOverridden = true;
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'ApplicationContext.setLanguage failed: %{public}s', JSON.stringify(err));
      }
    } else if (HarmonyI18nBridge.appContextLanguageOverridden) {
      let cleared: boolean = false;
      try {
        context.getApplicationContext().setLanguage('default');
        HarmonyI18nBridge.appContextLanguageOverridden = false;
        cleared = true;
      } catch (_err) {
        cleared = false;
      }
      if (!cleared) {
        try {
          context.getApplicationContext().setLanguage(desc.preferredLangTag);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'ApplicationContext.setLanguage restore failed: %{public}s', JSON.stringify(err));
        }
      }
    }

    // 3. Switch pure in-memory catalog & bump AppStorage revision for all open windows.
    service.setActiveLocale(resolved, safePref, sysLang);
    HarmonyI18nBridge.syncAppStorage(service);
    hilog.info(DOMAIN, TAG, 'language switched pref=%{public}s resolved=%{public}s rev=%{public}d',
      safePref, resolved, service.currentRevision());
    return true;
  }

  /**
   * Call inside EntryAbility.onConfigurationUpdate AND RemoteSessionAbility.onConfigurationUpdate.
   * Only follows system language changes when preference is 'system'.
   */
  static onSystemConfigurationUpdate(context: common.Context, newConfig: Configuration): void {
    const service: I18nService = I18nService.getInstance();
    if (!HarmonyI18nBridge.initialized) {
      HarmonyI18nBridge.initEarly(context, newConfig);
      return;
    }
    if (service.preference() !== LANGUAGE_PREF_SYSTEM) {
      return;
    }
    const sysLang: string = HarmonyI18nBridge.readSystemLanguage(newConfig);
    const prev: LocaleCode = service.currentLocale();
    const resolved: LocaleCode = service.applyPreference(LANGUAGE_PREF_SYSTEM, sysLang);
    if (resolved !== prev) {
      if (HarmonyI18nBridge.appContextLanguageOverridden) {
        try {
          context.getApplicationContext().setLanguage(service.descriptor(resolved).preferredLangTag);
        } catch (_err) { /* ignore fallback error */ }
      }
      HarmonyI18nBridge.syncAppStorage(service);
      hilog.info(DOMAIN, TAG, 'system language updated %{public}s -> %{public}s', prev, resolved);
    }
  }

  private static syncAppStorage(service: I18nService): void {
    AppStorage.setOrCreate<string>(I18N_STORAGE_LOCALE_KEY, service.currentLocale());
    AppStorage.setOrCreate<string>(I18N_STORAGE_PREF_KEY, service.preference());
    AppStorage.setOrCreate<number>(I18N_STORAGE_REVISION_KEY, service.currentRevision());
    AppStorage.setOrCreate<string>(I18N_STORAGE_DIRECTION_KEY, service.direction());
  }
}
