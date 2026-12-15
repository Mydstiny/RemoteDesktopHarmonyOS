import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import {
  HOST_AUTH_POPUP_PREFS_NAME,
  HostAuthPopupProtocol,
  HostAuthPopupRecord,
  canonicalHostAuthPopupId,
  createHostAuthPopupRecord,
  defaultHostAuthPopupRecord,
  hostAuthPopupOwnerPrefix,
  hostAuthPopupStorageKey,
  isHostAuthPopupRecordEffective,
  normalizeHostAuthPopupOwner,
  parseHostAuthPopupRecord,
  serializeHostAuthPopupRecord
} from './HostAuthPopupPolicy';

const DOMAIN: number = 0x0001;
const TAG: string = 'HostAuthPopupPrefs';

/**
 * Account-isolated, device-local store for per-host connection authentication
 * popup preferences. Never synced to CloudDB and never exported to portable
 * backups (local UX & explicit local risk choices per D-022 / D-023).
 */
export class HostAuthPopupPreferenceStore {
  private static instance: HostAuthPopupPreferenceStore | null = null;
  private context: common.Context | null = null;
  private store: preferences.Preferences | null = null;
  private changeListeners: Array<() => void> = [];

  static getInstance(): HostAuthPopupPreferenceStore {
    if (HostAuthPopupPreferenceStore.instance === null) {
      HostAuthPopupPreferenceStore.instance = new HostAuthPopupPreferenceStore();
    }
    return HostAuthPopupPreferenceStore.instance;
  }

  init(context: common.Context): void {
    this.context = context;
    this.ensurePrefs(context);
  }

  private ensurePrefs(context?: common.Context | null): preferences.Preferences | null {
    const ctx: common.Context | null = (context !== undefined && context !== null) ? context : this.context;
    if (ctx !== null && this.context === null) {
      this.context = ctx;
    }
    if (this.store !== null) { return this.store; }
    if (ctx === null) { return null; }
    try {
      this.store = preferences.getPreferencesSync(ctx, { name: HOST_AUTH_POPUP_PREFS_NAME });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'preferences unavailable: ' + JSON.stringify(err));
      this.store = null;
    }
    return this.store;
  }

  private resolveOwner(ownerScopeId?: string): string {
    if (ownerScopeId !== undefined && ownerScopeId.trim().length > 0) {
      return normalizeHostAuthPopupOwner(ownerScopeId);
    }
    try {
      const current: string = AccountSessionCoordinator.getInstance().currentScope().ownerScopeId;
      return normalizeHostAuthPopupOwner(current);
    } catch (_err) {
      return 'device-local';
    }
  }

  onChange(listener: () => void): () => void {
    this.changeListeners.push(listener);
    return (): void => {
      const index: number = this.changeListeners.indexOf(listener);
      if (index >= 0) { this.changeListeners.splice(index, 1); }
    };
  }

  private notifyChange(): void {
    const snapshot: Array<() => void> = this.changeListeners.slice();
    for (let i = 0; i < snapshot.length; i++) {
      try { snapshot[i](); } catch (_err) { /* isolate UI listeners */ }
    }
  }

  readRecord(
    protocol: HostAuthPopupProtocol,
    hostId: string,
    ownerScopeId?: string,
    context?: common.Context | null
  ): HostAuthPopupRecord {
    const prefs: preferences.Preferences | null = this.ensurePrefs(context);
    if (prefs === null) { return defaultHostAuthPopupRecord(); }
    const key: string = hostAuthPopupStorageKey(this.resolveOwner(ownerScopeId), protocol, hostId);
    if (key.length === 0) { return defaultHostAuthPopupRecord(); }
    try {
      const raw: string = prefs.getSync(key, '') as string;
      return typeof raw === 'string' ? parseHostAuthPopupRecord(raw) : defaultHostAuthPopupRecord();
    } catch (_err) {
      return defaultHostAuthPopupRecord();
    }
  }

  isSuppressed(
    protocol: HostAuthPopupProtocol,
    hostId: string,
    requiredRouteBinding: string = '',
    requireRiskAck: boolean = false,
    ownerScopeId?: string,
    context?: common.Context | null
  ): boolean {
    const record: HostAuthPopupRecord = this.readRecord(protocol, hostId, ownerScopeId, context);
    return isHostAuthPopupRecordEffective(record, requiredRouteBinding, requireRiskAck);
  }

  setSuppressed(
    protocol: HostAuthPopupProtocol,
    hostId: string,
    suppressPopup: boolean,
    routeBindingFingerprint: string = '',
    acknowledgedRiskAtMs: number = 0,
    ownerScopeId?: string,
    context?: common.Context | null
  ): boolean {
    const prefs: preferences.Preferences | null = this.ensurePrefs(context);
    if (prefs === null) { return false; }
    const key: string = hostAuthPopupStorageKey(this.resolveOwner(ownerScopeId), protocol, hostId);
    if (key.length === 0) { return false; }
    try {
      if (!suppressPopup) {
        prefs.deleteSync(key);
        prefs.flushSync();
        this.notifyChange();
        return true;
      }
      const record: HostAuthPopupRecord = createHostAuthPopupRecord(
        true, routeBindingFingerprint, acknowledgedRiskAtMs, Date.now());
      prefs.putSync(key, serializeHostAuthPopupRecord(record));
      prefs.flushSync();
      this.notifyChange();
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'save failed: ' + JSON.stringify(err));
      return false;
    }
  }

  clearHost(
    protocol: HostAuthPopupProtocol,
    hostId: string,
    ownerScopeId?: string,
    context?: common.Context | null
  ): void {
    const prefs: preferences.Preferences | null = this.ensurePrefs(context);
    if (prefs === null) { return; }
    const owner: string = this.resolveOwner(ownerScopeId);
    const key: string = hostAuthPopupStorageKey(owner, protocol, hostId);
    if (key.length === 0) { return; }
    try {
      if (prefs.hasSync(key)) {
        prefs.deleteSync(key);
        prefs.flushSync();
        this.notifyChange();
      }
    } catch (_err) { /* best-effort cleanup */ }
  }

  /** Clears a deleted host across all protocols when the protocol is unknown or canonicalized. */
  clearHostAnyProtocol(hostId: string, ownerScopeId?: string, context?: common.Context | null): void {
    const prefs: preferences.Preferences | null = this.ensurePrefs(context);
    if (prefs === null) { return; }
    const owner: string = this.resolveOwner(ownerScopeId);
    const protocols: HostAuthPopupProtocol[] = ['rustdesk', 'ssh', 'vnc', 'rdp'];
    let removed: number = 0;
    try {
      for (let i = 0; i < protocols.length; i++) {
        const key: string = hostAuthPopupStorageKey(owner, protocols[i], hostId);
        if (key.length > 0 && prefs.hasSync(key)) {
          prefs.deleteSync(key);
          removed++;
        }
      }
      if (removed > 0) {
        prefs.flushSync();
        this.notifyChange();
      }
    } catch (_err) { /* best-effort cleanup */ }
  }

  /** Restores default popup behavior for every host in the current account scope. */
  clearAllForOwner(ownerScopeId?: string, context?: common.Context | null): boolean {
    const prefs: preferences.Preferences | null = this.ensurePrefs(context);
    if (prefs === null) { return false; }
    const prefix: string = hostAuthPopupOwnerPrefix(this.resolveOwner(ownerScopeId));
    try {
      const all: Object = prefs.getAllSync();
      const keys: string[] = Object.keys(all);
      let removed: number = 0;
      for (let i = 0; i < keys.length; i++) {
        if (keys[i].startsWith(prefix)) {
          prefs.deleteSync(keys[i]);
          removed++;
        }
      }
      if (removed > 0) {
        prefs.flushSync();
        this.notifyChange();
      }
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'clearAllForOwner failed: ' + JSON.stringify(err));
      return false;
    }
  }

  /** Counts stored opted-out hosts under an owner whose canonical IDs exist in `validKeys`. */
  countEffectiveForOwner(
    validHostChecks: Array<() => boolean>
  ): number {
    let count: number = 0;
    for (let i = 0; i < validHostChecks.length; i++) {
      try {
        if (validHostChecks[i]()) { count++; }
      } catch (_err) { /* ignore */ }
    }
    return count;
  }

  /** Raw count of stored records for current owner (prunes empty/invalid only on write). */
  storedCountForOwner(ownerScopeId?: string, context?: common.Context | null): number {
    const prefs: preferences.Preferences | null = this.ensurePrefs(context);
    if (prefs === null) { return 0; }
    const prefix: string = hostAuthPopupOwnerPrefix(this.resolveOwner(ownerScopeId));
    let count: number = 0;
    try {
      const all: Object = prefs.getAllSync();
      const keys: string[] = Object.keys(all);
      for (let i = 0; i < keys.length; i++) {
        if (!keys[i].startsWith(prefix)) { continue; }
        const raw: string = prefs.getSync(keys[i], '') as string;
        if (typeof raw === 'string' && parseHostAuthPopupRecord(raw).suppressPopup) {
          count++;
        }
      }
    } catch (_err) {
      return 0;
    }
    return count;
  }

  canonicalId(protocol: HostAuthPopupProtocol, hostId: string): string {
    return canonicalHostAuthPopupId(protocol, hostId);
  }
}
