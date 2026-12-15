import { AppMotion, themePalette } from '../common/Theme';
import { AppSize, AppSpace, AppType } from '../common/AppTokens';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/**
 * The 已保存 flash for settings that apply as soon as they change. Bump
 * `savedTick` after each successful save; the badge fades in, shows for a
 * moment and fades out (the same look as the AI 个性化 flash).
 */
@Component
export struct SettingsSavedBadge {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop @Watch('onSaved') savedTick: number = 0;
  @State private shown: boolean = false;
  private timer: number = -1;

  private onSaved(): void {
    if (this.savedTick <= 0) { return; }
    this.shown = true;
    if (this.timer !== -1) { clearTimeout(this.timer); }
    this.timer = setTimeout((): void => { this.shown = false; this.timer = -1; }, 1400);
  }

  /** A badge created by the first save (AppSheetHeader shows it from savedTick 1) flashes too: @Watch does
   * not fire for the initial value. */
  aboutToAppear(): void {
    if (this.savedTick > 0) { this.onSaved(); }
  }

  aboutToDisappear(): void {
    if (this.timer !== -1) { clearTimeout(this.timer); this.timer = -1; }
  }

  build() {
    // Always in the layout, so its room never moves. Taken out of it instead, the fading badge lost its place and went
    // out at the sheet's top left corner.
    Row({ space: AppSpace.xs }) {
      SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(AppSize.iconXs)
        .fontColor([themePalette(this.theme, this.accent).success]).accessibilityLevel('no')
      Text(t('settings.settingssavedbadge.cdfab9', undefined, '已保存', this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(themePalette(this.theme, this.accent).success)
    }
    .opacity(this.shown ? 1 : 0)
    .animation({ duration: AppMotion.duration(AppMotion.standard), curve: AppMotion.easeStandard })
    .accessibilityGroup(true).accessibilityLevel(this.shown ? 'auto' : 'no-hide-descendants')
    .accessibilityText(t('settings.settingssavedbadge.cdfab9', undefined, '已保存', this.i18nRevision))
  }
}
