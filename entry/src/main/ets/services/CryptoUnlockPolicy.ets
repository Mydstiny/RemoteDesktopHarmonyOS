/**
 * CryptoUnlockPolicy.ets — 端到端加密解锁的结果分类、提示文案与指纹/面容快捷解锁的本机绑定规则。
 * 纯函数，不访问存储或系统能力，供 DataCrypto、快捷解锁服务与界面共用。
 */

import { RemoteHost } from '../model/RemoteHost';
import { t } from './i18n/I18nService';

/** Why an unlock attempt ended; the UI maps each to its own message instead of a blanket “密码错误”. */
export type CryptoUnlockStatus = 'ok' | 'wrong_password' | 'locked_out' | 'params_missing' |
  'stale' | 'persist_failed' | 'error' | 'params_invalid';

export const CRYPTO_KDF_MIN_ITERATIONS: number = 100000;
export const CRYPTO_KDF_MAX_ITERATIONS: number = 2000000;
export const CRYPTO_KDF_ITERATIONS_INVALID: number = -1;

/**
 * Iterations to derive with, from what the parameters store: nothing means the legacy
 * count. A value out of range is damage or a hostile cloud record, and deriving with
 * it could freeze the app for minutes or look like a wrong password forever.
 */
export function cryptoKdfIterations(stored: string, legacy: number, version: string = ''): number {
  if (version !== '' && version !== '1' && version !== '2') { return CRYPTO_KDF_ITERATIONS_INVALID; }
  if (stored === '') { return version === '2' ? CRYPTO_KDF_ITERATIONS_INVALID : legacy; }
  if (!/^[0-9]+$/.test(stored)) { return CRYPTO_KDF_ITERATIONS_INVALID; }
  const value: number = Number(stored);
  return Number.isSafeInteger(value) && value >= CRYPTO_KDF_MIN_ITERATIONS &&
    value <= CRYPTO_KDF_MAX_ITERATIONS ? value : CRYPTO_KDF_ITERATIONS_INVALID;
}

export interface CryptoUnlockOutcome {
  status: CryptoUnlockStatus;
  /** Password attempts left before the temporary lockout; only for wrong_password. */
  remainingAttempts: number;
  /** Seconds until another attempt is accepted; only for locked_out. */
  retryAfterSeconds: number;
  detail: string;
}

export function cryptoUnlockOutcome(status: CryptoUnlockStatus, remainingAttempts: number,
  retryAfterSeconds: number, detail: string): CryptoUnlockOutcome {
  return { status, remainingAttempts, retryAfterSeconds, detail };
}

/** Message for a failed password unlock; '' for success. */
export function cryptoUnlockFailureMessage(outcome: CryptoUnlockOutcome): string {
  switch (outcome.status) {
    case 'ok':
      return '';
    case 'wrong_password':
      return outcome.remainingAttempts > 0
        ? t('keyvault_crypto.cryptounlockpolicy.81906b', undefined, '主密码不正确，还可尝试 ') + outcome.remainingAttempts.toString() + t('keyvault_crypto.cryptounlockpolicy.attempts_suffix', undefined, ' 次')
        : t('keyvault_crypto.cryptounlockcoordinator.18a183', undefined, '主密码不正确');
    case 'locked_out':
      return t('keyvault_crypto.cryptounlockpolicy.a7e359', undefined, '尝试次数过多，请 ') + Math.max(1, outcome.retryAfterSeconds).toString() + t('keyvault_crypto.cryptounlockpolicy.7b3d1d', undefined, ' 秒后再试');
    case 'params_missing':
      return t('keyvault_crypto.cryptounlockpolicy.40d7b0', undefined, '本机还没有收到加密参数：请确认已登录启用加密时的华为账号，并在「云同步」完成同步后再解锁');
    case 'params_invalid':
      return t('keyvault_crypto.cryptounlockpolicy.13dc34', undefined, '加密参数已损坏，无法解锁。可以重新同步云端数据后再试，或在设置中重置加密');
    case 'stale':
      return t('keyvault_crypto.cryptounlockpolicy.c81d4a', undefined, '账号或数据正在切换，解锁已取消，请稍后重试');
    case 'persist_failed':
      return t('keyvault_crypto.cryptounlockpolicy.20aa29', undefined, '密码正确，但本机数据库暂时无法记录解锁状态，请稍后重试');
    default:
      return outcome.detail !== '' ? t('keyvault_crypto.cryptounlockpolicy.f8ce1c', undefined, '解锁失败：') + outcome.detail : t('keyvault_crypto.cryptounlockdialog.641511', undefined, '解锁失败，请重试');
  }
}

/**
 * Device-only record of a DEK wrapped by a biometric-bound HUKS key. Never synced or backed up.
 * version 1: AES-256-CBC/PKCS7, iv = 16-byte IV, aad = '' (records written before 1.3.3 carry no scheme).
 * version 2: AES-256-GCM, iv = 12-byte nonce, aad = 16 bytes of associated data, wrapped = ciphertext ‖ 16-byte tag.
 */
export interface CryptoBiometricBinding {
  version: number;
  scheme: string;
  ownerScopeId: string;
  alias: string;
  iv: string;
  aad: string;
  wrapped: string;
  createdAt: number;
}

/** Legacy CBC record version (kept under this name for existing readers). */
export const CRYPTO_BIOMETRIC_BINDING_VERSION: number = 1;
export const CRYPTO_BIOMETRIC_BINDING_VERSION_CBC: number = 1;
export const CRYPTO_BIOMETRIC_BINDING_VERSION_GCM: number = 2;
export const CRYPTO_BIOMETRIC_SCHEME_CBC: string = 'AES-256-CBC';
export const CRYPTO_BIOMETRIC_SCHEME_GCM: string = 'AES-256-GCM';
export const CRYPTO_BIOMETRIC_CBC_IV_BYTES: number = 16;
export const CRYPTO_BIOMETRIC_GCM_NONCE_BYTES: number = 12;
export const CRYPTO_BIOMETRIC_GCM_AAD_BYTES: number = 16;
export const CRYPTO_BIOMETRIC_GCM_TAG_BYTES: number = 16;
/** After this many failed GCM attempts on this device the CBC binding is kept as is and no further upgrade is tried. */
export const CRYPTO_BIOMETRIC_UPGRADE_MAX_FAILURES: number = 2;

/** HUKS aliases are limited to 64 bytes; ownerScopeId is already a sha256-derived id, so a prefix of it suffices. */
export function cryptoBiometricAlias(ownerScopeId: string): string {
  const compact: string = ownerScopeId.trim().replace(/[^A-Za-z0-9_-]/g, '');
  return 'rd_crypto_bio_' + compact.slice(-40);
}

/** The GCM key lives under its own alias so the CBC key stays intact until the GCM copy has been proven. */
export function cryptoBiometricGcmAlias(ownerScopeId: string): string {
  const compact: string = ownerScopeId.trim().replace(/[^A-Za-z0-9_-]/g, '');
  return 'rd_crypto_bio2_' + compact.slice(-40);
}

export function cryptoBiometricBindingUsable(binding: CryptoBiometricBinding | null,
  ownerScopeId: string): boolean {
  if (binding === null || ownerScopeId.trim() === '') { return false; }
  if (binding.ownerScopeId !== ownerScopeId || binding.iv.length === 0 || binding.wrapped.length === 0) {
    return false;
  }
  if (binding.version === CRYPTO_BIOMETRIC_BINDING_VERSION_CBC) {
    // Records written before the GCM upgrade have no scheme field at all.
    const legacyScheme: boolean = typeof binding.scheme !== 'string' || binding.scheme === '';
    return (legacyScheme || binding.scheme === CRYPTO_BIOMETRIC_SCHEME_CBC) &&
      binding.alias === cryptoBiometricAlias(ownerScopeId);
  }
  if (binding.version === CRYPTO_BIOMETRIC_BINDING_VERSION_GCM) {
    return binding.scheme === CRYPTO_BIOMETRIC_SCHEME_GCM && typeof binding.aad === 'string' &&
      binding.aad.length > 0 &&
      binding.alias === cryptoBiometricGcmAlias(ownerScopeId);
  }
  return false;
}

/** Byte layout check on the decoded fields, before anything is handed to HUKS. */
export function cryptoBiometricLayoutValid(version: number, ivBytes: number, aadBytes: number,
  wrappedBytes: number): boolean {
  if (version === CRYPTO_BIOMETRIC_BINDING_VERSION_CBC) {
    return ivBytes === CRYPTO_BIOMETRIC_CBC_IV_BYTES && wrappedBytes > 0 &&
      wrappedBytes % CRYPTO_BIOMETRIC_CBC_IV_BYTES === 0;
  }
  if (version === CRYPTO_BIOMETRIC_BINDING_VERSION_GCM) {
    return ivBytes === CRYPTO_BIOMETRIC_GCM_NONCE_BYTES && aadBytes === CRYPTO_BIOMETRIC_GCM_AAD_BYTES &&
      wrappedBytes > CRYPTO_BIOMETRIC_GCM_TAG_BYTES;
  }
  return false;
}

function bindingFromValue(value: Record<string, Object>): CryptoBiometricBinding {
  return {
    version: typeof value['version'] === 'number' ? value['version'] as number : 0,
    scheme: typeof value['scheme'] === 'string' ? value['scheme'] as string : '',
    ownerScopeId: typeof value['ownerScopeId'] === 'string' ? value['ownerScopeId'] as string : '',
    alias: typeof value['alias'] === 'string' ? value['alias'] as string : '',
    iv: typeof value['iv'] === 'string' ? value['iv'] as string : '',
    aad: typeof value['aad'] === 'string' ? value['aad'] as string : '',
    wrapped: typeof value['wrapped'] === 'string' ? value['wrapped'] as string : '',
    createdAt: typeof value['createdAt'] === 'number' ? value['createdAt'] as number : 0
  };
}

export function parseCryptoBiometricBinding(raw: string): CryptoBiometricBinding | null {
  if (raw.trim() === '') { return null; }
  try {
    const binding: CryptoBiometricBinding = bindingFromValue(JSON.parse(raw) as Record<string, Object>);
    return binding.version > 0 ? binding : null;
  } catch (_error) {
    return null;
  }
}

export function serializeCryptoBiometricBinding(b: CryptoBiometricBinding): string {
  const record: Record<string, Object> = {
    'version': b.version, 'scheme': b.scheme, 'ownerScopeId': b.ownerScopeId, 'alias': b.alias, 'iv': b.iv,
    'aad': b.aad, 'wrapped': b.wrapped, 'createdAt': b.createdAt
  };
  return JSON.stringify(record);
}

/**
 * A GCM copy staged next to a CBC binding. It becomes the binding only after a later unlock decrypted it
 * and the plaintext's check digest equals the one taken from the CBC plaintext when it was written.
 * failures counts GCM attempts that failed on this device; binding is null when none is staged.
 */
export interface CryptoBiometricStagedUpgrade {
  binding: CryptoBiometricBinding | null;
  check: string;
  failures: number;
}

export function emptyCryptoBiometricStagedUpgrade(): CryptoBiometricStagedUpgrade {
  return { binding: null, check: '', failures: 0 };
}

export function parseCryptoBiometricStagedUpgrade(raw: string): CryptoBiometricStagedUpgrade {
  if (raw.trim() === '') { return emptyCryptoBiometricStagedUpgrade(); }
  try {
    const value: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const failures: number = typeof value['failures'] === 'number' && (value['failures'] as number) >= 0 ?
      Math.floor(value['failures'] as number) : 0;
    const check: string = typeof value['check'] === 'string' ? value['check'] as string : '';
    const binding: CryptoBiometricBinding = bindingFromValue(value);
    const staged: boolean = binding.version === CRYPTO_BIOMETRIC_BINDING_VERSION_GCM && binding.wrapped !== '';
    return { binding: staged ? binding : null, check: staged ? check : '', failures: failures };
  } catch (_error) {
    // A damaged record counts as one failed attempt so a broken store cannot loop forever.
    return { binding: null, check: '', failures: 1 };
  }
}

export function serializeCryptoBiometricStagedUpgrade(staged: CryptoBiometricStagedUpgrade): string {
  const record: Record<string, Object> = staged.binding === null ?
    { 'version': CRYPTO_BIOMETRIC_BINDING_VERSION_GCM, 'failures': staged.failures } :
    JSON.parse(serializeCryptoBiometricBinding(staged.binding)) as Record<string, Object>;
  if (staged.binding !== null) {
    record['check'] = staged.check;
    record['failures'] = staged.failures;
  }
  return JSON.stringify(record);
}

export function cryptoBiometricUpgradeAllowed(staged: CryptoBiometricStagedUpgrade): boolean {
  return staged.failures < CRYPTO_BIOMETRIC_UPGRADE_MAX_FAILURES;
}

/** Outcome of a fingerprint/face unlock attempt. */
export type CryptoBiometricUnlockStatus = 'ok' | 'not_enabled' | 'cancelled' | 'stale' | 'auth_failed' |
  'key_invalidated' | 'password_changed' | 'unavailable' | 'locked_out' | 'retry' | 'error';

/** Whether this failure means the stored binding can never work again and must be removed. */
export function cryptoBiometricFailureDropsBinding(status: CryptoBiometricUnlockStatus): boolean {
  return status === 'key_invalidated' || status === 'password_changed';
}

/** Message for a failed biometric unlock; '' when the user simply cancelled or it succeeded. */
export function cryptoBiometricFailureMessage(status: CryptoBiometricUnlockStatus): string {
  switch (status) {
    case 'ok':
    case 'cancelled':
      return '';
    case 'stale':
      return t('keyvault_crypto.cryptounlockpolicy.c81d4a', undefined, '账号或数据正在切换，解锁已取消，请稍后重试');
    case 'not_enabled':
      return t('keyvault_crypto.cryptounlockpolicy.964b27', undefined, '尚未开启指纹/面容解锁，请先用主密码解锁');
    case 'auth_failed':
      return t('keyvault_crypto.cryptounlockpolicy.0209b6', undefined, '指纹/面容验证未通过，请重试或使用主密码');
    case 'key_invalidated':
      return t('keyvault_crypto.cryptounlockpolicy.df6a32', undefined, '系统指纹/面容已变更，快捷解锁已失效；请用主密码解锁后重新开启');
    case 'password_changed':
      return t('keyvault_crypto.cryptounlockpolicy.5f96fc', undefined, '主密码已在其它设备重置或更换，快捷解锁已失效；请用新主密码解锁后重新开启');
    case 'unavailable':
      return t('keyvault_crypto.cryptounlockpolicy.903001', undefined, '本机未录入指纹/面容或不支持安全硬件，请使用主密码');
    case 'locked_out':
      return t('keyvault_crypto.cryptounlockpolicy.47e18c', undefined, '指纹/面容尝试次数过多，请稍后再试或使用主密码');
    case 'retry':
      return t('keyvault_crypto.cryptounlockpolicy.e98654', undefined, '身份验证超时或系统繁忙，请重试');
    default:
      return t('keyvault_crypto.cryptounlockpolicy.69af31', undefined, '快捷解锁失败，请使用主密码');
  }
}

/** Biometric auth result codes from @ohos.userIAM.userAuth (UserAuthResultCode). */
export function cryptoBiometricStatusForAuthCode(code: number): CryptoBiometricUnlockStatus {
  if (code === 12500003) { return 'cancelled'; }
  if (code === 12500004 || code === 12500007) { return 'retry'; }
  if (code === 12500009) { return 'locked_out'; }
  if (code === 12500005 || code === 12500006 || code === 12500010) { return 'unavailable'; }
  return 'auth_failed';
}

/** Reads a status carried as an Error message by the auth promise; anything else is a failed check. */
export function cryptoBiometricStatusFromText(text: string): CryptoBiometricUnlockStatus {
  const known: CryptoBiometricUnlockStatus[] = ['cancelled', 'auth_failed', 'locked_out', 'unavailable', 'retry'];
  for (let i = 0; i < known.length; i++) {
    if (known[i] === text) { return known[i]; }
  }
  return 'auth_failed';
}

/** Which of these secrets are sealed away while the data is locked; a host with none connects without asking. */
export function hostSecretDependencies(host: RemoteHost): string[] {
  const needed: string[] = [];
  if (host.passwordConfigured && host.password === '') { needed.push('password'); }
  if (host.sshKeyDataConfigured && host.sshKeyData === '') { needed.push('sshKeyData'); }
  if (host.sshKeyPassphraseConfigured && host.sshKeyPassphrase === '') { needed.push('sshKeyPassphrase'); }
  if (host.sshProxyPasswordConfigured && host.sshProxyPassword === '') { needed.push('sshProxyPassword'); }
  if (host.sshProxyKeyPassphraseConfigured && host.sshProxyKeyPassphrase === '') {
    needed.push('sshProxyKeyPassphrase');
  }
  if (host.sshUseKey && (host.sshKeyId || '').trim() !== '') { needed.push('sshKeyId'); }
  if (host.protocol === 'ssh' && (host.sshProxyKeyId || '').trim() !== '') { needed.push('sshProxyKeyId'); }
  if ((host.rdpCredentialId || '').trim() !== '') { needed.push('rdpCredentialId'); }
  if (host.protocol === 'rdp' && host.rdpAuthMode === 'restricted_admin') {
    needed.push('rdpRestrictedAdmin');
  }
  if (host.protocol === 'rustdesk' && (host.rustdeskRelayId || '').trim() !== '') { needed.push('rustdeskRelayId'); }
  return needed;
}
