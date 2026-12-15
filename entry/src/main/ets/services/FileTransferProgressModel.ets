import { TransferStage } from './TransferSessionPolicy';
import { t } from './i18n/I18nService';

/**
 * FileTransferProgressModel — RDP/RustDesk 文件传输进度模型
 */

export type TransferProtocol = 'ssh' | 'rdp' | 'rustdesk';

export type TransferState = TransferStage;

export interface FileTransferProgressSnapshot {
  taskId: string;
  attemptId?: number;
  accountScopeId?: string;
  protocol: TransferProtocol;
  fileName: string;
  transferred: number;
  total: number;
  progressValue: number;
  state: TransferState;
  statusText: string;
}

export function clampTransferProgress(transferred: number, total: number): number {
  if (!Number.isFinite(total) || !Number.isFinite(transferred) || total <= 0 || transferred <= 0) {
    return 0;
  }
  if (transferred >= total) {
    return 100;
  }
  const raw: number = Math.floor((transferred * 100) / total);
  return Math.max(0, Math.min(99, raw));
}

export function transferProtocolName(protocol: TransferProtocol): string {
  if (protocol === 'rdp') {
    return 'RDP';
  }
  if (protocol === 'ssh') {
    return 'SSH';
  }
  return 'RustDesk';
}

export function makeTransferTitle(protocol: TransferProtocol, state: TransferState): string {
  const name: string = transferProtocolName(protocol);
  if (state === 'completed') {
    return name + t('common.filetransferprogressmodel.d14a51', undefined, ' 文件传输完成');
  }
  if (state === 'failed') {
    return name + t('common.filetransferprogressmodel.cc10d4', undefined, ' 文件传输失败');
  }
  if (state === 'cancelled') {
    return name + t('common.filetransferprogressmodel.73d534', undefined, ' 文件传输已取消');
  }
  if (state === 'handedOff') {
    return name + t('common.filetransferprogressmodel.7d6a67', undefined, ' 文件已交给远端');
  }
  if (state === 'interrupted') {
    return name + t('common.filetransferprogressmodel.68cdb0', undefined, ' 文件传输中断');
  }
  return name + t('common.filetransferprogressmodel.c73a13', undefined, ' 文件传输');
}

export function makeTransferStatusText(snapshot: FileTransferProgressSnapshot): string {
  if (snapshot.statusText.length > 0) {
    return snapshot.statusText;
  }
  const percent: string = snapshot.progressValue.toString() + '%';
  if (snapshot.state === 'offered' || snapshot.state === 'ready') { return t('common.filetransferprogressmodel.a5a252', undefined, '文件已准备好，等待远端读取 ') + snapshot.fileName; }
  if (snapshot.state === 'senderCompleted') { return t('common.filetransferprogressmodel.de6df5', undefined, '发送结束，尚未验证目标 ') + snapshot.fileName; }
  if (snapshot.state === 'verifying') { return t('common.filetransferprogressmodel.fcf932', undefined, '正在校验 ') + snapshot.fileName; }
  if (snapshot.state === 'committing') { return t('common.filetransferprogressmodel.7897ba', undefined, '正在保存 ') + snapshot.fileName; }
  if (snapshot.state === 'commitUnknown') { return t('common.filetransferprogressmodel.766b7f', undefined, '目标保存结果待确认 ') + snapshot.fileName; }
  if (snapshot.state === 'waitingConnection') { return t('common.filetransferprogressmodel.4ff8b3', undefined, '等待重新连接 ') + snapshot.fileName; }
  if (snapshot.state === 'cancelling') { return t('common.filetransferprogressmodel.85f735', undefined, '正在取消 ') + snapshot.fileName; }
  if (snapshot.state === 'expired') { return t('common.filetransferprogressmodel.8376d6', undefined, '文件任务已过期 ') + snapshot.fileName; }
  if (snapshot.state === 'paused') { return t('common.filetransferprogressmodel.4cbffa', undefined, '已停止 ') + snapshot.fileName; }
  if (snapshot.state === 'handedOff') { return t('common.filetransferprogressmodel.3a56ce', undefined, '已交给远端，可在远端粘贴或保存 ') + snapshot.fileName; }
  if (snapshot.state === 'interrupted') { return t('common.filetransferprogressmodel.f5a730', undefined, '传输中断 ') + snapshot.fileName; }
  if (snapshot.state === 'preparing') {
    return t('common.filetransferprogressmodel.622f95', undefined, '正在准备 ') + snapshot.fileName;
  }
  if (snapshot.state === 'waitingRemote') {
    return t('common.filetransferprogressmodel.290267', undefined, '正在等待远端确认 ') + snapshot.fileName;
  }
  if (snapshot.state === 'completed') {
    return t('common.filetransferprogressmodel.6666f9', undefined, '已完成 ') + snapshot.fileName;
  }
  if (snapshot.state === 'failed') {
    return t('common.filetransferprogressmodel.83dd81', undefined, '传输失败 ') + snapshot.fileName;
  }
  if (snapshot.state === 'cancelled') {
    return t('common.filetransferprogressmodel.79efe7', undefined, '已取消 ') + snapshot.fileName;
  }
  return t('common.filetransferprogressmodel.6e7307', undefined, '正在传输 ') + snapshot.fileName + ' ' + percent;
}

export function createTransferSnapshot(taskId: string, protocol: TransferProtocol, fileName: string,
  transferred: number, total: number, state: TransferState, statusText: string = ''): FileTransferProgressSnapshot {
  const progressValue: number = state === 'completed' ? 100 : clampTransferProgress(transferred, total);
  return {
    taskId,
    protocol,
    fileName,
    transferred,
    total,
    progressValue,
    state,
    statusText
  };
}
