import { t } from './i18n/I18nService';
/**
 * Whether a RustDesk peer can reach the Windows lock screen / sign-in / UAC (secure desktop).
 *
 * Two independent peer facts arrive with the login PeerInfo:
 * - platform_additions.is_installed (installed state): 0 the peer did not say (macOS/Linux peers and older
 *   Windows builds leave the key out), 1 installed as a service, 2 explicitly a portable run.
 * - PeerInfo.sas_enabled (SAS state): 0 unknown, 1 the server process runs as SYSTEM, 2 it does not.
 *
 * sas_enabled=false alone is NOT proof that the service is missing: an installed peer can report it while the
 * desktop is unlocked, so only an explicit "not installed" answer is treated as service mode being unavailable.
 */
export const RUSTDESK_PEER_INSTALLED_UNKNOWN: number = 0;
export const RUSTDESK_PEER_INSTALLED_YES: number = 1;
export const RUSTDESK_PEER_INSTALLED_NO: number = 2;

/** Normalize the snapshot fields; the legacy boolean only ever proves "installed" (false also meant unknown). */
export function rustDeskPeerInstalledState(installedState: number | undefined,
  legacyInstalled: boolean | undefined): number {
  const state: number = installedState ?? -1;
  if (state === RUSTDESK_PEER_INSTALLED_YES || state === RUSTDESK_PEER_INSTALLED_NO) {
    return state;
  }
  if (installedState === undefined && legacyInstalled === true) {
    return RUSTDESK_PEER_INSTALLED_YES;
  }
  return RUSTDESK_PEER_INSTALLED_UNKNOWN;
}

export function normalizeRustDeskPeerSasState(sasState: number | undefined): number {
  const state: number = sasState ?? 0;
  return state === 1 || state === 2 ? state : 0;
}

/** True only for a Windows peer that explicitly says it is not installed and does not run as SYSTEM. */
export function isRustDeskServiceModeUnavailable(peerPlatform: string, installedState: number,
  sasState: number): boolean {
  return peerPlatform === 'windows' && installedState === RUSTDESK_PEER_INSTALLED_NO && sasState !== 1;
}

/** True when the peer positively reports a service / SYSTEM process (no caveat needed). */
export function isRustDeskServiceModeConfirmed(installedState: number, sasState: number): boolean {
  return installedState === RUSTDESK_PEER_INSTALLED_YES || sasState === 1;
}

export function rustDeskCtrlAltDelPrompt(peerPlatform: string, installedState: number, sasState: number): string {
  if (isRustDeskServiceModeUnavailable(peerPlatform, installedState, sasState)) {
    return t('rustdesk.rustdeskservicemodepolicy.d835e3', undefined, '远端 RustDesk 报告未安装为服务（便携运行），锁屏、登录界面和管理员窗口可能收不到 Ctrl+Alt+Del。是否仍然发送？');
  }
  if (isRustDeskServiceModeConfirmed(installedState, sasState)) {
    return t('rustdesk.rustdeskservicemodepolicy.9fa62b', undefined, '将通过远端 RustDesk 服务发送 Windows 安全序列 Ctrl+Alt+Del（锁屏、登录界面会用到）。是否发送？');
  }
  return t('rustdesk.rustdeskservicemodepolicy.9680fd', undefined, '这是 Windows 安全序列（锁屏、登录界面会用到）。远端 RustDesk 需以服务方式运行才能生效。是否发送？');
}

export function rustDeskCtrlAltDelSentToast(peerPlatform: string, installedState: number, sasState: number): string {
  if (isRustDeskServiceModeConfirmed(installedState, sasState) &&
    !isRustDeskServiceModeUnavailable(peerPlatform, installedState, sasState)) {
    return t('rustdesk.rustdeskservicemodepolicy.7c45be', undefined, '已发送 Ctrl+Alt+Del 安全请求');
  }
  return t('rustdesk.rustdeskservicemodepolicy.9f2816', undefined, '已发送 Ctrl+Alt+Del 安全请求；若无效，请确认远端 RustDesk 已安装并以服务运行');
}
