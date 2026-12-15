import fs from 'node:fs';
import path from 'node:path';

export const RAWFILE_CATALOG_DIRECTORY = 'entry/src/main/resources/rawfile/i18n';
export const CORE_PREFIXES = [
  'app.', 'common.', 'entry.',
  'nav_hosts.accountsessioncoordinator.', 'nav_hosts.hostaddheader.', 'nav_hosts.loginpage.'
];
// Login reuses these stable strings from the host list. Keep its fallback labels
// available without reading the large host-list catalog.
export const CORE_KEYS = [
  'nav_hosts.hostlistpage.1140ec', 'nav_hosts.hostlistpage.410d98',
  'nav_hosts.hostlistpage.6c8f4f', 'nav_hosts.hostlistpage.b74161'
];
export const HOST_LIST_PREFIX = 'nav_hosts.hostlistpage.';
export const HOST_LIST_PART = 'host_list';
export const REVERSE_BUCKET_COUNT = 64;

function sortedObject(value) {
  return Object.fromEntries(Object.keys(value).sort().map(key => [key, value[key]]));
}

export function loadLocaleBundle(localesDir, localeCode) {
  const dir = path.join(localesDir, localeCode);
  const merged = Object.create(null);
  let systemOs = {};
  const files = fs.readdirSync(dir).filter(file => file.endsWith('.json') && file !== 'release_art.json').sort();
  for (const file of files) {
    const data = JSON.parse(fs.readFileSync(path.join(dir, file), 'utf8'));
    if (file === 'system_os.json') systemOs = data;
    for (const [key, value] of Object.entries(data)) {
      if (typeof value !== 'string') throw new Error(`Non-string translation value in ${localeCode}/${file}: ${key}`);
      if (Object.hasOwn(merged, key)) throw new Error(`Duplicate translation key in ${localeCode}/${file}: ${key}`);
      merged[key] = value;
    }
  }
  return { merged: sortedObject(merged), systemOs };
}

function partForKey(key) {
  if (CORE_KEYS.includes(key) || CORE_PREFIXES.some(prefix => key.startsWith(prefix))) return 'core';
  if (key.startsWith(HOST_LIST_PREFIX)) return HOST_LIST_PART;
  const namespace = key.split('.')[0];
  if (!/^[a-z][a-z0-9_]*$/.test(namespace) || namespace === 'core' || namespace === HOST_LIST_PART) {
    throw new Error(`Invalid translation namespace: ${key}`);
  }
  return namespace;
}

function reverseBucket(text) {
  let hash = 2166136261;
  for (let index = 0; index < text.length; index++) hash = Math.imul(hash ^ text.charCodeAt(index), 16777619);
  return (hash >>> 0) % REVERSE_BUCKET_COUNT;
}

function json(value) {
  return JSON.stringify(value) + '\n';
}

const pluralSuffix = /\.(zero|one|two|few|many|other)$/;

function sharedValueGroups(localeParts) {
  const groups = new Map();
  for (const key of Object.keys(localeParts[0])) {
    if (pluralSuffix.test(key) || !localeParts.every(part => Object.hasOwn(part, key))) continue;
    const signature = JSON.stringify(localeParts.map(part => part[key]));
    if (!groups.has(signature)) groups.set(signature, []);
    groups.get(signature).push(key);
  }
  return [...groups.values()].filter(keys => keys.length > 1);
}

/**
 * Keep each key independently addressable. A part carries its own prefixes and
 * shared values, so loading or failing one part has no impact on the others.
 * Reverse entries keep the full source spelling and only shorten the target key.
 */
function encodeCatalog(record, equalityGroups, reverse = false) {
  const shared = [];
  const indexes = new Map();
  for (const keys of equalityGroups) {
    const value = record[keys[0]];
    const extraValueBytes = (keys.length - 1) * Buffer.byteLength(JSON.stringify(value));
    if (extraValueBytes <= keys.length * (String(shared.length).length + 1)) continue;
    for (const key of keys) indexes.set(key, shared.length);
    shared.push(value);
  }

  const groups = new Map();
  for (const [key, value] of Object.entries(record)) {
    const semanticKey = reverse ? value : key;
    const first = semanticKey.indexOf('.');
    const second = first < 0 ? -1 : semanticKey.indexOf('.', first + 1);
    const prefix = second < 0 ? '' : semanticKey.slice(0, second + 1);
    const suffix = semanticKey.slice(prefix.length);
    if (!groups.has(prefix)) groups.set(prefix, Object.create(null));
    groups.get(prefix)[reverse ? key : suffix] = reverse ? suffix : (indexes.get(key) ?? value);
  }
  const original = json(record);
  const packed = json([Object.fromEntries(groups), shared]);
  return Buffer.byteLength(packed) < Buffer.byteLength(original) ? packed : original;
}

export function runtimeCatalogLayout(bundles, sourceLocale) {
  const source = bundles.get(sourceLocale);
  if (!source) throw new Error(`Source locale "${sourceLocale}" is not registered`);
  const grouped = new Map();
  const partNames = new Set(['core']);
  for (const [locale, bundle] of bundles) {
    const parts = new Map();
    for (const [key, value] of Object.entries(bundle.merged)) {
      const name = partForKey(key);
      if (!parts.has(name)) parts.set(name, Object.create(null));
      parts.get(name)[key] = value;
      partNames.add(name);
    }
    grouped.set(locale, parts);
  }

  const parts = [...partNames].sort();
  const files = new Map();
  const locales = [...grouped.keys()];
  for (const name of parts) {
    const records = locales.map(locale => grouped.get(locale).get(name) ?? {});
    const equalityGroups = sharedValueGroups(records);
    for (let index = 0; index < locales.length; index++) {
      files.set('parts/' + locales[index] + '/' + name + '.json', encodeCatalog(records[index], equalityGroups));
    }
  }

  const reverse = new Map();
  for (const [key, value] of Object.entries(source.merged)) {
    if (!reverse.has(value)) reverse.set(value, key);
  }
  const buckets = Array.from({ length: REVERSE_BUCKET_COUNT }, () => Object.create(null));
  for (const [value, key] of reverse) buckets[reverseBucket(value)][value] = key;
  for (let index = 0; index < REVERSE_BUCKET_COUNT; index++) {
    files.set('reverse/' + index + '.json', encodeCatalog(buckets[index], [], true));
  }
  return { files, parts };
}

export function existingPartitionFiles(resourceDir) {
  const output = [];
  const collect = relative => {
    const absolute = path.join(resourceDir, relative);
    if (!fs.existsSync(absolute)) return;
    for (const entry of fs.readdirSync(absolute, { withFileTypes: true })) {
      const child = relative + '/' + entry.name;
      if (entry.isDirectory()) collect(child);
      else if (entry.isFile() && entry.name.endsWith('.json')) output.push(child);
    }
  };
  collect('parts');
  collect('reverse');
  return output;
}

function escapeTsString(value) {
  return "'" + String(value).replace(/\\/g, '\\\\').replace(/'/g, "\\'") + "'";
}

export function renderManifestEts(manifest, parts) {
  const lines = [
    '// AUTO-GENERATED by scripts/i18n/sync_i18n.mjs — DO NOT EDIT MANUALLY.',
    '// Source of truth: i18n/locales.manifest.json',
    "import { LocaleCode, LocaleDescriptor } from './I18nTypes';",
    '',
    `export const I18N_SOURCE_LOCALE: LocaleCode = ${escapeTsString(manifest.sourceLocale)};`,
    `export const I18N_DEFAULT_FALLBACK_LOCALE: LocaleCode = ${escapeTsString(manifest.defaultFallbackLocale)};`,
    `export const I18N_OS_BASE_LOCALE: LocaleCode = ${escapeTsString(manifest.osBaseLocale)};`,
    "export const I18N_PREF_KEY: string = 'appLanguagePref';",
    "export const I18N_STORAGE_LOCALE_KEY: string = 'appLocale';",
    "export const I18N_STORAGE_PREF_KEY: string = 'appLanguagePrefState';",
    "export const I18N_STORAGE_REVISION_KEY: string = 'appLocaleRevision';",
    "export const I18N_STORAGE_DIRECTION_KEY: string = 'appLayoutDirection';",
    '',
    `export const I18N_CORE_PREFIXES: string[] = [${CORE_PREFIXES.map(escapeTsString).join(', ')}];`,
    `export const I18N_CORE_KEYS: string[] = [${CORE_KEYS.map(escapeTsString).join(', ')}];`,
    `export const I18N_HOST_LIST_PREFIX: string = ${escapeTsString(HOST_LIST_PREFIX)};`,
    `export const I18N_HOST_LIST_PART: string = ${escapeTsString(HOST_LIST_PART)};`,
    `export const I18N_CATALOG_PARTS: string[] = [${parts.map(escapeTsString).join(', ')}];`,
    `export const I18N_REVERSE_BUCKET_COUNT: number = ${REVERSE_BUCKET_COUNT};`,
    '',
    'export const I18N_SUPPORTED_LOCALES: LocaleDescriptor[] = ['
  ];

  for (const loc of manifest.locales) {
    const fb = loc.fallbackChain.map(escapeTsString).join(', ');
    const prefixes = loc.matchPrefixes.map(escapeTsString).join(', ');
    lines.push('  {');
    lines.push(`    code: ${escapeTsString(loc.code)},`);
    lines.push(`    ohosQualifier: ${escapeTsString(loc.ohosQualifier)},`);
    lines.push(`    preferredLangTag: ${escapeTsString(loc.preferredLangTag)},`);
    lines.push(`    nativeName: ${escapeTsString(loc.nativeName)},`);
    lines.push(`    englishName: ${escapeTsString(loc.englishName)},`);
    lines.push(`    direction: ${escapeTsString(loc.direction)},`);
    lines.push(`    fallbackChain: [${fb}],`);
    lines.push(`    pluralRuleId: ${escapeTsString(loc.pluralRuleId)},`);
    lines.push(`    intlLocale: ${escapeTsString(loc.intlLocale)},`);
    lines.push(`    speechLocale: ${escapeTsString(loc.speechLocale)},`);
    lines.push(`    ttsLanguageName: ${escapeTsString(loc.ttsLanguageName)},`);
    lines.push(`    matchPrefixes: [${prefixes}]`);
    lines.push('  },');
  }

  lines.push('];');
  lines.push('');
  return lines.join('\n');
}
