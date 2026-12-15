/**
 * The live native terminals of this process, so an account switch (SensitiveDataBarrier) can close every one of them
 * and wait until the native layer confirmed (N-5, plan 4.6). A terminal registers when its open starts and leaves
 * when its last event (failed or ended) arrived.
 */
export class RustDeskTerminalRegistry {
  private static instance: RustDeskTerminalRegistry | null = null;
  private readonly live: Map<number, () => void> = new Map<number, () => void>();
  private readonly devices: Map<number, string> = new Map<number, string>();
  private nextKey: number = 1;

  static getInstance(): RustDeskTerminalRegistry {
    if (RustDeskTerminalRegistry.instance === null) {
      RustDeskTerminalRegistry.instance = new RustDeskTerminalRegistry();
    }
    return RustDeskTerminalRegistry.instance;
  }

  /** Returns the key to pass to `leave`. `device` ('<source>|<peer id>') lets a reset close one device's terminals. */
  enter(close: () => void, device: string = ''): number {
    const key: number = this.nextKey++;
    this.live.set(key, close);
    this.devices.set(key, device);
    return key;
  }

  leave(key: number): void {
    this.live.delete(key);
    this.devices.delete(key);
  }

  /** Ask the terminals of one device to close (the identity reset, RN05). Returns how many were asked. */
  closeDevice(device: string): number {
    if (device === '') { return 0; }
    const closers: Array<() => void> = [];
    this.devices.forEach((value: string, key: number): void => {
      const close: (() => void) | undefined = this.live.get(key);
      if (value === device && close !== undefined) { closers.push(close); }
    });
    for (let i = 0; i < closers.length; i++) {
      try { closers[i](); } catch (_error) { /* a failing close must not stop the others */ }
    }
    return closers.length;
  }

  count(): number {
    return this.live.size;
  }

  /** Ask every live terminal to close. The ones that finish leave the registry by themselves. */
  closeAll(): number {
    const closers: Array<() => void> = [];
    this.live.forEach((close: () => void): void => { closers.push(close); });
    for (let i = 0; i < closers.length; i++) {
      try { closers[i](); } catch (_error) { /* a failing close must not stop the others */ }
    }
    return closers.length;
  }

  /** Wait until no terminal is live. False when some are still open at the deadline. */
  async drain(timeoutMs: number): Promise<boolean> {
    const deadline: number = Date.now() + timeoutMs;
    while (this.live.size > 0) {
      if (Date.now() >= deadline) { return false; }
      await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 40); });
    }
    return true;
  }

  /** Test seam. */
  clearForTest(): void {
    this.live.clear();
    this.devices.clear();
  }
}
