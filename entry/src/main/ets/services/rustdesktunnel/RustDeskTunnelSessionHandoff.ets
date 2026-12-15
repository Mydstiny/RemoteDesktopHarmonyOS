/**
 * "SSH 连接" in the menu of a RustDesk desktop session (spec 1c): the session page cannot show the SSH flow itself, so
 * it leaves and the host list starts the same entry the card menu uses. This is the one-shot note between the two
 * pages: process memory only, never persisted, synced or logged, bound to the account (owner, generation) it was
 * made under, and gone after one read, after two minutes and after any account transition. It carries the id of a
 * RustDesk host and its non-secret device route for deferred revalidation.
 */
export const RUSTDESK_TUNNEL_SESSION_HANDOFF_TTL_MS: number = 2 * 60 * 1000;

interface PendingEntry {
  ownerScopeId: string;
  generation: number;
  hostId: string;
  deviceRouteKey: string;
  createdAt: number;
}

export interface RustDeskTunnelSessionLaunch {
  hostId: string;
  deviceRouteKey: string;
  isCurrent: (now?: number) => boolean;
}

export class RustDeskTunnelSessionHandoff {
  private static instance: RustDeskTunnelSessionHandoff;
  private pending: PendingEntry | null = null;
  private revision: number = 0;

  static getInstance(): RustDeskTunnelSessionHandoff {
    if (!RustDeskTunnelSessionHandoff.instance) { RustDeskTunnelSessionHandoff.instance = new RustDeskTunnelSessionHandoff(); }
    return RustDeskTunnelSessionHandoff.instance;
  }

  /** One note at a time: a newer one replaces the older. */
  put(ownerScopeId: string, generation: number, hostId: string, now: number = Date.now(),
    deviceRouteKey: string = ''): boolean {
    if (ownerScopeId === '' || hostId === '') { return false; }
    this.revision++;
    this.pending = { ownerScopeId: ownerScopeId, generation: generation, hostId: hostId, createdAt: now,
      deviceRouteKey: deviceRouteKey };
    return true;
  }

  /** A security clear or another publication retires an older interaction. */
  captureRevision(): () => boolean {
    const revision = this.revision;
    return (): boolean => this.revision === revision;
  }

  /** Consume once. The caller can still revalidate the note until its deferred entry completes. */
  take(ownerScopeId: string, generation: number, now: number = Date.now()): RustDeskTunnelSessionLaunch | null {
    const entry: PendingEntry | null = this.pending;
    this.pending = null;
    if (entry === null || entry.ownerScopeId !== ownerScopeId || entry.generation !== generation) { return null; }
    const sameRevision = this.captureRevision();
    const isCurrent = (at: number = Date.now()): boolean => {
      const age = at - entry.createdAt;
      return sameRevision() && age >= 0 && age <= RUSTDESK_TUNNEL_SESSION_HANDOFF_TTL_MS;
    };
    return isCurrent(now) ? { hostId: entry.hostId, deviceRouteKey: entry.deviceRouteKey, isCurrent: isCurrent } : null;
  }

  /** Account transition, sign-out, crypto lock and restore also invalidate an already consumed note. */
  clearAll(): void {
    this.revision++;
    this.pending = null;
  }

  size(): number {
    return this.pending === null ? 0 : 1;
  }
}
