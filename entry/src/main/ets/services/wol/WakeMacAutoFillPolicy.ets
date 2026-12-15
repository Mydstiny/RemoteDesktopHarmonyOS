/**
 * Decides when a MAC learned on the LAN (RustDesk discovery) may be written
 * into a saved host's Wake-on-LAN settings. Pure; callers persist the result.
 */
import {
  HostWakeConfig,
  cloneHostWakeConfig,
  parseHostWakeConfig,
  serializeHostWakeConfig
} from '../../model/HostWakeConfig';
import { ipv4InLanPrefix, normalizeMacAddress } from './WakeOnLanPolicy';

export interface WakeAutoFillHost {
  hostId: string;
  /** RustDesk ID as shown to the user (spaces allowed). */
  rustDeskId: string;
  wakeOnLan: string;
}

export interface WakeAutoFillPeer {
  peerId: string;
  mac: string;
  /** LAN address the peer answered from. */
  address: string;
}

export interface WakeAutoFillUpdate {
  hostId: string;
  wakeOnLan: string;
}

function compactId(value: string): string {
  return value.replace(/\s/g, '');
}

/**
 * Returns the new serialized config, or '' when nothing should change.
 * - A MAC the user typed is never overwritten.
 * - A never-configured host is switched on, so the wake action appears.
 * - A host the user switched off stays off; only its MAC is refreshed.
 */
export function wakeConfigWithDiscoveredMac(current: string, mac: string, lanPrefix: string): string {
  const canonical: string = normalizeMacAddress(mac);
  if (canonical.length === 0) { return ''; }
  const config: HostWakeConfig = parseHostWakeConfig(current);
  if (config.macSource === 'manual' && config.mac.length > 0) { return ''; }
  const next: HostWakeConfig = cloneHostWakeConfig(config);
  if (current.length === 0) { next.enabled = true; }
  next.mac = canonical;
  next.macSource = 'rustdeskLan';
  if (lanPrefix.length > 0) { next.lanPrefix = lanPrefix; }
  const serialized: string = serializeHostWakeConfig(next);
  return serialized === current ? '' : serialized;
}

/** Match discovered peers to saved RustDesk hosts by ID. */
export function wakeAutoFillUpdates(hosts: WakeAutoFillHost[], peers: WakeAutoFillPeer[],
  localLanPrefix: string): WakeAutoFillUpdate[] {
  const updates: WakeAutoFillUpdate[] = [];
  for (let i: number = 0; i < peers.length; i++) {
    const peerId: string = compactId(peers[i].peerId);
    if (peerId.length === 0 || normalizeMacAddress(peers[i].mac).length === 0) { continue; }
    const prefix: string = localLanPrefix.length > 0 && ipv4InLanPrefix(peers[i].address, localLanPrefix) ?
      localLanPrefix : '';
    for (let j: number = 0; j < hosts.length; j++) {
      if (compactId(hosts[j].rustDeskId) !== peerId) { continue; }
      const next: string = wakeConfigWithDiscoveredMac(hosts[j].wakeOnLan, peers[i].mac, prefix);
      if (next.length > 0) { updates.push({ hostId: hosts[j].hostId, wakeOnLan: next }); }
    }
  }
  return updates;
}

/** Record the LAN a host was just reached on, without touching anything else. */
export function wakeConfigWithLanPrefix(current: string, lanPrefix: string): string {
  if (current.length === 0 || lanPrefix.length === 0) { return ''; }
  const config: HostWakeConfig = parseHostWakeConfig(current);
  if (config.lanPrefix === lanPrefix) { return ''; }
  const next: HostWakeConfig = cloneHostWakeConfig(config);
  next.lanPrefix = lanPrefix;
  return serializeHostWakeConfig(next);
}
