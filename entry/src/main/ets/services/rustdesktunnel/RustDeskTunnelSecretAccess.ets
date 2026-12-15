/**
 * Saved password access for RustDesk channel hosts (master password states). Pure policy; CloudStore reads the facts.
 */
import { t } from '../i18n/I18nService';

export type RustDeskTunnelSecretAccess =
  'ready' | 'locked' | 'not_configured' | 'conflict' | 'blocked';

export interface RustDeskTunnelCryptoFacts {
  /** `cryptoContractInConflict()`: the cloud holds different crypto parameters. */
  contractInConflict: boolean;
  /** CloudStore lifecycle phase; '' when it has not been read yet. */
  phase: string;
  /** DataCrypto.isSetupComplete(). */
  configured: boolean;
  /** DataCrypto.isReady(). */
  unlocked: boolean;
  /** An exclusive crypto operation (migration, disable, reset) holds the store. */
  exclusiveOperation: boolean;
}

/**
 * Saved passwords are readable only with a configured and unlocked master password. A conflict or a lifecycle
 * transition in progress reads empty and refuses writes (never deletes: the state may resolve either way).
 */
export function rustDeskTunnelSecretAccess(facts: RustDeskTunnelCryptoFacts): RustDeskTunnelSecretAccess {
  if (facts.contractInConflict) { return 'conflict'; }
  if (facts.exclusiveOperation) { return 'blocked'; }
  const phase: string = facts.phase;
  if (phase === 'configuring' || phase === 'migrating' || phase === 'disabling' ||
    phase === 'reset_pending' || phase === 'recovery_required' || phase === 'blocked' || phase === '') {
    return 'blocked';
  }
  // "Not configured" is what lets a stored password be deleted, and deleting is irreversible. DataCrypto reports
  // unconfigured when the salt cannot be read, which an active (locked or unlocked) master password can also look
  // like for a moment; only a lifecycle that is explicitly disabled or reset counts. Anything else is blocked:
  // reads empty, writes refuse, no row is touched.
  if (!facts.configured) {
    return phase === 'disabled' || phase === 'reset_committed' ? 'not_configured' : 'blocked';
  }
  if (!facts.unlocked || phase !== 'active_unlocked') { return 'locked'; }
  return 'ready';
}

/** Saving a password needs the master password; this is the refusal text, '' when allowed. */
export function rustDeskTunnelSecretWriteRefusal(access: RustDeskTunnelSecretAccess): string {
  if (access === 'ready') { return ''; }
  if (access === 'not_configured') { return t('rustdesk.secretaccess.e39ce7', undefined, '设置主密码后才能保存密码'); }
  if (access === 'locked') { return t('rustdesk.secretaccess.010857', undefined, '请先解锁，再保存密码'); }
  if (access === 'conflict') { return t('rustdesk.secretaccess.db893e', undefined, '请先处理加密设置冲突，再保存密码'); }
  return t('rustdesk.secretaccess.9cbe9b', undefined, '加密数据正在处理，请稍后再保存密码');
}
