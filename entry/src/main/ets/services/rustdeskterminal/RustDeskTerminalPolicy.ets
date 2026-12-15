/**
 * RustDesk native terminal: what the person sees and the decisions before and during a connection (plan 4.8, 4.9,
 * UI spec 2026-11-06-rustdesk-terminal-ui-spec.html). Pure functions, no storage and no native calls, so host tests
 * can drive them.
 *
 * Two rules sit under all of it:
 *  - the terminal exists only in a Debug build whose native layer says the terminal purpose is usable (X3); a
 *    Release build shows no entry. The native layer refuses an open on its own as well;
 *  - the page's own checks (direct address, shared access key) only spare the person a wait. The decision that
 *    matters is made natively before any credential is sent (rustdesk_ffi channel gates), and the native codes
 *    `requires_verified_channel` and friends come back as the same rejection page.
 */
import { RustDeskTerminalOpenConfig } from '../../types/rdpnapi';
import { RustDeskTunnelLinkedDevice } from '../rustdesktunnel/RustDeskTunnelHostPolicy';
import { RustDeskTunnelSecrets } from '../rustdesktunnel/RustDeskTunnelSecretSource';
import { t } from '../i18n/I18nService';

/** Bit 1 of the channel capabilities' effective mask is the terminal. */
export const RUSTDESK_TERMINAL_PURPOSE_BIT: number = 2;

/** Auth question kinds the native layer asks (channel/auth.rs KIND_*). */
export const RUSTDESK_TERMINAL_AUTH_PASSWORD: number = 1;
export const RUSTDESK_TERMINAL_AUTH_TWO_FACTOR: number = 2;
export const RUSTDESK_TERMINAL_AUTH_APPROVAL: number = 3;
export const RUSTDESK_TERMINAL_AUTH_SECURITY_NOTICE: number = 4;

/** X3: the entry exists only where the build is Debug and the native layer can serve the terminal. */
export function rustDeskTerminalOffered(debugBuild: boolean, effectiveMask: number): boolean {
  return debugBuild && (effectiveMask & RUSTDESK_TERMINAL_PURPOSE_BIT) !== 0;
}

// ---------------------------------------------------------------------------
// Entry decision
// ---------------------------------------------------------------------------

export type RustDeskTerminalRefusalReason = 'direct' | 'shared_access_key' | 'unsigned' | 'plain';

export class RustDeskTerminalEntryFacts {
  offered: boolean = false;
  hostLocked: boolean = false;
  lockGatePassed: boolean = false;
  /** The master password is set and locked and the host has a saved RustDesk password to read. */
  needsUnlockForSavedPassword: boolean = false;
  unlockedInFlow: boolean = false;
  /** The host connects by a direct address. */
  direct: boolean = false;
  /** The host's server key is a shared access key (-k). */
  sharedAccessKey: boolean = false;
}

export type RustDeskTerminalEntryAction =
  'hidden' | 'lock_gate' | 'unlock_first' | 'reject_direct' | 'reject_shared_key' | 'connect';

export function rustDeskTerminalEntryAction(facts: RustDeskTerminalEntryFacts): RustDeskTerminalEntryAction {
  if (!facts.offered) { return 'hidden'; }
  // D19: the same lock gate as the host's other entries, before anything else is shown.
  if (facts.hostLocked && !facts.lockGatePassed) { return 'lock_gate'; }
  // The refusal needs no network and no password; show it before asking for an unlock.
  if (facts.direct) { return 'reject_direct'; }
  if (facts.sharedAccessKey) { return 'reject_shared_key'; }
  if (facts.needsUnlockForSavedPassword && !facts.unlockedInFlow) { return 'unlock_first'; }
  return 'connect';
}

// ---------------------------------------------------------------------------
// Error and rejection views
// ---------------------------------------------------------------------------

export type RustDeskTerminalViewKind =
  'rejection' | 'identity_changed' | 'identity_unreadable' | 'os_account' | 'error' | 'unsupported';

export type RustDeskTerminalAction =
  'back' | 'retry' | 'new_shell' | 'use_ssh' | 'learn_more' | 'manage_trust' | 'enter_password' | 'enter_os_account' |
  'unlock';

export class RustDeskTerminalErrorView {
  kind: RustDeskTerminalViewKind = 'error';
  icon: string = '!';
  title: string = '';
  message: string = '';
  primary: RustDeskTerminalAction = 'back';
  secondary: RustDeskTerminalAction | '' = '';
  tertiary: RustDeskTerminalAction | '' = '';
  /** The chain of events is over for this connection: a retry is a new connection. */
  retryable: boolean = false;
  /** Seconds the device asked us to wait (login lock), 0 when none. */
  retryAfterSeconds: number = 0;
}

function view(kind: RustDeskTerminalViewKind, icon: string, title: string, message: string,
  primary: RustDeskTerminalAction, secondary: RustDeskTerminalAction | '' = '',
  tertiary: RustDeskTerminalAction | '' = ''): RustDeskTerminalErrorView {
  const result: RustDeskTerminalErrorView = new RustDeskTerminalErrorView();
  result.kind = kind;
  result.icon = icon;
  result.title = title;
  result.message = message;
  result.primary = primary;
  result.secondary = secondary;
  result.tertiary = tertiary;
  return result;
}

export const RUSTDESK_TERMINAL_REJECTION_TITLE: string = '此连接无法使用 RustDesk 终端';

function rejectionFor(subject: string): RustDeskTerminalErrorView {
  return view('rejection', '🛡', RUSTDESK_TERMINAL_REJECTION_TITLE,
    t('rustdesk.rustdeskterminalpolicy.77c92b', undefined, '终端需要加密且能验证设备身份。这条连接是') + subject + t('rustdesk.rustdeskterminalpolicy.370ee2', undefined, '，输入的命令和密码可能被他人看到。'),
    'use_ssh', 'learn_more', 'back');
}

/** The rejection page (D5). There is deliberately no "continue anyway". */
export function rustDeskTerminalRejection(reason: RustDeskTerminalRefusalReason): RustDeskTerminalErrorView {
  if (reason === 'direct') { return rejectionFor(t('rustdesk.rustdeskcardbadgepolicy.a7dd3b', undefined, '直连')); }
  if (reason === 'shared_access_key') { return rejectionFor(t('rustdesk.rustdeskterminalpolicy.722c4a', undefined, '使用共享访问密钥的连接')); }
  if (reason === 'unsigned') { return rejectionFor(t('rustdesk.rustdeskterminalpolicy.79d569', undefined, '服务器未返回设备签名的连接')); }
  return rejectionFor(t('rustdesk.rustdeskterminalpolicy.3a9aec', undefined, '未加密的连接'));
}

/** The native gate's `detail` text names why; it is one of four words (channel/error.rs gate_reason). */
export function rustDeskTerminalRefusalReasonOf(detail: string): RustDeskTerminalRefusalReason {
  const word: string = detail.trim();
  if (word === 'direct') { return 'direct'; }
  if (word === 'shared_access_key') { return 'shared_access_key'; }
  if (word === 'unsigned') { return 'unsigned'; }
  return 'plain';
}

export const RUSTDESK_TERMINAL_UNSUPPORTED_MESSAGE: string = '手机端和版本过旧的 RustDesk 不提供终端。';

/**
 * The page for a failed open or a terminal that failed while running. `name` is the native error name
 * (channel/error.rs), never shown to the person. `osAccountSent` is whether this attempt carried a Windows account.
 */
export function rustDeskTerminalErrorView(name: string, detail: string, retryAfterSeconds: number,
  osAccountSent: boolean): RustDeskTerminalErrorView {
  if (name === 'requires_verified_channel') {
    return rustDeskTerminalRejection(rustDeskTerminalRefusalReasonOf(detail));
  }
  if (name === 'terminal_unsupported') {
    return view('unsupported', '📵', t('rustdesk.rustdeskterminalpolicy.f6d100', undefined, '此设备不支持终端'), RUSTDESK_TERMINAL_UNSUPPORTED_MESSAGE, 'back');
  }
  if (name === 'peer_identity_changed') {
    return view('identity_changed', '⚠️', t('rustdesk.rustdeskterminalpolicy.e5d0ac', undefined, '设备身份已变化'),
      t('rustdesk.rustdeskterminalpolicy.55d289', undefined, '这台设备的身份和首次连接时记录的不一致。可能是对方重装了系统或更换了 RustDesk 密钥，也可能有人在冒充。为保护你的输入，没有继续连接。'),
      'back', 'manage_trust');
  }
  if (name === 'peer_pin_unavailable') {
    return view('identity_unreadable', '🛡', t('rustdesk.rustdeskterminalpolicy.cda9ab', undefined, '无法读取设备身份记录'),
      t('rustdesk.rustdeskterminalpolicy.37af04', undefined, '为避免把一台陌生设备当成首次连接，没有继续。请先解锁或稍后重试。'), 'unlock', 'retry', 'back');
  }
  if (name === 'secrets_unreadable') {
    // Not a native error: the page could not read the saved server key or password (locked, in conflict).
    return view('error', '🔒', t('rustdesk.rustdeskterminalpolicy.ed736d', undefined, '无法读取已保存的连接信息'), t('rustdesk.rustdeskterminalpolicy.d0c350', undefined, '服务器密钥需要先解锁。解锁后重试。'), 'unlock', 'back');
  }
  if (name === 'no_permission_terminal') {
    return view('error', '🚫', t('rustdesk.rustdeskterminalpolicy.b3a1a9', undefined, '对方关闭了终端'), t('rustdesk.rustdeskterminalpolicy.555075', undefined, '在被控端 RustDesk 权限设置中开启。'), 'retry', 'back');
  }
  if (name === 'os_login_required') {
    return view('os_account', '🔑', t('rustdesk.rustdeskterminal.0a6d33', undefined, '需要 Windows 账户'), t('rustdesk.rustdeskterminalpolicy.1ecc19', undefined, '对方还没有用户登录。'), 'enter_os_account', 'back');
  }
  if (name === 'os_login_rejected') {
    return view('os_account', '🔑', t('rustdesk.rustdeskterminalpolicy.2b4a58', undefined, 'Windows 账户不正确'), t('rustdesk.rustdeskterminalpolicy.c04e10', undefined, '多次失败会被临时锁定。'), 'enter_os_account', 'back');
  }
  if (name === 'login_locked') {
    const locked: RustDeskTerminalErrorView = view('error', '⏳', t('rustdesk.rustdeskterminalpolicy.9a5a36', undefined, '尝试过于频繁'), t('rustdesk.rustdeskterminalpolicy.52e54d', undefined, '请稍后再试。'), 'back');
    locked.retryAfterSeconds = retryAfterSeconds;
    return locked;
  }
  if (name === 'terminal_open_failed') {
    const text: string = detail.trim() === '' ? t('rustdesk.rustdeskterminalpolicy.42078f', undefined, '对端没有说明原因。') : t('rustdesk.rustdeskterminalpolicy.3a310e', undefined, '对端说明：') + detail.trim();
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.c02ac8', undefined, '终端打开失败'), text, 'retry', 'back');
  }
  if (name === 'terminal_data_invalid' || name === 'protocol_error') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.bde99f', undefined, '终端连接异常'), t('rustdesk.rustdeskterminalpolicy.884a6c', undefined, '连接已终止以保护数据。'), 'new_shell', 'back');
  }
  if (name === 'terminal_input_overflow') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.18ab5c', undefined, '输入过多'), t('rustdesk.rustdeskterminalpolicy.e40509', undefined, '稍等一下再输入。'), 'back');
  }
  if (name === 'too_many_connections') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.224ef8', undefined, '这台设备的连接太多'), t('rustdesk.rustdeskterminalpolicy.b19824', undefined, '请先关闭一些 SSH 或终端连接。'), 'back');
  }
  if (name === 'auth_failed') {
    return view('error', '🔑', t('rustdesk.rustdeskterminalpolicy.ff6cb4', undefined, 'RustDesk 密码不正确'), t('rustdesk.rustdeskterminalpolicy.37d777', undefined, '这是 RustDesk 的密码，不是 SSH 密码。'), 'enter_password', 'back');
  }
  if (name === 'auth_expired' || name === 'login_refused') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.1094f8', undefined, '对方未接受连接'), t('rustdesk.rustdeskterminalpolicy.f454c8', undefined, '请联系对方，或改用密码访问。'), 'retry', 'back');
  }
  if (name === 'connection_not_allowed') {
    return view('error', '🚫', t('rustdesk.rustdeskterminalpolicy.2a7e17', undefined, '对方拒绝了这次连接'), t('rustdesk.rustdeskterminalpolicy.519a0e', undefined, '被控端限制了此类连接。'), 'back');
  }
  if (name === 'peer_unavailable') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.3f0dfc', undefined, '无法连接 RustDesk 设备'), t('rustdesk.rustdeskterminalpolicy.364df6', undefined, '对方离线或 ID 错误。'), 'retry', 'back');
  }
  if (name === 'needs_interaction') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.ef381e', undefined, '这个操作需要你确认'), t('rustdesk.rustdeskterminalpolicy.3325e0', undefined, '对方要求批准或输入验证码，请重新连接。'), 'retry', 'back');
  }
  if (name === 'cancelled') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.22703c', undefined, '连接已取消'), '', 'back');
  }
  if (name === 'channel_unavailable' || name === 'channel_not_implemented') {
    return view('unsupported', '📵', t('rustdesk.rustdeskterminalpolicy.51c1e6', undefined, '此版本不提供 RustDesk 终端'), '', 'back');
  }
  if (name === 'timeout') {
    return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.3f0dfc', undefined, '无法连接 RustDesk 设备'), t('rustdesk.rustdeskterminalpolicy.a8f2b5', undefined, '对方没有及时回应。'), 'retry', 'back');
  }
  // Route, key exchange, peer closed and everything else: the device could not be reached or dropped us.
  return view('error', '⚠️', t('rustdesk.rustdeskterminalpolicy.3f0dfc', undefined, '无法连接 RustDesk 设备'), t('rustdesk.rustdeskterminalpolicy.766929', undefined, '请检查网络和对方设备后重试。'), 'retry', 'back');
}

/**
 * Shown once per device, when the first terminal on it opened (the identity record is made at the same time, so the
 * first use is also the only time): the person should know the shell's user is chosen by the controlled side.
 */
export const RUSTDESK_TERMINAL_FIRST_USE_TITLE: string = '终端以谁的身份运行';
export const RUSTDESK_TERMINAL_FIRST_USE_BODY: string =
  'shell 的用户由被控端决定：Windows 是当前登录的用户，macOS 是当前控制台用户，Linux 无人登录时可能是 root。\nRustDesk 终端不会向你索要被控端的系统账户，除非 Windows 明确要求。';

/** The native error names by code (channel/error.rs; the contract test compares this table with the Rust one). */
export const RUSTDESK_TERMINAL_ERROR_NAMES: string[] = [
  'invalid_argument', 'channel_unavailable', 'channel_not_implemented', 'too_many_connections',
  'duplicate_connection', 'cancelled', 'timeout', 'route_failed', 'peer_channel_failed', 'peer_verification_failed',
  'requires_verified_channel', 'peer_identity_changed', 'peer_pin_unavailable', 'needs_interaction',
  'plain_not_acknowledged', 'auth_failed', 'auth_expired', 'login_refused', 'no_permission_tunnel',
  'no_permission_terminal', 'target_unreachable', 'connection_not_allowed', 'login_locked', 'os_login_required',
  'os_login_rejected', 'protocol_error', 'peer_closed', 'unsupported_transport', 'internal', 'peer_unavailable',
  'terminal_unsupported', 'terminal_open_failed', 'terminal_data_invalid', 'terminal_input_overflow'
];

/** Code -1 is index 0. 'unknown' for anything outside the table. */
export function rustDeskTerminalErrorNameOf(code: number): string {
  const index: number = -Math.trunc(code) - 1;
  return Number.isInteger(code) && code < 0 && index < RUSTDESK_TERMINAL_ERROR_NAMES.length ?
    RUSTDESK_TERMINAL_ERROR_NAMES[index] : 'unknown';
}

/** The native `ended` event's `endKind`. */
export const RUSTDESK_TERMINAL_ENDED_SHELL_EXITED: number = 1;
export const RUSTDESK_TERMINAL_ENDED_CLOSED: number = 2;
export const RUSTDESK_TERMINAL_ENDED_FAILED: number = 3;

/** The line at the bottom of a terminal that ended (UI spec chapter 5 and 8c, 8d). */
export class RustDeskTerminalEndBanner {
  headline: string = '';
  detail: string = '';
  action: RustDeskTerminalAction = 'new_shell';
  /** The shell finished by itself (exit code); false for a lost or ended-for-protection connection. */
  shellExited: boolean = false;
}

function endBanner(headline: string, detail: string, shellExited: boolean): RustDeskTerminalEndBanner {
  const result: RustDeskTerminalEndBanner = new RustDeskTerminalEndBanner();
  result.headline = headline;
  result.detail = detail;
  result.shellExited = shellExited;
  return result;
}

/**
 * `endKind` 1 the shell exited (value = exit code), 2 the page closed it (no banner), 3 the connection failed (value =
 * the native code). `overflow`: the page fell behind the output and the terminal was ended on purpose.
 */
export function rustDeskTerminalEndedBanner(endKind: number, value: number, overflow: boolean): RustDeskTerminalEndBanner | null {
  if (overflow) { return endBanner(t('rustdesk.rustdeskterminal.8b1d92', undefined, '终端输出过快'), t('rustdesk.rustdeskterminal.aa18f9', undefined, ' · 为避免丢失内容，连接已终止'), false); }
  if (endKind === RUSTDESK_TERMINAL_ENDED_SHELL_EXITED) {
    return endBanner(t('rustdesk.rustdeskterminalpolicy.3af546', undefined, '会话已结束'), t('rustdesk.rustdeskterminalpolicy.7b0c0a', undefined, '（退出码 ') + Math.trunc(value).toString() + t('common.punct.close_paren', undefined, '）'), true);
  }
  if (endKind === RUSTDESK_TERMINAL_ENDED_CLOSED) { return null; }
  const name: string = rustDeskTerminalErrorNameOf(value);
  if (name === 'terminal_data_invalid' || name === 'protocol_error') {
    return endBanner(t('rustdesk.rustdeskterminalpolicy.bde99f', undefined, '终端连接异常'), t('rustdesk.rustdeskterminalpolicy.11edbb', undefined, ' · 连接已终止以保护数据'), false);
  }
  return endBanner(t('rustdesk.rustdeskterminalpolicy.570f6d', undefined, '连接已断开'), t('rustdesk.rustdeskterminalpolicy.3ee413', undefined, '，shell 已结束'), false);
}

// ---------------------------------------------------------------------------
// Progress and the security badge
// ---------------------------------------------------------------------------

export type RustDeskTerminalProgressStep = 'device' | 'identity' | 'open' | 'approval';

export function rustDeskTerminalProgressTitle(step: RustDeskTerminalProgressStep): string {
  if (step === 'device') { return t('rustdesk.rustdeskterminalpolicy.3666eb', undefined, '正在连接设备…'); }
  if (step === 'identity') { return t('rustdesk.rustdeskterminalpolicy.33928b', undefined, '正在验证设备身份…'); }
  if (step === 'approval') { return t('rustdesk.rustdeskterminalpolicy.23bc69', undefined, '正在等待对方批准…'); }
  return t('rustdesk.rustdeskterminalpolicy.7dadaa', undefined, '正在打开终端…');
}

/** Native stage numbers (channel.rs ChannelStage) to the three steps of the terminal. */
export function rustDeskTerminalStepOfStage(stage: number): RustDeskTerminalProgressStep {
  // Stage 7 is WaitingApproval: the request was sent and the device's user has to click (N1).
  if (stage === 7) { return 'approval'; }
  if (stage >= 6) { return 'open'; }
  if (stage >= 4) { return 'identity'; }
  return 'device';
}

export const RUSTDESK_TERMINAL_BADGE_VERIFIED: string = '已加密 · 设备身份已验证';
export const RUSTDESK_TERMINAL_BADGE_VERIFIED_SHORT: string = '已加密 · 已验证';
export const RUSTDESK_TERMINAL_BADGE_EXPLANATION: string = '由 ID 服务器签名验证，并和首次记录比对。';

/** The terminal only ever runs on an encrypted channel with a verified identity; anything else shows no badge. */
export function rustDeskTerminalBadge(encrypted: boolean, verified: boolean, narrow: boolean): string {
  if (!encrypted || !verified) { return ''; }
  return narrow ? RUSTDESK_TERMINAL_BADGE_VERIFIED_SHORT : RUSTDESK_TERMINAL_BADGE_VERIFIED;
}

/** 64 hex digits grouped by four, for the identity pages; '' for anything else. */
export function rustDeskTerminalFingerprint(identityKeyHex: string): string {
  if (identityKeyHex.length !== 64) { return ''; }
  for (let i = 0; i < identityKeyHex.length; i++) {
    const c: number = identityKeyHex.charCodeAt(i);
    if (!((c >= 48 && c <= 57) || (c >= 97 && c <= 102))) { return ''; }
  }
  const groups: string[] = [];
  for (let i = 0; i < identityKeyHex.length; i += 4) { groups.push(identityKeyHex.substring(i, i + 4)); }
  return groups.join(' ');
}

// ---------------------------------------------------------------------------
// Auth prompts
// ---------------------------------------------------------------------------

export class RustDeskTerminalPromptView {
  known: boolean = false;
  title: string = '';
  subtitle: string = '';
  /** 'secret' a password field, 'code' a numeric field, 'confirm' a button and no field, 'wait' nothing at all. */
  field: 'secret' | 'code' | 'confirm' | 'wait' | 'none' = 'none';
  primary: string = '';
  secondary: string = '';
  attemptsRemaining: number = 0;
}

export function rustDeskTerminalPromptView(kind: number, attemptsRemaining: number): RustDeskTerminalPromptView {
  const result: RustDeskTerminalPromptView = new RustDeskTerminalPromptView();
  result.attemptsRemaining = attemptsRemaining;
  if (kind === RUSTDESK_TERMINAL_AUTH_PASSWORD) {
    result.known = true;
    result.title = t('rustdesk.rustdeskterminalpolicy.0fc9bc', undefined, 'RustDesk 访问密码');
    result.subtitle = t('rustdesk.rustdeskterminalpolicy.8c7037', undefined, '这是 RustDesk 的密码，不是 SSH 密码');
    result.field = 'secret';
    result.primary = t('rustdesk.rustdeskterminal.f526c8', undefined, '确定');
    result.secondary = t('rustdesk.shared.4d0b46', undefined, '取消');
  } else if (kind === RUSTDESK_TERMINAL_AUTH_TWO_FACTOR) {
    result.known = true;
    result.title = t('rustdesk.rustdeskterminalpolicy.b6c237', undefined, '两步验证');
    result.subtitle = t('rustdesk.rustdeskterminalpolicy.f14f18', undefined, '对方设备要求验证码');
    result.field = 'code';
    result.primary = t('rustdesk.rustdeskterminal.f526c8', undefined, '确定');
    result.secondary = t('rustdesk.shared.4d0b46', undefined, '取消');
  } else if (kind === RUSTDESK_TERMINAL_AUTH_APPROVAL) {
    result.known = true;
    // The login loop asks "may I send the request?" and sends nothing until the answer comes (channel/login.rs, KIND_APPROVAL):
    // a countdown with only "cancel" waits for something that never happens. The person starts the request here; the
    // wait for the device's user is the separate 'approval' step that follows.
    result.title = t('rustdesk.rustdeskterminalpolicy.f78454', undefined, '需要对方点击接受');
    result.subtitle = t('rustdesk.rustdeskterminalpolicy.38d069', undefined, '点「请求对方批准」后，对方设备会弹出确认框，有人点击接受才会继续');
    result.field = 'confirm';
    result.primary = t('rustdesk.rustdeskterminalpolicy.65d2ba', undefined, '请求对方批准');
    result.secondary = t('rustdesk.shared.4d0b46', undefined, '取消');
  }
  // The unencrypted-channel notice (kind 4) cannot happen for a terminal: the native gate refuses such a channel.
  return result;
}

/** What goes to the native layer for an answer. A wait/confirmation answers with an empty string. */
export function rustDeskTerminalPromptAnswer(kind: number, typed: string): string | null {
  if (kind === RUSTDESK_TERMINAL_AUTH_PASSWORD) { return typed.length === 0 ? null : typed; }
  if (kind === RUSTDESK_TERMINAL_AUTH_TWO_FACTOR) {
    const code: string = typed.trim();
    return code.length === 0 ? null : code;
  }
  if (kind === RUSTDESK_TERMINAL_AUTH_APPROVAL) { return ''; }
  return null;
}

// ---------------------------------------------------------------------------
// OS account (D9)
// ---------------------------------------------------------------------------

export const RUSTDESK_TERMINAL_OS_ACCOUNT_NOTE: string = '需要管理员账户，shell 以系统服务权限运行。不支持 Microsoft 在线账户。';

/** The account is used for one connection and then forgotten: nothing keeps it between attempts. */
export class RustDeskTerminalOsAccount {
  username: string = '';
  password: string = '';
}

export function rustDeskTerminalOsAccountValid(username: string, password: string): boolean {
  return username.trim().length > 0 && username.length <= 256 && password.length <= 1024;
}

// ---------------------------------------------------------------------------
// Identity: the pin as the page sends it to the native layer
// ---------------------------------------------------------------------------

export class RustDeskTerminalPinInput {
  /** 0 first use, 1 expected, 2 could not be read (never first use). */
  state: number = 2;
  key: string = '';
}

export function rustDeskTerminalPinInput(status: string, key: string): RustDeskTerminalPinInput {
  const input: RustDeskTerminalPinInput = new RustDeskTerminalPinInput();
  if (status === 'none') {
    input.state = 0;
  } else if (status === 'pinned') {
    input.state = 1;
    input.key = key;
  } else {
    input.state = 2;
  }
  return input;
}

/** How long the device's user has to click "accept" after the request is sent (the native approval timeout). */
export const RUSTDESK_TERMINAL_APPROVAL_WAIT_MS: number = 120000;

/** Seconds left of the approval wait, from the moment the 'approval' step began; 0 when over or not started. */
export function rustDeskTerminalApprovalSecondsLeft(sinceMs: number, nowMs: number): number {
  if (sinceMs <= 0) { return 0; }
  return Math.max(0, Math.ceil((sinceMs + RUSTDESK_TERMINAL_APPROVAL_WAIT_MS - nowMs) / 1000));
}

/**
 * The banner and phase the page shows. When the page itself ended the terminal because it fell behind the output
 * (N4), the native layer's later `ended` (a plain close, no banner) must not wipe that explanation, and no later state
 * change may bring the page back to a live phase.
 */
export function rustDeskTerminalDisplayBanner(pageOverflowEnded: boolean,
  banner: RustDeskTerminalEndBanner | null): RustDeskTerminalEndBanner | null {
  if (pageOverflowEnded) { return rustDeskTerminalEndedBanner(RUSTDESK_TERMINAL_ENDED_CLOSED, 0, true); }
  return banner;
}

export function rustDeskTerminalDisplayPhase(pageOverflowEnded: boolean, phase: string): string {
  return pageOverflowEnded ? 'ended' : phase;
}

/** Whether a first use should now be recorded: the shell opened, the key was seen, nothing is recorded yet. */
export function rustDeskTerminalShouldRecordPin(pinState: number, seenKey: string): boolean {
  return pinState === 0 && seenKey.length === 64;
}

// ---------------------------------------------------------------------------
// Input bounds (the native layer enforces the same numbers)
// ---------------------------------------------------------------------------

/** One write to the native layer is at most this many UTF-8 bytes (a large paste). */
export const RUSTDESK_TERMINAL_WRITE_MAX_BYTES: number = 256 * 1024;
/** Text waiting in the page for the native queue never exceeds this. */
export const RUSTDESK_TERMINAL_INPUT_PENDING_MAX_BYTES: number = 512 * 1024;

// ---------------------------------------------------------------------------
// The open request
// ---------------------------------------------------------------------------

/** A device the terminal cannot even try: direct address or shared access key. `null` for one it can. */
export function rustDeskTerminalPrejudge(device: RustDeskTunnelLinkedDevice): RustDeskTerminalRefusalReason | null {
  if (device.direct) { return 'direct'; }
  if (device.serverKeyMode === 2) { return 'shared_access_key'; }
  return null;
}

/**
 * The record key of a device's identity: (server source, device id). A direct device has none: the terminal refuses
 * it before a record could matter.
 */
export class RustDeskTerminalDeviceKey {
  source: string = '';
  peerId: string = '';
}

export function rustDeskTerminalDeviceKey(device: RustDeskTunnelLinkedDevice): RustDeskTerminalDeviceKey | null {
  if (device.direct || device.peerId.trim() === '') { return null; }
  const key: RustDeskTerminalDeviceKey = new RustDeskTerminalDeviceKey();
  key.source = device.source.trim() === '' ? 'default' : device.source.trim();
  key.peerId = device.peerId.trim();
  return key;
}

/**
 * The parameters of the native open. The secrets come from the linked RustDesk host (password, server key, Server Pro
 * token); the pin is what is recorded for the device; `osAccount` only after the device asked for one. Nothing here is
 * stored: the object is handed to the native layer and dropped.
 */
export function buildRustDeskTerminalOpenConfig(device: RustDeskTunnelLinkedDevice, secrets: RustDeskTunnelSecrets,
  pin: RustDeskTerminalPinInput, rows: number, cols: number, allowInteractive: boolean,
  osAccount: RustDeskTerminalOsAccount | null): RustDeskTerminalOpenConfig {
  const config: RustDeskTerminalOpenConfig = {
    serverHost: device.serverHost,
    serverPort: device.serverPort,
    relayHost: device.relayHost,
    relayPort: device.relayPort,
    serverKey: secrets.serverKey,
    token: secrets.token,
    peerId: device.peerId,
    password: secrets.password,
    direct: device.direct,
    sharedAccessKey: device.serverKeyMode === 2,
    requestApproval: device.requestApproval,
    allowInteractive: allowInteractive,
    rows: Math.max(1, Math.min(65535, Math.trunc(rows))),
    cols: Math.max(1, Math.min(65535, Math.trunc(cols))),
    pinState: pin.state,
    pinKey: pin.state === 1 ? pin.key : ''
  };
  if (osAccount !== null && rustDeskTerminalOsAccountValid(osAccount.username, osAccount.password)) {
    config.osUser = osAccount.username.trim();
    config.osPassword = osAccount.password;
  }
  return config;
}
