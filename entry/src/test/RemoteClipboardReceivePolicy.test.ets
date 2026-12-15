import { describe, expect, it } from '@ohos/hypium';
import { RemoteClipboardReceiveState, remoteClipboardContentKey,
  remoteClipboardReceiveAction } from '../main/ets/services/RemoteClipboardReceivePolicy';

function files(protocol: string, desktop: boolean, automatic: boolean, accepted: boolean): string {
  const state: RemoteClipboardReceiveState = { kind: 'files', protocol, desktop, automatic, accepted,
    textOffered: false, imageOffered: false };
  return remoteClipboardReceiveAction(state);
}

function rich(automatic: boolean, accepted: boolean, textOffered: boolean, imageOffered: boolean): string {
  const state: RemoteClipboardReceiveState = { kind: 'rich', protocol: 'rdp', desktop: true, automatic, accepted,
    textOffered, imageOffered };
  return remoteClipboardReceiveAction(state);
}

export default function remoteClipboardReceivePolicyTest() {
  describe('RemoteClipboardReceivePolicy', () => {
    it('files_wait_for_the_user_on_a_desktop', 0, () => {
      expect(files('rdp', true, false, false)).assertEqual('offer');
      expect(files('rustdesk', true, false, false)).assertEqual('offer');
      expect(files('rdp', true, false, true)).assertEqual('receive');
      expect(files('rdp', true, true, false)).assertEqual('receive');
      expect(files('vnc', true, true, true)).assertEqual('ignore');
    });

    it('phones_keep_the_file_panel', 0, () => {
      expect(files('rdp', false, true, false)).assertEqual('panel');
      expect(files('rustdesk', false, true, false)).assertEqual('ignore');
    });

    it('text_always_follows_and_a_picture_alone_waits', 0, () => {
      expect(rich(false, false, true, true)).assertEqual('receiveText');
      expect(rich(false, false, false, true)).assertEqual('offer');
      expect(rich(false, false, false, false)).assertEqual('receive');
      expect(rich(false, true, false, true)).assertEqual('receive');
      expect(rich(true, false, true, true)).assertEqual('receive');
    });

    it('a_copy_is_named_per_connection', 0, () => {
      expect(remoteClipboardContentKey(3, 9) === remoteClipboardContentKey(4, 9)).assertFalse();
    });
  });
}
