/**
 * HostScopeDefaultsHint.ets — 「N 台主机单独设置了一些项」 on a protocol's settings section (plan 2026-12-09 §7, M7):
 * a default only reaches hosts without their own value, so the section says how many it may not reach. Tapping lists
 * them; a host opens its 「这台主机的单独设置」. Draws nothing while every host follows the defaults.
 */
import { common } from '@kit.AbilityKit';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppConfig, Palette, themePalette } from '../../common/Theme';
import { hostSessionOverrides } from '../../services/hostsession/HostSessionOverrideRuntime';
import { HostSessionChange, HostSessionOverrideStore } from '../../services/hostsession/HostSessionOverrideStore';
import { HostSessionProtocol, HostSessionSettingItem, hostSessionCanApplyToAll } from '../../services/hostsession/HostSessionSettingPolicy';
import { currentHostSessionDeviceScope } from '../../services/hostsession/RdpHostSessionLookup';
import { I18N_STORAGE_REVISION_KEY, t, tp } from '../../services/i18n/I18nService';
import { AppSheetHeader } from '../AppSheetHeader';
import { appToast, AppToastKind } from '../ui/AppFeedback';
import { hostScopeEntriesOf, HostScopeHost, hostScopeHosts } from './HostScopeEntries';
import { hostScopeOverrideCountText } from './HostScopeGroupHeader';
import { HostScopeSummaryEntry, HostScopeSummarySheet, hostScopeResettableKeys } from './HostScopeSummarySheet';

/** Longer than the settings accordion's opening. */
const RELOAD_DELAY_MS: number = 400;

interface HostScopeHostRow {
  id: string;
  label: string;
  count: number;
}

@Component
export struct HostScopeDefaultsHint {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop protocol: string = 'rdp';
  /** Bump to count again (a host was added or removed). */
  @Prop @Watch('scheduleReload') revision: number = 0;
  /** The section is open: a collapsed one counts nothing. */
  @Prop @Watch('onActiveChanged') active: boolean = true;
  @State private rows: HostScopeHostRow[] = [];
  @State private sheetShown: boolean = false;
  @State private openHost: string = '';
  @State private entries: HostScopeSummaryEntry[] = [];
  private unsubscribe: (() => void) | null = null;
  private timer: number = -1;

  aboutToAppear(): void {
    this.unsubscribe = this.store().onChange((change: HostSessionChange): void => {
      if (change.protocol === this.protocol) { this.scheduleReload(); }
    });
    this.scheduleReload();
  }

  private stopTimer(): void {
    if (this.timer >= 0) { clearTimeout(this.timer); this.timer = -1; }
  }

  private onActiveChanged(): void {
    if (this.active) { this.scheduleReload(); } else { this.stopTimer(); }
  }

  aboutToDisappear(): void {
    this.stopTimer();
    this.unsubscribe?.();
    this.unsubscribe = null;
  }

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private store(): HostSessionOverrideStore {
    return hostSessionOverrides(this.getUIContext().getHostContext() as common.Context);
  }

  /** After the page has drawn and the section has opened: counting reads every host of the protocol. */
  private scheduleReload(): void {
    this.stopTimer();
    if (!this.active) { return; }
    this.timer = setTimeout((): void => {
      this.timer = -1;
      this.reload();
    }, RELOAD_DELAY_MS);
  }

  private reload(): void {
    const protocol: HostSessionProtocol = this.protocol as HostSessionProtocol;
    const hosts: HostScopeHost[] = hostScopeHosts(protocol);
    const own: Map<string, string[]> = this.store().overriddenKeysOfHosts(protocol,
      hosts.map((host: HostScopeHost): string => host.id), currentHostSessionDeviceScope());
    const rows: HostScopeHostRow[] = [];
    hosts.forEach((host: HostScopeHost): void => {
      const keys: string[] | undefined = own.get(host.id);
      if (keys !== undefined) { rows.push({ id: host.id, label: host.label, count: keys.length }); }
    });
    this.rows = rows;
    if (this.openHost !== '') { this.loadEntries(); }
  }

  private loadEntries(): void {
    this.entries = hostScopeEntriesOf(this.store(), this.protocol as HostSessionProtocol, this.openHost,
      currentHostSessionDeviceScope(), this.i18nRevision);
  }

  private hostLabel(): string {
    const row: HostScopeHostRow | undefined = this.rows.find((one: HostScopeHostRow): boolean => one.id === this.openHost);
    return row === undefined ? '' : row.label;
  }

  private followGlobal(keys: string[]): void {
    const store: HostSessionOverrideStore = this.store();
    const ok: boolean = keys.map((key: string): boolean => store.resetKey(this.protocol as HostSessionProtocol,
      this.openHost, key, currentHostSessionDeviceScope())).every((done: boolean): boolean => done);
    appToast(ok ? t('rdp.hostscope.followed_global_next', undefined, '已恢复跟随全局设置，下次连接生效', this.i18nRevision) :
      t('rdp.hostscope.follow_failed', undefined, '有设置没能恢复跟随全局，请重试', this.i18nRevision),
      ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
    this.loadEntries();
    this.scheduleReload();
  }

  private applyToAll(key: string): void {
    const store: HostSessionOverrideStore = this.store();
    const protocol: HostSessionProtocol = this.protocol as HostSessionProtocol;
    const item: HostSessionSettingItem | null = store.settingCatalog().lookup(protocol, key);
    if (item === null || !hostSessionCanApplyToAll(item)) { return; }
    const ok: boolean = store.applyToAll(protocol, this.openHost, key, currentHostSessionDeviceScope());
    appToast(ok ? t('rdp.hostscope.applied_all', undefined, '已设为所有主机的默认设置；单独设置过的主机不受影响', this.i18nRevision) :
      t('rdp.hostscope.apply_failed', undefined, '有设置没能应用到所有主机，请重试', this.i18nRevision),
      ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
    this.loadEntries();
    this.scheduleReload();
  }

  @Builder
  private hostList() {
    Scroll() {
      Column({ space: AppSpace.sm }) {
        ForEach(this.rows, (row: HostScopeHostRow) => {
          Row({ space: AppSpace.md }) {
            Text(row.label).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
              .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text(hostScopeOverrideCountText(row.count, this.i18nRevision)).fontSize(AppType.footnote.size)
              .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs).fontColor([this.pal().text3])
              .accessibilityLevel('no')
          }
          .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
          .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
          .borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
          .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
          .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
          .onClick((): void => {
            this.openHost = row.id;
            this.loadEntries();
          })
        }, (row: HostScopeHostRow): string => row.id + '|' + row.label + '|' + row.count.toString() + '|' +
          this.i18nRevision.toString())
      }
      .width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxl })
    }
    .layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  private sheet() {
    Column() {
      AppSheetHeader({
        title: t('common.host_scope.hosts.title', undefined, '单独设置的主机', this.i18nRevision),
        subtitle: t('common.host_scope.hosts.subtitle', undefined, '改默认值不会影响主机单独设置过的项。', this.i18nRevision),
        horizontalPadding: AppSpace.sheetPadding,
        onClose: (): void => {
          if (this.openHost !== '') { this.openHost = ''; }
          else { this.sheetShown = false; }
        }
      })
      if (this.openHost === '') {
        this.hostList()
      } else {
        Column() {
          HostScopeSummarySheet({
            hostName: this.hostLabel(), entries: this.entries, dark: this.theme === 'dark',
            accentColor: this.accentColor,
            onFollowGlobal: (key: string): void => { this.followGlobal([key]); },
            onApplyAll: (key: string): void => { this.applyToAll(key); },
            onFollowGlobalAll: (): void => {
              this.followGlobal(hostScopeResettableKeys(this.entries));
            }
          })
        }
        .width('100%').layoutWeight(1)
      }
    }
    .width('100%').height('100%').backgroundColor(this.pal().sheetBg)
  }

  build() {
    Column() {
      if (this.rows.length > 0) {
        Row({ space: AppSpace.sm }) {
          Text(tp('common.host_scope.hosts.hint', this.rows.length, undefined, '{count} 台主机单独设置了一些项，不受这里的改动影响',
            this.i18nRevision))
            .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
            .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs).fontColor([this.pal().text3])
            .accessibilityLevel('no')
        }
        .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
        .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
        .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .onClick((): void => {
          this.openHost = '';
          this.sheetShown = true;
        })
      }
    }
    .width('100%')
    .bindSheet($$this.sheetShown, this.sheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: false,
      dragBar: true,
      backgroundColor: this.pal().sheetBg
    })
  }
}
