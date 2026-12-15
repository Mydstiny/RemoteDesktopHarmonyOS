import rdpnapi from 'librdpnapi.so';
import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentInk, appUiTint } from '../../common/AppUiColorPolicy';
import { hiddenLiteHosts } from '../../services/lite/LiteModePolicy';
import { I18N_STORAGE_REVISION_KEY, t, tp } from '../../services/i18n/I18nService';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppGroup, AppGroupDivider } from '../ui/AppGroup';
import { AppSheetHeader } from '../AppSheetHeader';
import { LiteApplyButton, LiteOrigin } from './LiteActionButton';
import { LitePreview, LiteTags } from './LitePreview';
import { liteFormDetail, liteFormTitle, LiteModuleRow, liteTypeDetail, liteTypeIcon, liteTypeName, LiteTypeRow } from './LiteText';

/** What the user pressed 应用 on. */
export interface LiteDraft {
  kept: string[];
  /** Module ids switched off (free pages and Pro entries alike). */
  hiddenModules: string[];
}

/**
 * 精简设置: a draft of what to keep, a miniature of the home page it gives, and one 应用. Nothing changes until then,
 * so the bottom bar does not move under the finger that is choosing.
 */
@Component
export struct LiteSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop types: LiteTypeRow[] = [];
  @Prop modules: LiteModuleRow[] = [];
  @Prop tunnelHosts: number = 0;
  @Prop desktop: boolean = false;
  /** A line above the preview: why some boxes are already ticked. */
  @Prop hint: string = '';
  initialKept: string[] = [];
  initialHidden: string[] = [];
  /** What is in effect now, to tell whether the draft changes anything. */
  currentKept: string[] = [];
  currentHidden: string[] = [];
  onApply: (draft: LiteDraft, origin: LiteOrigin) => void = (_draft: LiteDraft, _origin: LiteOrigin): void => {};
  /** The sheet asks before it closes over a draft (the same question as the other settings sheets'). */
  onDirty: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onClose: () => void = (): void => {};
  @State private kept: string[] = [];
  @State private hidden: string[] = [];
  @State private rowRevision: number = 0;

  aboutToAppear(): void {
    this.kept = this.initialKept.slice();
    this.hidden = this.initialHidden.slice();
    this.report();
    rdpnapi.pageSweepWarm();
  }

  aboutToDisappear(): void { rdpnapi.pageSweepCool(); }

  private report(): void { this.onDirty(this.dirty()); }

  private pal(): Palette { return themePalette(this.theme, this.accent); }
  private listed(): string[] { return this.types.map((row: LiteTypeRow): string => row.id); }
  private inOrder(ids: string[]): string[] { return this.listed().filter((id: string): boolean => ids.indexOf(id) >= 0); }
  private counts(): Map<string, number> {
    return new Map<string, number>(this.types.map((row: LiteTypeRow): [string, number] => [row.id, row.hosts]));
  }
  private hiddenHosts(): number { return hiddenLiteHosts(this.listed(), this.kept, this.counts(), this.tunnelHosts); }
  private same(a: string[], b: string[]): boolean {
    return a.length === b.length && a.every((id: string): boolean => b.indexOf(id) >= 0);
  }
  private dirty(): boolean { return !this.same(this.kept, this.currentKept) || !this.same(this.hidden, this.currentHidden); }

  private moduleUseful(row: LiteModuleRow): boolean {
    return row.needs.length === 0 || row.needs.some((id: string): boolean => this.kept.indexOf(id) >= 0);
  }

  private toggleType(id: string, on: boolean): void {
    this.kept = this.inOrder(on ? this.kept.concat([id]) : this.kept.filter((item: string): boolean => item !== id));
    this.report();
  }

  private toggleModule(id: string, on: boolean): void {
    this.hidden = on ? this.hidden.filter((item: string): boolean => item !== id) : this.hidden.concat([id]);
    this.report();
  }

  private typeDetail(row: LiteTypeRow): string {
    if (this.kept.indexOf(row.id) < 0) {
      return row.hosts > 0 ? tp('lite.type_hidden', row.hosts, undefined, '隐藏 {count} 台，数据保留', this.i18nRevision) :
        liteTypeDetail(row.id, this.i18nRevision);
    }
    if (row.id === 'ssh' && this.tunnelHosts > 0 && this.kept.indexOf('rustdesk') < 0) {
      return t('lite.type.tunnel', undefined, '经 RustDesk 连接的主机会跟着隐藏', this.i18nRevision);
    }
    return row.hosts > 0 ? tp('nav_hosts.host_count', row.hosts, undefined, '{count} 台主机', this.i18nRevision) :
      liteTypeDetail(row.id, this.i18nRevision);
  }

  private typeTitle(row: LiteTypeRow): string {
    return liteTypeName(row.id, this.i18nRevision) + (row.isNew ? ' · ' + t('lite.type.new', undefined, '新', this.i18nRevision) : '');
  }

  private barText(): string {
    if (this.kept.length === 0) { return t('lite.bar.none', undefined, '至少选一种', this.i18nRevision); }
    if (!this.dirty()) { return t('lite.bar.same', undefined, '还没有改动', this.i18nRevision); }
    const count: number = this.hiddenHosts();
    return count > 0 ? tp('lite.bar_hides', count, undefined, '会隐藏 {count} 台主机', this.i18nRevision) :
      t('lite.bar.keeps', undefined, '不会隐藏主机', this.i18nRevision);
  }

  private apply(origin: LiteOrigin): void {
    if (this.kept.length === 0 || !this.dirty()) { return; }
    this.onApply({ kept: this.kept.slice(), hiddenModules: this.hidden.slice() }, origin);
  }

  @Builder private previewCard() {
    Flex({ alignItems: ItemAlign.Center }) {
      LitePreview({ listed: this.listed(), kept: this.kept, desktop: this.desktop }).flexShrink(0)
      Column({ space: AppSpace.xs }) {
        Text(t('lite.preview', undefined, '应用后的首页', this.i18nRevision)).fontSize(AppType.caption.size)
          .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
        Text(liteFormTitle(this.listed(), this.kept, this.desktop, this.i18nRevision)).fontSize(AppType.headline.size)
          .fontWeight(AppWeight.semibold).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).width('100%')
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(liteFormDetail(this.listed(), this.kept, this.desktop, this.i18nRevision)).fontSize(AppType.caption.size)
          .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
        Text(this.barText()).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontWeight(AppWeight.medium)
          .fontColor(this.kept.length === 0 ? this.pal().danger : (this.dirty() ? appUiAccentInk(this.accent, this.pal().text) : this.pal().text2))
          .fontFamily(AppConfig.fontFamily).width('100%')
        LiteTags({ ids: this.listed(), kept: this.kept,
          names: this.listed().map((id: string): string => liteTypeName(id, this.i18nRevision)) }).margin({ top: AppSpace.sm })
      }.layoutWeight(1).margin({ left: AppSpace.xl }).alignItems(HorizontalAlign.Start)
    }
    .width('100%').padding(AppSpace.xl).borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
    .accessibilityGroup(true)
  }

  @Builder private moduleRow(row: LiteModuleRow) {
    AppSettingsSwitchRow({
      icon: row.icon, title: row.title,
      detail: this.moduleUseful(row) ? row.detail : t('lite.module.relay_needs', undefined, '需要保留 RustDesk 或 VNC', this.i18nRevision),
      isOn: this.moduleUseful(row) && this.hidden.indexOf(row.id) < 0, isEnabled: this.moduleUseful(row), revision: this.rowRevision,
      onChange: (on: boolean): void => { this.toggleModule(row.id, on); }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Column() {
      AppSheetHeader({ title: t('lite.title', undefined, '精简设置', this.i18nRevision), horizontalPadding: AppSpace.sheetPadding,
        onClose: (): void => { this.onClose(); } })
      Scroll() {
        Column({ space: AppSpace.xxl }) {
          if (this.hint.length > 0) {
            Text(this.hint).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text)
              .fontFamily(AppConfig.fontFamily).width('100%')
              .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.lg })
              .borderRadius(AppRadius.xl).backgroundColor(this.pal().primarySoft)
          }
          this.previewCard()
          Row() {
            Text(t('lite.section.types', undefined, '你要用哪些', this.i18nRevision)).fontSize(AppType.footnote.size)
              .fontWeight(AppWeight.medium).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).layoutWeight(1)
            AppButton({ label: t('lite.keep_all', undefined, '全部保留', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.kept = this.listed(); this.hidden = []; this.report(); } })
          }.width('100%').padding({ left: AppSpace.md }).margin({ bottom: -AppSpace.xl })
          AppGroup() {
            ForEach(this.types, (row: LiteTypeRow, index: number): void => {
              Column() {
                if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
                AppSettingsSwitchRow({
                  icon: liteTypeIcon(row.id), title: this.typeTitle(row), detail: this.typeDetail(row),
                  isOn: this.kept.indexOf(row.id) >= 0, revision: this.rowRevision,
                  onChange: (on: boolean): void => { this.toggleType(row.id, on); }
                })
              }
            }, (row: LiteTypeRow): string => row.id + '|' + row.hosts.toString() + '|' + row.isNew.toString())
          }
          AppGroup({ title: t('lite.section.modules', undefined, '其他入口', this.i18nRevision),
            footer: t('lite.note', undefined, '只隐藏界面，不删任何东西。这台设备的选择不会影响你的其他设备。', this.i18nRevision) }) {
            ForEach(this.modules, (row: LiteModuleRow, index: number): void => {
              Column() {
                if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
                this.moduleRow(row)
              }
            }, (row: LiteModuleRow): string => row.id)
          }
        }
        .width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSize.controlLg + AppSpace.xxxl * 2 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
    }.width('100%').height('100%')

      // It floats over the rows, and only while there is something to apply.
      if (this.kept.length > 0 && this.dirty()) {
        Column() {
          LiteApplyButton({ raised: true, onApply: (origin: LiteOrigin): void => { this.apply(origin); } })
        }
        .width('100%').padding({ top: AppSpace.xxxl, bottom: AppSpace.xxl }).hitTestBehavior(HitTestMode.Transparent)
        .linearGradient({ direction: GradientDirection.Bottom,
          colors: [[appUiTint(this.pal().sheetBg, '00'), 0], [this.pal().sheetBg, 1]] })
        .transition(AppMotion.slideUpTransition())
      }
    }
    .width('100%').height('100%').backgroundColor(this.pal().sheetBg)
  }
}
