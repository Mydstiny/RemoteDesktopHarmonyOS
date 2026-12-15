import { describe, expect, it } from '@ohos/hypium';
import {
  rdpImeClipboardSettingKey,
  remoteImeTextHasNonAscii,
  remoteImeTextUsesClipboard
} from '../main/ets/services/RemoteImeClipboardPolicy';

export default function remoteImeClipboardPolicyTest(): void {
  describe('RemoteImeClipboardPolicy', (): void => {
    it('chinese_text_goes_through_the_clipboard_only_when_switched_on_for_rdp', 0, (): void => {
      expect(remoteImeTextUsesClipboard('rdp', true, '你好')).assertTrue();
      expect(remoteImeTextUsesClipboard('rdp', true, 'ls 中文')).assertTrue();
      expect(remoteImeTextUsesClipboard('rdp', false, '你好')).assertFalse();
      expect(remoteImeTextUsesClipboard('vnc', true, '你好')).assertFalse();
      expect(remoteImeTextUsesClipboard('rdp', true, 'abc 123')).assertFalse();
      expect(remoteImeTextUsesClipboard('rdp', true, '')).assertFalse();
    });

    it('non_ascii_detection_covers_bmp_and_surrogates', 0, (): void => {
      expect(remoteImeTextHasNonAscii('hello ~')).assertFalse();
      expect(remoteImeTextHasNonAscii('é')).assertTrue();
      expect(remoteImeTextHasNonAscii('🙂')).assertTrue();
      expect(remoteImeTextHasNonAscii('，')).assertTrue();
    });

    it('setting_key_is_per_host', 0, (): void => {
      expect(rdpImeClipboardSettingKey(' host-1 ')).assertEqual('rdpImeTextViaClipboard:host-1');
      expect(rdpImeClipboardSettingKey('a') === rdpImeClipboardSettingKey('b')).assertFalse();
    });
  });
}
