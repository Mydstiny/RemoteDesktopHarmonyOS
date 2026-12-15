import { relationalStore } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { rdbInsertSucceeded, rdbSingleRowAffected } from './CloudStoreMutationPolicy';
import { isRustDeskTunnelHostId } from './rustdesktunnel/RustDeskTunnelRoutePolicy';

export class ExtensionRepo {
  static recordId(table: string, id: string): string {
    return table + ':' + id;
  }

  private static predicates(table: string, id: string): relationalStore.RdbPredicates {
    const predicates = new relationalStore.RdbPredicates('localextensions');
    predicates.equalTo('id', ExtensionRepo.recordId(table, id));
    return predicates;
  }

  static save(store: relationalStore.RdbStore | null, table: string, id: string,
    values: Record<string, string>): boolean {
    if (store === null || id === '' || isRustDeskTunnelHostId(id)) { return false; }
    try {
      const bucket: relationalStore.ValuesBucket = {
        id: ExtensionRepo.recordId(table, id),
        tablename: table,
        recordid: id,
        payload: JSON.stringify(values),
        updatedat: Date.now()
      };
      return rdbInsertSucceeded(store.insertSync('localextensions', bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
    } catch (_error) {
      hilog.error(0x0001, 'ExtensionRepo', 'Local extension could not be saved');
      return false;
    }
  }

  static load(store: relationalStore.RdbStore | null, table: string, id: string): Record<string, string> {
    const result: Record<string, string> = {};
    if (store === null || id === '') { return result; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = store.querySync(ExtensionRepo.predicates(table, id));
      if (rows.goToNextRow()) {
        const index: number = rows.getColumnIndex('payload');
        const payload: string = index >= 0 ? rows.getString(index) : '';
        if (payload !== '') {
          const parsed = JSON.parse(payload) as Record<string, string>;
          const keys: string[] = Object.keys(parsed);
          for (let i = 0; i < keys.length; i++) { result[keys[i]] = parsed[keys[i]]; }
        }
      }
    } catch (_error) {
      hilog.warn(0x0001, 'ExtensionRepo', 'Local extension could not be read');
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return result;
  }

  static remove(store: relationalStore.RdbStore | null, table: string, id: string, requireMatch: boolean): boolean {
    if (store === null || id === '') { return false; }
    try {
      const removed: number = store.deleteSync(ExtensionRepo.predicates(table, id));
      return requireMatch ? rdbSingleRowAffected(removed) : removed >= 0;
    } catch (_error) {
      hilog.warn(0x0001, 'ExtensionRepo', 'Local extension could not be removed');
      return false;
    }
  }
}
