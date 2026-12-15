import { LiteGuideChoice } from '../lite/LiteSheets';
import { LITE_GUIDE_PAGE_ID } from '../../services/GuideContentRegistry';
import { settleBeforeLoop } from '../../common/AnimationLoop';
import { ColorMetrics, curves, LengthMetrics } from '@kit.ArkUI';
import { startupGlassEffect, startupGlassRim, startupCardRise, startupContentFocus, STARTUP_CONTENT_FOCUS_BLUR } from './StartupGlass';
import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill, appUiOnAccentText } from '../../common/AppUiColorPolicy';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { GuideContentPage } from '../../services/GuideContentRegistry';
import {
  startupGlassCardLayout,
  StartupGlassCardLayout
} from '../../services/StartupOnboardingPolicy';
import { startupOnboardingHaptics } from '../../services/StartupOnboardingHaptics';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

function hexChannel(hex: string, index: number): number { return parseInt(hex.substring(1 + index * 2, 3 + index * 2), 16); }

/** Blends two #RRGGBB colors; amount 0 keeps `from`, 1 gives `to`. */
function mixHex(from: string, to: string, amount: number): string {
  let result: string = '#';
  for (let index: number = 0; index < 3; index++) {
    const value: number = Math.round(hexChannel(from, index) + (hexChannel(to, index) - hexChannel(from, index)) * amount);
    const text: string = Math.max(0, Math.min(255, value)).toString(16).toUpperCase();
    result += text.length < 2 ? '0' + text : text;
  }
  return result;
}

/** Layouts at or above this width split each slide into a hero panel and a content column. */
const WIDE_LAYOUT_MIN_WIDTH: number = 560;
const KEY_LEFT: number = 2014;
const KEY_RIGHT: number = 2015;
const KEY_ENTER: number = 2054;
const KEY_NUMPAD_ENTER: number = 2124;
const KEY_ESCAPE: number = 2070;
/** The narrow slide's bottom fade (vp); its scroll content ends this far above it. */
const NARROW_FADE_LENGTH: number = 26;
/** Inside the phone's floating glass card the art is smaller, so a page's points are read without scrolling. */
const FLOATING_HERO_SCALE: number = 0.56;
const FLOATING_PICTURE_ASPECT: number = 1.85;
/** The floating card rises this far (vp) and pulls its content from this blur (vp) into focus. */

function tint(color: string, alpha: string): string {
  return /^#[0-9A-Fa-f]{6}$/.test(color) ? '#' + alpha + color.substring(1) : color;
}

/**
 * Slide-by-slide introduction used by the first-install guide and 「设置 → 教程 → 快速认识应用」.
 * Phones stack a hero above the text with a full-width button; Pad/PC split hero and text side by side.
 * Arrow keys, Enter and Esc work on PC.
 */
@Component
export struct GuideShowcase {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** A 设置 → 教程 replay's theme ('light' / 'dark'); '' follows the app. Never written to AppStorage. */
  @Prop @Watch('syncTheme') themeOverride: string = '';
  @State theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('bottomRectHeight') bottomRectHeight: number = 0;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @Prop pages: GuideContentPage[] = [];
  /** Shown on the first slide's top-right; empty hides it. */
  @Prop skipLabel: string = t('guide_release.guideshowcase.31a985', undefined, '跳过');
  @Prop finishLabel: string = t('guide_release.guideshowcase.60ff13', undefined, '开始使用');
  /** Inside a sheet: sheet background, tighter paddings and a close button. */
  @Prop embedded: boolean = false;
  @Prop heading: string = '';
  /** Debug-only floating Liquid-Glass presentation (false in Release builds). */
  @Prop floatingGlass: boolean = false;
  /** Controls the floating glass card entrance after the opening RD animation. */
  @Prop @Watch('onCardRevealed') cardRevealed: boolean = true;
  onFinish: () => void = (): void => {};
  onSkip: () => void = (): void => {};
  /** The protocols chosen on the last page (精简设置); none means everything. */
  onLiteTypes: (types: string[]) => void = (_types: string[]): void => {};
  @State index: number = 0;
  @State areaWidth: number = 360;
  @State areaHeight: number = 780;
  /** Angle of the slowly turning orbit around each hero (render-thread animation, started once). */
  @State orbit: number = 0;
  /** After the card's first arrival, page changes bring their text in quickly (no arrival stagger). */
  @State revealDone: boolean = false;
  private controller: SwiperController = new SwiperController();

  private syncTheme(): void {
    this.theme = this.themeOverride === 'light' || this.themeOverride === 'dark' ? this.themeOverride : this.appTheme;
  }

  aboutToAppear(): void {
    this.syncTheme();
    // The turning orbit is decoration: it stays still while the system asks for reduced motion.
    if (!AppMotion.loopAllowed()) { return; }
    setTimeout((): void => {
      settleBeforeLoop(this.getUIContext());
      this.getUIContext().animateTo({ duration: 24000, iterations: -1, curve: Curve.Linear,
        expectedFrameRateRange: { min: 15, max: 30, expected: 30 } }, (): void => { this.orbit = 360; });
    }, 60);
  }

  private onCardRevealed(): void {
    if (!this.cardRevealed) { this.revealDone = false; return; }
    setTimeout((): void => { this.revealDone = true; }, 1400);
  }

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  /** The phone's floating card: the reference layout (a small illustration, title, line, points). */
  private floatingPhone(): boolean { return this.usesFloatingGlass() && !this.wide(); }
  /**
   * Its content comes into focus top to bottom once the card has nearly landed: title, line, each point, then
   * the page marks and the button (order 0..). Swiping between pages later replays it quickly.
   */
  private focusShown(at: number): boolean { return this.cardRevealed && this.index === at; }
  /**
   * The focus pull (a blur) only on the card's first arrival. Every blurred element is an off-screen layer, and a
   * page with many points (the guide's fifth page on) put a dozen of them in one swipe: the phone dropped frames
   * and the slide snapped through (2026-12-09). Swiping pages later moves text by fade and lift alone.
   */
  private focusBlur(at: number): number { return this.focusShown(at) || this.revealDone ? 0 : 12; }
  private focusIn(order: number): AnimateParam {
    if (AppMotion.reduced()) { return { duration: 0 }; }
    if (this.revealDone) {
      return { duration: 380, delay: Math.min(order, 6) * 40, curve: curves.cubicBezierCurve(0.22, 1, 0.36, 1) };
    }
    return { duration: 520, delay: 240 + order * 60, curve: curves.cubicBezierCurve(0.22, 1, 0.36, 1) };
  }
  /**
   * The phone card's illustration for a page: a small line drawing in the reference's manner (devices joined by a
   * dotted line, one blue tile for the page's subject), drawn by tools/startup-intro-film/scripts/build_guide_art.mjs.
   */
  private pageArt(page: GuideContentPage): Resource | undefined {
    const dark: boolean = this.isDark();
    switch (page.id) {
      case 'welcome-five-protocols': return dark ? $r('app.media.guide_art_welcome_dark') : $r('app.media.guide_art_welcome_light');
      case 'choose-by-goal': return dark ? $r('app.media.guide_art_choose_by_goal_dark') : $r('app.media.guide_art_choose_by_goal_light');
      case 'connect-safely': return dark ? $r('app.media.guide_art_connect_safely_dark') : $r('app.media.guide_art_connect_safely_light');
      case 'session-toolkit': return dark ? $r('app.media.guide_art_session_toolkit_dark') : $r('app.media.guide_art_session_toolkit_light');
      case 'security-locks': return dark ? $r('app.media.guide_art_security_locks_dark') : $r('app.media.guide_art_security_locks_light');
      case 'device-path-desktop': return dark ? $r('app.media.guide_art_device_path_desktop_dark') : $r('app.media.guide_art_device_path_desktop_light');
      case 'device-path-tablet': return dark ? $r('app.media.guide_art_device_path_tablet_dark') : $r('app.media.guide_art_device_path_tablet_light');
      case 'device-path-phone': return dark ? $r('app.media.guide_art_device_path_phone_dark') : $r('app.media.guide_art_device_path_phone_light');
      case 'start-first-host': return dark ? $r('app.media.guide_art_start_first_host_dark') : $r('app.media.guide_art_start_first_host_light');
      default: return undefined;
    }
  }
  /** A point's short lead (before its first colon), shown bold above the rest; '' when it has none. */
  private pointLead(point: string): string {
    const at: number = Math.max(point.indexOf('：'), point.indexOf(':'));
    return at > 0 && at <= 16 ? point.substring(0, at) : '';
  }
  private pointRest(point: string): string {
    const lead: string = this.pointLead(point);
    return lead.length > 0 ? point.substring(lead.length + 1).trim() : point;
  }
  /** The hero and picture settle with the app's spring; at once under reduced motion. */
  private settle(): AnimateParam { return AppMotion.spring(AppMotion.springStandard()); }
  /** The slide text rises in after the picture. */
  private textEnter(delay: number): AnimateParam {
    return {
      duration: AppMotion.duration(AppMotion.emphasized),
      delay: AppMotion.delay(delay),
      curve: AppMotion.easeStandard
    };
  }
  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }
  private usesFloatingGlass(): boolean { return !this.embedded && this.floatingGlass; }
  private goTo(at: number): void {
    if (at !== this.index && at >= 0 && at < this.pages.length) {
      if (this.usesFloatingGlass()) { startupOnboardingHaptics.playCardTap(); }
      this.controller.changeIndex(at, true);
    }
  }
  /** Each slide carries its own color; the app accent fills in for pages without one. */
  private hueOf(page: GuideContentPage): string {
    return /^#[0-9A-Fa-f]{6}$/.test(page.hue ?? '') ? (page.hue as string) : this.accentHex();
  }
  private accentHex(): string { return /^#[0-9A-Fa-f]{6}$/.test(this.accent) ? this.accent : '#007DFF'; }
  private currentHue(): string {
    return this.pages.length > 0 ? this.hueOf(this.pages[Math.min(this.index, this.pages.length - 1)]) : this.accentHex();
  }
  private light(hue: string): string { return mixHex(hue, '#FFFFFF', 0.35); }
  private wide(): boolean { return this.areaWidth >= WIDE_LAYOUT_MIN_WIDTH; }
  /** The phone's floating card sets its points a size tighter, so a whole page reads without scrolling. */
  private compactPoints(): boolean { return this.usesFloatingGlass() && !this.wide(); }
  /** On the phone's card a page with more points shows its picture smaller (whole, never cropped harder). */
  private pictureWidth(page: GuideContentPage): string {
    if (!this.compactPoints()) { return '100%'; }
    const points: number = (page.points ?? []).length;
    return points >= 4 ? '72%' : (points === 3 ? '86%' : '100%');
  }
  /** Status-bar inset in vp; the full-screen page draws under the system bars, sheets do not. */
  private topInset(): number {
    if (this.embedded || this.topRectHeight <= 0) { return 0; }
    return px2vp(this.topRectHeight);
  }
  private bottomInset(): number {
    if (this.embedded || this.bottomRectHeight <= 0) { return 0; }
    return px2vp(this.bottomRectHeight);
  }
  private isDark(): boolean { return this.theme === 'dark'; }
  private glassLayout(): StartupGlassCardLayout {
    return startupGlassCardLayout(this.breakpoint, this.areaHeight, this.topInset(), this.bottomInset());
  }
  private glassCardShadow(): string {
    return this.isDark() ? '#7A030814' : '#301A3C6E';
  }
  private glassPillFill(): string {
    return this.isDark() ? '#28FFFFFF' : '#78FFFFFF';
  }
  private glassPillBorder(): string {
    return this.isDark() ? '#3DFFFFFF' : '#B8FFFFFF';
  }
  private last(): boolean { return this.index >= this.pages.length - 1; }
  private next(): void {
    if (this.last()) {
      if (this.usesFloatingGlass()) { startupOnboardingHaptics.playDismiss(); }
      this.onFinish();
    } else {
      if (this.usesFloatingGlass()) { startupOnboardingHaptics.playCardTap(); }
      this.controller.showNext();
    }
  }
  /** 跳过 passes the rest of the tour, but not the choice on its last page (which has a 跳过 of its own). */
  private skip(): void {
    const at: number = this.pages.length - 1;
    if (at > this.index && this.pages[at].id === LITE_GUIDE_PAGE_ID) { this.controller.changeIndex(at, true); } else { this.onSkip(); }
  }
  private previous(): void {
    if (this.index > 0) {
      if (this.usesFloatingGlass()) { startupOnboardingHaptics.playCardTap(); }
      this.controller.showPrevious();
    }
  }
  private handleKey(event: KeyEvent): void {
    if (event.type !== KeyType.Down) { return; }
    // The choice's own keys: Enter ticks what has the focus.
    if (this.pages[this.index]?.id === LITE_GUIDE_PAGE_ID && event.keyCode !== KEY_ESCAPE) { return; }
    if (event.keyCode === KEY_RIGHT) { this.next(); }
    else if (event.keyCode === KEY_LEFT) { this.previous(); }
    else if (event.keyCode === KEY_ENTER || event.keyCode === KEY_NUMPAD_ENTER) { this.next(); }
    else if (event.keyCode === KEY_ESCAPE && this.skipLabel.length > 0) { this.skip(); }
  }

  @Builder private icon(page: GuideContentPage, size: number) {
    if (page.glyph !== undefined) {
      SymbolGlyph(page.glyph).fontSize(size).fontColor([Color.White])
    } else {
      Image(page.symbol).width(size).height(size).fillColor(Color.White)
    }
  }

  @Builder private orbitDot(hue: string, size: number, x: number, y: number) {
    Circle().width(size).height(size).fill(hue).position({ x: x - size / 2, y: y - size / 2 })
      .shadow({ radius: 6, color: tint(hue, '80'), offsetY: 0 })
  }

  @Builder private hero(page: GuideContentPage, scale: number, active: boolean) {
    Stack() {
      // Glow, a slowly turning orbit with three lights, an inner disc and a glassy icon tile.
      Column().width(260 * scale).height(260 * scale).borderRadius(130 * scale)
        .radialGradient({ center: ['50%', '50%'], radius: 130 * scale,
          colors: [[tint(this.hueOf(page), '33'), 0], [tint(this.hueOf(page), '00'), 1]] })
      Stack() {
        Circle().width(220 * scale).height(220 * scale).fill(Color.Transparent)
          .stroke(tint(this.hueOf(page), '2E')).strokeWidth(AppStroke.thin).strokeDashArray([4, 6])
        this.orbitDot(this.hueOf(page), 10 * scale, 110 * scale, 0)
        this.orbitDot(this.light(this.hueOf(page)), 7 * scale, 220 * scale * 0.93, 220 * scale * 0.75)
        this.orbitDot(tint(this.hueOf(page), 'B3'), 6 * scale, 220 * scale * 0.07, 220 * scale * 0.75)
      }.width(220 * scale).height(220 * scale).rotate({ angle: this.orbit })
      Circle().width(164 * scale).height(164 * scale)
        .fill(tint(this.hueOf(page), '14')).stroke(tint(this.hueOf(page), '2E')).strokeWidth(AppStroke.thin)
      Stack() {
        Column().width('100%').height('100%')
          .linearGradient({ angle: 135, colors: [[this.light(this.hueOf(page)), 0], [this.hueOf(page), 0.55],
            [mixHex(this.hueOf(page), '#000000', 0.18), 1]] })
        // Glass highlight across the top half.
        Column().width('100%').height('50%').position({ x: 0, y: 0 })
          .linearGradient({ angle: 180, colors: [['#40FFFFFF', 0], ['#00FFFFFF', 1]] })
        this.icon(page, Math.round(50 * scale))
      }
      .width(112 * scale).height(112 * scale).borderRadius(34 * scale).clip(true)
      .border({ width: AppStroke.thin, color: '#33FFFFFF' })
      .shadow({ radius: 30, color: tint(this.hueOf(page), '66'), offsetY: 14 })
      .scale({ x: active ? 1 : 0.84, y: active ? 1 : 0.84 })
      .rotate({ angle: active ? 0 : -8 })
      .animation(this.settle())
    }.width(260 * scale).height(260 * scale).accessibilityLevel('no')
  }

  /** A slide's rendered picture (16:10), rising in like the icon hero. */
  @Builder private picture(page: GuideContentPage, active: boolean) {
    Image(page.image as Resource).width(this.pictureWidth(page))
      .aspectRatio(this.compactPoints() ? FLOATING_PICTURE_ASPECT : 1.6)
      .objectFit(ImageFit.Cover).borderRadius(AppRadius.xxl)
      .border({ width: AppStroke.hairline, color: tint(this.hueOf(page), '33') })
      .shadow({ radius: 24, color: tint(this.hueOf(page), '40'), offsetY: 10 })
      .scale({ x: active ? 1 : 0.94, y: active ? 1 : 0.94 }).opacity(active ? 1 : 0.6)
      .animation(this.settle())
      .accessibilityLevel('no')
  }

  @Builder private tagChip(text: string, hue: string) {
    if (text.length > 0) {
      Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontWeight(AppWeight.medium)
        .fontColor(hue).fontFamily(AppConfig.fontFamily)
        .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
        .borderRadius(AppRadius.full)
        .backgroundColor(tint(hue, '1A')).border({ width: AppStroke.hairline, color: tint(hue, '33') })
    }
  }

  /** The active slide's text rises in; others wait below so swiping in replays it. */
  private textShift(at: number): number { return this.index === at ? 0 : 14; }
  private textOpacity(at: number): number { return this.index === at ? 1 : 0; }

  @Builder private points(page: GuideContentPage, wide: boolean, at: number) {
    if ((page.points ?? []).length > 0) {
      Column({ space: wide ? AppSpace.lg : (this.compactPoints() ? AppSpace.sm : AppSpace.md) }) {
        ForEach(page.points ?? [], (point: string, row: number): void => {
          Row({ space: AppSpace.lg }) {
            Text((row + 1).toString()).fontSize(AppType.micro.size).fontWeight(AppWeight.bold)
              .fontColor(appUiOnAccentText(this.hueOf(page)))
              .width(AppSize.iconMd).height(AppSize.iconMd).borderRadius(AppRadius.full).textAlign(TextAlign.Center)
              .maxFontScale(AppType.denseMaxFontScale)
              .linearGradient({ angle: 135, colors: [[this.light(this.hueOf(page)), 0], [this.hueOf(page), 1]] })
              .margin({ top: 1 }).accessibilityLevel('no')
            Text(point).fontSize(wide || this.compactPoints() ? AppType.callout.size : AppType.body.size)
              .fontColor(this.pal().text)
              .fontFamily(AppConfig.fontFamily)
              .lineHeight(wide || this.compactPoints() ? AppType.callout.lineHeight : AppType.body.lineHeight).layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        }, (point: string, row: number): string => row.toString() + point)
      }
      .width('100%').padding(this.compactPoints() ? AppSpace.md : AppSpace.cardPadding).borderRadius(AppRadius.xxl)
      .backgroundColor(this.usesFloatingGlass() ? (this.isDark() ? '#24182848' : '#B8FFFFFF') : (this.embedded ? this.pal().card : tint(this.pal().card, 'CC')))
      .border({ width: AppStroke.hairline, color: this.usesFloatingGlass() ? (this.isDark() ? '#33A0CEFF' : '#D4FFFFFF') : tint(this.hueOf(page), '26') })
      .opacity(this.textOpacity(at)).translate({ y: this.textShift(at) })
      .animation(this.textEnter(140))
    }
  }

  @Builder private brandWelcomeHero(active: boolean) {
    Stack() {
      Column().width(148).height(148).borderRadius(74)
        .radialGradient({
          center: ['50%', '50%'], radius: 74,
          colors: [[tint(this.accentHex(), '3D'), 0], [tint(this.accentHex(), '00'), 1]]
        })
      Image(this.isDark() ? $r('app.media.icon_preview_rd_glow_night') : $r('app.media.icon_preview_default'))
        .width(86).height(86).borderRadius(24).objectFit(ImageFit.Cover)
        .border({ width: AppStroke.thin, color: this.isDark() ? '#45A8D8FF' : '#CCFFFFFF' })
        .shadow({ radius: 24, color: this.isDark() ? '#660066FF' : '#381B56B5', offsetY: 10 })
        .scale({ x: active ? 1 : 0.88, y: active ? 1 : 0.88 })
        .animation(this.settle())
    }
    .width(148).height(132).margin({ top: AppSpace.xs }).accessibilityLevel('no')
  }

  /** The phone's floating card page: a centred title and line, then the points, each a dot and its text. */
  @Builder private floatingSlide(page: GuideContentPage, at: number) {
    Scroll() {
      Column() {
        if (this.pageArt(page) !== undefined) {
          Image(this.pageArt(page) as Resource).width('100%').constraintSize({ maxWidth: 300 })
            .aspectRatio(320 / 108).objectFit(ImageFit.Contain).margin({ bottom: AppSpace.lg })
            .accessibilityLevel('no')
            .opacity(this.focusShown(at) ? 1 : 0).blur(this.focusBlur(at))
            .scale({ x: this.focusShown(at) ? 1 : 0.94, y: this.focusShown(at) ? 1 : 0.94 })
            .animation(this.focusIn(0))
        }
        Text(page.title).fontSize(23).lineHeight(29).fontWeight(AppWeight.bold).fontColor(this.pal().text)
          .fontFamily(AppConfig.fontFamily).textAlign(TextAlign.Center).width('100%')
          .opacity(this.focusShown(at) ? 1 : 0).blur(this.focusBlur(at))
          .translate({ y: this.focusShown(at) ? 0 : 10 }).animation(this.focusIn(0.6))
        Text(page.desc).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).textAlign(TextAlign.Center)
          .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs }).margin({ top: AppSpace.sm })
          .opacity(this.focusShown(at) ? 1 : 0).blur(this.focusBlur(at))
          .translate({ y: this.focusShown(at) ? 0 : 10 }).animation(this.focusIn(1))
        Column({ space: AppSpace.lg }) {
          ForEach(page.points ?? [], (point: string, row: number): void => {
            Row({ space: AppSpace.md }) {
              Column().width(6).height(6).borderRadius(3).backgroundColor(this.hueOf(page)).margin({ top: 8 })
                .accessibilityLevel('no')
              Column({ space: 2 }) {
                if (this.pointLead(point).length > 0) {
                  Text(this.pointLead(point)).fontSize(15).lineHeight(20).fontWeight(AppWeight.semibold)
                    .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
                }
                Text(this.pointRest(point)).fontSize(this.pointLead(point).length > 0 ? 13 : 15)
                  .lineHeight(this.pointLead(point).length > 0 ? 18 : 21)
                  .fontColor(this.pointLead(point).length > 0 ? this.pal().text2 : this.pal().text)
                  .fontFamily(AppConfig.fontFamily)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%').alignItems(VerticalAlign.Top)
            .opacity(this.focusShown(at) ? 1 : 0).blur(this.focusBlur(at))
            .translate({ y: this.focusShown(at) ? 0 : 10 }).animation(this.focusIn(2 + row))
          }, (point: string, row: number): string => row.toString() + point)
        }.width('100%').margin({ top: 22 })
      }.width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: 22, bottom: AppSpace.lg + NARROW_FADE_LENGTH })
      .alignItems(HorizontalAlign.Center)
    }.width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
    .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(NARROW_FADE_LENGTH) })
  }

  /** The last page: what to keep. One column on a phone, a centred card-wide column elsewhere. */
  @Builder private liteSlide(at: number) {
    Scroll() {
      Column() {
        LiteGuideChoice({ theme: this.theme, wide: this.wide(), onChange: (types: string[]): void => { this.onLiteTypes(types); } })
      }.width('100%').constraintSize({ maxWidth: 720 })
      .padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: 22, bottom: AppSpace.lg + NARROW_FADE_LENGTH })
      .opacity(this.focusShown(at) || !this.usesFloatingGlass() ? 1 : 0).animation(this.focusIn(0))
    }.width('100%').height('100%').scrollBar(BarState.Off).align(this.wide() ? Alignment.Center : Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
    .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(NARROW_FADE_LENGTH) })
  }

  @Builder private narrowSlide(page: GuideContentPage, at: number) {
    Scroll() {
      Column() {
      if (page.image !== undefined) {
        // Inside the floating glass the card is shorter (open sky above it), so the picture sits tighter.
        Column() { this.picture(page, this.index === at) }.width('100%')
          .padding(this.usesFloatingGlass() ? { top: 0, bottom: AppSpace.xs } : { top: AppSpace.sm, bottom: AppSpace.md })
      } else if (this.usesFloatingGlass() && at === 0) {
        this.brandWelcomeHero(this.index === at)
      } else {
        this.hero(page, this.embedded ? 0.72 : (this.usesFloatingGlass() ? FLOATING_HERO_SCALE : 0.92), this.index === at)
      }
        Column({ space: this.usesFloatingGlass() ? AppSpace.sm : AppSpace.md }) {
          this.tagChip(page.tag ?? '', this.hueOf(page))
          Text(page.title).fontSize(this.embedded ? AppType.title2.size : AppType.title1.size)
            .lineHeight(this.embedded ? AppType.title2.lineHeight : AppType.title1.lineHeight)
            .fontWeight(AppWeight.bold).fontColor(this.pal().text)
            .fontFamily(AppConfig.fontFamily).textAlign(TextAlign.Center)
          Text(page.desc).fontSize(this.embedded ? AppType.body.size : AppType.callout.size)
            .lineHeight(this.embedded ? AppType.body.lineHeight : AppType.callout.lineHeight)
            .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).textAlign(TextAlign.Center)
        }.alignItems(HorizontalAlign.Center).width('100%')
        .margin({
          top: this.embedded ? AppSpace.xs : (this.usesFloatingGlass() ? AppSpace.sm : AppSpace.lg),
          bottom: this.usesFloatingGlass() ? AppSpace.lg : AppSpace.xl
        })
        .opacity(this.textOpacity(at)).translate({ y: this.textShift(at) })
        .animation(this.textEnter(60))
        this.points(page, false, at)
      }.width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: AppSpace.md,
        // Clear of the 26 vp bottom fade, so the last line can be read in full.
        bottom: AppSpace.xxl + NARROW_FADE_LENGTH })
      .alignItems(HorizontalAlign.Center)
      .constraintSize({ maxWidth: 520 })
    }.width('100%').height('100%').scrollBar(BarState.Off).align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring)
    .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(NARROW_FADE_LENGTH) })
  }

  @Builder private wideSlide(page: GuideContentPage, at: number) {
    Row({ space: AppSpace.huge }) {
      Stack() {
        if (page.image !== undefined) {
          Column() { this.picture(page, this.index === at) }.width('100%')
            .padding({ left: AppSpace.xxl, right: AppSpace.xxl })
        } else {
          this.hero(page, this.embedded ? 0.85 : 1.1, this.index === at)
        }
        Text((at + 1).toString().padStart(2, '0') + ' / ' + this.pages.length.toString().padStart(2, '0'))
          .fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(tint(this.hueOf(page), 'CC'))
          .fontFamily(AppConfig.fontFamily).position({ x: AppSpace.xxl, y: AppSpace.xl })
          .accessibilityLevel('no')
      }
      .layoutWeight(1).height('100%').borderRadius(28)
      .linearGradient({ angle: 160, colors: [[tint(this.hueOf(page), '2A'), 0], [tint(this.hueOf(page), '08'), 1]] })
      .border({ width: AppStroke.hairline, color: tint(this.hueOf(page), '33') })
      Scroll() {
        Column({ space: AppSpace.lg }) {
          Column({ space: AppSpace.lg }) {
            this.tagChip(page.tag ?? '', this.hueOf(page))
            Text(page.title).fontSize(this.embedded ? AppType.title2.size : AppType.title1.size)
              .lineHeight(this.embedded ? AppType.title2.lineHeight : AppType.title1.lineHeight)
              .fontWeight(AppWeight.bold).fontColor(this.pal().text)
              .fontFamily(AppConfig.fontFamily)
            Text(page.desc).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
              .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
          }.alignItems(HorizontalAlign.Start).width('100%')
          .opacity(this.textOpacity(at)).translate({ y: this.textShift(at) })
          .animation(this.textEnter(60))
          this.points(page, true, at)
        }.alignItems(HorizontalAlign.Start).width('100%')
      }.layoutWeight(1.15).height('100%').scrollBar(BarState.Off).align(Alignment.Center)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
    }.width('100%').height('100%').padding({ left: this.embedded ? AppSpace.xxl : 40, right: this.embedded ? AppSpace.xxl : 40,
      top: AppSpace.xs, bottom: AppSpace.xs })
  }

  /** One mark per slide; the shown one is a long capsule. Each mark is a 44vp-tall tap target that jumps there. */
  @Builder private dots() {
    Row() {
      ForEach(this.pages, (page: GuideContentPage, at: number): void => {
        Column() {
          Column().width(this.index === at ? 22 : 7).height(7).borderRadius(AppRadius.xs)
            .backgroundColor(at <= this.index ? this.currentHue() : this.pal().divider)
            .opacity(at < this.index ? 0.45 : 1)
            .animation(AppMotion.ease(AppMotion.standard))
        }
        .height(AppSize.minTouchTarget).padding({ left: AppSpace.xs, right: AppSpace.xs })
        .justifyContent(FlexAlign.Center)
        .focusable(true).focusBox(this.focusRing())
        .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .accessibilityText(t('guide_release.guideshowcase.f49534', undefined, '第 ', this.i18nRevision) + (at + 1).toString() + t('guide_release.guideshowcase.11f2da', undefined, ' 页，共 ', this.i18nRevision) + this.pages.length.toString() + t('guide_release.guideshowcase.665b54', undefined, ' 页，', this.i18nRevision) + page.title)
        .accessibilitySelected(this.index === at)
        .onClick((): void => { this.goTo(at); })
      }, (page: GuideContentPage): string => page.id)
    }
  }

  /** Thin segmented progress for the top bar on phones. */
  @Builder private progress() {
    Row({ space: AppSpace.xs }) {
      ForEach(this.pages, (_page: GuideContentPage, at: number): void => {
        Column().layoutWeight(1).height(3).borderRadius(AppSpace.xxs)
          .backgroundColor(at <= this.index ? this.currentHue() : this.pal().divider)
          .animation(AppMotion.ease(AppMotion.standard))
      }, (page: GuideContentPage): string => 'p' + page.id)
    }.layoutWeight(1).margin({ right: AppSpace.lg })
    // The page marks at the bottom tell the screen reader where it is; this bar repeats them for the eye.
    .accessibilityLevel('no')
  }

  /** 上一步 and the main button share one size: AppButton LG on the page, MD inside a sheet. */
  private buttonSize(): AppButtonSize { return this.embedded ? AppButtonSize.MD : AppButtonSize.LG; }

  /** The main button keeps the slide's own colour; size and corners follow AppButton beside it. */
  @Builder private primaryButton(fill: boolean) {
    if (this.floatingPhone()) {
      // On the phone's card: one solid capsule in the page's colour, as in the reference.
      Button(this.last() ? this.finishLabel : t('guide_release.guideshowcase.ea0ef2', undefined, '下一步', this.i18nRevision))
        .height(50).borderRadius(25).width('100%')
        .fontSize(AppType.callout.size).fontWeight(AppWeight.semibold)
        .fontColor(appUiOnAccentText(this.currentHue())).backgroundColor(this.currentHue())
        .focusBox(this.focusRing())
        .accessibilityText(this.last() ? this.finishLabel : t('guide_release.guideshowcase.ea0ef2', undefined, '下一步', this.i18nRevision))
        .onClick((): void => { this.next(); })
    } else {
    Button(this.last() ? this.finishLabel : t('guide_release.guideshowcase.ea0ef2', undefined, '下一步', this.i18nRevision))
      .height(this.embedded ? AppSize.minTouchTarget : AppSize.controlXl)
      .fontSize(AppType.callout.size).fontWeight(AppWeight.semibold)
      .fontColor(appUiOnAccentText(this.currentHue()))
      .borderRadius(this.embedded ? AppRadius.md : AppRadius.lg)
      .linearGradient({ angle: 100, colors: [[this.light(this.currentHue()), 0], [this.currentHue(), 1]] })
      .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
      .width(fill ? '100%' : undefined)
      .shadow({ radius: 16, color: tint(this.currentHue(), '4D'), offsetY: 6 })
      .focusBox(this.focusRing())
      .accessibilityText(this.last() ? this.finishLabel : t('guide_release.guideshowcase.ea0ef2', undefined, '下一步', this.i18nRevision))
      .onClick((): void => { this.next(); })
    }
  }

  @Builder private previousButton() {
    AppButton({ themeOverride: this.themeOverride, label: t('guide_release.guideshowcase.75ef12', undefined, '上一步', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: this.buttonSize(),
      onTap: (): void => { this.previous(); } })
  }

  @Builder private showcaseBody(floatingGlass: boolean) {
    Column() {
      // The phone's floating card has no top bar: its page marks and 跳过 sit with the button (as in the reference).
      if (!this.floatingPhone()) {
      Row({ space: AppSpace.md }) {
        if (this.heading.length > 0) {
          Text(this.heading).fontSize(AppType.headline.size).lineHeight(AppType.headline.lineHeight)
            .fontWeight(AppWeight.bold).fontColor(this.pal().text)
            .fontFamily(AppConfig.fontFamily)
        } else if (floatingGlass) {
          if (this.index > 0) {
            Button() {
              SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(16).fontColor([this.pal().text])
            }
            .width(34).height(34).borderRadius(AppRadius.full)
            .backgroundColor(this.glassPillFill())
            .border({ width: AppStroke.hairline, color: this.glassPillBorder() })
            .accessibilityText(t('guide_release.guideshowcase.75ef12', undefined, '上一步', this.i18nRevision))
            .onClick((): void => { this.previous(); })
          }
          this.progress()
        } else if (!this.wide()) {
          this.progress()
        }
        if (this.heading.length > 0 || (this.wide() && !floatingGlass)) { Blank() }
        if (this.skipLabel.length > 0 && !this.last()) {
          if (floatingGlass) {
            Button(this.skipLabel)
              .fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
              .fontFamily(AppConfig.fontFamily)
              .height(34).padding({ left: AppSpace.lg, right: AppSpace.lg })
              .borderRadius(AppRadius.full)
              .backgroundColor(this.glassPillFill())
              .border({ width: AppStroke.hairline, color: this.glassPillBorder() })
              .onClick((): void => {
                startupOnboardingHaptics.playDismiss();
                this.skip();
              })
          } else {
            AppButton({ themeOverride: this.themeOverride, label: this.skipLabel, kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.skip(); } })
          }
        }
      }.width('100%').height(floatingGlass ? AppSize.controlLg + AppSpace.sm : AppSize.controlLg + this.topInset())
        .padding({
          left: floatingGlass ? AppSpace.xl : (this.wide() && !this.embedded ? 40 : AppSpace.xxl),
          right: floatingGlass ? AppSpace.xl : AppSpace.lg,
          top: floatingGlass ? AppSpace.sm : this.topInset()
        })
      }
      Swiper(this.controller) {
        ForEach(this.pages, (page: GuideContentPage, at: number): void => {
          if (page.id === LITE_GUIDE_PAGE_ID) { this.liteSlide(at) } else if (this.wide()) { this.wideSlide(page, at) } else if (this.floatingPhone()) { this.floatingSlide(page, at) } else { this.narrowSlide(page, at) }
        }, (page: GuideContentPage): string => page.id === LITE_GUIDE_PAGE_ID ? page.id :
          page.id + (this.wide() ? ':w' : ':n'))
      }
      .loop(false).indicator(false).duration(AppMotion.duration(AppMotion.emphasized)).curve(AppMotion.easeStandard)
      .onChange((at: number): void => {
        if (at !== this.index) {
          this.index = at;
          if (this.usesFloatingGlass()) { startupOnboardingHaptics.playStepMorph(); }
        }
      })
      .layoutWeight(1).width('100%')
      if (this.wide()) {
        Row({ space: AppSpace.lg }) {
          this.dots()
          Blank()
          if (this.index > 0) {
            this.previousButton()
          }
          this.primaryButton(false)
        }.width('100%').padding({
          left: this.embedded || floatingGlass ? AppSpace.xxl : 40,
          right: this.embedded || floatingGlass ? AppSpace.xxl : 40,
          top: AppSpace.md, bottom: this.embedded || floatingGlass ? AppSpace.xl : AppSpace.huge
        })
      } else if (this.floatingPhone()) {
        Column({ space: AppSpace.xs }) {
          this.dots()
          Row({ space: AppSpace.md }) {
            if (this.index > 0) {
              this.previousButton()
            }
            Column() { this.primaryButton(true) }.layoutWeight(1)
          }.width('100%')
          if (this.skipLabel.length > 0 && !this.last()) {
            Text(this.skipLabel).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
              .fontFamily(AppConfig.fontFamily).height(AppSize.minTouchTarget).textAlign(TextAlign.Center)
              .padding({ left: AppSpace.xl, right: AppSpace.xl })
              .accessibilityRole(AccessibilityRoleType.BUTTON)
              .onClick((): void => {
                startupOnboardingHaptics.playDismiss();
                this.skip();
              })
          }
        }.width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.xs, bottom: AppSpace.md })
        // The page marks and the button come into focus last.
        .opacity(this.cardRevealed ? 1 : 0).blur(this.cardRevealed ? 0 : 12)
        .translate({ y: this.cardRevealed ? 0 : 10 }).animation(this.focusIn(7))
      } else {
        Column({ space: AppSpace.xs }) {
          this.dots()
          Row({ space: AppSpace.md }) {
            if (this.index > 0) {
              this.previousButton()
            }
            Column() { this.primaryButton(true) }.layoutWeight(1)
          }.width('100%')
        }.width('100%').padding({
          left: floatingGlass ? AppSpace.xl : AppSpace.xxxl,
          right: floatingGlass ? AppSpace.xl : AppSpace.xxxl,
          top: AppSpace.xs,
          bottom: floatingGlass ? AppSpace.xl : AppSpace.huge
        })
        .constraintSize({ maxWidth: 520 })
      }
    }.width('100%').height('100%')
  }

  build() {
    if (!this.usesFloatingGlass()) {
      Stack() {
        Column().width(440).height(440).position({ x: -180, y: -170 })
          .radialGradient({ center: ['50%', '50%'], radius: 220,
            colors: [[tint(this.currentHue(), '2B'), 0], [tint(this.currentHue(), '00'), 1]] })
        Column().width(400).height(400).position({ x: this.areaWidth - 220, y: '56%' })
          .radialGradient({ center: ['50%', '50%'], radius: 200,
            colors: [[tint(this.light(this.currentHue()), '22'), 0], [tint(this.currentHue(), '00'), 1]] })
        this.showcaseBody(false)
      }
      .width('100%').height('100%').clip(true)
      .backgroundColor(this.embedded ? this.pal().sheetBg : this.pal().bg)
      .focusable(true).defaultFocus(true)
      .onKeyEvent((event: KeyEvent): void => { this.handleKey(event); })
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        const height: number = Number(area.height);
        if (width > 0 && Math.abs(width - this.areaWidth) > 1) { this.areaWidth = width; }
        if (height > 0 && Math.abs(height - this.areaHeight) > 1) { this.areaHeight = height; }
      })
    } else {
      // Yosei-grade Floating Liquid-Glass Card suspended over the photographic Mist-Azure bokeh
      Stack({ alignContent: this.glassLayout().anchoredBottom ? Alignment.Bottom : Alignment.Center }) {
        Column() {
          // The content pulls into focus while the card rises (reference: blurred text sharpening in the glass).
          Column() {
            this.showcaseBody(true)
          }
          .width('100%').height('100%')
          .blur(this.cardRevealed || this.floatingPhone() ? 0 : STARTUP_CONTENT_FOCUS_BLUR)
          .opacity(this.cardRevealed || this.floatingPhone() ? 1 : 0.4)
          .animation(startupContentFocus())
        }
        .width('100%')
        .height(this.glassLayout().anchoredBottom ? '100%' : '82%')
        .constraintSize({ maxWidth: this.glassLayout().maxWidth, maxHeight: 740 })
        .borderRadius(this.glassLayout().cornerRadius)
        .clip(true)
        .backgroundEffect(startupGlassEffect(this.isDark(), false))
        .border({ width: AppStroke.thin, color: startupGlassRim(this.isDark()) })
        .shadow({ radius: 36, color: this.glassCardShadow(), offsetY: 16 })
        // The whole card rises from below the screen, as in the reference; it is never faded in.
        .translate({ y: this.cardRevealed ? 0 : this.areaHeight + 40 })
        .animation(startupCardRise())
      }
      .width('100%').height('100%')
      .padding({
        left: this.glassLayout().horizontalMargin,
        right: this.glassLayout().horizontalMargin,
        top: this.glassLayout().topSkyReserve,
        bottom: this.glassLayout().bottomFloatMargin
      })
      .backgroundColor(Color.Transparent)
      .hitTestBehavior(this.cardRevealed ? HitTestMode.Default : HitTestMode.None)
      .focusable(true).defaultFocus(true)
      .onKeyEvent((event: KeyEvent): void => { if (this.cardRevealed) { this.handleKey(event); } })
      .onAreaChange((_old: Area, area: Area): void => {
        const width: number = Number(area.width);
        const height: number = Number(area.height);
        if (width > 0 && Math.abs(width - this.areaWidth) > 1) { this.areaWidth = width; }
        if (height > 0 && Math.abs(height - this.areaHeight) > 1) { this.areaHeight = height; }
      })
    }
  }
}
