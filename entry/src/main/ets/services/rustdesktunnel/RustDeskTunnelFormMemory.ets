/**
 * The SSH password a person typed into the "SSH 连接" form (D18: before the first authentication it exists only
 * there). It is handed to the connect once, together with the "save it afterwards" choice, and lives in process memory
 * only: it is dropped on first use, when the master password changes state, when the account changes, and after a
 * short time. It is never written anywhere by this class.
 */
export const RUSTDESK_TUNNEL_FORM_MEMORY_TTL_MS: number = 5 * 60 * 1000;

export interface RustDeskTunnelFormEntry {
  secret: string;
  saveAfterSuccess: boolean;
}

interface HeldEntry {
  entry: RustDeskTunnelFormEntry;
  atMs: number;
}

export class RustDeskTunnelFormMemory {
  private held: Map<string, HeldEntry> = new Map<string, HeldEntry>();

  put(hostId: string, secret: string, saveAfterSuccess: boolean, nowMs: number): void {
    if (hostId === '' || secret === '') { return; }
    this.held.set(hostId, { entry: { secret: secret, saveAfterSuccess: saveAfterSuccess }, atMs: nowMs });
  }

  /** The held entry, once; null when none, or when it is older than the lifetime. */
  take(hostId: string, nowMs: number): RustDeskTunnelFormEntry | null {
    const found: HeldEntry | undefined = this.held.get(hostId);
    this.held.delete(hostId);
    if (found === undefined) { return null; }
    if (nowMs < found.atMs || nowMs - found.atMs > RUSTDESK_TUNNEL_FORM_MEMORY_TTL_MS) { return null; }
    return found.entry;
  }

  clear(): void {
    this.held.clear();
  }

  size(): number {
    return this.held.size;
  }
}
