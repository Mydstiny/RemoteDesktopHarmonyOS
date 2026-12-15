import { Palette, themePalette, AppConfig } from '../../common/Theme';
import { AppRadius, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { WakePhase, WAKE_PROBE_TIMEOUT_MS } from '../../services/wol/WakeOnLanPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { I18nParams } from '../../services/i18n/I18nTypes';
import { appUiSwitchOnColor } from '../../common/AppUiColorPolicy';
import { liquidSwitch } from '../ui/LiquidSwitch';

/**
 * Body of the 「唤醒」 sheet: what is happening, how long it has waited, and
 * what to do next. Stateless; the owner drives `phase` and `elapsedSeconds`.
 */
@Component
export struct WakeProgressPanel {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop hostName: string = '';
  @Prop phase: WakePhase = 'idle';
  @Prop elapsedSeconds: number = 0;
  @Prop errorCode: string = '';
  /** Non-empty when the phone seems to be on another network. */
  @Prop warning: string = '';
  /** Name of the SSH host relaying the packet; '' for a direct send. */
  @Prop relayName: string = '';
  @Prop autoConnect: boolean = true;
  @Prop canConnect: boolean = true;
  onCancel: () => void = (): void => {};
  onRetry: () => void = (): void => {};
  onConnect: () => void = (): void => {};
  onClose: () => void = (): void => {};
  onAutoConnectChange: (on: boolean) => void = (_on: boolean): void => {};
  onOpenSettings: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private title(): string {
    const params: I18nParams = [{ key: 'name', value: this.hostName }];
    if (this.phase === 'online') {
      return t('nav_hosts.wol.title_online', params, '「{name}」已上线', this.i18nRevision);
    }
    if (this.phase === 'timeout') {
      return t('nav_hosts.wol.title_timeout', params, '没有等到「{name}」上线', this.i18nRevision);
    }
    if (this.phase === 'failed') {
      return t('nav_hosts.wol.title_failed', params, '没能唤醒「{name}」', this.i18nRevision);
    }
    return t('nav_hosts.wol.title_waking', params, '正在唤醒「{name}」', this.i18nRevision);
  }

  private status(): string {
    if (this.phase === 'sending' || this.phase === 'idle') {
      return this.relayName.length > 0 ?
        t('nav_hosts.wol.status_sending_relay', [{ key: 'name', value: this.relayName }],
          '正在经「{name}」发送唤醒包……', this.i18nRevision) :
        t('nav_hosts.wol.status_sending', undefined, '正在发送唤醒包……', this.i18nRevision);
    }
    if (this.phase === 'waiting') {
      return t('nav_hosts.wol.status_waiting', [{ key: 'seconds', value: this.elapsedSeconds.toString() }],
        '已发送唤醒包，等待电脑开机 · {seconds} 秒', this.i18nRevision);
    }
    if (this.phase === 'online') {
      return this.autoConnect && this.canConnect ?
        t('nav_hosts.wol.status_online_connecting', undefined, '正在连接……', this.i18nRevision) :
        t('nav_hosts.wol.status_online', [{ key: 'seconds', value: this.elapsedSeconds.toString() }],
          '用了 {seconds} 秒，现在可以连接', this.i18nRevision);
    }
    if (this.phase === 'timeout') {
      return t('nav_hosts.wol.status_timeout', undefined,
        '唤醒包已发出，但 2 分钟内没有收到电脑的回应', this.i18nRevision);
    }
    return this.failedText();
  }

  private failedText(): string {
    if (this.errorCode === 'E-WOL-MAC') {
      return t('nav_hosts.wol.err_mac', undefined, 'MAC 地址无效，请在主机设置里改正（E-WOL-MAC）', this.i18nRevision);
    }
    if (this.errorCode === 'E-WOL-RELAY') {
      return t('nav_hosts.wol.err_relay', undefined,
        '代发主机没能发出唤醒包。确认它在线，并装有 etherwake 或 wakeonlan（E-WOL-RELAY）', this.i18nRevision);
    }
    if (this.errorCode === 'E-WOL-SOCKET') {
      return t('nav_hosts.wol.err_socket', undefined, '本机网络不允许发送广播，请连接 Wi-Fi 后再试（E-WOL-SOCKET）', this.i18nRevision);
    }
    return t('nav_hosts.wol.err_send', undefined, '唤醒包没有发出去，请检查网络后再试（E-WOL-SEND）', this.i18nRevision);
  }

  private progressValue(): number {
    if (this.phase === 'online') { return 100; }
    if (this.phase === 'sending' || this.phase === 'idle') { return 2; }
    return Math.min(100, Math.round(this.elapsedSeconds * 1000 * 100 / WAKE_PROBE_TIMEOUT_MS));
  }

  private iconColor(): ResourceColor {
    if (this.phase === 'online') { return this.pal().success; }
    if (this.phase === 'failed' || this.phase === 'timeout') { return this.pal().danger; }
    return this.pal().primary;
  }

  @Builder private bullet(text: string) {
    Row({ space: AppSpace.sm }) {
      Text('·').fontSize(AppType.footnote.size).fontColor(this.pal().text2)
      Text(text).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  build() {
    Column({ space: AppSpace.lg }) {
      Row({ space: AppSpace.lg }) {
        Stack() {
          Circle().width(48).height(48).fill(this.phase === 'online' ? this.pal().successSoft :
            (this.phase === 'failed' || this.phase === 'timeout') ? this.pal().dangerSoft : this.pal().primarySoft)
          SymbolGlyph(this.phase === 'online' ? $r('sys.symbol.checkmark') : $r('sys.symbol.power'))
            .fontSize(24).fontColor([this.iconColor()])
            .symbolEffect(new PulseSymbolEffect(), this.phase === 'waiting' || this.phase === 'sending')
        }.width(48).height(48)
        Column({ space: AppSpace.xxs }) {
          Text(this.title()).fontSize(AppType.headline.size).fontWeight(AppWeight.semibold)
            .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(this.status()).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
            .fontColor(this.phase === 'failed' ? this.pal().danger : this.pal().text2)
            .fontFamily(AppConfig.fontFamily).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')

      if (this.phase === 'sending' || this.phase === 'waiting' || this.phase === 'online') {
        Progress({ value: this.progressValue(), total: 100, type: ProgressType.Linear })
          .width('100%').color(this.phase === 'online' ? this.pal().success : this.pal().primary)
          .style({ strokeWidth: 4 })
          .animation({ duration: 400, curve: Curve.EaseOut })
      }

      if (this.warning.length > 0 && this.phase !== 'online') {
        Row({ space: AppSpace.sm }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle')).fontSize(16).fontColor([this.pal().editColor])
          Text(this.warning).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
            .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top).padding(AppSpace.md).borderRadius(AppRadius.md)
        .backgroundColor(this.pal().warningSoft)
      }

      if (this.phase === 'timeout') {
        Column({ space: AppSpace.xs }) {
          Text(t('nav_hosts.wol.timeout_checks', undefined, '可以检查这几项', this.i18nRevision))
            .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
            .fontFamily(AppConfig.fontFamily).width('100%')
          this.bullet(t('nav_hosts.wol.check_network', undefined, '这台设备和电脑在同一个局域网，且 Wi-Fi 没开访客隔离', this.i18nRevision))
          this.bullet(t('nav_hosts.wol.check_bios', undefined, '电脑的 BIOS 和网卡已打开 Wake on LAN，Windows「快速启动」已关闭', this.i18nRevision))
          this.bullet(t('nav_hosts.wol.check_mac', undefined, 'MAC 地址是电脑有线网卡的地址，无线网卡多数不支持唤醒', this.i18nRevision))
        }.width('100%').padding(AppSpace.md).borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
      }

      if (this.phase === 'sending' || this.phase === 'waiting') {
        if (this.canConnect) {
          Row({ space: AppSpace.md }) {
            Text(t('nav_hosts.wol.auto_connect', undefined, '上线后自动连接', this.i18nRevision))
              .fontSize(AppType.callout.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoConnect })
              .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accent, this.pal().text)))
              .onChange((on: boolean): void => { this.onAutoConnectChange(on); })
              .accessibilityText(t('nav_hosts.wol.auto_connect', undefined, '上线后自动连接', this.i18nRevision))
          }.width('100%')
        }
        AppButton({ label: t('nav_hosts.wol.cancel', undefined, '停止等待', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.onCancel(); } }).width('100%')
      } else if (this.phase === 'online') {
        Row({ space: AppSpace.md }) {
          AppButton({ label: t('nav_hosts.wol.done', undefined, '完成', this.i18nRevision),
            kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.onClose(); } }).layoutWeight(1)
          if (this.canConnect) {
            AppButton({ label: t('nav_hosts.wol.connect', undefined, '连接', this.i18nRevision),
              kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
              onTap: (): void => { this.onConnect(); } }).layoutWeight(1)
          }
        }.width('100%')
      } else {
        Row({ space: AppSpace.md }) {
          AppButton({ label: this.phase === 'failed' && this.errorCode === 'E-WOL-MAC' ?
            t('nav_hosts.wol.open_settings', undefined, '打开主机设置', this.i18nRevision) :
            t('nav_hosts.wol.close', undefined, '关闭', this.i18nRevision),
            kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => {
              if (this.phase === 'failed' && this.errorCode === 'E-WOL-MAC') { this.onOpenSettings(); } else { this.onClose(); }
            } }).layoutWeight(1)
          AppButton({ label: t('nav_hosts.wol.retry', undefined, '再试一次', this.i18nRevision),
            kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.onRetry(); } }).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: AppSpace.xl, bottom: AppSpace.xxl })
  }
}
