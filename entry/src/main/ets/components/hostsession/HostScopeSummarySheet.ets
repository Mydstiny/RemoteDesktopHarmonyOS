/**
 * HostScopeSummarySheet.ets — 「这台主机的单独设置」: every item this host changed on its own (plan 2026-12-09 §9.6).
 *
 * Content of a sheet the panel binds; each row can follow the global setting again or be applied to all hosts, and
 * the footer resets them all. Rows come from HostSessionOverrideStore.overriddenKeys + the catalog labels.
 */
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { sessionGlassPalette } from '../../common/SessionGlass';
import { Palette } from '../../common/Theme';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';
import { LocalDeviceBadge } from './LocalDeviceBadge';
import { sessionEdgeFade } from '../../common/SessionEdgeFade';

export interface HostScopeSummaryEntry {
  /** Catalog item key. */
  key: string;
  label: string;
  /** The host's own value as the panel words it. */
  valueText: string;
  groupTitle: string;
  /** 应用到所有主机 is offered (false for items without a global default, Q7). */
  canApplyAll: boolean;
  /** Stays with this device (device scope); shows 「本机设置」. */
  local: boolean;
  /** Not counted, and 全部恢复跟随全局 leaves it alone: only its own row resets it. */
  summaryOnly?: boolean;
}

/** The keys 全部恢复跟随全局 resets. */
export function hostScopeResettableKeys(entries: HostScopeSummaryEntry[]): string[] {
  return entries.filter((entry: HostScopeSummaryEntry): boolean => entry.summaryOnly !== true)
    .map((entry: HostScopeSummaryEntry): string => entry.key);
}

const ROW_ACTION_HEIGHT: number = 28;

/** The second line of a row: 「分组 · 值」, or the value alone. */
export function hostScopeSummaryDetail(entry: HostScopeSummaryEntry): string {
  if (entry.groupTitle === '') { return entry.valueText; }
  return entry.valueText === '' ? entry.groupTitle : entry.groupTitle + ' · ' + entry.valueText;
}

@Component
export struct HostScopeSummarySheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop hostName: string = '';
  @Prop entries: HostScopeSummaryEntry[] = [];
  @Prop dark: boolean = false;
  @Prop accentColor: string = '#007DFF';
  onFollowGlobal: (key: string) => void = (_key: string): void => {};
  onApplyAll: (key: string) => void = (_key: string): void => {};
  onFollowGlobalAll: () => void = (): void => {};

  private pal(): Palette {
    return sessionGlassPalette(this.accentColor, this.dark);
  }

  build() {
    Column({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xs }) {
        Text(t('common.host_scope.summary.title', undefined, '这台主机的单独设置', this.i18nRevision))
          .fontSize(AppType.headline.size)
          .lineHeight(AppType.headline.lineHeight)
          .fontWeight(AppWeight.semibold)
          .fontColor(this.pal().text)
        if (this.hostName !== '') {
          Text(this.hostName)
            .fontSize(AppType.footnote.size)
            .lineHeight(AppType.footnote.lineHeight)
            .fontColor(this.pal().text2)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Text(t('common.host_scope.summary.subtitle', undefined,
          '这些设置只对这台主机生效，全局设置页的改动不会覆盖它们。', this.i18nRevision))
          .fontSize(AppType.footnote.size)
          .lineHeight(AppType.footnote.lineHeight)
          .fontColor(this.pal().text3)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')

      if (this.entries.length === 0) {
        Text(t('common.host_scope.summary.empty', undefined, '这台主机没有单独设置，全部跟随全局。', this.i18nRevision))
          .fontSize(AppType.body.size)
          .lineHeight(AppType.body.lineHeight)
          .fontColor(this.pal().text2)
          .width('100%')
          .padding({ top: AppSpace.xl, bottom: AppSpace.xl })
          .textAlign(TextAlign.Center)
      } else {
        List({ space: AppSpace.sm }) {
          ForEach(this.entries, (entry: HostScopeSummaryEntry) => {
            ListItem() {
              Column({ space: AppSpace.sm }) {
                Row({ space: AppSpace.sm }) {
                  Column({ space: AppSpace.xxs }) {
                    Text(entry.label)
                      .fontSize(AppType.body.size)
                      .lineHeight(AppType.body.lineHeight)
                      .fontWeight(AppWeight.medium)
                      .fontColor(this.pal().text)
                    Text(hostScopeSummaryDetail(entry))
                      .fontSize(AppType.footnote.size)
                      .lineHeight(AppType.footnote.lineHeight)
                      .fontColor(this.pal().text2)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  if (entry.local) {
                    LocalDeviceBadge({ dark: this.dark, accentColor: this.accentColor })
                  }
                }
                .width('100%')
                Row({ space: AppSpace.sm }) {
                  Button(t('common.host_scope.action.follow_global', undefined, '恢复跟随全局', this.i18nRevision))
                    .type(ButtonType.Capsule)
                    .height(ROW_ACTION_HEIGHT)
                    .fontSize(AppType.footnote.size)
                    .fontColor(this.pal().text)
                    .backgroundColor(this.pal().surface)
                    .onClick((): void => { this.onFollowGlobal(entry.key); })
                  if (entry.canApplyAll) {
                    Button(t('common.host_scope.action.apply_all', undefined, '应用到所有主机', this.i18nRevision))
                      .type(ButtonType.Capsule)
                      .height(ROW_ACTION_HEIGHT)
                      .fontSize(AppType.footnote.size)
                      .fontColor(this.pal().primary)
                      .backgroundColor(this.pal().primarySoft)
                      .onClick((): void => { this.onApplyAll(entry.key); })
                  } else {
                    Text(t('common.host_scope.summary.host_only', undefined, '只能按主机设置', this.i18nRevision))
                      .fontSize(AppType.caption.size)
                      .lineHeight(AppType.caption.lineHeight)
                      .fontColor(this.pal().text3)
                  }
                }
                .width('100%')
              }
              .padding(AppSpace.lg)
              .borderRadius(AppRadius.xl)
              .backgroundColor(this.pal().card)
            }
          }, (entry: HostScopeSummaryEntry): string =>
            entry.key + '|' + entry.label + '|' + entry.valueText + '|' + entry.groupTitle + '|' + entry.canApplyAll + '|' +
              entry.local)
        }
        .layoutWeight(1)
        .width('100%')
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(true, sessionEdgeFade())
      .scrollBar(BarState.Off)

        if (hostScopeResettableKeys(this.entries).length > 0) {
        Button(t('common.host_scope.summary.follow_global_all', undefined, '全部恢复跟随全局', this.i18nRevision))
          .type(ButtonType.Capsule)
          .width('100%')
          .height(AppSize.controlMd)
          .fontSize(AppType.body.size)
          .fontWeight(AppWeight.medium)
          .fontColor(this.pal().danger)
          .backgroundColor(this.pal().surface)
          .onClick((): void => { this.onFollowGlobalAll(); })
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding(AppSpace.sheetPadding)
  }
}
