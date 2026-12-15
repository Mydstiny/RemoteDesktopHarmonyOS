/**
 * Ctrl+Alt+←/→ walks the app's own windows on PC like a strip: the host list
 * first, then every independent session window in the order it opened.
 */
export const APP_WINDOW_MAIN_SLOT: string = 'main';

export type AppWindowSwitchDirection = 'previous' | 'next';

/** The strip: the host list slot first, then the open session windows. */
export function appWindowSwitchSlots(sessionIds: string[]): string[] {
  const slots: string[] = [APP_WINDOW_MAIN_SLOT];
  for (const id of sessionIds) {
    const trimmed: string = id.trim();
    if (trimmed.length > 0 && trimmed !== APP_WINDOW_MAIN_SLOT && slots.indexOf(trimmed) < 0) {
      slots.push(trimmed);
    }
  }
  return slots;
}

/**
 * The slot to bring forward, wrapping at both ends so one key toggles between
 * two windows. '' when the focused window is not one of ours or there is
 * nowhere to go.
 */
export function appWindowSwitchTarget(slots: string[], focused: string,
  direction: AppWindowSwitchDirection): string {
  if (slots.length < 2) { return ''; }
  const index: number = slots.indexOf(focused);
  if (index < 0) { return ''; }
  const step: number = direction === 'next' ? 1 : slots.length - 1;
  return slots[(index + step) % slots.length];
}

/** The shortcut is only live while a session window exists, so the host list alone keeps every key. */
export function appWindowSwitchHotkeysWanted(sessionWindowCount: number): boolean {
  return sessionWindowCount > 0;
}
