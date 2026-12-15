import { t } from './i18n/I18nService';
/**
 * Runtime gate for VNC gateway transports.
 *
 * UltraVNC Repeater has a pinned byte-level pairing path in native code. The
 * other gateway transports need a server-side contract that is not present in
 * this repository, so they remain explicitly unavailable until that contract
 * is deployed and independently verified.
 */
export interface VncGatewayAvailability {
  enabled: boolean;
  code: string;
  message: string;
}

export const VNC_GATEWAY_PROTOCOL_VERSION: string = 'v1-draft';

export function vncGatewayAvailability(transport: string, tls: boolean,
  tokenConfigured: boolean, repeaterMode: string = 'mode12'): VncGatewayAvailability {
  if (transport === 'ultravnc_repeater') {
    if (repeaterMode !== 'mode12') {
      return {
        enabled: false,
        code: 'E-VNC-REPEATER-MODE2-ROLE',
        message: t('vnc.vncgatewayprotocolpolicy.b8376b', undefined, 'UltraVNC Repeater mode2 由服务端监听，本应用目前只支持 mode12')
      };
    }
    return {
      enabled: true,
      code: '',
      message: ''
    };
  }
  if (transport === 'websocket_gateway') {
    const security: string = tls ? '' : t('vnc.vncgatewayprotocolpolicy.2fa417', undefined, '；只允许 wss 或可信局域网 ws');
    const token: string = tokenConfigured ? '' : t('vnc.vncgatewayprotocolpolicy.c531d7', undefined, '；如服务端启用认证，还需配置网关令牌');
    return {
      enabled: false,
      code: 'E-VNC-GATEWAY-CONTRACT-DRAFT',
      message: t('vnc.vncgatewayprotocolpolicy.fabc41', undefined, 'VNC WebSocket 网关暂不可用（') + VNC_GATEWAY_PROTOCOL_VERSION + t('common.punct.close_paren', undefined, '）') +
        security + token
    };
  }
  if (transport === 'public_relay') {
    return {
      enabled: false,
      code: 'E-VNC-PUBLIC-RELAY-CONTRACT',
      message: t('vnc.vncgatewayprotocolpolicy.5f8f64', undefined, 'VNC 公网中继需要服务端支持，暂不可用')
    };
  }
  if (transport === 'ssh_tunnel') {
    return {
      enabled: false,
      code: 'E-VNC-SSH-TUNNEL-CONTRACT',
      message: t('vnc.vncgatewayprotocolpolicy.9ff5ee', undefined, 'VNC SSH 隧道需要服务端支持和主机密钥信任，暂不可用')
    };
  }
  return {
    enabled: transport === 'direct_tcp',
    code: transport === 'direct_tcp' ? '' : 'E-VNC-TRANSPORT-UNSUPPORTED',
    message: transport === 'direct_tcp' ? '' : t('vnc.vncgatewayprotocolpolicy.98fe99', undefined, '暂不支持这种 VNC 连接方式')
  };
}
