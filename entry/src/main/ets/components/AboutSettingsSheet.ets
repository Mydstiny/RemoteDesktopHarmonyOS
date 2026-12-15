/**
 * AboutSettingsSheet.ets — 关于应用/使用教程/实操教程/隐私政策/前置操作 (T-200 Step 2)
 *
 * 从 HostListPage.ets 提取。接收 aboutSheetMode 和关闭回调，
 * 通过 @StorageLink/@StorageProp 接入主题系统。
 */
import { liteProtocolShown } from '../services/lite/LiteProtocols';
import { SlidingSegment } from './SlidingSegment';
import { SEARCH_CAPSULE_HEIGHT, SEARCH_CAPSULE_RADIUS, SEARCH_CAPSULE_TEXT, searchGlassShadow, searchGlassSheen } from '../common/SearchBarSurface';
import { common, Want } from '@kit.AbilityKit';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppIconButton } from './ui/AppIconButton';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { appUiAccentTextOnSurface, appUiButtonFill, appUiLayer, appUiOnAccentText } from '../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { GUIDE_ALWAYS_VISIBLE_STORAGE_KEY } from '../services/GuideVisibilityPolicy';
import { GuideVisibilityService } from '../services/GuideVisibilityService';
import {
  guideDeviceFor,
  guideDeviceLabel,
  guideDeviceSummary,
  GuideDevice,
  GuideContentPage,
  GuideLesson,
  guideLessonsFor,
  GuideProtocol,
  GuideProtocolOption,
  guideProtocolOptions,
  guideLessonCount,
  guideLessonsMatching,
  guideProtocolLabel,
  settingsUsageGuidePages
} from '../services/GuideContentRegistry';
import {
  OperationGuideSheetLayout,
  resolveOperationGuideSheetLayout
} from '../services/GuideSheetLayoutPolicy';
import {
  CURRENT_RELEASE_VERSION,
  pagesForReleasedVersion,
  releaseHeadline,
  ReleaseNotePage
} from '../services/ReleaseNotesRegistry';
import { GuideShowcase } from './guide/GuideShowcase';
import { ReleaseShowcase } from './guide/ReleaseShowcase';
import { PrivacyPolicySection, privacyPolicySections, privacyPolicyVersionLabel } from '../services/PrivacyPolicyRegistry';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const GUIDE_DEVICES: GuideDevice[] = ['phone', 'tablet', 'desktop'];
/** Widest layout of the guide and release-notes sheets; the about and policy sheets are narrower. */
const WIDE_SHEET_MAX_WIDTH: number = 760;
const ABOUT_SHEET_MAX_WIDTH: number = 620;
const POLICY_SHEET_MAX_WIDTH: number = 680;
/** The 关于应用 body grows with its content up to these heights, then scrolls. */
const ABOUT_SCROLL_MAX_PHONE: number = 400;
const ABOUT_SCROLL_MAX_WIDE: number = 460;
/** The app icon in the 关于应用 hero. */
const ABOUT_HERO_ICON: number = 64;

/** The tutorial's protocols: the ones 精简设置 keeps, and the pages that are everybody's. */
function shownGuideOptions(): GuideProtocolOption[] {
  return guideProtocolOptions().filter((option: GuideProtocolOption): boolean =>
    option.id === 'all' || liteProtocolShown(option.id));
}

@Component
export struct AboutSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop @Watch('onAboutSheetModeChange') aboutSheetMode: number = 0;
  @Prop guideViewportHeight: number = 720;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @StorageProp('isPadDevice') isPadDevice: boolean = false;
  @StorageLink(GUIDE_ALWAYS_VISIBLE_STORAGE_KEY) guideAlwaysVisible: boolean = false;
  onClose: () => void = (): void => {};

  @State usageGuideIndex: number = 0;
  private usageGuideController: SwiperController = new SwiperController();
  @State guideDevice: GuideDevice = 'phone';
  /** Which way the last device switch went (1 to the right, -1 to the left), for the lessons' slide. */
  private guideSlide: number = 0;
  @State guideProtocol: GuideProtocol = 'all';
  @State expandedGuideLessonId: string = 'common-first-host';
  @State guideLessonContentHeight: number = 0;
  @State guideQuery: string = '';
  @State releaseNotesIndex: number = 0;
  private releaseNotesController: SwiperController = new SwiperController();
  @State releaseNotesItems: ReleaseNotePage[] = [];
  /** Bumped when saving 自动引导 fails, so the switch returns to the kept value. */
  @State guideAutoShowRevision: number = 0;
  /** Pointer and press feedback for chips, lesson headers and link rows, by key. */
  @State private hoveredKey: string = '-';
  @State private pressedKey: string = '-';

  aboutToAppear(): void {
    this.guideAlwaysVisible = GuideVisibilityService.getInstance().isAlwaysVisible();
    this.guideDevice = guideDeviceFor(
      this.isDesktopDevice, this.isPadDevice, this.breakpoint);
    this.refreshReleaseNotes();
  }

  private onAboutSheetModeChange(): void {
    if (this.aboutSheetMode === 4) {
      this.refreshReleaseNotes();
    }
  }

  private refreshReleaseNotes(): void {
    const currentItems: ReleaseNotePage[] = pagesForReleasedVersion(CURRENT_RELEASE_VERSION);
    this.releaseNotesItems = currentItems;
    if (this.releaseNotesIndex >= currentItems.length) {
      this.releaseNotesIndex = currentItems.length > 0 ? currentItems.length - 1 : 0;
    }
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string {
    return AppConfig.fontFamily;
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  /** A fill with the pointer or press overlay laid over it for the control under `key`. */
  private interactiveFill(key: string, base: string): string {
    if (this.pressedKey === key) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoveredKey === key) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  private hoverChanged(key: string, isHover: boolean): void {
    if (isHover) { this.hoveredKey = key; } else if (this.hoveredKey === key) { this.hoveredKey = '-'; }
  }

  private touchChanged(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressedKey = key; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.pressedKey === key) { this.pressedKey = '-'; }
    }
  }

  private sheetRadius(): BorderRadiuses | number {
    return this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxxl;
  }

  private usageGuideHeight(): number {
    // The settings Sheet is FIT_CONTENT. Keep the Swiper bounded so a short
    // phone or a small freeform window never grows the popup beyond the
    // usable viewport.
    return this.breakpoint === 'sm' ? 300 : 340;
  }

  private usageGuideItems(): GuideContentPage[] {
    return settingsUsageGuidePages(this.guideDevice);
  }

  private resetExpandedGuideLesson(): void {
    const lessons: GuideLesson[] = this.operationGuideLessons();
    this.expandedGuideLessonId = lessons.length > 0 && this.guideQuery.trim() === '' ? lessons[0].id : '';
    this.guideLessonContentHeight = 0;
  }

  /** The chosen category's lessons, or every category's matches while searching. */
  private operationGuideLessons(): GuideLesson[] {
    return this.guideQuery.trim() !== '' ? guideLessonsMatching(this.guideDevice, this.guideQuery) :
      guideLessonsFor(this.guideDevice, this.guideProtocol);
  }

  private operationGuideLayout(): OperationGuideSheetLayout {
    const lessons: GuideLesson[] = this.operationGuideLessons();
    let expandedStepCount: number = 0;
    let expandedHasNote: boolean = false;
    for (let i = 0; i < lessons.length; i++) {
      if (lessons[i].id === this.expandedGuideLessonId) {
        expandedStepCount = lessons[i].steps.length;
        expandedHasNote = lessons[i].note.length > 0;
        break;
      }
    }
    return resolveOperationGuideSheetLayout(this.guideViewportHeight, this.breakpoint,
      lessons.length, expandedStepCount, expandedHasNote, this.guideLessonContentHeight);
  }

  private toggleGuideAlwaysVisible(): void {
    const next: boolean = !this.guideAlwaysVisible;
    const saved: boolean = GuideVisibilityService.getInstance().setAlwaysVisible(
      getContext(this) as common.Context, next);
    if (saved) {
      this.guideAlwaysVisible = next;
      return;
    }
    // The switch returns to the kept value.
    this.guideAutoShowRevision++;
    appToast(t('legal_about.aboutsettingssheet.280c08', undefined, '引导显示设置保存失败，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
  }

  private openUrl(url: string): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: url
      };
      ctx.startAbility(want);
    } catch (_e) {
      // 静默 — 打开浏览器失败不影响
    }
  }

  build() {
    if (this.aboutSheetMode === 0) {
      this.usageGuideSheet();
    } else if (this.aboutSheetMode === 5) {
      this.handsOnGuideSheet();
    } else if (this.aboutSheetMode === 1) {
      this.aboutAppSheet();
    } else if (this.aboutSheetMode === 2) {
      this.privacyPolicySheet();
    } else if (this.aboutSheetMode === 3) {
      this.preRequisiteSheet();
    } else {
      this.releaseNotesSheet();
    }
  }

  @Builder releaseNotesSheet() {
    Column() {
      if (this.releaseNotesItems.length === 0) {
        Column({ space: AppSpace.md }) {
          AppSheetHeader({ title: t('legal_about.aboutsettingssheet.d1fdad', undefined, '本版本更新日志', this.i18nRevision), horizontalPadding: 0, onClose: (): void => { this.onClose(); } })
          Text(CURRENT_RELEASE_VERSION + t('legal_about.aboutsettingssheet.ce9103', undefined, ' 的更新说明发布后会显示在这里', this.i18nRevision)).fontSize(AppType.body.size)
            .lineHeight(AppType.body.lineHeight).fontColor(this.pal().text2).textAlign(TextAlign.Center).width('100%')
        }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, bottom: AppSpace.xxxl })
      } else {
        ReleaseShowcase({
          version: CURRENT_RELEASE_VERSION,
          headline: releaseHeadline(CURRENT_RELEASE_VERSION),
          items: this.releaseNotesItems,
          primaryLabel: t('legal_about.aboutsettingssheet.33246f', undefined, '完成', this.i18nRevision),
          showClose: true,
          onPrimary: (): void => { this.onClose(); },
          onClose: (): void => { this.onClose(); }
        })
      }
    }
    .width('100%')
    .height(this.releaseNotesItems.length === 0 ? 180 : (this.breakpoint === 'sm' ? 600 : this.centredSheetHeight(640)))
    .constraintSize({ maxWidth: WIDE_SHEET_MAX_WIDTH })
    .clip(true)
    .backgroundColor(this.pal().sheetBg)
    .borderRadius(this.sheetRadius())
  }

  /**
   * Phone sheet height that follows the window: a share of the usable height, within limits, so longer slides are
   * not clipped on tall phones and the sheet still fits short ones.
   */
  private phoneSheetHeight(share: number, min: number, max: number): number {
    const viewport: number = Number.isFinite(this.guideViewportHeight) && this.guideViewportHeight > 0 ?
      this.guideViewportHeight : 720;
    return Math.round(Math.max(min, Math.min(max, viewport * share)));
  }

  /**
   * A centred sheet's height on Pad and PC: its preferred height, but never taller than the window (landscape Pad
   * windows are shorter than 640vp, and the system clipped the bottom button off).
   */
  private centredSheetHeight(preferred: number): number {
    const viewport: number = Number.isFinite(this.guideViewportHeight) && this.guideViewportHeight > 0 ?
      this.guideViewportHeight : 720;
    // The system keeps a centred sheet inside a margin of the window: stay below both a fixed and a relative one.
    return Math.round(Math.max(320, Math.min(preferred, viewport - 80, viewport * 0.86)));
  }

  @Builder usageGuideSheet() {
    Column() {
      GuideShowcase({
        pages: this.usageGuideItems(),
        heading: t('legal_about.aboutsettingssheet.d6c973', undefined, '快速认识应用', this.i18nRevision),
        skipLabel: t('legal_about.aboutsettingssheet.6c14bd', undefined, '关闭', this.i18nRevision),
        finishLabel: t('legal_about.aboutsettingssheet.33246f', undefined, '完成', this.i18nRevision),
        embedded: true,
        onFinish: (): void => { this.onClose(); },
        onSkip: (): void => { this.onClose(); }
      })
    }
    .width('100%')
    // Slides now carry up to four points; on phones the sheet follows the window instead of a fixed 600.
    .height(this.breakpoint === 'sm' ? this.phoneSheetHeight(0.86, 600, 780) : 540)
    .constraintSize({ maxWidth: WIDE_SHEET_MAX_WIDTH })
    .clip(true)
    .backgroundColor(this.pal().sheetBg)
    .borderRadius(this.sheetRadius())
  }

  /** 设置 → 教程 → 操作引导中心: search, device, category chips, lessons with their entry path and steps. */
  @Builder handsOnGuideSheet() {
    Column() {
      AppSheetHeader({ title: t('legal_about.aboutsettingssheet.5e99ca', undefined, '操作引导中心', this.i18nRevision), subtitle: t('legal_about.aboutsettingssheet.7c42df', undefined, '按设备和场景找到步骤，也可以直接搜索', this.i18nRevision),
        onClose: (): void => { this.onClose(); } })

      this.guideSearchBar()

      Column({ space: AppSpace.sm }) {
        // The selected pill slides between 手机, Pad and PC; the lessons slide in from the side chosen.
        SlidingSegment({ labels: [t('legal_about.aboutsettingssheet.9c01ad', undefined, '手机', this.i18nRevision), 'Pad', 'PC'], selected: GUIDE_DEVICES.indexOf(this.guideDevice),
          onSelect: (index: number): void => { this.selectGuideDevice(GUIDE_DEVICES[index]); } })
        Text(guideDeviceLabel(this.guideDevice) + ' · ' + guideDeviceSummary(this.guideDevice))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font()).width('100%').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl })
      .margin({ bottom: this.operationGuideLayout().compact ? AppSpace.sm : AppSpace.md })

      if (this.guideQuery.trim() === '') {
        Scroll() {
          Row({ space: AppSpace.md }) {
            // The key carries the chosen category so a chip redraws when the choice moves.
            ForEach(shownGuideOptions(), (option: GuideProtocolOption): void => {
              this.guideProtocolChip(option)
            }, (option: GuideProtocolOption): string => option.id + ':' + this.guideDevice +
              (this.guideProtocol === option.id ? ':on' : ''))
          }.padding({ left: AppSpace.xxl, right: AppSpace.xxl })
        }
        .width('100%').height(AppSize.minTouchTarget + AppSpace.xs)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(this.isDesktopDevice ? BarState.Auto : BarState.Off)
        // Both ends fade, hinting that the chips scroll sideways.
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(AppSpace.xxl) })
        .margin({ bottom: AppSpace.sm })
      }

      Row() {
        Text(this.guideListTitle()).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
          .fontColor(this.pal().text2).fontFamily(this.font()).layoutWeight(1).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.operationGuideLessons().length.toString() + t('legal_about.aboutsettingssheet.99bbc7', undefined, ' 篇', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font())
      }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xs, bottom: AppSpace.sm })

      Scroll() {
        Column() {
          if (this.operationGuideLessons().length === 0) {
            this.guideEmptyState()
          } else {
            ForEach(this.operationGuideLessons(),
              (lesson: GuideLesson): void => {
                Column() { this.guideLessonCard(lesson) }.width('100%').transition(this.guideCardEffect())
              }, (lesson: GuideLesson): string => lesson.id + ':' + this.guideDevice)
          }
        }
        .width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: AppSpace.xxs, bottom: AppSpace.lg })
        .onAreaChange((_oldArea: Area, nextArea: Area): void => {
          const nextHeight: number = nextArea.height as number;
          if (Number.isFinite(nextHeight) && nextHeight > 0 &&
            Math.abs(nextHeight - this.guideLessonContentHeight) >= 1) {
            this.guideLessonContentHeight = nextHeight;
          }
        })
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)

      this.guideAutoShowRow()
    }
    .width('100%').height(this.operationGuideLayout().height)
    .constraintSize({ maxWidth: WIDE_SHEET_MAX_WIDTH, maxHeight: this.operationGuideLayout().height })
    .clip(true)
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .borderRadius(this.sheetRadius())
  }

  private guideListTitle(): string {
    if (this.guideQuery.trim() !== '') { return t('legal_about.aboutsettingssheet.d8b575', undefined, '搜索“', this.i18nRevision) + this.guideQuery.trim() + t('common.punct.quote_close', undefined, '」'); }
    const option: GuideProtocolOption | undefined = guideProtocolOptions().find(
      (item: GuideProtocolOption): boolean => item.id === this.guideProtocol);
    return option !== undefined ? option.label + ' · ' + option.summary : '';
  }

  private guideCategorySymbol(protocol: GuideProtocol): Resource {
    switch (protocol) {
      case 'rdp': return $r('sys.symbol.desktop_fill');
      case 'rustdesk': return $r('sys.symbol.display');
      case 'ssh': return $r('sys.symbol.code_square');
      case 'vnc': return $r('sys.symbol.computer_host_fill');
      case 'moonlight': return $r('sys.symbol.gamecontroller_fill');
      default: return $r('sys.symbol.house_fill');
    }
  }

  private setGuideQuery(value: string): void {
    this.guideQuery = value;
    this.expandedGuideLessonId = '';
    this.guideLessonContentHeight = 0;
    if (value.trim() === '') { this.resetExpandedGuideLesson(); }
  }

  @Builder guideSearchBar() {
    Row() {
      Row() {
        SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(AppSize.iconMd).fontColor([this.pal().text3])
          .accessibilityLevel('no')
        TextInput({ text: this.guideQuery, placeholder: t('legal_about.aboutsettingssheet.01011d', undefined, '搜索操作，例如 配对、滚轮、SFTP', this.i18nRevision) })
          .layoutWeight(1).height(AppSize.controlMd).fontSize(SEARCH_CAPSULE_TEXT).placeholderFont({ size: SEARCH_CAPSULE_TEXT }).fontFamily(this.font()).fontColor(this.pal().text)
          .placeholderColor(this.pal().text3).backgroundColor(Color.Transparent).padding({ left: AppSpace.md, right: AppSpace.xs })
          .caretColor(appUiButtonFill(this.accentColor))
          .enterKeyType(EnterKeyType.Search)
          // A description, not accessibilityText: the reader still announces what is typed.
          .accessibilityDescription(t('legal_about.aboutsettingssheet.038a3b', undefined, '搜索操作', this.i18nRevision))
          .onChange((value: string): void => { this.setGuideQuery(value); })
        if (this.guideQuery !== '') {
          AppIconButton({ symbol: $r('sys.symbol.xmark_circle_fill'), label: t('legal_about.aboutsettingssheet.318ea1', undefined, '清除搜索', this.i18nRevision), diameter: AppSize.minTouchTarget,
            iconSize: AppSize.iconMd, onTap: (): void => { this.setGuideQuery(''); } })
        }
      }
      .layoutWeight(1).height(SEARCH_CAPSULE_HEIGHT).padding({ left: AppSpace.lg + 2, right: AppSpace.xxs }).borderRadius(SEARCH_CAPSULE_RADIUS)
      .backgroundColor(this.pal().surface).linearGradient(searchGlassSheen(this.theme !== 'light')).backgroundBlurStyle(BlurStyle.Regular).shadow(searchGlassShadow(this.theme !== 'light'))
    }
    // The inset is padding on the full-width row: width 100% plus a margin would overflow the sheet.
    .width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl })
    .margin({ bottom: this.operationGuideLayout().compact ? AppSpace.md : AppSpace.md + 2 })
  }

  /** Switches the device the lessons are for; the new lessons slide in from the side of the chosen tab. */
  private selectGuideDevice(device: GuideDevice): void {
    if (this.guideDevice === device) { return; }
    this.guideSlide = GUIDE_DEVICES.indexOf(device) > GUIDE_DEVICES.indexOf(this.guideDevice) ? 1 : -1;
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard + 10), (): void => {
      this.guideDevice = device;
      this.resetExpandedGuideLesson();
    });
  }
  /** A lesson card appearing after a device switch comes in from that side; leaving it just goes. */
  private guideCardEffect(): TransitionEffect {
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: this.guideSlide * 28 }))
        .animation(AppMotion.ease(AppMotion.standard + 10)),
      TransitionEffect.IDENTITY);
  }

  @Builder guideProtocolChip(option: GuideProtocolOption) {
    Row({ space: AppSpace.sm }) {
      SymbolGlyph(this.guideCategorySymbol(option.id)).fontSize(AppSize.iconXs + 1)
        .fontColor([this.guideProtocol === option.id ? appUiOnAccentText(this.accentColor) :
          appUiAccentTextOnSurface(this.accentColor, this.pal().text2)])
        .accessibilityLevel('no')
      Text(option.label)
        .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontFamily(this.font())
        .fontColor(this.guideProtocol === option.id ? appUiOnAccentText(this.accentColor) : this.pal().text)
        .maxFontScale(AppType.denseMaxFontScale)
      Text(guideLessonCount(this.guideDevice, option.id).toString())
        .fontSize(AppType.micro.size).fontWeight(AppWeight.medium).fontFamily(this.font())
        .fontColor(this.guideProtocol === option.id ? appUiOnAccentText(this.accentColor) : this.pal().text2)
        .maxFontScale(AppType.denseMaxFontScale)
    }
    .height(AppSize.controlMd).padding({ left: AppSpace.lg, right: AppSpace.lg + 2 }).borderRadius(AppRadius.full)
    .backgroundColor(this.interactiveFill('chip:' + option.id,
      this.guideProtocol === option.id ? appUiButtonFill(this.accentColor) : this.pal().surface))
    .border({ width: AppStroke.hairline,
      color: this.guideProtocol === option.id ? appUiButtonFill(this.accentColor) : this.pal().cardBorder,
      style: BorderStyle.Solid })
    .scale({ x: this.pressedKey === 'chip:' + option.id ? 0.97 : 1, y: this.pressedKey === 'chip:' + option.id ? 0.97 : 1 })
    .animation(AppMotion.ease(AppMotion.quick))
    .responseRegion({ x: 0, y: -(AppSize.minTouchTarget - AppSize.controlMd) / 2, width: '100%',
      height: AppSize.minTouchTarget })
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.guideProtocol === option.id)
    .accessibilityText(option.label + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + option.summary + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) +
      guideLessonCount(this.guideDevice, option.id).toString() + t('legal_about.aboutsettingssheet.99bbc7', undefined, ' 篇', this.i18nRevision))
    .onHover((isHover: boolean): void => { this.hoverChanged('chip:' + option.id, isHover); })
    .onTouch((event: TouchEvent): void => { this.touchChanged('chip:' + option.id, event); })
    .onClick((): void => {
      if (this.guideProtocol === option.id) { return; }
      this.guideProtocol = option.id;
      this.resetExpandedGuideLesson();
    })
  }

  private toggleGuideLesson(id: string): void {
    const next: string = this.expandedGuideLessonId === id ? '' : id;
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.quick + 40), (): void => {
      this.expandedGuideLessonId = next;
      this.guideLessonContentHeight = 0;
    });
  }

  @Builder guideLessonCard(lesson: GuideLesson) {
    Column() {
      Row({ space: AppSpace.lg }) {
        Row() {
          SymbolGlyph(this.guideCategorySymbol(lesson.protocol)).fontSize(AppSize.iconMd - 2)
            .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)])
        }.width(AppSize.controlSm + 4).height(AppSize.controlSm + 4).justifyContent(FlexAlign.Center)
        .borderRadius(AppRadius.full)
        .backgroundColor(this.pal().surface).accessibilityLevel('no')
        Column({ space: AppSpace.xxs + 1 }) {
          Text(lesson.title).fontSize(AppType.callout.size - 1).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text).fontFamily(this.font()).width('100%')
          Text((this.guideQuery.trim() !== '' ? guideProtocolLabel(lesson.protocol) + ' · ' : '') + lesson.summary)
            .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font()).width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(lesson.steps.length.toString() + t('legal_about.aboutsettingssheet.b519c9', undefined, ' 步', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .fontFamily(this.font())
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconXs).fontColor([this.pal().text3])
          .rotate({ angle: this.expandedGuideLessonId === lesson.id ? 180 : 0 })
          .animation(AppMotion.ease(AppMotion.quick + 40))
          .accessibilityLevel('no')
      }
      .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
      .padding({ left: AppSpace.lg + 2, right: AppSpace.lg + 2, top: AppSpace.lg, bottom: AppSpace.lg })
      .backgroundColor(this.interactiveFill('lesson:' + lesson.id, 'rgba(0,0,0,0)'))
      .focusable(true).focusBox(this.focusRing())
      .accessibilityGroup(true)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(lesson.title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + lesson.summary + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) +
        (this.expandedGuideLessonId === lesson.id ? t('legal_about.aboutsettingssheet.fa83a2', undefined, '已展开', this.i18nRevision) : t('legal_about.aboutsettingssheet.16c6c3', undefined, '点按展开步骤', this.i18nRevision)))
      .onHover((isHover: boolean): void => { this.hoverChanged('lesson:' + lesson.id, isHover); })
      .onTouch((event: TouchEvent): void => { this.touchChanged('lesson:' + lesson.id, event); })
      .onClick((): void => { this.toggleGuideLesson(lesson.id); })

      if (this.expandedGuideLessonId === lesson.id) {
        Column() {
          if (lesson.path.length > 0) {
            Row({ space: AppSpace.sm }) {
              SymbolGlyph($r('sys.symbol.arrow_right')).fontSize(AppSize.iconXs - 1)
                .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)]).accessibilityLevel('no')
              Text(lesson.path).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font())
                .layoutWeight(1)
            }.width('100%').padding({ left: AppSpace.md + 2, right: AppSpace.md + 2, top: AppSpace.sm + 1, bottom: AppSpace.sm + 1 })
            .borderRadius(AppRadius.md)
            .backgroundColor(this.pal().surface).margin({ bottom: AppSpace.lg })
          }
          ForEach(lesson.steps, (step: string, index: number): void => {
            Row() {
              this.stepBadge(index + 1)
              Text(step).fontSize(AppType.footnote.size).fontColor(this.pal().text).lineHeight(AppType.footnote.lineHeight + 2)
                .fontFamily(this.font()).layoutWeight(1).margin({ left: AppSpace.md + 2 })
            }.width('100%').alignItems(VerticalAlign.Top).margin({ bottom: AppSpace.lg })
          }, (step: string, index: number): string => lesson.id + '-' + index.toString())
          if (lesson.note.length > 0) {
            Row() {
              SymbolGlyph($r('sys.symbol.info_circle')).fontSize(AppSize.iconXs + 1)
                .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)]).margin({ top: AppSpace.xxs })
                .accessibilityLevel('no')
              Text(lesson.note).fontSize(AppType.caption.size).fontColor(this.pal().text2)
                .lineHeight(AppType.caption.lineHeight + 2)
                .fontFamily(this.font()).layoutWeight(1).margin({ left: AppSpace.md })
            }
            .width('100%').padding(AppSpace.md + 3).borderRadius(AppRadius.lg)
            .backgroundColor(this.pal().surface)
          }
        }
        .width('100%').padding({ left: AppSpace.lg + 2, right: AppSpace.lg + 2, top: AppSpace.xxs, bottom: AppSpace.lg + 2 })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -AppSpace.sm }))
          .animation(AppMotion.ease(AppMotion.quick + 40)))
      }
    }
    .width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
    .border({ width: this.expandedGuideLessonId === lesson.id ? AppStroke.thin : AppStroke.hairline,
      color: this.expandedGuideLessonId === lesson.id ? appUiButtonFill(this.accentColor) : this.pal().cardBorder,
      style: BorderStyle.Solid })
    .clip(true)
    .margin({ bottom: AppSpace.md + 2 })
  }

  /** A numbered step: the accent dot the guide's showcase pages use too. */
  @Builder stepBadge(index: number) {
    Text(index.toString())
      .fontSize(AppType.micro.size + 1).fontWeight(AppWeight.bold).fontColor(appUiOnAccentText(this.accentColor))
      .width(AppSize.iconLg - 2).height(AppSize.iconLg - 2).textAlign(TextAlign.Center)
      .backgroundColor(appUiButtonFill(this.accentColor)).borderRadius(AppRadius.full)
      .maxFontScale(AppType.denseMaxFontScale)
      .accessibilityLevel('no')
  }

  @Builder guideEmptyState() {
    Column({ space: AppSpace.md }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(AppSize.iconXl - 4).fontColor([this.pal().text3])
        .accessibilityLevel('no')
      Text(t('legal_about.aboutsettingssheet.ea1ac4', undefined, '没有找到「', this.i18nRevision) + this.guideQuery.trim() + t('legal_about.aboutsettingssheet.1832d2', undefined, '」相关的操作', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text2)
        .fontFamily(this.font()).textAlign(TextAlign.Center)
      Text(t('legal_about.aboutsettingssheet.e6582b', undefined, '换个关键词，或在 ', this.i18nRevision) + guideDeviceLabel(this.guideDevice) + t('legal_about.aboutsettingssheet.79afa3', undefined, ' 以外的设备里找找。', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .fontFamily(this.font()).textAlign(TextAlign.Center)
      AppButton({ label: t('legal_about.aboutsettingssheet.318ea1', undefined, '清除搜索', this.i18nRevision), kind: AppButtonKind.SECONDARY, onTap: (): void => { this.setGuideQuery(''); } })
    }.width('100%').padding({ top: AppSpace.huge - 4, bottom: AppSpace.huge - 4, left: AppSpace.lg, right: AppSpace.lg })
  }

  @Builder guideAutoShowRow() {
    Column() {
      // The switch is read out with the title it shows.
      AppSettingsSwitchRow({ title: t('legal_about.aboutsettingssheet.73860b', undefined, '自动引导', this.i18nRevision),
        detail: this.guideAlwaysVisible ?
          t('legal_about.aboutsettingssheet.cc06b5', undefined, '每次进入适用的会话都显示一次，同一会话不会反复弹出', this.i18nRevision) :
          t('legal_about.aboutsettingssheet.c6f32c', undefined, '每类自动引导只显示一次；这里随时可以重新查看', this.i18nRevision),
        isOn: this.guideAlwaysVisible, revision: this.guideAutoShowRevision,
        onChange: (isOn: boolean): void => {
          if (isOn !== this.guideAlwaysVisible) { this.toggleGuideAlwaysVisible(); }
        } })
    }
    .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs, bottom: this.breakpoint === 'sm' ? AppSpace.sm : 0 })
    .border({ width: { top: AppStroke.hairline }, color: this.pal().divider })
  }

  /** A row that opens a page in the browser: title, optional detail, and an outbound-link mark. */
  @Builder linkRow(key: string, title: string, detail: string, trailing: string, onTap: () => void) {
    Row({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xs }) {
        Text(title).fontSize(AppType.body.size + 1).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .fontFamily(this.font()).width('100%')
        if (detail.length > 0) {
          Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text2)
            .lineHeight(AppType.caption.lineHeight + 2).fontFamily(this.font()).width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (trailing.length > 0) {
        Text(trailing).fontSize(AppType.caption.size)
          .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text2)).fontFamily(this.font())
      }
      SymbolGlyph($r('sys.symbol.link')).fontSize(AppSize.iconSm)
        .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)]).accessibilityLevel('no')
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.lg + 2, right: AppSpace.lg + 2, top: AppSpace.lg + 2, bottom: AppSpace.lg + 2 })
    .borderRadius(AppRadius.xl).backgroundColor(this.interactiveFill('link:' + key, this.pal().surface))
    .scale({ x: this.pressedKey === 'link:' + key ? 0.98 : 1, y: this.pressedKey === 'link:' + key ? 0.98 : 1 })
    .animation(AppMotion.ease(AppMotion.instant))
    .margin({ bottom: AppSpace.lg })
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(title + (detail.length > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + detail : '') + t('legal_about.aboutsettingssheet.15c736', undefined, '，在浏览器中打开', this.i18nRevision))
    .onHover((isHover: boolean): void => { this.hoverChanged('link:' + key, isHover); })
    .onTouch((event: TouchEvent): void => { this.touchChanged('link:' + key, event); })
    .onClick((): void => { onTap(); })
  }

  @Builder aboutHero() {
    Column({ space: AppSpace.sm }) {
      Image($r('app.media.startIcon')).width(ABOUT_HERO_ICON).height(ABOUT_HERO_ICON)
        .borderRadius(AppRadius.xl).objectFit(ImageFit.Contain).accessibilityLevel('no')
      Text($r('app.string.EntryAbility_label')).fontSize(AppType.headline.size).fontWeight(AppWeight.semibold)
        .fontColor(this.pal().text).fontFamily(this.font())
      Text(t('legal_about.aboutsettingssheet.393e76', undefined, '版本 ', this.i18nRevision) + CURRENT_RELEASE_VERSION).fontSize(AppType.caption.size).fontColor(this.pal().text2)
        .fontFamily(this.font())
    }
    .width('100%').alignItems(HorizontalAlign.Center).padding({ bottom: AppSpace.xl })
    .accessibilityGroup(true)
  }

  @Builder aboutAppSheet() {
    Column() {
      AppSheetHeader({ title: t('legal_about.aboutsettingssheet.6d749a', undefined, '关于应用', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => { this.onClose(); } }).margin({ bottom: AppSpace.md })

      Scroll() {
        Column() {
          this.aboutHero()

          // 开源协议
          Column({ space: AppSpace.sm }) {
            Text(t('legal_about.aboutsettingssheet.7b3a9a', undefined, 'AGPL-3.0-or-later 开源协议', this.i18nRevision))
              .fontSize(AppType.body.size).fontColor(this.pal().text).fontWeight(AppWeight.medium)
              .fontFamily(this.font()).width('100%')
            Text(t('legal_about.aboutsettingssheet.3021ef', undefined, '完整对应源码与第三方许可声明见 GitHub 仓库', this.i18nRevision))
              .fontSize(AppType.footnote.size).fontColor(this.pal().text2).lineHeight(AppType.footnote.lineHeight + 2)
              .fontFamily(this.font()).width('100%')
          }
          .alignItems(HorizontalAlign.Start).width('100%')
          .padding(AppSpace.lg + 2)
          .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
          .margin({ bottom: AppSpace.lg })
          .accessibilityGroup(true)

          this.linkRow('github', t('legal_about.aboutsettingssheet.591a84', undefined, 'GitHub 仓库', this.i18nRevision), '', t('legal_about.aboutsettingssheet.b1739b', undefined, '在浏览器中打开', this.i18nRevision), (): void => {
            this.openUrl('https://github.com/Mydstiny/RemoteDesktopHarmonyOS');
          })
          this.linkRow('gitee', t('legal_about.aboutsettingssheet.fdc5f6', undefined, 'Gitee 仓库', this.i18nRevision), '', t('legal_about.aboutsettingssheet.b1739b', undefined, '在浏览器中打开', this.i18nRevision), (): void => {
            this.openUrl('https://gitee.com/Lijiong_Space/remote-desktop-harmony-os');
          })

          // 更新与联系
          Column({ space: AppSpace.sm }) {
            Text(t('legal_about.aboutsettingssheet.db75b6', undefined, '更新与联系', this.i18nRevision))
              .fontSize(AppType.body.size).fontColor(this.pal().text).fontWeight(AppWeight.medium)
              .fontFamily(this.font()).width('100%')
            Text(t('legal_about.aboutsettingssheet.e084f5', undefined, '作者为独立学生开发者，鞭策 AI 辅助开发，资金有限，测试条件不完善，测试设备不够全。', this.i18nRevision) +
              t('legal_about.aboutsettingssheet.c4d64f', undefined, '如有问题请与作者联系，我会尽全力将问题修复。\n', this.i18nRevision) +
              t('legal_about.aboutsettingssheet.687234', undefined, '任何问题可以通过「反馈」里面的渠道向作者反映。', this.i18nRevision))
              .fontSize(AppType.footnote.size).fontColor(this.pal().text2).lineHeight(AppType.footnote.lineHeight + 4)
              .fontFamily(this.font()).width('100%')
          }
          .alignItems(HorizontalAlign.Start).width('100%')
          .padding(AppSpace.lg + 2)
          .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
          .accessibilityGroup(true)
        }.width('100%')
      }
      // No fixed height: the content sets it, capped so the sheet still fits a short window.
      .constraintSize({ maxHeight: this.breakpoint === 'sm' ? ABOUT_SCROLL_MAX_PHONE : ABOUT_SCROLL_MAX_WIDE })
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)

      AppButton({ label: t('legal_about.aboutsettingssheet.dd3760', undefined, '我知道了', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
        onTap: (): void => { this.onClose(); } })
        .width('100%').margin({ top: AppSpace.lg + 6 })
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.sm, bottom: AppSpace.huge - 2 })
    .width('100%')
    .constraintSize({ maxWidth: ABOUT_SHEET_MAX_WIDTH })
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .borderRadius(this.sheetRadius())
  }

  @Builder privacyPolicySheet() {
    Column() {
      AppSheetHeader({ title: t('legal_about.aboutsettingssheet.8c276c', undefined, '隐私政策', this.i18nRevision), onClose: (): void => { this.onClose(); } })

      Scroll() {
        Column() {
          Text(privacyPolicyVersionLabel()).fontSize(AppType.caption.size).fontColor(this.pal().text2)
            .lineHeight(AppType.caption.lineHeight + 2).width('100%')
            .margin({ bottom: AppSpace.lg })
          ForEach(privacyPolicySections(), (section: PrivacyPolicySection): void => {
            this.policySection(section.title, section.body)
          }, (section: PrivacyPolicySection): string => section.title)
          // The published privacy policy is hosted with the AppGallery listing; there is no separate web link here.
        }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, bottom: AppSpace.xxl + 2 })
      }.height(this.breakpoint === 'sm' ? 440 : 520).scrollBar(BarState.Auto)
    }
    .width('100%')
    .constraintSize({ maxWidth: POLICY_SHEET_MAX_WIDTH })
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .borderRadius(this.sheetRadius())
  }

  /** 连接前准备 — 五协议服务端与网络检查 */
  @Builder preRequisiteSheet() {
    Column() {
      AppSheetHeader({ title: t('legal_about.aboutsettingssheet.795f0c', undefined, '连接前准备', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => { this.onClose(); } })

      Scroll() {
        Column() {
          // Windows RDP 设置指南（可点击链接）
          this.linkRow('rdp-guide', t('legal_about.aboutsettingssheet.70d1a8', undefined, 'Windows RDP 设置指南', this.i18nRevision), t('legal_about.aboutsettingssheet.6de661', undefined, '配置 Windows 远程桌面、用户、网络与安全策略', this.i18nRevision), '', (): void => {
            this.openUrl('https://lijiong.online/2026/06/22/RDP%E8%AE%BE%E7%BD%AE%E6%8C%87%E5%8D%97/');
          })

          // RustDesk 部署教程 (可点击链接)
          this.linkRow('rustdesk-guide', t('legal_about.aboutsettingssheet.17abe3', undefined, 'RustDesk 部署教程', this.i18nRevision), t('legal_about.aboutsettingssheet.c479d0', undefined, '自建 RustDesk 中继服务器，告别公共服务器延迟与限制', this.i18nRevision), '', (): void => {
            this.openUrl('https://lijiong.online/2026/06/22/RustDesk%E8%87%AA%E5%BB%BA%E6%9C%8D%E5%8A%A1%E5%99%A8%E6%95%99%E7%A8%8B/');
          })

          this.policySection(t('legal_about.aboutsettingssheet.0b4ab5', undefined, 'Windows RDP 前置操作', this.i18nRevision),
            t('legal_about.aboutsettingssheet.15d8f2', undefined, '1. 右键「此电脑」→「属性」→「远程桌面」，开启「启用远程桌面」。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.beb079', undefined, '2. 确保 Windows 是支持远程桌面主机的版本，并为允许登录的账户设置强密码。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.a8ffa9', undefined, '3. 局域网连接记录主机地址；外网访问优先使用 VPN，不建议直接暴露 3389 端口。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.43be4e', undefined, '4. 保持网络级别身份验证（NLA）开启，并在首次连接时核对证书。', this.i18nRevision))

          this.policySection(t('legal_about.aboutsettingssheet.d6683e', undefined, 'RustDesk 前置操作', this.i18nRevision),
            t('legal_about.aboutsettingssheet.686f7b', undefined, '1. 在目标设备（Windows/macOS/Linux）安装并启动 RustDesk 被控端。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.703643', undefined, '2. 打开 RustDesk 查看远程 ID 和一次性密码（或设置永久密码）。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.7114c8', undefined, '3. 如果使用自建中继服务器，请在中继页填入 ID/Rendezvous/API 服务器地址和 Key。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.821566', undefined, '4. 首次连接可能需要目标端手动确认。', this.i18nRevision))

          this.policySection(t('legal_about.aboutsettingssheet.1673b3', undefined, 'SSH 前置操作', this.i18nRevision),
            t('legal_about.aboutsettingssheet.241d90', undefined, '1. 确保目标主机已开启 SSH 服务（Linux/macOS 默认支持，Windows 需安装 OpenSSH Server）。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.fcec89', undefined, '2. 推荐使用密钥认证：生成 Ed25519 或 RSA 密钥对，将公钥添加到目标主机的 ~/.ssh/authorized_keys。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.8a6fe2', undefined, '3. 首次连接会显示主机指纹，请核对无误后再信任。', this.i18nRevision))

          this.policySection(t('legal_about.aboutsettingssheet.35694c', undefined, 'VNC 前置操作', this.i18nRevision),
            t('legal_about.aboutsettingssheet.497532', undefined, '1. 在目标设备启动 VNC Server，确认认证方式、显示编号和监听端口（常见为 5900）。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.ada719', undefined, '2. 同网或 VPN 内优先 TCP 直连；公网连接应启用 TLS、VPN 或可信中继。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.0bbd9d', undefined, '3. 使用 UltraVNC Repeater 时，先在中继服务器页添加网关；本应用使用 mode12。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.df4f23', undefined, '4. 首次 TLS 连接分别核对网关与目标端证书。', this.i18nRevision))

          this.policySection(t('legal_about.aboutsettingssheet.fe2c23', undefined, 'Moonlight / Sunshine 前置操作', this.i18nRevision),
            t('legal_about.aboutsettingssheet.61ed94', undefined, '1. 在目标电脑安装 Sunshine，完成 Web 管理端初始化并添加要串流的应用。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.0af972', undefined, '2. 确保当前设备能访问 Sunshine 主机；局域网发现不可用时可手动输入地址。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.682e28', undefined, '3. 添加主机时先校验身份，再把应用显示的 PIN 输入 Sunshine 完成配对。\n', this.i18nRevision) +
            t('legal_about.aboutsettingssheet.100034', undefined, '4. 手柄、HDR、高分辨率和后台音频需同时满足当前设备、系统与 Sunshine 能力。', this.i18nRevision))
        }.width('100%').padding({ bottom: AppSpace.xxl + 2 })
      }.layoutWeight(1).scrollBar(BarState.Auto)

      AppButton({ label: t('legal_about.aboutsettingssheet.dd3760', undefined, '我知道了', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
        onTap: (): void => { this.onClose(); } })
        .width('100%').margin({ top: AppSpace.lg + 6 })
    }
    .width('100%').height('100%')
    .constraintSize({ minHeight: 360, maxWidth: POLICY_SHEET_MAX_WIDTH, maxHeight: 820 })
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.sm, bottom: AppSpace.huge - 2 })
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .borderRadius(this.sheetRadius())
  }

  /** One titled block of text: a privacy policy section or a protocol's checklist before connecting. */
  @Builder policySection(title: string, body: string) {
    Column({ space: AppSpace.md }) {
      Text(title).fontSize(AppType.callout.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
        .fontFamily(this.font()).width('100%')
      Text(body).fontSize(AppType.footnote.size).fontColor(this.pal().text2).lineHeight(AppType.footnote.lineHeight + 3)
        .fontFamily(this.font()).width('100%')
    }
    .alignItems(HorizontalAlign.Start).width('100%')
    .padding(AppSpace.lg + 2)
    .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
    .margin({ bottom: AppSpace.lg })
    .accessibilityGroup(true)
  }
}
