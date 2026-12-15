import { describe, it, expect } from '@ohos/hypium';
import {
  HostSessionGlobalDefaultsPort,
  HostSessionResolution,
  HostSessionSettingItem,
  HostSessionValue,
  hostSessionDeviceKey,
  hostSessionItemProblem,
  hostSessionMigrationWrite,
  hostSessionSyncedKey,
  parseHostSessionDeviceKey,
  parseHostSessionEnvelope,
  parseHostSessionSyncedKey,
  resolveHostSessionSetting
} from '../main/ets/services/hostsession/HostSessionSettingPolicy';
import { HostSessionSettingCatalog } from '../main/ets/services/hostsession/HostSessionSettingCatalog';
import {
  HostSessionBulkResult,
  HostSessionDevicePort,
  HostSessionOverrideStore,
  HostSessionSyncedEntry,
  HostSessionSyncedPort
} from '../main/ets/services/hostsession/HostSessionOverrideStore';
import { cloudUserSettingIsSyncable } from '../main/ets/services/CloudSyncSettingsPolicy';
import { HOST_SCOPE_DOT_SIZE } from '../main/ets/components/hostsession/HostScopeDot';
import { hostScopeOverrideCountText } from '../main/ets/components/hostsession/HostScopeGroupHeader';
import { HostScopeSummaryEntry, hostScopeSummaryDetail } from '../main/ets/components/hostsession/HostScopeSummarySheet';

/* Compile-only suite (D-025): ohosTest is never run on a device. Fakes stand in for CloudStore and Preferences. */

class FakeSynced implements HostSessionSyncedPort {
  rows: Map<string, string> = new Map<string, string>();

  all(): Record<string, string | number | boolean> {
    const result: Record<string, string | number | boolean> = {};
    this.rows.forEach((value: string, key: string): void => { result[key] = value; });
    return result;
  }

  put(key: string, value: string): boolean {
    if (!cloudUserSettingIsSyncable(key)) { return false; }
    this.rows.set(key, value);
    return true;
  }

  putAll(entries: HostSessionSyncedEntry[]): boolean {
    for (let i = 0; i < entries.length; i++) {
      if (!cloudUserSettingIsSyncable(entries[i].key)) { return false; }
    }
    for (let i = 0; i < entries.length; i++) { this.rows.set(entries[i].key, entries[i].value); }
    return true;
  }
}

class FakeDevice implements HostSessionDevicePort {
  rows: Map<string, string> = new Map<string, string>();

  all(): Record<string, string> {
    const result: Record<string, string> = {};
    this.rows.forEach((value: string, key: string): void => { result[key] = value; });
    return result;
  }

  put(key: string, value: string): boolean {
    this.rows.set(key, value);
    return true;
  }

  remove(keys: string[]): boolean {
    for (let i = 0; i < keys.length; i++) { this.rows.delete(keys[i]); }
    return true;
  }
}

class FakeGlobals implements HostSessionGlobalDefaultsPort {
  values: Map<string, HostSessionValue> = new Map<string, HostSessionValue>();

  read(globalKey: string): HostSessionValue | undefined {
    return this.values.get(globalKey);
  }

  write(globalKey: string, value: HostSessionValue): boolean {
    this.values.set(globalKey, value);
    return true;
  }
}

function audioItem(): HostSessionSettingItem {
  return {
    protocol: 'rdp', key: 'audio', group: 'audio_clipboard', scope: 'synced', valueType: 'bool',
    globalKey: 'rdpAudioEnabled', fallback: true, allowApplyAll: true, labelKey: 'rdp.audio', labelFallback: '声音'
  };
}

function depthItem(): HostSessionSettingItem {
  return {
    protocol: 'rdp', key: 'colorDepth', group: 'quality', scope: 'synced', valueType: 'int',
    globalKey: 'rdpColorDepth', fallback: 32, allowApplyAll: true, labelKey: 'rdp.depth', labelFallback: '色彩深度',
    allowedNumbers: [16, 24, 32]
  };
}

function tlsItem(): HostSessionSettingItem {
  return {
    protocol: 'rdp', key: 'tlsWithoutNla', group: 'security', scope: 'synced', valueType: 'bool',
    globalKey: '', fallback: false, allowApplyAll: false, labelKey: 'rdp.tls', labelFallback: 'TLS 兼容登录'
  };
}

function portraitItem(): HostSessionSettingItem {
  return {
    protocol: 'rdp', key: 'portrait', group: 'display', scope: 'device', valueType: 'bool',
    globalKey: 'rdpPortraitDisplayEnabled', fallback: false, allowApplyAll: true, labelKey: 'rdp.portrait',
    labelFallback: '竖屏'
  };
}

class Harness {
  synced: FakeSynced = new FakeSynced();
  device: FakeDevice = new FakeDevice();
  globals: FakeGlobals = new FakeGlobals();
  owner: string = 'owner-a';
  store: HostSessionOverrideStore;

  constructor() {
    const catalog: HostSessionSettingCatalog = new HostSessionSettingCatalog();
    catalog.register(audioItem());
    catalog.register(depthItem());
    catalog.register(tlsItem());
    catalog.register(portraitItem());
    this.store = HostSessionOverrideStore.create({
      synced: this.synced,
      device: this.device,
      globals: this.globals,
      ownerScopeId: (): string => this.owner,
      now: (): number => 1000,
      catalog: catalog
    });
  }
}

export default function hostSessionSettingsTest() {
  describe('HostSessionSettings', (): void => {
    it('round_trips_keys_for_host_ids_with_separators', 0, (): void => {
      const ids: string[] = ['192.168.1.2', 'a|b', '主机', 'vnc:mac.local'];
      for (let i = 0; i < ids.length; i++) {
        const parsed = parseHostSessionSyncedKey(hostSessionSyncedKey('rdp', ids[i], 'audio'));
        expect(parsed !== null && parsed.hostId === ids[i]).assertTrue();
        const device = parseHostSessionDeviceKey(hostSessionDeviceKey('o.1', 'rdp', ids[i], 'pc', 'audio'));
        expect(device !== null && device.hostId === ids[i] && device.ownerScopeId === 'o.1').assertTrue();
      }
      expect(hostSessionSyncedKey('rdp', 'h', 'a.b')).assertEqual('');
    });

    it('resolves_override_then_global_then_fallback', 0, (): void => {
      const item: HostSessionSettingItem = depthItem();
      const own: HostSessionResolution = resolveHostSessionSetting(item, parseHostSessionEnvelope('{"v":16,"at":1}'), 24);
      expect(own.source).assertEqual('override');
      expect(own.value).assertEqual(16);
      expect(resolveHostSessionSetting(item, null, 24).source).assertEqual('global');
      expect(resolveHostSessionSetting(item, parseHostSessionEnvelope('{"v":15,"at":1}'), undefined).source)
        .assertEqual('fallback');
      expect(resolveHostSessionSetting(item, parseHostSessionEnvelope('{"deleted":true,"at":2}'), 24).overridden)
        .assertFalse();
    });

    it('refuses_apply_all_without_a_global', 0, (): void => {
      const bad: HostSessionSettingItem = tlsItem();
      bad.allowApplyAll = true;
      expect(hostSessionItemProblem(bad)).assertEqual('applyAllWithoutGlobal');
      const h: Harness = new Harness();
      expect(h.store.set('rdp', 'h', 'tlsWithoutNla', 'pc', true)).assertTrue();
      expect(h.store.applyToAll('rdp', 'h', 'tlsWithoutNla', 'pc')).assertFalse();
      expect(h.store.isOverridden('rdp', 'h', 'tlsWithoutNla', 'pc')).assertTrue();
    });

    it('global_change_reaches_only_following_hosts', 0, (): void => {
      const h: Harness = new Harness();
      h.globals.values.set('rdpAudioEnabled', true);
      h.store.set('rdp', 'own', 'audio', 'pc', false);
      h.globals.values.set('rdpAudioEnabled', false);
      h.globals.values.set('rdpAudioEnabled', true);
      const own: HostSessionResolution | null = h.store.resolve('rdp', 'own', 'audio', 'pc');
      const other: HostSessionResolution | null = h.store.resolve('rdp', 'other', 'audio', 'pc');
      expect(own !== null && own.value === false).assertTrue();
      expect(other !== null && other.value === true).assertTrue();
    });

    it('apply_all_clears_only_this_host', 0, (): void => {
      const h: Harness = new Harness();
      h.store.set('rdp', 'a', 'colorDepth', 'pc', 16);
      h.store.set('rdp', 'b', 'colorDepth', 'pc', 24);
      expect(h.store.applyToAll('rdp', 'a', 'colorDepth', 'pc')).assertTrue();
      expect(h.globals.values.get('rdpColorDepth')).assertEqual(16);
      expect(h.store.isOverridden('rdp', 'a', 'colorDepth', 'pc')).assertFalse();
      expect(h.store.isOverridden('rdp', 'b', 'colorDepth', 'pc')).assertTrue();
    });

    it('reset_tombstones_synced_and_deletes_device', 0, (): void => {
      const h: Harness = new Harness();
      h.store.set('rdp', 'h', 'audio', 'pc', false);
      h.store.set('rdp', 'h', 'portrait', 'phone', true);
      h.store.resetAll('rdp', 'h', 'phone');
      expect(h.synced.rows.get(hostSessionSyncedKey('rdp', 'h', 'audio'))).assertEqual('{"deleted":true,"at":1000}');
      expect(h.device.rows.size).assertEqual(0);
    });

    it('isolates_owner_device_scope_and_protocol', 0, (): void => {
      const h: Harness = new Harness();
      h.store.set('rdp', 'h', 'portrait', 'phone', true);
      expect(h.store.isOverridden('rdp', 'h', 'portrait', 'pc')).assertFalse();
      expect(h.store.isOverridden('rustdesk', 'h', 'audio', 'pc')).assertFalse();
      h.owner = 'owner-b';
      expect(h.store.isOverridden('rdp', 'h', 'portrait', 'phone')).assertFalse();
    });

    it('clears_and_copies_hosts', 0, (): void => {
      const h: Harness = new Harness();
      h.store.set('rdp', 'src', 'audio', 'pc', false);
      h.store.set('rdp', 'src', 'tlsWithoutNla', 'pc', true);
      h.store.set('rdp', 'src', 'portrait', 'tablet', true);
      const copied: HostSessionBulkResult = h.store.copyHost('rdp', 'src', 'dst');
      expect(copied.changed).assertEqual(2);
      expect(h.store.isOverridden('rdp', 'dst', 'tlsWithoutNla', 'pc')).assertFalse();
      expect(h.store.isOverridden('rdp', 'dst', 'portrait', 'tablet')).assertTrue();
      const cleared: HostSessionBulkResult = h.store.clearHost('rdp', 'src');
      expect(cleared.failures).assertEqual(0);
      expect(h.store.overriddenKeys('rdp', 'src', 'tablet').length).assertEqual(0);
      expect(h.store.overriddenKeys('rdp', 'dst', 'tablet').length).assertEqual(2);
    });

    it('panel_helpers_word_the_summary', 0, (): void => {
      const entry: HostScopeSummaryEntry = {
        key: 'colorDepth', label: '色彩深度', valueText: '16 位', groupTitle: '画质', canApplyAll: true, local: false
      };
      expect(hostScopeSummaryDetail(entry)).assertEqual('画质 · 16 位');
      entry.groupTitle = '';
      expect(hostScopeSummaryDetail(entry)).assertEqual('16 位');
      expect(HOST_SCOPE_DOT_SIZE).assertEqual(6);
      expect(hostScopeOverrideCountText(3, 0).length > 0).assertTrue();
    });

    it('migrates_once', 0, (): void => {
      expect(hostSessionMigrationWrite(depthItem(), '{"v":24,"at":1}', 16, 2) === null).assertTrue();
      const h: Harness = new Harness();
      expect(h.store.migrateValue('rdp', 'h', 'colorDepth', 'pc', 16)).assertTrue();
      expect(h.store.migrateValue('rdp', 'h', 'colorDepth', 'pc', 24)).assertFalse();
    });
  });
}
