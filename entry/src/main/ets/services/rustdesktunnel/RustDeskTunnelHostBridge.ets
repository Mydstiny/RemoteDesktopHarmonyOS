import { RemoteHost } from '../../model/RemoteHost';

/**
 * What HostSyncService needs from the tunnel owner without importing it (the owner imports HostSyncService to
 * resolve the linked RustDesk host). Registered by RustDeskTunnelHostService.init(). With nothing registered every
 * lookup is empty and every write is refused: a tunnel host is then simply absent, never a plain host.
 */
export interface RustDeskTunnelHostBridge {
  /** The projection of an `rdssh:` host (drafts included), or undefined. */
  projectedHost(listId: string): RemoteHost | undefined;
  /** The white-listed save of an `rdssh:` host (host-key pin, label, group, observed values). */
  applyProjection(edited: RemoteHost): boolean;
  /** The observed values of an `rdssh:` host. */
  observe(listId: string, lastConnected: number, lastLatency: number, lastHealth: number): boolean;
}

let registeredBridge: RustDeskTunnelHostBridge | null = null;

export function setRustDeskTunnelHostBridge(bridge: RustDeskTunnelHostBridge | null): void {
  registeredBridge = bridge;
}

export function rustDeskTunnelHostBridge(): RustDeskTunnelHostBridge | null {
  return registeredBridge;
}
