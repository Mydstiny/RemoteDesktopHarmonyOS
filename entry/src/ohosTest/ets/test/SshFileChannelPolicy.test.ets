import { describe, it, expect } from '@ohos/hypium';
import {
  ERR_SSH_SFTP_UNAVAILABLE,
  normalizeSshFileChannelPreference,
  SSH_FILE_CHANNEL_NONE,
  SSH_FILE_CHANNEL_PREFERENCE_OPTIONS,
  SSH_FILE_CHANNEL_SCP,
  SSH_FILE_CHANNEL_SFTP,
  SSH_FILE_CHANNEL_SHELL,
  SSH_FILE_CHANNEL_UNKNOWN,
  sshFileChannelLabel,
  sshFileChannelNotice,
  sshFileChannelPreferenceLabel,
  sshFileChannelPreferenceNative,
  sshFileChannelRetryHint,
  sshFileChannelSupportsResume,
  sshFileChannelTaskBadge,
  sshFileChannelUsesStream,
  sshFileTransferErrorText
} from '../../../main/ets/services/ssh/sftp/SshFileChannelPolicy';

export default function sshFileChannelPolicyTest(): void {
  describe('SshFileChannelPolicy', (): void => {
    it('preference_normalizes_and_maps_to_native', 0, (): void => {
      expect(normalizeSshFileChannelPreference(undefined)).assertEqual('auto');
      expect(normalizeSshFileChannelPreference('SCP')).assertEqual('auto');
      expect(normalizeSshFileChannelPreference('scp')).assertEqual('scp');
      expect(normalizeSshFileChannelPreference('sftp')).assertEqual('sftp');
      expect(sshFileChannelPreferenceNative('auto')).assertEqual(0);
      expect(sshFileChannelPreferenceNative('sftp')).assertEqual(1);
      expect(sshFileChannelPreferenceNative('scp')).assertEqual(2);
      expect(SSH_FILE_CHANNEL_PREFERENCE_OPTIONS.length).assertEqual(3);
      expect(sshFileChannelPreferenceLabel('sftp')).assertEqual('仅 SFTP');
    });

    it('stream_channels_have_no_resume', 0, (): void => {
      expect(sshFileChannelUsesStream(SSH_FILE_CHANNEL_SCP)).assertTrue();
      expect(sshFileChannelUsesStream(SSH_FILE_CHANNEL_SHELL)).assertTrue();
      expect(sshFileChannelUsesStream(SSH_FILE_CHANNEL_SFTP)).assertFalse();
      expect(sshFileChannelUsesStream(SSH_FILE_CHANNEL_UNKNOWN)).assertFalse();
      expect(sshFileChannelSupportsResume(SSH_FILE_CHANNEL_SFTP)).assertTrue();
      expect(sshFileChannelSupportsResume(SSH_FILE_CHANNEL_SCP)).assertFalse();
      expect(sshFileChannelTaskBadge(SSH_FILE_CHANNEL_SFTP)).assertEqual('');
      expect(sshFileChannelTaskBadge(SSH_FILE_CHANNEL_SCP)).assertEqual('SCP · 不可续传');
      expect(sshFileChannelRetryHint(SSH_FILE_CHANNEL_SFTP)).assertEqual('');
      expect(sshFileChannelRetryHint(SSH_FILE_CHANNEL_SHELL).length > 0).assertTrue();
      expect(sshFileChannelLabel(SSH_FILE_CHANNEL_SHELL)).assertEqual('命令行');
    });

    it('notice_follows_channel_and_preference', 0, (): void => {
      expect(sshFileChannelNotice(SSH_FILE_CHANNEL_SFTP, 0, 'auto').visible).assertFalse();
      expect(sshFileChannelNotice(SSH_FILE_CHANNEL_UNKNOWN, -3, 'auto').visible).assertFalse();
      const scp = sshFileChannelNotice(SSH_FILE_CHANNEL_SCP, 0, 'auto');
      expect(scp.visible).assertTrue();
      expect(scp.tone).assertEqual('info');
      expect(scp.title).assertEqual('此主机没有 SFTP，已改用 SCP');
      expect(sshFileChannelNotice(SSH_FILE_CHANNEL_SCP, 0, 'scp').title).assertEqual('正在使用 SCP 传输');
      expect(sshFileChannelNotice(SSH_FILE_CHANNEL_SHELL, 0, 'auto').tone).assertEqual('info');
      expect(sshFileChannelNotice(SSH_FILE_CHANNEL_UNKNOWN, ERR_SSH_SFTP_UNAVAILABLE, 'sftp').tone)
        .assertEqual('warning');
      expect(sshFileChannelNotice(SSH_FILE_CHANNEL_NONE, 0, 'auto').tone).assertEqual('error');
      expect(sshFileTransferErrorText(ERR_SSH_SFTP_UNAVAILABLE).length > 0).assertTrue();
      expect(sshFileTransferErrorText(-1)).assertEqual('');
      expect(sshFileTransferErrorText(ERR_SSH_SFTP_UNAVAILABLE, 'sftp').indexOf('仅 SFTP') >= 0).assertTrue();
      expect(sshFileTransferErrorText(ERR_SSH_SFTP_UNAVAILABLE, 'auto').indexOf('scp/cat') >= 0).assertTrue();
    });
  });
}
