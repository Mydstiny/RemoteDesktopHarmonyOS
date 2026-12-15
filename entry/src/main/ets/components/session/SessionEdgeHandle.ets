/**
 * The handle at the top edge of a PC session window whose session bar is put away (顶部小白条). Bright glass when it
 * appears, when the pointer comes up to the top edge and while hovered; after a short rest it fades to a quiet
 * immersive grey so it does not sit on the picture. The page decides when it shows and what a hover or a click does.
 */
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppMotion } from '../../common/Theme';
import { SESSION_PC_HANDLE_KEY, normalizeSessionPcHandle } from '../../services/SessionToolbarSettings';

/** The handle stays bright this long after it appears or was last woken. */
export const SESSION_EDGE_HANDLE_REST_MS: number = 2500;
export const SESSION_EDGE_HANDLE_WIDTH: number = 136;
export const SESSION_EDGE_HANDLE_HEIGHT: number = 22;

@Component
export struct SessionEdgeHandle {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  /** Bumped by the page whenever the pointer reaches the top edge: the handle brightens again. */
  @Prop @Watch('wake') wakeToken: number = 0;
  /** 会话工具栏 › 小白条: 闲置后变灰 (default) or 常亮; 不显示 is the page's to honour. */
  @StorageProp(SESSION_PC_HANDLE_KEY) @Watch('wake') handleSetting: string = 'dim';
  @State private dimmed: boolean = false;
  @State private hovered: boolean = false;
  private restTimer: number = -1;
  onHoverChange: (hovered: boolean) => void = (_hovered: boolean): void => {};
  onTap: () => void = (): void => {};

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  aboutToAppear(): void { this.wake(); }

  aboutToDisappear(): void {
    if (this.restTimer >= 0) { clearTimeout(this.restTimer); this.restTimer = -1; }
  }

  private wake(): void {
    this.dimmed = false;
    if (this.restTimer >= 0) { clearTimeout(this.restTimer); }
    this.restTimer = setTimeout((): void => {
      this.restTimer = -1;
      if (!this.hovered && normalizeSessionPcHandle(this.handleSetting) === 'dim') { this.dimmed = true; }
    }, SESSION_EDGE_HANDLE_REST_MS);
  }

  /** Fading to grey is slow and quiet; brightening is quick. */
  private motion(): AnimateParam {
    if (AppMotion.reduced()) { return { duration: 0 }; }
    const param: AnimateParam = { duration: this.dimmed ? 900 : 220, curve: this.dimmed ? Curve.EaseInOut : Curve.EaseOut };
    return param;
  }

  private fill(): string {
    if (this.dimmed) { return this.gt().dark ? 'rgba(160,160,166,0.30)' : 'rgba(120,120,128,0.32)'; }
    return this.gt().dark ? 'rgba(255,255,255,0.48)' : 'rgba(255,255,255,0.88)';
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row()
        .width(this.hovered ? 104 : 88)
        .height(5)
        .borderRadius(3)
        .margin({ top: 5 })
        .backgroundEffect(this.gt().effect)
        .backgroundColor(this.fill())
        .border({ width: 0.6, color: this.dimmed ? 'rgba(0,0,0,0)' :
          (this.gt().dark ? 'rgba(255,255,255,0.36)' : 'rgba(0,0,0,0.14)') })
        .shadow(this.dimmed ? { radius: 0 } : { radius: 6, color: 'rgba(0,0,0,0.20)', offsetY: 1 })
        .animation(this.motion())
    }
    .width(SESSION_EDGE_HANDLE_WIDTH)
    .height(SESSION_EDGE_HANDLE_HEIGHT)
    .onHover((hovered: boolean): void => {
      this.hovered = hovered;
      if (hovered) { this.dimmed = false; } else { this.wake(); }
      this.onHoverChange(hovered);
    })
    .onClick((): void => { this.onTap(); })
  }
}
