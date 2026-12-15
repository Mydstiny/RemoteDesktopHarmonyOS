import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiButtonFill, appUiButtonText, appUiLayer, appUiOnAccentText } from '../common/AppUiColorPolicy';

/** Free settings choice; its owner retains the value and persistence callback. */
@Component
export struct AppSettingsChoiceButton {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop label: string = '';
  @Prop isSelected: boolean = false;
  /** Settings sheets (全新视觉): white text on the accent unless white is unreadable, like the rest of settings. */
  @Prop whiteOnAccent: boolean = false;
  /** Fill the width the owner gives it (e.g. `.layoutWeight(1)` in a row of options) instead of hugging the label. */
  @Prop stretch: boolean = false;
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  onSelect: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private fill(): string {
    const base: string = this.isSelected ? appUiButtonFill(this.accent) : this.pal().surface;
    if (this.pressed) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hovered ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  build() {
    Row() {
      Text(this.label).fontSize(AppType.body.size).fontFamily(AppConfig.fontFamily)
        .fontWeight(this.isSelected ? AppWeight.medium : AppWeight.regular)
        .fontColor(this.isSelected ? (this.whiteOnAccent ? appUiOnAccentText(this.accent) :
          appUiButtonText(this.accent)) : this.pal().text2)
        .maxFontScale(AppType.denseMaxFontScale).textAlign(TextAlign.Center)
    }
    .justifyContent(FlexAlign.Center)
    .width(this.stretch ? '100%' : 'auto')
    .constraintSize({ minWidth: AppSize.minTouchTarget, minHeight: AppSize.minTouchTarget })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.fill())
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityText(this.label)
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.isSelected)
    .accessibilitySelected(this.isSelected)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { this.onSelect(); })
  }
}
