import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AccountSessionLease, accountSessionLeaseEquals } from './AccountScopePolicy';
import { CloudMetadataReadResult } from './CloudMetadataSafetyPolicy';
import { CloudSyncDirection } from './CloudSyncPolicy';

export const EMPTY_SNAPSHOT_RECEIPT_PREFIX: string = 'empty_snapshot_receipt_v1|';
const EMPTY_SNAPSHOT_TERMINAL_PREFS: string = 'RemoteDesktopEmptySnapshotTerminal';

export interface EmptySnapshotReceipt {
  version: number;
  id: string;
  ownerScopeId: string;
  storeIdentity: string;
  table: string;
  protectionVersion: string;
  direction: CloudSyncDirection;
  coveredRevision: number;
  watermark: string;
  lifecycleRevision: number;
  phase: 'started' | 'failed' | 'acknowledged' | 'settled' | 'reviewed';
}

export type EmptySnapshotTerminalOutcome = 'failed' | 'acknowledged' | 'unknown';

interface UnpersistedEmptySnapshotTerminal {
  lease: AccountSessionLease;
  receipt: EmptySnapshotReceipt;
}
interface CloudSyncTerminalReceiptPort {
  context: () => common.Context | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
  readMetadata: (key: string) => CloudMetadataReadResult;
  writeMetadata: (key: string, value: string) => boolean;
  metadataValueMatches: (key: string, value: string) => boolean;
}

/** Retain exact native terminal evidence independently of the account RDB receipt. */
export class CloudSyncTerminalReceipts {
  private readonly port: CloudSyncTerminalReceiptPort;
  private readonly unpersistedTerminals: Map<string, UnpersistedEmptySnapshotTerminal> = new Map();

  constructor(port: CloudSyncTerminalReceiptPort) {
    this.port = port;
  }

  readEmptySnapshotReceipt(
    table: string, lease: AccountSessionLease
  ): EmptySnapshotReceipt | null {
    const stored = this.port.readMetadata(EMPTY_SNAPSHOT_RECEIPT_PREFIX + table);
    if (stored.state === 'absent') { return null; }
    if (stored.state !== 'present' || stored.value === '') {
      throw new Error('unreadable empty snapshot receipt');
    }
    const receipt: EmptySnapshotReceipt = JSON.parse(stored.value) as EmptySnapshotReceipt;
    if (receipt.version !== 1 || receipt.table !== table ||
        receipt.ownerScopeId !== lease.ownerScopeId || receipt.storeIdentity !== lease.storeIdentity ||
        typeof receipt.id !== 'string' || receipt.id === '' ||
        typeof receipt.protectionVersion !== 'string' || receipt.protectionVersion === '' ||
        (receipt.direction !== 'nativeFirst' && receipt.direction !== 'cloudFirst') ||
        !Number.isSafeInteger(receipt.coveredRevision) || receipt.coveredRevision < 0 ||
        !Number.isSafeInteger(receipt.lifecycleRevision) || receipt.lifecycleRevision < 0 ||
        typeof receipt.watermark !== 'string' ||
        (receipt.watermark !== '' && (!Number.isSafeInteger(Number(receipt.watermark)) ||
          Number(receipt.watermark) < 0)) ||
        (receipt.phase !== 'started' && receipt.phase !== 'failed' && receipt.phase !== 'acknowledged' &&
          receipt.phase !== 'settled' && receipt.phase !== 'reviewed')) {
      throw new Error('invalid empty snapshot receipt');
    }
    return receipt;
  }

  private emptySnapshotTerminalProofKey(receipt: EmptySnapshotReceipt): string {
    return receipt.ownerScopeId + ':' + receipt.storeIdentity + ':' + receipt.table;
  }

  readTerminalProof(lease: AccountSessionLease, receipt: EmptySnapshotReceipt):
    EmptySnapshotTerminalOutcome {
    const memory: UnpersistedEmptySnapshotTerminal | undefined =
      this.unpersistedTerminals.get(receipt.table);
    if (memory !== undefined && memory.receipt.id === receipt.id && accountSessionLeaseEquals(memory.lease, lease)) {
      if (memory.receipt.phase === 'acknowledged' || memory.receipt.phase === 'failed') { return memory.receipt.phase; }
    }
    const context: common.Context | null = this.port.context();
    if (context === null) { return 'unknown'; }
    try {
      const prefs = preferences.getPreferencesSync(context, { name: EMPTY_SNAPSHOT_TERMINAL_PREFS });
      const proof = prefs.getSync(this.emptySnapshotTerminalProofKey(receipt), '');
      if (proof === receipt.id + '|' + receipt.direction + '|acknowledged') { return 'acknowledged'; }
      if (proof === receipt.id + '|' + receipt.direction + '|failed' && receipt.direction === 'nativeFirst') {
        return 'failed';
      }
    } catch (_error) {
      hilog.warn(0x0001, 'CloudSync', 'E_EMPTY_SNAPSHOT_TERMINAL_READ_FAILED');
    }
    return 'unknown';
  }

  recordEmptySnapshotTerminal(
    lease: AccountSessionLease, receipt: EmptySnapshotReceipt, outcome: EmptySnapshotTerminalOutcome
  ): boolean {
    if (!this.port.isLeaseCurrent(lease) || outcome === 'unknown') { return false; }
    const proofKey: string = this.emptySnapshotTerminalProofKey(receipt);
    const metadataKey: string = EMPTY_SNAPSHOT_RECEIPT_PREFIX + receipt.table;
    const proof: string = receipt.id + '|' + receipt.direction + '|' + outcome;
    const context: common.Context | null = this.port.context();
    // Use an independent tiny local record before updating RDB. It contains
    // the exact terminal result and operation identity, with no business data.
    if (context !== null) {
      try {
        const prefs = preferences.getPreferencesSync(context, { name: EMPTY_SNAPSHOT_TERMINAL_PREFS });
        prefs.putSync(proofKey, proof);
        prefs.flushSync();
        if (prefs.getSync(proofKey, '') !== proof) { throw new Error('terminal receipt readback failed'); }
      } catch (_error) {
        // The scoped RDB receipt and its readback still decide success.
        hilog.warn(0x0001, 'CloudSync', 'E_EMPTY_SNAPSHOT_TERMINAL_FALLBACK_WRITE_FAILED');
      }
    }
    receipt.phase = outcome;
    const encoded: string = JSON.stringify(receipt);
    const captured: EmptySnapshotReceipt = JSON.parse(encoded) as EmptySnapshotReceipt;
    this.unpersistedTerminals.set(receipt.table, { lease, receipt: captured });
    if (!this.port.writeMetadata(metadataKey, encoded) || !this.port.metadataValueMatches(metadataKey, encoded)) {
      return false;
    }
    this.unpersistedTerminals.delete(receipt.table);
    this.clearEmptySnapshotTerminalProof(receipt, outcome);
    return true;
  }

  private clearEmptySnapshotTerminalProof(receipt: EmptySnapshotReceipt, outcome: EmptySnapshotTerminalOutcome): void {
    const context: common.Context | null = this.port.context();
    if (context === null) { return; }
    const proofKey: string = this.emptySnapshotTerminalProofKey(receipt);
    try {
      const prefs = preferences.getPreferencesSync(context, { name: EMPTY_SNAPSHOT_TERMINAL_PREFS });
      if (prefs.getSync(proofKey, '') === receipt.id + '|' + receipt.direction + '|' + outcome) {
        prefs.deleteSync(proofKey);
        prefs.flushSync();
      }
    } catch (_error) {
      hilog.warn(0x0001, 'CloudSync', 'E_EMPTY_SNAPSHOT_TERMINAL_CLEANUP_FAILED');
    }
  }

  recoverEmptySnapshotTerminal(lease: AccountSessionLease, receipt: EmptySnapshotReceipt): EmptySnapshotReceipt {
    if (receipt.phase !== 'started') {
      // The main write may have committed even if the original readback
      // returned an error. Reopening the exact persisted record settles that proof.
      if (receipt.phase === 'failed') { this.clearEmptySnapshotTerminalProof(receipt, 'failed'); }
      if (receipt.phase === 'acknowledged' || receipt.phase === 'settled') {
        this.clearEmptySnapshotTerminalProof(receipt, 'acknowledged');
      }
      return receipt;
    }
    const outcome: EmptySnapshotTerminalOutcome = this.readTerminalProof(lease, receipt);
    if (outcome === 'unknown') { return receipt; }
    if (!this.recordEmptySnapshotTerminal(lease, receipt, outcome)) {
      // The terminal proof remains available, but settlement requires the
      // exact RDB receipt. Do not turn a write failure into another transfer.
      receipt.phase = 'started';
      return this.readEmptySnapshotReceipt(receipt.table, lease) ?? receipt;
    }
    return receipt;
  }
}
