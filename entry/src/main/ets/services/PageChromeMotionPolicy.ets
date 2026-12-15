/**
 * The PC page header collapsing as the list scrolls under it: how far along it is, and how small the title gets.
 * Kept free of ArkUI so the source tests can run it.
 */

/** How far the list scrolls before the header is fully collapsed (scrim on, title at its small size). */
export const PAGE_HEADER_COLLAPSE_VP: number = 56;
/** The PC title's size once collapsed, as a fraction of title1. */
export const PAGE_HEADER_TITLE_MIN_SCALE: number = 0.86;
/** 0 at the top of the list, 1 once it has scrolled PAGE_HEADER_COLLAPSE_VP or more. */
export function pageHeaderCollapseProgress(offsetVp: number): number {
  if (!Number.isFinite(offsetVp) || offsetVp <= 0) { return 0; }
  return Math.min(1, offsetVp / PAGE_HEADER_COLLAPSE_VP);
}

/** Whether a new progress is worth a re-render: steps of 2% plus the two ends exactly. */
export function pageHeaderProgressChanged(previous: number, next: number): boolean {
  if (next === previous) { return false; }
  if (next === 0 || next === 1) { return true; }
  return Math.abs(next - previous) >= 0.02;
}

/** The title's scale for a collapse progress (1 at the top, PAGE_HEADER_TITLE_MIN_SCALE when collapsed). */
export function pageHeaderTitleScale(progress: number): number {
  const p: number = Math.max(0, Math.min(1, progress));
  return 1 - (1 - PAGE_HEADER_TITLE_MIN_SCALE) * p;
}
