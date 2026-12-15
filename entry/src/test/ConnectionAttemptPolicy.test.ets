import { describe, it, expect } from '@ohos/hypium';
import {
  allocateConnectionAttemptGeneration,
  ConnectionAttemptLivenessSnapshot,
  nextConnectionAttemptGeneration,
  shouldBeginConnectionAttempt,
  shouldApplyConnectionAttempt,
  shouldReconcileOrphanConnectionAttempt
} from '../main/ets/services/ConnectionAttemptPolicy';

function idleSnapshot(hostId: string): ConnectionAttemptLivenessSnapshot {
  return {
    activeHostId: hostId,
    asyncPrepActive: false,
    remoteHostSheetActiveOrClosing: false,
    pendingSheetOpenTimerActive: false,
    pendingAttemptTransitionActive: false,
    activeRdpCertificateProbe: false,
    queuedProtocolPreflight: false,
    activeHeadlessPreflight: false
  };
}

export default function connectionAttemptPolicyTest(): void {
  describe('ConnectionAttemptPolicy', (): void => {
    it('blocks_a_second_connection_while_one_host_is_pending', 0, (): void => {
      expect(shouldBeginConnectionAttempt('')).assertTrue();
      expect(shouldBeginConnectionAttempt('host-a')).assertFalse();
    });

    it('accepts_only_the_current_host_and_generation', 0, (): void => {
      expect(nextConnectionAttemptGeneration(0)).assertEqual(1);
      expect(shouldApplyConnectionAttempt(4, 4, 'host-a', 'host-a')).assertTrue();
      expect(shouldApplyConnectionAttempt(4, 3, 'host-a', 'host-a')).assertFalse();
      expect(shouldApplyConnectionAttempt(4, 4, 'host-a', 'host-b')).assertFalse();
    });

    it('does_not_reuse_attempt_tokens_across_component_instances', 0, (): void => {
      const first: number = allocateConnectionAttemptGeneration();
      const second: number = allocateConnectionAttemptGeneration();
      expect(first > 0).assertTrue();
      expect(second > 0).assertTrue();
      expect(second === first).assertFalse();
    });

    it('reconciles_orphan_connection_lock_only_when_every_owner_is_inactive', 0, (): void => {
      expect(shouldReconcileOrphanConnectionAttempt(idleSnapshot(''))).assertFalse();
      expect(shouldReconcileOrphanConnectionAttempt(idleSnapshot('   '))).assertFalse();
      expect(shouldReconcileOrphanConnectionAttempt(idleSnapshot('host-a'))).assertTrue();

      const asyncPrep: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      asyncPrep.asyncPrepActive = true;
      expect(shouldReconcileOrphanConnectionAttempt(asyncPrep)).assertFalse();

      const sheetActive: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      sheetActive.remoteHostSheetActiveOrClosing = true;
      expect(shouldReconcileOrphanConnectionAttempt(sheetActive)).assertFalse();

      const pendingTimer: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      pendingTimer.pendingSheetOpenTimerActive = true;
      expect(shouldReconcileOrphanConnectionAttempt(pendingTimer)).assertFalse();

      const pendingTransition: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      pendingTransition.pendingAttemptTransitionActive = true;
      expect(shouldReconcileOrphanConnectionAttempt(pendingTransition)).assertFalse();

      const rdpProbe: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      rdpProbe.activeRdpCertificateProbe = true;
      expect(shouldReconcileOrphanConnectionAttempt(rdpProbe)).assertFalse();

      const queuedPreflight: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      queuedPreflight.queuedProtocolPreflight = true;
      expect(shouldReconcileOrphanConnectionAttempt(queuedPreflight)).assertFalse();

      const headless: ConnectionAttemptLivenessSnapshot = idleSnapshot('host-a');
      headless.activeHeadlessPreflight = true;
      expect(shouldReconcileOrphanConnectionAttempt(headless)).assertFalse();
    });
  });
}
