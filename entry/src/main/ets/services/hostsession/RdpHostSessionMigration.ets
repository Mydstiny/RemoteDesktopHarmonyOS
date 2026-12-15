/**
 * RdpHostSessionMigration.ets — one-time move of an RDP host record's own display values into the override layer
 * (plan 2026-12-09 M3, §9.8).
 *
 * Pro batch edit wrote host.displayConfig.colorDepth, which connect never read, and multiMonitor, which connect
 * combined with the global as max(global, host). Every reader of these items (session connect, background picture
 * config, Pro batch edit) runs this first, so a host that never connected shows and uses the same value. A marker per
 * owner, host and device type keeps it from running again after the user resets the item.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import { HostSessionOverrideStore } from './HostSessionOverrideStore';
import { RDP_HS_COLOR_DEPTH, RDP_HS_MULTI_MONITOR } from './HostSessionSettingCatalog';
import {
  HostSessionDeviceScope,
  HostSessionResolution,
  hostSessionMigrationMarkerKey
} from './HostSessionSettingPolicy';

const RDP_MULTIMON_MAX: number = 4;

/** The host record fields the migration reads (RemoteHost.displayConfig). */
export interface RdpLegacyDisplayConfig {
  colorDepth: number;
  multiMonitor: boolean;
  monitorCount: number;
}

export function rdpHostDisplayConfigMarker(ownerScopeId: string, hostId: string, scope: HostSessionDeviceScope): string {
  return hostSessionMigrationMarkerKey(ownerScopeId, 'rdp-display-config|' + hostId + '|' + scope);
}

/** Runs the migration for one host once; true when it ran now (false: done before, not configured or not encodable). */
export function migrateRdpHostDisplayConfig(store: HostSessionOverrideStore, ownerScopeId: string, hostId: string,
  config: RdpLegacyDisplayConfig, scope: HostSessionDeviceScope): boolean {
  if (!store.isConfigured() || hostId.trim() === '') { return false; }
  const marker: string = rdpHostDisplayConfigMarker(ownerScopeId, hostId, scope);
  if (marker === '' || store.migrationDone(marker)) { return false; }
  const depth: number = config.colorDepth;
  const depthNow: HostSessionResolution | null = store.resolve('rdp', hostId, RDP_HS_COLOR_DEPTH, scope);
  // A value equal to the 设置 default proves no choice: the host keeps following it.
  if ((depth === 16 || depth === 24) && (depthNow === null || depthNow.value !== depth)) {
    store.migrateValue('rdp', hostId, RDP_HS_COLOR_DEPTH, scope, depth);
  }
  if (config.multiMonitor) {
    const raw: number = Number.isFinite(config.monitorCount) && config.monitorCount >= 2 ?
      Math.floor(config.monitorCount) : 2;
    const perHost: number = Math.min(RDP_MULTIMON_MAX, raw);
    const current: HostSessionResolution | null = store.resolve('rdp', hostId, RDP_HS_MULTI_MONITOR, scope);
    const effective: number = current !== null && typeof current.value === 'number' ? current.value as number : 0;
    // What the session used was max(global, host): only a host that asked for more screens has its own value.
    if (perHost > effective) { store.migrateValue('rdp', hostId, RDP_HS_MULTI_MONITOR, scope, perHost); }
  }
  store.markMigrationDone(marker);
  return true;
}
