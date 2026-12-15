import { describe, it, expect } from '@ohos/hypium';
import {
  buildMagicPacketBytes,
  buildWakeTargets,
  directedBroadcast,
  expandRelayTemplate,
  ipv4InLanPrefix,
  lanPrefixOf,
  normalizeMacAddress,
  relayCommandForTool,
  relayTemplateIsValid,
  wakeElapsedSeconds,
  wakeLanMatch,
  wakeProbePort,
  wakeProbeShouldContinue,
  WakeTarget,
  WAKE_PROBE_TIMEOUT_MS
} from '../main/ets/services/wol/WakeOnLanPolicy';
import {
  defaultHostWakeConfig,
  HostWakeConfig,
  parseHostWakeConfig,
  readHostWakeConfig,
  serializeHostWakeConfig
} from '../main/ets/model/HostWakeConfig';
import {
  wakeAutoFillUpdates,
  WakeAutoFillUpdate,
  wakeConfigWithDiscoveredMac,
  wakeConfigWithLanPrefix
} from '../main/ets/services/wol/WakeMacAutoFillPolicy';

export default function wakeOnLanPolicyTest() {
  describe('WakeOnLanPolicy', () => {
    it('normalizes_common_mac_spellings', 0, () => {
      expect(normalizeMacAddress('aa:bb:cc:dd:ee:0f')).assertEqual('AA:BB:CC:DD:EE:0F');
      expect(normalizeMacAddress('AA-BB-CC-DD-EE-0F')).assertEqual('AA:BB:CC:DD:EE:0F');
      expect(normalizeMacAddress(' aabb.ccdd.ee0f ')).assertEqual('AA:BB:CC:DD:EE:0F');
      expect(normalizeMacAddress('AABBCCDDEE0F')).assertEqual('AA:BB:CC:DD:EE:0F');
    });

    it('rejects_invalid_and_reserved_macs', 0, () => {
      expect(normalizeMacAddress('')).assertEqual('');
      expect(normalizeMacAddress('AA:BB:CC:DD:EE')).assertEqual('');
      expect(normalizeMacAddress('GG:BB:CC:DD:EE:FF')).assertEqual('');
      expect(normalizeMacAddress('00:00:00:00:00:00')).assertEqual('');
      expect(normalizeMacAddress('ff:ff:ff:ff:ff:ff')).assertEqual('');
    });

    it('builds_a_102_byte_magic_packet', 0, () => {
      const bytes: number[] = buildMagicPacketBytes('01:23:45:67:89:AB');
      expect(bytes.length).assertEqual(102);
      for (let i: number = 0; i < 6; i++) { expect(bytes[i]).assertEqual(0xFF); }
      expect(bytes[6]).assertEqual(0x01);
      expect(bytes[11]).assertEqual(0xAB);
      expect(bytes[96]).assertEqual(0x01);
      expect(bytes[101]).assertEqual(0xAB);
      expect(buildMagicPacketBytes('bad').length).assertEqual(0);
    });

    it('computes_directed_broadcast_and_prefix', 0, () => {
      expect(directedBroadcast('192.168.1.20', 24)).assertEqual('192.168.1.255');
      expect(directedBroadcast('10.0.5.9', 16)).assertEqual('10.0.255.255');
      expect(directedBroadcast('172.16.3.130', 25)).assertEqual('172.16.3.255');
      expect(directedBroadcast('192.168.1.20', 31)).assertEqual('');
      expect(directedBroadcast('fe80::1', 64)).assertEqual('');
      expect(lanPrefixOf('192.168.1.20', 24)).assertEqual('192.168.1.0/24');
      expect(ipv4InLanPrefix('192.168.1.77', '192.168.1.0/24')).assertTrue();
      expect(ipv4InLanPrefix('192.168.2.77', '192.168.1.0/24')).assertFalse();
    });

    it('classifies_lan_match', 0, () => {
      expect(wakeLanMatch('192.168.1.5', '192.168.1.0/24')).assertEqual('same');
      expect(wakeLanMatch('10.1.1.5', '192.168.1.0/24')).assertEqual('different');
      expect(wakeLanMatch('', '192.168.1.0/24')).assertEqual('unknown');
      expect(wakeLanMatch('192.168.1.5', '')).assertEqual('unknown');
    });

    it('orders_and_deduplicates_targets', 0, () => {
      const targets: WakeTarget[] = buildWakeTargets({
        port: 9, localIpv4: '192.168.1.20', localPrefixLength: 24,
        customBroadcast: '192.168.1.255', lastAddress: '192.168.1.50'
      });
      expect(targets.length).assertEqual(3);
      expect(targets[0].address).assertEqual('255.255.255.255');
      expect(targets[1].kind).assertEqual('directed');
      expect(targets[2].kind).assertEqual('lastAddress');
      const publicHost: WakeTarget[] = buildWakeTargets({
        port: 70000, localIpv4: '', localPrefixLength: 0, customBroadcast: '', lastAddress: 'pc.example.com'
      });
      expect(publicHost.length).assertEqual(1);
      expect(publicHost[0].port).assertEqual(9);
    });

    it('picks_probe_ports_and_timing', 0, () => {
      expect(wakeProbePort('rdp', 0)).assertEqual(3389);
      expect(wakeProbePort('vnc', 5901)).assertEqual(5901);
      expect(wakeProbePort('rustdesk', 0)).assertEqual(21118);
      expect(wakeElapsedSeconds(1000, 24500)).assertEqual(23);
      expect(wakeProbeShouldContinue(0, WAKE_PROBE_TIMEOUT_MS - 1)).assertTrue();
      expect(wakeProbeShouldContinue(0, WAKE_PROBE_TIMEOUT_MS)).assertFalse();
    });

    it('keeps_relay_commands_shell_safe', 0, () => {
      expect(relayTemplateIsValid('etherwake -i br-lan {mac}')).assertTrue();
      expect(relayTemplateIsValid('etherwake -i {iface} {mac}')).assertFalse();
      expect(relayTemplateIsValid('etherwake {mac}; rm -rf /')).assertFalse();
      expect(relayTemplateIsValid('etherwake')).assertFalse();
      expect(expandRelayTemplate('etherwake -i br-lan {mac}', 'aa-bb-cc-dd-ee-ff'))
        .assertEqual('etherwake -i br-lan AA:BB:CC:DD:EE:FF');
      expect(expandRelayTemplate('etherwake {mac}; reboot', 'aa-bb-cc-dd-ee-ff')).assertEqual('');
      expect(relayCommandForTool('busybox', 'aabbccddeeff')).assertEqual('busybox ether-wake AA:BB:CC:DD:EE:FF');
      expect(relayCommandForTool('sh', 'aabbccddeeff')).assertEqual('');
    });

    it('reads_wake_config_tolerantly', 0, () => {
      const fallback: HostWakeConfig = readHostWakeConfig(null);
      expect(fallback.enabled).assertFalse();
      expect(fallback.port).assertEqual(defaultHostWakeConfig().port);
      const raw: Record<string, Object> = {
        'enabled': true, 'mac': 'AA:BB:CC:DD:EE:FF', 'port': 7, 'macSource': 'rustdeskLan', 'lanPrefix': '10.0.0.0/8'
      };
      const parsed: HostWakeConfig = readHostWakeConfig(raw);
      expect(parsed.enabled).assertTrue();
      expect(parsed.port).assertEqual(7);
      expect(parsed.macSource).assertEqual('rustdeskLan');
      const badPort: Record<string, Object> = { 'port': 0, 'macSource': 'evil' };
      const repaired: HostWakeConfig = readHostWakeConfig(badPort);
      expect(repaired.port).assertEqual(9);
      expect(repaired.macSource).assertEqual('manual');
    });

    it('serializes_untouched_config_as_empty', 0, () => {
      expect(serializeHostWakeConfig(defaultHostWakeConfig())).assertEqual('');
      const config: HostWakeConfig = defaultHostWakeConfig();
      config.enabled = true;
      config.mac = 'AA:BB:CC:DD:EE:FF';
      const text: string = serializeHostWakeConfig(config);
      expect(parseHostWakeConfig(text).mac).assertEqual('AA:BB:CC:DD:EE:FF');
      expect(parseHostWakeConfig('{broken').enabled).assertFalse();
    });

    it('fills_discovered_mac_without_overwriting_manual', 0, () => {
      const fresh: string = wakeConfigWithDiscoveredMac('', 'aa-bb-cc-dd-ee-ff', '192.168.1.0/24');
      expect(parseHostWakeConfig(fresh).enabled).assertTrue();
      expect(parseHostWakeConfig(fresh).macSource).assertEqual('rustdeskLan');
      expect(parseHostWakeConfig(fresh).lanPrefix).assertEqual('192.168.1.0/24');
      const manual: HostWakeConfig = defaultHostWakeConfig();
      manual.mac = '11:22:33:44:55:66';
      expect(wakeConfigWithDiscoveredMac(serializeHostWakeConfig(manual), 'aabbccddeeff', '')).assertEqual('');
      const off: HostWakeConfig = defaultHostWakeConfig();
      off.macSource = 'rustdeskLan';
      off.mac = '11:22:33:44:55:66';
      const refreshed: string = wakeConfigWithDiscoveredMac(serializeHostWakeConfig(off), 'aabbccddeeff', '');
      expect(parseHostWakeConfig(refreshed).enabled).assertFalse();
      expect(parseHostWakeConfig(refreshed).mac).assertEqual('AA:BB:CC:DD:EE:FF');
      expect(wakeConfigWithDiscoveredMac(fresh, 'aabbccddeeff', '192.168.1.0/24')).assertEqual('');
    });

    it('matches_peers_to_hosts_by_rustdesk_id', 0, () => {
      const updates: WakeAutoFillUpdate[] = wakeAutoFillUpdates(
        [{ hostId: 'h1', rustDeskId: '123 456 789', wakeOnLan: '' }, { hostId: 'h2', rustDeskId: '999', wakeOnLan: '' }],
        [{ peerId: '123456789', mac: 'AABBCCDDEEFF', address: '10.0.0.8' }, { peerId: '555', mac: 'AABBCCDDEE00', address: '' }],
        '10.0.0.0/24');
      expect(updates.length).assertEqual(1);
      expect(updates[0].hostId).assertEqual('h1');
      expect(parseHostWakeConfig(updates[0].wakeOnLan).lanPrefix).assertEqual('10.0.0.0/24');
      expect(wakeConfigWithLanPrefix('', '10.0.0.0/24')).assertEqual('');
      expect(parseHostWakeConfig(wakeConfigWithLanPrefix(updates[0].wakeOnLan, '10.9.0.0/16')).lanPrefix)
        .assertEqual('10.9.0.0/16');
    });
  });
}
