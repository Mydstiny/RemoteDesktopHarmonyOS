/**
 * I18nLocaleMatcher.ets — Pure BCP-47 locale normalization & fallback matcher.
 *
 * Resolution rules (D6):
 *  - Explicit registered locale preference -> exact registered LocaleCode.
 *  - 'system' (or invalid preference) -> longest prefix match against locales.manifest.json
 *    (zh-Hans/zh-CN/zh-SG & zh-Hant/zh-TW/zh-HK -> zh-CN until dedicated zh-Hant pack ships;
 *     en* -> en-US; all other unsupported system languages -> defaultFallbackLocale = en-US).
 */
import {
  I18N_DEFAULT_FALLBACK_LOCALE,
  I18N_SOURCE_LOCALE,
  I18N_SUPPORTED_LOCALES
} from './I18nManifest.generated';
import { LANGUAGE_PREF_SYSTEM, LanguagePreference, LocaleCode, LocaleDescriptor } from './I18nTypes';

export function normalizeBcp47Tag(raw: string): string {
  const trimmed: string = raw.trim();
  if (trimmed.length === 0) {
    return '';
  }
  return trimmed.replace(/_/g, '-');
}

export function findLocaleDescriptor(code: string,
  locales: LocaleDescriptor[] = I18N_SUPPORTED_LOCALES): LocaleDescriptor | null {
  const normalized: string = normalizeBcp47Tag(code).toLowerCase();
  if (normalized.length === 0) {
    return null;
  }
  for (let i: number = 0; i < locales.length; i++) {
    if (locales[i].code.toLowerCase() === normalized) {
      return locales[i];
    }
  }
  return null;
}

export function isSupportedPreference(pref: string,
  locales: LocaleDescriptor[] = I18N_SUPPORTED_LOCALES): boolean {
  if (pref === LANGUAGE_PREF_SYSTEM) {
    return true;
  }
  return findLocaleDescriptor(pref, locales) !== null;
}

export function sanitizeLanguagePreference(raw: string,
  locales: LocaleDescriptor[] = I18N_SUPPORTED_LOCALES): LanguagePreference {
  const trimmed: string = raw.trim();
  if (trimmed.length === 0 || trimmed === LANGUAGE_PREF_SYSTEM) {
    return LANGUAGE_PREF_SYSTEM;
  }
  const matched: LocaleDescriptor | null = findLocaleDescriptor(trimmed, locales);
  return matched !== null ? matched.code : LANGUAGE_PREF_SYSTEM;
}

export function matchSystemLanguage(systemLang: string,
  locales: LocaleDescriptor[] = I18N_SUPPORTED_LOCALES,
  defaultFallback: LocaleCode = I18N_DEFAULT_FALLBACK_LOCALE): LocaleCode {
  const normalized: string = normalizeBcp47Tag(systemLang).toLowerCase();
  if (normalized.length === 0) {
    return defaultFallback;
  }
  let bestCode: LocaleCode = '';
  let bestLen: number = -1;
  for (let i: number = 0; i < locales.length; i++) {
    const desc: LocaleDescriptor = locales[i];
    if (desc.code.toLowerCase() === normalized) {
      return desc.code;
    }
    for (let j: number = 0; j < desc.matchPrefixes.length; j++) {
      const prefix: string = normalizeBcp47Tag(desc.matchPrefixes[j]).toLowerCase();
      if (prefix.length === 0) {
        continue;
      }
      const exactOrSegment: boolean = normalized === prefix ||
        normalized.startsWith(prefix + '-');
      if (exactOrSegment && prefix.length > bestLen) {
        bestLen = prefix.length;
        bestCode = desc.code;
      }
    }
  }
  return bestCode.length > 0 ? bestCode : defaultFallback;
}

export function resolveEffectiveLocale(pref: LanguagePreference, systemLang: string,
  locales: LocaleDescriptor[] = I18N_SUPPORTED_LOCALES,
  defaultFallback: LocaleCode = I18N_DEFAULT_FALLBACK_LOCALE): LocaleCode {
  const safePref: LanguagePreference = sanitizeLanguagePreference(pref, locales);
  if (safePref !== LANGUAGE_PREF_SYSTEM) {
    return safePref;
  }
  return matchSystemLanguage(systemLang, locales, defaultFallback);
}

export function buildFallbackChain(code: LocaleCode,
  locales: LocaleDescriptor[] = I18N_SUPPORTED_LOCALES): LocaleCode[] {
  const chain: LocaleCode[] = [];
  const pushUnique = (item: LocaleCode): void => {
    if (item.length > 0 && chain.indexOf(item) < 0) {
      chain.push(item);
    }
  };
  const desc: LocaleDescriptor | null = findLocaleDescriptor(code, locales);
  pushUnique(desc !== null ? desc.code : code);
  if (desc !== null) {
    for (let i: number = 0; i < desc.fallbackChain.length; i++) {
      pushUnique(desc.fallbackChain[i]);
    }
  }
  pushUnique(I18N_DEFAULT_FALLBACK_LOCALE);
  pushUnique(I18N_SOURCE_LOCALE);
  return chain;
}
