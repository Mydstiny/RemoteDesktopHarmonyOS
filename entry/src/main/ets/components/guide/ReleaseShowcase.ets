import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill, appUiLayer } from '../../common/AppUiColorPolicy';
import { AppIconButton } from '../ui/AppIconButton';
import { ReleaseNotePage } from '../../services/ReleaseNotesRegistry';
import {
  releaseFixes,
  releaseNoteExpandable,
  releaseOtherChanges,
  releaseSpotlights,
  releaseSpotlightStep,
  releaseTagHues,
  releaseTagSummary,
  ReleaseTagCount
} from '../../services/ReleaseShowcasePolicy';
import { startupOnboardingHaptics } from '../../services/StartupOnboardingHaptics';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

const WIDE_LAYOUT_MIN_WIDTH: number = 560;
/** Room under the last card for the floating button (its height and a gap). */
const FLOATING_ACTION_ROOM: number = 72;
/** Below the last card: the floating button's mist (+24) and the list's bottom fade, so the last line reads in full. */
const SCROLL_END_CLEARANCE: number = 24 + 30 + 12;
/** The pictures are rendered at 16:10. */
const SPOTLIGHT_RATIO: number = 1.6;
const SPOTLIGHT_INTERVAL_MS: number = 5200;
/**
 * The button and version mark keep their own blue to violet, not the theme colour: white text stays readable on pale
 * accents (mint, sand), where the accent-led gradient washed it out.
 */
const ACTION_FROM: string = '#3E6BFF';
const ACTION_TO: string = '#7B5CFF';
/** The pager arrows draw 32vp and take taps over 44vp. */
const ARROW_INSET: number = (AppSize.minTouchTarget - AppSize.controlSm) / 2;

function tint(color: string, alpha: string): string {
  return /^#[0-9A-Fa-f]{6}$/.test(color) ? '#' + alpha + color.substring(1) : color;
}

/**
 * 更新说明. The release's headlines lead as a carousel of rendered pictures, with the shown one's details under it
 * (beside it on wide windows); every other change follows in a grouped list whose rows open in place, and the fixes
 * close the list in a group of their own. A release without pictures shows the grouped list alone. Used after an
 * update and from 「设置 → 本版本更新日志」.
 */
@Component
export struct ReleaseShowcase {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** A 设置 → 教程 replay's theme ('light' / 'dark'); '' follows the app. Never written to AppStorage. */
  @Prop @Watch('syncTheme') themeOverride: string = '';
  @State theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop version: string = '';
  @Prop headline: string = '';
  @Prop items: ReleaseNotePage[] = [];
  @Prop primaryLabel: string = t('guide_release.releaseshowcase.1fc1af', undefined, '继续');
  @Prop showClose: boolean = false;
  /** True when hosted inside GuidePage's floating Liquid-Glass card over the bokeh backdrop. */
  @Prop glassSurface: boolean = false;
  /** The primary action is deciding what comes next: the button shows progress and ignores taps. */
  @Prop busy: boolean = false;
  onPrimary: () => void = (): void => {};
  onClose: () => void = (): void => {};
  @State areaWidth: number = 360;
  @State entered: boolean = false;
  /** The headline shown in the carousel. */
  @State spotIndex: number = 0;
  /**
   * The reader touched the carousel: it stops turning by itself. Under the system's reduced motion it never starts.
   */
  @State spotHeld: boolean = !AppMotion.loopAllowed();
  /** The change opened in the list ('' none); one at a time, a second tap closes it. */
  @State expandedId: string = '';
  /** The row or arrow under the pointer / under a finger ('' none). */
  @State private hoveredId: string = '';
  @State private pressedId: string = '';
  private spotController: SwiperController = new SwiperController();

  private syncTheme(): void {
    this.theme = this.themeOverride === 'light' || this.themeOverride === 'dark' ? this.themeOverride : this.appTheme;
  }

  aboutToAppear(): void {
    this.syncTheme();
    setTimeout((): void => { this.entered = true; }, 30);
  }

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private wide(): boolean { return this.areaWidth >= WIDE_LAYOUT_MIN_WIDTH; }
  private hues(note: ReleaseNotePage): string[] { return releaseTagHues(note.tag ?? '', this.accent); }
  private spots(): ReleaseNotePage[] { return releaseSpotlights(this.items); }
  private others(): ReleaseNotePage[] { return releaseOtherChanges(this.items); }
  private fixes(): ReleaseNotePage[] { return releaseFixes(this.items); }
  private shownSpot(): ReleaseNotePage[] {
    const spots: ReleaseNotePage[] = this.spots();
    return spots.length === 0 ? [] : [spots[Math.min(this.spotIndex, spots.length - 1)]];
  }
  /** Entrance of one block: fades and rises in after `delay`; at once under reduced motion. */
  private enter(delay: number): AnimateParam {
    return {
      duration: AppMotion.duration(AppMotion.emphasized),
      delay: AppMotion.delay(delay),
      curve: AppMotion.easeEnter
    };
  }
  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }
  private layered(base: string, id: string): string {
    if (this.pressedId === id) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoveredId === id) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }
  private trackHover(id: string, isHover: boolean): void {
    if (isHover) { this.hoveredId = id; } else if (this.hoveredId === id) { this.hoveredId = ''; }
  }
  private trackPress(id: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressedId = id; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressedId = ''; }
  }

  private toggle(note: ReleaseNotePage): void {
    if (!releaseNoteExpandable(note)) { return; }
    if (this.glassSurface) { startupOnboardingHaptics.playCardTap(); }
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
      this.expandedId = this.expandedId === note.id ? '' : note.id;
    });
  }

  private step(delta: number): void {
    if (this.glassSurface) { startupOnboardingHaptics.playCardTap(); }
    this.spotHeld = true;
    this.spotController.changeIndex(releaseSpotlightStep(this.spotIndex, delta, this.spots().length), true);
  }

  private bottomFadeBase(): string {
    if (!this.glassSurface) { return this.pal().sheetBg; }
    return this.theme === 'dark' ? '#0E1A2E' : '#F4FAFF';
  }
  private listCardFill(): string {
    if (!this.glassSurface) { return this.pal().card; }
    return this.theme === 'dark' ? '#2618284A' : '#BDFFFFFF';
  }
  private listCardBorder(): string {
    if (!this.glassSurface) { return this.pal().cardBorder; }
    return this.theme === 'dark' ? '#36A0CEFF' : '#D6FFFFFF';
  }

  @Builder private icon(note: ReleaseNotePage, size: number, glyphSize: number, radius: number) {
    Column() {
      if (note.glyph !== undefined) {
        SymbolGlyph(note.glyph).fontSize(glyphSize).fontColor([Color.White])
      } else {
        Image(note.symbol).width(glyphSize).height(glyphSize).fillColor(Color.White)
      }
    }
    .width(size).height(size).borderRadius(radius).justifyContent(FlexAlign.Center)
    .linearGradient({ angle: 135, colors: [[this.hues(note)[0], 0], [this.hues(note)[1], 1]] })
    .shadow({ radius: size / 4, color: tint(this.hues(note)[0], '45'), offsetY: size / 12 })
    .accessibilityLevel('no')
  }

  @Builder private tagChip(tag: string, hue: string) {
    Text(tag).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(hue).fontFamily(AppConfig.fontFamily)
      .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xxs, bottom: AppSpace.xxs })
      .borderRadius(AppRadius.sm).maxFontScale(AppType.denseMaxFontScale)
      .backgroundColor(tint(hue, '1F'))
  }

  /** Version, product name and the headline, set straight on the sheet. */
  @Builder private hero() {
    Column() {
      Column({ space: AppSpace.md }) {
        Row({ space: AppSpace.md }) {
          Text(t('guide_release.releaseshowcase.393e76', undefined, '版本 ', this.i18nRevision) + this.version).fontSize(AppType.caption.size).fontWeight(AppWeight.bold).fontColor(Color.White)
            .fontFamily(AppConfig.fontFamily)
            .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.xs, bottom: AppSpace.xs })
            .borderRadius(AppRadius.full)
            .linearGradient({ angle: 100, colors: [[ACTION_FROM, 0], [ACTION_TO, 1]] })
          if (this.spots().length > 0) {
            Text(t('guide_release.releaseshowcase.f685c6', undefined, '重大更新', this.i18nRevision)).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(ACTION_TO)
              .fontFamily(AppConfig.fontFamily)
              .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
              .borderRadius(AppRadius.full)
              .backgroundColor(tint(ACTION_TO, '1F'))
          }
        }
        Text('RemoteDesktop ' + this.version).fontSize(this.wide() ? AppType.display.size : AppType.title1.size)
          .lineHeight(this.wide() ? AppType.display.lineHeight : AppType.title1.lineHeight)
          .fontWeight(AppWeight.bold).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
          .maxLines(1).minFontSize(AppType.title3.size).maxFontSize(AppType.display.size)
        if (this.headline.length > 0) {
          Text(this.headline).fontSize(AppType.callout.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
            .lineHeight(AppType.callout.lineHeight).width('100%')
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(releaseTagSummary(this.items), (entry: ReleaseTagCount): void => {
            Row({ space: AppSpace.xs }) {
              Circle().width(7).height(7).fill(releaseTagHues(entry.tag, this.accent)[0])
              Text(entry.tag + ' ' + entry.count.toString()).fontSize(AppType.caption.size).fontColor(this.pal().text2)
                .fontFamily(AppConfig.fontFamily)
            }
            .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
            .borderRadius(AppRadius.full).margin({ right: AppSpace.sm, top: AppSpace.xxs })
            .backgroundColor(this.pal().surface)
          }, (entry: ReleaseTagCount): string => entry.tag + entry.count.toString())
        }.width('100%')
      }
      .width('100%').alignItems(HorizontalAlign.Start)
      .padding({ top: AppSpace.md, bottom: AppSpace.sm, left: AppSpace.xs, right: AppSpace.xs })
      .opacity(this.entered ? 1 : 0).translate({ y: this.entered ? 0 : 12 })
      .animation(this.enter(0))
    }.width('100%')
  }

  /**
   * The pictures, one headline each; swipe, tap the arrows or let it turn by itself until touched. It never turns by
   * itself while the system asks for reduced motion.
   */
  @Builder private spotlightPictures() {
    Swiper(this.spotController) {
      ForEach(this.spots(), (note: ReleaseNotePage): void => {
        Image(note.image).width('100%').height('100%').objectFit(ImageFit.Cover).borderRadius(AppRadius.xxl)
          .draggable(false).accessibilityText(note.title + t('guide_release.releaseshowcase.09a40b', undefined, '示意图', this.i18nRevision))
      }, (note: ReleaseNotePage): string => note.id)
    }
    .width('100%').aspectRatio(SPOTLIGHT_RATIO).borderRadius(AppRadius.xxl).clip(true)
    .index(this.spotIndex).loop(true).indicator(false)
    .duration(AppMotion.duration(AppMotion.long)).curve(AppMotion.easeStandard)
    .autoPlay(this.spots().length > 1 && !this.spotHeld).interval(SPOTLIGHT_INTERVAL_MS)
    .shadow({ radius: 28, color: '#33101830', offsetY: 12 })
    .onTouch((event: TouchEvent): void => { if (event.type === TouchType.Down) { this.spotHeld = true; } })
    .onChange((index: number): void => {
      this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => { this.spotIndex = index; });
    })
  }

  /** Arrows and one mark per headline; the shown one is a long capsule. Every part takes taps over 44vp. */
  @Builder private spotlightPager() {
    Row({ space: AppSpace.md }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(AppSize.iconSm).fontColor([this.pal().text2])
          .accessibilityLevel('no')
      }
      .width(AppSize.controlSm).height(AppSize.controlSm).borderRadius(AppRadius.full)
      .backgroundColor(this.layered(this.pal().surface, '#prev'))
      .responseRegion({ x: -ARROW_INSET, y: -ARROW_INSET, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
      .focusable(true).focusBox(this.focusRing()).accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(t('guide_release.releaseshowcase.208374', undefined, '上一项', this.i18nRevision)).onClick((): void => { this.step(-1); })
      .onHover((isHover: boolean): void => { this.trackHover('#prev', isHover); })
      .onTouch((event: TouchEvent): void => { this.trackPress('#prev', event); })
      Row() {
        ForEach(this.spots(), (note: ReleaseNotePage, index: number): void => {
          Column() {
            Column()
              .width(index === this.spotIndex ? 22 : 7).height(7).borderRadius(AppRadius.xs)
              .backgroundColor(index === this.spotIndex ? this.hues(note)[0] : this.pal().divider)
              .animation(AppMotion.ease(AppMotion.standard))
          }
          .height(AppSize.minTouchTarget).padding({ left: AppSpace.xs, right: AppSpace.xs })
          .justifyContent(FlexAlign.Center)
          .focusable(true).focusBox(this.focusRing())
          .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityText(t('guide_release.guideshowcase.f49534', undefined, '第 ', this.i18nRevision) + (index + 1).toString() + t('guide_release.releaseshowcase.2e2f52', undefined, ' 项，共 ', this.i18nRevision) + this.spots().length.toString() + t('guide_release.releaseshowcase.33897e', undefined, ' 项，', this.i18nRevision) + note.title)
          .accessibilitySelected(index === this.spotIndex)
          .onClick((): void => { this.spotHeld = true; this.spotController.changeIndex(index, true); })
        }, (note: ReleaseNotePage): string => 'dot-' + note.id)
      }
      Stack() {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconSm).fontColor([this.pal().text2])
          .accessibilityLevel('no')
      }
      .width(AppSize.controlSm).height(AppSize.controlSm).borderRadius(AppRadius.full)
      .backgroundColor(this.layered(this.pal().surface, '#next'))
      .responseRegion({ x: -ARROW_INSET, y: -ARROW_INSET, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
      .focusable(true).focusBox(this.focusRing()).accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(t('guide_release.releaseshowcase.b2b4a7', undefined, '下一项', this.i18nRevision)).onClick((): void => { this.step(1); })
      .onHover((isHover: boolean): void => { this.trackHover('#next', isHover); })
      .onTouch((event: TouchEvent): void => { this.trackPress('#next', event); })
    }.justifyContent(FlexAlign.Center)
  }

  /** The shown headline's title, summary and details; it fades across when the picture turns. */
  @Builder private spotlightDetails() {
    ForEach(this.shownSpot(), (note: ReleaseNotePage): void => {
      Column({ space: AppSpace.md }) {
        Row({ space: AppSpace.md }) {
          if ((note.tag ?? '').length > 0) { this.tagChip(note.tag ?? '', this.hues(note)[0]) }
          Text((this.spotIndex + 1).toString() + ' / ' + this.spots().length.toString()).fontSize(AppType.caption.size)
            .fontColor(this.pal().text3).fontFamily(AppConfig.fontFamily)
        }
        Text(note.title).fontSize(this.wide() ? AppType.title2.size : AppType.title3.size)
          .lineHeight(this.wide() ? AppType.title2.lineHeight : AppType.title3.lineHeight)
          .fontWeight(AppWeight.bold).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
        Text(note.desc).fontSize(AppType.body.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
          .lineHeight(AppType.body.lineHeight).width('100%')
        Column({ space: AppSpace.md }) {
          ForEach(note.points ?? [], (point: string): void => {
            Row({ space: AppSpace.md }) {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(AppSize.iconSm).fontColor([this.hues(note)[0]])
                .margin({ top: AppSpace.xxs }).accessibilityLevel('no')
              Text(point).fontSize(AppType.footnote.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
                .lineHeight(AppType.body.lineHeight).layoutWeight(1)
            }.width('100%').alignItems(VerticalAlign.Top)
          }, (point: string): string => point)
        }.width('100%').margin({ top: AppSpace.xxs })
      }
      .width('100%').alignItems(HorizontalAlign.Start)
      .transition(AppMotion.reduced() ? TransitionEffect.OPACITY :
        TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 14 })))
    }, (note: ReleaseNotePage): string => 'detail-' + note.id)
  }

  @Builder private spotlight() {
    Column({ space: AppSpace.lg }) {
      if (this.wide()) {
        Row({ space: AppSpace.xxl }) {
          Column({ space: AppSpace.lg }) {
            this.spotlightPictures()
            if (this.spots().length > 1) { this.spotlightPager() }
          }.layoutWeight(1.35)
          Column() { this.spotlightDetails() }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else {
        this.spotlightPictures()
        if (this.spots().length > 1) { this.spotlightPager() }
        this.spotlightDetails()
      }
    }
    .width('100%').padding(this.wide() ? AppSpace.xl : AppSpace.lg).borderRadius(28)
    .backgroundColor(this.pal().card).border({ width: AppStroke.hairline, color: this.pal().cardBorder })
    .opacity(this.entered ? 1 : 0).translate({ y: this.entered ? 0 : 18 })
    .animation(this.enter(90))
  }

  /** One change in a group: icon, title, tag and summary; a tap opens its details in place. */
  @Builder private changeRow(note: ReleaseNotePage, last: boolean) {
    Column() {
      Row({ space: AppSpace.lg }) {
        this.icon(note, AppSize.controlMd, AppSize.iconMd, AppRadius.lg)
        Column({ space: AppSpace.xs }) {
          Row({ space: AppSpace.md }) {
            Text(note.title).fontSize(AppType.callout.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
              .fontFamily(AppConfig.fontFamily).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)
            if ((note.tag ?? '').length > 0) { this.tagChip(note.tag ?? '', this.hues(note)[0]) }
          }
          Text(note.desc).fontSize(AppType.footnote.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
            .lineHeight(AppType.footnote.lineHeight)
            .maxLines(this.expandedId === note.id ? 6 : 2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (releaseNoteExpandable(note)) {
          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
            .rotate({ angle: this.expandedId === note.id ? 180 : 0 })
            .animation(AppMotion.ease(AppMotion.standard))
            .accessibilityLevel('no')
        }
      }.width('100%').alignItems(VerticalAlign.Top)
      if (this.expandedId === note.id) {
        Column({ space: 8 }) {
          ForEach(note.points ?? [], (point: string): void => {
            Row({ space: AppSpace.md }) {
              Circle().width(6).height(6).fill(this.hues(note)[0]).margin({ top: 7 })
              Text(point).fontSize(AppType.footnote.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
                .lineHeight(AppType.body.lineHeight).layoutWeight(1)
            }.width('100%').alignItems(VerticalAlign.Top)
          }, (point: string): string => point)
        }
        .width('100%').padding({ left: AppSize.controlMd + AppSpace.lg, top: AppSpace.md })
        .transition(AppMotion.reduced() ? TransitionEffect.OPACITY :
          TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -6 })))
      }
      if (!last) { Divider().color(this.pal().divider).margin({ left: AppSize.controlMd + AppSpace.lg, top: AppSpace.lg }) }
    }
    .width('100%').padding({ top: AppSpace.lg, bottom: last ? AppSpace.lg : 0 })
    .backgroundColor(releaseNoteExpandable(note) ? this.layered('rgba(0,0,0,0)', note.id) : 'rgba(0,0,0,0)')
    .focusable(releaseNoteExpandable(note)).focusBox(this.focusRing())
    .onHover((isHover: boolean): void => { this.trackHover(note.id, isHover && releaseNoteExpandable(note)); })
    .onTouch((event: TouchEvent): void => { if (releaseNoteExpandable(note)) { this.trackPress(note.id, event); } })
    .onClick((): void => { this.toggle(note); })
    .accessibilityGroup(true)
    .accessibilityRole(releaseNoteExpandable(note) ? AccessibilityRoleType.BUTTON : AccessibilityRoleType.COLUMN)
    .accessibilityText(note.title + (note.tag !== undefined && note.tag.length > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + note.tag : '') + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) +
      note.desc + (releaseNoteExpandable(note) ? (this.expandedId === note.id ? t('guide_release.releaseshowcase.b71dd1', undefined, '，已展开，点按收起', this.i18nRevision) : t('guide_release.releaseshowcase.cfd204', undefined, '，点按展开详细内容', this.i18nRevision)) : ''))
  }

  @Builder private group(title: string, notes: ReleaseNotePage[], order: number) {
    Column() {
      Text(title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text3)
        .fontFamily(AppConfig.fontFamily).width('100%').padding({ left: AppSpace.sm, bottom: AppSpace.md })
      Column() {
        ForEach(notes, (note: ReleaseNotePage, index: number): void => {
          this.changeRow(note, index === notes.length - 1)
        }, (note: ReleaseNotePage): string => note.id)
      }
      .width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl }).borderRadius(AppRadius.xxxl).clip(true)
      .backgroundColor(this.listCardFill()).border({ width: AppStroke.hairline, color: this.listCardBorder() })
    }
    .width('100%')
    .opacity(this.entered ? 1 : 0).translate({ y: this.entered ? 0 : 16 })
    .animation(this.enter(160 + order * 70))
  }

  build() {
    Column() {
      Row() {
        Text(t('guide_release.releaseshowcase.c62021', undefined, '更新说明', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text3)
          .fontFamily(AppConfig.fontFamily)
        Blank()
        if (this.showClose) {
          AppIconButton({ themeOverride: this.themeOverride, symbol: $r('sys.symbol.xmark'), label: t('guide_release.releaseshowcase.6c14bd', undefined, '关闭', this.i18nRevision), diameter: AppSize.controlSm,
            iconSize: AppSize.iconSm, onTap: (): void => { this.onClose(); } })
        }
      }.width('100%').height(AppSize.minTouchTarget)
      // The button floats over the list (the list scrolls under it) instead of a bar that cut the cards off.
      Stack({ alignContent: Alignment.Bottom }) {
        Scroll() {
          Column({ space: AppSpace.xl }) {
            this.hero()
            if (this.spots().length > 0) { this.spotlight() }
            if (this.others().length > 0) {
              this.group(this.spots().length > 0 ? t('guide_release.releaseshowcase.d95b96', undefined, '还有这些更新', this.i18nRevision) : t('guide_release.releaseshowcase.1b6f28', undefined, '新功能与改进', this.i18nRevision), this.others(), 0)
            }
            if (this.fixes().length > 0) { this.group(t('guide_release.releaseshowcase.1316f9', undefined, '问题修复', this.i18nRevision), this.fixes(), 1) }
            Text(t('guide_release.releaseshowcase.b25f11', undefined, '可在「设置 → 教程 → 本版本更新日志」随时回看', this.i18nRevision)).fontSize(AppType.caption.size)
              .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
              .fontFamily(AppConfig.fontFamily).width('100%').textAlign(TextAlign.Center)
          }.width('100%').padding({ top: 10, bottom: FLOATING_ACTION_ROOM + SCROLL_END_CLEARANCE })
        }.width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top).edgeEffect(EdgeEffect.Spring)
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(30) })
        // Reading on: the carousel stops turning, so the details under it no longer change height while read.
        .onScrollStart((): void => { this.spotHeld = true; })
        // A soft mist under the floating action, on an opaque sheet only. On the startup glass the list already fades at
        // its edge, and this band's square ends showed as white blocks at the card's bottom corners (2026-12-09).
        if (!this.glassSurface) {
          Column().width('100%').height(FLOATING_ACTION_ROOM + 24).hitTestBehavior(HitTestMode.Transparent)
            .linearGradient({
              angle: 180,
              colors: [
                [tint(this.bottomFadeBase(), '00'), 0],
                [tint(this.bottomFadeBase(), '68'), 0.56],
                [tint(this.bottomFadeBase(), 'D9'), 1]
              ]
            })
        }
        // The release's own blue to violet with white text, in both themes (see ACTION_FROM).
        Button() {
          Row({ space: AppSpace.md }) {
            if (this.busy) {
              LoadingProgress().width(AppSize.spinnerSm).height(AppSize.spinnerSm).color(Color.White)
                .accessibilityLevel('no')
            }
            Text(this.primaryLabel).fontSize(AppType.callout.size).fontWeight(AppWeight.bold).fontColor(Color.White)
              .fontFamily(AppConfig.fontFamily).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
          }
        }.width('100%').height(AppSize.controlXl).borderRadius(AppRadius.full).enabled(!this.busy)
          .accessibilityText(this.primaryLabel)
          .linearGradient({ angle: 100, colors: [[ACTION_FROM, 0], [ACTION_TO, 1]] })
          .shadow({ radius: 22, color: tint(ACTION_FROM, '66'), offsetY: 8 })
          .constraintSize({ maxWidth: 520 }).focusBox(this.focusRing())
          .opacity(this.entered ? 1 : 0).translate({ y: this.entered ? 0 : 24 })
          .animation(this.enter(160))
          .onClick((): void => { if (!this.busy) { if (this.glassSurface) { startupOnboardingHaptics.playStepMorph(); } this.onPrimary(); } })
      }.layoutWeight(1).width('100%')
    }
    // Bottom room for the system navigation bar under sheets.
    .width('100%').height('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: AppSpace.md, bottom: 28 })
    .onAreaChange((_old: Area, area: Area): void => {
      const width: number = Number(area.width);
      if (width > 0 && Math.abs(width - this.areaWidth) > 1) { this.areaWidth = width; }
    })
  }
}
