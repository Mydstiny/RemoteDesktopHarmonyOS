import { t } from './i18n/I18nService';
export interface CloudSyncDetailSpec {
  statusText: string;
  statusAvailable: boolean;
  prerequisites: string[];
}

const PREREQUISITES: string[] = [
  '登录与其他设备相同的华为账号',
  '已开通华为云空间服务',
  '系统设置中的云同步开关已打开',
  '设备网络可用'
];

export function cloudSyncDetailSpec(cloudReady: boolean): CloudSyncDetailSpec {
  return {
    statusAvailable: cloudReady,
    statusText: cloudReady ? t('cloud_backup.cloudsyncguidancepolicy.abeea6', undefined, '应用的云端连接已就绪') : t('cloud_backup.cloudsyncguidancepolicy.bb0eb2', undefined, '应用暂未连接到云端，请检查使用条件'),
    prerequisites: PREREQUISITES.slice()
  };
}
