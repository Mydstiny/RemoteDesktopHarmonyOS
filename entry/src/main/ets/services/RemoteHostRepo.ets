import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RemoteHost } from '../model/RemoteHost';
import { AccountSessionLease } from './AccountScopePolicy';
import { DataCrypto } from './DataCrypto';
import { ScopedRdbRead } from './RdbScopeSession';
import { lanHostUsesLocalOnlyStorage, remoteHostEndpointIsDevicePrivateForTransfer } from './LanHostAddressPolicy';
import { rustDeskRelayIdFingerprint } from './RustDeskRelaySavePolicy';

export interface HostsSnapshotLoadResult {
  ok: boolean;
  hosts: RemoteHost[];
}

interface RemoteHostRepoPorts {
  store: () => relationalStore.RdbStore | null;
  lease: () => AccountSessionLease | null;
  isLeaseCurrent: (lease: AccountSessionLease) => boolean;
  rowIsCloudDeleted: (rows: relationalStore.ResultSet, deletedIndex: number) => boolean;
  decodeHost: (rows: relationalStore.ResultSet, decrypt: boolean, scope: ScopedRdbRead) => RemoteHost;
  mergeHostExtension: (host: RemoteHost, scope: ScopedRdbRead) => RemoteHost;
}

export class RemoteHostRepo {
  private readonly io: RemoteHostRepoPorts;

  constructor(io: RemoteHostRepoPorts) {
    this.io = io;
  }

  loadSnapshot(decrypt: boolean): HostsSnapshotLoadResult {
    const store: relationalStore.RdbStore | null = this.io.store();
    const lease: AccountSessionLease | null = this.io.lease();
    if (store === null || lease === null) { return { ok: false, hosts: [] }; }
    const isCurrent = (): boolean => this.io.store() === store && this.io.isLeaseCurrent(lease);
    if (!isCurrent()) { return { ok: false, hosts: [] }; }
    const requireCurrent = (): void => {
      if (!isCurrent()) { throw new Error('host snapshot lease expired'); }
    };
    const scope: ScopedRdbRead = { store, ownerScopeId: lease.ownerScopeId.trim(), requireCurrent };
    const hosts: RemoteHost[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('userid', scope.ownerScopeId);
      predicates.orderByDesc('sortorder');
      rows = store.querySync(predicates);
      requireCurrent();
      const rowCount: number = rows.rowCount;
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      hilog.info(0x0001, 'CloudSync',
        'loadAllHostsInternal: rowCount=' + rowCount.toString() + ' dfIdx=' + deletedIndex.toString());
      let skipped: number = 0;
      while (rows.goToNextRow()) {
        requireCurrent();
        if (this.io.rowIsCloudDeleted(rows, deletedIndex)) {
          skipped++;
          continue;
        }
        try {
          const host: RemoteHost = this.io.decodeHost(rows, decrypt, scope);
          requireCurrent();
          if (decrypt && (lanHostUsesLocalOnlyStorage(host) ||
            remoteHostEndpointIsDevicePrivateForTransfer(host.protocol, host.host, host.proxyHost))) {
            skipped++;
            hilog.warn(0x0001, 'CloudSync',
              'device-private host quarantined from remotehosts hostId=' + rustDeskRelayIdFingerprint(host.id));
            continue;
          }
          hosts.push(this.io.mergeHostExtension(host, scope));
          requireCurrent();
        } catch (rowError) {
          requireCurrent();
          const id: string = rows.getString(rows.getColumnIndex('id'));
          hilog.error(0x0001, 'CloudSync',
            'loadAllHostsInternal: rowToHost 失败 id=' + id + ' err=' + DataCrypto.errDetail(rowError));
        }
      }
      hilog.info(0x0001, 'CloudSync',
        'loadAllHostsInternal: result=' + hosts.length.toString() +
        ' loaded=' + hosts.length.toString() + ' skipped=' + skipped.toString());
    } catch (error) {
      hilog.error(0x0001, 'CloudSync', 'loadAllHosts 失败: ' + DataCrypto.errDetail(error));
      return { ok: false, hosts: [] };
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return isCurrent() ? { ok: true, hosts } : { ok: false, hosts: [] };
  }
}
