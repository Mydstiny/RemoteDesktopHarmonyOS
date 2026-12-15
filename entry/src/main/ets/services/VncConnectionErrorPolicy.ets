/**
 * Stable, user-facing diagnosis for the VNC native handshake failures.
 *
 * The native layer keeps the wire error precise but intentionally does not
 * know about macOS setup instructions.  This policy turns the supported
 * failure markers into actionable guidance without exposing credentials or
 * changing the error paths of RDP, RustDesk or SSH.
 */
import { diagnoseVncRsaAesFailure, VncRsaAesFailureCopy } from './vnc/VncRsaAesTrustPolicy';
import { t } from './i18n/I18nService';

export interface VncConnectionErrorDiagnosis {
  title: string;
  detail: string;
  code: string;
}

const MAC_VNC_PASSWORD_PATH: string = '系统设置 → 通用 → 共享 → 屏幕共享 → ⓘ → 打开「VNC 查看者可使用密码控制屏幕」' +
  '（VNC viewers may control screen with password）';

/** Extract the native "E-VNC-PHASE-<PHASE>-TIMEOUT" code, or ''. */
export function vncPhaseTimeoutCode(message: string): string {
  const marker: string = 'E-VNC-PHASE-';
  const start: number = message.indexOf(marker);
  if (start < 0) { return ''; }
  const end: number = message.indexOf('-TIMEOUT', start + marker.length);
  if (end < 0) { return ''; }
  const phase: string = message.substring(start + marker.length, end);
  for (let index: number = 0; index < phase.length; index++) {
    const ch: string = phase.charAt(index);
    if (!((ch >= 'A' && ch <= 'Z') || ch === '_')) { return ''; }
  }
  return phase === '' ? '' : marker + phase + '-TIMEOUT';
}

function phaseTimeoutDetail(code: string): string {
  if (code === 'E-VNC-PHASE-SECURITY_RESULT-TIMEOUT' || code === 'E-VNC-PHASE-SERVER_INIT-TIMEOUT' ||
    code === 'E-VNC-PHASE-FIRST_UPDATE-TIMEOUT') {
    return t('vnc.vncconnectionerrorpolicy.0cde06', undefined, '已通过认证，但 Mac 没有开始发送画面。请在 Mac 上确认共享请求或先登录 Mac 桌面；') +
      t('vnc.vncconnectionerrorpolicy.d4d905', undefined, '若 Mac 停在登录窗口或锁屏，请先解锁后重试。');
  }
  if (code === 'E-VNC-PHASE-TCP_CONNECT-TIMEOUT') {
    return t('vnc.vncconnectionerrorpolicy.dbc671', undefined, '无法在限定时间内连到目标端口。请确认地址、端口（Mac 默认 5900）以及目标端已开启屏幕共享/VNC 服务。');
  }
  if (code === 'E-VNC-PHASE-TLS-TIMEOUT') {
    return t('vnc.vncconnectionerrorpolicy.06c65a', undefined, 'TLS 握手超时。Mac 屏幕共享不提供 TLS：请关闭主机 TLS，并把安全策略改为「可信网络」。');
  }
  if (code === 'E-VNC-PHASE-BANNER-TIMEOUT') {
    return t('vnc.vncconnectionerrorpolicy.d21aef', undefined, '目标端口已连通，但没有返回 VNC 协议版本。请确认该端口确实是 VNC 服务，而不是其他程序。');
  }
  return t('vnc.vncconnectionerrorpolicy.e30e70', undefined, '服务器在 VNC 握手阶段没有响应，请检查网络后重试。');
}

/** Mac 高性能 (type 33) start failures; null for anything else. Checked before the generic markers. */
function diagnoseVncAppleConnectionError(message: string): VncConnectionErrorDiagnosis | null {
  if (message.indexOf('E-VNC-APPLE-KEY-CHANGED') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.fca330', undefined, 'Mac 主机身份已变化'),
      detail: t('vnc.vncconnectionerrorpolicy.2d810c', undefined, '这台 Mac 出示的身份与上次确认的不同，连接已停止，密码没有发送。再次连接时会显示新旧指纹供你核对。'),
      code: 'E-VNC-APPLE-KEY-CHANGED'
    };
  }
  if (message.indexOf('E-VNC-APPLE-AUTH-REJECTED') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.ea36a9', undefined, 'Mac 账户认证失败'),
      detail: t('vnc.vncconnectionerrorpolicy.4e9e27', undefined, 'Mac 拒绝了当前的用户名或密码。请填写 Mac 账户的短名称和登录密码，并确认该用户在「屏幕共享」的允许访问列表中。'),
      code: 'E-VNC-APPLE-AUTH-REJECTED'
    };
  }
  if (message.indexOf('E-VNC-APPLE-BUSY') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.4f57d4', undefined, 'Mac 暂时拒绝了连接'),
      detail: t('vnc.vncconnectionerrorpolicy.f3ef62', undefined, 'Mac 的屏幕共享服务在握手中途断开了连接，密码没有发送。请稍候几秒再试；反复出现时可在 Mac 上关闭再打开屏幕共享。'),
      code: 'E-VNC-APPLE-BUSY'
    };
  }
  if (message.indexOf('E-VNC-APPLE-AUTH') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.7c57ea', undefined, 'Mac 认证未完成'),
      detail: t('vnc.vncconnectionerrorpolicy.883aa2', undefined, '与 Mac 的认证没有完成。请确认网络稳定、Mac 已开启屏幕共享后重试。'),
      code: 'E-VNC-APPLE-AUTH'
    };
  }
  return null;
}

export function diagnoseVncConnectionError(nativeMessage: string): VncConnectionErrorDiagnosis {
  const message: string = nativeMessage.trim();
  const apple: VncConnectionErrorDiagnosis | null = diagnoseVncAppleConnectionError(message);
  if (apple !== null) { return apple; }
  const rsaAes: VncRsaAesFailureCopy | null = diagnoseVncRsaAesFailure(message);
  if (rsaAes !== null) { return { title: rsaAes.title, detail: rsaAes.detail, code: rsaAes.code }; }
  if (message.indexOf('SSL routines::wrong version number') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.7f3609', undefined, 'VNC TLS 配置不匹配'),
      detail: t('vnc.vncconnectionerrorpolicy.35b1fe', undefined, '目标端口没有使用 TLS（返回的是明文 RFB）。连接 Mac 屏幕共享时请关闭主机 TLS，并选择「可信网络」；只有目标端确实提供 TLS 时才开启 TLS。'),
      code: 'E-VNC-TLS-VERSION'
    };
  }
  if (message.indexOf('E-VNC-ENCRYPTION-REQUIRED') >= 0 && message.indexOf('ra2ne_only=1') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.47a2f3', undefined, '服务器的 RSA-AES 不加密画面'),
      detail: t('vnc.vncconnectionerrorpolicy.a76ea2', undefined, '这台主机的安全策略是「仅加密」，服务器只提供「RSA-AES 认证、之后不加密」（RA2ne）的方式，连接已停止，密码没有发送。') +
        t('vnc.vncconnectionerrorpolicy.c71908', undefined, 'RealVNC Server 请在「选项 → 安全」中把 Encryption 设为「Always on」或「Prefer on」；TigerVNC 请启用 RA2 或 RA2_256。') +
        t('vnc.vncconnectionerrorpolicy.260d67', undefined, '只在局域网等可信网络中使用时，也可以把安全策略改为「可信网络」。'),
      code: 'E-VNC-ENCRYPTION-REQUIRED'
    };
  }
  if (message.indexOf('E-VNC-ENCRYPTION-REQUIRED') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.40128d', undefined, '服务器没有提供加密连接'),
      detail: t('vnc.vncconnectionerrorpolicy.ec3d49', undefined, '这台主机的安全策略是「仅加密」，但服务器既没有 TLS，也没有 RSA-AES 加密，连接已停止，密码没有发送。') +
        t('vnc.vncconnectionerrorpolicy.b3b2f1', undefined, 'RealVNC Server 请在「选项 → 安全」中把 Encryption 设为「Always on」或「Prefer on」；TigerVNC 请启用 RA2 安全类型。') +
        t('vnc.vncconnectionerrorpolicy.5046b0', undefined, 'Mac 屏幕共享请在局域网内把安全策略改为「可信网络」。'),
      code: 'E-VNC-ENCRYPTION-REQUIRED'
    };
  }
  // No longer produced (仅加密 now also accepts RSA-AES); kept for older diagnostic logs and journals.
  if (message.indexOf('E-VNC-TLS-REQUIRED') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.befcf1', undefined, 'VNC 安全策略要求加密'),
      detail: t('vnc.vncconnectionerrorpolicy.b701de', undefined, '当前主机使用「仅加密」策略，需要 TLS 或 RSA-AES 加密。Mac 屏幕共享不提供这两种加密，局域网内请把主机安全策略改为「可信网络」；') +
        t('vnc.vncconnectionerrorpolicy.1ec8b1', undefined, 'RealVNC 服务器提供 RSA-AES 时会自动加密连接。'),
      code: 'E-VNC-TLS-REQUIRED'
    };
  }
  if (message.indexOf('E-VNC-AUTH-UNSUPPORTED') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.c08f26', undefined, 'VNC 认证方式不受支持'),
      detail: t('vnc.vncconnectionerrorpolicy.a65dbd', undefined, '服务器没有提供本应用可用的认证方式。Mac 请任选其一：① 在') + MAC_VNC_PASSWORD_PATH +
        t('vnc.vncconnectionerrorpolicy.c50aa4', undefined, '并设置 VNC 密码，然后在主机里填写该密码；② 在主机编辑页填写「Mac 用户名」，密码填该 Mac 账户的登录密码。'),
      code: 'E-VNC-AUTH-UNSUPPORTED'
    };
  }
  if (message.indexOf('E-VNC-AUTH-FAILED type=30') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.ea36a9', undefined, 'Mac 账户认证失败'),
      detail: t('vnc.vncconnectionerrorpolicy.6cfdb6', undefined, 'Mac 拒绝了当前的 Mac 用户名或账户密码。请确认用户名为 Mac 的账户名（短名称），密码为该账户的登录密码，') +
        t('vnc.vncconnectionerrorpolicy.18455b', undefined, '并确认该用户已在「屏幕共享」的允许访问列表中；也可清空用户名改用 VNC 密码。'),
      code: 'E-VNC-AUTH-PASSWORD-ARD'
    };
  }
  if (message.indexOf('VNC security authentication failed') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.562e2b', undefined, 'VNC 密码认证失败'),
      detail: t('vnc.vncconnectionerrorpolicy.650a6e', undefined, '服务器要求 VNC 密码，但拒绝了当前密码。macOS 请在') + MAC_VNC_PASSWORD_PATH +
        t('vnc.vncconnectionerrorpolicy.bd57af', undefined, '，并使用那里设置的独立 VNC 密码，不要使用 Mac 登录密码；传统 VNC 密码通常只取前 8 个 ASCII 字符。') +
        t('vnc.vncconnectionerrorpolicy.21a22e', undefined, '如需用 Mac 账户登录，请在主机编辑页填写 Mac 用户名。'),
      code: 'E-VNC-AUTH-PASSWORD'
    };
  }
  if (message.indexOf('VNC password is required') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.3c7c8c', undefined, 'VNC 未提供可用密码'),
      detail: t('vnc.vncconnectionerrorpolicy.1a9b34', undefined, '服务器要求 VNC 密码。请在主机编辑页输入密码；编辑已有主机时，留空表示保留已保存密码，输入内容才会替换它。'),
      code: 'E-VNC-AUTH-MISSING'
    };
  }
  const phaseCode: string = vncPhaseTimeoutCode(message);
  if (phaseCode !== '') {
    return {
      title: phaseCode === 'E-VNC-PHASE-SECURITY_RESULT-TIMEOUT' ||
        phaseCode === 'E-VNC-PHASE-SERVER_INIT-TIMEOUT' || phaseCode === 'E-VNC-PHASE-FIRST_UPDATE-TIMEOUT' ?
        t('vnc.vncconnectionerrorpolicy.fc028f', undefined, 'Mac 尚未开始共享画面') : t('vnc.vncconnectionerrorpolicy.a2c034', undefined, 'VNC 连接超时'),
      detail: phaseTimeoutDetail(phaseCode),
      code: phaseCode
    };
  }
  if (message.indexOf('timed out') >= 0 || message.toUpperCase().indexOf('TIMEOUT') >= 0) {
    return {
      title: t('vnc.vncconnectionerrorpolicy.a2c034', undefined, 'VNC 连接超时'),
      detail: message,
      code: 'E-VNC-TIMEOUT'
    };
  }
  return {
    title: t('vnc.vncconnectionerrorpolicy.dfae7a', undefined, 'VNC 连接失败'),
    detail: message === '' ? t('vnc.vncconnectionerrorpolicy.5a3ede', undefined, 'VNC 服务器未返回可用诊断。') : message,
    code: 'E-VNC-CONNECTION'
  };
}
