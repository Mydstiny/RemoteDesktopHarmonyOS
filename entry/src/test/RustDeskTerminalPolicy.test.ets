import { expect } from '@ohos/hypium';
import { auditedDescribe as describe, auditedIt as it } from '../main/ets/services/FocusedTestRegistrationAudit';
import {
  RustDeskTerminalErrorView,
  RustDeskTerminalPinInput,
  RustDeskTerminalPromptView,
  rustDeskTerminalBadge,
  rustDeskTerminalDisplayBanner,
  rustDeskTerminalPromptView,
  rustDeskTerminalStepOfStage,
  rustDeskTerminalErrorView,
  rustDeskTerminalOffered,
  rustDeskTerminalPinInput,
  rustDeskTerminalRejection
} from '../main/ets/services/rustdeskterminal/RustDeskTerminalPolicy';
import {
  RustDeskTerminalKeyMode,
  RustDeskTerminalPasteOutcome,
  RustDeskTerminalState,
  RustDeskTerminalWriteResult,
  applyRustDeskTerminalEvent,
  applyRustDeskTerminalPinWrite,
  rustDeskTerminalKeyBarSequence,
  rustDeskTerminalKeyModeOf,
  sendRustDeskTerminalPaste,
  splitRustDeskTerminalText
} from '../main/ets/services/rustdeskterminal/RustDeskTerminalModel';
import { RustDeskTerminalEvent } from '../main/ets/types/rdpnapi';

const KEY_A: string = 'a1'.repeat(32);

export default function RustDeskTerminalPolicyTest(): void {
  describe('RustDeskTerminalPolicy', (): void => {
    it('a_release_build_offers_no_terminal', 0, (): void => {
      expect(rustDeskTerminalOffered(false, 3)).assertFalse();
      expect(rustDeskTerminalOffered(true, 1)).assertFalse();
      expect(rustDeskTerminalOffered(true, 2)).assertTrue();
    });
    it('the_rejection_page_has_no_way_to_continue', 0, (): void => {
      const view: RustDeskTerminalErrorView = rustDeskTerminalRejection('direct');
      expect(view.title).assertEqual('此连接无法使用 RustDesk 终端');
      expect(view.primary).assertEqual('use_ssh');
      expect(view.secondary).assertEqual('learn_more');
      expect(view.tertiary).assertEqual('back');
    });
    it('an_identity_change_offers_back_and_manage_trust_only', 0, (): void => {
      const view: RustDeskTerminalErrorView = rustDeskTerminalErrorView('peer_identity_changed', '', 0, false);
      expect(view.primary).assertEqual('back');
      expect(view.secondary).assertEqual('manage_trust');
      expect(view.retryable).assertFalse();
    });
    it('an_unreadable_record_is_never_a_first_use', 0, (): void => {
      const unreadable: RustDeskTerminalPinInput = rustDeskTerminalPinInput('unavailable', KEY_A);
      expect(unreadable.state).assertEqual(2);
      expect(unreadable.key).assertEqual('');
      expect(rustDeskTerminalPinInput('none', '').state).assertEqual(0);
      expect(rustDeskTerminalPinInput('pinned', KEY_A).state).assertEqual(1);
    });
    it('the_badge_needs_an_encrypted_and_verified_channel', 0, (): void => {
      expect(rustDeskTerminalBadge(true, true, false)).assertEqual('已加密 · 设备身份已验证');
      expect(rustDeskTerminalBadge(true, false, false)).assertEqual('');
    });
    it('the_pin_is_recorded_only_after_the_shell_opened_on_a_first_use', 0, (): void => {
      const state: RustDeskTerminalState = new RustDeskTerminalState();
      state.pinState = 0;
      const security: RustDeskTerminalEvent = { type: 'security', encrypted: true, verified: true, identityPk: KEY_A };
      applyRustDeskTerminalEvent(state, security, 1000);
      expect(state.phase).assertEqual('connecting');
      const opened: RustDeskTerminalEvent = { type: 'opened' };
      expect(applyRustDeskTerminalEvent(state, opened, 1000).length).assertEqual(1);
      expect(state.phase).assertEqual('running');
    });
    it('the_key_bar_follows_the_cursor_key_mode_of_the_program', 0, (): void => {
      const normal: RustDeskTerminalKeyMode = rustDeskTerminalKeyModeOf(false, false, false, false, false);
      const application: RustDeskTerminalKeyMode = rustDeskTerminalKeyModeOf(false, true, false, true, false);
      expect(rustDeskTerminalKeyBarSequence('\u001b[A', normal)).assertEqual('\u001b[A');
      expect(rustDeskTerminalKeyBarSequence('\u001b[A', application)).assertEqual('\u001bOA');
      expect(rustDeskTerminalKeyBarSequence('\u001b[5~', application)).assertEqual('\u001b[5~');
    });
    it('the_approval_question_has_a_button_and_the_wait_is_its_own_step', 0, (): void => {
      const view: RustDeskTerminalPromptView = rustDeskTerminalPromptView(3, 0);
      expect(view.primary).assertEqual('请求对方批准');
      expect(rustDeskTerminalStepOfStage(7)).assertEqual('approval');
    });
    it('a_paste_over_the_limit_is_refused_whole_and_a_conflicting_record_closes_the_terminal', 0, (): void => {
      const writes: string[] = [];
      const outcome: RustDeskTerminalPasteOutcome = sendRustDeskTerminalPaste((data: string): RustDeskTerminalWriteResult => {
        writes.push(data);
        return new RustDeskTerminalWriteResult();
      }, 'x'.repeat(300 * 1024), true);
      expect(outcome.tooLarge).assertTrue();
      expect(writes.length).assertEqual(0);
      const state: RustDeskTerminalState = new RustDeskTerminalState();
      expect(applyRustDeskTerminalPinWrite(state, 'conflict')).assertEqual('close');
      expect(state.phase).assertEqual('failed');
      const other: RustDeskTerminalState = new RustDeskTerminalState();
      expect(applyRustDeskTerminalPinWrite(other, 'failed')).assertEqual('keep');
      expect(other.pinNotice.length > 0).assertTrue();
      expect(rustDeskTerminalDisplayBanner(true, null) !== null).assertTrue();
    });
    it('typed_text_is_split_on_code_points', 0, (): void => {
      const pieces: string[] = splitRustDeskTerminalText('😀😀😀', 8);
      expect(pieces.join('')).assertEqual('😀😀😀');
      expect(pieces.length).assertEqual(2);
    });
  });
}
