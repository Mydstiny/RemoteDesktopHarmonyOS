import { RemoteHost } from '../model/RemoteHost';
import { RustDeskProPeer } from '../model/RustDeskProModels';

export interface RustDeskProReconcileResult {
  syncWarningCode?: string
  syncWarning?: string
  hosts: RemoteHost[]
  addedIds: string[]
  updatedIds: string[]
  missingIds: string[]
  /** Manual relay hosts for the same peer that the sync now manages, keeping their id and local settings. */
  adoptedIds: string[]
  /** Untouched sync-created twins folded into an adopted manual host; the caller deletes them. */
  removedIds: string[]
  /** For each removedIds entry, at the same index, the manual host it was folded into. */
  mergedIntoIds: string[]
}

/** RustDesk IDs are shown and often typed in groups ("152 450 937 4"); compare them without the spaces. */
export function normalizeRustDeskPeerId(value: string): string {
  return value.replace(/\s+/g, '');
}

/**
 * A manual (not Pro-managed) RustDesk host that reaches the same peer through the same relay as the address book.
 * Direct hosts are a different route the user chose on purpose: they do not count.
 */
export function isManualRustDeskRelayTwin(host: RemoteHost, relayId: string, peerId: string): boolean {
  const normalized: string = normalizeRustDeskPeerId(peerId);
  return host.protocol === 'rustdesk' && host.sourceType !== 'rustdesk_pro' && !host.rustdeskProManaged &&
    !host.rustdeskDirectEnabled && host.rustdeskRelayId === relayId && normalized.length > 0 &&
    normalizeRustDeskPeerId(host.customHostname) === normalized;
}

export function rustDeskProHostId(relayId: string, accountId: string, peerId: string): string {
  return 'rdpro_' + encodeURIComponent(relayId + ':' + accountId + ':' + peerId);
}

/** Managed rendezvous routes stay server-owned; a LAN direct endpoint is local and editable. */
export function shouldPreserveManagedRustDeskRoute(managed: boolean, directEnabled: boolean): boolean {
  return managed && !directEnabled;
}

function peerLabel(peer: RustDeskProPeer): string {
  if (peer.alias.length > 0) { return peer.alias; }
  if (peer.hostname.length > 0) { return peer.hostname; }
  return peer.id;
}

/**
 * A Pro record exactly as the sync created it: never connected, renamed, grouped, locked or given a password of its
 * own, and nothing else (2FA, groups, tags, workspaces) refers to it. Only such a twin may be folded away.
 */
function isUntouchedSyncRecord(host: RemoteHost, relayId: string, accountId: string, peer: RustDeskProPeer,
  isReferenced: (hostId: string) => boolean): boolean {
  const peerId: string = peer.id.trim();
  return host.id === rustDeskProHostId(relayId, accountId, peerId) && host.lastConnected === 0 &&
    host.groupId === '' && !host.locked && (host.label === peerLabel(peer) || host.label === peerId) &&
    (host.password === '' || host.password === peer.password) && !isReferenced(host.id);
}

function preferredTwin(candidates: RemoteHost[]): RemoteHost {
  let best: RemoteHost = candidates[0];
  for (let i = 1; i < candidates.length; i++) {
    const next: RemoteHost = candidates[i];
    if (next.lastConnected > best.lastConnected ||
      (next.lastConnected === best.lastConnected && next.createdAt < best.createdAt)) {
      best = next;
    }
  }
  return best;
}

function isManagedByAccount(host: RemoteHost, relayId: string, accountId: string): boolean {
  return host.protocol === 'rustdesk' && host.sourceType === 'rustdesk_pro' &&
    host.rustdeskRelayId === relayId && host.rustdeskProAccountId === accountId && host.rustdeskProManaged;
}

export function reconcileRustDeskProHosts(existing: RemoteHost[], relayId: string, accountId: string,
  peers: RustDeskProPeer[], syncedAt: number, relayHost: string = '', relayPort: number = 21116,
  isReferenced: (hostId: string) => boolean = (_hostId: string): boolean => true): RustDeskProReconcileResult {
  let hosts: RemoteHost[] = existing.map((host: RemoteHost): RemoteHost => host.runtimeClone());
  const byPeer: Map<string, RemoteHost> = new Map();
  for (let i = 0; i < hosts.length; i++) {
    if (isManagedByAccount(hosts[i], relayId, accountId)) {
      const peerId = hosts[i].rustdeskProPeerId.length > 0 ? hosts[i].rustdeskProPeerId : hosts[i].customHostname;
      if (peerId.length > 0) { byPeer.set(peerId, hosts[i]); }
    }
  }

  const seen: Set<string> = new Set();
  const addedIds: string[] = [];
  const updatedIds: string[] = [];
  const adoptedIds: string[] = [];
  const removedIds: string[] = [];
  const mergedIntoIds: string[] = [];
  for (let i = 0; i < peers.length; i++) {
    const peer = peers[i];
    const peerId = peer.id.trim();
    if (peerId.length === 0 || seen.has(peerId)) { continue; }
    seen.add(peerId);
    let host = byPeer.get(peerId);
    // The same device added by hand through this relay: manage that record instead of listing it twice. Its id,
    // label, password, group and auth choice stay; only the server-owned routing fields below are refreshed.
    const twins: RemoteHost[] = hosts.filter((candidate: RemoteHost): boolean =>
      isManualRustDeskRelayTwin(candidate, relayId, peerId));
    let adopted: boolean = false;
    if (twins.length > 0) {
      const twin: RemoteHost = preferredTwin(twins);
      if (!host) {
        host = twin;
        adopted = true;
      } else if (isUntouchedSyncRecord(host, relayId, accountId, peer, isReferenced)) {
        // An earlier sync already listed the peer a second time. That copy holds nothing of the user's: fold it.
        const duplicateId: string = host.id;
        hosts = hosts.filter((candidate: RemoteHost): boolean => candidate.id !== duplicateId);
        removedIds.push(duplicateId);
        mergedIntoIds.push(twin.id);
        host = twin;
        adopted = true;
      }
      // Otherwise the user has made the Pro copy their own; keep both rather than drop anything.
    }
    if (adopted && host) {
      byPeer.set(peerId, host);
      adoptedIds.push(host.id);
      updatedIds.push(host.id);
    } else if (!host) {
      host = new RemoteHost();
      host.id = rustDeskProHostId(relayId, accountId, peerId);
      host.label = peerLabel(peer);
      host.host = relayHost;
      host.port = relayPort > 0 ? relayPort : 21116;
      host.protocol = 'rustdesk';
      host.password = peer.password;
      host.rustdeskPasswordMode = 0;
      // Server Pro 地址簿经常不返回远端密码；新导入主机默认走官方的点击批准路径。
      host.rustdeskAuthMode = peer.password.length > 0 ? 'password' : 'request_approval';
      host.sourceType = 'rustdesk_pro';
      host.rustdeskProManaged = true;
      host.rustdeskProAccountId = accountId;
      host.rustdeskProPeerId = peerId;
      host.rustdeskProPlatform = peer.platform;
      host.createdAt = syncedAt;
      hosts.push(host);
      byPeer.set(peerId, host);
      addedIds.push(host.id);
    } else {
      updatedIds.push(host.id);
    }
    // Server-owned routing identity only. Local label/group/password/display settings stay intact.
    host.customHostname = peerId;
    // The peer API returns the remote ID, not the rendezvous endpoint. Keep
    // the endpoint on every managed record so an imported host can connect
    // without requiring a manual edit first.
    if (relayHost.length > 0) { host.host = relayHost; }
    if (relayPort > 0) { host.port = relayPort; }
    host.rustdeskRelayId = relayId;
    host.rustdeskAccountId = accountId;
    host.sourceType = 'rustdesk_pro';
    host.rustdeskProManaged = true;
    host.rustdeskProAccountId = accountId;
    host.rustdeskProPeerId = peerId;
    host.rustdeskProPlatform = peer.platform;
    // The address-book timestamp describes the server snapshot, not the peer's
    // liveness. Clear the old value so the homepage cannot show a freshly
    // synchronized but unreachable peer as online.
    host.rustdeskProLastSeenAt = 0;
    host.rustdeskProSyncError = 'probe_pending';
    // A sync may provide a password for a newly imported peer, but it must not
    // replace a password that the user has already entered locally.
    const passwordConfigured: boolean = host.password.length > 0 || host.passwordConfigured;
    if (!passwordConfigured && peer.password.length > 0) {
      host.password = peer.password;
      host.passwordConfigured = true;
    }
    // A host the user added by hand keeps the sign-in they chose for it; the defaults are for sync-created records.
    if (adopted || !host.id.startsWith('rdpro_')) {
      continue;
    }
    if (peer.password.length === 0 && !passwordConfigured) {
      // 空密码没有可用的设备凭据；只要用户没有保存密码，就使用官方点击批准闭环。
      host.rustdeskAuthMode = 'request_approval';
    } else if (peer.password.length > 0 && host.rustdeskAuthMode !== 'request_approval') {
      host.rustdeskAuthMode = 'password';
    }
  }

  const missingIds: string[] = [];
  byPeer.forEach((host: RemoteHost, peerId: string): void => {
    if (!seen.has(peerId)) {
      host.rustdeskProSyncError = 'not_seen';
      missingIds.push(host.id);
    }
  });
  return { hosts, addedIds, updatedIds, missingIds, adoptedIds, removedIds, mergedIntoIds };
}
