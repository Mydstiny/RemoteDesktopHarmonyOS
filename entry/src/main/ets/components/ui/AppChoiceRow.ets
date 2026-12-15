import { LiquidCheck } from './LiquidCheckbox';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import {
  appUiAccentInk, appUiAccentTextOnSurface, appUiButtonFill, appUiLayer, appUiOnAccentText, appUiSwitchOnColor
} from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/**
 * One option of a pick-one list: an optional icon or custom leading view, a title and detail, and a check when chosen.
 * Press, hover and keyboard focus all show. `carded` draws it as its own card (a short list of big options); otherwise
 * it is a plain row inside an AppGroup.
 *
 * A custom leading view goes in the trailing closure with `customLeading: true`:
 * `AppChoiceRow({ title: 'x', customLeading: true }) { Image($r('app.media.x')) }`.
 */
@Component
export struct AppChoiceRow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop icon: Resource | undefined = undefined;
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop selected: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop carded: boolean = false;
  @Prop customLeading: boolean = false;
  /** One of several that can be on together (a multi-select question): a square check, read as a checkbox. */
  @Prop multiple: boolean = false;
  @BuilderParam leading: () => void = emptyLeading;
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private fill(): string {
    const pal: Palette = this.pal();
    const base: string = this.carded ? (this.selected ? pal.primarySoft : pal.card) : 'rgba(0,0,0,0)';
    if (this.pressed) { return appUiLayer(base, pal.pressedOverlay); }
    if (this.hovered && this.isEnabled) { return appUiLayer(base, pal.hoverOverlay); }
    return base;
  }

  build() {
    Row({ space: AppSpace.lg }) {
      if (this.customLeading) {
        this.leading()
      } else if (this.icon !== undefined) {
        Stack() {
          SymbolGlyph(this.icon as Resource).fontSize(AppSize.iconMd)
            .fontColor([this.selected ? appUiOnAccentText(this.accent) : appUiAccentTextOnSurface(this.accent, this.pal().text2)])
            .accessibilityLevel('no')
        }
        .width(AppSize.controlSm + 4).height(AppSize.controlSm + 4).borderRadius((AppSize.controlSm + 4) / 2)
        .backgroundColor(this.selected ? appUiButtonFill(this.accent) : this.pal().primarySoft)
      }
      Column({ space: AppSpace.xxs }) {
        Text(this.title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text).width('100%')
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text2).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      LiquidCheck({ on: this.selected, round: !this.multiple, color: appUiSwitchOnColor(this.accent, this.pal().text), passive: true })
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(this.carded ? AppRadius.xl : 0)
    .backgroundColor(this.fill())
    .border(this.carded ? {
      width: this.selected ? AppStroke.focus - 0.5 : AppStroke.hairline,
      color: this.selected ? appUiSwitchOnColor(this.accent, this.pal().text) : this.pal().cardBorder
    } : { width: 0 })
    .opacity(this.isEnabled ? 1 : 0.45)
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(this.isEnabled)
    .focusBox({
      margin: LengthMetrics.vp(-AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityText(this.title + (this.detail.length > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.detail : ''))
    .accessibilityRole(this.multiple ? AccessibilityRoleType.CHECKBOX : AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.selected)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down && this.isEnabled) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { if (this.isEnabled) { this.onTap(); } })
  }
}

@Builder
function emptyLeading() {
}
