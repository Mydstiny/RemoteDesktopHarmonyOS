import { appUiOnAccentText } from '../../common/AppUiColorPolicy';
import { AppMotion } from '../../common/Theme';
import { AppSize, AppStroke } from '../../common/AppTokens';
import { GLASS_FADE_MS, GlassAsk, GlassCanvas, glassColor, GlassKind, GlassTurn } from './GlassSurface';

/** Checkbox.tsx of Liquid Glass UI, in shares of the box: its cap of glass, and its canvas's room around it. */
const CAP: number = 1.2;
const MARGIN: number = 0.4;
const MARGIN_BOTTOM: number = 1.2;
const ROUND: number = 0.5;
const SQUARE: number = 0.3;
const SIDE: number = 20;

/** How a checkbox looks: a cap of glass over a box whose mark draws itself in beneath it. */
export class LiquidCheckboxModifier implements ContentModifier<CheckBoxConfiguration> {
  color: string;

  constructor(color: string) { this.color = color; }

  applyContent(): WrappedBuilder<[CheckBoxConfiguration]> { return LIQUID_CHECKBOX_CONTENT; }
}

/** The app's checkbox look: `Checkbox().select(…).contentModifier(liquidCheckbox(color))`. */
export function liquidCheckbox(color: string): LiquidCheckboxModifier { return new LiquidCheckboxModifier(color); }

@Builder
function liquidCheckboxContent(config: CheckBoxConfiguration) {
  LiquidCheck({
    on: config.selected, color: (config.contentModifier as LiquidCheckboxModifier).color, isEnabled: config.enabled,
    onFlip: (on: boolean): void => { config.triggerChange(on); }
  })
}

const LIQUID_CHECKBOX_CONTENT: WrappedBuilder<[CheckBoxConfiguration]> = wrapBuilder(liquidCheckboxContent);

/** The box itself. `passive`: the row around it takes the tap and speaks for it. */
@Component
export struct LiquidCheck {
  @StorageProp('currentTheme') theme: string = 'light';
  @Prop @Watch('turnOver') on: boolean = false;
  @Prop color: string = '#007DFF';
  @Prop isEnabled: boolean = true;
  /** One of several: a circle. */
  @Prop round: boolean = false;
  @Prop side: number = SIDE;
  @Prop passive: boolean = false;
  onFlip: (on: boolean) => void = (_on: boolean): void => {};
  @State private shown: boolean = false;
  @State private held: boolean = false;
  @State private pressX: number = 0;
  @State private glass: boolean = false;
  @State private there: boolean = false;
  private readonly turn: GlassTurn = new GlassTurn((up: boolean, there: boolean): void => {
    this.glass = up;
    this.there = there;
    if (there || !up) { this.shown = this.on; }
  }, (): void => { this.shown = this.on; });

  aboutToAppear(): void {
    this.shown = this.on;
    GlassTurn.warm();
  }

  aboutToDisappear(): void { this.turn.stop(); }

  private turnOver(): void {
    if (this.turn.wake()) {
      if (!this.held) { this.turn.letGo(); }
      if (!this.there) { return; }
    }
    this.shown = this.on;
  }

  private dark(): boolean { return this.theme !== 'light'; }

  private well(): string { return this.dark() ? '#24FFFFFF' : '#17000000'; }

  private ask(on: boolean, held: boolean): number[] {
    const ask: GlassAsk = new GlassAsk();
    ask.canvasW = this.side * (1 + 2 * MARGIN);
    ask.canvasH = this.side * (1 + MARGIN + MARGIN_BOTTOM);
    ask.left = this.side * MARGIN;
    ask.middle = this.side * (MARGIN + 0.5);
    ask.length = this.side;
    ask.thickness = this.side;
    ask.value = on ? 1 : 0;
    ask.pressed = held;
    ask.pressX = this.pressX;
    ask.track = glassColor(this.well());
    ask.fill = glassColor(this.color);
    ask.ground = glassColor(this.dark() ? '#2A2A2D' : '#FFFFFF');
    ask.knob = glassColor(appUiOnAccentText(this.color));
    ask.dark = this.dark();
    ask.extra = this.round ? ROUND : SQUARE;
    return ask.numbers();
  }

  private cap(): number { return this.side * CAP; }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // The cap, bent light and all, as it rests.
      Stack() {
        Stack() {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(this.side * 0.72).fontWeight(FontWeight.Bold)
            .fontColor([appUiOnAccentText(this.color)]).opacity(this.shown ? 1 : 0)
        }
        .width(this.cap()).height(this.cap()).borderRadius(this.cap() * (this.round ? ROUND : SQUARE))
        .backgroundColor(this.shown ? this.color : this.well())
        .linearGradient({ angle: 180, colors: [['#14000000', 0], ['#00000000', 0.6], ['#0FFFFFFF', 1]] })
        .border({ width: AppStroke.hairline, color: this.dark() ? '#59FFFFFF' : (this.shown ? '#59FFFFFF' : '#24000000') })
        .animation(AppMotion.ease(AppMotion.quick))
      }
      .visibility(this.there ? Visibility.Hidden : Visibility.Visible)
      if (this.glass) {
        GlassCanvas({ kind: GlassKind.CHECKBOX, from: this.ask(this.shown, false), numbers: this.ask(this.on, this.held),
          onDrawn: (drawn: boolean): void => { this.turn.drawn(drawn); } })
          .width(this.side * (1 + 2 * MARGIN)).height(this.side * (1 + MARGIN + MARGIN_BOTTOM))
          .position({ x: (this.cap() - this.side) / 2 - this.side * MARGIN, y: (this.cap() - this.side) / 2 - this.side * MARGIN })
          .opacity(this.there ? 1 : 0).animation({ duration: this.there ? 0 : GLASS_FADE_MS }).hitTestBehavior(HitTestMode.None)
      }
    }
    .width(this.cap()).height(this.cap()).opacity(this.isEnabled ? 1 : 0.45)
    .accessibilityLevel('no').focusable(!this.passive)
    .hitTestBehavior(this.passive ? HitTestMode.None : HitTestMode.Default)
    .responseRegion({ x: -(AppSize.minTouchTarget - this.cap()) / 2, y: -(AppSize.minTouchTarget - this.cap()) / 2,
      width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down && this.isEnabled) {
        this.pressX = event.touches[0].x - this.cap() / 2;
        this.held = true;
        this.turn.wake();
      }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.held = false;
        this.turn.letGo();
      }
    })
    .onClick((): void => { if (this.isEnabled) { this.onFlip(!this.on); } })
  }
}
