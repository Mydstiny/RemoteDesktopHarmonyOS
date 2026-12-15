import { rdpAuthIdentityDiagnosticCode, rdpCertificateRejectHint, rdpCertificateRejectMask, rdpConnectionRequestAuthFlags, rdpFailureClassification, RDP_FAILURE_CANCELLED, RDP_FAILURE_CERTIFICATE, RDP_FAILURE_CONNECTION_LOST, RDP_FAILURE_SESSION_CONFLICT, rdpLicensingEvidence, withoutRdpSecurityLayerEvidence } from '../main/ets/services/RdpDiagnosticEvents';
import { describe, it, expect } from '@ohos/hypium';
import {
  containsRdpServerErrorInfo,
  normalizeRdpErrorCode,
  RDP_CONNECT_FAILURE_UNCLASSIFIED,
  RDP_SESSION_END_UNCLASSIFIED,
  rdpNoFrameWatchdogError,
  rdpSessionErrorFromNativeMessage,
  rdpSessionErrorSheetPrefersLandscapeCenter,
  RdpSessionErrorSource,
  RDP_TRANSPORT_LOST_CODE,
  RDP_SESSION_CLOSED_CODE,
  shouldCleanupRdpSessionBeforeErrorDismiss,
  shouldShowRdpSessionErrorAfterControlPanelDismiss,
  rdpErrorSuggestsTlsWithoutNla,
  rdpErrorMayNeedStandardSecurity,
  rdpErrorIsGraphicsFailure
} from '../main/ets/services/RdpSessionErrorPolicy';

export default function rdpSessionErrorPolicyTest() {
  describe('RdpSessionErrorPolicy', (): void => {
    it('server_errorinfo_0x11_should_match_microsoft_graphics_driver_dialog', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: ERRINFO_CLOSE_STACK_ON_DRIVER_FAILURE [E-RDP-ERRINFO-0x00000011] The display driver in the remote session was unable to complete all the tasks required for startup.',
        '0x10'
      );
      expect(model.title).assertEqual('你的会话已断开');
      expect(model.message).assertEqual('远程会话中的图形显示组件启动失败。');
      expect(model.code).assertEqual('0x11');
      expect(model.source).assertEqual(RdpSessionErrorSource.SERVER_ERROR_INFO);
    });

    it('a_transport_loss_without_errorinfo_says_the_connection_ended', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP connection to the server was lost [E-RDP-TRANSPORT-LOST]', '0x10',
        RdpSessionErrorSource.TRANSPORT_FAILURE);
      expect(model.code).assertEqual(RDP_TRANSPORT_LOST_CODE);
      expect(model.title).assertEqual('与远端的连接已断开');
      expect(model.source).assertEqual(RdpSessionErrorSource.TRANSPORT_FAILURE);
    });

    it('a_clean_close_the_page_did_not_ask_for_says_the_session_ended', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP session ended [E-RDP-SESSION-CLOSED]', '0x10', RdpSessionErrorSource.TRANSPORT_FAILURE);
      expect(model.code).assertEqual(RDP_SESSION_CLOSED_CODE);
      expect(model.title).assertEqual('远程会话已结束');
    });

    it('server_errorinfo_0x0f_gets_the_graphics_startup_message', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: X [E-RDP-ERRINFO-0x0000000F] The server reported a graphics start-up failure.',
        '0x10'
      );
      expect(model.code).assertEqual('0x0F');
      expect(model.message).assertEqual('远程会话中的图形显示组件启动失败。');
      expect(model.suggestCompatGraphics === true).assertTrue();
    });
    it('server_errorinfo_0x10_should_identify_a_real_remote_dwm_crash', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: ERRINFO_SERVER_DWM_CRASH [E-RDP-ERRINFO-0x00000010] The DWM process running in the remote session terminated unexpectedly.',
        RDP_SESSION_END_UNCLASSIFIED,
        RdpSessionErrorSource.TRANSPORT_FAILURE
      );
      expect(model.title).assertEqual('你的会话已断开');
      expect(model.message).assertEqual('远端 Windows 会话中的桌面窗口管理器（DWM）意外终止。');
      expect(model.code).assertEqual('0x10');
      expect(model.source).assertEqual(RdpSessionErrorSource.SERVER_ERROR_INFO);
    });

    it('server_errorinfo_0x112f_should_not_be_collapsed_to_0x11', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: ERRINFO_GRAPHICS_SUBSYSTEM_FAILED [E-RDP-ERRINFO-0x0000112F] The server-side graphics subsystem is in an error state and unable to continue graphics encoding.',
        '0x10'
      );
      expect(model.title).assertEqual('你的会话已断开');
      expect(model.message).assertEqual('远程会话图形子系统出现错误，无法继续图形编码。');
      expect(model.code).assertEqual('0x112F');
      expect(model.source).assertEqual(RdpSessionErrorSource.SERVER_ERROR_INFO);
    });

    it('server_errorinfo_0x01_is_rpc_disconnect_not_graphics_failure', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: ERRINFO_RPC_INITIATED_DISCONNECT [E-RDP-ERRINFO-0x00000001] The server initiated a remote disconnect.',
        '0x10'
      );
      expect(model.title).assertEqual('服务器请求断开会话');
      expect(model.message).assertEqual('服务器请求结束当前会话；这不是画面故障。');
      expect(model.code).assertEqual('0x01');
      expect(model.source).assertEqual(RdpSessionErrorSource.SERVER_ERROR_INFO);
    });

    it('local_no_frame_watchdog_should_be_recoverable_and_not_a_disconnect', 0, (): void => {
      const model = rdpNoFrameWatchdogError();
      expect(model.title).assertEqual('画面正在恢复');
      expect(model.message).assertEqual('连接仍保持，本机显示画面暂时受阻，系统正在重试。');
      expect(model.code).assertEqual('RDP-LOCAL-RENDER-STALL');
      expect(model.source).assertEqual(RdpSessionErrorSource.LOCAL_RENDER_WATCHDOG);
    });

    it('connect_failure_without_server_errorinfo_should_not_claim_graphics_driver_failure', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP 连接失败或被服务器拒绝：TCP connection failed [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(model.title).assertEqual('你的会话已断开');
      expect(model.message).assertEqual('远程会话连接失败；没有收到服务器返回的错误信息。');
      expect(model.code).assertEqual(RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(model.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
    });

    it('freerdp_nla_policy_failures_should_explain_the_server_requirement', 0, (): void => {
      const hybrid = rdpSessionErrorFromNativeMessage(
        'RDP 连接失败或被服务器拒绝: FreeRDP 连接错误: ERRCONNECT_HYBRID_REQUIRED_BY_SERVER ' +
          '[E-CONN-0x0002001E] [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(hybrid.title).assertEqual('这台电脑要求网络级身份验证');
      expect(hybrid.code).assertEqual('0x2001E');
      expect(hybrid.suggestTlsWithoutNla === true).assertFalse();
      const ntlm = rdpSessionErrorFromNativeMessage(
        'RDP 连接失败或被服务器拒绝: FreeRDP 连接错误: ERRCONNECT_NTLM_BLOCKED ' +
          '[E-CONN-0x0002001F] [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(ntlm.title).assertEqual('这台电脑拒绝了 NTLM 登录');
      expect(ntlm.code).assertEqual('0x2001F');
      expect(ntlm.suggestTlsWithoutNla === true).assertTrue();
    });

    it('freerdp_logon_failure_should_show_auth_guidance_without_assuming_wrong_password', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP 连接失败或被服务器拒绝: FreeRDP 连接错误: ERRCONNECT_LOGON_FAILURE ' +
          '[E-CONN-0x00020014] Logon failed. [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(model.title).assertEqual('RDP 账户认证失败');
      expect(model.message).assertEqual(
        '请核对 Windows 账户、用户名/域格式、密码和远程登录权限。RDP 不支持使用 Windows Hello PIN 码登录；若使用 Microsoft 账户，请填写完整邮箱及账户密码，并在目标 Windows 关闭「仅允许此设备上的 Microsoft 账户使用 Windows Hello 登录」后，先用微软账号密码在目标电脑本地登录一次以缓存密码凭据。若使用 AD UPN（user@domain），检查全局「账号格式」；若当前选择 MicrosoftAccount 域模式，邮箱会按该域发送。域策略禁用 NTLM 时，当前 NLA 认证也可能不兼容。此代码也可能来自本地 CredSSP/SSPI 凭据失败，不能单独证明密码错误。'
      );
      expect(model.code).assertEqual('0x20014');
      expect(model.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
    });

    it('post_connect_transport_failure_should_never_invent_server_errorinfo_0x10', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'RDP transport ended after network change [E-RDP-STATE-4]',
        RDP_SESSION_END_UNCLASSIFIED,
        RdpSessionErrorSource.TRANSPORT_FAILURE
      );
      expect(model.message).assertEqual('RDP 连接在本机或网络侧异常结束；没有收到服务器返回的错误信息。');
      expect(model.code).assertEqual(RDP_SESSION_END_UNCLASSIFIED);
      expect(model.source).assertEqual(RdpSessionErrorSource.TRANSPORT_FAILURE);
    });

    it('preserves_native_symbolic_code_without_reading_unrelated_hex_flags', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'certificate callback flags=0x00000010 rejected [E-RDP-TARGET-CERT] [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(model.code).assertEqual('E-RDP-TARGET-CERT');
      expect(model.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
    });

    it('carries_the_certificate_reject_mask_into_the_failure_code_and_hides_it_from_the_user', 0, (): void => {
      const message = 'RDP target certificate was not trusted or changed [E-RDP-TARGET-CERT] [RDP-CRT mask=0x76] [E-RDP-STATE-4]';
      expect(rdpCertificateRejectMask(message)).assertEqual(0x76);
      expect(rdpCertificateRejectMask('[E-RDP-TARGET-CERT]')).assertEqual(0);
      const classified: number[] = rdpFailureClassification(message);
      expect(classified[0]).assertEqual(RDP_FAILURE_CERTIFICATE);
      expect(classified[1]).assertEqual(0x76);
      expect(withoutRdpSecurityLayerEvidence(message).indexOf('RDP-CRT')).assertEqual(-1);
    });

    it('reports_internal_session_conflicts_and_lost_connections_by_marker', 0, (): void => {
      expect(rdpFailureClassification('登记失败，已拒绝启动后台接续 [E-SESSION-REGISTRY]')[0])
        .assertEqual(RDP_FAILURE_SESSION_CONFLICT);
      expect(rdpFailureClassification('连接凭据已过期 [E-RDP-ATTEMPT-STALE]')[0])
        .assertEqual(RDP_FAILURE_SESSION_CONFLICT);
      expect(rdpFailureClassification('连接凭据作用域已变化 [E-RDP-SCOPE-STALE]')[0])
        .assertEqual(RDP_FAILURE_SESSION_CONFLICT);
      expect(rdpFailureClassification('RDP connection to the server was lost [E-RDP-TRANSPORT-LOST]')[0])
        .assertEqual(RDP_FAILURE_CONNECTION_LOST);
      // A cancelled UDP recovery stays a cancel, not a conflict.
      expect(rdpFailureClassification('自动恢复已取消 [E-RDP-UDP-RETRY-STALE]')[0])
        .assertEqual(RDP_FAILURE_CANCELLED);
    });

    it('explains_a_certificate_reject_from_its_mask', 0, (): void => {
      const skipped: string = rdpCertificateRejectHint('x [E-RDP-TARGET-CERT] [RDP-CRT mask=0x56]');
      expect(skipped.indexOf('主机名')).assertLarger(-1);
      expect(skipped.indexOf('自签')).assertLarger(-1);
      expect(skipped.indexOf('跳过了连接前预检')).assertLarger(-1);
      const pinned: string = rdpCertificateRejectHint('x [E-RDP-TARGET-CERT] [RDP-CRT mask=0x21]');
      expect(pinned.indexOf('已保存的信任')).assertLarger(-1);
      expect(pinned.indexOf('跳过了连接前预检')).assertEqual(-1);
      expect(rdpCertificateRejectHint('x [E-RDP-TARGET-CERT]')).assertEqual('');
    });

    it('requires_the_complete_native_server_errorinfo_envelope', 0, (): void => {
      const missingBrackets = rdpSessionErrorFromNativeMessage(
        'foo E-RDP-ERRINFO-0x00000010', RDP_CONNECT_FAILURE_UNCLASSIFIED);
      const separatedHex = rdpSessionErrorFromNativeMessage(
        '[E-RDP-ERRINFO-flags=0x00000010]', RDP_CONNECT_FAILURE_UNCLASSIFIED);
      const trailingJunk = rdpSessionErrorFromNativeMessage(
        '[E-RDP-ERRINFO-0x00000010-junk]', RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(missingBrackets.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
      expect(separatedHex.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
      expect(trailingJunk.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
      expect(missingBrackets.code).assertEqual(RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(separatedHex.code).assertEqual(RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(trailingJunk.code).assertEqual(RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(containsRdpServerErrorInfo('[E-RDP-ERRINFO-0x00000010]')).assertTrue();
      expect(containsRdpServerErrorInfo('E-RDP-ERRINFO-0x00000010')).assertFalse();
    });

    it('preserves_freerdp_connection_error_code_without_claiming_server_errorinfo', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        'FreeRDP 连接错误: ERRCONNECT_CONNECT_FAILED [E-CONN-0x00020006]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(model.code).assertEqual('0x20006');
      expect(model.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
    });

    it('restricted_admin_secret_required_should_keep_a_specific_user_action', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        '此设备未保存该 Restricted Admin 主机的 NTLM Hash，请重新输入 [E-RDP-AUTH-SECRET-REQUIRED]',
        '0x10'
      );
      expect(model.code).assertEqual('E-RDP-AUTH-SECRET-REQUIRED');
      expect(model.message).assertEqual('本机没有保存该主机的 NTLM Hash，请在主机编辑中重新输入。');
      expect(model.source).assertEqual(RdpSessionErrorSource.CONNECT_FAILURE);
    });

    it('restricted_admin_identity_mismatch_should_not_be_collapsed_to_generic_failure', 0, (): void => {
      const model = rdpSessionErrorFromNativeMessage(
        '主机地址或用户名已改变，请重新输入 NTLM Hash [E-RDP-AUTH-IDENTITY-MISMATCH]',
        '0x10'
      );
      expect(model.code).assertEqual('E-RDP-AUTH-IDENTITY-MISMATCH');
      expect(model.message).assertEqual('主机地址、用户名或登录身份模式已改变，请重新输入该主机的 NTLM Hash。');
    });

    it('normalize_should_shorten_8_digit_server_codes_for_dialog', 0, (): void => {
      expect(normalizeRdpErrorCode('0x00000011', '0x10')).assertEqual('0x11');
      expect(normalizeRdpErrorCode('0x0000112F', '0x10')).assertEqual('0x112F');
      expect(normalizeRdpErrorCode('', '0x10')).assertEqual('0x10');
      expect(normalizeRdpErrorCode('', RDP_CONNECT_FAILURE_UNCLASSIFIED))
        .assertEqual(RDP_CONNECT_FAILURE_UNCLASSIFIED);
    });

    it('error_sheet_should_wait_for_user_disconnect_before_cleanup', 0, (): void => {
      expect(shouldCleanupRdpSessionBeforeErrorDismiss()).assertFalse();
    });

    it('error_sheet_should_defer_until_control_panel_dismisses_when_panel_visible', 0, (): void => {
      expect(shouldShowRdpSessionErrorAfterControlPanelDismiss(true)).assertTrue();
      expect(shouldShowRdpSessionErrorAfterControlPanelDismiss(false)).assertFalse();
    });

    it('rdp_error_sheet_should_prefer_landscape_center_layout', 0, (): void => {
      expect(rdpSessionErrorSheetPrefersLandscapeCenter(true)).assertTrue();
      expect(rdpSessionErrorSheetPrefersLandscapeCenter(false)).assertFalse();
    });

    it('offers_tls_sign_in_only_after_an_nla_failure', 0, (): void => {
      expect(rdpErrorSuggestsTlsWithoutNla('0x20009')).assertTrue();
      expect(rdpErrorSuggestsTlsWithoutNla('0x20014')).assertTrue();
      expect(rdpErrorSuggestsTlsWithoutNla('0x2000C')).assertTrue();
      expect(rdpErrorSuggestsTlsWithoutNla('0x2000c')).assertTrue();
      expect(rdpErrorSuggestsTlsWithoutNla('0x2001F')).assertTrue();
      // The server demands NLA, or the account lacks the right: TLS without NLA cannot help.
      expect(rdpErrorSuggestsTlsWithoutNla('0x2001E')).assertFalse();
      expect(rdpErrorSuggestsTlsWithoutNla('0x20016')).assertFalse();
      expect(rdpErrorSuggestsTlsWithoutNla('0x20008')).assertFalse();
      expect(rdpErrorSuggestsTlsWithoutNla('0x10')).assertFalse();
    });

    it('checks_for_the_old_security_layer_only_after_a_negotiation_or_transport_failure', 0, (): void => {
      expect(rdpErrorMayNeedStandardSecurity('0x2000C')).assertTrue();
      expect(rdpErrorMayNeedStandardSecurity('0x2000d')).assertTrue();
      expect(rdpErrorMayNeedStandardSecurity('0x20006')).assertTrue();
      expect(rdpErrorMayNeedStandardSecurity('0x20008')).assertTrue();
      // Authentication failures prove TLS/NLA was negotiated.
      expect(rdpErrorMayNeedStandardSecurity('0x20009')).assertFalse();
      expect(rdpErrorMayNeedStandardSecurity('0x20014')).assertFalse();
      const nego = rdpSessionErrorFromNativeMessage(
        'FreeRDP 连接错误: ERRCONNECT_SECURITY_NEGO_CONNECT_FAILED [E-CONN-0x0002000C]' +
          ' [RDP-SEC proto=0x0 allowed=0 layer=0 level=0 method=0x0]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(nego.code).assertEqual('0x2000C');
      expect(nego.checkStandardSecurity === true).assertTrue();
      const logon = rdpSessionErrorFromNativeMessage(
        'FreeRDP 连接错误: ERRCONNECT_LOGON_FAILURE [E-CONN-0x00020014]', RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(logon.checkStandardSecurity === true).assertFalse();
      const inSession = rdpSessionErrorFromNativeMessage(
        'FreeRDP 连接错误: ERRCONNECT_CONNECT_TRANSPORT_FAILED [E-CONN-0x0002000D]',
        RDP_SESSION_END_UNCLASSIFIED, RdpSessionErrorSource.TRANSPORT_FAILURE);
      expect(inSession.checkStandardSecurity === true).assertFalse();
    });

    it('reads_the_licensing_evidence_and_hides_it_from_the_user', 0, (): void => {
      const message: string = 'FreeRDP 连接错误: ERRCONNECT_CONNECT_TRANSPORT_FAILED [E-CONN-0x0002000D]' +
        ' [RDP-SEC proto=0x0 allowed=1 layer=1 level=1 method=0x1] [RDP-LIC anomaly=8 type=0]';
      const evidence: number[] | null = rdpLicensingEvidence(message);
      expect(evidence !== null && evidence[0] === 8 && evidence[1] === 0).assertTrue();
      const skipped: number[] | null = rdpLicensingEvidence('x [RDP-LIC anomaly=5 type=7]');
      expect(skipped !== null && skipped[0] === 5 && skipped[1] === 7).assertTrue();
      expect(rdpLicensingEvidence('FreeRDP 连接错误 [E-CONN-0x0002000D]') === null).assertTrue();
      expect(withoutRdpSecurityLayerEvidence(message)).assertEqual(
        'FreeRDP 连接错误: ERRCONNECT_CONNECT_TRANSPORT_FAILED [E-CONN-0x0002000D]');
    });

    it('suggests_the_compatible_graphics_mode_only_for_graphics_failures', 0, (): void => {
      const graphics = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: [E-RDP-ERRINFO-0x0000112D] graphics mode unsupported', '0x10');
      expect(graphics.suggestCompatGraphics === true).assertTrue();
      const driver = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: [E-RDP-ERRINFO-0x00000011] display driver', '0x10');
      expect(driver.suggestCompatGraphics === true).assertTrue();
      const client = rdpSessionErrorFromNativeMessage(
        'RDP graphics pipeline init failed [E-RDP-GFX-INIT]', RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(client.suggestCompatGraphics === true).assertTrue();
      const logon = rdpSessionErrorFromNativeMessage('failed [E-CONN-0x00020014]', RDP_CONNECT_FAILURE_UNCLASSIFIED);
      expect(logon.suggestCompatGraphics === true).assertFalse();
      const disconnect = rdpSessionErrorFromNativeMessage(
        'RDP server ErrorInfo: [E-RDP-ERRINFO-0x00000001] RPC initiated disconnect', '0x10');
      expect(disconnect.suggestCompatGraphics === true).assertFalse();
      expect(rdpNoFrameWatchdogError().suggestCompatGraphics === true).assertFalse();
    });

    it('classifies_graphics_failure_codes_from_a_closed_list', 0, (): void => {
      expect(rdpErrorIsGraphicsFailure('0x112D')).assertTrue();
      expect(rdpErrorIsGraphicsFailure('0x112e')).assertTrue();
      expect(rdpErrorIsGraphicsFailure('0x112F')).assertTrue();
      expect(rdpErrorIsGraphicsFailure('0x0F')).assertTrue();
      expect(rdpErrorIsGraphicsFailure('0x10')).assertTrue();
      expect(rdpErrorIsGraphicsFailure('E-RDP-GFX-CONFLICT')).assertTrue();
      expect(rdpErrorIsGraphicsFailure('0x01')).assertFalse();
      expect(rdpErrorIsGraphicsFailure('0x20014')).assertFalse();
      expect(rdpErrorIsGraphicsFailure('E-RDP-RESIZE-FAILED')).assertFalse();
      expect(rdpErrorIsGraphicsFailure('')).assertFalse();
    });

    it('explains_target_and_gateway_certificate_rejections_with_trust_action', 0, (): void => {
      const targetCert = rdpSessionErrorFromNativeMessage(
        'RDP target certificate was not trusted or changed [E-RDP-TARGET-CERT] [RDP-CRT mask=0x56] [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED,
        RdpSessionErrorSource.CONNECT_FAILURE,
        '主机名与证书不匹配，且跳过了连接前预检。'
      );
      expect(targetCert.code).assertEqual('E-RDP-TARGET-CERT');
      expect(targetCert.title).assertEqual('未信任此远程电脑的证书');
      expect(targetCert.suggestCertificateTrust === true).assertTrue();
      expect(targetCert.message.indexOf('未收到服务器 ErrorInfo')).assertEqual(-1);
      expect(targetCert.message.indexOf('跳过了连接前预检')).assertLarger(-1);

      const expiredCert = rdpSessionErrorFromNativeMessage(
        'RDP target certificate is expired or not yet valid [E-RDP-TARGET-CERT] [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(expiredCert.title).assertEqual('远程电脑证书已过期');
      expect(expiredCert.suggestCertificateTrust === true).assertTrue();

      const gatewayCert = rdpSessionErrorFromNativeMessage(
        'RDP Gateway certificate was not trusted or changed [E-RDP-GATEWAY-CERT] [E-RDP-STATE-4]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(gatewayCert.code).assertEqual('E-RDP-GATEWAY-CERT');
      expect(gatewayCert.title).assertEqual('未信任远程桌面网关证书');
      expect(gatewayCert.suggestCertificateTrust === true).assertTrue();
    });

    it('explains_dns_name_resolution_failures_0x20005_and_0x20004', 0, (): void => {
      const dnsNotFound = rdpSessionErrorFromNativeMessage(
        'RDP 连接失败或被服务器拒绝: FreeRDP 连接错误: ERRCONNECT_DNS_NAME_NOT_FOUND [E-CONN-0x00020005]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(dnsNotFound.code).assertEqual('0x20005');
      expect(dnsNotFound.title).assertEqual('无法解析远程电脑域名');
      expect(dnsNotFound.suggestRetry === true).assertTrue();
      expect(dnsNotFound.message.indexOf('没有收到服务器 ErrorInfo')).assertEqual(-1);

      const dnsError = rdpSessionErrorFromNativeMessage(
        'FreeRDP 连接错误: ERRCONNECT_DNS_ERROR [E-CONN-0x00020004]',
        RDP_CONNECT_FAILURE_UNCLASSIFIED
      );
      expect(dnsError.code).assertEqual('0x20004');
      expect(dnsError.title).assertEqual('无法解析远程电脑域名');
      expect(dnsError.suggestRetry === true).assertTrue();
    });

    it('encodes_rdp_auth_identity_mode_and_request_flags_without_pii', 0, (): void => {
      expect(rdpAuthIdentityDiagnosticCode(undefined)).assertEqual(0);
      expect(rdpAuthIdentityDiagnosticCode(-1)).assertEqual(0);
      expect(rdpAuthIdentityDiagnosticCode(0)).assertEqual(1);
      expect(rdpAuthIdentityDiagnosticCode(1)).assertEqual(2);
      expect(rdpAuthIdentityDiagnosticCode(2)).assertEqual(3);
      expect(rdpAuthIdentityDiagnosticCode(3)).assertEqual(4);
      expect(rdpAuthIdentityDiagnosticCode(4)).assertEqual(5);
      expect(rdpAuthIdentityDiagnosticCode(5)).assertEqual(0);
      expect(rdpConnectionRequestAuthFlags('password', false, false, false)).assertEqual(1);
      expect(rdpConnectionRequestAuthFlags('blank_password', false, false, false)).assertEqual(2);
      expect(rdpConnectionRequestAuthFlags('restricted_admin', false, false, false)).assertEqual(4);
      expect(rdpConnectionRequestAuthFlags('password', true, true, true)).assertEqual(57);
    });
  });
}
