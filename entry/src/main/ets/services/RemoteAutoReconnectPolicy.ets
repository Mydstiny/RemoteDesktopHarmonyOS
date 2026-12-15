/**
 * RemoteAutoReconnectPolicy.ets - when a dropped RDP session reconnects by itself.
 *
 * On a PC the session stays until the user disconnects: a connection lost to the network, sleep, a host restart
 * or a keepalive timeout is reconnected in place, with a growing pause and no attempt limit. It never runs for
 * an end the server explained (logoff, another connection took over, an administrator), for credentials or a
 * certificate that need the user, or for a host whose password is typed at connect time.
 */
import {
  RDP_FAILURE_CONNECTION_LOST,
  RDP_FAILURE_DNS,
  RDP_FAILURE_TIMEOUT,
  RDP_FAILURE_TRANSPORT
} from './RdpDiagnosticEvents';
import { t } from './i18n/I18nService';

/** Pause before attempt n (1-based); past the list every attempt waits the last value. */
export const REMOTE_AUTO_RECONNECT_DELAYS_MS: number[] = [2000, 5000, 10000, 20000, 30000, 60000];

export function remoteAutoReconnectDelayMs(attempt: number): number {
  const index: number = Math.max(0, Math.min(REMOTE_AUTO_RECONNECT_DELAYS_MS.length - 1, Math.floor(attempt) - 1));
  return REMOTE_AUTO_RECONNECT_DELAYS_MS[index];
}

/** Failure classes that a later attempt can fix without the user: the path to the host, not the host's answer. */
export function rdpFailureCategoryRetryable(category: number): boolean {
  return category === RDP_FAILURE_TRANSPORT || category === RDP_FAILURE_DNS ||
    category === RDP_FAILURE_TIMEOUT || category === RDP_FAILURE_CONNECTION_LOST;
}

/**
 * Whether an RDP session that ended (or an automatic attempt that failed) reconnects by itself.
 * `serverExplained` is true when the server sent ErrorInfo: that end is the server's decision.
 */
export function rdpAutoReconnectApplies(desktopDevice: boolean, passwordStored: boolean,
  serverExplained: boolean, failureCategory: number): boolean {
  return desktopDevice && passwordStored && !serverExplained && rdpFailureCategoryRetryable(failureCategory);
}

/** Bounded ceiling for staying in native RECONNECTING (state === 3) before handing over to ArkTS auto-reconnect. */
export const RDP_NATIVE_RECONNECTING_STALL_TIMEOUT_MS: number = 25000;

export function rdpNativeReconnectingStalled(
  reconnectingSinceMs: number,
  nowMs: number,
  timeoutMs: number = RDP_NATIVE_RECONNECTING_STALL_TIMEOUT_MS
): boolean {
  return reconnectingSinceMs > 0 && nowMs >= reconnectingSinceMs &&
    nowMs - reconnectingSinceMs >= timeoutMs;
}

/**
 * When an asynchronous native disconnect completes for an in-page reconnect
 * (auto-reconnect, UDP->TCP recovery, or graphics-mode switch), keep the
 * active connecting spinner and countdown text instead of flashing a blank screen.
 */
export function shouldPreserveRdpReconnectUiOnDisconnectFinish(
  reason: string,
  autoReconnectActive: boolean,
  udpRecoveryActive: boolean,
  liveDnsFallbackActive: boolean = false
): boolean {
  const normalized: string = reason.trim();
  if (normalized === 'connect-failed') {
    return autoReconnectActive || udpRecoveryActive || liveDnsFallbackActive;
  }
  if (autoReconnectActive &&
    (normalized.startsWith('rdp-auto-reconnect') || normalized === 'rdp-native-reconnecting-stall')) {
    return true;
  }
  if (udpRecoveryActive &&
    (normalized.startsWith('rdp-udp-') || normalized === 'rdp-graphics-mode-reconnect' ||
      normalized === 'rdp-auto-reconnect' || normalized.startsWith('rdp-live-') ||
      normalized === 'rdp-user-retry')) {
    return true;
  }
  if (liveDnsFallbackActive && normalized.startsWith('rdp-live-')) {
    return true;
  }
  return false;
}

export function rdpAutoReconnectProgress(attempt: number, delayMs: number): string {
  const seconds: number = Math.max(1, Math.round(delayMs / 1000));
  return attempt <= 1 ? t('common.remoteautoreconnectpolicy.f15d2e', [{ key: 'v0', value: String(seconds) }], '连接中断，{v0} 秒后自动重连…') : t('common.remoteautoreconnectpolicy.47be7a', [{ key: 'v0', value: String(seconds) }, { key: 'v1', value: String(attempt) }], '仍未连上，{v0} 秒后第 {v1} 次重连…');
}
