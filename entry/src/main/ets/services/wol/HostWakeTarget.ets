import { RemoteHost } from '../../model/RemoteHost';
import { HostWakeConfig, parseHostWakeConfig } from '../../model/HostWakeConfig';
import { normalizeMacAddress, wakeProbePort, WakeProtocol } from './WakeOnLanPolicy';

/** What the wake flow needs to know about one saved host. */
export interface HostWakeTarget {
  hostId: string;
  name: string;
  protocol: WakeProtocol;
  /** Address probed for "online" after the packet; '' when only a relay presence check works. */
  probeAddress: string;
  probePort: number;
  /** Address the user connects to; used as the unicast fallback target. */
  lastAddress: string;
  config: HostWakeConfig;
  /** Route goes through 虚拟组网/proxy: a plain TCP probe to the LAN address may not reach it. */
  routed: boolean;
}

export function hostWakeProtocol(host: RemoteHost): WakeProtocol | '' {
  if (host.protocol === 'rdp' || host.protocol === 'vnc' || host.protocol === 'ssh' ||
    host.protocol === 'rustdesk') {
    return host.protocol as WakeProtocol;
  }
  return '';
}

/** Card/menu gate: a supported protocol with Wake-on-LAN on and a usable MAC. */
export function hostWakeReady(host: RemoteHost): boolean {
  if (hostWakeProtocol(host) === '' || host.wakeOnLan.length === 0) { return false; }
  const config: HostWakeConfig = parseHostWakeConfig(host.wakeOnLan);
  return config.enabled && normalizeMacAddress(config.mac).length > 0;
}

export function hostWakeTarget(host: RemoteHost): HostWakeTarget {
  const protocol: WakeProtocol | '' = hostWakeProtocol(host);
  const wakeProtocol: WakeProtocol = protocol === '' ? 'rdp' : protocol;
  let address: string = host.host.trim();
  let port: number = host.port;
  if (wakeProtocol === 'rustdesk') {
    address = host.rustdeskDirectEnabled ? host.rustdeskDirectHost.trim() : '';
    port = host.rustdeskDirectEnabled ? host.rustdeskDirectPort : 0;
  }
  return {
    hostId: host.id,
    name: host.label.trim().length > 0 ? host.label.trim() : address,
    protocol: wakeProtocol,
    probeAddress: address,
    probePort: wakeProbePort(wakeProtocol, port),
    lastAddress: address,
    config: parseHostWakeConfig(host.wakeOnLan),
    routed: hostWakeRouted(host)
  };
}

function hostWakeRouted(host: RemoteHost): boolean {
  return (host.protocol === 'rdp' && (host.gatewayHost ?? '').trim() !== '') ||
    (host.protocol === 'ssh' && (host.sshProxyType ?? 'direct') !== 'direct');
}

export type HostWakeProbePath = 'direct' | 'configured' | 'waiting';

export function hostWakeProbePath(target: HostWakeTarget): HostWakeProbePath {
  if (target.routed || target.probeAddress.length === 0) { return 'configured'; }
  return target.config.forceSshRelay === true ? 'waiting' : 'direct';
}
