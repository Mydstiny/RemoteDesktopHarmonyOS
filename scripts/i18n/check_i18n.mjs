#!/usr/bin/env node
/**
 * check_i18n.mjs — Automated quality & completeness gate for multi-language packs.
 *
 * Checks:
 *  1. locales.manifest.json validity & required fields.
 *  2. Key parity across every locale vs sourceLocale (respecting CLDR plural suffixes).
 *  3. Named placeholder parity ({paramName}) across every locale.
 *  4. CLDR plural branch completeness per locale's pluralRuleId.
 *  5. Generated forward and reverse parts, locale manifest, and AppScope/entry string resources.
 *  6. Optional `--check-hardcoded <path>` ratchet for migrated .ets files.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  RAWFILE_CATALOG_DIRECTORY, existingPartitionFiles, loadLocaleBundle, renderManifestEts, runtimeCatalogLayout
} from './catalog_layout.mjs';
import { englishHanKeys, scanRuntimeTree } from './language_quality.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '../..');
const MANIFEST_PATH = path.join(ROOT, 'i18n/locales.manifest.json');
const LOCALES_DIR = path.join(ROOT, 'i18n/locales');
const RAWFILE_I18N_DIR = path.join(ROOT, RAWFILE_CATALOG_DIRECTORY);

const PLURAL_SUFFIX_RE = /\.(zero|one|two|few|many|other)$/;
const PLACEHOLDER_RE = /\{([a-zA-Z0-9_]+)\}/g;

const REQUIRED_PLURAL_CATEGORIES = {
  none: ['other'],
  en_like: ['one', 'other'],
  fr_like: ['one', 'other'],
  slavic: ['one', 'few', 'many', 'other'],
  arabic: ['zero', 'one', 'two', 'few', 'many', 'other']
};

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function extractPlaceholders(str) {
  const set = new Set();
  for (const m of str.matchAll(PLACEHOLDER_RE)) {
    set.add(m[1]);
  }
  return [...set].sort();
}

function splitPluralKeys(flat) {
  const plain = new Set();
  const plurals = new Map(); // prefix -> Set(categories)
  for (const k of Object.keys(flat)) {
    const m = k.match(PLURAL_SUFFIX_RE);
    if (m) {
      const prefix = k.slice(0, -m[0].length);
      if (!plurals.has(prefix)) plurals.set(prefix, new Set());
      plurals.get(prefix).add(m[1]);
    } else {
      plain.add(k);
    }
  }
  return { plain, plurals };
}

function buildOhosStringJson(systemOs, prefix) {
  const entries = Object.keys(systemOs)
    .filter((k) => k.startsWith(prefix))
    .sort()
    .map((k) => ({ name: k.slice(prefix.length), value: systemOs[k] }));
  return JSON.stringify({ string: entries }, null, 2) + '\n';
}

function parseArgs(argv) {
  const opts = { locale: '', checkHardcoded: [], checkSource: false };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--locale' && i + 1 < argv.length) {
      opts.locale = argv[++i];
    } else if (argv[i] === '--check-hardcoded' && i + 1 < argv.length) {
      opts.checkHardcoded.push(argv[++i]);
    } else if (argv[i] === '--check-source') {
      opts.checkSource = true;
    }
  }
  return opts;
}

function checkHardcodedCjk(targetPath, errors) {
  const full = path.isAbsolute(targetPath) ? targetPath : path.join(ROOT, targetPath);
  const files = [];
  const walk = (p) => {
    const st = fs.statSync(p);
    if (st.isDirectory()) {
      for (const name of fs.readdirSync(p)) walk(path.join(p, name));
    } else if (p.endsWith('.ets') || p.endsWith('.ts')) {
      files.push(p);
    }
  };
  walk(full);
  const cjk = /[\u4e00-\u9fff]/;
  const strRe = /(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)/g;
  for (const file of files) {
    const lines = fs.readFileSync(file, 'utf8').split('\n');
    let inBlock = false;
    lines.forEach((rawLine, idx) => {
      let line = rawLine;
      if (inBlock) {
        const end = line.indexOf('*/');
        if (end < 0) return;
        line = line.slice(end + 2);
        inBlock = false;
      }
      const blk = line.indexOf('/*');
      if (blk >= 0) {
        const end = line.indexOf('*/', blk + 2);
        if (end < 0) {
          line = line.slice(0, blk);
          inBlock = true;
        } else {
          line = line.slice(0, blk) + line.slice(end + 2);
        }
      }
      const sl = line.indexOf('//');
      if (sl >= 0) line = line.slice(0, sl);
      if (/\bhilog\.(debug|info|warn|error|fatal)\b/.test(line)) return;
      for (const m of line.matchAll(strRe)) {
        if (cjk.test(m[0])) {
          errors.push(`Hardcoded CJK literal in ${path.relative(ROOT, file)}:L${idx + 1}: ${m[0].slice(0, 60)}`);
        }
      }
    });
  }
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  const errors = [];
  const manifest = readJson(MANIFEST_PATH);

  if (!Array.isArray(manifest.locales) || manifest.locales.length === 0) {
    errors.push('locales.manifest.json must declare at least one locale');
  }
  const sourceCode = manifest.sourceLocale;
  const bundles = new Map(manifest.locales.map(loc => [loc.code, loadLocaleBundle(LOCALES_DIR, loc.code)]));
  const sourceData = bundles.get(sourceCode);
  const layout = runtimeCatalogLayout(bundles, sourceCode);
  const sourceParts = splitPluralKeys(sourceData.merged);

  const targetLocales = opts.locale
    ? manifest.locales.filter((l) => l.code === opts.locale)
    : manifest.locales;

  if (opts.locale && targetLocales.length === 0) {
    errors.push(`Requested --locale "${opts.locale}" is not registered in locales.manifest.json`);
  }

  for (const loc of targetLocales) {
    const requiredCats = REQUIRED_PLURAL_CATEGORIES[loc.pluralRuleId];
    if (!requiredCats) {
      errors.push(`Unknown pluralRuleId "${loc.pluralRuleId}" for locale ${loc.code}`);
      continue;
    }
    const data = bundles.get(loc.code);
    const parts = splitPluralKeys(data.merged);

    // 1. Plain key parity
    for (const k of sourceParts.plain) {
      if (!parts.plain.has(k)) {
        errors.push(`[${loc.code}] Missing key: ${k}`);
      } else {
        const srcPh = extractPlaceholders(sourceData.merged[k]);
        const locPh = extractPlaceholders(data.merged[k]);
        if (srcPh.join(',') !== locPh.join(',')) {
          errors.push(`[${loc.code}] Placeholder mismatch on "${k}": expected {${srcPh.join(',')}}, got {${locPh.join(',')}}`);
        }
      }
    }
    for (const k of parts.plain) {
      if (!sourceParts.plain.has(k)) {
        errors.push(`[${loc.code}] Extra/orphan key not in ${sourceCode}: ${k}`);
      }
    }

    // 2. Plural parity & required categories
    for (const prefix of sourceParts.plurals.keys()) {
      const cats = parts.plurals.get(prefix);
      if (!cats) {
        errors.push(`[${loc.code}] Missing plural family: ${prefix}.*`);
        continue;
      }
      const srcOther = sourceData.merged[`${prefix}.other`] || '';
      const srcPh = extractPlaceholders(srcOther);
      for (const reqCat of requiredCats) {
        if (!cats.has(reqCat)) {
          errors.push(`[${loc.code}] Missing required plural form: ${prefix}.${reqCat}`);
        } else {
          const locPh = extractPlaceholders(data.merged[`${prefix}.${reqCat}`]);
          if (srcPh.join(',') !== locPh.join(',')) {
            errors.push(`[${loc.code}] Plural placeholder mismatch on "${prefix}.${reqCat}": expected {${srcPh.join(',')}}, got {${locPh.join(',')}}`);
          }
        }
      }
    }
    for (const prefix of parts.plurals.keys()) {
      if (!sourceParts.plurals.has(prefix)) {
        errors.push(`[${loc.code}] Extra/orphan plural family not in ${sourceCode}: ${prefix}.*`);
      }
    }

    // 3. OS string.json sync check
    const appQualPath = path.join(ROOT, `AppScope/resources/${loc.ohosQualifier}/element/string.json`);
    const entryQualPath = path.join(ROOT, `entry/src/main/resources/${loc.ohosQualifier}/element/string.json`);
    if (!fs.existsSync(appQualPath) || fs.readFileSync(appQualPath, 'utf8') !== buildOhosStringJson(data.systemOs, 'app.')) {
      errors.push(`[${loc.code}] Drift detected in AppScope/resources/${loc.ohosQualifier}/element/string.json`);
    }
    if (!fs.existsSync(entryQualPath) || fs.readFileSync(entryQualPath, 'utf8') !== buildOhosStringJson(data.systemOs, 'entry.')) {
      errors.push(`[${loc.code}] Drift detected in entry/src/main/resources/${loc.ohosQualifier}/element/string.json`);
    }
  }

  const driftHelp = ' — run node scripts/i18n/sync_i18n.mjs';
  for (const [relative, expected] of layout.files) {
    const file = path.join(RAWFILE_I18N_DIR, relative);
    if (!fs.existsSync(file) || fs.readFileSync(file, 'utf8') !== expected) {
      errors.push('Drift detected in rawfile/i18n/' + relative + driftHelp);
    }
  }
  for (const relative of existingPartitionFiles(RAWFILE_I18N_DIR)) {
    if (!layout.files.has(relative)) errors.push('Obsolete catalog partition ' + relative + driftHelp);
  }
  for (const { code } of manifest.locales) {
    if (fs.existsSync(path.join(RAWFILE_I18N_DIR, code + '.json'))) {
      errors.push('Obsolete merged catalog ' + code + '.json' + driftHelp);
    }
  }
  const manifestEts = path.join(ROOT, 'entry/src/main/ets/services/i18n/I18nManifest.generated.ets');
  if (!fs.existsSync(manifestEts) || fs.readFileSync(manifestEts, 'utf8') !== renderManifestEts(manifest, layout.parts)) {
    errors.push('Drift detected in I18nManifest.generated.ets' + driftHelp);
  }

  const english = bundles.get('en-US');
  if (english) {
    for (const key of englishHanKeys(english.merged)) errors.push('[en-US] Han text in runtime key: ' + key);
    if (opts.checkSource) {
      const report = scanRuntimeTree(path.join(ROOT, 'entry/src/main/ets'), sourceData.merged, english.merged);
      for (const issue of report.issues) {
        errors.push(path.relative(ROOT, issue.file) + ':' + issue.line + ': ' + issue.issue);
      }
      console.log('[check_i18n:source] files=' + report.files + ', calls=' + report.calls +
        ', dynamic=' + report.dynamic + ', issues=' + report.issues.length);
    }
  }

  for (const hc of opts.checkHardcoded) {
    checkHardcodedCjk(hc, errors);
  }

  if (errors.length > 0) {
    console.error(`[check_i18n] FAILED with ${errors.length} error(s):`);
    for (const e of errors.slice(0, 50)) {
      console.error('  - ' + e);
    }
    if (errors.length > 50) {
      console.error(`  ... and ${errors.length - 50} more`);
    }
    process.exit(1);
  }

  console.log(`[check_i18n] PASS (${targetLocales.length} locale(s), ${sourceParts.plain.size} keys + ${sourceParts.plurals.size} plural families verified).`);
}

main();
