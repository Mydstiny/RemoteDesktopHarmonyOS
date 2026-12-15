import { describe, it, expect } from '@ohos/hypium';
import {
  HostSyncSnapshotRow,
  hostSyncSnapshotRowsChanged,
  serializedSnapshotChanged,
  shouldKeepDeletedHost,
  shouldKeepLocalHostConfig
} from '../main/ets/services/HostSyncMergePolicy';

interface TestConnectionValues {
  label: string;
  lastLatency: number;
}

interface TestDisplaySize {
  width: number;
  height: number;
}

interface TestDisplayValues {
  displayConfig: TestDisplaySize;
  lastLatency: number | null;
  optionalLabel?: string;
}

interface TestRelayAccount {
  displayName: string;
}

interface TestRelayValues {
  accounts: TestRelayAccount[];
}

function snapshotRow(values: Object, runtimeSecretState: string = ''): HostSyncSnapshotRow {
  return { values, runtimeSecretState };
}

function relayValues(firstName: string, secondName: string): TestRelayValues {
  const first: TestRelayAccount = { displayName: firstName };
  const second: TestRelayAccount = { displayName: secondName };
  return { accounts: [first, second] };
}

export default function hostSyncMergePolicyTest(): void {
  describe('HostSyncMergePolicy', (): void => {
    it('keeps_local_host_config_after_local_write', 0, (): void => {
      expect(shouldKeepLocalHostConfig(200, 100)).assertTrue();
      expect(shouldKeepLocalHostConfig(100, 200)).assertFalse();
    });

    it('keeps_local_delete_from_old_cloud_snapshot', 0, (): void => {
      expect(shouldKeepDeletedHost(300, 200)).assertTrue();
      expect(shouldKeepDeletedHost(200, 300)).assertFalse();
    });

    it('compares_visible_rows_by_id_and_ignores_map_iteration_order', 0, (): void => {
      const before: Map<string, HostSyncSnapshotRow> = new Map();
      const next: Map<string, HostSyncSnapshotRow> = new Map();
      const first: TestConnectionValues = { label: 'A', lastLatency: 10 };
      const reorderedFirst: TestConnectionValues = { lastLatency: 10, label: 'A' };
      const second: TestConnectionValues = { label: 'B', lastLatency: 20 };
      before.set('host-a', snapshotRow(first, 'stored'));
      before.set('host-b', snapshotRow(second));
      next.set('host-b', snapshotRow(second));
      next.set('host-a', snapshotRow(reorderedFirst, 'stored'));
      expect(hostSyncSnapshotRowsChanged(before, next)).assertFalse();
      next.set('host-a', snapshotRow(first, 'locked'));
      expect(hostSyncSnapshotRowsChanged(before, next)).assertTrue();
      next.delete('host-a');
      expect(hostSyncSnapshotRowsChanged(before, next)).assertTrue();
    });

    it('detects_nested_display_and_relay_account_edits', 0, (): void => {
      const before: Map<string, HostSyncSnapshotRow> = new Map();
      const next: Map<string, HostSyncSnapshotRow> = new Map();
      const originalSize: TestDisplaySize = { width: 1920, height: 1080 };
      const newSize: TestDisplaySize = { width: 1280, height: 720 };
      const original: TestDisplayValues = { displayConfig: originalSize, lastLatency: Number.NaN,
        optionalLabel: undefined };
      const same: TestDisplayValues = { displayConfig: originalSize, lastLatency: null };
      const resized: TestDisplayValues = { displayConfig: newSize, lastLatency: null };
      before.set('render-host', snapshotRow(original));
      before.set('relay', snapshotRow(relayValues('A', 'B')));
      next.set('render-host', snapshotRow(same));
      next.set('relay', snapshotRow(relayValues('A', 'B')));
      expect(hostSyncSnapshotRowsChanged(before, next)).assertFalse();
      next.set('relay', snapshotRow(relayValues('B', 'A')));
      expect(hostSyncSnapshotRowsChanged(before, next)).assertTrue();
      next.set('relay', snapshotRow(relayValues('A', 'B')));
      next.set('render-host', snapshotRow(resized));
      expect(hostSyncSnapshotRowsChanged(before, next)).assertTrue();
    });

    it('notifies_only_when_the_visible_snapshot_really_changes', 0, (): void => {
      expect(serializedSnapshotChanged('same', 'same')).assertFalse();
      expect(serializedSnapshotChanged('before', 'after')).assertTrue();
    });
  });
}
