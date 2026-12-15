import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * Lays a surface over the whole window from a dialog layer. The dialog's own frame is a 1 vp anchor: the surface is
 * drawn outside it at window coordinates — compensating for where the system put the anchor — so only the surface's
 * own nodes take touches; a surface that floats (hit-test transparent) lets every other touch through to the app
 * underneath.
 */
@Component
export struct TopLayerFrame {
  @BuilderParam content: () => void;
  @State private originX: number = 0;
  @State private originY: number = 0;
  @State private windowW: number = 360;
  @State private windowH: number = 780;
  private win: window.Window | null = null;
  private readonly onWindowSize = (size: window.Size): void => {
    this.windowW = this.getUIContext().px2vp(size.width);
    this.windowH = this.getUIContext().px2vp(size.height);
  };

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext();
    if (!context) { return; }
    window.getLastWindow(context).then((win: window.Window): void => {
      this.win = win;
      try {
        const rect: window.Rect = win.getWindowProperties().windowRect;
        this.windowW = this.getUIContext().px2vp(rect.width);
        this.windowH = this.getUIContext().px2vp(rect.height);
      } catch (_error) { /* keep the defaults until the size event */ }
      // Rotation, split screen and PC window resizes.
      try { win.on('windowSizeChange', this.onWindowSize); } catch (_error) { /* no size events */ }
    }).catch((): void => { /* no window */ });
  }

  aboutToDisappear(): void {
    if (this.win !== null) {
      try { this.win.off('windowSizeChange', this.onWindowSize); } catch (_error) { /* already off */ }
      this.win = null;
    }
  }

  build() {
    Stack() {
      Stack() { this.content() }
        .width(this.windowW).height(this.windowH)
        .position({ x: -this.originX, y: -this.originY })
        .hitTestBehavior(HitTestMode.Transparent)
    }
    .width(1).height(1)
    .hitTestBehavior(HitTestMode.Transparent)
    .onAreaChange((_old: Area, area: Area): void => {
      const x: number = Number(area.globalPosition.x);
      const y: number = Number(area.globalPosition.y);
      if (Math.abs(x - this.originX) > 0.5 || Math.abs(y - this.originY) > 0.5) {
        this.originX = x;
        this.originY = y;
        hilog.info(0x0000, 'TopLayer', 'top layer anchor at %{public}s,%{public}s', Math.round(x).toString(),
          Math.round(y).toString());
      }
    })
  }
}
