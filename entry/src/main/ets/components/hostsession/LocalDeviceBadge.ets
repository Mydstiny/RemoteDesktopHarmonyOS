/**
 * LocalDeviceBadge.ets — 「本机设置」 next to an item that stays with this device (plan 2026-12-09 Q6, §9.6).
 */
import { AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { sessionGlassPalette } from '../../common/SessionGlass';
import { Palette } from '../../common/Theme';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';

const BADGE_HEIGHT: number = 18;

@Component
export struct LocalDeviceBadge {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop dark: boolean = false;
  @Prop accentColor: string = '#007DFF';

  private pal(): Palette {
    return sessionGlassPalette(this.accentColor, this.dark);
  }

  build() {
    Text(t('common.host_scope.local_badge', undefined, '本机设置', this.i18nRevision))
      .fontSize(AppType.micro.size)
      .lineHeight(AppType.micro.lineHeight)
      .fontWeight(AppWeight.medium)
      .fontColor(this.pal().text2)
      .maxLines(1)
      .height(BADGE_HEIGHT)
      .padding({ left: AppSpace.sm, right: AppSpace.sm })
      .borderRadius(BADGE_HEIGHT / 2)
      .backgroundColor(this.pal().surface)
  }
}
