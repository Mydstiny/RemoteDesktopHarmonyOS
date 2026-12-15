import { describe, it, expect } from '@ohos/hypium';
import {
  diagnoseVncRsaAesFailure,
  formatVncRsaAesFingerprint,
  normalizeVncRsaAesFingerprint,
  parseVncRsaAesTrustRequest,
  vncRsaAesTrustDialogMessage,
  vncRsaAesTrustDialogTitle
} from '../../../main/ets/services/vnc/VncRsaAesTrustPolicy';
import { diagnoseVncConnectionError } from '../../../main/ets/services/VncConnectionErrorPolicy';
import { vncRsaAesPinKey } from '../../../main/ets/services/vnc/VncRsaAesKeyPinStore';

const FP: string = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

export default function vncRsaAesTrustPolicyTest(): void {
  describe('VncRsaAesTrustPolicy', (): void => {
    it('fingerprint_normalizes_with_separators', 0, (): void => {
      expect(normalizeVncRsaAesFingerprint(FP.toUpperCase())).assertEqual(FP);
      expect(normalizeVncRsaAesFingerprint('01:23 45-67' + FP.substring(8))).assertEqual(FP);
      expect(normalizeVncRsaAesFingerprint(FP.substring(2))).assertEqual('');
      expect(normalizeVncRsaAesFingerprint('zz' + FP.substring(2))).assertEqual('');
      expect(formatVncRsaAesFingerprint(FP).split(' ').length).assertEqual(16);
      expect(formatVncRsaAesFingerprint(FP).substring(0, 4)).assertEqual('0123');
    });

    it('parses_trust_required_and_key_changed', 0, (): void => {
      const first = parseVncRsaAesTrustRequest('VNC RFB 握手失败: E-VNC-RA2-TRUST-REQUIRED;VNC_RA2_TRUST_REQUIRED:' +
        FP + ';VNC_RA2_KEY_BITS:2048');
      expect(first.kind).assertEqual('trust_required');
      expect(first.fingerprint).assertEqual(FP);
      expect(first.keyBits).assertEqual(2048);
      const changed = parseVncRsaAesTrustRequest('E-VNC-RA2-KEY-CHANGED;VNC_RA2_KEY_CHANGED:' + FP);
      expect(changed.kind).assertEqual('key_changed');
      expect(changed.keyBits).assertEqual(0);
      expect(vncRsaAesTrustDialogTitle(changed)).assertEqual('VNC 服务器公钥已变化');
      expect(vncRsaAesTrustDialogMessage(changed, '书房').indexOf('密码没有发送') >= 0).assertTrue();
      expect(parseVncRsaAesTrustRequest('E-VNC-RA2-TRUST-REQUIRED;VNC_RA2_TRUST_REQUIRED:abc').kind)
        .assertEqual('none');
      expect(parseVncRsaAesTrustRequest('E-VNC-CERT-TRUST-REQUIRED VNC_TRUST_REQUIRED:' + FP).kind)
        .assertEqual('none');
    });

    it('failure_copy_covers_realvnc_markers', 0, (): void => {
      const unsupported = diagnoseVncConnectionError('E-VNC-RA2-UNSUPPORTED types=13,133: RealVNC Server offered');
      expect(unsupported.code).assertEqual('E-VNC-RA2-UNSUPPORTED');
      expect(unsupported.detail.indexOf('Prefer off') >= 0).assertTrue();
      expect(diagnoseVncConnectionError('E-VNC-RA2-USERNAME-REQUIRED').code).assertEqual('E-VNC-RA2-USERNAME-REQUIRED');
      expect(diagnoseVncConnectionError('E-VNC-RA2-MAC record').code).assertEqual('E-VNC-RA2');
      expect(diagnoseVncConnectionError('E-VNC-RA2-DOWNGRADE types=2,1: pinned').code)
        .assertEqual('E-VNC-RA2-DOWNGRADE');
      expect(diagnoseVncRsaAesFailure('E-VNC-AUTH-FAILED type=2')).assertNull();
      expect(diagnoseVncConnectionError('VNC 安全策略要求 TLS [E-VNC-TLS-REQUIRED]').detail.indexOf('RealVNC') >= 0)
        .assertTrue();
    });

    it('pin_key_binds_account_host_and_endpoint', 0, (): void => {
      expect(vncRsaAesPinKey('u1', 'h1', 'AB')).assertEqual('pin:u1|h1|ab');
      expect(vncRsaAesPinKey('u1', 'h1', 'ab') === vncRsaAesPinKey('u1', 'h1', 'cd')).assertFalse();
    });
  });
}
