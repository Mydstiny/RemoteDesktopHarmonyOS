/**
 * Wake-on-LAN settings carried by every saved host.
 *
 * The record is optional on disk: hosts saved before this feature read back as
 * `defaultHostWakeConfig()`. MAC is stored in canonical `AA:BB:CC:DD:EE:FF`
 * form; `broadcast` empty means "compute automatically".
 */

export type HostWakeMacSource = 'manual' | 'rustdeskLan' | 'ssh' | 'moonlight';

export interface HostWakeConfig {
  enabled: boolean;
  mac: string;
  /** Extra broadcast address or DNS name; empty = only automatic targets. */
  broadcast: string;
  /** UDP port, normally 9. */
  port: number;
  macSource: HostWakeMacSource;
  /** `a.b.c.d/len` of the LAN the host was last reached on; empty = unknown. */
  lanPrefix: string;
  /** Saved SSH host that relays the packet when not on the same LAN; empty = none. */
  relayHostId: string;
  /** Use the selected SSH relay even when the local subnet looks identical. */
  forceSshRelay?: boolean;
  /** Custom relay command template; empty = auto-detect etherwake/wakeonlan. */
  relayCommand: string;
}

export const WAKE_DEFAULT_PORT: number = 9;
export const WAKE_BROADCAST_MAX_LENGTH: number = 253;
export const WAKE_RELAY_COMMAND_MAX_LENGTH: number = 200;

export function defaultHostWakeConfig(): HostWakeConfig {
  return {
    enabled: false, mac: '', broadcast: '', port: WAKE_DEFAULT_PORT, macSource: 'manual',
    lanPrefix: '', relayHostId: '', relayCommand: ''
  };
}

function isMacSource(value: Object | undefined | null): boolean {
  return value === 'manual' || value === 'rustdeskLan' || value === 'ssh' || value === 'moonlight';
}

function textOr(value: Object | undefined | null, fallback: string, maxLength: number): string {
  if (typeof value !== 'string') { return fallback; }
  const text: string = (value as string).trim();
  return text.length <= maxLength ? text : fallback;
}

/** Tolerant reader for persisted/synced JSON. Never throws. */
export function readHostWakeConfig(raw: Object | undefined | null): HostWakeConfig {
  const result: HostWakeConfig = defaultHostWakeConfig();
  if (raw === undefined || raw === null || typeof raw !== 'object') { return result; }
  const record: Record<string, Object> = raw as Record<string, Object>;
  result.enabled = record['enabled'] === true;
  result.mac = textOr(record['mac'], '', 32);
  result.broadcast = textOr(record['broadcast'], '', WAKE_BROADCAST_MAX_LENGTH);
  const port: Object | undefined = record['port'];
  if (typeof port === 'number' && Number.isInteger(port as number) && (port as number) >= 1 &&
    (port as number) <= 65535) {
    result.port = port as number;
  }
  if (isMacSource(record['macSource'])) { result.macSource = record['macSource'] as HostWakeMacSource; }
  result.lanPrefix = textOr(record['lanPrefix'], '', 64);
  result.relayHostId = textOr(record['relayHostId'], '', 128);
  if (record['forceSshRelay'] === true) { result.forceSshRelay = true; }
  result.relayCommand = textOr(record['relayCommand'], '', WAKE_RELAY_COMMAND_MAX_LENGTH);
  return result;
}

export function cloneHostWakeConfig(config: HostWakeConfig): HostWakeConfig {
  const result: HostWakeConfig = {
    enabled: config.enabled, mac: config.mac, broadcast: config.broadcast, port: config.port,
    macSource: config.macSource, lanPrefix: config.lanPrefix, relayHostId: config.relayHostId,
    relayCommand: config.relayCommand
  };
  if (config.forceSshRelay === true) { result.forceSshRelay = true; }
  return result;
}

export function hostWakeConfigEquals(a: HostWakeConfig, b: HostWakeConfig): boolean {
  return a.enabled === b.enabled && a.mac === b.mac && a.broadcast === b.broadcast &&
    a.port === b.port && a.macSource === b.macSource && a.lanPrefix === b.lanPrefix &&
    a.relayHostId === b.relayHostId && a.relayCommand === b.relayCommand &&
    (a.forceSshRelay === true) === (b.forceSshRelay === true);
}

/** Parse the string stored on RemoteHost/VNC records. */
export function parseHostWakeConfig(text: string): HostWakeConfig {
  if (text.length === 0) { return defaultHostWakeConfig(); }
  try {
    return readHostWakeConfig(JSON.parse(text) as Object);
  } catch (_err) {
    return defaultHostWakeConfig();
  }
}

/** '' for a never-touched config so old records and cloud hashes stay byte-identical. */
export function serializeHostWakeConfig(config: HostWakeConfig): string {
  if (hostWakeConfigEquals(config, defaultHostWakeConfig())) { return ''; }
  return JSON.stringify(config);
}
