const HOST_PRESENCE_CONCURRENCY: number = 4;

interface PendingHostPresenceProbe {
  isCurrent: () => boolean;
  run: () => Promise<void>;
  finish: () => void;
}

/** A shared limit for manual checks, groups and background presence on the host list. */
export class HostPresenceProbeScheduler {
  private readonly waiting: PendingHostPresenceProbe[] = [];
  private active: number = 0;

  enqueue(isCurrent: () => boolean, run: () => Promise<void>): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      this.waiting.push({ isCurrent, run, finish: resolve });
      this.drain();
    });
  }

  private drain(): void {
    while (this.active < HOST_PRESENCE_CONCURRENCY && this.waiting.length > 0) {
      const next: PendingHostPresenceProbe | undefined = this.waiting.shift();
      if (next === undefined) { return; }
      this.active++;
      void Promise.resolve().then(async (): Promise<void> => {
        if (next.isCurrent()) { await next.run(); }
      }).catch((): void => {}).finally((): void => {
        this.active--;
        next.finish();
        this.drain();
      });
    }
  }
}
