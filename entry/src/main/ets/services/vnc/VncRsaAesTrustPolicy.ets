import { t } from '../i18n/I18nService';
/**
 * RealVNC / TigerVNC RSA-AES (RFB security types 5, 6, 129, 130): server-key trust markers and user-facing copy.
 *
 * The native engine stops before sending any client data when the server's RSA key is not pinned
 * (E-VNC-RA2-TRUST-REQUIRED) or differs from the pin (E-VNC-RA2-KEY-CHANGED); both carry the SHA-256 of the
 * key's DER SubjectPublicKeyInfo. The page asks the user, stores the pin on this device, and reconnects with it.
 */

export type VncRsaAesTrustKind = 'none' | 'trust_required' | 'key_changed';

export interface VncRsaAesTrustRequest {
  kind: VncRsaAesTrustKind;
  /** 64 lowercase hex digits, or '' when the marker carried none. */
  fingerprint: string;
  keyBits: number;
}

export interface VncRsaAesFailureCopy {
  title: string;
  detail: string;
  code: string;
}

const NO_REQUEST: VncRsaAesTrustRequest = { kind: 'none', fingerprint: '', keyBits: 0 };

/**
 * The one-time password of an RFB attempt, kept in page memory only while that attempt may still stop at the
 * server-key trust dialog. Trusting the key hands it back to the host list's credential preflight bound to the same
 * endpoint and account generation, so the user does not type it again; any other outcome drops it.
 */
export interface VncRsaAesRetryCredential {
  userId: string;
  hostId: string;
  password: string;
  endpointBindingFingerprint: string;
  accountOwnerScopeId: string;
  accountGeneration: number;
}

/** Null unless the user typed the password for this attempt (a saved one is read again anyway). */
export function vncRsaAesRetryCredentialFor(transientProvided: boolean, appleHp: boolean, userId: string,
  hostId: string, password: string, endpointBindingFingerprint: string, accountOwnerScopeId: string,
  accountGeneration: number): VncRsaAesRetryCredential | null {
  if (!transientProvided || appleHp || userId.trim() === '' || hostId.trim() === '' ||
    endpointBindingFingerprint.trim() === '' || accountOwnerScopeId.trim() === '' || accountGeneration <= 0) {
    return null;
  }
  return {
    userId: userId.trim(), hostId: hostId.trim(), password,
    endpointBindingFingerprint: endpointBindingFingerprint.trim(),
    accountOwnerScopeId: accountOwnerScopeId.trim(), accountGeneration
  };
}

/** RealVNC Server settings that let this client connect when the server only offers RealVNC-private schemes. */
export const REALVNC_DIRECT_SETTINGS: string =
  '在 RealVNC Server 的「选项 → 安全」中把 Authentication 改为「VNC password」，Encryption 改为「Prefer off」，' +
  '并在本应用把这台主机的安全策略设为「可信网络」';

function isHex(ch: string): boolean {
  return (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F');
}

/** 64 hex digits, separators (':', ' ', '-') ignored; returns lowercase or ''. */
export function normalizeVncRsaAesFingerprint(value: string): string {
  let out: string = '';
  for (let index = 0; index < value.length; index++) {
    const ch: string = value.charAt(index);
    if (ch === ':' || ch === ' ' || ch === '-') { continue; }
    if (!isHex(ch)) { return ''; }
    out += ch.toLowerCase();
  }
  return out.length === 64 ? out : '';
}

function markerValue(message: string, marker: string): string {
  const start: number = message.indexOf(marker);
  if (start < 0) { return ''; }
  let end: number = start + marker.length;
  while (end < message.length) {
    const ch: string = message.charAt(end);
    if (ch === ';' || ch === ' ' || ch === ']' || ch === ',' || ch === '\n') { break; }
    end++;
  }
  return message.substring(start + marker.length, end);
}

export function parseVncRsaAesTrustRequest(message: string): VncRsaAesTrustRequest {
  let kind: VncRsaAesTrustKind = 'none';
  let fingerprint: string = '';
  if (message.indexOf('E-VNC-RA2-KEY-CHANGED') >= 0) {
    kind = 'key_changed';
    fingerprint = normalizeVncRsaAesFingerprint(markerValue(message, 'VNC_RA2_KEY_CHANGED:'));
  } else if (message.indexOf('E-VNC-RA2-TRUST-REQUIRED') >= 0) {
    kind = 'trust_required';
    fingerprint = normalizeVncRsaAesFingerprint(markerValue(message, 'VNC_RA2_TRUST_REQUIRED:'));
  }
  if (kind === 'none' || fingerprint === '') { return NO_REQUEST; }
  const bits: number = parseInt(markerValue(message, 'VNC_RA2_KEY_BITS:'), 10);
  return { kind, fingerprint, keyBits: isNaN(bits) || bits < 0 ? 0 : bits };
}

/** "ab12 cd34 …" in 4-digit groups, upper case, for reading aloud against the server's own display. */
export function formatVncRsaAesFingerprint(fingerprint: string): string {
  const normalized: string = normalizeVncRsaAesFingerprint(fingerprint);
  if (normalized === '') { return ''; }
  const groups: string[] = [];
  for (let index = 0; index < normalized.length; index += 4) {
    groups.push(normalized.substring(index, index + 4).toUpperCase());
  }
  return groups.join(' ');
}

export function vncRsaAesTrustDialogTitle(request: VncRsaAesTrustRequest): string {
  return request.kind === 'key_changed' ? t('vnc.vncrsaaestrustpolicy.7fe2cb', undefined, 'VNC 服务器公钥已变化') : t('vnc.vncrsaaestrustpolicy.23cb47', undefined, '首次连接：确认 VNC 服务器公钥');
}

export function vncRsaAesTrustDialogMessage(request: VncRsaAesTrustRequest, hostLabel: string): string {
  const keyLine: string = (request.keyBits > 0 ? 'RSA ' + request.keyBits.toString() + t('vnc.vncrsaaestrustpolicy.c8dd7b', undefined, ' 位公钥 SHA-256：\n') :
    t('vnc.vncrsaaestrustpolicy.db6aef', undefined, 'RSA 公钥 SHA-256：\n')) + formatVncRsaAesFingerprint(request.fingerprint);
  if (request.kind === 'key_changed') {
    return t('common.punct.quote_open', undefined, '「') + hostLabel + t('vnc.vncrsaaestrustpolicy.a1c1d2', undefined, '」出示的公钥与上次信任的不同，连接已停止，密码没有发送。\n\n') + keyLine +
      t('vnc.vncrsaaestrustpolicy.cbd26c', undefined, '\n\n重装或重置过 VNC Server 时公钥会变化；否则可能有人在冒充这台主机。核对无误后再信任新公钥。');
  }
  return t('common.punct.quote_open', undefined, '「') + hostLabel + t('vnc.vncrsaaestrustpolicy.fb80f1', undefined, '」使用 RSA-AES 加密（RealVNC / TigerVNC）。请与服务器上显示的公钥指纹核对：\n\n') + keyLine +
    t('vnc.vncrsaaestrustpolicy.7516da', undefined, '\n\n信任后会保存在本机，以后公钥变化时会提醒你。');
}

/** Copy for the RSA-AES failure markers; null for anything else. */
export function diagnoseVncRsaAesFailure(message: string): VncRsaAesFailureCopy | null {
  if (message.indexOf('E-VNC-RA2-UNSUPPORTED') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.09e5c4', undefined, 'RealVNC Server 的认证方式暂不支持'),
      detail: t('vnc.vncrsaaestrustpolicy.cad823', undefined, '服务器只提供 RealVNC 私有的加密或登录方式（如 RA2r、单点登录），本应用无法使用。可以') +
        REALVNC_DIRECT_SETTINGS + t('vnc.vncrsaaestrustpolicy.621cc1', undefined, '。注意：这样连接画面不加密，只建议在局域网或 VPN、SSH 隧道内使用。') +
        t('vnc.vncrsaaestrustpolicy.c632b3', undefined, '直连需要 RealVNC 订阅包含直接连接功能。'),
      code: 'E-VNC-RA2-UNSUPPORTED'
    };
  }
  if (message.indexOf('E-VNC-RA2-KEY-CHANGED') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.7fe2cb', undefined, 'VNC 服务器公钥已变化'),
      detail: t('vnc.vncrsaaestrustpolicy.2e7062', undefined, '服务器出示的 RSA 公钥与上次信任的不同，连接已停止，密码没有发送。确认服务器重装或重置过后，可重新信任新公钥。'),
      code: 'E-VNC-RA2-KEY-CHANGED'
    };
  }
  if (message.indexOf('E-VNC-RA2-TRUST-REQUIRED') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.5305eb', undefined, '需要确认 VNC 服务器公钥'),
      detail: t('vnc.vncrsaaestrustpolicy.0c9a06', undefined, '这台服务器使用 RSA-AES 加密，首次连接需要核对并信任它的公钥。'),
      code: 'E-VNC-RA2-TRUST-REQUIRED'
    };
  }
  if (message.indexOf('E-VNC-RA2-DOWNGRADE') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.5fd4fc', undefined, 'VNC 服务器不再提供加密连接'),
      detail: t('vnc.vncrsaaestrustpolicy.e1cbbe', undefined, '这台主机之前用 RSA-AES 加密连接过，这次却只提供更弱的认证方式，连接已停止，密码没有发送。') +
        t('vnc.vncrsaaestrustpolicy.e073c5', undefined, '可能有人在篡改网络数据；如果你确实关掉了服务器的加密，请在主机编辑页「忘记服务器公钥」后再连接。'),
      code: 'E-VNC-RA2-DOWNGRADE'
    };
  }
  if (message.indexOf('E-VNC-RA2-USERNAME-REQUIRED') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.17a5ab', undefined, 'VNC 服务器要求用户名'),
      detail: t('vnc.vncrsaaestrustpolicy.7d4eec', undefined, '服务器要求用系统账户登录（用户名 + 密码）。请在主机编辑页填写用户名，密码填该账户的登录密码；') +
        t('vnc.vncrsaaestrustpolicy.eab23c', undefined, '或在 RealVNC Server 把 Authentication 改为「VNC password」后只用 VNC 密码。'),
      code: 'E-VNC-RA2-USERNAME-REQUIRED'
    };
  }
  if (message.indexOf('E-VNC-RA2-HASH-MISMATCH') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.6c6527', undefined, 'VNC 加密握手校验失败'),
      detail: t('vnc.vncrsaaestrustpolicy.efc1b2', undefined, '双方的密钥确认不一致，连接已停止，密码没有发送。可能是网络中有设备篡改了数据，请换一个网络或经 VPN 重试。'),
      code: 'E-VNC-RA2-HASH-MISMATCH'
    };
  }
  if (message.indexOf('E-VNC-RA2-INVALID-PIN') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.0df0dc', undefined, '已保存的服务器公钥无效'),
      detail: t('vnc.vncrsaaestrustpolicy.fe5b7e', undefined, '本机保存的公钥指纹已损坏。请在主机编辑页「忘记服务器公钥」后重新连接并核对。'),
      code: 'E-VNC-RA2-INVALID-PIN'
    };
  }
  if (message.indexOf('E-VNC-RA2-') >= 0) {
    return {
      title: t('vnc.vncrsaaestrustpolicy.60ec53', undefined, 'VNC 加密连接失败'),
      detail: t('vnc.vncrsaaestrustpolicy.a29d7c', undefined, 'RSA-AES 加密握手或传输出错，连接已断开。请重试；反复出现时可把诊断信息发给开发者。'),
      code: 'E-VNC-RA2'
    };
  }
  return null;
}
