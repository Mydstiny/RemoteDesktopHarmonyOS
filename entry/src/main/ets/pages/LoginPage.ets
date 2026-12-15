/**
 * LoginPage.ets — signing in, or going on without an account.
 *
 * It is also what the cold start passes through: while the last account is brought back (StartupSignIn.restore) the
 * page is bare and StartupVeil stands over it; the sign-in page comes up only when there is something to ask.
 */
import { common } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import rdpnapi from 'librdpnapi.so';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../common/AppTokens';
import { appUiAccentInk } from '../common/AppUiColorPolicy';
import { AccountSessionCoordinator, AccountTransitionResult } from '../services/AccountSessionCoordinator';
import { AppCloneContext } from '../services/AppCloneContext';
import { FIRST_LAUNCH_PREPARATION_BLOCKS_UI } from '../services/AppStartupPolicy';
import { SIGN_IN_GATHER_MS, SIGN_IN_WAVE_MS } from '../services/StartupMotionPolicy';
import { SignInResult, StartupRestore, StartupSignIn } from '../services/StartupSignIn';
import { SIGN_IN_CANCELLED, signInFailureMessage } from '../services/StartupSignInPolicy';
import { AppButton, AppButtonKind } from '../components/ui/AppButton';
import { appSheetOptions, appToast, AppToastKind } from '../components/ui/AppFeedback';
import { LiteActionButton, LiteButtonLook, LiteForm, liteFormOf } from '../components/lite/LiteActionButton';
import {
  cutLiteSweep, LITE_SAME_PAGE, LITE_SWEEP_PIXELS, LiteBox, LitePicture, litePictureOf, LiteSweepParams, LiteSweepView, pageLiteSweep
} from '../components/lite/LiteSweep';
import { StartupMark, StartupVeil } from '../components/startup/StartupVeil';
import { StartupSky } from '../components/startup/StartupSky';
import { markLaunchVeilPending } from '../components/LaunchVeil';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t } from '../services/i18n/I18nService';

/** All of the page but its buttons: what the wave bends. */
const SCENE_ID: string = 'loginScene';
/** A replay is back on the page it came from. */
const PREVIEW_RETURN_MS: number = 80;
const BUTTON_HEIGHT: number = 52;
/** Widest the lines under the buttons run. */
const NOTE_MAX_WIDTH: number = 340;
/** The lines under the buttons always have this much room: what they say moves nothing. */
const NOTE_HEIGHT: number = AppType.body.lineHeight * 3;
/** The droplet has melted in before the system's sheet is asked for. */
const MERGE_MS: number = 420;
/** Without a wave, how long the success stands on the button. */
const DONE_MS: number = 700;
/** The veil may clear once the page under it has been drawn. */
const DRAWN_MS: number = 48;
const PICTURE_LIMIT_MS: number = 700;
/** Entrance: how many pieces come in one after another. */
const PIECES: number[] = [0, 1, 2, 3, 4];

@Entry
@Component
struct LoginPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** The app's, or what a 设置 → 教程 replay was asked for. */
  @State theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('bottomRectHeight') bottomRectHeight: number = 0;
  /** The last account is being brought back. */
  @State checkingLogin: boolean = true;
  @State private entered: boolean[] = PIECES.map((): boolean => false);
  /** 'huawei' or 'offline' while that button is at work, else ''. */
  @State private busy: string = '';
  /** 'idle', 'pending' or 'success', of the busy button. */
  @State private phase: string = 'idle';
  @State private note: string = '';
  @State private noteBad: boolean = false;
  @State private retry: boolean = false;
  @State private noteShown: boolean = true;
  /** The wave, among this page's layers: under its buttons, so there is only ever the one button. */
  @State private sweep: LiteSweepParams | null = null;
  @State private skyMoving: boolean = true;
  @State private pressed: string = '';
  @State showEnterpriseSheet: boolean = false;
  @State appCloneLocalOnly: boolean = false;
  @State appCloneIsClone: boolean = false;
  @State appCloneStatusText: string = '';
  /** A replay from 设置 → 教程: it looks the same and changes nothing. */
  private preview: boolean = false;
  private previewTheme: string = '';
  private active: boolean = false;
  private warmed: boolean = false;

  private syncTheme(): void { this.theme = this.previewTheme.length > 0 ? this.previewTheme : this.appTheme; }

  /** Whether this is a replay. */
  private readPreview(): boolean {
    try {
      const params: Object | undefined = this.getUIContext().getRouter().getParams();
      if (params === undefined || params === null) { return false; }
      const asked: Record<string, Object> = params as Record<string, Object>;
      if (asked['previewLogin'] !== true) { return false; }
      const theme: Object | undefined = asked['previewTheme'];
      if (theme === 'light' || theme === 'dark') { this.previewTheme = theme as string; }
      return true;
    } catch (_error) { return false; }
  }

  aboutToAppear(): void {
    this.active = true;
    this.preview = this.readPreview();
    this.syncTheme();
    if (this.preview) {
      this.showSignIn({ ready: false, message: '', notice: '' });
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const clone: AppCloneContext = AppCloneContext.getInstance();
    clone.init(context);
    this.appCloneLocalOnly = clone.isLocalOnly();
    this.appCloneIsClone = clone.isClone();
    this.appCloneStatusText = clone.snapshot().statusText;
    // 首次启动（含卸载重装）：清掉残留登录态，直接显示登录页，准备工作在后台做。
    if (StartupSignIn.getInstance().takeFirstLaunch(context)) {
      StartupSignIn.getInstance().taken();
      void this.prepareFirstLaunch(context);
      if (!FIRST_LAUNCH_PREPARATION_BLOCKS_UI) { this.showSignIn({ ready: false, message: '', notice: '' }); }
      return;
    }
    StartupSignIn.getInstance().restore(context).then((restored: StartupRestore): void => {
      StartupSignIn.getInstance().taken();
      if (!this.active) { return; }
      if (!restored.ready) { this.showSignIn(restored); return; }
      if (restored.notice.length > 0) { appToast(restored.notice, AppToastKind.INFO); }
      this.enterMainPage();
    }).catch((): void => { if (this.active) { this.showSignIn({ ready: false, message: '', notice: '' }); } });
  }

  aboutToDisappear(): void {
    this.active = false;
    if (this.warmed) {
      this.warmed = false;
      rdpnapi.pageSweepCool();
    }
  }

  /** On the way into the app; before that, Back is the user's. */
  onBackPress(): boolean { return this.phase === 'success'; }

  pageTransition() {
    if (StartupVeil.up()) {
      PageTransitionEnter({ duration: 0 }).opacity(1)
      PageTransitionExit({ duration: 0 }).opacity(1)
    }
  }

  private async prepareFirstLaunch(context: common.UIAbilityContext): Promise<void> {
    try {
      await StartupSignIn.getInstance().prepare(context);
      const transition: AccountTransitionResult =
        await AccountSessionCoordinator.getInstance().transitionToOffline('first-launch');
      if (!transition.ok) { hilog.warn(0x0001, 'LoginPage', 'first launch not prepared: %{public}s', transition.message); }
    } catch (error) {
      // 首次启动准备不是首屏门禁：失败只降低账号与云能力，不能挡住登录页。
      hilog.warn(0x0001, 'LoginPage', 'first launch not prepared: %{public}s', (error as Error).message);
    }
  }

  // ---- coming up ----

  private showSignIn(restored: StartupRestore): void {
    this.noteBad = restored.message.length > 0;
    this.note = this.noteBad ? restored.message : this.restingNote();
    this.checkingLogin = false;
    setTimeout((): void => {
      if (!this.active) { return; }
      StartupVeil.leave();
      this.enter();
    }, DRAWN_MS);
  }

  /** The mark condenses, then the name, the line and the buttons come into focus one after another. */
  private enter(): void {
    const ui: UIContext = this.getUIContext();
    if (AppMotion.reduced()) {
      this.entered = PIECES.map((): boolean => true);
    } else {
      for (const i of PIECES) {
        ui.animateTo({ duration: AppMotion.duration(560), delay: AppMotion.delay(120 + i * 90), curve: AppMotion.easeEnter },
          (): void => { this.entered[i] = true; });
      }
      // The wave's programs are built while the page is read, not as it is pressed.
      setTimeout((): void => {
        if (!this.active || this.warmed) { return; }
        this.warmed = true;
        rdpnapi.pageSweepWarm();
      }, 900);
    }
  }

  private restingNote(): string {
    if (this.appCloneLocalOnly) {
      return this.appCloneStatusText + t('nav_hosts.loginpage.f266d2', undefined, '\n主机、凭据和密钥与主应用隔离；华为账号与云同步在分身中关闭。', this.i18nRevision);
    }
    return t('nav_hosts.loginpage.offline_note', undefined, '不登录也能用，主机只存在这台设备上。\n以后随时可以在设置里登录。', this.i18nRevision);
  }

  // ---- at work ----

  private begin(which: string): void {
    this.busy = which;
    this.phase = 'pending';
    this.skyMoving = false;
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => { this.noteShown = false; });
  }

  private back(message: string, bad: boolean, retry: boolean): void {
    this.phase = 'idle';
    this.retry = retry;
    this.skyMoving = true;
    this.busy = '';
    this.noteBad = bad;
    this.note = message.length > 0 ? message : this.restingNote();
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => { this.noteShown = true; });
  }

  private async signIn(): Promise<void> {
    if (this.busy.length > 0) { return; }
    this.begin('huawei');
    await this.pause(MERGE_MS);
    const result: SignInResult = this.preview ? await this.pretend() :
      await StartupSignIn.getInstance().signIn(getContext(this) as common.UIAbilityContext);
    if (!this.active) { return; }
    if (result.kind === 'ok') { await this.succeed('huawei'); return; }
    this.back(result.message, result.kind === 'failed', result.kind === 'failed');
    if (result.kind === 'unsupported') { this.showEnterpriseSheet = true; }
  }

  private async goOffline(): Promise<void> {
    if (this.busy.length > 0) { return; }
    this.begin('offline');
    // Not while the drop melts in: opening the stores would hold the thread it moves on.
    await this.pause(MERGE_MS);
    let result: SignInResult = { kind: 'ok', message: '' };
    if (!this.preview) { result = await StartupSignIn.getInstance().offline(getContext(this) as common.UIAbilityContext); }
    if (!this.active) { return; }
    if (result.kind === 'ok') { await this.succeed('offline'); return; }
    this.back(result.message, true, false);
  }

  /** A replay signs nobody in: what would have come of it is picked. */
  private async pretend(): Promise<SignInResult> {
    // The menu is the system's, in the app's theme.
    const ink: string = themePalette(this.appTheme, this.accentColor).text;
    try {
      const picked: promptAction.ActionMenuSuccessResponse = await promptAction.showActionMenu({
        title: t('nav_hosts.loginpage.preview_title', undefined, '想看哪一种结果？', this.i18nRevision),
        buttons: [
          { text: t('nav_hosts.loginpage.preview_ok', undefined, '登录成功', this.i18nRevision), color: ink },
          { text: t('nav_hosts.loginpage.preview_failed', undefined, '登录失败', this.i18nRevision), color: ink },
          { text: t('nav_hosts.loginpage.preview_unsupported', undefined, '账号不支持', this.i18nRevision), color: ink }
        ]
      });
      if (picked.index === 1) { return { kind: 'failed', message: signInFailureMessage(1001502005) }; }
      if (picked.index === 2) { return { kind: 'unsupported', message: '' }; }
      return { kind: 'ok', message: '' };
    } catch (_error) {
      // Put away: as closing the system's own sheet does.
      return { kind: 'cancelled', message: signInFailureMessage(SIGN_IN_CANCELLED) };
    }
  }

  private pause(ms: number): Promise<void> {
    return new Promise<void>((resolve): void => { setTimeout((): void => { resolve(); }, AppMotion.duration(ms)); });
  }

  /** It worked: a wave from under the button, the page turns to mist, and the home page comes up out of it. */
  private async succeed(which: string): Promise<void> {
    // Nothing the wave does may keep the user from what is already theirs.
    try {
      if (!await this.wave(which)) {
        this.phase = 'success';
        await this.pause(DONE_MS);
      }
      if (!this.active) { return; }
      await StartupVeil.freeze(this.getUIContext(), getContext(this), this.theme, (): boolean => this.active);
    } catch (error) {
      hilog.warn(0x0001, 'LoginPage', 'no turn: %{public}s', (error as Error).message);
    }
    cutLiteSweep();
    if (this.active) { this.enterMainPage(); }
  }

  /** False when no wave could be played. Returns once the ring has run; its colour may still hang on the edges. */
  private async wave(which: string): Promise<boolean> {
    const ui: UIContext = this.getUIContext();
    if (AppMotion.reduced()) { return false; }
    const picture: LitePicture | null = await this.picture();
    if (picture === null || !this.active) { return false; }
    const scene = ui.getComponentUtils().getRectangleById(SCENE_ID);
    const button = ui.getComponentUtils().getRectangleById(this.buttonId(which));
    const form: LiteForm = liteFormOf(ui, this.look(which), this.look(which).pending, true, false, ui.px2vp(button.size.width));
    const area: LiteBox = { x: 0, y: 0, w: ui.px2vp(scene.size.width), h: ui.px2vp(scene.size.height) };
    const source: LiteBox = { x: ui.px2vp(button.windowOffset.x - scene.windowOffset.x) + form.left,
      y: ui.px2vp(button.windowOffset.y - scene.windowOffset.y), w: form.right - form.left, h: BUTTON_HEIGHT };
    return new Promise<boolean>((resolve: (played: boolean) => void): void => {
      this.sweep = pageLiteSweep(ui, {
        area: area, source: source, button: false, accent: '#0A6CFF', old: picture, gatherMs: SIGN_IN_GATHER_MS,
        onCovered: (): Promise<LitePicture | null> => Promise.resolve<LitePicture | null>(LITE_SAME_PAGE),
        onRun: (): void => {
          this.phase = 'success';
          setTimeout((): void => { resolve(true); }, AppMotion.duration(SIGN_IN_WAVE_MS));
        }
      }, (covered: boolean): void => {
        this.sweep = null;
        // Over before the ring was out: there is nothing to wait for.
        resolve(covered);
      });
    });
  }

  /** The page as it stands, its buttons left out: they go on being themselves over the wave. */
  private async picture(): Promise<LitePicture | null> {
    let timer: number = -1;
    try {
      const take = async (): Promise<LitePicture | null> => {
        const ui: UIContext = this.getUIContext();
        const scene = ui.getComponentUtils().getRectangleById(SCENE_ID);
        const fit: number = Math.min(1, Math.sqrt(LITE_SWEEP_PIXELS / Math.max(1, scene.size.width * scene.size.height)));
        return litePictureOf(await ui.getComponentSnapshot().get(SCENE_ID, { scale: fit, waitUntilRenderFinished: true }));
      };
      return await Promise.race<LitePicture | null>([take(), new Promise<LitePicture | null>((resolve): void => {
        timer = setTimeout((): void => { resolve(null); }, PICTURE_LIMIT_MS);
      })]);
    } catch (error) {
      hilog.warn(0x0001, 'LoginPage', 'no picture: %{public}s', (error as Error).message);
      return null;
    } finally {
      if (timer !== -1) { clearTimeout(timer); }
    }
  }

  private enterMainPage(): void {
    if (this.preview) {
      router.back();
      setTimeout((): void => { StartupVeil.leave(); }, PREVIEW_RETURN_MS);
      return;
    }
    // What stands over this page goes on standing over the home page, until that has its hosts.
    if (StartupVeil.up()) { markLaunchVeilPending(); }
    router.replaceUrl({ url: 'pages/HostListPage' });
  }

  // ---- how it looks ----

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private dark(): boolean { return this.theme !== 'light'; }

  private ink(): string { return this.dark() ? '#FFFFFF' : '#0C1A30'; }

  private ink2(): string { return this.dark() ? '#E2ECFA' : '#1D3655'; }

  /** Text for components that take a string; the string resource stays the one source of the copy. */
  private str(res: Resource): string {
    try { return getContext(this).resourceManager.getStringSync(res.id); } catch (_error) { return ''; }
  }

  private look(which: string): LiteButtonLook {
    const look: LiteButtonLook = new LiteButtonLook();
    look.height = BUTTON_HEIGHT;
    look.fontSize = AppType.callout.size;
    if (which === 'huawei') {
      look.idle = this.retry ? t('nav_hosts.loginpage.retry', undefined, '重试登录', this.i18nRevision) : this.str($r('app.string.btn_login_huawei'));
      look.pending = t('nav_hosts.loginpage.signing_in', undefined, '正在登录…', this.i18nRevision);
      look.success = t('nav_hosts.loginpage.signed_in', undefined, '已登录', this.i18nRevision);
    } else {
      look.idle = !this.appCloneLocalOnly ? t('nav_hosts.loginpage.use_offline', undefined, '离线使用', this.i18nRevision) :
        (this.appCloneIsClone ? t('nav_hosts.loginpage.dcf3ca', undefined, '进入应用分身', this.i18nRevision) :
        t('nav_hosts.loginpage.51cc88', undefined, '进入本地模式', this.i18nRevision));
      look.pending = t('nav_hosts.loginpage.opening', undefined, '正在准备…', this.i18nRevision);
      look.success = t('nav_hosts.loginpage.opened', undefined, '可以用了', this.i18nRevision);
    }
    if (which === 'huawei' || this.appCloneLocalOnly) {
      look.fill = '#0A6CFF';
      look.ink = '#FFFFFF';
    } else {
      look.fill = this.dark() ? '#2EFFFFFF' : '#80FFFFFF';
      look.ink = this.ink();
      look.rim = this.dark() ? '#4DFFFFFF' : '#B3FFFFFF';
    }
    return look;
  }

  private buttonId(which: string): string { return 'login-' + which; }

  private hold(which: string): void {
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springSnappy()), (): void => { this.pressed = which; });
  }

  @Builder private action(which: string) {
    Row() {
      LiteActionButton({ phase: this.busy === which ? this.phase : 'idle', look: this.look(which), themeOverride: this.theme })
    }
    .id(this.buttonId(which))
    .opacity(this.busy.length === 0 || this.busy === which ? 1 : 0)
    .animation(AppMotion.ease(AppMotion.standard))
    .scale(this.pressed === which ? { x: 0.97, y: 0.97 } : { x: 1, y: 1 })
    .enabled(this.busy.length === 0).focusable(true)
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.hold(which); }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.hold(''); }
    })
    .onClick((): void => { void (which === 'huawei' ? this.signIn() : this.goOffline()); })
  }

  private buttonsHeight(): number { return this.appCloneLocalOnly ? BUTTON_HEIGHT : BUTTON_HEIGHT * 2 + AppSpace.lg; }

  private around(): Padding {
    return { left: AppSpace.xxxl, right: AppSpace.xxxl, top: px2vp(this.topRectHeight) + AppSpace.xl,
      bottom: px2vp(this.bottomRectHeight) + (this.breakpoint === 'sm' ? AppSpace.xl : AppSpace.huge) };
  }

  build() {
    Stack() {
      if (this.checkingLogin) {
        // StartupVeil stands over this; it is only seen where that could not be put up.
        Column() {
          LoadingProgress().width(AppSize.spinnerLg).height(AppSize.spinnerLg)
            .color(appUiAccentInk(this.accentColor, this.pal().text))
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(this.pal().bg)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      } else {
        // The scene: everything but the buttons.
        Stack() {
          StartupSky({ dark: this.dark(), moving: this.skyMoving })
          if (this.dark()) {
            Column().width('100%').height('100%').hitTestBehavior(HitTestMode.None)
              .radialGradient({ center: ['50%', '55%'], radius: '75%', colors: [['#66041228', 0], ['#1F041228', 1]] })
          }
          Column() {
            Column() {
              StartupMark({ dark: this.dark(), side: 164 })
                .opacity(this.entered[0] ? 1 : 0).blur(this.entered[0] ? 0 : 24)
                .scale({ x: this.entered[0] ? 1 : 1.12, y: this.entered[0] ? 1 : 1.12 })
              Text('RemoteDesktop')
                .fontSize(AppType.display.size).lineHeight(AppType.display.lineHeight).fontWeight(AppWeight.bold)
                .fontColor(this.ink()).fontFamily(AppConfig.fontFamily).maxLines(1)
                .minFontSize(AppType.title2.size).maxFontSize(AppType.display.size)
                .margin({ top: AppSpace.lg })
                .opacity(this.entered[1] ? 1 : 0).translate({ y: this.entered[1] ? 0 : 14 })
              Text(t('nav_hosts.loginpage.tagline', undefined, '连接你的每一台电脑', this.i18nRevision))
                .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontColor(this.ink2())
                .fontFamily(AppConfig.fontFamily).margin({ top: AppSpace.sm }).textAlign(TextAlign.Center)
                .opacity(this.entered[2] ? 1 : 0).translate({ y: this.entered[2] ? 0 : 14 })
            }
            .layoutWeight(1).justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)

            // Where the buttons stand.
            Column().width(1).height(this.buttonsHeight())

            Column() {
              Text(this.note)
                .fontSize(AppType.footnote.size).lineHeight(AppType.body.lineHeight)
                .fontColor(!this.noteBad ? this.ink2() : (this.dark() ? '#FFC2C4' : '#99111A'))
                .fontWeight(this.noteBad ? AppWeight.semibold : AppWeight.regular)
                .fontFamily(AppConfig.fontFamily).textAlign(TextAlign.Center).maxLines(4)
                .constraintSize({ maxWidth: NOTE_MAX_WIDTH })
                .opacity(this.entered[4] && this.noteShown ? 1 : 0)
                .accessibilityText(this.note)
            }
            .height(NOTE_HEIGHT).justifyContent(FlexAlign.Start).margin({ top: AppSpace.lg })
          }
          .width('100%').height('100%').padding(this.around())
        }
        .id(SCENE_ID).width('100%').height('100%')

        if (this.sweep !== null) {
          LiteSweepView({ params: this.sweep as LiteSweepParams })
        }

        Column() {
          Blank()
          Column({ space: AppSpace.lg }) {
            if (!this.appCloneLocalOnly) {
              this.action('huawei')
            }
            this.action('offline')
          }
          .height(this.buttonsHeight()).alignItems(HorizontalAlign.Center)
          .opacity(this.entered[3] ? 1 : 0).translate({ y: this.entered[3] ? 0 : 16 })
          Column().width(1).height(NOTE_HEIGHT).margin({ top: AppSpace.lg })
        }
        .width('100%').height('100%').padding(this.around())
        .hitTestBehavior(HitTestMode.Transparent)
        .bindSheet($$this.showEnterpriseSheet, this.enterpriseSheetBuilder(),
          appSheetOptions(this.pal(), this.breakpoint, { height: SheetSize.FIT_CONTENT }))
      }
    }
    .width('100%').height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  // ==================== 企业认证说明 Sheet ====================
  @Builder enterpriseSheetBuilder() {
    Column() {
      Column() {
        SymbolGlyph($r('sys.symbol.info_circle')).fontSize(AppSize.iconLg)
          .fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
      }
      .width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.full)
      .backgroundColor(this.pal().primarySoft).justifyContent(FlexAlign.Center)
      .margin({ top: AppSpace.xxxl, bottom: AppSpace.lg })
      .accessibilityLevel('no')

      Text($r('app.string.enterprise_info_title'))
        .fontSize(AppType.headline.size).lineHeight(AppType.headline.lineHeight).fontWeight(AppWeight.bold)
        .fontColor(this.pal().text).textAlign(TextAlign.Center)
        .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
        .margin({ bottom: AppSpace.sm })

      Text($r('app.string.enterprise_info_desc1'))
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
        .textAlign(TextAlign.Center)
        .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
        .margin({ bottom: AppSpace.xs })

      Text($r('app.string.enterprise_info_desc2'))
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
        .textAlign(TextAlign.Center)
        .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
        .margin({ bottom: AppSpace.xl })

      AppButton({
        label: this.str($r('app.string.btn_i_know')),
        kind: AppButtonKind.PRIMARY, stretch: true,
        onTap: (): void => { this.showEnterpriseSheet = false; }
      }).width('70%').margin({ bottom: AppSpace.xxxl })
    }
    .width('100%')
    .backgroundColor(this.pal().sheetBg)
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxl)
  }
}
