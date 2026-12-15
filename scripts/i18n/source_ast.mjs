import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);

export function loadTypescript() {
  const candidates = [
    process.env.TYPESCRIPT_PATH, 'typescript',
    '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript',
    '/Applications/DevEco-Studio.app/Contents/tools/ohpm/node_modules/typescript'
  ].filter(Boolean);
  for (const candidate of candidates) {
    try { return require(candidate); } catch (_error) { /* Try another configured compiler. */ }
  }
  throw new Error('typescript compiler not found; use NODE_PATH or TYPESCRIPT_PATH');
}

/** Keep offsets unchanged when adapting component structs for the host parser. */
export function normalizeArkTsForParser(src) {
  return src.replace(
    /(@Component(?:V2)?\s+)(export\s+)?(struct)(\s+\w+\s*\{)/g,
    (_match, component, exported, _keyword, tail) =>
      component.replace(/[^\r\n]/g, ' ') + (exported || '') + 'class ' + tail
  );
}

export function logReceivers(ts, sourceFile) {
  const identifiers = new Set(['hilog', 'console']);
  const namespaces = new Set();
  for (const declaration of sourceFile.statements) {
    if (!ts.isImportDeclaration(declaration) || !ts.isStringLiteral(declaration.moduleSpecifier)) continue;
    const module = declaration.moduleSpecifier.text;
    if (module !== '@kit.PerformanceAnalysisKit' && module !== '@ohos.hilog') continue;
    const clause = declaration.importClause;
    if (module === '@ohos.hilog' && clause?.name) identifiers.add(clause.name.text);
    const bindings = clause?.namedBindings;
    if (bindings && ts.isNamedImports(bindings)) {
      for (const binding of bindings.elements) {
        if ((binding.propertyName ?? binding.name).text === 'hilog') identifiers.add(binding.name.text);
      }
    } else if (bindings && ts.isNamespaceImport(bindings)) {
      namespaces.add(bindings.name.text);
    }
  }
  return { identifiers, namespaces };
}

export function isLogCall(ts, call, receivers) {
  if (!ts.isCallExpression(call)) return false;
  const expr = call.expression;
  if (!ts.isPropertyAccessExpression(expr) && !ts.isElementAccessExpression(expr)) return false;
  const receiver = expr.expression;
  if (ts.isIdentifier(receiver)) return receivers.identifiers.has(receiver.text);
  return ts.isPropertyAccessExpression(receiver) && receiver.name.text === 'hilog' &&
    ts.isIdentifier(receiver.expression) && receivers.namespaces.has(receiver.expression.text);
}

export function inLogArgument(ts, node, receivers) {
  let inside = node;
  for (let parent = node.parent; parent; parent = parent.parent) {
    if (isLogCall(ts, parent, receivers)) return parent.arguments.includes(inside);
    if (ts.isFunctionLike(parent)) return false;
    inside = parent;
  }
  return false;
}
