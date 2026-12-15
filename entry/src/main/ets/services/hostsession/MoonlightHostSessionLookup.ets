/**
 * MoonlightHostSessionLookup.ets — the settings a Moonlight host really uses (plan 2026-12-09 §9.11, M6).
 *
 * Every path that starts, probes or prices a stream (app catalog, resume, unpair)
 * goes through here: the account's settings with this host's own values on top. Reads the configured singleton only;
 * before the store is configured the account settings are used.
 */
import { MoonlightSettings } from '../../model/MoonlightModels';
import { MoonlightSettingsLayer, moonlightSettingsWithHostLayer } from '../MoonlightSettingsPolicy';
import { HostSessionOverrideStore } from './HostSessionOverrideStore';
import { moonlightHostLayerFrom } from './MoonlightHostSessionLayer';
import { HostSessionValue } from './HostSessionSettingPolicy';
import { currentHostSessionDeviceScope } from './RdpHostSessionLookup';

/** The host layer for resolveMoonlightProductSettings; null when the host follows every account setting. */
export function moonlightHostSettingsLayer(hostId: string, settings: MoonlightSettings): MoonlightSettingsLayer | null {
  const store: HostSessionOverrideStore = HostSessionOverrideStore.getInstance();
  if (!store.isConfigured() || hostId.trim() === '') { return null; }
  return moonlightHostLayerFrom(settings, store.ownValues('moonlight', hostId, currentHostSessionDeviceScope()));
}

/** moonlightSettingsForHost for a list of hosts, reading the stores once. */
export function moonlightSettingsForHosts(hostIds: string[], settings: MoonlightSettings): Map<string, MoonlightSettings> {
  const result: Map<string, MoonlightSettings> = new Map<string, MoonlightSettings>();
  const store: HostSessionOverrideStore = HostSessionOverrideStore.getInstance();
  if (!store.isConfigured()) { return result; }
  store.ownValuesOfHosts('moonlight', hostIds, currentHostSessionDeviceScope())
    .forEach((own: Map<string, HostSessionValue>, hostId: string): void => {
      result.set(hostId, moonlightSettingsWithHostLayer(settings, moonlightHostLayerFrom(settings, own)));
    });
  return result;
}

/** The account settings with the host's own values on top (address preference, metered policy, the host's settings page). */
export function moonlightSettingsForHost(hostId: string, settings: MoonlightSettings): MoonlightSettings {
  return moonlightSettingsWithHostLayer(settings, moonlightHostSettingsLayer(hostId, settings));
}
