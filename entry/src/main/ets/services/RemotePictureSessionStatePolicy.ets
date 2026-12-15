/**
 * RemotePictureSessionStatePolicy.ets - reading a live picture session's native state.
 *
 * Native states: 0 disconnected, 1 connecting, 2 connected, 3 reconnecting,
 * 4 error, 5 authenticating. ERROR is always terminal. DISCONNECTED is
 * terminal except while the RustDesk continuity executor waits for the
 * network, which it publishes as DISCONNECTED with a WAITING_NETWORK message
 * and then reconnects on its own.
 */

export type RemotePictureSessionVerdict = 'live' | 'reconnecting' | 'ended';

export const REMOTE_CONTINUITY_WAITING_NETWORK: string = 'Continuity|event=WAITING_NETWORK';

export function remotePictureSessionVerdict(nativeState: number, message: string): RemotePictureSessionVerdict {
  if (nativeState === 4) { return 'ended'; }
  if (nativeState === 0) {
    return message.indexOf(REMOTE_CONTINUITY_WAITING_NETWORK) >= 0 ? 'reconnecting' : 'ended';
  }
  if (nativeState === 3 || nativeState === 5) { return 'reconnecting'; }
  return 'live';
}

/** A session found ended on a background or PiP restore is not shown as its last frame. */
export function remoteRestoreSessionEnded(nativeState: number, message: string): boolean {
  return remotePictureSessionVerdict(nativeState, message) === 'ended';
}

/**
 * Renderer rebinds after a restore are retried every 300 ms plus the restore's own cost. Fifteen tries is several
 * seconds of a live session that cannot show its picture; past that the page offers a reconnect.
 */
export const REMOTE_RENDER_RESTORE_RETRY_MAX: number = 15;

export function remoteRenderRetryExhausted(tries: number): boolean {
  return tries > REMOTE_RENDER_RESTORE_RETRY_MAX;
}
