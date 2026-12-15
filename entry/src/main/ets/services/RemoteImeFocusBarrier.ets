import { BusinessError } from '@kit.BasicServicesKit';

/** Why a focus barrier did not replay its queued input; recorded as a diagnostic reason. */
export type RemoteImeBarrierFailure = '' | 'stop-failed' | 'owner-changed' | 'drain-failed' | 'replay-failed' |
  'cancelled';

/**
 * Stops the system session; any error (12800003 also covers an IPC failure, not only a detached edit box) is a
 * failed stop, so the barrier's candidate check decides whether the queued input may still go out.
 */
export function stopRemoteImeSession(stop: () => Promise<boolean>): Promise<boolean> {
  try {
    return stop().catch((_error: BusinessError): boolean => false);
  } catch (_error) {
    return Promise.resolve(false);
  }
}

/** One ArkUI IME client. Focus operations wait for the system session to stop, then for committed FIFO admission. */
export class RemoteImeFocusBarrier {
  private phase: string = 'idle';
  private epoch: number = 0;
  private actions: Array<() => boolean> = [];
  private timer: number = -1;
  private failure: (() => void) | null = null;
  private lastFailure: RemoteImeBarrierFailure = '';

  /** Reason of the most recent unsuccessful barrier; '' after a success. */
  failureReason(): RemoteImeBarrierFailure { return this.lastFailure; }

  stopping(): boolean { return this.phase === 'stopping'; }
  replaying(): boolean { return this.phase === 'replaying'; }

  enqueue(action: () => boolean): boolean {
    if (!this.stopping()) { return false; }
    if (this.actions.length >= 128) { this.cancel(); return false; }
    this.actions.push(action);
    return true;
  }

  cancel(reason: RemoteImeBarrierFailure = 'cancelled'): void {
    if (this.failure !== null) { this.lastFailure = reason; }
    const failure: (() => void) | null = this.failure;
    this.failure = null;
    this.epoch++;
    this.phase = 'idle';
    this.actions = [];
    if (this.timer >= 0) { clearTimeout(this.timer); this.timer = -1; }
    if (failure !== null) { failure(); }
  }

  /**
   * proceedWithoutStop: the system stop failed or timed out, but no candidate text is being composed, so the queued
   * input can still go to the remote side instead of being dropped.
   */
  begin(stop: () => Promise<boolean>, current: () => boolean, flush: () => boolean,
    beforeReplay: () => void, settled: (success: boolean) => void,
    proceedWithoutStop: () => boolean = (): boolean => false): void {
    if (this.phase !== 'idle') { return; }
    const epoch: number = ++this.epoch;
    this.phase = 'stopping';
    this.failure = (): void => settled(false);
    const finish = (success: boolean): void => {
      if (epoch !== this.epoch || !this.stopping()) { return; }
      if (this.timer >= 0) { clearTimeout(this.timer); this.timer = -1; }
      try {
        if (!success && !proceedWithoutStop()) { this.cancel('stop-failed'); return; }
        if (!current()) { this.cancel('owner-changed'); return; }
        this.phase = 'draining';
        if (!flush()) { this.cancel('drain-failed'); return; }
        this.phase = 'replaying';
        beforeReplay();
        let accepted: boolean = true;
        const actions: Array<() => boolean> = this.actions;
        this.actions = [];
        for (const action of actions) {
          if (!current() || !action()) { accepted = false; break; }
        }
        this.phase = 'idle';
        this.failure = null;
        this.lastFailure = accepted ? '' : 'replay-failed';
        settled(accepted);
      } catch (_error) {
        this.cancel('replay-failed');
      }
    };
    this.timer = setTimeout((): void => finish(false), 1500);
    try { stop().then((success: boolean): void => finish(success), (): void => finish(false)); }
    catch (_error) { finish(false); }
  }
}
