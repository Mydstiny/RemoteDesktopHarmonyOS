import { t } from './i18n/I18nService';
/**
 * Local-only VNC Gateway health stages.
 *
 * A TCP connect is deliberately not treated as a working Repeater path. The
 * state can only advance to protocol readiness when the native deep check has
 * observed the expected banner, pairing and RFB handoff.
 */
export type VncGatewayHealthStage =
  'UNTESTED' |
  'TCP_REACHABLE' |
  'TLS_CERT_CONFIRMATION_REQUIRED' |
  'TLS_PIN_MATCHED' |
  'REPEATER_BANNER_OK' |
  'TARGET_PAIRED' |
  'RFB_BANNER_READY' |
  'FAILED';

export type VncGatewayHealthCheck = 'tcp' | 'deep';

export interface VncGatewayTcpHealthInput {
  transport: string;
  enabled: boolean;
  repeaterMode: string;
  tcpReachable: boolean;
  errorCode: string;
}

export interface VncGatewayHealthInput {
  transport: string;
  enabled: boolean;
  repeaterMode: string;
  target: string;
  tcpReachable: boolean;
  tlsRequired: boolean;
  certificateConfirmed: boolean;
  pinMatched: boolean;
  repeaterBannerOk: boolean;
  targetPaired: boolean;
  rfbBannerReady: boolean;
  /** True only when the bounded native banner/pairing probe actually ran. */
  deepCheckAttempted: boolean;
  errorCode: string;
}

export interface VncGatewayHealthResult {
  stage: VncGatewayHealthStage;
  code: string;
  message: string;
  protocolReady: boolean;
}

function failed(code: string, message: string): VncGatewayHealthResult {
  return { stage: 'FAILED', code, message, protocolReady: false };
}

/**
 * The cheap port check is intentionally a separate contract. It never
 * produces a protocol-ready state and its success text remains explicit
 * about that limitation.
 */
export function classifyVncGatewayTcpHealth(input: VncGatewayTcpHealthInput): VncGatewayHealthResult {
  if (!input.enabled) {
    return failed('E-VNC-GATEWAY-DISABLED', t('vnc.vncgatewayhealthpolicy.72fa3d', undefined, '网关已停用'));
  }
  if (input.transport !== 'ultravnc_repeater') {
    return failed('E-VNC-GATEWAY-TRANSPORT', t('vnc.vncgatewayhealthpolicy.976653', undefined, '当前仅支持 UltraVNC Repeater mode12'));
  }
  if (input.repeaterMode !== 'mode12') {
    return failed('E-VNC-REPEATER-MODE2-ROLE', t('vnc.vncgatewayhealthpolicy.d34211', undefined, 'mode2 由服务端监听，不能做深度检查'));
  }
  if (!input.tcpReachable) {
    return failed(input.errorCode.trim() === '' ? 'E-VNC-GATEWAY-TCP' : input.errorCode.trim(),
      t('vnc.vncgatewayhealthpolicy.fcb63c', undefined, '网关端口不可达'));
  }
  return {
    stage: 'TCP_REACHABLE', code: '',
    message: t('vnc.vncgatewayhealthpolicy.7e8433', undefined, '网关端口可达，但不代表 Repeater、TLS 或 VNC 协议可用'), protocolReady: false
  };
}

/** The native fixed field leaves three bytes for the ID: prefix. */
export function isSafeVncRepeaterTarget(value: string): boolean {
  const target: string = value.trim();
  if (target === '' || target.length > 247) { return false; }
  for (let i = 0; i < target.length; i++) {
    const code: number = target.charCodeAt(i);
    if (code < 0x21 || code > 0x7e) { return false; }
  }
  return true;
}

/** Classify one bounded check result; no result is persisted or cloud-synced. */
export function classifyVncGatewayHealth(input: VncGatewayHealthInput): VncGatewayHealthResult {
  if (!input.enabled) {
    return failed('E-VNC-GATEWAY-DISABLED', t('vnc.vncgatewayhealthpolicy.72fa3d', undefined, '网关已停用'));
  }
  if (input.transport !== 'ultravnc_repeater') {
    return failed('E-VNC-GATEWAY-TRANSPORT', t('vnc.vncgatewayhealthpolicy.976653', undefined, '当前仅支持 UltraVNC Repeater mode12'));
  }
  if (input.repeaterMode !== 'mode12') {
    return failed('E-VNC-REPEATER-MODE2-ROLE', t('vnc.vncgatewayhealthpolicy.d34211', undefined, 'mode2 由服务端监听，不能做深度检查'));
  }
  if (!input.tcpReachable) {
    return failed(input.errorCode.trim() === '' ? 'E-VNC-GATEWAY-TCP' : input.errorCode,
      t('vnc.vncgatewayhealthpolicy.fcb63c', undefined, '网关端口不可达'));
  }
  if (!input.deepCheckAttempted) {
    return {
      stage: 'TCP_REACHABLE', code: 'E-VNC-GATEWAY-DEEP-CHECK-NOT-RUN',
      message: t('vnc.vncgatewayhealthpolicy.35d024', undefined, 'TCP 端口可达，还没有验证 Repeater 和 VNC 连接'), protocolReady: false
    };
  }
  if (!isSafeVncRepeaterTarget(input.target)) {
    return failed('E-VNC-REPEATER-TARGET', t('vnc.vncgatewayhealthpolicy.19eb8d', undefined, '目标 ID 不能为空、不能含控制字符且最多 247 个 ASCII 字符'));
  }
  if (input.tlsRequired && !input.certificateConfirmed) {
    return {
      stage: 'TLS_CERT_CONFIRMATION_REQUIRED', code: 'E-VNC-CERT-TRUST-REQUIRED',
      message: t('vnc.vncgatewayhealthpolicy.f70500', undefined, 'TLS 网关需要先完成证书确认'), protocolReady: false
    };
  }
  if (input.tlsRequired && !input.pinMatched) {
    return failed('E-VNC-CERT-CHANGED', t('vnc.vncgatewayhealthpolicy.78d2c4', undefined, 'TLS 网关证书与已确认指纹不匹配'));
  }
  if (input.tlsRequired && !input.repeaterBannerOk) {
    return { stage: 'TLS_PIN_MATCHED', code: '', message: t('vnc.vncgatewayhealthpolicy.7d9806', undefined, 'TLS 指纹匹配，等待 Repeater 响应'), protocolReady: false };
  }
  if (!input.repeaterBannerOk) {
    return failed('E-VNC-REPEATER-BANNER', t('vnc.vncgatewayhealthpolicy.aaf133', undefined, 'Repeater 响应无效或读取不完整'));
  }
  if (!input.targetPaired) {
    return { stage: 'REPEATER_BANNER_OK', code: '', message: t('vnc.vncgatewayhealthpolicy.2f92ef', undefined, 'Repeater 响应正确，等待目标配对'), protocolReady: false };
  }
  if (!input.rfbBannerReady) {
    return { stage: 'TARGET_PAIRED', code: '', message: t('vnc.vncgatewayhealthpolicy.8d1fb8', undefined, '目标已配对，等待 VNC 响应'), protocolReady: false };
  }
  return { stage: 'RFB_BANNER_READY', code: '', message: t('vnc.vncgatewayhealthpolicy.2897a4', undefined, 'VNC 连接已验证'), protocolReady: true };
}

export function untestedVncGatewayHealth(): VncGatewayHealthResult {
  return { stage: 'UNTESTED', code: '', message: t('vnc.vncgatewayhealthpolicy.a4aa3a', undefined, '尚未执行网关检查'), protocolReady: false };
}
