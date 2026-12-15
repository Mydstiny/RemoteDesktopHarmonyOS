export interface CryptoUnlockClockSample {
  elapsedMs: number;
  wallMs: number;
}

export interface CryptoUnlockAttemptPersistence {
  clock: () => CryptoUnlockClockSample;
  read: (owner: string) => string;
  write: (owner: string, value: string) => void;
}

interface CryptoUnlockAttemptState {
  failures: number;
  deadlineMs: number;
}

interface SavedUnlockAttemptState extends CryptoUnlockAttemptState {
  observed: CryptoUnlockClockSample;
}

export interface CryptoUnlockAttemptResult {
  remainingAttempts: number;
  remainingSeconds: number;
}

export const CRYPTO_UNLOCK_ATTEMPT_LIMIT: number = 5;
export const CRYPTO_UNLOCK_INITIAL_DELAY_MS: number = 30_000;
const RETRY_DELAYS_MS: number[] = [CRYPTO_UNLOCK_INITIAL_DELAY_MS, 120_000, 600_000, 1_800_000];
const MAX_FAILURES: number = CRYPTO_UNLOCK_ATTEMPT_LIMIT + RETRY_DELAYS_MS.length - 1;
const BOOT_CLOCK_TOLERANCE_MS: number = 5000;

export class CryptoUnlockAttemptBudget {
  private readonly attempts: Map<string, CryptoUnlockAttemptState> = new Map();
  private owner: string = 'device-local';
  private persistence: CryptoUnlockAttemptPersistence | null = null;

  setPersistence(persistence: CryptoUnlockAttemptPersistence): void {
    this.persistence = persistence;
  }

  bindOwner(owner: string): void {
    this.owner = owner;
  }

  remainingSeconds(): number {
    const now: CryptoUnlockClockSample = this.clock();
    return this.seconds(this.state(now), now.elapsedMs);
  }

  failed(): CryptoUnlockAttemptResult {
    const now: CryptoUnlockClockSample = this.clock();
    const state: CryptoUnlockAttemptState = this.state(now);
    if (this.seconds(state, now.elapsedMs) === 0) {
      state.failures = Math.min(MAX_FAILURES, state.failures + 1);
      if (state.failures >= CRYPTO_UNLOCK_ATTEMPT_LIMIT) {
        state.deadlineMs = now.elapsedMs + RETRY_DELAYS_MS[state.failures - CRYPTO_UNLOCK_ATTEMPT_LIMIT];
      }
      const record: SavedUnlockAttemptState = { failures: state.failures, deadlineMs: state.deadlineMs, observed: now };
      this.persistence?.write(this.owner, JSON.stringify(record));
    }
    return {
      remainingAttempts: Math.max(0, CRYPTO_UNLOCK_ATTEMPT_LIMIT - state.failures),
      remainingSeconds: this.seconds(state, now.elapsedMs)
    };
  }

  clear(): void {
    this.attempts.set(this.owner, { failures: 0, deadlineMs: 0 });
    this.persistence?.write(this.owner, '');
  }

  private seconds(state: CryptoUnlockAttemptState, elapsed: number): number {
    return Math.max(0, Math.ceil((state.deadlineMs - elapsed) / 1000));
  }

  private clock(): CryptoUnlockClockSample {
    if (this.persistence !== null) { return this.persistence.clock(); }
    const now: number = Date.now();
    return { elapsedMs: now, wallMs: now };
  }

  private state(now: CryptoUnlockClockSample): CryptoUnlockAttemptState {
    const existing: CryptoUnlockAttemptState | undefined = this.attempts.get(this.owner);
    if (existing !== undefined) { return existing; }
    const raw: string = this.persistence?.read(this.owner) ?? '';
    const state: CryptoUnlockAttemptState = this.restore(raw, now);
    this.attempts.set(this.owner, state);
    return state;
  }

  private restore(raw: string, now: CryptoUnlockClockSample): CryptoUnlockAttemptState {
    if (raw === '') { return { failures: 0, deadlineMs: 0 }; }
    try {
      const record: SavedUnlockAttemptState = JSON.parse(raw) as SavedUnlockAttemptState;
      if (Number.isSafeInteger(record.failures) && record.failures >= 0 && record.failures <= MAX_FAILURES &&
        Number.isSafeInteger(record.deadlineMs) && record.deadlineMs >= 0 &&
        Number.isFinite(record.observed.elapsedMs) && record.observed.elapsedMs >= 0 &&
        Number.isFinite(record.observed.wallMs)) {
        if (record.failures < CRYPTO_UNLOCK_ATTEMPT_LIMIT) {
          return { failures: record.failures, deadlineMs: 0 };
        }
        const previousBootWall: number = record.observed.wallMs - record.observed.elapsedMs;
        const currentBootWall: number = now.wallMs - now.elapsedMs;
        const sameBoot: boolean = now.elapsedMs >= record.observed.elapsedMs &&
          Math.abs(currentBootWall - previousBootWall) <= BOOT_CLOCK_TOLERANCE_MS;
        if (sameBoot) {
          return { failures: record.failures, deadlineMs: Math.min(record.deadlineMs,
            record.observed.elapsedMs + RETRY_DELAYS_MS[record.failures - CRYPTO_UNLOCK_ATTEMPT_LIMIT]) };
        }
        // Once the elapsed-time origin can no longer be established, re-arm
        // the minimum penalty and preserve the escalation history.
        const deadlineMs: number = now.elapsedMs + CRYPTO_UNLOCK_INITIAL_DELAY_MS;
        this.persistence?.write(this.owner, JSON.stringify({ failures: record.failures, deadlineMs, observed: now }));
        return { failures: record.failures, deadlineMs };
      }
    } catch (_invalid) {
      // A corrupt marker cannot waive a previous penalty.
    }
    return { failures: CRYPTO_UNLOCK_ATTEMPT_LIMIT, deadlineMs: now.elapsedMs + CRYPTO_UNLOCK_INITIAL_DELAY_MS };
  }
}
