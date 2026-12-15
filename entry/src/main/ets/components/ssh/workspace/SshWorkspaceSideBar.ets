import { AppRadius, AppSize, AppType } from '../../../common/AppTokens';
import { defaultSshChrome, SshChromeTokens } from '../../../services/ssh/workspace/SshChromePolicy';
import {
  sshTerminalTabChromeRenderKey,
  SshTerminalTabView
} from '../../../services/SshTerminalTabStore';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';
import { sshShortcutPrimaryLabel } from '../../../services/ssh/shortcut/SshShortcutPolicy';
import { SshShortcutStore } from '../../../services/ssh/shortcut/SshShortcutStore';
import { SSH_TIP_TIMING } from '../SshSheetParts';

/**
 * Wide-screen workspace navigation. Session ownership remains in the existing
 * tab/session stores; this component only emits semantic navigation actions.
 */
@Component
export struct SshWorkspaceSideBar {
  @Prop chrome: SshChromeTokens = defaultSshChrome();
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop workspaceName: string = t('ssh.sshworkspacesidebar.84d0bd', undefined, 'SSH 工作区');
  @Prop tabs: Array<SshTerminalTabView> = [];
  @Prop compact: boolean = false;
  @Prop disconnectedCount: number = 0;
  @State hoveredTabId: string = '';
  @State hoveredAction: string = '';
  onActivateTab: (tabId: string) => void = (_tabId: string): void => {};
  onNewSession: () => void = (): void => {};
  onOpenPalette: () => void = (): void => {};
  onOpenTransfers: () => void = (): void => {};
  onCollapse: () => void = (): void => {};

  private tabTitle(tab: SshTerminalTabView): string {
    const label: string = tab.label.trim();
    if (label.length > 0) { return label; }
    const address: string = tab.address.trim();
    return address.length > 0 ? address : t('ssh.sshbroadcastsheet.01ce93', undefined, 'SSH 会话', this.i18nRevision);
  }

  private tabInitial(tab: SshTerminalTabView): string {
    const title: string = this.tabTitle(tab);
    return title.length > 0 ? title.substring(0, 1).toUpperCase() : 'S';
  }

  private tabStateLabel(tab: SshTerminalTabView): string {
    if (tab.state === 'disconnected') { return t('ssh.sshbrowsertabstrip.f2f3e9', undefined, '未连接', this.i18nRevision); }
    if (tab.state === 'connecting') { return t('ssh.sshbrowsertabstrip.699ade', undefined, '连接中', this.i18nRevision); }
    if (tab.state === 'reconnecting') { return t('ssh.sshbrowsertabstrip.d6426a', undefined, '恢复中', this.i18nRevision); }
    if (tab.state === 'error') { return t('ssh.sshbrowsertabstrip.b859c7', undefined, '错误', this.i18nRevision); }
    return t('ssh.sshbrowsertabstrip.65fe35', undefined, '已连接', this.i18nRevision);
  }

  private tabStateColor(tab: SshTerminalTabView): string {
    if (tab.state === 'error') { return this.chrome.danger; }
    if (tab.state === 'connecting' || tab.state === 'reconnecting') { return this.chrome.warning; }
    if (tab.state === 'disconnected') { return this.chrome.text3; }
    return this.chrome.success;
  }

  private tabBackground(tab: SshTerminalTabView): string {
    if (tab.active) { return this.chrome.selected; }
    if (this.hoveredTabId === tab.tabId) { return this.chrome.chip; }
    return 'rgba(0,0,0,0)';
  }

  /** A label and the key that does the same, for a pointer tip. */
  private tip(label: string, actionId: string): string {
    const hint: string = sshShortcutPrimaryLabel(SshShortcutStore.getInstance().bindings(), actionId);
    return hint.length > 0 ? label + '  ' + hint : label;
  }

  @Builder
  private SessionRow(tab: SshTerminalTabView) {
    if (this.compact) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Text(this.tabInitial(tab))
          .fontSize(AppType.body.size)
          .fontWeight(tab.active ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(tab.active ? this.chrome.text : this.chrome.text2)
          .textAlign(TextAlign.Center)
          .width(42)
          .height(42)
          .borderRadius(AppRadius.lg)
          .backgroundColor(this.tabBackground(tab))
          .border({ width: tab.active ? 1 : 0.5,
            color: tab.active ? this.chrome.selected : this.chrome.chip })
        Column()
          .width(8).height(8).borderRadius(4)
          .backgroundColor(this.tabStateColor(tab))
          .margin({ right: 1, bottom: 1 })
      }
      .width(48).height(48)
      .onClick((): void => { this.onActivateTab(tab.tabId); })
      .onHover((hover: boolean): void => { this.hoveredTabId = hover ? tab.tabId : ''; })
      // The rail shows only an initial: the tip names the session.
      .bindTips(this.tabTitle(tab) + '\n' + this.tabStateLabel(tab), SSH_TIP_TIMING)
      .accessibilityText(this.tabTitle(tab) + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.tabStateLabel(tab) +
        (tab.active ? t('ssh.sshworkspacesidebar.a338e8', undefined, '，当前会话', this.i18nRevision) : ''))
    } else {
      Row({ space: 9 }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Text(this.tabInitial(tab))
            .fontSize(AppType.footnote.size)
            .fontWeight(FontWeight.Medium)
            .fontColor(tab.active ? this.chrome.text : this.chrome.text2)
            .textAlign(TextAlign.Center)
            .width(34).height(34)
            .borderRadius(AppRadius.md)
            .backgroundColor(tab.active ? this.chrome.selected : this.chrome.chip)
          Column().width(7).height(7).borderRadius(4)
            .backgroundColor(this.tabStateColor(tab))
        }.width(36).height(36)
        Column({ space: 2 }) {
          Text(this.tabTitle(tab))
            .fontSize(AppType.caption.size)
            .fontWeight(tab.active ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(tab.active ? this.chrome.text : this.chrome.text)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.tabStateLabel(tab))
            .fontSize(AppType.caption.size)
            .fontColor(tab.state === 'error' ? this.chrome.danger : this.chrome.text3)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }
      .width('100%').height(52)
      .padding({ left: 9, right: 9 })
      .borderRadius(AppRadius.md)
      .backgroundColor(this.tabBackground(tab))
      .onClick((): void => { this.onActivateTab(tab.tabId); })
      .onHover((hover: boolean): void => { this.hoveredTabId = hover ? tab.tabId : ''; })
      .accessibilityText(this.tabTitle(tab) + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.tabStateLabel(tab) +
        (tab.active ? t('ssh.sshworkspacesidebar.a338e8', undefined, '，当前会话', this.i18nRevision) : ''))
    }
  }

  @Builder
  private ActionRow(icon: Resource, label: string, actionId: string, action: () => void) {
    if (this.compact) {
      Button() {
        SymbolGlyph(icon).fontSize(18).fontColor([this.chrome.text])
      }
      .width(48).height(48).padding(0)
      .borderRadius(AppRadius.lg)
      .backgroundColor(this.hoveredAction === actionId ? this.chrome.hover : this.chrome.chip)
      .onHover((hover: boolean): void => { this.hoveredAction = hover ? actionId : ''; })
      .bindTips(this.tip(label, actionId), SSH_TIP_TIMING)
      .onClick(action)
      .accessibilityText(label)
    } else {
      Row({ space: 10 }) {
        SymbolGlyph(icon).fontSize(17).fontColor([this.chrome.text])
        Text(label).fontSize(AppType.caption.size).fontColor(this.chrome.text).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%').height(AppSize.minTouchTarget)
      .padding({ left: 12, right: 10 })
      .borderRadius(AppRadius.md)
      .backgroundColor(this.hoveredAction === actionId ? this.chrome.hover : this.chrome.chip)
      .onHover((hover: boolean): void => { this.hoveredAction = hover ? actionId : ''; })
      .bindTips(this.tip(label, actionId), SSH_TIP_TIMING)
      .onClick(action)
      .accessibilityText(label)
    }
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        if (!this.compact) {
          Column({ space: 2 }) {
            Text(t('ssh.sshsessioninspector.a1ff8d', undefined, '工作区', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.chrome.text3)
            Text(this.workspaceName)
              .fontSize(AppType.body.size).fontWeight(FontWeight.Medium).fontColor(this.chrome.text)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        }
        // The rail is too narrow for a title beside the button, which sits in the middle there.
        Button() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(16).fontColor([this.chrome.text2])
        }
        .width(40).height(40).padding(0)
        .borderRadius(AppRadius.md).backgroundColor(this.chrome.chip)
        .onClick((): void => { this.onCollapse(); })
        .bindTips(this.tip(t('ssh.sshworkspacesidebar.17db4c', undefined, '收起工作区侧栏', this.i18nRevision), 'view.sidebar'),
          SSH_TIP_TIMING)
        .accessibilityText(t('ssh.sshworkspacesidebar.17db4c', undefined, '收起工作区侧栏', this.i18nRevision))
      }
      .width('100%').height(58)
      .padding({ left: this.compact ? 6 : 12, right: this.compact ? 6 : 8 })
      .justifyContent(this.compact ? FlexAlign.Center : FlexAlign.Start)

      Divider().strokeWidth(0.5).color(this.chrome.divider).width('100%')

      if (!this.compact) {
        Row() {
          Text(t('ssh.sshcommandpalette.836ffe', undefined, '会话', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.chrome.text3).layoutWeight(1)
          Text(this.tabs.length.toString())
            .fontSize(AppType.caption.size).fontColor(this.chrome.text3)
          if (this.disconnectedCount > 0) {
            Text(' · ' + this.disconnectedCount.toString() + t('ssh.sshworkspacesidebar.62d55e', undefined, ' 待恢复', this.i18nRevision))
              .fontSize(AppType.caption.size).fontColor(this.chrome.warning)
          }
        }.width('100%').height(34).padding({ left: 12, right: 12 })
      }

      Scroll() {
        Column({ space: this.compact ? 4 : 3 }) {
          ForEach(this.tabs, (tab: SshTerminalTabView): void => {
            this.SessionRow(tab)
          }, (tab: SshTerminalTabView): string => sshTerminalTabChromeRenderKey(tab))
        }
        .width('100%')
        .padding({ left: this.compact ? 6 : 7, right: this.compact ? 6 : 7,
          top: this.compact ? 8 : 2, bottom: 8 })
      }
      .width('100%').layoutWeight(1)
      // Sessions list from the top, as in any sidebar; a Scroll would centre a short list.
      .align(Alignment.Top)
      .scrollable(ScrollDirection.Vertical).scrollBar(BarState.Auto)

      Divider().strokeWidth(0.5).color(this.chrome.divider).width('100%')
      Column({ space: 5 }) {
        this.ActionRow($r('sys.symbol.plus'), t('ssh.sshworkspacesidebar.4d48ff', undefined, '新建 SSH 会话', this.i18nRevision),
          'tab.new', (): void => { this.onNewSession(); })
        this.ActionRow($r('sys.symbol.magnifyingglass'), t('ssh.sshworkspacesidebar.5c28d8', undefined, '命令面板', this.i18nRevision),
          'palette.open', (): void => { this.onOpenPalette(); })
        this.ActionRow($r('sys.symbol.folder'), t('ssh.sshworkspacesidebar.e6d13d', undefined, '传输中心', this.i18nRevision),
          'tools.transfers', (): void => { this.onOpenTransfers(); })
      }
      .width('100%')
      .padding({ left: this.compact ? 6 : 8, right: this.compact ? 6 : 8,
        top: 8, bottom: 10 })
    }
    .width('100%').height('100%')
    .backgroundColor(this.chrome.bar)
    .border({ width: { right: 0.5 }, color: this.chrome.divider })
    .id('ssh-workspace-focus-sidebar')
    .focusable(true)
    .focusOnTouch(false)
  }
}
