import { t } from './i18n/I18nService';
export enum RdpSessionErrorSource {
  SERVER_ERROR_INFO = 'server-error-info',
  LOCAL_RENDER_WATCHDOG = 'local-render-watchdog',
  CONNECT_FAILURE = 'connect-failure',
  TRANSPORT_FAILURE = 'transport-failure'
}

export const RDP_CONNECT_FAILURE_UNCLASSIFIED: string = 'E-RDP-CONNECT-UNCLASSIFIED';
export const RDP_SESSION_END_UNCLASSIFIED: string = 'E-RDP-SESSION-END-UNCLASSIFIED';
const FREERDP_DNS_ERROR_CODE: string = '0x20004';
const FREERDP_DNS_NAME_NOT_FOUND_CODE: string = '0x20005';
const FREERDP_LOGON_FAILURE_CODE: string = '0x20014';
const FREERDP_HYBRID_REQUIRED_CODE: string = '0x2001E';
const FREERDP_NTLM_BLOCKED_CODE: string = '0x2001F';

export interface RdpSessionErrorDialogModel {
  title: string;
  message: string;
  code: string;
  source: RdpSessionErrorSource;
  /** NLA (CredSSP / NTLM) did not pass: the user may choose TLS sign-in without NLA for this host. */
  suggestTlsWithoutNla?: boolean;
  /**
   * The security layer itself could not be agreed on or the server dropped
   * the TLS/NLA request: worth a credential-free check whether the host only
   * speaks the old Standard RDP Security layer (bastion hosts, old Windows).
   */
  checkStandardSecurity?: boolean;
  /**
   * The failure is in the graphics pipeline (server graphics errors, client RDPGFX errors): the error screen may
   * offer retrying this host with the compatible graphics mode. It is a suggestion; nothing is decided here.
   */
  suggestCompatGraphics?: boolean;
  /**
   * The reliable UDP tunnel ended the connection. The next connection to this host uses TCP once; the error screen
   * offers 「用 TCP 重新连接」.
   */
  suggestTcpReconnect?: boolean;
  /**
   * Live certificate verification rejected an untrusted/changed/expired certificate; offer returning to the
   * interactive certificate verification & trust prompt even when preflight skip is enabled.
   */
  suggestCertificateTrust?: boolean;
  /**
   * Transient resolver or network error where retrying the connection in place makes sense.
   */
  suggestRetry?: boolean;
}

export const RDP_UDP_TUNNEL_LOST_CODE: string = 'E-RDP-UDP-TUNNEL-LOST';
/** The TCP connection ended without server ErrorInfo (close, reset or keepalive timeout). */
export const RDP_TRANSPORT_LOST_CODE: string = 'E-RDP-TRANSPORT-LOST';
/** The connection closed without ErrorInfo and without an error state (a clean close the page did not ask for). */
export const RDP_SESSION_CLOSED_CODE: string = 'E-RDP-SESSION-CLOSED';

/**
 * The UDP tunnel ended the connection and no automatic TCP recovery runs. A host whose password is not stored
 * (connect_time) cannot recover by itself: the user types it again and connects over TCP.
 */
export function rdpUdpTunnelLostModel(source: RdpSessionErrorSource, passwordStored: boolean): RdpSessionErrorDialogModel {
  return {
    title: t('rdp.rdpsessionerrorpolicy.3c14b1', undefined, 'UDP 连接已中断'),
    message: passwordStored ?
      t('rdp.rdpsessionerrorpolicy.df0ad2', undefined, 'UDP 连接已中断，自动改用 TCP 没有完成。请重新连接，这次会使用 TCP。') :
      t('rdp.rdpsessionerrorpolicy.ae5e71', undefined, 'UDP 连接已中断。这台主机的密码不保存，请重新输入后用 TCP 连接。'),
    code: RDP_UDP_TUNNEL_LOST_CODE,
    source,
    suggestTcpReconnect: true
  };
}

/**
 * Server ErrorInfo codes that name a graphics failure (DWM or the graphics components could not start, graphics
 * mode unsupported, graphics reset or encoding failed). Normalised the way normalizeRdpErrorCode writes them.
 */
const RDP_GRAPHICS_FAILURE_CODES: string[] = ['0x0f', '0x10', '0x11', '0x12', '0x112d', '0x112e', '0x112f'];

export function rdpErrorIsGraphicsFailure(code: string): boolean {
  if (code.toUpperCase().startsWith('E-RDP-GFX-')) { return true; }
  return RDP_GRAPHICS_FAILURE_CODES.indexOf(code.toLowerCase()) >= 0;
}

/** FreeRDP connect errors from the NLA stage: authentication failed, logon failure, security negotiation. */
const RDP_NLA_FAILURE_CODES: string[] = ['0x20009', '0x20014', '0x2000C', '0x2001F'];

export function rdpErrorSuggestsTlsWithoutNla(code: string): boolean {
  return RDP_NLA_FAILURE_CODES.indexOf(code.toUpperCase().replace('0X', '0x')) >= 0;
}

/**
 * FreeRDP connect errors a host limited to Standard RDP Security produces when
 * only TLS/NLA is offered: no security layer agreed, the connection or TLS
 * handshake refused, or the transport closed. Authentication failures are not
 * here: they prove TLS/NLA was negotiated.
 */
const RDP_STANDARD_SECURITY_SUSPECT_CODES: string[] = ['0x20006', '0x20008', '0x2000C', '0x2000D'];

export function rdpErrorMayNeedStandardSecurity(code: string): boolean {
  return RDP_STANDARD_SECURITY_SUSPECT_CODES.indexOf(code.toUpperCase().replace('0X', '0x')) >= 0;
}

function extractBracketedHexCode(text: string, marker: string): string {
  const envelopeStart: string = '[' + marker + '0x';
  let remainder: string = text;
  while (remainder.length > 0) {
    const envelopeIndex: number = remainder.indexOf(envelopeStart);
    if (envelopeIndex < 0) {
      return '';
    }
    const hexStart: number = envelopeIndex + envelopeStart.length;
    let hex: string = '';
    let cursor: number = hexStart;
    for (; cursor < remainder.length; cursor++) {
      const ch: string = remainder.charAt(cursor);
      const isHex: boolean = (ch >= '0' && ch <= '9') ||
        (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F');
      if (!isHex) {
        break;
      }
      hex += ch;
    }
    if (hex.length > 0 && hex.length <= 8 && cursor < remainder.length &&
      remainder.charAt(cursor) === ']') {
      return '0x' + hex;
    }
    remainder = remainder.substring(hexStart);
  }
  return '';
}

function validDiagnosticCode(code: string): boolean {
  if (!code.startsWith('E-') || code.length > 96) {
    return false;
  }
  for (let i = 0; i < code.length; i++) {
    const ch: string = code.charAt(i);
    const valid: boolean = (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') || ch === '-';
    if (!valid) {
      return false;
    }
  }
  return true;
}

function extractNativeDiagnosticCode(text: string): string {
  const marker: string = '[E-';
  let remainder: string = text;
  while (remainder.length > 0) {
    const idx: number = remainder.indexOf(marker);
    if (idx < 0) {
      return '';
    }
    const closeRelative: number = remainder.substring(idx + 1).indexOf(']');
    if (closeRelative < 0) {
      return '';
    }
    const closeIndex: number = idx + 1 + closeRelative;
    const code: string = remainder.substring(idx + 1, closeIndex).toUpperCase();
    if (validDiagnosticCode(code) && !code.startsWith('E-RDP-STATE-') &&
      !code.startsWith('E-CONNECT-STATE-') && !code.startsWith('E-RDP-ERRINFO-') &&
      !code.startsWith('E-CONN-0X')) {
      return code;
    }
    remainder = remainder.substring(closeIndex + 1);
  }
  return '';
}

function extractServerErrorInfoCode(text: string): string {
  return extractBracketedHexCode(text, 'E-RDP-ERRINFO-');
}

function extractFreeRdpConnectionCode(text: string): string {
  return extractBracketedHexCode(text, 'E-CONN-');
}

export function normalizeRdpErrorCode(raw: string, fallback: string): string {
  const code: string = raw.length > 0 ? raw : fallback;
  if (code.length <= 2) {
    return fallback;
  }
  const upper: string = code.toUpperCase();
  if (!upper.startsWith('0X')) {
    return fallback;
  }
  let hex: string = upper.substring(2);
  while (hex.length > 1 && hex.charAt(0) === '0') {
    hex = hex.substring(1);
  }
  if (hex.length === 1) {
    hex = '0' + hex;
  }
  return '0x' + hex;
}

function normalizedNativeCode(raw: string, fallback: string): string {
  if (raw.length > 0) {
    return normalizeRdpErrorCode(raw, fallback);
  }
  return fallback;
}

/*
 * Do not scan arbitrary 0x values from the message. Certificate flags, selected
 * protocols and other diagnostics also use hexadecimal notation; treating the
 * first one as ErrorInfo is exactly how an unrelated failure can be mislabeled.
 */
function classifiedCode(message: string, fallback: string): string {
  const serverCode: string = extractServerErrorInfoCode(message);
  if (serverCode.length > 0) {
    return normalizedNativeCode(serverCode, fallback);
  }
  const connectionCode: string = extractFreeRdpConnectionCode(message);
  if (connectionCode.length > 0) {
    return normalizedNativeCode(connectionCode, fallback);
  }
  const diagnosticCode: string = extractNativeDiagnosticCode(message);
  return diagnosticCode.length > 0 ? diagnosticCode : fallback;
}

export function containsRdpServerErrorInfo(message: string): boolean {
  return extractServerErrorInfoCode(message).length > 0;
}

function modelForCode(code: string, source: RdpSessionErrorSource): RdpSessionErrorDialogModel {
  if (source === RdpSessionErrorSource.LOCAL_RENDER_WATCHDOG) {
    return {
      title: t('rdp.rdpsessionerrorpolicy.14a8f1', undefined, '画面正在恢复'),
      message: t('rdp.rdpsessionerrorpolicy.bd59d9', undefined, '连接仍保持，本机显示画面暂时受阻，系统正在重试。'),
      code: 'RDP-LOCAL-RENDER-STALL',
      source
    };
  }
  switch (code) {
    case 'E-RDP-AUTH-CRYPTO-LOCKED':
      return {
        title: t('rdp.rdpsessionerrorpolicy.d8212d', undefined, '无法读取本机凭据'),
        message: t('rdp.rdpsessionerrorpolicy.3da42f', undefined, '本机凭据存储已锁定，请先解锁后再连接 Restricted Admin 主机。'),
        code,
        source
      };
    case 'E-RDP-AUTH-IDENTITY-MISMATCH':
      return {
        title: t('rdp.rdpsessionerrorpolicy.57480e', undefined, '需要重新输入 Hash'),
        message: t('rdp.rdpsessionerrorpolicy.c7986e', undefined, '主机地址、用户名或登录身份模式已改变，请重新输入该主机的 NTLM Hash。'),
        code,
        source
      };
    case RDP_SESSION_CLOSED_CODE:
      return {
        title: t('rdp.rdpsessionerrorpolicy.d8164c', undefined, '远程会话已结束'),
        message: t('rdp.rdpsessionerrorpolicy.35c903', undefined, '远端关闭了这次会话（注销、被其他连接顶替或服务重启）。可以重新连接。'),
        code,
        source
      };
    case RDP_TRANSPORT_LOST_CODE:
      return {
        title: t('rdp.rdpsessionerrorpolicy.87feca', undefined, '与远端的连接已断开'),
        message: t('rdp.rdpsessionerrorpolicy.b163e9', undefined, '网络中断、设备休眠或后台期间系统暂停了本应用，连接已无法继续。可以重新连接。'),
        code,
        source
      };
    case 'E-RDP-AUTH-SECRET-REQUIRED':
      return {
        title: t('rdp.rdpsessionerrorpolicy.c8e381', undefined, '缺少 Restricted Admin Hash'),
        message: t('rdp.rdpsessionerrorpolicy.c7207b', undefined, '本机没有保存该主机的 NTLM Hash，请在主机编辑中重新输入。'),
        code,
        source
      };
    case 'E-RDP-AUTH-HASH':
      return {
        title: t('rdp.rdpsessionerrorpolicy.5a1bf9', undefined, 'Restricted Admin Hash 无效'),
        message: t('rdp.rdpsessionerrorpolicy.ad69b0', undefined, 'NTLM Hash 无效或无法配置，请确认输入的是该 Windows 账户的 32 位 NTLM Hash。'),
        code,
        source
      };
    case 'E-RDP-AUTH-CONFIG':
      return {
        title: t('rdp.rdpsessionerrorpolicy.292d7e', undefined, 'RDP 认证配置无效'),
        message: t('rdp.rdpsessionerrorpolicy.a58b83', undefined, 'RDP 认证参数不完整或已过期，请重新选择认证方式后保存。'),
        code,
        source
      };
    case 'E-RDP-TARGET-CERT':
      return {
        title: t('rdp.rdpsessionerrorpolicy.cert_target_title', undefined, '未信任此远程电脑的证书'),
        message: t('rdp.rdpsessionerrorpolicy.cert_target_msg', undefined, '这台 Windows 电脑的 TLS 证书尚未在本机确认信任，或证书内容已发生变化，连接已在发送账号密码前中止。请验证并信任证书后再连接。'),
        code,
        source,
        suggestCertificateTrust: true
      };
    case 'E-RDP-TARGET-CERT-METADATA':
      return {
        title: t('rdp.rdpsessionerrorpolicy.cert_meta_title', undefined, '无法读取远程电脑证书信息'),
        message: t('rdp.rdpsessionerrorpolicy.cert_meta_msg', undefined, '连接时未取得有效的目标证书指纹或元数据，出于安全已中止连接。请返回重新进行连接前证书校验。'),
        code,
        source,
        suggestCertificateTrust: true
      };
    case 'E-RDP-GATEWAY-CERT':
    case 'E-RDP-GATEWAY-CERT-METADATA':
      return {
        title: t('rdp.rdpsessionerrorpolicy.cert_gw_title', undefined, '未信任远程桌面网关证书'),
        message: t('rdp.rdpsessionerrorpolicy.cert_gw_msg', undefined, '远程桌面网关的 TLS 证书尚未信任、已过期或已变化，连接已在发送凭据前中止。请返回重新核验网关证书。'),
        code,
        source,
        suggestCertificateTrust: true
      };
    default:
      break;
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE &&
    (code === FREERDP_DNS_NAME_NOT_FOUND_CODE || code === FREERDP_DNS_ERROR_CODE)) {
    return {
      title: t('rdp.rdpsessionerrorpolicy.dns_failed_title', undefined, '无法解析远程电脑域名'),
      message: t('rdp.rdpsessionerrorpolicy.dns_failed_msg', undefined, '找不到该主机名对应的网络地址。请检查域名拼写、当前网络或 VPN/虚拟组网是否连通；若填写的是局域网计算机名（如 .local），在移动网络下无法解析。'),
      code,
      source,
      suggestRetry: true
    };
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE && code === FREERDP_LOGON_FAILURE_CODE) {
    return {
      title: t('rdp.rdpsessionerrorpolicy.f9d25c', undefined, 'RDP 账户认证失败'),
      message: t('rdp.rdpsessionerrorpolicy.8f1a01', undefined, '请核对 Windows 账户、用户名/域格式、密码和远程登录权限。RDP 不支持使用 Windows Hello PIN 码登录；若使用 Microsoft 账户，请填写完整邮箱及账户密码，并在目标 Windows 关闭「仅允许此设备上的 Microsoft 账户使用 Windows Hello 登录」后，先用微软账号密码在目标电脑本地登录一次以缓存密码凭据。若使用 AD UPN（user@domain），检查全局「账号格式」；若当前选择 MicrosoftAccount 域模式，邮箱会按该域发送。域策略禁用 NTLM 时，当前 NLA 认证也可能不兼容。此代码也可能来自本地 CredSSP/SSPI 凭据失败，不能单独证明密码错误。'),
      code,
      source,
      suggestTlsWithoutNla: true
    };
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE && code === FREERDP_HYBRID_REQUIRED_CODE) {
    return {
      title: t('rdp.rdpsessionerrorpolicy.6c8445', undefined, '这台电脑要求网络级身份验证'),
      message: t('rdp.rdpsessionerrorpolicy.d1f437', undefined, '这台电脑只接受网络级身份验证（NLA）登录，而这台主机现在设为不使用 NLA。请为这台主机重新打开 NLA 后再连接。'),
      code,
      source
    };
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE && code === FREERDP_NTLM_BLOCKED_CODE) {
    return {
      title: t('rdp.rdpsessionerrorpolicy.3f9553', undefined, '这台电脑拒绝了 NTLM 登录'),
      message: t('rdp.rdpsessionerrorpolicy.d5d925', undefined, '本应用只能用 NTLM 完成网络级身份验证（NLA）。这台电脑的策略可能禁用了 NTLM，或者它的 CredSSP 加密修正策略与客户端不匹配。'),
      code,
      source,
      suggestTlsWithoutNla: true
    };
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE && rdpErrorSuggestsTlsWithoutNla(code)) {
    return {
      title: t('rdp.rdpsessionerrorpolicy.34eaa8', undefined, '网络级身份验证没有通过'),
      message: t('rdp.rdpsessionerrorpolicy.1845ce', undefined, '这台电脑在登录前要求的网络级身份验证（NLA）没有通过。本应用只能用 NTLM 完成 NLA，') +
        t('rdp.rdpsessionerrorpolicy.3563c1', undefined, '域策略禁用 NTLM 或只允许 Kerberos 时会出现这种情况；也可能是账户或密码不对。'),
      code,
      source,
      suggestTlsWithoutNla: true
    };
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE) {
    return {
      title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
      message: t('rdp.rdpsessionerrorpolicy.c95f80', undefined, '远程会话连接失败；没有收到服务器返回的错误信息。'),
      code,
      source
    };
  }
  if (source === RdpSessionErrorSource.TRANSPORT_FAILURE) {
    return {
      title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
      message: t('rdp.rdpsessionerrorpolicy.6e14f7', undefined, 'RDP 连接在本机或网络侧异常结束；没有收到服务器返回的错误信息。'),
      code,
      source
    };
  }
  switch (code) {
    case '0x10':
      return {
        title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
        message: t('rdp.rdpsessionerrorpolicy.699977', undefined, '远端 Windows 会话中的桌面窗口管理器（DWM）意外终止。'),
        code,
        source
      };
    case '0x0F':
    case '0x11':
    case '0x12':
      return {
        title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
        message: t('rdp.rdpsessionerrorpolicy.46babd', undefined, '远程会话中的图形显示组件启动失败。'),
        code,
        source
      };
    case '0x01':
      return {
        title: t('rdp.rdpsessionerrorpolicy.9cd776', undefined, '服务器请求断开会话'),
        message: t('rdp.rdpsessionerrorpolicy.4120e9', undefined, '服务器请求结束当前会话；这不是画面故障。'),
        code,
        source
      };
    case '0x112D':
      return {
        title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
        message: t('rdp.rdpsessionerrorpolicy.438718', undefined, '服务器不支持当前请求的图形模式。'),
        code,
        source
      };
    case '0x112E':
      return {
        title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
        message: t('rdp.rdpsessionerrorpolicy.1b21a6', undefined, '远程会话图形子系统重置失败。'),
        code,
        source
      };
    case '0x112F':
      return {
        title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
        message: t('rdp.rdpsessionerrorpolicy.8541ac', undefined, '远程会话图形子系统出现错误，无法继续图形编码。'),
        code,
        source
      };
    default:
      return {
        title: t('rdp.remotedesktop.22d785', undefined, '你的会话已断开'),
        message: t('rdp.rdpsessionerrorpolicy.577946', undefined, '远程桌面会话被服务器断开。'),
        code,
        source
      };
  }
}

export function rdpSessionErrorFromNativeMessage(message: string, fallbackCode: string,
  fallbackSource: RdpSessionErrorSource = RdpSessionErrorSource.CONNECT_FAILURE,
  certificateHint: string = ''): RdpSessionErrorDialogModel {
  const code: string = classifiedCode(message, fallbackCode);
  const source: RdpSessionErrorSource = containsRdpServerErrorInfo(message)
    ? RdpSessionErrorSource.SERVER_ERROR_INFO
    : fallbackSource;
  const model: RdpSessionErrorDialogModel = modelForCode(code, source);
  if ((code === 'E-RDP-TARGET-CERT' || code === 'E-RDP-GATEWAY-CERT') &&
    message.toLowerCase().indexOf('expired or not yet valid') >= 0) {
    model.title = code === 'E-RDP-GATEWAY-CERT'
      ? t('rdp.rdpsessionerrorpolicy.cert_gw_expired_title', undefined, '远程桌面网关证书已过期')
      : t('rdp.rdpsessionerrorpolicy.cert_target_expired_title', undefined, '远程电脑证书已过期');
  }
  const trimmedHint: string = certificateHint.trim();
  if ((code === 'E-RDP-TARGET-CERT' || code === 'E-RDP-GATEWAY-CERT') && trimmedHint.length > 0) {
    model.message = model.message + '\n' + trimmedHint;
  }
  if (source === RdpSessionErrorSource.CONNECT_FAILURE && rdpErrorMayNeedStandardSecurity(code)) {
    model.checkStandardSecurity = true;
  }
  if (source !== RdpSessionErrorSource.LOCAL_RENDER_WATCHDOG && rdpErrorIsGraphicsFailure(code)) {
    model.suggestCompatGraphics = true;
  }
  if (source !== RdpSessionErrorSource.LOCAL_RENDER_WATCHDOG && code === RDP_UDP_TUNNEL_LOST_CODE) {
    return rdpUdpTunnelLostModel(source, true);
  }
  return model;
}

export function rdpNoFrameWatchdogError(): RdpSessionErrorDialogModel {
  return modelForCode('0x11', RdpSessionErrorSource.LOCAL_RENDER_WATCHDOG);
}

export function shouldCleanupRdpSessionBeforeErrorDismiss(): boolean {
  return false;
}

export function shouldShowRdpSessionErrorAfterControlPanelDismiss(controlPanelVisible: boolean): boolean {
  return controlPanelVisible;
}

export function rdpSessionErrorSheetPrefersLandscapeCenter(isRdpSession: boolean): boolean {
  return isRdpSession;
}
