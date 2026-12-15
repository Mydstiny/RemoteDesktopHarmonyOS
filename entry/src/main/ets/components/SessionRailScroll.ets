import { APP_REDUCE_MOTION_KEY } from '../common/Theme';
import { sessionEdgeFade } from '../common/SessionEdgeFade';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/**
 * The scrolling area of a session's side rail and its menus. There is no scroll bar: on a rail it sits under the finger,
 * and dragging it runs the opposite way to swiping the items. Instead the items dissolve at an edge they continue past, with an
 * arrow there, which also scrolls a page when tapped.
 */
@Component
export struct SessionRailScroll {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop arrowColor: string = '#555555';
  /** Tallest the area grows, in vp (0: whatever the parent allows). */
  @Prop maxHeight: number = 0;
  @Prop workspaceOverflow: boolean = false;
  @StorageProp(APP_REDUCE_MOTION_KEY) reduced: boolean = false;
  @BuilderParam content: () => void = this.noContent;
  private scroller: Scroller = new Scroller();
  @State private viewportHeight: number = 0;
  @State private contentHeight: number = 0;
  @State private scrollOffset: number = 0;

  @Builder private noContent() {}

  private animateScroll(): boolean { return !this.workspaceOverflow || !this.reduced; }

  private canScrollUp(): boolean { return this.scrollOffset > 1; }

  private canScrollDown(): boolean {
    return this.viewportHeight > 0 && this.contentHeight - this.scrollOffset > this.viewportHeight + 1;
  }

  private syncOffset(): void {
    this.scrollOffset = this.scroller.currentOffset().yOffset;
  }

  @Builder private hint(next: boolean) {
    Column() {
      SymbolGlyph(next ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_up'))
        .fontSize(12).fontColor([this.arrowColor])
    }
    .width('100%').height(22).justifyContent(next ? FlexAlign.End : FlexAlign.Start)
    .position(next ? { left: 0, bottom: 0 } : { left: 0, top: 0 })
    .accessibilityText(next ? t('common.sessionrailscroll.f95014', undefined, '向下滚动一页', this.i18nRevision) : t('common.sessionrailscroll.9f010c', undefined, '向上滚动一页', this.i18nRevision))
    .onClick((): void => { this.scroller.scrollPage({ next: next, animation: this.animateScroll() }); })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Scroll(this.scroller) {
        Column() {
          this.content()
        }
        .width('100%')
        .onAreaChange((_old: Area, area: Area): void => { this.contentHeight = Number(area.height); })
      }
      .width('100%')
      .constraintSize(this.maxHeight > 0 ? { maxHeight: this.maxHeight } : {})
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Off)
      .fadingEdge(true, sessionEdgeFade())
      .edgeEffect(this.animateScroll() ? EdgeEffect.Spring : EdgeEffect.None)
      .onAreaChange((_old: Area, area: Area): void => { this.viewportHeight = Number(area.height); })
      .onDidScroll((): void => { this.syncOffset(); })
      if (this.canScrollUp()) { this.hint(false) }
      if (this.canScrollDown()) { this.hint(true) }
    }
    .width('100%')
  }
}
