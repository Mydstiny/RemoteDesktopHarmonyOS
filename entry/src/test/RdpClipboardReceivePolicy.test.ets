import { describe, expect, it } from '@ohos/hypium';
import {
  rdpFilesOfferFailureCode,
  rdpFilesReceiveFailureCode,
  rdpFilesReceiveFailureText,
  rdpFilesRequestRefusedText
} from '../main/ets/services/RdpClipboardReceivePolicy';

export default function rdpClipboardReceivePolicyTest(): void {
  describe('RdpClipboardReceivePolicy', (): void => {
    it('keeps_codes_stable_and_folds_unknown_tokens', 0, (): void => {
      expect(rdpFilesOfferFailureCode('clipboard_offer_expired')).assertEqual(110);
      expect(rdpFilesOfferFailureCode('new_token')).assertEqual(119);
      expect(rdpFilesReceiveFailureCode('receive_rejected')).assertEqual(210);
      expect(rdpFilesOfferFailureCode('hierarchy_unsafe')).assertEqual(117);
      expect(rdpFilesReceiveFailureCode('clipboard_changed_without_lock')).assertEqual(216);
      expect(rdpFilesReceiveFailureCode('insufficient_storage')).assertEqual(219);
      expect(rdpFilesReceiveFailureCode('new_token')).assertEqual(234);
    });

    it('names_the_reason_a_receive_stopped', 0, (): void => {
      expect(rdpFilesReceiveFailureText('insufficient_storage')).assertEqual('本机存储空间不足');
      expect(rdpFilesReceiveFailureText('clipboard_changed_without_lock').indexOf('重新复制') >= 0).assertTrue();
      expect(rdpFilesReceiveFailureText('new_token')).assertEqual('接收未完成，请重试');
      expect(rdpFilesReceiveFailureText('')).assertEqual('接收未完成，请重试');
    });

    it('tells_a_stale_offer_from_nothing_copied', 0, (): void => {
      expect(rdpFilesRequestRefusedText('files').indexOf('重新复制') >= 0).assertTrue();
      expect(rdpFilesRequestRefusedText('none').indexOf('Ctrl+C') >= 0).assertTrue();
    });
  });
}
