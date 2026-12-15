import { t, tp } from '../i18n/I18nService';
/**
 * Background continuity of a native terminal (plan 4.6): a running terminal is a member `rdterm:<native session id>`
 * of the Ability's one continuous-task lane (SessionBackgroundCoordinator), like `ssh:<host>#<session>` is for an SSH
 * terminal. Pure rules; RustDeskTerminalBackgroundTaskService owns the members and the notification.
 */
export const RUSTDESK_TERMINAL_BACKGROUND_PREFIX: string = 'rdterm:';

/** The member key of one native session. '' for an id that is not a session. */
export function rustDeskTerminalBackgroundKey(sessionId: number): string {
  if (!Number.isSafeInteger(sessionId) || sessionId <= 0) { return ''; }
  return RUSTDESK_TERMINAL_BACKGROUND_PREFIX + sessionId.toString();
}

export type RustDeskTerminalBackgroundAction = 'none' | 'start' | 'stop';

/**
 * A closing page changes nothing (its teardown releases the member). A live terminal holds its member in front and
 * behind alike (2026-11-13): a member first asked for once the app is in the background can be refused, and then the
 * process is frozen with the terminal in it. Only a terminal that is no longer live releases what this page started.
 * `isBackground` stays in the signature for the callers' signal; it no longer changes the outcome.
 */
export function decideRustDeskTerminalBackgroundAction(isBackground: boolean, closing: boolean, liveSession: boolean,
  trackedByPage: boolean): RustDeskTerminalBackgroundAction {
  if (closing) { return 'none'; }
  if (liveSession) { return 'start'; }
  return trackedByPage ? 'stop' : 'none';
}

export const RUSTDESK_TERMINAL_NOTIFICATION_TITLE: string = 'RustDesk 终端保持连接';

export function rustDeskTerminalNotificationText(running: number, limited: number): string {
  if (running > 0 && limited > 0) { return tp('rustdesk.terminal_background_count_sep', running, undefined, '{count} 个终端在后台保持连接，') + limited.toString() + t('rustdesk.rustdeskterminalbackgroundpo.81a366', undefined, ' 个可能被系统回收'); }
  if (running > 0) { return tp('rustdesk.terminal_background_count', running, undefined, '{count} 个终端在后台保持连接'); }
  return limited.toString() + t('rustdesk.rustdeskterminalbackgroundpo.a3c4bb', undefined, ' 个终端可能被系统回收');
}
