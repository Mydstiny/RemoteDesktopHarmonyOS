import { ActiveRemoteSessionRecord, remoteVideoSessionBusyMessage } from './ActiveRemoteSessionRegistry';
import { REMOTE_CONTINUITY_WAITING_NETWORK } from './RemotePictureSessionStatePolicy';
import { t, tp } from './i18n/I18nService';

/**
 * 同时打开的远程画面（RDP、RustDesk、VNC）数量上限：PC 4 个（多窗口）、平板 2 个（左右分屏）、手机 1 个（与以前一样）。
 * 原生层支持多个画面会话并存；上限由 ExtensionLoader.connect() 在发起原生连接前检查。
 */

/** connect() result when the device's limit is reached; no native connection was started. */
export const REMOTE_PICTURE_SESSION_LIMIT_CODE: number = -91;

/**
 * connect() result when this window's loader still holds a live picture session; no native connection was started.
 * One loader drives one picture facade, so a second connect would orphan the first session.
 */
export const REMOTE_PICTURE_FACADE_BUSY_CODE: number = -92;

/**
 * Native states in which a held session is still in use: 1 connecting, 2 connected, 3 reconnecting,
 * 5 authenticating, and 0 while RustDesk continuity waits for the network (it reconnects on its own).
 */
export function remotePictureFacadeBusy(heldIsPicture: boolean, heldOwnerLive: boolean,
  heldNativeState: number, heldMessage: string = ''): boolean {
  return heldIsPicture && heldOwnerLive && (heldNativeState === 1 || heldNativeState === 2 ||
    heldNativeState === 3 || heldNativeState === 5 ||
    (heldNativeState === 0 && heldMessage.indexOf(REMOTE_CONTINUITY_WAITING_NETWORK) >= 0));
}

export function remotePictureSessionLimit(deviceType: string): number {
  if (deviceType === 'pc' || deviceType === '2in1') {
    return 4;
  }
  return deviceType === 'tablet' ? 2 : 1;
}

export function isRemotePictureProtocolName(protocol: string): boolean {
  return protocol === 'rdp' || protocol === 'rustdesk' || protocol === 'vnc';
}

/** Whether one more picture session may start while `liveCount` are open. */
export function remotePictureSessionAllowed(liveCount: number, limit: number): boolean {
  return liveCount < Math.max(1, limit);
}

/**
 * What to tell the user when the limit is reached. A one-session device keeps the old wording, naming the session in
 * the way when it is known.
 */
export function remotePictureSessionLimitMessage(limit: number, active: ActiveRemoteSessionRecord | null,
  hostId: string, activeLabel: string): string {
  if (limit <= 1) {
    const busy: string = remoteVideoSessionBusyMessage(active, hostId, activeLabel);
    return busy !== '' ? busy :
      t('common.remotepicturesessionlimitpol.9e5b74', undefined, '已有远程画面（RDP、RustDesk、VNC）在运行。本设备同一时间只能打开一个，请先断开它再连接。');
  }
  return t('common.remotepicturesessionlimitpol.016bdb', undefined, '已经同时打开 ') + tp('common.remote_picture_open_count', limit, undefined, '{count} 个远程画面（RDP、RustDesk、VNC），本设备最多 ') +
    limit.toString() + t('common.remotepicturesessionlimitpol.adc3eb', undefined, ' 个。请先关闭一个再连接。');
}
