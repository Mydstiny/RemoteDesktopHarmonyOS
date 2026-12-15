import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill, appUiTint } from '../../common/AppUiColorPolicy';
import { I18N_STORAGE_REVISION_KEY, t, tp } from '../../services/i18n/I18nService';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppChip } from '../ui/AppChip';

/** A host as a protocol's own page leads with it. Text is already masked where the user asked for that. */
export interface LiteHeroHost {
  id: string;
  name: string;
  detail: string;
  when: string;
  canWake: boolean;
}

export interface LiteHeroChip {
  id: string;
  label: string;
  icon: Resource;
}

/** The lead card of a protocol's own page (精简设置 with one or two protocols kept). */
@Component
export struct LiteHero {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop type: string = 'rdp';
  /** The most recently used hosts, newest first; empty when none has been used yet. */
  @Prop recent: LiteHeroHost[] = [];
  @Prop chips: LiteHeroChip[] = [];
  @Prop wide: boolean = false;
  onConnect: (hostId: string) => void = (_hostId: string): void => {};
  onWake: (hostId: string) => void = (_hostId: string): void => {};
  /** An ID (RustDesk) or a user@host (SSH) typed into the card. */
  onQuick: (text: string) => void = (_text: string): void => {};
  onChip: (id: string) => void = (_id: string): void => {};
  @State private typed: string = '';

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private asks(): boolean { return this.type === 'rustdesk' || this.type === 'ssh'; }

  /** Digits in threes, as RustDesk writes an ID; anything else (a custom ID) is left alone. */
  private quickText(value: string): string {
    if (this.type !== 'rustdesk') { return value; }
    const digits: string = value.replace(/\s/g, '');
    if (!/^\d+$/.test(digits)) { return value; }
    return digits.replace(/(\d{3})(?=\d)/g, '$1 ');
  }

  private submit(): void {
    const value: string = this.type === 'rustdesk' ? this.typed.replace(/\s/g, '') : this.typed.trim();
    if (value.length > 0) { this.onQuick(value); }
  }

  private captionText(kind: string): string {
    if (kind === 'recent') { return t('lite.hero.recent', undefined, '继续上次', this.i18nRevision); }
    if (kind === 'list') { return t('lite.hero.recent_list', undefined, '最近连接', this.i18nRevision); }
    return this.type === 'rustdesk' ? t('lite.hero.rustdesk', undefined, '连接到另一台设备', this.i18nRevision) :
      t('lite.hero.ssh', undefined, '快速连接', this.i18nRevision);
  }

  /** The kind is fixed at each call: a builder's argument is not read again, so the words are looked up in here. */
  @Builder private caption(kind: string) {
    Text(this.captionText(kind)).fontSize(AppType.footnote.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
  }

  /** A far screen, drawn: there is no picture of a session once it has ended, and none is kept. */
  @Builder private art() {
    Stack() {
      Column().width('54%').height('50%').borderRadius(AppRadius.sm).backgroundColor('#E6FFFFFF').position({ x: '12%', y: '16%' })
      Column().width('44%').height('44%').borderRadius(AppRadius.sm).backgroundColor('#F5FFFFFF').position({ x: '44%', y: '32%' })
        .shadow({ radius: 14, color: '#33000000', offsetY: 4 })
      Column().width('100%').height('11%').backgroundColor('#B3FFFFFF').position({ x: 0, y: '89%' })
    }
    .width('100%').height('100%').borderRadius(AppRadius.lg).clip(true)
    .linearGradient({ angle: 135, colors: this.type === 'vnc' ? [['#2C3E50', 0], ['#4CA1AF', 1]] :
      [['#1B5FD9', 0], ['#5BA8FF', 0.6], ['#9FD0FF', 1]] })
    .accessibilityLevel('no')
  }

  /** Null only while the card is on its way out. */
  private last(): LiteHeroHost | null { return this.recent.length > 0 ? this.recent[0] : null; }
  private lastLine(): string {
    const host: LiteHeroHost | null = this.last();
    return host === null ? '' : (host.detail.length > 0 ? host.when + ' · ' + host.detail : host.when);
  }

  @Builder private recentText() {
    Column({ space: AppSpace.xxs }) {
      Text(this.last()?.name ?? '').fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight).fontWeight(AppWeight.bold)
        .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.lastLine()).fontSize(AppType.footnote.size)
        .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private recentButtons() {
    Row({ space: AppSpace.md }) {
      AppButton({ label: t('lite.hero.connect', undefined, '连接', this.i18nRevision), symbol: $r('sys.symbol.play_fill'),
        a11yLabel: t('lite.hero.connect', undefined, '连接', this.i18nRevision) + ' ' + (this.last()?.name ?? ''),
        onTap: (): void => {
          const host: LiteHeroHost | null = this.last();
          if (host !== null) { this.onConnect(host.id); }
        } })
      if (this.last()?.canWake === true) {
        AppButton({ label: t('nav_hosts.wol.menu_wake', undefined, '唤醒', this.i18nRevision), kind: AppButtonKind.SECONDARY,
          symbol: $r('sys.symbol.power'), onTap: (): void => {
            const host: LiteHeroHost | null = this.last();
            if (host !== null) { this.onWake(host.id); }
          } })
      }
    }.width('100%')
  }

  @Builder private chipRow() {
    if (this.chips.length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.chips, (chip: LiteHeroChip): void => {
          AppChip({ label: chip.label, symbol: chip.icon, onTap: (): void => { this.onChip(chip.id); } })
            .margin({ right: AppSpace.sm, top: AppSpace.xs, bottom: AppSpace.xs })
        }, (chip: LiteHeroChip): string => chip.id + chip.label)
      }.width('100%')
    }
  }

  /** RustDesk: the other device's ID. SSH: user@host. */
  @Builder private ask() {
    Row({ space: AppSpace.md }) {
      TextInput({ text: this.typed, placeholder: this.type === 'rustdesk' ?
        t('lite.hero.id_hint', undefined, '输入对方 ID', this.i18nRevision) : t('lite.hero.ssh_hint', undefined, '用户@主机', this.i18nRevision) })
        .layoutWeight(1).height(AppSize.controlXl).backgroundColor(Color.Transparent).padding({ left: AppSpace.xl, right: 0 })
        .fontSize(this.typed.length > 0 && this.type === 'rustdesk' ? AppType.title3.size : AppType.callout.size)
        .fontColor(this.pal().text).placeholderColor(this.pal().text3).caretColor(appUiButtonFill(this.accent))
        .fontFamily(this.type === 'ssh' ? 'monospace' : AppConfig.fontFamily).maxFontScale(AppType.denseMaxFontScale)
        .enterKeyType(EnterKeyType.Go)
        .onChange((value: string): void => {
          const next: string = this.quickText(value);
          this.typed = next;
        })
        .onSubmit((): void => { this.submit(); })
      AppButton({ label: t('lite.hero.connect', undefined, '连接', this.i18nRevision), isEnabled: this.typed.trim().length > 0,
        onTap: (): void => { this.submit(); } })
    }
    .width('100%').height(60).padding({ right: AppSpace.md }).borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
    .border({ width: 1.5, color: appUiTint(appUiButtonFill(this.accent), this.typed.length > 0 ? 'FF' : '66') })
  }

  /** The last hosts as a terminal would list them. */
  @Builder private terminal() {
    Column({ space: AppSpace.xs }) {
      ForEach(this.recent, (host: LiteHeroHost): void => {
        Row({ space: AppSpace.md }) {
          Text('❯').fontSize(AppType.body.size).fontColor('#56D38C').fontFamily('monospace').accessibilityLevel('no')
          Text('ssh ' + (host.detail.length > 0 ? host.detail : host.name)).fontSize(AppType.footnote.size).fontColor('#D7E2EE')
            .fontFamily('monospace').layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(host.when).fontSize(AppType.caption.size).fontColor('#8FA3B8').fontFamily(AppConfig.fontFamily)
            .maxFontScale(AppType.denseMaxFontScale)
        }
        .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
        .focusable(true).accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .accessibilityText(t('lite.hero.connect', undefined, '连接', this.i18nRevision) + ' ' + host.name + ', ' + host.when)
        .onClick((): void => { this.onConnect(host.id); })
      }, (host: LiteHeroHost): string => host.id + host.when + host.detail)
    }
    .width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.sm, bottom: AppSpace.sm })
    .borderRadius(AppRadius.lg).backgroundColor('#0F1720')
  }

  build() {
    Column({ space: AppSpace.lg }) {
      if (this.asks() && this.wide && this.type === 'ssh' && this.recent.length > 0) {
        Row({ space: AppSpace.xxl }) {
          Column({ space: AppSpace.lg }) {
            this.caption('ask')
            this.ask()
            this.chipRow()
          }.layoutWeight(1)
          Column({ space: AppSpace.lg }) {
            this.caption('list')
            this.terminal()
          }.layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else if (this.asks()) {
        this.caption('ask')
        this.ask()
        this.chipRow()
        if (this.type === 'ssh' && this.recent.length > 0) {
          this.caption('list')
          this.terminal()
        }
      } else if (this.recent.length > 0) {
        if (this.wide) {
          Row({ space: AppSpace.xxl }) {
            Column() { this.art() }.width('34%').constraintSize({ maxWidth: 280 }).aspectRatio(16 / 9)
            Column({ space: AppSpace.lg }) {
              this.caption('recent')
              this.recentText()
              this.recentButtons()
              this.chipRow()
            }.layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Center)
        } else {
          this.caption('recent')
          Column() { this.art() }.width('100%').aspectRatio(16 / 9)
          this.recentText()
          this.recentButtons()
          this.chipRow()
        }
      }
    }
    .width('100%').padding(AppSpace.xl).borderRadius(AppRadius.xxl).backgroundColor(this.pal().card)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }
}

/** One app of a Moonlight host on the cover wall. */
export interface LiteGame {
  hostId: string;
  appId: string;
  title: string;
  /** A local picture path, '' for none. */
  picture: string;
}

export interface LiteGameHost {
  id: string;
  name: string;
}

const GAME_HUES: string[][] = [['#1B2838', '#2A6DB5'], ['#0F5FD6', '#58A6FF'], ['#5B2A86', '#B565D8'], ['#B3261E', '#F28B30'],
  ['#1F7A4D', '#7BD389'], ['#3A3F4B', '#7A8597']];

/** Moonlight's own page: the paired hosts as tabs, the chosen one's apps as a wall of covers. */
@Component
export struct LiteMoonlightWall {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop hosts: LiteGameHost[] = [];
  @Prop games: LiteGame[] = [];
  @Prop wide: boolean = false;
  onOpen: (hostId: string) => void = (_hostId: string): void => {};
  @State private chosen: string = '';

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private hostId(): string {
    return this.hosts.some((host: LiteGameHost): boolean => host.id === this.chosen) ? this.chosen :
      (this.hosts.length > 0 ? this.hosts[0].id : '');
  }
  private shown(): LiteGame[] {
    return this.games.filter((game: LiteGame): boolean => game.hostId === this.hostId()).slice(0, this.wide ? 8 : 6);
  }
  private hue(title: string): string[] {
    let sum: number = 0;
    for (let index: number = 0; index < title.length; index++) { sum += title.charCodeAt(index); }
    return GAME_HUES[sum % GAME_HUES.length];
  }

  @Builder private cover(game: LiteGame) {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (game.picture.length > 0) {
        Image(game.picture).width('100%').height('100%').objectFit(ImageFit.Cover).accessibilityLevel('no')
        Column().width('100%').height('50%')
          .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#B3000000', 1]] })
      } else {
        Column().width('100%').height('100%')
          .linearGradient({ angle: 140, colors: [[this.hue(game.title)[0], 0], [this.hue(game.title)[1], 1]] })
        Circle().width('80%').aspectRatio(1).fill('#26FFFFFF').position({ x: '42%', y: '-12%' })
      }
      Text(game.title).fontSize(AppType.body.size).fontWeight(AppWeight.semibold).fontColor(Color.White)
        .fontFamily(AppConfig.fontFamily).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding(AppSpace.lg).maxFontScale(AppType.denseMaxFontScale)
    }
    .width('100%').aspectRatio(this.wide ? 4 / 3 : 3 / 4).borderRadius(AppRadius.xl).clip(true)
    .focusable(true).accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON).accessibilityText(game.title)
    .onClick((): void => { this.onOpen(game.hostId); })
  }

  build() {
    Column({ space: AppSpace.lg }) {
      if (this.hosts.length > 1) {
        Scroll() {
          Row({ space: AppSpace.sm }) {
            ForEach(this.hosts, (host: LiteGameHost): void => {
              AppChip({ label: host.name, selected: host.id === this.hostId(), onTap: (): void => { this.chosen = host.id; } })
            }, (host: LiteGameHost): string => host.id + host.name)
          }
        }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
      }
      GridRow({ columns: this.wide ? 4 : 2, gutter: AppSpace.lg }) {
        ForEach(this.shown(), (game: LiteGame): void => {
          GridCol({ span: 1 }) { this.cover(game) }
        }, (game: LiteGame): string => game.hostId + game.appId + game.picture)
      }.width('100%')
      Row() {
        Blank()
        AppButton({ label: t('lite.hero.all_apps', undefined, '全部应用', this.i18nRevision), kind: AppButtonKind.TEXT,
          buttonSize: AppButtonSize.SM, onTap: (): void => { this.onOpen(this.hostId()); } })
      }.width('100%')
    }.width('100%')
  }
}
