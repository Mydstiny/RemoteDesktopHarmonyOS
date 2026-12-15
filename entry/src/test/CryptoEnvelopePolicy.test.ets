import { describe, expect, it } from '@ohos/hypium';
import {
  classifyCryptoEnvelope,
  cryptoEnvelopeCanMigrateToV3,
  cryptoEnvelopeIsProtected
} from '../main/ets/services/CryptoEnvelopePolicy';

const HEADER: string = 'eyJhYWRWZXJzaW9uIjoxLCJjcnlwdG9WZXJzaW9uIjoxLCJmaWVsZE5hbWUiOiJmIiwia2V5VmVyc2lvbiI6MSwicmVjb3JkSWQiOiJyIiwicmVzZXRFcG9jaCI6MCwic2NoZW1hVmVyc2lvbiI6MSwic2NvcGUiOiJzIiwidGFibGUiOiJ0In0=';
const SEALED: string = 'AAAAAAAAAAAAAAAA:AAAAAAAAAAAAAAAAAAAAAA==';

export default function cryptoEnvelopePolicyTest(): void {
  describe('CryptoEnvelopePolicy', (): void => {
    it('recognizes_legacy_vnc_and_scoped_envelopes', 0, (): void => {
      expect(classifyCryptoEnvelope('1:AAAAAAAAAAAAAAAA:AAAAAAAAAAAAAAAAAAAAAA==')).assertEqual('legacy_v1');
      expect(classifyCryptoEnvelope('2:' + HEADER + ':' + SEALED)).assertEqual('vnc_v2');
      expect(classifyCryptoEnvelope('3:' + HEADER + ':' + SEALED)).assertEqual('scoped_v3');
    });

    it('never_treats_a_damaged_or_future_envelope_as_plaintext', 0, (): void => {
      expect(classifyCryptoEnvelope('1:AAAAAAAAAAAAAAAA:AAAA')).assertEqual('malformed_v1');
      expect(classifyCryptoEnvelope('3:' + HEADER + ':short:x')).assertEqual('malformed_v3');
      expect(classifyCryptoEnvelope('9:' + HEADER + ':x')).assertEqual('unknown_versioned');
      expect(cryptoEnvelopeIsProtected('9:' + HEADER + ':x')).assertTrue();
      expect(cryptoEnvelopeCanMigrateToV3('9:' + HEADER + ':x')).assertFalse();
    });

    it('treats_what_a_user_can_type_as_plaintext', 0, (): void => {
      const typed: string[] = [
        '12:30', '2024:home', '1:abc', '1:abc:def', '1:Password12345678',
        '3:a:b:c', '9:a:b:c', '00:11:22:33:44:55'
      ];
      for (let i = 0; i < typed.length; i++) {
        expect(classifyCryptoEnvelope(typed[i])).assertEqual('plaintext');
      }
    });

    it('keeps_ordinary_colon_text_as_plaintext', 0, (): void => {
      expect(classifyCryptoEnvelope('https://example.com')).assertEqual('plaintext');
      expect(classifyCryptoEnvelope('user:password')).assertEqual('plaintext');
      expect(cryptoEnvelopeIsProtected('user:password')).assertFalse();
      expect(cryptoEnvelopeCanMigrateToV3('user:password')).assertTrue();
    });
  });
}
