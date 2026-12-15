/**
 * I18nService.ets — Pure, runtime-agnostic i18n engine & global translation API.
 *
 * Design guarantees:
 *  - Zero @kit.* imports: identical behavior in HarmonyOS ArkTS runtime, Worker,
 *    ohosTest, and Node.js host test suites.
 *  - Strict ArkTS compliant: no `any`, no untyped index signatures.
 *  - Lazy per-locale catalog loading with full fallback chain.
 *  - Supports named placeholders `{name}`, CLDR plurals via `tp()`, locale-aware
 *    relative time / date-time / number / collation, and future RTL metadata.
 */
import {
  I18N_DEFAULT_FALLBACK_LOCALE,
  I18N_SOURCE_LOCALE,
  I18N_STORAGE_REVISION_KEY,
  I18N_SUPPORTED_LOCALES
} from './I18nManifest.generated';
import {
  buildFallbackChain,
  findLocaleDescriptor,
  resolveEffectiveLocale,
  sanitizeLanguagePreference
} from './I18nLocaleMatcher';
import { i18nCatalogPartForKey, i18nSourceReverseBucket } from './I18nCatalogLayout';
import { resolvePluralCategory } from './I18nPluralRules';
import {
  I18nCatalogLoader,
  I18nChangeListener,
  I18nDateStyle,
  I18nParam,
  I18nParams,
  I18nPartitionedCatalogLoader,
  LANGUAGE_PREF_SYSTEM,
  LanguagePreference,
  LocaleCode,
  LocaleDescriptor,
  PluralCategory,
  TextDirection
} from './I18nTypes';

export { I18N_STORAGE_REVISION_KEY };

const PLACEHOLDER_REGEX: RegExp = /\{([a-zA-Z0-9_]+)\}/g;

export function interpolateTemplate(template: string, params?: I18nParams): string {
  if (!params || params.length === 0 || template.indexOf('{') < 0) {
    return template;
  }
  const map: Map<string, string> = new Map<string, string>();
  for (let i: number = 0; i < params.length; i++) {
    map.set(params[i].key, String(params[i].value));
  }
  return template.replace(PLACEHOLDER_REGEX, (match: string, name: string): string => {
    const val: string | undefined = map.get(name);
    return val !== undefined ? val : match;
  });
}

export function parseCatalogJson(rawJson: string): Map<string, string> {
  const trimmed: string = rawJson.trim();
  if (trimmed.length === 0) { return new Map<string, string>(); }
  return flatCatalog(JSON.parse(trimmed) as Object);
}

function flatCatalog(parsed: Object): Map<string, string> {
  const map: Map<string, string> = new Map<string, string>();
  if (parsed === null || typeof parsed !== 'object') { return map; }
  const record: Record<string, Object> = parsed as Record<string, Object>;
  const keys: string[] = Object.keys(record);
  for (let i: number = 0; i < keys.length; i++) {
    const k: string = keys[i];
    const v: Object = record[k];
    if (typeof v === 'string') {
      map.set(k, v);
    }
  }
  return map;
}

/** Decode generated rawfiles. Plain catalogs remain readable for older resources and developer exports. */
export function parseRuntimeCatalogJson(rawJson: string, reverse: boolean = false): Map<string, string> | null {
  const parsed: Object = JSON.parse(rawJson) as Object;
  if (!Array.isArray(parsed)) { return flatCatalog(parsed); }
  const payload: Object[] = parsed as Object[];
  if (payload.length !== 2 || payload[0] === null || typeof payload[0] !== 'object' ||
    Array.isArray(payload[0]) || !Array.isArray(payload[1])) { return null; }
  const groups: Record<string, Object> = payload[0] as Record<string, Object>;
  const shared: Object[] = payload[1] as Object[];
  const result: Map<string, string> = new Map<string, string>();
  for (const prefix of Object.keys(groups)) {
    const chunk: Object = groups[prefix];
    if (chunk === null || typeof chunk !== 'object' || Array.isArray(chunk)) { return null; }
    const fields: Record<string, Object> = chunk as Record<string, Object>;
    for (const key of Object.keys(fields)) {
      let value: Object = fields[key];
      if (!reverse && typeof value === 'number') {
        if (!Number.isSafeInteger(value) || value < 0 || value >= shared.length) { return null; }
        value = shared[value];
      }
      if (typeof value !== 'string') { return null; }
      const expandedKey: string = reverse ? key : prefix + key;
      if (result.has(expandedKey)) { return null; }
      result.set(expandedKey, reverse ? prefix + value : value);
    }
  }
  return result;
}

export class I18nService {
  private static instance: I18nService | null = null;

  private activeLocale: LocaleCode = I18N_SOURCE_LOCALE;
  private userPref: LanguagePreference = LANGUAGE_PREF_SYSTEM;
  private lastSystemLanguage: string = I18N_SOURCE_LOCALE;
  private revision: number = 0;
  private loader: I18nCatalogLoader | null = null;
  private partitionedLoader: I18nPartitionedCatalogLoader | null = null;
  private catalogs: Map<LocaleCode, Map<string, string>> = new Map<LocaleCode, Map<string, string>>();
  private catalogParts: Map<string, Map<string, string>> = new Map<string, Map<string, string>>();
  private sourceReverseBuckets: Map<number, Map<string, string>> = new Map<number, Map<string, string>>();
  private sourceReverseIndex: Map<string, string> | null = null;
  private listeners: I18nChangeListener[] = [];

  static getInstance(): I18nService {
    if (I18nService.instance === null) {
      I18nService.instance = new I18nService();
    }
    return I18nService.instance;
  }

  /** Register a full-catalog loader, preserving its original eager fallback chain. */
  registerLoader(loader: I18nCatalogLoader): void {
    this.loader = loader;
    this.partitionedLoader = null;
    this.clearPartitionCache();
    this.ensureFallbackChainLoaded(this.activeLocale);
  }

  /** Attach the device reader without guessing a locale before the stored preference is resolved. */
  registerPartitionedLoader(loader: I18nPartitionedCatalogLoader): void {
    this.loader = null;
    this.partitionedLoader = loader;
    this.clearPartitionCache();
  }

  private clearPartitionCache(): void {
    this.catalogParts.clear();
    this.sourceReverseBuckets.clear();
    this.sourceReverseIndex = null;
  }

  /** Directly inject a pre-parsed catalog (useful for tests or custom overlays). */
  setCatalog(code: LocaleCode, entries: Map<string, string>): void {
    this.catalogs.set(code, entries);
    if (code === I18N_SOURCE_LOCALE) {
      this.sourceReverseIndex = null;
    }
  }

  /** Directly inject a raw JSON catalog string. */
  loadCatalogJson(code: LocaleCode, rawJson: string): void {
    this.setCatalog(code, parseCatalogJson(rawJson));
  }

  /** Clear cached catalogs (primarily for isolated tests). */
  resetForTest(): void {
    this.catalogs.clear();
    this.clearPartitionCache();
    this.loader = null;
    this.partitionedLoader = null;
    this.activeLocale = I18N_SOURCE_LOCALE;
    this.userPref = LANGUAGE_PREF_SYSTEM;
    this.lastSystemLanguage = I18N_SOURCE_LOCALE;
    this.revision = 0;
    this.listeners = [];
  }

  currentLocale(): LocaleCode {
    return this.activeLocale;
  }

  preference(): LanguagePreference {
    return this.userPref;
  }

  systemLanguage(): string {
    return this.lastSystemLanguage;
  }

  currentRevision(): number {
    return this.revision;
  }

  supportedLocales(): LocaleDescriptor[] {
    return I18N_SUPPORTED_LOCALES.slice();
  }

  descriptor(code?: LocaleCode): LocaleDescriptor {
    const target: LocaleCode = code !== undefined && code.length > 0 ? code : this.activeLocale;
    const found: LocaleDescriptor | null = findLocaleDescriptor(target);
    if (found !== null) {
      return found;
    }
    const fallback: LocaleDescriptor | null = findLocaleDescriptor(I18N_DEFAULT_FALLBACK_LOCALE);
    if (fallback !== null) {
      return fallback;
    }
    return I18N_SUPPORTED_LOCALES[0];
  }

  direction(): TextDirection {
    return this.descriptor().direction;
  }

  isRtl(): boolean {
    return this.direction() === 'rtl';
  }

  /** Update active locale & user preference, ensure catalogs are loaded, and notify subscribers. */
  setActiveLocale(resolved: LocaleCode, pref: LanguagePreference, systemLang?: string): number {
    if (systemLang !== undefined && systemLang.length > 0) {
      this.lastSystemLanguage = systemLang;
    }
    const safePref: LanguagePreference = sanitizeLanguagePreference(pref);
    const validDesc: LocaleDescriptor = this.descriptor(resolved);
    const changed: boolean = this.activeLocale !== validDesc.code || this.userPref !== safePref;
    this.activeLocale = validDesc.code;
    this.userPref = safePref;
    if (this.partitionedLoader === null) {
      this.ensureFallbackChainLoaded(this.activeLocale);
    } else if (!this.catalogs.has(this.activeLocale)) {
      this.ensureCatalogPartLoaded(this.activeLocale, 'core');
    }
    if (changed || this.revision === 0) {
      this.revision++;
      this.notifyListeners();
    }
    return this.revision;
  }

  /** Resolve preference + OS system language together and activate. */
  applyPreference(pref: LanguagePreference, systemLang: string): LocaleCode {
    const safePref: LanguagePreference = sanitizeLanguagePreference(pref);
    const resolved: LocaleCode = resolveEffectiveLocale(safePref, systemLang);
    this.setActiveLocale(resolved, safePref, systemLang);
    return resolved;
  }

  subscribe(listener: I18nChangeListener): () => void {
    this.listeners.push(listener);
    return (): void => {
      const idx: number = this.listeners.indexOf(listener);
      if (idx >= 0) {
        this.listeners.splice(idx, 1);
      }
    };
  }

  private notifyListeners(): void {
    const snapshot: I18nChangeListener[] = this.listeners.slice();
    for (let i: number = 0; i < snapshot.length; i++) {
      try {
        snapshot[i](this.activeLocale, this.revision);
      } catch (_err) {
        // Never allow one subscriber failure to break locale propagation.
      }
    }
  }

  private ensureLocaleLoaded(code: LocaleCode): Map<string, string> | null {
    const existing: Map<string, string> | undefined = this.catalogs.get(code);
    if (existing !== undefined) {
      return existing;
    }
    if (this.loader === null) {
      return null;
    }
    try {
      const loaded: Map<string, string> | null = this.loader.loadLocale(code);
      if (loaded !== null) {
        this.catalogs.set(code, loaded);
        return loaded;
      }
    } catch (_err) {
      // Fallback chain handles unavailable locale catalogs gracefully.
    }
    return null;
  }

  private ensureFallbackChainLoaded(code: LocaleCode): void {
    const chain: LocaleCode[] = buildFallbackChain(code);
    for (let i: number = 0; i < chain.length; i++) {
      this.ensureLocaleLoaded(chain[i]);
    }
  }

  private ensureCatalogPartLoaded(code: LocaleCode, part: string): Map<string, string> | null {
    if (this.partitionedLoader === null || part === '') { return null; }
    const cacheKey: string = code + '/' + part;
    const cached: Map<string, string> | undefined = this.catalogParts.get(cacheKey);
    if (cached !== undefined) { return cached; }
    try {
      const catalog: Map<string, string> | null = this.partitionedLoader.loadCatalogPart(code, part);
      if (catalog !== null) { this.catalogParts.set(cacheKey, catalog); }
      return catalog;
    } catch (_err) {
      // Missing resources fall back immediately. A later request can retry a failed load.
      return null;
    }
  }

  private lookupRaw(key: string): string | null {
    const chain: LocaleCode[] = buildFallbackChain(this.activeLocale);
    const part: string = this.partitionedLoader === null ? '' : i18nCatalogPartForKey(key);
    for (const code of chain) {
      // Injected maps replace the full locale, including holes that should reach the fallback locale.
      const cat: Map<string, string> | null = this.catalogs.get(code) ?? (this.partitionedLoader === null ?
        this.ensureLocaleLoaded(code) : this.ensureCatalogPartLoaded(code, part));
      if (cat !== null) {
        const val: string | undefined = cat.get(key);
        if (val !== undefined) {
          return val;
        }
      }
    }
    return null;
  }

  /**
   * Look up a localized string by semantic key, with optional `{param}` interpolation
   * and an optional inline fallback (useful when tests run without catalog hydration).
   */
  t(key: string, params?: I18nParams, fallback?: string): string {
    const raw: string | null = this.lookupRaw(key);
    const resolved: string = raw !== null ? raw : (fallback !== undefined ? fallback : key);
    return interpolateTemplate(resolved, params);
  }

  /**
   * Look up a CLDR-pluralized string under `keyPrefix.<category>` (with `.other` fallback)
   * and automatically bind `{count}` alongside any extra params.
   */
  tp(keyPrefix: string, count: number, params?: I18nParams, fallback?: string): string {
    const desc: LocaleDescriptor = this.descriptor();
    const category: PluralCategory = resolvePluralCategory(desc.pluralRuleId, count);
    const merged: I18nParam[] = [{ key: 'count', value: count }];
    if (params !== undefined) {
      for (let i: number = 0; i < params.length; i++) {
        merged.push(params[i]);
      }
    }
    const primary: string | null = this.lookupRaw(keyPrefix + '.' + category);
    if (primary !== null) {
      return interpolateTemplate(primary, merged);
    }
    if (category !== 'other') {
      const other: string | null = this.lookupRaw(keyPrefix + '.other');
      if (other !== null) {
        return interpolateTemplate(other, merged);
      }
    }
    const fb: string = fallback !== undefined ? fallback : (keyPrefix + '.other');
    return interpolateTemplate(fb, merged);
  }

  /** Localized relative time (replaces scattered hardcoded '刚刚' / '分钟前' / '小时前'). */
  formatRelativeTime(elapsedMs: number): string {
    const safeMs: number = Number.isFinite(elapsedMs) ? Math.max(0, elapsedMs) : 0;
    const minutes: number = Math.floor(safeMs / 60000);
    if (minutes < 1) {
      return this.t('common.time.just_now', undefined, '刚刚');
    }
    if (minutes < 60) {
      return this.tp('common.time.minutes_ago', minutes, undefined, '{count} 分钟前');
    }
    const hours: number = Math.floor(minutes / 60);
    if (hours < 24) {
      return this.tp('common.time.hours_ago', hours, undefined, '{count} 小时前');
    }
    const days: number = Math.floor(hours / 24);
    return this.tp('common.time.days_ago', days, undefined, '{count} 天前');
  }

  /** Locale-aware date/time formatting with graceful fallback if Intl options are restricted. */
  formatDateTime(timestampMs: number, style: I18nDateStyle = 'medium'): string {
    const date: Date = new Date(timestampMs);
    if (Number.isNaN(date.getTime())) {
      return '';
    }
    const locale: string = this.descriptor().intlLocale;
    try {
      if (style === 'time') {
        return date.toLocaleTimeString(locale);
      }
      if (style === 'short') {
        return date.toLocaleDateString(locale);
      }
      return date.toLocaleString(locale);
    } catch (_err) {
      if (style === 'time') {
        return date.toLocaleTimeString();
      }
      return date.toLocaleString();
    }
  }

  /** Locale-aware number formatting. */
  formatNumber(value: number, fractionDigits?: number): string {
    if (!Number.isFinite(value)) {
      return '0';
    }
    if (fractionDigits !== undefined) {
      return value.toFixed(fractionDigits);
    }
    try {
      return value.toLocaleString(this.descriptor().intlLocale);
    } catch (_err) {
      return value.toString();
    }
  }

  /** Locale-aware collation (replaces hardcoded `localeCompare(b, 'zh-Hans-CN')`). */
  compareStrings(a: string, b: string): number {
    try {
      return a.localeCompare(b, this.descriptor().intlLocale);
    } catch (_err) {
      return a.localeCompare(b);
    }
  }

  /**
   * Translates a source-locale (`zh-CN`) literal held in a static/module-level constant
   * via the canonical key table, so module-level tables never stay frozen in Chinese
   * after a live language switch and automatically support any future language pack.
   */
  translateSourceText(text: string): string {
    if (text === '' || this.activeLocale === I18N_SOURCE_LOCALE) {
      return text;
    }
    const key: string | undefined = this.partitionedLoader !== null && !this.catalogs.has(I18N_SOURCE_LOCALE) ?
      this.findPartitionedSourceKey(text) : this.findFullCatalogSourceKey(text);
    return key === undefined ? text : this.t(key, undefined, text);
  }

  private findPartitionedSourceKey(text: string): string | undefined {
    const bucket: number = i18nSourceReverseBucket(text);
    const cached: Map<string, string> | undefined = this.sourceReverseBuckets.get(bucket);
    if (cached !== undefined) { return cached.get(text); }
    try {
      const loaded: Map<string, string> | null | undefined = this.partitionedLoader?.loadSourceReverseBucket(bucket);
      if (loaded !== null && loaded !== undefined) {
        this.sourceReverseBuckets.set(bucket, loaded);
        return loaded.get(text);
      }
    } catch (_err) {
      // Preserve the source text while this bucket is unavailable.
    }
    return undefined;
  }

  private findFullCatalogSourceKey(text: string): string | undefined {
    if (this.sourceReverseIndex === null) {
      const idx: Map<string, string> = new Map<string, string>();
      const sourceCatalog: Map<string, string> | null = this.ensureLocaleLoaded(I18N_SOURCE_LOCALE);
      if (sourceCatalog !== null) {
        sourceCatalog.forEach((value: string, key: string): void => {
          if (!idx.has(value)) {
            idx.set(value, key);
          }
        });
      }
      this.sourceReverseIndex = idx;
    }
    return this.sourceReverseIndex.get(text);
  }
}

/**
 * Shorthand translation helper for UI and services.
 * Passing `this.i18nRevision` from an ArkUI `@Component` subscribes that element
 * to fine-grained in-place hot-refresh without unmounting XComponent/WebViews.
 */
export function t(key: string, params?: I18nParams, fallback?: string, _revision?: number): string {
  return I18nService.getInstance().t(key, params, fallback);
}

/** Shorthand pluralized translation helper for UI and services. */
export function tp(keyPrefix: string, count: number, params?: I18nParams, fallback?: string, _revision?: number): string {
  return I18nService.getInstance().tp(keyPrefix, count, params, fallback);
}

/** Translates a source-locale string stored in a module-level constant at render/read time. */
export function tr(text: string, _revision?: number): string {
  return I18nService.getInstance().translateSourceText(text);
}

/** Binds an arbitrary localized expression inside ArkUI `build()` to `this.i18nRevision`. */
export function i18nRead<T>(_revision: number, value: T): T {
  return value;
}
