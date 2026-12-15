import { t } from './i18n/I18nService';
/**
 * Master password rules (user decision 2026-10-04): no length or complexity
 * requirement. A password must not be empty and both entries must match; it
 * is used exactly as typed, never trimmed or truncated. Unlocking an existing
 * password is not affected by these rules.
 */
export function masterPasswordValueAcceptable(password: string): boolean {
  return password.length > 0;
}

/** '' when the new password can be set; otherwise the message to show. */
export function masterPasswordSetupError(password: string, confirm: string): string {
  if (!masterPasswordValueAcceptable(password)) { return t('rdp.masterpasswordpolicy.5e9585', undefined, '请输入主密码'); }
  if (password !== confirm) { return t('rdp.masterpasswordpolicy.3e2b22', undefined, '两次输入的密码不一致'); }
  return '';
}

/** '' when the master password can be changed from current to next; otherwise the message to show. */
export function masterPasswordChangeError(current: string, next: string, confirm: string): string {
  if (!masterPasswordValueAcceptable(current)) {
    return t('keyvault_crypto.masterpasswordpolicy.change_current_required', undefined, '请输入当前主密码');
  }
  const setup: string = masterPasswordSetupError(next, confirm);
  if (setup !== '') { return setup; }
  if (next === current) {
    return t('keyvault_crypto.masterpasswordpolicy.change_same', undefined, '新主密码与当前主密码相同');
  }
  return '';
}
