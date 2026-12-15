/** SshKeyImportService.test.ets — SSH 私钥文件导入纯逻辑回归测试 */

import { describe, it, expect } from '@ohos/hypium';
import {
  normalizeSshPrivateKeyText,
  sshKeyFileName,
  buildSshKeyFromInspection,
  isOpenSshPrivateKeyText,
  sshPrivateKeyNeedsExportConversion,
  sshPrivateKeyExportFileName
} from '../../../main/ets/services/SshKeyImportService';
import { SshKeyType } from '../../../main/ets/model/SshKey';
import { SshPrivateKeyInfo } from '../../../main/ets/types/rdpnapi';

export default function sshKeyImportServiceTest() {
  describe('SshKeyImportService_Text', () => {
    it('normalize_should_remove_bom_and_outer_whitespace', 0, () => {
      const value: string = normalizeSshPrivateKeyText('\uFEFF\n  PRIVATE KEY\n ');
      expect(value).assertEqual('PRIVATE KEY');
    });

    it('fileName_should_extract_uri_tail_and_decode', 0, () => {
      expect(sshKeyFileName('file://local/Documents/id_rsa?open=1')).assertEqual('id_rsa');
    });
  });

  describe('SshKeyImportService_Metadata', () => {
    it('build_should_map_native_key_metadata', 0, () => {
      const info: SshPrivateKeyInfo = {
        ok: true,
        keyType: 'rsa',
        publicKeyOpenSsh: 'ssh-rsa AAAA comment',
        fingerprintSha256: 'SHA256:test',
        encrypted: false,
        error: ''
      };
      const key = buildSshKeyFromInspection('id_rsa', 'fixture-rsa-key-material', info);
      expect(key.label).assertEqual('id_rsa');
      expect(key.keyType).assertEqual(SshKeyType.RSA);
      expect(key.publicKey).assertEqual(info.publicKeyOpenSsh);
      expect(key.fingerprint).assertEqual(info.fingerprintSha256);
      expect(key.formatVersion).assertEqual(1);
      expect(key.privateKeyEncrypted).assertFalse();
    });

    it('build_should_keep_encrypted_private_key_metadata', 0, () => {
      const info: SshPrivateKeyInfo = {
        ok: false,
        keyType: 'ed25519',
        publicKeyOpenSsh: '',
        fingerprintSha256: '',
        encrypted: true,
        error: 'passphrase required'
      };
      const key = buildSshKeyFromInspection('encrypted_key', 'fixture-encrypted-key-material', info);
      expect(key.keyType).assertEqual(SshKeyType.ED25519);
      expect(key.privateKeyEncrypted).assertTrue();
      expect(key.publicKey).assertEqual('');
      expect(key.fingerprint).assertEqual('');
    });
  });

  describe('SshKeyImportService_Export', () => {
    const openssh: string = '-----BEGIN ' + 'OPENSSH PRIVATE KEY-----\nb3BlbnNzaA==\n-----END ' + 'OPENSSH PRIVATE KEY-----';
    const pkcs8: string = '-----BEGIN ' + 'PRIVATE KEY-----\nMC4=\n-----END ' + 'PRIVATE KEY-----';

    it('openssh_marker_should_be_detected', 0, () => {
      expect(isOpenSshPrivateKeyText(openssh)).assertTrue();
      expect(isOpenSshPrivateKeyText(pkcs8)).assertFalse();
    });

    it('only_unencrypted_legacy_keys_should_convert_on_export', 0, () => {
      expect(sshPrivateKeyNeedsExportConversion(pkcs8, false)).assertTrue();
      expect(sshPrivateKeyNeedsExportConversion(pkcs8, true)).assertFalse();
      expect(sshPrivateKeyNeedsExportConversion(openssh, false)).assertFalse();
      expect(sshPrivateKeyNeedsExportConversion('', false)).assertFalse();
    });

    it('export_file_name_should_follow_format', 0, () => {
      expect(sshPrivateKeyExportFileName('id ed25519', openssh)).assertEqual('id_ed25519');
      expect(sshPrivateKeyExportFileName('server-key', pkcs8)).assertEqual('server-key.pem');
      expect(sshPrivateKeyExportFileName('', openssh)).assertEqual('ssh_private_key');
    });
  });
}
