/**
 * RustDeskPeerInteraction — the ArkTS port for RustDesk peer interaction
 * (CONTRACT-03): peer-initiated voice calls, Misc.chat_message in both
 * directions, remote restart and remote input blocking.
 *
 * No page owns these yet. The class only talks to a port (ExtensionLoader in
 * production, a fake in tests) and turns the polled native state into events:
 * an incoming call is reported once per request, chat text is drained in
 * order, and invalid chat text never reaches the native layer. The Rust core
 * refuses an unanswered call by itself (30 s once polled, 5 s if nobody
 * polls), so a missing UI never leaves the peer waiting.
 */

/** Same limit as the Rust core (peer_chat::CHAT_TEXT_MAX_BYTES). */
export const RUSTDESK_CHAT_MAX_BYTES: number = 4096;
/** Chat messages taken per drain at most, so one poll never blocks the UI thread for long. */
export const RUSTDESK_CHAT_DRAIN_LIMIT: number = 16;

export interface RustDeskPeerInteractionPort {
  getRustDeskIncomingVoiceCall(sessionId: number): number;
  answerRustDeskVoiceCall(sessionId: number, accept: boolean, reqTimestamp: number): boolean;
  sendRustDeskChatMessage(sessionId: number, text: string): boolean;
  takeRustDeskChatMessage(sessionId: number): string;
  restartRustDeskRemote(sessionId: number): boolean;
  toggleRustDeskBlockInput(sessionId: number, on: boolean): boolean;
}

export type RustDeskChatSendResult = 'sent' | 'empty' | 'too_long' | 'rejected';

/** UTF-8 byte length of `text` (surrogate pairs count as one 4-byte character). */
export function rustDeskUtf8ByteLength(text: string): number {
  let bytes: number = 0;
  for (let index: number = 0; index < text.length; index++) {
    const code: number = text.charCodeAt(index);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xd800 && code <= 0xdbff && index + 1 < text.length) {
      const next: number = text.charCodeAt(index + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        bytes += 4;
        index++;
      } else {
        bytes += 3;
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

/** Why outgoing chat text would be refused, or 'sent' when it may go out. */
export function rustDeskChatTextVerdict(text: string): RustDeskChatSendResult {
  if (text.trim().length === 0) {
    return 'empty';
  }
  if (rustDeskUtf8ByteLength(text) > RUSTDESK_CHAT_MAX_BYTES) {
    return 'too_long';
  }
  return 'sent';
}

export class RustDeskPeerInteraction {
  private readonly port: RustDeskPeerInteractionPort;
  private readonly sessionId: number;
  private incomingTimestamp: number = 0;

  constructor(port: RustDeskPeerInteractionPort, sessionId: number) {
    this.port = port;
    this.sessionId = sessionId;
  }

  /**
   * Poll for a peer-initiated voice call. Returns its request timestamp the
   * first time it is seen, 0 otherwise (none, or already reported).
   */
  pollIncomingVoiceCall(): number {
    const raw: number = this.port.getRustDeskIncomingVoiceCall(this.sessionId);
    const requested: number = raw > 0 ? raw : 0;
    if (requested === this.incomingTimestamp) {
      return 0;
    }
    this.incomingTimestamp = requested;
    return requested;
  }

  /** The call currently waiting for an answer (0 when none). */
  pendingVoiceCall(): number {
    return this.incomingTimestamp;
  }

  /** Answer the reported call; false when there is none or the core refused. */
  answerVoiceCall(accept: boolean): boolean {
    const requested: number = this.incomingTimestamp;
    if (requested <= 0) {
      return false;
    }
    this.incomingTimestamp = 0;
    return this.port.answerRustDeskVoiceCall(this.sessionId, accept, requested);
  }

  sendChat(text: string): RustDeskChatSendResult {
    const verdict: RustDeskChatSendResult = rustDeskChatTextVerdict(text);
    if (verdict !== 'sent') {
      return verdict;
    }
    return this.port.sendRustDeskChatMessage(this.sessionId, text) ? 'sent' : 'rejected';
  }

  /** Chat text the peer sent since the last drain, oldest first. */
  drainChat(limit: number = RUSTDESK_CHAT_DRAIN_LIMIT): string[] {
    const messages: string[] = [];
    while (messages.length < limit) {
      const text: string = this.port.takeRustDeskChatMessage(this.sessionId);
      if (text.length === 0) {
        break;
      }
      messages.push(text);
    }
    return messages;
  }

  /** Refused by the core unless the peer granted the restart permission. */
  restartRemote(): boolean {
    return this.port.restartRustDeskRemote(this.sessionId);
  }

  /** Refused by the core unless the peer granted the block-input permission. */
  setBlockInput(on: boolean): boolean {
    return this.port.toggleRustDeskBlockInput(this.sessionId, on);
  }
}
