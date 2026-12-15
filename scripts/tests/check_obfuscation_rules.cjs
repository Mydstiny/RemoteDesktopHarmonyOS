'use strict';
// Run without arguments to check committed rules; --write refreshes the generated block.
// On a Release candidate use --require-enabled --name-cache <release/obfuscation/nameCache.json>.

const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const root = path.resolve(__dirname, '../..');
const main = path.join(root, 'entry/src/main');
const ruleFile = path.join(root, 'entry/obfuscation-rules.txt');
const begin = '# BEGIN GENERATED RUNTIME CONTRACTS';
const end = '# END GENERATED RUNTIME CONTRACTS';
const identifier = /^[A-Za-z_$][\w$]*$/;

// Keep quoted tokens intact while removing comments. URLs and comment-like text in JSON stay intact.
function uncomment(text) {
  return text.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|\/\*[\s\S]*?\*\/|\/\/[^\n]*/g,
    token => token.startsWith('/') ? ' ' : token);
}

function jsonFile(file) {
  const clean = uncomment(fs.readFileSync(file, 'utf8'));
  return JSON.parse(clean.replace(/("(?:\\.|[^"\\])*")|,(\s*[}\]])/g, (match, quoted, close) => quoted || close));
}

function listFiles(dir, accept) {
  const result = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) result.push(...listFiles(file, accept));
    else if (entry.isFile() && accept(file)) result.push(file);
  }
  return result.sort();
}

function addCapture(names, source, pattern) {
  for (const match of source.matchAll(pattern)) {
    if (identifier.test(match[1])) names.add(match[1]);
  }
}

function routeContracts() {
  const files = new Set();
  const globals = new Set();
  const modules = new Map();
  const widgets = new Map();
  function keepRoute(route, systemEntry = false) {
    const relative = route.replace(/^\.\//, '').replace(/\.ets$/, '');
    const components = relative.split('/');
    if (components[0] !== 'ets') components.unshift('ets');
    const source = path.join(main, ...components) + '.ets';
    if (!fs.existsSync(source)) throw new Error('Missing declared route ' + route);
    for (const name of components) files.add(name);
    let className = '';
    if (systemEntry) {
      const arkts = uncomment(fs.readFileSync(source, 'utf8'));
      const entry = arkts.match(/\bexport\s+default\s+class\s+([A-Za-z_$][\w$]*)/) ||
        arkts.match(/@Entry\b[\s\S]*?\bstruct\s+([A-Za-z_$][\w$]*)/);
      assert.ok(entry, 'Cannot identify system entry class for ' + route);
      className = entry[1];
      globals.add(className);
    }
    const modulePath = path.relative(root, source).split(path.sep).join('/');
    modules.set(modulePath, className);
    return [modulePath, className];
  }
  const module = jsonFile(path.join(main, 'module.json5')).module;
  for (const record of [...module.abilities, ...(module.extensionAbilities || [])]) {
    keepRoute(record.srcEntry, true);
    globals.add(record.name);
  }
  const profile = path.join(main, 'resources/base/profile');
  const pageProfile = /^\$profile:([\w-]+)$/.exec(module.pages);
  assert.ok(pageProfile, 'Expected a profile resource for module.pages');
  for (const route of jsonFile(path.join(profile, pageProfile[1] + '.json')).src) keepRoute(route);
  for (const ext of module.extensionAbilities || []) {
    if (ext.type !== 'form') continue;
    for (const metadata of ext.metadata || []) {
      if (metadata.name !== 'ohos.extension.form') continue;
      const formProfile = /^\$profile:([\w-]+)$/.exec(metadata.resource || '');
      assert.ok(formProfile, 'Expected a form profile resource');
      for (const form of jsonFile(path.join(profile, formProfile[1] + '.json')).forms) {
        const [file, cls] = keepRoute(form.src, true);
        widgets.set(file, cls);
      }
    }
  }
  return { files, globals, modules, widgets };
}

function collectDeclarations(source, names) {
  // ArkTS interfaces are structural. Keep the public vocabulary even when the actual
  // read/serialization is in another service, or an older client produced the object.
  const masked = source.replace(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`/g,
    token => identifier.test(token.slice(1, -1)) ? token : '""');
  const start = /\b(?:interface\s+[\w$]+[^;{}]*|type\s+[\w$]+(?:\s*<[^;{}]*>)?\s*=\s*)\{/g;
  for (let match; (match = start.exec(masked));) {
    let depth = 1, index = start.lastIndex;
    for (; index < masked.length && depth; index++) {
      if (masked[index] === '{') depth++;
      if (masked[index] === '}') depth--;
    }
    const body = masked.slice(start.lastIndex, index - 1);
    addCapture(names, body, /(?:^|[;,\n{])\s*(?:readonly\s+)?['"]?([A-Za-z_$][\w$]*)['"]?\s*\??\s*[:(]/g);
    start.lastIndex = index;
  }
}

function collectBoundaryFields(source, names) {
  const text = source.replace(/^\s*(?:import|export)\s+(?:type\s+)?\{[^}]+\}\s+from\s*['"][^'"]+['"];?/gm, '');
  const tokens = text.match(/"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|[A-Za-z_$][\w$]*|=>|\.\.\.|[^\s]/g) || [];
  const stack = [];
  const objectStarts = new Set(['=', '(', '[', ',', ':', 'return', '?']);
  let classHeader = false;
  for (let index = 0; index < tokens.length; index++) {
    const token = tokens[index], prev = tokens[index - 1], next = tokens[index + 1];
    if (token === 'class' || token === 'struct') classHeader = true;
    if (token === '{') {
      stack.push(classHeader ? 'class' : objectStarts.has(prev) ? 'object' : 'block');
      classHeader = false;
    } else if (token === '(' || token === '[') {
      stack.push(token);
    } else if (token === '}' || token === ')' || token === ']') {
      stack.pop();
    } else if (stack.at(-1) === 'class') {
      if (identifier.test(token) && (next === ':' || next === '=' || (next === '?' && tokens[index + 2] === ':'))) {
        names.add(token);
      }
    } else if (stack.at(-1) === 'object' && (prev === '{' || prev === ',')) {
      const key = token.startsWith('"') || token.startsWith("'") ? token.slice(1, -1) : token;
      if (identifier.test(key) && (next === ':' || next === ',' || next === '}')) names.add(key);
    }
  }
  // Old serialized inputs can outlive their original interface declaration.
  for (const match of text.matchAll(/\b(?:json|obj|record|row|snapshot|payload|legacy)\s*\??\.\s*([A-Za-z_$][\w$]*)/g)) names.add(match[1]);
  addCapture(names, text, /\[\s*['"]([A-Za-z_$][\w$]*)['"]\s*\]/g);
}

function collectContracts() {
  const { files, globals, modules, widgets } = routeContracts();
  const properties = new Set();
  const constants = new Map();
  const refs = new Set();
  const args = /(?:\b(?:AppStorage|PersistentStorage|LocalStorage)\s*\.\s*[\w$]+(?:\s*<[^();]*>)?|@(?:StorageProp|StorageLink|LocalStorageProp|LocalStorageLink))\s*\(\s*(?:['"]([\w$.-]+)['"]|([A-Za-z_$][\w$]*))/g;
  const etsFiles = listFiles(path.join(main, 'ets'), f => /\.(?:ets|ts)$/.test(f));
  for (const file of etsFiles) {
    const source = uncomment(fs.readFileSync(file, 'utf8'));
    collectDeclarations(source, properties);
    if (file.includes(path.sep + 'model' + path.sep) ||
        /\b(?:JSON\s*\.\s*(?:stringify|parse)|toJSON|fromJSON|relationalStore|ValuesBucket|preferences\s*\.)\b/.test(source)) {
      collectBoundaryFields(source, properties);
    }
    for (const match of source.matchAll(/\b(?:const|readonly)\s+([A-Za-z_$][\w$]*)(?:\s*:\s*string)?\s*=\s*['"]([\w$.-]+)['"]/g)) {
      if (!constants.has(match[1])) constants.set(match[1], new Set());
      constants.get(match[1]).add(match[2]);
    }
    for (const match of source.matchAll(args)) {
      if (match[1]) properties.add(match[1]);
      else refs.add(match[2]);
    }
  }
  for (const ref of refs) for (const name of constants.get(ref) || []) properties.add(name);
  const nativeTypes = listFiles(path.join(main, 'cpp/types'), f => f.endsWith('.d.ts'));
  nativeTypes.push(path.join(main, 'ets/types/rdpnapi.d.ts'));
  for (const file of nativeTypes) {
    const source = uncomment(fs.readFileSync(file, 'utf8'));
    collectDeclarations(source, properties);
    addCapture(properties, source, /\b(?:export\s+)?(?:declare\s+)?function\s+([A-Za-z_$][\w$]*)\s*\(/g);
  }
  // Descriptor tables, framework wrappers and native result names share this external
  // boundary. One-word native literals are conservatively kept in NAPI-bearing files.
  for (const file of listFiles(path.join(main, 'cpp'), f => /\.(?:cpp|cc|h)$/.test(f))) {
    if (file.includes(path.sep + 'test' + path.sep) || file.includes(path.sep + 'upstream' + path.sep)) continue;
    const source = fs.readFileSync(file, 'utf8');
    if (/\bnapi_(?:env|value|property_descriptor|set_named_property)\b/.test(source)) {
      addCapture(properties, uncomment(source), /"([A-Za-z_$][\w$]*)"/g);
    }
  }
  return { files, globals, modules, widgets, properties, nativeTypes };
}

function format(contracts) {
  const out = [begin, '# Refresh with node scripts/tests/check_obfuscation_rules.cjs --write.'];
  for (const [directive, names] of [['-keep-file-name', contracts.files],
    ['-keep-global-name', contracts.globals], ['-keep-property-name', contracts.properties]]) {
    out.push(directive, ...[...names].sort(), '');
  }
  for (const file of contracts.nativeTypes.sort()) {
    out.push('-keep-dts ./' + path.relative(root, file).split(path.sep).join('/'));
  }
  out.push(end);
  return out.join('\n');
}

function selfTest() {
  const names = new Set();
  collectDeclarations(uncomment('interface DTO { oldName?: string; readonly next: number; nested: { key: string } }\n' +
    '// interface X { fake: number }\ntype Saved = { legacy: boolean };'), names);
  assert.deepEqual([...names].sort(), ['key', 'legacy', 'nested', 'next', 'oldName']);
  collectBoundaryFields('const o = { short, wire: 3 };\nclass T {\n  private tokenId: string;\n}', names);
  for (const name of ['short', 'wire', 'tokenId']) assert.ok(names.has(name));
  const ignored = new Set();
  collectBoundaryFields('import { SomeLocal, more } from "./module"; const body = { name: row.legacyValue };', ignored);
  assert.deepEqual([...ignored].sort(), ['legacyValue', 'name']);
  const entry = 'entry/src/main/ets/entryability/EntryAbility.ets';
  const modules = new Map([[entry, 'EntryAbility']]);
  const kept = { obfName: entry, IdentifierCache: { '#EntryAbility': 'EntryAbility' } };
  verifyEntryMappings({ [entry]: kept }, modules);
  assert.throws(() => verifyEntryMappings({}, modules), /Missing compiled entry/);
  assert.throws(() => verifyEntryMappings({ [entry]: { ...kept, obfName: 'a.ets' } }, modules), /Entry module renamed/);
  assert.throws(() => verifyEntryMappings({ [entry]: { ...kept, IdentifierCache: { '#EntryAbility': 'x' } } }, modules), /Entry class renamed/);
  const card = 'entry/src/main/ets/widgets/Card.ets';
  const contracts = { modules: new Map([[entry, 'EntryAbility'], [card, 'Card']]), widgets: new Map([[card, 'Card']]),
    properties: new Set(), files: new Set() };
  const widget = { PropertyCache: {}, FileNameCache: {}, [card]: { obfName: card, IdentifierCache: { '#Card': 'Card' } } };
  verifyIndependentWidgetCache(false, widget, contracts);
  assert.throws(() => verifyIndependentWidgetCache(true, widget, contracts), /own compiler cache/);
  assert.throws(() => verifyIndependentWidgetCache(false, { ...widget, [entry]: kept }, contracts), /main Ability module/);
}

function verifyEntryMappings(cache, modules) {
  for (const [file, className] of modules) {
    const module = cache[file];
    assert.ok(module, 'Missing compiled entry module: ' + file);
    assert.equal(module.obfName, file, 'Entry module renamed: ' + file);
    if (className) {
      assert.equal(module.IdentifierCache?.['#' + className], className, 'Entry class renamed or missing: ' + className);
    }
  }
}

function verifyProtectedNames(cache, contracts) {
  for (const [key, kept] of [['PropertyCache', contracts.properties], ['FileNameCache', contracts.files]]) {
    const mappings = cache[key];
    assert.ok(mappings && typeof mappings === 'object', key + ': missing release mappings');
    for (const name of kept) {
      if (Object.hasOwn(mappings, name) && mappings[name] !== name) {
        throw new Error('External name was renamed in Release: ' + name);
      }
    }
  }
}

function verifyIndependentWidgetCache(sameFile, widget, contracts) {
  assert.ok(!sameFile, 'The widget requires its own compiler cache');
  for (const [file, className] of contracts.modules) {
    if (className && !contracts.widgets.has(file) && Object.hasOwn(widget, file)) {
      throw new Error('Widget cache contains a main Ability module: ' + file);
    }
  }
  verifyProtectedNames(widget, contracts);
  verifyEntryMappings(widget, contracts.widgets);
}

function verifyNameCache(file, contracts, widgetFile) {
  const cache = JSON.parse(fs.readFileSync(file, 'utf8'));
  verifyProtectedNames(cache, contracts);
  verifyEntryMappings(cache, contracts.modules);
  if (contracts.widgets.size > 0) {
    const pathToWidgetCache = widgetFile || path.resolve(path.dirname(file), '../../release_widget/obfuscation/nameCache.json');
    const widget = JSON.parse(fs.readFileSync(pathToWidgetCache, 'utf8'));
    verifyIndependentWidgetCache(fs.realpathSync(file) === fs.realpathSync(pathToWidgetCache), widget, contracts);
  }
  const services = Object.entries(cache).filter(([name, info]) =>
    name.startsWith('entry/src/main/ets/services/') && info.obfName && name !== info.obfName &&
    Object.entries(info.MemberMethodCache || {}).some(([method, renamed]) => method.split(':')[0] !== renamed));
  assert.ok(services.length > 0, 'No application service had both filename and member renaming');
  console.log('Release mapping PASS: ' + contracts.modules.size + ' entry modules and ' + contracts.widgets.size + ' independent widget entries, ' + Object.keys(cache.PropertyCache).length + ' property mappings, ' +
    Object.keys(cache.FileNameCache).length + ' filename mappings, ' + services.length + ' renamed service modules.');
}

function mainCheck() {
  const write = process.argv.includes('--write');
  if (process.argv.includes('--self-test')) selfTest();
  const contracts = collectContracts();
  const generated = format(contracts);
  const original = fs.readFileSync(ruleFile, 'utf8').replace(/\r\n/g, '\n');
  const first = original.indexOf(begin);
  const last = original.indexOf(end);
  if ((first < 0) !== (last < 0) || (first >= 0 && last < first)) throw new Error('Incomplete generated block');
  const body = first < 0 ? original.trimEnd() + '\n\n' + generated + '\n'
    : original.slice(0, first) + generated + original.slice(last + end.length);
  if (write) fs.writeFileSync(ruleFile, body);
  else if (original !== body) throw new Error('Runtime keep rules are stale. Run with --write and review the diff.');
  const profile = jsonFile(path.join(root, 'entry/build-profile.json5'));
  const release = profile.buildOptionSet.find(x => x.name === 'release');
  assert.ok(release.arkOptions.obfuscation.ruleOptions.files.includes('./obfuscation-rules.txt'), 'Release must use the checked rule file');
  if (process.argv.includes('--require-enabled')) assert.equal(release.arkOptions.obfuscation.ruleOptions.enable, true);
  for (const option of ['-enable-property-obfuscation', '-enable-toplevel-obfuscation', '-enable-filename-obfuscation', '-enable-export-obfuscation']) {
    assert.ok(body.split('\n').some(line => line.trim() === option), 'Missing requested obfuscation option ' + option);
  }
  if (/^\s*-disable-obfuscation\b/m.test(body)) throw new Error('Rule file disables obfuscation');
  const cacheIndex = process.argv.indexOf('--name-cache');
  const widgetIndex = process.argv.indexOf('--widget-name-cache');
  if (widgetIndex >= 0 && cacheIndex < 0) throw new Error('--widget-name-cache requires --name-cache');
  if (cacheIndex >= 0) verifyNameCache(process.argv[cacheIndex + 1], contracts,
    widgetIndex < 0 ? undefined : process.argv[widgetIndex + 1]);
  if (/^\s*-enable-string-property-obfuscation\b/m.test(body)) throw new Error('Computed storage key strings must remain stable');
  console.log('Obfuscation contracts PASS: ' + contracts.files.size + ' path names, ' +
    contracts.globals.size + ' system names, ' + contracts.properties.size + ' property names, ' +
    contracts.nativeTypes.length + ' native declarations. Release enable=' + release.arkOptions.obfuscation.ruleOptions.enable);
}

try { mainCheck(); } catch (error) { console.error(error.message); process.exitCode = 1; }
