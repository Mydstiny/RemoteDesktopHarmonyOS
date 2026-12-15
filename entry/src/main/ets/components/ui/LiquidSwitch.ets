import { AppMotion } from '../../common/Theme';
import { AppSize } from '../../common/AppTokens';
import { GlassAsk, GlassCanvas, glassColor, GlassKind, glassPill, GlassTurn } from './GlassSurface';

/** Switch.tsx of Liquid Glass UI, its own units: a track of 137 x 60, a knob of 81 x 51, and its canvas's room around it. */
const UNITS_H: number = 60;
const TRACK_HEIGHT: number = 26;
const UNIT: number = TRACK_HEIGHT / UNITS_H;
const TRACK_WIDTH: number = 137 * UNIT;
const KNOB_WIDTH: number = 81 * UNIT;
const KNOB_HEIGHT: number = 51 * UNIT;
const KNOB_INSET: number = (TRACK_HEIGHT - KNOB_HEIGHT) / 2;
const TRAVEL: number = TRACK_WIDTH - KNOB_WIDTH - KNOB_INSET * 2;
const MARGIN_X: number = 60 * UNIT;
const MARGIN_TOP: number = 50 * UNIT;
const CANVAS_W: number = TRACK_WIDTH + MARGIN_X * 2;
const CANVAS_H: number = TRACK_HEIGHT + MARGIN_TOP + 130 * UNIT;
/** Let go while it still moves this fast (vp per ms, lately), it goes the way it was flicked. */
const FLICK_SPEED: number = 0.11;
const FLICK_MS: number = 80;

const OFF_COLOR: string = 'rgba(120,120,128,0.28)';

/** How a switch looks: the knob swells into clear glass while it is held and crosses, then settles white. */
export class LiquidSwitchModifier implements ContentModifier<ToggleConfiguration> {
  onColor: string;
  /** Laid out at least 52 x 44 vp, for a switch whose own box is that large. */
  tall: boolean;
  /** The knob of a switch that is on, when white does not show on `onColor`. */
  onKnob: string;
  /** Only shows the state: the row around it takes the tap. */
  passive: boolean;

  constructor(onColor: string, tall: boolean, onKnob: string, passive: boolean) {
    this.onColor = onColor;
    this.tall = tall;
    this.onKnob = onKnob;
    this.passive = passive;
  }

  applyContent(): WrappedBuilder<[ToggleConfiguration]> {
    return LIQUID_SWITCH_CONTENT;
  }
}

/** The app's switch look: `Toggle({ type: ToggleType.Switch, ... }).contentModifier(liquidSwitch(onColor))`. */
export function liquidSwitch(onColor: string, tall: boolean = false, onKnob: string = '#FFFFFF',
  passive: boolean = false): LiquidSwitchModifier {
  return new LiquidSwitchModifier(onColor, tall, onKnob, passive);
}

@Builder
function liquidSwitchContent(config: ToggleConfiguration) {
  LiquidSwitchFace({
    isOn: config.isOn,
    isEnabled: config.enabled,
    onColor: (config.contentModifier as LiquidSwitchModifier).onColor,
    tall: (config.contentModifier as LiquidSwitchModifier).tall,
    onKnob: (config.contentModifier as LiquidSwitchModifier).onKnob,
    passive: (config.contentModifier as LiquidSwitchModifier).passive,
    onFlip: (value: boolean): void => { config.triggerChange(value); }
  })
}

/** One builder for every switch: a new one each time would make ArkUI rebuild the knob instead of moving it. */
const LIQUID_SWITCH_CONTENT: WrappedBuilder<[ToggleConfiguration]> = wrapBuilder(liquidSwitchContent);

@Component
struct LiquidSwitchFace {
  @StorageProp('currentTheme') theme: string = 'light';
  @Prop @Watch('cross') isOn: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop onColor: string = '#007DFF';
  @Prop tall: boolean = false;
  @Prop onKnob: string = '#FFFFFF';
  @Prop passive: boolean = false;
  onFlip: (value: boolean) => void = (_value: boolean): void => {};
  /** What the plain knob shows: behind `isOn` while the glass is on its way. */
  @State private shown: boolean = false;
  @State private held: boolean = false;
  @State private pressX: number = 0;
  @State private drag: number = -1;
  @State private glass: boolean = false;
  @State private there: boolean = false;
  private from: number = 0;
  private trail: number[] = [];
  private times: number[] = [];
  private readonly turn: GlassTurn = new GlassTurn((up: boolean, there: boolean): void => {
    this.glass = up;
    this.there = there;
    if (there || !up) { this.shown = this.isOn; }
  }, (): void => { this.shown = this.isOn; });

  aboutToAppear(): void {
    this.shown = this.isOn;
    GlassTurn.warm();
  }

  aboutToDisappear(): void { this.turn.stop(); }

  private cross(): void {
    if (this.turn.wake()) {
      if (!this.held) { this.turn.letGo(); }
      if (!this.there) { return; }
    }
    this.shown = this.isOn;
  }

  private ask(on: boolean, held: boolean, drag: number): number[] {
    const ask: GlassAsk = new GlassAsk();
    ask.canvasW = CANVAS_W;
    ask.canvasH = CANVAS_H;
    ask.left = MARGIN_X;
    ask.middle = MARGIN_TOP + TRACK_HEIGHT / 2;
    ask.length = TRACK_WIDTH;
    ask.thickness = TRACK_HEIGHT;
    ask.value = on ? 1 : 0;
    ask.drag = drag;
    ask.pressed = held;
    ask.pressX = this.pressX;
    ask.track = glassColor(OFF_COLOR);
    ask.fill = glassColor(this.onColor);
    ask.ground = glassColor(this.theme === 'light' ? '#FFFFFF' : '#2A2A2D');
    ask.knob = glassColor(on ? this.onKnob : '#FFFFFF');
    // Flat at rest, as the plain one is.
    ask.edge = ask.knob;
    ask.dark = this.theme !== 'light';
    return ask.numbers();
  }

  private pill(x: number, y: number, w: number, h: number): string {
    const ui: UIContext = this.getUIContext();
    return glassPill(ui.vp2px(x), ui.vp2px(y), ui.vp2px(w), ui.vp2px(h));
  }

  private hold(x: number): void {
    if (!this.isEnabled) { return; }
    this.pressX = x - KNOB_INSET - KNOB_WIDTH / 2 - (this.isOn ? TRAVEL : 0);
    this.held = true;
    this.turn.wake();
  }

  private letGo(): void {
    if (!this.held) { return; }
    this.held = false;
    this.turn.letGo();
  }

  /** Dragged: it goes to the nearer end, or the way it was flicked. */
  private drop(): void {
    if (this.drag < 0) { return; }
    const last: number = this.times.length - 1;
    const span: number = last > 0 ? this.times[last] - this.times[0] : 0;
    const speed: number = span > 0 && span <= FLICK_MS * 2 ? (this.trail[last] - this.trail[0]) / span : 0;
    const next: boolean = Math.abs(speed) >= FLICK_SPEED ? speed > 0 : this.drag > 0.5;
    this.drag = -1;
    this.letGo();
    if (next !== this.isOn) { this.onFlip(next); }
  }

  build() {
    Row() {
      Stack({ alignContent: Alignment.Start }) {
        Stack({ alignContent: Alignment.Start }) {
          // On the glass's own canvas: to the fraction of a pixel where the glass has them.
          Path().width(CANVAS_W).height(CANVAS_H).strokeWidth(0).fill(this.shown ? this.onColor : OFF_COLOR)
            .commands(this.pill(MARGIN_X, MARGIN_TOP, TRACK_WIDTH, TRACK_HEIGHT)).position({ x: -MARGIN_X, y: -MARGIN_TOP })
            .animation(AppMotion.ease(AppMotion.quick))
          Path().width(CANVAS_W).height(CANVAS_H).strokeWidth(0).fill(this.shown ? this.onKnob : '#FFFFFF')
            .commands(this.pill(MARGIN_X + KNOB_INSET, MARGIN_TOP + KNOB_INSET, KNOB_WIDTH, KNOB_HEIGHT))
            .position({ x: -MARGIN_X, y: -MARGIN_TOP }).translate({ x: this.shown ? TRAVEL : 0 })
            .animation(AppMotion.spring(AppMotion.springSnappy()))
        }
        .width(TRACK_WIDTH).height(TRACK_HEIGHT).hitTestBehavior(HitTestMode.None)
        // Gone and back in one frame, whatever in it is moving.
        .visibility(this.there ? Visibility.Hidden : Visibility.Visible)
        if (this.glass) {
          GlassCanvas({ kind: GlassKind.SWITCH, from: this.ask(this.shown, false, -1), numbers: this.ask(this.isOn, this.held, this.drag),
            onDrawn: (drawn: boolean): void => { this.turn.drawn(drawn); } })
            .width(CANVAS_W).height(CANVAS_H).position({ x: -MARGIN_X, y: -MARGIN_TOP })
            .opacity(this.there ? 1 : 0).hitTestBehavior(HitTestMode.None)
        }
      }
      .width(TRACK_WIDTH).height(TRACK_HEIGHT)
    }
    .justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
    .constraintSize({ minWidth: TRACK_WIDTH, minHeight: this.tall ? AppSize.minTouchTarget : TRACK_HEIGHT })
    // The Toggle around it speaks for it; a short one still has a 44 vp tall touch area.
    .accessibilityLevel('no')
    .focusable(!this.passive)
    .hitTestBehavior(this.passive ? HitTestMode.None : HitTestMode.Default)
    .responseRegion({ x: 0, y: this.tall ? 0 : -(AppSize.minTouchTarget - TRACK_HEIGHT) / 2, width: '100%', height: AppSize.minTouchTarget })
    .opacity(this.isEnabled ? 1 : 0.6)
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.hold(event.touches[0].x); }
      if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.drag < 0) { this.letGo(); }
    })
    .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 3 })
      .onActionStart((event: GestureEvent): void => {
        // A touchpad's two-finger scroll is a pan without fingers.
        if (!this.isEnabled || event.fingerList.length === 0) { return; }
        this.from = this.isOn ? 1 : 0;
        this.drag = this.from;
        this.trail = [];
        this.times = [];
      })
      .onActionUpdate((event: GestureEvent): void => {
        if (this.drag < 0) { return; }
        this.drag = Math.max(0, Math.min(1, this.from + event.offsetX / TRAVEL));
        const now: number = Date.now();
        this.trail.push(event.offsetX);
        this.times.push(now);
        while (this.times.length > 2 && now - this.times[0] > FLICK_MS) { this.trail.shift(); this.times.shift(); }
      })
      .onActionEnd((): void => { this.drop(); })
      .onActionCancel((): void => {
        this.drag = -1;
        this.letGo();
      }))
    .onClick((): void => { if (this.isEnabled) { this.onFlip(!this.isOn); } })
  }
}
