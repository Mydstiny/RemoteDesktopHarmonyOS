/** What the session 键盘 button opens and when the collapsed system keyboard leaves a ball. */

export type RemoteKeyboardSurfaceChoice = 'system' | 'windows' | 'mac';
export type RemoteKeyboardButtonAction = 'close' | 'panel' | 'open';

export const REMOTE_KEYBOARD_LAST_SURFACE_KEY: string = 'remoteKeyboardLastSurface';
export const REMOTE_KEYBOARD_QUICK_OPEN_HINT_KEY: string = 'remoteKeyboardQuickOpenHintShown';

export function normalizeRemoteKeyboardSurfaceChoice(value: string | undefined): RemoteKeyboardSurfaceChoice {
  return value === 'windows' || value === 'mac' ? value : 'system';
}

/** A tap closes an open keyboard. Phones and pads then open it directly; a PC, usually with real keys, keeps the panel. */
export function remoteKeyboardButtonAction(deviceClass: string, surfaceOpen: boolean,
  panelOpen: boolean): RemoteKeyboardButtonAction {
  if (surfaceOpen) { return 'close'; }
  return panelOpen || deviceClass === 'pc' ? 'panel' : 'open';
}

/** The keyboard used last, or the system keyboard where that one does not exist on this connection. */
export function remoteKeyboardQuickTarget(last: RemoteKeyboardSurfaceChoice, softAvailable: boolean,
  macAvailable: boolean): RemoteKeyboardSurfaceChoice {
  if (!softAvailable || last === 'system') { return 'system'; }
  return last === 'mac' && !macAvailable ? 'windows' : last;
}

/** Only the keyboard's own hide raises the ball: a keyboard the user closed from the toolbar is meant to be gone. */
export function remoteKeyboardBallRaisedBy(source: string): boolean {
  return source === 'ime';
}

export interface RemoteKeyboardBallContext {
  raised: boolean;
  connected: boolean;
  keyboardOpen: boolean;
  softKeyboardOpen: boolean;
  virtualInput: boolean;
  readOnly: boolean;
  modalOwnsInput: boolean;
}

export function remoteKeyboardBallShows(context: RemoteKeyboardBallContext): boolean {
  return context.raised && context.connected && !context.keyboardOpen && !context.softKeyboardOpen &&
    context.virtualInput && !context.readOnly && !context.modalOwnsInput;
}
