import {
  I18N_CATALOG_PARTS, I18N_CORE_KEYS, I18N_CORE_PREFIXES,
  I18N_HOST_LIST_PART, I18N_HOST_LIST_PREFIX, I18N_REVERSE_BUCKET_COUNT
} from './I18nManifest.generated';

export function i18nCatalogPartForKey(key: string): string {
  if (I18N_CORE_KEYS.indexOf(key) >= 0) { return 'core'; }
  for (const prefix of I18N_CORE_PREFIXES) {
    if (key.startsWith(prefix)) { return 'core'; }
  }
  if (key.startsWith(I18N_HOST_LIST_PREFIX)) { return I18N_HOST_LIST_PART; }
  const dot: number = key.indexOf('.');
  const part: string = dot < 0 ? key : key.slice(0, dot);
  return part !== 'core' && part !== I18N_HOST_LIST_PART && I18N_CATALOG_PARTS.indexOf(part) >= 0 ? part : '';
}

/** FNV-1a over UTF-16 code units, matching the rawfile generator without normalizing the source text. */
export function i18nSourceReverseBucket(text: string): number {
  let hash: number = 2166136261;
  for (let index: number = 0; index < text.length; index++) {
    hash = Math.imul(hash ^ text.charCodeAt(index), 16777619);
  }
  return (hash >>> 0) % I18N_REVERSE_BUCKET_COUNT;
}
