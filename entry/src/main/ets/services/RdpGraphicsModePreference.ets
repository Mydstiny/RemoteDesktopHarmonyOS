import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { RemoteHost, rdpRouteIdentity } from '../model/RemoteHost';
import { t } from './i18n/I18nService';

/**
 * The per-host RDP graphics mode.
 *  - auto: the negotiated default (RDPGFX with RemoteFX and the scoped fallback);
 *  - classic: RDPGFX off, classic RemoteFX (MS-RDPRFX) on, for older servers;
 *  - compat: RDPGFX and RemoteFX off, plain bitmap updates, for troubleshooting.
 * The set is closed; any other value reads as auto.
 */
export type RdpGraphicsMode = 'auto' | 'classic' | 'compat';

export const RDP_GRAPHICS_MODES: RdpGraphicsMode[] = ['auto', 'classic', 'compat'];

export function normalizeRdpGraphicsMode(value: string): RdpGraphicsMode {
  if (value === 'classic') { return 'classic'; }
  if (value === 'compat') { return 'compat'; }
  return 'auto';
}

export function rdpGraphicsModeLabel(mode: RdpGraphicsMode): string {
  if (mode === 'classic') { return t('rdp.rdpgraphicsmodepreference.5846df', undefined, '经典 RemoteFX'); }
  if (mode === 'compat') { return t('rdp.rdpgraphicsmodepreference.1fdb19', undefined, '兼容'); }
  return t('rdp.rdpgraphicsmodepreference.d224d9', undefined, '自动（推荐）');
}

export function rdpGraphicsModeDetail(mode: RdpGraphicsMode): string {
  if (mode === 'classic') { return t('rdp.rdpgraphicsmodepreference.adb153', undefined, '用于较老的服务器。'); }
  if (mode === 'compat') { return t('rdp.rdpgraphicsmodepreference.972fa4', undefined, '画面异常或连不上时使用，流畅度可能下降。'); }
  return t('rdp.rdpgraphicsmodepreference.1c55a2', undefined, '由服务器选择最合适的编码。');
}

/**
 * The mode a connection actually asks for. `experimentEnabled` is the build's answer (`rdpGraphicsModeBuildAllowed()`):
 * a build that does not honour the choice always connects with auto, and the native side repeats the same rule.
 */
export function rdpGraphicsModeForConnect(stored: RdpGraphicsMode, experimentEnabled: boolean): RdpGraphicsMode {
  return experimentEnabled ? stored : 'auto';
}

const KEY_PREFIX: string = 'rdpGraphicsMode.v1:';

/**
 * The choice stays on this device, account, host and exact route: it is never part of RemoteHost, cloud sync or a
 * backup, and a changed address, port or gateway starts over at auto.
 */
export class RdpGraphicsModePreference {
  private static key(owner: string, host: RemoteHost): string {
    if (owner.trim() === '' || host.id.trim() === '' || host.protocol !== 'rdp') { return ''; }
    try {
      const md = cryptoFramework.createMd('SHA256');
      md.updateSync({ data: new util.TextEncoder().encode(JSON.stringify([owner, host.id, rdpRouteIdentity(host)])) });
      let digest: string = '';
      for (const byte of md.digestSync().data) { digest += byte.toString(16).padStart(2, '0'); }
      return KEY_PREFIX + digest;
    } catch (_error) { return ''; }
  }

  static read(context: common.Context, owner: string, host: RemoteHost): RdpGraphicsMode {
    const key: string = RdpGraphicsModePreference.key(owner, host);
    if (key === '') { return 'auto'; }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      const value = store.getSync(key, 'auto');
      return typeof value === 'string' ? normalizeRdpGraphicsMode(value) : 'auto';
    } catch (_error) { return 'auto'; }
  }

  /** Auto removes the entry instead of storing a default. A failed write restores the previous value. */
  static set(context: common.Context, owner: string, host: RemoteHost, mode: RdpGraphicsMode): boolean {
    const key: string = RdpGraphicsModePreference.key(owner, host);
    if (key === '' || RDP_GRAPHICS_MODES.indexOf(mode) < 0) { return false; }
    let store: preferences.Preferences | null = null;
    let previous: preferences.ValueType = 'auto';
    let changed: boolean = false;
    try {
      store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      previous = store.getSync(key, 'auto');
      changed = true;
      if (mode === 'auto') { store.deleteSync(key); } else { store.putSync(key, mode); }
      store.flushSync();
      return true;
    } catch (_error) {
      if (store !== null && changed) {
        try {
          if (previous === 'auto') { store.deleteSync(key); } else { store.putSync(key, previous); }
          store.flushSync();
        } catch (_rollbackError) {}
      }
      return false;
    }
  }

  /** Forgets the choice of a host (deleted, or its route changed). */
  static clear(context: common.Context, owner: string, host: RemoteHost): boolean {
    const key: string = RdpGraphicsModePreference.key(owner, host);
    if (key === '') { return false; }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      store.deleteSync(key);
      store.flushSync();
      return true;
    } catch (_error) { return false; }
  }
}
