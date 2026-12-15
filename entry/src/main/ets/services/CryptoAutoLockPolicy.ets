import { t } from './i18n/I18nService';
/**
 * CryptoAutoLockPolicy.ets — 切到后台后何时清除内存中的 DEK。纯函数。
 */

export const CRYPTO_AUTO_LOCK_DELAYS_MS: number[] = [0, 60000, 300000, 900000];

export function cryptoAutoLockDelayLabel(delayMs: number): string {
  if (delayMs <= 0) { return t('keyvault_crypto.cryptoautolockpolicy.c574e7', undefined, '立即'); }
  return Math.round(delayMs / 60000).toString() + t('keyvault_crypto.cryptoautolockpolicy.3562df', undefined, ' 分钟后');
}

/** Anything unknown falls back to the strictest setting. */
export function normalizedCryptoAutoLockDelay(delayMs: number): number {
  return CRYPTO_AUTO_LOCK_DELAYS_MS.indexOf(delayMs) >= 0 ? delayMs : 0;
}

/** armedAtMs is 0 while any window of the app is in front. A clock going backwards locks. */
export function cryptoAutoLockDue(delayMs: number, armedAtMs: number, nowMs: number): boolean {
  if (armedAtMs <= 0) { return false; }
  return nowMs < armedAtMs || nowMs - armedAtMs >= delayMs;
}
