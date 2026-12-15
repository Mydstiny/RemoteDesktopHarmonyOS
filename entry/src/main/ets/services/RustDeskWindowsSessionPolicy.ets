import { t } from './i18n/I18nService';
/**
 * A Windows RustDesk service with RDP session sharing lists its interactive sessions in PeerInfo and sends no picture
 * until the client answers. Choosing the session it already runs in starts the stream; choosing another one restarts
 * the service in that session and closes this connection, so the next connection lands there.
 */

export interface RustDeskWindowsSession {
  sid: number;
  name: string;
}

export interface RustDeskWindowsSessionList {
  currentSid: number;
  sessions: RustDeskWindowsSession[];
}

export type RustDeskWindowsSessionAction = 'none' | 'confirm_current' | 'ask';

/** The dialog holds six buttons at most, and one of them is 「取消」. */
export const RUSTDESK_WINDOWS_SESSION_MAX_OPTIONS: number = 5;

/** A question nobody answers ends the connection instead of holding it for ever. */
export const RUSTDESK_WINDOWS_SESSION_ASK_TIMEOUT_MS: number = 300000;

/** How the question was answered: code of the rustdesk_windows_session diagnostic event. */
export const RUSTDESK_WINDOWS_SESSION_AUTO_CONFIRMED: number = 1;
export const RUSTDESK_WINDOWS_SESSION_USER_CONFIRMED: number = 2;
export const RUSTDESK_WINDOWS_SESSION_USER_SWITCHED: number = 3;
export const RUSTDESK_WINDOWS_SESSION_USER_CANCELLED: number = 4;
export const RUSTDESK_WINDOWS_SESSION_ASK_TIMED_OUT: number = 5;

/** Progress of the question during one first-frame wait. */
export class RustDeskWindowsSessionChoice {
  public asking: boolean = false;
  public askStartedAtMs: number = 0;
  public answered: boolean = false;
  public switching: boolean = false;
  public cancelled: boolean = false;
  /** The wait saw a picture: an answer that arrives now has nothing left to decide. */
  public ended: boolean = false;
}

/** The title for a connection that ended by the user's choice, empty for anything else. */
export function rustDeskWindowsSessionEndTitle(message: string): string {
  if (message.indexOf('E-RUSTDESK-WINDOWS-SESSION-SWITCH') >= 0) {
    return t('rustdesk.rustdeskwindowssessionpolicy.0d391a', undefined, '已切换 Windows 会话');
  }
  if (message.indexOf('E-RUSTDESK-WINDOWS-SESSION-CANCELLED') >= 0) {
    return t('rustdesk.rustdeskwindowssessionpolicy.88fe64', undefined, '已取消连接');
  }
  return '';
}

function parseSid(text: string): number {
  return /^\d+$/.test(text) ? parseInt(text, 10) : -1;
}

/** Reads the native text: the current sid, then one `sid<TAB>name` line per session. Bad lines are left out. */
export function parseRustDeskWindowsSessions(text: string): RustDeskWindowsSessionList {
  const lines: string[] = text.split('\n');
  const sessions: RustDeskWindowsSession[] = [];
  for (let i: number = 1; i < lines.length; i++) {
    const tab: number = lines[i].indexOf('\t');
    const sid: number = tab > 0 ? parseSid(lines[i].substring(0, tab)) : -1;
    if (sid >= 0) {
      sessions.push({ sid: sid, name: lines[i].substring(tab + 1) });
    }
  }
  return { currentSid: parseSid(lines[0]), sessions: sessions };
}

/** As in the official client: a session already picked for this connection is confirmed without asking again. */
export function rustDeskWindowsSessionAction(list: RustDeskWindowsSessionList,
  preferredSid: number): RustDeskWindowsSessionAction {
  if (list.sessions.length === 0 || list.currentSid < 0) {
    return 'none';
  }
  return preferredSid === list.currentSid ? 'confirm_current' : 'ask';
}

/** The sessions to offer: the current one is always among them. */
export function rustDeskWindowsSessionOptions(list: RustDeskWindowsSessionList): RustDeskWindowsSession[] {
  const options: RustDeskWindowsSession[] = list.sessions.slice(0, RUSTDESK_WINDOWS_SESSION_MAX_OPTIONS);
  const current: RustDeskWindowsSession[] = list.sessions.filter(
    (session: RustDeskWindowsSession): boolean => session.sid === list.currentSid);
  if (current.length > 0 && !options.some(
    (session: RustDeskWindowsSession): boolean => session.sid === list.currentSid)) {
    options[options.length - 1] = current[0];
  }
  return options;
}

export function rustDeskWindowsSessionLabel(session: RustDeskWindowsSession, currentSid: number): string {
  const name: string = session.name.trim().length > 0 ? session.name.trim() : t('rustdesk.rustdeskwindowssessionpolicy.cd1e2c', undefined, '会话 ') + session.sid.toString();
  return session.sid === currentSid ? name + t('rustdesk.rustdeskwindowssessionpolicy.f6b458', undefined, '（当前）') : name;
}

/** A switch closes the connection, and the session page does not outlive it: the next connection reads the pick. */
const pendingSwitches: Map<string, number> = new Map<string, number>();

export function rememberRustDeskWindowsSessionSwitch(hostId: string, sid: number): void {
  pendingSwitches.set(hostId, sid);
}

export function takeRustDeskWindowsSessionSwitch(hostId: string): number {
  const sid: number | undefined = pendingSwitches.get(hostId);
  pendingSwitches.delete(hostId);
  return sid === undefined ? -1 : sid;
}
