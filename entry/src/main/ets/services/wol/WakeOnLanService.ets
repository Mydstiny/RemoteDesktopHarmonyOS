import { connection, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  buildMagicPacket,
  buildWakeTargets,
  lanPrefixOf,
  normalizeMacAddress,
  parseIpv4,
  WAKE_ROUND_INTERVAL_MS,
  WAKE_SEND_ROUNDS,
  WakeTarget
} from './WakeOnLanPolicy';

const TAG: string = 'WakeOnLan';
const DOMAIN: number = 0x0001;

export interface LocalIpv4Info {
  address: string;
  prefixLength: number;
}

export interface WakeSendRequest {
  mac: string;
  port: number;
  customBroadcast: string;
  lastAddress: string;
}

export type WakeSendErrorCode = '' | 'E-WOL-MAC' | 'E-WOL-SOCKET' | 'E-WOL-SEND' | 'E-WOL-RELAY';

export interface WakeSendResult {
  ok: boolean;
  /** Packets that the stack accepted (targets × rounds at most). */
  sent: number;
  targets: number;
  errorCode: WakeSendErrorCode;
  local: LocalIpv4Info;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, ms); });
}

/** IPv4 + prefix length of the default network; empty when unavailable (no network, IPv6-only). */
export async function readLocalIpv4(): Promise<LocalIpv4Info> {
  const empty: LocalIpv4Info = { address: '', prefixLength: 0 };
  try {
    const handle: connection.NetHandle = await connection.getDefaultNet();
    if (handle === undefined || handle === null || handle.netId === 0) { return empty; }
    const props: connection.ConnectionProperties = await connection.getConnectionProperties(handle);
    for (let i: number = 0; i < props.linkAddresses.length; i++) {
      const link: connection.LinkAddress = props.linkAddresses[i];
      if (parseIpv4(link.address.address).length === 4) {
        return { address: link.address.address, prefixLength: link.prefixLength };
      }
    }
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'readLocalIpv4 failed code=%{public}s', String((err as BusinessError).code));
  }
  return empty;
}

/** The LAN the phone is on right now as `a.b.c.d/len`, '' when unknown. */
export async function currentLanPrefix(): Promise<string> {
  const local: LocalIpv4Info = await readLocalIpv4();
  return lanPrefixOf(local.address, local.prefixLength);
}

async function resolveTargetAddress(address: string): Promise<string> {
  if (parseIpv4(address).length === 4) { return address; }
  try {
    const addresses: connection.NetAddress[] = await connection.getAddressesByName(address);
    for (let i: number = 0; i < addresses.length; i++) {
      if (parseIpv4(addresses[i].address).length === 4) { return addresses[i].address; }
    }
  } catch (_err) { /* unresolved custom names are skipped */ }
  return '';
}

function udpBind(udp: socket.UDPSocket): Promise<void> {
  return udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
}

function udpSend(udp: socket.UDPSocket, data: ArrayBuffer, target: WakeTarget, address: string): Promise<boolean> {
  return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
    try {
      udp.send({ data: data, address: { address: address, port: target.port, family: 1 } },
        (err: BusinessError): void => { resolve(!err); });
    } catch (_err) {
      resolve(false);
    }
  });
}

/**
 * Sends the magic packet to every target, three rounds 300 ms apart.
 * HarmonyOS refuses broadcast until `broadcast: true` is set after bind.
 */
export async function sendWakeOnLan(request: WakeSendRequest): Promise<WakeSendResult> {
  const local: LocalIpv4Info = await readLocalIpv4();
  const mac: string = normalizeMacAddress(request.mac);
  if (mac.length === 0) {
    return { ok: false, sent: 0, targets: 0, errorCode: 'E-WOL-MAC', local: local };
  }
  const targets: WakeTarget[] = buildWakeTargets({
    port: request.port, localIpv4: local.address, localPrefixLength: local.prefixLength,
    customBroadcast: request.customBroadcast, lastAddress: request.lastAddress
  });
  const resolved: string[] = [];
  for (let i: number = 0; i < targets.length; i++) {
    resolved.push(await resolveTargetAddress(targets[i].address));
  }
  const packet: ArrayBuffer = buildMagicPacket(mac);
  let udp: socket.UDPSocket | null = null;
  let sent: number = 0;
  try {
    udp = socket.constructUDPSocketInstance();
    await udpBind(udp);
    await udp.setExtraOptions({ broadcast: true });
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'socket setup failed code=%{public}s', String((err as BusinessError).code));
    if (udp !== null) { try { await udp.close(); } catch (_e) { /* ignore */ } }
    return { ok: false, sent: 0, targets: targets.length, errorCode: 'E-WOL-SOCKET', local: local };
  }
  for (let round: number = 0; round < WAKE_SEND_ROUNDS; round++) {
    for (let i: number = 0; i < targets.length; i++) {
      if (resolved[i].length === 0) { continue; }
      if (await udpSend(udp, packet, targets[i], resolved[i])) { sent++; }
    }
    if (round < WAKE_SEND_ROUNDS - 1) { await sleep(WAKE_ROUND_INTERVAL_MS); }
  }
  try { await udp.close(); } catch (_e) { /* ignore */ }
  hilog.info(DOMAIN, TAG, 'magic packet sent=%{public}d targets=%{public}d prefix=%{public}d',
    sent, targets.length, local.prefixLength);
  return {
    ok: sent > 0, sent: sent, targets: targets.length, errorCode: sent > 0 ? '' : 'E-WOL-SEND', local: local
  };
}
