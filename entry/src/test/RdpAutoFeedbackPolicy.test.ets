import { describe, it, expect } from '@ohos/hypium';
import {
  RDP_AUTO_FEEDBACK_CLOSED_AFTER_CONNECT,
  RDP_AUTO_FEEDBACK_DOWNGRADE_FAILED,
  RDP_AUTO_FEEDBACK_INTERVAL_MS,
  RDP_AUTO_FEEDBACK_LEGACY_TLS,
  RDP_AUTO_FEEDBACK_NEGOTIATION,
  RDP_AUTO_FEEDBACK_NONE,
  RDP_AUTO_FEEDBACK_STANDARD_SECURITY,
  RDP_AUTO_FEEDBACK_TLS_HANDSHAKE,
  RDP_AUTO_FEEDBACK_UNSUPPORTED_CIPHERS,
  rdpAutoFeedbackCategory,
  rdpAutoFeedbackMailBody,
  rdpAutoFeedbackShouldOffer
} from '../main/ets/services/RdpAutoFeedbackPolicy';

export default function rdpAutoFeedbackPolicyTest() {
  describe('RdpAutoFeedbackPolicy', (): void => {
    it('offers_only_for_the_closed_set_of_bastion_and_old_server_failures', 0, (): void => {
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20008', verdict: null, probeErrorCode: null, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_TLS_HANDSHAKE);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000c', verdict: 0, probeErrorCode: -22, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NEGOTIATION);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000C', verdict: 0, probeErrorCode: -19, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NEGOTIATION);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20008', verdict: 2, probeErrorCode: 0, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_LEGACY_TLS);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000C', verdict: -18, probeErrorCode: -18, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_STANDARD_SECURITY);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20008', verdict: 3, probeErrorCode: -22, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_UNSUPPORTED_CIPHERS);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20008', verdict: 0, probeErrorCode: -22, downgradeUsed: true }))
        .assertEqual(RDP_AUTO_FEEDBACK_DOWNGRADE_FAILED);
      // A transport failure only counts when the check reached the RDP service.
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000D', verdict: 0, probeErrorCode: -22, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_CLOSED_AFTER_CONNECT);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20006', verdict: null, probeErrorCode: null, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
    });

    it('never_offers_for_account_dns_reachability_or_cancellation', 0, (): void => {
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20014', verdict: null, probeErrorCode: null, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20009', verdict: null, probeErrorCode: null, downgradeUsed: true }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20005', verdict: null, probeErrorCode: null, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000B', verdict: null, probeErrorCode: null, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      // TCP refused / unreachable / network changed, seen by the check.
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20006', verdict: 0, probeErrorCode: -12, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20008', verdict: 0, probeErrorCode: -39, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      // 0x2000C can be an NLA account failure: with the check completing TLS normally, or not run, no offer.
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000C', verdict: 0, probeErrorCode: 0, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      expect(rdpAutoFeedbackCategory({ failureCode: '0x2000C', verdict: null, probeErrorCode: null, downgradeUsed: true }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
      // Passing network trouble: the check reached the host and TLS was fine.
      expect(rdpAutoFeedbackCategory({ failureCode: '0x20006', verdict: 0, probeErrorCode: 0, downgradeUsed: false }))
        .assertEqual(RDP_AUTO_FEEDBACK_NONE);
    });

    it('offers_once_a_day_per_host_and_kind_and_only_when_switched_on', 0, (): void => {
      const now: number = 1800000000000;
      expect(rdpAutoFeedbackShouldOffer(RDP_AUTO_FEEDBACK_TLS_HANDSHAKE, true, 0, now)).assertTrue();
      expect(rdpAutoFeedbackShouldOffer(RDP_AUTO_FEEDBACK_TLS_HANDSHAKE, false, 0, now)).assertFalse();
      expect(rdpAutoFeedbackShouldOffer(RDP_AUTO_FEEDBACK_NONE, true, 0, now)).assertFalse();
      expect(rdpAutoFeedbackShouldOffer(RDP_AUTO_FEEDBACK_TLS_HANDSHAKE, true, now - 1000, now)).assertFalse();
      expect(rdpAutoFeedbackShouldOffer(RDP_AUTO_FEEDBACK_TLS_HANDSHAKE, true,
        now - RDP_AUTO_FEEDBACK_INTERVAL_MS, now)).assertTrue();
      // A clock set back does not silence the offer for good.
      expect(rdpAutoFeedbackShouldOffer(RDP_AUTO_FEEDBACK_TLS_HANDSHAKE, true, now + 5000, now)).assertTrue();
    });

    it('the_mail_body_carries_no_address_or_account', 0, (): void => {
      const body: string = rdpAutoFeedbackMailBody('1.2.2', '1.2.2+abc', RDP_AUTO_FEEDBACK_LEGACY_TLS, '0x20008');
      expect(body.indexOf('1.2.2+abc') >= 0).assertTrue();
      expect(body.indexOf('服务器只接受旧版 TLS') >= 0).assertTrue();
      expect(body.indexOf('0x20008') >= 0).assertTrue();
      expect(body.indexOf('@') < 0).assertTrue();
    });
  });
}
