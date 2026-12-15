import { t } from './i18n/I18nService';
/**
 * UI spec 10g. Turning the master password off, moving to the cloud's master password and the forgotten-password
 * reset all delete the saved passwords of SSH hosts that go through a RustDesk device (C2, C3). The three
 * confirmations say so, but only when such passwords exist, and the count comes from the tables themselves: no build
 * flag is consulted, because a Release build can inherit rows a Debug build left behind.
 *
 * Pure policy. The counting is CloudStore.savedLocalPasswordsAtRisk().
 */

/** A table that could not be read. It is never reported as zero. */
export const LOCAL_SECRET_COUNT_UNKNOWN: number = -1;

export interface LocalSavedPasswordCounts {
  /** Saved SSH passwords or key passphrases of RustDesk-tunnel hosts of the current account, or UNKNOWN. */
  rustDeskTunnel: number;
  /**
   * Whether another account on this device has such saved passwords: 1 yes, 0 no, UNKNOWN. The deletion is not
   * limited to one account (C2, C3: the key scope could not be read for all of them), so the warning has to say so;
   * only the yes/no is read, never a count, a name or a value of another account's rows.
   */
  otherAccounts: number;
}

export function unknownLocalSavedPasswordCounts(): LocalSavedPasswordCounts {
  return { rustDeskTunnel: LOCAL_SECRET_COUNT_UNKNOWN, otherAccounts: LOCAL_SECRET_COUNT_UNKNOWN };
}

function isUnknown(count: number): boolean {
  return !Number.isFinite(count) || count < 0;
}

const OTHER_ACCOUNTS_SENTENCE: string = '本机其他账号保存的这类密码也会被删除。';
const OTHER_ACCOUNTS_MAYBE_SENTENCE: string = '本机其他账号保存的这类密码（如果有）也会被删除。';
const CAUTIOUS_SENTENCE: string =
  '无法确认本机是否保存了经 RustDesk 的 SSH 主机密码。如果有，它们会被删除；主机保留，下次连接重新输入。';

/**
 * The sentence the confirmation adds ('' when nothing is saved, so nothing is shown). A table that could not be read
 * gives the cautious sentence: it does not claim passwords exist and does not claim they do not. The sentence covers
 * what the operation really deletes: this account's passwords and, because the deletion is not limited to one
 * account, the other accounts' on this device.
 */
export function cryptoLocalSecretsDeleteNotice(counts: LocalSavedPasswordCounts): string {
  const tunnel: boolean = isUnknown(counts.rustDeskTunnel);
  const otherUnknown: boolean = isUnknown(counts.otherAccounts);
  const others: boolean = !otherUnknown && counts.otherAccounts > 0;
  const otherSentence: string = others ? OTHER_ACCOUNTS_SENTENCE : (otherUnknown ? OTHER_ACCOUNTS_MAYBE_SENTENCE : '');
  if (tunnel) {
    return CAUTIOUS_SENTENCE;
  }
  if (counts.rustDeskTunnel <= 0) {
    if (others) {
      return t('keyvault_crypto.cryptolocalsecretsnoticepoli.2e2014', undefined, '本机其他账号保存的经 RustDesk 的 SSH 主机密码会被删除。主机保留，下次连接重新输入。');
    }
    // Nothing of this account's and another account's state could not be read: say what is not known.
    return otherUnknown ? CAUTIOUS_SENTENCE : '';
  }
  return t('keyvault_crypto.cryptolocalsecretsnoticepoli.bcaad6', undefined, '经 RustDesk 的 SSH 主机已保存的密码（') + counts.rustDeskTunnel.toString() +
    t('keyvault_crypto.cryptolocalsecretsnoticepoli.db03ab', undefined, ' 个）会被删除。') + otherSentence + t('keyvault_crypto.cryptolocalsecretsnoticepoli.39d0e4', undefined, '主机保留，下次连接重新输入。');
}
