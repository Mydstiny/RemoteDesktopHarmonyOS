/** The times and places of the app's way in; no ArkUI here, so host tests read it as it is. */

/** A light runs along RD. */
export const VEIL_LIGHT_MS: number = 560;
/** A blurred picture of the page has come in over it. */
export const VEIL_SOFT_MS: number = 170;
/** A page goes out of focus, to mist. */
export const VEIL_FOG_MS: number = 420;
/** The mist clears off the next page. */
export const VEIL_CLEAR_MS: number = 560;
/** The vapour over it, opening outward. */
export const VEIL_PUFF_MS: number = 1000;
/** After this nothing of the veil is left to see. */
export const VEIL_GONE_MS: number = 1050;
export const VEIL_REDUCED_MS: number = 150;
/** The next page is taking its time: RD appears in the mist. */
export const VEIL_MARK_DELAY_MS: number = 900;
/** Longer than the silent sign-in may take (SILENT_LOGIN_TIMEOUT_MS) and a page after it. */
export const VEIL_LIMIT_MS: number = 14000;
/** A frozen page is this far out of focus before it may clear. */
const VEIL_LEAST_MS: number = 320;

/** How long a frozen page that has stood for `stoodMs` still waits before it clears. */
export function veilLeaveWaitMs(stoodMs: number): number {
  return Math.max(0, VEIL_LEAST_MS - Math.max(0, stoodMs));
}

/** Login's wave: how long the page leans in (the sign-in itself was the wait), and how long the ring has to itself. */
export const SIGN_IN_GATHER_MS: number = 600;
export const SIGN_IN_WAVE_MS: number = 1000;

/** A puff of vapour: where (share of the view), how big (of its longer side), how far it drifts, how strong. */
export interface StartupPuff {
  x: number;
  y: number;
  size: number;
  driftX: number;
  driftY: number;
  strength: number;
}

export const STARTUP_PUFFS: StartupPuff[] = [
  { x: 0.18, y: 0.22, size: 0.75, driftX: -0.16, driftY: -0.14, strength: 0.6 },
  { x: 0.82, y: 0.16, size: 0.62, driftX: 0.17, driftY: -0.16, strength: 0.5 },
  { x: 0.5, y: 0.44, size: 0.9, driftX: 0.02, driftY: -0.09, strength: 0.55 },
  { x: 0.1, y: 0.7, size: 0.7, driftX: -0.2, driftY: 0.02, strength: 0.5 },
  { x: 0.9, y: 0.62, size: 0.78, driftX: 0.2, driftY: -0.02, strength: 0.6 },
  { x: 0.42, y: 0.9, size: 0.66, driftX: -0.05, driftY: 0.1, strength: 0.45 },
  { x: 0.72, y: 0.34, size: 0.5, driftX: 0.12, driftY: -0.12, strength: 0.4 }
];

/** The sky of the cold start, out of focus already. */
export function startupLaunchSkyRawfile(dark: boolean, landscape: boolean): string {
  return `startup/launch_sky_${dark ? 'dark' : 'light'}_${landscape ? 'landscape' : 'portrait'}.jpg`;
}

/** How far the sky's third colour field turns either way. */
export const SKY_FLOW_TURN_DEG: number = 6;
/** The furthest any of them is moved off its place, and a little more. */
const SKY_FLOW_MOVE: number = 64;

export interface SkyFlowRoom {
  x: number;
  y: number;
}

/**
 * How far the colour fields reach past a view of `width` x `height` on each side: moved and turned, none of them may
 * show where it ends.
 */
export function skyFlowRoom(width: number, height: number): SkyFlowRoom {
  const turn: number = Math.sin(SKY_FLOW_TURN_DEG * Math.PI / 180);
  return { x: height / 2 * turn + SKY_FLOW_MOVE, y: width / 2 * turn + SKY_FLOW_MOVE };
}
