import { t } from './i18n/I18nService';
/**
 * RustDeskControlPlanePolicy — keeps transport keys, address-book HTTP
 * credentials and rendezvous control-plane credentials in distinct profiles.
 *
 * The profile is device-local authorization metadata. It is deliberately not
 * part of RustDeskRelayCloudJSON, because syncing a server address must never
 * authorize another device to send an HTTP token to hbbs/hbbr.
 */

export type RustDeskControlPlaneProfile =
  | 'oss_key_only'
  | 'oss_shared_access_key'
  | 'official_server_pro_token'
  | 'third_party_api_only'
  | 'third_party_control_plane'
  | 'direct_ip';

export type RustDeskControlPlaneCapabilitySource =
  | 'none'
  | 'official_server_pro'
  | 'verified_third_party';

export const RUSTDESK_CONTROL_PLANE_DEFAULT: RustDeskControlPlaneProfile =
  'oss_key_only';
export const RUSTDESK_CONTROL_PLANE_PROFILE_METADATA_PREFIX: string =
  'rustdesk_control_plane_profile:';

const PROFILES: RustDeskControlPlaneProfile[] = [
  'oss_key_only',
  'oss_shared_access_key',
  'official_server_pro_token',
  'third_party_api_only',
  'third_party_control_plane',
  'direct_ip'
];

/**
 * Legacy custom-control-plane rows are intentionally migrated to API-only.
 * An old UI choice is not proof that the paired rendezvous server implements
 * the official token contract.
 */
export function normalizeRustDeskControlPlaneProfile(
  value: string | undefined
): RustDeskControlPlaneProfile {
  if (value === 'addressbook_only_custom' ||
    value === 'custom_control_plane') {
    return 'third_party_api_only';
  }
  if (value !== undefined &&
    PROFILES.indexOf(value as RustDeskControlPlaneProfile) >= 0) {
    return value as RustDeskControlPlaneProfile;
  }
  return RUSTDESK_CONTROL_PLANE_DEFAULT;
}

export function rustDeskControlPlaneProfileForKeyMode(
  profile: RustDeskControlPlaneProfile,
  keyMode: string
): RustDeskControlPlaneProfile {
  const normalized: RustDeskControlPlaneProfile =
    normalizeRustDeskControlPlaneProfile(profile);
  if (normalized === 'oss_key_only' ||
    normalized === 'oss_shared_access_key') {
    return keyMode === 'shared_access_key'
      ? 'oss_shared_access_key' : 'oss_key_only';
  }
  return normalized;
}

export function rustDeskControlPlaneProfileMetadataKey(
  relayId: string
): string {
  return relayId === ''
    ? '' : RUSTDESK_CONTROL_PLANE_PROFILE_METADATA_PREFIX + relayId;
}

export function rustDeskControlPlaneProfileLabel(
  profile: RustDeskControlPlaneProfile
): string {
  switch (normalizeRustDeskControlPlaneProfile(profile)) {
    case 'oss_shared_access_key': return t('rustdesk.rustdeskcontrolplanepolicy.04fda8', undefined, '不使用 · 共享密钥');
    case 'official_server_pro_token': return 'Server Pro';
    case 'third_party_api_only': return t('rustdesk.rustdeskrelaypage.40933f', undefined, '同步地址簿');
    case 'third_party_control_plane': return t('rustdesk.rustdeskcontrolplanepolicy.f2eaee', undefined, '同步地址簿 · 附带令牌');
    case 'direct_ip': return t('rustdesk.rustdeskcontrolplanepolicy.feda9e', undefined, 'IP 直连');
    default: return t('rustdesk.rustdeskrelaypage.c3f69f', undefined, '不使用');
  }
}

export function rustDeskControlPlaneProfileDescription(
  profile: RustDeskControlPlaneProfile
): string {
  switch (normalizeRustDeskControlPlaneProfile(profile)) {
    case 'oss_shared_access_key':
      return t('rustdesk.rustdeskcontrolplanepolicy.fe52a1', undefined, '连接只发送共享密钥（服务器 -k 参数的值），不登录任何账号。');
    case 'official_server_pro_token':
      return t('rustdesk.rustdeskcontrolplanepolicy.ca2b40', undefined, '登录后同步地址簿，连接时附带这个中继下 Server Pro 账号的令牌。');
    case 'third_party_api_only':
      return t('rustdesk.rustdeskcontrolplanepolicy.046e23', undefined, '登录只用于同步设备列表；连接只使用中继 Key，不发送账号令牌。');
    case 'third_party_control_plane':
      return t('rustdesk.rustdeskcontrolplanepolicy.985a41', undefined, '登录后同步设备列表；只有账号、地址和 Key 与登录时一致，连接时才附带账号令牌。');
    case 'direct_ip':
      return t('rustdesk.rustdeskcontrolplanepolicy.d5eb74', undefined, '直接连接目标 IP，不使用地址簿或登录凭证。');
    default:
      return t('rustdesk.rustdeskcontrolplanepolicy.811e49', undefined, '只用 ID 服务器和 Key 连接，不登录任何账号。');
  }
}

export function rustDeskControlPlaneProfileForRelayKind(
  kind: string
): RustDeskControlPlaneProfile {
  if (kind === 'pro') { return 'official_server_pro_token'; }
  if (kind === 'advanced') { return 'third_party_api_only'; }
  return RUSTDESK_CONTROL_PLANE_DEFAULT;
}

export function rustDeskControlPlaneAllowsToken(
  profile: RustDeskControlPlaneProfile,
  capabilitySource: RustDeskControlPlaneCapabilitySource = 'none'
): boolean {
  const normalized: RustDeskControlPlaneProfile =
    normalizeRustDeskControlPlaneProfile(profile);
  return (normalized === 'official_server_pro_token' &&
    capabilitySource === 'official_server_pro') ||
    (normalized === 'third_party_control_plane' &&
      capabilitySource === 'verified_third_party');
}

export function rustDeskControlPlaneTokenForConnection(
  profile: RustDeskControlPlaneProfile,
  direct: boolean,
  accessToken: string,
  capabilitySource: RustDeskControlPlaneCapabilitySource = 'none'
): string {
  if (direct || accessToken.trim().length === 0 ||
    !rustDeskControlPlaneAllowsToken(profile, capabilitySource)) {
    return '';
  }
  return accessToken;
}

export function rustDeskControlPlaneRequiresAccount(
  profile: RustDeskControlPlaneProfile
): boolean {
  const normalized: RustDeskControlPlaneProfile =
    normalizeRustDeskControlPlaneProfile(profile);
  return normalized === 'official_server_pro_token' ||
    normalized === 'third_party_control_plane';
}

/**
 * What the relay form shows as one choice. Most self-hosters only want their
 * device list from an address-book server (official Server Pro or a
 * compatible open-source API such as rustdesk-api); only Server Pro also needs
 * the account token on the connection.
 */
export type RustDeskAddressBookMode = 'none' | 'sync' | 'server_pro';

export function rustDeskAddressBookModeFor(
  profile: RustDeskControlPlaneProfile,
  apiServer: string
): RustDeskAddressBookMode {
  const normalized: RustDeskControlPlaneProfile =
    normalizeRustDeskControlPlaneProfile(profile);
  if (normalized === 'official_server_pro_token') { return 'server_pro'; }
  if (normalized === 'third_party_api_only' ||
    normalized === 'third_party_control_plane') {
    return 'sync';
  }
  // A key-only relay that later signed in to an address book got its API
  // address backfilled: it is an address-book relay in all but name.
  return apiServer.trim() !== '' ? 'sync' : 'none';
}

export function rustDeskProfileForAddressBookMode(
  mode: RustDeskAddressBookMode,
  keyMode: string,
  current: RustDeskControlPlaneProfile
): RustDeskControlPlaneProfile {
  if (mode === 'server_pro') { return 'official_server_pro_token'; }
  if (mode === 'sync') {
    // Keep an explicit third-party token choice made in advanced settings.
    return normalizeRustDeskControlPlaneProfile(current) === 'third_party_control_plane'
      ? 'third_party_control_plane' : 'third_party_api_only';
  }
  return keyMode === 'shared_access_key' ? 'oss_shared_access_key' : 'oss_key_only';
}

/** Default API origin of both Server Pro and the open-source address-book servers. */
export function rustDeskDefaultAddressBookApi(idServer: string): string {
  const host: string = idServer.trim();
  if (host === '') { return ''; }
  // Two or more colons can only be an IPv6 literal (stored without brackets).
  if (host.indexOf('[') < 0 && host.indexOf(':') !== host.lastIndexOf(':')) {
    return 'http://[' + host + ']:21114';
  }
  return 'http://' + host + ':21114';
}

export function rustDeskAddressBookTitle(profile: RustDeskControlPlaneProfile): string {
  return normalizeRustDeskControlPlaneProfile(profile) === 'official_server_pro_token'
    ? 'Server Pro' : t('rustdesk.rustdeskrelaypage.b53b0d', undefined, '地址簿');
}
