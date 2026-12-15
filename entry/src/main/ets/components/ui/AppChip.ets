import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentTextOnSurface, appUiButtonFill, appUiLayer } from '../../common/AppUiColorPolicy';
import { liquidPressLight, liquidPressMotion, liquidPressScale, liquidPressShadow, liquidRimColor } from './LiquidPress';

/**
 * A selectable chip: filters, tabs, a pick-one row of short options, a colour swatch with its name. Drawn 32vp tall with
 * a 44vp touch area. Selected is a soft accent fill with accent text and a check, so it never depends on colour alone.
 */
@Component
export struct AppChip {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop label: string = '';
  @Prop selected: boolean = false;
  @Prop symbol: Resource | undefined = undefined;
  /** A #RRGGBB dot before the label, for colour choices. */
  @Prop swatch: string = '';
  @Prop isEnabled: boolean = true;
  /** Read instead of the label when the label alone is unclear (a colour's name, say). */
  @Prop a11yLabel: string = '';
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private ink(): string {
    return this.selected ? appUiAccentTextOnSurface(this.accent, this.pal().text) : this.pal().text2;
  }

  private fill(): string {
    const pal: Palette = this.pal();
    const base: string = this.selected ? pal.primarySoft : pal.surface;
    if (this.pressed) { return appUiLayer(base, pal.pressedOverlay); }
    return this.hovered && this.isEnabled ? appUiLayer(base, pal.hoverOverlay) : base;
  }

  build() {
    Row({ space: AppSpace.xs }) {
      if (this.swatch.length > 0) {
        Circle().width(AppSize.iconSm).height(AppSize.iconSm).fill(this.swatch)
          .stroke(this.pal().hairline).strokeWidth(AppStroke.thin).accessibilityLevel('no')
      } else if (this.selected) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(AppSize.iconXs).fontColor([this.ink()]).accessibilityLevel('no')
      } else if (this.symbol !== undefined) {
        SymbolGlyph(this.symbol as Resource).fontSize(AppSize.iconXs).fontColor([this.ink()]).accessibilityLevel('no')
      }
      Text(this.label).fontSize(AppType.footnote.size)
        .fontWeight(this.selected ? AppWeight.semibold : AppWeight.regular)
        .fontColor(this.ink()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxFontScale(AppType.denseMaxFontScale)
    }
    .height(AppSize.controlSm).padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(AppRadius.full)
    .backgroundColor(this.fill())
    .border({ width: this.selected ? AppStroke.thin : AppStroke.hairline,
      color: this.selected ? appUiButtonFill(this.accent) : liquidRimColor(this.pressed, this.theme !== 'light') })
    .shadow(liquidPressShadow(this.pressed, this.theme !== 'light'))
    .brightness(liquidPressLight(this.pressed))
    .scale(liquidPressScale(this.pressed))
    .opacity(this.isEnabled ? 1 : 0.45)
    .animation(liquidPressMotion())
    .responseRegion({ x: 0, y: -(AppSize.minTouchTarget - AppSize.controlSm) / 2, width: '100%',
      height: AppSize.minTouchTarget })
    .focusable(this.isEnabled)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityText(this.a11yLabel.length > 0 ? this.a11yLabel : this.label)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(this.selected)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down && this.isEnabled) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { if (this.isEnabled) { this.onTap(); } })
  }
}
