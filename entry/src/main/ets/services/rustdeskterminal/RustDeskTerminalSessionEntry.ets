import { DEBUG } from 'BuildProfile';
import { RUSTDESK_CHANNEL_RELEASE_OPEN } from '../ReleaseFeatureSwitches';
import { AccountSessionCoordinator } from '../AccountSessionCoordinator';
import { AccountSessionLease } from '../AccountScopePolicy';
import { CloudStore } from '../CloudStore';
import { ExtensionLoader } from '../ExtensionLoader';
import { RemoteSessionTransitionGate } from '../RemoteSessionTransitionGate';
import { RustDeskTunnelHostService } from '../rustdesktunnel/RustDeskTunnelHostService';
import { rustDeskTunnelDeviceRouteKey } from '../rustdesktunnel/RustDeskTunnelHostPolicy';
import { RustDeskTerminalHandoff } from './RustDeskTerminalHandoff';
import { rustDeskTerminalOffered } from './RustDeskTerminalPolicy';

/** What the session menu says before it ends the desktop session for the terminal. */
export const RUSTDESK_TERMINAL_FROM_SESSION_TITLE: string = 'RustDesk 终端';
export const RUSTDESK_TERMINAL_FROM_SESSION_NOTICE: string = '会先断开当前远程桌面，再回到主机列表打开 RustDesk 终端。';

/** Whether the RustDesk session menu shows "RustDesk 终端" (X3: Debug build and a native layer that serves it). */
export function rustDeskTerminalSessionEntryOffered(): boolean {
  return rustDeskTerminalOffered(DEBUG || RUSTDESK_CHANNEL_RELEASE_OPEN, ExtensionLoader.getInstance().rustDeskChannelCapabilities().effectiveMask);
}

/**
 * Leaves a note for the host list that the person wants the terminal of this RustDesk host. False (and no note) when
 * the entry is not offered or the session has no host id; the caller then does nothing.
 */
export function requestRustDeskTerminalFromSession(hostId: string, lease: AccountSessionLease,
  deviceRouteKey: string): boolean {
  if (!rustDeskTerminalSessionEntryOffered()) { return false; }
  if (!RemoteSessionTransitionGate.getInstance().newSessionAllowed() || !CloudStore.getInstance().isLeaseCurrent(lease)) {
    return false;
  }
  const scope = AccountSessionCoordinator.getInstance().currentScope();
  if (scope.ownerScopeId.trim() !== lease.ownerScopeId || scope.generation !== lease.generation) { return false; }
  if (deviceRouteKey === '' ||
    rustDeskTunnelDeviceRouteKey(RustDeskTunnelHostService.getInstance().linkedDeviceForHost(hostId)) !== deviceRouteKey) {
    return false;
  }
  return RustDeskTerminalHandoff.getInstance().put(lease.ownerScopeId, lease.generation, hostId, 'terminal', deviceRouteKey);
}
