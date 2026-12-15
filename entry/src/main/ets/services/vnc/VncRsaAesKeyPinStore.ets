import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { normalizeVncRsaAesFingerprint } from './VncRsaAesTrustPolicy';

/**
 * Device-local pins for VNC servers that use RSA-AES (RealVNC / TigerVNC): SHA-256 of the server's RSA public key
 * (DER SubjectPublicKeyInfo). Never synced: a pin is trust the user granted on this device. The key binds the
 * account, the host record and the endpoint binding, so a host whose address or port changes is checked again.
 */
const STORE_NAME: string = 'vnc_rsa_aes_pins';
const KEY_PREFIX: string = 'pin:';

/** endpointBinding: the VNC endpoint binding fingerprint (transport, address, port, gateway) of the connect. */
export function vncRsaAesPinKey(userId: string, hostId: string, endpointBinding: string): string {
  return KEY_PREFIX + [userId.trim(), hostId.trim(), endpointBinding.trim().toLowerCase()].join('|');
}

export function loadVncRsaAesPin(context: common.Context, key: string): string {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    return normalizeVncRsaAesFingerprint(prefs.getSync(key, '') as string);
  } catch (_error) {
    return '';
  }
}

export function saveVncRsaAesPin(context: common.Context, key: string, fingerprint: string): boolean {
  const normalized: string = normalizeVncRsaAesFingerprint(fingerprint);
  if (normalized === '') { return false; }
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    prefs.putSync(key, normalized);
    prefs.flushSync();
    return true;
  } catch (_error) {
    return false;
  }
}

/** Forget every pin of one host (all endpoints), e.g. from the host editor. */
export function forgetVncRsaAesPins(context: common.Context, userId: string, hostId: string): boolean {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const prefix: string = KEY_PREFIX + userId.trim() + '|' + hostId.trim() + '|';
    const all: Record<string, Object> = prefs.getAllSync() as Record<string, Object>;
    Object.keys(all).forEach((key: string): void => {
      if (key.startsWith(prefix)) { prefs.deleteSync(key); }
    });
    prefs.flushSync();
    return true;
  } catch (_error) {
    return false;
  }
}

/** Distinct fingerprints pinned for this host at any endpoint (an address or port change keeps the trust). */
export function vncRsaAesHostPins(context: common.Context, userId: string, hostId: string): string[] {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const prefix: string = KEY_PREFIX + userId.trim() + '|' + hostId.trim() + '|';
    const all: Record<string, Object> = prefs.getAllSync() as Record<string, Object>;
    const found: string[] = [];
    Object.keys(all).forEach((key: string): void => {
      if (!key.startsWith(prefix)) { return; }
      const value: string = normalizeVncRsaAesFingerprint(String(all[key]));
      if (value !== '' && found.indexOf(value) < 0) { found.push(value); }
    });
    return found;
  } catch (_error) {
    return [];
  }
}

/**
 * Pin to enforce for a connect: the endpoint's own pin, else the host's single pin from another endpoint. Using
 * the host-wide pin keeps an impostor at a new address on the "key changed" path and keeps RA2 downgrade
 * protection after DHCP or port changes.
 */
export function resolveVncRsaAesPin(context: common.Context, key: string, userId: string, hostId: string): string {
  const exact: string = loadVncRsaAesPin(context, key);
  if (exact !== '') { return exact; }
  const hostPins: string[] = vncRsaAesHostPins(context, userId, hostId);
  return hostPins.length === 1 ? hostPins[0] : '';
}

export function hasVncRsaAesPins(context: common.Context, userId: string, hostId: string): boolean {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const prefix: string = KEY_PREFIX + userId.trim() + '|' + hostId.trim() + '|';
    const all: Record<string, Object> = prefs.getAllSync() as Record<string, Object>;
    return Object.keys(all).some((key: string): boolean => key.startsWith(prefix));
  } catch (_error) {
    return false;
  }
}
