import { DiagnosticOutcome } from './DiagnosticCapturePolicy';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';

/**
 * Closed codes for session_window_launch, shown in the failure toast so a report can name the stage without a log.
 * Numbers only: a launch never records host, title or route parameters.
 */
export const SESSION_WINDOW_LAUNCH_OPENED: number = 0;
export const SESSION_WINDOW_LAUNCH_INVALID_REQUEST: number = 1;
export const SESSION_WINDOW_LAUNCH_AUTHORIZATION: number = 2;
export const SESSION_WINDOW_LAUNCH_HANDOFF_MISSING: number = 3;
export const SESSION_WINDOW_LAUNCH_RESERVE_REJECTED: number = 4;
/** count carries the system error code. */
export const SESSION_WINDOW_LAUNCH_START_REFUSED: number = 5;
/** count carries how far the window got: 1 no Ability, 2 Ability without its page, 3 page without a renderer. */
export const SESSION_WINDOW_LAUNCH_READY_TIMEOUT: number = 6;
export const SESSION_WINDOW_LAUNCH_BOOTSTRAP_FAILED: number = 7;
export const SESSION_WINDOW_LAUNCH_ROUTE_FAILED: number = 8;
export const SESSION_WINDOW_LAUNCH_PRESENTATION_LOST: number = 9;
export const SESSION_WINDOW_LAUNCH_RELEASED: number = 10;
export const SESSION_WINDOW_LAUNCH_OTHER_ROLLBACK: number = 11;

export function sessionWindowRollbackLaunchCode(reason: string): number {
  if (reason === 'bootstrap-load-failed') { return SESSION_WINDOW_LAUNCH_BOOTSTRAP_FAILED; }
  if (reason === 'target-route-load-failed') { return SESSION_WINDOW_LAUNCH_ROUTE_FAILED; }
  if (reason === 'presentation-lost-before-ready') { return SESSION_WINDOW_LAUNCH_PRESENTATION_LOST; }
  if (reason === 'target-released-before-ready') { return SESSION_WINDOW_LAUNCH_RELEASED; }
  return SESSION_WINDOW_LAUNCH_OTHER_ROLLBACK;
}

export function sessionWindowReadyProgress(state: string): number {
  if (state === 'pending') { return 1; }
  if (state === 'active') { return 2; }
  return state === 'page_ready' ? 3 : 0;
}

export function recordSessionWindowLaunch(outcome: DiagnosticOutcome, code: number, durationMs: number,
  count: number = 0): void {
  recordDiagnosticEvent('core.app', 'session_window_launch', outcome, 0, 0, code,
    Math.max(0, Math.round(durationMs)), count);
}
