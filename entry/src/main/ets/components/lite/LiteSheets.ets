import { LiquidCheck } from '../ui/LiquidCheckbox';
import rdpnapi from 'librdpnapi.so';
import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { I18N_STORAGE_REVISION_KEY, t, tp } from '../../services/i18n/I18nService';
import { LITE_GOALS, LiteGoal, liteTypesForGoals } from '../../services/lite/LiteModePolicy';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { AppSheetHeader } from '../AppSheetHeader';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppGroup, AppGroupDivider } from '../ui/AppGroup';
import { LiteApplyButton, LiteOrigin } from './LiteActionButton';
import { LitePreview } from './LitePreview';
import { liteFormTitle, liteTypeDetail, liteTypeIcon, liteTypeName, LiteTypeRow } from './LiteText';

/** The one-time choice a 1.3.4 update offers, over the settled home page: types on the left, the result on the right. */
@Component
export struct LiteInviteSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop types: LiteTypeRow[] = [];
  @Prop desktop: boolean = false;
  @Prop viewportHeight: number = 800;
  /** Room for two columns of types. */
  @Prop wide: boolean = false;
  initialKept: string[] = [];
  onApply: (kept: string[], origin: LiteOrigin) => void = (_kept: string[], _origin: LiteOrigin): void => {};
  onLater: () => void = (): void => {};
  onMore: (kept: string[]) => void = (_kept: string[]): void => {};
  @State private kept: string[] = [];

  aboutToAppear(): void {
    this.kept = this.initialKept.slice();
    rdpnapi.pageSweepWarm();
  }

  aboutToDisappear(): void { rdpnapi.pageSweepCool(); }

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private listed(): string[] { return this.types.map((row: LiteTypeRow): string => row.id); }
  private on(id: string): boolean { return this.kept.indexOf(id) >= 0; }
  private any(): boolean { return this.types.some((row: LiteTypeRow): boolean => row.hosts > 0); }
  private ready(): boolean { return this.kept.length > 0 && this.kept.length < this.types.length; }

  private toggle(id: string): void {
    const next: string[] = this.on(id) ? this.kept.filter((item: string): boolean => item !== id) : this.kept.concat([id]);
    this.kept = this.listed().filter((item: string): boolean => next.indexOf(item) >= 0);
  }

  @Builder private chip(row: LiteTypeRow) {
    Row({ space: AppSpace.md }) {
      SymbolGlyph(liteTypeIcon(row.id)).fontSize(AppSize.iconMd)
        .fontColor([this.on(row.id) ? this.pal().onPrimary : this.pal().text2]).accessibilityLevel('no')
      Text(liteTypeName(row.id, this.i18nRevision)).fontSize(AppType.body.size).fontWeight(AppWeight.semibold)
        .fontColor(this.on(row.id) ? this.pal().onPrimary : this.pal().text).fontFamily(AppConfig.fontFamily)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale).layoutWeight(1)
      if (row.hosts > 0) {
        Text(row.hosts.toString()).fontSize(AppType.caption.size).fontFamily(AppConfig.fontFamily)
          .fontColor(this.on(row.id) ? this.pal().onPrimary : this.pal().text2).maxFontScale(AppType.denseMaxFontScale)
      }
    }
    .width('100%').height(AppSize.minTouchTarget).padding({ left: AppSpace.lg, right: AppSpace.lg }).borderRadius(AppRadius.lg)
    .backgroundColor(this.on(row.id) ? appUiButtonFill(this.accent) : this.pal().surface)
    .animation(AppMotion.ease(AppMotion.standard))
    .focusable(true).accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.CHECKBOX)
    .accessibilityText(liteTypeName(row.id, this.i18nRevision) + (row.hosts > 0 ? ', ' +
      tp('nav_hosts.host_count', row.hosts, undefined, '{count} 台主机', this.i18nRevision) : ''))
    .accessibilitySelected(this.on(row.id))
    .onClick((): void => { this.toggle(row.id); })
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('lite.invite.title', undefined, '只留你用的', this.i18nRevision), onClose: (): void => { this.onLater(); } })
      Scroll() {
        Column({ space: AppSpace.xl }) {
          Text(this.any() ? t('lite.invite.detail', undefined, '按你已有的主机勾好了。没勾的先收起来，数据都在，随时能改。', this.i18nRevision) :
            t('lite.invite.detail_empty', undefined, '留下你要用的，其余的先收起来，随时能改。', this.i18nRevision))
            .fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.pal().text2)
            .fontFamily(AppConfig.fontFamily).width('100%')
          Row({ space: AppSpace.xl }) {
            GridRow({ columns: this.wide && this.types.length > 6 ? 2 : 1, gutter: AppSpace.sm }) {
              ForEach(this.types, (row: LiteTypeRow): void => { GridCol({ span: 1 }) { this.chip(row) } }, (row: LiteTypeRow): string => row.id)
            }.layoutWeight(1)
            Column({ space: AppSpace.md }) {
              LitePreview({ listed: this.listed(), kept: this.kept, desktop: this.desktop })
              Text(liteFormTitle(this.listed(), this.kept, this.desktop, this.i18nRevision)).fontSize(AppType.caption.size)
                .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
                .textAlign(TextAlign.Center).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%').height(AppType.caption.lineHeight * 2)
            }.width(this.desktop ? 168 : 120)
          }.width('100%').alignItems(VerticalAlign.Center)
          AppButton({ label: t('lite.invite.more', undefined, '更多选项', this.i18nRevision), kind: AppButtonKind.TEXT,
            buttonSize: AppButtonSize.SM, onTap: (): void => { this.onMore(this.kept.slice()); } })
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.md })
      }.constraintSize({ maxHeight: Math.max(240, Math.round(this.viewportHeight * 0.8) - 160) }).scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false }).align(Alignment.Top)
      Row({ space: AppSpace.md }) {
        AppButton({ label: t('lite.invite.later', undefined, '暂不', this.i18nRevision), kind: AppButtonKind.SECONDARY,
          buttonSize: AppButtonSize.LG, stretch: true, onTap: (): void => { this.onLater(); } }).layoutWeight(1)
        LiteApplyButton({ enabledNow: this.ready(), stretch: true,
          onApply: (origin: LiteOrigin): void => { this.onApply(this.kept.slice(), origin); } }).layoutWeight(1)
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md, bottom: AppSpace.xxxl })
    }.width('100%').backgroundColor(this.pal().sheetBg)
  }
}

/** Types that appeared after the home page was simplified (Pro bought, or restored here): asked about once. */
@Component
export struct LiteNewTypesSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop newTypes: string[] = [];
  @Prop listed: string[] = [];
  @Prop kept: string[] = [];
  @Prop desktop: boolean = false;
  onDone: (added: string[], origin: LiteOrigin) => void = (_added: string[], _origin: LiteOrigin): void => {};
  onClose: () => void = (): void => {};
  @State private added: string[] = [];

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private after(): string[] {
    return this.listed.filter((id: string): boolean => this.kept.indexOf(id) >= 0 || this.added.indexOf(id) >= 0);
  }

  build() {
    Column() {
      AppSheetHeader({ title: tp('lite.new_types', this.newTypes.length, undefined, '多了 {count} 种连接', this.i18nRevision),
        onClose: (): void => { this.onClose(); } })
      Column({ space: AppSpace.xl }) {
        Text(t('lite.new_types_detail', undefined, '你精简过首页，要哪些就打开哪些。', this.i18nRevision)).fontSize(AppType.body.size)
          .lineHeight(AppType.body.lineHeight).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
        AppGroup() {
          ForEach(this.newTypes, (id: string, index: number): void => {
            Column() {
              if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
              AppSettingsSwitchRow({ icon: liteTypeIcon(id), title: liteTypeName(id, this.i18nRevision),
                detail: liteTypeDetail(id, this.i18nRevision), isOn: this.added.indexOf(id) >= 0,
                onChange: (on: boolean): void => {
                  this.added = on ? this.added.concat([id]) : this.added.filter((item: string): boolean => item !== id);
                } })
            }
          }, (id: string): string => id)
        }
        Text(this.added.length === 0 ? t('lite.new_types_same', undefined, '首页保持现在的样子', this.i18nRevision) :
          t('lite.new_types_result', [{ key: 'name', value: liteFormTitle(this.listed, this.after(), this.desktop, this.i18nRevision) }],
            '首页会变成：{name}', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
          .fontFamily(AppConfig.fontFamily).width('100%')
        if (this.added.length === 0) {
          AppButton({ label: t('lite.new_types_keep', undefined, '保持现在这样', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.onDone([], { x: 0, y: 0 }); } })
        } else {
          LiteApplyButton({ stretch: true, onApply: (origin: LiteOrigin): void => { this.onDone(this.added.slice(), origin); } })
        }
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
    }.width('100%').backgroundColor(this.pal().sheetBg)
  }
}

interface LiteGuideOption {
  id: string;
  icon: Resource;
  title: string;
  detail: string;
}

/** The introduction's last page: first whether the user knows the protocols, then either list. */
@Component
export struct LiteGuideChoice {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop wide: boolean = false;
  /** The types chosen so far, for the card's own 继续 button. */
  onChange: (types: string[]) => void = (_types: string[]): void => {};
  @State private step: string = 'ask';
  @State private chosen: string[] = [];

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private options(): LiteGuideOption[] {
    if (this.step === 'know') {
      return ['rdp', 'rustdesk', 'ssh', 'vnc', 'moonlight'].map((id: string): LiteGuideOption => ({ id: id, icon: liteTypeIcon(id),
        title: liteTypeName(id, this.i18nRevision), detail: liteTypeDetail(id, this.i18nRevision) }));
    }
    const rows: LiteGuideOption[] = [
      { id: 'windows', icon: liteTypeIcon('rdp'), title: t('lite.goal.windows', undefined, 'Windows 电脑', this.i18nRevision),
        detail: t('lite.goal.windows_detail', undefined, '专业版，同一网络里', this.i18nRevision) },
      { id: 'away', icon: liteTypeIcon('rustdesk'), title: t('lite.goal.away', undefined, '不在身边的电脑', this.i18nRevision),
        detail: t('lite.goal.away_detail', undefined, '家庭版 Windows、帮家人远程', this.i18nRevision) },
      { id: 'mac', icon: liteTypeIcon('vnc'), title: 'Mac',
        detail: t('lite.goal.mac_detail', undefined, '用系统自带的屏幕共享', this.i18nRevision) },
      { id: 'linux', icon: liteTypeIcon('vnc'), title: t('lite.goal.linux', undefined, 'Linux 桌面、树莓派', this.i18nRevision),
        detail: t('lite.goal.linux_detail', undefined, '看着桌面操作', this.i18nRevision) },
      { id: 'server', icon: liteTypeIcon('ssh'), title: t('lite.goal.server', undefined, '服务器命令行', this.i18nRevision),
        detail: t('lite.goal.server_detail', undefined, 'NAS、云主机、传文件', this.i18nRevision) },
      { id: 'game', icon: liteTypeIcon('moonlight'), title: t('lite.goal.game', undefined, '玩电脑上的游戏', this.i18nRevision),
        detail: t('lite.goal.game_detail', undefined, '低延迟串流', this.i18nRevision) }
    ];
    return rows.filter((row: LiteGuideOption): boolean => LITE_GOALS.some((goal: LiteGoal): boolean => goal.id === row.id));
  }

  private types(): string[] {
    return this.step === 'know' ? this.chosen.slice() : liteTypesForGoals(this.chosen);
  }

  private go(step: string): void {
    this.getUIContext().animateTo(AppMotion.spring(), (): void => { this.step = step; this.chosen = []; });
    this.onChange([]);
  }

  private toggle(id: string): void {
    const next: string[] = this.chosen.indexOf(id) >= 0 ? this.chosen.filter((item: string): boolean => item !== id) :
      this.chosen.concat([id]);
    const order: string[] = this.options().map((row: LiteGuideOption): string => row.id);
    this.chosen = order.filter((item: string): boolean => next.indexOf(item) >= 0);
    this.onChange(this.types());
  }

  @Builder private tile(row: LiteGuideOption, large: boolean, action: () => void) {
    Row({ space: AppSpace.lg }) {
      Stack() {
        SymbolGlyph(row.icon).fontSize(AppSize.iconMd).fontColor([this.pal().onPrimary]).accessibilityLevel('no')
      }.width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.lg).backgroundColor(appUiButtonFill(this.accent))
      Column({ space: AppSpace.xxs }) {
        Text(row.title).fontSize(large ? AppType.headline.size : AppType.body.size).fontWeight(AppWeight.semibold)
          .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).width('100%').maxFontScale(AppType.denseMaxFontScale)
        Text(row.detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
          .fontFamily(AppConfig.fontFamily).width('100%').maxFontScale(AppType.denseMaxFontScale)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (!large) {
        LiquidCheck({ on: this.chosen.indexOf(row.id) >= 0, round: true, color: appUiButtonFill(this.accent), passive: true })
      }
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight }).padding(large ? AppSpace.xl : AppSpace.lg)
    .borderRadius(AppRadius.xl).backgroundColor(this.theme === 'light' ? '#B8FFFFFF' : '#1FFFFFFF')
    .border({ width: 1.5, color: this.chosen.indexOf(row.id) >= 0 ? appUiButtonFill(this.accent) : '#00000000' })
    .animation(AppMotion.ease(AppMotion.quick))
    .focusable(true).accessibilityGroup(true)
    .accessibilityRole(large ? AccessibilityRoleType.BUTTON : AccessibilityRoleType.CHECKBOX)
    .accessibilityText(row.title + ', ' + row.detail).accessibilitySelected(this.chosen.indexOf(row.id) >= 0)
    .onClick((): void => { action(); })
  }

  build() {
    Column({ space: AppSpace.lg }) {
      Row({ space: AppSpace.md }) {
        if (this.step !== 'ask') {
          Stack() { SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(AppSize.iconLg).fontColor([this.pal().text]) }
            .width(AppSize.minTouchTarget).height(AppSize.minTouchTarget).focusable(true)
            .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON).accessibilityText(t('common.action.back', undefined, '返回', this.i18nRevision))
            .onClick((): void => { this.go('ask'); })
        }
        Text(this.step === 'ask' ? t('lite.guide.ask', undefined, '想怎么开始？', this.i18nRevision) :
          this.step === 'help' ? t('lite.guide.help_title', undefined, '你想连什么？', this.i18nRevision) :
          t('lite.guide.know_title', undefined, '用哪些协议？', this.i18nRevision))
          .fontSize(AppType.title2.size).lineHeight(AppType.title2.lineHeight).fontWeight(AppWeight.bold)
          .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).layoutWeight(1)
      }.width('100%')
      if (this.step === 'ask') {
        Text(t('lite.guide.ask_detail', undefined, '用不到的先收起来，界面会清爽很多。以后随时能改。', this.i18nRevision))
          .fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.pal().text2)
          .fontFamily(AppConfig.fontFamily).width('100%')
        this.tile({ id: 'help', icon: $r('sys.symbol.wand_and_stars'), title: t('lite.guide.help', undefined, '帮我选', this.i18nRevision),
          detail: t('lite.guide.help_detail', undefined, '说说你想连什么，我们来挑', this.i18nRevision) }, true, (): void => { this.go('help'); })
        this.tile({ id: 'know', icon: $r('sys.symbol.list_bullet'), title: t('lite.guide.know', undefined, '我知道用什么协议', this.i18nRevision),
          detail: t('lite.guide.know_detail', undefined, 'RDP、SSH、VNC……直接勾', this.i18nRevision) }, true, (): void => { this.go('know'); })
      } else {
        GridRow({ columns: this.wide ? 2 : 1, gutter: AppSpace.md }) {
          ForEach(this.options(), (row: LiteGuideOption): void => {
            GridCol({ span: 1 }) { this.tile(row, false, (): void => { this.toggle(row.id); }) }
          }, (row: LiteGuideOption): string => row.id)
        }.width('100%')
        Text(this.types().length === 0 ? t('lite.guide.multi', undefined, '可以多选', this.i18nRevision) :
          t('lite.guide.result', [{ key: 'types', value: this.types().map((id: string): string => liteTypeName(id, this.i18nRevision))
            .join(t('lite.list_sep', undefined, '、', this.i18nRevision)) }], '会为你显示 {types}', this.i18nRevision))
          .fontSize(AppType.footnote.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
