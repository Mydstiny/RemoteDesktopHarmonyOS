import { connection } from '@kit.NetworkKit';
import { MoonlightMeteredNetworkPolicy } from '../model/MoonlightModels';
import { MoonlightOnLinkAddress, moonlightHostIsOnLink } from './MoonlightLanMeteringPolicy';

/** The default network a Moonlight launch was approved on (metered-network policy). */
export interface MoonlightLaunchNetwork {
  id: number;
  cost: 'unmetered' | 'metered' | 'unknown';
  policy: 'allow' | 'ask' | 'deny';
}

export function moonlightLaunchNetwork(policy: MoonlightMeteredNetworkPolicy): MoonlightLaunchNetwork {
  let id: number = -1;
  try { id = connection.getDefaultNetSync().netId; } catch (_error) {}
  let cost: 'unmetered' | 'metered' | 'unknown' = 'unknown';
  if (id > 0) {
    try {
      const metered = connection.isDefaultNetMeteredSync();
      const observed = connection.getDefaultNetSync().netId;
      if (observed === id) { cost = metered ? 'metered' : 'unmetered'; }
      else { id = -1; }
    } catch (_error) {}
  }
  return { id: id, cost: cost, policy: policy };
}

/**
 * A metered Wi-Fi or wired network still costs nothing when the host is on the same subnet and reached directly:
 * the stream stays on the local network.
 */
export function moonlightNetworkForHost(policy: MoonlightMeteredNetworkPolicy, hostId: string,
  hostAddress: string): MoonlightLaunchNetwork {
  const network: MoonlightLaunchNetwork = moonlightLaunchNetwork(policy);
  if (network.cost !== 'metered' || network.id <= 0) { return network; }
  try {
    const handle = connection.getDefaultNetSync();
    const bearers = connection.getNetCapabilitiesSync(handle).bearerTypes;
    const local: boolean = handle.netId === network.id && bearers.length > 0 && bearers.every(
      (bearer: connection.NetBearType): boolean => bearer === connection.NetBearType.BEARER_WIFI ||
        bearer === connection.NetBearType.BEARER_ETHERNET);
    if (!local) { return network; }
    const links: MoonlightOnLinkAddress[] = connection.getConnectionPropertiesSync(handle).linkAddresses.map(
      (item: connection.LinkAddress): MoonlightOnLinkAddress => ({
        address: item.address.address, prefixLength: item.prefixLength
      }));
    if (moonlightHostIsOnLink(hostAddress, links)) { network.cost = 'unmetered'; }
  } catch (_error) {}
  return network;
}

export function moonlightLaunchNetworkEquals(left: MoonlightLaunchNetwork,
  right: MoonlightLaunchNetwork): boolean {
  return left.id >= 0 && left.id === right.id && left.cost === right.cost && left.policy === right.policy;
}
