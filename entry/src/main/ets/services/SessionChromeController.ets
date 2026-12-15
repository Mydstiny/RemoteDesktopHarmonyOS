import { RemoteSessionWindowCoordinator } from './RemoteSessionWindowCoordinator';
import {
  SESSION_CHROME_LEAVE_MS, SessionChromeForm, sessionChromeAtEdge, sessionChromeFormWithMode,
  sessionChromePanelTopFor
} from './SessionChromePolicy';
import {
  SessionWindowChromeMode, defaultSessionWindowChromeMode, sessionChromeButtonsBackdrop, sessionChromeFormForMode,
  sessionChromePinnedForMode
} from './SessionWindowChromeMode';
import { currentSessionEdgeDwellMs } from './SessionToolbarSettings';

/**
 * A session page's hold on its PC window's title bar: takes it for the session bar, follows fullscreen, and decides
 * when the fullscreen capsule is down. The page mirrors the fields into its own state from `onChange`.
 */
export class SessionChromeController {
  customTitle: boolean = false;
  fullscreen: boolean = false;
  shown: boolean = false;
  pinned: boolean = false;
  buttonsInset: number = 0;
  /** Bumped when the pointer reaches the top edge: the page's handle brightens from its resting grey. */
  handleWake: number = 0;
  /** What the host's window shows at its top, windowed and fullscreen. */
  mode: SessionWindowChromeMode = defaultSessionWindowChromeMode();
  private windowId: string = '';
  private barHovered: boolean = false;
  private atEdge: boolean = false;
  private edgeTimer: number = -1;
  private hideTimer: number = -1;
  private onChange: () => void;
  private panelOpen: () => boolean;

  /** `panelOpen`: one of the bar's own panels is up, so the fullscreen capsule stays down with it. */
  constructor(onChange: () => void, panelOpen: () => boolean) {
    this.onChange = onChange;
    this.panelOpen = panelOpen;
  }

  form(usesSessionBar: boolean): SessionChromeForm {
    return sessionChromeFormWithMode(usesSessionBar, this.customTitle, this.windowId.length > 0, this.customTitle,
      sessionChromeFormForMode(this.mode, this.fullscreen));
  }

  /** Vp a panel that hangs under the bar starts below the top of the page; 0 without the bar. */
  panelTop(): number {
    return sessionChromePanelTopFor(this.form(true));
  }

  /**
   * Takes the window's chrome as `mode` asks. Stays off, and the page on its old toolbar, when the window refuses.
   */
  enable(windowId: string, mode: SessionWindowChromeMode): void {
    if (this.customTitle || windowId.length === 0) { return; }
    const coordinator: RemoteSessionWindowCoordinator = RemoteSessionWindowCoordinator.getInstance();
    if (!coordinator.setChromeMode(windowId, mode)) { return; }
    this.windowId = windowId;
    this.mode = mode;
    this.customTitle = true;
    this.pinned = sessionChromePinnedForMode(mode, this.fullscreen);
    this.shown = false;
    coordinator.setChromeListener(windowId, (fullscreen: boolean): void => {
      if (fullscreen === this.fullscreen) { return; }
      this.fullscreen = fullscreen;
      this.pinned = sessionChromePinnedForMode(this.mode, fullscreen);
      this.clearTimers();
      this.shown = false;
      this.barHovered = false;
      this.atEdge = false;
      this.refreshButtons();
      // The system reports its buttons a moment after the window settles.
      setTimeout((): void => { this.refreshButtons(); }, 400);
    });
    this.refreshButtons();
  }

  /** A new mode on the open window: false when the window refused, which gives the chrome back to the system. */
  setMode(mode: SessionWindowChromeMode): boolean {
    this.mode = mode;
    if (!this.customTitle) { return false; }
    if (!RemoteSessionWindowCoordinator.getInstance().setChromeMode(this.windowId, mode)) {
      this.disable();
      return false;
    }
    this.clearTimers();
    this.shown = false;
    this.barHovered = false;
    this.pinned = sessionChromePinnedForMode(mode, this.fullscreen);
    this.refreshButtons();
    setTimeout((): void => { this.refreshButtons(); }, 400);
    return true;
  }

  /** Gives the title bar back to the system; safe to call when it was never taken. */
  disable(): void {
    this.clearTimers();
    if (!this.customTitle) { return; }
    this.customTitle = false;
    this.shown = false;
    const coordinator: RemoteSessionWindowCoordinator = RemoteSessionWindowCoordinator.getInstance();
    coordinator.setChromeListener(this.windowId, null);
    coordinator.setCustomTitle(this.windowId, false);
    this.onChange();
  }

  /** Fullscreen: the bar comes down once the pointer has rested against the top edge, not when it passes by. */
  notePointer(y: number): void {
    if (this.form(true) !== 'floating') { return; }
    const wasAtEdge: boolean = this.atEdge;
    this.atEdge = sessionChromeAtEdge(y);
    if (this.atEdge && !wasAtEdge) {
      this.handleWake++;
      this.onChange();
    }
    if (this.atEdge) {
      if (!this.shown && this.edgeTimer < 0) {
        this.edgeTimer = setTimeout((): void => {
          this.edgeTimer = -1;
          if (!this.atEdge) { return; }
          this.shown = true;
          this.onChange();
          this.scheduleHide();
        }, currentSessionEdgeDwellMs());
      }
      return;
    }
    if (this.edgeTimer >= 0) { clearTimeout(this.edgeTimer); this.edgeTimer = -1; }
    if (this.shown && this.hideTimer < 0) { this.scheduleHide(); }
  }

  setBarHovered(hovered: boolean): void {
    this.barHovered = hovered;
    if (!hovered && this.form(true) === 'floating') { this.scheduleHide(); }
  }

  /** The handle was hovered or clicked: the bar comes out, and goes again once the pointer has left it. */
  reveal(): void {
    if (this.form(true) !== 'floating' || this.shown) { return; }
    this.shown = true;
    this.onChange();
    this.scheduleHide();
  }

  togglePin(): void {
    this.pinned = !this.pinned;
    if (!this.pinned) {
      // Unpinned under the pointer: it stays until the pointer has left it.
      this.shown = true;
      this.scheduleHide();
    }
    this.onChange();
  }

  /** The app theme changed: the system's three buttons follow the bar. */
  applyTheme(): void {
    if (this.customTitle) { RemoteSessionWindowCoordinator.getInstance().applyDecorTheme(this.windowId); }
  }

  minimize(): void { RemoteSessionWindowCoordinator.getInstance().minimizeWindow(this.windowId); }

  startMoving(): void { RemoteSessionWindowCoordinator.getInstance().startMovingWindow(this.windowId); }

  private refreshButtons(): void {
    this.buttonsInset = this.form(true) === 'title' ||
      (this.customTitle && sessionChromeButtonsBackdrop(this.mode, this.fullscreen)) ?
      RemoteSessionWindowCoordinator.getInstance().titleButtonsWidth(this.windowId) : 0;
    this.onChange();
  }

  private scheduleHide(): void {
    if (this.hideTimer >= 0) { clearTimeout(this.hideTimer); }
    this.hideTimer = setTimeout((): void => {
      this.hideTimer = -1;
      if (this.barHovered || this.atEdge || this.panelOpen()) {
        this.scheduleHide();
        return;
      }
      this.shown = false;
      this.onChange();
    }, SESSION_CHROME_LEAVE_MS);
  }

  private clearTimers(): void {
    if (this.edgeTimer >= 0) { clearTimeout(this.edgeTimer); this.edgeTimer = -1; }
    if (this.hideTimer >= 0) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
  }
}
