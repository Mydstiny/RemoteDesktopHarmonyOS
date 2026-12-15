import { describe, it, expect } from '@ohos/hypium';
import {
  RUSTDESK_CHAT_MAX_BYTES,
  RustDeskPeerInteraction,
  RustDeskPeerInteractionPort,
  rustDeskChatTextVerdict,
  rustDeskUtf8ByteLength
} from '../../../main/ets/services/RustDeskPeerInteraction';

class AnswerRecord {
  sessionId: number = 0;
  accept: boolean = false;
  reqTimestamp: number = 0;
}

class FakePeerPort implements RustDeskPeerInteractionPort {
  incoming: number = 0;
  answers: AnswerRecord[] = [];
  answerResult: boolean = true;
  sent: string[] = [];
  sendResult: boolean = true;
  inbox: string[] = [];
  restarts: number = 0;
  blockInput: boolean[] = [];
  permissionGranted: boolean = false;

  getRustDeskIncomingVoiceCall(sessionId: number): number {
    return sessionId === 7 ? this.incoming : 0;
  }

  answerRustDeskVoiceCall(sessionId: number, accept: boolean, reqTimestamp: number): boolean {
    const record: AnswerRecord = new AnswerRecord();
    record.sessionId = sessionId;
    record.accept = accept;
    record.reqTimestamp = reqTimestamp;
    this.answers.push(record);
    this.incoming = 0;
    return this.answerResult;
  }

  sendRustDeskChatMessage(sessionId: number, text: string): boolean {
    this.sent.push(text);
    return sessionId === 7 && this.sendResult;
  }

  takeRustDeskChatMessage(sessionId: number): string {
    if (sessionId !== 7 || this.inbox.length === 0) {
      return '';
    }
    return this.inbox.shift() as string;
  }

  restartRustDeskRemote(sessionId: number): boolean {
    this.restarts++;
    return sessionId === 7 && this.permissionGranted;
  }

  toggleRustDeskBlockInput(sessionId: number, on: boolean): boolean {
    this.blockInput.push(on);
    return sessionId === 7 && this.permissionGranted;
  }
}

export default function rustDeskPeerInteractionTest(): void {
  describe('RustDeskPeerInteraction', (): void => {
    it('reports_an_incoming_voice_call_once_and_answers_it_with_its_timestamp', 0, (): void => {
      const port: FakePeerPort = new FakePeerPort();
      const peer: RustDeskPeerInteraction = new RustDeskPeerInteraction(port, 7);
      expect(peer.pollIncomingVoiceCall()).assertEqual(0);
      expect(peer.answerVoiceCall(true)).assertFalse();
      port.incoming = 1700000000123;
      expect(peer.pollIncomingVoiceCall()).assertEqual(1700000000123);
      expect(peer.pollIncomingVoiceCall()).assertEqual(0);
      expect(peer.pendingVoiceCall()).assertEqual(1700000000123);
      expect(peer.answerVoiceCall(true)).assertTrue();
      expect(port.answers.length).assertEqual(1);
      expect(port.answers[0].accept).assertTrue();
      expect(port.answers[0].reqTimestamp).assertEqual(1700000000123);
      expect(peer.pendingVoiceCall()).assertEqual(0);
      expect(peer.answerVoiceCall(false)).assertFalse();
    });

    it('a_timed_out_call_clears_and_a_new_request_is_reported_again', 0, (): void => {
      const port: FakePeerPort = new FakePeerPort();
      const peer: RustDeskPeerInteraction = new RustDeskPeerInteraction(port, 7);
      port.incoming = 11;
      expect(peer.pollIncomingVoiceCall()).assertEqual(11);
      port.incoming = 0;
      expect(peer.pollIncomingVoiceCall()).assertEqual(0);
      expect(peer.pendingVoiceCall()).assertEqual(0);
      expect(peer.answerVoiceCall(true)).assertFalse();
      port.incoming = 12;
      expect(peer.pollIncomingVoiceCall()).assertEqual(12);
      expect(peer.answerVoiceCall(false)).assertTrue();
      expect(port.answers[0].accept).assertFalse();
      expect(port.answers[0].reqTimestamp).assertEqual(12);
    });

    it('chat_text_is_checked_before_it_reaches_native', 0, (): void => {
      expect(rustDeskUtf8ByteLength('abc')).assertEqual(3);
      expect(rustDeskUtf8ByteLength('é')).assertEqual(2);
      expect(rustDeskUtf8ByteLength('你好')).assertEqual(6);
      expect(rustDeskUtf8ByteLength('😀')).assertEqual(4);
      expect(rustDeskChatTextVerdict('  ')).assertEqual('empty');
      expect(rustDeskChatTextVerdict('a'.repeat(RUSTDESK_CHAT_MAX_BYTES))).assertEqual('sent');
      expect(rustDeskChatTextVerdict('字'.repeat(1366))).assertEqual('too_long');

      const port: FakePeerPort = new FakePeerPort();
      const peer: RustDeskPeerInteraction = new RustDeskPeerInteraction(port, 7);
      expect(peer.sendChat('hello')).assertEqual('sent');
      expect(peer.sendChat('')).assertEqual('empty');
      expect(port.sent.length).assertEqual(1);
      port.sendResult = false;
      expect(peer.sendChat('again')).assertEqual('rejected');
    });

    it('drains_peer_chat_in_order_and_bounded', 0, (): void => {
      const port: FakePeerPort = new FakePeerPort();
      const peer: RustDeskPeerInteraction = new RustDeskPeerInteraction(port, 7);
      expect(peer.drainChat().length).assertEqual(0);
      port.inbox = ['one', 'two', 'three'];
      const first: string[] = peer.drainChat(2);
      expect(first.length).assertEqual(2);
      expect(first[0]).assertEqual('one');
      expect(first[1]).assertEqual('two');
      const rest: string[] = peer.drainChat();
      expect(rest.length).assertEqual(1);
      expect(rest[0]).assertEqual('three');
    });

    it('restart_and_block_input_report_the_core_permission_verdict', 0, (): void => {
      const port: FakePeerPort = new FakePeerPort();
      const peer: RustDeskPeerInteraction = new RustDeskPeerInteraction(port, 7);
      expect(peer.restartRemote()).assertFalse();
      expect(peer.setBlockInput(true)).assertFalse();
      port.permissionGranted = true;
      expect(peer.restartRemote()).assertTrue();
      expect(peer.setBlockInput(false)).assertTrue();
      expect(port.restarts).assertEqual(2);
      expect(port.blockInput.length).assertEqual(2);
      expect(port.blockInput[1]).assertFalse();
    });
  });
}
