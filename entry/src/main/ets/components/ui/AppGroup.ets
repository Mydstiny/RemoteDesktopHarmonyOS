import { Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';

/**
 * A titled group of rows on one card, the way settings lists are built: a small caption above, the rows on a rounded
 * card, an optional note below. Put AppGroupDivider between rows.
 */
@Component
export struct AppGroup {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop title: string = '';
  @Prop footer: string = '';
  @BuilderParam content: () => void = emptyGroupContent;

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Column({ space: AppSpace.md }) {
      if (this.title.length > 0) {
        Text(this.title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
          .padding({ left: AppSpace.xs }).width('100%')
      }
      Column() {
        this.content()
      }
      .width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .clip(true)
      if (this.footer.length > 0) {
        Text(this.footer).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).padding({ left: AppSpace.xs, right: AppSpace.xs }).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Builder
function emptyGroupContent() {
}

/**
 * The builders below take one object literal so ArkUI passes it by reference: a theme switch recolours them and a note
 * whose text follows a setting updates. With separate values they kept the colours and text they were first drawn with.
 */
export interface AppGroupDividerArgs { pal: Palette; }
export interface AppNoteArgs { pal: Palette; text: string; }

/** The line between two rows of an AppGroup, inset from both sides. */
@Builder
export function AppGroupDivider(args: AppGroupDividerArgs) {
  Divider().strokeWidth(AppStroke.hairline).color(args.pal.divider).margin({ left: AppSpace.xl, right: AppSpace.xl })
}

/** A short explanation card above a group: surface fill, body-small text. */
@Builder
export function AppNote(args: AppNoteArgs) {
  Text(args.text).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(args.pal.text2)
    .width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg).backgroundColor(args.pal.surface)
}
