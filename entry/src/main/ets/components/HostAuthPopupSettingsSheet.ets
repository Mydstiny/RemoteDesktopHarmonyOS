import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiAccentTextOnSurface, appUiSwitchOnColor } from '../common/AppUiColorPolicy';
import { AppSheetHeader } from './AppSheetHeader';
import { SlidingSegment, SlidingSegmentTone } from './SlidingSegment';
import { AppBanner, AppBannerKind } from './ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { AppIconButton } from './ui/AppIconButton';
import { AppToastKind, appConfirm, appToast } from './ui/AppFeedback';
import {
  HostAuthPopupEligibility,
  HostAuthPopupProtocol
} from '../services/HostAuthPopupPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { liquidSwitch } from './ui/LiquidSwitch';

export interface HostAuthPopupSheetItem {
  protocol: HostAuthPopupProtocol;
  hostId: string;
  label: string;
  subtitle: string;
  locked: boolean;
  eligibility: HostAuthPopupEligibility;
  routeBindingFingerprint: string;
  /** True = default (show auth popup before connect); false = suppressed for this host. */
  popupEnabled: boolean;
}

interface ProtocolFilterChip {
  id: string;
  label: string;
  count: number;
}

@Component
struct HostAuthPopupHostRow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop protocol: HostAuthPopupProtocol = 'rustdesk';
  @Prop label: string = '';
  @Prop subtitle: string = '';
  @Prop statusDetail: string = '';
  @Prop locked: boolean = false;
  @Prop configurable: boolean = true;
  @Prop nonConfigurableBadge: string = '';
  @Prop @Watch('syncFromOwner') popupEnabled: boolean = true;
  @Prop @Watch('syncFromOwner') revision: number = 0;
  @State private shown: boolean = true;
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  onToggle: (showPopup: boolean) => void = (_showPopup: boolean): void => {};

  aboutToAppear(): void {
    this.shown = this.popupEnabled;
  }

  private syncFromOwner(): void {
    this.shown = this.popupEnabled;
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private protoTag(): string {
    if (this.protocol === 'rustdesk') { return 'RD'; }
    if (this.protocol === 'ssh') { return 'SSH'; }
    if (this.protocol === 'vnc') { return 'VNC'; }
    return 'RDP';
  }

  /** A soft tint with the text ink on it: readable for every protocol in both themes. */
  private protoColor(): string {
    if (this.protocol === 'rustdesk') { return this.pal().infoSoft; }
    if (this.protocol === 'ssh') { return this.pal().successSoft; }
    if (this.protocol === 'vnc') { return this.pal().warningSoft; }
    return this.pal().primarySoft;
  }

  private rowLabel(): string {
    const sep: string = t('common.punct.comma_sep', undefined, '，', this.i18nRevision);
    return this.label + (this.configurable ? '' : sep + this.nonConfigurableBadge) +
      (this.subtitle.length > 0 ? sep + this.subtitle : '') +
      (this.statusDetail.length > 0 ? sep + this.statusDetail : '');
  }

  private rowFill(): string {
    if (!this.configurable) { return 'rgba(0,0,0,0)'; }
    if (this.pressed) { return this.pal().pressedOverlay; }
    return this.hovered ? this.pal().hoverOverlay : 'rgba(0,0,0,0)';
  }

  private applyToggle(value: boolean): void {
    if (value === this.shown) { return; }
    this.shown = value;
    this.onToggle(value);
  }

  private a11ySwitchLabel(): string {
    return t('settings.hostauthpopup.switch_a11y',
      [{ key: 'label', value: this.label }],
      '{label} 连接前显示鉴权弹窗', this.i18nRevision);
  }

  build() {
    Row({ space: AppSpace.md }) {
      Column() {
        Text(this.protoTag())
          .fontSize(AppType.micro.size)
          .fontWeight(AppWeight.bold)
          .fontColor(this.pal().text)
          .maxLines(1)
          .maxFontScale(AppType.denseMaxFontScale)
      }
      .width(34)
      .height(34)
      .borderRadius(AppRadius.sm)
      .backgroundColor(this.protoColor())
      .justifyContent(FlexAlign.Center)
      .accessibilityLevel('no')

      Column({ space: AppSpace.xxs }) {
        Row({ space: AppSpace.xs }) {
          Text(this.label)
            .fontSize(AppType.callout.size)
            .lineHeight(AppType.callout.lineHeight)
            .fontWeight(AppWeight.medium)
            .fontFamily(AppConfig.fontFamily)
            .fontColor(this.pal().text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.locked) {
            SymbolGlyph($r('sys.symbol.ohos_lock'))
              .fontSize(AppSize.iconSm)
              .fontColor([this.pal().warning])
              .accessibilityLevel('no')
          }
        }.width('100%').alignItems(VerticalAlign.Center)

        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight)
            .fontFamily(AppConfig.fontFamily)
            .fontColor(this.pal().text3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        if (this.statusDetail.length > 0) {
          Text(this.statusDetail)
            .fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight)
            .fontFamily(AppConfig.fontFamily)
            .fontColor(this.configurable && !this.popupEnabled ?
              appUiAccentTextOnSurface(this.accentColor, this.pal().text) : this.pal().text2)
            .width('100%')
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)

      if (this.configurable) {
        Toggle({ type: ToggleType.Switch, isOn: this.shown })
          .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text), true))
          .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text))
          .constraintSize({ minWidth: 52, minHeight: AppSize.minTouchTarget })
          .focusable(true)
          .accessibilityText(this.a11ySwitchLabel())
          .onChange((value: boolean): void => { this.applyToggle(value); })
      } else {
        Text(this.nonConfigurableBadge)
          .fontSize(AppType.caption.size)
          .fontColor(this.pal().text3)
          .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
          .borderRadius(AppRadius.sm)
          .backgroundColor(this.pal().surface)
          .maxLines(1)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.rowFill())
    // The switch keeps keyboard focus and its own label; the rest of the row is only a larger pointer target.
    .focusable(false)
    .accessibilityGroup(!this.configurable)
    .accessibilityText(this.rowLabel())
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => {
      if (this.configurable) { this.applyToggle(!this.shown); }
    })
  }
}

@Component
export struct HostAuthPopupSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop items: HostAuthPopupSheetItem[] = [];
  @Prop rdpGlobalSkipEnabled: boolean = false;
  @Prop revision: number = 0;
  onClose: () => void = (): void => {};
  onSetPopupEnabled: (item: HostAuthPopupSheetItem, showPopup: boolean) => boolean =
    (_item: HostAuthPopupSheetItem, _showPopup: boolean): boolean => false;
  onResetAll: () => boolean = (): boolean => false;

  @State selectedFilter: string = 'all';
  @State searchQuery: string = '';
  @State private searchFocused: boolean = false;
  /** Width of the protocol filter: counts are shown only where they fit. */
  @State private filterWidth: number = 0;
  @State savedTick: number = 0;
  /** Bumped when a save fails or a risk confirmation is cancelled, snapping the switch back. */
  @State saveRevision: number = 0;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private suppressedCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].eligibility.configurable && !this.items[i].popupEnabled) {
        count++;
      }
    }
    return count;
  }

  private countForProtocol(protocol: HostAuthPopupProtocol): number {
    let count: number = 0;
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].protocol === protocol) { count++; }
    }
    return count;
  }

  private filterChips(): ProtocolFilterChip[] {
    const chips: ProtocolFilterChip[] = [];
    const protocols: HostAuthPopupProtocol[] = ['rustdesk', 'ssh', 'vnc', 'rdp'];
    const present: ProtocolFilterChip[] = [];
    for (let i = 0; i < protocols.length; i++) {
      const p: HostAuthPopupProtocol = protocols[i];
      const c: number = this.countForProtocol(p);
      if (c > 0) {
        present.push({
          id: p,
          label: p === 'rustdesk' ? 'RustDesk' : (p === 'ssh' ? 'SSH' : (p === 'vnc' ? 'VNC' : 'RDP')),
          count: c
        });
      }
    }
    if (present.length >= 2) {
      chips.push({
        id: 'all',
        label: t('settings.hostauthpopup.filter_all', undefined, '全部', this.i18nRevision),
        count: this.items.length
      });
    }
    for (let i = 0; i < present.length; i++) {
      chips.push(present[i]);
    }
    return chips;
  }

  private effectiveFilter(): string {
    const chips: ProtocolFilterChip[] = this.filterChips();
    if (chips.length === 0) { return 'all'; }
    for (let i = 0; i < chips.length; i++) {
      if (chips[i].id === this.selectedFilter) { return this.selectedFilter; }
    }
    return chips[0].id;
  }

  private filterIndex(): number {
    const current: string = this.effectiveFilter();
    return this.filterChips().findIndex((chip: ProtocolFilterChip): boolean => chip.id === current);
  }

  private filterLabels(): string[] {
    const chips: ProtocolFilterChip[] = this.filterChips();
    const withCounts: boolean = chips.length <= 3 || this.filterWidth >= 420;
    return chips.map((chip: ProtocolFilterChip): string =>
      withCounts ? chip.label + ' (' + chip.count.toString() + ')' : chip.label);
  }

  private filteredItems(): HostAuthPopupSheetItem[] {
    const filter: string = this.effectiveFilter();
    const query: string = this.items.length >= 6 ? this.searchQuery.trim().toLowerCase() : '';
    return this.items.filter((item: HostAuthPopupSheetItem): boolean => {
      if (filter !== 'all' && item.protocol !== filter) { return false; }
      if (query.length === 0) { return true; }
      return item.label.toLowerCase().indexOf(query) >= 0 ||
        item.subtitle.toLowerCase().indexOf(query) >= 0;
    });
  }

  private nonConfigurableBadgeText(item: HostAuthPopupSheetItem): string {
    if (item.eligibility.reasonCode === 'vnc_secure_only_rsa_aes' ||
      item.eligibility.reasonCode === 'vnc_apple_hp_direct') {
      return t('settings.hostauthpopup.badge_direct', undefined, '已直连', this.i18nRevision);
    }
    return t('settings.hostauthpopup.badge_kept', undefined, '保留预检', this.i18nRevision);
  }

  private statusDetailText(item: HostAuthPopupSheetItem): string {
    const lockSuffix: string = item.locked ?
      t('settings.hostauthpopup.lock_suffix', undefined, ' · 已上锁（仍需系统验证）', this.i18nRevision) : '';
    const code: string = item.eligibility.reasonCode;
    if (!item.eligibility.configurable) {
      if (code === 'rdp_gateway_unsupported') {
        return t('settings.hostauthpopup.rdp_gateway_note', undefined,
          '经远程桌面网关连接，始终保留双端证书预检', this.i18nRevision) + lockSuffix;
      }
      if (code === 'vnc_secure_only_rsa_aes') {
        return t('settings.hostauthpopup.vnc_rsa_aes_note', undefined,
          '仅加密模式 · 信任服务器公钥后自动直连', this.i18nRevision) + lockSuffix;
      }
      return t('settings.hostauthpopup.unsupported_note', undefined,
        '日常已直接连接', this.i18nRevision) + lockSuffix;
    }

    const suppressed: boolean = !item.popupEnabled;
    if (item.protocol === 'rustdesk') {
      if (code === 'rustdesk_request_approval') {
        return (suppressed ?
          t('settings.hostauthpopup.rd_approval_off', undefined,
            '已关闭弹窗 · 点卡片直接发送远端批准请求', this.i18nRevision) :
          t('settings.hostauthpopup.rd_approval_on', undefined,
            '请求远端批准 · 连接前显示鉴权弹窗', this.i18nRevision)) + lockSuffix;
      }
      if (code === 'rustdesk_password_missing') {
        return (suppressed ?
          t('settings.hostauthpopup.rd_nopwd_off', undefined,
            '已关闭弹窗 · 尚未保存密码，保存后自动直连', this.i18nRevision) :
          t('settings.hostauthpopup.rd_nopwd_on', undefined,
            '未保存设备密码 · 每次连接询问密码', this.i18nRevision)) + lockSuffix;
      }
      return (suppressed ?
        t('settings.hostauthpopup.rd_pwd_off', undefined,
          '已关闭弹窗 · 使用已保存密码直接连接，遇 2FA 或错误仍弹出', this.i18nRevision) :
        t('settings.hostauthpopup.rd_pwd_on', undefined,
          '已保存设备密码 · 连接前显示鉴权弹窗', this.i18nRevision)) + lockSuffix;
    }

    if (item.protocol === 'ssh') {
      if (code === 'ssh_untrusted_first_connect') {
        return (suppressed ?
          t('settings.hostauthpopup.ssh_untrusted_off', undefined,
            '已关闭弹窗 · 首次连接仍会核对指纹，信任后静默直连', this.i18nRevision) :
          t('settings.hostauthpopup.ssh_untrusted_on', undefined,
            '首次连接将核对主机指纹并显示鉴权弹窗', this.i18nRevision)) + lockSuffix;
      }
      return (suppressed ?
        t('settings.hostauthpopup.ssh_trusted_off', undefined,
          '已关闭弹窗 · 后台静默鉴权，遇指纹变更或需要密码时仍弹出', this.i18nRevision) :
        t('settings.hostauthpopup.ssh_trusted_on', undefined,
          '指纹已信任 · 连接前显示 SSH 鉴权弹窗', this.i18nRevision)) + lockSuffix;
    }

    if (item.protocol === 'vnc') {
      if (item.eligibility.mode === 'vnc_plaintext') {
        return (suppressed ?
          t('settings.hostauthpopup.vnc_plain_off', undefined,
            '已关闭明文提醒 · 修改地址或端口后会自动恢复提醒', this.i18nRevision) :
          t('settings.hostauthpopup.vnc_plain_on', undefined,
            '未启用 TLS · 每次连接前提醒明文风险', this.i18nRevision)) + lockSuffix;
      }
      if (code === 'vnc_tls_untrusted') {
        return (suppressed ?
          t('settings.hostauthpopup.vnc_tls_untrusted_off', undefined,
            '已关闭弹窗 · 首次信任证书后将静默检查并直连', this.i18nRevision) :
          t('settings.hostauthpopup.vnc_tls_untrusted_on', undefined,
            '已启用 TLS · 连接前显示证书检查弹窗', this.i18nRevision)) + lockSuffix;
      }
      return (suppressed ?
        t('settings.hostauthpopup.vnc_tls_trusted_off', undefined,
          '已关闭弹窗 · 静默核对已信任证书，变更或异常仍弹出', this.i18nRevision) :
        t('settings.hostauthpopup.vnc_tls_trusted_on', undefined,
          '已信任 TLS 证书 · 连接前显示证书检查弹窗', this.i18nRevision)) + lockSuffix;
    }

    // RDP direct
    if (this.rdpGlobalSkipEnabled) {
      return (suppressed ?
        t('settings.hostauthpopup.rdp_global_off', undefined,
          '已关闭单主机预检（全局跳过也已开启，实连仍校验证书）', this.i18nRevision) :
        t('settings.hostauthpopup.rdp_global_on', undefined,
          '当前受 RDP 全局开关影响已跳过预检（实连仍校验证书）', this.i18nRevision)) + lockSuffix;
    }
    return (suppressed ?
      t('settings.hostauthpopup.rdp_direct_off', undefined,
        '已关闭连接前证书预检 · 真实连接时仍会校验证书', this.i18nRevision) :
      t('settings.hostauthpopup.rdp_direct_on', undefined,
        '直连 RDP · 连接前执行证书预检', this.i18nRevision)) + lockSuffix;
  }

  private commitToggle(item: HostAuthPopupSheetItem, showPopup: boolean): void {
    if (!this.onSetPopupEnabled(item, showPopup)) {
      appToast(t('settings.hostauthpopup.save_failed', undefined,
        '本机鉴权弹窗设置保存失败，已保留原设置', this.i18nRevision), AppToastKind.ERROR);
      this.saveRevision++;
      return;
    }
    this.savedTick++;
    if (!showPopup && !item.eligibility.readyNow) {
      if (item.eligibility.reasonCode === 'rustdesk_password_missing') {
        appToast(t('settings.hostauthpopup.hint_rd_nopwd', undefined,
          '已关闭弹窗；该主机未保存密码，下次输入并记住密码后即自动直连', this.i18nRevision), AppToastKind.INFO);
      } else if (item.eligibility.reasonCode === 'ssh_untrusted_first_connect') {
        appToast(t('settings.hostauthpopup.hint_ssh_untrusted', undefined,
          '已关闭弹窗；首次连接仍会核对指纹，信任后即静默连接', this.i18nRevision), AppToastKind.INFO);
      } else if (item.eligibility.reasonCode === 'vnc_tls_untrusted') {
        appToast(t('settings.hostauthpopup.hint_vnc_tls_untrusted', undefined,
          '已关闭弹窗；首次信任证书后将静默检查并直连', this.i18nRevision), AppToastKind.INFO);
      }
    }
  }

  private handleHostToggle(item: HostAuthPopupSheetItem, showPopup: boolean): void {
    if (!showPopup && item.eligibility.requiresRiskConfirm) {
      void appConfirm({
        title: t('settings.hostauthpopup.vnc_plain_confirm_title', undefined,
          '关闭明文连接提醒？', this.i18nRevision),
        message: t('settings.hostauthpopup.vnc_plain_confirm_body',
          [{ key: 'label', value: item.label }],
          '「{label}」未启用 TLS 加密。关闭后连接此主机将不再每次提醒明文风险，仅建议在可信局域网或 VPN 中使用；修改主机地址或端口后会自动恢复提醒。',
          this.i18nRevision),
        confirmLabel: t('settings.hostauthpopup.vnc_plain_confirm_ok', undefined,
          '确认关闭', this.i18nRevision),
        destructive: true
      }).then((confirmed: boolean): void => {
        if (!confirmed) {
          this.saveRevision++;
          return;
        }
        this.commitToggle(item, false);
      });
      return;
    }
    this.commitToggle(item, showPopup);
  }

  private handleResetAll(): void {
    void appConfirm({
      title: t('settings.hostauthpopup.reset_confirm_title', undefined,
        '全部恢复默认弹窗？', this.i18nRevision),
      message: t('settings.hostauthpopup.reset_confirm_body', undefined,
        '将恢复当前账号下全部主机的连接前鉴权与确认弹窗。', this.i18nRevision),
      confirmLabel: t('settings.hostauthpopup.reset_confirm_ok', undefined,
        '恢复默认', this.i18nRevision),
      destructive: false
    }).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      if (!this.onResetAll()) {
        appToast(t('settings.hostauthpopup.save_failed', undefined,
          '本机鉴权弹窗设置保存失败，已保留原设置', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      this.savedTick++;
      this.saveRevision++;
    });
  }

  build() {
    Column() {
      AppSheetHeader({
        title: t('settings.search.r95.title', undefined, '连接鉴权弹窗', this.i18nRevision),
        subtitle: t('settings.hostauthpopup.subtitle', undefined,
          '按主机关闭连接前的确认弹窗，改动会立即保存', this.i18nRevision),
        savedTick: this.savedTick,
        horizontalPadding: AppSpace.sheetPadding,
        onClose: (): void => { this.onClose(); }
      })

      Scroll() {
        Column({ space: AppSpace.lg }) {
          AppNote({
            pal: this.pal(),
            text: t('settings.hostauthpopup.note', undefined,
              '关闭某台主机的弹窗后，在凭据或信任记录齐全时点主机卡片将直接连接。遇到缺少密码、指纹或证书变更、需要 2FA 或验证失败时仍会自动弹出。此设置仅保存在本机，不随云同步。',
              this.i18nRevision)
          })

          if (this.items.length >= 6) {
            Row({ space: AppSpace.sm }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(AppSize.iconSm)
                .fontColor([this.pal().text3])
                .accessibilityLevel('no')
              TextInput({
                placeholder: t('settings.hostauthpopup.search_placeholder', undefined,
                  '搜索主机名或地址', this.i18nRevision),
                text: this.searchQuery
              })
                .layoutWeight(1)
                .backgroundColor(Color.Transparent)
                .fontSize(AppType.callout.size)
                .fontColor(this.pal().text)
                .placeholderColor(this.pal().text3)
                .accessibilityDescription(t('settings.hostauthpopup.search_placeholder', undefined,
                  '搜索主机名或地址', this.i18nRevision))
                .onFocus((): void => { this.searchFocused = true; })
                .onBlur((): void => { this.searchFocused = false; })
                .onChange((val: string): void => { this.searchQuery = val; })
              if (this.searchQuery.length > 0) {
                AppIconButton({
                  symbol: $r('sys.symbol.xmark'),
                  label: t('settings.hostauthpopup.clear_search', undefined, '清空搜索', this.i18nRevision),
                  diameter: 32,
                  iconSize: AppSize.iconSm,
                  onTap: (): void => { this.searchQuery = ''; }
                })
              }
            }
            .width('100%')
            .height(AppSize.minTouchTarget)
            .padding({ left: AppSpace.md, right: AppSpace.md })
            .borderRadius(AppRadius.lg)
            .backgroundColor(this.pal().surface)
            .border({
              width: this.searchFocused ? AppStroke.focus : AppStroke.hairline,
              color: this.searchFocused ? appUiSwitchOnColor(this.accentColor, this.pal().text) : this.pal().cardBorder
            })
          }

          if (this.filterChips().length > 1) {
            Column() {
              SlidingSegment({
                labels: this.filterLabels(),
                selected: this.filterIndex(),
                tone: SlidingSegmentTone.ACCENT,
                onSelect: (index: number): void => {
                  const chips: ProtocolFilterChip[] = this.filterChips();
                  if (index < 0 || index >= chips.length) { return; }
                  this.getUIContext().animateTo(AppMotion.ease(AppMotion.quick), (): void => {
                    this.selectedFilter = chips[index].id;
                  });
                }
              })
            }
            .width('100%')
            .onAreaChange((_old: Area, area: Area): void => {
              const width: number = Number(area.width);
              if (Number.isFinite(width) && Math.abs(width - this.filterWidth) > 0.5) { this.filterWidth = width; }
            })
          }

          if (this.suppressedCount() > 0) {
            Row({ space: AppSpace.md }) {
              Text(t('settings.hostauthpopup.suppressed_banner',
                [{ key: 'count', value: this.suppressedCount().toString() }],
                '已关闭 {count} 台主机的连接前弹窗', this.i18nRevision))
                .fontSize(AppType.footnote.size)
                .fontWeight(AppWeight.medium)
                .fontColor(this.pal().text2)
                .layoutWeight(1)
              AppButton({
                label: t('settings.hostauthpopup.reset_all', undefined, '全部恢复开启', this.i18nRevision),
                kind: AppButtonKind.SECONDARY,
                buttonSize: AppButtonSize.SM,
                onTap: (): void => { this.handleResetAll(); }
              })
            }
            .width('100%')
            .padding({ left: AppSpace.md, right: AppSpace.sm, top: AppSpace.xs, bottom: AppSpace.xs })
            .alignItems(VerticalAlign.Center)
          }

          if (this.rdpGlobalSkipEnabled && this.countForProtocol('rdp') > 0 &&
            (this.effectiveFilter() === 'all' || this.effectiveFilter() === 'rdp')) {
            AppBanner({
              kind: AppBannerKind.INFO,
              message: t('settings.hostauthpopup.rdp_global_banner', undefined,
                '「Windows RDP」中已全局开启跳过连接前证书预检；如需仅对单台电脑生效，请先关闭该全局开关。',
                this.i18nRevision)
            })
          }

          if (this.filteredItems().length === 0) {
            Column({ space: AppSpace.sm }) {
              Text(this.items.length === 0 ?
                t('settings.hostauthpopup.empty_hosts', undefined, '暂无支持此设置的主机', this.i18nRevision) :
                t('settings.hostauthpopup.empty_search', undefined, '没有匹配的主机', this.i18nRevision))
                .fontSize(AppType.body.size)
                .fontColor(this.pal().text2)
              Text(this.items.length === 0 ?
                t('settings.hostauthpopup.empty_hosts_sub', undefined,
                  '添加 RustDesk、SSH、VNC 或 RDP 主机后，可在此按主机控制连接前鉴权弹窗。', this.i18nRevision) :
                t('settings.hostauthpopup.empty_search_sub', undefined,
                  '请尝试换一个主机名或切换协议筛选。', this.i18nRevision))
                .fontSize(AppType.caption.size)
                .fontColor(this.pal().text3)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: AppSpace.xxxl, bottom: AppSpace.xxxl, left: AppSpace.xl, right: AppSpace.xl })
            .borderRadius(AppRadius.lg)
            .backgroundColor(this.pal().surface)
          } else {
            AppGroup({
              title: t('settings.hostauthpopup.group_title', undefined,
                '按主机控制（开启 = 连接前显示弹窗）', this.i18nRevision)
            }) {
              ForEach(this.filteredItems(), (item: HostAuthPopupSheetItem, index: number): void => {
                if (index > 0) {
                  AppGroupDivider({ pal: this.pal() })
                }
                HostAuthPopupHostRow({
                  protocol: item.protocol,
                  label: item.label,
                  subtitle: item.subtitle,
                  statusDetail: this.statusDetailText(item),
                  locked: item.locked,
                  configurable: item.eligibility.configurable,
                  nonConfigurableBadge: this.nonConfigurableBadgeText(item),
                  popupEnabled: item.popupEnabled,
                  revision: this.saveRevision + this.revision,
                  onToggle: (showPopup: boolean): void => { this.handleHostToggle(item, showPopup); }
                })
              }, (item: HostAuthPopupSheetItem, index: number): string =>
                item.protocol + ':' + item.hostId + ':' + (item.popupEnabled ? '1' : '0') + ':' +
                item.eligibility.reasonCode + ':' + (item.locked ? 'L' : 'U') + ':' +
                (index === 0 ? 'head' : 'row') + ':' +
                (this.rdpGlobalSkipEnabled ? 'G1' : 'G0') + ':' +
                this.revision.toString() + ':' + this.i18nRevision.toString())
            }
          }

          Text(t('settings.hostauthpopup.redline_footer', undefined,
            'Moonlight 日常已直接连接；首次身份核对、指纹或证书变更、人工 2FA 以及已上锁主机的系统身份验证始终保留，不可关闭。',
            this.i18nRevision))
            .fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text3)
            .width('100%')
            .padding({ left: AppSpace.xs, right: AppSpace.xs })
        }
        .width('100%')
        .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.pal().sheetBg)
    .borderRadius(AppRadius.xxl)
  }
}
