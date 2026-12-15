/** Per-ability PC window state. Maximized and immersive fullscreen are explicit. */
import { display, window } from '@kit.ArkUI';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  SessionWindowStatusDecision, SessionWindowStatusMemory, WINDOW_STATUS_FLOATING, WINDOW_STATUS_SPLIT_SCREEN,
  decideSessionWindowStatus, initialSessionWindowStatusMemory
} from './RemoteSessionWindowStatusPolicy';
import { SessionWindowDecor } from './SessionWindowChromeMode';

const DOMAIN: number = 0x0025;
const TAG: string = 'SessionWindowFrame';
const PRESENTATION_POLL_MS: number = 50;
const PRESENTATION_POLL_ATTEMPTS: number = 24;
const FULLSCREEN_GEOMETRY_TOLERANCE_PX: number = 4;
const SYSTEM_MAXIMIZE_PROMOTION_DELAY_MS: number = 700;

function waitForPresentation(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}

export class RemoteSessionWindowFrameController {
  private mainWindow: window.Window | null = null;
  private fullscreen: boolean = false;
  private transitioning: boolean = false;
  // The page holds the window's chrome; what the system still shows comes from the two decors below.
  private customTitle: boolean = false;
  /** What the window shows while windowed and while fullscreen, as the page's chosen chrome mode asks. */
  private windowedDecor: SessionWindowDecor = { decorHidden: false, buttonsVisible: true };
  private fullscreenDecor: SessionWindowDecor = { decorHidden: false, buttonsVisible: true };
  private buttonsHidden: boolean = false;
  /** The page brought out buttons its mode keeps hidden (仅系统三键, pointer in the top-right corner). */
  private buttonsRevealed: boolean = false;
  private systemMaximizePromotionTimer: number = -1;
  private onFullscreenChange: ((fullscreen: boolean) => void) | null = null;
  private chromeListener: ((fullscreen: boolean) => void) | null = null;
  private statusMemory: SessionWindowStatusMemory = initialSessionWindowStatusMemory();
  private readonly statusCallback = (status: window.WindowStatusType): void => {
    hilog.info(DOMAIN, TAG, 'window status=%{public}d transitioning=%{public}s',
      status, this.transitioning ? 'true' : 'false');
    // API24 PC can ignore the app immersive preference for the system title button and settle at work-area MAXIMIZE
    // with ContainerModal still visible; the policy then asks for a promotion once that animation has settled
    // (calling maximize() from this callback synchronously causes an expand/shrink race, and repeated MAXIMIZE
    // callbacks share one delayed transaction). Split geometry belongs to the system window manager: restore only
    // decor/insets there, never recover() or floating geometry.
    const decision: SessionWindowStatusDecision = decideSessionWindowStatus(this.statusMemory, status as number,
      status === window.WindowStatusType.MAXIMIZE ? this.readImmersiveLayout(false) : false, this.transitioning);
    this.statusMemory = decision.memory;
    if (status !== window.WindowStatusType.MAXIMIZE) { this.cancelSystemMaximizePromotion(); }
    if (!decision.publish) { return; }
    if (decision.restoredFromMinimize) {
      hilog.info(DOMAIN, TAG, 'restored from minimize fullscreen=%{public}s',
        decision.memory.fullscreen ? 'true' : 'false');
    }
    this.publishFullscreen(decision.memory.fullscreen);
    this.applyStatusPresentation();
    if (decision.schedulePromotion) { this.scheduleSystemMaximizePromotion(); }
    if (decision.restoreWindowed) { this.restoreWindowedPresentation(); }
  };

  attach(mainWindow: window.Window,
    onFullscreenChange: (fullscreen: boolean) => void): void {
    this.detach();
    this.mainWindow = mainWindow;
    this.onFullscreenChange = onFullscreenChange;
    // HarmonyOS uses this preference when the system title-bar maximize action
    // begins. Set it while the window is still floating so maximize enters the
    // immersive presentation directly instead of requiring a recover/retry.
    try { mainWindow.setImmersiveModeEnabledState(true); } catch (err) {
      hilog.warn(DOMAIN, TAG,
        'initial immersive preference failed: %{public}s', JSON.stringify(err));
    }
    try { mainWindow.setWindowDecorVisible(true); } catch (err) {
      hilog.warn(DOMAIN, TAG,
        'initial window decor failed: %{public}s', JSON.stringify(err));
    }
    try {
      mainWindow.on('windowStatusChange', this.statusCallback);
      this.statusCallback(mainWindow.getWindowStatus());
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'frame attach failed: %{public}s', JSON.stringify(err));
      this.publishFullscreen(false);
    }
  }

  detach(): void {
    if (this.mainWindow !== null) {
      try { this.mainWindow.off('windowStatusChange', this.statusCallback); } catch (_err) {}
    }
    this.mainWindow = null;
    this.onFullscreenChange = null;
    this.fullscreen = false;
    this.transitioning = false;
    this.customTitle = false;
    this.windowedDecor = { decorHidden: false, buttonsVisible: true };
    this.fullscreenDecor = { decorHidden: false, buttonsVisible: true };
    this.buttonsHidden = false;
    this.chromeListener = null;
    this.statusMemory = initialSessionWindowStatusMemory();
    this.cancelSystemMaximizePromotion();
  }

  /** The page that draws the title bar hears each fullscreen change, and the current state at once. */
  setChromeListener(listener: ((fullscreen: boolean) => void) | null): void {
    this.chromeListener = listener;
    if (listener !== null) { listener(this.fullscreen); }
  }

  /**
   * Hands the title bar to the page (true) or back to the system (false). While windowed the system keeps only its
   * three buttons, which float over the page's bar; while fullscreen nothing of the system's shows at the top edge,
   * so the page must offer its own way out. Returns whether the window is now in the requested mode.
   */
  setCustomTitle(enabled: boolean): boolean {
    const decor: SessionWindowDecor = { decorHidden: enabled, buttonsVisible: true };
    this.setChromeDecor(decor, decor);
    return this.customTitle === enabled;
  }

  /**
   * Hands the window's chrome to the page with what the system keeps in each state: its title bar or not, and its
   * three buttons or not while windowed. Applies at once to the state the window is in, and to the other one when
   * the window gets there. Returns whether the page now holds the chrome; a window that refuses to hide its title
   * bar keeps the system's chrome in both states.
   */
  setChromeDecor(windowed: SessionWindowDecor, fullscreen: SessionWindowDecor): boolean {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return false; }
    this.buttonsRevealed = false;
    this.windowedDecor = { decorHidden: windowed.decorHidden, buttonsVisible: windowed.buttonsVisible };
    this.fullscreenDecor = { decorHidden: fullscreen.decorHidden, buttonsVisible: true };
    this.customTitle = windowed.decorHidden || fullscreen.decorHidden;
    if (!this.applyDecor()) {
      this.windowedDecor = { decorHidden: false, buttonsVisible: true };
      this.fullscreenDecor = { decorHidden: false, buttonsVisible: true };
      this.customTitle = false;
      this.applyDecor();
    }
    this.applyDecorTheme();
    this.applyStatusPresentation();
    hilog.info(DOMAIN, TAG, 'chrome decor windowed=%{public}s/%{public}s fullscreen=%{public}s held=%{public}s',
      windowed.decorHidden ? 'hidden' : 'system', windowed.buttonsVisible ? 'buttons' : 'nobuttons',
      fullscreen.decorHidden ? 'hidden' : 'system', this.customTitle ? 'true' : 'false');
    return this.customTitle || (!windowed.decorHidden && !fullscreen.decorHidden);
  }

  /** Brings out, or puts back, the three buttons the windowed mode keeps hidden. */
  setTitleButtonsRevealed(revealed: boolean): void {
    if (revealed === this.buttonsRevealed) { return; }
    this.buttonsRevealed = revealed;
    if (this.customTitle) { this.applyDecor(); }
  }

  /** Whether the page holds the window's chrome (some state hides the system's title bar for it). */
  holdsChrome(): boolean { return this.customTitle; }

  private currentDecor(): SessionWindowDecor {
    return this.fullscreen ? this.fullscreenDecor : this.windowedDecor;
  }

  /** The system's title bar and buttons for the state the window is in. False when the window refuses. */
  private applyDecor(): boolean {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return false; }
    const decor: SessionWindowDecor = this.currentDecor();
    try {
      mainWindow.setWindowDecorVisible(!decor.decorHidden);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'window decor failed: %{public}s', JSON.stringify(err));
      return false;
    }
    const hideButtons: boolean = decor.decorHidden && !decor.buttonsVisible && !this.buttonsRevealed;
    if (hideButtons !== this.buttonsHidden) {
      try {
        mainWindow.setWindowTitleButtonVisible(!hideButtons, !hideButtons, !hideButtons);
        this.buttonsHidden = hideButtons;
      } catch (err) {
        // The buttons stay; the page's bar still offers its own.
        hilog.warn(DOMAIN, TAG, 'title buttons failed: %{public}s', JSON.stringify(err));
      }
    }
    return true;
  }

  /**
   * The three buttons' glyphs match the page's bar, which follows the app theme (AppStorage 'currentTheme'); the
   * system's own choice while the system draws the title bar. Called again when the theme changes.
   */
  applyDecorTheme(): void {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return; }
    const dark: boolean = AppStorage.get<string>('currentTheme') === 'dark';
    try {
      mainWindow.setDecorButtonStyle({
        colorMode: !this.currentDecor().decorHidden ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
          dark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
      });
    } catch (_err) {}
  }

  /** Width in vp of the system's three buttons at the top right; 0 when it shows none (fullscreen). */
  titleButtonsWidth(): number {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return 0; }
    try { return Math.max(0, mainWindow.getTitleButtonRect().width); } catch (_err) { return 0; }
  }

  /** Drags the window; only takes effect when called from a press on the page's bar. */
  startMoving(): void {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null || this.fullscreen) { return; }
    void mainWindow.startMoving().catch((_err: Error): void => {});
  }

  minimize(): void {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return; }
    void mainWindow.minimize().catch((_err: Error): void => {});
  }

  isFullscreen(): boolean { return this.fullscreen; }

  async promoteInteractive(): Promise<boolean> {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return false; }
    try {
      // `RemoteSessionAbility` owns an application main window, not a child
      // window. On PC the source ability can finish its router transaction
      // after the target reports content-ready, leaving both missions in the
      // foreground while the source window remains above the new session.
      // HarmonyOS documents showWindow() as the main-window API that moves an
      // already displayed window to the top; raiseToAppTop() is intentionally
      // limited to subwindows and returns 1300009 for this window type.
      await mainWindow.showWindow();
      await mainWindow.setWindowFocusable(true);
      await mainWindow.setWindowTouchable(true);
      hilog.info(DOMAIN, TAG, 'interactive flags applied focused=%{public}s',
        mainWindow.isFocused() ? 'true' : 'false');
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG,
        'interactive promotion failed: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  isWindowFocused(): boolean {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return false; }
    try { return mainWindow.isFocused(); } catch (_err) { return false; }
  }

  /** Activation changes of the attached window (true = active); null when no window or no event support. */
  watchActivation(listener: (active: boolean) => void): (() => void) | null {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return null; }
    const callback = (event: window.WindowEventType): void => {
      if (event === window.WindowEventType.WINDOW_ACTIVE) { listener(true); }
      else if (event === window.WindowEventType.WINDOW_INACTIVE) { listener(false); }
    };
    try { mainWindow.on('windowEvent', callback); } catch (_err) { return null; }
    return (): void => {
      try { mainWindow.off('windowEvent', callback); } catch (_err) { /* The window is already gone. */ }
    };
  }

  async toggle(): Promise<boolean> {
    if (this.transitioning) { return false; }
    return this.fullscreen ? await this.exitFullscreen() : await this.enterFullscreen();
  }

  async enterFullscreen(): Promise<boolean> {
    return await this.enterFullscreenWithPresentation('app');
  }

  private async enterFullscreenWithPresentation(source: string): Promise<boolean> {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null || this.transitioning) { return false; }
    this.cancelSystemMaximizePromotion();
    this.transitioning = true;
    try {
      mainWindow.setImmersiveModeEnabledState(true);
      // maximize(ENTER_IMMERSIVE) is the platform's single system-level
      // transition. Keep decor enabled so the title hot zone remains the
      // official mouse escape path; F11 provides the keyboard path. A page that
      // draws its own title bar provides its own escape instead.
      mainWindow.setWindowDecorVisible(!this.fullscreenDecor.decorHidden);
      await mainWindow.maximize(window.MaximizePresentation.ENTER_IMMERSIVE);
      try { await mainWindow.setTitleAndDockHoverShown(!this.fullscreenDecor.decorHidden, false); } catch (_err) {}
      const verified: boolean = await this.waitForFullDisplayGeometry(mainWindow);
      this.publishFullscreen(verified);
      hilog.info(DOMAIN, TAG,
        'fullscreen source=%{public}s verified=%{public}s status=%{public}d',
        source, verified ? 'true' : 'false', mainWindow.getWindowStatus());
      if (!verified) {
        // Keep the user's maximized window in place on a capability mismatch.
        // Restoring its normal chrome is a single, non-geometric fallback and
        // avoids the former expand/shrink retry animation.
        await this.restoreFloatingPresentationAsync(mainWindow);
      }
      return verified;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'enter fullscreen failed: %{public}s', JSON.stringify(err));
      await this.restoreFloatingPresentationAsync(mainWindow);
      this.publishFullscreen(false);
      return false;
    } finally {
      this.transitioning = false;
    }
  }

  async exitFullscreen(): Promise<boolean> {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null || this.transitioning) { return false; }
    this.cancelSystemMaximizePromotion();
    this.transitioning = true;
    try {
      await mainWindow.recover();
      await this.restoreFloatingPresentationAsync(mainWindow);
      this.publishFullscreen(false);
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'exit fullscreen failed: %{public}s', JSON.stringify(err));
      return false;
    } finally {
      this.transitioning = false;
    }
  }

  private hasFullDisplayGeometry(mainWindow: window.Window): boolean {
    try {
      const properties: window.WindowProperties = mainWindow.getWindowProperties();
      const targetDisplay: display.Display = properties.displayId === undefined
        ? display.getDefaultDisplaySync()
        : display.getDisplayByIdSync(properties.displayId);
      const rect: window.Rect = properties.windowRect;
      const fullWidth: boolean = rect.width >=
        targetDisplay.width - FULLSCREEN_GEOMETRY_TOLERANCE_PX;
      const fullHeight: boolean = rect.height >=
        targetDisplay.height - FULLSCREEN_GEOMETRY_TOLERANCE_PX;
      hilog.info(DOMAIN, TAG,
        'geometry=%{public}dx%{public}d display=%{public}dx%{public}d',
        rect.width, rect.height, targetDisplay.width, targetDisplay.height);
      return fullWidth && fullHeight;
    } catch (err) {
      hilog.warn(DOMAIN, TAG,
        'fullscreen geometry verification failed: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  private async waitForFullDisplayGeometry(mainWindow: window.Window): Promise<boolean> {
    for (let attempt: number = 0; attempt < PRESENTATION_POLL_ATTEMPTS; attempt++) {
      if (this.hasFullDisplayGeometry(mainWindow)) { return true; }
      await waitForPresentation(PRESENTATION_POLL_MS);
    }
    return this.hasFullDisplayGeometry(mainWindow);
  }

  private readImmersiveLayout(fallback: boolean): boolean {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return fallback; }
    try { return mainWindow.isImmersiveLayout(); } catch (_err) { return fallback; }
  }

  private scheduleSystemMaximizePromotion(): void {
    if (this.mainWindow === null || this.systemMaximizePromotionTimer >= 0) { return; }
    this.systemMaximizePromotionTimer = setTimeout((): void => {
      this.systemMaximizePromotionTimer = -1;
      if (this.mainWindow === null || this.transitioning ||
        this.readImmersiveLayout(false)) { return; }
      void this.enterFullscreenWithPresentation('system-maximize');
    }, SYSTEM_MAXIMIZE_PROMOTION_DELAY_MS);
  }

  private cancelSystemMaximizePromotion(): void {
    if (this.systemMaximizePromotionTimer < 0) { return; }
    clearTimeout(this.systemMaximizePromotionTimer);
    this.systemMaximizePromotionTimer = -1;
  }

  private restoreWindowedPresentation(): void {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return; }
    void this.restoreFloatingPresentationAsync(mainWindow);
  }

  private async restoreFloatingPresentationAsync(mainWindow: window.Window): Promise<void> {
    try { await mainWindow.setWindowLayoutFullScreen(false); } catch (_err) {}
    try { mainWindow.setWindowDecorVisible(!this.windowedDecor.decorHidden); } catch (_err) {}
    try { await mainWindow.setTitleAndDockHoverShown(true, true); } catch (_err) {}
    // Keep the next system maximize immersive; this preference has no visual
    // effect while the window is floating.
    try { mainWindow.setImmersiveModeEnabledState(true); } catch (_err) {}
  }

  private publishFullscreen(fullscreen: boolean): void {
    const changed: boolean = fullscreen !== this.fullscreen;
    this.fullscreen = fullscreen;
    if (changed) { this.buttonsRevealed = false; }
    if (changed && this.customTitle) {
      // Windowed and fullscreen may each keep a different part of the system's chrome.
      this.applyDecor();
      this.applyDecorTheme();
    }
    // An explicit enter/exit is what the next repeated status callback must keep.
    this.statusMemory = {
      status: this.statusMemory.status, fullscreen: fullscreen,
      minimizedFromFullscreen: this.statusMemory.minimizedFromFullscreen
    };
    if (this.onFullscreenChange !== null) { this.onFullscreenChange(fullscreen); }
    if (this.chromeListener !== null) { this.chromeListener(fullscreen); }
  }

  /**
   * The system's hover title and dock for the status the window is in: a floating or split window has neither to
   * hide; maximized or fullscreen, the system's title stays away while the page draws its own.
   */
  private applyStatusPresentation(): void {
    const status: number = this.statusMemory.status;
    if (status === WINDOW_STATUS_FLOATING || status === WINDOW_STATUS_SPLIT_SCREEN) {
      this.applyHoverPolicy(true, true);
      return;
    }
    this.applyHoverPolicy(!this.currentDecor().decorHidden, !this.fullscreen);
  }

  private applyHoverPolicy(titleShown: boolean, dockShown: boolean): void {
    const mainWindow: window.Window | null = this.mainWindow;
    if (mainWindow === null) { return; }
    void mainWindow.setTitleAndDockHoverShown(titleShown, dockShown).catch((_err: Error): void => {
      // Some window managers deliver the status callback one frame before
      // the presentation transition finishes. The explicit F11 path retries
      // after maximize; system-title-button maximize remains immersive even
      // if this optional hover refinement is unavailable.
    });
  }
}
