import { ComponentContent, UIContext } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { effectKit } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppMotion, themePalette } from '../../common/Theme';
import { twinScaleDuration } from '../../common/TwinClock';
import {
  STARTUP_PUFFS, StartupPuff, startupLaunchSkyRawfile, VEIL_CLEAR_MS, VEIL_FOG_MS, VEIL_GONE_MS, VEIL_LIGHT_MS,
  VEIL_LIMIT_MS, VEIL_MARK_DELAY_MS, VEIL_PUFF_MS, VEIL_REDUCED_MS, VEIL_SOFT_MS, veilLeaveWaitMs
} from '../../services/StartupMotionPolicy';

const TAG: string = 'StartupVeil';
/** A window that takes longer than this to photograph changes page without the mist. */
const PICTURE_LIMIT_MS: number = 260;
/** The blurred pictures are this wide, px: what is out of focus needs no more. */
const FOG_WIDTH_PX: number = 330;
const SOFT_BLUR_PX: number = 9;
const FOG_BLUR_PX: number = 36;
const MARK: number = 150;

class StartupVeilParams {
  /** The cold start's own picture; otherwise a page, frozen as it was. */
  launch: boolean = true;
  dark: boolean = false;
  reduced: boolean = false;
  ground: string = '#FFFFFF';
  /** The page just out of focus, and as mist. */
  soft: image.PixelMap | null = null;
  fog: image.PixelMap | null = null;
  began: number = 0;
  /** The view's, once it is up. */
  leave: () => void = (): void => {};
  leaving: boolean = false;
  onGone: () => void = (): void => {};
}

/** RD, with the light on its edge: `lit` 0 is dark, 1 the light has run along all of it. */
@Component
export struct StartupMark {
  @Prop dark: boolean = false;
  @Prop side: number = MARK;
  /** 0 … 1; animate it. */
  @Prop lit: number = 1;
  @Prop glow: number = 1;

  build() {
    Stack() {
      Image($rawfile('startup/rd_halo.png')).width(this.side * 1.5).height(this.side * 1.5)
        .opacity((this.dark ? 0.85 : 0.35) * this.lit * this.glow)
      Image($rawfile(this.dark ? 'startup/rd_body_dark.png' : 'startup/rd_body_light.png'))
        .width(this.side).height(this.side).syncLoad(true)
      // The light, wiped in from the upper left: one gradient that only moves.
      Stack({ alignContent: Alignment.TopStart }) {
        Image($rawfile('startup/rd_light.png')).width(this.side).height(this.side)
        Column().width(this.side * 3).height(this.side)
          .linearGradient({ angle: 90, colors: [['#FF000000', 0], ['#FF000000', 0.36], ['#00000000', 0.64], ['#00000000', 1]] })
          .translate({ x: -this.side * 2 + this.side * 2 * this.lit })
          .blendMode(BlendMode.DST_IN)
      }
      .width(this.side).height(this.side).clip(true)
      .blendMode(BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN)
      .opacity(this.glow)
    }
    .width(this.side).height(this.side)
    .accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
  }
}

@Component
struct StartupVeilView {
  params: StartupVeilParams = new StartupVeilParams();
  @State private viewW: number = 360;
  @State private viewH: number = 780;
  @State private skyIn: boolean = false;
  @State private markIn: boolean = false;
  @State private lit: number = 0;
  @State private breath: number = 1;
  @State private softIn: boolean = false;
  @State private fogIn: boolean = false;
  /** The mist stirring while it stands. */
  @State private swirl: number = 0;
  @State private gone: boolean = false;
  @State private puff: number = 0;
  @State private drift: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    const p: StartupVeilParams = this.params;
    p.leave = (): void => { this.clear(); };
    this.markIn = p.launch && p.reduced;
    this.lit = p.reduced ? 1 : 0;
  }

  aboutToDisappear(): void {
    if (this.timer !== -1) { clearTimeout(this.timer); this.timer = -1; }
  }

  private to(ms: number, curve: Curve, apply: () => void, delay: number = 0): void {
    this.getUIContext().animateTo({ duration: AppMotion.duration(ms), curve: curve, delay: AppMotion.delay(delay) }, apply);
  }

  /** RD comes up out of the ground alone, and a light runs along its edge. */
  private light(): void {
    if (this.params.leaving || this.params.reduced) { return; }
    this.to(VEIL_LIGHT_MS * 0.4, Curve.EaseOut, (): void => { this.markIn = true; });
    this.to(VEIL_LIGHT_MS, Curve.EaseInOut, (): void => { this.lit = 1; this.skyIn = true; });
    this.breathe(VEIL_LIGHT_MS + 200);
  }

  private breathe(delay: number): void {
    if (!AppMotion.loopAllowed()) { return; }
    this.getUIContext().animateTo({ duration: 900, delay: AppMotion.delay(delay), curve: Curve.EaseInOut, iterations: -1,
      playMode: PlayMode.Alternate }, (): void => { this.breath = 0.45; });
  }

  /**
   * The page under it goes out of focus: a blurred picture of it comes in over it, then one far out of focus, which
   * stays as mist for as long as the next page needs. From VEIL_SOFT_MS on nothing of what is under it can be seen.
   */
  private toFog(): void {
    this.to(VEIL_SOFT_MS, Curve.EaseOut, (): void => { this.softIn = true; });
    this.timer = setTimeout((): void => {
      this.fogIn = true;
      this.to(4000, Curve.EaseOut, (): void => { this.swirl = 1; });
      this.to(VEIL_FOG_MS - VEIL_SOFT_MS, Curve.EaseInOut, (): void => { this.softIn = false; }, 16);
      this.timer = setTimeout((): void => {
        this.timer = -1;
        if (this.params.leaving) { return; }
        this.to(400, Curve.EaseOut, (): void => { this.markIn = true; this.lit = 1; });
        this.breathe(400);
      }, VEIL_MARK_DELAY_MS);
    }, twinScaleDuration(VEIL_SOFT_MS) + 16);
  }

  private clear(): void {
    if (this.params.reduced) {
      this.getUIContext().animateTo({ duration: VEIL_REDUCED_MS, curve: Curve.Linear }, (): void => { this.gone = true; });
      return;
    }
    // Ends the breathing from where it is.
    this.getUIContext().animateTo({ duration: 0 }, (): void => { this.breath = 1; });
    this.to(VEIL_CLEAR_MS, Curve.EaseIn, (): void => { this.gone = true; this.softIn = false; });
    this.to(VEIL_PUFF_MS, Curve.Linear, (): void => { this.drift = 1; });
    this.getUIContext().keyframeAnimateTo({ iterations: 1 }, [
      { duration: AppMotion.duration(VEIL_PUFF_MS * 0.42), curve: Curve.EaseOut, event: (): void => { this.puff = 1; } },
      { duration: AppMotion.duration(VEIL_PUFF_MS * 0.58), curve: Curve.EaseIn, event: (): void => { this.puff = 0; } }
    ]);
  }

  @Builder private vapour() {
    ForEach(STARTUP_PUFFS, (one: StartupPuff): void => {
      Image($rawfile(this.params.dark ? 'startup/puff_dark.png' : 'startup/puff.png'))
        .width(Math.max(this.viewW, this.viewH) * one.size).height(Math.max(this.viewW, this.viewH) * one.size)
        .position({ x: this.viewW * one.x, y: this.viewH * one.y }).markAnchor({ x: '50%', y: '50%' })
        .translate({ x: this.viewW * one.driftX * this.drift, y: this.viewH * one.driftY * this.drift })
        .scale({ x: 0.7 + 0.8 * this.drift, y: 0.7 + 0.8 * this.drift })
        .opacity(this.puff * one.strength * (this.params.dark ? 0.34 : 0.8))
    }, (one: StartupPuff): string => `${one.x}:${one.y}`)
  }

  build() {
    Stack() {
      Stack() {
        if (this.params.launch) {
          Column().width('100%').height('100%').backgroundColor(this.params.ground)
          Image($rawfile(startupLaunchSkyRawfile(this.params.dark, this.viewW > this.viewH)))
            .width('100%').height('100%').objectFit(ImageFit.Cover).opacity(this.skyIn ? 1 : 0)
        } else {
          if (this.params.fog !== null) {
            Image(this.params.fog).width('100%').height('100%').objectFit(ImageFit.Fill).syncLoad(true)
              .scale({ x: 1.04 + 0.1 * this.swirl, y: 1.04 + 0.1 * this.swirl }).rotate({ angle: 1.5 * this.swirl })
              .opacity(this.fogIn ? 1 : 0)
          }
          if (this.params.soft !== null) {
            Image(this.params.soft).width('100%').height('100%').objectFit(ImageFit.Fill).syncLoad(true).opacity(this.softIn ? 1 : 0)
          }
        }
        StartupMark({ dark: this.params.dark, lit: this.lit, glow: this.breath })
          .opacity(this.markIn ? 1 : 0).blur(this.gone ? 18 : 0)
      }
      .width('100%').height('100%')
      .opacity(this.gone ? 0 : 1)
      .scale(this.gone && !this.params.reduced ? { x: 1.06, y: 1.06 } : { x: 1, y: 1 })
      .onAppear((): void => { if (this.params.launch) { this.light(); } else { this.toFog(); } })

      if (!this.params.reduced) {
        Stack({ alignContent: Alignment.TopStart }) { this.vapour() }
          .width('100%').height('100%').hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%').height('100%').clip(true)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onSizeChange((_old: SizeOptions, now: SizeOptions): void => {
      this.viewW = Number(now.width ?? 360);
      this.viewH = Number(now.height ?? 780);
    })
    // From the moment it starts to go, the page under it is the user's.
    .hitTestBehavior(this.gone ? HitTestMode.None : HitTestMode.Block)
    .accessibilityLevel('no-hide-descendants')
  }
}

@Builder
function startupVeilLayer(params: StartupVeilParams) {
  StartupVeilView({ params: params })
}

/**
 * What stands between two pages as the app opens: the cold start's RD, or the page that was there turning to mist.
 * It lies over the pages, so the page under it can change (and its thread be busy) while it plays: every motion in it
 * is a property animation, and everything blurred was blurred once, before.
 */
export class StartupVeil {
  private static params: StartupVeilParams | null = null;
  private static content: ComponentContent<StartupVeilParams> | null = null;
  private static ui: UIContext | null = null;
  private static limit: number = -1;

  static up(): boolean { return StartupVeil.params !== null; }

  /** The cold start. False when nothing could be put over the pages. */
  static launch(ui: UIContext, theme: string): boolean {
    if (StartupVeil.up()) { return true; }
    const params: StartupVeilParams = new StartupVeilParams();
    params.dark = theme !== 'light';
    params.reduced = AppMotion.reduced();
    params.ground = themePalette(theme, AppStorage.get<string>('accentColor') ?? '#007DFF').bg;
    return StartupVeil.show(ui, params);
  }

  /**
   * Turns the window as it stands to mist. Back once the mist hides the page, which may then change under it; false
   * when it could not be done: change pages as they are.
   */
  static async freeze(ui: UIContext, context: common.Context, theme: string,
    wanted: () => boolean = (): boolean => true): Promise<boolean> {
    if (AppMotion.reduced()) { return false; }
    StartupVeil.drop();
    const params: StartupVeilParams = new StartupVeilParams();
    params.launch = false;
    params.dark = theme !== 'light';
    if (!await StartupVeil.blurred(params, context as common.UIAbilityContext)) { return false; }
    // The page may have gone while its picture was made.
    if (!wanted() || !StartupVeil.show(ui, params)) {
      StartupVeil.release(params);
      return false;
    }
    await new Promise<void>((resolve): void => { setTimeout((): void => { resolve(); }, twinScaleDuration(VEIL_SOFT_MS) + 48); });
    return true;
  }

  /** The next page is there: goes, as mist. `onGone` once nothing of it is left. */
  static leave(onGone: () => void = (): void => {}): void {
    const params: StartupVeilParams | null = StartupVeil.params;
    if (params === null) { onGone(); return; }
    if (params.leaving) {
      const earlier: () => void = params.onGone;
      params.onGone = (): void => { earlier(); onGone(); };
      return;
    }
    params.leaving = true;
    params.onGone = onGone;
    setTimeout((): void => {
      if (StartupVeil.params !== params) { return; }
      setTimeout((): void => { if (StartupVeil.params === params) { StartupVeil.drop(); } },
        params.reduced ? VEIL_REDUCED_MS + 50 : twinScaleDuration(VEIL_GONE_MS));
      try { params.leave(); } catch (_error) { StartupVeil.drop(); }
    }, params.launch || params.reduced ? 0 : veilLeaveWaitMs(Date.now() - params.began));
  }

  /** Takes it away as it is. */
  static drop(): void {
    const params: StartupVeilParams | null = StartupVeil.params;
    const content: ComponentContent<StartupVeilParams> | null = StartupVeil.content;
    const ui: UIContext | null = StartupVeil.ui;
    StartupVeil.params = null;
    StartupVeil.content = null;
    StartupVeil.ui = null;
    if (StartupVeil.limit !== -1) { clearTimeout(StartupVeil.limit); StartupVeil.limit = -1; }
    if (content !== null && ui !== null) {
      try { ui.getOverlayManager().removeComponentContent(content); } catch (_error) { /* The window is gone. */ }
      content.dispose();
    }
    if (params === null) { return; }
    // The last frame may still be reading them.
    setTimeout((): void => { StartupVeil.release(params); }, 120);
    params.onGone();
  }

  private static show(ui: UIContext, params: StartupVeilParams): boolean {
    StartupVeil.drop();
    try {
      const content: ComponentContent<StartupVeilParams> = new ComponentContent(ui, wrapBuilder(startupVeilLayer), params);
      ui.getOverlayManager().addComponentContent(content);
      params.began = Date.now();
      StartupVeil.params = params;
      StartupVeil.content = content;
      StartupVeil.ui = ui;
      // Whatever goes wrong under it, the app is not left behind it.
      StartupVeil.limit = setTimeout((): void => { StartupVeil.limit = -1; StartupVeil.leave(); }, VEIL_LIMIT_MS);
      return true;
    } catch (error) {
      hilog.warn(0x0000, TAG, 'not shown: %{public}s', (error as Error).message);
      return false;
    }
  }

  private static async picture(context: common.UIAbilityContext): Promise<image.PixelMap | null> {
    let late: boolean = false;
    let timer: number = -1;
    try {
      const shot: Promise<image.PixelMap | null> = context.windowStage.getMainWindowSync().snapshot()
        .then((map: image.PixelMap): image.PixelMap | null => {
          if (late) { void map.release(); return null; }
          return map;
        });
      return await Promise.race<image.PixelMap | null>([shot, new Promise<image.PixelMap | null>((resolve): void => {
        timer = setTimeout((): void => { late = true; resolve(null); }, PICTURE_LIMIT_MS);
      })]);
    } catch (error) {
      hilog.warn(0x0000, TAG, 'no picture: %{public}s', (error as Error).message);
      return null;
    } finally {
      if (timer !== -1) { clearTimeout(timer); }
    }
  }

  private static release(params: StartupVeilParams): void {
    for (const one of [params.soft, params.fog]) {
      if (one !== null) { void one.release(); }
    }
    params.soft = null;
    params.fog = null;
  }

  /** The window out of focus, twice. Blurred once, small: the screen never has to blur a thing as it moves. */
  private static async blurred(params: StartupVeilParams, context: common.UIAbilityContext): Promise<boolean> {
    const sharp: image.PixelMap | null = await StartupVeil.picture(context);
    if (sharp === null) { return false; }
    let small: image.PixelMap | null = null;
    try {
      const info: image.ImageInfo = await sharp.getImageInfo();
      const k: number = Math.min(1, FOG_WIDTH_PX / Math.max(1, Math.min(info.size.width, info.size.height)));
      small = await sharp.createScaledPixelMap(k, k, image.AntiAliasingLevel.LOW);
      params.soft = await effectKit.createEffect(small).blur(SOFT_BLUR_PX, effectKit.TileMode.CLAMP).getEffectPixelMap();
      params.fog = await effectKit.createEffect(small).blur(FOG_BLUR_PX, effectKit.TileMode.CLAMP)
        .brightness(params.dark ? 0.05 : 0.12).getEffectPixelMap();
      return true;
    } catch (error) {
      hilog.warn(0x0000, TAG, 'no mist: %{public}s', (error as Error).message);
      StartupVeil.release(params);
      return false;
    } finally {
      void sharp.release();
      if (small !== null) { void small.release(); }
    }
  }
}
