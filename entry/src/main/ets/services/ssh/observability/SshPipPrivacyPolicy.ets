import { t } from '../../i18n/I18nService';

export type SshPipPublicStatus = 'connected' | 'background';

/**
 * PiP is visible outside the application and may remain visible on the lock
 * screen. Only fixed public states may cross that boundary; arbitrary text
 * can contain commands, host identities, paths or secrets.
 */
export function sshPipPublicStatus(value: string): SshPipPublicStatus {
  return value.trim() === 'background' ? 'background' : 'connected';
}

/** The text shown for a status, in the app's language. */
export function sshPipPublicStatusText(value: string): string {
  return sshPipPublicStatus(value) === 'background' ? t('ssh.sshterminal.6bcfa8', undefined, '后台保留') :
    t('ssh.sshbrowsertabstrip.65fe35', undefined, '已连接');
}
