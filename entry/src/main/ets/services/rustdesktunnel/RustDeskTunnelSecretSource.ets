/**
 * Where the RustDesk device secrets of a tunnel come from at connect time: the linked RustDesk host's stored
 * password, its relay's server key and the Server Pro token. The real source reads the device-local tunnel table
 * and the RustDesk host through the encrypted stores (locked, in conflict or in migration reads as null), and is
 * registered at start-up; with nothing registered every lookup is empty and a tunnel operation is refused.
 */
export interface RustDeskTunnelSecrets {
  /** The RustDesk device password; empty when the host logs in by approval or has none stored. */
  password: string;
  serverKey: string;
  token: string;
}

export interface RustDeskTunnelSecretSource {
  /** `null` when the secrets cannot be read now (locked, conflict, migration, linked device gone). */
  secretsFor(tunnelHostId: string): RustDeskTunnelSecrets | null;
}

let registeredSource: RustDeskTunnelSecretSource | null = null;

export function setRustDeskTunnelSecretSource(source: RustDeskTunnelSecretSource | null): void {
  registeredSource = source;
}

export function rustDeskTunnelSecretSource(): RustDeskTunnelSecretSource | null {
  return registeredSource;
}
