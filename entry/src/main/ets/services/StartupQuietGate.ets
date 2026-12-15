/** AppStorage key components can @StorageProp to learn that cold start has settled. */
export const STARTUP_QUIET_KEY: string = 'appStartupQuiet';
/** Longest the gate stays closed after the home page first shows, even if the startup cloud pull never reports. */
export const STARTUP_QUIET_CAP_MS: number = 4500;
/** Extra breathing room after the startup pull finishes before deferred work starts. */
export const STARTUP_QUIET_SETTLE_DELAY_MS: number = 400;

/**
 * Cold-start quiet point. Until the home page has shown and its startup cloud pull has finished (or a cap has
 * elapsed), the main thread is busy rendering and applying cloud data; nice-to-have work (decorative JS animation
 * clocks, WebView prewarm, background probes) waits here so the first seconds stay responsive.
 *
 * The gate starts open and is closed only by `beginColdStart()` (EntryAbility.onCreate); it then opens once per
 * process, and work registered after it opened runs on the next turn. Code that never sees a cold start (tests,
 * auxiliary abilities) therefore never waits.
 */
export class StartupQuietGate {
  private static settled: boolean = true;
  private static began: boolean = false;
  private static armed: boolean = false;
  private static capTimer: number = -1;
  private static waiters: Array<() => void> = [];

  static isSettled(): boolean {
    return StartupQuietGate.settled;
  }

  /** Cold start of the main ability: close the gate until the home page has settled. Later calls do nothing. */
  static beginColdStart(): void {
    if (StartupQuietGate.began) { return; }
    StartupQuietGate.began = true;
    StartupQuietGate.settled = false;
    AppStorage.setOrCreate(STARTUP_QUIET_KEY, false);
  }

  /** Runs `task` once the gate is open (immediately on the next turn when it already is). */
  static whenSettled(task: () => void): void {
    if (StartupQuietGate.settled) {
      setTimeout(task, 0);
      return;
    }
    StartupQuietGate.waiters.push(task);
  }

  /** The home page showed: start the cap so the gate opens even when no startup pull runs. */
  static armCap(capMs: number = STARTUP_QUIET_CAP_MS): void {
    if (StartupQuietGate.settled || StartupQuietGate.armed) { return; }
    StartupQuietGate.armed = true;
    StartupQuietGate.capTimer = setTimeout((): void => {
      StartupQuietGate.capTimer = -1;
      StartupQuietGate.open('cap');
    }, Math.max(0, capMs));
  }

  /** The startup cloud pull finished (or was skipped): open after a short settle delay. */
  static markSettled(reason: string): void {
    if (StartupQuietGate.settled) { return; }
    setTimeout((): void => { StartupQuietGate.open(reason); }, STARTUP_QUIET_SETTLE_DELAY_MS);
  }

  private static open(reason: string): void {
    if (StartupQuietGate.settled) { return; }
    StartupQuietGate.settled = true;
    if (StartupQuietGate.capTimer !== -1) {
      clearTimeout(StartupQuietGate.capTimer);
      StartupQuietGate.capTimer = -1;
    }
    console.info('[StartupQuiet] gate open reason=' + reason +
      ' deferred=' + StartupQuietGate.waiters.length.toString());
    AppStorage.setOrCreate(STARTUP_QUIET_KEY, true);
    const tasks: Array<() => void> = StartupQuietGate.waiters;
    StartupQuietGate.waiters = [];
    // Stagger deferred work so it does not all land in one frame.
    tasks.forEach((task: () => void, index: number): void => {
      setTimeout((): void => {
        try {
          task();
        } catch (err) {
          console.warn('[StartupQuiet] deferred task failed: ' + JSON.stringify(err));
        }
      }, index * 120);
    });
  }
}
