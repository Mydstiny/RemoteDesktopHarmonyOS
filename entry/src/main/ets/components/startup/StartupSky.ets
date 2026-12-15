import { AppMotion } from '../../common/Theme';
import { SKY_FLOW_TURN_DEG, skyFlowRoom } from '../../services/StartupMotionPolicy';

/**
 * The guide's sky (StartupIntroBackdrop), still or drifting: a base, three soft colour fields and starlight. The
 * layers only move and fade; `moving` false holds them where they are, for a page about to change.
 */
@Component
export struct StartupSky {
  @Prop dark: boolean = false;
  @Prop @Watch('onMoving') moving: boolean = true;
  @State private landscape: boolean = false;
  @State private viewW: number = 0;
  @State private viewH: number = 0;
  @State private flowA: number = 0;
  @State private flowB: number = 0;
  @State private flowC: number = 0;
  @State private twinkle: number = 0;
  private running: boolean = false;

  aboutToDisappear(): void { this.running = false; }

  private onMoving(): void {
    if (this.moving) { this.run(); } else { this.hold(); }
  }

  private run(): void {
    if (this.running || !this.moving || !AppMotion.loopAllowed()) { return; }
    this.running = true;
    const loop = (ms: number, apply: () => void): void => {
      this.getUIContext().animateTo({ duration: ms, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate }, apply);
    };
    loop(19000, (): void => { this.flowA = 1; });
    loop(23000, (): void => { this.flowB = 1; });
    loop(29000, (): void => { this.flowC = 1; });
    loop(3400, (): void => { this.twinkle = 1; });
  }

  private hold(): void {
    if (!this.running) { return; }
    this.running = false;
    this.getUIContext().animateTo({ duration: 0 }, (): void => {
      this.flowA = 0;
      this.flowB = 0;
      this.flowC = 0;
      this.twinkle = 0;
    });
  }

  /** Larger than the view, so that no edge of a colour field shows as it moves and turns. */
  private flowWidth(): number { return this.viewW + 2 * skyFlowRoom(this.viewW, this.viewH).x; }

  private flowHeight(): number { return this.viewH + 2 * skyFlowRoom(this.viewW, this.viewH).y; }

  private file(name: string, type: string): Resource {
    return $rawfile(`startup/sky_${name}${this.dark ? 'dark' : 'light'}_${this.landscape ? 'landscape' : 'portrait'}.${type}`);
  }

  build() {
    Stack() {
      Image(this.file('', 'jpg')).width('100%').height('100%').objectFit(ImageFit.Cover)
      Image(this.file('flow1_', 'png')).width(this.flowWidth()).height(this.flowHeight()).objectFit(ImageFit.Fill)
        .translate({ x: -30 + 70 * this.flowA, y: -20 + 50 * this.flowA })
        .scale({ x: 1.0 + 0.18 * this.flowA, y: 1.0 + 0.18 * this.flowA })
      Image(this.file('flow2_', 'png')).width(this.flowWidth()).height(this.flowHeight()).objectFit(ImageFit.Fill)
        .translate({ x: 40 - 90 * this.flowB, y: 30 - 60 * this.flowB })
        .scale({ x: 1.12 - 0.12 * this.flowB, y: 1.12 - 0.12 * this.flowB })
      Image(this.file('flow3_', 'png')).width(this.flowWidth()).height(this.flowHeight()).objectFit(ImageFit.Fill)
        .translate({ x: 25 * this.flowC, y: -50 * this.flowC })
        .rotate({ angle: SKY_FLOW_TURN_DEG * (2 * this.flowC - 1) })
        .opacity(0.75 + 0.25 * this.flowC)
      Image(this.file('stars1_', 'png')).width('100%').height('100%').objectFit(ImageFit.Fill)
      Image(this.file('stars2_', 'png')).width('100%').height('100%').objectFit(ImageFit.Fill)
        .opacity(0.2 + 0.8 * this.twinkle)
    }
    .width('100%').height('100%').clip(true)
    .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
    .onSizeChange((_old: SizeOptions, now: SizeOptions): void => {
      this.viewW = Number(now.width ?? 0);
      this.viewH = Number(now.height ?? 0);
      this.landscape = this.viewW > this.viewH;
    })
    .onAppear((): void => { this.run(); })
  }
}
