/**
 * Pure Wake-on-LAN rules: MAC parsing, magic packet bytes, broadcast targets,
 * LAN matching and wake-progress timing. No I/O here so host tests can run it.
 */

export const MAGIC_PACKET_LENGTH: number = 102;
export const WAKE_SEND_ROUNDS: number = 3;
export const WAKE_ROUND_INTERVAL_MS: number = 300;
export const WAKE_PROBE_INTERVAL_MS: number = 2000;
export const WAKE_PROBE_TIMEOUT_MS: number = 120000;
export const WAKE_PROBE_CONNECT_TIMEOUT_MS: number = 1500;

export type WakeTargetKind = 'limited' | 'directed' | 'custom' | 'lastAddress';

export interface WakeTarget {
  address: string;
  port: number;
  kind: WakeTargetKind;
}

export interface WakeTargetInput {
  port: number;
  /** Local IPv4 of the active network, '' when unknown. */
  localIpv4: string;
  /** Prefix length of `localIpv4`, 0 when unknown. */
  localPrefixLength: number;
  customBroadcast: string;
  /** Host address the user connects to (IPv4 literal or name). */
  lastAddress: string;
}

const HEX: string = '0123456789ABCDEF';

/**
 * Accepts `AA:BB:CC:DD:EE:FF`, `AA-BB-…`, `AABB.CCDD.EEFF` and bare 12 hex digits.
 * Returns canonical upper-case colon form, or '' when the input is not a valid
 * unicast MAC (all-zero and broadcast addresses are rejected).
 */
export function normalizeMacAddress(input: string): string {
  const compact: string = input.trim().replace(/[:\-.\s]/g, '').toUpperCase();
  if (!/^[0-9A-F]{12}$/.test(compact)) { return ''; }
  if (compact === '000000000000' || compact === 'FFFFFFFFFFFF') { return ''; }
  const parts: string[] = [];
  for (let i: number = 0; i < 12; i += 2) { parts.push(compact.substring(i, i + 2)); }
  return parts.join(':');
}

export function macToBytes(mac: string): number[] {
  const canonical: string = normalizeMacAddress(mac);
  if (canonical.length === 0) { return []; }
  const bytes: number[] = [];
  const parts: string[] = canonical.split(':');
  for (let i: number = 0; i < parts.length; i++) {
    bytes.push(HEX.indexOf(parts[i].charAt(0)) * 16 + HEX.indexOf(parts[i].charAt(1)));
  }
  return bytes;
}

/** 6 × 0xFF followed by the MAC repeated 16 times. Empty array for an invalid MAC. */
export function buildMagicPacketBytes(mac: string): number[] {
  const macBytes: number[] = macToBytes(mac);
  if (macBytes.length !== 6) { return []; }
  const packet: number[] = [];
  for (let i: number = 0; i < 6; i++) { packet.push(0xFF); }
  for (let r: number = 0; r < 16; r++) {
    for (let i: number = 0; i < 6; i++) { packet.push(macBytes[i]); }
  }
  return packet;
}

export function buildMagicPacket(mac: string): ArrayBuffer {
  const bytes: number[] = buildMagicPacketBytes(mac);
  const buffer: ArrayBuffer = new ArrayBuffer(bytes.length);
  const view: Uint8Array = new Uint8Array(buffer);
  for (let i: number = 0; i < bytes.length; i++) { view[i] = bytes[i]; }
  return buffer;
}

export function parseIpv4(address: string): number[] {
  const text: string = address.trim();
  if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(text)) { return []; }
  const parts: string[] = text.split('.');
  const octets: number[] = [];
  for (let i: number = 0; i < 4; i++) {
    const value: number = Number.parseInt(parts[i], 10);
    if (value > 255) { return []; }
    octets.push(value);
  }
  return octets;
}

function octetsToNumber(octets: number[]): number {
  return ((octets[0] * 256 + octets[1]) * 256 + octets[2]) * 256 + octets[3];
}

function numberToIpv4(value: number): string {
  const a: number = Math.floor(value / 16777216) % 256;
  const b: number = Math.floor(value / 65536) % 256;
  const c: number = Math.floor(value / 256) % 256;
  const d: number = value % 256;
  return a.toString() + '.' + b.toString() + '.' + c.toString() + '.' + d.toString();
}

function hostBitsSize(prefixLength: number): number {
  return Math.pow(2, 32 - prefixLength);
}

/** Network base address as a number, or -1 when inputs are unusable. */
function networkBase(ip: string, prefixLength: number): number {
  const octets: number[] = parseIpv4(ip);
  if (octets.length !== 4 || !Number.isInteger(prefixLength) || prefixLength < 1 || prefixLength > 32) {
    return -1;
  }
  const size: number = hostBitsSize(prefixLength);
  const value: number = octetsToNumber(octets);
  return value - (value % size);
}

/** Subnet-directed broadcast (e.g. 192.168.1.255 for 192.168.1.20/24). '' for /31, /32 or bad input. */
export function directedBroadcast(ip: string, prefixLength: number): string {
  if (prefixLength > 30) { return ''; }
  const base: number = networkBase(ip, prefixLength);
  if (base < 0) { return ''; }
  return numberToIpv4(base + hostBitsSize(prefixLength) - 1);
}

/** `a.b.c.d/len` describing the LAN of `ip/prefixLength`; '' when unknown. */
export function lanPrefixOf(ip: string, prefixLength: number): string {
  const base: number = networkBase(ip, prefixLength);
  if (base < 0) { return ''; }
  return numberToIpv4(base) + '/' + prefixLength.toString();
}

/** True when `ip` lies inside a recorded `a.b.c.d/len` prefix. */
export function ipv4InLanPrefix(ip: string, lanPrefix: string): boolean {
  const slash: number = lanPrefix.indexOf('/');
  if (slash <= 0) { return false; }
  const prefixLength: number = Number.parseInt(lanPrefix.substring(slash + 1), 10);
  const recordedBase: number = networkBase(lanPrefix.substring(0, slash), prefixLength);
  if (recordedBase < 0) { return false; }
  return networkBase(ip, prefixLength) === recordedBase;
}

export type WakeLanMatch = 'same' | 'different' | 'unknown';

export type WakeSendPath = 'local' | 'relay' | 'relay_missing';

export function wakeSendPath(match: WakeLanMatch, forceRelay: boolean, hasRelay: boolean): WakeSendPath {
  if (forceRelay) { return hasRelay ? 'relay' : 'relay_missing'; }
  return hasRelay && match !== 'same' ? 'relay' : 'local';
}


export function wakeLanMatch(localIpv4: string, lanPrefix: string): WakeLanMatch {
  if (lanPrefix.length === 0 || parseIpv4(localIpv4).length !== 4) { return 'unknown'; }
  return ipv4InLanPrefix(localIpv4, lanPrefix) ? 'same' : 'different';
}

function isPrivateOrLinkLocal(octets: number[]): boolean {
  if (octets.length !== 4) { return false; }
  return octets[0] === 10 || (octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31) ||
    (octets[0] === 192 && octets[1] === 168) || (octets[0] === 169 && octets[1] === 254);
}

/**
 * Ordered, de-duplicated send list. Limited broadcast always; directed broadcast
 * when the local prefix is known; the user's custom address; and the last host
 * address as unicast only when it is a private IPv4 literal (a stale ARP entry
 * in the router occasionally still delivers it).
 */
export function buildWakeTargets(input: WakeTargetInput): WakeTarget[] {
  const port: number = Number.isInteger(input.port) && input.port >= 1 && input.port <= 65535 ? input.port : 9;
  const targets: WakeTarget[] = [];
  const seen: string[] = [];
  const add: (address: string, kind: WakeTargetKind) => void = (address: string, kind: WakeTargetKind): void => {
    const text: string = address.trim();
    if (text.length === 0 || seen.indexOf(text.toLowerCase()) >= 0) { return; }
    seen.push(text.toLowerCase());
    targets.push({ address: text, port: port, kind: kind });
  };
  add('255.255.255.255', 'limited');
  add(directedBroadcast(input.localIpv4, input.localPrefixLength), 'directed');
  add(input.customBroadcast, 'custom');
  if (isPrivateOrLinkLocal(parseIpv4(input.lastAddress))) { add(input.lastAddress, 'lastAddress'); }
  return targets;
}

export type WakeProtocol = 'rdp' | 'vnc' | 'ssh' | 'rustdesk' | 'moonlight';

/** TCP port that proves the host is up again for the given protocol. */
export function wakeProbePort(protocol: WakeProtocol, configuredPort: number): number {
  if (Number.isInteger(configuredPort) && configuredPort >= 1 && configuredPort <= 65535) {
    return configuredPort;
  }
  if (protocol === 'rdp') { return 3389; }
  if (protocol === 'vnc') { return 5900; }
  if (protocol === 'ssh') { return 22; }
  if (protocol === 'moonlight') { return 47989; }
  return 21118;
}

export type WakePhase = 'idle' | 'sending' | 'waiting' | 'online' | 'timeout' | 'failed';

/** Whole seconds elapsed for the progress label, clamped to the timeout. */
export function wakeElapsedSeconds(startedAtMs: number, nowMs: number): number {
  const elapsed: number = Math.max(0, Math.min(nowMs - startedAtMs, WAKE_PROBE_TIMEOUT_MS));
  return Math.floor(elapsed / 1000);
}

export function wakeProbeShouldContinue(startedAtMs: number, nowMs: number): boolean {
  return nowMs - startedAtMs < WAKE_PROBE_TIMEOUT_MS;
}

const RELAY_TEMPLATE_ALLOWED: RegExp = /^[A-Za-z0-9 _./{}=:-]*$/;

/**
 * Relay commands run over SSH. Templates may only use a conservative character
 * set and must contain `{mac}`; the MAC itself is canonical hex, so the expanded
 * command never carries shell metacharacters.
 */
export function relayTemplateIsValid(template: string): boolean {
  const text: string = template.trim();
  // Same rule as the native builder: {mac} required, {iface} not supported (write the interface name itself).
  return text.length > 0 && text.length <= 200 && RELAY_TEMPLATE_ALLOWED.test(text) &&
    text.indexOf('{mac}') >= 0 && text.indexOf('{iface}') < 0;
}

export function expandRelayTemplate(template: string, mac: string): string {
  const canonical: string = normalizeMacAddress(mac);
  if (canonical.length === 0 || !relayTemplateIsValid(template)) { return ''; }
  return template.trim().split('{mac}').join(canonical);
}

/** Auto-detect order for relays without a custom template; first that exists wins. */
export const RELAY_AUTO_COMMANDS: string[] = [
  'etherwake {mac}',
  'ether-wake {mac}',
  'busybox ether-wake {mac}',
  'wakeonlan {mac}',
  'wol {mac}'
];

/** Shell probe that prints the first available relay tool name, or nothing. */
export function relayDetectScript(): string {
  return 'for c in etherwake ether-wake wakeonlan wol; do command -v $c >/dev/null 2>&1 && { echo $c; exit 0; }; done; ' +
    'command -v busybox >/dev/null 2>&1 && busybox ether-wake --help >/dev/null 2>&1 && { echo busybox; exit 0; }; exit 1';
}

export function relayCommandForTool(tool: string, mac: string): string {
  const canonical: string = normalizeMacAddress(mac);
  if (canonical.length === 0) { return ''; }
  const name: string = tool.trim();
  if (name === 'busybox') { return 'busybox ether-wake ' + canonical; }
  if (name === 'etherwake' || name === 'ether-wake' || name === 'wakeonlan' || name === 'wol') {
    return name + ' ' + canonical;
  }
  return '';
}

/** AppStorage key: a session page that failed asks the host list to wake this host id and reconnect. */
export const PENDING_HOST_WAKE_KEY: string = 'pendingHostWakeId';
