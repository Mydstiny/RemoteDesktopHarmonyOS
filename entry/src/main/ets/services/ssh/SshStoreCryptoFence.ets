import { t } from '../i18n/I18nService';
/**
 * SshStoreCryptoFence.ets — 常用命令和会话日志共用的加密过渡状态和文案。
 * 生成暂存期间以及提交后尚待恢复时，阻止窗口读写两个源仓。
 */
export type SshStoreUnavailableReason = 'locked' | 'unreadable' | 'storage' | 'off' | 'other_account';

export const SSH_STORE_PLAIN_PREFIX: string = 'plain:v1:';

const suspendedOwners: Set<string> = new Set<string>();
const recoveringOwners: Set<string> = new Set<string>();

export function setSshStoresSuspendedForCrypto(suspended: boolean, owner: string = ''): void {
  if (suspended) { suspendedOwners.add(owner); } else { suspendedOwners.delete(owner); }
}

export function setSshStoreRecoveryPending(pending: boolean, owner: string = ''): void {
  if (pending) { recoveringOwners.add(owner); } else { recoveringOwners.delete(owner); }
}

export function sshStoresSuspendedForCrypto(owner: string): boolean {
  return suspendedOwners.has(owner) || recoveringOwners.has(owner) ||
    suspendedOwners.has('') || recoveringOwners.has('');
}

export function sshStoreUnavailableMessage(label: string, reason: SshStoreUnavailableReason): string {
  switch (reason) {
    case 'locked':
      return label + t('ssh.sshstorecryptofence.74773d', undefined, '已锁定，请先解锁加密数据');
    case 'unreadable':
      return label + t('ssh.sshstorecryptofence.a4876b', undefined, '已损坏或来自其他密钥，无法读取');
    case 'other_account':
      return label + t('ssh.sshstorecryptofence.12d0eb', undefined, '属于本机的其他账号');
    case 'off':
      return label + t('ssh.sshstorecryptofence.06fdbe', undefined, '需要先启用端到端加密');
    default:
      return label + t('ssh.sshstorecryptofence.f96bb6', undefined, '存储暂时不可用，请稍后重试');
  }
}
