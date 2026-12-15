import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  appliedLiteState, emptyLiteState, isLiteFreeType, keptLiteTypes, LITE_FREE_TYPES, LITE_TYPES, LiteForm, liteForm,
  LITE_MODULE_RELAY, LITE_MODULE_VAULT, litePageTypes, liteRelayUseful, LiteState,
  parseLiteState
} from './LiteModePolicy';

const PREFS_NAME: string = 'RemoteDesktopAppPrefs';
export const LITE_MODE_STORAGE_KEY: string = 'liteModeV1';
const LITE_INVITE_KEY: string = 'liteInviteV1';
const LITE_ASKED_KEY: string = 'liteAskedTypesV1';
/** Types the cloud brought hosts for that the user has not been told about, for the 设置 row's dot. */
const LITE_CLOUD_SEEN_KEY: string = 'liteCloudSeenV1';
/** AppStorage: bumped on every change, so a page re-reads the store. */
export const LITE_MODE_REVISION_KEY: string = 'liteModeRevision';

/** A choice that can be put back by 撤销. */
export interface LiteSnapshot {
  state: LiteState;
}

/** A backup's snapshot; null for one that hides nothing or cannot be read. */
function parseLiteSnapshot(raw: string): LiteSnapshot | null {
  try {
    const value: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    const state: LiteState = parseLiteState(JSON.stringify(value['state'] ?? null));
    if (!state.active && state.hiddenModules.length === 0) { return null; }
    return { state: state };
  } catch (_error) { return null; }
}

/** 精简设置 on this device: never synced, part of the local backup. */
export class LiteModeStore {
  private static instance: LiteModeStore | null = null;
  private state: LiteState = emptyLiteState();
  private loaded: boolean = false;
  private lastKept: string = '';
  private listeners: Array<() => void> = [];

  static getInstance(): LiteModeStore {
    if (LiteModeStore.instance === null) { LiteModeStore.instance = new LiteModeStore(); }
    return LiteModeStore.instance;
  }

  load(context: common.Context): void {
    if (this.loaded) { return; }
    this.state = parseLiteState(this.read(context, LITE_MODE_STORAGE_KEY));
    this.loaded = true;
    this.publish();
  }

  /** The types this build can offer at all. Fixed for a run, so the home page's form never moves under the user. */
  supported(): string[] {
    return LITE_TYPES.slice();
  }

  snapshot(): LiteState { return this.state; }
  active(): boolean { return this.state.active; }

  kept(): string[] {
    return keptLiteTypes(this.state, this.supported());
  }

  form(): LiteForm { return liteForm(this.state, this.kept(), this.supported()); }

  /** The protocols with a page of their own on the home page (one or two), or none. */
  pages(): string[] { return litePageTypes(this.kept(), this.form()); }

  typeShown(type: string): boolean { return !this.state.active || this.kept().indexOf(type) >= 0; }

  vaultShown(): boolean { return this.state.hiddenModules.indexOf(LITE_MODULE_VAULT) < 0; }

  relayShown(): boolean {
    return this.state.hiddenModules.indexOf(LITE_MODULE_RELAY) < 0 && (!this.state.active || liteRelayUseful(this.kept()));
  }

  moduleHidden(module: string): boolean { return this.state.hiddenModules.indexOf(module) >= 0; }

  /** Puts a choice into effect. `listed` is what the user was shown. */
  apply(context: common.UIAbilityContext, listed: string[], kept: string[], hiddenModules: string[]): LiteSnapshot {
    const before: LiteSnapshot = this.capture();
    this.state = appliedLiteState(this.state, listed, kept, hiddenModules);
    this.save(context);
    return before;
  }

  /** Brings one hidden type back (设置搜索, 添加主机, the assistant). */
  show(context: common.UIAbilityContext, type: string): LiteSnapshot {
    const listed: string[] = this.state.active ? this.state.seenTypes.slice() : this.supported();
    if (listed.indexOf(type) < 0) { listed.push(type); }
    const kept: string[] = this.kept().concat([type]);
    // Everything free is listed so a full set turns the choice off again.
    LITE_FREE_TYPES.forEach((free: string): void => { if (listed.indexOf(free) < 0) { listed.push(free); } });
    return this.apply(context, listed, kept, this.state.hiddenModules);
  }

  hide(context: common.UIAbilityContext, type: string): LiteSnapshot {
    const kept: string[] = this.kept().filter((item: string): boolean => item !== type);
    const listed: string[] = this.state.active ? this.state.seenTypes.slice() : this.supported();
    return this.apply(context, listed, kept.length > 0 ? kept : LITE_FREE_TYPES.slice(), this.state.hiddenModules);
  }

  isNew(type: string): boolean {
    return this.state.active && this.state.seenTypes.indexOf(type) < 0 && !isLiteFreeType(type);
  }

  capture(): LiteSnapshot {
    return { state: parseLiteState(JSON.stringify(this.state)) };
  }

  restore(context: common.UIAbilityContext, snapshot: LiteSnapshot): void {
    this.state = snapshot.state;
    this.save(context);
  }

  /** Whether there is anything for the local backup to carry. */
  changed(): boolean { return this.state.active || this.state.hiddenModules.length > 0; }

  /** The local backup's value, and putting one back. */
  exportRaw(): string { return JSON.stringify(this.capture()); }

  importRaw(context: common.UIAbilityContext, raw: string): void {
    const snapshot: LiteSnapshot | null = parseLiteSnapshot(raw);
    if (snapshot === null) { return; }
    this.loaded = true;
    this.restore(context, snapshot);
  }

  registerInvite(context: common.Context, version: string): void { this.write(context, LITE_INVITE_KEY, version); }
  invite(context: common.Context): string { return this.read(context, LITE_INVITE_KEY); }
  clearInvite(context: common.Context): void { this.write(context, LITE_INVITE_KEY, ''); }

  /** Types that appeared since the choice was applied and have been asked about. */
  askedTypes(context: common.Context): string[] { return this.read(context, LITE_ASKED_KEY).split(','); }
  markAsked(context: common.Context, types: string[]): void { this.write(context, LITE_ASKED_KEY, types.join(',')); }

  /** The hidden types whose hosts the user already knows about (they opened 精简设置 since). */
  acknowledgedHosts(context: common.Context): string { return this.read(context, LITE_CLOUD_SEEN_KEY); }
  acknowledgeHosts(context: common.Context, value: string): void { this.write(context, LITE_CLOUD_SEEN_KEY, value); }

  subscribe(listener: () => void): () => void {
    this.listeners.push(listener);
    return (): void => {
      this.listeners = this.listeners.filter((item: () => void): boolean => item !== listener);
    };
  }

  private save(context: common.Context): void {
    this.write(context, LITE_MODE_STORAGE_KEY, JSON.stringify(this.state));
    this.publish();
  }

  private read(context: common.Context, key: string): string {
    try {
      return preferences.getPreferencesSync(context, { name: PREFS_NAME }).getSync(key, '') as string;
    } catch (_error) {
      return '';
    }
  }

  private write(context: common.Context, key: string, value: string): void {
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
    } catch (_error) { /* The choice holds for this run. */ }
  }

  private publish(): void {
    this.lastKept = this.kept().join(',');
    AppStorage.setOrCreate<number>(LITE_MODE_REVISION_KEY, (AppStorage.get<number>(LITE_MODE_REVISION_KEY) ?? 0) + 1);
    this.listeners.slice().forEach((listener: () => void): void => {
      try { listener(); } catch (_error) { /* A closing surface cannot block the others. */ }
    });
  }
}
