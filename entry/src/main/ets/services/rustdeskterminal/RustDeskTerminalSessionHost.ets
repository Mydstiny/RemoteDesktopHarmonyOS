/**
 * The page-independent owner of ordinary RustDesk terminals (RDK-04, CONTRACT-03). A page hands its terminal to the
 * host and then only attaches as a view: when the page goes away without closing the terminal, the remote shell keeps
 * running and the host keeps its output (a bounded transcript); a page that comes back for the same host attaches
 * again and gets the current state and the whole kept history.
 *
 * The host has no UI. A
 * terminal handed on to the workspace or a retained window leaves the host (`release`). Every terminal belongs to the
 * account scope (owner and generation) it was opened in: any other scope closes it and drops its history, and the
 * sensitive-data barrier closes them all before an account change; locking the encrypted data closes the terminals
 * no page shows.
 *
 * Output is kept only in memory and never logged.
 */
import { RustDeskTerminalListener } from './RustDeskTerminalSession';
import { RustDeskTerminalState } from './RustDeskTerminalModel';
import { SshTerminalTranscriptStore } from '../SshTerminalTranscriptStore';
import { AccountSessionCoordinator } from '../AccountSessionCoordinator';

export const RUSTDESK_TERMINAL_HOST_TRANSCRIPT_BYTES: number = 64 * 1024;
/** Terminals kept per process; the oldest one no page shows is closed beyond this. */
export const RUSTDESK_TERMINAL_HOST_MAX: number = 8;

/** What the host needs of a terminal (RustDeskTerminalSession). */
export interface RustDeskTerminalHostedSession {
  replaceListener(listener: RustDeskTerminalListener): void;
  state(): RustDeskTerminalState;
  isLive(): boolean;
  close(): void;
}

/** The account scope a terminal was opened in. */
export interface RustDeskTerminalHostScope {
  ownerScopeId: string;
  generation: number;
}

/** Opens a new terminal for the attached page (its retry / new shell). False when nothing was started. */
export type RustDeskTerminalReopen = () => boolean;

/** A switching, locked or blocked account keeps no terminal; signed-in, offline and device-local scopes do. */
export function rustDeskTerminalHostScopeOpen(sessionState: string): boolean {
  return sessionState !== 'switching' && sessionState !== 'locked' && sessionState !== 'blocked';
}

class HostedTerminal {
  session: RustDeskTerminalHostedSession;
  readonly scope: RustDeskTerminalHostScope;
  view: RustDeskTerminalListener | null = null;
  /** The page (its view token) that shows the terminal; 0 when none. */
  viewer: number = 0;
  reopen: RustDeskTerminalReopen | null = null;
  fanOut: RustDeskTerminalListener | null = null;
  touched: number;

  constructor(session: RustDeskTerminalHostedSession, scope: RustDeskTerminalHostScope, touched: number) {
    this.session = session;
    this.scope = scope;
    this.touched = touched;
  }
}

export class RustDeskTerminalSessionHost {
  private static instance: RustDeskTerminalSessionHost | null = null;
  private readonly terminals: Map<string, HostedTerminal> = new Map<string, HostedTerminal>();
  private readonly transcript: SshTerminalTranscriptStore =
    new SshTerminalTranscriptStore(RUSTDESK_TERMINAL_HOST_TRANSCRIPT_BYTES);
  private currentScope: () => RustDeskTerminalHostScope;
  private clock: number = 0;
  private nextViewer: number = 1;

  constructor(currentScope: () => RustDeskTerminalHostScope) {
    this.currentScope = currentScope;
  }

  static getInstance(): RustDeskTerminalSessionHost {
    if (RustDeskTerminalSessionHost.instance === null) {
      const coordinator: AccountSessionCoordinator = AccountSessionCoordinator.getInstance();
      const host: RustDeskTerminalSessionHost = new RustDeskTerminalSessionHost((): RustDeskTerminalHostScope => {
        const scope = coordinator.currentScope();
        const current: RustDeskTerminalHostScope = {
          ownerScopeId: rustDeskTerminalHostScopeOpen(scope.sessionState) ? scope.ownerScopeId : '',
          generation: scope.generation
        };
        return current;
      });
      coordinator.onChange((): void => { host.closeOutOfScope(); });
      RustDeskTerminalSessionHost.instance = host;
    }
    return RustDeskTerminalSessionHost.instance;
  }

  /** A token for one page; the host tells its pages apart by it. */
  newViewer(): number {
    return this.nextViewer++;
  }

  private scopeCurrent(scope: RustDeskTerminalHostScope): boolean {
    const now: RustDeskTerminalHostScope = this.currentScope();
    return scope.ownerScopeId !== '' && now.ownerScopeId.trim() === scope.ownerScopeId &&
      now.generation === scope.generation;
  }

  /**
   * Takes over `session` for `hostId`, opened in `scope`, and attaches `view` to it. An earlier terminal of the
   * same host that no page shows is closed, and the history starts again. False (nothing taken over, the page keeps
   * its terminal itself) when the scope is not current or another page shows a live terminal of this host.
   */
  adopt(hostId: string, scope: RustDeskTerminalHostScope, session: RustDeskTerminalHostedSession,
    view: RustDeskTerminalListener, viewer: number, reopen: RustDeskTerminalReopen | null = null): boolean {
    const key: string = hostId.trim();
    if (key.length === 0 || !this.scopeCurrent(scope)) { return false; }
    const previous: HostedTerminal | undefined = this.terminals.get(key);
    // Another page still shows a live terminal of this host: that one stays, this one stays with its page.
    if (previous !== undefined && previous.session !== session && previous.view !== null &&
      previous.viewer !== viewer && previous.session.isLive()) {
      return false;
    }
    if (previous !== undefined && previous.session !== session) { this.drop(key, true); }
    this.transcript.clear(key);
    const entry: HostedTerminal = new HostedTerminal(session, scope, ++this.clock);
    entry.view = view;
    entry.viewer = viewer;
    entry.reopen = reopen;
    this.terminals.set(key, entry);
    const fanOut: RustDeskTerminalListener = {
      onState: (state: RustDeskTerminalState): void => {
        if (this.terminals.get(key) !== entry) { return; }
        entry.view?.onState(state);
        if (entry.view === null && !entry.session.isLive()) { this.drop(key, false); }
      },
      onOutput: (text: string): void => {
        if (this.terminals.get(key) !== entry) { return; }
        this.transcript.append(key, text);
        entry.view?.onOutput(text);
      }
    };
    entry.fanOut = fanOut;
    session.replaceListener(fanOut);
    this.trim();
    return true;
  }

  /**
   * A hand-off that took the terminal's listener and then did not happen: the host listens again. False when the
   * host does not keep this terminal.
   */
  reclaim(hostId: string, session: RustDeskTerminalHostedSession): boolean {
    const entry: HostedTerminal | undefined = this.terminals.get(hostId.trim());
    if (entry === undefined || entry.session !== session || entry.fanOut === null) { return false; }
    session.replaceListener(entry.fanOut);
    return true;
  }

  /**
   * A page for `hostId` attaches as the view of the kept terminal: it gets the current state and, with `replay`, the
   * kept history first. Returns the terminal, or null when none is kept for this host in the current scope (a kept
   * one of another scope is closed).
   */
  attach(hostId: string, view: RustDeskTerminalListener, viewer: number, reopen: RustDeskTerminalReopen | null = null,
    replay: boolean = true): RustDeskTerminalHostedSession | null {
    const key: string = hostId.trim();
    const entry: HostedTerminal | undefined = this.terminals.get(key);
    if (entry === undefined) { return null; }
    if (!this.scopeCurrent(entry.scope) || !entry.session.isLive()) {
      this.drop(key, true);
      return null;
    }
    entry.view = view;
    entry.viewer = viewer;
    entry.reopen = reopen;
    entry.touched = ++this.clock;
    view.onState(entry.session.state());
    if (replay) {
      const history: string = this.transcript.snapshot(key);
      if (history.length > 0) { view.onOutput(history); }
    }
    return entry.session;
  }

  /**
   * The page goes away: the terminal stays open and its output is still kept. A terminal that has already ended is
   * forgotten with its history.
   */
  detach(hostId: string, view: RustDeskTerminalListener | null = null): void {
    const key: string = hostId.trim();
    const entry: HostedTerminal | undefined = this.terminals.get(key);
    if (entry === undefined || (view !== null && entry.view !== view)) { return; }
    entry.view = null;
    entry.viewer = 0;
    entry.reopen = null;
    if (!entry.session.isLive() || !this.scopeCurrent(entry.scope)) { this.drop(key, true); }
  }

  /** Ends the terminal of `hostId` and forgets its history. */
  close(hostId: string): void {
    this.drop(hostId.trim(), true);
  }

  /**
   * A new shell for the attached page: the old terminal is closed and the page's opener starts the new one, which
   * the page adopts with a fresh history (as it shows a clean screen). False when no page is attached or the opener
   * started nothing.
   */
  retry(hostId: string): boolean {
    const key: string = hostId.trim();
    const entry: HostedTerminal | undefined = this.terminals.get(key);
    if (entry === undefined || entry.reopen === null || entry.view === null || !this.scopeCurrent(entry.scope)) {
      return false;
    }
    const reopen: RustDeskTerminalReopen = entry.reopen;
    if (entry.session.isLive()) { entry.session.close(); }
    return reopen();
  }

  /**
   * The terminal leaves the host without being closed (handed to the background workspace or a retained window,
   * which own it from now on). The history goes with the page that hands it on.
   */
  release(hostId: string, session: RustDeskTerminalHostedSession): void {
    const key: string = hostId.trim();
    const entry: HostedTerminal | undefined = this.terminals.get(key);
    if (entry === undefined || entry.session !== session) { return; }
    this.terminals.delete(key);
    this.transcript.clear(key);
  }

  /**
   * The page closed `session` itself: the host forgets it and its history, and the attached page keeps receiving
   * its last events directly.
   */
  forget(hostId: string, session: RustDeskTerminalHostedSession | null): void {
    const key: string = hostId.trim();
    const entry: HostedTerminal | undefined = this.terminals.get(key);
    if (session === null || entry === undefined || entry.session !== session) { return; }
    this.drop(key, false);
  }

  /** The kept terminal of `hostId` in the current scope, if any. */
  hosted(hostId: string): RustDeskTerminalHostedSession | null {
    const entry: HostedTerminal | undefined = this.terminals.get(hostId.trim());
    return entry !== undefined && this.scopeCurrent(entry.scope) ? entry.session : null;
  }

  /** Whether a page shows the terminal of `hostId`. */
  attached(hostId: string): boolean {
    const entry: HostedTerminal | undefined = this.terminals.get(hostId.trim());
    return entry !== undefined && entry.view !== null;
  }

  count(): number {
    return this.terminals.size;
  }

  /** Account change: every terminal closes and all history goes. Returns how many were closed. */
  closeAll(): number {
    const keys: string[] = Array.from(this.terminals.keys());
    for (let i = 0; i < keys.length; i++) { this.drop(keys[i], true); }
    this.transcript.clearAll();
    return keys.length;
  }

  /** Encrypted data locked: the terminals no page shows close and their history goes. */
  closeDetached(): number {
    const keys: string[] = [];
    this.terminals.forEach((entry: HostedTerminal, key: string): void => {
      if (entry.view === null) { keys.push(key); }
    });
    for (let i = 0; i < keys.length; i++) { this.drop(keys[i], true); }
    return keys.length;
  }

  /** A scope change seen by a listener: terminals of any other scope close. */
  closeOutOfScope(): number {
    const keys: string[] = [];
    this.terminals.forEach((entry: HostedTerminal, key: string): void => {
      if (!this.scopeCurrent(entry.scope)) { keys.push(key); }
    });
    for (let i = 0; i < keys.length; i++) { this.drop(keys[i], true); }
    return keys.length;
  }

  private trim(): void {
    while (this.terminals.size > RUSTDESK_TERMINAL_HOST_MAX) {
      let oldest: string = '';
      let oldestAt: number = Number.MAX_SAFE_INTEGER;
      this.terminals.forEach((entry: HostedTerminal, key: string): void => {
        if (entry.view === null && entry.touched < oldestAt) { oldest = key; oldestAt = entry.touched; }
      });
      if (oldest === '') { return; }
      this.drop(oldest, true);
    }
  }

  private drop(key: string, closeSession: boolean): void {
    const entry: HostedTerminal | undefined = this.terminals.get(key);
    this.terminals.delete(key);
    this.transcript.clear(key);
    if (entry === undefined) { return; }
    const view: RustDeskTerminalListener | null = entry.view;
    entry.view = null;
    entry.viewer = 0;
    entry.reopen = null;
    entry.fanOut = null;
    if (view !== null) {
      // An attached page keeps receiving this terminal's last events (its `ended`) directly.
      entry.session.replaceListener(view);
    }
    if (closeSession && entry.session.isLive()) {
      try { entry.session.close(); } catch (_error) { /* closing one must not stop the others */ }
    }
  }

  /** Test seam. */
  resetForTest(): void {
    this.terminals.clear();
    this.transcript.clearAll();
    this.clock = 0;
  }
}
