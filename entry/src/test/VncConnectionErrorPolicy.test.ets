import { describe, it, expect } from '@ohos/hypium';
import { diagnoseVncConnectionError, vncPhaseTimeoutCode } from '../main/ets/services/VncConnectionErrorPolicy';
import {
  VNC_FAILURE_AUTH_UNSUPPORTED,
  VNC_FAILURE_CERTIFICATE,
  VNC_FAILURE_MAC_ACCOUNT,
  VNC_FAILURE_PASSWORD,
  VNC_FAILURE_TIMEOUT,
  VNC_PHASE_SECURITY_TYPES,
  VNC_PHASE_SERVER_INIT,
  VNC_PHASE_TLS,
  VNC_PHASE_UNKNOWN,
  vncFailureCategory,
  vncFailurePhase
} from '../main/ets/services/VncDiagnosticEvents';
import { VncHostValues, validateVncHost, vncUtf8ByteLength } from '../main/ets/services/VncModelPolicy';

function thrownMessage(nativeMessage: string): string {
  const diagnosis = diagnoseVncConnectionError(nativeMessage);
  return diagnosis.title + '：' + diagnosis.detail + ' [' + diagnosis.code + ']';
}

function macHost(username: string): VncHostValues {
  return {
    label: 'Mac', host: '192.168.1.20', port: 5900, username: username, gatewayId: '',
    transport: 'direct_tcp', repeaterMode: 'mode12', rememberPassword: true, viewOnly: false,
    displayOverrideEnabled: false, scalingMode: 'fit', clipboardEnabled: false,
    securityPolicy: 'trusted_network', tls: false, locked: false, lockType: 0
  };
}

export default function vncConnectionErrorPolicyTest(): void {
  describe('VncConnectionErrorPolicy', (): void => {
    it('diagnoses_mac_plain_vnc_password_rejection', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError('VNC security authentication failed');
      expect(diagnosis.code).assertEqual('E-VNC-AUTH-PASSWORD');
      expect(diagnosis.detail.indexOf('VNC viewers may control screen with password') >= 0).assertTrue();
      expect(diagnosis.detail.indexOf('VNC 查看者可使用密码控制屏幕') >= 0).assertTrue();
    });

    it('diagnoses_native_password_failure_with_type_2', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError(
        'VNC RFB 握手失败: VNC security authentication failed [E-VNC-AUTH-FAILED type=2]');
      expect(diagnosis.code).assertEqual('E-VNC-AUTH-PASSWORD');
    });

    it('diagnoses_mac_account_failure', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError(
        'VNC RFB 握手失败: VNC security authentication failed [E-VNC-AUTH-FAILED type=30] reason=Authentication failed');
      expect(diagnosis.code).assertEqual('E-VNC-AUTH-PASSWORD-ARD');
      expect(diagnosis.detail.indexOf('Mac 用户名') >= 0).assertTrue();
    });

    it('diagnoses_unsupported_auth_with_mac_guidance', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError(
        'VNC RFB 握手失败: E-VNC-AUTH-UNSUPPORTED types=30,33,36 ard_username_missing=1: VNC server offered no supported security type');
      expect(diagnosis.code).assertEqual('E-VNC-AUTH-UNSUPPORTED');
      expect(diagnosis.detail.indexOf('屏幕共享') >= 0).assertTrue();
      expect(diagnosis.detail.indexOf('VNC 查看者可使用密码控制屏幕') >= 0).assertTrue();
      expect(diagnosis.detail.indexOf('Mac 用户名') >= 0).assertTrue();
    });

    it('diagnoses_server_init_timeout_as_mac_confirmation', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError(
        'VNC RFB 握手失败: E-VNC-PHASE-SERVER_INIT-TIMEOUT socket operation timed out');
      expect(diagnosis.code).assertEqual('E-VNC-PHASE-SERVER_INIT-TIMEOUT');
      expect(diagnosis.detail.indexOf('请在 Mac 上确认共享请求或先登录 Mac 桌面') >= 0).assertTrue();
    });

    it('diagnoses_tls_required_with_trusted_network_hint', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError('VNC 安全策略要求 TLS [E-VNC-TLS-REQUIRED]');
      expect(diagnosis.code).assertEqual('E-VNC-TLS-REQUIRED');
      expect(diagnosis.detail.indexOf('可信网络') >= 0).assertTrue();
    });

    it('diagnoses_secure_only_server_without_encryption', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError(
        'E-VNC-ENCRYPTION-REQUIRED types=2,1: the security policy needs TLS or RSA-AES');
      expect(diagnosis.code).assertEqual('E-VNC-ENCRYPTION-REQUIRED');
      expect(diagnosis.detail.indexOf('仅加密') >= 0).assertTrue();
      expect(diagnosis.detail.indexOf('密码没有发送') >= 0).assertTrue();
      const ra2neOnly = diagnoseVncConnectionError('E-VNC-ENCRYPTION-REQUIRED types=6,130 ra2ne_only=1: x');
      expect(ra2neOnly.code).assertEqual('E-VNC-ENCRYPTION-REQUIRED');
      expect(ra2neOnly.title).assertEqual('服务器的 RSA-AES 不加密画面');
      expect(vncFailureCategory('E-VNC-ENCRYPTION-REQUIRED types=2,1')).assertEqual(VNC_FAILURE_AUTH_UNSUPPORTED);
      expect(vncFailurePhase('E-VNC-ENCRYPTION-REQUIRED types=2,1')).assertEqual(VNC_PHASE_SECURITY_TYPES);
      expect(vncFailureCategory('E-VNC-RA2-DOWNGRADE types=2')).assertEqual(VNC_FAILURE_CERTIFICATE);
    });

    it('extracts_only_well_formed_phase_codes', 0, (): void => {
      expect(vncPhaseTimeoutCode('x E-VNC-PHASE-BANNER-TIMEOUT y')).assertEqual('E-VNC-PHASE-BANNER-TIMEOUT');
      expect(vncPhaseTimeoutCode('E-VNC-PHASE-bad name-TIMEOUT')).assertEqual('');
      expect(vncPhaseTimeoutCode('E-VNC-PHASE-')).assertEqual('');
    });

    it('diagnoses_tls_plain_rfb_mismatch', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError('error:0A00010B:SSL routines::wrong version number');
      expect(diagnosis.code).assertEqual('E-VNC-TLS-VERSION');
    });

    it('classifies_bare_timeout_without_cross_protocol_mapping', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError('socket operation timed out');
      expect(diagnosis.code).assertEqual('E-VNC-TIMEOUT');
      expect(diagnosis.detail).assertEqual('socket operation timed out');
    });

    it('keeps_unknown_native_detail', 0, (): void => {
      const diagnosis = diagnoseVncConnectionError('unsupported VNC server message type');
      expect(diagnosis.code).assertEqual('E-VNC-CONNECTION');
      expect(diagnosis.detail).assertEqual('unsupported VNC server message type');
    });
  });

  describe('VncDiagnosticEvents', (): void => {
    it('classifies_socket_timeout_as_timeout', 0, (): void => {
      expect(vncFailureCategory('socket operation timed out')).assertEqual(VNC_FAILURE_TIMEOUT);
    });

    it('classifies_tls_handshake_timeout_before_certificate', 0, (): void => {
      expect(vncFailureCategory('VNC transport 连接失败: E-VNC-CERT-TLS-TIMEOUT')).assertEqual(VNC_FAILURE_TIMEOUT);
      expect(vncFailureCategory('E-VNC-CERT-TLS-HANDSHAKE')).assertEqual(VNC_FAILURE_CERTIFICATE);
      expect(vncFailurePhase('E-VNC-CERT-TLS-TIMEOUT')).assertEqual(VNC_PHASE_TLS);
    });

    it('carries_phase_and_auth_categories_from_thrown_messages', 0, (): void => {
      const serverInit: string = thrownMessage('E-VNC-PHASE-SERVER_INIT-TIMEOUT socket operation timed out');
      expect(vncFailureCategory(serverInit)).assertEqual(VNC_FAILURE_TIMEOUT);
      expect(vncFailurePhase(serverInit)).assertEqual(VNC_PHASE_SERVER_INIT);
      const unsupported: string = thrownMessage('E-VNC-AUTH-UNSUPPORTED types=30');
      expect(vncFailureCategory(unsupported)).assertEqual(VNC_FAILURE_AUTH_UNSUPPORTED);
      expect(vncFailurePhase(unsupported)).assertEqual(VNC_PHASE_SECURITY_TYPES);
      const ard: string = thrownMessage('VNC security authentication failed [E-VNC-AUTH-FAILED type=30]');
      expect(vncFailureCategory(ard)).assertEqual(VNC_FAILURE_MAC_ACCOUNT);
      const password: string = thrownMessage('VNC security authentication failed');
      expect(vncFailureCategory(password)).assertEqual(VNC_FAILURE_PASSWORD);
      expect(vncFailurePhase('plain message')).assertEqual(VNC_PHASE_UNKNOWN);
    });
  });

  describe('VncMacUsernamePolicy', (): void => {
    it('accepts_empty_and_63_byte_usernames', 0, (): void => {
      expect(validateVncHost(macHost('')).length).assertEqual(0);
      expect(validateVncHost(macHost('a'.repeat(63))).length).assertEqual(0);
    });

    it('rejects_usernames_over_63_utf8_bytes', 0, (): void => {
      expect(validateVncHost(macHost('a'.repeat(64))).length).assertEqual(1);
      expect(vncUtf8ByteLength('张三')).assertEqual(6);
      expect(vncUtf8ByteLength('😀')).assertEqual(4);
    });
  });
}
