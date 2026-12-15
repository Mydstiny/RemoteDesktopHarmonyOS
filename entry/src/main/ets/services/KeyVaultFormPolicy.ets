import { t, tp } from './i18n/I18nService';
/**
 * 密钥保险库 form rules shared by the classic and the modern add flows: 2FA secrets, imports and the SSH key states
 * the cards explain.
 */

/** A 2FA secret as stored: Base32 upper case, no spaces. */
export function normalizeTotpSecret(input: string): string {
  return input.trim().replace(/\s+/g, '').toUpperCase();
}

/** Why a normalized secret cannot be saved, or '' when it can. */
export function totpSecretProblem(normalized: string, existingSecrets: string[]): string {
  if (normalized.length === 0) { return t('keyvault_crypto.keyvaultformpolicy.6a5cdc', undefined, '请填写密钥（Secret）'); }
  if (!/^[A-Z2-7]+=*$/.test(normalized)) { return t('keyvault_crypto.keyvaultformpolicy.f6e1a8', undefined, '密钥（Secret）只能包含字母 A–Z 和数字 2–7'); }
  if (existingSecrets.indexOf(normalized) >= 0) { return t('keyvault_crypto.keyvaultformpolicy.28a49d', undefined, '这个 2FA 账户已经添加过了'); }
  return '';
}

/** The toast after importing a file of 2FA accounts. */
export function totpImportSummary(imported: number, skipped: number): string {
  if (imported === 0 && skipped > 0) { return tp('keyvault_crypto.totp_import_all_skipped', skipped, undefined, '文件里的 {count} 个账户都已存在或无效'); }
  if (skipped === 0) { return t('keyvault_crypto.modernkeyvaultaddflow.b3099a', undefined, '已导入 ') + imported.toString() + t('keyvault_crypto.modernkeyvaultaddflow.419e1c', undefined, ' 个 2FA 账户'); }
  return t('keyvault_crypto.modernkeyvaultaddflow.b3099a', undefined, '已导入 ') + imported.toString() + t('keyvault_crypto.keyvaultformpolicy.083ffe', undefined, ' 个，跳过 ') + tp('keyvault_crypto.totp_import_skipped_accounts', skipped, undefined, '{count} 个已存在或无效的账户');
}

/** A key saved with a passphrase before its public key could be derived has none until the passphrase is given. */
export function sshPublicKeyMissingHint(): string {
  return t('keyvault_crypto.keyvaultformpolicy.eff375', undefined, '这把密钥设有密码，还没有生成公钥。请在「密钥管理 → 私钥内容」里输入密码后保存。');
}

/**
 * A key whose type is not known yet: an encrypted PKCS#8 key (BEGIN ENCRYPTED PRIVATE KEY) hides its algorithm until
 * the passphrase is given in 密钥管理, and an OpenSSH key saved without a public key could not be read when it was
 * saved. Until then no list guesses a type.
 */
export function sshKeyTypePending(privateKey: string, publicKey: string): boolean {
  if (publicKey !== '') { return false; }
  return privateKey.indexOf('BEGIN ENCRYPTED PRIVATE KEY') >= 0 || privateKey.indexOf('BEGIN OPENSSH PRIVATE KEY') >= 0;
}

/** The type a list shows for a key: its label, or 类型待识别 while it is pending. */
export function sshKeyTypeText(privateKey: string, publicKey: string, typeLabel: string): string {
  return sshKeyTypePending(privateKey, publicKey) ? t('keyvault_crypto.keyvaultformpolicy.cb4be1', undefined, '类型待识别') : typeLabel;
}

/** How long an open file picker or the scanner explains the app being in the background (the 2FA page stays open). */
export const KEY_VAULT_PICKER_GRACE_MS: number = 60 * 1000;

/** Whether a picker opened at `since` still keeps the 2FA page unlocked at `now` (0 = no picker open). */
export function keyVaultPickerKeepsUnlocked(since: number, now: number): boolean {
  return since > 0 && now >= since && now - since <= KEY_VAULT_PICKER_GRACE_MS;
}

/** Batch delete wording, with the locked keys called out. */
export function keyVaultBatchDeleteMessage(count: number, lockedCount: number, ssh: boolean): string {
  let message: string = t('keyvault_crypto.keyvaultformpolicy.835fa5', undefined, '确定删除选中的 ') + (ssh ? tp('keyvault_crypto.batch_delete_ssh_keys', count, undefined, '{count} 把 SSH 密钥') : tp('keyvault_crypto.batch_delete_totp_accounts', count, undefined, '{count} 个 2FA 账户')) + t('keyvault_crypto.keyvaultformpolicy.f9810b', undefined, '吗？此操作不可恢复。');
  if (lockedCount > 0) { message += t('keyvault_crypto.keyvaultformpolicy.815236', undefined, '其中 ') + lockedCount.toString() + t('keyvault_crypto.keyvaultformpolicy.af7441', undefined, ' 把已锁定，删除前需要验证身份。'); }
  return message;
}
