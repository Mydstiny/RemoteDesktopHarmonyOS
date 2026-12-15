import { ExtensionLoader } from './ExtensionLoader';

/**
 * Whether this build honours the per-host RDP graphics mode (Debug, or a release configured with
 * REMOTEDESK_RDP_GRAPHICS_MODE_RELEASE). When it does not, every graphics-mode entry is hidden, nothing is written and
 * every connection asks for auto. The native side answers from the same build switch, so the two never disagree.
 */
export function rdpGraphicsModeBuildAllowed(): boolean {
  try { return ExtensionLoader.getInstance().rdpGraphicsModeBuildAllowed(); } catch (_error) { return false; }
}
