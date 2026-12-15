/**
 * The "SSH 连接" form of a RustDesk device (plan 4.9 step 2): what it collects and how it is checked before any
 * record is written. Pure; the sheet only renders and calls this.
 */
import { RemoteHost } from '../../model/RemoteHost';
import { RustDeskTunnelSecretAccess } from './RustDeskTunnelSecretAccess';
import {
  RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST,
  RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT,
  isRustDeskTunnelHostId
} from './RustDeskTunnelRoutePolicy';
import {
  RustDeskTunnelAuthKind,
  RustDeskTunnelHostInput,
  RustDeskTunnelValidation,
  validateRustDeskTunnelHostInput
} from './RustDeskTunnelHostPolicy';
import { t } from '../i18n/I18nService';

export interface RustDeskTunnelFormValues {
  label: string;
  username: string;
  authKind: RustDeskTunnelAuthKind;
  sshKeyId: string;
  /** Typed SSH password; may be empty (it is then asked at step 3). */
  password: string;
  savePassword: boolean;
  targetHost: string;
  targetPort: string;
}

export class RustDeskTunnelFormCheck {
  ok: boolean = false;
  /** 'username' | 'target' | 'port' | 'label' | 'key' | '' */
  field: string = '';
  message: string = '';
  label: string = '';
  username: string = '';
  targetHost: string = RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST;
  targetPort: number = RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT;
  /** Whether the typed password may be saved after the first successful login. */
  mayHoldPasswordForSave: boolean = false;
}

function failure(field: string, message: string): RustDeskTunnelFormCheck {
  const result: RustDeskTunnelFormCheck = new RustDeskTunnelFormCheck();
  result.field = field;
  result.message = message;
  return result;
}

export function rustDeskTunnelDefaultForm(deviceName: string): RustDeskTunnelFormValues {
  return {
    label: '', username: '', authKind: 'password', sshKeyId: '', password: '', savePassword: false,
    targetHost: RUSTDESK_TUNNEL_DEFAULT_TARGET_HOST, targetPort: RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT.toString()
  };
}

/** The label a record gets when the person typed none: "设备名 · 用户名". */
export function rustDeskTunnelDefaultLabel(deviceName: string, username: string): string {
  return deviceName + ' · ' + username;
}

export function checkRustDeskTunnelForm(values: RustDeskTunnelFormValues, deviceName: string,
  access: RustDeskTunnelSecretAccess): RustDeskTunnelFormCheck {
  const portText: string = values.targetPort.trim() === '' ? RUSTDESK_TUNNEL_DEFAULT_TARGET_PORT.toString() : values.targetPort.trim();
  if (!/^[0-9]{1,5}$/.test(portText)) { return failure('port', t('rustdesk.rustdesktunnelformpolicy.492f8d', undefined, '端口需要是 1 到 65535 的数字')); }
  const input: RustDeskTunnelHostInput = {
    label: values.label, targetHost: values.targetHost, targetPort: parseInt(portText, 10), username: values.username
  };
  const validation: RustDeskTunnelValidation = validateRustDeskTunnelHostInput(input);
  if (!validation.ok) { return failure(validation.field, validation.message); }
  if (values.authKind === 'publickey' && values.sshKeyId.trim() === '') { return failure('key', t('rustdesk.rustdesktunnelformpolicy.2059fa', undefined, '请选择一把密钥')); }
  const result: RustDeskTunnelFormCheck = new RustDeskTunnelFormCheck();
  result.ok = true;
  result.label = validation.label === '' ? rustDeskTunnelDefaultLabel(deviceName, validation.username) : validation.label;
  result.username = validation.username;
  result.targetHost = validation.targetHost;
  result.targetPort = validation.targetPort;
  // D18 / C1: a password is kept for saving only for password login, when the person asked, and the store is ready.
  result.mayHoldPasswordForSave = values.authKind === 'password' && values.password.length > 0 &&
    values.savePassword && access === 'ready';
  return result;
}

/** The sentences of the folded "如何开启被控端的 SSH" section (plan 4.9; checked against each system's current UI at release). */
export const RUSTDESK_TUNNEL_GUIDE_LINES: string[] = [
  'macOS：系统设置 → 通用 → 共享 → 打开「远程登录」',
  'Windows：设置 → 可选功能 → 添加「OpenSSH 服务器」；管理员 PowerShell 运行 Start-Service sshd',
  'Linux：sudo systemctl enable --now ssh（部分发行版是 sshd）',
  'RustDesk：「设置 → 安全 → 权限」中确认 TCP 隧道已开启（默认开启）'
];

export const RUSTDESK_TUNNEL_LOCAL_ONLY_NOTE: string = '只保存在这台设备，不会同步';

// ---------------------------------------------------------------------------
// "经 RustDesk 设备" in the add-host flow, and "用 RustDesk 设备新建副本" on an existing SSH host (spec ch. 8)
// ---------------------------------------------------------------------------

/** One RustDesk host the add flow offers as the device an SSH host goes through. */
export interface RustDeskTunnelDeviceOption {
  hostId: string;
  name: string;
  peerId: string;
}

/**
 * The RustDesk hosts of the current account that resolve to a usable device, in list order. `peerIdOf` answers ''
 * for a host that cannot be tunnelled through (no usable id or server); such a host is not offered.
 */
export function rustDeskTunnelDeviceOptions(hosts: RemoteHost[],
  peerIdOf: (hostId: string) => string): RustDeskTunnelDeviceOption[] {
  const options: RustDeskTunnelDeviceOption[] = [];
  for (let i = 0; i < hosts.length; i++) {
    const host: RemoteHost = hosts[i];
    if (host.protocol !== 'rustdesk' || isRustDeskTunnelHostId(host.id)) { continue; }
    const peerId: string = peerIdOf(host.id);
    if (peerId === '') { continue; }
    options.push({ hostId: host.id, name: host.label, peerId: peerId });
  }
  return options;
}

/** What a copy carries over from the SSH host it was made from. */
export interface RustDeskTunnelAddSeed {
  /** The new host's name stays for the person to choose (the add flow requires it). */
  label: string;
  username: string;
  authKind: RustDeskTunnelAuthKind;
  /** A key-vault reference, never key material. */
  sshKeyId: string;
}

/**
 * The copy of an ordinary SSH host that goes through a RustDesk device: the user name and the key reference. No
 * host key trust (the target is another route and is confirmed again), no password, no pasted key, no address.
 * `null` for anything that is not an ordinary SSH host (a tunnel host is not copied).
 */
export function rustDeskTunnelCopySeed(host: RemoteHost): RustDeskTunnelAddSeed | null {
  if (host.protocol !== 'ssh' || isRustDeskTunnelHostId(host.id)) { return null; }
  const keyed: boolean = host.sshUseKey && host.sshKeyId !== '';
  return {
    label: '', username: host.username.trim(), authKind: keyed ? 'publickey' : 'password',
    sshKeyId: keyed ? host.sshKeyId : ''
  };
}

/** What writing a tunnel record from a form came to. */
export interface RustDeskTunnelSaveOutcome {
  ok: boolean;
  /** The list id (`rdssh:...`) of the written record; '' when nothing was written. */
  listId: string;
  message: string;
}
