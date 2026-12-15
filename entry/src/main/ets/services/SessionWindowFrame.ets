/** A session window's place on the display, relative to its size (0..1), or full screen. */
export interface WorkspaceFrame { x: number; y: number; w: number; h: number; fullscreen: boolean; }

export interface WorkspaceWindowRect { left: number; top: number; width: number; height: number; }

/** Converts a saved relative frame into a pixel window rectangle on the given display, respecting minimum sizes. */
export function workspaceWindowRect(frame: WorkspaceFrame, displayWidth: number, displayHeight: number,
  minWidth: number, minHeight: number): WorkspaceWindowRect {
  const w: number = Math.max(1, displayWidth);
  const h: number = Math.max(1, displayHeight);
  if (frame.fullscreen) { return { left: 0, top: 0, width: Math.round(w), height: Math.round(h) }; }
  const width: number = Math.min(w, Math.max(minWidth, Math.round(frame.w * w)));
  const height: number = Math.min(h, Math.max(minHeight, Math.round(frame.h * h)));
  const left: number = Math.max(0, Math.min(w - width, Math.round(frame.x * w)));
  const top: number = Math.max(0, Math.min(h - height, Math.round(frame.y * h)));
  return { left, top, width, height };
}
