import { Palette, themePalette, AppConfig } from '../../common/Theme';
import { AppRadius, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { AppFormField } from '../ui/AppFormField';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { appToast, AppToastKind } from '../ui/AppFeedback';
import {
  HostWakeConfig,
  WAKE_DEFAULT_PORT,
  cloneHostWakeConfig,
  parseHostWakeConfig,
  serializeHostWakeConfig
} from '../../model/HostWakeConfig';
import { normalizeMacAddress, relayTemplateIsValid } from '../../services/wol/WakeOnLanPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** An SSH host that can send the packet from inside the target's LAN. */
export interface WakeRelayChoice {
  id: string;
  label: string;
  detail: string;
}

/**
 * 「网络唤醒」 group for the host editor (RDP, VNC, SSH, RustDesk).
 * Owns its draft; the parent receives the serialized config on every change.
 */
@Component
export struct WakeOnLanEditor {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  /** Serialized config when the editor opens. */
  @Prop initialValue: string = '';
  @Prop relayHosts: WakeRelayChoice[] = [];
  /** True when the parent can look the MAC up on the LAN (RustDesk discovery). */
  @Prop canDetectMac: boolean = false;
  onChange: (serialized: string) => void = (_serialized: string): void => {};
  /** Returns a MAC or '' when nothing was found. */
  onDetectMac: () => Promise<string> = (): Promise<string> => Promise.resolve('');

  @State private wakeOn: boolean = false;
  @State private mac: string = '';
  @State private broadcast: string = '';
  @State private portText: string = '';
  @State private relayHostId: string = '';
  @State private relayCommand: string = '';
  @State private forceSshRelay: boolean = false;
  @State private showHelp: boolean = false;
  @State private showAdvanced: boolean = false;
  @State private detecting: boolean = false;
  @State private macSourceText: string = '';
  private base: HostWakeConfig = parseHostWakeConfig('');

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  aboutToAppear(): void {
    this.base = parseHostWakeConfig(this.initialValue);
    this.wakeOn = this.base.enabled;
    this.mac = this.base.mac;
    this.broadcast = this.base.broadcast;
    this.portText = this.base.port === WAKE_DEFAULT_PORT ? '' : this.base.port.toString();
    this.relayHostId = this.base.relayHostId;
    this.relayCommand = this.base.relayCommand;
    this.forceSshRelay = this.base.forceSshRelay === true;
    this.showAdvanced = this.base.broadcast.length > 0 || this.base.port !== WAKE_DEFAULT_PORT ||
      this.base.relayHostId.length > 0;
    this.macSourceText = this.sourceText(this.base);
  }

  private sourceText(config: HostWakeConfig): string {
    if (config.mac.length === 0) { return ''; }
    if (config.macSource === 'rustdeskLan') {
      return t('nav_hosts.wol.mac_from_lan', undefined, '来自局域网发现', this.i18nRevision);
    }
    if (config.macSource === 'ssh') {
      return t('nav_hosts.wol.mac_from_ssh', undefined, '来自 SSH 主机', this.i18nRevision);
    }
    return '';
  }

  private macError(): string {
    if (!this.wakeOn || this.mac.trim().length === 0) { return ''; }
    return normalizeMacAddress(this.mac).length === 0 ?
      t('nav_hosts.wol.mac_invalid', undefined, 'MAC 地址格式不对，应为 12 位十六进制，例如 AA:BB:CC:DD:EE:FF', this.i18nRevision) : '';
  }

  private relayCommandError(): string {
    const text: string = this.relayCommand.trim();
    if (this.relayHostId.length === 0 || text.length === 0) { return ''; }
    return relayTemplateIsValid(text) ? '' :
      t('nav_hosts.wol.relay_command_invalid', undefined, '命令里需要包含 {mac}，且只能用字母、数字、空格和 -_./:=', this.i18nRevision);
  }

  private publish(macSource: string): void {
    const next: HostWakeConfig = cloneHostWakeConfig(this.base);
    next.enabled = this.wakeOn;
    const canonical: string = normalizeMacAddress(this.mac);
    next.mac = canonical.length > 0 ? canonical : this.mac.trim();
    if (macSource === 'manual' && next.mac !== this.base.mac) { next.macSource = 'manual'; }
    if (macSource === 'rustdeskLan') { next.macSource = 'rustdeskLan'; }
    next.broadcast = this.broadcast.trim();
    const port: number = Number.parseInt(this.portText.trim(), 10);
    next.port = Number.isInteger(port) && port >= 1 && port <= 65535 ? port : WAKE_DEFAULT_PORT;
    next.relayHostId = this.relayHostId;
    next.forceSshRelay = this.relayHostId.length > 0 && this.forceSshRelay ? true : undefined;
    next.relayCommand = this.relayHostId.length > 0 ? this.relayCommand.trim() : '';
    this.base = next;
    this.macSourceText = this.sourceText(next);
    this.onChange(serializeHostWakeConfig(next));
  }

  private async detect(): Promise<void> {
    if (this.detecting) { return; }
    this.detecting = true;
    let found: string = '';
    try {
      found = await this.onDetectMac();
    } catch (_err) {
      found = '';
    }
    this.detecting = false;
    const canonical: string = normalizeMacAddress(found);
    if (canonical.length === 0) {
      appToast(t('nav_hosts.wol.detect_none', undefined,
        '没有在当前局域网找到这台电脑。确认它已开机、RustDesk 已允许局域网发现，或手动填写 MAC', this.i18nRevision),
        AppToastKind.INFO);
      return;
    }
    this.mac = canonical;
    this.publish('rustdeskLan');
    appToast(t('nav_hosts.wol.detect_ok', undefined, '已填入 MAC 地址', this.i18nRevision), AppToastKind.SUCCESS);
  }

  @Builder private helpLine(title: string, body: string) {
    Column({ space: AppSpace.xxs }) {
      Text(title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
        .fontFamily(AppConfig.fontFamily).width('100%')
      Text(body).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .fontFamily(AppConfig.fontFamily).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private helpPanel() {
    Column({ space: AppSpace.md }) {
      this.helpLine(t('nav_hosts.wol.help_find_title', undefined, '查看 MAC 地址', this.i18nRevision),
        t('nav_hosts.wol.help_find_body', undefined,
          'Windows：在命令提示符运行 getmac /v，找有线网卡的「物理地址」。macOS：系统设置 → 网络 → 详细信息 → 硬件。Linux：运行 ip link', this.i18nRevision))
      this.helpLine(t('nav_hosts.wol.help_pc_title', undefined, '电脑端需要的设置', this.i18nRevision),
        t('nav_hosts.wol.help_pc_body', undefined,
          '在 BIOS/UEFI 打开 Wake on LAN；在设备管理器的网卡属性中勾选「允许此设备唤醒计算机」和「只允许幻数据包唤醒计算机」；要从关机唤醒时关闭 Windows「快速启动」。有线网络最可靠', this.i18nRevision))
      this.helpLine(t('nav_hosts.wol.help_network_title', undefined, '网络要求', this.i18nRevision),
        t('nav_hosts.wol.help_network_body', undefined,
          '这台设备需要和电脑在同一个局域网。不在同一网络时，可以在「高级」里选一台同网络、一直开着的 SSH 主机（NAS、路由器）代发', this.i18nRevision))
    }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
    .transition(TransitionEffect.OPACITY)
  }

  @Builder private relayRow(id: string, label: string, detail: string) {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xxs }) {
        Text(label).fontSize(AppType.callout.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        if (detail.length > 0) {
          Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.relayHostId === id) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([this.pal().primary])
      }
    }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.relayHostId === id ? this.pal().primarySoft : Color.Transparent)
    .accessibilityText(label)
    .accessibilitySelected(this.relayHostId === id)
    .onClick((): void => {
      this.relayHostId = id;
      if (id === '') { this.forceSshRelay = false; }
      this.publish('');
    })
  }

  @Builder private advancedPanel() {
    Column({ space: AppSpace.md }) {
      AppFormField({
        label: t('nav_hosts.wol.broadcast_label', undefined, '额外的广播地址', this.i18nRevision),
        value: this.broadcast,
        placeholder: t('nav_hosts.wol.broadcast_placeholder', undefined, '留空即自动，例如 192.168.1.255', this.i18nRevision),
        helper: t('nav_hosts.wol.broadcast_helper', undefined, '本机会自动发往整个局域网；只有路由器另行配置时才需要填写', this.i18nRevision),
        maxLength: 253,
        onChange: (value: string): void => { this.broadcast = value; this.publish(''); }
      })
      AppFormField({
        label: t('nav_hosts.wol.port_label', undefined, 'UDP 端口', this.i18nRevision),
        value: this.portText,
        placeholder: '9',
        inputType: InputType.Number,
        maxLength: 5,
        onChange: (value: string): void => { this.portText = value; this.publish(''); }
      })
      Column({ space: AppSpace.xs }) {
        Text(t('nav_hosts.wol.relay_title', undefined, 'SSH 代发', this.i18nRevision))
          .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
          .fontFamily(AppConfig.fontFamily).width('100%')
        this.relayRow('', t('nav_hosts.wol.relay_none', undefined, '只从这台设备发送', this.i18nRevision), '')
        ForEach(this.relayHosts, (choice: WakeRelayChoice): void => {
          this.relayRow(choice.id, t('nav_hosts.wol.relay_via', [{ key: 'name', value: choice.label }],
            '经「{name}」代发', this.i18nRevision), choice.detail)
        }, (choice: WakeRelayChoice): string => choice.id)
        if (this.relayHosts.length === 0) {
          Text(t('nav_hosts.wol.relay_empty', undefined, '添加一台与电脑同网络、一直开着的 SSH 主机（NAS、路由器、树莓派）后，可以经它代发唤醒包', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppConfig.fontFamily).width('100%')
            .padding({ left: AppSpace.lg, right: AppSpace.lg })
        }
      }.width('100%')
      if (this.relayHostId.length > 0) {
        AppSettingsSwitchRow({
          title: t('nav_hosts.wol.force_relay', undefined, '始终经 SSH 代发', this.i18nRevision),
          isOn: this.forceSshRelay,
          onChange: (value: boolean): void => { this.forceSshRelay = value; this.publish(''); }
        })
        AppFormField({
          label: t('nav_hosts.wol.relay_command_label', undefined, '代发命令', this.i18nRevision),
          value: this.relayCommand,
          placeholder: t('nav_hosts.wol.relay_command_placeholder', undefined, '留空即自动检测 etherwake / wakeonlan', this.i18nRevision),
          helper: t('nav_hosts.wol.relay_command_helper', undefined, '{mac} 会替换为 MAC 地址，例如 etherwake -i br-lan {mac}', this.i18nRevision),
          error: this.relayCommandError(),
          maxLength: 200,
          onChange: (value: string): void => { this.relayCommand = value; this.publish(''); }
        })
      }
    }.width('100%').transition(TransitionEffect.OPACITY)
  }

  build() {
    Column({ space: AppSpace.md }) {
      Column() {
        AppSettingsSwitchRow({
          title: t('nav_hosts.hostlistpage.4ea3ee', undefined, '网络唤醒', this.i18nRevision),
          detail: t('nav_hosts.wol.switch_detail', undefined, '电脑睡眠或关机时，可以从这里把它唤醒', this.i18nRevision),
          isOn: this.wakeOn,
          onChange: (on: boolean): void => {
            this.wakeOn = on;
            if (on && this.mac.trim().length === 0) { this.showHelp = true; }
            this.publish('');
          }
        })
      }.width('100%').borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)

      if (this.wakeOn) {
        Column({ space: AppSpace.md }) {
          AppFormField({
            label: t('nav_hosts.wol.mac_label', undefined, 'MAC 地址', this.i18nRevision),
            value: this.mac,
            placeholder: 'AA:BB:CC:DD:EE:FF',
            helper: this.macSourceText,
            error: this.macError(),
            maxLength: 32,
            onChange: (value: string): void => { this.mac = value; this.publish('manual'); }
          })
          Row({ space: AppSpace.sm }) {
            if (this.canDetectMac) {
              AppButton({
                label: t('nav_hosts.wol.detect', undefined, '自动获取', this.i18nRevision),
                kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, loading: this.detecting,
                symbol: $r('sys.symbol.magnifyingglass'),
                onTap: (): void => { this.detect(); }
              })
            }
            AppButton({
              label: this.showHelp ? t('nav_hosts.wol.help_hide', undefined, '收起说明', this.i18nRevision) :
                t('nav_hosts.wol.help_show', undefined, '如何设置', this.i18nRevision),
              kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.showHelp = !this.showHelp; }
            })
            Blank()
            AppButton({
              label: this.showAdvanced ? t('nav_hosts.wol.advanced_hide', undefined, '收起高级', this.i18nRevision) :
                t('nav_hosts.wol.advanced_show', undefined, '高级', this.i18nRevision),
              kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.showAdvanced = !this.showAdvanced; }
            })
          }.width('100%')
          if (this.showHelp) {
            this.helpPanel()
          }
          if (this.showAdvanced) {
            this.advancedPanel()
          }
        }.width('100%').transition(TransitionEffect.OPACITY)
      }
    }.width('100%').margin({ bottom: AppSpace.md })
  }
}
