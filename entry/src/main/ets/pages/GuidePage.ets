/**
 * GuidePage.ets — 应用引导页 (首次安装展示)
 *
 * 内容与设置页「简单使用教程」共享功能介绍，仅收尾页按入口区分。
 */
import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { AppMotion, Palette, themePalette } from '../common/Theme';
import { AppConfig } from '../common/Theme';
import { AppRadius, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import {
  resolveStartupMode,
  shouldPresentGuideAsBottomSheet,
  shouldPresentGuideAsCenterSheet,
  StartupMode
} from '../services/ReleaseNotesPolicy';
import {
  CURRENT_RELEASE_VERSION, pagesForReleasedVersion, releaseHeadline, ReleaseNotePage
} from '../services/ReleaseNotesRegistry';
import { GuideShowcase } from '../components/guide/GuideShowcase';
import { ReleaseShowcase } from '../components/guide/ReleaseShowcase';
import { StartupVeil } from '../components/startup/StartupVeil';
import { markLaunchVeilPending } from '../components/LaunchVeil';
import { StartupRestore, StartupSignIn } from '../services/StartupSignIn';
import { StartupIntroBackdrop } from '../components/guide/StartupIntroBackdrop';
import { startupOnboardingExperienceEnabled } from '../services/StartupOnboardingGate';
import { introContentDeadlineMs } from '../services/StartupOnboardingPolicy';
import { LiteModeStore } from '../services/lite/LiteModeStore';
import { LITE_FREE_TYPES, LITE_GUIDE_NOTICE_KEY, shouldRegisterLiteInvite } from '../services/lite/LiteModePolicy';
import {
  STARTUP_CONTENT_FOCUS_BLUR,
  STARTUP_SHEET_CARD_RISE,
  startupCardRise,
  startupGlassEffect,
  startupGlassRim
} from '../components/guide/StartupGlass';
import { twinScaleDuration } from '../common/TwinClock';
import {
  clampGuidePageIndex,
  ensureGuidePages,
  firstInstallGuidePages,
  liteGuidePage,
  guideDeviceFor,
  GuideContentPage,
  GuideDevice
} from '../services/GuideContentRegistry';
import { AppToastKind, appToast } from '../components/ui/AppFeedback';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t } from '../services/i18n/I18nService';

const GUIDE_KEY = 'guide_shown_v4';
const LAST_SEEN_RELEASE_KEY = 'last_seen_release_version';
const GUIDE_SHEET_ENTER_DELAY_MS = 120;
const GUIDE_SHEET_REFLOW_DELAY_MS = 80;
/** The guide's mist dissolve on the hand-off to the app. */
const GUIDE_MIST_MS = 720;
/** A replay from 设置 → 教程 is back on the page it came from. */
const REPLAY_RETURN_MS = 80;
/** A native Sheet that never mounts falls back to visible page content, without completing the guide. */
const GUIDE_CONTENT_SHOW_DEADLINE_MS = 3000;
// Set true only during explicit release acceptance to show the update Swiper
// on every launch regardless of the persisted read marker.
const FORCE_RELEASE_NOTES_REVIEW: boolean = false;

@Entry
@Component
struct GuidePage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) @Watch('onLanguageRevisionChanged') i18nRevision: number = 0;
  private swiperController: SwiperController = new SwiperController();
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** The guide's own theme: a 设置 → 教程 replay's pick, else the app's. Never written back to AppStorage. */
  @State theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageLink('currentBreakpoint') @Watch('onBreakpointChange') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') @Watch('onGuideDeviceChange')
  isDesktopDevice: boolean = false;
  @StorageProp('isPadDevice') @Watch('onGuideDeviceChange')
  isPadDevice: boolean = false;
  @StorageLink('remoteDesktopBgFlag') @Watch('onBackgroundFlagChange') appInBackground: boolean = false;
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('bottomRectHeight') bottomRectHeight: number = 0;
  @State currentIndex: number = 0;
  @State showContent: boolean = false;
  @State @Watch('syncPresentedGuideSheet') showGuideSheet: boolean = false;
  @State @Watch('syncPresentedGuideSheet') private introCardRevealed: boolean = false;
  @State private presentedGuideSheet: boolean = false;
  @State private introSkipSignal: number = 0;
  /** The glass card inside the update sheet has finished its rise. */
  @State private sheetCardRisen: boolean = false;
  @State private previewReplayMode: string = '';
  /** 'light' / 'dark' for a 设置 → 教程 replay, '' to follow the app. */
  @State private previewTheme: string = '';
  /** The guide dissolving like mist as it hands over to the app. */
  @State private dissolving: boolean = false;
  private readonly startupExpEnabled: boolean = startupOnboardingExperienceEnabled();
  @State mode: StartupMode = StartupMode.LOGIN;
  @State activePages: GuideContentPage[] = [];
  @State releaseItems: ReleaseNotePage[] = [];
  @State guideInlineFallback: boolean = false;
  /** What the introduction's last page chose to keep; none keeps everything. */
  @State private liteTypes: string[] = [];
  private tutorialPages: GuideContentPage[] = [];
  private guidePageActive: boolean = false;
  private isFinishing: boolean = false;
  /** The sheet is being closed only to reopen at a new breakpoint, not dismissed by the user. */
  private reflowingSheet: boolean = false;
  private guideSheetEnterTimer: number = -1;
  private guideSheetReopenTimer: number = -1;
  /** Acknowledgement of visible content; a missing native surface falls back to the page. */
  private releaseNotesShown: boolean = false;
  private introDeadlineTimer: number = -1;
  private introDeadlineGeneration: number = 0;
  private routedToLogin: boolean = false;
  private syncTheme(): void {
    this.theme = this.previewTheme.length > 0 ? this.previewTheme : this.appTheme;
  }

  async aboutToAppear(): Promise<void> {
    this.syncTheme();
    this.mode = StartupMode.LOGIN;
    this.guidePageActive = true;
    let previewMode: string = '';
    if (this.startupExpEnabled === true) {
      try {
        let rawParams: Object | undefined = undefined;
        try {
          rawParams = this.getUIContext().getRouter().getParams();
        } catch (_uiRouterErr) {
          rawParams = router.getParams();
        }
        if (rawParams !== undefined && rawParams !== null) {
          const paramMap: Record<string, Object> = rawParams as Record<string, Object>;
          const value: Object | undefined = paramMap['previewStartupMode'];
          const themeParam: Object | undefined = paramMap['previewTheme'];
          if (themeParam === 'light' || themeParam === 'dark') {
            // Only this page and its children take the chosen theme. Writing it to the app's currentTheme left the
            // home page re-applying it as the app's colour mode on the way back (light text on dark glass, PC 12-09).
            this.previewTheme = themeParam as string;
            this.syncTheme();
          }
          if (value === 'first_install') {
            previewMode = 'first_install';
          } else if (value === 'release_notes') {
            previewMode = 'release_notes';
          }
        }
      } catch (_e) { /* cold launch or host test fixture without router params */ }
    }
    this.previewReplayMode = previewMode;
    try {
      if (previewMode === 'first_install') {
        this.mode = StartupMode.FIRST_INSTALL_GUIDE;
      } else if (previewMode === 'release_notes') {
        const releasePages: ReleaseNotePage[] = pagesForReleasedVersion(CURRENT_RELEASE_VERSION);
        this.mode = releasePages.length > 0 ? StartupMode.RELEASE_NOTES : StartupMode.FIRST_INSTALL_GUIDE;
        this.releaseItems = releasePages;
      } else {
        const ctx = getContext(this);
        const prefs = preferences.getPreferencesSync(ctx, { name: 'RemoteDesktopAppPrefs' });
        const shown: boolean = prefs.getSync(GUIDE_KEY, false) as boolean;
        const lastSeen: string = prefs.getSync(LAST_SEEN_RELEASE_KEY, '') as string;
        this.mode = resolveStartupMode(shown, lastSeen, CURRENT_RELEASE_VERSION, true, FORCE_RELEASE_NOTES_REVIEW);
        if (this.mode === StartupMode.RELEASE_NOTES) {
          const releasePages: ReleaseNotePage[] = pagesForReleasedVersion(CURRENT_RELEASE_VERSION);
          this.mode = resolveStartupMode(shown, lastSeen, CURRENT_RELEASE_VERSION,
            releasePages.length > 0, FORCE_RELEASE_NOTES_REVIEW);
          this.releaseItems = releasePages;
        }
      }
    } catch (_e) {
      this.mode = StartupMode.FIRST_INSTALL_GUIDE;
    }
    if (this.mode === StartupMode.LOGIN) {
      // The cold start: RD stands over the pages until the home page is there.
      this.showLaunch();
      this.goToLogin();
      return;
    }
    this.refreshTutorialPages();
    this.cancelGuideSheetEnter();
    this.guideSheetEnterTimer = setTimeout((): void => {
      this.guideSheetEnterTimer = -1;
      if (!this.guidePageActive || this.isFinishing) { return; }
      this.showContent = true;
      if (!this.appInBackground && this.usesGuideSheet() && !this.isFinishing) {
        this.showGuideSheet = true;
        this.scheduleIntroDeadline();
      }
    }, twinScaleDuration(GUIDE_SHEET_ENTER_DELAY_MS));
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private showLaunch(): void {
    try { StartupVeil.launch(this.getUIContext(), this.theme); } catch (_error) { /* The sign-in page shows its own wait. */ }
  }

  pageTransition() {
    if (StartupVeil.up()) { PageTransitionExit({ duration: 0 }).opacity(1) }
  }

  private refreshTutorialPages(): void {
    if (this.mode !== StartupMode.FIRST_INSTALL_GUIDE) { return; }
    const device: GuideDevice = guideDeviceFor(
      this.isDesktopDevice, this.isPadDevice, this.breakpoint);
    // The last page asks what to keep (精简设置).
    this.tutorialPages = firstInstallGuidePages(device).concat([liteGuidePage()]);
    this.replaceActivePages(this.tutorialPages);
  }

  private onLanguageRevisionChanged(): void {
    if (!this.guidePageActive) { return; }
    if (this.mode === StartupMode.RELEASE_NOTES) {
      this.releaseItems = pagesForReleasedVersion(CURRENT_RELEASE_VERSION);
    } else {
      this.refreshTutorialPages();
    }
  }

  private replaceActivePages(pages: GuideContentPage[]): void {
    const fallback: GuideContentPage[] = pages.length > 0 ? pages : this.tutorialPages;
    const nextPages: GuideContentPage[] = ensureGuidePages(fallback);
    this.currentIndex = clampGuidePageIndex(this.currentIndex, nextPages.length);
    this.activePages = nextPages;
  }

  private onBreakpointChange(): void {
    this.refreshTutorialPages();
    if (!this.showContent || this.mode === StartupMode.LOGIN) { return; }
    if (!this.usesGuideSheet() || !this.showGuideSheet) { return; }
    // preferType 在 Sheet 已显示时不会可靠地从 BOTTOM 切换为 CENTER，
    // 折叠/展开或跨窗口断点时先完成原生退出，再按新断点重新打开。
    this.reflowingSheet = true;
    this.showGuideSheet = false;
  }

  private onGuideDeviceChange(): void {
    // EntryAbility publishes physical-device flags after the first breakpoint.
    // Re-evaluate so PC/Pad do not keep that short-lived fallback selection.
    this.refreshTutorialPages();
  }

  private usesGuideSheet(): boolean {
    // 首次安装引导必须先作为页面首屏渲染。冷启动时系统 bindSheet 可能
    // 尚未完成宿主挂载，若把首屏完全交给 Sheet，挂载竞态会再次呈现白屏。
    // 版本更新说明继续使用既有 Sheet，不改变更新弹窗的显示路径。
    return !this.guideInlineFallback && this.mode === StartupMode.RELEASE_NOTES;
  }

  private introContentShown(): boolean {
    return this.releaseNotesShown;
  }

  private noteIntroContentShown(): void {
    if (!this.guidePageActive || this.isFinishing) { return; }
    this.releaseNotesShown = true;
    this.cancelIntroDeadline();
  }

  private scheduleIntroDeadline(): void {
    this.cancelIntroDeadline();
    if (!this.guidePageActive || !this.usesGuideSheet() || this.introContentShown() ||
      this.isFinishing || this.appInBackground) { return; }
    const generation: number = this.introDeadlineGeneration;
    this.introDeadlineTimer = setTimeout((): void => {
      if (generation !== this.introDeadlineGeneration) { return; }
      this.introDeadlineTimer = -1;
      if (!this.introContentShown() && !this.isFinishing && !this.appInBackground) {
        this.showIntroInline();
      }
    }, twinScaleDuration(introContentDeadlineMs(this.startupExpEnabled === true, this.introCardRevealed,
      false, this.mode === StartupMode.RELEASE_NOTES ? 'release_notes' : 'first_install',
      GUIDE_CONTENT_SHOW_DEADLINE_MS)));
  }

  private showIntroInline(): void {
    if (!this.guidePageActive || this.isFinishing || this.appInBackground) { return; }
    this.cancelIntroDeadline();
    this.cancelGuideSheetReopen();
    this.guideInlineFallback = true;
    this.reflowingSheet = true;
    this.showContent = true;
    this.showGuideSheet = false;
  }

  private cancelIntroDeadline(): void {
    this.introDeadlineGeneration++;
    if (this.introDeadlineTimer !== -1) {
      clearTimeout(this.introDeadlineTimer);
      this.introDeadlineTimer = -1;
    }
  }

  private onBackgroundFlagChange(): void {
    if (!this.guidePageActive) { return; }
    if (this.appInBackground) {
      this.cancelGuideSheetReopen();
      this.cancelIntroDeadline();
      return;
    }
    if (this.usesGuideSheet() && !this.isFinishing && !this.showGuideSheet) {
      this.scheduleGuideSheetReopen();
    }
    this.scheduleIntroDeadline();
  }

  private cancelGuideSheetReopen(): void {
    if (this.guideSheetReopenTimer !== -1) {
      clearTimeout(this.guideSheetReopenTimer);
      this.guideSheetReopenTimer = -1;
    }
  }

  private cancelGuideSheetEnter(): void {
    if (this.guideSheetEnterTimer !== -1) {
      clearTimeout(this.guideSheetEnterTimer);
      this.guideSheetEnterTimer = -1;
    }
  }

  private scheduleGuideSheetReopen(): void {
    if (!this.guidePageActive || this.guideSheetReopenTimer !== -1 || this.appInBackground ||
      !this.usesGuideSheet() || this.isFinishing) {
      return;
    }
    this.guideSheetReopenTimer = setTimeout((): void => {
      this.guideSheetReopenTimer = -1;
      if (this.guidePageActive && !this.appInBackground && this.usesGuideSheet() && !this.isFinishing) {
        this.showGuideSheet = true;
        this.scheduleIntroDeadline();
      }
    }, GUIDE_SHEET_REFLOW_DELAY_MS);
  }

  private presentGuideAsCenterSheet(): boolean {
    return shouldPresentGuideAsCenterSheet(this.mode, this.breakpoint);
  }

  private presentGuideAsBottomSheet(): boolean {
    return shouldPresentGuideAsBottomSheet(this.mode, this.breakpoint);
  }

  private guideSheetHeight(): string | number {
    // Keep the content below the usable window height on phones and small
    // freeform windows. The pages are intentionally short so the Sheet never
    // needs to grow beyond the viewport just to fit a paragraph.
    // With the opening on, about 22% of the phone stays open sky above the card, like the first-install card (reference ~26%).
    if (this.presentGuideAsBottomSheet()) { return this.startupExpEnabled === true ? '78%' : '86%'; }
    return this.breakpoint === 'xl' ? 680 : 620;
  }

  private syncPresentedGuideSheet(): void {
    this.presentedGuideSheet = this.showGuideSheet &&
      (!this.startupExpEnabled || this.introCardRevealed);
  }

  private handleIntroCardReveal(): void {
    if (!this.guidePageActive) { return; }
    this.introCardRevealed = true;
    this.syncPresentedGuideSheet();
    this.beginRestore();
    // The sheet only now starts to present: give it the full deadline from here.
    if (this.introDeadlineTimer !== -1) { this.scheduleIntroDeadline(); }
  }



  private glassSurfaceShadow(): string {
    return this.theme === 'dark' ? '#66030814' : '#261A3C6E';
  }

  @Builder private startupBackdropLayer() {
    if (this.startupExpEnabled) {
      Stack() {
        StartupIntroBackdrop({
          themeOverride: this.previewTheme,
          active: this.mode === StartupMode.FIRST_INSTALL_GUIDE || this.mode === StartupMode.RELEASE_NOTES,
          variant: this.mode === StartupMode.RELEASE_NOTES ? 'release_notes' : 'first_install',
          releaseVersion: CURRENT_RELEASE_VERSION,
          skipSignal: this.introSkipSignal,
          onCardReveal: (): void => { this.handleIntroCardReveal(); }
        })
      }
      .width('100%').height('100%')
    }
  }

  @Builder private startupSkipOverlay() {
    if (this.startupExpEnabled &&
      (this.mode === StartupMode.FIRST_INSTALL_GUIDE || this.mode === StartupMode.RELEASE_NOTES) &&
      !this.introCardRevealed) {
      Row() {
        Blank()
        Button(t('guide_release.startupintro.skip_anim', undefined, '跳过动画', this.i18nRevision))
          .fontSize(AppType.caption.size)
          .fontWeight(AppWeight.medium)
          .fontColor('#EAF4FF')
          .fontFamily(AppConfig.fontFamily)
          .backgroundColor('#33FFFFFF')
          .border({ width: AppStroke.hairline, color: '#55FFFFFF' })
          .borderRadius(AppRadius.full)
          .height(34)
          .padding({ left: AppSpace.lg, right: AppSpace.lg })
          .onClick((): void => { this.introSkipSignal += 1; })
      }
      .width('100%')
      .padding({ top: (this.topRectHeight > 0 ? px2vp(this.topRectHeight) : 0) + 14, right: AppSpace.xl, left: AppSpace.xl })
      .position({ x: 0, y: 0 })
      // The row spans the width; only the button takes touches, the rest passes through to the intro.
      .hitTestBehavior(HitTestMode.Transparent)
    }
  }

  /**
   * First-install intro fills the page; the post-update 「新功能」 list lives in a sheet.
   */
  @Builder guidePanel(isSheet: boolean) {
    if (this.mode === StartupMode.RELEASE_NOTES) {
      ReleaseShowcase({
          themeOverride: this.previewTheme,
        version: CURRENT_RELEASE_VERSION,
        // The headline names what changed, never a purchase, so owners read it too.
        headline: releaseHeadline(CURRENT_RELEASE_VERSION),
        items: this.releaseItems,
        primaryLabel: t('guide_release.guideshowcase.60ff13', undefined, '开始使用', this.i18nRevision),
        glassSurface: this.startupExpEnabled === true,
        onPrimary: (): void => { this.finish(); }
      })
      .width('100%').height('100%')
      .onAppear((): void => { this.noteIntroContentShown(); })
      .backgroundColor(this.startupExpEnabled === true ? '#00000000' : (isSheet ? this.pal().sheetBg : this.pal().bg))
    } else if (this.mode === StartupMode.FIRST_INSTALL_GUIDE && this.activePages.length > 0) {
      GuideShowcase({
          themeOverride: this.previewTheme,
        pages: this.activePages,
        skipLabel: t('guide_release.guideshowcase.31a985', undefined, '跳过', this.i18nRevision),
        finishLabel: this.liteTypes.length > 0 ? t('lite.guide.next', undefined, '继续', this.i18nRevision) :
          t('lite.guide.skip_all', undefined, '跳过，全部保留', this.i18nRevision),
        onLiteTypes: (types: string[]): void => { this.liteTypes = types; },
        floatingGlass: this.startupExpEnabled === true,
        cardRevealed: this.startupExpEnabled !== true || this.introCardRevealed,
        onFinish: (): void => { this.saveLiteChoice(); this.finish(); },
        onSkip: (): void => { this.finish(); }
      })
      .width('100%').height('100%')
    }
  }

  @Builder guideSheet() {
    if (this.startupExpEnabled) {
      Column() {
        Column() {
          this.guidePanel(true)
        }
        .width('100%').height('100%')
        .borderRadius(34)
        .clip(true)
        .backgroundEffect(startupGlassEffect(this.theme === 'dark', false))
        .border({ width: AppStroke.thin, color: startupGlassRim(this.theme === 'dark') })
        .shadow({ radius: 18, color: this.glassSurfaceShadow(), offsetY: 6 })
        // The system slides the sheet in quickly; the card itself settles the last stretch on the startup spring,
        // and its content pulls into focus, so the update card arrives like the first-install card.
        .translate({ y: this.sheetCardRisen ? 0 : STARTUP_SHEET_CARD_RISE })
        .blur(this.dissolving ? 40 : (this.sheetCardRisen ? 0 : STARTUP_CONTENT_FOCUS_BLUR))
        .animation(startupCardRise())
        // With the page, the card dissolves into mist on the hand-off to the app.
        .opacity(this.dissolving ? 0 : 1)
        .brightness(this.dissolving ? 1.35 : 1)
        .scale({ x: this.dissolving ? 1.06 : 1, y: this.dissolving ? 1.06 : 1 })
        .onAppear((): void => { setTimeout((): void => { this.sheetCardRisen = true; }, 16); })
        .onDisAppear((): void => { this.sheetCardRisen = false; })
      }
      .width('100%').height('100%')
      .padding(this.presentGuideAsBottomSheet()
        ? { left: 12, right: 12, top: 18, bottom: Math.max(18, px2vp(this.bottomRectHeight) + 10) }
        : { left: 16, right: 16, top: 16, bottom: 16 })
      .backgroundColor(Color.Transparent)
    } else {
      this.guidePanel(true)
    }
  }

  /** The Sheet content (更新说明) shown in the page because the native Sheet did not appear. */
  private sheetContentInline(): boolean {
    return this.guideInlineFallback && this.mode === StartupMode.RELEASE_NOTES;
  }

  /**
   * Page fallback for the Sheet content. On Pad/PC it keeps the centered card the Sheet would show; on a phone it
   * fills the page clear of the status and navigation bars (or floats over the Debug starry bokeh when enabled).
   */
  @Builder inlineSheetContent() {
    if (!this.startupExpEnabled) {
      if (this.breakpoint === 'sm') {
        Column() { this.guidePanel(true) }
          .width('100%').height('100%').backgroundColor(this.pal().sheetBg)
          .padding({ top: px2vp(this.topRectHeight), bottom: px2vp(this.bottomRectHeight) })
      } else {
        Stack() {
          Column().width('100%').height('100%').backgroundColor(this.pal().scrim)
          Column() { this.guidePanel(true) }
            .width('90%').constraintSize({ maxWidth: 640, maxHeight: '86%' }).height(this.guideSheetHeight())
            .borderRadius(AppRadius.xxxl).clip(true).backgroundColor(this.pal().sheetBg)
        }.width('100%').height('100%')
      }
    } else if (this.breakpoint === 'sm') {
      Column() {
        Column() { this.guidePanel(true) }
          .width('100%').height('100%')
          .borderRadius(34).clip(true)
          .backgroundEffect(startupGlassEffect(this.theme === 'dark', false))
          .border({ width: AppStroke.thin, color: startupGlassRim(this.theme === 'dark') })
          .shadow({ radius: 18, color: this.glassSurfaceShadow(), offsetY: 6 })
      }
      .width('100%').height('100%').backgroundColor(Color.Transparent)
      .padding({
        left: 12,
        right: 12,
        top: Math.max(px2vp(this.topRectHeight) + 72, 132),
        bottom: Math.max(18, px2vp(this.bottomRectHeight) + 10)
      })
    } else {
      Stack() {
        Column() { this.guidePanel(true) }
          .width('90%').constraintSize({ maxWidth: 640, maxHeight: '86%' }).height(this.guideSheetHeight())
          .borderRadius(34).clip(true)
          .backgroundEffect(startupGlassEffect(this.theme === 'dark', false))
          .border({ width: AppStroke.thin, color: startupGlassRim(this.theme === 'dark') })
          .shadow({ radius: 22, color: this.glassSurfaceShadow(), offsetY: 8 })
      }.width('100%').height('100%').backgroundColor(Color.Transparent)
    }
  }

  build() {
    Stack() {
      Stack() {
      // A real child, not `.background(builder)`: a Canvas mounted through a background builder runs its draw
      // calls but is never composited on device, which left the whole opening black (twin capture 2026-12-09).
      this.startupBackdropLayer()
      if (this.sheetContentInline()) {
        this.inlineSheetContent()
      } else if (this.guideInlineFallback) {
        this.guidePanel(false)
      } else if (this.mode === StartupMode.RELEASE_NOTES || this.mode === StartupMode.LOGIN ||
        this.activePages.length === 0) {
        // 更新说明与启动分流：Debug 开启新开场时用透明宿主呈现星河层，Release 保持原背景色。
        Column().width('100%').height('100%').backgroundColor(this.startupExpEnabled === true ? '#00000000' : this.pal().bg)
      } else {
        // 首次安装引导直接占据页面，保证即使 Sheet 首次挂载失败也有可见内容。
        this.guidePanel(false)
      }
      // Last child, and only while the intro runs. It used to be `.overlay(...)`: the overlay's container stayed
      // over the page after the card was revealed and, hit-testing as Default, swallowed every tap and swipe on
      // the guide card (twin repro on the Pad, 2026-12-09).
      this.startupSkipOverlay()
      }
      .width('100%').height('100%')
      // Mist: the whole guide blurs, brightens and lifts away as the app takes over.
      .blur(this.dissolving ? 40 : 0)
      .brightness(this.dissolving ? 1.35 : 1)
      .opacity(this.dissolving ? 0 : 1)
      .scale({ x: this.dissolving ? 1.06 : 1, y: this.dissolving ? 1.06 : 1 })
    }
    .width('100%').height('100%')
    .backgroundColor(this.startupExpEnabled && this.mode !== StartupMode.LOGIN ? Color.Transparent : this.pal().bg)
    .expandSafeArea(
      this.startupExpEnabled
        ? (this.mode === StartupMode.LOGIN ? [] : [SafeAreaType.SYSTEM])
        : (this.mode === StartupMode.RELEASE_NOTES && !this.guideInlineFallback ? [SafeAreaType.SYSTEM] : []),
      this.startupExpEnabled
        ? (this.mode === StartupMode.LOGIN ? [] : [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        : (this.mode === StartupMode.RELEASE_NOTES && !this.guideInlineFallback ? [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM] : [])
    )
    .bindSheet($$this.presentedGuideSheet, this.guideSheet(), {
      height: this.guideSheetHeight(),
      preferType: this.presentGuideAsBottomSheet() ? SheetType.BOTTOM : SheetType.CENTER,
      mode: this.startupExpEnabled ? SheetMode.EMBEDDED : SheetMode.OVERLAY,
      dragBar: this.startupExpEnabled ? false : this.presentGuideAsBottomSheet(),
      backgroundColor: this.startupExpEnabled ? Color.Transparent : this.pal().sheetBg,
      blurStyle: BlurStyle.NONE,
      showClose: false,
      maskColor: this.startupExpEnabled ? Color.Transparent : this.pal().scrim,
      borderWidth: this.startupExpEnabled ? 0 : undefined,
      shadow: this.startupExpEnabled ? { radius: 0, color: Color.Transparent } : undefined,
      onWillDismiss: (action: DismissSheetAction): void => {
        action.dismiss();
      },
      onDisappear: (): void => { this.handleGuideSheetDisappear(); }
    })
  }

  aboutToDisappear(): void {
    this.guidePageActive = false;
    this.cancelGuideSheetEnter();
    this.cancelGuideSheetReopen();
    this.cancelIntroDeadline();
  }

  /**
   * The choice of a first install, saved before sign-in: the first home page already has its form. A replay from
   * 设置 → 教程 only shows the page.
   */
  private saveLiteChoice(): void {
    if (this.previewReplayMode !== '' || this.mode !== StartupMode.FIRST_INSTALL_GUIDE || this.liteTypes.length === 0) { return; }
    LiteModeStore.getInstance().apply(getContext(this) as common.UIAbilityContext, LITE_FREE_TYPES, this.liteTypes, []);
    AppStorage.setOrCreate<boolean>(LITE_GUIDE_NOTICE_KEY, LiteModeStore.getInstance().active());
  }

  private persistCompletion(): void {
    if (this.previewReplayMode === 'first_install' || this.previewReplayMode === 'release_notes') { return; }
    try {
      const prefs = preferences.getPreferencesSync(getContext(this), { name: 'RemoteDesktopAppPrefs' });
      if (this.mode === StartupMode.FIRST_INSTALL_GUIDE) { prefs.putSync(GUIDE_KEY, true); }
      prefs.putSync(LAST_SEEN_RELEASE_KEY, CURRENT_RELEASE_VERSION);
      prefs.flushSync();
      if (shouldRegisterLiteInvite(this.mode === StartupMode.RELEASE_NOTES, CURRENT_RELEASE_VERSION,
        LiteModeStore.getInstance().active())) {
        LiteModeStore.getInstance().registerInvite(getContext(this), CURRENT_RELEASE_VERSION);
      }
    } catch (_e) { /* ignore */ }
  }

  private handleGuideSheetDisappear(): void {
    if (!this.guidePageActive) { return; }
    if (this.isFinishing) {
      this.goToLogin();
      return;
    }
    if (this.guideInlineFallback) {
      this.reflowingSheet = false;
      return;
    }
    // 系统弹窗、后台切换或断点变化都可能让 Sheet 先消失；这不代表用户完成了引导。
    this.reflowingSheet = false;
    this.showGuideSheet = false;
    this.releaseNotesShown = false;
    this.scheduleGuideSheetReopen();
    this.scheduleIntroDeadline();
  }

  /**
   * The one hand-off to the app: a sheet callback arriving after a direct route must not route a second time.
   * The guide first dissolves like mist (it blurs, brightens and lifts away), then the app takes the screen.
   */
  private goToLogin(): void {
    if (!this.guidePageActive || this.routedToLogin) { return; }
    this.routedToLogin = true;
    if (this.startupExpEnabled && !AppMotion.reduced() && !this.dissolving && this.mode !== StartupMode.LOGIN) {
      this.getUIContext().animateTo({ duration: GUIDE_MIST_MS, curve: Curve.EaseIn }, (): void => { this.dissolving = true; });
      setTimeout((): void => { this.routeToApp(); }, GUIDE_MIST_MS - 80);
      return;
    }
    this.routeToApp();
  }

  /**
   * The update's cards are on the screen: the last account is brought back behind them, so that they clear straight
   * into the home page. Not before: the opening film needs the thread to itself.
   */
  private beginRestore(): void {
    if (this.mode !== StartupMode.RELEASE_NOTES || this.previewReplayMode !== '') { return; }
    void StartupSignIn.getInstance().restore(getContext(this) as common.UIAbilityContext);
  }

  /** The account is back already: straight into the home page, which takes the veil over. */
  private restoredHome(): boolean {
    if (!this.startupExpEnabled || !StartupVeil.up()) { return false; }
    const restored: StartupRestore | null = StartupSignIn.getInstance().restoredNow();
    if (restored === null || !restored.ready) { return false; }
    StartupSignIn.getInstance().taken();
    if (restored.notice.length > 0) { appToast(restored.notice, AppToastKind.INFO); }
    markLaunchVeilPending();
    return true;
  }

  /** The guide's last picture stays over the pages, as mist, while the next one is built under it. */
  private async leaveAsMist(): Promise<boolean> {
    try {
      return await StartupVeil.freeze(this.getUIContext(), getContext(this), this.theme,
        (): boolean => this.guidePageActive && !this.routedToLogin);
    } catch (_error) { return false; }
  }

  private routeToApp(): void {
    if (this.previewReplayMode === 'first_install' || this.previewReplayMode === 'release_notes') {
      router.back();
      if (this.startupExpEnabled) { setTimeout((): void => { StartupVeil.leave(); }, REPLAY_RETURN_MS); }
      return;
    }
    router.replaceUrl({ url: this.restoredHome() ? 'pages/HostListPage' : 'pages/LoginPage' });
  }

  private finish(): void {
    if (!this.guidePageActive || this.isFinishing) { return; }
    this.isFinishing = true;
    this.cancelGuideSheetEnter();
    this.cancelGuideSheetReopen();
    this.cancelIntroDeadline();
    this.persistCompletion();
    if (this.startupExpEnabled && !AppMotion.reduced()) {
      void this.leaveAsMist().then((frozen: boolean): void => {
        if (!this.guidePageActive || this.routedToLogin) {
          // Gone meanwhile: it is not this page's to hide any more.
          if (frozen) { StartupVeil.leave(); }
          return;
        }
        if (frozen) {
          // Its picture lies over it: the sheet goes and the app opens, unseen.
          this.dissolving = true;
          this.showGuideSheet = false;
          this.goToLogin();
          return;
        }
        // No picture: the card and the page dissolve themselves, then the sheet goes and the app opens.
        this.getUIContext().animateTo({ duration: GUIDE_MIST_MS, curve: Curve.EaseIn }, (): void => { this.dissolving = true; });
        setTimeout((): void => {
          this.showGuideSheet = false;
          this.goToLogin();
        }, GUIDE_MIST_MS - 80);
      });
      return;
    }
    if (!this.usesGuideSheet()) {
      // 首次引导不是 Sheet，没有 onDisappear 回调负责路由；完成后直接进入登录页。
      this.showGuideSheet = false;
      this.goToLogin();
      return;
    }
    this.showGuideSheet = false;
  }
}
