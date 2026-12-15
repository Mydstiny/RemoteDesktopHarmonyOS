import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RustDeskProAccountState, RustDeskProAddressBook, RustDeskProHttpIdentity } from '../model/RustDeskProModels';
import { CURRENT_RELEASE_VERSION } from './ReleaseNotesRegistry';
import { rustDeskRelayIdFingerprint } from './RustDeskRelaySavePolicy';
import {
  buildRustDeskProLoginRequest,
  buildRustDeskProMinimalLoginRequest,
  buildRustDeskProVerificationRequest,
  normalizeRustDeskProServerUrl,
  parseRustDeskProAddressBookPage,
  rustDeskProPageTotal,
  parseRustDeskProAddressBookResponse,
  parseRustDeskProLoginResponse,
  parseRustDeskProPersonalAddressBookResponse,
  parseRustDeskProSharedAddressBookProfiles,
  parseRustDeskProVerificationResponse,
  rustDeskProApiRouteId,
  rustDeskProReadRouteUnavailable,
  RustDeskProApiError,
  RustDeskProLoginChallenge,
  RustDeskProLoginResult,
  RustDeskProOidcProvider, RustDeskProOidcAuthorization,
  RustDeskProOidcRequest,
  parseRustDeskProOidcProviders, parseRustDeskProOidcAuthorization, parseRustDeskProOidcQuery
} from './RustDeskProApiPolicy';
import { t } from './i18n/I18nService';

const HTTP_TIMEOUT_MS: number = 15000;
const APP_VERSION: string = CURRENT_RELEASE_VERSION;
const LOG_DOMAIN: number = 0x0001;
const LOG_TAG: string = 'RustDeskProApi';
const MAX_ADDRESS_BOOK_PAGES: number = 100;
const MAX_ADDRESS_BOOKS: number = 100;
const MAX_ADDRESS_BOOK_PEERS: number = 10000;
const ADDRESS_BOOK_DEADLINE_MS: number = 60000;

interface RustDeskProHttpResponse {
  status: number
  payload: Object
}

interface RustDeskProLogoutRequest {
  id: string
  uuid: string
}

interface RustDeskProErrorPayload {
  error: string
}

/**
 * 从服务器拒绝响应中提取可诊断的 error/message 文本（脱敏、截断）。
 * 只保留错误说明，不记录 URL、query、GUID、token、账号或完整响应体。
 */
function extractServerRejectionReason(raw: string): string {
  let value = raw.replace(/\s+/g, ' ').trim();
  try {
    const obj = JSON.parse(raw) as Record<string, Object>;
    const keys: string[] = ['error', 'message', 'detail', 'reason', 'msg'];
    for (let i = 0; i < keys.length; i++) {
      const v: Object | undefined = obj[keys[i]];
      if (typeof v === 'string' && (v as string).length > 0) {
        value = v as string;
        break;
      }
    }
  } catch (_err) {
    // 非 JSON：保留纯文本开头。
  }
  value = value
    .replace(/("(?:access_token|token|password|secret|authorization)"\s*:\s*")[^"]+(")/gi, '$1<redacted>$2')
    .replace(/(token|password|secret|authorization)\s*[=:]\s*[\w.\-]+/gi, '$1=<redacted>');
  if (value.length > 200) { value = value.substring(0, 200) + '…'; }
  return value;
}

export class RustDeskProApiService {
  private static instance: RustDeskProApiService;

  static getInstance(): RustDeskProApiService {
    if (!RustDeskProApiService.instance) {
      RustDeskProApiService.instance = new RustDeskProApiService();
    }
    return RustDeskProApiService.instance;
  }

  private async request(account: RustDeskProHttpIdentity, path: string, method: http.RequestMethod,
    body: Object | null): Promise<RustDeskProHttpResponse> {
    const client: http.HttpRequest = http.createHttp();
    try {
      const url = normalizeRustDeskProServerUrl(account.serverUrl) + path;
      const headers: Record<string, string> = { 'Content-Type': 'application/json', 'Accept': 'application/json' };
      if (account.accessToken.length > 0) { headers['Authorization'] = 'Bearer ' + account.accessToken; }
      const options: http.HttpRequestOptions = {
        method,
        header: headers,
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        connectTimeout: HTTP_TIMEOUT_MS,
        readTimeout: HTTP_TIMEOUT_MS
      };
      if (body !== null) {
        options.extraData = JSON.stringify(body);
      } else {
        // Match the official RustDesk client for empty POST requests.
        headers['Content-Length'] = '0';
      }
      const endpointId: string =
        rustDeskRelayIdFingerprint(
          normalizeRustDeskProServerUrl(
            account.serverUrl));
      const routeId: string = rustDeskProApiRouteId(path);
      hilog.info(LOG_DOMAIN, LOG_TAG,
        'request method=' + method.toString() +
        ' route=' + routeId + ' endpointId=' +
        endpointId + ' token=' +
        (account.accessToken.length > 0
          ? 'present' : 'absent'));
      let response: http.HttpResponse;
      try {
        response = await client.request(url, options);
      } catch (_err) {
        throw new RustDeskProApiError(
          'network_error',
          t('rustdesk.rustdeskproapiservice.f56511', undefined, '账号 API 无法访问，请检查 API 地址、网络和服务器证书后重试（请求 ') + routeId +
          t('rustdesk.rustdeskproapiservice.da6a94', undefined, '，地址编号 ') + endpointId + t('common.punct.close_paren', undefined, '）'));
      }
      const rawResult: Object = response.result as Object;
      if (typeof rawResult === 'string' && (rawResult as string).length > 8 * 1024 * 1024) {
        throw new RustDeskProApiError('response_limit', t('rustdesk.rustdeskproapiservice.9142e8', undefined, '账号 API 响应超过读取上限，请联系管理员检查接口或缩小地址簿范围'));
      }
      let responseBytes: number = 0;
      if (typeof rawResult === 'string') {
        responseBytes = (rawResult as string).length;
      } else {
        try {
          const serialized: string =
            JSON.stringify(rawResult);
          responseBytes = serialized.length;
        } catch (_err) {
          responseBytes = 0;
        }
      }
      hilog.info(LOG_DOMAIN, LOG_TAG, 'response status=' + response.responseCode.toString() +
        ' resultType=' + response.resultType.toString() +
        ' bytes=' + responseBytes.toString() +
        ' route=' + routeId +
        ' endpointId=' + endpointId);
      if (response.responseCode >= 400 &&
        typeof rawResult === 'string' &&
        (rawResult as string).length > 0) {
        hilog.warn(LOG_DOMAIN, LOG_TAG,
          'server rejected route=' + routeId +
          ' status=' + response.responseCode.toString() +
          ' reason=' + extractServerRejectionReason(rawResult as string));
      }
      let payload: Object = JSON.parse('{}') as Object;
      if (typeof response.result === 'string' && (response.result as string).length > 0) {
        try { payload = JSON.parse(response.result as string) as Object; } catch (_err) {
          // Some compatible servers return a plain-text body for 404/405. Keep
          // the status so the caller can select a legacy endpoint or report the
          // actual HTTP failure; successful responses must remain strict JSON.
          if (response.responseCode >= 200 && response.responseCode < 300) {
            throw new RustDeskProApiError('invalid_response',
              t('rustdesk.rustdeskproapiservice.600c85', undefined, 'API 返回了网页或无法解析的内容，请核对 API 根地址及反向代理配置（HTTP ') +
              response.responseCode.toString() + t('rustdesk.rustdeskproapiservice.294046', undefined, '，请求 ') +
              routeId + t('common.punct.close_paren', undefined, '）'),
              response.responseCode as number);
          }
          const errorPayload: RustDeskProErrorPayload = {
            error: 'remote_rejected'
          };
          payload = errorPayload as Object;
        }
      } else if (response.result && typeof response.result === 'object') {
        payload = response.result as Object;
      }
      if (response.responseCode >= 200 && response.responseCode < 300 &&
        (!payload || typeof payload !== 'object')) {
        // A bare JSON array is a valid body (some panels return the device list without a wrapper); each parser
        // decides whether it fits its route.
        throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapiservice.7ffe7d', undefined, 'API 响应格式不兼容，请核对 API 根地址'), response.responseCode);
      }
      if (response.responseCode < 200 ||
        response.responseCode >= 300) {
        const reason: string =
          typeof rawResult === 'string' && (rawResult as string).length > 0
            ? extractServerRejectionReason(rawResult as string)
            : 'remote_rejected';
        const errorPayload: RustDeskProErrorPayload = {
          error: reason
        };
        payload = errorPayload as Object;
      }
      return { status: response.responseCode as number, payload };
    } finally {
      client.destroy();
    }
  }

  async login(account: RustDeskProAccountState, username: string, password: string): Promise<RustDeskProLoginResult> {
    const body = buildRustDeskProLoginRequest(username, password, account.deviceId, account.deviceUuid, APP_VERSION);
    const attempt = async (payload: Object): Promise<RustDeskProLoginResult> => {
      const response: RustDeskProHttpResponse =
        await this.request(account, '/api/login', http.RequestMethod.POST, payload);
      return parseRustDeskProLoginResponse(response.payload, response.status,
        username, account.deviceId, account.deviceUuid);
    };
    try {
      return await attempt(body as Object);
    } catch (err) {
      // Deterministic compatibility fallback: only when the server actively
      // rejects the extended device-registration payload with HTTP 400.
      // Retry once with the official minimal username/password login body.
      // Any other failure propagates unchanged.
      const apiError: RustDeskProApiError =
        err instanceof RustDeskProApiError ? err : new RustDeskProApiError('login_failed', t('rustdesk.rustdeskproapiservice.3afc3b', undefined, 'Pro 登录失败'));
      if (apiError.code !== 'http_error' || apiError.status !== 400) {
        throw apiError;
      }
      const minimalBody = buildRustDeskProMinimalLoginRequest(username, password);
      return await attempt(minimalBody);
    }
  }

  /**
   * Second login step after `verification_required`.  The account must carry
   * the challenge's device id/uuid; the code itself is never logged.
   */
  async verifyLogin(account: RustDeskProAccountState, challenge: RustDeskProLoginChallenge,
    code: string): Promise<RustDeskProLoginResult> {
    const body = buildRustDeskProVerificationRequest(challenge, code, APP_VERSION);
    const response: RustDeskProHttpResponse =
      await this.request(account, '/api/login', http.RequestMethod.POST, body as Object);
    return parseRustDeskProVerificationResponse(response.payload, response.status, challenge);
  }

  async getOidcProviders(serverUrl: string): Promise<RustDeskProOidcProvider[]> {
    // No bearer token is needed to discover the API's advertised login methods.
    const identity: RustDeskProHttpIdentity = { serverUrl, accessToken: '' };
    const response = await this.request(identity,
      '/api/login-options', http.RequestMethod.GET, null);
    return parseRustDeskProOidcProviders(response.payload, response.status);
  }

  async beginOidc(account: RustDeskProAccountState, provider: string): Promise<RustDeskProOidcAuthorization> {
    const device = buildRustDeskProLoginRequest('', '', account.deviceId, account.deviceUuid, APP_VERSION);
    const body: RustDeskProOidcRequest = { op: provider, id: account.deviceId, uuid: account.deviceUuid,
      apiDomain: normalizeRustDeskProServerUrl(account.serverUrl), deviceInfo: device.deviceInfo };
    const response = await this.request(account, '/api/oidc/auth', http.RequestMethod.POST, body);
    return parseRustDeskProOidcAuthorization(response.payload, response.status);
  }

  async queryOidc(account: RustDeskProAccountState, code: string): Promise<RustDeskProLoginResult | null> {
    const path: string = '/api/oidc/auth-query?code=' + encodeURIComponent(code) +
      '&id=' + encodeURIComponent(account.deviceId) + '&uuid=' + encodeURIComponent(account.deviceUuid);
    const response = await this.request(account, path, http.RequestMethod.GET, null);
    return parseRustDeskProOidcQuery(response.payload, response.status, account.deviceId, account.deviceUuid);
  }

  private async readAddressBook(account: RustDeskProAccountState, path: string,
    method: http.RequestMethod, body: Object | null, requireCurrent: () => void): Promise<RustDeskProHttpResponse> {
    requireCurrent();
    try {
      const response = await this.request(account, path, method, body);
      requireCurrent();
      return response;
    } catch (err) {
      requireCurrent();
      throw err instanceof Error ? err : new Error(t('rustdesk.rustdeskproapiservice.ae6621', undefined, '地址簿读取失败'));
    }
  }

  /**
   * Whether to read another page. Maximum compatibility, as 1.2.0 paged: a total that changes, does not match or
   * is missing never fails the sync. Paging stops on an empty page, on a page that brought nothing new (a panel
   * that ignores `current` and returns everything on every page), once the known total is reached, or, without a
   * total, on a short page.
   * MAX_ADDRESS_BOOK_PAGES and the read deadline still bound the loop.
   */
  private pageHasMore(total: number, count: number, newItems: number, received: number, pageSize: number): boolean {
    if (count === 0 || newItems === 0) { return false; }
    // A known total wins: some servers choose a page size smaller than the one asked for.
    if (total >= 0) { return received < total; }
    return count >= pageSize;
  }

  async getAddressBook(account: RustDeskProAccountState,
    requireCurrent: () => void = (): void => {}): Promise<RustDeskProAddressBook> {
    requireCurrent();
    const deadline = Date.now() + ADDRESS_BOOK_DEADLINE_MS;
    const requireOperation = requireCurrent;
    requireCurrent = (): void => {
      requireOperation();
      if (Date.now() >= deadline) {
        throw new RustDeskProApiError('sync_timeout', t('rustdesk.rustdeskproapiservice.75deaa', undefined, '地址簿读取超过一分钟，已保留旧设备，请稍后重试同步或联系管理员缩小共享范围'));
      }
    };
    if (account.accessToken.length === 0) {
      throw new RustDeskProApiError('not_logged_in', t('rustdesk.rustdeskproapiservice.3116c1', undefined, 'Pro 账号尚未登录'));
    }
    const personal = await this.readAddressBook(account, '/api/ab/personal', http.RequestMethod.POST, null, requireCurrent);
    const personalGuid: string = rustDeskProReadRouteUnavailable(personal.status)
      ? '' : parseRustDeskProPersonalAddressBookResponse(personal.payload, personal.status);
    if (personalGuid.length === 0) { return await this.getLegacyAddressBook(account, requireCurrent); }

    const result = new RustDeskProAddressBook();
    const resultIds: Set<string> = new Set<string>();
    const addressBookGuids: string[] = [personalGuid];
    const sharedGuids: string[] = [];
    const pageSize = 100;
    let more = true;
    for (let page = 1; more && page <= MAX_ADDRESS_BOOK_PAGES; page++) {
      const path = '/api/ab/shared/profiles?current=' + page.toString() + '&pageSize=' + pageSize.toString();
      const response = await this.readAddressBook(account, path, http.RequestMethod.POST, null, requireCurrent);
      const profiles = parseRustDeskProSharedAddressBookProfiles(response.payload, response.status);
      const total: number = rustDeskProPageTotal((response.payload as Record<string, Object>)['total']);
      let newProfiles: number = 0;
      for (const guid of profiles) {
        // A repeated book (an earlier page served again) is skipped, never an error.
        if (sharedGuids.indexOf(guid) >= 0) { continue; }
        sharedGuids.push(guid);
        newProfiles++;
        if (addressBookGuids.indexOf(guid) < 0 && addressBookGuids.length < MAX_ADDRESS_BOOKS) {
          addressBookGuids.push(guid);
        }
      }
      more = addressBookGuids.length < MAX_ADDRESS_BOOKS &&
        this.pageHasMore(total, profiles.length, newProfiles, sharedGuids.length, pageSize);
    }

    let reportedPeers: number = 0;
    for (const guid of addressBookGuids) {
      const seenIds: Set<string> = new Set<string>();
      more = true;
      for (let page = 1; more && page <= MAX_ADDRESS_BOOK_PAGES; page++) {
        const path = '/api/ab/peers?current=' + page.toString() + '&pageSize=' + pageSize.toString() +
          '&ab=' + encodeURIComponent(guid);
        const response = await this.readAddressBook(account, path, http.RequestMethod.POST, null, requireCurrent);
        const parsed = parseRustDeskProAddressBookPage(response.payload, response.status);
        reportedPeers = Math.max(reportedPeers, parsed.total);
        let newPeers: number = 0;
        for (const peer of parsed.addressBook.peers) {
          // Duplicates across pages or books are merged silently (first one wins), as 1.2.0 did.
          if (seenIds.has(peer.id)) { continue; }
          seenIds.add(peer.id);
          newPeers++;
          if (!resultIds.has(peer.id) && resultIds.size < MAX_ADDRESS_BOOK_PEERS) {
            result.peers.push(peer);
            resultIds.add(peer.id);
          }
        }
        for (const tag of parsed.addressBook.tags) {
          if (result.tags.indexOf(tag) < 0) { result.tags.push(tag); }
        }
        more = resultIds.size < MAX_ADDRESS_BOOK_PEERS &&
          this.pageHasMore(parsed.total, parsed.addressBook.peers.length, newPeers, seenIds.size, pageSize);
      }
    }
    if (result.peers.length === 0) {
      const response = await this.readAddressBook(account, '/api/ab', http.RequestMethod.GET, null, requireCurrent);
      if (!rustDeskProReadRouteUnavailable(response.status)) {
        const legacy = parseRustDeskProAddressBookResponse(response.payload, response.status);
        result.peers = legacy.peers;
        result.tags = legacy.tags;
      }
    }
    if (result.peers.length === 0 && reportedPeers > 0) {
      // The server says it has devices but sent none: never sync that as an empty book.
      throw new RustDeskProApiError('invalid_response', t('rustdesk.rustdeskproapiservice.a688e4', undefined, '地址簿报告有设备但未返回任何设备，未更新本地设备，请重新同步'));
    }
    requireCurrent();
    result.updatedAt = Date.now();
    return result;
  }

  private async getLegacyAddressBook(account: RustDeskProAccountState,
    requireCurrent: () => void): Promise<RustDeskProAddressBook> {
    const legacy = await this.readAddressBook(account, '/api/ab/get', http.RequestMethod.POST,
      JSON.parse('{}') as Object, requireCurrent);
    if (!rustDeskProReadRouteUnavailable(legacy.status)) {
      return parseRustDeskProAddressBookResponse(legacy.payload, legacy.status);
    }
    // POST /api/ab writes old panels: compatibility probing only uses GET.
    const fallback = await this.readAddressBook(account, '/api/ab', http.RequestMethod.GET, null, requireCurrent);
    if (rustDeskProReadRouteUnavailable(fallback.status)) {
      throw new RustDeskProApiError('api_not_supported', t('rustdesk.rustdeskproapiservice.52bb7c', undefined, '服务器未提供兼容的地址簿读取接口，请核对 API 地址或手动添加远端 ID'), fallback.status);
    }
    return parseRustDeskProAddressBookResponse(fallback.payload, fallback.status);
  }

  async logout(account: RustDeskProAccountState): Promise<void> {
    if (account.accessToken.length === 0) { return; }
    try {
      const body: RustDeskProLogoutRequest = {
        id: account.deviceId,
        uuid: account.deviceUuid
      };
      await this.request(account, '/api/logout', http.RequestMethod.POST, body);
    } catch (_err) {
      // Logout is best effort; local token is cleared by the caller regardless.
    }
  }
}
