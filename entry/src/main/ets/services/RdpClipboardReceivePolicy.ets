import { transferFailureReason } from './TransferUserTextPolicy';
import { t } from './i18n/I18nService';

/** The diagnostic codes for reading and receiving remote clipboard files; fixed numbers, never names or paths. */
export const RDP_FILES_OFFER_READY: number = 100;
export const RDP_FILES_OFFER_READY_LOCKED: number = 101;
export const RDP_FILES_REQUEST_REFUSED: number = 102;
export const RDP_FILES_REQUEST_REFUSED_WITH_FILES: number = 103;
export const RDP_FILES_OFFER_TIMEOUT: number = 104;
export const RDP_FILES_STREAM_UNSUPPORTED: number = 105;
export const RDP_FILES_RECEIVE_COMPLETED: number = 200;
const OFFER_FAILURE_BASE: number = 110;
const RECEIVE_FAILURE_BASE: number = 210;

const OFFER_FAILURES: string[] = ['clipboard_offer_expired', 'invalid_file_descriptor', 'ambiguous_file_path',
  'duplicate_file_name', 'file_directory_conflict', 'file_size_budget_exceeded', 'remote_descriptor_failed',
  'hierarchy_unsafe', 'clipboard_not_ready'];
const RECEIVE_FAILURES: string[] = ['receive_rejected', 'receive_incomplete', 'remote_file_response_failed',
  'file_request_send_failed', 'file_request_timeout', 'receive_overall_timeout', 'clipboard_changed_without_lock',
  'clipboard_unlock_failed', 'file_size_budget_exceeded', 'insufficient_storage', 'invalid_file_size_response',
  'premature_file_eof', 'partial_write_failed', 'partial_create_failed', 'partial_verify_failed',
  'private_stage_create_failed', 'private_stage_open_failed', 'directory_create_failed', 'artifact_commit_failed',
  'storage_probe_failed', 'stream_ids_exhausted', 'worker_admission_failed', 'receive_worker_exception',
  'receiver_closed'];

function codeFor(token: string, tokens: string[], base: number): number {
  const index: number = tokens.indexOf(token);
  return base + (index >= 0 ? index : tokens.length);
}

export function rdpFilesOfferFailureCode(token: string): number {
  return codeFor(token, OFFER_FAILURES, OFFER_FAILURE_BASE);
}

export function rdpFilesReceiveFailureCode(token: string): number {
  return codeFor(token, RECEIVE_FAILURES, RECEIVE_FAILURE_BASE);
}

/** Why a receive stopped, in the words the user can act on. The source file on the remote is never touched. */
export function rdpFilesReceiveFailureText(token: string): string {
  switch (token) {
    case 'receive_rejected': return t('rdp.rdpclipboardreceivepolicy.5b418e', undefined, '文件清单已失效，请重新读取后再接收');
    case 'remote_file_response_failed': return t('rdp.rdpclipboardreceivepolicy.4c196d', undefined, '远端拒绝读取文件，文件可能被占用或已被移动');
    case 'file_request_send_failed':
    case 'file_request_timeout':
    case 'receive_overall_timeout': return t('rdp.rdpclipboardreceivepolicy.49fc33', undefined, '远端长时间没有响应，请重试或改用共享文件夹');
    case 'clipboard_changed_without_lock': return t('rdp.rdpclipboardreceivepolicy.c0bfbf', undefined, '接收期间远端剪贴板变了，请重新复制');
    case 'file_size_budget_exceeded': return t('rdp.rdpclipboardreceivepolicy.a757fd', undefined, '单批文件超过 2GB');
    case 'insufficient_storage': return t('rdp.rdpclipboardreceivepolicy.890f92', undefined, '本机存储空间不足');
    case 'invalid_file_size_response':
    case 'premature_file_eof': return t('rdp.rdpclipboardreceivepolicy.a90abe', undefined, '接收期间远端文件发生了变化，请重试');
    case 'partial_write_failed':
    case 'partial_create_failed':
    case 'partial_verify_failed':
    case 'private_stage_create_failed':
    case 'private_stage_open_failed':
    case 'directory_create_failed':
    case 'artifact_commit_failed':
    case 'storage_probe_failed': return t('rdp.rdpclipboardreceivepolicy.613a22', undefined, '无法写入本机文件');
    default: {
      const reason: string = transferFailureReason(token);
      return reason.length > 0 ? reason : t('rdp.rdpclipboardreceivepolicy.3e1037', undefined, '接收未完成，请重试');
    }
  }
}

export function rdpFilesOfferFailureText(token: string): string {
  return token === 'clipboard_offer_expired' ? t('rdp.rdpclipboardreceivepolicy.a25337', undefined, '文件清单已过期，请重新读取') :
    token === 'file_size_budget_exceeded' ? t('rdp.rdpclipboardreceivepolicy.a757fd', undefined, '单批文件超过 2GB') : t('rdp.rdpclipboardreceivepolicy.04ae6f', undefined, '远端文件清单不可用，请在远端重新复制后再试');
}

export const RDP_FILES_STREAM_UNSUPPORTED_TEXT: string = '这台远端不支持通过剪贴板传文件，请改用共享文件夹';

/** Reading the offer is free, but only a clipboard that holds files is worth doing it for on its own. */
export function rdpFilesRequestRefusedText(snapshotKind: string): string {
  return snapshotKind === 'files' ? t('rdp.rdpclipboardreceivepolicy.935dff', undefined, '远端文件清单暂时无法读取，请在远端重新复制后再试') :
    t('rdp.rdpclipboardreceivepolicy.34fee3', undefined, '还没有读到远端复制的文件。请在远端选中文件按 Ctrl+C；若已复制仍提示，可能是远端策略禁止向本机复制，可改用共享文件夹。');
}
