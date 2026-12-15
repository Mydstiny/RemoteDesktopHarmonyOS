import { t } from './i18n/I18nService';
/**
 * DataCrypto intentionally keeps only the DEK in memory.  These helpers make
 * it explicit that configured-but-locked storage is not equivalent to the
 * legacy no-encryption mode.
 */
export type SensitiveDataState = 'disabled' | 'locked' | 'unlocked';

/** Why a stored secret reads as empty. Never persisted: every read recomputes it. */
export type SecretFieldState = 'ok' | 'locked' | 'damaged' | 'awaiting_contract';

/** The sentence for a secret the user cannot use right now; empty when it is usable. */
export function secretFieldStateMessage(state: SecretFieldState, subject: string): string {
  if (state === 'locked') { return subject + t('common.sensitivedatastatepolicy.f85fdf', undefined, '已锁定，请解锁主密码'); }
  if (state === 'damaged') { return subject + t('common.sensitivedatastatepolicy.ea6760', undefined, '已受损，请重新输入'); }
  if (state === 'awaiting_contract') { return subject + t('common.sensitivedatastatepolicy.4f1d00', undefined, '由其他设备加密，请先在本机设置相同的主密码'); }
  return '';
}

export function sensitiveDataState(configured: boolean, ready: boolean): SensitiveDataState {
  if (!configured) { return 'disabled'; }
  return ready ? 'unlocked' : 'locked';
}

export function sensitiveWriteRequiresUnlock(configured: boolean, ready: boolean): boolean {
  return sensitiveDataState(configured, ready) === 'locked';
}

/** An encrypted envelope cannot be used as plaintext while the DEK is locked. */
export function shouldRedactLockedCiphertext(configured: boolean, ready: boolean, encrypted: boolean): boolean {
  return sensitiveDataState(configured, ready) === 'locked' && encrypted;
}
