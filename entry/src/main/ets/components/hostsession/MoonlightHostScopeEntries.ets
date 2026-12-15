/**
 * MoonlightHostScopeEntries.ets — the rows of 「这台主机的单独设置」 for a Moonlight host (plan 2026-12-09 §5, M6),
 * shared by the control center and the host's settings page.
 */
import {
  HostSessionDeviceScope, HostSessionResolution, HostSessionSettingItem, hostSessionCanApplyToAll
} from '../../services/hostsession/HostSessionSettingPolicy';
import { HostSessionOverrideStore } from '../../services/hostsession/HostSessionOverrideStore';
import { moonlightHostScopeValueText } from '../../services/hostsession/MoonlightHostScopePanelPolicy';
import { rdpHostScopeGroupTitle } from '../../services/hostsession/RdpHostScopePanelPolicy';
import { t } from '../../services/i18n/I18nService';
import { HostScopeSummaryEntry } from './HostScopeSummarySheet';

export function moonlightHostScopeEntries(store: HostSessionOverrideStore, hostId: string,
  deviceScope: HostSessionDeviceScope, overridden: string[], revision: number): HostScopeSummaryEntry[] {
  const entries: HostScopeSummaryEntry[] = [];
  const keys: string[] = overridden.concat(store.summaryOnlyKeys('moonlight', hostId, deviceScope));
  if (keys.length === 0) { return entries; }
  const values: Map<string, HostSessionResolution> = store.resolveAll('moonlight', hostId, deviceScope);
  for (let i = 0; i < keys.length; i++) {
    const item: HostSessionSettingItem | null = store.settingCatalog().lookup('moonlight', keys[i]);
    const resolution: HostSessionResolution | undefined = values.get(keys[i]);
    if (item === null || resolution === undefined) { continue; }
    entries.push({
      key: item.key,
      label: t(item.labelKey, undefined, item.labelFallback, revision),
      valueText: moonlightHostScopeValueText(item.key, resolution.value, revision),
      groupTitle: rdpHostScopeGroupTitle(item.group, revision),
      canApplyAll: hostSessionCanApplyToAll(item),
      local: item.scope === 'device',
      summaryOnly: item.summaryOnly === true
    });
  }
  return entries;
}

/** Those of `keys` that may be applied to all hosts. */
export function moonlightHostScopeApplicable(store: HostSessionOverrideStore, keys: string[]): string[] {
  return keys.filter((key: string): boolean => {
    const item: HostSessionSettingItem | null = store.settingCatalog().lookup('moonlight', key);
    return item !== null && hostSessionCanApplyToAll(item);
  });
}
