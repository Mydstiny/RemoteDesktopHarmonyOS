import { AppConfig, Palette, themePalette } from '../common/Theme';
import { AppSize, AppSpace, AppType, AppWeight } from '../common/AppTokens';
import { appUiSwitchOnColor } from '../common/AppUiColorPolicy';
import { liquidSwitch } from './ui/LiquidSwitch';

/** A native Switch (its state and accessibility) drawn as a liquid switch; the row does not add a second click handler. */
@Component
export struct AppSettingsSwitchRow {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop icon: Resource | undefined = undefined;
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop @Watch('syncFromOwner') isOn: boolean = false;
  /** Bump when a change was refused (a failed save) so the switch returns to `isOn` even though `isOn` is unchanged. */
  @Prop @Watch('syncFromOwner') revision: number = 0;
  /** What the switch shows: follows taps at once, and the owner's `isOn` whenever that or `revision` changes. */
  @State private shown: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop accessibilityLabel: string = '';
  onChange: (value: boolean) => void = (_value: boolean): void => {};
  private pal(): Palette { return themePalette(this.theme, this.accent); }

  aboutToAppear(): void { this.shown = this.isOn; }

  private syncFromOwner(): void { this.shown = this.isOn; }
  build() {
    Row({ space: AppSpace.lg }) {
      if (this.icon !== undefined) {
        SymbolGlyph(this.icon as Resource).fontSize(AppSize.iconMd).fontColor([this.pal().text2]).width(AppSize.iconLg)
          .accessibilityLevel('no')
      }
      Column({ space: AppSpace.xxs }) {
        Text(this.title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.medium).fontFamily(AppConfig.fontFamily).fontColor(this.pal().text).width('100%')
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontFamily(AppConfig.fontFamily).fontColor(this.pal().text2).width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.shown })
        .selectedColor(appUiSwitchOnColor(this.accent, this.pal().text))
        .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accent, this.pal().text), true))
        .constraintSize({ minWidth: 52, minHeight: AppSize.minTouchTarget })
        .enabled(this.isEnabled).opacity(this.isEnabled ? 1 : 0.45).focusable(true)
        .accessibilityText(this.accessibilityLabel.length > 0 ? this.accessibilityLabel : this.title)
        .onChange((value: boolean): void => {
          this.shown = value;
          if (this.isEnabled) { this.onChange(value); }
        })
    }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
  }
}
