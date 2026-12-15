/**
 * Process-local navigation intent for settings pages that request a remote
 * connection. It carries no credential or trust decision: HostList consumes
 * it and re-enters the protocol's existing lock/preflight/authentication flow.
 */
export type RemoteSessionConnectionIntentProtocol = 'vnc' | 'rdp';
/** `user_retry` / `certificate_trust` are explicit user taps, so the automatic-replay window does not hold them. */
export type RemoteSessionConnectionIntentReason =
  'connect' | 'authentication_retry' | 'certificate_retry' | 'certificate_trust' | 'user_retry';

export interface RemoteSessionConnectionIntentValue {
  protocol: RemoteSessionConnectionIntentProtocol;
  reason: RemoteSessionConnectionIntentReason;
  replaceSavedCredential: boolean;
  hostId: string;
  issuedAtMs: number;
  expiresAtMs: number;
}

const CONNECTION_INTENT_TTL_MS: number = 15000;
/** A host is re-entered automatically at most once in this window; a second failure stays on the host list. */
export const CONNECTION_INTENT_REPLAY_WINDOW_MS: number = 30000;

/**
 * Whether HostList may replay an intent without the user tapping the host again. An authentication retry opens the
 * password prompt first, so it never loops on its own; any other reason (and every Mac 高性能 retry, which has no
 * RFB certificate step to fix) is replayed once per window, so a failure that repeats cannot re-enter the session
 * page again and again.
 */
export function connectionIntentReplayAllowed(previousHostId: string, previousAtMs: number, hostId: string,
  reason: RemoteSessionConnectionIntentReason, appleHp: boolean, nowMs: number): boolean {
  if (reason === 'user_retry' || reason === 'certificate_trust') { return true; }
  if (reason === 'authentication_retry' && !appleHp) { return true; }
  return previousHostId === '' || previousHostId !== hostId || nowMs < previousAtMs ||
    nowMs - previousAtMs >= CONNECTION_INTENT_REPLAY_WINDOW_MS;
}

/** A second tap on the same host this soon after the first is the same request (Pad taps can land twice). */
export const CONNECT_TAP_DEBOUNCE_MS: number = 1000;

export function connectTapIsDuplicate(previousHostId: string, previousAtMs: number, hostId: string,
  nowMs: number): boolean {
  return previousHostId !== '' && previousHostId === hostId && nowMs >= previousAtMs &&
    nowMs - previousAtMs < CONNECT_TAP_DEBOUNCE_MS;
}

export class RemoteSessionConnectionIntent {
  private static instance: RemoteSessionConnectionIntent | null = null;
  private value: RemoteSessionConnectionIntentValue | null = null;
  private listeners: Set<() => void> = new Set<() => void>();

  static getInstance(): RemoteSessionConnectionIntent {
    if (RemoteSessionConnectionIntent.instance === null) {
      RemoteSessionConnectionIntent.instance = new RemoteSessionConnectionIntent();
    }
    return RemoteSessionConnectionIntent.instance;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => {
      this.listeners.delete(listener);
    };
  }

  put(protocol: RemoteSessionConnectionIntentProtocol, hostId: string,
    nowMs: number = Date.now(),
    reason: RemoteSessionConnectionIntentReason = 'connect',
    replaceSavedCredential: boolean = false): boolean {
    const normalizedHostId: string = hostId.trim();
    if (normalizedHostId.length === 0 || normalizedHostId.length > 256) { return false; }
    this.value = {
      protocol,
      reason,
      replaceSavedCredential,
      hostId: normalizedHostId,
      issuedAtMs: nowMs,
      expiresAtMs: nowMs + CONNECTION_INTENT_TTL_MS
    };
    const snapshot: Array<() => void> = Array.from(this.listeners);
    for (let index = 0; index < snapshot.length; index++) {
      try { snapshot[index](); } catch (_error) {}
    }
    return true;
  }

  peek(nowMs: number = Date.now()): RemoteSessionConnectionIntentValue | null {
    const value: RemoteSessionConnectionIntentValue | null = this.value;
    if (value === null || value.expiresAtMs < nowMs) {
      if (value !== null) { this.value = null; }
      return null;
    }
    return value;
  }

  take(nowMs: number = Date.now()): RemoteSessionConnectionIntentValue | null {
    const value: RemoteSessionConnectionIntentValue | null = this.value;
    this.value = null;
    if (value === null || value.expiresAtMs < nowMs) { return null; }
    return value;
  }

  /** The user left the session page on purpose: nothing staged earlier may reconnect behind them. */
  clear(): void { this.value = null; }

  resetForTest(): void {
    this.value = null;
    this.listeners.clear();
  }
}
