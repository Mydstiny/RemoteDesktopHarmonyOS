/**
 * Momentum after a two/three-finger touch scroll (RDP, RustDesk, VNC and Moonlight): the finger's release velocity
 * keeps scrolling for a moment and decays, as on a phone or laptop touchpad. A new touch stops it at once.
 * Velocities are local vp per millisecond on each axis.
 */

/** Release speed below this is a deliberate stop, not a flick. */
export const SCROLL_MOMENTUM_MIN_START_VP_PER_MS: number = 0.18;
/** Momentum ends once it is slower than this. */
export const SCROLL_MOMENTUM_STOP_VP_PER_MS: number = 0.015;
/** Fastest release speed carried over; a glitchy last sample cannot fling a page away. */
export const SCROLL_MOMENTUM_MAX_VP_PER_MS: number = 4;
/** Velocity kept per 16 ms frame (friction). */
export const SCROLL_MOMENTUM_DECAY_PER_FRAME: number = 0.95;
export const SCROLL_MOMENTUM_FRAME_MS: number = 16;
/** A pause this long before lifting means the finger had stopped: no momentum. */
export const SCROLL_MOMENTUM_RELEASE_STALE_MS: number = 110;
/** Weight of the newest sample in the release-velocity estimate. */
const VELOCITY_SMOOTHING: number = 0.35;

export interface ScrollVelocityTracker {
  vx: number;
  vy: number;
  lastAtMs: number;
}

export interface ScrollMomentumState {
  vx: number;
  vy: number;
  active: boolean;
}

export interface ScrollMomentumFrame {
  dx: number;
  dy: number;
  state: ScrollMomentumState;
}

function finite(value: number, fallback: number): number {
  return Number.isFinite(value) ? value : fallback;
}

function clampSpeed(value: number): number {
  return Math.max(-SCROLL_MOMENTUM_MAX_VP_PER_MS, Math.min(SCROLL_MOMENTUM_MAX_VP_PER_MS, value));
}

export function resetScrollVelocityTracker(): ScrollVelocityTracker {
  return { vx: 0, vy: 0, lastAtMs: 0 };
}

export function idleScrollMomentum(): ScrollMomentumState {
  return { vx: 0, vy: 0, active: false };
}

/** Feed one scroll sample (the distance the fingers moved since the previous sample). */
export function trackScrollVelocity(tracker: ScrollVelocityTracker, dx: number, dy: number,
  nowMs: number): ScrollVelocityTracker {
  const now: number = finite(nowMs, 0);
  const sx: number = finite(dx, 0);
  const sy: number = finite(dy, 0);
  if (tracker.lastAtMs <= 0 || now <= tracker.lastAtMs) {
    return { vx: tracker.vx, vy: tracker.vy, lastAtMs: now > 0 ? now : tracker.lastAtMs };
  }
  const dt: number = Math.max(4, now - tracker.lastAtMs);
  if (dt > SCROLL_MOMENTUM_RELEASE_STALE_MS) {
    return { vx: clampSpeed(sx / dt), vy: clampSpeed(sy / dt), lastAtMs: now };
  }
  return {
    vx: clampSpeed(tracker.vx + (sx / dt - tracker.vx) * VELOCITY_SMOOTHING),
    vy: clampSpeed(tracker.vy + (sy / dt - tracker.vy) * VELOCITY_SMOOTHING),
    lastAtMs: now
  };
}

/** The momentum a release at `nowMs` starts, or an idle state when the fingers had slowed or paused. */
export function startScrollMomentum(tracker: ScrollVelocityTracker, nowMs: number): ScrollMomentumState {
  const now: number = finite(nowMs, 0);
  if (tracker.lastAtMs <= 0 || now - tracker.lastAtMs > SCROLL_MOMENTUM_RELEASE_STALE_MS) {
    return idleScrollMomentum();
  }
  const speed: number = Math.hypot(tracker.vx, tracker.vy);
  if (!Number.isFinite(speed) || speed < SCROLL_MOMENTUM_MIN_START_VP_PER_MS) {
    return idleScrollMomentum();
  }
  return { vx: tracker.vx, vy: tracker.vy, active: true };
}

/** One animation frame of `elapsedMs`: the distance to scroll now and the decayed state. */
export function advanceScrollMomentum(state: ScrollMomentumState, elapsedMs: number): ScrollMomentumFrame {
  if (!state.active) {
    return { dx: 0, dy: 0, state: idleScrollMomentum() };
  }
  const elapsed: number = Math.max(1, Math.min(64, finite(elapsedMs, SCROLL_MOMENTUM_FRAME_MS)));
  const decay: number = Math.pow(SCROLL_MOMENTUM_DECAY_PER_FRAME, elapsed / SCROLL_MOMENTUM_FRAME_MS);
  const vx: number = state.vx * decay;
  const vy: number = state.vy * decay;
  const dx: number = (state.vx + vx) / 2 * elapsed;
  const dy: number = (state.vy + vy) / 2 * elapsed;
  const active: boolean = Math.hypot(vx, vy) >= SCROLL_MOMENTUM_STOP_VP_PER_MS;
  return { dx, dy, state: active ? { vx, vy, active: true } : idleScrollMomentum() };
}
