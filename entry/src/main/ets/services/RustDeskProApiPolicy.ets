import { RustDeskProAddressBook } from '../model/RustDeskProModels';
import { parseEndpointAuthority } from './EndpointAddressPolicy';
import { t } from './i18n/I18nService';

export interface RustDeskProLoginRequest {
  username: string
  password: string
  id: string
  uuid: string
  type: string
  autoLogin: boolean
  deviceInfo: RustDeskProDeviceInfo
}

/** Official-client-compatible minimal /api/login body (username/password only). */
export interface RustDeskProMinimalLoginRequest {
  username: string
  password: string
}

export interface RustDeskProDeviceInfo {
  os: string
  platform: string
  app: string
  version: string
}

export interface RustDeskProLoginResult {
  accessToken: string
  userId: string
  username: string
  displayName: string
  requiresTwoFactor: boolean
}

export interface RustDeskProOidcProvider {
  name: string
}

export interface RustDeskProOidcAuthorization {
  code: string
  url: string
}

export interface RustDeskProOidcRequest {
  op: string
  id: string
  uuid: string
  apiDomain: string
  deviceInfo: RustDeskProDeviceInfo
}

export function parseRustDeskProOidcProviders(payload: Object, status: number): RustDeskProOidcProvider[] {
  if (status === 404 || status === 405 || status === 501) { return []; }
  requireAuthorizationStatus(status, t('rustdesk.rustdeskproapipolicy.34f696', undefined, '查询登录方式'));
  if (status !== 200 || !Array.isArray(payload)) {
    throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.761460', undefined, '服务器登录方式列表不兼容，请使用账号密码或联系管理员'));
  }
  const providers: RustDeskProOidcProvider[] = [];
  const entries: Object[] = payload as Object[];
  for (const entry of entries) {
    if (typeof entry !== 'string') { continue; }
    const option: string = entry as string;
    if (option.startsWith('oidc/')) {
      addOidcProvider(providers, option.substring(5));
    } else if (option.startsWith('common-oidc/')) {
      let decoded: Object;
      try { decoded = JSON.parse(option.substring(12)) as Object; } catch (_err) {
        throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.40914f', undefined, '服务器 SSO 登录方式格式无效'));
      }
      if (!Array.isArray(decoded)) { throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.40914f', undefined, '服务器 SSO 登录方式格式无效')); }
      for (const item of decoded as Object[]) {
        if (item && typeof item === 'object') {
          const name: Object | undefined = (item as Record<string, Object>)['name'];
          if (typeof name === 'string') { addOidcProvider(providers, name as string); }
        }
      }
    }
  }
  return providers;
}

function addOidcProvider(providers: RustDeskProOidcProvider[], value: string): void {
  const name: string = value.trim();
  if (name === '' || name.length > 128 || /[\u0000-\u001f\u007f]/.test(name)) { return; }
  if (providers.length >= 20) { throw new RustDeskProApiError('response_limit', t('rustdesk.rustdeskproapipolicy.d21ece', undefined, '服务器登录方式过多，请联系管理员')); }
  if (providers.every((provider: RustDeskProOidcProvider): boolean => provider.name !== name)) { providers.push({ name }); }
}

export function parseRustDeskProOidcAuthorization(payload: Object, status: number): RustDeskProOidcAuthorization {
  requireAuthorizationStatus(status, t('rustdesk.rustdeskproapipolicy.067eb9', undefined, '开始网页授权'));
  const root = payload as Record<string, Object>;
  const code: string = typeof root['code'] === 'string' ? root['code'] as string : '';
  const url: string = typeof root['url'] === 'string' ? root['url'] as string : '';
  const parts = /^https?:\/\/([^/?#]+)(?:[/?#].*)?$/i.exec(url);
  if (status !== 200 || code === '' || code.length > 2048 || parts === null ||
    /[\s\\]/.test(url) || parts[1].indexOf('@') >= 0 || url.length > 8192 ||
    !parseEndpointAuthority(parts[1], url.toLowerCase().startsWith('https://') ? 443 : 80).ok) {
    throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.4243c5', undefined, '服务器没有返回有效的网页授权地址，未打开浏览器'));
  }
  return { code, url };
}

export function parseRustDeskProOidcQuery(payload: Object, status: number,
  deviceId: string = '', deviceUuid: string = ''): RustDeskProLoginResult | null {
  if (status === 202 || status === 204) { return null; }
  const root = payload as Record<string, Object>;
  const error: string = typeof root['error'] === 'string' ? root['error'] as string : '';
  if ((status === 200 || status === 400) && error === 'No authed oidc is found') { return null; }
  requireAuthorizationStatus(status, t('rustdesk.rustdeskproapipolicy.eda313', undefined, '查询网页授权'));
  if (status !== 200 || error !== '') {
    throw new RustDeskProApiError('oidc_rejected', t('rustdesk.rustdeskproapipolicy.64f48d', undefined, '网页授权被拒绝或已失效，请重新选择登录方式；如持续失败，请联系账号服务管理员'), status);
  }
  return parseRustDeskProLoginResponse(payload, status, '', deviceId, deviceUuid);
}

export interface RustDeskProAddressBookPage {
  total: number
  addressBook: RustDeskProAddressBook
}

/** email: official `tfa_type` absent/`email_check`; tfa: `tfa_check` (TOTP). */
export type RustDeskProVerificationKind = 'email' | 'tfa';

/**
 * Second-step state from an official `type=email_check` login response.
 * `secret` is memory-only: never logged, persisted or shown.  The device
 * id/uuid of the first request are kept because a first login generates them
 * per attempt and the server pairs the secret with that device.
 */
export interface RustDeskProLoginChallenge {
  kind: RustDeskProVerificationKind
  secret: string
  username: string
  email: string
  deviceId: string
  deviceUuid: string
}

/** Official `LoginRequest` for the verification step (`type=email_code`, no password). */
export interface RustDeskProVerificationRequest {
  username: string
  id: string
  uuid: string
  autoLogin: boolean
  type: string
  verificationCode: string
  tfaCode?: string
  secret: string
  deviceInfo: RustDeskProDeviceInfo
}

export class RustDeskProApiError extends Error {
  code: string;
  status: number;
  challenge: RustDeskProLoginChallenge | undefined = undefined;

  constructor(code: string, message: string, status: number = 0) {
    super(message);
    this.code = code;
    this.status = status;
  }
}

const RUSTDESK_PRO_VERIFICATION_CODE_MAX: number = 64;

export function rustDeskProApiRouteId(path: string): string {
  const query: number = path.indexOf('?');
  const route: string = query >= 0
    ? path.substring(0, query) : path;
  switch (route) {
    case '/api/login': return 'login';
    case '/api/login-options': return 'login_options';
    case '/api/oidc/auth': return 'oidc_authorize';
    case '/api/oidc/auth-query': return 'oidc_query';
    case '/api/logout': return 'logout';
    case '/api/ab/personal': return 'address_book_personal';
    case '/api/ab/shared/profiles':
      return 'address_book_shared_profiles';
    case '/api/ab/peers': return 'address_book_peers';
    case '/api/ab/get': return 'address_book_legacy_get';
    case '/api/ab': return 'address_book_legacy';
    default: return 'unknown';
  }
}

export function normalizeRustDeskProServerUrl(value: string): string {
  let url = value.trim();
  while (url.endsWith('/')) { url = url.substring(0, url.length - 1); }
  if (url.endsWith('/api')) { url = url.substring(0, url.length - 4); }
  while (url.endsWith('/')) { url = url.substring(0, url.length - 1); }
  if (url.length === 0) { throw new RustDeskProApiError('invalid_url', t('rustdesk.rustdeskproapipolicy.917885', undefined, 'Pro 服务器地址不能为空')); }
  if (!/^https?:\/\//i.test(url)) {
    throw new RustDeskProApiError('invalid_url', t('rustdesk.rustdeskproapipolicy.426f62', undefined, '账号 API 地址必须以 http:// 或 https:// 开头；WS/WSS 是连接入口，不能用于账号登录'));
  }
  const parts = /^(https?):\/\/([^/?#]+)(\/[^?#]*)?$/i.exec(url);
  if (parts === null || /[\s\\]/.test(url) || parts[2].indexOf('@') >= 0 || url.length > 2048) {
    throw new RustDeskProApiError('invalid_url', t('rustdesk.rustdeskproapipolicy.216758', undefined, '账号 API 地址格式错误：请填写服务商提供的 API 根地址，不要附带账号密码、查询参数或网页锚点'));
  }
  const scheme: string = parts[1].toLowerCase();
  const defaultPort: number = scheme === 'https' ? 443 : 80;
  const endpoint = parseEndpointAuthority(parts[2], defaultPort);
  if (!endpoint.ok || endpoint.endpoint.scope !== '') {
    throw new RustDeskProApiError('invalid_url', t('rustdesk.rustdeskproapipolicy.d7c8c6', undefined, '账号 API 的域名、IP 或端口无效，请核对 API 地址'));
  }
  const host: string = endpoint.endpoint.family === 'ipv6'
    ? '[' + endpoint.endpoint.canonicalHost + ']' : endpoint.endpoint.canonicalHost;
  return scheme + '://' + host.toLowerCase() +
    (endpoint.endpoint.port === defaultPort ? '' : ':' + endpoint.endpoint.port.toString()) +
    (parts[3] ?? '');
}

/** Only unsupported read routes may select another address-book contract. */
export function rustDeskProReadRouteUnavailable(status: number): boolean {
  return status === 400 || status === 404 || status === 405 || status === 501;
}

export function rustDeskProSyncWarning(code: string): string {
  let reason: string;
  switch (code) {
    case 'permission_denied': reason = t('rustdesk.rustdeskproapipolicy.0ec8e6', undefined, '账号没有读取地址簿的权限，请联系服务器管理员授权'); break;
    case 'api_not_supported': reason = t('rustdesk.rustdeskproapipolicy.fb9463', undefined, '服务器没有提供兼容的地址簿接口，请向服务商核对 API 地址和版本'); break;
    case 'rate_limited': reason = t('rustdesk.rustdeskproapipolicy.52d213', undefined, '服务器限制了请求频率，请稍后重试同步'); break;
    case 'network_error': reason = t('rustdesk.rustdeskproapipolicy.a89858', undefined, '暂时无法访问地址簿，请检查 API 地址、网络和服务器证书后重试'); break;
    case 'sync_timeout': reason = t('rustdesk.rustdeskproapipolicy.f8a596', undefined, '地址簿读取超过一分钟，请稍后重试或联系管理员缩小共享范围'); break;
    case 'service_unavailable': reason = t('rustdesk.rustdeskproapipolicy.b4a19e', undefined, '地址簿服务暂时异常，请稍后重试或联系管理员'); break;
    case 'response_limit': reason = t('rustdesk.rustdeskproapipolicy.22d1fa', undefined, '地址簿数据超过本次读取上限，请联系管理员缩小共享范围'); break;
    case 'invalid_response': reason = t('rustdesk.rustdeskproapipolicy.d638ec', undefined, '地址簿响应格式不兼容，请核对 API 地址是否指向网页或登录门户'); break;
    default: reason = t('rustdesk.rustdeskproapipolicy.687062', undefined, '地址簿未能同步，请重试同步或联系服务器管理员'); break;
  }
  return t('rustdesk.rustdeskproapipolicy.ffd9bc', undefined, '账号登录已保留，') + reason + t('rustdesk.rustdeskproapipolicy.dd9f87', undefined, '。现有设备没有被覆盖；也可以手动添加远端 ID 后尝试连接，是否允许访问由服务器决定。');
}

function requireAddressBookStatus(status: number): void {
  if (status === 401) {
    throw new RustDeskProApiError('token_expired', t('rustdesk.rustdeskproapipolicy.698bce', undefined, '账号登录已失效，请重新登录'), status);
  }
  if (status === 403) {
    throw new RustDeskProApiError('permission_denied', t('rustdesk.rustdeskproapipolicy.cc33f7', undefined, '服务器拒绝读取地址簿，请联系管理员检查账号权限；这不代表密码错误或登录过期'), status);
  }
  if (status === 429) {
    throw new RustDeskProApiError('rate_limited', t('rustdesk.rustdeskproapipolicy.b2ef30', undefined, '服务器限制了请求频率，请稍后重试'), status);
  }
  if (status >= 500) {
    throw new RustDeskProApiError('service_unavailable', t('rustdesk.rustdeskproapipolicy.f38cb2', undefined, '地址簿服务暂时异常，请稍后重试或联系服务器管理员'), status);
  }
}

function requireAuthorizationStatus(status: number, action: string): void {
  if (status === 401 || status === 403) {
    throw new RustDeskProApiError('oidc_rejected', action + t('rustdesk.rustdeskproapipolicy.379719', undefined, '被服务器拒绝，请联系管理员核对网页登录配置与访问权限，或使用账号密码登录'), status);
  }
  if (status === 429) {
    throw new RustDeskProApiError('rate_limited', action + t('rustdesk.rustdeskproapipolicy.9f3c97', undefined, '请求过于频繁，请稍后重试'), status);
  }
  if (status >= 500) {
    throw new RustDeskProApiError('service_unavailable', action + t('rustdesk.rustdeskproapipolicy.b3bb95', undefined, '服务暂时异常，请稍后重试或联系管理员'), status);
  }
}

/** A paging total as a number, accepting a numeric string (some panels send one); -1 when absent or unusable. */
export function rustDeskProPageTotal(value: Object | undefined): number {
  if (typeof value === 'number' && Number.isSafeInteger(value as number) && (value as number) >= 0) {
    return value as number;
  }
  if (typeof value === 'string' && /^\d{1,9}$/.test((value as string).trim())) {
    return Number((value as string).trim());
  }
  return -1;
}

/**
 * The response must carry a device list (an array, or `peers`), so a web page or an error body is never taken for
 * an empty address book that would hide every synced device. An explicitly empty book (`data` null or missing
 * with a total of 0) is a list too. Individual rows are not checked here: rows with a missing, invalid or
 * repeated ID are skipped while parsing instead of failing the whole sync, as 1.2.0 did.
 */
function requirePeerList(payload: Object): void {
  if (!payload || typeof payload !== 'object') {
    throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.0efc8e', undefined, '地址簿响应格式不兼容'));
  }
  if (Array.isArray(payload)) {
    if ((payload as Object[]).length > 10000) {
      throw new RustDeskProApiError('response_limit', t('rustdesk.rustdeskproapipolicy.bb38d0', undefined, '地址簿设备数量超过读取上限，未更新本地设备'));
    }
    return;
  }
  const root = payload as Record<string, Object>;
  let data: Object | null | undefined = root['data'];
  if ((data === undefined || data === null) && rustDeskProPageTotal(root['total']) === 0) { return; }
  if (data === undefined || data === null) { data = payload; }
  if (typeof data === 'string') {
    if ((data as string).trim() === '' && rustDeskProPageTotal(root['total']) === 0) { return; }
    try { data = JSON.parse(data as string) as Object; } catch (_err) {
      throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.4be26d', undefined, '地址簿响应内容无法解析'));
    }
  }
  if (!data || typeof data !== 'object' ||
    (!Array.isArray(data) && !Array.isArray((data as Record<string, Object>)['peers']))) {
    throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.6fea0f', undefined, '地址簿响应缺少设备列表，未更新本地设备'));
  }
  const rows: Object[] = Array.isArray(data) ? data as Object[] :
    (data as Record<string, Object>)['peers'] as Object[];
  if (rows.length > 10000) { throw new RustDeskProApiError('response_limit', t('rustdesk.rustdeskproapipolicy.bb38d0', undefined, '地址簿设备数量超过读取上限，未更新本地设备')); }
}

export function buildRustDeskProLoginRequest(username: string, password: string,
  deviceId: string, deviceUuid: string, appVersion: string): RustDeskProLoginRequest {
  return {
    username: username.trim(),
    password,
    id: deviceId,
    uuid: deviceUuid,
    type: 'account',
    autoLogin: true,
    deviceInfo: {
      os: 'HarmonyOS',
      platform: 'HarmonyOS NEXT',
      app: 'RemoteDeskHarmonyOS',
      version: appVersion
    }
  };
}

/**
 * Minimal login body matching the official RustDesk client's /api/login
 * contract.  Some third-party panels reject the extended device
 * registration payload with HTTP 400 even though the account is valid;
 * the API service retries with this body only when the extended request
 * was actively rejected, so official Server Pro behavior is unchanged.
 */
export function buildRustDeskProMinimalLoginRequest(username: string, password: string): RustDeskProMinimalLoginRequest {
  return {
    username: username.trim(),
    password: password
  };
}

export function parseRustDeskProLoginResponse(payload: Object, status: number,
  requestedUsername: string = '', deviceId: string = '', deviceUuid: string = ''): RustDeskProLoginResult {
  const root = payload as Record<string, Object>;
  const rawError: Object | undefined = root['error'];
  if (status !== 200) {
    if (status === 404 || status === 405 || status === 501) {
      throw new RustDeskProApiError('api_not_supported', t('rustdesk.rustdeskproapipolicy.6cf841', undefined, '该地址没有兼容的账号登录接口，请填写服务商提供的 API 根地址；只有网页、SSO 或额外网页认证的入口暂不支持'), status);
    }
    if (status === 429) { throw new RustDeskProApiError('rate_limited', t('rustdesk.rustdeskproapipolicy.b54bab', undefined, '登录请求过于频繁，请稍后重试，避免账号被锁定'), status); }
    if (status >= 500) { throw new RustDeskProApiError('service_unavailable', t('rustdesk.rustdeskproapipolicy.ac0e48', undefined, '账号服务暂时异常，请稍后重试或联系服务器管理员'), status); }
    let message: string;
    if (status === 400) {
      const reason: string = typeof rawError === 'string'
        ? (rawError as string) : '';
      message = reason !== '' && reason !== 'remote_rejected'
        ? t('rustdesk.rustdeskproapipolicy.215621', undefined, '服务器拒绝登录（HTTP 400）：') + reason
        : t('rustdesk.rustdeskproapipolicy.962eb0', undefined, 'Pro 登录请求被服务器拒绝（HTTP 400）');
    } else if (status === 401 || status === 403) {
      message = t('rustdesk.rustdeskproapipolicy.5b582d', undefined, '用户名、密码或服务端认证策略拒绝登录（HTTP ') +
        status.toString() + t('common.punct.close_paren', undefined, '）');
    } else {
      message = t('rustdesk.rustdeskproapipolicy.03426a', undefined, 'Pro 登录请求失败（HTTP ') + status.toString() + t('common.punct.close_paren', undefined, '）');
    }
    throw new RustDeskProApiError('http_error', message, status);
  }
  if (typeof root['type'] === 'string' && (root['type'] as string) === 'email_check') {
    throw rustDeskProVerificationRequiredError(root, status, requestedUsername, deviceId, deviceUuid);
  }
  if (rawError !== undefined && typeof rawError === 'string') {
    throw new RustDeskProApiError(
      'auth_error', t('rustdesk.rustdeskproapipolicy.6e81fc', undefined, 'Pro 服务拒绝登录请求'), status);
  }
  const token: string = typeof root['access_token'] === 'string' ? root['access_token'] as string : '';
  if (token.length === 0) {
    throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.f23fd2', undefined, 'Pro 登录响应缺少登录令牌'), status);
  }
  const user: Record<string, Object> = root['user'] && typeof root['user'] === 'object'
    ? root['user'] as Record<string, Object> : {};
  const username: string = typeof user['name'] === 'string' ? user['name'] as string : '';
  const displayName: string = typeof user['display_name'] === 'string' ? user['display_name'] as string : username;
  const userId: string = typeof user['id'] === 'string' ? user['id'] as string : username;
  return { accessToken: token, userId, username, displayName, requiresTwoFactor: false };
}

function rustDeskProVerificationRequiredError(root: Record<string, Object>, status: number,
  requestedUsername: string, deviceId: string, deviceUuid: string): RustDeskProApiError {
  // Official client: tfa_type absent or email_check -> e-mail code,
  // tfa_check -> authenticator (TOTP) code, anything else is unsupported.
  const rawTfaType: Object | undefined = root['tfa_type'];
  const tfaType: string = typeof rawTfaType === 'string' ? (rawTfaType as string) : '';
  let kind: RustDeskProVerificationKind;
  if (tfaType === '' || tfaType === 'email_check') {
    kind = 'email';
  } else if (tfaType === 'tfa_check') {
    kind = 'tfa';
  } else {
    return new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapipolicy.e7051f', undefined, '服务器返回了不支持的两步验证类型'), status);
  }
  const secret: string = typeof root['secret'] === 'string' ? root['secret'] as string : '';
  const user: Record<string, Object> = root['user'] && typeof root['user'] === 'object'
    ? root['user'] as Record<string, Object> : {};
  const name: string = typeof user['name'] === 'string' ? (user['name'] as string) : '';
  const email: string = typeof user['email'] === 'string' ? (user['email'] as string) : '';
  const error = new RustDeskProApiError('verification_required',
    kind === 'email' ? t('rustdesk.rustdeskproapipolicy.ec6b95', undefined, '请输入邮箱收到的验证码') : t('rustdesk.rustdeskproapipolicy.f5c88c', undefined, '请输入身份验证器中的验证码'), status);
  error.challenge = {
    kind,
    secret,
    username: name.length > 0 ? name : requestedUsername.trim(),
    email,
    deviceId,
    deviceUuid
  };
  return error;
}

/** Removes every whitespace character; returns '' when the code cannot be submitted. */
export function normalizeRustDeskProVerificationCode(kind: RustDeskProVerificationKind, value: string): string {
  const code: string = value.replace(/\s+/g, '');
  if (code.length === 0 || code.length > RUSTDESK_PRO_VERIFICATION_CODE_MAX) { return ''; }
  if (kind === 'tfa' && !/^[0-9]{6,8}$/.test(code)) { return ''; }
  return code;
}

export function rustDeskProVerificationCodeHint(kind: RustDeskProVerificationKind): string {
  return kind === 'tfa' ? t('rustdesk.rustdeskproapipolicy.9e34b1', undefined, '身份验证器中的 6 位数字') : t('rustdesk.rustdeskproapipolicy.a0ff56', undefined, '邮件中的验证码');
}

/**
 * Official second login step (flutter verificationCodeDialog): type=email_code,
 * verificationCode always, tfaCode only for TOTP, the challenge secret and the
 * same device id/uuid; the password is not sent again.
 */
export function buildRustDeskProVerificationRequest(challenge: RustDeskProLoginChallenge, code: string,
  appVersion: string): RustDeskProVerificationRequest {
  const body: RustDeskProVerificationRequest = {
    username: challenge.username,
    id: challenge.deviceId,
    uuid: challenge.deviceUuid,
    autoLogin: true,
    type: 'email_code',
    verificationCode: code,
    secret: challenge.secret,
    deviceInfo: {
      os: 'HarmonyOS',
      platform: 'HarmonyOS NEXT',
      app: 'RemoteDeskHarmonyOS',
      version: appVersion
    }
  };
  if (challenge.kind === 'tfa') { body.tfaCode = code; }
  return body;
}

/** A rejected code keeps the challenge so the user can correct it and retry. */
export function parseRustDeskProVerificationResponse(payload: Object, status: number,
  challenge: RustDeskProLoginChallenge): RustDeskProLoginResult {
  const root = payload as Record<string, Object>;
  const rawError: Object | undefined = root['error'];
  const reason: string = typeof rawError === 'string' && (rawError as string) !== 'remote_rejected'
    ? (rawError as string) : '';
  const rejectedAgain: boolean = typeof root['type'] === 'string' && (root['type'] as string) === 'email_check';
  if (status !== 200 || reason !== '' || rejectedAgain) {
    if (status >= 500) {
      throw new RustDeskProApiError('http_error',
        t('rustdesk.rustdeskproapipolicy.ce547a', undefined, '验证请求失败（HTTP ') + status.toString() + t('common.punct.close_paren', undefined, '）'), status);
    }
    const error = new RustDeskProApiError('verification_rejected',
      reason !== '' ? t('rustdesk.rustdeskproapipolicy.c103d7', undefined, '验证未通过：') + reason : t('rustdesk.rustdeskproapipolicy.bdcce9', undefined, '验证码错误或已过期，请重新输入'), status);
    error.challenge = challenge;
    throw error;
  }
  return parseRustDeskProLoginResponse(payload, status, challenge.username,
    challenge.deviceId, challenge.deviceUuid);
}

export function parseRustDeskProAddressBookResponse(payload: Object, status: number): RustDeskProAddressBook {
  const root = payload as Record<string, Object>;
  requireAddressBookStatus(status);
  if (status !== 200) {
    throw new RustDeskProApiError('http_error',
      t('rustdesk.rustdeskproapipolicy.f08446', undefined, 'Pro 地址簿同步失败（HTTP ') + status.toString() + t('common.punct.close_paren', undefined, '）'),
      status);
  }
  if (typeof root['error'] === 'string') {
    throw new RustDeskProApiError(
      'api_error', t('rustdesk.rustdeskproapipolicy.411834', undefined, 'Pro 地址簿服务拒绝同步请求'), status);
  }
  requirePeerList(payload);
  return RustDeskProAddressBook.fromResponse(payload);
}

export function parseRustDeskProPersonalAddressBookResponse(payload: Object, status: number): string {
  if (rustDeskProReadRouteUnavailable(status)) { return ''; }
  requireAddressBookStatus(status);
  if (status !== 200) {
    throw new RustDeskProApiError('http_error',
      t('rustdesk.rustdeskproapipolicy.f207b0', undefined, 'Pro 个人地址簿查询失败（HTTP ') +
      status.toString() + t('common.punct.close_paren', undefined, '）'), status);
  }
  const root = payload as Record<string, Object>;
  if (typeof root['error'] === 'string') {
    throw new RustDeskProApiError(
      'api_error', t('rustdesk.rustdeskproapipolicy.b59516', undefined, 'Pro 个人地址簿服务拒绝请求'), status);
  }
  // No personal-book guid: the panel does not implement the paged API, so the caller falls back to the legacy
  // address book instead of failing the sync.
  const guid = Array.isArray(payload) ? '' : (typeof root['guid'] === 'string' ? (root['guid'] as string).trim() : '');
  return guid;
}

export function parseRustDeskProAddressBookPage(payload: Object, status: number): RustDeskProAddressBookPage {
  requireAddressBookStatus(status);
  if (status !== 200) {
    throw new RustDeskProApiError('http_error',
      t('rustdesk.rustdeskproapipolicy.eebc97', undefined, 'Pro 地址簿分页同步失败（HTTP ') +
      status.toString() + t('common.punct.close_paren', undefined, '）'), status);
  }
  const root = payload as Record<string, Object>;
  if (typeof root['error'] === 'string') {
    throw new RustDeskProApiError(
      'api_error', t('rustdesk.rustdeskproapipolicy.ec55b6', undefined, 'Pro 地址簿分页服务拒绝请求'), status);
  }
  requirePeerList(payload);
  // An unusable total is treated as unknown (-1), as 1.2.0 tolerated it, instead of failing the sync.
  const total: number = rustDeskProPageTotal(root['total']);
  const result: RustDeskProAddressBookPage = {
    total,
    addressBook: RustDeskProAddressBook.fromResponse(payload)
  };
  return result;
}

export function parseRustDeskProSharedAddressBookProfiles(payload: Object, status: number): string[] {
  // Older compatible servers may not expose shared address books.
  if (rustDeskProReadRouteUnavailable(status)) { return []; }
  requireAddressBookStatus(status);
  if (status !== 200) {
    throw new RustDeskProApiError('http_error',
      t('rustdesk.rustdeskproapipolicy.9f665e', undefined, 'Pro 共享地址簿列表查询失败（HTTP ') +
      status.toString() + t('common.punct.close_paren', undefined, '）'), status);
  }
  const root = payload as Record<string, Object>;
  if (typeof root['error'] === 'string') {
    throw new RustDeskProApiError(
      'api_error', t('rustdesk.rustdeskproapipolicy.b780f9', undefined, 'Pro 共享地址簿服务拒绝请求'), status);
  }
  // Maximum compatibility: a panel without (or with an unusual) shared-book list simply has no shared books, and
  // an entry without a usable guid is skipped. The personal book is still read either way.
  const result: string[] = [];
  let data: Object | undefined = root['data'];
  if (typeof data === 'string') {
    try { data = JSON.parse(data as string) as Object; } catch (_err) { data = undefined; }
  }
  if (data !== undefined && data !== null && !Array.isArray(data) && typeof data === 'object') {
    const nested: Object | undefined = (data as Record<string, Object>)['list'] ??
      (data as Record<string, Object>)['data'];
    data = Array.isArray(nested) ? nested : undefined;
  }
  if (!Array.isArray(data)) { return result; }
  const rows: Object[] = data as Object[];
  for (let i = 0; i < rows.length; i++) {
    const row: Object = rows[i];
    const guid: string = typeof row === 'string' ? (row as string).trim() :
      (row && typeof row === 'object' && !Array.isArray(row) &&
        typeof (row as Record<string, Object>)['guid'] === 'string' ?
        ((row as Record<string, Object>)['guid'] as string).trim() : '');
    if (guid === '' || guid.length > 256 || /[\u0000-\u001f\u007f]/.test(guid) || result.indexOf(guid) >= 0) {
      continue;
    }
    result.push(guid);
  }
  return result;
}
