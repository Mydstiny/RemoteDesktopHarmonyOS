import { describe, it, expect } from '@ohos/hypium';
import {
  planSshBackgroundTaskSync,
  SshBackgroundSignalTaskRegistry,
  SshBackgroundTaskSyncPlan,
  SshTerminalBackgroundInfo
} from '../main/ets/services/SshTerminalBackgroundTaskService';

function info(hostId: string, sessionId: number): SshTerminalBackgroundInfo {
  return { hostId: hostId, sessionId: sessionId, hostLabel: hostId, hostAddress: 'user@' + hostId };
}

export default function sshTerminalBackgroundTaskServiceTest(): void {
  describe('SshTerminalBackgroundTaskService', (): void => {
    it('live_sessions_start_once_and_are_held_in_front_too', 0, (): void => {
      const first: SshBackgroundTaskSyncPlan = planSshBackgroundTaskSync(false, [info('a', 1), info('b', 2)], []);
      expect(first.start.length).assertEqual(2);
      expect(first.stop.length).assertEqual(0);
      // Back in front with the same live sessions: nothing is released.
      const again: SshBackgroundTaskSyncPlan =
        planSshBackgroundTaskSync(false, [info('a', 1), info('b', 2)], [info('a', 1), info('b', 2)]);
      expect(again.start.length).assertEqual(0);
      expect(again.stop.length).assertEqual(0);
    });

    it('ended_or_replaced_sessions_stop_and_new_ones_start', 0, (): void => {
      const plan: SshBackgroundTaskSyncPlan =
        planSshBackgroundTaskSync(false, [info('a', 3)], [info('a', 1), info('b', 2)]);
      expect(plan.start.length).assertEqual(1);
      expect(plan.start[0].sessionId).assertEqual(3);
      expect(plan.stop.length).assertEqual(2);
    });

    it('teardown_and_invalid_entries_do_no_lifecycle_work', 0, (): void => {
      const closing: SshBackgroundTaskSyncPlan = planSshBackgroundTaskSync(true, [info('a', 1)], [info('b', 2)]);
      expect(closing.start.length).assertEqual(0);
      expect(closing.stop.length).assertEqual(0);
      const invalid: SshBackgroundTaskSyncPlan =
        planSshBackgroundTaskSync(false, [info(' ', 1), info('a', 0), info(' a ', 5), info('a', 5)], []);
      expect(invalid.start.length).assertEqual(1);
    });

    it('page_signal_registry_should_reset_recycled_session_id_ownership', 0, (): void => {
      const registry: SshBackgroundSignalTaskRegistry =
        new SshBackgroundSignalTaskRegistry();
      registry.track({
        hostId: ' host-a ', sessionId: 17, hostLabel: 'Host A', hostAddress: 'user@a'
      });
      registry.track({
        hostId: 'host-a', sessionId: 17, hostLabel: 'Host A (new)', hostAddress: 'user@a-new'
      });
      expect(registry.size()).assertEqual(1);
      expect(registry.snapshot()[0].hostId).assertEqual('host-a');
      expect(registry.snapshot()[0].hostAddress).assertEqual('user@a-new');
      registry.untrack(info('host-a', 17));
      expect(registry.size()).assertEqual(0);
      registry.track(info('host-b', 4));
      registry.clear();
      expect(registry.size()).assertEqual(0);
      expect(registry.snapshot().length).assertEqual(0);
    });
  });
}
