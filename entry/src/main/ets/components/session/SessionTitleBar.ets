/**
 * The session bar. While windowed it sits where the window's title bar was (the system's three buttons float over
 * its right end, `buttonsInset` wide); while fullscreen it is a capsule that comes down from the top edge and carries
 * its own window buttons. Protocol-neutral: the session supplies a name, a quality line, an optional segment and a
 * list of actions.
 */
import {
  SessionBarAction, SessionChromeActionFit, SessionQualityTone, SESSION_TITLE_BAR_HEIGHT, sessionChromeActionFit
} from '../../services/SessionChromePolicy';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppMotion } from '../../common/Theme';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { SESSION_TOOLBAR_LABELS_KEY, normalizeSessionToolbarLabels } from '../../services/SessionToolbarSettings';

// The same light frosted glass and dark ink as the session rail and panel.
const ACTION_WIDTH: number = 78;
const ICON_WIDTH: number = 34;
const SEGMENT_CELL: number = 54;
/** Before the name and the quality line have been measured, what they are taken to need. */
const LEFT_GUESS: number = 300;
/** The bar keeps at least this much empty to drag the window by. */
const DRAG_ROOM: number = 24;
/** A button's face on the bar; its touch area takes the bar's whole height. */
const BUTTON_HEIGHT: number = 28;
/** The quiet status dot: no glass tone has this grey. */
const QUALITY_QUIET: string = '#8B93A7';

@Component
export struct SessionTitleBar {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  /** 会话工具栏 › 按钮文字. */
  @StorageProp(SESSION_TOOLBAR_LABELS_KEY) labelsMode: string = 'auto';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Prop hostLabel: string = '';
  @Prop qualityText: string = '';
  @Prop qualityTone: SessionQualityTone = 'quiet';
  /** Capsule that comes down from the top edge instead of the window's title bar. */
  @Prop floating: boolean = false;
  /** The capsule floats over a fullscreen window (its button leaves fullscreen), else over a windowed one. */
  @Prop inFullscreen: boolean = true;
  /** 更多 always carries 窗口与会话栏, which opens the window chrome chooser. */
  @Prop chromeModeEntry: boolean = false;
  /** Vp at the right end left to the system's window buttons. */
  @Prop buttonsInset: number = 0;
  @Prop barWidth: number = 0;
  @Prop segmentLabels: Array<string> = [];
  @Prop segmentIndex: number = -1;
  @Prop actions: Array<SessionBarAction> = [];
  @Prop inspectorOpen: boolean = false;
  @Prop pinned: boolean = false;
  /** The button the pointer is over: it lifts a little, as the rail's lens does under a finger. */
  @State private hoverId: string = '';
  /** The button a finger or the mouse is pressing: it darkens and gives a little. */
  @State private pressId: string = '';
  /** Measured widths of the name and of the quality line. */
  @State private nameWidth: number = 0;
  @State private qualityWidth: number = 0;
  onSegment: (index: number) => void = (_index: number): void => {};
  onAction: (id: string) => void = (_id: string): void => {};
  onQuality: () => void = (): void => {};
  onInspector: () => void = (): void => {};
  onFullscreen: () => void = (): void => {};
  onPin: () => void = (): void => {};
  onMinimize: () => void = (): void => {};
  onClose: () => void = (): void => {};
  onDragWindow: () => void = (): void => {};
  onHoverChange: (hovered: boolean) => void = (_hovered: boolean): void => {};
  onChromeMode: () => void = (): void => {};

  private toneColor(): string {
    return this.qualityTone === 'good' ? this.gt().good : (this.qualityTone === 'warn' ? this.gt().warn :
      (this.qualityTone === 'bad' ? this.gt().danger : QUALITY_QUIET));
  }

  private segmentWidth(): number {
    return this.segmentLabels.length > 0 ? this.segmentLabels.length * SEGMENT_CELL + 4 + 10 : 0;
  }

  /** Vp left for the action buttons once the name, the quality line and the right-hand group have theirs. */
  private actionRoom(): number {
    const right: number = (this.floating ? 4 : 2) * ICON_WIDTH + this.buttonsInset + 16;
    const left: number = this.nameWidth > 0 && this.qualityWidth > 0 ? this.nameWidth + this.qualityWidth : LEFT_GUESS;
    return this.barWidth - left - DRAG_ROOM - this.segmentWidth() - right;
  }

  /** As many actions as the room takes, as icons when that shows more; 更多 is always there with 窗口与会话栏. */
  private actionFit(): SessionChromeActionFit {
    return sessionChromeActionFit(this.actions.length, ACTION_WIDTH, ICON_WIDTH, this.actionRoom(), ICON_WIDTH + 6,
      this.chromeModeEntry, normalizeSessionToolbarLabels(this.labelsMode));
  }

  private shownCount(): number { return this.actionFit().count; }

  private shownActions(): Array<SessionBarAction> { return this.actions.slice(0, this.shownCount()); }

  private moreActions(): Array<SessionBarAction> { return this.actions.slice(this.shownCount()); }

  private moreMenu(): Array<MenuElement> {
    const items: Array<MenuElement> = [];
    const more: Array<SessionBarAction> = this.moreActions();
    for (let i: number = 0; i < more.length; i++) {
      const id: string = more[i].id;
      items.push({ value: more[i].label, action: (): void => { this.onAction(id); } });
    }
    if (this.chromeModeEntry) {
      items.push({
        value: t('common.session_window_chrome.menu_entry', undefined, '窗口与会话栏…', this.i18nRevision),
        action: (): void => { this.onChromeMode(); }
      });
    }
    return items;
  }

  private setHover(id: string, hovered: boolean): void {
    if (hovered) {
      this.hoverId = id;
    } else if (this.hoverId === id) {
      this.hoverId = '';
    }
  }

  private setPress(id: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressId = id; }
    if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.pressId === id) { this.pressId = ''; }
  }

  /** A button's fill: raised while on, darker while pressed, a faint lift under the pointer, else clear. */
  private buttonFill(id: string, active: boolean): string {
    if (this.pressId === id) { return this.gt().keyPressed; }
    if (active) { return this.gt().chipOn; }
    return this.hoverId === id ? this.gt().subtle : 'rgba(127,127,127,0)';
  }

  private buttonScale(id: string, hoverLift: number): number {
    if (this.pressId === id) { return 0.96; }
    return this.hoverId === id ? hoverLift : 1;
  }

  /** The bar's whole height around a 28vp button, so it is easy to hit with a finger too. */
  private buttonRegion(): Rectangle {
    const slack: number = Math.max(0, (SESSION_TITLE_BAR_HEIGHT - BUTTON_HEIGHT) / 2);
    return { x: 0, y: -slack, width: '100%', height: BUTTON_HEIGHT + slack * 2 };
  }

  @Builder
  iconButton(symbol: Resource, label: string, active: boolean, action: () => void) {
    Stack() {
      SymbolGlyph(symbol).fontSize(AppSize.iconSm).fontColor([this.gt().ink])
    }
    .width(ICON_WIDTH - 4).height(BUTTON_HEIGHT).borderRadius(AppRadius.sm).margin({ left: AppSpace.xxs, right: AppSpace.xxs })
    .backgroundColor(this.buttonFill(label, active))
    .shadow(active ? { radius: 6, color: 'rgba(0,0,0,0.10)', offsetY: 1 } : { radius: 0 })
    .scale({ x: this.buttonScale(label, 1.06), y: this.buttonScale(label, 1.06) })
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .responseRegion(this.buttonRegion())
    .accessibilityText(label)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(active)
    .onHover((hovered: boolean): void => { this.setHover(label, hovered); })
    .onTouch((event: TouchEvent): void => { this.setPress(label, event); })
    .onClick((): void => { action(); })
  }

  @Builder
  actionButton(item: SessionBarAction, compact: boolean) {
    if (compact) {
      this.iconButton(item.symbol, item.label, item.active, (): void => { this.onAction(item.id); })
    } else {
      this.labelledActionButton(item)
    }
  }

  @Builder
  labelledActionButton(item: SessionBarAction) {
    Row() {
      SymbolGlyph(item.symbol).fontSize(AppSize.iconSm).fontColor([this.gt().ink])
      Text(item.label).fontSize(AppType.caption.size).fontColor(this.gt().ink).margin({ left: AppSpace.xs }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxFontScale(AppType.denseMaxFontScale)
    }
    .height(BUTTON_HEIGHT).padding({ left: AppSpace.md, right: AppSpace.md }).borderRadius(AppRadius.sm)
    .margin({ left: AppSpace.xxs, right: AppSpace.xxs })
    .backgroundColor(this.buttonFill(item.id, item.active))
    .shadow(item.active ? { radius: 6, color: 'rgba(0,0,0,0.10)', offsetY: 1 } : { radius: 0 })
    .scale({ x: this.buttonScale(item.id, 1.04), y: this.buttonScale(item.id, 1.04) })
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .responseRegion(this.buttonRegion())
    .accessibilityGroup(true)
    .accessibilityText(item.label)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(item.active)
    .onHover((hovered: boolean): void => { this.setHover(item.id, hovered); })
    .onTouch((event: TouchEvent): void => { this.setPress(item.id, event); })
    .onClick((): void => { this.onAction(item.id); })
  }

  build() {
    Row() {
      // Name and quality: also the handle the window is dragged by.
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.display')).fontSize(AppSize.iconXs).fontColor([this.gt().ink])
        }.width(22).height(22).borderRadius(AppRadius.sm).backgroundColor(this.gt().track)
        Text(this.hostLabel).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.gt().ink)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
          .constraintSize({ maxWidth: 150 }).margin({ left: AppSpace.md })
      }
      .height('100%').padding({ left: AppSpace.lg, right: AppSpace.md })
      .onAreaChange((_old: Area, area: Area): void => { this.nameWidth = Number(area.width); })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.onDragWindow(); }
      })

      Row() {
        Circle().width(7).height(7).fill(this.toneColor())
        Text(this.qualityText).fontSize(AppType.caption.size).fontColor(this.gt().ink2).margin({ left: AppSpace.sm })
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
      }
      .height(24).padding({ left: AppSpace.md, right: AppSpace.md }).borderRadius(AppRadius.full)
      .onAreaChange((_old: Area, area: Area): void => { this.qualityWidth = Number(area.width); })
      .backgroundColor(this.hoverId === 'quality' ? this.gt().keyPressed : this.gt().track)
      .responseRegion(this.buttonRegion())
      .accessibilityGroup(true)
      .accessibilityText(t('common.sessiontitlebar.676df1', undefined, '连接状态：', this.i18nRevision) + this.qualityText)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onHover((hovered: boolean): void => { this.setHover('quality', hovered); })
      .onClick((): void => { this.onQuality(); })

      Row()
        .layoutWeight(1).height('100%')
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Down) { this.onDragWindow(); }
        })
        .gesture(TapGesture({ count: 2 }).onAction((): void => { this.onFullscreen(); }))

      if (this.segmentLabels.length > 0) {
        // The app's capsule slider, sized to the bar: 22vp options in a 28vp track.
        Row() {
          SlidingSegment({
            labels: this.segmentLabels,
            selected: this.segmentIndex,
            tone: SlidingSegmentTone.NEUTRAL,
            itemHeight: BUTTON_HEIGHT - 6,
            // The glass colours, as the old segment had: the bar floats over the remote picture.
            trackColor: this.gt().track, pillColor: this.gt().chipOn, inkColor: this.gt().ink, ink2Color: this.gt().ink2,
            onSelect: (index: number): void => { this.onSegment(index); },
            // The old cells reported a tap on the chosen one too.
            onReselect: (index: number): void => { this.onSegment(index); }
          })
        }
        .width(this.segmentLabels.length * SEGMENT_CELL + 4).height(BUTTON_HEIGHT).margin({ right: AppSpace.md })
      }

      ForEach(this.shownActions(), (item: SessionBarAction): void => {
        this.actionButton(item, this.actionFit().compact)
      }, (item: SessionBarAction): string => item.id + (item.active ? '*' : '') + item.label +
        (this.actionFit().compact ? '#' : ''))

      if (this.moreActions().length > 0 || this.chromeModeEntry) {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm).fontColor([this.gt().ink])
        }
        .width(ICON_WIDTH - 4).height(BUTTON_HEIGHT).borderRadius(AppRadius.sm)
        .margin({ left: AppSpace.xxs, right: AppSpace.xxs })
        .backgroundColor(this.buttonFill('more', false))
        .responseRegion(this.buttonRegion())
        .accessibilityText(t('common.sessiontitlebar.77836d', undefined, '更多操作', this.i18nRevision))
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onHover((hovered: boolean): void => { this.setHover('more', hovered); })
        .onTouch((event: TouchEvent): void => { this.setPress('more', event); })
        .bindMenu(this.moreMenu())
      }

      Row()
        .layoutWeight(1).height('100%')
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Down) { this.onDragWindow(); }
        })
        .gesture(TapGesture({ count: 2 }).onAction((): void => { this.onFullscreen(); }))

      this.iconButton($r('sys.symbol.slider_horizontal_2'), t('common.sessiontitlebar.75c2e6', undefined, '侧面板', this.i18nRevision), this.inspectorOpen,
        (): void => { this.onInspector(); })
      if (this.floating) {
        this.iconButton(this.pinned ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'),
          this.pinned ? t('common.sessiontitlebar.09250f', undefined, '取消固定', this.i18nRevision) : t('common.sessiontitlebar.05ee79', undefined, '固定会话栏', this.i18nRevision), this.pinned, (): void => { this.onPin(); })
        if (this.inFullscreen) {
          this.iconButton($r('sys.symbol.arrow_down_right_and_arrow_up_left'), t('common.sessiontitlebar.a170c5', undefined, '退出全屏', this.i18nRevision), false,
            (): void => { this.onFullscreen(); })
        } else {
          this.iconButton($r('sys.symbol.arrow_up_left_and_arrow_down_right'), t('common.sessiontitlebar.93c44f', undefined, '全屏', this.i18nRevision), false,
            (): void => { this.onFullscreen(); })
        }
        this.iconButton($r('sys.symbol.minus'), t('common.sessiontitlebar.ca8223', undefined, '最小化', this.i18nRevision), false, (): void => { this.onMinimize(); })
        this.iconButton($r('sys.symbol.xmark'), t('common.sessiontitlebar.ac7f6d', undefined, '断开并关闭', this.i18nRevision), false, (): void => { this.onClose(); })
      } else {
        this.iconButton($r('sys.symbol.arrow_up_left_and_arrow_down_right'), t('common.sessiontitlebar.93c44f', undefined, '全屏', this.i18nRevision), false,
          (): void => { this.onFullscreen(); })
      }
      // The system's own three buttons float here while windowed.
      Blank().width(this.buttonsInset + (this.floating ? AppSpace.md : AppSpace.sm))
    }
    .width('100%').height(SESSION_TITLE_BAR_HEIGHT)
    // Windowed it is the window's own title bar; fullscreen it floats over the picture as a pane of frosted glass.
    .backgroundColor(this.floating ? 'rgba(255,255,255,0)' : this.gt().barFill)
    .backgroundEffect({ radius: this.floating ? 60 : 0, saturation: this.gt().dark ? 1.6 : 1.9,
      brightness: this.gt().dark ? 0.86 : 1.06,
      color: this.floating ? 'rgba(' + this.gt().glassRgb + ',0.64)' : 'rgba(255,255,255,0)' })
    .linearGradient(this.floating ? this.gt().sheen :
      { angle: 180, colors: [[this.gt().dark ? '#14FFFFFF' : '#66FFFFFF', 0], ['#00FFFFFF', 1]] })
    .borderRadius(this.floating ? AppRadius.xxl : 0)
    .border(this.floating ? this.gt().rim : { width: { bottom: AppStroke.thin }, color: this.gt().hairline })
    .shadow(this.floating ? this.gt().menuShadow : { radius: 0 })
    .clip(true)
    .onHover((hovered: boolean): void => { this.onHoverChange(hovered); })
    // Nothing on the bar reaches the remote picture under it.
    .onMouse((event: MouseEvent): void => { event.stopPropagation(); })
  }
}
