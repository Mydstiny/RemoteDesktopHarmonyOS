import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppElevationLevel, appElevation, AppRadius, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentInk } from '../../common/AppUiColorPolicy';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';
import { liteBoxOf, LiteOrigin, liteShiftOf } from './LiteActionButton';

/** 「首页已换成… 撤销」, up for ten seconds after a change. */
@Component
export struct LiteUndoBar {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop text: string = '';
  onUndo: (origin: LiteOrigin) => void = (_origin: LiteOrigin): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Row({ space: AppSpace.lg }) {
      Text(this.text).fontSize(AppType.body.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale).flexShrink(1)
      Text(t('lite.undo', undefined, '撤销', this.i18nRevision)).fontSize(AppType.body.size).fontWeight(AppWeight.semibold)
        .fontColor(appUiAccentInk(this.accent, this.pal().text)).fontFamily(AppConfig.fontFamily)
        .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.lg, bottom: AppSpace.lg })
        .focusable(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .id('lite-undo')
        .onClick((event: ClickEvent): void => {
          this.onUndo(liteBoxOf(this.getUIContext(), 'lite-undo', liteShiftOf(this.getUIContext(), 'lite-undo', event)));
        })
    }
    .padding({ left: AppSpace.xxl, right: AppSpace.md })
    .borderRadius(AppRadius.full).backgroundColor(this.pal().floatBg).backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .border({ width: 0.5, color: this.pal().floatBorder })
    .shadow(appElevation(AppElevationLevel.MID, this.theme !== 'light'))
    .transition(AppMotion.slideUpTransition())
  }
}
