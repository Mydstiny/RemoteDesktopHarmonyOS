import { t, tp } from '../i18n/I18nService';
/**
 * Which SSH keys the SSH-over-RustDesk hosts use. The tunnel hosts live in a device-local table that neither
 * `HostSyncService.getAllHosts()` nor the key vault can see, so the key vault would delete a key a tunnel host still
 * logs in with. This module is the one place both sides meet without an import cycle (the key vault must not import
 * the tunnel host service, which imports HostSyncService, which imports the key vault): the tunnel host service
 * registers the counting functions at start-up and the key vault asks them before it deletes a key or reports a
 * changed passphrase.
 *
 * With nothing registered every count is 0 (a Release build or a build without the feature never registers a
 * counter that answers differently from the table itself). The counters read the table, not the DEBUG-gated
 * entry: a Release build that inherited rows from a Debug build must not silently delete their keys.
 */
export interface RustDeskTunnelKeyUsageSource {
  /** Tunnel hosts (not drafts) that log in with this stored key. */
  keyUsers(keyId: string): number;
  /** Tunnel hosts that log in with this key and saved its (old) passphrase. */
  keyUsersWithSavedPassphrase(keyId: string): number;
}

let registeredUsage: RustDeskTunnelKeyUsageSource | null = null;

export function setRustDeskTunnelKeyUsageSource(source: RustDeskTunnelKeyUsageSource | null): void {
  registeredUsage = source;
}

export function rustDeskTunnelKeyUsers(keyId: string): number {
  if (registeredUsage === null || keyId === '') { return 0; }
  const count: number = registeredUsage.keyUsers(keyId);
  return count > 0 ? count : 0;
}

export function rustDeskTunnelKeyStalePassphraseUsers(keyId: string): number {
  if (registeredUsage === null || keyId === '') { return 0; }
  const count: number = registeredUsage.keyUsersWithSavedPassphrase(keyId);
  return count > 0 ? count : 0;
}

/** The sentence shown instead of deleting a key a tunnel host still uses (never a code, never the host's secrets). */
export function rustDeskTunnelKeyInUseMessage(count: number): string {
  return t('rustdesk.rustdesktunnelkeyusage.3ad5e1', undefined, '有 ') + tp('rustdesk.tunnel_key_in_use_hosts', count, undefined, '{count} 个经 RustDesk 的 SSH 主机在使用这把密钥，先改这些主机的登录方式或删除它们');
}

/** The batch variant: how many selected keys were kept. */
export function rustDeskTunnelKeysInUseMessage(keptKeys: number): string {
  return tp('rustdesk.tunnel_keys_kept', keptKeys, undefined, '{count} 把密钥仍被经 RustDesk 的 SSH 主机使用，没有删除');
}

/** The ids among these that no tunnel host uses. */
export function rustDeskTunnelDeletableKeyIds(ids: string[]): string[] {
  return ids.filter((id: string): boolean => rustDeskTunnelKeyUsers(id) === 0);
}
