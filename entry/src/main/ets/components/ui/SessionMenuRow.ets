import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion } from '../../common/Theme';
import { AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/**
 * A row of a session's "更多" menu or control center: title, optional accessory after it (a Pro badge), a detail line and
 * a chevron. Session panels draw on their own glass, so the owner passes the colours of the palette it is on.
 *
 * `SessionMenuRow({ title: 'x', textColor: pal.text, detailColor: pal.text2, hoverColor: pal.hoverOverlay,
 *   pressedColor: pal.pressedOverlay, showAccessory: true }) { Text('新') }`
 */
@Component
export struct SessionMenuRow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop textColor: string = '#000000';
  @Prop detailColor: string = 'rgba(0,0,0,0.6)';
  @Prop hoverColor: string = 'rgba(0,0,0,0.04)';
  @Prop pressedColor: string = 'rgba(0,0,0,0.08)';
  @Prop showAccessory: boolean = false;
  @BuilderParam accessory: () => void = emptyAccessory;
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xxs }) {
        Row({ space: AppSpace.sm }) {
          Text(this.title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.textColor)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          if (this.showAccessory) { this.accessory() }
        }
        if (this.detail.length > 0) {
          Text(this.detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.detailColor).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs).fontColor([this.detailColor])
        .accessibilityLevel('no')
    }
    .width('100%').constraintSize({ minHeight: AppSize.controlXl })
    .padding({ left: AppSpace.lg + 2, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
    .backgroundColor(this.pressed ? this.pressedColor : this.hovered ? this.hoverColor : 'rgba(0,0,0,0)')
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true)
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
      if (event.type === TouchType.Down) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { this.onTap(); })
  }
}

@Builder
function emptyAccessory() {
}
