import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

/**
 * The home host list lays out its category cards below inputs that only arrive after the first frame: the status-bar
 * inset (the window turns on full-screen layout after the startup page loads, so the first avoid-area read is 0) and
 * the Pro chip bar (the entitlement restores after the account scope binds). Whichever arrives late moved every card.
 * This hint remembers what the last run settled on, so the first frame already uses it and nothing moves when the
 * live values land.
 */
const HOME_LAYOUT_PREFS_NAME: string = 'RemoteDesktopHomeLayout';
const KEY_TOP_INSET_PX: string = 'topInsetPx';
const KEY_GROUP_BAR_SHOWN: string = 'groupBarShown';
const KEY_GROUP_BAR_HEIGHT_VP: string = 'groupBarHeightVp';

/** Longest wait for the Pro chip bar a Pro user saw last time; past it the held slot closes. */
export const HOME_GROUP_BAR_HOLD_MS: number = 4000;
/** The chip bar's own height (32vp chips plus 2+6vp padding) before a run has measured it. */
export const HOME_GROUP_BAR_DEFAULT_VP: number = 40;

export interface HomeLayoutHintValues {
  topInsetPx: number;
  groupBarShown: boolean;
  groupBarHeightVp: number;
}

/** The top inset (px) the page lays out with: the live value, else (phone/Pad only) the one the last run saw. */
export function homeTopInsetPx(livePx: number, rememberedPx: number, isDesktopDevice: boolean): number {
  if (livePx > 0) { return livePx; }
  return isDesktopDevice ? 0 : Math.max(0, rememberedPx);
}

/** Hold the chip bar's slot while Pro has not shown it yet but it was there last time. */
export function homeGroupBarSlotHeld(hintShown: boolean, liveShown: boolean, settled: boolean): boolean {
  return hintShown && !liveShown && !settled;
}

/** A measured chip-bar height worth keeping: positive, bounded, and not a rounding-level change. */
export function homeGroupBarHeightChanged(previousVp: number, measuredVp: number): boolean {
  if (!(measuredVp > 0) || measuredVp > 200) { return false; }
  return Math.abs(previousVp - measuredVp) >= 0.5;
}

export function sanitizeHomeLayoutHint(topInsetPx: number, groupBarShown: boolean,
  groupBarHeightVp: number): HomeLayoutHintValues {
  const inset: number = Number.isFinite(topInsetPx) && topInsetPx > 0 && topInsetPx < 1000 ? topInsetPx : 0;
  const height: number = Number.isFinite(groupBarHeightVp) && groupBarHeightVp > 0 && groupBarHeightVp <= 200 ?
    groupBarHeightVp : HOME_GROUP_BAR_DEFAULT_VP;
  return { topInsetPx: inset, groupBarShown: groupBarShown === true, groupBarHeightVp: height };
}

export class HomeLayoutHint {
  private static instance: HomeLayoutHint | null = null;
  private prefs: preferences.Preferences | null = null;
  private values: HomeLayoutHintValues = sanitizeHomeLayoutHint(0, false, HOME_GROUP_BAR_DEFAULT_VP);

  static getInstance(): HomeLayoutHint {
    if (HomeLayoutHint.instance === null) { HomeLayoutHint.instance = new HomeLayoutHint(); }
    return HomeLayoutHint.instance;
  }

  load(context: common.Context): HomeLayoutHintValues {
    if (this.prefs !== null) { return this.values; }
    try {
      this.prefs = preferences.getPreferencesSync(context, { name: HOME_LAYOUT_PREFS_NAME });
      this.values = sanitizeHomeLayoutHint(this.prefs.getSync(KEY_TOP_INSET_PX, 0) as number,
        this.prefs.getSync(KEY_GROUP_BAR_SHOWN, false) as boolean,
        this.prefs.getSync(KEY_GROUP_BAR_HEIGHT_VP, HOME_GROUP_BAR_DEFAULT_VP) as number);
    } catch (_error) {
      this.prefs = null;
    }
    return this.values;
  }

  snapshot(): HomeLayoutHintValues { return this.values; }

  rememberTopInset(px: number): void {
    if (!(px > 0) || px === this.values.topInsetPx) { return; }
    this.values.topInsetPx = px;
    this.write(KEY_TOP_INSET_PX, px);
  }

  rememberGroupBarShown(shown: boolean): void {
    if (shown === this.values.groupBarShown) { return; }
    this.values.groupBarShown = shown;
    this.write(KEY_GROUP_BAR_SHOWN, shown);
  }

  rememberGroupBarHeight(heightVp: number): void {
    if (!homeGroupBarHeightChanged(this.values.groupBarHeightVp, heightVp)) { return; }
    this.values.groupBarHeightVp = heightVp;
    this.write(KEY_GROUP_BAR_HEIGHT_VP, heightVp);
  }

  private write(key: string, value: number | boolean): void {
    const prefs: preferences.Preferences | null = this.prefs;
    if (prefs === null) { return; }
    try {
      prefs.putSync(key, value);
      void prefs.flush().catch((): void => { /* the hint is best effort */ });
    } catch (_error) { /* the hint is best effort */ }
  }
}
