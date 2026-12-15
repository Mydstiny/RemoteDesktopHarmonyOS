import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { RemoteHost, rdpRouteIdentity } from '../model/RemoteHost';

export type RdpTransportPolicy = 'tcp' | 'auto';

export function normalizeRdpTransportPolicy(value: string): RdpTransportPolicy {
  return value === 'auto' ? 'auto' : 'tcp';
}

/**
 * v2: the Debug-era experiment stored its choice under `rdpTransport.v1:`. Those entries are never read, so a
 * data-preserving install of a release build cannot start UDP for a host whose user never agreed to it (G11).
 */
const TRANSPORT_KEY_PREFIX: string = 'rdpTransport.v2:';
const FIRST_PROMPT_KEY: string = 'rdpUdpFirstPrompt.v2';

/**
 * A key for per-host UDP state on this device: SHA-256 of account, host id and the exact route, so the stored name
 * never contains an address and a changed route starts from nothing. Empty when the host cannot carry the state.
 */
export function rdpUdpScopedKey(prefix: string, owner: string, host: RemoteHost): string {
  if (owner.trim() === '' || host.id.trim() === '' || host.protocol !== 'rdp') { return ''; }
  try {
    const md = cryptoFramework.createMd('SHA256');
    md.updateSync({ data: new util.TextEncoder().encode(JSON.stringify([owner, host.id, rdpRouteIdentity(host)])) });
    let digest: string = '';
    for (const byte of md.digestSync().data) { digest += byte.toString(16).padStart(2, '0'); }
    return prefix + digest;
  } catch (_error) { return ''; }
}

/**
 * The per-host UDP opt-in stays on this device, account, host and exact route. It is never part of RemoteHost,
 * cloud sync or a backup. TCP is the default and is stored as no entry at all.
 */
export class RdpTransportPreference {
  private static key(owner: string, host: RemoteHost): string {
    return rdpUdpScopedKey(TRANSPORT_KEY_PREFIX, owner, host);
  }

  static read(context: common.Context, owner: string, host: RemoteHost): RdpTransportPolicy {
    const key: string = RdpTransportPreference.key(owner, host);
    if (key === '') { return 'tcp'; }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      const value = store.getSync(key, 'tcp');
      return typeof value === 'string' ? normalizeRdpTransportPolicy(value) : 'tcp';
    } catch (_error) { return 'tcp'; }
  }

  /** TCP removes the entry instead of storing the default. A failed write restores the previous value. */
  static set(context: common.Context, owner: string, host: RemoteHost, policy: RdpTransportPolicy): boolean {
    const key: string = RdpTransportPreference.key(owner, host);
    if (key === '' || (policy !== 'tcp' && policy !== 'auto')) { return false; }
    let store: preferences.Preferences | null = null;
    let previous: preferences.ValueType = 'tcp';
    let changed: boolean = false;
    try {
      store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      previous = store.getSync(key, 'tcp');
      changed = true;
      if (policy === 'tcp') { store.deleteSync(key); } else { store.putSync(key, policy); }
      store.flushSync();
      return true;
    } catch (_error) {
      if (store !== null && changed) {
        try {
          if (previous === 'tcp') { store.deleteSync(key); } else { store.putSync(key, previous); }
          store.flushSync();
        } catch (_rollbackError) {}
      }
      return false;
    }
  }

  /** The first-use explanation of UDP is shown once per device. */
  static firstPromptSeen(context: common.Context): boolean {
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      return store.getSync(FIRST_PROMPT_KEY, false) === true;
    } catch (_error) { return false; }
  }

  static markFirstPromptSeen(context: common.Context): void {
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      store.putSync(FIRST_PROMPT_KEY, true);
      store.flushSync();
    } catch (_error) { /* the prompt may show once more */ }
  }

  /** Forgets the choice of a host (deleted, or its route changed). */
  static clear(context: common.Context, owner: string, host: RemoteHost): boolean {
    const key: string = RdpTransportPreference.key(owner, host);
    if (key === '') { return false; }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      store.deleteSync(key);
      store.flushSync();
      return true;
    } catch (_error) { return false; }
  }
}
