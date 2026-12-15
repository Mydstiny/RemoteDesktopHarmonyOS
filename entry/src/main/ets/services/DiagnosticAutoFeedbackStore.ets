import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import { subscribeActiveOwnerScopeChange } from './ActiveOwnerScopeBridge';
import { DiagnosticCaptureRuntime } from './DiagnosticCaptureRuntime';
import {
  legacyPrefsMigrationEligible,
  markLegacyPrefsStoreMigrated,
  normalizeMigrationOwnerScope
} from './LegacyPrefsOwnerMigration';

const STORE_NAME: string = 'DiagnosticAutoFeedback';
const ENABLED_KEY: string = 'enabled';
const OFFER_PREFIX: string = 'offered|';
const MIGRATION_TAG: string = 'diagnostic_auto_feedback_v1';

/**
 * 「连接失败时提示发送诊断日志」 and when each host was last offered it. Kept on this device only,
 * scoped per account with Copy-Verify-Switch-Retain legacy migration (P1-23, P2-13).
 */
export class DiagnosticAutoFeedbackStore {
  private static instance: DiagnosticAutoFeedbackStore | null = null;
  private store: preferences.Preferences | null = null;
  private context: common.Context | null = null;
  private scopeListenerBound: boolean = false;
  private migratedOwners: Set<string> = new Set<string>();

  static getInstance(): DiagnosticAutoFeedbackStore {
    if (DiagnosticAutoFeedbackStore.instance === null) {
      DiagnosticAutoFeedbackStore.instance = new DiagnosticAutoFeedbackStore();
    }
    return DiagnosticAutoFeedbackStore.instance;
  }

  private currentOwner(): string {
    return normalizeMigrationOwnerScope(AccountSessionCoordinator.getInstance().currentScope().ownerScopeId);
  }

  private enabledKey(owner: string): string {
    return 'scope:' + owner + ':' + ENABLED_KEY;
  }

  private offerKey(owner: string, hostId: string, category: number): string {
    return 'scope:' + owner + ':' + OFFER_PREFIX + hostId + '|' + category.toString();
  }

  private ensureMigrated(context: common.Context, store: preferences.Preferences, owner: string): void {
    if (this.migratedOwners.has(owner)) { return; }
    this.migratedOwners.add(owner);
    if (!legacyPrefsMigrationEligible(context, MIGRATION_TAG, owner)) { return; }
    try {
      const targetKey: string = this.enabledKey(owner);
      if (!store.hasSync(targetKey) && store.hasSync(ENABLED_KEY)) {
        const legacyVal: boolean = store.getSync(ENABLED_KEY, true) === true;
        store.putSync(targetKey, legacyVal);
        store.flushSync();
        if (store.getSync(targetKey, !legacyVal) !== legacyVal) {
          this.migratedOwners.delete(owner);
          return;
        }
      }
      markLegacyPrefsStoreMigrated(context, MIGRATION_TAG, owner);
    } catch (_err) {
      this.migratedOwners.delete(owner);
    }
  }

  private prefs(context: common.Context): preferences.Preferences | null {
    if (this.store !== null) { return this.store; }
    try {
      this.store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    } catch (error) {
      hilog.warn(0x0001, 'AutoFeedback', 'store unavailable: ' + JSON.stringify(error));
      this.store = null;
    }
    return this.store;
  }

  /** On by default. */
  isEnabled(context: common.Context): boolean {
    const store: preferences.Preferences | null = this.prefs(context);
    if (store === null) { return true; }
    const owner: string = this.currentOwner();
    this.ensureMigrated(context, store, owner);
    try { return store.getSync(this.enabledKey(owner), true) === true; } catch (_error) { return true; }
  }

  /** Switch the offers (and the in-memory flight recorder they draw on) on or off. */
  setEnabled(context: common.Context, enabled: boolean): boolean {
    const store: preferences.Preferences | null = this.prefs(context);
    if (store === null) { return false; }
    const owner: string = this.currentOwner();
    this.ensureMigrated(context, store, owner);
    try {
      store.putSync(this.enabledKey(owner), enabled);
      store.flushSync();
    } catch (_error) {
      return false;
    }
    // Only once the choice is saved, so the recorder never disagrees with the switch.
    DiagnosticCaptureRuntime.getInstance().setFlightRecorderEnabled(enabled);
    return true;
  }

  /** Apply the stored switch to the flight recorder (at app start and every account switch). */
  applyToRuntime(context: common.Context): void {
    this.context = context;
    if (!this.scopeListenerBound) {
      this.scopeListenerBound = true;
      subscribeActiveOwnerScopeChange((): void => {
        if (this.context !== null) {
          DiagnosticCaptureRuntime.getInstance().setFlightRecorderEnabled(this.isEnabled(this.context));
        }
      });
    }
    DiagnosticCaptureRuntime.getInstance().setFlightRecorderEnabled(this.isEnabled(context));
  }

  lastOfferedMs(context: common.Context, hostId: string, category: number): number {
    const store: preferences.Preferences | null = this.prefs(context);
    if (store === null || hostId === '') { return 0; }
    const owner: string = this.currentOwner();
    try {
      const value: preferences.ValueType = store.getSync(this.offerKey(owner, hostId, category), 0);
      return typeof value === 'number' ? value : 0;
    } catch (_error) {
      return 0;
    }
  }

  /** Shown, sent or declined: no new offer for this host and kind for a day. */
  markOffered(context: common.Context, hostId: string, category: number, nowMs: number): void {
    const store: preferences.Preferences | null = this.prefs(context);
    if (store === null || hostId === '') { return; }
    const owner: string = this.currentOwner();
    try {
      store.putSync(this.offerKey(owner, hostId, category), nowMs);
      store.flushSync();
    } catch (_error) { /* the next failure offers again */ }
  }

  /** A deleted host's offer records go with it. */
  forgetHost(context: common.Context, hostId: string): void {
    const store: preferences.Preferences | null = this.prefs(context);
    if (store === null || hostId === '') { return; }
    const owner: string = this.currentOwner();
    try {
      const scopedPrefix: string = 'scope:' + owner + ':' + OFFER_PREFIX + hostId + '|';
      const legacyPrefix: string = OFFER_PREFIX + hostId + '|';
      Object.keys(store.getAllSync()).forEach((key: string): void => {
        if (key.startsWith(scopedPrefix) || key.startsWith(legacyPrefix)) { store.deleteSync(key); }
      });
      store.flushSync();
    } catch (_error) { /* nothing stored */ }
  }
}
