/**
 * PC 会话窗口的“下次恢复窗口大小和位置”: what a manual disconnect asks, how two identical answers in a row fix the
 * choice, and which frame the next window of the host opens with. Pure; SessionWindowRestoreStore keeps the state.
 *
 * Decisions (2026-12-04): the title-bar × asks too; only remote-desktop windows (RDP, VNC, RustDesk); a fullscreen window reopens fullscreen; the host's own settings choose 询问 / 总是恢复 / 不恢复.
 */
import { WorkspaceFrame } from './SessionWindowFrame';

/** 'ask' asks on every manual disconnect; 'restore' and 'never' are fixed and ask nothing. */
export type SessionWindowRestoreMode = 'ask' | 'restore' | 'never';
export type SessionWindowRestoreChoice = 'restore' | 'never';

/** Two identical answers in a row fix the choice. */
export const SESSION_WINDOW_RESTORE_FIX_STREAK: number = 2;

export interface SessionWindowRestoreState {
  mode: SessionWindowRestoreMode;
  /** The last answer while asking; '' when nothing was answered since asking started. */
  lastChoice: SessionWindowRestoreChoice | '';
  /** How many times in a row `lastChoice` was given. */
  streak: number;
  /** The window to reopen with; null when there is none. */
  frame: WorkspaceFrame | null;
}

export function defaultSessionWindowRestoreState(): SessionWindowRestoreState {
  return { mode: 'ask', lastChoice: '', streak: 0, frame: null };
}

function finiteFraction(value: Object | undefined): number {
  return typeof value === 'number' && Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : -1;
}

/** A frame that can place a window: fractions of the display, a size of at least 5%. */
export function normalizeSessionWindowFrame(raw: Object | null | undefined): WorkspaceFrame | null {
  if (raw === null || raw === undefined || typeof raw !== 'object') { return null; }
  const values: Record<string, Object> = raw as Record<string, Object>;
  const fullscreen: boolean = values['fullscreen'] === true;
  const x: number = finiteFraction(values['x']);
  const y: number = finiteFraction(values['y']);
  const w: number = finiteFraction(values['w']);
  const h: number = finiteFraction(values['h']);
  if (x < 0 || y < 0 || w < 0.05 || h < 0.05) {
    return fullscreen ? { x: 0, y: 0, w: 1, h: 1, fullscreen: true } : null;
  }
  return { x, y, w, h, fullscreen };
}

function parseRestoreMode(value: Object | undefined): SessionWindowRestoreMode {
  if (value === 'restore') { return 'restore'; }
  if (value === 'never') { return 'never'; }
  return 'ask';
}

function parseRestoreChoice(value: Object | undefined): SessionWindowRestoreChoice | '' {
  if (value === 'restore') { return 'restore'; }
  if (value === 'never') { return 'never'; }
  return '';
}

export function parseSessionWindowRestoreState(raw: string): SessionWindowRestoreState {
  const fallback: SessionWindowRestoreState = defaultSessionWindowRestoreState();
  if (raw.length === 0) { return fallback; }
  try {
    const values = JSON.parse(raw) as Record<string, Object>;
    if (values === null || typeof values !== 'object' || values['schema'] !== 1) { return fallback; }
    const streak: Object | undefined = values['streak'];
    return {
      mode: parseRestoreMode(values['mode']),
      lastChoice: parseRestoreChoice(values['lastChoice']),
      streak: typeof streak === 'number' && Number.isFinite(streak) ? Math.max(0, Math.min(99, Math.floor(streak))) : 0,
      frame: normalizeSessionWindowFrame(values['frame'])
    };
  } catch (_error) {
    return fallback;
  }
}

export function encodeSessionWindowRestoreState(state: SessionWindowRestoreState, label: string = ''): string {
  const stored: Record<string, Object> = {
    'schema': 1, 'mode': state.mode, 'lastChoice': state.lastChoice, 'streak': state.streak
  };
  if (state.frame !== null) { stored['frame'] = state.frame; }
  if (label.length > 0) { stored['label'] = label.slice(0, 80); }
  return JSON.stringify(stored);
}

/** A manual disconnect asks only while the host has not fixed its choice. */
export function sessionWindowRestoreAsks(state: SessionWindowRestoreState): boolean {
  return state.mode === 'ask';
}

/**
 * The user answered the question at a manual disconnect. 恢复 keeps `frame` for the next window; 不需要 forgets any
 * kept frame. The same answer twice in a row fixes the mode, so the question stops.
 */
export function answerSessionWindowRestore(state: SessionWindowRestoreState, choice: SessionWindowRestoreChoice,
  frame: WorkspaceFrame | null): SessionWindowRestoreState {
  const streak: number = state.lastChoice === choice ? state.streak + 1 : 1;
  return {
    mode: streak >= SESSION_WINDOW_RESTORE_FIX_STREAK ? choice : 'ask',
    lastChoice: choice,
    streak,
    frame: choice === 'restore' ? (normalizeSessionWindowFrame(frame) ?? state.frame) : null
  };
}

/** A manual disconnect of a host fixed on 总是恢复 keeps the window it closes with, without asking. */
export function rememberSessionWindowFrame(state: SessionWindowRestoreState,
  frame: WorkspaceFrame | null): SessionWindowRestoreState {
  if (state.mode !== 'restore') { return state; }
  const next: WorkspaceFrame | null = normalizeSessionWindowFrame(frame);
  return next === null ? state : { mode: state.mode, lastChoice: state.lastChoice, streak: state.streak, frame: next };
}

/**
 * The host's own settings chose a mode. Back to 询问 starts the two-in-a-row count again; 不恢复 forgets the frame;
 * 总是恢复 keeps a frame it already has (the next manual disconnect records one otherwise).
 */
export function setSessionWindowRestoreMode(state: SessionWindowRestoreState,
  mode: SessionWindowRestoreMode): SessionWindowRestoreState {
  if (mode === 'ask') { return { mode, lastChoice: '', streak: 0, frame: state.frame }; }
  if (mode === 'never') { return { mode, lastChoice: '', streak: 0, frame: null }; }
  return { mode, lastChoice: '', streak: 0, frame: state.frame };
}

/** The frame a new window of the host opens with: a kept frame unless the host never restores. */
export function sessionWindowRestoreFrame(state: SessionWindowRestoreState): WorkspaceFrame | null {
  return state.mode === 'never' ? null : state.frame;
}

/** The window rect (display pixels) as fractions of the display; fullscreen needs no rect. */
export function sessionWindowFrameFromRect(left: number, top: number, width: number, height: number,
  displayWidth: number, displayHeight: number, fullscreen: boolean): WorkspaceFrame | null {
  if (fullscreen) { return { x: 0, y: 0, w: 1, h: 1, fullscreen: true }; }
  if (!(displayWidth > 0) || !(displayHeight > 0) || !(width > 0) || !(height > 0)) { return null; }
  return normalizeSessionWindowFrame({
    x: left / displayWidth, y: top / displayHeight, w: width / displayWidth, h: height / displayHeight,
    fullscreen: false
  } as WorkspaceFrame);
}

/** Remote-desktop session windows only: not SSH terminals or Moonlight streams. */
export function sessionWindowRestoreCovers(protocol: string): boolean {
  return protocol === 'rdp' || protocol === 'vnc' || protocol === 'rustdesk';
}
