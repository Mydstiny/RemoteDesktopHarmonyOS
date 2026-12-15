import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType } from '../../common/AppTokens';
import { appUiButtonFill, appUiTint } from '../../common/AppUiColorPolicy';
import { curves } from '@kit.ArkUI';
import { liteFormOf, liteTypeIcon } from './LiteText';

interface LiteBlock {
  x: number;
  y: number;
  w: number;
  h: number;
  shown: boolean;
}

const BLOCKS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8];
const TABS: number[] = [0, 1, 2, 3];

/** A miniature of the home page a choice gives: its blocks slide and grow from one form to the next. */
@Component
export struct LitePreview {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop listed: string[] = [];
  @Prop kept: string[] = [];
  /** The PC's sidebar in place of the phone's bottom bar. */
  @Prop desktop: boolean = false;

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private w(): number { return this.desktop ? 168 : 116; }
  private h(): number { return this.desktop ? 112 : 176; }
  private side(): number { return this.desktop ? 40 : 0; }
  private innerW(): number { return this.w() - this.side() - 24; }
  private form(): string { return liteFormOf(this.listed, this.kept); }
  private page(): boolean { return this.form() === 'single' || this.form() === 'dual'; }

  /** The wide block: the protocol's own lead card. */
  private lead(): LiteBlock {
    return { x: 0, y: 0, w: this.innerW(), h: this.desktop ? 40 : 46, shown: this.page() };
  }

  private block(index: number): LiteBlock {
    const top: number = this.desktop ? 46 : 54;
    const room: number = this.h() - (this.desktop ? 28 : 64);
    if (this.page()) { return { x: 0, y: top + index * 19, w: this.innerW(), h: 14, shown: index < (this.desktop ? 2 : 3) }; }
    if (this.form() === 'off' || this.desktop) {
      const count: number = this.desktop ? 4 : 6;
      const half: number = this.desktop ? (this.innerW() - 6) / 2 : this.innerW();
      const columns: number = this.desktop ? 2 : 1;
      return { x: (index % columns) * (half + 6), y: Math.floor(index / columns) * (this.desktop ? 30 : 19), w: half,
        h: this.desktop ? 24 : 14, shown: index < count && this.form() !== 'none' };
    }
    const columns: number = this.kept.length > 4 ? 2 : 1;
    const rows: number = Math.max(1, Math.ceil(this.kept.length / columns));
    const height: number = Math.min(26, (room - (rows - 1) * 5) / rows);
    const width: number = columns === 2 ? (this.innerW() - 5) / 2 : this.innerW();
    return { x: (index % columns) * (width + 5), y: Math.floor(index / columns) * (height + 5), w: width, h: height,
      shown: index < this.kept.length };
  }

  private tabIcon(index: number): Resource {
    if (this.page() && index < this.kept.length) { return liteTypeIcon(this.kept[index]); }
    if (this.desktop && this.form() === 'cards' && index < this.kept.length) { return liteTypeIcon(this.kept[index]); }
    const rest: Resource[] = this.page() ? [$r('sys.symbol.gearshape')] :
      [$r('sys.symbol.house'), $r('sys.symbol.key'), $r('sys.symbol.cloud'), $r('sys.symbol.gearshape')];
    const at: number = this.page() ? index - this.kept.length : index;
    return at >= 0 && at < rest.length ? rest[at] : $r('sys.symbol.gearshape');
  }

  private tabShown(index: number): boolean { return index < (this.page() ? this.kept.length + 1 : 4); }

  private morph(): AnimateParam { return AppMotion.spring(AppMotion.springStandard()); }

  @Builder private bar(index: number) {
    Column() {
      // Re-keyed by the icon so a logo that replaces another comes in from small and soft.
      ForEach([this.form() + this.kept.join() + index.toString()], (_key: string): void => {
        SymbolGlyph(this.tabIcon(index)).fontSize(AppSize.iconXs)
          .fontColor([index === 0 ? appUiButtonFill(this.accent) : this.pal().text3])
          .transition(liteTabTransition())
      }, (key: string): string => key)
    }
    .width(this.tabShown(index) ? 22 : 0).height(22).justifyContent(FlexAlign.Center).clip(true)
    .opacity(this.tabShown(index) ? 1 : 0)
    .animation(this.morph())
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Column().width(this.lead().w).height(this.lead().h).borderRadius(AppRadius.sm)
          .backgroundColor(appUiButtonFill(this.accent))
          .opacity(this.lead().shown ? 1 : 0).scale({ x: this.lead().shown ? 1 : 0.7, y: this.lead().shown ? 1 : 0.7 })
          .animation(this.morph())
        ForEach(BLOCKS, (index: number): void => {
          Column().width(this.block(index).w).height(this.block(index).h).borderRadius(AppRadius.xs + 1)
            .backgroundColor(appUiTint(appUiButtonFill(this.accent), '4D'))
            .position({ x: this.block(index).x, y: this.block(index).y })
            .opacity(this.block(index).shown ? 1 : 0)
            .scale({ x: this.block(index).shown ? 1 : 0.6, y: this.block(index).shown ? 1 : 0.6 })
            .animation(this.morph())
        }, (index: number): string => index.toString())
      }
      .width(this.innerW()).height(this.h() - 24)
      .position({ x: 12 + this.side(), y: this.desktop ? 14 : 18 })
      if (this.desktop) {
        Column({ space: AppSpace.xxs }) { ForEach(TABS, (index: number): void => { this.bar(index) }, (index: number): string => 'b' + index.toString()) }
          .width(this.side()).height('100%').padding({ top: AppSpace.lg }).backgroundColor(this.pal().card)
      } else {
        Row({ space: AppSpace.xxs }) { ForEach(TABS, (index: number): void => { this.bar(index) }, (index: number): string => 'b' + index.toString()) }
          .justifyContent(FlexAlign.Center).height(26).borderRadius(AppRadius.full).backgroundColor(this.pal().card)
          .width(this.innerW()).position({ x: 12, y: this.h() - 38 })
      }
    }
    .width(this.w()).height(this.h()).borderRadius(this.desktop ? AppRadius.lg : AppRadius.xxl).clip(true)
    .backgroundColor(this.pal().surface)
    .border({ width: 3, color: this.pal().text3 })
    .accessibilityLevel('no')
  }
}

/** A tab's logo arriving or leaving: from nothing, with a little spring (marked.dev's join / part). */
export function liteTabTransition(): TransitionEffect {
  if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
  return TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.2, y: 0.2 }))
    .animation({ curve: curves.springMotion(0.46, 0.62) });
}

/** The protocols as a row of tags: the ones kept light up, the rest go dim. */
@Component
export struct LiteTags {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop names: string[] = [];
  @Prop ids: string[] = [];
  @Prop kept: string[] = [];

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private on(index: number): boolean { return this.kept.indexOf(this.ids[index]) >= 0; }

  build() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.names, (name: string, index: number): void => {
        Text(name).fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale)
          .fontColor(this.on(index) ? this.pal().onPrimary : this.pal().text2)
          .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
          .margin({ right: AppSpace.xs, bottom: AppSpace.xs })
          .borderRadius(AppRadius.full)
          .backgroundColor(this.on(index) ? appUiButtonFill(this.accent) : this.pal().surface)
          .opacity(this.on(index) ? 1 : 0.5)
          .animation(AppMotion.ease(AppMotion.standard))
      }, (name: string): string => name)
    }.width('100%').accessibilityLevel('no')
  }
}
