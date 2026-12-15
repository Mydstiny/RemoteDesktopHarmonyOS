/**
 * I18nTypes.ets — Runtime-agnostic core contracts for RemoteDeskHarmonyOS i18n.
 *
 * Strictly zero @kit.* imports so pure services, policies, ArkTS unit tests, and
 * Node.js host test suites share the exact same types and engine.
 */

/** BCP-47 locale identifier registered in i18n/locales.manifest.json (e.g. 'zh-CN', 'en-US'). */
export type LocaleCode = string;

/** User language preference persisted per device: 'system' follows OS language. */
export type LanguagePreference = string;

/** Standard CLDR plural categories covering CJK, Germanic/Romance, Slavic and Arabic families. */
export type PluralCategory = 'zero' | 'one' | 'two' | 'few' | 'many' | 'other';

/** Layout direction for LTR and future RTL (Arabic/Hebrew) locales. */
export type TextDirection = 'ltr' | 'rtl';

/** Built-in plural rule family identifiers selectable from locales.manifest.json. */
export type PluralRuleId = 'none' | 'en_like' | 'fr_like' | 'slavic' | 'arabic';

/** Single named interpolation parameter (Strict ArkTS safe; avoids untyped object literals). */
export interface I18nParam {
  readonly key: string;
  readonly value: string | number;
}

/** Named interpolation parameters passed to t(key, params) and tp(keyPrefix, count, params). */
export type I18nParams = I18nParam[];

export function i18nParam(key: string, value: string | number): I18nParam {
  return { key: key, value: value };
}

/** Complete metadata for one registered locale. Adding a new language only adds one manifest entry. */
export interface LocaleDescriptor {
  readonly code: LocaleCode;
  readonly ohosQualifier: string;
  readonly preferredLangTag: string;
  readonly nativeName: string;
  readonly englishName: string;
  readonly direction: TextDirection;
  readonly fallbackChain: LocaleCode[];
  readonly pluralRuleId: PluralRuleId;
  readonly intlLocale: string;
  readonly speechLocale: string;
  readonly ttsLanguageName: string;
  readonly matchPrefixes: string[];
}

/** Pluggable catalog loader abstracting HarmonyOS rawfile vs Node/in-memory test fixtures. */
export interface I18nCatalogLoader {
  loadLocale(code: LocaleCode): Map<string, string> | null;
}

/** Scoped synchronous reads used by HarmonyOS. Full-catalog consumers use I18nCatalogLoader. */
export interface I18nPartitionedCatalogLoader {
  loadCatalogPart(code: LocaleCode, part: string): Map<string, string> | null;
  loadSourceReverseBucket(bucket: number): Map<string, string> | null;
}

/** Listener notified whenever active locale or catalog revision changes. */
export type I18nChangeListener = (locale: LocaleCode, revision: number) => void;

/** Date/time format preset supported by I18nService.formatDateTime. */
export type I18nDateStyle = 'short' | 'medium' | 'time';

export const LANGUAGE_PREF_SYSTEM: LanguagePreference = 'system';
