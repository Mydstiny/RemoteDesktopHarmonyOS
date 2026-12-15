/**
 * VncHostSessionAdapters.ets — the VNC parts of the override layer that live in
 * existing stores (plan 2026-12-09 §9.4, M5).
 *
 * Global sources (defaults that are not RemoteDesktopAppPrefs keys, HostSessionGlobalDefaults):
 * - vncSettings: the account's VNC settings record (VncSettingsService).
 */
import { common } from '@kit.AbilityKit';
import { VncSettingsService } from '../VncSettingsService';
import {
  HostSessionGlobalSource, registerHostSessionGlobalSource
} from './HostSessionGlobalDefaults';
import {
  HOST_SESSION_GLOBAL_SOURCE_VNC,
  HostSessionSettingCatalog
} from './HostSessionSettingCatalog';
import { HostSessionValue } from './HostSessionSettingPolicy';

class VncSettingsSource implements HostSessionGlobalSource {
  read(field: string): HostSessionValue | undefined { return VncSettingsService.getInstance().sessionDefault(field); }

  write(field: string, value: HostSessionValue): boolean {
    return VncSettingsService.getInstance().saveSessionDefault(field, value);
  }
}

/** Registers the VNC global sources (HostSessionOverrideRuntime, once per process). */
export function registerVncHostSessionAdapters(_context: common.Context, _catalog: HostSessionSettingCatalog): void {
  registerHostSessionGlobalSource(HOST_SESSION_GLOBAL_SOURCE_VNC, new VncSettingsSource());
}
