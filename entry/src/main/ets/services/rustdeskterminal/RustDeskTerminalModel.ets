/**
 * RustDesk native terminal: the state a page shows and the rules that move it (N-3). Pure: the page's controller feeds
 * it the native events and executes the effects it asks for.
 *
 *   connecting ──auth──► (prompt) ──► connecting ──opened──► running ──ended──► ended
 *        └─────────failed──────────► failed                      └─overflow/invalid/lost──► ended (with a banner)
 *
 * What it guarantees (each pinned by a host test):
 *  - the security badge is shown only for a channel the native layer reported as encrypted AND verified;
 *  - the key the device presented is kept even when the open fails on a changed identity, so the page can show both
 *    fingerprints;
 *  - a first-use identity is recorded only after the shell opened, never before;
 *  - once a session failed or ended, later events change nothing (the native layer sends one last event, but a late
 *    straggler from a closing session must not revive the page).
 */
import { RustDeskTerminalEvent } from '../../types/rdpnapi';
import {
  RustDeskTerminalEndBanner,
  RustDeskTerminalErrorView,
  RustDeskTerminalProgressStep,
  rustDeskTerminalEndedBanner,
  rustDeskTerminalErrorNameOf,
  rustDeskTerminalErrorView,
  rustDeskTerminalShouldRecordPin,
  rustDeskTerminalStepOfStage
} from './RustDeskTerminalPolicy';
import { sshUtf8ByteLength } from '../ssh/web/SshWebMessagePortPolicy';
import { SshEncodedKey, encodePhysicalKey, sshBracketedPasteBody, sshVirtualKeyBarSequence } from '../SshTerminalInputPolicy';

export type RustDeskTerminalPhase = 'connecting' | 'running' | 'ended' | 'failed';

export class RustDeskTerminalPendingPrompt {
  challengeId: number = 0;
  kind: number = 0;
  attemptsRemaining: number = 0;
  expiresAtMs: number = 0;
}

export class RustDeskTerminalState {
  phase: RustDeskTerminalPhase = 'connecting';
  step: RustDeskTerminalProgressStep = 'device';
  prompt: RustDeskTerminalPendingPrompt | null = null;
  /** What the native key exchange reported for this connection. */
  encrypted: boolean = false;
  verified: boolean = false;
  /** The device's identity key as seen on this connection (64 hex), '' before it is known. */
  identityKey: string = '';
  /** The pin state the open was made with (0 first use, 1 expected, 2 unreadable). */
  pinState: number = 2;
  /** This attempt carried a Windows account. */
  osAccountSent: boolean = false;
  error: RustDeskTerminalErrorView | null = null;
  /** Stable protocol error name, separate from the device's free-form detail. */
  failureName: string = '';
  banner: RustDeskTerminalEndBanner | null = null;
  /** The latest TerminalError text from the device while the shell runs ('' for none). */
  notice: string = '';
  /** Shell output arrived or the shell was announced. */
  opened: boolean = false;
  /**
   * The identity could not be recorded (first use) although the shell is running. Kept apart from `notice` (which the
   * device's own messages overwrite) and shown until the terminal ends (N3).
   */
  pinNotice: string = '';
}

export type RustDeskTerminalEffect = 'record_pin' | 'finished';

/** The prompt's lifetime on screen, from the native `expiresInMs`. */
export function promptFromEvent(event: RustDeskTerminalEvent, nowMs: number): RustDeskTerminalPendingPrompt {
  const prompt: RustDeskTerminalPendingPrompt = new RustDeskTerminalPendingPrompt();
  prompt.challengeId = event.challengeId ?? 0;
  prompt.kind = event.kind ?? 0;
  prompt.attemptsRemaining = event.attemptsRemaining ?? 0;
  prompt.expiresAtMs = nowMs + (event.expiresInMs ?? 0);
  return prompt;
}

/** Apply one native event (not `output`, which the controller decodes and delivers to the screen). */
export function applyRustDeskTerminalEvent(state: RustDeskTerminalState, event: RustDeskTerminalEvent,
  nowMs: number): RustDeskTerminalEffect[] {
  const effects: RustDeskTerminalEffect[] = [];
  if (state.phase === 'failed' || state.phase === 'ended') { return effects; }
  if (event.type === 'progress') {
    if (state.phase === 'connecting') { state.step = rustDeskTerminalStepOfStage(event.stage ?? 0); }
  } else if (event.type === 'auth') {
    state.prompt = promptFromEvent(event, nowMs);
    state.step = 'device';
  } else if (event.type === 'security') {
    state.encrypted = event.encrypted === true;
    state.verified = event.verified === true;
    const key: string = event.identityPk ?? '';
    state.identityKey = state.verified && key.length === 64 ? key : '';
  } else if (event.type === 'opened') {
    state.phase = 'running';
    state.opened = true;
    state.prompt = null;
    state.error = null;
    if (rustDeskTerminalShouldRecordPin(state.pinState, state.identityKey)) { effects.push('record_pin'); }
  } else if (event.type === 'failed') {
    state.phase = 'failed';
    state.prompt = null;
    state.failureName = event.name ?? 'internal';
    state.error = rustDeskTerminalErrorView(state.failureName, event.detail ?? '',
      event.retryAfterSeconds ?? 0, state.osAccountSent);
    effects.push('finished');
  } else if (event.type === 'notice') {
    state.notice = event.text ?? '';
  } else if (event.type === 'ended') {
    state.phase = 'ended';
    state.prompt = null;
    state.banner = rustDeskTerminalEndedBanner(event.endKind ?? 3, event.value ?? 0, event.overflow === true);
    effects.push('finished');
  }
  return effects;
}

// ---------------------------------------------------------------------------
// Recording the identity of a first-use device (N3)
// ---------------------------------------------------------------------------

export const RUSTDESK_TERMINAL_PIN_NOT_RECORDED_NOTICE: string =
  '无法记录设备身份，这次连接已保留。下次连接仍会当作首次使用，请核对设备。';

export type RustDeskTerminalPinWriteOutcome = 'recorded' | 'close' | 'keep';

/**
 * What the result of writing a first-use identity means for the running terminal.
 *  - 'conflict': another terminal already recorded a DIFFERENT key for this device while this one was connecting. The
 *    identity of this connection does not match the record: that is the changed-identity case, so the terminal is
 *    closed and the identity page shown (never a quiet notice);
 *  - any other failure (store busy, restoring, damaged): the connection is kept and the person is told, in a notice of
 *    its own that no device message replaces; the first-use "recorded" hint is not shown.
 */
export function applyRustDeskTerminalPinWrite(state: RustDeskTerminalState, code: string): RustDeskTerminalPinWriteOutcome {
  if (code === 'ok') { return 'recorded'; }
  if (code === 'conflict') {
    state.phase = 'failed';
    state.prompt = null;
    state.failureName = 'peer_identity_changed';
    state.error = rustDeskTerminalErrorView(state.failureName, '', 0, state.osAccountSent);
    return 'close';
  }
  state.pinNotice = RUSTDESK_TERMINAL_PIN_NOT_RECORDED_NOTICE;
  return 'keep';
}

/** The "whose shell is this" hint is for a first use that was really recorded. */
export function rustDeskTerminalShouldShowFirstUseHint(state: RustDeskTerminalState, alreadyShown: boolean): boolean {
  return state.phase === 'running' && state.pinState === 0 && state.pinNotice === '' && !alreadyShown;
}

// ---------------------------------------------------------------------------
// Paste (N2)
// ---------------------------------------------------------------------------

export const RUSTDESK_TERMINAL_PASTE_MAX_BYTES: number = 256 * 1024;
export const RUSTDESK_TERMINAL_BRACKETED_PASTE_START: string = '\x1b[200~';
export const RUSTDESK_TERMINAL_BRACKETED_PASTE_END: string = '\x1b[201~';

export class RustDeskTerminalPasteOutcome {
  /** The whole paste was handed to the native layer. */
  sent: boolean = false;
  /** Refused before anything was sent: over the limit. */
  tooLarge: boolean = false;
  /** The native code that stopped the write (0 when sent). */
  code: number = 0;
  /** The write failed after the start marker may have gone out, and the end marker was sent so the shell is not left "pasting". */
  endMarkerRepaired: boolean = false;
}

/**
 * One paste, all or nothing. The text (with its bracketed-paste markers when the program asked for them) is measured
 * first and refused whole above the limit, so a limit hit can never cut the end marker off. Within the limit it is one
 * native write, which the library accepts or refuses as a whole; if a write still reports a failure after some bytes
 * went out, the end marker is sent on its own so the remote shell does not stay inside "bracketed paste".
 */
export function sendRustDeskTerminalPaste(write: (data: string) => RustDeskTerminalWriteResult, content: string,
  bracketed: boolean): RustDeskTerminalPasteOutcome {
  const outcome: RustDeskTerminalPasteOutcome = new RustDeskTerminalPasteOutcome();
  const body: string = bracketed ? sshBracketedPasteBody(content) : content;
  const normalized: string = body.replace(/\r\n/g, '\r').replace(/\n/g, '\r');
  const payload: string = bracketed ?
    RUSTDESK_TERMINAL_BRACKETED_PASTE_START + normalized + RUSTDESK_TERMINAL_BRACKETED_PASTE_END : normalized;
  if (sshUtf8ByteLength(payload) > RUSTDESK_TERMINAL_PASTE_MAX_BYTES) {
    outcome.tooLarge = true;
    return outcome;
  }
  const result: RustDeskTerminalWriteResult = write(payload);
  if (result.code === 0) {
    outcome.sent = true;
    return outcome;
  }
  outcome.code = result.code;
  if (bracketed && result.acceptedBytes > 0) {
    outcome.endMarkerRepaired = write(RUSTDESK_TERMINAL_BRACKETED_PASTE_END).code === 0;
  }
  return outcome;
}

// ---------------------------------------------------------------------------
// Input: text to the native layer in bounded pieces
// ---------------------------------------------------------------------------

/** Split on code points so no piece is longer than `maxBytes` of UTF-8 and no surrogate pair is cut. */
export function splitRustDeskTerminalText(text: string, maxBytes: number): string[] {
  const pieces: string[] = [];
  if (text.length === 0) { return pieces; }
  let start: number = 0;
  let bytes: number = 0;
  let index: number = 0;
  while (index < text.length) {
    const code: number = text.charCodeAt(index);
    let width: number = 1;
    let scalarBytes: number = 3;
    if (code <= 0x7f) {
      scalarBytes = 1;
    } else if (code <= 0x7ff) {
      scalarBytes = 2;
    } else if (code >= 0xd800 && code <= 0xdbff && index + 1 < text.length) {
      const next: number = text.charCodeAt(index + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        scalarBytes = 4;
        width = 2;
      }
    }
    if (bytes > 0 && bytes + scalarBytes > maxBytes) {
      pieces.push(text.substring(start, index));
      start = index;
      bytes = 0;
    }
    bytes += scalarBytes;
    index += width;
  }
  if (start < text.length) { pieces.push(text.substring(start)); }
  return pieces;
}

export class RustDeskTerminalWriteResult {
  /** Bytes of text handed to the native layer. */
  acceptedBytes: number = 0;
  /** 0, or the negative native code that stopped the write (the rest of the text is dropped, never queued). */
  code: number = 0;
}

/**
 * Writes typed or pasted text through `write` in pieces of at most `pieceBytes`. The page holds no queue of its own:
 * the library's input queue is the bound (512 KiB); when it refuses, the remaining text is dropped and the code is
 * returned so the page can say so. Text is never compressed here (the device does not look at the flag).
 */
export class RustDeskTerminalInputWriter {
  private readonly write: (piece: string) => number;
  private readonly pieceBytes: number;

  constructor(write: (piece: string) => number, pieceBytes: number) {
    this.write = write;
    this.pieceBytes = pieceBytes;
  }

  send(text: string): RustDeskTerminalWriteResult {
    const result: RustDeskTerminalWriteResult = new RustDeskTerminalWriteResult();
    const pieces: string[] = splitRustDeskTerminalText(text, this.pieceBytes);
    for (let i = 0; i < pieces.length; i++) {
      const code: number = this.write(pieces[i]);
      if (code !== 0) {
        result.code = code;
        return result;
      }
      result.acceptedBytes += sshUtf8ByteLength(pieces[i]);
    }
    return result;
  }
}

/** The native name of a write failure, for deciding what to tell the person. */
export function rustDeskTerminalWriteFailureName(code: number): string {
  return rustDeskTerminalErrorNameOf(code);
}

// ---------------------------------------------------------------------------
// Output: bytes to text across chunk boundaries
// ---------------------------------------------------------------------------

/**
 * Decodes shell output chunk by chunk. A multi-byte character may be split across two native events, so the decoder
 * keeps the incomplete tail between calls; it never keeps anything across sessions (`reset`).
 */
export class RustDeskTerminalOutputDecoder {
  private readonly decode: (bytes: Uint8Array, more: boolean) => string;

  constructor(decode: (bytes: Uint8Array, more: boolean) => string) {
    this.decode = decode;
  }

  push(chunk: ArrayBuffer): string {
    if (chunk.byteLength === 0) { return ''; }
    return this.decode(new Uint8Array(chunk), true);
  }

  /** Flush and forget what was pending (the end of a session; a new session starts clean). */
  reset(): void {
    this.decode(new Uint8Array(0), false);
  }
}

// ---------------------------------------------------------------------------
// Terminal modes: how keys are encoded for the program that runs in the shell
// ---------------------------------------------------------------------------

/**
 * What the xterm page reported about the running program (DECCKM, application keypad, alternate screen, mouse
 * reporting, bracketed paste). A full-screen program (vim, top, dialog) switches to application cursor keys and only
 * understands ESC O x for the arrows; the keyboard and the key bar both follow it, as in the SSH terminal.
 */
export class RustDeskTerminalKeyMode {
  applicationCursorKeys: boolean = false;
  applicationKeypad: boolean = false;
  alternateBuffer: boolean = false;
  mouseTracking: boolean = false;
  bracketedPaste: boolean = false;
}

export function rustDeskTerminalKeyModeOf(mouseTracking: boolean, applicationCursorKeys: boolean,
  applicationKeypad: boolean, alternateBuffer: boolean, bracketedPaste: boolean): RustDeskTerminalKeyMode {
  const mode: RustDeskTerminalKeyMode = new RustDeskTerminalKeyMode();
  mode.mouseTracking = mouseTracking === true;
  mode.applicationCursorKeys = applicationCursorKeys === true;
  mode.applicationKeypad = applicationKeypad === true;
  mode.alternateBuffer = alternateBuffer === true;
  mode.bracketedPaste = bracketedPaste === true;
  return mode;
}

/** The key bar's cursor, Home and End keys follow DECCKM like a physical keyboard's (the same rule as the SSH bar). */
export function rustDeskTerminalKeyBarSequence(sequence: string, mode: RustDeskTerminalKeyMode): string {
  return sshVirtualKeyBarSequence(sequence, mode.applicationCursorKeys);
}

/** A program that owns the whole screen: plain Ctrl+V stays ^V for it. */
export function rustDeskTerminalFullScreenProgram(mode: RustDeskTerminalKeyMode): boolean {
  return mode.alternateBuffer || mode.mouseTracking || mode.applicationCursorKeys || mode.applicationKeypad;
}

/** The modifiers the key bar holds locked (Ctrl, Alt, Shift stay on until tapped again, like the SSH terminal's). */
export class RustDeskTerminalModifierLocks {
  ctrl: boolean = false;
  alt: boolean = false;
  shift: boolean = false;
  /** AltGr held on the keyboard itself: its character is typed, not an Alt chord. */
  altGraph: boolean = false;
}

/**
 * A hardware key as the shell should receive it: the SSH terminal's encoder, with the program's cursor-key and keypad
 * modes and the key bar's locked modifiers applied.
 */
export function rustDeskTerminalEncodeHardwareKey(keyCode: number, keyText: string | undefined, unicode: number | undefined,
  ctrl: boolean, alt: boolean, shift: boolean, capsLock: boolean, mode: RustDeskTerminalKeyMode,
  locks: RustDeskTerminalModifierLocks): SshEncodedKey {
  return encodePhysicalKey({
    keyCode: keyCode,
    keyText: keyText,
    unicode: unicode,
    ctrl: ctrl || locks.ctrl,
    alt: alt || locks.alt,
    shift: shift || locks.shift,
    capsLock: capsLock,
    altGraph: locks.altGraph,
    allowKeyCodeFallback: true,
    applicationCursorKeys: mode.applicationCursorKeys,
    applicationKeypad: mode.applicationKeypad
  });
}
