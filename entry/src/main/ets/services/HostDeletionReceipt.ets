import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { AccountSessionLease } from './AccountScopePolicy';
import { rdbInsertSucceeded } from './CloudStoreMutationPolicy';

const TABLE: string = 'localmetadata';
const PREFIX: string = 'ssh_log_delete_committed_v1:';

export interface SshLogDeletionReceipt {
  id: string;
  hostId: string;
  owner: string;
  store: string;
  deletedAt: number;
}

/** The caller owns the transaction which removes the host row. */
export function writeSshLogDeletion(db: relationalStore.RdbStore, lease: AccountSessionLease | null,
  hostId: string, deletedAt: number): boolean {
  if (lease === null || hostId.trim() === '' || !Number.isSafeInteger(deletedAt) || deletedAt <= 0) { return false; }
  const receipt: SshLogDeletionReceipt = {
    id: util.generateRandomUUID(), hostId, owner: lease.ownerScopeId, store: lease.storeIdentity, deletedAt
  };
  return rdbInsertSucceeded(db.insertSync(TABLE, {
    key: PREFIX + receipt.id, value: JSON.stringify(receipt), updatedat: deletedAt
  }));
}

export function readSshLogDeletions(db: relationalStore.RdbStore,
  lease: AccountSessionLease): SshLogDeletionReceipt[] {
  const query = new relationalStore.RdbPredicates(TABLE);
  query.beginsWith('key', PREFIX);
  const rows = db.querySync(query, ['key', 'value']);
  const result: SshLogDeletionReceipt[] = [];
  try {
    while (rows.goToNextRow()) {
      const receipt = JSON.parse(rows.getString(1)) as SshLogDeletionReceipt;
      if (receipt === null || typeof receipt.id !== 'string' || receipt.id === '' ||
        rows.getString(0) !== PREFIX + receipt.id || typeof receipt.hostId !== 'string' ||
        receipt.hostId.trim() === '' || !Number.isSafeInteger(receipt.deletedAt) || receipt.deletedAt <= 0) {
        throw new Error('Invalid host deletion receipt');
      }
      if (receipt.owner === lease.ownerScopeId && receipt.store === lease.storeIdentity) { result.push(receipt); }
    }
  } finally { rows.close(); }
  return result;
}

export function acknowledgeSshLogDeletion(db: relationalStore.RdbStore, lease: AccountSessionLease,
  receipt: SshLogDeletionReceipt): boolean {
  if (receipt.owner !== lease.ownerScopeId || receipt.store !== lease.storeIdentity) { return false; }
  const query = new relationalStore.RdbPredicates(TABLE);
  query.equalTo('key', PREFIX + receipt.id);
  query.equalTo('value', JSON.stringify(receipt));
  return db.deleteSync(query) === 1;
}
