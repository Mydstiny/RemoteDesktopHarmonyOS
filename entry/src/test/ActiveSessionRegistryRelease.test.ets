import { describe, expect, it } from '@ohos/hypium';
import {
  ACTIVE_SESSION_TERMINATION_STALE_MS,
  ActiveRemoteSessionRecord,
  ActiveRemoteSessionRegistry,
  ActiveRemoteSessionRestoreAdoption,
  ActiveRemoteSessionTermination
} from '../main/ets/services/ActiveRemoteSessionRegistry';
import { RemoteProtocol } from '../main/ets/services/RemoteSessionState';

function releaseRecord(sessionId: number): ActiveRemoteSessionRecord {
  return {
    ownerScopeId: 'scope-release', accountGeneration: 1, sessionId: sessionId,
    hostId: 'host-release', protocol: RemoteProtocol.rdp, hostAddress: '',
    protocolConnected: true, renderAttached: false, restoreNeeded: true,
    latestSurfaceId: '', createdAtMs: 0, updatedAtMs: 0
  };
}

function freshRegistry(): ActiveRemoteSessionRegistry {
  const registry: ActiveRemoteSessionRegistry = new ActiveRemoteSessionRegistry();
  registry.bindScope('scope-release', 1);
  registry.clear('test-reset');
  return registry;
}

export default function activeSessionRegistryReleaseTest(): void {
  describe('ActiveSessionRegistryRelease', (): void => {
    it('failed_teardown_releases_the_slot_for_the_next_connect', 0, (): void => {
      const registry: ActiveRemoteSessionRegistry = freshRegistry();
      expect(registry.setActive(releaseRecord(7))).assertTrue();
      const termination: ActiveRemoteSessionTermination | null =
        registry.beginTermination(releaseRecord(7), null);
      expect(termination !== null).assertTrue();
      expect(registry.setActive(releaseRecord(8))).assertFalse();
      expect(registry.releaseFailedTermination(termination, 'test')).assertTrue();
      expect(registry.getActive() === null).assertTrue();
      expect(registry.setActive(releaseRecord(8))).assertTrue();
      expect(registry.releaseFailedTermination(termination, 'test-again')).assertFalse();
      registry.clear('test-done');
    });

    it('termination_marker_expires_only_after_the_stale_window', 0, (): void => {
      const registry: ActiveRemoteSessionRegistry = freshRegistry();
      expect(registry.setActive(releaseRecord(9))).assertTrue();
      expect(registry.beginTermination(releaseRecord(9), null) !== null).assertTrue();
      const now: number = Date.now();
      expect(registry.releaseStaleTermination(now + 1000)).assertFalse();
      expect(registry.releaseStaleTermination(now + ACTIVE_SESSION_TERMINATION_STALE_MS + 1000))
        .assertTrue();
      expect(registry.getActive() === null).assertTrue();
      expect(registry.releaseStaleTermination(now + 3 * ACTIVE_SESSION_TERMINATION_STALE_MS))
        .assertFalse();
      registry.clear('test-done');
    });

    it('abandoned_restore_adoption_no_longer_fences_the_slot', 0, (): void => {
      const registry: ActiveRemoteSessionRegistry = freshRegistry();
      expect(registry.setActive(releaseRecord(10))).assertTrue();
      const adoption: ActiveRemoteSessionRestoreAdoption | null =
        registry.beginRestoreAdoption(releaseRecord(10));
      expect(adoption !== null).assertTrue();
      expect(registry.isRestoreAdoptionCurrent(adoption)).assertTrue();
      expect(registry.abandonRestoreAdoption(adoption)).assertTrue();
      expect(registry.isRestoreAdoptionCurrent(adoption)).assertFalse();
      expect(registry.abandonRestoreAdoption(adoption)).assertFalse();
      expect(registry.abandonRestoreAdoption(null)).assertFalse();
      registry.clear('test-done');
    });
  });
}
