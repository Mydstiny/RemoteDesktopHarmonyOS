/**
 * BGW-19: after a new independent session window is interactive, the source page still finishes its own route
 * transaction and can take activation back. Instead of a blind 180 ms re-promotion, the new window is watched for a
 * short guard period and re-promoted once, only when it actually loses activation (or is still not focused when the
 * guard ends). Without window events the old single delayed re-promotion remains the fallback.
 */
export const SESSION_WINDOW_FOCUS_GUARD_MS: number = 1200;
export const SESSION_WINDOW_FOCUS_FALLBACK_MS: number = 180;

export interface SessionWindowFocusTarget {
  isFocused: () => boolean;
  /** Subscribes to activation changes (true = active). Returns the unsubscribe, or null when events are unavailable. */
  watchActivation: (listener: (active: boolean) => void) => (() => void) | null;
  promote: () => Promise<boolean>;
}

export interface SessionWindowFocusTimers {
  schedule: (callback: () => void, delayMs: number) => number;
  cancel: (timer: number) => void;
}

const DEFAULT_TIMERS: SessionWindowFocusTimers = {
  schedule: (callback: () => void, delayMs: number): number => setTimeout(callback, delayMs),
  cancel: (timer: number): void => { clearTimeout(timer); }
};

/** Starts the guard and returns a cancel function. At most one extra promotion is ever issued. */
export function guardSessionWindowFocus(target: SessionWindowFocusTarget,
  timers: SessionWindowFocusTimers = DEFAULT_TIMERS, guardMs: number = SESSION_WINDOW_FOCUS_GUARD_MS): () => void {
  let finished: boolean = false;
  let timer: number = -1;
  let unwatch: (() => void) | null = null;
  const finish = (): void => {
    if (finished) { return; }
    finished = true;
    if (timer >= 0) { timers.cancel(timer); timer = -1; }
    const release = unwatch;
    unwatch = null;
    if (release !== null) {
      try { release(); } catch (_error) { /* The window is already gone. */ }
    }
  };
  const reassert = (): void => {
    if (finished) { return; }
    finish();
    void target.promote().catch((): boolean => false);
  };
  try {
    unwatch = target.watchActivation((active: boolean): void => {
      if (!active) { reassert(); }
    });
  } catch (_error) { unwatch = null; }
  if (unwatch === null) {
    timer = timers.schedule((): void => {
      timer = -1;
      reassert();
    }, SESSION_WINDOW_FOCUS_FALLBACK_MS);
    return finish;
  }
  timer = timers.schedule((): void => {
    timer = -1;
    let focused: boolean = false;
    try { focused = target.isFocused(); } catch (_error) { focused = false; }
    if (focused) { finish(); } else { reassert(); }
  }, guardMs);
  return finish;
}
