import { describe, it, expect } from '@ohos/hypium';
import {
  HostHealthVerdict,
  hostHealthAction,
  isHostHealthStale,
  rdpProbeHealth,
  sshProbeHealth,
  vncProbeHealth
} from '../main/ets/services/HostHealthPolicy';

export default function hostHealthPolicyTest() {
  describe('HostHealthPolicy', () => {
    it('maps_probe_stages_to_plain_states', 0, () => {
      const dns: HostHealthVerdict = rdpProbeHealth({
        ok: false, errorCode: -11, rootTrusted: false, hostMismatch: false,
        fingerprintSha256: '', savedFingerprintSha256: ''
      });
      expect(dns.status).assertEqual('route_unavailable');
      const changed: HostHealthVerdict = sshProbeHealth({
        ok: true, errorCode: 0, errorMessage: '', fingerprintSha256: 'SHA256:a', savedFingerprintSha256: 'SHA256:b'
      });
      expect(changed.code).assertEqual('E-HOSTKEY-CHANGED');
      expect(hostHealthAction(changed, 'ssh')).assertEqual('review_fingerprint');
      const timeout: HostHealthVerdict = vncProbeHealth({
        ok: false, errorCategory: 'connect_timeout', rootTrusted: false, hostMismatch: false,
        fingerprintSha256: '', savedFingerprintSha256: ''
      });
      expect(timeout.status).assertEqual('timeout');
    });

    it('marks_old_results_stale', 0, () => {
      expect(isHostHealthStale(1000, 1000 + 2 * 3600000)).assertTrue();
    });
  });
}
