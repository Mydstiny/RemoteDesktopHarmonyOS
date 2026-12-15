/**
 * RustDeskHostSessionAdapters.ets — RustDesk per-host values the override layer only indexes (plan 2026-12-09 §9.4,
 * M4).
 *
 * - rustdesk-display-profile: registered by RdpHostSessionAdapters (one display-profile adapter for both protocols).
 * - rustdesk-host-local: two fields of the host record that stay on this device (HostLocalPersonalizationPolicy):
 *   画面翻转 (`rustdeskDesktopFlipMode`, PC) and 手机方向 (`rustdeskAdaptiveOrientation`, an Android peer on a
 *   phone or tablet). They have no global default, so they are never applied to all hosts; 恢复跟随全局 puts the
 *   built-in value back (no flip, landscape). HostDuplicateLocalSettings / HostDeletionCascadeService already copy
 *   and clear the host record, so no copy / clear here.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RemoteHost } from '../../model/RemoteHost';
import { HostSyncService } from '../HostSyncService';
import { normalizeRustDeskDesktopFlipMode } from '../RustDeskDesktopFlipPolicy';
import {
  HostSessionExternalAdapter,
  HostSessionHostRef,
  HostSessionSettingCatalog,
  RUSTDESK_ADAPTER_HOST_LOCAL,
  RUSTDESK_HS_DESKTOP_FLIP,
  RUSTDESK_HS_PHONE_ORIENTATION
} from './HostSessionSettingCatalog';
import { HostSessionProtocol, HostSessionValue } from './HostSessionSettingPolicy';

const DOMAIN: number = 0x0001;
const TAG: string = 'RustDeskHostSession';
const RUSTDESK_ONLY: HostSessionProtocol[] = ['rustdesk'];
/** The flip value of a host that never flipped (RustDeskDesktopFlipPolicy). */
export const RUSTDESK_FLIP_DEFAULT: string = 'reset';

function savedHost(hostId: string): RemoteHost | null {
  try {
    const host: RemoteHost | undefined = HostSyncService.getInstance().getHost(hostId);
    return host !== undefined && host.protocol === 'rustdesk' ? host : null;
  } catch (_error) {
    return null;
  }
}

/** Whether a host-record field differs from its built-in value (shown as the host's own). */
export function rustDeskHostLocalOverridden(itemKey: string, flipMode: string, adaptiveOrientation: boolean): boolean {
  if (itemKey === RUSTDESK_HS_DESKTOP_FLIP) {
    return normalizeRustDeskDesktopFlipMode(flipMode) !== RUSTDESK_FLIP_DEFAULT;
  }
  if (itemKey === RUSTDESK_HS_PHONE_ORIENTATION) { return adaptiveOrientation; }
  return false;
}

class HostLocalAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = RUSTDESK_ONLY;

  isOverridden(ref: HostSessionHostRef, itemKey: string): boolean {
    const host: RemoteHost | null = savedHost(ref.hostId);
    return host !== null &&
      rustDeskHostLocalOverridden(itemKey, host.rustdeskDesktopFlipMode, host.rustdeskAdaptiveOrientation);
  }

  read(ref: HostSessionHostRef, itemKey: string): HostSessionValue | undefined {
    const host: RemoteHost | null = savedHost(ref.hostId);
    if (host === null) { return undefined; }
    if (itemKey === RUSTDESK_HS_DESKTOP_FLIP) { return normalizeRustDeskDesktopFlipMode(host.rustdeskDesktopFlipMode); }
    if (itemKey === RUSTDESK_HS_PHONE_ORIENTATION) { return host.rustdeskAdaptiveOrientation; }
    return undefined;
  }

  reset(ref: HostSessionHostRef, itemKey: string): boolean {
    const host: RemoteHost | null = savedHost(ref.hostId);
    if (host === null) { return false; }
    const next: RemoteHost = host.runtimeClone();
    if (itemKey === RUSTDESK_HS_DESKTOP_FLIP) { next.rustdeskDesktopFlipMode = RUSTDESK_FLIP_DEFAULT; }
    else if (itemKey === RUSTDESK_HS_PHONE_ORIENTATION) { next.rustdeskAdaptiveOrientation = false; }
    else { return false; }
    const saved: boolean = HostSyncService.getInstance().updateHost(next);
    if (!saved) { hilog.warn(DOMAIN, TAG, 'host-local reset not saved key=' + itemKey); }
    return saved;
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

/** Registers the RustDesk host-record adapter (HostSessionOverrideRuntime, once per process). */
export function registerRustDeskHostSessionAdapters(catalog: HostSessionSettingCatalog): void {
  catalog.registerExternal(RUSTDESK_ADAPTER_HOST_LOCAL, new HostLocalAdapter());
}
