/** HarmonyOS rawfile reader for forward catalog parts and source-text reverse buckets. */
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { I18N_CATALOG_PARTS, I18N_REVERSE_BUCKET_COUNT } from './I18nManifest.generated';
import { findLocaleDescriptor } from './I18nLocaleMatcher';
import { parseRuntimeCatalogJson } from './I18nService';
import { I18nCatalogLoader, I18nPartitionedCatalogLoader, LocaleCode } from './I18nTypes';

const DOMAIN: number = 0x0018;
const TAG: string = 'I18nLoader';

export class HarmonyRawfileCatalogLoader implements I18nCatalogLoader, I18nPartitionedCatalogLoader {
  private readonly context: common.Context;

  constructor(context: common.Context) {
    this.context = context;
  }

  /** Explicit legacy reads reconstruct the same lexically ordered full catalog. */
  loadLocale(code: LocaleCode): Map<string, string> | null {
    if (!/^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$/.test(code)) { return null; }
    if (findLocaleDescriptor(code) === null) {
      // Developer pseudo-locale exports can still be read directly as a single JSON file.
      return this.readCatalog('i18n/' + code + '.json');
    }
    const values: Map<string, string> = new Map<string, string>();
    for (const part of I18N_CATALOG_PARTS) {
      const catalog: Map<string, string> | null = this.loadCatalogPart(code, part);
      if (catalog === null) { return null; }
      catalog.forEach((value: string, key: string): void => { values.set(key, value); });
    }
    const sorted: Map<string, string> = new Map<string, string>();
    const keys: string[] = Array.from(values.keys()).sort();
    for (const key of keys) {
      const value: string | undefined = values.get(key);
      if (value !== undefined) { sorted.set(key, value); }
    }
    return sorted;
  }

  loadCatalogPart(code: LocaleCode, part: string): Map<string, string> | null {
    if (findLocaleDescriptor(code) === null || I18N_CATALOG_PARTS.indexOf(part) < 0) { return null; }
    return this.readCatalog('i18n/parts/' + code + '/' + part + '.json');
  }

  loadSourceReverseBucket(bucket: number): Map<string, string> | null {
    if (!Number.isInteger(bucket) || bucket < 0 || bucket >= I18N_REVERSE_BUCKET_COUNT) { return null; }
    return this.readCatalog('i18n/reverse/' + bucket.toString() + '.json', true);
  }

  private readCatalog(filePath: string, reverse: boolean = false): Map<string, string> | null {
    const start: number = Date.now();
    let byteCount: number = 0;
    try {
      const bytes: Uint8Array = this.context.resourceManager.getRawFileContentSync(filePath);
      byteCount = bytes.byteLength;
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      const catalog: Map<string, string> | null = parseRuntimeCatalogJson(decoder.decodeToString(bytes), reverse);
      if (catalog === null) { throw new Error('invalid catalog encoding'); }
      hilog.info(DOMAIN, TAG, 'catalog %{public}s bytes=%{public}d elapsedMs=%{public}d',
        filePath, byteCount, Math.max(0, Date.now() - start));
      return catalog;
    } catch (_err) {
      hilog.warn(DOMAIN, TAG, 'catalog unavailable %{public}s bytes=%{public}d elapsedMs=%{public}d',
        filePath, byteCount, Math.max(0, Date.now() - start));
      return null;
    }
  }
}
