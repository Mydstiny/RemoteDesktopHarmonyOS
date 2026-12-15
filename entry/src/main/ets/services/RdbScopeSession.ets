import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { AccountScopeToken, AccountSessionLease, accountSessionLease, accountSessionLeaseEquals } from './AccountScopePolicy';

/** The same physical handle and account must own every read in a logical snapshot. */
export interface ScopedRdbRead {
  store: relationalStore.RdbStore;
  ownerScopeId: string;
  requireCurrent: () => void;
}

/** Opens scoped physical stores and issues a new lease identity for every admitted handle. */
export class RdbScopeSession {
  private storeInstanceSequence: number = 0;

  openStore(context: common.Context, storeIdentity: string): Promise<relationalStore.RdbStore> {
    const config: relationalStore.StoreConfig = {
      name: storeIdentity,
      securityLevel: relationalStore.SecurityLevel.S1,
      // Explicit cloud-first admission owns dirty-data cleanup for selected tables.
      autoCleanDirtyData: false
    };
    return relationalStore.getRdbStore(context, config);
  }

  nextLease(token: AccountScopeToken): AccountSessionLease {
    this.storeInstanceSequence++;
    return accountSessionLease(token, this.storeInstanceSequence);
  }

  leaseIsCurrent(store: relationalStore.RdbStore | null, current: AccountSessionLease | null,
    expected: AccountSessionLease): boolean {
    return store !== null && accountSessionLeaseEquals(current, expected);
  }

  closeStore(store: relationalStore.RdbStore): Promise<void> {
    return store.close();
  }
}
