import { AccountSessionLease } from './AccountScopePolicy';
import { BackupCryptoRestoreDecision } from './BackupCryptoContractPolicy';

export type LocalBackupRestoreSection =
  'main' | 'cos' | 'ssh_proxy' | 'ssh_forwarding' | 'ssh_snippets' | 'ssh_startup' | 'ai_configuration' | 'ai_skills';

export type LocalBackupRestoreSectionState =
  'pending' | 'committed' | 'existing' | 'waiting_unlock' | 'missing' | 'retry' | 'excluded';

export type LocalBackupRestoreReason =
  '' | 'storage' | 'capacity' | 'conflict' | 'missing_dependency' | 'unreadable' | 'queue_full' |
  'queue_unreadable' | 'contract_revoked';

export interface LocalBackupRestoreSectionResult {
  section: LocalBackupRestoreSection;
  state: LocalBackupRestoreSectionState;
  applied: number;
  existing: number;
  rejected: number;
  reason: LocalBackupRestoreReason;
}

export interface LocalBackupRestoreReceipt {
  version: number;
  ownerScopeId: string;
  fileDigest: string;
  operationId: string;
  operationSequence?: number;
  operationSeriesId?: string;
  cryptoDecision: BackupCryptoRestoreDecision | '';
  sections: LocalBackupRestoreSectionResult[];
}

export interface LocalBackupRestoreFence {
  lease: AccountSessionLease;
  isCurrent: () => boolean;
}

export interface LocalBackupRestoreOutcome {
  receipt: LocalBackupRestoreReceipt | null;
  lease: AccountSessionLease | null;
  stale: boolean;
}

const sections: LocalBackupRestoreSection[] = [
  'main', 'cos', 'ssh_proxy', 'ssh_forwarding', 'ssh_snippets', 'ssh_startup', 'ai_configuration', 'ai_skills'
];
const states: LocalBackupRestoreSectionState[] = [
  'pending', 'committed', 'existing', 'waiting_unlock', 'missing', 'retry', 'excluded'
];
const reasons: LocalBackupRestoreReason[] = [
  '', 'storage', 'capacity', 'conflict', 'missing_dependency', 'unreadable', 'queue_full', 'queue_unreadable',
  'contract_revoked'
];
const keyPrefix: string = 'local_backup_restore_v1:';

export function localBackupRestoreSectionResult(
  section: LocalBackupRestoreSection, state: LocalBackupRestoreSectionState,
  applied: number = 0, existing: number = 0, rejected: number = 0, reason: LocalBackupRestoreReason = ''
): LocalBackupRestoreSectionResult {
  return { section, state, applied, existing, rejected, reason };
}

export function localBackupRestoreReceiptPrefix(owner: string): string {
  return keyPrefix + owner + ':';
}

export function localBackupRestoreReceiptKey(owner: string, digest: string): string {
  return localBackupRestoreReceiptPrefix(owner) + digest;
}

export function localBackupRestoreDigestValid(digest: string): boolean {
  return /^[0-9a-f]{64}$/.test(digest);
}

export function localBackupRestoreOperationIdValid(operationId: string, digest: string): boolean {
  const prefix: string = 'portable:' + digest;
  return operationId === prefix ||
    (operationId.startsWith(prefix + ':') &&
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(operationId.slice(prefix.length + 1)));
}

export function createLocalBackupRestoreReceipt(
  ownerScopeId: string, fileDigest: string, present: LocalBackupRestoreSection[],
  operationId: string, operationSequence: number, operationSeriesId: string
): LocalBackupRestoreReceipt {
  return {
    version: 1, ownerScopeId, fileDigest,
    operationId, operationSequence, operationSeriesId, cryptoDecision: '',
    sections: sections.map((section: LocalBackupRestoreSection): LocalBackupRestoreSectionResult =>
      localBackupRestoreSectionResult(section, section === 'main' ? 'committed' :
        present.indexOf(section) >= 0 ? 'pending' : 'missing'))
  };
}

export function localBackupRestoreSectionPending(state: LocalBackupRestoreSectionState): boolean {
  return state === 'pending' || state === 'retry' || state === 'waiting_unlock';
}

export function localBackupRestoreReceiptPending(receipt: LocalBackupRestoreReceipt): boolean {
  return receipt.sections.some((section: LocalBackupRestoreSectionResult): boolean =>
    localBackupRestoreSectionPending(section.state));
}

export function localBackupRestoreCurrentSection(
  receipt: LocalBackupRestoreReceipt, section: LocalBackupRestoreSection
): LocalBackupRestoreSectionResult {
  return receipt.sections[sections.indexOf(section)];
}

export function parseLocalBackupRestoreReceipt(
  text: string, owner: string, digest: string = ''
): LocalBackupRestoreReceipt | null {
  try {
    const receipt: LocalBackupRestoreReceipt = JSON.parse(text) as LocalBackupRestoreReceipt;
    if (!receipt || typeof receipt !== 'object' || receipt.version !== 1 ||
      receipt.ownerScopeId !== owner || typeof receipt.fileDigest !== 'string' ||
      !localBackupRestoreDigestValid(receipt.fileDigest) || (digest !== '' && receipt.fileDigest !== digest) ||
      typeof receipt.operationId !== 'string' || !localBackupRestoreOperationIdValid(receipt.operationId, receipt.fileDigest) ||
      (receipt.operationId === 'portable:' + receipt.fileDigest ?
        receipt.operationSequence !== undefined || receipt.operationSeriesId !== undefined :
        !Number.isSafeInteger(receipt.operationSequence) || (receipt.operationSequence ?? 0) <= 0 ||
        typeof receipt.operationSeriesId !== 'string' ||
        !localBackupRestoreOperationIdValid(receipt.operationSeriesId, receipt.fileDigest)) ||
      (receipt.cryptoDecision !== '' && receipt.cryptoDecision !== 'keep_target' &&
        receipt.cryptoDecision !== 'adopt' && receipt.cryptoDecision !== 'secrets_withheld') ||
      !Array.isArray(receipt.sections) || receipt.sections.length !== sections.length) {
      return null;
    }
    for (let i = 0; i < sections.length; i++) {
      const section: LocalBackupRestoreSectionResult = receipt.sections[i];
      if (!section || section.section !== sections[i] || states.indexOf(section.state) < 0 ||
        reasons.indexOf(section.reason) < 0 || !validCount(section.applied) ||
        !validCount(section.existing) || !validCount(section.rejected)) {
        return null;
      }
    }
    return receipt.sections[0].state === 'committed' ? receipt : null;
  } catch (_error) { return null; }
}

function validCount(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

// Preserve the first rejection cause while keeping every rejected item in the total.
export function rejectLocalBackupRestoreItem(result: LocalBackupRestoreSectionResult, reason: LocalBackupRestoreReason,
  count: number = 1): void {
  result.rejected += count;
  if (result.reason === '') { result.reason = reason; }
}

export function finishLocalBackupRestoreItems(result: LocalBackupRestoreSectionResult): LocalBackupRestoreSectionResult {
  result.state = result.rejected > 0 ? 'retry' : result.applied > 0 ? 'committed' :
    result.existing > 0 ? 'existing' : 'missing';
  return result;
}
