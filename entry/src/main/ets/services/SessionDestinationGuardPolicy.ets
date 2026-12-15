/**
 * SessionDestinationGuardPolicy.ets - one tap opens one session page.
 *
 * The host list releases its connection-attempt guard just before it routes
 * to the session page, so a doubled route (a second tap, a preflight sheet
 * that closes while a direct route already ran) used to push two pages. Both
 * connected through the window's loader and the first session was orphaned.
 */

/** A second route to the same session page within this window is dropped. */
export const SESSION_DESTINATION_DEDUP_MS: number = 1000;

export function sessionDestinationIsDuplicate(lastKey: string, lastAtMs: number,
  key: string, nowMs: number): boolean {
  return key.length > 0 && key === lastKey && lastAtMs > 0 && nowMs >= lastAtMs &&
    nowMs - lastAtMs < SESSION_DESTINATION_DEDUP_MS;
}
