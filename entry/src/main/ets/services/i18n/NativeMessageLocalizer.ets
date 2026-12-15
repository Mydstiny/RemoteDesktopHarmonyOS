/**
 * NativeMessageLocalizer.ets — Maps language-agnostic native C++ / Rust error codes,
 * stage codes, protocol IDs, and VNC encoding codes into localized UI strings.
 *
 * Keeping C++ & Rust free of translated prose allows adding future languages without
 * modifying or recompiling native libraries.
 */
import { t } from './I18nService';

const NATIVE_CODE_TO_KEY: Record<string, string> = {
  // RDP adapter error codes
  'E-FREERDP-NEW': 'native.rdp.freerdp_new',
  'E-FREERDP-CTX': 'native.rdp.freerdp_ctx',
  'E-RDP-AUTH-HASH': 'native.rdp.auth_hash',
  'E-RDP-AUTH-CONFIG': 'native.rdp.auth_config',
  'E-RDP-TLS-SECURITY': 'native.rdp.tls_security_failed',
  'E-RDP-AUTH-FAILED': 'native.rdp.auth_failed',
  'E-RDP-PASSWORD-EXPIRED': 'native.rdp.password_expired',
  'E-RDP-ACCOUNT-DISABLED': 'native.rdp.account_disabled',
  'E-RDP-ACCOUNT-LOCKED': 'native.rdp.account_locked',
  'E-RDP-ACCOUNT-RESTRICTED': 'native.rdp.account_restricted',
  'E-RDP-LOGON-TYPE-DENIED': 'native.rdp.logon_type_denied',
  'E-RDP-LOGON-DENIED': 'native.rdp.logon_denied',
  'E-RDP-NLA-REQUIRED': 'native.rdp.nla_required',
  'E-RDP-NTLM-REJECTED': 'native.rdp.ntlm_rejected',
  'E-RDP-CONNECT': 'native.rdp.connect_error',

  // VNC lifecycle & media codes
  'S-VNC-CONNECTING': 'native.vnc.connecting',
  'S-VNC-CONNECTED': 'native.vnc.connected',
  'S-VNC-DISCONNECTED': 'native.vnc.disconnected',
  'S-VNC-SERVER-DISCONNECTED': 'native.vnc.server_disconnected',
  'S-VNC-CANCELLED': 'native.vnc.cancelled',
  'S-VNC-NETWORK-CHANGED': 'native.vnc.network_changed',
  'E-VNC-GATEWAY-CONTRACT': 'native.vnc.gateway_contract_rejected',
  'E-VNC-ENDPOINT-INVALID': 'native.vnc.endpoint_invalid',
  'E-VNC-TRANSPORT': 'native.vnc.transport_failed',
  'E-VNC-RFB-HANDSHAKE': 'native.vnc.rfb_handshake_failed',
  'E-VNC-FIRST-FRAME': 'native.vnc.first_frame_failed',
  'E-VNC-SESSION-END': 'native.vnc.session_ended',
  'E-VNC-MONITOR-TIMEOUT': 'native.vnc.monitor_timeout',
  'E-VNC-PRESENT-STALE': 'native.vnc.present_stale',
  'E-VNC-PRESENT-CONSUMER': 'native.vnc.present_consumer',
  'E-VNC-PRESENT': 'native.vnc.present_failed',
  'E-VNC-QUEUE': 'native.vnc.queue_failed',
  'E-VNC-INPUT-WRITE': 'native.vnc.input_write_failed',
  'E-VNC-VIDEO-CONFIG': 'native.vnc.video_config_invalid',

  // VNC TLS certificate probe codes
  'E-VNC-CERT-INPUT': 'native.vnc.cert.input',
  'E-VNC-CERT-DNS': 'native.vnc.cert.dns',
  'E-VNC-CERT-CONNECT': 'native.vnc.cert.connect',
  'E-VNC-CERT-CONNECT-TIMEOUT': 'native.vnc.cert.connect_timeout',
  'E-VNC-CERT-TLS-CONTEXT': 'native.vnc.cert.tls_context',
  'E-VNC-CERT-TLS-HANDSHAKE': 'native.vnc.cert.tls_handshake',
  'E-VNC-CERT-TLS-TIMEOUT': 'native.vnc.cert.tls_timeout',
  'E-VNC-CERT-CANCELLED': 'native.vnc.cert.cancelled',
  'E-VNC-CERT-NO-CERTIFICATE': 'native.vnc.cert.no_certificate',
  'E-VNC-CERT-FINGERPRINT': 'native.vnc.cert.fingerprint',
  'E-VNC-CERT-TLS-VERSION': 'native.vnc.cert.tls_version',
  'E-VNC-CERT-METADATA': 'native.vnc.cert.metadata',
  'E-VNC-CERT-CHAIN-DEPTH': 'native.vnc.cert.chain_depth',
  'E-VNC-CERT-DNS-TIMEOUT': 'native.vnc.cert.dns_timeout',
  'E-VNC-CERT-UNKNOWN': 'native.vnc.cert.unknown',

  // VNC Gateway deep check codes
  'E-VNC-GATEWAY-BINDING': 'native.vnc.gateway.binding',
  'E-VNC-GATEWAY-MODE12-ONLY': 'native.vnc.gateway.mode12_only',
  'E-VNC-GATEWAY-MODE2-SERVER': 'native.vnc.gateway.mode2_server',
  'E-VNC-GATEWAY-TARGET': 'native.vnc.gateway.target_invalid',
  'E-VNC-GATEWAY-TLS-CONFIRM': 'native.vnc.gateway.tls_confirm_required',
  'E-VNC-GATEWAY-TLS-MISMATCH': 'native.vnc.gateway.tls_fingerprint_mismatch',
  'E-VNC-GATEWAY-TLS-VERIFY': 'native.vnc.gateway.tls_verify_failed',
  'E-VNC-GATEWAY-REPEATER-BANNER': 'native.vnc.gateway.repeater_banner',
  'E-VNC-GATEWAY-RFB-TIMEOUT': 'native.vnc.gateway.rfb_banner_timeout',
  'E-VNC-RFB-BANNER': 'native.vnc.gateway.rfb_banner',
  'E-VNC-GATEWAY-CANCELLED': 'native.vnc.gateway.cancelled',
  'S-VNC-GATEWAY-READY': 'native.vnc.gateway.ready',
  'E-VNC-GATEWAY-DEEP': 'native.vnc.gateway.deep_failed',

  // RustDesk connector stages
  'S-RD-RENDEZVOUS': 'native.rustdesk.stage.rendezvous',
  'S-RD-REGISTER-PEER': 'native.rustdesk.stage.register_peer',
  'S-RD-SERVER-KEY': 'native.rustdesk.stage.server_key',
  'S-RD-REQUEST-RELAY': 'native.rustdesk.stage.request_relay',
  'S-RD-CONNECT-PEER': 'native.rustdesk.stage.connect_peer',
  'S-RD-SECURE-CHANNEL': 'native.rustdesk.stage.secure_channel',
  'S-RD-VERIFY-CREDENTIALS': 'native.rustdesk.stage.verify_credentials',
  'S-RD-WAIT-FIRST-FRAME': 'native.rustdesk.stage.wait_first_frame'
};

const CODE_TOKEN_RE: RegExp = /\[([ES]-[A-Z0-9-]+)\]/;

export function localizeNativeProtocolName(protocolName: string, fallback: string): string {
  const lower: string = protocolName.trim().toLowerCase();
  if (lower === 'rdp') {
    return t('native.protocol.rdp', undefined, fallback);
  }
  if (lower === 'rustdesk') {
    return t('native.protocol.rustdesk', undefined, fallback);
  }
  return fallback;
}

export function localizeVncEncoding(code: string): string {
  if (code === 'tight_jpeg' || code === 'Tight/JPEG') {
    return t('native.vnc.encoding.tight_jpeg', undefined, 'Tight/JPEG');
  }
  if (code === 'mixed_jpeg' || code === '混合（含 JPEG）') {
    return t('native.vnc.encoding.mixed_jpeg', undefined, '混合（含 JPEG）');
  }
  if (code === 'zrle' || code === 'ZRLE') {
    return t('native.vnc.encoding.zrle', undefined, 'ZRLE');
  }
  if (code === 'tight_lossless' || code === 'Tight 无损') {
    return t('native.vnc.encoding.tight_lossless', undefined, 'Tight 无损');
  }
  if (code === 'raw' || code === 'RAW') {
    return t('native.vnc.encoding.raw', undefined, 'RAW');
  }
  if (code === 'waiting' || code === '等待服务器') {
    return t('native.vnc.encoding.waiting', undefined, '等待服务器');
  }
  return code;
}

/**
 * Localize a raw status or error string emitted by C++/Rust native code.
 * Supports two wire forms:
 *   1. `[CODE]` or `[CODE] detail` (preferred compact native contract)
 *   2. Legacy `human text [CODE]` (preserves backward compatibility)
 */
export function localizeNativeMessage(rawMessage: string): string {
  if (rawMessage.length === 0) {
    return '';
  }
  const match: RegExpMatchArray | null = rawMessage.match(CODE_TOKEN_RE);
  if (match === null || match.length < 2) {
    return rawMessage;
  }
  const code: string = match[1];
  const key: string | undefined = NATIVE_CODE_TO_KEY[code];
  if (key === undefined) {
    return rawMessage;
  }
  const token: string = match[0];
  let detail: string = '';
  if (rawMessage.startsWith(token)) {
    detail = rawMessage.slice(token.length).trim();
    if (detail.startsWith(':')) {
      detail = detail.slice(1).trim();
    }
  }
  const localized: string = t(key, [{ key: 'detail', value: detail }], rawMessage);
  if (detail.length > 0 && localized.indexOf(detail) < 0 && key.indexOf('connect_error') < 0) {
    return localized + ' [' + code + ']: ' + detail;
  }
  if (code.startsWith('E-') && localized.indexOf('[' + code + ']') < 0) {
    return localized + ' [' + code + ']';
  }
  return localized;
}
