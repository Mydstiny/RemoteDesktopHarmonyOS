import { describe, it, expect } from '@ohos/hypium';
import { moonlightHostIsOnLink } from '../main/ets/services/MoonlightLanMeteringPolicy';

export default function moonlightLanMeteringPolicyTest() {
  describe('MoonlightLanMeteringPolicy', () => {
    it('same_subnet_ipv4_is_on_link', 0, (): void => {
      expect(moonlightHostIsOnLink('192.168.31.186:47989', [{ address: '192.168.31.140', prefixLength: 24 }])).assertTrue();
      expect(moonlightHostIsOnLink('192.168.31.186', [{ address: '192.168.31.140', prefixLength: 24 }])).assertTrue();
      expect(moonlightHostIsOnLink('192.168.3.93:47989', [{ address: '192.168.31.140', prefixLength: 24 }])).assertFalse();
      expect(moonlightHostIsOnLink('192.168.3.93:47989', [{ address: '192.168.31.140', prefixLength: 16 }])).assertTrue();
    });
    it('names_ipv6_and_odd_prefixes_are_not', 0, (): void => {
      expect(moonlightHostIsOnLink('pc.local:47989', [{ address: '192.168.31.140', prefixLength: 24 }])).assertFalse();
      expect(moonlightHostIsOnLink('[fe80::1]:47989', [{ address: '192.168.31.140', prefixLength: 24 }])).assertFalse();
      expect(moonlightHostIsOnLink('10.0.0.2:47989', [{ address: '192.168.31.140', prefixLength: 0 }])).assertFalse();
      expect(moonlightHostIsOnLink('10.0.0.2:47989', [{ address: '10.0.0.2', prefixLength: 32 }])).assertFalse();
      expect(moonlightHostIsOnLink('', [])).assertFalse();
    });
  });
}
