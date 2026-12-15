import { t } from '../../i18n/I18nService';
/**
 * SSH 文件通道（无 SFTP 时的后备）——引擎、文件面板、主机设置共用的纯策略。
 *
 * 原生顺序：SFTP → SCP → shell `cat`（见 entry/src/main/cpp/ssh/ssh_file_fallback.h）。
 * 数值与原生 SshFileChannel / SshFileChannelPreference 保持一致。
 */

export type SshFileChannelPreference = 'auto' | 'sftp' | 'scp';

export const SSH_FILE_CHANNEL_UNKNOWN: number = 0;
export const SSH_FILE_CHANNEL_SFTP: number = 1;
export const SSH_FILE_CHANNEL_SCP: number = 2;
export const SSH_FILE_CHANNEL_SHELL: number = 3;
export const SSH_FILE_CHANNEL_NONE: number = 4;

/** 原生 ERR_SSH_SFTP_UNAVAILABLE：没有 SFTP 子系统且没有可用后备（或设置为仅 SFTP）。 */
export const ERR_SSH_SFTP_UNAVAILABLE: number = -58;

export interface SshFileChannelPreferenceOption {
  value: SshFileChannelPreference;
  label: string;
  detail: string;
}

export const SSH_FILE_CHANNEL_PREFERENCE_OPTIONS: SshFileChannelPreferenceOption[] = [
  {
    value: 'auto',
    label: '自动',
    detail: '优先 SFTP，主机没有时自动改用 SCP 或命令行'
  },
  {
    value: 'sftp',
    label: '仅 SFTP',
    detail: '只用 SFTP，可断点续传；主机没有 SFTP 时无法传文件'
  },
  {
    value: 'scp',
    label: 'SCP',
    detail: '直接用 SCP，适合只带 scp 的路由器；不能断点续传'
  }
];

export function normalizeSshFileChannelPreference(value: string | undefined): SshFileChannelPreference {
  return value === 'sftp' || value === 'scp' ? value : 'auto';
}

/** 0=自动 1=仅 SFTP 2=SCP 优先 */
export function sshFileChannelPreferenceNative(preference: SshFileChannelPreference): number {
  if (preference === 'sftp') { return 1; }
  if (preference === 'scp') { return 2; }
  return 0;
}

export function sshFileChannelPreferenceLabel(preference: SshFileChannelPreference): string {
  for (let index = 0; index < SSH_FILE_CHANNEL_PREFERENCE_OPTIONS.length; index++) {
    if (SSH_FILE_CHANNEL_PREFERENCE_OPTIONS[index].value === preference) {
      return SSH_FILE_CHANNEL_PREFERENCE_OPTIONS[index].label;
    }
  }
  return t('ssh.sshfilechannelpolicy.4afad8', undefined, '自动');
}

/** SCP 与 shell 通道走整文件流：无断点续传、无分块校验。 */
export function sshFileChannelUsesStream(channel: number): boolean {
  return channel === SSH_FILE_CHANNEL_SCP || channel === SSH_FILE_CHANNEL_SHELL;
}

export function sshFileChannelSupportsResume(channel: number): boolean {
  return !sshFileChannelUsesStream(channel);
}

export function sshFileChannelLabel(channel: number): string {
  if (channel === SSH_FILE_CHANNEL_SFTP) { return 'SFTP'; }
  if (channel === SSH_FILE_CHANNEL_SCP) { return 'SCP'; }
  if (channel === SSH_FILE_CHANNEL_SHELL) { return t('ssh.sshfilechannelpolicy.f3f9b2', undefined, '命令行'); }
  return '';
}

export type SshFileChannelNoticeTone = 'info' | 'warning' | 'error';

export interface SshFileChannelNotice {
  visible: boolean;
  tone: SshFileChannelNoticeTone;
  title: string;
  detail: string;
}

const HIDDEN_NOTICE: SshFileChannelNotice = { visible: false, tone: 'info', title: '', detail: '' };

/** 文件面板顶部的通道提示。SFTP 正常时不显示。 */
export function sshFileChannelNotice(channel: number, errorCode: number,
  preference: SshFileChannelPreference): SshFileChannelNotice {
  if (channel === SSH_FILE_CHANNEL_SCP) {
    return {
      visible: true,
      tone: 'info',
      title: preference === 'scp' ? t('ssh.sshfilechannelpolicy.8ac16b', undefined, '正在使用 SCP 传输') : t('ssh.sshfilechannelpolicy.ee8499', undefined, '此主机没有 SFTP，已改用 SCP'),
      detail: t('ssh.sshfilechannelpolicy.22ba5b', undefined, '浏览、上传、下载照常可用。SCP 不支持断点续传，传输中断后会从头重传。')
    };
  }
  if (channel === SSH_FILE_CHANNEL_SHELL) {
    return {
      visible: true,
      tone: 'info',
      title: t('ssh.sshfilechannelpolicy.4feca0', undefined, '此主机没有 SFTP 和 scp，已改用命令行传输'),
      detail: t('ssh.sshfilechannelpolicy.242afa', undefined, '通过远端的 cat、ls 等命令收发文件，速度稍慢，不支持断点续传。')
    };
  }
  if (errorCode === ERR_SSH_SFTP_UNAVAILABLE || channel === SSH_FILE_CHANNEL_NONE) {
    if (preference === 'sftp') {
      return {
        visible: true,
        tone: 'warning',
        title: t('ssh.sshfilechannelpolicy.cefcab', undefined, '此主机没有 SFTP'),
        detail: t('ssh.sshfilechannelpolicy.bb3bb3', undefined, '主机设置中的文件传输方式是「仅 SFTP」。改为「自动」后可用 SCP 或命令行传输。')
      };
    }
    return {
      visible: true,
      tone: 'error',
      title: t('ssh.sshfilechannelpolicy.605574', undefined, '此主机不支持文件传输'),
      detail: t('ssh.sshfilechannelpolicy.faa96e', undefined, '没有 SFTP 子系统，也找不到 scp 或 cat 命令。OpenWrt 可执行 opkg install openssh-sftp-server 安装 SFTP。')
    };
  }
  return HIDDEN_NOTICE;
}

/** 传输中心任务行的通道标注；SFTP 不标注。 */
export function sshFileChannelTaskBadge(channel: number): string {
  if (channel === SSH_FILE_CHANNEL_SCP) { return t('ssh.sshfilechannelpolicy.774e35', undefined, 'SCP · 不可续传'); }
  if (channel === SSH_FILE_CHANNEL_SHELL) { return t('ssh.sshfilechannelpolicy.69cece', undefined, '命令行 · 不可续传'); }
  return '';
}

/** 暂停/失败后的重试说明：流式通道会从头重传。 */
export function sshFileChannelRetryHint(channel: number): string {
  return sshFileChannelUsesStream(channel) ? t('ssh.sshfilechannelpolicy.351b2f', undefined, '此通道不支持断点续传，继续时将从头重传') : '';
}

/** Status-line text for a failed list; '' when the code is not a channel error. */
export function sshFileTransferErrorText(errorCode: number, preference: SshFileChannelPreference = 'auto'): string {
  if (errorCode === ERR_SSH_SFTP_UNAVAILABLE) {
    if (preference === 'sftp') { return t('ssh.sshfilechannelpolicy.a1c07f', undefined, '此主机没有 SFTP（文件传输方式为「仅 SFTP」，可改为「自动」）'); }
    return t('ssh.sshfilechannelpolicy.2169af', undefined, '此主机没有可用的文件传输方式（无 SFTP，且无 scp/cat）');
  }
  return '';
}
