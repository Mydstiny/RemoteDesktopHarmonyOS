import { t } from './i18n/I18nService';
import { SYNC_MERGE_ROW_FIELD, syncConflictColumn, SyncMergeConflict } from './SyncThreeWayMergePolicy';

/** Saved secrets are compared and chosen like any field but never shown. */
const SECRET_HOST_COLUMNS: string[] = ['password', 'passward', 'sshkeydata', 'sshkeypassphrase'];

export interface SyncConflictView {
  field: string;
  local: string;
  remote: string;
}

function fieldName(column: string, member: string): string {
  switch (column) {
    case 'label': return t('cloud_backup.sync_merge.field_label', undefined, '名称');
    case 'host': return t('cloud_backup.sync_merge.field_host', undefined, '地址');
    case 'port': return t('cloud_backup.sync_merge.field_port', undefined, '端口');
    case 'username': return t('cloud_backup.sync_merge.field_username', undefined, '用户名');
    case 'groupid': return t('cloud_backup.sync_merge.field_group', undefined, '分组');
    case 'displayconfig':
      return t('cloud_backup.sync_merge.field_display', undefined, '显示设置') + (member !== '' ? '（' + member + '）' : '');
    default:
      return SECRET_HOST_COLUMNS.indexOf(column) >= 0
        ? t('cloud_backup.sync_merge.field_secret', undefined, '已保存的密码或密钥') : column;
  }
}

function shown(column: string, value: string, present: boolean): string {
  if (!present) { return t('cloud_backup.sync_merge.deleted', undefined, '已删除'); }
  if (SECRET_HOST_COLUMNS.indexOf(column) >= 0) {
    return value === '' ? t('cloud_backup.sync_merge.empty', undefined, '（空）')
      : t('cloud_backup.sync_merge.secret_value', undefined, '（已保存，不显示）');
  }
  return value === '' ? t('cloud_backup.sync_merge.empty', undefined, '（空）') : value;
}

/** What the conflict sheet shows for one same-field change: the field and both values (secrets masked). */
export function syncConflictView(conflict: SyncMergeConflict): SyncConflictView {
  if (conflict.field === SYNC_MERGE_ROW_FIELD) {
    return {
      field: t('cloud_backup.sync_merge.field_row', undefined, '整台主机'),
      local: conflict.localPresent ? t('cloud_backup.sync_merge.changed', undefined, '已修改') : shown('', '', false),
      remote: conflict.remotePresent ? t('cloud_backup.sync_merge.changed', undefined, '已修改') : shown('', '', false)
    };
  }
  const parts: string[] = syncConflictColumn(conflict.field);
  return {
    field: fieldName(parts[0], parts[1]),
    local: shown(parts[0], conflict.local, conflict.localPresent),
    remote: shown(parts[0], conflict.remote, conflict.remotePresent)
  };
}
