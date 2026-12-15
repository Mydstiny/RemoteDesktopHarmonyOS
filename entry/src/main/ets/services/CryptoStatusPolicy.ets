/**
 * CryptoStatusPolicy.ets — 端到端加密的状态和面向用户的文案。纯函数，设置卡片和云同步页共用。
 */
import {
  CRYPTO_REASON_ALREADY_CONFIGURED,
  CRYPTO_REASON_DECRYPT_FAILED,
  CRYPTO_REASON_LIFECYCLE,
  CRYPTO_REASON_SCOPE_CHANGED,
  CRYPTO_REASON_STORE_UNAVAILABLE,
  CRYPTO_REASON_SYNC_NOT_QUIET,
  CRYPTO_REASON_TRANSACTION_ROLLED_BACK,
  CRYPTO_REASON_UNDECRYPTABLE_RECORDS,
  CRYPTO_REASON_UNKNOWN_ENVELOPE,
  CRYPTO_REASON_WRITE_FAILED
} from './CryptoDiagnosticEvents';
import { t, tp } from './i18n/I18nService';

export type CryptoStatusState =
  'off' | 'locked' | 'unlocked' | 'busy' | 'damaged' | 'conflict' | 'waiting_sync';

export interface CryptoStatusFacts {
  configured: boolean;
  unlocked: boolean;
  busy: boolean;
  conflict: boolean;
  damagedFields: number;
  waitingSync: boolean;
}

export interface CryptoStatusView {
  state: CryptoStatusState;
  detail: string;
}

/** The most pressing fact wins: what the user can act on comes before what is merely true. */
export function cryptoStatusView(facts: CryptoStatusFacts): CryptoStatusView {
  if (facts.busy) {
    return { state: 'busy', detail: t('keyvault_crypto.cryptostatuspolicy.bce063', undefined, '处理中 · 请稍候，不要退出应用') };
  }
  if (!facts.configured) {
    return { state: 'off', detail: t('keyvault_crypto.cryptostatuspolicy.1dbd42', undefined, '未启用 · 设置后主机密码、SSH 密钥、2FA 将端到端加密后再云同步') };
  }
  if (facts.conflict) {
    return { state: 'conflict', detail: t('keyvault_crypto.cryptostatuspolicy.70ad60', undefined, '与云端主密码不同 · 密码类数据已暂停同步，其他数据不受影响') };
  }
  if (!facts.unlocked) {
    return { state: 'locked', detail: t('keyvault_crypto.cryptostatuspolicy.06748d', undefined, '已锁定 · 解锁后才能查看和使用已保存的密码') };
  }
  if (facts.damagedFields > 0) {
    return {
      state: 'damaged',
      detail: t('keyvault_crypto.cryptostatuspolicy.c40c52', undefined, '已解锁 · ') + tp('keyvault_crypto.damaged_item_count', facts.damagedFields, undefined, '{count} 项内容已损坏或来自其他密钥，可重新填写')
    };
  }
  if (facts.waitingSync) {
    return { state: 'waiting_sync', detail: t('keyvault_crypto.cryptostatuspolicy.2dc822', undefined, '已解锁 · 部分密码类数据正在等待同步') };
  }
  return { state: 'unlocked', detail: t('keyvault_crypto.cryptostatuspolicy.2b103f', undefined, '已启用 · 密码、SSH 密钥、2FA 已端到端加密') };
}

export function cryptoSheetTitle(mode: number): string {
  switch (mode) {
    case 0: return t('keyvault_crypto.cryptostatuspolicy.aca36f', undefined, '启用端到端加密');
    case 1: return t('keyvault_crypto.cryptounlockdialog.876499', undefined, '解锁加密数据');
    case 2: return t('keyvault_crypto.cryptostatuspolicy.1a4c79', undefined, '关闭端到端加密');
    case 3: return t('keyvault_crypto.cryptostatuspolicy.81a07a', undefined, '重置加密（只清除加密字段）');
    case 5: return t('keyvault_crypto.cryptostatuspolicy.change_password_title', undefined, '更改主密码');
    default: return t('keyvault_crypto.cryptostatuspolicy.81f3dc', undefined, '处理主密码冲突');
  }
}

/** A failed enable, disable or reset, by reason. Every one of them leaves the data as it was. */
export function cryptoFailureMessage(action: string, reason: number): string {
  switch (reason) {
    case CRYPTO_REASON_SYNC_NOT_QUIET:
      return action + t('keyvault_crypto.cryptostatuspolicy.cd2392', undefined, '失败：云同步还在进行，请稍后重试');
    case CRYPTO_REASON_SCOPE_CHANGED:
      return action + t('keyvault_crypto.cryptostatuspolicy.7a8454', undefined, '失败：账号正在切换，请稍后重试');
    case CRYPTO_REASON_ALREADY_CONFIGURED:
      return t('keyvault_crypto.cryptostatuspolicy.d7fe70', undefined, '此账号已启用加密，请输入主密码解锁');
    case CRYPTO_REASON_LIFECYCLE:
      return action + t('keyvault_crypto.cryptostatuspolicy.fd414f', undefined, '失败：上一次加密操作尚未结束，请重新打开应用后重试');
    case CRYPTO_REASON_STORE_UNAVAILABLE:
      return action + t('keyvault_crypto.cryptostatuspolicy.81c094', undefined, '失败：数据还没准备好，请稍后重试');
    case CRYPTO_REASON_UNDECRYPTABLE_RECORDS:
    case CRYPTO_REASON_DECRYPT_FAILED:
    case CRYPTO_REASON_UNKNOWN_ENVELOPE:
      return action + t('keyvault_crypto.cryptostatuspolicy.8e451f', undefined, '失败：有内容无法解密，数据未改动');
    case CRYPTO_REASON_WRITE_FAILED:
    case CRYPTO_REASON_TRANSACTION_ROLLED_BACK:
      return action + t('keyvault_crypto.cryptostatuspolicy.e54cb0', undefined, '失败：写入本机数据时出错，所有改动已撤销，请重试');
    default:
      return action + t('keyvault_crypto.cryptostatuspolicy.9a7a69', undefined, '失败，数据未改动，请重试');
  }
}
