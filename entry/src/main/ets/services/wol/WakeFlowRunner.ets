import { socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  WAKE_PROBE_INTERVAL_MS,
  WakePhase,
  wakeElapsedSeconds,
  wakeProbeShouldContinue
} from './WakeOnLanPolicy';
import { WakeSendErrorCode, WakeSendResult } from './WakeOnLanService';

const TAG: string = 'WakeFlow';

/** Single TCP connect attempt; true when something accepts the connection. */
export async function tcpReachable(address: string, port: number, timeoutMs: number): Promise<boolean> {
  if (address.trim().length === 0 || port < 1 || port > 65535) { return false; }
  const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
  let ok: boolean = false;
  try {
    await tcp.connect({ address: { address: address.trim(), port: port }, timeout: timeoutMs });
    ok = true;
  } catch (_err) {
    ok = false;
  }
  try { await tcp.close(); } catch (_e) { /* ignore */ }
  return ok;
}

export interface WakeFlowProgress {
  phase: WakePhase;
  elapsedSeconds: number;
  /** Set when phase is 'failed'. */
  errorCode: WakeSendErrorCode;
  /** Packets accepted by the stack (direct send) or 1 for a relay. */
  sent: number;
}

export type WakeSender = () => Promise<WakeSendResult>;
export type WakeProbe = () => Promise<boolean>;
export type WakeProgressListener = (progress: WakeFlowProgress) => void;

/**
 * Send → poll until the host answers or 120 s pass. One runner per attempt;
 * `cancel()` stops polling (e.g. the sheet closes or the page goes away).
 * `pause()`/`resume()` follow page visibility so nothing runs in background.
 */
export class WakeFlowRunner {
  private cancelled: boolean = false;
  private paused: boolean = false;
  private startedAt: number = 0;
  private timer: number = -1;
  private probing: boolean = false;
  private finished: boolean = false;
  private sent: number = 0;

  private readonly sender: WakeSender;
  private readonly probe: WakeProbe;
  private readonly listener: WakeProgressListener;

  constructor(sender: WakeSender, probe: WakeProbe, listener: WakeProgressListener) {
    this.sender = sender;
    this.probe = probe;
    this.listener = listener;
  }

  async start(): Promise<void> {
    this.emit('sending', '');
    let result: WakeSendResult;
    try {
      result = await this.sender();
    } catch (_err) {
      this.finish('failed', 'E-WOL-SEND');
      return;
    }
    if (this.cancelled) { return; }
    if (!result.ok) {
      this.finish('failed', result.errorCode === '' ? 'E-WOL-SEND' : result.errorCode);
      return;
    }
    this.sent = result.sent;
    this.startedAt = Date.now();
    this.emit('waiting', '');
    this.schedule(WAKE_PROBE_INTERVAL_MS);
  }

  cancel(): void {
    this.cancelled = true;
    this.clearTimer();
  }

  pause(): void {
    this.paused = true;
    this.clearTimer();
  }

  resume(): void {
    if (!this.paused || this.cancelled || this.finished) { return; }
    this.paused = false;
    if (this.startedAt > 0) { this.schedule(0); }
  }

  isActive(): boolean {
    return !this.cancelled && !this.finished;
  }

  private schedule(delayMs: number): void {
    this.clearTimer();
    if (this.cancelled || this.paused || this.finished) { return; }
    this.timer = setTimeout((): void => { this.tick(); }, delayMs);
  }

  private clearTimer(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private async tick(): Promise<void> {
    this.timer = -1;
    if (this.cancelled || this.paused || this.finished || this.probing) { return; }
    const now: number = Date.now();
    if (!wakeProbeShouldContinue(this.startedAt, now)) {
      this.finish('timeout', '');
      return;
    }
    this.emit('waiting', '');
    this.probing = true;
    let online: boolean = false;
    try {
      online = await this.probe();
    } catch (_err) {
      online = false;
    }
    this.probing = false;
    if (this.cancelled || this.finished) { return; }
    if (online) {
      hilog.info(0x0001, TAG, 'host online after %{public}d s', wakeElapsedSeconds(this.startedAt, Date.now()));
      this.finish('online', '');
      return;
    }
    this.schedule(WAKE_PROBE_INTERVAL_MS);
  }

  private finish(phase: WakePhase, errorCode: WakeSendErrorCode): void {
    if (this.finished) { return; }
    this.finished = true;
    this.clearTimer();
    this.emit(phase, errorCode);
  }

  private emit(phase: WakePhase, errorCode: WakeSendErrorCode): void {
    if (this.cancelled) { return; }
    this.listener({
      phase: phase,
      elapsedSeconds: this.startedAt > 0 ? wakeElapsedSeconds(this.startedAt, Date.now()) : 0,
      errorCode: errorCode,
      sent: this.sent
    });
  }
}
