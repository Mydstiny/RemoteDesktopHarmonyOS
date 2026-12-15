import { ColorMetrics, LengthMetrics, LengthMetricsUnit, curves } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppElevationLevel, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation } from '../common/AppTokens';
import { appUiButtonFill, appUiLayer, appUiOnAccentText, appUiTint } from '../common/AppUiColorPolicy';
import { sessionGlass, SessionGlassTone } from '../common/SessionGlass';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { GLASS_FADE_MS, GlassAsk, GlassCanvas, glassColor, glassContrast, GlassKind, glassLaid, GlassPicture, GlassTurn } from './ui/GlassSurface';

/** How the chosen option is drawn. */
export enum SlidingSegmentTone {
  /** A raised light pill on the track: page tabs, view switches. */
  NEUTRAL = 0,
  /** An accent-filled pill: a setting's value (one of a few choices). */
  ACCENT = 1
}

/** The gap around the pill inside the track, and between options. */
const TRACK_INSET: number = 3;
const OPTION_GAP: number = 2;
/** The open lens grows by this share of the pill's height, so it fills the track without leaving it. */
const LENS_LIFT: number = 0.2;
/** How much the label under the open lens is magnified. */
const LENS_MAGNIFY: number = 1.06;
/** A travelling pill stretches by this share of the distance, at most this share of an option's width. */
const STRETCH_OF_DISTANCE: number = 0.35;
const STRETCH_LIMIT: number = 0.4;
/** The lens stays open this long after it sets off, so it closes as it lands. */
const LENS_TRAVEL_MS: number = 240;
/** The room the glass's canvas has on either side. */
const GLASS_PAD_X: number = 16;

/**
 * The capsule slider for picking one of a few options: a capsule track whose capsule pill slides to the chosen option
 * with a spring, labels easing between their colours, a hovered option lighting up and a pressed one giving a little.
 *
 * Held, dragged or travelling, the pill is Liquid Glass UI's lens (GlassCanvas): clear glass that bends and magnifies the
 * labels it passes, settling back into the pill. Where that cannot be drawn in time the pill itself opens a little, its
 * trailing edge lagging so that it stretches along the way: only springs that do not ring (damping >= 0.8), all run by
 * the render thread.
 *
 * Used for tabs (NEUTRAL) and for setting values (ACCENT) instead of a row of separate buttons.
 *
 * The owner keeps the value: `selected` in, `onSelect` out. The pill moves at once on a tap; when the owner refuses
 * the change (a failed save) it bumps `revision` and the pill slides back to `selected`. `disabled` lists options that
 * cannot be chosen now (drawn dimmed, announced as unavailable). Each option keeps a 44vp touch area. `radius` is no
 * longer used (the shape is always a capsule); it stays so existing callers compile.
 */
@Component
export struct SlidingSegment {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop labels: string[] = [];
  @Prop @Watch('follow') selected: number = 0;
  @Prop @Watch('snapBack') revision: number = 0;
  @Prop disabled: number[] = [];
  @Prop tone: SlidingSegmentTone = SlidingSegmentTone.NEUTRAL;
  @Prop itemHeight: number = 34;
  @Prop radius: number = 9;
  /** Spoken before each option ("显示方式：适应窗口"), so a row of segments says what it sets. */
  @Prop a11yPrefix: string = '';
  /**
   * Colours for a segment on a surface that is not the theme's (the session glass over the remote picture). Empty
   * keeps the theme colours. Only for the NEUTRAL tone.
   */
  @Prop trackColor: string = '';
  @Prop pillColor: string = '';
  @Prop inkColor: string = '';
  @Prop ink2Color: string = '';
  /**
   * On the session glass: the glass's own theme ('light' / 'dark'), which is not always the app's. It gives the track,
   * the labels and a NEUTRAL pill the glass's colours; the four colours above still win. '' off the glass.
   */
  @Prop glassTheme: string = '';
  /** The chosen label's own colour, when the pill is not a surface `inkColor` reads on. */
  @Prop pillInkColor: string = '';
  @Prop labelSize: number = AppType.footnote.size;
  onSelect: (index: number) => void = (_index: number): void => {};
  /** A tap on the option that is already chosen (most owners ignore it; one that reopens a prompt listens). */
  onReselect: (index: number) => void = (_index: number): void => {};
  /** Where the pill is drawn (it chases `selected` with a spring). */
  @State private shown: number = 0;
  @State private trackWidth: number = 0;
  @State private hoverIndex: number = -1;
  @State private pressIndex: number = -1;

  /** Extra width at the pill's right edge while it travels. */
  @State private stretch: number = 0;
  /** The pill is between two options. */
  @State private travelling: boolean = false;
  /** Where the pill's left edge is while a finger drags it; -1 when nobody does. */
  @State private dragX: number = -1;
  private travelTimer: number = -1;
  /** The option it is to come to rest on; the plain pill may still be behind (`shown`). */
  @State private goal: number = 0;
  /** Where a finger drags the lens, from the track's left edge; -1 when nobody does. */
  @State private lensX: number = -1;
  @State private glassUp: boolean = false;
  @State private there: boolean = false;
  /** The labels look as they will without the glass. */
  @State private landed: boolean = true;
  private readonly turn: GlassTurn = new GlassTurn((up: boolean, there: boolean): void => {
    this.glassUp = up;
    this.there = there;
    if (!there) { this.landed = true; }
    if (there) { this.shown = this.goal; }
  }, (): void => { this.slidePlain(this.goal); }, (): void => { this.landed = true; });

  aboutToAppear(): void {
    this.shown = this.selected;
    this.goal = this.selected;
    GlassTurn.warm();
  }

  aboutToDisappear(): void {
    clearTimeout(this.travelTimer);
    this.turn.stop();
  }

  /** A change made from outside (a default chosen later, a search) slides the pill too. */
  private follow(): void { this.slideTo(this.selected); }

  /** The owner refused the last tap: back to what it holds. */
  private snapBack(): void { this.slideTo(this.selected); }

  private slideTo(index: number): void {
    // A finger holds the pill: it lands where that finger lets go.
    if (this.dragX >= 0 || this.goal === index) { return; }
    this.goal = index;
    if (index >= 0 && this.shown >= 0 && this.trackWidth > 0 && this.turn.wake()) {
      if (this.pressIndex < 0) { this.turn.letGo(); }
      if (this.there) {
        this.landed = false;
        this.shown = index;
      }
      return;
    }
    this.slidePlain(index);
  }

  /** The pill without its glass. */
  private slidePlain(index: number): void {
    const from: number = this.shown;
    if (from === index) { return; }
    const ui: UIContext = this.getUIContext();
    const goesRight: boolean = index > from;
    // The pill's left edge moves on this spring and its right edge on spring + stretch: going right the left edge
    // trails, going left it leads.
    ui.animateTo(AppMotion.spring(goesRight ? AppMotion.springOf(0.4, 0.88) : AppMotion.springOf(0.28, 0.88)),
      (): void => { this.shown = index; });
    if (from < 0 || index < 0 || this.trackWidth <= 0 || AppMotion.reduced()) { return; }
    const reach: number = Math.min(Math.abs(index - from) * this.optionStep() * STRETCH_OF_DISTANCE,
      this.itemWidth() * STRETCH_LIMIT);
    ui.keyframeAnimateTo({ iterations: 1 }, [
      { duration: AppMotion.duration(110), curve: Curve.EaseOut, event: (): void => { this.stretch = reach; } },
      {
        duration: AppMotion.duration(260), curve: curves.cubicBezierCurve(0.22, 1, 0.36, 1),
        event: (): void => { this.stretch = 0; }
      }
    ]);
    clearTimeout(this.travelTimer);
    this.travelling = true;
    this.travelTimer = setTimeout((): void => { this.travelling = false; }, AppMotion.duration(LENS_TRAVEL_MS));
  }

  /** From one option's left edge to the next one's. */
  private optionStep(): number { return this.itemWidth() + OPTION_GAP; }

  private pillX(): number { return this.dragX >= 0 ? this.dragX : this.shown * this.optionStep(); }

  /** The pill is an open lens: held, dragged or on its way. */
  private lensOpen(): boolean {
    return !AppMotion.reduced() &&
      (this.travelling || this.dragX >= 0 || (this.pressIndex >= 0 && this.pressIndex === this.shown));
  }

  private lensScale(length: number): number {
    return this.lensOpen() && length > 0 ? 1 + this.itemHeight * LENS_LIFT / length : 1;
  }

  /** The option nearest to `x` (in the row of options) that can be chosen; -1 when none can. */
  private nearestOption(x: number): number {
    let best: number = -1;
    let gap: number = Number.MAX_VALUE;
    for (let i = 0; i < this.labels.length; i++) {
      const away: number = Math.abs(i * this.optionStep() + this.itemWidth() / 2 - x);
      if (!this.isDisabled(i) && away < gap) {
        best = i;
        gap = away;
      }
    }
    return best;
  }

  /** The pill follows the finger; the option under it takes the chosen colours, but nothing is chosen yet. */
  private dragTo(fingerX: number): void {
    const near: number = this.nearestOption(fingerX);
    if (near < 0 || this.trackWidth <= 0) { return; }
    const last: number = (this.labels.length - 1) * this.optionStep();
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springOf(0.16, 0.9)), (): void => {
      this.dragX = Math.max(0, Math.min(last, fingerX - this.itemWidth() / 2));
      this.shown = near;
    });
    this.lensX = TRACK_INSET + Math.max(0, fingerX);
  }

  /** Let go: the pill settles on the option under it and only then chooses it; a cancelled drag goes back. */
  private endDrag(chooses: boolean): void {
    if (this.dragX < 0) { return; }
    const target: number = chooses ? this.shown : this.selected;
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springSnappy()), (): void => {
      this.dragX = -1;
      this.shown = target;
    });
    this.goal = target;
    this.lensX = -1;
    this.turn.letGo();
    if (target !== this.selected) { this.onSelect(target); }
  }

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private dark(): boolean { return this.glassTheme !== '' ? this.glassTheme === 'dark' : this.theme !== 'light'; }
  private onGlass(): boolean { return this.glassTheme !== '' || this.trackColor !== ''; }
  private glass(): SessionGlassTone { return sessionGlass(this.dark()); }
  /** A see-through pill: a shadow under it would show through as a smudge, so its rim carries it. */
  private clearPill(): boolean { return !this.accentTone() && this.dark() && this.onGlass(); }
  private isDisabled(index: number): boolean { return this.disabled.indexOf(index) >= 0; }
  private accentTone(): boolean { return this.tone === SlidingSegmentTone.ACCENT; }

  private itemWidth(): number {
    const count = Math.max(1, this.labels.length);
    return Math.max(0, (this.trackWidth - TRACK_INSET * 2 - (count - 1) * OPTION_GAP) / count);
  }

  /** How far the touch area reaches above and below an option shorter than 44vp. */
  private touchSlack(): number { return Math.max(0, (AppSize.minTouchTarget - this.itemHeight) / 2); }

  private trackFill(): string {
    if (!this.accentTone() && this.trackColor !== '') { return this.trackColor; }
    if (this.glassTheme !== '') { return this.trackColor !== '' ? this.trackColor : this.glass().track; }
    return this.accentTone() ? appUiTint(appUiButtonFill(this.accent), this.dark() ? '24' : '14') : this.pal().surface;
  }

  private pillFill(): string {
    if (this.accentTone()) { return appUiButtonFill(this.accent); }
    if (this.pillColor !== '') { return this.pillColor; }
    if (this.glassTheme !== '') { return this.glass().chipOn; }
    return this.dark() ? appUiLayer(this.pal().sheetBg, 'rgba(255,255,255,0.16)') : '#FFFFFF';
  }

  /** The bright rim of the open lens. */
  private rimColor(): string {
    if (this.lensOpen()) { return this.accentTone() || this.dark() ? 'rgba(255,255,255,0.55)' : 'rgba(255,255,255,0.95)'; }
    if (this.clearPill()) { return 'rgba(255,255,255,0.18)'; }
    return this.accentTone() || !this.dark() ? 'rgba(255,255,255,0)' : this.pal().cardBorder;
  }

  private labelScale(index: number): number {
    if (this.shown === index) { return this.lensOpen() ? LENS_MAGNIFY : 1; }
    return this.pressIndex === index ? 0.96 : 1;
  }

  private labelColor(index: number): string {
    if (this.isDisabled(index)) { return this.glassTheme !== '' ? this.glass().ink3 : this.pal().text3; }
    const ink: string = this.inkColor !== '' ? this.inkColor : (this.glassTheme !== '' ? this.glass().ink : this.pal().text);
    const ink2: string = this.ink2Color !== '' ? this.ink2Color : (this.glassTheme !== '' ? this.glass().ink2 : this.pal().text2);
    // What the glass covers, it draws itself.
    if (this.shown === index && !this.landed) { return ink2; }
    if (this.shown === index && this.pillInkColor !== '') { return this.pillInkColor; }
    if (this.shown === index) { return this.accentTone() ? appUiOnAccentText(this.accent) : ink; }
    return this.hoverIndex === index ? ink : ink2;
  }

  /** What lies behind it, as near as it can tell: the glass shows it beside the track. */
  private ground(): number[] {
    if (this.onGlass()) { return glassColor(this.dark() ? '#2B2C31' : '#F1F2F5'); }
    return glassColor(this.dark() ? this.pal().sheetBg : '#FFFFFF');
  }

  /** The chosen label's colour. */
  private pillInk(): string {
    if (this.pillInkColor !== '') { return this.pillInkColor; }
    if (this.accentTone()) { return appUiOnAccentText(this.accent); }
    return this.inkColor !== '' ? this.inkColor : (this.glassTheme !== '' ? this.glass().ink : this.pal().text);
  }

  private otherInk(): string {
    return this.ink2Color !== '' ? this.ink2Color : (this.glassTheme !== '' ? this.glass().ink2 : this.pal().text2);
  }

  private glassPadTop(): number { return Math.round(this.itemHeight * 0.3 + 6); }

  private glassWidth(): number { return this.trackWidth + GLASS_PAD_X * 2; }

  private glassHeight(): number { return this.itemHeight + TRACK_INSET * 2 + this.glassPadTop() + Math.round(this.itemHeight * 1.1 + 8); }

  private ask(at: number, held: boolean, lensX: number): number[] {
    const ask: GlassAsk = new GlassAsk();
    const ground: number[] = this.ground();
    const track: number[] = glassLaid(glassColor(this.trackFill()), ground);
    const ink: number[] = glassLaid(glassColor(this.pillInk()), track);
    const other: number[] = glassLaid(glassColor(this.otherInk()), track);
    ask.canvasW = this.glassWidth();
    ask.canvasH = this.glassHeight();
    ask.left = GLASS_PAD_X;
    ask.middle = this.glassPadTop() + this.itemHeight / 2 + TRACK_INSET;
    ask.length = this.trackWidth;
    ask.thickness = this.itemHeight + TRACK_INSET * 2;
    ask.value = at;
    ask.drag = lensX;
    ask.pressed = held;
    ask.track = track;
    ask.ground = ground;
    ask.knob = glassLaid(glassColor(this.pillFill()), track);
    ask.edge = ask.knob;
    ask.ink = glassLaid(glassColor(this.pillInk()), ask.knob);
    // Through clear glass a label has the chosen colour too, unless it would be lost on the track.
    ask.under = glassContrast(ink, track) >= glassContrast(other, track) ? ink : other;
    ask.dark = this.dark();
    ask.extra = TRACK_INSET;
    ask.options = this.labels.length;
    ask.gap = OPTION_GAP;
    return ask.numbers();
  }

  /** The labels where they stand, for the glass to bend. */
  private labelPicture(): GlassPicture | null {
    try {
      const ui: UIContext = this.getUIContext();
      const w: number = Math.round(ui.vp2px(this.glassWidth()));
      const h: number = Math.round(ui.vp2px(this.glassHeight()));
      const canvas: OffscreenCanvas = new OffscreenCanvas(w, h, LengthMetricsUnit.PX);
      const ctx: OffscreenCanvasRenderingContext2D = canvas.getContext('2d', new RenderingContextSettings(true));
      const scaled = (size: number): number => Math.min(ui.fp2px(size), ui.vp2px(size) * AppType.denseMaxFontScale);
      const room: number = ui.vp2px(this.itemWidth() - AppSpace.xs * 2);
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillStyle = '#FFFFFF';
      this.labels.forEach((label: string, index: number): void => {
        let size: number = Math.round(scaled(this.labelSize));
        ctx.font = `normal 600 ${size}px sans-serif`;
        const wide: number = ctx.measureText(label).width;
        if (wide > room && wide > 0) {
          size = Math.max(Math.round(scaled(AppType.micro.size)), Math.floor(size * room / wide));
          ctx.font = `normal 600 ${size}px sans-serif`;
        }
        ctx.fillText(label, ui.vp2px(GLASS_PAD_X + TRACK_INSET + index * this.optionStep() + this.itemWidth() / 2),
          ui.vp2px(this.glassPadTop() + TRACK_INSET + this.itemHeight / 2), room);
      });
      const data: ImageData = ctx.getImageData(0, 0, w, h);
      return { pixels: data.data.buffer.slice(0) as ArrayBuffer, width: data.width, height: data.height };
    } catch (error) {
      hilog.warn(0x0000, 'SlidingSegment', 'no labels: %{public}s', (error as Error).message);
      return null;
    }
  }

  /** A soft capsule under a hovered (or pressed) option that is not the chosen one. */
  private optionFill(index: number): string {
    if (this.shown === index || this.isDisabled(index)) { return 'rgba(0,0,0,0)'; }
    if (this.pressIndex === index) { return this.pal().pressedOverlay; }
    return this.hoverIndex === index ? this.pal().hoverOverlay : 'rgba(0,0,0,0)';
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.trackWidth > 0) {
        // Gone and back in one frame, whatever in it is moving.
        Row() {
          Column()
            .backgroundColor(this.pillFill())
            // Nothing chosen yet (`selected` -1): no pill until the first choice.
            .opacity(this.shown >= 0 && this.shown < this.labels.length ? 1 : 0)
            .shadow(appElevation(this.clearPill() ? AppElevationLevel.NONE : this.lensOpen() ? AppElevationLevel.MID :
              (this.accentTone() ? AppElevationLevel.NONE : AppElevationLevel.LOW), this.dark()))
            .border({ width: AppStroke.hairline, color: this.rimColor() })
            .scale({ x: this.lensScale(this.itemWidth()), y: this.lensScale(this.itemHeight) })
            .animation(AppMotion.spring(AppMotion.springSnappy()))
            // Place and width are moved by slideTo / dragTo only, so a new track width lands at once.
            .width(this.itemWidth() + this.stretch).height(this.itemHeight).borderRadius(this.itemHeight / 2)
            .translate({ x: this.pillX() })
        }
        .visibility(this.there ? Visibility.Hidden : Visibility.Visible)
      }
      Row({ space: OPTION_GAP }) {
        ForEach(this.labels, (label: string, index: number): void => {
          // A label that does not fit its share of the track (5 options on a phone, the bold chosen one) shrinks
          // down to the micro size before it is cut.
          Text(label).fontSize(this.labelSize).maxFontSize(this.labelSize)
            .minFontSize(AppType.micro.size).fontFamily(AppConfig.fontFamily)
            .fontWeight(this.shown === index ? AppWeight.semibold : AppWeight.regular)
            .fontColor(this.labelColor(index))
            .maxFontScale(AppType.denseMaxFontScale).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.Center).layoutWeight(1).height(this.itemHeight)
            .padding({ left: AppSpace.xs, right: AppSpace.xs }).borderRadius(this.itemHeight / 2)
            .backgroundColor(this.optionFill(index))
            .scale({ x: this.labelScale(index), y: this.labelScale(index) })
            .animation(AppMotion.ease(AppMotion.quick))
            .responseRegion({ x: 0, y: -this.touchSlack(), width: '100%', height: this.itemHeight + this.touchSlack() * 2 })
            .enabled(!this.isDisabled(index))
            .focusable(!this.isDisabled(index))
            .focusBox({
              margin: LengthMetrics.vp(AppStroke.thin),
              strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
              strokeWidth: LengthMetrics.vp(AppStroke.focus)
            })
            .accessibilityText(this.a11yPrefix.length > 0 ? this.a11yPrefix + t('common.punct.colon_sep', undefined, '：', this.i18nRevision) + label : label)
            .accessibilityRole(AccessibilityRoleType.RADIO)
            .accessibilityChecked(this.selected === index)
            .onHover((isHover: boolean): void => {
              if (isHover) { this.hoverIndex = index; } else if (this.hoverIndex === index) { this.hoverIndex = -1; }
            })
            .onTouch((event: TouchEvent): void => {
              if (event.type === TouchType.Down) {
                this.pressIndex = index;
                if (this.shown >= 0 && this.trackWidth > 0) { this.turn.wake(); }
              }
              if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.pressIndex = -1;
                if (this.dragX < 0) { this.turn.letGo(); }
              }
            })
            .onClick((): void => {
              if (this.selected === index && this.goal === index) { this.onReselect(index); return; }
              this.slideTo(index);
              this.onSelect(index);
            })
        }, (label: string, index: number): string => index.toString() + ':' + label)
      }.width('100%')
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 6 })
        .onActionStart((event: GestureEvent): void => {
          // A touchpad's two-finger scroll is a pan without fingers: that is the page's, not the pill's.
          if (event.fingerList.length > 0 && this.labels.length > 1) { this.dragTo(event.fingerList[0].localX); }
        })
        .onActionUpdate((event: GestureEvent): void => {
          if (this.dragX >= 0 && event.fingerList.length > 0) { this.dragTo(event.fingerList[0].localX); }
        })
        .onActionEnd((): void => { this.endDrag(true); })
        .onActionCancel((): void => { this.endDrag(false); }))
      if (this.glassUp && this.trackWidth > 0) {
        // The canvas is of one size, its labels drawn once.
        ForEach([Math.round(this.trackWidth).toString() + this.labels.join('|')], (_key: string): void => {
          GlassCanvas({ kind: GlassKind.TABS, from: this.ask(this.shown, false, -1),
            numbers: this.ask(this.goal, this.pressIndex >= 0 && this.pressIndex === this.goal, this.lensX),
            makeLabels: (): GlassPicture | null => this.labelPicture(),
            onDrawn: (drawn: boolean): void => { this.turn.drawn(drawn); } })
            .width(this.glassWidth()).height(this.glassHeight())
            .position({ x: -GLASS_PAD_X - TRACK_INSET, y: -this.glassPadTop() - TRACK_INSET })
            .opacity(this.there ? 1 : 0).animation({ duration: this.there ? 0 : GLASS_FADE_MS }).hitTestBehavior(HitTestMode.None)
        }, (key: string): string => key)
      }
    }.width('100%').height(this.itemHeight + TRACK_INSET * 2).padding(TRACK_INSET).borderRadius((this.itemHeight + TRACK_INSET * 2) / 2)
    .backgroundColor(this.trackFill())
    .onAreaChange((_old: Area, next: Area): void => {
      const width = Number(next.width);
      if (Number.isFinite(width) && Math.abs(width - this.trackWidth) > 0.5) { this.trackWidth = width; }
    })
  }
}
