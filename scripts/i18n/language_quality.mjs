import fs from 'node:fs';
import path from 'node:path';
import { inLogArgument, loadTypescript, logReceivers, normalizeArkTsForParser } from './source_ast.mjs';

const HAN = /\p{Script=Han}/u;
const TRANSLATION_CALLS = new Set(['t', 'tp', 'tr']);
const PLURAL_FORMS = ['zero', 'one', 'two', 'few', 'many', 'other'];

export function englishHanKeys(flat) {
  return Object.keys(flat).filter(key => HAN.test(flat[key]));
}

function translationName(ts, node) {
  if (!ts.isCallExpression(node) || !ts.isIdentifier(node.expression)) return '';
  const name = node.expression.text;
  return TRANSLATION_CALLS.has(name) ? name : '';
}

function literal(ts, node) {
  return node && (ts.isStringLiteral(node) || ts.isNoSubstitutionTemplateLiteral(node)) ? node.text : null;
}

function isConcat(ts, node) {
  return node && ts.isBinaryExpression(node) && node.operatorToken.kind === ts.SyntaxKind.PlusToken;
}

function flattenConcat(ts, node) {
  return isConcat(ts, node) ? [...flattenConcat(ts, node.left), ...flattenConcat(ts, node.right)] : [node];
}

function englishVariants(ts, node, english, reverse) {
  const name = translationName(ts, node);
  if (!name) return [];
  const key = literal(ts, node.arguments[0]);
  if (key === null) return [];
  if (name === 'tr') return [english[reverse.get(key)] ?? key];
  if (name === 't') {
    const text = english[key] ?? literal(ts, node.arguments[2]);
    return text === null ? [] : [text];
  }
  return PLURAL_FORMS.map(category => english[key + '.' + category])
    .filter(value => value !== undefined).map(value => value.replace(/{count}/g, '2'));
}

export function scanRuntimeSource(ts, file, text, source, english, reverse) {
  const ast = ts.createSourceFile(file, normalizeArkTsForParser(text), ts.ScriptTarget.Latest, true, ts.ScriptKind.TS);
  const receivers = logReceivers(ts, ast);
  const issues = [];
  let calls = 0;
  let dynamic = 0;
  const add = (node, issue) => {
    const line = ast.getLineAndCharacterOfPosition(node.getStart(ast)).line + 1;
    issues.push({ line, issue });
  };

  const visit = node => {
    const name = translationName(ts, node);
    if (name) {
      calls++;
      const key = literal(ts, node.arguments[0]);
      if (key === null) dynamic++;
      if (inLogArgument(ts, node, receivers)) {
        add(node, 'Developer log calls must not evaluate ' + name + '()');
      }
      if (key !== null && name !== 'tr') {
        const lookup = name === 'tp' ? key + '.other' : key;
        if (!Object.hasOwn(source, lookup)) add(node, 'Missing runtime translation key: ' + lookup);
      }
    }
    if (isConcat(ts, node) && !isConcat(ts, node.parent) && !inLogArgument(ts, node, receivers)) {
      const fields = flattenConcat(ts, node);
      if (fields.some(field => translationName(ts, field))) {
        if (fields.some(field => HAN.test(literal(ts, field) ?? ''))) {
          add(node, 'Localized concatenation includes untranslated Han text');
        }
        for (let index = 1; index < fields.length; index++) {
          const left = englishVariants(ts, fields[index - 1], english, reverse);
          const right = englishVariants(ts, fields[index], english, reverse);
          // English word and sentence boundaries need a separator, including
          // whitespace supplied by either translation.
          if (left.some(value => /[A-Za-z0-9.,;!?:…]$/.test(value)) &&
              right.some(value => /^[A-Za-z0-9]/.test(value))) {
            add(fields[index], 'Adjacent English translations join without a word or sentence separator');
          }
        }
      }
    }
    ts.forEachChild(node, visit);
  };
  visit(ast);
  return { calls, dynamic, issues };
}

export function scanRuntimeTree(root, source, english) {
  const ts = loadTypescript();
  const reverse = new Map();
  for (const key of Object.keys(source).sort()) {
    if (!reverse.has(source[key])) reverse.set(source[key], key);
  }
  const issues = [];
  let calls = 0;
  let dynamic = 0;
  let files = 0;
  const walk = dir => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        walk(file);
      } else if (entry.isFile() && (file.endsWith('.ets') || file.endsWith('.ts'))) {
        files++;
        const result = scanRuntimeSource(ts, file, fs.readFileSync(file, 'utf8'), source, english, reverse);
        calls += result.calls;
        dynamic += result.dynamic;
        for (const { line, issue } of result.issues) issues.push({ file, line, issue });
      }
    }
  };
  walk(root);
  return { files, calls, dynamic, issues };
}
