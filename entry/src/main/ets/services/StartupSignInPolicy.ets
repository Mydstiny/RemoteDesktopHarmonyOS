import { t } from './i18n/I18nService';

/** Why a sign-in did not go through. */
export type SignInFailureKind = 'cancelled' | 'unsupported' | 'failed';

/** Account Kit: the user closed the system's sheet. */
export const SIGN_IN_CANCELLED: number = 1001502002;
/** Account Kit: this developer account may not use it. */
export const SIGN_IN_UNSUPPORTED: number = 1001502014;

export function signInFailureKind(code: number): SignInFailureKind {
  if (code === SIGN_IN_CANCELLED) { return 'cancelled'; }
  return code === SIGN_IN_UNSUPPORTED ? 'unsupported' : 'failed';
}

/** One line under the buttons; what the system said goes to the log. */
export function signInFailureMessage(code: number): string {
  const kind: SignInFailureKind = signInFailureKind(code);
  if (kind === 'cancelled') { return t('nav_hosts.loginpage.583217', undefined, '已取消登录'); }
  if (kind === 'unsupported') { return ''; }
  if (code === 0) { return t('nav_hosts.loginpage.failed', undefined, '登录没有成功，请检查网络后重试'); }
  return t('nav_hosts.loginpage.failed_code', [{ key: 'code', value: code.toString() }], '登录没有成功，请检查网络后重试（{code}）');
}
