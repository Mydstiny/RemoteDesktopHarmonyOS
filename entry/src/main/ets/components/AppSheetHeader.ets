import { AppConfig, Palette, themePalette } from '../common/Theme';
import { AppSize, AppSpace, AppType, AppWeight } from '../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppIconButton } from './ui/AppIconButton';
import { SettingsSavedBadge } from './SettingsSavedBadge';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

// Free shared chrome. Uses APIs available on the retained API 23 installation target.
@Component
export struct AppSheetHeader {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop closeLabel: string = '';
  @Prop actionLabel: string = '';
  @Prop actionEnabled: boolean = true;
  /** False while the sheet is busy (saving, signing in): the close control is drawn disabled and ignores taps. */
  @Prop closeEnabled: boolean = true;
  @Prop horizontalPadding: number = 24;
  /** @deprecated Ignored: the action always uses the palette's onPrimary (全新视觉 only). Drop when a caller migrates. */
  @Prop whiteOnAccent: boolean = true;
  /** Bump after an instant save to flash 已保存 beside the title; 0 never shows it. */
  @Prop savedTick: number = 0;
  onClose: () => void = (): void => {};
  onAction: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Row({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xs }) {
        Text(tr(this.title, this.i18nRevision)).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight).fontWeight(AppWeight.bold)
          .fontFamily(AppConfig.fontFamily).fontColor(this.pal().text)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').accessibilityText(tr(this.title, this.i18nRevision))
        if (this.subtitle.length > 0) {
          Text(tr(this.subtitle, this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontFamily(AppConfig.fontFamily).fontColor(this.pal().text2).width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.savedTick > 0) {
        SettingsSavedBadge({ savedTick: this.savedTick })
      }
      if (this.closeLabel.length > 0) {
        AppButton({ label: this.closeLabel, kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
          isEnabled: this.closeEnabled, a11yLabel: this.closeLabel + ' ' + this.title, onTap: (): void => { this.onClose(); } })
      } else {
        AppIconButton({ symbol: $r('sys.symbol.xmark'), label: t('common.action.close', undefined, '关闭', this.i18nRevision) + ' ' + this.title, iconSize: AppSize.iconMd,
          isEnabled: this.closeEnabled, onTap: (): void => { this.onClose(); } })
      }
      if (this.actionLabel.length > 0) {
        AppButton({ label: this.actionLabel, kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.SM,
          isEnabled: this.actionEnabled, a11yLabel: this.actionLabel + ' ' + this.title,
          onTap: (): void => { this.onAction(); } })
      }
    }
    .width('100%').constraintSize({ minHeight: AppSize.sheetHeaderMinHeight })
    .padding({ left: this.horizontalPadding, right: this.horizontalPadding, top: AppSpace.lg, bottom: AppSpace.md })
  }
}
