/**
 * Notes between the RustDesk terminal page and the host list (N-4, N-5): the page cannot show the SSH flow or the host's
 * identity record itself, so it leaves and the host list does it. Also the session menu of a RustDesk desktop session
 * asking for the terminal. One-shot, process memory only, never persisted, synced or logged, bound to the account
 * (owner, generation) it was made under, gone after one read, after two minutes and after any account transition. It
 * carries the RustDesk host id, action, and non-secret device route.
 */
export const RUSTDESK_TERMINAL_HANDOFF_TTL_MS: number = 2 * 60 * 1000;

export type RustDeskTerminalIntent = 'terminal' | 'identity';

interface PendingEntry {
  ownerScopeId: string;
  generation: number;
  hostId: string;
  intent: RustDeskTerminalIntent;
  createdAt: number;
  deviceRouteKey: string;
}

export class RustDeskTerminalTake {
  hostId: string = '';
  intent: RustDeskTerminalIntent = 'terminal';
  deviceRouteKey: string = '';
  isCurrent: (now?: number) => boolean = (): boolean => false;
}

export class RustDeskTerminalHandoff {
  private static instance: RustDeskTerminalHandoff;
  private pending: PendingEntry | null = null;
  private revision: number = 0;
  private barrierRevision: number = 0;

  static getInstance(): RustDeskTerminalHandoff {
    if (!RustDeskTerminalHandoff.instance) { RustDeskTerminalHandoff.instance = new RustDeskTerminalHandoff(); }
    return RustDeskTerminalHandoff.instance;
  }

  /** One note at a time: a newer one replaces the older. */
  put(ownerScopeId: string, generation: number, hostId: string, intent: RustDeskTerminalIntent,
    deviceRouteKey: string, now: number = Date.now()): boolean {
    if (ownerScopeId === '' || hostId === '' || deviceRouteKey === '') { return false; }
    this.revision++;
    this.pending = { ownerScopeId: ownerScopeId, generation: generation, hostId: hostId, intent: intent,
      createdAt: now, deviceRouteKey: deviceRouteKey };
    return true;
  }

  /** Consume once and retain a guard for delayed opening and authentication dialogs. */
  take(ownerScopeId: string, generation: number, now: number = Date.now()): RustDeskTerminalTake {
    const result: RustDeskTerminalTake = new RustDeskTerminalTake();
    const entry: PendingEntry | null = this.pending;
    this.pending = null;
    if (entry === null || entry.ownerScopeId !== ownerScopeId || entry.generation !== generation) { return result; }
    const revision: number = this.revision;
    const isCurrent = (at: number = Date.now()): boolean => {
      const age: number = at - entry.createdAt;
      return this.revision === revision && age >= 0 && age <= RUSTDESK_TERMINAL_HANDOFF_TTL_MS;
    };
    if (!isCurrent(now)) { return result; }
    result.hostId = entry.hostId;
    result.intent = entry.intent;
    result.deviceRouteKey = entry.deviceRouteKey;
    result.isCurrent = isCurrent;
    return result;
  }

  /** Scope and crypto barriers also cancel confirmations that have yet to publish a note. */
  captureBarrier(): () => boolean {
    const barrier: number = this.barrierRevision;
    return (): boolean => barrier === this.barrierRevision;
  }

  clearAll(): void {
    this.revision++;
    this.barrierRevision++;
    this.pending = null;
  }

  size(): number {
    return this.pending === null ? 0 : 1;
  }
}
