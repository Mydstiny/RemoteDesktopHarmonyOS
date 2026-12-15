import { AppMotion, Palette, themePalette } from '../../common/Theme';

/**
 * How a page lays itself out, by its own width (not the window's: a PC window or a split screen can be narrow):
 * - 'split' (≥ 840 vp): a list column on the left, the selection on the right;
 * - 'medium' (600–840 vp): one column, room for two cards a row, sheets centred;
 * - 'compact' (< 600 vp): one column, sheets from the bottom.
 */
export type AppSplitMode = 'split' | 'medium' | 'compact';

export const APP_SPLIT_MIN_WIDTH: number = 840;
export const APP_MEDIUM_MIN_WIDTH: number = 600;
/** The right column's content enters with this fade and offset. */
export const APP_SPLIT_ENTER_MS: number = 200;
export const APP_SPLIT_ENTER_OFFSET: number = 16;

export function appSplitMode(widthVp: number): AppSplitMode {
  if (widthVp >= APP_SPLIT_MIN_WIDTH) { return 'split'; }
  if (widthVp >= APP_MEDIUM_MIN_WIDTH) { return 'medium'; }
  return 'compact';
}

/** Width of the list column: the asked width, never more than 42 % of the page. */
export function appSplitLeftWidth(pageWidthVp: number, wanted: number): number {
  return Math.max(300, Math.min(wanted, Math.round(pageWidthVp * 0.42)));
}

/**
 * The app's list-and-detail container. It measures itself and switches live:
 * - split: `left` in a column of `leftWidth`, a hairline, then `right` (or `rightEmpty` when `hasRight` is false);
 *   whenever `rightKey` changes the right content is rebuilt and enters with a short fade and offset (fade only
 *   under reduced motion), the old content fading out under it;
 * - medium and compact: `narrow` alone, which lays itself out for the reported mode.
 * `onModeChange` reports the mode on first layout and on every change, so the page can pick its sheets.
 */
@Component
export struct AppSplitView {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop leftWidth: number = 360;
  @Prop hasRight: boolean = true;
  /** Identifies what the right column shows; a new key replays the entrance. */
  @Prop rightKey: string = '';
  @Prop showDivider: boolean = true;
  onModeChange: (mode: AppSplitMode, widthVp: number) => void = (_mode: AppSplitMode, _width: number): void => {};
  @State private mode: AppSplitMode = 'compact';
  @State private widthVp: number = 0;

  @Builder emptyBuilder() {}
  @BuilderParam left: () => void = this.emptyBuilder;
  @BuilderParam right: () => void = this.emptyBuilder;
  @BuilderParam rightEmpty: () => void = this.emptyBuilder;
  @BuilderParam narrow: () => void = this.emptyBuilder;

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private reduced(): boolean { return AppMotion.reduced(); }

  private enter(): TransitionEffect {
    const fadeIn: TransitionEffect = TransitionEffect.OPACITY
      .animation({ duration: this.reduced() ? 0 : APP_SPLIT_ENTER_MS, curve: AppMotion.easeEnter });
    const appear: TransitionEffect = this.reduced() ? fadeIn :
      fadeIn.combine(TransitionEffect.translate({ x: APP_SPLIT_ENTER_OFFSET }));
    const leave: TransitionEffect = TransitionEffect.OPACITY
      .animation({ duration: this.reduced() ? 0 : AppMotion.instant, curve: AppMotion.easeExit });
    return TransitionEffect.asymmetric(appear, leave);
  }

  private measure(widthVp: number): void {
    if (widthVp <= 0) { return; }
    const next: AppSplitMode = appSplitMode(widthVp);
    const changed: boolean = next !== this.mode || this.widthVp === 0;
    this.widthVp = widthVp;
    if (next !== this.mode) { this.mode = next; }
    if (changed) { this.onModeChange(next, widthVp); }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.widthVp === 0) {
        // Not measured yet: nothing for one frame rather than the wrong layout.
        Column().width('100%').height('100%')
      } else if (this.mode === 'split') {
        Row() {
          Column() { this.left() }
            .width(appSplitLeftWidth(this.widthVp, this.leftWidth)).height('100%')
          if (this.showDivider) {
            Divider().vertical(true).strokeWidth(0.5).color(this.pal().hairline).height('100%')
          }
          Stack({ alignContent: Alignment.TopStart }) {
            // One item keyed by rightKey: a new key removes the old content (fading out) and inserts the new one.
            ForEach([this.hasRight ? this.rightKey : ''], (key: string): void => {
              Column() {
                if (this.hasRight) { this.right() } else { this.rightEmpty() }
              }.width('100%').height('100%').transition(this.enter())
            }, (key: string): string => (this.hasRight ? 'r:' : 'e:') + key)
          }.layoutWeight(1).height('100%').clip(true)
        }.width('100%').height('100%').alignItems(VerticalAlign.Top)
      } else {
        this.narrow()
      }
    }
    .width('100%').height('100%')
    .onAreaChange((_old: Area, area: Area): void => { this.measure(Number(area.width)); })
  }
}
