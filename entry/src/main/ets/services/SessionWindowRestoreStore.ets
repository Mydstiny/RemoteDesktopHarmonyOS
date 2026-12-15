/**
 * Device-local memory of each host's PC session window restore choice and frame (SessionWindowRestorePolicy), scoped
 * by account owner and host. A window's place on this display means nothing on another device, so nothing here syncs.
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  SessionWindowRestoreState, defaultSessionWindowRestoreState, encodeSessionWindowRestoreState,
  parseSessionWindowRestoreState
} from './SessionWindowRestorePolicy';

const PREFS_NAME: string = 'RemoteDesktopAppPrefs';
const HOST_KEY_PREFIX: string = 'sessionWindowRestore.v1:';

export interface SessionWindowRestoreScope {
  owner: string;
  hostId: string;
}

export function sessionWindowRestoreKey(scope: SessionWindowRestoreScope): string {
  if (scope.owner.trim() === '' || scope.hostId.trim() === '') { return ''; }
  return HOST_KEY_PREFIX + encodeURIComponent(scope.owner) + ':' + encodeURIComponent(scope.hostId);
}

export class SessionWindowRestoreStore {
  private static instance: SessionWindowRestoreStore | null = null;

  static getInstance(): SessionWindowRestoreStore {
    if (SessionWindowRestoreStore.instance === null) {
      SessionWindowRestoreStore.instance = new SessionWindowRestoreStore();
    }
    return SessionWindowRestoreStore.instance;
  }

  read(context: common.Context, scope: SessionWindowRestoreScope): SessionWindowRestoreState {
    const key: string = sessionWindowRestoreKey(scope);
    if (key === '') { return defaultSessionWindowRestoreState(); }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      const raw = prefs.getSync(key, '');
      return parseSessionWindowRestoreState(typeof raw === 'string' ? raw : '');
    } catch (_error) {
      return defaultSessionWindowRestoreState();
    }
  }

  write(context: common.Context, scope: SessionWindowRestoreScope, state: SessionWindowRestoreState,
    label: string = ''): boolean {
    const key: string = sessionWindowRestoreKey(scope);
    if (key === '') { return false; }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      prefs.putSync(key, encodeSessionWindowRestoreState(state, label));
      prefs.flushSync();
      return true;
    } catch (_error) {
      return false;
    }
  }
}
