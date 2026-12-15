import rdpnapi from 'librdpnapi.so';
import { AppRadius, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppMotion } from '../../common/Theme';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { appUiOnAccentText } from '../../common/AppUiColorPolicy';
import {
  MoonlightPadLayout, moonlightPadButtonLabel, moonlightPadTriggerLabel
} from '../../services/MoonlightControllerBrandPolicy';

const POLL_MS: number = 33;
const STICK: number = 64;
const KNOB: number = 26;
const KEY: number = 34;
const UP: number = 0x0001;
const DOWN: number = 0x0002;
const LEFT: number = 0x0004;
const RIGHT: number = 0x0008;
const MENU: number = 0x0010;
const VIEW: number = 0x0020;
const LEFT_STICK: number = 0x0040;
const RIGHT_STICK: number = 0x0080;

/** A drawing of the pad that lights up what is pressed. */
@Component
export struct MoonlightPadTester {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop layoutKind: MoonlightPadLayout = 'xbox';
  /** Lit by the page: the system gives the Guide button only as a key. */
  @Prop guideHeld: boolean = false;
  @State private buttons: number = 0;
  @State private leftX: number = 0;
  @State private leftY: number = 0;
  @State private rightX: number = 0;
  @State private rightY: number = 0;
  @State private leftTrigger: number = 0;
  @State private rightTrigger: number = 0;
  private timer: number = -1;

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  aboutToAppear(): void {
    this.timer = setInterval((): void => {
      try {
        const now = rdpnapi.moonlightReadController();
        this.buttons = now.buttons;
        this.leftX = now.leftX;
        this.leftY = now.leftY;
        this.rightX = now.rightX;
        this.rightY = now.rightY;
        this.leftTrigger = now.leftTrigger;
        this.rightTrigger = now.rightTrigger;
      } catch (_error) {
        this.stop();
      }
    }, POLL_MS);
  }

  aboutToDisappear(): void { this.stop(); }

  private stop(): void {
    if (this.timer >= 0) { clearInterval(this.timer); }
    this.timer = -1;
  }

  private held(bit: number): boolean { return (this.buttons & bit) !== 0; }

  private fill(on: boolean): string { return on ? this.accentColor : this.gt().track; }

  private inkOn(on: boolean): string { return on ? appUiOnAccentText(this.accentColor) : this.gt().ink; }

  @Builder private padKey(bit: number, label: string, wide: boolean = false) {
    Text(label).fontSize(AppType.footnote.size).fontWeight(AppWeight.semibold)
      .fontColor(this.inkOn(this.held(bit))).textAlign(TextAlign.Center).maxLines(1)
      .constraintSize({ minWidth: KEY }).height(wide ? 28 : KEY)
      .padding({ left: wide ? AppSpace.md : 0, right: wide ? AppSpace.md : 0 })
      .borderRadius(AppRadius.full).backgroundColor(this.fill(this.held(bit)))
      .animation({ duration: AppMotion.instant })
  }

  @Builder private arrow(bit: number, symbol: Resource) {
    Stack() { SymbolGlyph(symbol).fontSize(14).fontColor([this.inkOn(this.held(bit))]) }
      .width(KEY).height(KEY).borderRadius(AppRadius.full).backgroundColor(this.fill(this.held(bit)))
      .animation({ duration: AppMotion.instant })
  }

  @Builder private trigger(left: boolean) {
    Stack({ alignContent: Alignment.Start }) {
      Row().height('100%').width(((left ? this.leftTrigger : this.rightTrigger) * 100).toString() + '%')
        .backgroundColor(this.accentColor)
      Text(moonlightPadTriggerLabel(left, this.layoutKind)).fontSize(AppType.footnote.size)
        .fontWeight(AppWeight.semibold).width('100%').textAlign(TextAlign.Center)
        .fontColor(this.inkOn((left ? this.leftTrigger : this.rightTrigger) > 0.6))
    }.width(84).height(28).borderRadius(AppRadius.full).clip(true).backgroundColor(this.gt().track)
  }

  @Builder private stick(left: boolean) {
    Stack() {
      Circle().width(KNOB).height(KNOB)
        .fill(this.fill(this.held(left ? LEFT_STICK : RIGHT_STICK)))
        .stroke(this.accentColor).strokeWidth(AppStroke.thin)
        .translate({
          x: (left ? this.leftX : this.rightX) * (STICK - KNOB) / 2,
          y: (left ? this.leftY : this.rightY) * (STICK - KNOB) / 2
        })
    }.width(STICK).height(STICK).borderRadius(STICK / 2).backgroundColor(this.gt().track)
  }

  build() {
    Row() {
      Column({ space: AppSpace.md }) {
        this.trigger(true)
        this.padKey(0x0100, moonlightPadButtonLabel(0x0100, this.layoutKind), true)
        Column() {
          this.arrow(UP, $r('sys.symbol.chevron_up'))
          Row({ space: KEY }) {
            this.arrow(LEFT, $r('sys.symbol.chevron_left'))
            this.arrow(RIGHT, $r('sys.symbol.chevron_right'))
          }
          this.arrow(DOWN, $r('sys.symbol.chevron_down'))
        }
        this.stick(true)
      }.layoutWeight(1)
      Column({ space: AppSpace.md }) {
        Text(moonlightPadButtonLabel(0x0400, this.layoutKind)).fontSize(AppType.footnote.size)
          .fontWeight(AppWeight.semibold).fontColor(this.inkOn(this.guideHeld || this.held(0x0400)))
          .height(28).textAlign(TextAlign.Center).padding({ left: AppSpace.md, right: AppSpace.md })
          .borderRadius(AppRadius.full).backgroundColor(this.fill(this.guideHeld || this.held(0x0400)))
        this.padKey(VIEW, moonlightPadButtonLabel(VIEW, this.layoutKind), true)
        this.padKey(MENU, moonlightPadButtonLabel(MENU, this.layoutKind), true)
      }
      Column({ space: AppSpace.md }) {
        this.trigger(false)
        this.padKey(0x0200, moonlightPadButtonLabel(0x0200, this.layoutKind), true)
        Column() {
          this.padKey(0x8000, moonlightPadButtonLabel(0x8000, this.layoutKind))
          Row({ space: KEY }) {
            this.padKey(0x4000, moonlightPadButtonLabel(0x4000, this.layoutKind))
            this.padKey(0x2000, moonlightPadButtonLabel(0x2000, this.layoutKind))
          }
          this.padKey(0x1000, moonlightPadButtonLabel(0x1000, this.layoutKind))
        }
        this.stick(false)
      }.layoutWeight(1)
    }.width('100%').padding(AppSpace.lg).alignItems(VerticalAlign.Center)
      .accessibilityLevel('no-hide-descendants')
  }
}
