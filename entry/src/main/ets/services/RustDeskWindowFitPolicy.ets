/**
 * RustDesk 「匹配本机屏幕」: on a PC, a session whose resolution is 自动 asks the peer for the resolution of the screen
 * the session window is on (like the official clients' 本地分辨率), not for every window drag: each request changes
 * the peer's real display.
 *
 * The peer changes its real display (official `change_resolution`, restored when the last viewer leaves). A physical
 * Windows display only takes a mode its driver lists (`ChangeDisplaySettingsExW`), so without a custom-capable peer
 * the plan picks from the listed resolutions; the exact canvas size is only asked of a peer that allows custom
 * resolutions, and only with Pro 「RustDesk 高级显示方案」 (the caller decides `customAllowed`).
 */

/** Device-local preference key; on by default on a PC. */
export const RUSTDESK_FOLLOW_WINDOW_KEY: string = 'rustdeskResolutionFollowWindow';
/** Canvas settle before a request, and the shortest gap between two requests. */
export const RUSTDESK_FOLLOW_WINDOW_SETTLE_MS: number = 700;
export const RUSTDESK_FOLLOW_WINDOW_MIN_INTERVAL_MS: number = 1500;

const MIN_WIDTH: number = 800;
const MIN_HEIGHT: number = 600;
/** A size this close to the current one (per axis) is already a fit. */
const CUSTOM_TOLERANCE_PX: number = 16;
/** Aspect ratios within this relative difference count as the same shape. */
const ASPECT_TOLERANCE: number = 0.06;

export interface RustDeskWindowFitResolution {
  width: number;
  height: number;
}

export interface RustDeskWindowFitInput {
  /** Session canvas in physical pixels. */
  canvasWidth: number;
  canvasHeight: number;
  /** The peer's current display size. */
  currentWidth: number;
  currentHeight: number;
  /** Resolutions the peer lists for the current display. */
  resolutions: RustDeskWindowFitResolution[];
  /** Peer allows custom sizes and Pro is usable. */
  customAllowed: boolean;
}

export interface RustDeskWindowFitPlan {
  send: boolean;
  width: number;
  height: number;
  custom: boolean;
  reason: string;
}

function plan(send: boolean, width: number, height: number, custom: boolean, reason: string): RustDeskWindowFitPlan {
  return { send, width, height, custom, reason };
}

function validSize(width: number, height: number): boolean {
  return Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0;
}

function aspectClose(a: RustDeskWindowFitResolution, width: number, height: number): boolean {
  const left: number = a.width / a.height;
  const right: number = width / height;
  return Math.abs(left - right) / right <= ASPECT_TOLERANCE;
}

/** A listed mode this close to the largest fitting one (by pixels) may win on shape instead. */
const NEAR_LARGEST_AREA: number = 0.9;

function aspectDistance(item: RustDeskWindowFitResolution, width: number, height: number): number {
  return Math.abs(item.width / item.height - width / height) / (width / height);
}

function sameSize(item: RustDeskWindowFitResolution, width: number, height: number): boolean {
  return item.width === width && item.height === height;
}

/**
 * The listed resolution for a target: exact, else the one with the most pixels that fits (sharpest picture); a mode
 * within 10% of that size may win on a closer shape. A lower resolution is never chosen just to fill the shape: a
 * 3120x2080 screen and a Mac listing 2560x1440 and 1600x1200 keeps 2560x1440.
 */
export function pickListedRustDeskResolution(resolutions: RustDeskWindowFitResolution[], width: number,
  height: number): RustDeskWindowFitResolution | null {
  const listed: RustDeskWindowFitResolution[] = resolutions.filter(
    (item: RustDeskWindowFitResolution): boolean => validSize(item.width, item.height));
  if (listed.length === 0) { return null; }
  const exact: RustDeskWindowFitResolution | undefined = listed.find(
    (item: RustDeskWindowFitResolution): boolean => sameSize(item, width, height));
  if (exact !== undefined) { return exact; }
  const fitting: RustDeskWindowFitResolution[] = listed.filter(
    (item: RustDeskWindowFitResolution): boolean => item.width <= width && item.height <= height);
  if (fitting.length === 0) {
    // The canvas is smaller than every listed mode: the smallest one keeps the downscale least.
    let smallest: RustDeskWindowFitResolution = listed[0];
    for (const item of listed) {
      if (item.width * item.height < smallest.width * smallest.height) { smallest = item; }
    }
    return smallest;
  }
  let largestArea: number = 0;
  for (const item of fitting) {
    largestArea = Math.max(largestArea, item.width * item.height);
  }
  let best: RustDeskWindowFitResolution | null = null;
  for (const item of fitting) {
    if (item.width * item.height < largestArea * NEAR_LARGEST_AREA) { continue; }
    if (best === null) { best = item; continue; }
    const itemShaped: boolean = aspectClose(item, width, height);
    const bestShaped: boolean = aspectClose(best, width, height);
    const itemDistance: number = aspectDistance(item, width, height);
    const bestDistance: number = aspectDistance(best, width, height);
    const larger: boolean = item.width * item.height > best.width * best.height;
    if ((itemShaped && !bestShaped) || (itemShaped === bestShaped &&
      (itemDistance < bestDistance - 0.01 || (Math.abs(itemDistance - bestDistance) <= 0.01 && larger)))) {
      best = item;
    }
  }
  return best;
}

/** What to ask the peer for so its display matches the local screen (`canvas*` is that target), or why not. */
export function planRustDeskWindowFit(input: RustDeskWindowFitInput): RustDeskWindowFitPlan {
  if (!validSize(input.canvasWidth, input.canvasHeight)) { return plan(false, 0, 0, false, 'canvas_unknown'); }
  if (!validSize(input.currentWidth, input.currentHeight)) { return plan(false, 0, 0, false, 'remote_unknown'); }
  const width: number = Math.round(input.canvasWidth);
  const height: number = Math.round(input.canvasHeight);
  if (width < MIN_WIDTH || height < MIN_HEIGHT) { return plan(false, 0, 0, false, 'canvas_too_small'); }
  if (input.customAllowed) {
    // Drivers want a width in steps of 8 and an even height.
    const customWidth: number = Math.floor(width / 8) * 8;
    const customHeight: number = Math.floor(height / 2) * 2;
    if (Math.abs(customWidth - input.currentWidth) <= CUSTOM_TOLERANCE_PX &&
      Math.abs(customHeight - input.currentHeight) <= CUSTOM_TOLERANCE_PX) {
      return plan(false, input.currentWidth, input.currentHeight, false, 'already_fit');
    }
    return plan(true, customWidth, customHeight, true, 'custom');
  }
  const picked: RustDeskWindowFitResolution | null = pickListedRustDeskResolution(input.resolutions, width, height);
  if (picked === null) { return plan(false, 0, 0, false, 'no_listed_resolution'); }
  if (picked.width === input.currentWidth && picked.height === input.currentHeight) {
    return plan(false, picked.width, picked.height, false, 'already_fit');
  }
  return plan(true, picked.width, picked.height, false, 'listed');
}

/** Key of a request, so the same canvas does not ask again while the peer is applying it. */
export function rustDeskWindowFitKey(display: number, width: number, height: number): string {
  return display.toString() + ':' + width.toString() + 'x' + height.toString();
}
