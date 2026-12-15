import { t } from './i18n/I18nService';
/**
 * RustDeskRelayKeyVerificationPolicy — turn one hbbs route probe into a
 * verdict about the relay Key.
 *
 * hbbs (OSS and Server Pro) compares PunchHoleRequest.licence_key with its own
 * key before it looks the requested ID up. Probing a random, unregistered ID
 * therefore answers exactly one question without touching any real device:
 * LICENSE_MISMATCH means the Key is wrong, ID_NOT_EXIST/OFFLINE means hbbs
 * accepted it. Native presence error codes (rustdesk_ffi lib.rs):
 * 1 offline, 2 timeout, 3 invalid input, 4 transport, 5 unavailable,
 * 6 cancelled, 7 key rejected, 8 Server Pro licence seats exhausted,
 * 9 hbbs answered with a refusal that does not judge the key.
 */

export type RustDeskRelayKeyVerdict =
  | 'accepted'
  | 'rejected'
  | 'license_overuse'
  | 'login_required'
  | 'server_refused'
  | 'unreachable'
  | 'unverified';

export const RUSTDESK_RELAY_KEY_PROBE_TIMEOUT_MS: number = 4500;

/** A peer ID no RustDesk client registers (IDs are digits or user aliases). */
export function rustDeskRelayKeyProbePeerId(randomHex: string): string {
  const suffix: string = randomHex.replace(/[^0-9a-f]/gi, '').toLowerCase().substring(0, 16);
  return 'rdkeycheck-' + (suffix.length > 0 ? suffix : '0');
}

export function rustDeskRelayKeyVerdict(state: number, errorCode: number): RustDeskRelayKeyVerdict {
  if (state === 1) { return 'accepted'; }
  if (state === 2 && errorCode === 1) { return 'accepted'; }
  if (errorCode === 7) { return 'rejected'; }
  if (errorCode === 8) { return 'license_overuse'; }
  // Code 9 is a generic server refusal: it cannot prove login is required,
  // nor that the server has accepted the key.
  if (errorCode === 9) { return 'server_refused'; }
  if (errorCode === 2 || errorCode === 4) { return 'unreachable'; }
  return 'unverified';
}

export function rustDeskRelayKeyVerdictMessage(verdict: RustDeskRelayKeyVerdict, keyEmpty: boolean,
  serverProMode: boolean = false, tokenSent: boolean = false, accountReason: string = ''): string {
  switch (verdict) {
    case 'server_refused':
      if (tokenSent) {
        return t('rustdesk.rustdeskrelaykeyverification.508330', undefined, '已带上登录的账号检测，服务器仍拒绝：请确认这个账号有权使用该服务器，或联系管理员检查访问权限和服务器策略。');
      }
      if (serverProMode && accountReason.trim() !== '') {
        return t('rustdesk.rustdeskrelaykeyverification.29ea16', undefined, '这次检测没有带上账号，被服务器拒绝。原因：') + accountReason.trim();
      }
      return serverProMode
        ? t('rustdesk.rustdeskrelaykeyverification.70e655', undefined, '服务器拒绝了这次不带账号的检测，Key 尚未验证。请先登录账号，再连接实际设备；若仍被拒绝，请联系管理员检查访问权限和服务器策略。')
        : t('rustdesk.rustdeskrelaykeyverification.379b6f', undefined, '服务器拒绝了检测，Key 尚未验证。若服务商要求账号登录，请选择「Server Pro」并登录；否则请管理员检查 Key、访问权限和服务器策略。');
    case 'login_required':
      return serverProMode
        ? t('rustdesk.rustdeskrelaykeyverification.8ae139', undefined, '服务器要求登录后才能连接（检测请求不带账号，被拒绝是正常的）。登录 Server Pro 账号后，连接会自动带上账号。')
        : t('rustdesk.rustdeskrelaykeyverification.2788d0', undefined, '服务器拒绝了不带账号的请求，很可能要求登录后才能连接：请把「地址簿」选为「Server Pro」，用面板账号登录后再连接。');
    case 'accepted':
      return keyEmpty ? t('rustdesk.rustdeskrelaykeyverification.652251', undefined, '服务器接受了本次空 Key 检测；账号权限、远端设备及实际中继通道仍需在连接时确认') : t('rustdesk.rustdeskrelaykeyverification.71036b', undefined, 'Key 已通过服务器验证；实际设备是否允许连接仍由服务器和被控端决定');
    case 'rejected':
      return keyEmpty
        ? t('rustdesk.rustdeskrelaykeyverification.e8f0c8', undefined, '服务器要求 Key：请粘贴服务器 id_ed25519.pub 中的公钥，否则连接会被拒绝')
        : t('rustdesk.rustdeskrelaykeyverification.23cd5f', undefined, 'Key 与服务器不一致，连接会被拒绝：请重新粘贴服务器 id_ed25519.pub 中的公钥');
    case 'license_overuse':
      return t('rustdesk.rustdeskrelaykeyverification.3bf033', undefined, 'Server Pro 的授权设备数已用完，Key 尚未完成验证；请联系服务器管理员释放或增加授权');
    case 'unreachable':
      return t('rustdesk.rustdeskrelaykeyverification.288735', undefined, '暂时连不上 ID 服务器，Key 还没有验证；网络恢复后可在中继卡片上点「测试连接」');
    default:
      return t('rustdesk.rustdeskrelaykeyverification.f56fea', undefined, 'Key 暂未验证：服务器没有给出明确答复');
  }
}

/** Whether a verdict should block the user from moving on without a choice. */
export function rustDeskRelayKeyVerdictIsFailure(verdict: RustDeskRelayKeyVerdict): boolean {
  return verdict === 'rejected';
}
