/**
 * SharedHostSessionAdapters.ets — the cross-protocol parts of the override layer that live in existing stores
 * (plan 2026-12-09 §9.4, §9.12, M7).
 *
 * External adapters (behaviour of the stores is unchanged; their own cleanup and duplication stay theirs):
 * - shared-keyboard-layout: RemoteHostKeyboardBindingStore; own once the host's keyboard type is confirmed.
 * - shared-window-chrome: SessionWindowChromeModeStore; its default is set in 设置 › 会话工具栏.
 * - shared-window-restore: SessionWindowRestoreStore; own once it is fixed on 总是恢复 / 不恢复. Resetting asks again and
 *   keeps the remembered frame.
 * The first three are summary-only (never counted, reset one by one) and name a VNC host as its session does (`vnc:<id>`), so both id forms are read and reset.
 *
 * Global sources:
 * - keyboardPrefs: RemoteKeyboardSettingsService (one versioned record, published to AppStorage by the service).
 */
import { common } from '@kit.AbilityKit';
import { decodeRemoteCustomShortcuts, encodeRemoteCustomShortcuts, RemoteCustomShortcut } from '../RemoteCustomShortcutPolicy';
import { RemoteHostKeyboardBinding, RemoteHostKeyboardBindingStore } from '../RemoteHostKeyboardBindingStore';
import { normalizeRemoteShortcutPlatform, RemoteKeyboardPreferences } from '../RemoteKeyboardSettingsPolicy';
import { RemoteKeyboardSettingsService } from '../RemoteKeyboardSettingsService';
import { defaultRemoteKeyboardBehavior, normalizeRemoteKeyboardInputIntent, RemoteKeyboardBehavior } from '../RemoteTextInputPolicy';
import { SessionWindowChromeMode, sessionWindowChromeSummary } from '../SessionWindowChromeMode';
import { SessionWindowChromeModeStore } from '../SessionWindowChromeModeStore';
import { SessionWindowRestoreState, setSessionWindowRestoreMode } from '../SessionWindowRestorePolicy';
import { SessionWindowRestoreStore } from '../SessionWindowRestoreStore';
import { HostSessionGlobalSource, registerHostSessionGlobalSource } from './HostSessionGlobalDefaults';
import {
  HOST_SESSION_GLOBAL_SOURCE_KEYBOARD,
  HostSessionExternalAdapter,
  HostSessionHostRef,
  HostSessionSettingCatalog,
  SHARED_ADAPTER_KEYBOARD_LAYOUT,
  SHARED_ADAPTER_WINDOW_CHROME,
  SHARED_ADAPTER_WINDOW_RESTORE
} from './HostSessionSettingCatalog';
import { HostSessionProtocol, HostSessionValue, hostSessionHostIdForms } from './HostSessionSettingPolicy';

const SESSION_PROTOCOLS: HostSessionProtocol[] = ['rdp', 'rustdesk', 'vnc', 'moonlight'];

function idForms(ref: HostSessionHostRef): string[] {
  return hostSessionHostIdForms(ref.protocol, ref.hostId);
}

class KeyboardLayoutAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = SESSION_PROTOCOLS;
  private readonly context: common.Context;
  private readonly store: RemoteHostKeyboardBindingStore = new RemoteHostKeyboardBindingStore();

  constructor(context: common.Context) { this.context = context; }

  private bound(ref: HostSessionHostRef): string {
    const forms: string[] = idForms(ref);
    for (let i = 0; i < forms.length; i++) {
      const binding: RemoteHostKeyboardBinding =
        this.store.read(this.context, { owner: ref.ownerScopeId, hostId: forms[i], protocol: ref.protocol });
      if (binding.ok && binding.bound && binding.choice !== null) { return binding.choice; }
    }
    return '';
  }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean { return this.bound(ref) !== ''; }

  read(ref: HostSessionHostRef, _itemKey: string): HostSessionValue | undefined { return this.bound(ref); }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    return idForms(ref).map((id: string): boolean =>
      this.store.clearHost(this.context, ref.ownerScopeId, id, ref.protocol))
      .every((ok: boolean): boolean => ok);
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

class WindowChromeAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = SESSION_PROTOCOLS;
  private readonly context: common.Context;

  constructor(context: common.Context) { this.context = context; }

  private own(ref: HostSessionHostRef): SessionWindowChromeMode | null {
    const forms: string[] = idForms(ref);
    for (let i = 0; i < forms.length; i++) {
      const mode: SessionWindowChromeMode | null = SessionWindowChromeModeStore.getInstance().readHost(this.context,
        { owner: ref.ownerScopeId, hostId: forms[i], protocol: ref.protocol });
      if (mode !== null) { return mode; }
    }
    return null;
  }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean { return this.own(ref) !== null; }

  read(ref: HostSessionHostRef, _itemKey: string): HostSessionValue | undefined {
    const mode: SessionWindowChromeMode | null = this.own(ref);
    return mode === null ? undefined : sessionWindowChromeSummary(mode);
  }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    return idForms(ref).map((id: string): boolean => SessionWindowChromeModeStore.getInstance().writeHost(this.context,
      { owner: ref.ownerScopeId, hostId: id, protocol: ref.protocol }, null)).every((ok: boolean): boolean => ok);
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

class WindowRestoreAdapter implements HostSessionExternalAdapter {
  protocols: HostSessionProtocol[] = SESSION_PROTOCOLS;
  private readonly context: common.Context;

  constructor(context: common.Context) { this.context = context; }

  private state(ref: HostSessionHostRef, hostId: string): SessionWindowRestoreState {
    return SessionWindowRestoreStore.getInstance().read(this.context, { owner: ref.ownerScopeId, hostId: hostId });
  }

  private fixed(ref: HostSessionHostRef): string {
    const forms: string[] = idForms(ref);
    for (let i = 0; i < forms.length; i++) {
      const state: SessionWindowRestoreState = this.state(ref, forms[i]);
      if (state.mode !== 'ask') { return state.mode; }
    }
    return '';
  }

  isOverridden(ref: HostSessionHostRef, _itemKey: string): boolean { return this.fixed(ref) !== ''; }

  read(ref: HostSessionHostRef, _itemKey: string): HostSessionValue | undefined { return this.fixed(ref); }

  reset(ref: HostSessionHostRef, _itemKey: string): boolean {
    return idForms(ref).map((id: string): boolean => {
      const state: SessionWindowRestoreState = this.state(ref, id);
      return state.mode === 'ask' || SessionWindowRestoreStore.getInstance().write(this.context,
        { owner: ref.ownerScopeId, hostId: id }, setSessionWindowRestoreMode(state, 'ask'));
    }).every((ok: boolean): boolean => ok);
  }

  applyToAll(_ref: HostSessionHostRef, _itemKey: string): boolean { return false; }
}

class KeyboardPrefsSource implements HostSessionGlobalSource {
  private readonly context: common.Context;

  constructor(context: common.Context) { this.context = context; }

  read(field: string): HostSessionValue | undefined {
    const service: RemoteKeyboardSettingsService = RemoteKeyboardSettingsService.getInstance();
    if (field === 'customShortcuts') {
      const list: RemoteCustomShortcut[] = service.loadCustomShortcuts(this.context);
      return list.length === 0 ? '' : encodeRemoteCustomShortcuts(list);
    }
    const prefs: RemoteKeyboardPreferences = service.loadPreferences(this.context);
    const behavior: RemoteKeyboardBehavior = prefs.behavior ?? defaultRemoteKeyboardBehavior();
    if (field === 'inputIntent') { return behavior.inputIntent; }
    if (field === 'avoidanceEnabled') { return behavior.avoidanceEnabled; }
    if (field === 'shortcutPlatform') { return prefs.shortcutPlatform; }
    return undefined;
  }

  write(field: string, value: HostSessionValue): boolean {
    const service: RemoteKeyboardSettingsService = RemoteKeyboardSettingsService.getInstance();
    if (field === 'inputIntent' && typeof value === 'string') {
      return service.saveInputIntent(normalizeRemoteKeyboardInputIntent(value as string), this.context);
    }
    if (field === 'avoidanceEnabled' && typeof value === 'boolean') {
      return service.saveScreenAvoidance(value as boolean, this.context);
    }
    if (field === 'shortcutPlatform' && typeof value === 'string') {
      return service.saveShortcutPlatform(normalizeRemoteShortcutPlatform(value as string), this.context);
    }
    if (field === 'customShortcuts' && typeof value === 'string') {
      return service.saveCustomShortcuts(decodeRemoteCustomShortcuts(value as string), this.context);
    }
    return false;
  }
}

/** Registers the shared adapters and global sources (HostSessionOverrideRuntime, once per process). */
export function registerSharedHostSessionAdapters(context: common.Context, catalog: HostSessionSettingCatalog): void {
  catalog.registerExternal(SHARED_ADAPTER_KEYBOARD_LAYOUT, new KeyboardLayoutAdapter(context));
  catalog.registerExternal(SHARED_ADAPTER_WINDOW_CHROME, new WindowChromeAdapter(context));
  catalog.registerExternal(SHARED_ADAPTER_WINDOW_RESTORE, new WindowRestoreAdapter(context));
  registerHostSessionGlobalSource(HOST_SESSION_GLOBAL_SOURCE_KEYBOARD, new KeyboardPrefsSource(context));
}
