import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppMotion } from '../../common/Theme';
import { t } from '../../services/i18n/I18nService';
/**
 * A small menu beside the session rail, in the rail's own light frosted glass: a few choices, each a title and one
 * line saying what it is for. The page places it and closes it; this only draws the card and reports the choice.
 */
export interface SessionMenuChoice {
  id: string;
  title: string;
  detail: string;
  symbol: Resource;
  /** Optional custom monochrome SVG media resource (tinted via fillColor like SymbolGlyph). */
  svgIcon?: Resource;
  /** Drawn after a hairline, apart from the choices above it (收起键盘). */
  separated: boolean;
}

/** The card's width: a title and a one-line detail beside a 36vp tile. */
const MENU_WIDTH: number = 248;
/** The icon tile at the start of each row. */
const MENU_TILE: number = 36;

@Component
export struct SessionMenuCard {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Prop choices: Array<SessionMenuChoice> = [];
  onChoose: (id: string) => void = (_id: string): void => {};
  /** The row under the pointer, and the row a finger is on: the glass under it lightens or darkens a little. */
  @State private hoverId: string = '';
  @State private pressId: string = '';

  private rowFill(id: string): string {
    if (this.pressId === id) { return this.gt().keyPressed; }
    return this.hoverId === id ? this.gt().subtle : 'rgba(127,127,127,0)';
  }

  build() {
    Column({ space: AppSpace.xxs }) {
      ForEach(this.choices, (choice: SessionMenuChoice): void => {
        if (choice.separated) {
          Divider().color(this.gt().hairline).strokeWidth(AppStroke.hairline)
            .margin({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xxs, bottom: AppSpace.xxs })
        }
        Row() {
          Stack() {
            if (choice.svgIcon !== undefined) {
              Image(choice.svgIcon)
                .width(AppSize.iconMd)
                .height(AppSize.iconMd)
                .fillColor(this.gt().ink)
                .objectFit(ImageFit.Contain)
                .accessibilityLevel('no')
            } else {
              SymbolGlyph(choice.symbol).fontSize(AppSize.iconMd).fontColor([this.gt().ink])
            }
          }.width(MENU_TILE).height(MENU_TILE).borderRadius(AppRadius.lg).backgroundColor(this.gt().key)
          Column() {
            Text(choice.title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.gt().ink)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
            Text(choice.detail).fontSize(AppType.caption.size).fontColor(this.gt().ink2).margin({ top: AppSpace.xxs })
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md })
        }
        .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
        .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.md, bottom: AppSpace.md })
        .borderRadius(AppRadius.lg)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.rowFill(choice.id))
        .scale({ x: this.pressId === choice.id ? 0.98 : 1, y: this.pressId === choice.id ? 0.98 : 1 })
        .animation(AppMotion.ease(AppMotion.instant))
        .accessibilityGroup(true)
        .accessibilityText(choice.detail.length > 0 ? choice.title + t('common.punct.comma_sep', undefined, '，') + choice.detail : choice.title)
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onHover((hovered: boolean): void => {
          if (hovered) { this.hoverId = choice.id; } else if (this.hoverId === choice.id) { this.hoverId = ''; }
        })
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Down) { this.pressId = choice.id; }
          if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressId = ''; }
        })
        .onClick((): void => { this.onChoose(choice.id); })
      }, (choice: SessionMenuChoice): string => choice.id + '|' + choice.title + '|' + choice.detail +
        (choice.separated ? '|s' : ''))
    }
    .width(MENU_WIDTH).padding(AppSpace.sm).borderRadius(AppRadius.xxl)
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .shadow(this.gt().menuShadow)
    .onClick((): void => { /* taps inside stay in the card */ })
  }
}
