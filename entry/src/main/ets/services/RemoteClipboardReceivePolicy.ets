/** Preference: pull copied files and pictures on their own. Off by default, and kept on this device. */
export const REMOTE_CLIPBOARD_AUTO_RECEIVE_KEY: string = 'remoteClipboardAutoReceive';

/**
 * What a remote copy of files or rich content does here:
 * receive – download it; receiveText – only its text; offer – wait for the user's tap;
 * panel – the file panel receives it (phone, tablet); ignore – nothing on this device takes it.
 */
export type RemoteClipboardReceiveAction = 'receive' | 'receiveText' | 'offer' | 'panel' | 'ignore';

export interface RemoteClipboardReceiveState {
  kind: 'files' | 'rich';
  protocol: string;
  /** A PC, or a tablet in PC mode: copied files can go to the system clipboard. */
  desktop: boolean;
  automatic: boolean;
  /** The user asked for this very copy. */
  accepted: boolean;
  textOffered: boolean;
  imageOffered: boolean;
}

/** Text always follows on its own; files and pictures are downloaded only when asked for or set to automatic. */
export function remoteClipboardReceiveAction(state: RemoteClipboardReceiveState): RemoteClipboardReceiveAction {
  const wanted: boolean = state.automatic || state.accepted;
  if (state.kind === 'files') {
    if (!state.desktop) { return state.protocol === 'rdp' ? 'panel' : 'ignore'; }
    if (state.protocol !== 'rdp' && state.protocol !== 'rustdesk') { return 'ignore'; }
    return wanted ? 'receive' : 'offer';
  }
  if (state.protocol !== 'rdp') { return 'ignore'; }
  if (wanted) { return 'receive'; }
  // A copied table or document also offers a picture of itself; its text is what the user copied.
  if (state.textOffered) { return 'receiveText'; }
  return state.imageOffered ? 'offer' : 'receive';
}

/** One remote copy of one native session. */
export function remoteClipboardContentKey(nativeGeneration: number, sequence: number): string {
  return nativeGeneration.toString() + ':' + sequence.toString();
}
