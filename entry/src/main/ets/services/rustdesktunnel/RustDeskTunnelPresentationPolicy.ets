/**
 * What the person sees while SSH goes over a RustDesk device (plan 4.9): the three layers of authentication, the
 * four device questions, the error pages and the decisions that happen before a connection starts. Pure functions:
 * the sheets render what these return, and the host tests pin every sentence and every decision.
 *
 * Rules that are decisions here and nowhere else:
 *  - the entry is hidden in Release (X3) and when the tunnel storage failed its checks;
 *  - a locked linked RustDesk host goes through the same lock gate as its other entries (D19);
 *  - a locked master password is unlocked first (C4), never answered with "ask the person to type";
 *  - the unencrypted-channel question is asked before any credential leaves (D17), once per host unless the device
 *    was ever verified, and then every time;
 *  - no sentence names an internal code.
 */
import { SshAuthPromptRequest } from '../../types/rdpnapi';
import { RustDeskTunnelSecretAccess } from './RustDeskTunnelSecretAccess';
import { sshUtf8ByteLength } from '../ssh/web/SshWebMessagePortPolicy';
import { t, tp } from '../i18n/I18nService';

// ---------------------------------------------------------------------------
// The three steps
// ---------------------------------------------------------------------------

export type RustDeskTunnelStep = 'device' | 'target' | 'login';

export const RUSTDESK_TUNNEL_STEPS: RustDeskTunnelStep[] = ['device', 'target', 'login'];

export function rustDeskTunnelStepTitle(step: RustDeskTunnelStep): string {
  if (step === 'device') { return t('rustdesk.rustdesktunnelpresentationpo.a530c6', undefined, '正在连接 RustDesk 设备…'); }
  if (step === 'target') { return t('rustdesk.rustdesktunnelpresentationpo.d5d497', undefined, '正在验证 SSH 服务器…'); }
  return t('rustdesk.rustdesktunnelpresentationpo.7f194b', undefined, '正在登录 SSH…');
}

/** Which layer a prompt of the preflight belongs to. A host-key prompt is the second step. */
export function rustDeskTunnelStepOfPrompt(request: SshAuthPromptRequest | null): RustDeskTunnelStep {
  if (request === null) { return 'device'; }
  if (request.kind === 'host_key') { return 'target'; }
  if (request.kind === 'keyboard_interactive') { return 'login'; }
  return 'device';
}

// ---------------------------------------------------------------------------
// Device questions
// ---------------------------------------------------------------------------

export type RustDeskTunnelPromptField = 'secret' | 'code' | 'wait' | 'confirm';

export class RustDeskTunnelPromptView {
  /** False for a prompt this feature does not own (host key, SSH keyboard-interactive). */
  known: boolean = false;
  step: RustDeskTunnelStep = 'device';
  title: string = '';
  subtitle: string = '';
  field: RustDeskTunnelPromptField = 'confirm';
  primary: string = '';
  secondary: string = '取消';
  /** Seconds the person can still answer, 0 when there is no countdown. */
  countdownSeconds: number = 0;
  attemptsRemaining: number = 0;
  /** True when answering "continue" is remembered for this host (D17: not for a device that was verified). */
  remembersAcknowledgement: boolean = false;
}

export function isRustDeskPromptKind(kind: string): boolean {
  return kind === 'rustdesk_password' || kind === 'rustdesk_2fa' || kind === 'rustdesk_approval' ||
    kind === 'rustdesk_security_notice';
}

/**
 * @param lastSecure the host's memory of how the device connection was secured last time ('verified', 'plain' or '')
 * @param nowMs the clock, for the approval countdown
 */
export function rustDeskTunnelPromptView(request: SshAuthPromptRequest, lastSecure: string,
  nowMs: number): RustDeskTunnelPromptView {
  const view: RustDeskTunnelPromptView = new RustDeskTunnelPromptView();
  if (!isRustDeskPromptKind(request.kind)) { return view; }
  view.known = true;
  view.attemptsRemaining = request.attemptsRemaining === undefined ? 0 : request.attemptsRemaining;
  const remainingMs: number = request.expiresAtMs - nowMs;
  if (request.kind === 'rustdesk_password') {
    view.title = t('rustdesk.rustdeskterminalpolicy.0fc9bc', undefined, 'RustDesk 访问密码');
    view.subtitle = t('rustdesk.rustdeskterminalpolicy.8c7037', undefined, '这是 RustDesk 的密码，不是 SSH 密码');
    view.field = 'secret';
    view.primary = t('rustdesk.rustdesktunnelpresentationpo.1fc1af', undefined, '继续');
  } else if (request.kind === 'rustdesk_2fa') {
    view.title = t('rustdesk.rustdesktunnelpresentationpo.f33ef3', undefined, 'RustDesk 验证码');
    view.subtitle = t('rustdesk.rustdesktunnelpresentationpo.d55399', undefined, '被控端开启了两步验证，请输入验证码');
    view.field = 'code';
    view.primary = t('rustdesk.rustdesktunnelpresentationpo.1fc1af', undefined, '继续');
  } else if (request.kind === 'rustdesk_approval') {
    // The login loop asks "may I send the request?" and sends nothing until it is answered (channel/login.rs,
    // KIND_APPROVAL). A view with a countdown and no button waits for something that never happens (N1): the person
    // starts the request here, and the device's user is then asked to click "accept".
    view.title = t('rustdesk.rustdeskterminalpolicy.f78454', undefined, '需要对方点击接受');
    view.subtitle = t('rustdesk.rustdesktunnelpresentationpo.5f8500', undefined, '点「继续」后，对方设备会弹出确认框，有人点击接受才会连接。超时或被拒绝后连接结束，不会自动再次请求。');
    view.field = 'confirm';
    view.primary = t('rustdesk.rustdesktunnelpresentationpo.1fc1af', undefined, '继续');
    view.countdownSeconds = remainingMs > 0 ? Math.ceil(remainingMs / 1000) : 0;
  } else if (lastSecure === 'verified') {
    view.title = t('rustdesk.rustdesktunnelpresentationpo.c37540', undefined, '设备连接的加密消失了');
    view.subtitle = t('rustdesk.rustdesktunnelpresentationpo.416203', undefined, '可能有人在干扰连接。继续会把 RustDesk 密码的校验信息和验证码发到未加密的连接上。');
    view.field = 'confirm';
    view.primary = t('rustdesk.rustdesktunnelpresentationpo.1fc1af', undefined, '继续');
    view.remembersAcknowledgement = false;
  } else {
    view.title = t('rustdesk.rustdesktunnelpresentationpo.c80bd3', undefined, '这条设备连接未加密');
    view.subtitle = t('rustdesk.rustdesktunnelpresentationpo.5fb795', undefined, 'RustDesk 密码的校验信息和 2FA 验证码可能被同一网络上的人截获。SSH 内容仍由 SSH 指纹保护。');
    view.field = 'confirm';
    view.primary = t('rustdesk.rustdesktunnelpresentationpo.1fc1af', undefined, '继续');
    view.remembersAcknowledgement = true;
  }
  view.step = 'device';
  return view;
}

/**
 * The answers handed to the native prompt broker (one string per prompt; the device questions have exactly one).
 * A password or code must not be empty; a wait or a confirmation answers with an empty string.
 */
export function rustDeskTunnelPromptResponses(kind: string, input: string): string[] | null {
  if (kind === 'rustdesk_password' || kind === 'rustdesk_2fa') {
    const value: string = kind === 'rustdesk_2fa' ? input.trim() : input;
    if (value.length === 0) { return null; }
    // The same shape the native answer box accepts (channel/auth.rs submit): an answer it would refuse is never sent,
    // because the native side drops a refused submit instead of cancelling the connection (R4).
    if (kind === 'rustdesk_2fa' && !((value.length === 6 || value.length === 8) && /^[0-9]+$/.test(value))) { return null; }
    if (kind === 'rustdesk_password' && (value.indexOf('\u0000') >= 0 || sshUtf8ByteLength(value) > 4096)) { return null; }
    return [value];
  }
  if (kind === 'rustdesk_approval' || kind === 'rustdesk_security_notice') { return ['']; }
  return null;
}

// ---------------------------------------------------------------------------
// After the connection: what to remember
// ---------------------------------------------------------------------------

export class RustDeskTunnelSecurityMemory {
  /** The new `lastsecure`, or '' to leave it as it is. */
  lastSecure: string = '';
  /** Whether to record the acknowledgement of an unencrypted channel. */
  acknowledgePlain: boolean = false;
}

/**
 * @param channelSecurity SshSessionSnapshot.rustdeskChannelSecurity (1 unencrypted, 2 encrypted, 3 verified)
 * @param noticeShown the person answered "continue" to the unencrypted notice during this connection
 * @param lastSecure what the host remembered before
 */
export function rustDeskTunnelSecurityMemory(channelSecurity: number, noticeShown: boolean,
  lastSecure: string): RustDeskTunnelSecurityMemory {
  const memory: RustDeskTunnelSecurityMemory = new RustDeskTunnelSecurityMemory();
  if (channelSecurity === 3 || channelSecurity === 2) {
    memory.lastSecure = 'verified';
  } else if (channelSecurity === 1) {
    memory.lastSecure = 'plain';
    // Only the first-time notice is remembered; "the encryption disappeared" is asked again next time.
    memory.acknowledgePlain = noticeShown && lastSecure !== 'verified';
  }
  return memory;
}

// ---------------------------------------------------------------------------
// Before the connection
// ---------------------------------------------------------------------------

export type RustDeskTunnelEntryAction =
  'hidden' | 'lock_gate' | 'unlock_first' | 'choose_target' | 'configure' | 'connect' | 'relink';

export class RustDeskTunnelEntryFacts {
  /** DEBUG build and the tunnel storage is usable (RustDeskTunnelHostService.isAvailable). */
  available: boolean = false;
  /** Native reports the port-forward purpose as usable (offered by the build and implemented). */
  nativeAvailable: boolean = false;
  linkedHostLocked: boolean = false;
  lockGatePassed: boolean = false;
  secretAccess: RustDeskTunnelSecretAccess = 'ready';
  /** A password is saved for the linked RustDesk host or for the tunnel host's SSH login. */
  savedSecretsExist: boolean = false;
  targetCount: number = 0;
  linkedDeviceMissing: boolean = false;
  /** The person already unlocked in this flow (a second pass of the decision). */
  unlockedInFlow: boolean = false;
}

export class RustDeskTunnelEntryDecision {
  action: RustDeskTunnelEntryAction = 'hidden';
  /** A line to show with the action ('' for none). */
  message: string = '';
  /** Saved SSH/RustDesk passwords may be written during this flow. */
  canSaveSecrets: boolean = false;
}

function decision(action: RustDeskTunnelEntryAction, message: string, canSave: boolean): RustDeskTunnelEntryDecision {
  const result: RustDeskTunnelEntryDecision = new RustDeskTunnelEntryDecision();
  result.action = action;
  result.message = message;
  result.canSaveSecrets = canSave;
  return result;
}

/** X3: every entry (menu item, add-flow option, copy button) exists only in a Debug build with working storage and native support. */
export function rustDeskTunnelOptionOffered(available: boolean, nativeAvailable: boolean): boolean {
  return available && nativeAvailable;
}

export function rustDeskTunnelEntryDecision(facts: RustDeskTunnelEntryFacts): RustDeskTunnelEntryDecision {
  if (!rustDeskTunnelOptionOffered(facts.available, facts.nativeAvailable)) { return decision('hidden', '', false); }
  if (facts.linkedHostLocked && !facts.lockGatePassed) { return decision('lock_gate', '', false); }
  if (facts.linkedDeviceMissing) {
    return decision('relink', t('rustdesk.rustdesktunnelpresentationpo.663275', undefined, '关联的 RustDesk 设备已移除，没有发起连接'), false);
  }
  const canSave: boolean = facts.secretAccess === 'ready';
  if (facts.secretAccess === 'locked' && facts.savedSecretsExist && !facts.unlockedInFlow) {
    return decision('unlock_first', t('rustdesk.rustdesktunnelpresentationpo.480519', undefined, '已保存的密码需要先解锁'), false);
  }
  if (facts.targetCount === 0) { return decision('configure', '', canSave); }
  if (facts.targetCount > 1) { return decision('choose_target', '', canSave); }
  return decision('connect', '', canSave);
}

/** The line under "保存密码" when it cannot be saved (spec 2d, 10b, 10e, 10f). */
export function rustDeskTunnelSaveHint(access: RustDeskTunnelSecretAccess): string {
  if (access === 'ready') { return ''; }
  if (access === 'not_configured') { return t('rustdesk.rustdesktunnelpresentationpo.bf347f', undefined, '设置主密码后才能保存'); }
  if (access === 'locked') { return t('rustdesk.rustdesktunnelpresentationpo.1744e0', undefined, '解锁后才能保存密码'); }
  return t('rustdesk.rustdesktunnelpresentationpo.2865b7', undefined, '加密状态处理完才能保存');
}

/**
 * What the SSH form shows for the state of the master password (plan C4/C5, spec 2a, 2d, 10b-10f). Nothing here
 * says "密码丢失"; a locked store offers the unlock (never a demand to type), a conflict or a migration points at the
 * encryption settings, and a missing master password suggests key authentication.
 */
export class RustDeskTunnelSecretPanel {
  /** Whether "保存密码" can be switched on. */
  canSave: boolean = false;
  /** The line under the switch ('连接成功后保存在本机，受主密码保护' when it works, the reason when it does not). */
  caption: string = '';
  /** A sentence above the switch for the states that need the person's attention ('' for none). */
  notice: string = '';
  /** Key authentication is the better choice here (no master password to protect a saved password). */
  suggestKey: boolean = false;
  /** Offer "解锁" (locked, C4). */
  offerUnlock: boolean = false;
  /** Offer "去处理加密状态" (conflict or migration). */
  offerEncryptionSettings: boolean = false;
}

export const RUSTDESK_TUNNEL_SAVE_CAPTION_READY: string = '连接成功后保存在本机，受主密码保护';
export const RUSTDESK_TUNNEL_KEY_SUGGESTION: string = '建议改用密钥认证，就不用每次输入密码。';
export const RUSTDESK_TUNNEL_CONFLICT_NOTICE: string = '主密码有冲突，暂时无法使用已保存的密码。请先处理加密状态。';
export const RUSTDESK_TUNNEL_MIGRATION_NOTICE: string = '加密数据正在迁移，暂时无法使用已保存的密码。请先处理加密状态。';
export const RUSTDESK_TUNNEL_UNREADABLE_NOTICE: string = '已保存的密码无法读取，已删除，请重新输入。';

export function rustDeskTunnelSecretPanel(access: RustDeskTunnelSecretAccess): RustDeskTunnelSecretPanel {
  const panel: RustDeskTunnelSecretPanel = new RustDeskTunnelSecretPanel();
  if (access === 'ready') {
    panel.canSave = true;
    panel.caption = RUSTDESK_TUNNEL_SAVE_CAPTION_READY;
    return panel;
  }
  panel.caption = rustDeskTunnelSaveHint(access);
  if (access === 'not_configured') { panel.suggestKey = true; }
  if (access === 'locked') { panel.offerUnlock = true; }
  if (access === 'conflict') {
    panel.notice = RUSTDESK_TUNNEL_CONFLICT_NOTICE;
    panel.offerEncryptionSettings = true;
  } else if (access !== 'locked' && access !== 'not_configured') {
    panel.notice = RUSTDESK_TUNNEL_MIGRATION_NOTICE;
    panel.offerEncryptionSettings = true;
  }
  return panel;
}

/**
 * The line under the SSH password prompt for what the stored-secret read said (spec 10c-10f). A locked store is
 * unlocked before this point and, when the person declined, the prompt simply appears ('' here): C4 asks to unlock
 * first and only then to type.
 */
export function rustDeskTunnelLoginNote(status: string): string {
  if (status === 'invalid') { return RUSTDESK_TUNNEL_UNREADABLE_NOTICE; }
  if (status === 'conflict') { return RUSTDESK_TUNNEL_CONFLICT_NOTICE; }
  if (status === 'blocked') { return RUSTDESK_TUNNEL_MIGRATION_NOTICE; }
  if (status === 'not_configured') { return RUSTDESK_TUNNEL_KEY_SUGGESTION; }
  return '';
}

/** D19: helper operations of a tunnel host use the linked host's saved password, so its lock applies. */
export function rustDeskTunnelHelperOperationAllowed(linkedHostLocked: boolean, lockGatePassed: boolean): boolean {
  return !linkedHostLocked || lockGatePassed;
}

// ---------------------------------------------------------------------------
// Error pages
// ---------------------------------------------------------------------------

export class RustDeskTunnelErrorView {
  /** True for a cancellation: nothing is shown. */
  cancelled: boolean = false;
  step: RustDeskTunnelStep = 'device';
  title: string = '';
  description: string = '';
  /** Button labels, the first is the primary one. */
  actions: string[] = [];
  /** RustDesk itself connected before this failed (step 1 is a tick, the failure belongs to step 2 or 3). */
  deviceConnected: boolean = false;
}

function errorView(step: RustDeskTunnelStep, title: string, description: string, actions: string[],
  deviceConnected: boolean = false): RustDeskTunnelErrorView {
  const view: RustDeskTunnelErrorView = new RustDeskTunnelErrorView();
  view.step = step;
  view.title = title;
  view.description = description;
  view.actions = actions;
  view.deviceConnected = deviceConnected;
  return view;
}

/**
 * @param code the numeric error of the native connect (ssh_error.h)
 * @param user the SSH user name, for "用户 X 无法登录"
 */
export function rustDeskTunnelErrorView(code: number, user: string): RustDeskTunnelErrorView {
  switch (code) {
    case -64: // connect cancelled
    case -35: { // auth cancelled
      const view: RustDeskTunnelErrorView = new RustDeskTunnelErrorView();
      view.cancelled = true;
      return view;
    }
    case -71:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.3f0dfc', undefined, '无法连接 RustDesk 设备'), t('rustdesk.rustdesktunnelpresentationpo.95b3e3', undefined, '对方离线或 ID 错误'), [t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试')]);
    case -72:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.ff6cb4', undefined, 'RustDesk 密码不正确'), t('rustdesk.rustdeskterminalpolicy.8c7037', undefined, '这是 RustDesk 的密码，不是 SSH 密码'), [t('rustdesk.rustdeskterminal.741376', undefined, '重新输入')]);
    case -73:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.1094f8', undefined, '对方未接受连接'), t('rustdesk.rustdesktunnelpresentationpo.1dad32', undefined, '请联系对方，或改用密码访问'), [t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试')]);
    case -74:
      return errorView('device', t('rustdesk.rustdesktunnelpresentationpo.dc9034', undefined, '对方关闭了 TCP 隧道'), t('rustdesk.rustdesktunnelpresentationpo.155ab2', undefined, '在被控端 RustDesk「设置 → 安全 → 权限」中开启'), [t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试')]);
    case -75:
      return errorView('target', t('rustdesk.rustdesktunnelpresentationpo.dce6ef', undefined, '被控端连不到 SSH 服务'),
        t('rustdesk.rustdesktunnelpresentationpo.a6e41e', undefined, '确认被控端的 SSH 服务已开启，端口是 22。RustDesk 已连接成功。'), [t('rustdesk.rustdesktunnelpresentationpo.270d5a', undefined, '查看引导'), t('rustdesk.rustdesktunnelpresentationpo.15a466', undefined, '编辑目标')], true);
    case -76:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.2a7e17', undefined, '对方拒绝了这次连接'), t('rustdesk.rustdesktunnelpresentationpo.e8c538', undefined, '被控端限制了此类连接'), [t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回')]);
    case -77:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.224ef8', undefined, '这台设备的连接太多'), t('rustdesk.rustdesktunnelpresentationpo.265089', undefined, '请先关闭一些 SSH 或终端连接'), [t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回')]);
    case -78:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.ef381e', undefined, '这个操作需要你确认'),
        t('rustdesk.rustdesktunnelpresentationpo.61122e', undefined, '对方要求批准或输入验证码，请先用「SSH 连接」连接一次'), [t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回')]);
    case -79:
      return errorView('device', t('rustdesk.rustdesktunnelpresentationpo.847ec6', undefined, '设备连接未加密'), t('rustdesk.rustdesktunnelpresentationpo.5de516', undefined, '请先用「SSH 连接」连接一次并确认'), [t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回')]);
    case -81:
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.9a5a36', undefined, '尝试过于频繁'), t('rustdesk.rustdesktunnelpresentationpo.985dc8', undefined, '请稍后再试'), [t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回')]);
    case -83:
      return errorView('target', t('rustdesk.rustdesktunnelpresentationpo.4de167', undefined, '目标不是 SSH 服务'), t('rustdesk.rustdesktunnelpresentationpo.1b030e', undefined, '这个端口没有回应 SSH，请检查端口'), [t('rustdesk.rustdesktunnelpresentationpo.15a466', undefined, '编辑目标')], true);
    case -80:
      return errorView('device', t('rustdesk.rustdesktunnelpresentationpo.d5f782', undefined, 'RustDesk SSH 暂不可用'), t('rustdesk.rustdesktunnelpresentationpo.d675a5', undefined, '当前版本没有开放这个功能'), [t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回')]);
    case -82:
      return errorView('device', t('rustdesk.rustdesktunnelpresentationpo.fd2295', undefined, '关联的 RustDesk 设备信息无效'), t('rustdesk.rustdesktunnelpresentationpo.62c4af', undefined, '没有发起连接'), [t('rustdesk.rustdesktunnelpresentationpo.c1fa72', undefined, '重新关联')]);
    case -70:
    case -13: // route deadline
    case -23: // key exchange timeout
      return errorView('device', t('rustdesk.rustdeskterminalpolicy.3f0dfc', undefined, '无法连接 RustDesk 设备'), t('rustdesk.rustdesktunnelpresentationpo.c4827d', undefined, '连接中断或超时，可能是临时问题'), [t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试')]);
    case -31:
    case -32:
    case -33:
    case -34:
      return errorView('login', t('rustdesk.rustdesktunnelpresentationpo.99af8a', undefined, 'SSH 密码或密钥不正确'), t('rustdesk.rustdesktunnelpresentationpo.42bc22', undefined, '用户 ') + user + t('rustdesk.rustdesktunnelpresentationpo.4c8efa', undefined, ' 无法登录'), [t('rustdesk.rustdeskterminal.741376', undefined, '重新输入')], true);
    case -22:
    case -15:
    case -21:
      return errorView('target', t('rustdesk.rustdesktunnelpresentationpo.a7d5f4', undefined, 'SSH 连接异常'), t('rustdesk.rustdesktunnelpresentationpo.557c07', undefined, '可能是临时问题，请重试'), [t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试')], true);
    default:
      return errorView('device', t('rustdesk.rustdesktunnelpresentationpo.2c056f', undefined, '连接失败'), t('rustdesk.rustdesktunnelpresentationpo.64266f', undefined, '没有连上，请重试'), [t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试')]);
  }
}

/** The page shown when the linked RustDesk host is gone (RT22): no connection was made and nothing falls back. */
export function rustDeskTunnelRelinkView(): RustDeskTunnelErrorView {
  return errorView('device', t('rustdesk.rustdesktunnelpresentationpo.cd0e8a', undefined, '关联的 RustDesk 设备已移除'), t('rustdesk.rustdesktunnelpresentationpo.62c4af', undefined, '没有发起连接'), [t('rustdesk.rustdesktunnelpresentationpo.c1fa72', undefined, '重新关联')]);
}

/** Card line: "经 RustDesk：设备名 → 127.0.0.1:22". */
export function rustDeskTunnelCardSubtitle(deviceName: string, target: string, deviceMissing: boolean): string {
  if (deviceMissing) { return t('rustdesk.rustdesktunnelpresentationpo.22221f', undefined, '关联设备已移除'); }
  return t('rustdesk.rustdesktunnelpresentationpo.cf0905', undefined, '经 RustDesk：') + deviceName + ' → ' + target;
}

// ---------------------------------------------------------------------------
// Deleting a RustDesk device that SSH hosts go through
// ---------------------------------------------------------------------------

/**
 * The SSH hosts that go away with these RustDesk devices and are not themselves part of the deletion: a tunnel host
 * always goes through exactly one device, so a host selected next to its device is counted once (as selected).
 */
export function rustDeskTunnelCascadeIds(linkedListIds: string[], alsoDeleting: string[]): string[] {
  const skip: Set<string> = new Set<string>(alsoDeleting);
  const unique: Set<string> = new Set<string>();
  const result: string[] = [];
  for (let i = 0; i < linkedListIds.length; i++) {
    const id: string = linkedListIds[i];
    if (id === '' || skip.has(id) || unique.has(id)) { continue; }
    unique.add(id);
    result.push(id);
  }
  return result;
}

/** The line a delete confirmation adds so the cascade is never a surprise ('' when nothing goes with it). */
export function rustDeskTunnelCascadeNotice(count: number, batch: boolean): string {
  if (count <= 0) { return ''; }
  return batch
    ? t('rustdesk.rustdesktunnelpresentationpo.bb2803', undefined, '这些 RustDesk 设备上还有 ') + tp('rustdesk.tunnel_batch_ssh_hosts', count, undefined, '{count} 个 SSH 主机，会一起删除。')
    : t('rustdesk.rustdesktunnelpresentationpo.e2698e', undefined, '还有 ') + tp('rustdesk.tunnel_device_ssh_hosts', count, undefined, '{count} 个经此设备的 SSH 主机，会一起删除。');
}
