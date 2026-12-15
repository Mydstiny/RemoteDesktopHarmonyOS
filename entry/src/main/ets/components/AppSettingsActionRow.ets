import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiButtonFill, appUiLayer } from '../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** Free navigation row; the owning page keeps all routing and permission decisions. */
@Component
export struct AppSettingsActionRow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop icon: Resource | undefined = undefined;
  @Prop imageIcon: boolean = false;
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop isEnabled: boolean = true;
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  onAction: () => void = (): void => {};
  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private fill(): string {
    if (this.pressed) { return appUiLayer(this.pal().card, this.pal().pressedOverlay); }
    return this.hovered && this.isEnabled ? appUiLayer(this.pal().card, this.pal().hoverOverlay) : this.pal().card;
  }

  build() {
    // Native Button applies rectangular clipping on some HarmonyOS builds;
    // keep the action semantics on a rounded Row so settings cards render
    // consistently with the other shared protocol cards.
    Row({ space: AppSpace.lg }) {
      if (this.icon !== undefined) {
        Row() {
          if (this.imageIcon) {
            Image(this.icon as Resource).width(AppSize.iconMd).height(AppSize.iconMd).fillColor(this.pal().text2)
              .accessibilityLevel('no')
          } else {
            SymbolGlyph(this.icon as Resource).fontSize(AppSize.iconMd).fontColor([this.pal().text2])
              .accessibilityLevel('no')
          }
        }.width(AppSize.controlSm + 2).height(AppSize.controlSm + 2).borderRadius(AppRadius.md)
          .backgroundColor(this.pal().surface).justifyContent(FlexAlign.Center)
      }
      Column({ space: AppSpace.xxs }) {
        Text(this.title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.medium).fontFamily(AppConfig.fontFamily).fontColor(this.pal().text).width('100%')
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontFamily(AppConfig.fontFamily).fontColor(this.pal().text2).width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .accessibilityLevel('no')
    }.width('100%').constraintSize({ minHeight: AppSize.sheetHeaderMinHeight })
      .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.lg })
      .borderRadius(20).backgroundColor(this.fill())
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .animation(AppMotion.ease(AppMotion.instant))
      // The same disabled look as AppSettingsSwitchRow.
      .opacity(this.isEnabled ? 1 : 0.45).enabled(this.isEnabled).focusable(this.isEnabled)
      .focusBox({
        margin: LengthMetrics.vp(-AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityGroup(true)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(this.title + (this.detail.length > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.detail : ''))
      .onHover((isHover: boolean): void => { this.hovered = isHover; })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down && this.isEnabled) { this.pressed = true; }
        if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
      })
      .onClick((): void => { if (this.isEnabled) { this.onAction(); } })
  }
}
