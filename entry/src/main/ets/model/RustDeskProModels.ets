import {
  RustDeskControlPlaneCapabilityProof
} from './RustDeskControlPlaneCapabilityModels';

/**
 * RustDesk Server Pro 账号与地址簿模型。
 *
 * 这些模型只描述 Pro API 响应和设备端凭据状态；账户的非敏感元数据通过
 * rustdeskrelays.accountsjson 复用旧云表保存，access token 永不进入云表或 RemoteHost。
 */

export interface RustDeskProPeerJSON {
  id?: string
  alias?: string
  username?: string
  hostname?: string
  platform?: string
  tags?: Object[]
  note?: string
}

export class RustDeskProPeer {
  id: string = '';
  alias: string = '';
  username: string = '';
  hostname: string = '';
  platform: string = '';
  tags: string[] = [];
  note: string = '';

  /**
   * Only an explicit `password` field is a usable credential. The address-book
   * `hash` field is a digest/identity value and must never be decoded as text.
   */
  password: string = '';

  static fromJSON(json: Record<string, Object>): RustDeskProPeer {
    const peer = new RustDeskProPeer();
    // Third-party panels may send a numeric RustDesk ID.
    peer.id = typeof json['id'] === 'string' ? (json['id'] as string).trim() :
      (typeof json['id'] === 'number' && Number.isSafeInteger(json['id'] as number) ? (json['id'] as number).toString() : '');
    peer.alias = typeof json['alias'] === 'string' ? json['alias'] as string : '';
    peer.username = typeof json['username'] === 'string' ? json['username'] as string : '';
    peer.hostname = typeof json['hostname'] === 'string' ? json['hostname'] as string : '';
    peer.platform = typeof json['platform'] === 'string' ? json['platform'] as string : '';
    peer.note = typeof json['note'] === 'string' ? json['note'] as string : '';
    if (typeof json['password'] === 'string') {
      peer.password = json['password'] as string;
    }
    const rawTags: Object | undefined = json['tags'];
    if (Array.isArray(rawTags)) {
      const tags: string[] = [];
      const values: Object[] = rawTags as Object[];
      for (let i = 0; i < values.length; i++) {
        if (typeof values[i] === 'string') { tags.push(values[i] as string); }
      }
      peer.tags = tags;
    }
    return peer;
  }
}

export class RustDeskProAddressBook {
  updatedAt: number = 0;
  peers: RustDeskProPeer[] = [];
  tags: string[] = [];
  /** Rows dropped for a missing, invalid or repeated ID. */
  skippedPeers: number = 0;

  static fromResponse(payload: Object): RustDeskProAddressBook {
    const result = new RustDeskProAddressBook();
    const root = payload as Record<string, Object>;
    const rawUpdated = root['updated_at'] ?? root['updatedAt'];
    if (typeof rawUpdated === 'number') { result.updatedAt = rawUpdated as number; }

    let data: Object = root['data'] ?? payload;
    if (typeof data === 'string') {
      data = JSON.parse(data as string) as Object;
    }
    if (!data || typeof data !== 'object') { return result; }
    const body = data as Record<string, Object>;
    const rawPeers: Object | undefined = Array.isArray(data) ? data : body['peers'];
    if (Array.isArray(rawPeers)) {
      // A row without a usable ID, or a repeated ID (some panels list a device once per tag or group), is
      // skipped instead of failing the whole book; the first occurrence wins.
      const values: Object[] = rawPeers as Object[];
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < values.length; i++) {
        if (values[i] && typeof values[i] === 'object' && !Array.isArray(values[i])) {
          const peer: RustDeskProPeer = RustDeskProPeer.fromJSON(values[i] as Record<string, Object>);
          if (peer.id === '' || /[\u0000-\u001f\u007f]/.test(peer.id) || seen.has(peer.id)) {
            result.skippedPeers++;
            continue;
          }
          seen.add(peer.id);
          result.peers.push(peer);
        }
      }
    }
    const rawTags: Object | undefined = body['tags'];
    if (Array.isArray(rawTags)) {
      const values: Object[] = rawTags as Object[];
      for (let i = 0; i < values.length; i++) {
        if (typeof values[i] === 'string') { result.tags.push(values[i] as string); }
      }
    }
    return result;
  }
}

export interface RustDeskProHttpIdentity {
  serverUrl: string
  accessToken: string
}

export interface RustDeskProAccountState extends RustDeskProHttpIdentity {
  id: string
  relayId: string
  serverUrl: string
  username: string
  displayName: string
  userId: string
  accessToken: string
  accessTokenFingerprint: string
  tokenGeneration: number
  deviceId: string
  deviceUuid: string
  loginStatus: string
  lastLoginAt: number
  lastSyncAt: number
  lastSyncError: string
  controlPlaneCapabilityProof?: RustDeskControlPlaneCapabilityProof
}

/** Stable non-secret identity for one access-token generation. */
export function rustDeskProAccessTokenFingerprint(token: string): string {
  let hash: number = 2166136261;
  for (let i = 0; i < token.length; i++) {
    hash = (hash ^ token.charCodeAt(i)) >>> 0;
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}

export function rustDeskProTokenGeneration(account: RustDeskProAccountState): number {
  return Number.isFinite(account.tokenGeneration) && account.tokenGeneration > 0
    ? Math.floor(account.tokenGeneration) : 1;
}

/**
 * A late native failure may arrive after a successful re-login.  Only clear
 * the token generation that produced the failed connection.
 */
export function rustDeskProTokenMatchesConnection(
  expectedFingerprint: string,
  expectedGeneration: number,
  currentFingerprint: string,
  currentGeneration: number
): boolean {
  return (expectedFingerprint === '' || currentFingerprint === expectedFingerprint) &&
    (expectedGeneration <= 0 || currentGeneration === expectedGeneration);
}
