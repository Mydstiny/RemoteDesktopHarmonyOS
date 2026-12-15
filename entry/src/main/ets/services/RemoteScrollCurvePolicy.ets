/**
 * RemoteScrollCurvePolicy.ets - the scroll curve for RDP, RustDesk and VNC, on top of the linear policy
 * (RemoteScrollPolicy): 线性 is one to one; 平滑 glides each mouse-wheel notch instead of jumping; 加速 also scrolls
 * farther the faster the motion, on a continuous curve, so speeding up never produces a visible step.
 */
import { RemoteScrollWire, remoteScrollWireStep } from './RemoteScrollPolicy';
import { t } from './i18n/I18nService';

export type RemoteScrollCurve = 'linear' | 'smooth' | 'accelerated';

export const REMOTE_SCROLL_CURVE_KEY: string = 'remoteScrollCurve';
export const REMOTE_SCROLL_ACCELERATION_KEY: string = 'remoteScrollAcceleration';
export const REMOTE_SCROLL_CURVE_DEFAULT: RemoteScrollCurve = 'linear';
/** 加速强度: 100 reaches four times the distance at full speed, 50 two and a half times. */
export const REMOTE_SCROLL_ACCELERATION_DEFAULT: number = 50;
export const REMOTE_SCROLL_ACCELERATION_MIN: number = 10;
export const REMOTE_SCROLL_ACCELERATION_MAX: number = 100;
/** The strongest gain at 100: the curve's top is this many times the linear distance. */
const MAX_GAIN_AT_FULL_STRENGTH: number = 4;
/** Below this speed the curve is exactly linear, so slow, careful scrolling stays precise. */
const CURVE_LINEAR_BELOW_VP_PER_MS: number = 0.15;
const CURVE_FULL_GAIN_AT_VP_PER_MS: number = 1.6;
/** One mouse notch counts as this much finger travel, the touchpad calibration: the curve treats both alike. */
export const REMOTE_SCROLL_VP_PER_NOTCH: number = 12;
/** Glide time constant: a notch is about 90% delivered after 100 ms and later notches simply add to it. */
const GLIDE_TIME_CONSTANT_MS: number = 45;
export const REMOTE_SCROLL_GLIDE_FRAME_MS: number = 16;

export interface RemoteScrollGlideFrame {
  /** Units to send now. */
  emit: number;
  remaining: number;
}

export function normalizeRemoteScrollCurve(value: string): RemoteScrollCurve {
  return value === 'smooth' || value === 'accelerated' ? value : REMOTE_SCROLL_CURVE_DEFAULT;
}

export function normalizeRemoteScrollAcceleration(value: number): number {
  if (!Number.isFinite(value) || value <= 0) { return REMOTE_SCROLL_ACCELERATION_DEFAULT; }
  return Math.max(REMOTE_SCROLL_ACCELERATION_MIN, Math.min(REMOTE_SCROLL_ACCELERATION_MAX, Math.round(value)));
}

export function remoteScrollCurveLabel(curve: string): string {
  const normalized: RemoteScrollCurve = normalizeRemoteScrollCurve(curve);
  if (normalized === 'smooth') { return t('common.remotescrollcurvepolicy.ab2222', undefined, '平滑'); }
  return normalized === 'accelerated' ? t('common.remotescrollcurvepolicy.1580a7', undefined, '加速') : t('common.remotescrollcurvepolicy.ef7eed', undefined, '线性');
}

export function remoteScrollCurveDescription(curve: string): string {
  const normalized: RemoteScrollCurve = normalizeRemoteScrollCurve(curve);
  if (normalized === 'smooth') { return t('common.remotescrollcurvepolicy.674db2', undefined, '滚动比例不变，鼠标滚轮每一格在约 0.1 秒内滑完，不再一跳一跳。'); }
  if (normalized === 'accelerated') { return t('common.remotescrollcurvepolicy.9ceec1', undefined, '慢慢滚时和线性一样精确，滚得越快走得越远，同时有平滑效果。'); }
  return t('common.remotescrollcurvepolicy.f1f948', undefined, '手指或滚轮走多少，远端就滚多少，每一格立刻发送。');
}

/** How much farther this motion goes. Exactly 1 for 线性 and 平滑, and for 加速 while the motion is slow. */
export function remoteScrollCurveGain(curve: string, accelerationPercent: number, speedVpPerMs: number): number {
  if (normalizeRemoteScrollCurve(curve) !== 'accelerated' || !Number.isFinite(speedVpPerMs)) { return 1; }
  const t: number = Math.max(0, Math.min(1, (Math.abs(speedVpPerMs) - CURVE_LINEAR_BELOW_VP_PER_MS) /
    (CURVE_FULL_GAIN_AT_VP_PER_MS - CURVE_LINEAR_BELOW_VP_PER_MS)));
  const strength: number = normalizeRemoteScrollAcceleration(accelerationPercent) / 100;
  // smoothstep: no corner where the curve starts or tops out.
  return 1 + (MAX_GAIN_AT_FULL_STRENGTH - 1) * strength * t * t * (3 - 2 * t);
}

/** Whole notches cannot glide, so RustDesk's notch wire stays as it is. */
export function remoteScrollCurveGlides(curve: string, wire: RemoteScrollWire): boolean {
  return normalizeRemoteScrollCurve(curve) !== 'linear' && wire !== 'notches';
}

/** One glide frame: an exponential approach, ending exactly on the target once less than one wire step is left. */
export function advanceRemoteScrollGlide(remaining: number, elapsedMs: number,
  wire: RemoteScrollWire): RemoteScrollGlideFrame {
  if (!Number.isFinite(remaining) || remaining === 0) { return { emit: 0, remaining: 0 }; }
  const elapsed: number = Number.isFinite(elapsedMs) ? Math.max(1, Math.min(64, elapsedMs)) : REMOTE_SCROLL_GLIDE_FRAME_MS;
  const emit: number = remaining * (1 - Math.exp(-elapsed / GLIDE_TIME_CONSTANT_MS));
  const left: number = remaining - emit;
  if (Math.abs(left) < remoteScrollWireStep(wire)) { return { emit: remaining, remaining: 0 }; }
  return { emit, remaining: left };
}
