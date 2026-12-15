import { describe, expect, it } from '@ohos/hypium';
import {
  rustDeskRelayHealthAddress,
  rustDeskRelayHealthFamilies,
  rustDeskRelayHealthPort,
  rustDeskRelayTcpEndpointInputMessage
} from '../main/ets/services/RustDeskRelayHealthPolicy';
import { rustDeskRelayKeyVerdict, rustDeskRelayKeyVerdictMessage } from '../main/ets/services/RustDeskRelayKeyVerificationPolicy';
import { parseRustDeskTransportEndpoint, rustDeskTransportHost, rustDeskTransportAuthority } from '../main/ets/services/RustDeskTransportEndpointPolicy';

export default function rustDeskRelayHealthPolicyTest(): void {
  describe('RustDeskRelayHealthPolicy', (): void => {
    it('preserves_websocket_paths_and_uses_the_URL_port', 0, (): void => {
      const endpoint = parseRustDeskTransportEndpoint('WSS://RELAY.example:8443/Ws/ID', 21116);
      expect(endpoint.ok).assertTrue();
      expect(endpoint.endpoint.port).assertEqual(8443);
      expect(rustDeskTransportHost(endpoint)).assertEqual('wss://relay.example:8443/Ws/ID');
      expect(rustDeskTransportAuthority(parseRustDeskTransportEndpoint('wss://relay.example', 21116)))
        .assertEqual('wss://relay.example:443/');
      expect(rustDeskTransportHost(parseRustDeskTransportEndpoint('ws://[2001:db8::1]/relay', 21117)))
        .assertEqual('ws://[2001:db8::1]:80/relay');
    });
    it('rejects_ambiguous_or_credential_bearing_websocket_endpoints', 0, (): void => {
      const invalid: string[] = ['wss://name:password@relay.example/ws', 'wss://relay.example/ws?token=secret',
        'wss://relay.example/ws#part', 'wss://relay.example:0/ws', 'wss://relay.example/a b',
        'wss://relay.example/%zz', 'https://relay.example/ws', 'wss://[fe80::1%en0]/ws'];
      for (const value of invalid) { expect(parseRustDeskTransportEndpoint(value, 21116).ok).assertFalse(); }
    });
    it('explains_websocket_and_api_addresses_without_rewriting_them', 0, (): void => {
      expect(rustDeskRelayTcpEndpointInputMessage('wss://relay.example/ws/id')).assertEqual('');
      expect(rustDeskRelayTcpEndpointInputMessage('https://api.example').indexOf('API') >= 0).assertTrue();
      expect(rustDeskRelayTcpEndpointInputMessage('[2001:db8::1]:21116')).assertEqual('');
    });

    it('never_treats_a_generic_refusal_or_seat_limit_as_a_verified_key', 0, (): void => {
      expect(rustDeskRelayKeyVerdict(2, 9)).assertEqual('server_refused');
      expect(rustDeskRelayKeyVerdict(2, 7)).assertEqual('rejected');
      expect(rustDeskRelayKeyVerdictMessage('server_refused', false).indexOf('尚未验证') >= 0).assertTrue();
      expect(rustDeskRelayKeyVerdictMessage('license_overuse', false).indexOf('Key 正确')).assertEqual(-1);
    });
    it('tries both families for a DNS hostname', 0, (): void => {
      expect(rustDeskRelayHealthFamilies('relay.example.com')).assertDeepEquals([2, 1]);
      expect(rustDeskRelayHealthFamilies('RELAY.EXAMPLE.COM.')).assertDeepEquals([2, 1]);
    });

    it('keeps the family of an IPv4 or IPv6 literal', 0, (): void => {
      expect(rustDeskRelayHealthFamilies('192.0.2.20')).assertDeepEquals([1]);
      expect(rustDeskRelayHealthFamilies('2001:db8::20')).assertDeepEquals([2]);
    });

    it('connects to an unbracketed IPv6 literal and keeps hostnames unchanged', 0, (): void => {
      expect(rustDeskRelayHealthAddress('[2001:db8::20]')).assertEqual('2001:db8::20');
      expect(rustDeskRelayHealthAddress('2001:db8::20')).assertEqual('2001:db8::20');
      expect(rustDeskRelayHealthAddress('192.0.2.20')).assertEqual('192.0.2.20');
      expect(rustDeskRelayHealthAddress('relay.example.com')).assertEqual('relay.example.com');
    });

    it('falls back to both families for invalid imported data', 0, (): void => {
      expect(rustDeskRelayHealthFamilies('https://relay.example.com/path'))
        .assertDeepEquals([2, 1]);
    });

    it('keeps an embedded relay authority port for legacy rows', 0, (): void => {
      expect(rustDeskRelayHealthAddress('hbbr.example.com:21119'))
        .assertEqual('hbbr.example.com');
      expect(rustDeskRelayHealthPort('hbbr.example.com:21119', 21117)).assertEqual(21119);
      expect(rustDeskRelayHealthPort('', 21117)).assertEqual(21117);
    });
  });
}
