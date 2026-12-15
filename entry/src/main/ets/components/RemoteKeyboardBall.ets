import { appUiTint } from '../common/AppUiColorPolicy';

/** The small round handle a collapsed keyboard leaves behind: drag it anywhere, tap to bring the keyboard back. */
const BALL_SIZE: number = 52;
const BALL_MARGIN: number = 4;

@Component
export struct RemoteKeyboardBall {
  /** -1 until the user has moved it: the default corner follows the viewport. */
  @Prop ballX: number = -1;
  @Prop ballY: number = -1;
  @Prop viewportWidth: number = 360;
  @Prop viewportHeight: number = 640;
  @Prop bottomInset: number = 0;
  @Prop label: string = '';
  /** Only the system-keyboard ball hides on long press; the Windows/Mac keyboard ball taps to expand. */
  @Prop longPressEnabled: boolean = false;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  onTap: () => void = (): void => {};
  onLongPress: () => void = (): void => {};
  onMoved: (x: number, y: number) => void = (_x: number, _y: number): void => {};

  @State private dragX: number = 0;
  @State private dragY: number = 0;

  private left(): number {
    const base: number = this.ballX >= 0 ? this.ballX : this.viewportWidth - 64;
    return Math.max(BALL_MARGIN, Math.min(this.viewportWidth - BALL_SIZE - BALL_MARGIN, base + this.dragX));
  }

  private top(): number {
    const base: number = this.ballY >= 0 ? this.ballY : this.viewportHeight - this.bottomInset - 150;
    return Math.max(BALL_MARGIN,
      Math.min(this.viewportHeight - this.bottomInset - BALL_SIZE - BALL_MARGIN, base + this.dragY));
  }

  private finishDrag(): void {
    const x: number = this.left();
    const y: number = this.top();
    this.dragX = 0;
    this.dragY = 0;
    this.onMoved(x, y);
  }

  private cancelDrag(): void {
    this.dragX = 0;
    this.dragY = 0;
  }

  @Builder
  private BallGlyph() {
    SymbolGlyph($r('sys.symbol.keyboard')).fontSize(22).fontColor(['#FFFFFF'])
  }

  build() {
    // Full-viewport transparent wrapper keeps this custom component's hit-test frame covering the
    // positioned ball; placing .position() directly on a component root clips hits to (0, 0, 52, 52).
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.longPressEnabled) {
        Stack({ alignContent: Alignment.Center }) {
          this.BallGlyph()
        }
        .width(BALL_SIZE).height(BALL_SIZE).borderRadius(BALL_SIZE / 2)
        .backgroundColor('rgba(18,21,27,0.88)')
        .border({ width: 1, color: appUiTint(this.accentColor, 'AA') })
        .shadow({ radius: 12, color: 'rgba(0,0,0,0.4)', offsetY: 2 })
        .position({ x: this.left(), y: this.top() })
        .focusable(false)
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .onTouch((event: TouchEvent): void => { event.stopPropagation(); })
        .gesture(GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 1 }).onAction((): void => { this.onTap(); }),
          PanGesture({ fingers: 1, distance: 8 })
            .onActionUpdate((event: GestureEvent): void => {
              this.dragX = event.offsetX;
              this.dragY = event.offsetY;
            })
            .onActionEnd((): void => { this.finishDrag(); })
            .onActionCancel((): void => { this.cancelDrag(); }),
          LongPressGesture({ duration: 500 }).onAction((): void => { this.onLongPress(); })))
        .accessibilityText(this.label)
      } else {
        Stack({ alignContent: Alignment.Center }) {
          this.BallGlyph()
        }
        .width(BALL_SIZE).height(BALL_SIZE).borderRadius(BALL_SIZE / 2)
        .backgroundColor('rgba(18,21,27,0.88)')
        .border({ width: 1, color: appUiTint(this.accentColor, 'AA') })
        .shadow({ radius: 12, color: 'rgba(0,0,0,0.4)', offsetY: 2 })
        .position({ x: this.left(), y: this.top() })
        .focusable(false)
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .onTouch((event: TouchEvent): void => { event.stopPropagation(); })
        .gesture(GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 1 }).onAction((): void => { this.onTap(); }),
          PanGesture({ fingers: 1, distance: 8 })
            .onActionUpdate((event: GestureEvent): void => {
              this.dragX = event.offsetX;
              this.dragY = event.offsetY;
            })
            .onActionEnd((): void => { this.finishDrag(); })
            .onActionCancel((): void => { this.cancelDrag(); })))
        .accessibilityText(this.label)
      }
    }
    .width('100%').height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
