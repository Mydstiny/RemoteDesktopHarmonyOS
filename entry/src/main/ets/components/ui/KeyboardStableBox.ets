import { window } from '@kit.ArkUI';
import { keyboardHeightIsUp, nextKeyboardHoldHeight } from '../../services/KeyboardStableHeightPolicy';

/**
 * Wrap the content of a content-sized (FIT_CONTENT) sheet that holds text inputs.
 *
 * The system lifts such a sheet once, by the caret, when the keyboard opens. If the content then gets shorter
 * (an error banner clearing on the first keystroke, a hint hiding), the sheet loses that height from the top and
 * the focused field drops under the keyboard. While the keyboard is up this box never gets shorter than the
 * tallest it has been since the keyboard opened; it may shrink again once the keyboard hides.
 * See services/KeyboardStableHeightPolicy.ets.
 */
@Component
export struct KeyboardStableBox {
  /** True when the sheet has a fixed height (LARGE, a number) and the content fills it with height('100%'). */
  @Prop fill: boolean = false;
  @BuilderParam content: () => void;
  @State private holdVp: number = 0;
  private keyboardUp: boolean = false;
  private lastHeightVp: number = 0;
  private hostWindow: window.Window | null = null;
  private mounted: boolean = false;

  private readonly onKeyboard = (heightPx: number): void => {
    const up: boolean = keyboardHeightIsUp(heightPx);
    if (up === this.keyboardUp) { return; }
    this.keyboardUp = up;
    this.holdVp = nextKeyboardHoldHeight(up, 0, this.lastHeightVp);
  };

  aboutToAppear(): void {
    this.mounted = true;
    const ui: UIContext = this.getUIContext();
    try {
      const name: string | undefined = ui.getWindowName();
      if (name !== undefined && name !== '') {
        this.attach(window.findWindow(name));
        return;
      }
    } catch (_error) { /* fall back to the ability's last window */ }
    const context = ui.getHostContext();
    if (context === undefined) { return; }
    window.getLastWindow(context).then((win: window.Window): void => { this.attach(win); })
      .catch((): void => { /* no window: no hold, the sheet behaves as before */ });
  }

  aboutToDisappear(): void {
    this.mounted = false;
    try { this.hostWindow?.off('keyboardHeightChange', this.onKeyboard); } catch (_error) { /* already off */ }
    this.hostWindow = null;
  }

  private attach(win: window.Window): void {
    if (!this.mounted) { return; }
    this.hostWindow = win;
    try { win.on('keyboardHeightChange', this.onKeyboard); } catch (_error) { return; }
    // A sheet that opens with the keyboard already up (focus kept from the page) starts holding at once.
    try {
      this.onKeyboard(win.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD).bottomRect.height);
    } catch (_error) { /* no avoid area yet */ }
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .height(this.fill ? '100%' : 'auto')
    .constraintSize({ minHeight: this.holdVp })
    .onAreaChange((_old: Area, next: Area): void => {
      const height: number = Number(next.height);
      if (!Number.isFinite(height) || height <= 0) { return; }
      this.lastHeightVp = height;
      if (this.keyboardUp && height > this.holdVp) {
        this.holdVp = nextKeyboardHoldHeight(true, this.holdVp, height);
      }
    })
  }
}
