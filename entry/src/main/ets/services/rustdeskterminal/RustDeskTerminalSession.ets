import { util } from '@kit.ArkTS';
import { RustDeskTerminalLaunchTarget } from './RustDeskTerminalLaunch';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RustDeskTerminalEvent, RustDeskTerminalOpenConfig } from '../../types/rdpnapi';
import { CloudStore } from '../CloudStore';
import { ExtensionLoader } from '../ExtensionLoader';
import {
  RUSTDESK_TERMINAL_WRITE_MAX_BYTES,
  rustDeskTerminalErrorNameOf,
  rustDeskTerminalErrorView,
  rustDeskTerminalPromptAnswer
} from './RustDeskTerminalPolicy';
import {
  RustDeskTerminalEffect,
  RustDeskTerminalInputWriter,
  RustDeskTerminalOutputDecoder,
  RustDeskTerminalState,
  RustDeskTerminalPinWriteOutcome,
  RustDeskTerminalWriteResult,
  applyRustDeskTerminalEvent,
  applyRustDeskTerminalPinWrite
} from './RustDeskTerminalModel';
import { RustDeskTerminalRegistry } from './RustDeskTerminalRegistry';
import { RustDeskTerminalHostedSession } from './RustDeskTerminalSessionHost';

const DOMAIN: number = 0x0001;
const TAG: string = 'RustDeskTerminal';

/** Where a session reports. Called on the page's thread, in event order. */
export interface RustDeskTerminalListener {
  /** Any change of the session's state (prompt, step, phase, banner, notice). */
  onState: (state: RustDeskTerminalState) => void;
  /** Decoded shell output, in order. */
  onOutput: (text: string) => void;
}

/**
 * One native terminal as the page sees it (N-3). It owns the native session id, feeds the pure model with the
 * events, decodes the output, writes the input in bounded pieces and leaves the registry when the last event came.
 *
 * Nothing typed, printed or answered (password, 2FA code, OS account) is logged or kept after it was handed to the
 * native layer.
 */
export class RustDeskTerminalSession implements RustDeskTerminalHostedSession {
  private listener: RustDeskTerminalListener;
  private readonly model: RustDeskTerminalState = new RustDeskTerminalState();
  private readonly loader: ExtensionLoader = ExtensionLoader.getInstance();
  private readonly decoder: RustDeskTerminalOutputDecoder;
  private readonly writer: RustDeskTerminalInputWriter;
  private readonly pinSource: string;
  private readonly peerId: string;
  private readonly sourceRouteKey: string;
  private readonly launchTarget: RustDeskTerminalLaunchTarget | null;
  private sessionId: number = 0;
  private registryKey: number = 0;
  private finished: boolean = false;

  constructor(listener: RustDeskTerminalListener, pinSource: string, peerId: string, pinState: number,
    sourceRouteKey: string = '', launchTarget: RustDeskTerminalLaunchTarget | null = null) {
    this.listener = listener;
    this.pinSource = pinSource;
    this.peerId = peerId;
    this.sourceRouteKey = sourceRouteKey;
    this.launchTarget = launchTarget;
    this.model.pinState = pinState;
    const nativeDecoder: util.TextDecoder = new util.TextDecoder('utf-8');
    this.decoder = new RustDeskTerminalOutputDecoder((bytes: Uint8Array, more: boolean): string =>
      nativeDecoder.decodeToString(bytes, { stream: more }));
    this.writer = new RustDeskTerminalInputWriter((piece: string): number =>
      this.loader.rustDeskTerminalWrite(this.sessionId, piece), RUSTDESK_TERMINAL_WRITE_MAX_BYTES);
  }

  replaceListener(listener: RustDeskTerminalListener): void {
    this.listener = listener;
  }

  state(): RustDeskTerminalState {
    return this.model;
  }

  /** The native session id (0 before the open started). The background member is keyed by it. */
  nativeSessionId(): number {
    return this.sessionId;
  }

  isLive(): boolean {
    return this.sessionId > 0 && !this.finished;
  }

  deviceRouteKey(): string {
    return this.sourceRouteKey;
  }

  connectionTarget(): RustDeskTerminalLaunchTarget | null {
    return this.launchTarget;
  }

  /** Start the open. A refusal at the door (no native support, bad arguments) reads as a failed event. */
  open(config: RustDeskTerminalOpenConfig): void {
    this.model.osAccountSent = (config.osUser ?? '') !== '';
    this.registryKey = RustDeskTerminalRegistry.getInstance().enter((): void => { this.close(); },
      this.pinSource + '|' + this.peerId);
    const result: number = this.loader.rustDeskTerminalOpen(config, (event: RustDeskTerminalEvent): void => {
      this.handle(event);
    });
    if (result <= 0) {
      this.fail(rustDeskTerminalErrorNameOf(result), '');
      return;
    }
    this.sessionId = result;
    this.listener.onState(this.model);
  }

  private fail(name: string, detail: string): void {
    this.model.phase = 'failed';
    this.model.prompt = null;
    this.model.failureName = name;
    this.model.error = rustDeskTerminalErrorView(name, detail, 0, this.model.osAccountSent);
    this.leave();
    this.listener.onState(this.model);
  }

  private leave(): void {
    if (this.registryKey > 0) {
      RustDeskTerminalRegistry.getInstance().leave(this.registryKey);
      this.registryKey = 0;
    }
    this.finished = true;
  }

  private handle(event: RustDeskTerminalEvent): void {
    if (event.type === 'output') {
      if (event.data !== undefined && !this.finished) {
        const text: string = this.decoder.push(event.data);
        if (text.length > 0) {
          // Output proves the shell is up even if the `opened` event is still behind it.
          this.model.opened = true;
          this.listener.onOutput(text);
        }
      }
      return;
    }
    const effects: RustDeskTerminalEffect[] = applyRustDeskTerminalEvent(this.model, event, Date.now());
    for (let i = 0; i < effects.length; i++) {
      if (effects[i] === 'record_pin') { this.recordPin(); }
    }
    if (effects.indexOf('finished') >= 0) {
      this.decoder.reset();
      this.leave();
      // The library keeps the handle of an ended terminal until it is closed.
      if (this.sessionId > 0) { this.loader.rustDeskTerminalClose(this.sessionId); }
    }
    this.listener.onState(this.model);
  }

  /**
   * First use: keep the identity the device presented (N3).
   *  - a DIFFERENT key already on record (another terminal wrote it first) means this connection's identity does not
   *    match the record: the terminal is closed and the identity-changed page shown;
   *  - any other failure keeps the shell and says so in a notice of its own, and no "recorded" hint follows.
   */
  private recordPin(): void {
    const written = CloudStore.getInstance().recordRustDeskTerminalPin(
      this.pinSource, this.peerId, this.model.identityKey, Date.now());
    const outcome: RustDeskTerminalPinWriteOutcome = applyRustDeskTerminalPinWrite(
      this.model, written.ok ? 'ok' : written.code);
    if (outcome === 'keep') {
      hilog.warn(DOMAIN, TAG, 'identity record not written: ' + written.code);
    } else if (outcome === 'close') {
      hilog.warn(DOMAIN, TAG, 'identity record conflict so the terminal is closed');
      this.decoder.reset();
      this.leave();
      if (this.sessionId > 0) { this.loader.rustDeskTerminalClose(this.sessionId); }
    }
  }

  /** The person answered the open prompt. False when there is nothing to answer or the answer is not acceptable. */
  submitPrompt(typed: string): boolean {
    const prompt = this.model.prompt;
    if (prompt === null || this.sessionId <= 0) { return false; }
    const answer: string | null = rustDeskTerminalPromptAnswer(prompt.kind, typed);
    if (answer === null) { return false; }
    const accepted: boolean = this.loader.rustDeskTerminalSubmitAuth(
      this.sessionId, prompt.challengeId, prompt.kind, answer);
    if (accepted) {
      this.model.prompt = null;
      this.listener.onState(this.model);
    }
    return accepted;
  }

  write(text: string): RustDeskTerminalWriteResult {
    if (!this.isLive() || this.model.phase !== 'running') {
      const refused: RustDeskTerminalWriteResult = new RustDeskTerminalWriteResult();
      refused.code = -27;
      return refused;
    }
    return this.writer.send(text);
  }

  resize(rows: number, cols: number): void {
    if (!this.isLive() || this.model.phase !== 'running') { return; }
    if (rows > 0 && cols > 0 && rows <= 65535 && cols <= 65535) {
      this.loader.rustDeskTerminalResize(this.sessionId, Math.trunc(rows), Math.trunc(cols));
    }
  }

  /** Ask the native layer to close; the `ended` (or `failed`) event is the confirmation. */
  close(): void {
    if (this.sessionId > 0 && !this.finished) {
      this.loader.rustDeskTerminalClose(this.sessionId);
    }
  }
}
