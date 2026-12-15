export type CloudSyncRetryTimerTask = () => void;

/**
 * Shared clock for serialized cloud retries and a native transfer watchdog.
 * Host tests can advance it deterministically while the account lease is held.
 */
export interface CloudSyncRetryClock {
  now(): number;
  schedule(
    task: CloudSyncRetryTimerTask,
    delayMs: number
  ): number;
  cancel(timerId: number): void;
}

export class SystemCloudSyncRetryClock implements CloudSyncRetryClock {
  now(): number {
    return Date.now();
  }

  schedule(
    task: CloudSyncRetryTimerTask,
    delayMs: number
  ): number {
    return setTimeout(task, delayMs) as number;
  }

  cancel(timerId: number): void {
    clearTimeout(timerId);
  }
}
