/**
 * A small card of tabs beside the session rail (the ways to drive the pointer, say): the app's capsule slider, with
 * one line under it describing the tab that is selected. The page places it and closes it.
 */
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppRadius, AppSpace, AppType } from '../../common/AppTokens';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';

/** The card's width: room for five short tabs. */
const TABS_CARD_WIDTH: number = 272;

@Component
export struct SessionTabsCard {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Prop title: string = '';
  /** Two to five labels. */
  @Prop tabs: Array<string> = [];
  @Prop selected: number = 0;
  @Prop detail: string = '';
  onSelect: (index: number) => void = (_index: number): void => {};

  /** The selected tab, kept inside the labels as the segmented button kept it. */
  private selectedIndex(): number {
    return Math.max(0, Math.min(Math.max(1, this.tabs.length) - 1, this.selected));
  }

  build() {
    Column() {
      Text(this.title).fontSize(AppType.caption.size).fontColor(this.gt().ink2).width('100%')
        .padding({ left: AppSpace.sm }).margin({ bottom: AppSpace.md })
        .maxFontScale(AppType.denseMaxFontScale)
      SlidingSegment({
        labels: this.tabs,
        selected: this.selectedIndex(),
        tone: SlidingSegmentTone.NEUTRAL,
        a11yPrefix: this.title,
        // The glass colours, as the old segment had: the bar floats over the remote picture.
        trackColor: this.gt().track, pillColor: this.gt().chipOn, inkColor: this.gt().ink, ink2Color: this.gt().ink2,
        onSelect: (index: number): void => { this.onSelect(index); },
        // The segmented button reported every tap, the selected tab's too.
        onReselect: (index: number): void => { this.onSelect(index); }
      })
      if (this.detail !== '') {
        Text(this.detail).fontSize(AppType.caption.size).fontColor(this.gt().ink2).lineHeight(AppType.caption.lineHeight)
          .width('100%').padding({ left: AppSpace.sm, right: AppSpace.sm }).margin({ top: AppSpace.md })
          .maxFontScale(AppType.denseMaxFontScale)
      }
    }
    .width(TABS_CARD_WIDTH)
    .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.lg, bottom: AppSpace.lg })
    .borderRadius(AppRadius.xxl)
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .shadow(this.gt().menuShadow)
    .onClick((): void => { /* taps inside stay in the card */ })
  }
}
