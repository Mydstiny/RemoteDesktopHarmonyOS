import { RemoteHost } from '../../model/RemoteHost';
import { t } from '../i18n/I18nService';

/**
 * Per-host SSH connection switches (SSH-09). All three are device-local host settings and default to off.
 *
 * 「兼容老旧设备」 adds the SHA-1 algorithms (diffie-hellman-group14/group-exchange/group1-sha1, ssh-rsa and
 * ssh-dss host-key signatures, hmac-sha1) after every modern one. Hosts saved before this switch existed are not
 * marked: a host that only speaks SHA-1 fails with native code -25 and the error screen offers to turn the switch on
 * for that host and retry, so nobody is locked out and no host keeps SHA-1 without the user choosing it.
 */
export const SSH_ALGORITHM_MISMATCH_CODE: number = -25;

/** The native marker an operation error message (probe, key test, key install) carries for code -25. */
export const SSH_ALGORITHM_MISMATCH_MARKER: string = 'E-SSH-ALGORITHM';

export function sshLegacyAlgorithmsFor(host: RemoteHost | undefined): boolean {
  return host !== undefined && host.sshLegacyAlgorithms === true;
}

export function sshCompressionFor(host: RemoteHost | undefined): boolean {
  return host !== undefined && host.sshCompression === true;
}

/**
 * The built-in agent holds only the key this host signs in with, so forwarding needs key authentication with key
 * material. It is offered to interactive sessions only, never to SFTP side sessions or preflight operations.
 */
export function sshAgentForwardingFor(host: RemoteHost | undefined, useKey: boolean, privateKey: string): boolean {
  return host !== undefined && host.sshAgentForwarding === true && useKey && privateKey.length > 0;
}

export function sshIsAlgorithmMismatch(code: number, message: string = ''): boolean {
  return code === SSH_ALGORITHM_MISMATCH_CODE || message.indexOf(SSH_ALGORITHM_MISMATCH_MARKER) >= 0;
}

/** The connect error for -25: points to the switch while it is off, says what is left once it is on. */
export function sshAlgorithmMismatchMessage(legacyEnabled: boolean): string {
  return legacyEnabled ?
    t('ssh.connection_options.mismatch_legacy_on', undefined,
      '这台主机与本应用没有共同支持的加密算法，开启「兼容老旧设备」后仍无法协商（E-SSH-25）') :
    t('ssh.connection_options.mismatch', undefined,
      '这台主机只支持旧的 SHA-1 加密算法。确认是自己的老旧设备后，可在主机设置中开启「兼容老旧设备」再连接（E-SSH-25）');
}
