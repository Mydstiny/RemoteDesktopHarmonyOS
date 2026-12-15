import { AppMotion } from '../../../common/Theme';
import { AppRadius, AppType } from '../../../common/AppTokens';
import { defaultSshChrome, SshChromeTokens } from '../../../services/ssh/workspace/SshChromePolicy';
import { RemoteSessionInputOwner, withRemoteInputDialog } from '../../../services/RemoteSessionInputOwner';
import {
  sshTerminalTabChromeRenderKey,
  SshTerminalTabView
} from '../../../services/SshTerminalTabStore';
import {
  SSH_TAB_STRIP_HEIGHT_VP,
  sshTabWidthVp
} from '../../../services/ssh/workspace/SshTabChromePolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';
import { SSH_TIP_TIMING } from '../SshSheetParts';

/** Browser-style SSH tab chrome; global actions live in the page-level text menu. */
@Component
export struct SshBrowserTabStrip {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @Prop tabs: Array<SshTerminalTabView> = [];
  @Prop compact: boolean = false;
  @Prop terminalTabsActive: boolean = true;
  @Prop sftpTabVisible: boolean = false;
  @Prop sftpTabActive: boolean = false;
  @Prop sftpTabTitle: string = 'SFTP';
  @Prop chrome: SshChromeTokens = defaultSshChrome();
  onActivate: (hostId: string) => void = (_hostId: string): void => {};
  onClose: (hostId: string) => void = (_hostId: string): void => {};
  onTogglePin: (hostId: string) => void = (_hostId: string): void => {};
  onMove: (hostId: string, delta: number) => void = (_hostId: string, _delta: number): void => {};
  onMoveBefore: (hostId: string, beforeHostId: string) => void =
    (_hostId: string, _beforeHostId: string): void => {};
  onRename: (hostId: string) => void = (_hostId: string): void => {};
  onCloseOthers: (hostId: string) => void = (_hostId: string): void => {};
  onCloseRight: (hostId: string) => void = (_hostId: string): void => {};
  onActivateSftp: () => void = (): void => {};
  onCloseSftp: () => void = (): void => {};

  @State hoveredTabId: string = '';
  @State hoveredCloseId: string = '';
  @State sftpTabHovered: boolean = false;
  @State draggingTabId: string = '';
  /** The tab whose menu is open: its tip stays away so it does not cover the menu. */
  @State menuTabId: string = '';

  private tabTitle(tab: SshTerminalTabView): string {
    return tab.label.length > 0 ? tab.label : tab.address;
  }

  private tabPosition(tab: SshTerminalTabView): number {
    return this.tabs.findIndex((item: SshTerminalTabView): boolean => item.hostId === tab.hostId);
  }

  /** The whole name, where it goes and its state: a narrow tab cuts the name short. */
  private tabTip(tab: SshTerminalTabView): string {
    if (this.menuTabId === tab.hostId) { return ''; }
    const title: string = this.tabTitle(tab);
    const place: string = tab.address.length > 0 && tab.address !== title ? '\n' + tab.address : '';
    return title + place + '\n' + this.stateLabel(tab);
  }

  private stateLabel(tab: SshTerminalTabView): string {
    if (tab.state === 'disconnected') { return t('ssh.sshbrowsertabstrip.f2f3e9', undefined, '未连接', this.i18nRevision); }
    if (tab.state === 'connecting') { return t('ssh.sshbrowsertabstrip.699ade', undefined, '连接中', this.i18nRevision); }
    if (tab.state === 'reconnecting') { return t('ssh.sshbrowsertabstrip.d6426a', undefined, '恢复中', this.i18nRevision); }
    if (tab.state === 'error') { return t('ssh.sshbrowsertabstrip.b859c7', undefined, '错误', this.i18nRevision); }
    return t('ssh.sshbrowsertabstrip.65fe35', undefined, '已连接', this.i18nRevision);
  }

  private tabBackground(tab: SshTerminalTabView): string {
    if (this.terminalTabActive(tab)) { return this.chrome.raised; }
    return this.hoveredTabId === tab.tabId ? this.chrome.hover : 'rgba(0,0,0,0)';
  }

  private terminalTabActive(tab: SshTerminalTabView): boolean {
    return this.terminalTabsActive && tab.active;
  }

  private statusColor(tab: SshTerminalTabView): string {
    if (tab.state === 'disconnected') { return this.chrome.text3; }
    if (tab.state === 'error') { return this.chrome.danger; }
    if (tab.state === 'connecting' || tab.state === 'reconnecting') { return this.chrome.warning; }
    return this.chrome.success;
  }

  private closeButtonBackground(tabId: string): string {
    return this.hoveredCloseId === tabId ? this.chrome.pressed : 'transparent';
  }

  private closeButtonOpacity(tab: SshTerminalTabView): number {
    return this.terminalTabActive(tab) || this.hoveredTabId === tab.tabId ? 0.86 : 0.42;
  }

  private sftpTabBackground(): string {
    if (this.sftpTabActive) { return this.chrome.raised; }
    return this.sftpTabHovered ? this.chrome.hover : 'rgba(0,0,0,0)';
  }

  @Builder
  private TabMenu(tab: SshTerminalTabView) {
    Menu() {
      MenuItem({ content: tab.pinned ? t('ssh.sshbrowsertabstrip.09250f', undefined, '取消固定', this.i18nRevision) : t('ssh.sshbrowsertabstrip.1ea553', undefined, '固定标签', this.i18nRevision) })
        .onClick((): void => { this.onTogglePin(tab.hostId); })
      MenuItem({ content: t('ssh.sshbrowsertabstrip.658a27', undefined, '向左移动', this.i18nRevision) })
        .enabled(this.tabPosition(tab) > 0)
        .onClick((): void => { this.onMove(tab.hostId, -1); })
      MenuItem({ content: t('ssh.sshbrowsertabstrip.162e9a', undefined, '向右移动', this.i18nRevision) })
        .enabled(this.tabPosition(tab) >= 0 && this.tabPosition(tab) < this.tabs.length - 1)
        .onClick((): void => { this.onMove(tab.hostId, 1); })
      MenuItem({ content: t('ssh.sshbrowsertabstrip.c4fd81', undefined, '重命名显示标题', this.i18nRevision) })
        .onClick((): void => { this.onRename(tab.hostId); })
      MenuItem({ content: t('ssh.sshbrowsertabstrip.d941c3', undefined, '关闭其他标签', this.i18nRevision) })
        .enabled(this.tabs.length > 1)
        .onClick((): void => { this.onCloseOthers(tab.hostId); })
      MenuItem({ content: t('ssh.sshbrowsertabstrip.dddbe3', undefined, '关闭右侧标签', this.i18nRevision) })
        .enabled(this.tabPosition(tab) >= 0 && this.tabPosition(tab) < this.tabs.length - 1)
        .onClick((): void => { this.onCloseRight(tab.hostId); })
      MenuItem({ content: t('ssh.sshbrowsertabstrip.ac7f6d', undefined, '断开并关闭', this.i18nRevision) })
        .onClick((): void => { this.onClose(tab.hostId); })
    }
  }

  @Builder
  private TabBody(tab: SshTerminalTabView) {
    Row({ space: 7 }) {
      Column()
        .width(6).height(6).borderRadius(3)
        .backgroundColor(this.statusColor(tab))
      if (tab.pinned) {
        SymbolGlyph($r('sys.symbol.pin_fill'))
          .fontSize(11)
          .fontColor([this.chrome.accent])
          .accessibilityText(t('ssh.sshbrowsertabstrip.6301fb', undefined, '已固定', this.i18nRevision))
      }
      Text(this.tabTitle(tab))
        .fontSize(AppType.footnote.size).maxFontScale(AppType.denseMaxFontScale)
        .fontWeight(this.terminalTabActive(tab) ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.terminalTabActive(tab) ? this.chrome.text : this.chrome.text2)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Button() {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(11)
          .fontColor([this.chrome.text2])
      }
        .width(this.compact ? 40 : 32).height(40).padding(0)
        .opacity(this.closeButtonOpacity(tab))
        .borderRadius(AppRadius.sm).backgroundColor(this.closeButtonBackground(tab.tabId))
        .onHover((hover: boolean): void => { this.hoveredCloseId = hover ? tab.tabId : ''; })
        .bindTips(t('ssh.sshbrowsertabstrip.ac7f6d', undefined, '断开并关闭', this.i18nRevision), SSH_TIP_TIMING)
        .onClick((): void => { this.onClose(tab.hostId); })
        .accessibilityText(t('ssh.sshbrowsertabstrip.def05d', undefined, '断开并关闭 ', this.i18nRevision) + this.tabTitle(tab))
    }
    .width('100%').height(40)
    .padding({ left: 11, right: 5 })
    .onClick((): void => { this.onActivate(tab.hostId); })
    .bindContextMenu(this.TabMenu(tab), ResponseType.LongPress, { onWillAppear: (): void => { this.menuTabId = tab.hostId; this.sessionInputOwner.appeared('SshBrowserTabStrip:ContextMenu:long-press' + ':' + tab.hostId); }, onDisappear: (): void => { this.menuTabId = ''; this.sessionInputOwner.disappeared('SshBrowserTabStrip:ContextMenu:long-press' + ':' + tab.hostId); } })
  }

  @Builder
  private Tab(tab: SshTerminalTabView) {
    Column() {
      this.TabBody(tab)
      Column()
        .width(this.terminalTabActive(tab) ? 28 : 0).height(2)
        .borderRadius(1)
        .animation(AppMotion.ease(AppMotion.quick))
        .backgroundColor(this.terminalTabActive(tab) ? this.chrome.accent : 'transparent')
    }
    .width(sshTabWidthVp(this.compact, tab.pinned))
    .height(44)
    .borderRadius(AppRadius.md)
    .backgroundColor(this.tabBackground(tab))
    .onHover((hover: boolean): void => { this.hoveredTabId = hover ? tab.tabId : ''; })
    .bindTips(this.tabTip(tab), SSH_TIP_TIMING)
    .onDragStart((_event: DragEvent): DragItemInfo => {
      this.draggingTabId = tab.hostId;
      return { extraInfo: tab.hostId };
    })
    .onDrop((_event: DragEvent): void => {
      const dragging: string = this.draggingTabId;
      this.draggingTabId = '';
      if (dragging.length > 0 && dragging !== tab.hostId) {
        this.onMoveBefore(dragging, tab.hostId);
      }
    })
    .onDragEnd((_event: DragEvent): void => { this.draggingTabId = ''; })
    .bindContextMenu(this.TabMenu(tab), ResponseType.RightClick, { onWillAppear: (): void => { this.menuTabId = tab.hostId; this.sessionInputOwner.appeared('SshBrowserTabStrip:ContextMenu:right-click' + ':' + tab.hostId); }, onDisappear: (): void => { this.menuTabId = ''; this.sessionInputOwner.disappeared('SshBrowserTabStrip:ContextMenu:right-click' + ':' + tab.hostId); } })
    .accessibilityText(this.tabTitle(tab) + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.stateLabel(tab) +
      (this.terminalTabActive(tab) ? t('ssh.sshbrowsertabstrip.a5637b', undefined, '，当前标签', this.i18nRevision) : '') + (tab.pinned ? t('ssh.sshbrowsertabstrip.7b3420', undefined, '，已固定', this.i18nRevision) : ''))
  }

  @Builder
  private SftpTab() {
    Column() {
      Row({ space: 7 }) {
        SymbolGlyph($r('sys.symbol.folder_fill'))
          .fontSize(14)
          .fontColor([this.sftpTabActive ? this.chrome.accent : this.chrome.text2])
        Text(this.sftpTabTitle)
          .fontSize(AppType.footnote.size).maxFontScale(AppType.denseMaxFontScale)
          .fontWeight(this.sftpTabActive ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.sftpTabActive ? this.chrome.text : this.chrome.text2)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button() {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(11)
            .fontColor([this.chrome.text2])
        }
          .width(this.compact ? 40 : 32).height(40).padding(0)
          .opacity(this.sftpTabActive || this.sftpTabHovered ? 0.86 : 0.42)
          .borderRadius(AppRadius.sm).backgroundColor(this.closeButtonBackground('__sftp__'))
          .onHover((hover: boolean): void => { this.hoveredCloseId = hover ? '__sftp__' : ''; })
          .onClick((): void => { this.onCloseSftp(); })
          .accessibilityText(t('ssh.sshbrowsertabstrip.d4197b', undefined, '关闭 SFTP 工作台标签', this.i18nRevision))
      }
      .width('100%').height(40)
      .padding({ left: 11, right: 5 })
      Column()
        .width('100%').height(2)
        .borderRadius(1)
        .backgroundColor(this.sftpTabActive ? this.chrome.accent : 'transparent')
    }
    .width(sshTabWidthVp(this.compact, false))
    .height(44)
    .borderRadius(AppRadius.md)
    .backgroundColor(this.sftpTabBackground())
    .onHover((hover: boolean): void => { this.sftpTabHovered = hover; })
    .onClick((): void => { this.onActivateSftp(); })
    .accessibilityText(t('ssh.sshbrowsertabstrip.97912b', undefined, 'SFTP 文件工作台', this.i18nRevision) + (this.sftpTabActive ? t('ssh.sshbrowsertabstrip.a5637b', undefined, '，当前标签', this.i18nRevision) : ''))
  }

  build() {
    Row() {
      Scroll() {
        Row({ space: 3 }) {
          ForEach(this.tabs, (tab: SshTerminalTabView): void => {
            this.Tab(tab)
          }, (tab: SshTerminalTabView): string => sshTerminalTabChromeRenderKey(tab))
          if (this.sftpTabVisible) {
            this.SftpTab()
          }
        }.height(48).padding({ left: 2, right: 2 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      // Tabs start at the left edge like a browser; a Scroll centers short content by default.
      .align(Alignment.Start)
      .layoutWeight(1).height(48)
    }
    .width('100%').height(SSH_TAB_STRIP_HEIGHT_VP)
    .padding({ left: 6, right: 6 })
  }
}
