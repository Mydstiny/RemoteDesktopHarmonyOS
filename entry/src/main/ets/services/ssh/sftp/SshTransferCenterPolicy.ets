import { SshSftpTaskRecord, SshSftpTaskStage } from '../../SshSftpTaskPolicy';
import { t } from '../../i18n/I18nService';

export type SshTransferCenterFilter = 'all' | 'active' | 'attention' | 'completed';
export type SshTransferCenterAction = 'pause' | 'resume' | 'retry' | 'cancel' | 'clear';

export interface SshTransferCenterTaskView {
  taskId: string;
  batchId: string;
  hostAlias: string;
  title: string;
  directionLabel: string;
  stage: SshSftpTaskStage;
  stageLabel: string;
  progress: number;
  progressLabel: string;
  canPause: boolean;
  canResume: boolean;
  canRetry: boolean;
  canCancel: boolean;
  canClear: boolean;
  updatedAt: number;
}

export interface SshTransferCenterSummary {
  total: number;
  active: number;
  attention: number;
  completed: number;
}

export interface SshTransferHostAlias {
  hostId: string;
  alias: string;
}

const TERMINAL_STAGES: Array<SshSftpTaskStage> = ['completed', 'cancelled'];
const ATTENTION_STAGES: Array<SshSftpTaskStage> = [
  'failed', 'needsAuthorization', 'needsAuthentication', 'waitingForConnection',
  'awaitingConflictDecision'
];

function isTerminal(stage: SshSftpTaskStage): boolean {
  return TERMINAL_STAGES.indexOf(stage) >= 0;
}

function needsAttention(stage: SshSftpTaskStage): boolean {
  return ATTENTION_STAGES.indexOf(stage) >= 0;
}

export function sshTransferStageLabel(stage: SshSftpTaskStage): string {
  if (stage === 'queued') { return t('ssh.sshtransfercenterpolicy.4dcbbc', undefined, '排队中'); }
  if (stage === 'inspecting') { return t('ssh.sshtransfercenterpolicy.8872ba', undefined, '正在检查'); }
  if (stage === 'awaitingConflictDecision') { return t('ssh.sshtransfercenterpolicy.0e8e6a', undefined, '等待冲突处理'); }
  if (stage === 'transferring') { return t('ssh.sshtransfercenterpolicy.cb2170', undefined, '传输中'); }
  if (stage === 'paused') { return t('ssh.sshterminal.fcbae4', undefined, '已暂停'); }
  if (stage === 'waitingForConnection') { return t('ssh.sshtransfercenterpolicy.76c5c3', undefined, '等待网络/连接'); }
  if (stage === 'verifying') { return t('ssh.sshtransfercenterpolicy.a29b31', undefined, '正在校验'); }
  if (stage === 'committing') { return t('ssh.sshtransfercenterpolicy.a936f0', undefined, '正在完成'); }
  if (stage === 'needsAuthorization') { return t('ssh.sshtransfercenterpolicy.0dc568', undefined, '需要文件授权'); }
  if (stage === 'needsAuthentication') { return t('ssh.sshtransfercenterpolicy.5fb52c', undefined, '需要 SSH 鉴权'); }
  if (stage === 'failed') { return t('ssh.sshforwardingsheet.3e3c80', undefined, '失败'); }
  if (stage === 'cancelled') { return t('ssh.sshterminal.a5ffdc', undefined, '已取消'); }
  return t('ssh.sshtransfercenterpolicy.e99b48', undefined, '已完成');
}

function safeAlias(hostId: string, aliases: Array<SshTransferHostAlias>): string {
  for (let index: number = 0; index < aliases.length; index++) {
    if (aliases[index].hostId !== hostId) { continue; }
    const alias: string = aliases[index].alias.trim().substring(0, 96);
    if (alias.length > 0 && alias !== hostId) { return alias; }
  }
  return t('ssh.sshcommandpolicy.7e7230', undefined, 'SSH 主机');
}

function safeTitle(record: SshSftpTaskRecord): string {
  const name: string = record.fileName.trim().substring(0, 255);
  return name.length > 0 ? name : (record.isDirectory ? t('ssh.sshtransfercenterpolicy.c43e7b', undefined, '目录传输') : t('ssh.sshterminal.c3111e', undefined, '文件传输'));
}

function progressFor(record: SshSftpTaskRecord): number {
  if (record.stage === 'completed') { return 1; }
  if (!Number.isFinite(record.totalBytes) || record.totalBytes <= 0 ||
    !Number.isFinite(record.verifiedOffset) || record.verifiedOffset <= 0) { return 0; }
  return Math.max(0, Math.min(1, record.verifiedOffset / record.totalBytes));
}

function progressLabel(record: SshSftpTaskRecord, progress: number): string {
  if (record.isDirectory && record.totalBytes <= 0) { return t('ssh.sshterminal.41e524', undefined, '目录'); }
  if (record.totalBytes < 0) { return t('ssh.sshterminal.4f6367', undefined, '大小未知'); }
  return Math.floor(progress * 100).toString() + '%';
}

function matchesFilter(stage: SshSftpTaskStage, filter: SshTransferCenterFilter): boolean {
  if (filter === 'all') { return true; }
  if (filter === 'active') { return !isTerminal(stage) && !needsAttention(stage); }
  if (filter === 'attention') { return needsAttention(stage) || stage === 'paused'; }
  return isTerminal(stage);
}

function stagePriority(stage: SshSftpTaskStage): number {
  if (needsAttention(stage)) { return 0; }
  if (!isTerminal(stage)) { return 1; }
  return 2;
}

/**
 * Produce a path-free, address-free UI projection. The task store remains the
 * sole metadata owner and the transfer engine remains the sole I/O owner.
 */
export function buildSshTransferCenterViews(records: Array<SshSftpTaskRecord>,
  aliases: Array<SshTransferHostAlias>, filter: SshTransferCenterFilter = 'all',
  ownerHostId: string = ''): Array<SshTransferCenterTaskView> {
  const owner: string = ownerHostId.trim();
  const result: Array<SshTransferCenterTaskView> = [];
  for (let index: number = 0; index < records.length; index++) {
    const record: SshSftpTaskRecord = records[index];
    if ((owner.length > 0 && record.hostId !== owner) || !matchesFilter(record.stage, filter)) {
      continue;
    }
    const progress: number = progressFor(record);
    result.push({
      taskId: record.taskId,
      batchId: record.batchId,
      hostAlias: safeAlias(record.hostId, aliases),
      title: safeTitle(record),
      directionLabel: record.sourceEndpoint?.kind === 'ssh' && record.targetEndpoint?.kind === 'ssh'
        ? 'SSH → SSH' : (record.direction === 'upload' ? t('ssh.sshtransfercenterpolicy.a97765', undefined, '上传') : t('ssh.sshtransfercenterpolicy.2b9d01', undefined, '下载')),
      stage: record.stage,
      stageLabel: sshTransferStageLabel(record.stage),
      progress,
      progressLabel: progressLabel(record, progress),
      canPause: record.stage === 'transferring',
      canResume: record.stage === 'paused' || record.stage === 'waitingForConnection',
      canRetry: record.stage === 'failed' || record.stage === 'cancelled' ||
        record.stage === 'needsAuthorization' || record.stage === 'needsAuthentication' ||
        record.stage === 'awaitingConflictDecision',
      canCancel: !isTerminal(record.stage),
      canClear: isTerminal(record.stage),
      updatedAt: Number.isFinite(record.updatedAt) ? record.updatedAt : 0
    });
  }
  result.sort((left: SshTransferCenterTaskView, right: SshTransferCenterTaskView): number => {
    const priority: number = stagePriority(left.stage) - stagePriority(right.stage);
    if (priority !== 0) { return priority; }
    if (left.updatedAt !== right.updatedAt) { return right.updatedAt - left.updatedAt; }
    return left.taskId < right.taskId ? -1 : (left.taskId > right.taskId ? 1 : 0);
  });
  return result;
}

export function summarizeSshTransferCenter(records: Array<SshSftpTaskRecord>):
  SshTransferCenterSummary {
  let active: number = 0;
  let attention: number = 0;
  let completed: number = 0;
  for (let index: number = 0; index < records.length; index++) {
    const stage: SshSftpTaskStage = records[index].stage;
    if (isTerminal(stage)) { completed++; }
    else if (needsAttention(stage) || stage === 'paused') { attention++; }
    else { active++; }
  }
  return { total: records.length, active, attention, completed };
}

export function canExecuteSshTransferCenterAction(view: SshTransferCenterTaskView,
  action: SshTransferCenterAction): boolean {
  if (action === 'pause') { return view.canPause; }
  if (action === 'resume') { return view.canResume; }
  if (action === 'retry') { return view.canRetry; }
  if (action === 'cancel') { return view.canCancel; }
  return view.canClear;
}
