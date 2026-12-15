/**
 * HostScopeEntries.ets — 「这台主机的单独设置」 rows of any protocol outside its session (plan 2026-12-09 §9.12, M7):
 * the settings page's list of hosts with their own values.
 */
import { CloudStore } from '../../services/CloudStore';
import { HostSyncService } from '../../services/HostSyncService';
import { MoonlightHostDirectoryView, MoonlightLocalViewService } from '../../services/MoonlightLocalViewService';
import { VncHostService } from '../../services/VncHostService';
import { HostSessionOverrideStore } from '../../services/hostsession/HostSessionOverrideStore';
import {
  RDP_HS_REMOTE_DISPLAY, RDP_HS_SHARED_FOLDER, RUSTDESK_HS_REMOTE_DISPLAY
} from '../../services/hostsession/HostSessionSettingCatalog';
import {
  HostSessionDeviceScope, HostSessionProtocol, HostSessionResolution, HostSessionSettingItem, HostSessionValue,
  hostSessionCanApplyToAll
} from '../../services/hostsession/HostSessionSettingPolicy';
import { moonlightHostScopeValueText } from '../../services/hostsession/MoonlightHostScopePanelPolicy';
import { rdpHostScopeGroupTitle, rdpHostScopeValueText } from '../../services/hostsession/RdpHostScopePanelPolicy';
import { rustDeskHostScopeValueText } from '../../services/hostsession/RustDeskHostScopePanelPolicy';
import { layerHostScopeValueText } from '../../services/hostsession/VncHostScopePanelPolicy';
import { t } from '../../services/i18n/I18nService';
import { HostScopeSummaryEntry } from './HostScopeSummarySheet';

/** A saved host as the list names it. */
export interface HostScopeHost {
  id: string;
  label: string;
}

/** The saved hosts of a protocol. */
export function hostScopeHosts(protocol: HostSessionProtocol): HostScopeHost[] {
  const hosts: HostScopeHost[] = [];
  HostSyncService.getInstance().getAllHosts().forEach((host): void => {
    if (host.protocol === protocol) { hosts.push({ id: host.id, label: host.label }); }
  });
  if (protocol === 'vnc') {
    VncHostService.getInstance().list().forEach((host): void => { hosts.push({ id: host.id, label: host.label }); });
  }
  if (protocol === 'moonlight') {
    const directory: MoonlightHostDirectoryView =
      new MoonlightLocalViewService(CloudStore.getInstance()).loadHosts(Date.now());
    directory.hosts.forEach((view): void => {
      if (view.host !== null) { hosts.push({ id: view.host.id, label: view.host.displayName }); }
    });
  }
  return hosts;
}

function valueText(protocol: HostSessionProtocol, key: string, value: HostSessionValue, revision: number): string {
  if (protocol === 'rdp') {
    // These two only have wording inside a session.
    return key === RDP_HS_REMOTE_DISPLAY || key === RDP_HS_SHARED_FOLDER ? '' : rdpHostScopeValueText(key, value, revision);
  }
  if (protocol === 'rustdesk') {
    return key === RUSTDESK_HS_REMOTE_DISPLAY ? '' : rustDeskHostScopeValueText(key, value, revision);
  }
  if (protocol === 'moonlight') { return moonlightHostScopeValueText(key, value, revision); }
  return layerHostScopeValueText(protocol, key, value, revision);
}

/** Every item the host set on its own, worded for the summary. */
export function hostScopeEntriesOf(store: HostSessionOverrideStore, protocol: HostSessionProtocol, hostId: string,
  deviceScope: HostSessionDeviceScope, revision: number): HostScopeSummaryEntry[] {
  const entries: HostScopeSummaryEntry[] = [];
  store.resolveAll(protocol, hostId, deviceScope).forEach((resolution: HostSessionResolution, key: string): void => {
    const item: HostSessionSettingItem | null = store.settingCatalog().lookup(protocol, key);
    if (item === null || !resolution.overridden) { return; }
    entries.push({
      key: key,
      label: t(item.labelKey, undefined, item.labelFallback, revision),
      valueText: valueText(protocol, key, resolution.value, revision),
      groupTitle: rdpHostScopeGroupTitle(item.group, revision),
      canApplyAll: hostSessionCanApplyToAll(item),
      local: item.scope === 'device',
      summaryOnly: item.summaryOnly === true
    });
  });
  return entries;
}
