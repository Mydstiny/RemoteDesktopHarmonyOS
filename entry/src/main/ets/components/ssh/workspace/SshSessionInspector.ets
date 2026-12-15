import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../../common/AppTokens';
import { defaultSshChrome, SshChromeTokens } from '../../../services/ssh/workspace/SshChromePolicy';
import { SshTerminalTabState } from '../../../services/SshTerminalTabStore';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/** Object arguments, so ArkUI passes them by reference and the rows follow the session. */
interface InspectorDetailArgs {
  label: string;
  value: string;
}

interface InspectorActionArgs {
  key: string;
  icon: Resource;
  label: string;
  detail: string;
  enabled: boolean;
  action: () => void;
}

/**
 * Read-only context for the active workspace session. The page keeps ownership
 * of native sessions and emits the small set of semantic actions below.
 */
@Component
export struct SshSessionInspector {
  @Prop chrome: SshChromeTokens = defaultSshChrome();
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop title: string = t('ssh.sshbroadcastsheet.01ce93', undefined, 'SSH 会话');
  @Prop address: string = '';
  @Prop state: SshTerminalTabState = 'disconnected';
  @Prop latencyMs: number = -1;
  @Prop paneLabel: string = t('ssh.sshsessioninspector.bb6f43', undefined, '未分配分屏');
  @Prop profileLabel: string = t('ssh.sshsessioninspector.888c69', undefined, '默认终端配置');
  @Prop gridLabel: string = '--';
  @Prop pinned: boolean = false;
  @Prop actionEnabled: boolean = false;
  @Prop profileEnabled: boolean = false;
  @Prop transferAttentionCount: number = 0;
  @Prop forwardingCount: number = 0;
  onClose: () => void = (): void => {};
  onTogglePin: () => void = (): void => {};
  onOpenProfile: () => void = (): void => {};
  onOpenSftp: () => void = (): void => {};
  onOpenForwarding: () => void = (): void => {};

  private stateLabel(): string {
    if (this.state === 'connecting') { return t('ssh.sshbrowsertabstrip.699ade', undefined, '连接中', this.i18nRevision); }
    if (this.state === 'reconnecting') { return t('ssh.sshbrowsertabstrip.d6426a', undefined, '恢复中', this.i18nRevision); }
    if (this.state === 'connected') { return t('ssh.sshbrowsertabstrip.65fe35', undefined, '已连接', this.i18nRevision); }
    if (this.state === 'error') { return t('ssh.sshsessioninspector.921c6e', undefined, '连接错误', this.i18nRevision); }
    return t('ssh.sshbrowsertabstrip.f2f3e9', undefined, '未连接', this.i18nRevision);
  }

  @State private hovered: string = '';

  private stateColor(): string {
    if (this.state === 'connected') { return this.chrome.success; }
    if (this.state === 'connecting' || this.state === 'reconnecting') { return this.chrome.warning; }
    if (this.state === 'error') { return this.chrome.danger; }
    return this.chrome.text3;
  }

  private latencyLabel(): string {
    return this.state === 'connected' && this.latencyMs >= 0 ?
      this.latencyMs.toString() + ' ms' : '-- ms';
  }

  @Builder
  private DetailRow(args: InspectorDetailArgs) {
    Row({ space: AppSpace.lg }) {
      Text(args.label).fontSize(AppType.footnote.size).fontColor(this.chrome.text3).maxLines(1)
      Text(args.value).fontSize(AppType.footnote.size).fontColor(this.chrome.text)
        .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.End)
    }
    .width('100%').constraintSize({ minHeight: AppSize.controlMd })
  }

  @Builder
  private ActionRow(args: InspectorActionArgs) {
    Row({ space: AppSpace.lg }) {
      SymbolGlyph(args.icon).fontSize(AppSize.iconMd).width(AppSize.iconLg)
        .fontColor([args.enabled ? this.chrome.accent : this.chrome.text3]).accessibilityLevel('no')
      Column({ space: AppSpace.xxs }) {
        Text(args.label).fontSize(AppType.body.size).fontColor(args.enabled ? this.chrome.text : this.chrome.text3)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(args.detail).fontSize(AppType.caption.size).fontColor(this.chrome.text3).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs).fontColor([this.chrome.text3])
        .accessibilityLevel('no')
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
    .backgroundColor(this.hovered === args.key && args.enabled ? this.chrome.hover : Color.Transparent)
    .stateStyles({ pressed: { .backgroundColor(this.chrome.pressed) } })
    .opacity(args.enabled ? 1 : 0.5)
    .enabled(args.enabled)
    .focusable(false)
    .onHover((hover: boolean): void => {
      if (hover) { this.hovered = args.key; } else if (this.hovered === args.key) { this.hovered = ''; }
    })
    .onClick((): void => { args.action(); })
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(args.label + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + args.detail)
  }

  @Builder
  private Caption(text: string) {
    Text(text).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.chrome.text3)
      .width('100%').padding({ left: AppSpace.xs })
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(t('ssh.sshsessioninspector.5446ba', undefined, '会话详情', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.chrome.text3)
          Text(this.title)
            .fontSize(AppType.body.size).fontWeight(FontWeight.Medium).fontColor(this.chrome.text)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(AppSize.iconSm).fontColor([this.chrome.text2])
        }
        .type(ButtonType.Circle).width(AppSize.controlMd).height(AppSize.controlMd).padding(0)
        .backgroundColor(this.hovered === 'close' ? this.chrome.hover : Color.Transparent)
        .focusable(false)
        .onHover((hover: boolean): void => { this.hovered = hover ? 'close' : ''; })
        .onClick((): void => { this.onClose(); })
        .accessibilityText(t('ssh.sshsessioninspector.ee6de3', undefined, '关闭会话详情', this.i18nRevision))
      }
      .width('100%').height(58).padding({ left: 13, right: 8 })

      Divider().strokeWidth(0.5).color(this.chrome.divider).width('100%')

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Column().width(8).height(8).borderRadius(4).backgroundColor(this.stateColor())
              Text(this.stateLabel())
                .fontSize(AppType.footnote.size).fontWeight(FontWeight.Medium).fontColor(this.chrome.text)
              Text(this.latencyLabel())
                .fontSize(AppType.caption.size).fontColor(this.chrome.text2)
                .layoutWeight(1).textAlign(TextAlign.End)
            }.width('100%')
            Text(this.address.length > 0 ? this.address : t('ssh.sshsessioninspector.94aafb', undefined, '没有主机地址', this.i18nRevision))
              .fontSize(AppType.caption.size).fontColor(this.chrome.text2).fontFamily('monospace')
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 12, bottom: 12 })
          .borderRadius(AppRadius.lg)
          .backgroundColor(this.chrome.chip)
          .border({ width: 0.5, color: this.chrome.divider })

          Column() {
            this.Caption(t('ssh.sshsessioninspector.a1ff8d', undefined, '工作区', this.i18nRevision))
            this.DetailRow({ label: t('ssh.sshsessioninspector.88c344', undefined, '位置', this.i18nRevision), value: this.paneLabel })
            this.DetailRow({ label: t('ssh.sshsessioninspector.ae0a7a', undefined, '标签', this.i18nRevision), value: this.pinned ? t('ssh.sshbrowsertabstrip.6301fb', undefined, '已固定', this.i18nRevision) : t('ssh.sshsessioninspector.c15d13', undefined, '普通标签', this.i18nRevision) })
            this.DetailRow({ label: t('ssh.sshskinsettingspanel.7f55a2', undefined, '终端', this.i18nRevision), value: this.gridLabel })
            this.DetailRow({ label: t('ssh.sshsessioninspector.09b58a', undefined, '外观', this.i18nRevision), value: this.profileLabel })
          }
          .width('100%').alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            this.Caption(t('ssh.sshsessioninspector.c94558', undefined, '会话操作', this.i18nRevision))
            Column() {
              this.ActionRow({ key: 'pin', icon: this.pinned ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'),
                label: this.pinned ? t('ssh.sshsessioninspector.9b21bc', undefined, '取消固定标签', this.i18nRevision) : t('ssh.sshbrowsertabstrip.1ea553', undefined, '固定标签', this.i18nRevision),
                detail: this.pinned ? t('ssh.sshsessioninspector.1848d0', undefined, '恢复普通标签排序', this.i18nRevision) : t('ssh.sshsessioninspector.0556fb', undefined, '在工作区中保留此标签', this.i18nRevision),
                enabled: this.title.length > 0, action: (): void => { this.onTogglePin(); } })
              Divider().strokeWidth(AppStroke.hairline).color(this.chrome.divider)
              this.ActionRow({ key: 'profile', icon: $r('sys.symbol.gearshape_fill'),
                label: t('ssh.sshsessioninspector.bff59c', undefined, '终端外观', this.i18nRevision),
                detail: t('ssh.sshsessioninspector.cff455', undefined, '字体、配色与光标', this.i18nRevision),
                enabled: this.profileEnabled, action: (): void => { this.onOpenProfile(); } })
              Divider().strokeWidth(AppStroke.hairline).color(this.chrome.divider)
              this.ActionRow({ key: 'sftp', icon: $r('sys.symbol.folder'),
                label: t('ssh.sshsessioninspector.d2f017', undefined, 'SFTP 文件', this.i18nRevision),
                detail: this.transferAttentionCount > 0 ?
                  this.transferAttentionCount.toString() + t('ssh.sshsessioninspector.8e97e9', undefined, ' 个传输任务需要处理', this.i18nRevision) : t('ssh.sshsessioninspector.5b6233', undefined, '浏览与传输远端文件', this.i18nRevision),
                enabled: this.actionEnabled, action: (): void => { this.onOpenSftp(); } })
              Divider().strokeWidth(AppStroke.hairline).color(this.chrome.divider)
              this.ActionRow({ key: 'forward', icon: $r('sys.symbol.link'),
                label: t('ssh.sshsessioninspector.14c34b', undefined, '端口转发', this.i18nRevision),
                detail: this.forwardingCount > 0 ?
                  this.forwardingCount.toString() + t('ssh.sshsessioninspector.8697ed', undefined, ' 条转发正在监听', this.i18nRevision) : t('ssh.sshsessioninspector.ddaa2c', undefined, '管理端口转发规则', this.i18nRevision),
                enabled: this.actionEnabled, action: (): void => { this.onOpenForwarding(); } })
            }
            .width('100%').borderRadius(AppRadius.lg).clip(true).backgroundColor(this.chrome.chip)
          }
          .width('100%').alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 14, bottom: 16 })
      }
      .width('100%').layoutWeight(1)
      // A Scroll centres content shorter than itself: the details start at the top, under the title.
      .align(Alignment.Top)
      .scrollable(ScrollDirection.Vertical).scrollBar(BarState.Auto)
    }
    .width('100%').height('100%')
    .backgroundColor(this.chrome.bar)
    .border({ width: { left: 0.5 }, color: this.chrome.divider })
    .id('ssh-workspace-focus-inspector')
    .focusable(true)
    .focusOnTouch(false)
  }
}
