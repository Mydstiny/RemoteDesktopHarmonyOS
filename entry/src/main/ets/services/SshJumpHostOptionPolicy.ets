import { RemoteHost } from '../model/RemoteHost';
import { SshJumpHop } from '../types/rdpnapi';
import { SshHostKeyPins, sshHostKeyPinsForRoute } from './SshHostKeyTrustPolicy';
import { SshProxyHopDraft } from './SshProxyEditorPolicy';
import { resolveSshProxyRuntimePlan } from './SshProxyRuntimePolicy';
import { isRustDeskTunnelHostId } from './rustdesktunnel/RustDeskTunnelRoutePolicy';

/** A saved SSH host that can be used as a jump host. */
export interface SshJumpHostOption {
  hostId: string;
  label: string;
  host: string;
  port: number;
  username: string;
  useKey: boolean;
  keyId: string;
  /** Empty until the person has confirmed this host's key by connecting to it. */
  fingerprintSha256: string;
}

/** A hop is dialled directly, so only hosts that are themselves reached directly can be one. */
function reachedDirectly(host: RemoteHost): boolean {
  return host.protocol === 'ssh' && !isRustDeskTunnelHostId(host.id) && host.host.trim().length > 0 &&
    host.username.trim().length > 0 && (host.sshProxyType === 'direct' || host.proxyHost.trim().length === 0);
}

function trustedFingerprint(host: RemoteHost): string {
  const pins: SshHostKeyPins = sshHostKeyPinsForRoute(host, resolveSshProxyRuntimePlan(host, null));
  return pins.trusted ? pins.fingerprintSha256 : '';
}

/**
 * The saved hosts offered as a jump host; `targetHostId` is the host being edited. A locked host hides its address
 * until the person unlocks it, so it is not listed.
 */
export function sshJumpHostOptions(hosts: RemoteHost[], targetHostId: string): SshJumpHostOption[] {
  return hosts.filter((host: RemoteHost): boolean => reachedDirectly(host) && !host.locked &&
    host.id !== targetHostId)
    .map((host: RemoteHost): SshJumpHostOption => ({
      hostId: host.id, label: host.label.trim().length > 0 ? host.label.trim() : host.host.trim(),
      host: host.host.trim(), port: host.port, username: host.username.trim(), useKey: host.sshUseKey,
      keyId: host.sshUseKey ? host.sshKeyId : '', fingerprintSha256: trustedFingerprint(host)
    }));
}

export function sshJumpHostOptionSelected(hop: SshProxyHopDraft, option: SshJumpHostOption): boolean {
  return hop.host.trim() === option.host && hop.portText.trim() === option.port.toString() &&
    hop.username.trim() === option.username;
}

/** Fill a hop from a saved host. No secret is copied: the hop keeps only a reference to the key. */
export function applySshJumpHostOption(hop: SshProxyHopDraft, option: SshJumpHostOption): void {
  hop.label = option.label;
  hop.host = option.host;
  hop.portText = option.port.toString();
  hop.username = option.username;
  hop.authMethod = option.useKey ? 'publickey' : 'password';
  hop.keyId = option.keyId;
  hop.expectedHostKeyFingerprintSha256 = option.fingerprintSha256;
}

/**
 * The saved password of the host behind a hop, so a hop picked from the list does not ask for it again. Only for the
 * very same server (address, user and confirmed host key) and never for a host behind the app's lock.
 */
export function savedSshJumpPassword(hosts: RemoteHost[], hop: SshJumpHop): string {
  const fingerprint: string = (hop.expectedHostKeyFingerprintSha256 || '').trim();
  if (fingerprint.length === 0) { return ''; }
  for (let index: number = 0; index < hosts.length; index++) {
    const host: RemoteHost = hosts[index];
    if (reachedDirectly(host) && !host.locked && !host.sshUseKey && host.password.length > 0 &&
      host.host.trim() === hop.host && host.port === hop.port && host.username.trim() === hop.username &&
      trustedFingerprint(host) === fingerprint) {
      return host.password;
    }
  }
  return '';
}
