/**
 * RDP on a phone held upright: the remote desktop takes the phone's own portrait size instead of showing a landscape
 * desktop scaled down. Pure rules only; the page owns the session, the window and the timers.
 */

/** 'fill' asks Windows for a portrait desktop; 'fit' keeps the landscape desktop scaled down. */
export type RdpPortraitFit = 'fill' | 'fit';

/** What the RDP row offers: the protocol's own direction, locked portrait, or the phone's rotation. */
export type RdpPortraitOrientationChoice = 'default' | 'portrait' | 'follow';

export interface RdpPortraitOptions {
  fit: RdpPortraitFit;
  followRotation: boolean;
}

export type RdpPortraitLayoutStep = 'none' | 'portrait' | 'restore';

export interface RdpPortraitLayoutState {
  /** Portrait is what the user has now: locked portrait, or following with the window upright. */
  portraitActive: boolean;
  /** The user wants the desktop to take the portrait size. */
  fill: boolean;
  /** The canvas is taller than wide. */
  surfacePortrait: boolean;
  /** This session's desktop is portrait, or about to be, because the app asked for it. */
  desktopPortrait: boolean;
  /** This session cannot change its desktop any more (refused, timed out, not offered by the server). */
  unavailable: boolean;
}

export interface RdpPortraitSize {
  width: number;
  height: number;
}

export type RdpPortraitOutcome = 'pending' | 'applied' | 'adjusted' | 'lost' | 'failed';

export const RDP_PORTRAIT_FIT_KEY: string = 'rdpPortraitDisplayFit';
export const RDP_PORTRAIT_FOLLOW_ROTATION_KEY: string = 'rdpPortraitFollowRotation';

/** A locked portrait turn settles as fast as a PC window; a hand-held turn waits out a turn back. */
export const RDP_PORTRAIT_SETTLE_MS: number = 500;
export const RDP_PORTRAIT_FOLLOW_SETTLE_MS: number = 1000;
/** Display Control refusals ('not_ready') before the session counts as unable; one try per watchdog tick (1.5 s). */
export const RDP_PORTRAIT_MAX_ATTEMPTS: number = 6;
/** Windows applications keep a usable layout from about this many effective pixels across. */
export const RDP_PORTRAIT_EFFECTIVE_WIDTH: number = 600;
export const RDP_PORTRAIT_MAX_AUTO_SCALE: number = 250;
/** A bar this thin is not worth making Windows lay its windows out again. */
export const RDP_PORTRAIT_SIZE_TOLERANCE_PX: number = 8;

export function defaultRdpPortraitOptions(): RdpPortraitOptions {
  return { fit: 'fill', followRotation: false };
}

/**
 * No stored choice: someone already using RDP in portrait keeps the scaled-down picture they know; everyone else gets
 * the portrait desktop once they turn the feature on.
 */
export function resolveRdpPortraitFit(stored: string, rdpPortraitEnabled: boolean): RdpPortraitFit {
  if (stored === 'fill' || stored === 'fit') { return stored; }
  return rdpPortraitEnabled ? 'fit' : 'fill';
}

/** A disabled row never keeps a hidden rotation choice. */
export function normalizeRdpPortraitOptions(options: RdpPortraitOptions, enabled: boolean): RdpPortraitOptions {
  return {
    fit: options.fit === 'fit' ? 'fit' : 'fill',
    followRotation: enabled && options.followRotation === true
  };
}

export function rdpPortraitOrientationChoice(mode: string, followRotation: boolean): RdpPortraitOrientationChoice {
  if (followRotation) { return 'follow'; }
  return mode === 'portrait' ? 'portrait' : 'default';
}

/** Portrait right now: the window decides while following, the stored mode otherwise. */
export function rdpPortraitActiveNow(following: boolean, modeActive: boolean, surfacePortrait: boolean): boolean {
  return following ? surfacePortrait : modeActive;
}

/**
 * What the session's desktop needs next. Leaving portrait waits for the window to turn, so a half-turned canvas is
 * never sent to Windows; staying upright with 'fit' puts the landscape desktop back at once.
 */
export function rdpPortraitLayoutStep(state: RdpPortraitLayoutState): RdpPortraitLayoutStep {
  if (state.unavailable) { return 'none'; }
  if (state.portraitActive && state.fill) {
    return state.surfacePortrait ? 'portrait' : 'none';
  }
  if (!state.desktopPortrait || (!state.portraitActive && state.surfacePortrait)) { return 'none'; }
  return 'restore';
}

/**
 * The portrait canvas a connection starts with, or null when it starts in landscape. A locked portrait session may
 * connect before its window has turned; the turned size corrects any difference afterwards.
 */
export function rdpPortraitConnectSize(portraitActive: boolean, fill: boolean, surfaceWidthPx: number,
  surfaceHeightPx: number): RdpPortraitSize | null {
  if (!portraitActive || !fill || !Number.isFinite(surfaceWidthPx) || !Number.isFinite(surfaceHeightPx) ||
    Math.min(surfaceWidthPx, surfaceHeightPx) < 200) {
    return null;
  }
  return { width: Math.min(surfaceWidthPx, surfaceHeightPx), height: Math.max(surfaceWidthPx, surfaceHeightPx) };
}

/** 自动 Windows scale for a portrait desktop: about 600 effective pixels across, in steps of 5. */
export function rdpPortraitAutoScale(widthPx: number): number {
  if (!Number.isFinite(widthPx) || widthPx <= 0) { return 100; }
  const scale: number = Math.floor(widthPx * 100 / RDP_PORTRAIT_EFFECTIVE_WIDTH / 5) * 5;
  return Math.max(100, Math.min(RDP_PORTRAIT_MAX_AUTO_SCALE, scale));
}

/** The desktop already has the size, give or take a bar too thin to matter. */
export function rdpPortraitSizeMatches(currentWidth: number, currentHeight: number, targetWidth: number,
  targetHeight: number): boolean {
  return Math.abs(currentWidth - targetWidth) <= RDP_PORTRAIT_SIZE_TOLERANCE_PX &&
    Math.abs(currentHeight - targetHeight) <= RDP_PORTRAIT_SIZE_TOLERANCE_PX;
}

/** Only these refusals can pass by themselves; anything else means this session cannot change its desktop. */
export function rdpPortraitRefusalMayPass(code: string, attempts: number): boolean {
  return (code === 'not_ready' || code === 'not_connected') && attempts < RDP_PORTRAIT_MAX_ATTEMPTS;
}

/** A session that could not resize may again once its Display Control channel is (back) up; a size refusal stays. */
export function rdpPortraitMayRecover(code: string, channelReady: boolean, channelDisabled: boolean): boolean {
  return channelReady && !channelDisabled && (code === 'not_ready' || code === 'not_connected' ||
    code === 'disabled' || code === 'apply_timeout' || code.indexOf('send_failed') === 0);
}

/**
 * Only a desktop that really has the wrong shape is worth a new connection: a portrait desktop that is merely a
 * camera cutout too tall, or one that never left landscape, is not.
 */
export function rdpPortraitReconnectWorthOffering(step: RdpPortraitLayoutStep, desktopPortrait: boolean): boolean {
  return (step === 'portrait' && !desktopPortrait) || (step === 'restore' && desktopPortrait);
}

/** Upright as the window is held: the canvas plus the room kept above it for the camera. */
export function rdpPortraitSurfaceUpright(canvasWidthPx: number, canvasHeightPx: number,
  topInsetPx: number): boolean {
  return canvasHeightPx + Math.max(0, topInsetPx) > canvasWidthPx;
}

/** How a request that was accepted ended, read from the native display state. */
export function rdpPortraitOutcome(disabled: boolean, pending: boolean, inFlight: boolean,
  lastResult: string): RdpPortraitOutcome {
  if (disabled || lastResult === 'server_caps_exceeded') { return 'failed'; }
  if (pending || inFlight || lastResult === 'queued' || lastResult === 'sent') { return 'pending'; }
  // The channel or the connection went away under the request; it is asked for again once there is one.
  if (lastResult === 'channel_disconnected' || lastResult === 'session_closed' || lastResult === 'not_negotiated' ||
    lastResult === 'cancelled') {
    return 'lost';
  }
  // Anything else ('server_adjusted', a resize of the server's own) is the server's choice and is not asked for again.
  return lastResult === 'applied' ? 'applied' : 'adjusted';
}

/** The height of the camera cutout above an upright canvas; 0 anywhere else. */
export function rdpPortraitTopInsetVp(portraitFill: boolean, surfacePortrait: boolean, cutoutTopVp: number): number {
  if (!portraitFill || !surfacePortrait || !Number.isFinite(cutoutTopVp) || cutoutTopVp <= 0) { return 0; }
  // Above 80 vp the window reported something other than a camera cutout.
  return cutoutTopVp > 80 ? 0 : Math.ceil(cutoutTopVp);
}
