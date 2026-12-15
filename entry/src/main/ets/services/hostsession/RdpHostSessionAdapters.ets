/**
 * RdpHostSessionAdapters.ets — the RDP per-host stores the override layer only indexes (plan 2026-12-09 §9.4, M3).
 *
 * The stores keep their values and their own cleanup (HostDeletionCascadeService / HostDuplicateLocalSettings), so no
 * adapter declares copy or clear. Each adapter gives the panels a dot, 恢复跟随全局 and, where a default exists,
 * 应用到所有主机.
 *
 * - rdp-display-profile / rustdesk-display-profile: RemoteDisplayProfileStore. `remoteDisplay` (远端显示方案: resolution, Windows scale, window
 *   sizing) and `localViewScale` (本地显示缩放) are overridden while their fields are in the profile's
 *   `explicitFields`; resetting drops them and adopts the 设置 default again (Q1).
 * - rdp-graphics-mode / rdp-transport: keyed by the host's route, so they need the RemoteHost: each session page
 *   registers the host it shows (one entry per page, removed when the page goes away), else the host list has it.
 * - rdp-shared-folder: a device-local host record.
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RemoteHost } from '../../model/RemoteHost';
import { HostSyncService } from '../HostSyncService';
import {
  RemoteDisplayProfile,
  RemoteDisplayProtocol,
  remoteDisplayExplicitFields,
  remoteDisplaySchemeFields,
  withRemoteDisplayExplicitFields
} from '../RemoteDisplayProfilePolicy';
import {
  RDP_DISPLAY_DEFAULTS_HOST_ID,
  RemoteDisplayProfileScope,
  RemoteDisplayProfileStore,
  adoptRemoteDisplayDefaults
} from '../RemoteDisplayProfileStore';
import { RdpGraphicsMode, RdpGraphicsModePreference } from '../RdpGraphicsModePreference';
import { RdpTransportPreference } from '../RdpTransportPreference';
import { RdpSharedFolderStore } from '../rdp/RdpSharedFolderStore';
import {
  HostSessionExternalAdapter,
  HostSessionHostRef,
  HostSessionSettingCatalog,
  RDP_ADAPTER_DISPLAY_PROFILE,
  RDP_ADAPTER_GRAPHICS_MODE,
  RDP_ADAPTER_SHARED_FOLDER,
  RDP_ADAPTER_TRANSPORT,
  RDP_HS_LOCAL_VIEW,
  RUSTDESK_ADAPTER_DISPLAY_PROFILE
} from './HostSessionSettingCatalog';
import { HostSessionProtocol, HostSessionValue } from './HostSessionSettingPolicy';

const DOMAIN: number = 0x0001;
const TAG: string = 'RdpHostSession';
const APP_PREFS: string = 'RemoteDesktopAppPrefs';
const RDP_ONLY: HostSessionProtocol[] = ['rdp'];

/**
 * The RemoteHost of each RDP session page, keyed by the page (PC windows each show their own host). Stores keyed by
 * route (graphics mode, transport) look the host up here first, then in the host list.
 */
const sessionHosts: Map<string, RemoteHost> = new Map<string, RemoteHost>();

/** A session page shows this host (again after a route change); `pageToken` is unique per page instance. */
export function registerRdpHostSessionHost(pageToken: string, host: RemoteHost): void {
  if (pageToken === '' || host.protocol !== 'rdp') { return; }
  sessionHosts.set(pageToken, host);
}

/** The page went away (aboutToDisappear) or left RDP. */
export function unregisterRdpHostSessionHost(pageToken: string): void {
  sessionHosts.delete(pageToken);
}

function hostOf(ref: HostSessionHostRef): RemoteHost | null {
  const found: RemoteHost | undefined = Array.from(sessionHosts.values())
    .find((host: RemoteHost): boolean => host.id === ref.hostId);
  if (found !== undefined) { return found; }
  try {
    const saved: RemoteHost | undefined = HostSyncService.getInstance().getHost(ref.hostId);
    return saved !== undefined && saved.protocol === 'rdp' ? saved : null;
  } catch (_error) {
    return null;
  }
}

function displayProtocolOf(ref: HostSessionHostRef): RemoteDisplayProtocol {
  return ref.protocol === 'rustdesk' ? 'rustdesk' : 'rdp';
}

/**
 * The display-profile scope the session uses for a host (RemoteDesktop.remoteDisplayProfileScopeForHost): RDP, and
 * RustDesk since M4 (same store, same explicit-field rules, its own `rustdesk-defaults`).
 */
export function rdpDisplayProfileScopeOf(ref: HostSessionHostRef): RemoteDisplayProfileScope {
  return {
    ownerScopeId: ref.ownerScopeId, hostId: ref.hostId, protocol: displayProtocolOf(ref),
    deviceScope: ref.deviceScope, displayScope: 'default', orientationScope: 'any'
  };
}

/** `localViewScale` is the same item key for both protocols (RDP_HS_LOCAL_VIEW / RUSTDESK_HS_LOCAL_VIEW). */
function fieldsOf(itemKey: string, protocol: RemoteDisplayProtocol): string[] {
  return itemKey === RDP_HS_LOCAL_VIEW ? ['localView'] : remoteDisplaySchemeFields(protocol);
}

/** The global 本地显示缩放 (设置 › 显示): mode and custom percent. */
export interface RdpGlobalLocalView {
  mode: string;
  percent: number;
}

export function readRdpGlobalLocalView(context: common.Context): RdpGlobalLocalView {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: APP_PREFS });
    const mode: preferences.ValueType = prefs.getSync('remoteDisplayScaleMode', 'fit');
    const percent: preferences.ValueType = prefs.getSync('remoteDisplayCustomScalePercent', 100);
    return {
      mode: typeof mode === 'string' && mode !== '' ? mode as string : 'fit',
      percent: typeof percent === 'number' && Number.isFinite(percent as number) ?
        Math.max(50, Math.min(300, Math.round(percent as number))) : 100
    };
  } catch (_error) {
    return { mode: 'fit', percent: 100 };
  }
}

/**
 * The host's profile with `fields` no longer explicit: those fields take the 设置 default again (local view: the
 * global 显示缩放). Saved; false when the profile could not be read or written. A host without a profile has nothing
 * to reset (true).
 */
export function resetRdpDisplayProfileFields(context: common.Context, ref: HostSessionHostRef,
  fields: string[]): boolean {
  const store: RemoteDisplayProfileStore = new RemoteDisplayProfileStore();
  store.init(context);
  const scope: RemoteDisplayProfileScope = rdpDisplayProfileScopeOf(ref);
  const stored: RemoteDisplayProfile | null = store.load(scope);
  if (stored === null) { return true; }
  stored.explicitFields = withRemoteDisplayExplicitFields(remoteDisplayExplicitFields(stored), fields, false);
  if (fields.indexOf('localView') >= 0) {
    const global: RdpGlobalLocalView = readRdpGlobalLocalView(context);
    stored.localViewMode = global.mode;
    stored.localViewCustomPercent = global.percent;
  }
  const defaults: RemoteDisplayProfile | null = store.loadDisplayDefaults(scope.protocol, {
    ownerScopeId: scope.ownerScopeId, deviceScope: scope.deviceScope
  });
  const next: RemoteDisplayProfile = adoptRemoteDisplayDefaults(stored, defaults);
  next.updatedAt = Math.max(next.createdAt, Date.now());
  return store.upsert(scope, next);
}

/** 设为所有主机默认 of the display scheme (or the local view): the host's values become the default it then follows. */
export function applyRdpDisplayProfileToAll(context: common.Context, ref: HostSessionHostRef, itemKey: string): boolean {
  const store: RemoteDisplayProfileStore = new RemoteDisplayProfileStore();
  store.init(context);
  const scope: RemoteDisplayProfileScope = rdpDisplayProfileScopeOf(ref);
  const stored: RemoteDisplayProfile | null = store.load(scope);
  if (stored === null) { return false; }
  if (itemKey === RDP_HS_LOCAL_VIEW) {
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: APP_PREFS });
      prefs.putSync('remoteDisplayScaleMode', stored.localViewMode);
      prefs.putSync('remoteDisplayCustomScalePercent', stored.localViewCustomPercent);
      prefs.flushSync();
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'local view default write failed');
      return false;
    }
    AppStorage.setOrCreate<string>('remoteDisplayScaleMode', stored.localViewMode);
    AppStorage.setOrCreate<number>('remoteDisplayCustomScalePercent', stored.localViewCustomPercent);
    return resetRdpDisplayProfileFields(context, ref, ['localView']);
  }
  const defaults: RemoteDisplayProfile = adoptRemoteDisplayDefaults(stored, null);
  defaults.hostId = RDP_DISPLAY_DEFAULTS_HOST_ID;
  defaults.profileId = 'settings-default';
  defaults.explicitFields = [];
  defaults.updatedAt = Math.max(defaults.createdAt, Date.now());
  if (!store.saveDisplayDefaults(scope.protocol, { ownerScopeId: scope.ownerScopeId, deviceScope: scope.deviceScope },
    defaults)) {
    return false;
  }
  return resetRdpDisplayProfileFields(context, ref, remoteDisplaySchemeFields(scope.protocol));
}

/** Whether the host set the item's display-profile fields on its own. */
export function rdpDisplayProfileOverridden(context: common.Context, ref: HostSessionHostRef, itemKey: string): boolean {
  const store: RemoteDisplayProfileStore = new RemoteDisplayProfileStore();
  store.init(context);
  const stored: RemoteDisplayProfile | null = store.load(rdpDisplayProfileScopeOf(ref));
  if (stored === null) { return false; }
  const explicit: string[] = remoteDisplayExplicitFields(stored);
  return fieldsOf(itemKey, displayProtocolOf(ref)).some((field: string): boolean => explicit.indexOf(field) >= 0);
}

class DisplayProfileAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = RDP_ONLY;
  private readonly context: common.Context;

  constructor(context: common.Context, protocols: HostSessionProtocol[]) {
    this.context = context;
    this.protocols = protocols;
  }

  isOverridden(host: HostSessionHostRef, itemKey: string): boolean {
    return rdpDisplayProfileOverridden(this.context, host, itemKey);
  }

  read(host: HostSessionHostRef, itemKey: string): HostSessionValue | undefined {
    if (itemKey !== RDP_HS_LOCAL_VIEW) { return undefined; }
    const store: RemoteDisplayProfileStore = new RemoteDisplayProfileStore();
    store.init(this.context);
    const stored: RemoteDisplayProfile | null = store.load(rdpDisplayProfileScopeOf(host));
    return stored === null ? undefined : stored.localViewMode;
  }

  reset(host: HostSessionHostRef, itemKey: string): boolean {
    return resetRdpDisplayProfileFields(this.context, host, fieldsOf(itemKey, displayProtocolOf(host)));
  }

  applyToAll(host: HostSessionHostRef, itemKey: string): boolean {
    return applyRdpDisplayProfileToAll(this.context, host, itemKey);
  }
}

class GraphicsModeAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = RDP_ONLY;
  private readonly context: common.Context;

  constructor(context: common.Context) { this.context = context; }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean {
    const host: RemoteHost | null = hostOf(ref);
    return host !== null && RdpGraphicsModePreference.read(this.context, ref.ownerScopeId, host) !== 'auto';
  }

  read(ref: HostSessionHostRef, _itemKey: string): HostSessionValue | undefined {
    const host: RemoteHost | null = hostOf(ref);
    if (host === null) { return undefined; }
    const mode: RdpGraphicsMode = RdpGraphicsModePreference.read(this.context, ref.ownerScopeId, host);
    return mode;
  }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    const host: RemoteHost | null = hostOf(ref);
    return host !== null && RdpGraphicsModePreference.set(this.context, ref.ownerScopeId, host, 'auto');
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

class TransportAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = RDP_ONLY;
  private readonly context: common.Context;

  constructor(context: common.Context) { this.context = context; }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean {
    const host: RemoteHost | null = hostOf(ref);
    return host !== null && RdpTransportPreference.read(this.context, ref.ownerScopeId, host) !== 'tcp';
  }

  read(ref: HostSessionHostRef, _itemKey: string): HostSessionValue | undefined {
    const host: RemoteHost | null = hostOf(ref);
    return host === null ? undefined : RdpTransportPreference.read(this.context, ref.ownerScopeId, host);
  }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    const host: RemoteHost | null = hostOf(ref);
    return host !== null && RdpTransportPreference.set(this.context, ref.ownerScopeId, host, 'tcp');
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

class SharedFolderAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = RDP_ONLY;
  private readonly context: common.Context;

  constructor(context: common.Context) { this.context = context; }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean {
    return RdpSharedFolderStore.hasRecord(this.context, ref.ownerScopeId, ref.hostId);
  }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    RdpSharedFolderStore.remove(this.context, ref.ownerScopeId, ref.hostId);
    return !RdpSharedFolderStore.hasRecord(this.context, ref.ownerScopeId, ref.hostId);
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}


/** Registers the RDP adapters on the catalog (HostSessionOverrideRuntime, once per process). */
export function registerRdpHostSessionAdapters(context: common.Context, catalog: HostSessionSettingCatalog): void {
  catalog.registerExternal(RDP_ADAPTER_DISPLAY_PROFILE, new DisplayProfileAdapter(context, RDP_ONLY));
  // RustDesk display profiles (M4): same store and rules, its own defaults.
  catalog.registerExternal(RUSTDESK_ADAPTER_DISPLAY_PROFILE, new DisplayProfileAdapter(context, ['rustdesk']));
  catalog.registerExternal(RDP_ADAPTER_GRAPHICS_MODE, new GraphicsModeAdapter(context));
  catalog.registerExternal(RDP_ADAPTER_TRANSPORT, new TransportAdapter(context));
  catalog.registerExternal(RDP_ADAPTER_SHARED_FOLDER, new SharedFolderAdapter(context));
}
