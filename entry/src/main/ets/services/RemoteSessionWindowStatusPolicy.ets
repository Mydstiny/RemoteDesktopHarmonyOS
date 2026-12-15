/**
 * How a PC session window's status callbacks map to "is the session fullscreen".
 *
 * The window manager reports MAXIMIZE both for the work-area window that keeps its title bar and, after a
 * maximize(ENTER_IMMERSIVE), for the immersive one; `isImmersiveLayout()` is the only hint, and it is not stable:
 * a title-bar window restored from the dock reads immersive although nothing about it changed. So the hint is read
 * only when the window arrives at MAXIMIZE from a windowed state. Repeated MAXIMIZE callbacks keep what the first
 * one decided, and a window coming back from MINIMIZE is put back exactly as it was before it was minimized.
 */

/** The `window.WindowStatusType` values, as plain numbers so the policy runs outside the device. */
export const WINDOW_STATUS_UNDEFINED: number = 0;
export const WINDOW_STATUS_FULL_SCREEN: number = 1;
export const WINDOW_STATUS_MAXIMIZE: number = 2;
export const WINDOW_STATUS_MINIMIZE: number = 3;
export const WINDOW_STATUS_FLOATING: number = 4;
export const WINDOW_STATUS_SPLIT_SCREEN: number = 5;

export interface SessionWindowStatusMemory {
  /** The last status the window reported, MINIMIZE included. */
  status: number;
  fullscreen: boolean;
  /** Whether the window was fullscreen when it was minimized; null while it is not minimized. */
  minimizedFromFullscreen: boolean | null;
}

export interface SessionWindowStatusDecision {
  memory: SessionWindowStatusMemory;
  /** Tell the page: false while minimized, since nothing about the presentation changed. */
  publish: boolean;
  /** A system maximize that kept its title bar may become immersive once the animation settles. */
  schedulePromotion: boolean;
  /** The window left fullscreen by the system's hand: give it back its windowed decor. */
  restoreWindowed: boolean;
  /** The window came back from the dock. */
  restoredFromMinimize: boolean;
}

export function initialSessionWindowStatusMemory(): SessionWindowStatusMemory {
  return { status: WINDOW_STATUS_UNDEFINED, fullscreen: false, minimizedFromFullscreen: null };
}

export function decideSessionWindowStatus(memory: SessionWindowStatusMemory, status: number, immersive: boolean,
  transitioning: boolean): SessionWindowStatusDecision {
  if (status === WINDOW_STATUS_MINIMIZE) {
    const from: boolean = memory.minimizedFromFullscreen !== null ? memory.minimizedFromFullscreen : memory.fullscreen;
    return {
      memory: { status: status, fullscreen: memory.fullscreen, minimizedFromFullscreen: from },
      publish: false, schedulePromotion: false, restoreWindowed: false, restoredFromMinimize: false
    };
  }
  const restoring: boolean = memory.minimizedFromFullscreen !== null;
  let fullscreen: boolean = memory.fullscreen;
  let schedulePromotion: boolean = false;
  let restoreWindowed: boolean = false;
  if (status === WINDOW_STATUS_FULL_SCREEN) {
    fullscreen = true;
  } else if (status === WINDOW_STATUS_MAXIMIZE) {
    if (restoring) {
      fullscreen = memory.minimizedFromFullscreen === true;
    } else if (memory.status !== WINDOW_STATUS_MAXIMIZE) {
      fullscreen = immersive;
      schedulePromotion = !immersive && !transitioning;
    }
  } else if (status === WINDOW_STATUS_FLOATING || status === WINDOW_STATUS_SPLIT_SCREEN) {
    const wasFullscreen: boolean = restoring ? memory.minimizedFromFullscreen === true : memory.fullscreen;
    fullscreen = false;
    restoreWindowed = wasFullscreen && !transitioning;
  }
  return {
    memory: { status: status, fullscreen: fullscreen, minimizedFromFullscreen: null },
    publish: true, schedulePromotion: schedulePromotion, restoreWindowed: restoreWindowed,
    restoredFromMinimize: restoring
  };
}
