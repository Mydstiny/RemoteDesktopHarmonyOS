import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { AppIconButton, AppIconTone } from '../ui/AppIconButton';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/**
 * The header of every add-host / add-resource flow: back (to the protocol list on the first step, to the previous step
 * after that), the title, the step and its name with a capsule progress bar, and close (a centred sheet has no other
 * way out, so it is there on every step).
 *
 * `HostAddHeader({ title: '添加 RDP 主机', step: this.step, steps: 2, stepName: '基础信息',
 *   backLabel: this.step === 1 ? '返回协议选择' : '返回上一步', onBack: ..., onClose: ... })`
 * Leave `showBack` false for a flow that has no way back; `steps` 0 hides the progress line.
 */
@Component
export struct HostAddHeader {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop title: string = '';
  @Prop step: number = 1;
  @Prop steps: number = 0;
  @Prop stepName: string = '';
  @Prop showBack: boolean = true;
  @Prop backLabel: string = t('nav_hosts.hostaddheader.11d024', undefined, '返回');
  onBack: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private stepFraction(): number {
    return this.steps <= 0 ? 0 : Math.max(0, Math.min(1, this.step / this.steps));
  }

  build() {
    Column({ space: AppSpace.md }) {
      Row({ space: AppSpace.md }) {
        if (this.showBack) {
          AppIconButton({ symbol: $r('sys.symbol.chevron_left'), label: this.backLabel, tone: AppIconTone.SURFACE,
            diameter: AppSize.minTouchTarget, onTap: (): void => { this.onBack(); } })
        }
        Column({ space: AppSpace.xxs }) {
          Text(this.title).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight)
            .fontWeight(AppWeight.bold).fontFamily(AppConfig.fontFamily).fontColor(this.pal().text)
            .maxFontScale(AppType.denseMaxFontScale).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (this.steps > 0) {
            Text(this.step.toString() + ' / ' + this.steps.toString() +
              (this.stepName.length > 0 ? '  ' + this.stepName : ''))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        .accessibilityGroup(true)
        .accessibilityText(this.title + (this.steps > 0 ? t('nav_hosts.hostaddheader.08c6e4', undefined, '，第 ', this.i18nRevision) + this.step.toString() + t('nav_hosts.hostaddheader.77901b', undefined, ' 步，共 ', this.i18nRevision) +
          this.steps.toString() + t('nav_hosts.hostaddheader.b519c9', undefined, ' 步', this.i18nRevision) + (this.stepName.length > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.stepName : '') : ''))
        AppIconButton({ symbol: $r('sys.symbol.xmark'), label: t('nav_hosts.hostaddheader.6c14bd', undefined, '关闭', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.onClose(); } })
      }.width('100%')
      if (this.steps > 1) {
        Stack({ alignContent: Alignment.Start }) {
          Column().width((this.stepFraction() * 100).toString() + '%').height(4).borderRadius(AppRadius.full)
            .backgroundColor(appUiButtonFill(this.accent))
            .animation(AppMotion.spring(AppMotion.springStandard()))
        }.width('100%').height(4).borderRadius(AppRadius.full).backgroundColor(this.pal().surface)
        .accessibilityLevel('no')
      }
    }.width('100%').margin({ bottom: AppSpace.xl })
  }
}
