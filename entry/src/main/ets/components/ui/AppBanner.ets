import { Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';

export enum AppBannerKind {
  INFO = 0,
  SUCCESS = 1,
  WARNING = 2,
  ERROR = 3
}

/** The banner colours on a palette: [soft fill, ink]. */
export function appBannerColors(kind: AppBannerKind, pal: Palette): string[] {
  switch (kind) {
    case AppBannerKind.SUCCESS: return [pal.successSoft, pal.success];
    case AppBannerKind.WARNING: return [pal.warningSoft, pal.warning];
    case AppBannerKind.ERROR: return [pal.dangerSoft, pal.danger];
    default: return [pal.primarySoft, pal.info];
  }
}

function bannerSymbol(kind: AppBannerKind): Resource {
  switch (kind) {
    case AppBannerKind.SUCCESS: return $r('sys.symbol.checkmark_circle');
    case AppBannerKind.WARNING: return $r('sys.symbol.exclamationmark_triangle');
    case AppBannerKind.ERROR: return $r('sys.symbol.exclamationmark_circle');
    default: return $r('sys.symbol.info_circle');
  }
}

/**
 * An inline notice inside a page or sheet: a failed connection, a missing permission, a tip. Title and message are body
 * colour on a soft tinted card, so a long reason stays readable; only the icon and the action carry the status colour.
 */
@Component
export struct AppBanner {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop kind: AppBannerKind = AppBannerKind.INFO;
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop actionLabel: string = '';
  onAction: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Row({ space: AppSpace.md }) {
      SymbolGlyph(bannerSymbol(this.kind)).fontSize(AppSize.iconMd)
        .fontColor([appBannerColors(this.kind, this.pal())[1]]).accessibilityLevel('no')
      Column({ space: AppSpace.xxs }) {
        if (this.title.length > 0) {
          Text(this.title).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
            .fontWeight(AppWeight.semibold).fontColor(this.pal().text).width('100%')
        }
        if (this.message.length > 0) {
          Text(this.message).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
            .fontColor(this.pal().text2).width('100%')
        }
        if (this.actionLabel.length > 0) {
          Text(this.actionLabel).fontSize(AppType.footnote.size).fontWeight(AppWeight.semibold)
            .fontColor(appBannerColors(this.kind, this.pal())[1])
            .padding({ top: AppSpace.sm, bottom: AppSpace.sm })
            .accessibilityRole(AccessibilityRoleType.BUTTON)
            .onClick((): void => { this.onAction(); })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%').alignItems(VerticalAlign.Top)
    .padding(AppSpace.lg).borderRadius(AppRadius.lg)
    .backgroundColor(appBannerColors(this.kind, this.pal())[0])
  }
}
