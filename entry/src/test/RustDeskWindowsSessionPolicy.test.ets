import { describe, expect, it } from '@ohos/hypium';
import {
  parseRustDeskWindowsSessions,
  rememberRustDeskWindowsSessionSwitch,
  RUSTDESK_WINDOWS_SESSION_MAX_OPTIONS,
  rustDeskWindowsSessionAction,
  rustDeskWindowsSessionLabel,
  rustDeskWindowsSessionEndTitle,
  RustDeskWindowsSessionList,
  rustDeskWindowsSessionOptions,
  takeRustDeskWindowsSessionSwitch
} from '../main/ets/services/RustDeskWindowsSessionPolicy';

export default function rustDeskWindowsSessionPolicyTest() {
  describe('RustDeskWindowsSessionPolicy', () => {
    it('parses_the_native_text_and_skips_bad_lines', 0, () => {
      const list: RustDeskWindowsSessionList =
        parseRustDeskWindowsSessions('3\n1\tConsole: a (running)\nbad\n3\tRDP: b');
      expect(list.currentSid).assertEqual(3);
      expect(list.sessions.length).assertEqual(2);
      expect(list.sessions[1].name).assertEqual('RDP: b');
      expect(parseRustDeskWindowsSessions('').sessions.length).assertEqual(0);
    });

    it('asks_unless_the_current_session_was_already_picked', 0, () => {
      const list: RustDeskWindowsSessionList = parseRustDeskWindowsSessions('3\n1\ta\n3\tb');
      expect(rustDeskWindowsSessionAction(list, -1)).assertEqual('ask');
      expect(rustDeskWindowsSessionAction(list, 1)).assertEqual('ask');
      expect(rustDeskWindowsSessionAction(list, 3)).assertEqual('confirm_current');
      expect(rustDeskWindowsSessionAction(parseRustDeskWindowsSessions(''), 3)).assertEqual('none');
    });

    it('always_offers_the_current_session', 0, () => {
      const lines: string[] = ['9'];
      for (let sid: number = 1; sid <= 9; sid++) {
        lines.push(sid.toString() + '\tS' + sid.toString());
      }
      const options = rustDeskWindowsSessionOptions(parseRustDeskWindowsSessions(lines.join('\n')));
      expect(options.length).assertEqual(RUSTDESK_WINDOWS_SESSION_MAX_OPTIONS);
      expect(options[options.length - 1].sid).assertEqual(9);
    });

    it('labels_the_current_session_and_a_nameless_one', 0, () => {
      expect(rustDeskWindowsSessionLabel({ sid: 3, name: 'RDP: b' }, 3)).assertEqual('RDP: b（当前）');
      expect(rustDeskWindowsSessionLabel({ sid: 1, name: ' ' }, 3)).assertEqual('会话 1');
    });

    it('names_only_the_ends_the_user_chose', 0, () => {
      expect(rustDeskWindowsSessionEndTitle('x [E-RUSTDESK-WINDOWS-SESSION-SWITCH]')).assertEqual('已切换 Windows 会话');
      expect(rustDeskWindowsSessionEndTitle('x [E-RUSTDESK-WINDOWS-SESSION-CANCELLED]')).assertEqual('已取消连接');
      expect(rustDeskWindowsSessionEndTitle('x [E-RUSTDESK-FIRST-FRAME-STATE]')).assertEqual('');
    });

    it('hands_a_switch_to_one_later_connection_of_the_same_host', 0, () => {
      rememberRustDeskWindowsSessionSwitch('host-a', 2);
      expect(takeRustDeskWindowsSessionSwitch('host-b')).assertEqual(-1);
      expect(takeRustDeskWindowsSessionSwitch('host-a')).assertEqual(2);
      expect(takeRustDeskWindowsSessionSwitch('host-a')).assertEqual(-1);
    });
  });
}
