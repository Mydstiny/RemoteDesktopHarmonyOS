/**
 * 仅系统三键: the system's three buttons stay hidden over the picture and come out, on a pane of glass, once the
 * pointer has rested in the window's top-right corner; they go when it leaves. 暂时隐藏 keeps them away for a minute.
 * One instance per session page; the page mirrors `shown` from `onChange` and draws the pane.
 */
import { RemoteSessionWindowCoordinator } from './RemoteSessionWindowCoordinator';
import { SESSION_CHROME_LEAVE_MS } from './SessionChromePolicy';
import { currentSessionEdgeDwellMs } from './SessionToolbarSettings';
import { SESSION_CORNER_SNOOZE_MS, sessionChromeAtCorner } from './SessionWindowChromeMode';

export class SessionChromeCornerButtons {
  shown: boolean = false;
  private windowId: string = '';
  private active: boolean = false;
  private atCorner: boolean = false;
  private hovered: boolean = false;
  private snoozeUntil: number = 0;
  private dwellTimer: number = -1;
  private hideTimer: number = -1;
  private onChange: () => void;

  constructor(onChange: () => void) {
    this.onChange = onChange;
  }

  /** `active`: the window is windowed in 仅系统三键 with its chrome held, and the corner is not turned off. */
  configure(windowId: string, active: boolean): void {
    this.windowId = windowId;
    if (active === this.active) { return; }
    this.active = active;
    if (!active) { this.hideNow(); }
  }

  /** The pointer at (x, y) vp in a picture `width` vp wide. */
  notePointer(x: number, y: number, width: number): void {
    if (!this.active) { return; }
    this.atCorner = sessionChromeAtCorner(x, y, width);
    if (this.atCorner) {
      if (this.hideTimer >= 0) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
      if (!this.shown && this.dwellTimer < 0 && Date.now() >= this.snoozeUntil) {
        this.dwellTimer = setTimeout((): void => {
          this.dwellTimer = -1;
          if (this.atCorner && this.active && Date.now() >= this.snoozeUntil) { this.reveal(); }
        }, currentSessionEdgeDwellMs());
      }
      return;
    }
    if (this.dwellTimer >= 0) { clearTimeout(this.dwellTimer); this.dwellTimer = -1; }
    if (this.shown) { this.scheduleHide(); }
  }

  /** The pointer is on the pane (the system's buttons themselves report nothing, so the last corner position holds). */
  setHovered(hovered: boolean): void {
    this.hovered = hovered;
    if (!hovered && this.shown && !this.atCorner) { this.scheduleHide(); }
  }

  /** 暂时隐藏: away now, and the corner stays quiet for a minute. */
  snooze(): void {
    this.snoozeUntil = Date.now() + SESSION_CORNER_SNOOZE_MS;
    this.hideNow();
  }

  hideNow(): void {
    if (this.dwellTimer >= 0) { clearTimeout(this.dwellTimer); this.dwellTimer = -1; }
    if (this.hideTimer >= 0) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
    this.atCorner = false;
    this.hovered = false;
    if (!this.shown) { return; }
    this.shown = false;
    if (this.windowId.length > 0) { RemoteSessionWindowCoordinator.getInstance().revealTitleButtons(this.windowId, false); }
    this.onChange();
  }

  private reveal(): void {
    if (this.shown || this.windowId.length === 0) { return; }
    this.shown = true;
    RemoteSessionWindowCoordinator.getInstance().revealTitleButtons(this.windowId, true);
    this.onChange();
  }

  private scheduleHide(): void {
    if (this.hideTimer >= 0) { clearTimeout(this.hideTimer); }
    this.hideTimer = setTimeout((): void => {
      this.hideTimer = -1;
      if (this.hovered || this.atCorner) { return; }
      this.hideNow();
    }, SESSION_CHROME_LEAVE_MS);
  }
}
