/**
 * HostSyncMergePolicy — 主机配置与云快照的本地优先合并规则。
 *
 * RemoteHost 没有独立的配置更新时间字段，因此本机写入用观测时间
 * 标记，避免紧跟在本地保存之后到达的旧云快照覆盖当前页面状态。
 */
export function shouldKeepLocalHostConfig(localObservedAt: number, previousSnapshotAt: number): boolean {
  return localObservedAt > previousSnapshotAt;
}

export function shouldKeepDeletedHost(deletedAt: number, previousSnapshotAt: number): boolean {
  return deletedAt > previousSnapshotAt;
}

export function serializedSnapshotChanged(before: string, after: string): boolean {
  return before !== after;
}

export interface HostSyncSnapshotRow {
  values: Object;
  runtimeSecretState: string;
}

function sameSnapshotValue(left: Object | null | undefined, right: Object | null | undefined): boolean {
  if (left === right) { return true; }
  // JSON treats non-finite model numbers like null and omits undefined object fields.
  const normalizedLeft: Object | null | undefined =
    typeof left === 'number' && !Number.isFinite(left as number) ? null : left;
  const normalizedRight: Object | null | undefined =
    typeof right === 'number' && !Number.isFinite(right as number) ? null : right;
  if (normalizedLeft === normalizedRight) { return true; }
  if (normalizedLeft === null || typeof normalizedLeft !== 'object' ||
    normalizedRight === null || typeof normalizedRight !== 'object') { return false; }
  if (Array.isArray(normalizedLeft) || Array.isArray(normalizedRight)) {
    if (!Array.isArray(normalizedLeft) || !Array.isArray(normalizedRight)) { return false; }
    const leftItems: Object[] = normalizedLeft as Object[];
    const rightItems: Object[] = normalizedRight as Object[];
    if (leftItems.length !== rightItems.length) { return false; }
    for (let i: number = 0; i < leftItems.length; i++) {
      if (!sameSnapshotValue(leftItems[i] ?? null, rightItems[i] ?? null)) { return false; }
    }
    return true;
  }
  const leftFields: Record<string, Object | undefined> = normalizedLeft as Record<string, Object | undefined>;
  const rightFields: Record<string, Object | undefined> = normalizedRight as Record<string, Object | undefined>;
  const keys: string[] = Object.keys(leftFields);
  for (let i: number = 0; i < keys.length; i++) {
    const key: string = keys[i];
    if (!sameSnapshotValue(leftFields[key], rightFields[key])) { return false; }
  }
  const nextKeys: string[] = Object.keys(rightFields);
  for (let i: number = 0; i < nextKeys.length; i++) {
    const key: string = nextKeys[i];
    if (rightFields[key] !== undefined && leftFields[key] === undefined) {
      return false;
    }
  }
  return true;
}

export function hostSyncSnapshotRowsChanged(
  previous: Map<string, HostSyncSnapshotRow>, next: Map<string, HostSyncSnapshotRow>): boolean {
  if (previous.size !== next.size) { return true; }
  for (const entry of previous.entries()) {
    const after: HostSyncSnapshotRow | undefined = next.get(entry[0]);
    if (after === undefined || after.runtimeSecretState !== entry[1].runtimeSecretState ||
      !sameSnapshotValue(entry[1].values, after.values)) { return true; }
  }
  return false;
}
