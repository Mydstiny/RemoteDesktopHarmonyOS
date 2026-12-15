/**
 * ActiveOwnerScopeBridge.ets — Zero-dependency active owner-scope bridge (P1-23).
 *
 * Allows lightweight satellite Preferences stores (tested under minimal Node host
 * stubs without AccountSessionCoordinator / CloudStore / @kit.*) to read the
 * active ownerScopeId and react to account transitions without circular imports.
 */

const DEFAULT_SCOPE_ID: string = 'device-local';

let scopeProvider: () => string = (): string => DEFAULT_SCOPE_ID;
let generationProvider: () => number = (): number => 0;
let scopeListeners: Array<(ownerScopeId: string) => void> = [];

export function normalizeActiveOwnerScope(raw: string): string {
  const trimmed: string = raw.trim();
  return trimmed === '' || trimmed === 'local' ? DEFAULT_SCOPE_ID : trimmed;
}

export function setActiveOwnerScopeProvider(provider: () => string,
  generation: () => number = (): number => 0): void {
  scopeProvider = provider;
  generationProvider = generation;
}

export function activeOwnerScopeGeneration(): number {
  return generationProvider();
}

export function activeOwnerScopeId(): string {
  try {
    return normalizeActiveOwnerScope(scopeProvider());
  } catch (_error) {
    return DEFAULT_SCOPE_ID;
  }
}

export function subscribeActiveOwnerScopeChange(listener: (ownerScopeId: string) => void): () => void {
  if (scopeListeners.indexOf(listener) < 0) {
    scopeListeners.push(listener);
  }
  return (): void => {
    const idx: number = scopeListeners.indexOf(listener);
    if (idx >= 0) { scopeListeners.splice(idx, 1); }
  };
}

export function notifyActiveOwnerScopeChanged(ownerScopeId: string): void {
  const normalized: string = normalizeActiveOwnerScope(ownerScopeId);
  const snapshot: Array<(ownerScopeId: string) => void> = scopeListeners.slice();
  for (let i = 0; i < snapshot.length; i++) {
    try { snapshot[i](normalized); } catch (_error) { /* isolate subscribers */ }
  }
}
