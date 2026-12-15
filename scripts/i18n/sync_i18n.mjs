#!/usr/bin/env node
/**
 * sync_i18n.mjs — Single-source-of-truth i18n build & synchronization script.
 *
 * Responsibilities:
 *  1. Optional scaffold: `node scripts/i18n/sync_i18n.mjs --init-locale ja-JP --from en-US`
 *  2. Build deterministic forward catalog parts and source-text reverse buckets.
 *  3. Generate OS-level HarmonyOS string resources from `system_os.json`:
 *       - `AppScope/resources/{base,<ohosQualifier>}/element/string.json` (from `app.*` keys)
 *       - `entry/src/main/resources/{base,<ohosQualifier>}/element/string.json` (from `entry.*` keys)
 *     where `base/` uses `manifest.osBaseLocale` (en-US international fallback).
 *  4. Generate Strict-ArkTS-compliant `entry/src/main/ets/services/i18n/I18nManifest.generated.ets`.
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  RAWFILE_CATALOG_DIRECTORY, existingPartitionFiles, loadLocaleBundle, renderManifestEts, runtimeCatalogLayout
} from './catalog_layout.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '../..');
const I18N_DIR = path.join(ROOT, 'i18n');
const MANIFEST_PATH = path.join(I18N_DIR, 'locales.manifest.json');
const LOCALES_DIR = path.join(I18N_DIR, 'locales');
const RAWFILE_I18N_DIR = path.join(ROOT, RAWFILE_CATALOG_DIRECTORY);
const GENERATED_MANIFEST_ETS = path.join(ROOT, 'entry/src/main/ets/services/i18n/I18nManifest.generated.ets');

function ensureDir(dir) {
  fs.mkdirSync(dir, { recursive: true });
}

function readJson(filePath) {
  const raw = fs.readFileSync(filePath, 'utf8');
  return JSON.parse(raw);
}

function writeFileIfChanged(filePath, content) {
  ensureDir(path.dirname(filePath));
  if (fs.existsSync(filePath) && fs.readFileSync(filePath, 'utf8') === content) {
    return false;
  }
  fs.writeFileSync(filePath, content, 'utf8');
  return true;
}

function parseArgs(argv) {
  const out = { initLocale: '', fromLocale: '' };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--init-locale' && i + 1 < argv.length) {
      out.initLocale = argv[++i];
    } else if (argv[i] === '--from' && i + 1 < argv.length) {
      out.fromLocale = argv[++i];
    }
  }
  return out;
}

function initLocale(manifest, targetLocale, fromLocale) {
  const source = fromLocale || manifest.defaultFallbackLocale || manifest.sourceLocale;
  const srcDir = path.join(LOCALES_DIR, source);
  const dstDir = path.join(LOCALES_DIR, targetLocale);
  if (!fs.existsSync(srcDir)) {
    throw new Error(`Source locale directory not found: ${srcDir}`);
  }
  ensureDir(dstDir);
  const files = fs.readdirSync(srcDir).filter((f) => f.endsWith('.json')).sort();
  let created = 0;
  for (const file of files) {
    const dstPath = path.join(dstDir, file);
    if (!fs.existsSync(dstPath)) {
      fs.copyFileSync(path.join(srcDir, file), dstPath);
      created++;
    }
  }
  console.log(`[sync_i18n] Initialized locale ${targetLocale} from ${source} (${created} new domain files in i18n/locales/${targetLocale}/).`);
}

function buildOhosStringJson(systemOs, prefix) {
  const entries = [];
  const keys = Object.keys(systemOs).filter((k) => k.startsWith(prefix)).sort();
  for (const k of keys) {
    entries.push({
      name: k.slice(prefix.length),
      value: systemOs[k]
    });
  }
  return JSON.stringify({ string: entries }, null, 2) + '\n';
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const manifest = readJson(MANIFEST_PATH);

  if (args.initLocale) {
    initLocale(manifest, args.initLocale, args.fromLocale);
    return;
  }

  let updatedCount = 0;
  const bundles = new Map();

  for (const loc of manifest.locales) {
    const bundle = loadLocaleBundle(LOCALES_DIR, loc.code);
    bundles.set(loc.code, bundle);

    const appStrings = buildOhosStringJson(bundle.systemOs, 'app.');
    const entryStrings = buildOhosStringJson(bundle.systemOs, 'entry.');

    const appQualPath = path.join(ROOT, `AppScope/resources/${loc.ohosQualifier}/element/string.json`);
    const entryQualPath = path.join(ROOT, `entry/src/main/resources/${loc.ohosQualifier}/element/string.json`);
    if (writeFileIfChanged(appQualPath, appStrings)) updatedCount++;
    if (writeFileIfChanged(entryQualPath, entryStrings)) updatedCount++;
  }

  const baseBundle = bundles.get(manifest.osBaseLocale);
  if (!baseBundle) {
    throw new Error(`osBaseLocale "${manifest.osBaseLocale}" is not registered in locales.manifest.json`);
  }
  const appBasePath = path.join(ROOT, 'AppScope/resources/base/element/string.json');
  const entryBasePath = path.join(ROOT, 'entry/src/main/resources/base/element/string.json');
  if (writeFileIfChanged(appBasePath, buildOhosStringJson(baseBundle.systemOs, 'app.'))) updatedCount++;
  if (writeFileIfChanged(entryBasePath, buildOhosStringJson(baseBundle.systemOs, 'entry.'))) updatedCount++;

  const layout = runtimeCatalogLayout(bundles, manifest.sourceLocale);
  for (const [relative, data] of layout.files) {
    if (writeFileIfChanged(path.join(RAWFILE_I18N_DIR, relative), data)) updatedCount++;
  }
  for (const relative of existingPartitionFiles(RAWFILE_I18N_DIR)) {
    if (!layout.files.has(relative)) {
      fs.unlinkSync(path.join(RAWFILE_I18N_DIR, relative));
      updatedCount++;
    }
  }
  for (const { code } of manifest.locales) {
    const legacyPath = path.join(RAWFILE_I18N_DIR, code + '.json');
    if (fs.existsSync(legacyPath)) {
      fs.unlinkSync(legacyPath);
      updatedCount++;
    }
  }
  if (writeFileIfChanged(GENERATED_MANIFEST_ETS, renderManifestEts(manifest, layout.parts))) {
    updatedCount++;
  }

  const counts = [...bundles.entries()].map(([code, b]) => `${code}=${Object.keys(b.merged).length}`).join(', ');
  console.log(`[sync_i18n] OK (${manifest.locales.length} locales: ${counts}; ${updatedCount} files updated).`);
}

main();
