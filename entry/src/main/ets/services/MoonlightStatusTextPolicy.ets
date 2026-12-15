import { t } from './i18n/I18nService';
/**
 * Plain words for the status codes the Moonlight settings and data pages used to print as-is
 * (for example "本地设置状态：read_failed"). Codes that mean nothing went wrong give '' (nothing to show); a code
 * this table does not know keeps its name in brackets, so a report still identifies it.
 */
export function moonlightStatusText(code: string): string {
  switch (code) {
    case '':
    case 'ok':
    case 'default':
    case 'unchanged':
      return '';
    case 'account_changed':
    case 'stale_account':
    case 'stale_lease':
      return t('moonlight.moonlightstatustextpolicy.998ccd', undefined, '账号已切换，请重新打开此页');
    case 'local_save_exception':
      return t('moonlight.moonlightstatustextpolicy.29a55a', undefined, '本机保存出错，请重试');
    case 'readback_failed':
    case 'pending_local_verification':
      return t('moonlight.moonlightstatustextpolicy.6566af', undefined, '已写入本机，正在确认');
    case 'invalid_record':
    case 'corrupt':
    case 'invalid_data':
      return t('moonlight.moonlightstatustextpolicy.574046', undefined, '本机记录格式异常');
    case 'invalid_settings':
    case 'settings_invalid':
      return t('moonlight.moonlightstatustextpolicy.404e5c', undefined, '设置内容无效，请检查后重新保存');
    case 'not_ready':
      return t('moonlight.moonlightstatustextpolicy.8dd76f', undefined, '本机存储还没准备好，请稍后再试');
    case 'read_failed':
    case 'record_read_failed':
    case 'cache_read_failed':
      return t('moonlight.moonlightstatustextpolicy.a71ab4', undefined, '读取本机记录失败');
    case 'version_exhausted':
      return t('moonlight.moonlightstatustextpolicy.218db1', undefined, '本机记录版本异常，请重新保存');
    case 'too_new':
      return t('moonlight.moonlightstatustextpolicy.117d25', undefined, '记录来自更新版本的应用，请先升级');
    case 'invalid_request':
      return t('moonlight.moonlightstatustextpolicy.21ae9b', undefined, '请求无效，请重新打开此页');
    case 'invalid_owner':
      return t('moonlight.moonlightstatustextpolicy.653eca', undefined, '记录不属于当前账号，请重新打开此页');
    case 'conflict':
      return t('moonlight.moonlightstatustextpolicy.1e02d3', undefined, '设置刚被其它地方修改，请重新打开后再保存');
    case 'quarantined':
      return t('moonlight.moonlightstatustextpolicy.6ff662', undefined, '本机记录异常，已隔离保护');
    case 'local_write_failed':
      return t('moonlight.moonlightstatustextpolicy.2a6368', undefined, '写入本机失败，请重试');
    case 'not_found':
      return t('moonlight.moonlightstatustextpolicy.4e7e65', undefined, '没有找到对应的记录');
    case 'cloud_unavailable':
      return t('moonlight.moonlightstatustextpolicy.db02d5', undefined, '云端暂时不可用，请稍后再试');
    case 'internal_failure':
      return t('moonlight.moonlightstatustextpolicy.c35081', undefined, '内部错误，请稍后再试');
    default:
      return t('moonlight.moonlightstatustextpolicy.0ff6f9', undefined, '状态异常（') + code + t('common.punct.close_paren', undefined, '）');
  }
}
