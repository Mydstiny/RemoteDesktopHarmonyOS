#!/usr/bin/env node
/**
 * gen_pseudo_locale.mjs — Generate an accented, length-expanded pseudo-locale (en-XA)
 * from en-US to visually catch un-externalized strings and UI truncation on device.
 *
 * Preserves {placeholders} intact. Outputs to a scratch or explicit --out path
 * (not registered in production locales.manifest.json).
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadLocaleBundle } from './catalog_layout.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '../..');

const ACCENT_MAP = {
  a: 'å', b: 'ƀ', c: 'ç', d: 'đ', e: 'ḗ', f: 'ƒ', g: 'ɠ', h: 'ħ', i: 'ī',
  j: 'ĵ', k: 'ķ', l: 'ŀ', m: 'ɱ', n: 'ñ', o: 'ŏ', p: 'ƥ', q: 'ɋ', r: 'ř',
  s: 'ş', t: 'ŧ', u: 'ŭ', v: 'ṽ', w: 'ŵ', x: 'ẋ', y: 'ẏ', z: 'ž',
  A: 'Å', B: 'Ɓ', C: 'Ç', D: 'Đ', E: 'Ḗ', F: 'Ƒ', G: 'Ɠ', H: 'Ħ', I: 'Ī',
  J: 'Ĵ', K: 'Ķ', L: 'Ŀ', M: 'Ṁ', N: 'Ñ', O: 'Ŏ', P: 'Ƥ', Q: 'Ɋ', R: 'Ř',
  S: 'Ş', T: 'Ŧ', U: 'Ŭ', V: 'Ṽ', W: 'Ŵ', X: 'Ẋ', Y: 'Ẏ', Z: 'Ž'
};

function pseudoize(text) {
  // Split around {placeholders} so tokens remain valid.
  const parts = text.split(/(\{[a-zA-Z0-9_]+\})/g);
  const transformed = parts.map((part) => {
    if (/^\{[a-zA-Z0-9_]+\}$/.test(part)) return part;
    let out = '';
    for (const ch of part) {
      out += ACCENT_MAP[ch] || ch;
    }
    return out;
  }).join('');
  const padLen = Math.max(2, Math.ceil(text.length * 0.35));
  const pad = '~'.repeat(Math.min(padLen, 12));
  return `[${transformed} ${pad}]`;
}

function main() {
  const args = process.argv.slice(2);
  let outPath = path.join(ROOT, 'entry/src/main/resources/rawfile/i18n/en-XA.json');
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--out' && i + 1 < args.length) {
      outPath = path.resolve(args[++i]);
    }
  }
  const src = loadLocaleBundle(path.join(ROOT, 'i18n/locales'), 'en-US').merged;
  const pseudo = {};
  for (const [k, v] of Object.entries(src)) {
    pseudo[k] = pseudoize(v);
  }
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, JSON.stringify(pseudo) + '\n', 'utf8');
  console.log(`[gen_pseudo_locale] Generated ${Object.keys(pseudo).length} pseudo-localized entries -> ${path.relative(ROOT, outPath)}`);
}

main();
