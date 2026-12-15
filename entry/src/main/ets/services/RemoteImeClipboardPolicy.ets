/**
 * RemoteImeClipboardPolicy.ets - committed IME text that goes through the RDP clipboard.
 *
 * RDP sends committed IME text as Unicode keyboard events. Windows accepts any
 * code point. Linux servers (gnome-remote-desktop on Wayland, xrdp) inject a
 * keysym through the current XKB keymap, so code points outside that keymap,
 * such as Chinese, are dropped while ASCII still arrives. For such hosts the
 * user can send non-ASCII text by publishing it to the remote clipboard and
 * pressing Ctrl+V there. The choice is remembered per host on this device.
 */

/** Device-local key prefix; the host id follows. */
export const RDP_IME_CLIPBOARD_KEY_PREFIX: string = 'rdpImeTextViaClipboard:';

export function rdpImeClipboardSettingKey(hostId: string): string {
  return RDP_IME_CLIPBOARD_KEY_PREFIX + hostId.trim();
}

/** Text with any code unit outside printable ASCII. */
export function remoteImeTextHasNonAscii(text: string): boolean {
  for (let i: number = 0; i < text.length; i++) {
    const code: number = text.charCodeAt(i);
    if (code > 0x7E) { return true; }
  }
  return false;
}

/** Only RDP, only when switched on for the host, only for text the keymap may lack. */
export function remoteImeTextUsesClipboard(protocol: string, enabled: boolean, text: string): boolean {
  return protocol === 'rdp' && enabled && text.length > 0 && remoteImeTextHasNonAscii(text);
}
