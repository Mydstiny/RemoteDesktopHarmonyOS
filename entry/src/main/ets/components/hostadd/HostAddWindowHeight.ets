import { display, window } from '@kit.ArkUI';

/**
 * The app window's height in vp, for an add flow that bounds its scrolling middle (header and action bar stay put).
 * A PC window is smaller than the screen and can be resized, so the window is followed, not the screen.
 *
 * `aboutToAppear`: `this.windowHeight.start(this.getUIContext(), (vp: number): void => { this.windowHeightVp = vp; })`
 * `aboutToDisappear`: `this.windowHeight.stop()`
 */
export class HostAddWindowHeight {
  private win: window.Window | null = null;
  private listener: ((size: window.Size) => void) | null = null;
  private stopped: boolean = false;

  start(ui: UIContext, onHeight: (heightVp: number) => void): void {
    this.stopped = false;
    // The screen first, so the first frame is already bounded; the window replaces it as soon as it is known.
    try {
      const screen: display.Display = display.getDefaultDisplaySync();
      const screenVp: number = screen.height / Math.max(1, screen.densityPixels);
      if (Number.isFinite(screenVp) && screenVp > 0) { onHeight(screenVp); }
    } catch (_error) {
      // The flow keeps its fallback bound.
    }
    try {
      window.getLastWindow(ui.getHostContext()).then((win: window.Window): void => {
        if (this.stopped) { return; }
        this.win = win;
        const report = (heightPx: number): void => {
          const heightVp: number = ui.px2vp(heightPx);
          if (!this.stopped && Number.isFinite(heightVp) && heightVp > 0) { onHeight(heightVp); }
        };
        report(win.getWindowProperties().windowRect.height);
        const listener = (size: window.Size): void => { report(size.height); };
        this.listener = listener;
        win.on('windowSizeChange', listener);
      }).catch((): void => {});
    } catch (_error) {
      // The screen-based bound stays.
    }
  }

  stop(): void {
    this.stopped = true;
    const win: window.Window | null = this.win;
    const listener: ((size: window.Size) => void) | null = this.listener;
    if (win !== null && listener !== null) {
      try { win.off('windowSizeChange', listener); } catch (_error) { /* the window is gone */ }
    }
    this.win = null;
    this.listener = null;
  }
}
