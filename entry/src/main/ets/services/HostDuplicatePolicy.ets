/**
 * 主机副本（复制主机）: which hosts can be copied and what a copy keeps.
 *
 * A copy keeps every setting of the source (address, credentials, gateway, proxy, 虚拟组网 link, group, icon, lock)
 * and starts a fresh identity: new id, no sync revision, no history, no trust decisions. Trust (SSH host keys, RDP
 * certificates) is a statement about the exact peer the user confirmed, so the copy confirms its own on first connect.
 * Server Pro address-book management and LAN discovery bind a record to one peer, so the copy is a manual host.
 *
 * Pure: the caller supplies the new id and the time, and decides the special host kinds (RustDesk tunnel, VNC records
 * kept from the old Apple mode) from their own services.
 */
import { ConnectionHealth, RemoteHost } from '../model/RemoteHost';
import { isRustDeskMobilePlatform } from './RemoteOrientationPolicy';

/** How a host is copied: as a remotehosts record, as a VNC record, or not at all. */
export type HostDuplicateRoute = 'remote' | 'vnc' | 'none';

/** Facts about a host card that only the page's services know. */
export interface HostDuplicateFacts {
  /** An SSH-over-RustDesk tunnel host (rdssh: id): its address is a placeholder of the linked RustDesk host. */
  rustDeskTunnel: boolean;
  /** A VNC card of the standard RFB kind (cards kept from the old Apple mode are not copied). */
  vncStandard: boolean;
  /** A VNC card kept from the old Apple mode (`vncConnectionMode` 'apple_hp', stored data only). */
  vncAppleHp: boolean;
}

export function hostDuplicateRoute(protocol: string, facts: HostDuplicateFacts): HostDuplicateRoute {
  if (facts.rustDeskTunnel || facts.vncAppleHp) { return 'none'; }
  if (protocol === 'vnc') { return facts.vncStandard ? 'vnc' : 'none'; }
  if (protocol === 'rdp' || protocol === 'ssh' || protocol === 'rustdesk') { return 'remote'; }
  // moonlight (pairing identity) and anything newer are not copied.
  return 'none';
}

/** 「<原名> 副本」; an empty source label gives the suffix alone. */
export function hostDuplicateLabel(sourceLabel: string, suffix: string): string {
  const base: string = sourceLabel.trim();
  return base === '' ? suffix : base + ' ' + suffix;
}

/**
 * The record a copy starts from. Secrets come along as plaintext from the source's runtime view (the caller makes
 * sure the encrypted store is unlocked first); the store encrypts them again under the new id.
 */
export function prepareHostDuplicate(source: RemoteHost, label: string, newId: string, nowMs: number): RemoteHost {
  const copy: RemoteHost = source.runtimeClone();
  copy.id = newId;
  copy.label = label;
  copy.userId = source.userId;
  copy.syncVersion = 0;
  copy.createdAt = nowMs;
  copy.sortOrder = source.sortOrder;
  // History and health belong to the source.
  copy.lastConnected = 0;
  copy.lastHealth = ConnectionHealth.UNKNOWN;
  copy.lastLatency = 0;
  // SSH host-key trust (target and ProxyJump hop) is per confirmed peer.
  copy.sshHostKeyAlgorithm = '';
  copy.sshHostKeyFingerprintSha256 = '';
  copy.sshHostKeyRawBase64 = '';
  copy.sshHostKeyTrustedAt = 0;
  copy.sshHostKeyTrustMode = 0;
  copy.sshHostKeyRouteIdentity = '';
  copy.sshJumpHostKeyAlgorithm = '';
  copy.sshJumpHostKeyFingerprintSha256 = '';
  copy.sshJumpHostKeyRawBase64 = '';
  copy.sshJumpHostKeyTrustedAt = 0;
  copy.sshJumpHostKeyTrustMode = 0;
  // RDP target and gateway certificate trust.
  copy.rdpCertificateFingerprintSha256 = '';
  copy.rdpCertificateSubject = '';
  copy.rdpCertificateIssuer = '';
  copy.rdpCertificateCommonName = '';
  copy.rdpCertificateNotBeforeMs = 0;
  copy.rdpCertificateNotAfterMs = 0;
  copy.rdpCertificateTrustedAt = 0;
  copy.rdpCertificateTrustMode = 0;
  copy.rdpCertificateAllowUntrustedRoot = false;
  copy.rdpCertificateAllowHostMismatch = false;
  copy.rdpCertificateRouteIdentity = '';
  copy.rdpGatewayCertificateFingerprintSha256 = '';
  copy.rdpGatewayCertificateSubject = '';
  copy.rdpGatewayCertificateIssuer = '';
  copy.rdpGatewayCertificateCommonName = '';
  copy.rdpGatewayCertificateNotBeforeMs = 0;
  copy.rdpGatewayCertificateNotAfterMs = 0;
  copy.rdpGatewayCertificateTrustedAt = 0;
  copy.rdpGatewayCertificateTrustMode = 0;
  copy.rdpGatewayCertificateAllowUntrustedRoot = false;
  copy.rdpGatewayCertificateAllowHostMismatch = false;
  copy.rdpGatewayCertificateRouteIdentity = '';
  // Server Pro address-book management: the copy is the user's own host.
  copy.sourceType = 'manual';
  copy.rustdeskProManaged = false;
  copy.rustdeskProAccountId = '';
  copy.rustdeskProPeerId = '';
  copy.rustdeskProPlatform = '';
  copy.rustdeskProLastSeenAt = 0;
  copy.rustdeskProSyncError = '';
  // A Pro platform decided the control target; keep that choice as an explicit manual one.
  if (source.protocol === 'rustdesk' && source.rustdeskProManaged && source.sourceType === 'rustdesk_pro' &&
    source.rustdeskProPlatform.trim() !== '') {
    const phone: boolean = isRustDeskMobilePlatform(source.rustdeskProPlatform);
    copy.rustdeskTargetDevice = phone ? 'phone' : 'computer';
    copy.rustdeskPhoneChoiceVersion = phone ? 1 : 0;
  }
  // Legacy 2FA migration markers are the source's; the binding itself is written for the new id after the save.
  copy.rustdeskTotpLegacyDeviceId = '';
  copy.rustdeskTotpLegacySource = '';
  // LAN discovery binds a record to one discovered peer; the copy keeps the address as typed.
  copy.lanAddressMode = 'manual';
  copy.lanDiscoveryIdentity = '';
  copy.lanLastResolvedAt = 0;
  return copy;
}
