export type HostAddSheetHeightMode = 'fit' | 'large';
export type HostAddSheetKeyboardAvoidMode = 'resize' | 'translateAndScroll';
export type HostAddSheetContentMode = 'fitContent' | 'bounded';

/** Resolve modern and classic FAB routes before applying layout policy. */
export function resolveActiveHostAddProtocol(modernProtocol: string,
  classicProtocol: string, showsModernPicker: boolean): string {
  if (showsModernPicker) {
    return '';
  }
  return modernProtocol !== '' ? modernProtocol : classicProtocol;
}

/**
 * Every host-add sheet is as tall as its current step, on every device class. The flows bound their own scrolling
 * middle to the window, so a long step still scrolls and a short one (key type, key import) leaves no empty half.
 */
export function resolveHostAddSheetHeightMode(_protocol: string,
  _breakpoint: string): HostAddSheetHeightMode {
  return 'fit';
}

/** Every host-add FAB delegates IME movement and overflow to bindSheet. */
export function resolveHostAddSheetKeyboardAvoidMode(_protocol: string,
  _breakpoint: string): HostAddSheetKeyboardAvoidMode {
  return 'translateAndScroll';
}

/** Every VNC host-add FAB uses one intrinsic content tree on Phone/Pad/PC. */
export function resolveHostAddSheetContentMode(protocol: string,
  _breakpoint: string): HostAddSheetContentMode {
  return protocol === 'vnc' ? 'fitContent' : 'bounded';
}

/** Share of the window an add sheet may take, as the protocol list (HostProtocolPicker) uses. */
export const HOST_ADD_SHEET_WINDOW_FRACTION: number = 0.85;
/** The scrolling middle of an add flow never gets shorter than this, even in a very short window. */
export const HOST_ADD_BODY_MIN_HEIGHT: number = 160;
/** Header + action bar + paddings before they are measured. */
export const HOST_ADD_CHROME_ESTIMATE: number = 200;
/** The bound before the window height is known. */
export const HOST_ADD_BODY_FALLBACK_HEIGHT: number = 480;

/**
 * The most the scrolling middle of an add flow may take: the sheet stays within 85% of the window, and the flow's
 * header and bottom action bar (`chromeHeightVp`, measured) stay outside the scroll. A short step is shorter than
 * this and the sheet fits it (FIT_CONTENT); a tall one scrolls inside the bound instead of carrying the header and
 * the action bar away.
 */
export function resolveHostAddBodyMaxHeight(windowHeightVp: number, chromeHeightVp: number): number {
  if (!Number.isFinite(windowHeightVp) || windowHeightVp <= 0) { return HOST_ADD_BODY_FALLBACK_HEIGHT; }
  const chrome: number = Number.isFinite(chromeHeightVp) && chromeHeightVp > 0 ?
    chromeHeightVp : HOST_ADD_CHROME_ESTIMATE;
  return Math.max(HOST_ADD_BODY_MIN_HEIGHT, Math.round(windowHeightVp * HOST_ADD_SHEET_WINDOW_FRACTION - chrome));
}
