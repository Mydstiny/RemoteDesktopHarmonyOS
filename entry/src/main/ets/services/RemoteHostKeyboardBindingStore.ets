import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { RemoteKeyboardLayout } from './RemotePhysicalKeyboardPolicy';

export interface RemoteHostKeyboardScope {
  owner: string;
  hostId: string;
  protocol: string;
}

export interface RemoteHostKeyboardBinding {
  ok: boolean;
  choice: RemoteKeyboardLayout | null;
  bound: boolean;
}

interface StoredRemoteHostKeyboardBinding {
  schema: number;
  choice: string;
  bound: boolean;
}

export type RemoteHostKeyboardChoiceResult = 'candidate' | 'bound' | 'conflict' | 'failed';

/** Device-local, account/host/protocol scoped. Only explicit manual choices count. */
export class RemoteHostKeyboardBindingStore {
  private key(scope: RemoteHostKeyboardScope): string {
    if (scope.owner.trim() === '' || scope.hostId.trim() === '' || scope.protocol.trim() === '') { return ''; }
    return 'remoteHostKeyboard.v1:' + [scope.owner, scope.hostId, scope.protocol]
      .map((value: string): string => encodeURIComponent(value)).join(':');
  }

  read(context: common.Context, scope: RemoteHostKeyboardScope): RemoteHostKeyboardBinding {
    const key: string = this.key(scope);
    if (key === '') { return { ok: false, choice: null, bound: false }; }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      const raw = prefs.getSync(key, '');
      if (raw === '') { return { ok: true, choice: null, bound: false }; }
      if (typeof raw !== 'string') { return { ok: false, choice: null, bound: false }; }
      const value = JSON.parse(raw) as StoredRemoteHostKeyboardBinding;
      if (value === null || value.schema !== 1 || typeof value.bound !== 'boolean' ||
        (value.choice !== RemoteKeyboardLayout.WINDOWS && value.choice !== RemoteKeyboardLayout.MACOS)) {
        return { ok: false, choice: null, bound: false };
      }
      return { ok: true, choice: value.choice as RemoteKeyboardLayout, bound: value.bound };
    } catch (_error) { return { ok: false, choice: null, bound: false }; }
  }

  /** Called at most once per connection, after its current-owner check. */
  record(context: common.Context, scope: RemoteHostKeyboardScope,
    choice: RemoteKeyboardLayout): RemoteHostKeyboardChoiceResult {
    const previous = this.read(context, scope);
    if (!previous.ok) { return 'failed'; }
    if (previous.choice !== null && previous.choice !== choice) { return 'conflict'; }
    const bound: boolean = previous.choice === choice;
    return this.write(context, scope, choice, bound) ? (bound ? 'bound' : 'candidate') : 'failed';
  }

  bind(context: common.Context, scope: RemoteHostKeyboardScope, choice: RemoteKeyboardLayout): boolean {
    return this.write(context, scope, choice, true);
  }

  /** WP-4e (P2-14): Removes persisted keyboard layout bindings for a deleted host within an owner scope. */
  clearHost(context: common.Context, owner: string, hostId: string, protocol: string = ''): boolean {
    const trimmedOwner: string = owner.trim();
    const trimmedHost: string = hostId.trim();
    if (trimmedOwner === '' || trimmedHost === '') { return false; }
    const protocols: string[] = protocol.trim() !== ''
      ? [protocol.trim()]
      : ['rdp', 'vnc', 'rustdesk', 'moonlight', 'ssh'];
    try {
      const prefs = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      const keys: string[] = [];
      for (const name of protocols) {
        const key: string = this.key({ owner: trimmedOwner, hostId: trimmedHost, protocol: name });
        if (key === '') { return false; }
        if (prefs.hasSync(key)) { prefs.deleteSync(key); }
        keys.push(key);
      }
      prefs.flushSync();
      return keys.every((key: string): boolean => !prefs.hasSync(key));
    } catch (_error) { return false; }
  }

  /** 主机副本: the copy starts with the source's layout choice (candidate or bound alike). */
  copyHost(context: common.Context, owner: string, sourceHostId: string, targetHostId: string,
    protocol: string): boolean {
    const source = this.read(context, { owner, hostId: sourceHostId, protocol });
    if (!source.ok) { return false; }
    if (source.choice === null) { return true; }
    return this.write(context, { owner, hostId: targetHostId, protocol }, source.choice, source.bound);
  }

  private write(context: common.Context, scope: RemoteHostKeyboardScope,
    choice: RemoteKeyboardLayout, bound: boolean): boolean {
    const key: string = this.key(scope);
    if (key === '' || (choice !== RemoteKeyboardLayout.WINDOWS && choice !== RemoteKeyboardLayout.MACOS)) { return false; }
    let prefs: preferences.Preferences | null = null;
    let previous: preferences.ValueType = '';
    let changed: boolean = false;
    try {
      prefs = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      previous = prefs.getSync(key, '');
      const value: StoredRemoteHostKeyboardBinding = { schema: 1, choice, bound };
      changed = true;
      prefs.putSync(key, JSON.stringify(value));
      prefs.flushSync();
      return true;
    } catch (_error) {
      // putSync can update the in-memory preference before flush fails. Do not
      // count that failed selection on a later connection in the same process.
      if (prefs !== null && changed) {
        try { prefs.putSync(key, previous); prefs.flushSync(); } catch (_rollbackError) {}
      }
      return false;
    }
  }
}
