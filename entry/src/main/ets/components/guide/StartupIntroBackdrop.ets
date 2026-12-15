/**
 * StartupIntroBackdrop.ets — The startup opening and the sky behind the guide cards.
 *
 * The opening is a pre-rendered video (tools/startup-intro-film → rawfile/startup/intro_*.mp4): hello written
 * in one stroke, a pause, the glide to RD, the logo's reveal, a pause, its rim light, a pause, the zoom-through.
 * It used to be drawn live on a Canvas; on the phone that froze the render service for seconds (twin capture,
 * 2026-12-09), so the phone now only decodes a video. Over its last beats the app fades in the sky that stays
 * behind the guide cards: a night-blue or pale-mist base (sky_*.jpg), three soft colour fields that flow
 * (sky_flow*.png) and starlight in three layers: fine stars rising slowly, fine stars twinkling, a few bright
 * stars breathing (sky_stars*.png). The layers only move and fade on the render service; nothing is redrawn,
 * and under reduced motion they stay still.
 *
 * The app's own beats (sky crossfade, version badge, haptics, card reveal) run on the video's clock from
 * StartupOnboardingPolicy. Reduced motion, a video that does not start in time or fails, going to the
 * background, and 「跳过动画」 all land on the sky with the card revealed, so the guide is never held up.
 */
import { AppConfig, AppMotion } from '../../common/Theme';
import { AppType, AppWeight } from '../../common/AppTokens';
import {
  introBadgeTop,
  introBeats,
  introOverlayAt,
  STARTUP_VIDEO_START_TIMEOUT_MS,
  StartupHapticCue,
  StartupIntroBeats,
  startupHapticCuesBetween,
  StartupIntroOverlay,
  StartupIntroVariant
} from '../../services/StartupOnboardingPolicy';
import { SKY_FLOW_TURN_DEG, skyFlowRoom } from '../../services/StartupMotionPolicy';
import { startupOnboardingHaptics } from '../../services/StartupOnboardingHaptics';
import { startupOnboardingExperienceEnabled } from '../../services/StartupOnboardingGate';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';

/** The app's beat clock ticks this often while the video plays; it only fires events, it draws nothing. */
const INTRO_TICK_MS: number = 40;
/**
 * The sky's slow motions. The colour fields drift on three unrelated periods so the flow never visibly repeats;
 * fine stars rise one screen per STARS_RISE_MS; twinkle and breathe pulse back and forth.
 */
const FLOW_A_MS: number = 19000;
const FLOW_B_MS: number = 23000;
const FLOW_C_MS: number = 29000;
const STARS_RISE_MS: number = 120000;
const STARS_TWINKLE_MS: number = 3400;
const STARS_BREATHE_MS: number = 5200;

@Component
export struct StartupIntroBackdrop {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** A 设置 → 教程 replay's theme ('light' / 'dark'); '' follows the app. Never written to AppStorage. */
  @Prop @Watch('syncTheme') themeOverride: string = '';
  @State theme: string = 'light';
  @StorageLink('remoteDesktopBgFlag') @Watch('onAppBackgroundChange') appInBackground: boolean = false;
  @Prop @Watch('onActivationChange') active: boolean = false;
  @Prop @Watch('onActivationChange') variant: StartupIntroVariant = 'first_install';
  @Prop releaseVersion: string = '';
  @Prop proTint: boolean = false;
  @Prop @Watch('onExternalSkipChange') skipSignal: number = 0;
  onCardReveal: () => void = (): void => {};
  onIntroComplete: () => void = (): void => {};

  @State private sized: boolean = false;
  @State private landscape: boolean = false;
  @State private videoShown: boolean = false;
  @State private skyOpacity: number = 0;
  @State private versionBadgeAlpha: number = 0;
  @State private areaHeight: number = 0;
  @State private areaWidth: number = 0;
  @State private flowA: number = 0;
  @State private flowB: number = 0;
  @State private flowC: number = 0;
  @State private starsRise: number = 0;
  @State private twinkle: number = 0;
  @State private breathe: number = 0;
  private skyMoving: boolean = false;

  private controller: VideoController = new VideoController();
  private alive: boolean = false;
  private introStarted: boolean = false;
  private introRunning: boolean = false;
  private startWallMs: number = 0;
  private lastElapsedMs: number = -1;
  private tickTimer: number = -1;
  private startTimeout: number = -1;
  private skyFading: boolean = false;
  private badgeInDone: boolean = false;
  private badgeOutDone: boolean = false;
  private cardRevealedLocal: boolean = false;
  private introDoneNotified: boolean = false;
  private activeVariantSnapshot: StartupIntroVariant = 'first_install';

  private syncTheme(): void {
    this.theme = this.themeOverride === 'light' || this.themeOverride === 'dark' ? this.themeOverride : this.appTheme;
  }

  aboutToAppear(): void {
    this.syncTheme();
    this.alive = true;
    this.activeVariantSnapshot = this.variant;
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.skyMoving = false;
    this.stopClock();
    startupOnboardingHaptics.stop();
  }

  private onActivationChange(): void {
    if (!this.alive || !this.active) { return; }
    if (!this.introStarted || this.activeVariantSnapshot !== this.variant) {
      this.activeVariantSnapshot = this.variant;
      this.beginIntro(true);
    }
  }

  private onExternalSkipChange(): void {
    if (this.skipSignal > 0 && this.alive && this.active) {
      this.finishNow(true);
    }
  }

  private onAppBackgroundChange(): void {
    // A video interrupted by the background is not resumed half way: the guide continues from the card.
    if (this.appInBackground && this.introRunning) {
      this.finishNow(false);
    }
    if (this.appInBackground) {
      this.stopSkyMotion();
    } else if (this.skyOpacity > 0) {
      this.startSkyMotion();
    }
  }

  /** The sky comes alive: the colour fields flow, the fine stars rise and twinkle, the bright ones breathe. */
  private startSkyMotion(): void {
    if (this.skyMoving || !this.alive || !this.active || this.appInBackground || !AppMotion.loopAllowed() ||
      this.areaHeight <= 0) { return; }
    this.skyMoving = true;
    const ui = this.getUIContext();
    const loop = (ms: number, apply: () => void): void => {
      ui.animateTo({ duration: ms, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate }, apply);
    };
    loop(FLOW_A_MS, (): void => { this.flowA = 1; });
    loop(FLOW_B_MS, (): void => { this.flowB = 1; });
    loop(FLOW_C_MS, (): void => { this.flowC = 1; });
    loop(STARS_TWINKLE_MS, (): void => { this.twinkle = 1; });
    loop(STARS_BREATHE_MS, (): void => { this.breathe = 1; });
    ui.animateTo({ duration: STARS_RISE_MS, curve: Curve.Linear, iterations: -1, playMode: PlayMode.Normal },
      (): void => { this.starsRise = -this.areaHeight; });
  }

  private stopSkyMotion(): void {
    if (!this.skyMoving) { return; }
    this.skyMoving = false;
    this.getUIContext().animateTo({ duration: 0 }, (): void => {
      this.flowA = 0;
      this.flowB = 0;
      this.flowC = 0;
      this.starsRise = 0;
      this.twinkle = 0;
      this.breathe = 0;
    });
  }

  private isDark(): boolean {
    return this.theme === 'dark';
  }

  private beats(): StartupIntroBeats {
    return introBeats(this.variant);
  }

  /** Starts the opening once the backdrop knows its shape (portrait or landscape video). */
  private beginIntro(force: boolean): void {
    if (!startupOnboardingExperienceEnabled() || !this.alive || !this.active || !this.sized) { return; }
    if (this.introStarted && !force) { return; }
    this.introStarted = true;
    this.stopClock();
    this.cardRevealedLocal = false;
    this.introDoneNotified = false;
    this.skyFading = false;
    this.badgeInDone = false;
    this.badgeOutDone = false;
    this.lastElapsedMs = -1;
    this.versionBadgeAlpha = 0;
    if (AppMotion.reduced() || this.appInBackground) {
      this.skyOpacity = 1;
      this.videoShown = false;
      setTimeout((): void => { this.startSkyMotion(); this.revealAndComplete(); }, 0);
      return;
    }
    this.skyOpacity = 0;
    this.introRunning = true;
    this.videoShown = true;
    // Never hold the guide on a video that does not start.
    this.startTimeout = setTimeout((): void => {
      this.startTimeout = -1;
      if (this.introRunning && this.startWallMs === 0) { this.finishNow(false); }
    }, STARTUP_VIDEO_START_TIMEOUT_MS);
  }

  private onVideoStart(): void {
    if (!this.introRunning || this.startWallMs !== 0) { return; }
    if (this.startTimeout !== -1) { clearTimeout(this.startTimeout); this.startTimeout = -1; }
    this.startWallMs = Date.now();
    this.tickTimer = setInterval((): void => { this.onTick(); }, INTRO_TICK_MS);
    this.onTick();
  }

  private onTick(): void {
    if (!this.alive || !this.introRunning || this.startWallMs === 0) { return; }
    const elapsed: number = Date.now() - this.startWallMs;
    const cues: StartupHapticCue[] = startupHapticCuesBetween(this.variant, this.lastElapsedMs, elapsed, false);
    this.lastElapsedMs = elapsed;
    for (let i = 0; i < cues.length; i++) {
      startupOnboardingHaptics.playCue(cues[i], this.variant);
    }
    const beats: StartupIntroBeats = this.beats();
    if (!this.skyFading && elapsed >= beats.skyStartMs) {
      this.skyFading = true;
      this.getUIContext().animateTo({ duration: Math.max(0, beats.skyEndMs - elapsed), curve: Curve.EaseInOut },
        (): void => { this.skyOpacity = 1; });
      this.startSkyMotion();
    }
    if (beats.badgeOutMs > beats.badgeInMs && this.releaseVersion.length > 0) {
      if (!this.badgeInDone && elapsed >= beats.badgeInMs) {
        this.badgeInDone = true;
        this.getUIContext().animateTo({ duration: 340, curve: Curve.EaseOut },
          (): void => { this.versionBadgeAlpha = 1; });
      }
      if (!this.badgeOutDone && elapsed >= beats.badgeOutMs - 420) {
        this.badgeOutDone = true;
        this.getUIContext().animateTo({ duration: 420, curve: Curve.EaseIn },
          (): void => { this.versionBadgeAlpha = 0; });
      }
    }
    const overlay: StartupIntroOverlay = introOverlayAt(this.variant, elapsed, false);
    if (overlay.cardRevealed && !this.cardRevealedLocal) {
      this.cardRevealedLocal = true;
      this.onCardReveal();
    }
    if (overlay.introCompleted) {
      this.completeIntro();
    }
  }

  private onVideoFinish(): void {
    if (this.introRunning) { this.completeIntro(); }
  }

  private onVideoError(): void {
    if (this.introRunning) { this.finishNow(false); }
  }

  /** The film has played to its end: the sky is in, the card is up, the video goes away. */
  private completeIntro(): void {
    this.introRunning = false;
    this.stopClock();
    this.skyOpacity = 1;
    this.versionBadgeAlpha = 0;
    this.videoShown = false;
    this.startSkyMotion();
    this.revealAndComplete();
  }

  /** Skip, failure or background: straight to the sky and the card, no video. */
  private finishNow(withTapHaptic: boolean): void {
    if (!this.introRunning && this.cardRevealedLocal) { return; }
    startupOnboardingHaptics.stop();
    if (withTapHaptic) { startupOnboardingHaptics.playCardTap(); }
    this.introRunning = false;
    this.stopClock();
    try { this.controller.stop(); } catch (_e) { /* the player may not exist yet */ }
    this.videoShown = false;
    this.versionBadgeAlpha = 0;
    this.getUIContext().animateTo({ duration: AppMotion.duration(AppMotion.standard), curve: Curve.EaseOut },
      (): void => { this.skyOpacity = 1; });
    this.startSkyMotion();
    this.revealAndComplete();
  }

  private revealAndComplete(): void {
    if (!this.alive) { return; }
    if (!this.cardRevealedLocal) {
      this.cardRevealedLocal = true;
      this.onCardReveal();
    }
    if (!this.introDoneNotified) {
      this.introDoneNotified = true;
      this.onIntroComplete();
    }
  }

  private stopClock(): void {
    if (this.tickTimer !== -1) { clearInterval(this.tickTimer); this.tickTimer = -1; }
    if (this.startTimeout !== -1) { clearTimeout(this.startTimeout); this.startTimeout = -1; }
    this.startWallMs = 0;
  }

  private flowWidth(): number { return this.areaWidth + 2 * skyFlowRoom(this.areaWidth, this.areaHeight).x; }

  private flowHeight(): number { return this.areaHeight + 2 * skyFlowRoom(this.areaWidth, this.areaHeight).y; }

  // $rawfile needs literal paths: one per asset (StartupOnboardingPolicy.introVideoRawfile names the same files).
  private videoSource(): Resource {
    if (this.variant === 'release_notes') {
      return this.landscape ? $rawfile('startup/intro_release_notes_landscape.mp4') :
        $rawfile('startup/intro_release_notes_portrait.mp4');
    }
    return this.landscape ? $rawfile('startup/intro_first_install_hello_landscape.mp4') :
      $rawfile('startup/intro_first_install_hello_portrait.mp4');
  }

  private skySource(): Resource {
    if (this.isDark()) {
      return this.landscape ? $rawfile('startup/sky_dark_landscape.jpg') : $rawfile('startup/sky_dark_portrait.jpg');
    }
    return this.landscape ? $rawfile('startup/sky_light_landscape.jpg') : $rawfile('startup/sky_light_portrait.jpg');
  }

  private flowSource(n: number): Resource {
    const dark: boolean = this.isDark();
    if (this.landscape) {
      if (n === 1) { return dark ? $rawfile('startup/sky_flow1_dark_landscape.png') : $rawfile('startup/sky_flow1_light_landscape.png'); }
      if (n === 2) { return dark ? $rawfile('startup/sky_flow2_dark_landscape.png') : $rawfile('startup/sky_flow2_light_landscape.png'); }
      return dark ? $rawfile('startup/sky_flow3_dark_landscape.png') : $rawfile('startup/sky_flow3_light_landscape.png');
    }
    if (n === 1) { return dark ? $rawfile('startup/sky_flow1_dark_portrait.png') : $rawfile('startup/sky_flow1_light_portrait.png'); }
    if (n === 2) { return dark ? $rawfile('startup/sky_flow2_dark_portrait.png') : $rawfile('startup/sky_flow2_light_portrait.png'); }
    return dark ? $rawfile('startup/sky_flow3_dark_portrait.png') : $rawfile('startup/sky_flow3_light_portrait.png');
  }

  private starsSource(n: number): Resource {
    const dark: boolean = this.isDark();
    if (this.landscape) {
      if (n === 1) { return dark ? $rawfile('startup/sky_stars1_dark_landscape.png') : $rawfile('startup/sky_stars1_light_landscape.png'); }
      if (n === 2) { return dark ? $rawfile('startup/sky_stars2_dark_landscape.png') : $rawfile('startup/sky_stars2_light_landscape.png'); }
      return dark ? $rawfile('startup/sky_stars3_dark_landscape.png') : $rawfile('startup/sky_stars3_light_landscape.png');
    }
    if (n === 1) { return dark ? $rawfile('startup/sky_stars1_dark_portrait.png') : $rawfile('startup/sky_stars1_light_portrait.png'); }
    if (n === 2) { return dark ? $rawfile('startup/sky_stars2_dark_portrait.png') : $rawfile('startup/sky_stars2_light_portrait.png'); }
    return dark ? $rawfile('startup/sky_stars3_dark_portrait.png') : $rawfile('startup/sky_stars3_light_portrait.png');
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor('#000000')

      if (this.sized && this.videoShown) {
        Video({ src: this.videoSource(), controller: this.controller })
          .width('100%').height('100%')
          .objectFit(ImageFit.Cover)
          .muted(true)
          .autoPlay(true)
          .controls(false)
          .loop(false)
          .backgroundColor('#000000')
          .onStart((): void => { this.onVideoStart(); })
          .onFinish((): void => { this.onVideoFinish(); })
          .onError((): void => { this.onVideoError(); })
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no')
      }

      // The sky: a still base, flowing colour fields and starlight in three layers (moved, not redrawn).
      if (this.sized) {
        Stack() {
          Image(this.skySource()).width('100%').height('100%').objectFit(ImageFit.Cover)
          // Flowing colour: three soft fields, each drifting, scaling and turning on its own slow period, larger than
          // the view so that their edges stay out of it.
          Image(this.flowSource(1)).width(this.flowWidth()).height(this.flowHeight()).objectFit(ImageFit.Fill)
            .translate({ x: -30 + 70 * this.flowA, y: -20 + 50 * this.flowA })
            .scale({ x: 1.0 + 0.18 * this.flowA, y: 1.0 + 0.18 * this.flowA })
          Image(this.flowSource(2)).width(this.flowWidth()).height(this.flowHeight()).objectFit(ImageFit.Fill)
            .translate({ x: 40 - 90 * this.flowB, y: 30 - 60 * this.flowB })
            .scale({ x: 1.12 - 0.12 * this.flowB, y: 1.12 - 0.12 * this.flowB })
          Image(this.flowSource(3)).width(this.flowWidth()).height(this.flowHeight()).objectFit(ImageFit.Fill)
            .translate({ x: 25 * this.flowC, y: -50 * this.flowC })
            .rotate({ angle: SKY_FLOW_TURN_DEG * (2 * this.flowC - 1) })
            .opacity(0.75 + 0.25 * this.flowC)
          // Fine stars rising: two copies of a vertically seamless tile, one screen per loop.
          Column() {
            Image(this.starsSource(1)).width('100%').height(this.areaHeight).objectFit(ImageFit.Fill)
            Image(this.starsSource(1)).width('100%').height(this.areaHeight).objectFit(ImageFit.Fill)
          }
          .width('100%').height(this.areaHeight * 2)
          .position({ x: 0, y: 0 })
          .translate({ y: this.starsRise })
          Image(this.starsSource(2)).width('100%').height('100%').objectFit(ImageFit.Fill)
            .opacity(0.2 + 0.8 * this.twinkle)
          Image(this.starsSource(3)).width('100%').height('100%').objectFit(ImageFit.Fill)
            .opacity(0.45 + 0.55 * this.breathe)
            .scale({ x: 1 + 0.01 * this.breathe, y: 1 + 0.01 * this.breathe })
        }
        .width('100%').height('100%')
        .clip(true)
        .opacity(this.skyOpacity)
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no')
        // The Pro step tints the same sky toward the brand's aurora violet.
        Column()
          .width('100%').height('100%')
          .linearGradient({
            angle: 160,
            colors: this.isDark()
              ? [['#66231E6E', 0], ['#33302A88', 0.6], ['#00000000', 1]]
              : [['#887D6BF0', 0], ['#44A99BFF', 0.55], ['#00FFFFFF', 1]]
          })
          .opacity(this.proTint ? this.skyOpacity : 0)
          .animation({ duration: AppMotion.duration(AppMotion.long), curve: AppMotion.easeStandard })
          .hitTestBehavior(HitTestMode.None)
      }

      // Post-update version line just beneath the lit RD logo (placed from the film's own geometry), on the video's clock.
      if (this.active && this.variant === 'release_notes' && this.releaseVersion.length > 0 && this.versionBadgeAlpha > 0.01) {
        Column({ space: 6 }) {
          Text('RemoteDesktop ' + this.releaseVersion)
            .fontSize(AppType.title3.size)
            .fontWeight(AppWeight.semibold)
            .fontColor('#EAF5FF')
            .fontFamily(AppConfig.fontFamily)
            .letterSpacing(0.6)
          Text(t('guide_release.startupintro.whats_new', undefined, '新版本已就绪', this.i18nRevision))
            .fontSize(AppType.caption.size)
            .fontColor('#A8CBEF')
            .fontFamily(AppConfig.fontFamily)
        }
        .alignItems(HorizontalAlign.Center)
        .position({ x: 0, y: introBadgeTop(this.areaWidth, this.areaHeight, this.landscape) })
        .width('100%')
        .opacity(this.versionBadgeAlpha)
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no')
      }
    }
    .width('100%').height('100%')
    .clip(true)
    .hitTestBehavior(HitTestMode.Transparent)
    .visibility(this.active ? Visibility.Visible : Visibility.None)
    .onAreaChange((_old: Area, area: Area): void => {
      const w: number = Number(area.width);
      const h: number = Number(area.height);
      if (w <= 0 || h <= 0) { return; }
      const wasSized: boolean = this.sized;
      // The shape is chosen once per intro: a rotation mid-film keeps the video it started with (Cover crops).
      if (!this.introRunning) { this.landscape = w > h; }
      if (Math.abs(h - this.areaHeight) > 1) {
        this.areaHeight = h;
        if (this.skyMoving) { this.stopSkyMotion(); this.startSkyMotion(); }
      }
      if (Math.abs(w - this.areaWidth) > 1) { this.areaWidth = w; }
      this.sized = true;
      if (!wasSized && this.active) { this.beginIntro(false); }
    })
  }
}
