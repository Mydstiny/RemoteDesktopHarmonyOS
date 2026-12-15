/**
 * Picture transitions for the GL remote surface (plan 2026-11-15-remote-frame-motion). The native renderer draws the
 * overlay; this file only decides when to ask for it and where the reveal starts. Pure data, no ArkUI.
 */

/** Local preference (RemoteDesktopAppPrefs); missing means on. */
export const REMOTE_FRAME_MOTION_ENABLED_KEY: string = 'remoteFrameMotionEnabled';
export const REMOTE_FRAME_MOTION_DEFAULT_ENABLED: boolean = true;

/** The first-frame reveal starts somewhere inside this band so the circle never begins at an edge. */
export const REMOTE_FRAME_MOTION_ORIGIN_MIN: number = 0.15;
export const REMOTE_FRAME_MOTION_ORIGIN_MAX: number = 0.85;

/** Numeric values of window.RectChangeReason (API 12+), kept here so the policy stays testable off-device. */
export const RECT_CHANGE_REASON_UNDEFINED: number = 0;
export const RECT_CHANGE_REASON_MAXIMIZE: number = 1;
export const RECT_CHANGE_REASON_RECOVER: number = 2;
export const RECT_CHANGE_REASON_MOVE: number = 3;
export const RECT_CHANGE_REASON_DRAG: number = 4;
export const RECT_CHANGE_REASON_DRAG_START: number = 5;
export const RECT_CHANGE_REASON_DRAG_END: number = 6;

/** A window change older than this no longer explains a resolution request. */
export const REMOTE_FRAME_MOTION_WINDOW_CHANGE_TTL_MS: number = 3000;

export type RemoteWindowChangeKind = 'none' | 'maximize' | 'recover' | 'drag' | 'other';

export interface RemoteFrameMotionOrigin {
  x: number;
  y: number;
}

export interface RemoteWindowRectLike {
  left: number;
  top: number;
  width: number;
  height: number;
}

/** What the page remembers about the last window rectangle change. */
export interface RemoteWindowChangeState {
  kind: RemoteWindowChangeKind;
  atMs: number;
  dragStart: RemoteWindowRectLike | null;
  origin: RemoteFrameMotionOrigin;
}

export function remoteWindowChangeIdle(): RemoteWindowChangeState {
  return { kind: 'none', atMs: 0, dragStart: null, origin: remoteFrameMotionCenter() };
}

export function remoteFrameMotionCenter(): RemoteFrameMotionOrigin {
  return { x: 0.5, y: 0.5 };
}

/** Maximize and restore grow from the window's top-right, where the caption buttons sit. */
export function remoteFrameMotionCaptionOrigin(): RemoteFrameMotionOrigin {
  return { x: 0.96, y: 0 };
}

function clampFraction(value: number): number {
  if (!Number.isFinite(value)) {
    return 0.5;
  }
  return Math.min(1, Math.max(0, value));
}

/** Maps two uniform samples in [0, 1) into the inner band. */
export function remoteFrameMotionRandomOrigin(sampleX: number, sampleY: number): RemoteFrameMotionOrigin {
  const span: number = REMOTE_FRAME_MOTION_ORIGIN_MAX - REMOTE_FRAME_MOTION_ORIGIN_MIN;
  return {
    x: REMOTE_FRAME_MOTION_ORIGIN_MIN + span * clampFraction(sampleX),
    y: REMOTE_FRAME_MOTION_ORIGIN_MIN + span * clampFraction(sampleY)
  };
}

export function remoteWindowChangeKind(reason: number): RemoteWindowChangeKind {
  if (reason === RECT_CHANGE_REASON_MAXIMIZE) {
    return 'maximize';
  }
  if (reason === RECT_CHANGE_REASON_RECOVER) {
    return 'recover';
  }
  if (reason === RECT_CHANGE_REASON_DRAG || reason === RECT_CHANGE_REASON_DRAG_START ||
    reason === RECT_CHANGE_REASON_DRAG_END) {
    return 'drag';
  }
  if (reason === RECT_CHANGE_REASON_MOVE) {
    return 'none';
  }
  return 'other';
}

function validRect(rect: RemoteWindowRectLike | null): boolean {
  return rect !== null && Number.isFinite(rect.left) && Number.isFinite(rect.top) &&
    Number.isFinite(rect.width) && Number.isFinite(rect.height) && rect.width > 0 && rect.height > 0;
}

/**
 * The reveal starts at the corner the user dragged: an edge that moved picks its side, an edge that stayed picks the
 * opposite one. Without a usable start rectangle the bottom-right corner is used.
 */
export function remoteFrameMotionDragOrigin(start: RemoteWindowRectLike | null,
  end: RemoteWindowRectLike | null): RemoteFrameMotionOrigin {
  if (start === null || end === null || !validRect(start) || !validRect(end)) {
    return { x: 1, y: 1 };
  }
  const leftMoved: boolean = Math.abs(end.left - start.left) >= 1;
  const rightMoved: boolean = Math.abs((end.left + end.width) - (start.left + start.width)) >= 1;
  const topMoved: boolean = Math.abs(end.top - start.top) >= 1;
  const bottomMoved: boolean = Math.abs((end.top + end.height) - (start.top + start.height)) >= 1;
  const x: number = leftMoved && !rightMoved ? 0 : (rightMoved && !leftMoved ? 1 : (leftMoved ? 0.5 : 1));
  const y: number = topMoved && !bottomMoved ? 0 : (bottomMoved && !topMoved ? 1 : (topMoved ? 0.5 : 1));
  return { x: x, y: y };
}

/** Folds one windowRectChange event into the remembered state. */
export function remoteWindowChangeReduce(state: RemoteWindowChangeState, reason: number,
  rect: RemoteWindowRectLike | null, nowMs: number): RemoteWindowChangeState {
  const kind: RemoteWindowChangeKind = remoteWindowChangeKind(reason);
  if (kind === 'none') {
    return state;
  }
  if (kind === 'maximize' || kind === 'recover') {
    return { kind: kind, atMs: nowMs, dragStart: null, origin: remoteFrameMotionCaptionOrigin() };
  }
  if (kind === 'drag') {
    const start: RemoteWindowRectLike | null = reason === RECT_CHANGE_REASON_DRAG_START ?
      (rect !== null && validRect(rect) ? { left: rect.left, top: rect.top, width: rect.width, height: rect.height } :
        null) : state.dragStart;
    return { kind: 'drag', atMs: nowMs, dragStart: start, origin: remoteFrameMotionDragOrigin(start, rect) };
  }
  return { kind: 'other', atMs: nowMs, dragStart: null, origin: remoteFrameMotionCenter() };
}

/** Where a resolution reveal should start, given the last window change. */
export function remoteFrameMotionResolutionOrigin(state: RemoteWindowChangeState,
  nowMs: number): RemoteFrameMotionOrigin {
  if (state.kind === 'none' || state.kind === 'other' || !(nowMs - state.atMs >= 0) ||
    nowMs - state.atMs > REMOTE_FRAME_MOTION_WINDOW_CHANGE_TTL_MS) {
    return remoteFrameMotionCenter();
  }
  return { x: clampFraction(state.origin.x), y: clampFraction(state.origin.y) };
}

/** Maximize and restore land in one step, so the page may ask for the new resolution without the usual settle. */
export function remoteFrameMotionSkipsSettle(state: RemoteWindowChangeState, nowMs: number): boolean {
  return (state.kind === 'maximize' || state.kind === 'recover') && nowMs - state.atMs >= 0 &&
    nowMs - state.atMs <= REMOTE_FRAME_MOTION_WINDOW_CHANGE_TTL_MS;
}

/** A resolution reveal is armed only for a real size change. */
export function remoteFrameMotionResolutionChanges(currentWidth: number, currentHeight: number,
  requestedWidth: number, requestedHeight: number): boolean {
  if (!Number.isFinite(requestedWidth) || !Number.isFinite(requestedHeight) ||
    requestedWidth <= 0 || requestedHeight <= 0) {
    return false;
  }
  if (!Number.isFinite(currentWidth) || !Number.isFinite(currentHeight) || currentWidth <= 0 || currentHeight <= 0) {
    return false;
  }
  return Math.round(currentWidth) !== Math.round(requestedWidth) ||
    Math.round(currentHeight) !== Math.round(requestedHeight);
}

/** Only a fresh connect reveals; reconnects, restores and picture-in-picture keep the picture as it is. */
export function remoteFrameMotionHoldsFirstFrame(enabled: boolean, freshConnect: boolean,
  pictureInPicture: boolean): boolean {
  return enabled && freshConnect && !pictureInPicture;
}

/** The settle used instead of the normal one right after a maximize or restore. */
export const REMOTE_FRAME_MOTION_FAST_SETTLE_MS: number = 120;

export function remoteFrameMotionSettleMs(state: RemoteWindowChangeState, nowMs: number, normalMs: number): number {
  return remoteFrameMotionSkipsSettle(state, nowMs) ? Math.min(normalMs, REMOTE_FRAME_MOTION_FAST_SETTLE_MS) :
    normalMs;
}

/** After connect a phone may turn to landscape: wait at most this long for the canvas to turn before revealing. */
export const REMOTE_FRAME_MOTION_ROTATION_WAIT_MS: number = 1500;
/** The system rotation animation keeps running about this long after the canvas reports its new size. */
export const REMOTE_FRAME_MOTION_ROTATION_SETTLE_MS: number = 350;
/** A phone connect that never reaches its orientation step reveals after this long anyway. */
export const REMOTE_FRAME_MOTION_REVEAL_FALLBACK_MS: number = 2500;
