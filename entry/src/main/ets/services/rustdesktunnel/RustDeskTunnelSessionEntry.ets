import { ExtensionLoader } from '../ExtensionLoader';
import { AccountSessionCoordinator } from '../AccountSessionCoordinator';
import { AccountSessionLease } from '../AccountScopePolicy';
import { CloudStore } from '../CloudStore';
import { RustDeskTunnelHostService } from './RustDeskTunnelHostService';
import { rustDeskTunnelDeviceRouteKey } from './RustDeskTunnelHostPolicy';
import { RustDeskTunnelSessionHandoff } from './RustDeskTunnelSessionHandoff';
import { rustDeskTunnelOptionOffered } from './RustDeskTunnelPresentationPolicy';
import { t } from '../i18n/I18nService';

/** What the session menu says before it ends the desktop session for the SSH entry. */
export const RUSTDESK_SSH_FROM_SESSION_TITLE: string = 'SSH 连接';
export const RUSTDESK_SSH_FROM_SESSION_NOTICE: string = '会先断开当前远程桌面，再回到主机列表打开 SSH 连接。';

/**
 * Whether the RustDesk session menu shows "SSH 连接" (X3: the same Debug / storage / native rule as every other
 * entry; Release builds never show it).
 */
export function rustDeskSshSessionEntryOffered(): boolean {
  return rustDeskTunnelOptionOffered(RustDeskTunnelHostService.getInstance().isAvailable(),
    (ExtensionLoader.getInstance().rustDeskChannelCapabilities().effectiveMask & 1) !== 0);
}

/**
 * Leaves a note for the host list that the person wants the SSH entry of this RustDesk host. False (and no note)
 * when the entry is not offered or the session has no host id; the caller then does nothing.
 */
export function requestRustDeskSshFromSession(hostId: string, lease: AccountSessionLease,
  deviceRouteKey: string): boolean {
  if (!rustDeskSshSessionEntryOffered() || !CloudStore.getInstance().isLeaseCurrent(lease)) { return false; }
  const scope = AccountSessionCoordinator.getInstance().currentScope();
  if (scope.ownerScopeId.trim() !== lease.ownerScopeId || scope.generation !== lease.generation) { return false; }
  if (deviceRouteKey === '' ||
    rustDeskTunnelDeviceRouteKey(RustDeskTunnelHostService.getInstance().linkedDeviceForHost(hostId)) !== deviceRouteKey) {
    return false;
  }
  return RustDeskTunnelSessionHandoff.getInstance().put(lease.ownerScopeId, lease.generation, hostId,
    Date.now(), deviceRouteKey);
}

/**
 * T6: what the session menu checks before it asks and before it ends the desktop session. The host list drops a note
 * for a host it cannot resolve, or one that is not a RustDesk host, without a word; by then the desktop session is
 * gone. `protocol` is the stored host's protocol, '' when the host could not be read (a host deleted meanwhile, a
 * locked store). Returns '' when the entry may go on, otherwise the toast text.
 */
export function rustDeskSessionEntryHostProblem(hostId: string, protocol: string): string {
  if (hostId === '' || protocol === '') { return t('rustdesk.rustdesktunnelsessionentry.507316', undefined, '找不到这台 RustDesk 主机，无法继续'); }
  if (protocol !== 'rustdesk') { return t('rustdesk.rustdesktunnelsessionentry.47c188', undefined, '这台主机不是 RustDesk 主机，无法继续'); }
  return '';
}
