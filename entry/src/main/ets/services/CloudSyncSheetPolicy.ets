import { t } from './i18n/I18nService';
export const CLOUD_SYNC_SHEET_ACTIONS: string = 'actions';
export const CLOUD_SYNC_SHEET_UPLOAD_CONFIRM: string = 'uploadConfirm';
export const CLOUD_SYNC_SHEET_DOWNLOAD_CONFIRM: string = 'downloadConfirm';
export const CLOUD_SYNC_SHEET_UNAVAILABLE: string = 'unavailable';
export const CLOUD_SYNC_SHEET_UPLOADING: string = 'uploading';
export const CLOUD_SYNC_SHEET_DOWNLOADING: string = 'downloading';
export const CLOUD_SYNC_SHEET_MANAGE_TABLES: string = 'manageTables';
export const CLOUD_SYNC_SHEET_BACKUP_CONFIRM: string = 'backupConfirm';
export const CLOUD_SYNC_SHEET_RESTORE_CONFIRM: string = 'restoreConfirm';
export const CLOUD_SYNC_SHEET_DETAILS: string = 'details';

export interface CloudSyncSheetSpec {
  title: string;
  message: string;
  primaryLabel: string;
  secondaryLabel: string;
  primaryDestructive: boolean;
  secondaryDestructive: boolean;
  canDismiss: boolean;
}

/**
 * Tables whose secrets are end-to-end encrypted only after a master password
 * is set; without one they are stored as entered and rely on the cloud
 * space's own storage encryption (user decision 2026-10-04). Copy must never
 * call that end-to-end encryption, and only secrets are end-to-end encrypted:
 * addresses and user names always rely on the cloud space.
 */
const CLOUD_SYNC_SECRET_BEARING_TABLES: string[] = [
  'remotehosts', 'rdpcredentials', 'rustdeskrelays', 'sshkeys', 'totpentries'
];

/**
 * '' when no badge applies; otherwise the protection of the table's secrets.
 * VNC is separate: without a master password a remembered VNC password is
 * kept only on this device (plain_explicit_v1 rows are forced local-only), so
 * no secret of that table reaches the cloud at all.
 */
export function cloudSyncTableProtectionLabel(table: string, cryptoConfigured: boolean): string {
  if (table === 'vncrecordv2') { return cryptoConfigured ? t('cloud_backup.cloudsyncsheetpolicy.cea8ae', undefined, '机密端到端加密') : ''; }
  if (CLOUD_SYNC_SECRET_BEARING_TABLES.indexOf(table) < 0) { return ''; }
  return cryptoConfigured ? t('cloud_backup.cloudsyncsheetpolicy.cea8ae', undefined, '机密端到端加密') : t('cloud_backup.cloudsyncsheetpolicy.c2458b', undefined, '云空间加密');
}

export function cloudSyncTableDescription(table: string, cryptoConfigured: boolean): string {
  if (table === 'usersettings') { return t('cloud_backup.cloudsyncsheetpolicy.2143e6', undefined, '仅同步主题、壁纸等可跨设备复用的外观偏好'); }
  if (table === 'vncrecordv2') {
    return cryptoConfigured ? t('cloud_backup.cloudsyncsheetpolicy.2235a3', undefined, 'VNC 设置、主机、网关、端到端加密的机密和待确认的信任信息') :
      t('cloud_backup.cloudsyncsheetpolicy.50488e', undefined, 'VNC 设置、主机、网关和待确认的信任信息；未设主密码时记住的 VNC 密码只保存在本机，不上传');
  }
  return cryptoConfigured ? t('cloud_backup.cloudsyncsheetpolicy.ca65f0', undefined, '包含敏感数据：密码、密钥等机密已用主密码端到端加密，自动同步加密参数') :
    t('cloud_backup.cloudsyncsheetpolicy.97bb1d', undefined, '包含密码等敏感数据，由华为云空间加密存储，未做端到端加密');
}

export function cloudSyncManageTablesHint(cryptoConfigured: boolean): string {
  const base: string = t('cloud_backup.cloudsyncsheetpolicy.fcc3a9', undefined, '取消勾选不会删除数据，只会停止此设备未来的上传和下载。');
  return cryptoConfigured ? base + t('cloud_backup.cloudsyncsheetpolicy.67b2a5', undefined, '密码、密钥等机密已用主密码端到端加密，加密参数随其同步；地址等普通配置由华为云空间加密存储。') :
    base + t('cloud_backup.cloudsyncsheetpolicy.6b1645', undefined, '未设置主密码时，敏感数据由华为云空间的存储加密和华为账号保护，') +
      t('cloud_backup.cloudsyncsheetpolicy.4eb6c5', undefined, '未做端到端加密；设置主密码后，密码、密钥等机密改为端到端加密。');
}

export function cloudSyncCryptoParamsDescription(cryptoConfigured: boolean): string {
  return cryptoConfigured ? t('cloud_backup.cloudsyncsheetpolicy.e2a118', undefined, '为已选择的敏感数据提供解密能力，自动随其同步') :
    t('cloud_backup.cloudsyncsheetpolicy.64614a', undefined, '未设置主密码，暂无加密参数；设置后自动随敏感数据同步');
}

export function cloudSyncSheetSpec(step: string): CloudSyncSheetSpec {
  if (step === CLOUD_SYNC_SHEET_DETAILS) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.352be6', undefined, '云同步详情'),
      message: t('cloud_backup.cloudsyncsheetpolicy.d51a9a', undefined, '查看云同步正常使用所需的条件。'),
      primaryLabel: '',
      secondaryLabel: '',
      primaryDestructive: false,
      secondaryDestructive: false,
      canDismiss: true
    };
  }
  if (step === CLOUD_SYNC_SHEET_BACKUP_CONFIRM) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.f48d28', undefined, '导出本地备份？'),
      message: t('cloud_backup.cloudsyncsheetpolicy.c0db02', undefined, '备份带有完整性校验，并绑定当前的数据范围（华为账号或本机离线数据）。可在下方选择「脱敏配置」（不含密码、私钥、2FA、登录令牌与设备信任）或「完整备份」（包含全部数据，是否加密由你决定；其中的设备信任恢复后需重新确认）。'),
      primaryLabel: t('cloud_backup.cloudsyncsheetpolicy.c3a83b', undefined, '选择位置并备份'),
      secondaryLabel: t('cloud_backup.cloudsyncsheetpolicy.11d024', undefined, '返回'),
      primaryDestructive: false,
      secondaryDestructive: false,
      canDismiss: true
    };
  }
  if (step === CLOUD_SYNC_SHEET_RESTORE_CONFIRM) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.22f8ec', undefined, '合并本地配置？'),
      message: t('cloud_backup.cloudsyncsheetpolicy.0fdbc3', undefined, '已验证备份文件。恢复只合并文件中实际存在的脱敏内容；文件中缺少或为空的内容不会清空本机数据，也不会自动上传到云端。'),
      primaryLabel: t('cloud_backup.cloudsyncsheetpolicy.c8f504', undefined, '合并并恢复'),
      secondaryLabel: t('cloud_backup.cloudsyncsheetpolicy.11d024', undefined, '返回'),
      primaryDestructive: false,
      secondaryDestructive: false,
      canDismiss: true
    };
  }
  if (step === CLOUD_SYNC_SHEET_UPLOAD_CONFIRM) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.520e10', undefined, '覆盖云端存档？'),
      message: t('cloud_backup.cloudsyncsheetpolicy.fe9de0', undefined, '将以当前设备的已选数据替换云端现有存档；VNC 数据只在自己的范围内单独写入。此操作完成前可返回，不会立即执行。'),
      primaryLabel: t('cloud_backup.cloudsyncsheetpolicy.f05796', undefined, '覆盖并上传'),
      secondaryLabel: t('cloud_backup.cloudsyncsheetpolicy.11d024', undefined, '返回'),
      primaryDestructive: true,
      secondaryDestructive: false,
      canDismiss: true
    };
  }
  if (step === CLOUD_SYNC_SHEET_DOWNLOAD_CONFIRM) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.d761e8', undefined, '覆盖本地数据？'),
      message: t('cloud_backup.cloudsyncsheetpolicy.f78dd5', undefined, '将用云端的已选数据替换当前设备上的数据；VNC 数据只在自己的范围内单独恢复。请确认云端存档是你需要恢复的版本。'),
      primaryLabel: t('cloud_backup.cloudsyncsheetpolicy.461ece', undefined, '覆盖并下载'),
      secondaryLabel: t('cloud_backup.cloudsyncsheetpolicy.11d024', undefined, '返回'),
      primaryDestructive: true,
      secondaryDestructive: false,
      canDismiss: true
    };
  }
  if (step === CLOUD_SYNC_SHEET_UNAVAILABLE) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.933f0b', undefined, '云同步暂不可用'),
      message: t('cloud_backup.cloudsyncsheetpolicy.559d0a', undefined, '请确认已登录同一华为账号、已开通华为云空间，并在系统设置中打开云同步后重试。'),
      primaryLabel: t('cloud_backup.cloudsyncsheetpolicy.dd3760', undefined, '我知道了'),
      secondaryLabel: '',
      primaryDestructive: false,
      secondaryDestructive: false,
      canDismiss: true
    };
  }
  if (step === CLOUD_SYNC_SHEET_UPLOADING) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.5e3f02', undefined, '正在上传到云端'),
      message: t('cloud_backup.cloudsyncsheetpolicy.39e614', undefined, '正在逐项覆盖云端存档，请勿关闭此页面。'),
      primaryLabel: '',
      secondaryLabel: '',
      primaryDestructive: false,
      secondaryDestructive: false,
      canDismiss: false
    };
  }
  if (step === CLOUD_SYNC_SHEET_DOWNLOADING) {
    return {
      title: t('cloud_backup.cloudsyncsheetpolicy.c69633', undefined, '正在下载云端数据'),
      message: t('cloud_backup.cloudsyncsheetpolicy.a116a8', undefined, '正在恢复主机、密钥、2FA 和 VNC 等数据，请勿关闭此页面。'),
      primaryLabel: '',
      secondaryLabel: '',
      primaryDestructive: false,
      secondaryDestructive: false,
      canDismiss: false
    };
  }
  return {
    title: t('cloud_backup.cloudsyncsheetpolicy.6ed1b2', undefined, '云同步'),
    message: t('cloud_backup.cloudsyncsheetpolicy.796e76', undefined, '所有数据使用华为云空间在可信设备间同步。请选择要执行的操作。'),
    primaryLabel: t('cloud_backup.cloudsyncsheetpolicy.2febfb', undefined, '上传当前设备所有信息到云端'),
    secondaryLabel: t('cloud_backup.cloudsyncsheetpolicy.0325fd', undefined, '下载云端数据到本地'),
    primaryDestructive: false,
    secondaryDestructive: true,
    canDismiss: true
  };
}
