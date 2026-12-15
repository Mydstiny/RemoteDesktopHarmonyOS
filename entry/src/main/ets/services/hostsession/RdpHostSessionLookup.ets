/**
 * RdpHostSessionLookup.ets — effective host-follow values outside the session page (plan 2026-12-09 M3; RustDesk M4).
 *
 * Background connections, the restricted-admin secret binding and Pro identity checks must use the same value the
 * session connects with: the host's own value, else the 设置 default. Reads the configured singleton only (no
 * CloudStore import, so CloudStore may use it); before the store is configured the 设置 default is used.
 */
import { HostSessionOverrideStore } from './HostSessionOverrideStore';
import {
  HostSessionDeviceScope, HostSessionProtocol, HostSessionResolution, HostSessionValue
} from './HostSessionSettingPolicy';

/** This device's scope for device-scoped items, as the session page derives it. */
export function currentHostSessionDeviceScope(): HostSessionDeviceScope {
  if (AppStorage.get<boolean>('isDesktopDevice') === true) { return 'pc'; }
  if (AppStorage.get<boolean>('isPadDevice') === true) { return 'tablet'; }
  return 'phone';
}

function resolved(protocol: HostSessionProtocol, hostId: string, key: string): HostSessionResolution | null {
  const store: HostSessionOverrideStore = HostSessionOverrideStore.getInstance();
  if (!store.isConfigured() || hostId.trim() === '') { return null; }
  return store.resolve(protocol, hostId, key, currentHostSessionDeviceScope());
}

/** A numeric item of a host (any protocol); the global key (AppStorage) when the store cannot answer. */
export function hostSessionLookupNumber(protocol: HostSessionProtocol, hostId: string, key: string, globalKey: string,
  fallback: number): number {
  const value: HostSessionResolution | null = resolved(protocol, hostId, key);
  if (value !== null && typeof value.value === 'number') { return value.value as number; }
  if (globalKey === '') { return fallback; }
  return AppStorage.get<number>(globalKey) ?? fallback;
}

/** A switch of a host (any protocol); `globalKey` '' means the item has no global default (Q7). */
export function hostSessionLookupBool(protocol: HostSessionProtocol, hostId: string, key: string, globalKey: string,
  fallback: boolean): boolean {
  const value: HostSessionResolution | null = resolved(protocol, hostId, key);
  if (value !== null && typeof value.value === 'boolean') { return value.value as boolean; }
  if (globalKey === '') { return fallback; }
  return AppStorage.get<boolean>(globalKey) ?? fallback;
}

/** A numeric RDP item of a host; the global key (AppStorage) when the store cannot answer. */
export function rdpHostSessionNumber(hostId: string, key: string, globalKey: string, fallback: number): number {
  return hostSessionLookupNumber('rdp', hostId, key, globalKey, fallback);
}

/** A switch of a host; `globalKey` '' means the item has no global default (Q7). */
export function rdpHostSessionBool(hostId: string, key: string, globalKey: string, fallback: boolean): boolean {
  return hostSessionLookupBool('rdp', hostId, key, globalKey, fallback);
}

/** Every effective item of a host (any protocol, M5); null when the store cannot answer. */
export function hostSessionLookupValues(protocol: HostSessionProtocol, hostId: string): Map<string, HostSessionValue> | null {
  const store: HostSessionOverrideStore = HostSessionOverrideStore.getInstance();
  if (!store.isConfigured() || hostId.trim() === '') { return null; }
  const values: Map<string, HostSessionValue> = new Map<string, HostSessionValue>();
  store.resolveAll(protocol, hostId, currentHostSessionDeviceScope())
    .forEach((resolution: HostSessionResolution, key: string): void => { values.set(key, resolution.value); });
  return values;
}
