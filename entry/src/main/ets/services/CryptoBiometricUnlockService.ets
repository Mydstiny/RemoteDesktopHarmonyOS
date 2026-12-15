/**
 * CryptoBiometricUnlockService.ets — 端到端加密的指纹/面容快捷解锁。
 *
 * 主密码解锁后，把内存中的 DEK 用本机 HUKS 中的 AES-256 密钥包裹并存入本机首选项。
 * 该 HUKS 密钥绑定系统指纹/面容：解密必须带上本次会话 challenge 对应的认证令牌，
 * 新录入指纹/面容后密钥自动失效。包裹结果只在本机，不进入云同步或备份；
 * 解封得到的 DEK 仍须通过云端同步的验证器校验，主密码在其它设备更换后会自动作废。
 *
 * 包裹格式（记录里显式带 version / scheme，不靠猜）：
 *   v1  AES-256-CBC/PKCS7，16 字节 IV（旧版本写入，始终可读）；
 *   v2  AES-256-GCM，12 字节 nonce + 16 字节 AAD（由账号作用域派生），密文末尾 16 字节为 tag。
 * 升级分两步，任何一步失败都保留 v1 且本次解锁照常成功：
 *   1. v1 解锁成功后，用另一个别名生成 GCM 密钥并包裹同一 DEK，写入独立的「待升级」记录并回读核对，
 *      同时记下旧明文的校验摘要（GCM 密钥解密要再认证一次，不能当场回读解密）；
 *   2. 下次解锁先用 GCM 副本：解出的明文与摘要逐字节相同、且验证器通过后，才把主记录换成 v2，
 *      回读核对成功后才删除 v1 密钥。GCM 副本在 HUKS 侧失败则丢弃副本并在同一次解锁里回退 v1。
 * 认证走 LockGate 单飞队列（外部 HUKS challenge），并发的解锁请求共享同一次认证结果。
 */

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { huks } from '@kit.UniversalKeystoreKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DataCrypto } from './DataCrypto';
import { CryptoAutoLockService } from './CryptoAutoLockService';
import { t } from './i18n/I18nService';
import { LockGateAuthKind } from './LockGateAuthPolicy';
import {
  LOCK_GATE_CHALLENGE_UNAVAILABLE,
  LockGateRequestOptions,
  LockGateResult,
  showLockGateWithOptions
} from './LockGateQueue';
import {
  CRYPTO_BIOMETRIC_BINDING_VERSION_CBC,
  CRYPTO_BIOMETRIC_BINDING_VERSION_GCM,
  CRYPTO_BIOMETRIC_CBC_IV_BYTES,
  CRYPTO_BIOMETRIC_GCM_AAD_BYTES,
  CRYPTO_BIOMETRIC_GCM_NONCE_BYTES,
  CRYPTO_BIOMETRIC_GCM_TAG_BYTES,
  CRYPTO_BIOMETRIC_SCHEME_CBC,
  CRYPTO_BIOMETRIC_SCHEME_GCM,
  CryptoBiometricBinding,
  CryptoBiometricStagedUpgrade,
  CryptoBiometricUnlockStatus,
  CryptoUnlockOutcome,
  cryptoBiometricAlias,
  cryptoBiometricBindingUsable,
  cryptoBiometricFailureDropsBinding,
  cryptoBiometricGcmAlias,
  cryptoBiometricLayoutValid,
  cryptoBiometricStatusForAuthCode,
  cryptoBiometricUpgradeAllowed,
  parseCryptoBiometricBinding,
  parseCryptoBiometricStagedUpgrade,
  serializeCryptoBiometricBinding,
  serializeCryptoBiometricStagedUpgrade
} from './CryptoUnlockPolicy';

const TAG = 'CryptoBiometric';
const DOMAIN = 0x0011;
const PREFERENCES_NAME: string = 'RemoteDesktopCryptoDevice';
const BINDING_KEY_PREFIX: string = 'biometric_binding:';
const UPGRADE_KEY_PREFIX: string = 'biometric_upgrade:';
const PROMPTED_KEY_PREFIX: string = 'biometric_offered:';
const AUTH_TRUST_LEVEL: userAuth.AuthTrustLevel = userAuth.AuthTrustLevel.ATL2;
const GCM_AAD_DOMAIN: string = 'RemoteDesk biometric DEK wrap v2';
const DEK_CHECK_DOMAIN: string = 'RemoteDesk biometric DEK check v2';

function availableBiometricTypes(): userAuth.UserAuthType[] {
  const types: userAuth.UserAuthType[] = [];
  try {
    userAuth.getAvailableStatus(userAuth.UserAuthType.FINGERPRINT, AUTH_TRUST_LEVEL);
    types.push(userAuth.UserAuthType.FINGERPRINT);
  } catch (_error) { /* not enrolled or not supported */ }
  try {
    userAuth.getAvailableStatus(userAuth.UserAuthType.FACE, AUTH_TRUST_LEVEL);
    types.push(userAuth.UserAuthType.FACE);
  } catch (_error) { /* not enrolled or not supported */ }
  return types;
}

function huksAuthTypes(types: userAuth.UserAuthType[]): number {
  let value: number = 0;
  types.forEach((type: userAuth.UserAuthType): void => {
    if (type === userAuth.UserAuthType.FINGERPRINT) {
      value |= huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FINGERPRINT;
    }
    if (type === userAuth.UserAuthType.FACE) {
      value |= huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FACE;
    }
  });
  return value;
}

function lockGateKinds(types: userAuth.UserAuthType[]): LockGateAuthKind[] {
  const kinds: LockGateAuthKind[] = [];
  types.forEach((type: userAuth.UserAuthType): void => {
    if (type === userAuth.UserAuthType.FINGERPRINT) { kinds.push('fingerprint'); }
    if (type === userAuth.UserAuthType.FACE) { kinds.push('face'); }
  });
  return kinds;
}

function cbcProperties(purpose: huks.HuksKeyPurpose, iv: Uint8Array): huks.HuksParam[] {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
    { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_PKCS7 },
    { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_CBC },
    { tag: huks.HuksTag.HUKS_TAG_IV, value: iv }
  ];
}

/** GCM decryption takes the ciphertext without its tag as inData and the tag through HUKS_TAG_AE_TAG. */
function gcmProperties(purpose: huks.HuksKeyPurpose, nonce: Uint8Array, aad: Uint8Array,
  tag: Uint8Array | null): huks.HuksParam[] {
  const properties: huks.HuksParam[] = [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
    { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
    { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
    { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
    { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: aad }
  ];
  if (tag !== null) {
    properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: tag });
  }
  return properties;
}

/** Biometric-bound key: only decryption needs a fresh fingerprint/face, and a new enrollment kills it. */
function keyGenerationProperties(types: userAuth.UserAuthType[], gcm: boolean): huks.HuksParam[] {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE,
      value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT },
    { tag: huks.HuksTag.HUKS_TAG_PADDING,
      value: gcm ? huks.HuksKeyPadding.HUKS_PADDING_NONE : huks.HuksKeyPadding.HUKS_PADDING_PKCS7 },
    { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE,
      value: gcm ? huks.HuksCipherMode.HUKS_MODE_GCM : huks.HuksCipherMode.HUKS_MODE_CBC },
    { tag: huks.HuksTag.HUKS_TAG_USER_AUTH_TYPE, value: huksAuthTypes(types) },
    { tag: huks.HuksTag.HUKS_TAG_KEY_AUTH_ACCESS_TYPE,
      value: huks.HuksAuthAccessType.HUKS_AUTH_ACCESS_INVALID_NEW_BIO_ENROLL },
    { tag: huks.HuksTag.HUKS_TAG_CHALLENGE_TYPE, value: huks.HuksChallengeType.HUKS_CHALLENGE_TYPE_NORMAL },
    { tag: huks.HuksTag.HUKS_TAG_KEY_AUTH_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT }
  ];
}

function businessCode(error: Object): number {
  const businessError: BusinessError = error as BusinessError;
  return typeof businessError.code === 'number' ? businessError.code : -1;
}

/** The key was invalidated by a new fingerprint/face enrollment, removed credentials, unset lockscreen PIN, or no longer exists. */
function huksKeyGone(code: number): boolean {
  return code === 12000007 || code === 12000011 || code === 12000013 || code === 12000016;
}

function b64(data: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(data);
}

/** Exact bytes; a pooled Buffer's .buffer could be the whole backing store. */
function unb64(value: string): Uint8Array {
  return new util.Base64Helper().decodeSync(value);
}

function domainDigest(domain: string, data: Uint8Array): Uint8Array {
  const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
  md.updateSync({ data: new util.TextEncoder().encodeInto(domain) });
  md.updateSync({ data: new Uint8Array([0]) });
  md.updateSync({ data: data });
  return md.digestSync().data;
}

/** 16 bytes of associated data bound to the account scope, so a record copied to another scope fails its tag. */
function gcmAssociatedData(ownerScopeId: string): Uint8Array {
  return domainDigest(GCM_AAD_DOMAIN, new util.TextEncoder().encodeInto(ownerScopeId))
    .slice(0, CRYPTO_BIOMETRIC_GCM_AAD_BYTES);
}

/** Commitment to the DEK, compared before a GCM copy may replace the CBC binding; the DEK itself is never stored. */
function dekCheck(dek: Uint8Array): string {
  return b64(domainDigest(DEK_CHECK_DOMAIN, dek));
}

function bytesEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) { return false; }
  let diff: number = 0;
  for (let i = 0; i < a.length; i++) { diff |= a[i] ^ b[i]; }
  return diff === 0;
}

function sameBinding(a: CryptoBiometricBinding | null, b: CryptoBiometricBinding): boolean {
  return a !== null && a.version === b.version && a.alias === b.alias && a.iv === b.iv &&
    a.wrapped === b.wrapped && a.ownerScopeId === b.ownerScopeId;
}

class HuksSessionHolder {
  handle: number = 0;
  opened: boolean = false;
  initFailed: boolean = false;
  initCode: number = 0;
}

/** dek is set only when status is 'ok'; huksFault marks a failure of the key/ciphertext rather than of the person. */
interface UnwrapOutcome {
  status: CryptoBiometricUnlockStatus;
  dek: Uint8Array | null;
  huksFault: boolean;
}

function unwrapFailure(status: CryptoBiometricUnlockStatus, huksFault: boolean): UnwrapOutcome {
  return { status: status, dek: null, huksFault: huksFault };
}

/** HUKS decrypt options for a stored record; null when its fields do not have the layout of their version. */
function decryptOptions(binding: CryptoBiometricBinding): huks.HuksOptions | null {
  let iv: Uint8Array;
  let aad: Uint8Array;
  let wrapped: Uint8Array;
  try {
    iv = unb64(binding.iv);
    aad = binding.aad !== '' ? unb64(binding.aad) : new Uint8Array(0);
    wrapped = unb64(binding.wrapped);
  } catch (_error) {
    return null;
  }
  if (!cryptoBiometricLayoutValid(binding.version, iv.length, aad.length, wrapped.length)) { return null; }
  if (binding.version === CRYPTO_BIOMETRIC_BINDING_VERSION_GCM) {
    const split: number = wrapped.length - CRYPTO_BIOMETRIC_GCM_TAG_BYTES;
    return {
      properties: gcmProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT, iv, aad, wrapped.slice(split)),
      inData: wrapped.slice(0, split)
    };
  }
  return { properties: cbcProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT, iv), inData: wrapped };
}

export class CryptoBiometricUnlockService {
  private static instance: CryptoBiometricUnlockService | null = null;
  private busy: boolean = false;
  /** The unlock in progress; a second caller shares its single prompt and result instead of starting another. */
  private unlockFlight: Promise<CryptoBiometricUnlockStatus> | null = null;

  static getInstance(): CryptoBiometricUnlockService {
    if (CryptoBiometricUnlockService.instance === null) {
      CryptoBiometricUnlockService.instance = new CryptoBiometricUnlockService();
    }
    return CryptoBiometricUnlockService.instance;
  }

  /** The device has secure key storage with access control and an enrolled fingerprint or face. */
  isAvailable(): boolean {
    try {
      if (!canIUse('SystemCapability.Security.Huks.Extension') ||
        !canIUse('SystemCapability.UserIAM.UserAuth.Core')) {
        return false;
      }
    } catch (_error) {
      return false;
    }
    return availableBiometricTypes().length > 0;
  }

  /** A usable binding exists for the account scope the DEK currently belongs to. */
  isEnabled(context: common.Context): boolean {
    const scope: string = DataCrypto.getInstance().currentOwnerScopeId();
    return cryptoBiometricBindingUsable(this.readBinding(context, scope), scope);
  }

  /** Whether the one-time “开启指纹/面容解锁？” offer was already shown for this account on this device. */
  wasOffered(context: common.Context): boolean {
    const scope: string = DataCrypto.getInstance().currentOwnerScopeId();
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      return prefs.getSync(PROMPTED_KEY_PREFIX + scope, false) as boolean;
    } catch (_error) {
      return true;
    }
  }

  markOffered(context: common.Context): void {
    const scope: string = DataCrypto.getInstance().currentOwnerScopeId();
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      prefs.putSync(PROMPTED_KEY_PREFIX + scope, true);
      prefs.flushSync();
    } catch (_error) { /* the offer may repeat once; harmless */ }
  }

  /**
   * Wraps the unlocked DEK with a new biometric-bound HUKS key. Requires DataCrypto to be unlocked.
   * Encryption needs no authentication (KEY_AUTH_PURPOSE = DECRYPT), so the user is not asked twice.
   * The working binding is CBC; a GCM copy is staged next to it and takes over after it has been proven.
   */
  async enable(context: common.Context): Promise<boolean> {
    if (this.busy || this.unlockFlight !== null || CryptoAutoLockService.getInstance().blocksUnlock()) {
      return false;
    }
    const crypto: DataCrypto = DataCrypto.getInstance();
    const capturedScope: string = crypto.currentOwnerScopeId();
    const generation: number = crypto.stateGeneration();
    const types: userAuth.UserAuthType[] = availableBiometricTypes();
    if (capturedScope === '' || types.length === 0) { return false; }
    const dek: Uint8Array | null = crypto.copyKeyForDeviceWrap();
    if (dek === null) { return false; }
    this.busy = true;
    try {
      // A previous GCM key or staged copy belongs to the old binding; only the failure count carries over.
      const prior: CryptoBiometricStagedUpgrade = this.readStaged(context, capturedScope);
      const priorFailures: number = prior.failures;
      await this.deleteKey(cryptoBiometricGcmAlias(capturedScope));
      this.writeStagedFailures(context, capturedScope, priorFailures);
      const binding: CryptoBiometricBinding =
        await this.wrapDek(cryptoBiometricAlias(capturedScope), types, false, dek, capturedScope);
      if (crypto.currentOwnerScopeId() !== capturedScope || crypto.stateGeneration() !== generation ||
        !crypto.isReady() || CryptoAutoLockService.getInstance().blocksUnlock()) {
        hilog.warn(DOMAIN, TAG, '开启快捷解锁期间账号作用域或加密状态已变化，已撤销本次绑定');
        await this.disable(context, capturedScope);
        return false;
      }
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      prefs.putSync(BINDING_KEY_PREFIX + capturedScope, serializeCryptoBiometricBinding(binding));
      prefs.flushSync();
      hilog.info(DOMAIN, TAG, '指纹/面容快捷解锁已开启');
      if (cryptoBiometricUpgradeAllowed(prior)) {
        await this.stageGcmCopy(context, binding, types, dek, priorFailures, generation);
      }
      return true;
    } catch (error) {
      hilog.error(DOMAIN, TAG, '开启快捷解锁失败 code=' + businessCode(error as Object).toString());
      await this.disable(context, capturedScope);
      return false;
    } finally {
      dek.fill(0);
      this.busy = false;
    }
  }

  /**
   * Asks for a fingerprint/face and unlocks DataCrypto with the unwrapped DEK. Concurrent calls share one
   * prompt: the second caller waits for the first one's result instead of starting another authentication.
   */
  unlock(context: common.Context): Promise<CryptoBiometricUnlockStatus> {
    const inFlight: Promise<CryptoBiometricUnlockStatus> | null = this.unlockFlight;
    if (inFlight !== null) { return inFlight; }
    if (this.busy || CryptoAutoLockService.getInstance().blocksUnlock()) { return Promise.resolve('cancelled'); }
    const flight: Promise<CryptoBiometricUnlockStatus> = this.runUnlock(context);
    this.unlockFlight = flight;
    const release = (): void => {
      if (this.unlockFlight === flight) { this.unlockFlight = null; }
    };
    flight.then(release, release);
    return flight;
  }

  /** Removes the binding, any staged GCM copy, and their HUKS keys (password change, reset, disable, or user turned it off). */
  async disable(context: common.Context, targetScope?: string): Promise<void> {
    const scope: string = targetScope !== undefined && targetScope.trim() !== ''
      ? targetScope.trim()
      : DataCrypto.getInstance().currentOwnerScopeId();
    if (scope === '') { return; }
    const binding: CryptoBiometricBinding | null = this.readBinding(context, scope);
    const staged: CryptoBiometricStagedUpgrade = this.readStaged(context, scope);
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      prefs.deleteSync(BINDING_KEY_PREFIX + scope);
      prefs.deleteSync(UPGRADE_KEY_PREFIX + scope);
      prefs.flushSync();
    } catch (_error) { /* the HUKS keys below are what actually matter */ }
    const aliases: string[] = [cryptoBiometricAlias(scope), cryptoBiometricGcmAlias(scope)];
    if (binding !== null && aliases.indexOf(binding.alias) < 0 && binding.alias !== '') { aliases.push(binding.alias); }
    if (staged.binding !== null && aliases.indexOf(staged.binding.alias) < 0 && staged.binding.alias !== '') {
      aliases.push(staged.binding.alias);
    }
    for (let i = 0; i < aliases.length; i++) {
      await this.deleteKey(aliases[i]);
    }
  }

  private async runUnlock(context: common.Context): Promise<CryptoBiometricUnlockStatus> {
    const crypto: DataCrypto = DataCrypto.getInstance();
    const capturedScope: string = crypto.currentOwnerScopeId();
    const generation: number = crypto.stateGeneration();
    const binding: CryptoBiometricBinding | null = this.readBinding(context, capturedScope);
    if (!cryptoBiometricBindingUsable(binding, capturedScope) || binding === null) { return 'not_enabled'; }
    const types: userAuth.UserAuthType[] = availableBiometricTypes();
    if (types.length === 0) { return 'unavailable'; }
    this.busy = true;
    let status: CryptoBiometricUnlockStatus = 'error';
    try {
      status = binding.version === CRYPTO_BIOMETRIC_BINDING_VERSION_GCM ?
        await this.unlockWith(binding, types, generation) :
        await this.unlockCbcBinding(context, binding, types, generation);
    } finally {
      this.busy = false;
    }
    if (crypto.currentOwnerScopeId() !== capturedScope || crypto.stateGeneration() !== generation) { return 'stale'; }
    if (cryptoBiometricFailureDropsBinding(status)) {
      await this.disable(context, capturedScope);
    }
    return status;
  }

  private async unlockWith(binding: CryptoBiometricBinding, types: userAuth.UserAuthType[],
    generation: number): Promise<CryptoBiometricUnlockStatus> {
    const unwrapped: UnwrapOutcome = await this.unwrap(binding, types);
    if (unwrapped.dek === null) { return unwrapped.status; }
    return await this.install(unwrapped.dek, binding.ownerScopeId, generation);
  }

  /** A legacy CBC binding: try its proven-later GCM copy first, fall back to CBC, then stage a GCM copy. */
  private async unlockCbcBinding(context: common.Context, binding: CryptoBiometricBinding,
    types: userAuth.UserAuthType[], generation: number): Promise<CryptoBiometricUnlockStatus> {
    const scope: string = binding.ownerScopeId;
    let staged: CryptoBiometricStagedUpgrade = this.readStaged(context, scope);
    if (staged.binding !== null) {
      const viaGcm: CryptoBiometricUnlockStatus | null =
        await this.unlockStagedCopy(context, binding, staged, types, generation);
      if (viaGcm !== null) { return viaGcm; }
      staged = this.readStaged(context, scope);
    }
    const unwrapped: UnwrapOutcome = await this.unwrap(binding, types);
    if (unwrapped.dek === null) { return unwrapped.status; }
    const upgradeCopy: Uint8Array | null =
      cryptoBiometricUpgradeAllowed(staged) ? new Uint8Array(unwrapped.dek) : null;
    try {
      const status: CryptoBiometricUnlockStatus = await this.install(unwrapped.dek, scope, generation);
      if (status === 'ok' && upgradeCopy !== null) {
        await this.stageGcmCopy(context, binding, types, upgradeCopy, staged.failures, generation);
      }
      return status;
    } finally {
      if (upgradeCopy !== null) { upgradeCopy.fill(0); }
    }
  }

  /**
   * Unlocks with the staged GCM copy. null means the copy failed on the key/ciphertext side (it is discarded
   * and counted) and the caller should fall back to the CBC binding in this same unlock.
   */
  private async unlockStagedCopy(context: common.Context, cbc: CryptoBiometricBinding,
    staged: CryptoBiometricStagedUpgrade, types: userAuth.UserAuthType[],
    generation: number): Promise<CryptoBiometricUnlockStatus | null> {
    const scope: string = cbc.ownerScopeId;
    const gcm: CryptoBiometricBinding | null = staged.binding;
    if (gcm === null || !cryptoBiometricBindingUsable(gcm, scope) || staged.check === '') {
      hilog.warn(DOMAIN, TAG, 'AES-GCM 待升级记录无效，已丢弃并继续使用 CBC');
      await this.discardStaged(context, scope, staged.failures + 1);
      return null;
    }
    const unwrapped: UnwrapOutcome = await this.unwrap(gcm, types);
    if (unwrapped.dek === null) {
      // The person cancelled or failed the prompt: nothing about the stored records changes.
      if (!unwrapped.huksFault) { return unwrapped.status; }
      hilog.warn(DOMAIN, TAG, 'AES-GCM 副本解封失败，已丢弃并回退 CBC');
      await this.discardStaged(context, scope, staged.failures + 1);
      return null;
    }
    let matches: boolean = false;
    try {
      matches = bytesEqual(unb64(dekCheck(unwrapped.dek)), unb64(staged.check));
    } catch (_error) {
      matches = false;
    }
    if (!matches) {
      unwrapped.dek.fill(0);
      hilog.warn(DOMAIN, TAG, 'AES-GCM 副本与原密钥不一致，已丢弃并回退 CBC');
      await this.discardStaged(context, scope, staged.failures + 1);
      return null;
    }
    const status: CryptoBiometricUnlockStatus = await this.install(unwrapped.dek, scope, generation);
    if (status === 'ok' && this.promote(context, cbc, gcm)) {
      // Only now, with the GCM record committed and read back, is the CBC key no longer needed.
      await this.deleteKey(cbc.alias);
      this.removeStagedRecord(context, scope);
      hilog.info(DOMAIN, TAG, '快捷解锁已升级为 AES-GCM 包裹');
    }
    return status;
  }

  /** Verifies and installs an unwrapped DEK; always zeroes it. */
  private async install(dek: Uint8Array, ownerScopeId: string,
    generation: number): Promise<CryptoBiometricUnlockStatus> {
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (crypto.currentOwnerScopeId() !== ownerScopeId || crypto.stateGeneration() !== generation) {
      dek.fill(0);
      hilog.warn(DOMAIN, TAG, '快捷解锁期间账号作用域已切换，已清零旧账号解封密钥');
      return 'stale';
    }
    // D2 P3-1: Close TOCTOU race where the app backgrounds during userAuth/HUKS before DEK install.
    if (CryptoAutoLockService.getInstance().blocksUnlock()) {
      dek.fill(0);
      hilog.warn(DOMAIN, TAG, '快捷解锁完成时应用已在后台且已设立即锁定，已清零丢弃解封密钥');
      return 'cancelled';
    }
    const outcome: CryptoUnlockOutcome = await crypto.unlockWithKey(new Uint8Array(dek));
    dek.fill(0);
    if (outcome.status === 'ok') { return 'ok'; }
    if (outcome.status === 'stale') { return 'stale'; }
    // The device key decrypted fine, so a verifier mismatch means the master password changed elsewhere;
    // missing parameters mean encryption was turned off or reset there. Either way this binding is dead.
    // Note: a biometric unlock deliberately bypasses (and, on success, clears) the password-attempt
    // lockout — it needs an enrolled biometric and the HUKS-gated device key, not a guessable secret.
    return outcome.status === 'wrong_password' || outcome.status === 'params_missing' ?
      'password_changed' : 'error';
  }

  /**
   * One fingerprint/face prompt through the LockGate queue. The HUKS session is opened only when this request
   * reaches the front of the queue, and its challenge is the one the prompt signs.
   */
  private async unwrap(binding: CryptoBiometricBinding, types: userAuth.UserAuthType[]): Promise<UnwrapOutcome> {
    const options: huks.HuksOptions | null = decryptOptions(binding);
    if (options === null) { return unwrapFailure('key_invalidated', true); }
    const holder: HuksSessionHolder = new HuksSessionHolder();
    const request: LockGateRequestOptions = new LockGateRequestOptions();
    request.authTrustLevel = AUTH_TRUST_LEVEL;
    request.challengeSource = async (): Promise<Uint8Array> => {
      let session: huks.HuksSessionHandle;
      try {
        session = await huks.initSession(binding.alias, options);
      } catch (error) {
        holder.initFailed = true;
        holder.initCode = businessCode(error as Object);
        throw new Error('huks');
      }
      holder.handle = session.handle;
      holder.opened = true;
      if (session.challenge === undefined || session.challenge.length === 0) {
        throw new Error('challenge');
      }
      return session.challenge;
    };
    const auth: LockGateResult = await showLockGateWithOptions(
      t('common.auth.unlock_e2ee', undefined, '解锁端到端加密数据'), lockGateKinds(types), request);
    if (!holder.opened) {
      if (auth.token !== undefined) { auth.token.fill(0); }
      if (holder.initFailed) {
        hilog.warn(DOMAIN, TAG, '快捷解锁密钥不可用 code=' + holder.initCode.toString());
        return unwrapFailure(huksKeyGone(holder.initCode) ? 'key_invalidated' : 'error', true);
      }
      return unwrapFailure(cryptoBiometricStatusForAuthCode(auth.code), false);
    }
    let finished: boolean = false;
    try {
      if (!auth.ok || auth.token === undefined) {
        if (auth.token !== undefined) { auth.token.fill(0); }
        // The opened session had no challenge: a HUKS-side failure, like the pre-queue code's 'error'.
        if (auth.code === LOCK_GATE_CHALLENGE_UNAVAILABLE) { return unwrapFailure('error', true); }
        // A success without a token carries code 0, which maps to auth_failed.
        return unwrapFailure(cryptoBiometricStatusForAuthCode(auth.code), false);
      }
      const token: Uint8Array = auth.token;
      let result: huks.HuksReturnResult;
      try {
        result = await huks.finishSession(holder.handle, options, token);
        finished = true;
      } catch (error) {
        const code: number = businessCode(error as Object);
        hilog.warn(DOMAIN, TAG, '快捷解锁解封失败 code=' + code.toString());
        return unwrapFailure(huksKeyGone(code) ? 'key_invalidated' : 'error', true);
      } finally { token.fill(0); }
      if (result.outData === undefined || result.outData.length === 0) { return unwrapFailure('error', true); }
      return { status: 'ok', dek: result.outData, huksFault: false };
    } finally {
      if (!finished) {
        try { await huks.abortSession(holder.handle, options); } catch (_error) { /* already closed */ }
      }
    }
  }

  /** Generates a fresh key under alias and wraps dek with it (CBC or GCM). Throws on any failure. */
  private async wrapDek(alias: string, types: userAuth.UserAuthType[], gcm: boolean, dek: Uint8Array,
    ownerScopeId: string): Promise<CryptoBiometricBinding> {
    await this.deleteKey(alias);
    await huks.generateKeyItem(alias, { properties: keyGenerationProperties(types, gcm) });
    const iv: Uint8Array = cryptoFramework.createRandom().generateRandomSync(
      gcm ? CRYPTO_BIOMETRIC_GCM_NONCE_BYTES : CRYPTO_BIOMETRIC_CBC_IV_BYTES).data;
    const aad: Uint8Array = gcm ? gcmAssociatedData(ownerScopeId) : new Uint8Array(0);
    const options: huks.HuksOptions = {
      properties: gcm ? gcmProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT, iv, aad, null) :
        cbcProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT, iv),
      inData: dek
    };
    const session: huks.HuksSessionHandle = await huks.initSession(alias, options);
    let finished: boolean = false;
    let result: huks.HuksReturnResult;
    try {
      result = await huks.finishSession(session.handle, options);
      finished = true;
    } finally {
      if (!finished) {
        try { await huks.abortSession(session.handle, options); } catch (_abortError) { /* already closed */ }
      }
    }
    const outData: Uint8Array | undefined = result.outData;
    if (outData === undefined || outData.length === 0) {
      throw new Error(t('keyvault_crypto.cryptobiometricunlockservice.acbc51', undefined, 'HUKS 未返回包裹结果'));
    }
    if (gcm && outData.length !== dek.length + CRYPTO_BIOMETRIC_GCM_TAG_BYTES) {
      throw new Error('gcm layout');
    }
    return {
      version: gcm ? CRYPTO_BIOMETRIC_BINDING_VERSION_GCM : CRYPTO_BIOMETRIC_BINDING_VERSION_CBC,
      scheme: gcm ? CRYPTO_BIOMETRIC_SCHEME_GCM : CRYPTO_BIOMETRIC_SCHEME_CBC,
      ownerScopeId: ownerScopeId,
      alias: alias,
      iv: b64(iv),
      aad: gcm ? b64(aad) : '',
      wrapped: b64(outData),
      createdAt: Date.now()
    };
  }

  /**
   * Wraps the same DEK with a new GCM key and stores it as a staged copy next to the CBC binding, which is
   * never touched here. Any failure removes the GCM key, keeps CBC and counts one failed attempt.
   */
  private async stageGcmCopy(context: common.Context, cbc: CryptoBiometricBinding,
    types: userAuth.UserAuthType[], dek: Uint8Array, priorFailures: number, generation: number): Promise<void> {
    const scope: string = cbc.ownerScopeId;
    const alias: string = cryptoBiometricGcmAlias(scope);
    try {
      const gcm: CryptoBiometricBinding = await this.wrapDek(alias, types, true, dek, scope);
      const crypto: DataCrypto = DataCrypto.getInstance();
      if (crypto.currentOwnerScopeId() !== scope || crypto.stateGeneration() !== generation ||
        !sameBinding(this.readBinding(context, scope), cbc)) {
        // The binding changed under us (disabled, re-enabled, account switched): not a GCM failure.
        await this.deleteKey(alias);
        return;
      }
      const raw: string = serializeCryptoBiometricStagedUpgrade({
        binding: gcm, check: dekCheck(dek), failures: priorFailures });
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      prefs.putSync(UPGRADE_KEY_PREFIX + scope, raw);
      prefs.flushSync();
      if (!this.readsBack(context, UPGRADE_KEY_PREFIX + scope, raw)) {
        throw new Error('readback');
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'AES-GCM 升级暂存失败，继续使用 CBC code=' + businessCode(error as Object).toString());
      await this.deleteKey(alias);
      this.writeStagedFailures(context, scope, priorFailures + 1);
    }
  }

  /**
   * Replaces the CBC record with the proven GCM one and reads it back from disk. On any failure the CBC record
   * is put back, so the next unlock still has a working binding (and retries the promotion).
   */
  private promote(context: common.Context, cbc: CryptoBiometricBinding, gcm: CryptoBiometricBinding): boolean {
    const key: string = BINDING_KEY_PREFIX + cbc.ownerScopeId;
    let before: string = '';
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      before = prefs.getSync(key, '') as string;
      if (!sameBinding(parseCryptoBiometricBinding(before), cbc)) { return false; }
      const raw: string = serializeCryptoBiometricBinding(gcm);
      prefs.putSync(key, raw);
      prefs.flushSync();
      if (!this.readsBack(context, key, raw)) { throw new Error('readback'); }
      return true;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'AES-GCM 升级提交失败，保留 CBC code=' + businessCode(error as Object).toString());
      if (before !== '') {
        try {
          const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
          prefs.putSync(key, before);
          prefs.flushSync();
        } catch (_restoreError) { /* the GCM key and staged copy stay, and both decrypt */ }
      }
      return false;
    }
  }

  /** Drops the staged GCM copy and its key, keeping only the failure count. */
  private async discardStaged(context: common.Context, scope: string, failures: number): Promise<void> {
    await this.deleteKey(cryptoBiometricGcmAlias(scope));
    this.writeStagedFailures(context, scope, failures);
  }

  private writeStagedFailures(context: common.Context, scope: string, failures: number): void {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      if (failures <= 0) {
        prefs.deleteSync(UPGRADE_KEY_PREFIX + scope);
      } else {
        prefs.putSync(UPGRADE_KEY_PREFIX + scope, serializeCryptoBiometricStagedUpgrade(
          { binding: null, check: '', failures: failures }));
      }
      prefs.flushSync();
    } catch (_error) { /* a lost count only means one more attempt */ }
  }

  private removeStagedRecord(context: common.Context, scope: string): void {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      prefs.deleteSync(UPGRADE_KEY_PREFIX + scope);
      prefs.flushSync();
    } catch (_error) { /* ignored once the binding is GCM */ }
  }

  /** Reads the value back from storage (not the in-memory cache) and compares it with what was written. */
  private readsBack(context: common.Context, key: string, expected: string): boolean {
    try {
      preferences.removePreferencesFromCacheSync(context, { name: PREFERENCES_NAME });
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      return (prefs.getSync(key, '') as string) === expected;
    } catch (_error) {
      return false;
    }
  }

  private readBinding(context: common.Context, scope: string): CryptoBiometricBinding | null {
    if (scope === '') { return null; }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      return parseCryptoBiometricBinding(prefs.getSync(BINDING_KEY_PREFIX + scope, '') as string);
    } catch (_error) {
      return null;
    }
  }

  private readStaged(context: common.Context, scope: string): CryptoBiometricStagedUpgrade {
    if (scope === '') { return parseCryptoBiometricStagedUpgrade(''); }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      return parseCryptoBiometricStagedUpgrade(prefs.getSync(UPGRADE_KEY_PREFIX + scope, '') as string);
    } catch (_error) {
      return parseCryptoBiometricStagedUpgrade('');
    }
  }

  private async deleteKey(alias: string): Promise<void> {
    try { await huks.deleteKeyItem(alias, { properties: [] }); } catch (_error) { /* already gone */ }
  }
}
