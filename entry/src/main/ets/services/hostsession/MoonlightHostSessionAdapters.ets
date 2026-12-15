/**
 * MoonlightHostSessionAdapters.ets — the Moonlight parts of the override layer that live in existing stores (plan
 * 2026-12-09 §9.4, §9.11, M6).
 *
 * - moonlight-desktop-flip (external): MoonlightDesktopFlipStore keeps PC 画面翻转 per host on this device. It has no
 *   default to change, so it is never applied to all hosts; HostDeletionCascadeService already clears it.
 * - moonlightSettings (global source): the account's Moonlight settings record.
 */
import { common } from '@kit.AbilityKit';
import { MoonlightSettings } from '../../model/MoonlightModels';
import { CloudStore } from '../CloudStore';
import { MoonlightDesktopFlipMode } from '../MoonlightDesktopFlipPolicy';
import { MoonlightDesktopFlipStore } from '../MoonlightDesktopFlipStore';
import { moonlightOwnerScopeFingerprint } from '../MoonlightRuntimeSupport';
import { MoonlightLocalSettingsResult, MoonlightSettingsLocalService } from '../MoonlightSettingsLocalService';
import {
  HostSessionGlobalFieldReader, HostSessionGlobalSource, registerHostSessionGlobalSource
} from './HostSessionGlobalDefaults';
import {
  HOST_SESSION_GLOBAL_SOURCE_MOONLIGHT,
  HostSessionExternalAdapter,
  HostSessionHostRef,
  HostSessionSettingCatalog,
  MOONLIGHT_ADAPTER_DESKTOP_FLIP
} from './HostSessionSettingCatalog';
import { HostSessionProtocol, HostSessionValue } from './HostSessionSettingPolicy';
import { moonlightSettingsFieldValue, moonlightSettingsWithField } from './MoonlightHostSessionLayer';

const MOONLIGHT_ONLY: HostSessionProtocol[] = ['moonlight'];

class MoonlightFlipAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = MOONLIGHT_ONLY;
  private readonly context: common.Context;
  private readonly store: MoonlightDesktopFlipStore = new MoonlightDesktopFlipStore();

  constructor(context: common.Context) {
    this.context = context;
  }

  private mode(ref: HostSessionHostRef): MoonlightDesktopFlipMode {
    return this.store.load(this.context, moonlightOwnerScopeFingerprint(ref.ownerScopeId), ref.hostId);
  }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean { return this.mode(ref) !== 'reset'; }

  read(ref: HostSessionHostRef, _itemKey: string): HostSessionValue | undefined { return this.mode(ref); }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    return this.store.clear(this.context, moonlightOwnerScopeFingerprint(ref.ownerScopeId), ref.hostId);
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

/** One loaded settings record. */
class MoonlightSettingsReader implements HostSessionGlobalFieldReader {
  private readonly settings: MoonlightSettings | null;

  constructor(settings: MoonlightSettings | null) {
    this.settings = settings;
  }

  read(field: string): HostSessionValue | undefined {
    return this.settings === null ? undefined : moonlightSettingsFieldValue(this.settings, field);
  }
}

class MoonlightSettingsSource implements HostSessionGlobalSource {
  private service(): MoonlightSettingsLocalService {
    return new MoonlightSettingsLocalService(CloudStore.getInstance());
  }

  read(field: string): HostSessionValue | undefined { return this.snapshot().read(field); }

  snapshot(): HostSessionGlobalFieldReader {
    const loaded: MoonlightLocalSettingsResult = this.service().load();
    return new MoonlightSettingsReader(loaded.ok ? loaded.settings : null);
  }

  write(field: string, value: HostSessionValue): boolean {
    const service: MoonlightSettingsLocalService = this.service();
    const loaded: MoonlightLocalSettingsResult = service.load();
    if (!loaded.ok) { return false; }
    const next: MoonlightSettings | null = moonlightSettingsWithField(loaded.settings, field, value);
    if (next === null) { return false; }
    const saved: MoonlightLocalSettingsResult = service.save(next, Date.now());
    return saved.ok || saved.localCommitted;
  }
}

/** Registers the Moonlight adapter and global source (HostSessionOverrideRuntime, once per process). */
export function registerMoonlightHostSessionAdapters(context: common.Context, catalog: HostSessionSettingCatalog): void {
  catalog.registerExternal(MOONLIGHT_ADAPTER_DESKTOP_FLIP, new MoonlightFlipAdapter(context));
  registerHostSessionGlobalSource(HOST_SESSION_GLOBAL_SOURCE_MOONLIGHT, new MoonlightSettingsSource());
}
