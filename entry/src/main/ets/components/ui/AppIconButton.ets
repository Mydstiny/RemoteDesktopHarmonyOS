import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { Palette, themePalette } from '../../common/Theme';
import { AppSize, AppStroke } from '../../common/AppTokens';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { liquidPressLight, liquidPressMotion, liquidPressScale, liquidPressShadow, liquidRimColor } from './LiquidPress';

export enum AppIconTone {
  /** No fill until pressed or hovered: toolbars, sheet headers. */
  PLAIN = 0,
  /** A neutral round fill: back and close buttons over content. */
  SURFACE = 1,
  /** Accent fill. */
  ACCENT = 2,
  /** Delete, disconnect. */
  DANGER = 3
}

/**
 * A round icon-only button. `label` is required: it is what the screen reader says, since there is no text. The visible
 * circle can be small (`diameter`), the touch area is always at least 44vp.
 */
@Component
export struct AppIconButton {
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** A 设置 → 教程 replay's theme ('light' / 'dark'); '' follows the app. Never written to AppStorage. */
  @Prop @Watch('syncTheme') themeOverride: string = '';
  @State theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  /** A sys.symbol resource. */
  @Prop symbol: Resource = $r('sys.symbol.xmark');
  @Prop label: string = '';
  @Prop tone: AppIconTone = AppIconTone.PLAIN;
  @Prop diameter: number = 36;
  @Prop iconSize: number = AppSize.iconMd;
  @Prop isEnabled: boolean = true;
  /** A toggle that is on: drawn with the accent soft fill. */
  @Prop selected: boolean = false;
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private fill(): string {
    const pal: Palette = this.pal();
    if (this.tone === AppIconTone.ACCENT) { return appUiButtonFill(this.accent); }
    if (this.selected) { return pal.primarySoft; }
    if (this.tone === AppIconTone.DANGER) { return pal.dangerSoft; }
    if (this.tone === AppIconTone.SURFACE) { return pal.surface; }
    if (this.pressed) { return pal.surface; }
    return this.hovered ? pal.hoverOverlay : 'rgba(0,0,0,0)';
  }

  private ink(): string {
    const pal: Palette = this.pal();
    if (this.tone === AppIconTone.ACCENT) { return pal.onPrimary; }
    if (this.tone === AppIconTone.DANGER) { return pal.danger; }
    if (this.selected) { return this.accent; }
    return pal.text2;
  }

  private inset(): number { return Math.max(0, (AppSize.minTouchTarget - this.diameter) / 2); }

  private syncTheme(): void {
    this.theme = this.themeOverride === 'light' || this.themeOverride === 'dark' ? this.themeOverride : this.appTheme;
  }

  aboutToAppear(): void {
    this.syncTheme();
  }

  build() {
    Stack() {
      SymbolGlyph(this.symbol).fontSize(this.iconSize).fontColor([this.ink()]).accessibilityLevel('no')
    }
    .width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2)
    .backgroundColor(this.fill())
    .border({ width: AppStroke.hairline, color: liquidRimColor(this.pressed, this.theme !== 'light') })
    .shadow(liquidPressShadow(this.pressed, this.theme !== 'light'))
    .brightness(this.hovered && this.tone !== AppIconTone.PLAIN && this.isEnabled && !this.pressed ? 1.06 : liquidPressLight(this.pressed))
    .scale(liquidPressScale(this.pressed, true))
    .opacity(this.isEnabled ? 1 : 0.4)
    .animation(liquidPressMotion())
    .responseRegion({
      x: -this.inset(), y: -this.inset(),
      width: this.diameter + 2 * this.inset(), height: this.diameter + 2 * this.inset()
    })
    .focusable(this.isEnabled)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityText(this.label)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(this.selected)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      // Only a press needs the button usable; Up/Cancel always clear it, in case it was disabled mid-press.
      if (event.type === TouchType.Down && this.isEnabled) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { if (this.isEnabled) { this.onTap(); } })
  }
}
