import { t } from './i18n/I18nService';
export enum RustDeskProPreflightState {
  IDLE = 0,
  CONNECTING = 1,
  AUTHENTICATED = 2,
  ERROR = 3
}

export function shouldOpenRustDeskProPreflight(protocol: string, sourceType: string,
  rustdeskProManaged: boolean): boolean {
  // 这个 Sheet 实际承载所有 RustDesk 主机的连接鉴权选择；
  // Server Pro 只是其中一种主机来源，不能决定是否显示设备密码/请求批准。
  return protocol === 'rustdesk';
}

export function shouldRouteAfterRustDeskProPreflight(state: RustDeskProPreflightState): boolean {
  return state === RustDeskProPreflightState.AUTHENTICATED;
}

export function shouldKeepRustDeskProSheetOpen(state: RustDeskProPreflightState): boolean {
  return state === RustDeskProPreflightState.CONNECTING || state === RustDeskProPreflightState.ERROR;
}

export function rustDeskProPeerIdForConnection(stablePeerId: string, legacyPeerId: string): string {
  const stable: string = stablePeerId.trim();
  return stable.length > 0 ? stable : legacyPeerId.trim();
}

export function rustDeskProAccountIdForConnection(stableAccountId: string, legacyAccountId: string): string {
  const stable: string = stableAccountId.trim();
  return stable.length > 0 ? stable : legacyAccountId.trim();
}

export type RustDeskProNativeErrorKind =
  | 'pro_session_expired'
  | 'control_plane_incompatible'
  | 'device_password'
  | 'peer_password_required'
  | 'approval_timeout'
  | 'relay_auth'
  | 'relay_license_overuse'
  | 'relay_server_refused'
  | 'relay_transport'
  | 'websocket_tls'
  | 'websocket_upgrade'
  | 'peer_no_response'
  | 'peer_missing'
  | 'network'
  | 'unknown';

export interface RustDeskNativeErrorInfo {
  structured: boolean
  stage: string
  code: string
  attemptId: string
  detail: string
}

/**
 * Rust FFI errors use a small delimiter-safe envelope.  Legacy/native helper
 * messages remain readable, but are never allowed to impersonate a verified
 * Server Pro HTTP session failure.
 */
export function parseRustDeskNativeError(message: string): RustDeskNativeErrorInfo {
  const marker: string = 'RDERR|';
  const markerIndex: number = message.indexOf(marker);
  if (markerIndex < 0) {
    return { structured: false, stage: '', code: '', attemptId: '', detail: message };
  }
  const parts: string[] = message.substring(markerIndex + marker.length).split('|');
  const values: Record<string, string> = {};
  for (let i = 0; i < parts.length; i++) {
    const separator: number = parts[i].indexOf('=');
    if (separator > 0) {
      values[parts[i].substring(0, separator)] = parts[i].substring(separator + 1);
    }
  }
  return {
    structured: true,
    stage: values['stage'] || '',
    code: values['code'] || '',
    attemptId: values['attempt'] || '',
    detail: values['detail'] || message.substring(markerIndex + marker.length)
  };
}

export function classifyRustDeskProNativeError(message: string): RustDeskProNativeErrorKind {
  const parsed: RustDeskNativeErrorInfo = parseRustDeskNativeError(message);
  const value: string = parsed.detail.toLowerCase();
  if (parsed.code === 'websocket_tls_failed' || value.indexOf('websocket tls') >= 0 || value.indexOf('websocket certificate') >= 0) {
    return 'websocket_tls';
  }
  if (parsed.code === 'websocket_upgrade_failed' || value.indexOf('websocket upgrade') >= 0 || value.indexOf('websocket protocol') >= 0 ||
    value.indexOf('websocket requires binary') >= 0) { return 'websocket_upgrade'; }
  if (parsed.structured && parsed.stage === 'control_plane' &&
    parsed.code === 'pro_session_expired') {
    return 'pro_session_expired';
  }
  if (parsed.structured && parsed.code === 'control_plane_login_required') {
    return 'control_plane_incompatible';
  }
  if (parsed.structured && parsed.code === 'peer_password_rejected') {
    return 'device_password';
  }
  if (parsed.structured && parsed.code === 'approval_unavailable') {
    return 'approval_timeout';
  }
  if (parsed.structured && parsed.code === 'peer_password_required') {
    return 'peer_password_required';
  }
  if (parsed.structured && parsed.code === 'peer_unavailable') {
    return 'peer_missing';
  }
  if (parsed.structured && parsed.code === 'relay_peer_no_response') {
    return 'peer_no_response';
  }
  if (parsed.structured && parsed.code === 'relay_server_refused') {
    return 'relay_server_refused';
  }
  if (parsed.structured && parsed.code === 'relay_license_overuse') {
    return 'relay_license_overuse';
  }
  if (parsed.structured && parsed.code === 'relay_credential_rejected') {
    return 'relay_auth';
  }
  if (parsed.structured && (
    parsed.code === 'relay_transport_timeout' ||
    parsed.code === 'relay_transport_refused' ||
    parsed.code === 'relay_transport_interrupted' ||
    parsed.code === 'relay_transport_unreachable')) {
    return 'relay_transport';
  }
  // This phrase is also returned by incompatible third-party relay/control
  // planes. It is diagnostic only and must never clear a local account token.
  if (value.indexOf('you have not logged in') >= 0 ||
    value.indexOf('login session has expired') >= 0 ||
    value.indexOf('session has expired') >= 0 ||
    value.indexOf('not logged in') >= 0) {
    return 'control_plane_incompatible';
  }
  if (value.indexOf('no password access') >= 0) {
    return 'peer_password_required';
  }
  if (value.indexOf('remote approval timed out') >= 0 ||
    value.indexOf('approval timed out') >= 0 ||
    value.indexOf('e-rustdesk-approval-timeout') >= 0) {
    return 'approval_timeout';
  }
  if (value.indexOf('wrong password') >= 0 ||
    value.indexOf('invalid password') >= 0 ||
    value.indexOf('password is wrong') >= 0) {
    return 'device_password';
  }
  if (value.indexOf('id does not exist') >= 0 ||
    value.indexOf('peer not found') >= 0 ||
    value.indexOf('remote desktop is offline') >= 0 ||
    value.indexOf('peer is offline') >= 0) {
    return 'peer_missing';
  }
  if (value.indexOf('license overuse') >= 0 ||
    value.indexOf('license_overuse') >= 0) {
    return 'relay_license_overuse';
  }
  if (value.indexOf('license mismatch') >= 0 ||
    value.indexOf('license_mismatch') >= 0 ||
    value.indexOf('key mismatch') >= 0 ||
    value.indexOf('invalid key') >= 0 ||
    value.indexOf('invalid_key') >= 0 ||
    value.indexOf('relay authentication failed') >= 0 ||
    value.indexOf('relay_authentication_failed') >= 0) {
    return 'relay_auth';
  }
  if (value.indexOf('connection refused') >= 0 ||
    value.indexOf('relay refused') >= 0 ||
    value.indexOf('connection reset') >= 0 ||
    value.indexOf('broken pipe') >= 0 ||
    value.indexOf('relay transport') >= 0) {
    return 'relay_transport';
  }
  if (value.indexOf('timed out') >= 0 ||
    value.indexOf('timeout') >= 0 ||
    value.indexOf('refused') >= 0 ||
    value.indexOf('resolve') >= 0 ||
    value.indexOf('connection reset') >= 0 ||
    value.indexOf('network is unreachable') >= 0 ||
    value.indexOf('no route') >= 0) {
    return 'network';
  }
  return 'unknown';
}

export function rustDeskProNativeErrorMessage(kind: RustDeskProNativeErrorKind,
  authMode: string, profile: string = 'oss_key_only', relayKeyEmpty: boolean = false): string {
  switch (kind) {
    case 'websocket_tls':
      return t('rustdesk.rustdeskproconnectionpreflig.a1e7d2', undefined, 'WSS 证书或 TLS 校验失败。请使用与证书域名一致的入口，检查系统时间，并请管理员更新完整有效的可信证书链；自签名或私有 CA 目前需要改用有效公有证书或服务商提供的其他入口。');
    case 'websocket_upgrade':
      return t('rustdesk.rustdeskproconnectionpreflig.cdf5af', undefined, 'WS/WSS 握手或消息格式不兼容。请分别核对 ID 与中继的完整入口和路径，并请管理员确认反向代理允许 WebSocket Upgrade，且入口没有跳转到网页登录门户。');
    case 'pro_session_expired':
      return t('rustdesk.rustdeskproconnectionpreflig.4d0a5e', undefined, 'RustDesk Server Pro 登录会话已失效，请重新登录后重试。');
    case 'control_plane_incompatible':
      if (profile === 'official_server_pro_token') {
        return t('rustdesk.rustdeskproconnectionpreflig.383899', undefined, '中继服务器拒绝了这次连接的官方 Server Pro 令牌。登录账号已保留，请核对 API 与 hbbs/hbbr 是否属于同一套 Server Pro 服务。');
      }
      if (profile === 'third_party_control_plane') {
        return t('rustdesk.rustdeskproconnectionpreflig.552c85', undefined, '第三方服务器的账号令牌格式与当前连接不兼容。登录账号已保留，重新验证之前不会再附带令牌。');
      }
      return t('rustdesk.rustdeskproconnectionpreflig.a35863', undefined, '服务器要求登录后才能连接，但这个中继当前设置为不附带账号：请在这台主机使用的中继里，把「地址簿」选为「Server Pro」，用面板账号登录后再连接。');
    case 'device_password':
      return t('rustdesk.rustdeskproconnectionpreflig.bc95a6', undefined, '远程 RustDesk 设备密码错误，请重新输入。');
    case 'peer_password_required':
      return t('rustdesk.rustdeskproconnectionpreflig.3d93fe', undefined, '该设备采用点击批准安全模式，设备密码不足以单独鉴权；请改用「请求批准」，并在被控端点击「接受」。若被控端为「密码+点击」模式，还需保证设备密码正确。');
    case 'approval_timeout':
      return authMode === 'request_approval'
        ? t('rustdesk.rustdeskproconnectionpreflig.ba0fb0', undefined, '等待远端批准超时：请在被控端弹出的批准窗口点击「接受」后重试；若被控端安全模式为「仅密码」，请改用设备密码连接。')
        : t('rustdesk.rustdeskproconnectionpreflig.08266a', undefined, '远端设备未提供可用密码。');
    case 'relay_auth':
      // hbbs answers LICENSE_MISMATCH only when the Key text differs from its
      // own; accounts and tokens never produce it.
      return relayKeyEmpty
        ? t('rustdesk.rustdeskproconnectionpreflig.870e4b', undefined, 'RustDesk 服务器要求 Key，但这个中继没有填写。请到「中继服务器」编辑该中继，粘贴服务器 id_ed25519.pub 中的公钥，保存时会自动验证。')
        : t('rustdesk.rustdeskproconnectionpreflig.277b65', undefined, 'RustDesk 服务器拒绝了中继 Key（与服务器不一致）。请到「中继服务器」编辑该中继，重新粘贴服务器 id_ed25519.pub 中的公钥，保存时会自动验证。');
    case 'relay_license_overuse':
      return t('rustdesk.rustdeskproconnectionpreflig.900ff2', undefined, 'RustDesk Server Pro 的授权设备数已用完，请联系服务器管理员释放或增加授权。');
    case 'relay_transport':
      return t('rustdesk.rustdeskproconnectionpreflig.4f2b43', undefined, 'RustDesk 中继通道不可达或被关闭，请检查中继地址、端口、防火墙和服务端状态；若 hbbr 单独设置了 -k，请确认与 hbbs 的 Key 一致。');
    case 'peer_missing':
      return t('rustdesk.rustdeskproconnectionpreflig.b0a14b', undefined, '远程设备当前离线，或这个 ID 没有在该服务器上注册。请确认被控端 RustDesk 正在运行，并且和本机使用同一台 ID 服务器。');
    case 'peer_no_response':
      return t('rustdesk.rustdeskproconnectionpreflig.4ad6ae', undefined, '服务器已转发连接请求，但被控端没有响应。请确认被控端 RustDesk 正在运行并已连上同一台 ID/中继服务器，且被控端能访问中继端口（默认 21117）；可在被控端重启 RustDesk 后重试。');
    case 'network':
      return t('rustdesk.rustdeskproconnectionpreflig.1e3e1f', undefined, 'RustDesk 中继服务器不可达，请检查网络和服务器配置。');
    default:
      return t('rustdesk.rustdeskproconnectionpreflig.1289cc', undefined, 'RustDesk 连接失败，请检查设备鉴权和中继配置。');
  }
}

/**
 * The server asked for a login while this connection sent no token because
 * the address-book account did not check out: say why, not that the
 * server rejected a token it never got.
 */
export function rustDeskWithheldTokenLoginMessage(kind: RustDeskProNativeErrorKind,
  requiresAccount: boolean, tokenProjected: boolean, contextMessage: string): string {
  if (kind !== 'control_plane_incompatible' || !requiresAccount || tokenProjected ||
    contextMessage.trim() === '') {
    return '';
  }
  return t('rustdesk.rustdeskproconnectionpreflig.24329b', undefined, '服务器要求登录后才能连接，但这次没有附带账号令牌：') + contextMessage;
}

/**
 * hbbs refused the relay request with its own text. Without a token the
 * usual cause is a panel that only accepts logged-in connections; say so
 * and keep the server's words.
 */
export function rustDeskServerRefusedMessage(detail: string, tokenProjected: boolean): string {
  const marker: string = 'server refused:';
  const index: number = detail.indexOf(marker);
  const reason: string = index >= 0 ? detail.substring(index + marker.length).trim() : '';
  const head: string = t('rustdesk.rustdeskproconnectionpreflig.4559ca', undefined, 'RustDesk 服务器拒绝了这次连接') + (reason !== '' ? t('rustdesk.rustdeskproconnectionpreflig.3157e6', undefined, '（服务器说明：') + reason + t('common.punct.close_paren', undefined, '）') : '') + t('common.punct.stop_sep', undefined, '。');
  if (!tokenProjected) {
    return head + t('rustdesk.rustdeskproconnectionpreflig.95dd84', undefined, '这次连接没有附带账号，这类服务器通常要求登录后才能连接：请在这台主机使用的中继里，') +
      t('rustdesk.rustdeskproconnectionpreflig.1d1062', undefined, '把「地址簿」选为「Server Pro」，用面板账号登录后再连接。');
  }
  return head + t('rustdesk.rustdeskproconnectionpreflig.a30fd5', undefined, '账号已附带，请确认这个账号有权连接这台设备，或联系服务器管理员。');
}

/** Only an explicit, verified official control-plane error may invalidate a token. */
export function canInvalidateRustDeskProSession(message: string,
  profile: string, tokenProjected: boolean): boolean {
  const parsed: RustDeskNativeErrorInfo = parseRustDeskNativeError(message);
  return tokenProjected &&
    profile === 'official_server_pro_token' && parsed.structured &&
    parsed.stage === 'control_plane' && parsed.code === 'pro_session_expired';
}

export function rustDeskNativeErrorDetail(message: string): string {
  return parseRustDeskNativeError(message).detail;
}
