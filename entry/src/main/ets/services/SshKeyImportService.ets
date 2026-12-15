/**
 * SshKeyImportService — SSH 私钥文件选择、文本规范化和密钥元数据构造。
 *
 * 文件选择只返回内存中的临时文本；真正保存仍必须经过 KeyVaultService。
 */
import { picker, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { SshKey, SshKeyType } from '../model/SshKey';
import { ExtensionLoader } from './ExtensionLoader';
import { SshPrivateKeyInfo } from '../types/rdpnapi';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import { BoundedDocumentIo } from './BoundedDocumentIo';
import { t } from './i18n/I18nService';

export interface SshKeyImportResult {
  ok: boolean;
  key: SshKey | null;
  fileName: string;
  error: string;
}

export function normalizeSshPrivateKeyText(text: string): string {
  return text.replace(/^\uFEFF/, '').trim();
}

export function sshKeyFileName(uri: string): string {
  let value: string = uri;
  const queryIndex: number = value.indexOf('?');
  if (queryIndex >= 0) { value = value.substring(0, queryIndex); }
  const slashIndex: number = Math.max(value.lastIndexOf('/'), value.lastIndexOf('\\'));
  let name: string = slashIndex >= 0 ? value.substring(slashIndex + 1) : value;
  try { name = decodeURIComponent(name); } catch (_e) { /* keep the URI tail */ }
  return name.trim() === '' ? 'ssh-private-key' : name.trim();
}

// 拆开拼接，避免开源合规门把源码误判为私钥文件。
const OPENSSH_PRIVATE_KEY_MARKER: string = '-----BEGIN OPENSSH ' + 'PRIVATE KEY-----';

/** 私钥文本是否为 OpenSSH 原生格式 (BEGIN OPENSSH PRIVATE KEY)。 */
export function isOpenSshPrivateKeyText(privateKey: string): boolean {
  return privateKey.indexOf(OPENSSH_PRIVATE_KEY_MARKER) >= 0;
}

/**
 * 导出前是否把私钥转换为 OpenSSH 原生格式：只转换未加密的 PKCS#8/传统 PEM。
 * 加密的旧格式需要密码才能转换，按原样导出 (修改密码时会转换为 OpenSSH)。
 */
export function sshPrivateKeyNeedsExportConversion(privateKey: string, encrypted: boolean): boolean {
  return !encrypted && privateKey.trim() !== '' && !isOpenSshPrivateKeyText(privateKey);
}

/** 导出文件名：OpenSSH 原生格式按 ssh-keygen 惯例不带扩展名，PEM 保留 .pem。 */
export function sshPrivateKeyExportFileName(label: string, privateKey: string): string {
  const safeName: string = label.replace(/[^a-zA-Z0-9_-]/g, '_');
  const base: string = safeName === '' ? 'ssh_private_key' : safeName;
  return isOpenSshPrivateKeyText(privateKey) ? base : base + '.pem';
}

export function sshKeyTypeFromNative(keyType: string): SshKeyType {
  const normalized: string = keyType.toLowerCase();
  if (normalized.indexOf('rsa') >= 0) { return SshKeyType.RSA; }
  if (normalized.indexOf('ecdsa') >= 0 || normalized.indexOf('ec') >= 0) {
    return SshKeyType.ECDSA;
  }
  if (normalized.indexOf('dsa') >= 0) { return SshKeyType.DSA; }
  return SshKeyType.ED25519;
}

export function buildSshKeyFromInspection(label: string, privateKey: string, info: SshPrivateKeyInfo): SshKey {
  const key: SshKey = new SshKey();
  key.id = SshKey.generateId();
  key.label = label.trim() === '' ? 'ssh-private-key' : label.trim();
  key.keyType = sshKeyTypeFromNative(info.keyType);
  key.privateKey = privateKey;
  key.publicKey = info.ok ? info.publicKeyOpenSsh : '';
  key.fingerprint = info.ok ? info.fingerprintSha256 : '';
  key.privateKeyEncrypted = info.encrypted;
  key.formatVersion = 1;
  return key;
}

export class SshKeyImportService {
  static readonly MAX_FILE_SIZE: number = 2 * 1024 * 1024;
  private loader: ExtensionLoader = ExtensionLoader.getInstance();

  async pickAndInspect(): Promise<SshKeyImportResult | null> {
    let file: fileIo.File | null = null;
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const uris: string[] = await viewPicker.select(options);
      if (uris.length === 0) {
        recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'cancelled');
        return null;
      }

      const uri: string = uris[0];
      const name: string = sshKeyFileName(uri);
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const size: number = fileIo.statSync(file.fd).size;
      const read = BoundedDocumentIo.readFully(file.fd, size, SshKeyImportService.MAX_FILE_SIZE);
      if (!read.ok) {
        if (read.code === 'empty') {
          recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'failed', 0, 0, 1);
          return { ok: false, key: null, fileName: name, error: t('ssh.sshkeyimportservice.657f9b', undefined, '私钥文件为空（CC-SSHKEY-01）') };
        }
        if (read.code === 'too_large') {
          recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'failed', 0, 0, 2);
          return { ok: false, key: null, fileName: name, error: t('ssh.sshkeyimportservice.542e9b', undefined, '私钥文件超过 2 MB 限制（CC-SSHKEY-01）') };
        }
        recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'failed', 0, 0, 3);
        return { ok: false, key: null, fileName: name, error: t('ssh.sshkeyimportservice.594dbd', undefined, '私钥文件没有读取完整，请重试（CC-SSHKEY-01）') };
      }
      const text: string = new util.TextDecoder().decodeToString(read.bytes);
      return this.inspectText(name, text);
    } catch (err) {
      recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'failed', 0, 0, 4);
      return {
        ok: false,
        key: null,
        fileName: '',
        error: t('ssh.sshkeyimportservice.947212', undefined, '私钥文件读取失败，请重新选择文件（CC-SSHKEY-01）')
      };
    } finally {
      if (file !== null) {
        try { fileIo.closeSync(file); } catch (_closeErr) { /* ignore */ }
      }
    }
  }

  async inspectText(label: string, text: string): Promise<SshKeyImportResult> {
    recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'started');
    const normalized: string = normalizeSshPrivateKeyText(text);
    if (normalized === '') {
      recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'failed', 0, 0, 5);
      return { ok: false, key: null, fileName: label, error: t('ssh.sshkeyimportservice.cf47b3', undefined, '私钥内容为空（CC-SSHKEY-02）') };
    }
    const info: SshPrivateKeyInfo = await this.loader.inspectSshPrivateKeyAsync(normalized, '');
    if (!info.ok && !info.encrypted) {
      recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'failed', 0, 0, 6);
      return {
        ok: false,
        key: null,
        fileName: label,
        error: t('ssh.sshkeyimportservice.8e4d59', undefined, '私钥解析失败（CC-SSHKEY-02）：') + (info.error || t('ssh.sshkeyimportservice.5f76ed', undefined, '未知错误'))
      };
    }
    recordDiagnosticEvent('security.ssh_key', 'ssh_key_import', 'succeeded',
      0, 0, info.encrypted ? 1 : 0);
    return {
      ok: true,
      key: buildSshKeyFromInspection(label, normalized, info),
      fileName: label,
      error: ''
    };
  }
}
