import { AppRadius, AppType } from '../../../common/AppTokens';
import { AppMotion } from '../../../common/Theme';
import { defaultSshChrome, SshChromeTokens } from '../../../services/ssh/workspace/SshChromePolicy';
import { RemoteSessionInputOwner } from '../../../services/RemoteSessionInputOwner';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';
import { sshShortcutPrimaryLabel } from '../../../services/ssh/shortcut/SshShortcutPolicy';
import { SshShortcutStore } from '../../../services/ssh/shortcut/SshShortcutStore';
import { SSH_TIP_TIMING } from '../SshSheetParts';
/** Lightweight semantic controls around one terminal pane. */
@Component
export struct SshWorkspacePaneChrome {
  @Prop chrome: SshChromeTokens = defaultSshChrome();
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @Prop title: string = '';
  @Prop status: string = '';
  @Prop active: boolean = false;
  @Prop focused: boolean = false;
  @Prop compact: boolean = false;
  @Prop canSplit: boolean = false;
  @Prop canMerge: boolean = false;
  @Prop canCycle: boolean = false;
  @Prop canAdjustRatio: boolean = false;
  /** Mouse and keyboard first (PC): a lower bar with smaller buttons. */
  @Prop dense: boolean = false;
  @State hoverTitle: boolean = false;
  @State hoverMore: boolean = false;
  private readonly actionMenuInstance: string = ':' + Date.now().toString(36) + ':' + Math.random().toString(36);
  private actionMenuIntentToken: number = 0;
  private syncActionMenuIntent(): void {
    if (this.actionMenuVisible && this.actionMenuIntentToken === 0) {
      this.actionMenuIntentToken = this.sessionInputOwner.acquire('pane-menu-intent');
    } else if (!this.actionMenuVisible) {
      this.sessionInputOwner.release(this.actionMenuIntentToken); this.actionMenuIntentToken = 0;
    }
  }
  @State @Watch('syncActionMenuIntent') actionMenuVisible: boolean = false;
  onActivate: () => void = (): void => {};
  onSplitHorizontal: () => void = (): void => {};
  onSplitVertical: () => void = (): void => {};
  onCycleTab: () => void = (): void => {};
  onToggleFocus: () => void = (): void => {};
  onMerge: () => void = (): void => {};
  onAdjustRatio: (delta: number) => void = (_delta: number): void => {};

  aboutToDisappear(): void {
    this.sessionInputOwner.visible('SshWorkspacePaneChrome:Popup:actionMenuVisible' + this.actionMenuInstance, false);
    this.sessionInputOwner.release(this.actionMenuIntentToken); this.actionMenuIntentToken = 0;
  }

  private showSplitActions(): boolean {
    return this.canSplit && !this.compact && !this.focused;
  }

  private showRatioActions(): boolean {
    return this.canAdjustRatio && !this.compact && !this.focused;
  }

  private hasPaneActions(): boolean {
    return this.canCycle || this.showSplitActions() || this.showRatioActions() ||
      this.canMerge || this.focused;
  }

  private barHeight(): number { return this.dense ? 36 : 48; }

  private hint(actionId: string): string {
    return sshShortcutPrimaryLabel(SshShortcutStore.getInstance().bindings(), actionId);
  }

  /** The bar's right-click menu: the same actions as ⋯, each with its shortcut. */
  @Builder
  private PaneContextMenu() {
    Menu() {
      if (this.canCycle) {
        MenuItem({ content: t('ssh.sshworkspacepanechrome.6485a2', undefined, '切换此分屏的标签', this.i18nRevision) })
          .onClick((): void => { this.onCycleTab(); })
      }
      if (this.showSplitActions()) {
        MenuItemGroup() {
          MenuItem({ content: t('ssh.sshworkspacepanechrome.9e5754', undefined, '左右分屏', this.i18nRevision),
            labelInfo: this.hint('pane.splitRight') })
            .onClick((): void => { this.onSplitHorizontal(); })
          MenuItem({ content: t('ssh.sshworkspacepanechrome.5bd371', undefined, '上下分屏', this.i18nRevision),
            labelInfo: this.hint('pane.splitDown') })
            .onClick((): void => { this.onSplitVertical(); })
        }
      }
      if (this.showRatioActions()) {
        MenuItemGroup() {
          MenuItem({ content: t('ssh.sshworkspacepanechrome.dac73b', undefined, '放大当前分屏', this.i18nRevision),
            labelInfo: this.hint('pane.grow') })
            .onClick((): void => { this.onAdjustRatio(0.05); })
          MenuItem({ content: t('ssh.sshworkspacepanechrome.abbb1a', undefined, '缩小当前分屏', this.i18nRevision),
            labelInfo: this.hint('pane.shrink') })
            .onClick((): void => { this.onAdjustRatio(-0.05); })
        }
      }
      if (this.canMerge || this.focused) {
        MenuItem({ content: this.focused ? t('ssh.sshworkspacepanechrome.64396d', undefined, '退出专注模式', this.i18nRevision) :
          t('ssh.sshworkspacepanechrome.654a94', undefined, '专注当前分屏', this.i18nRevision), labelInfo: this.hint('pane.maximize') })
          .onClick((): void => { this.onToggleFocus(); })
      }
      if (this.canMerge) {
        MenuItem({ content: t('ssh.sshworkspacepanechrome.b84b33', undefined, '合并并关闭当前分屏', this.i18nRevision) })
          .onClick((): void => { this.onMerge(); })
      }
    }
  }

  private runMenuAction(action: () => void): void {
    this.actionMenuVisible = false;
    action();
  }

  @Builder
  private MenuAction(label: string, description: string, danger: boolean,
    action: () => void) {
    Row() {
      Text(label)
        .fontSize(AppType.footnote.size)
        .fontWeight(FontWeight.Regular)
        .fontColor(danger ? this.chrome.danger : this.chrome.text)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(48)
    .padding({ left: 14, right: 14 })
    .borderRadius(AppRadius.sm)
    .onClick((): void => { this.runMenuAction(action); })
    .accessibilityText(description)
  }

  @Builder
  private RatioActions() {
    Row({ space: 2 }) {
      Text(t('ssh.sshworkspacepanechrome.b88def', undefined, '调整分屏比例', this.i18nRevision))
        .fontSize(AppType.footnote.size)
        .fontColor(this.chrome.text)
        .layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button('−')
        .width(48).height(48).padding(0)
        .fontSize(17).fontColor(this.chrome.text)
        .borderRadius(AppRadius.sm).backgroundColor(this.chrome.chip)
        .onClick((): void => {
          this.runMenuAction((): void => { this.onAdjustRatio(-0.05); });
        })
        .accessibilityText(t('ssh.sshworkspacepanechrome.abbb1a', undefined, '缩小当前分屏', this.i18nRevision))
      Button('＋')
        .width(48).height(48).padding(0)
        .fontSize(17).fontColor(this.chrome.text)
        .borderRadius(AppRadius.sm).backgroundColor(this.chrome.chip)
        .onClick((): void => {
          this.runMenuAction((): void => { this.onAdjustRatio(0.05); });
        })
        .accessibilityText(t('ssh.sshworkspacepanechrome.dac73b', undefined, '放大当前分屏', this.i18nRevision))
    }
    .width('100%')
    .height(48)
    .padding({ left: 14, right: 4 })
  }

  @Builder
  private PaneActionMenu() {
    Column({ space: 2 }) {
      if (this.canCycle) {
        this.MenuAction(t('ssh.sshworkspacepanechrome.6485a2', undefined, '切换此分屏的标签', this.i18nRevision), t('ssh.sshworkspacepanechrome.3338a2', undefined, '切换当前分屏中的标签', this.i18nRevision), false,
          (): void => { this.onCycleTab(); })
      }
      if (this.showSplitActions()) {
        this.MenuAction(t('ssh.sshworkspacepanechrome.9e5754', undefined, '左右分屏', this.i18nRevision), t('ssh.sshworkspacepanechrome.6d3ee7', undefined, '创建左右分屏', this.i18nRevision), false,
          (): void => { this.onSplitHorizontal(); })
        this.MenuAction(t('ssh.sshworkspacepanechrome.5bd371', undefined, '上下分屏', this.i18nRevision), t('ssh.sshworkspacepanechrome.1ffb0b', undefined, '创建上下分屏', this.i18nRevision), false,
          (): void => { this.onSplitVertical(); })
      }
      if (this.showRatioActions()) {
        this.RatioActions()
      }
      if (this.canMerge || this.focused) {
        this.MenuAction(this.focused ? t('ssh.sshworkspacepanechrome.64396d', undefined, '退出专注模式', this.i18nRevision) : t('ssh.sshworkspacepanechrome.654a94', undefined, '专注当前分屏', this.i18nRevision),
          this.focused ? t('ssh.sshworkspacepanechrome.c14439', undefined, '退出分屏专注模式', this.i18nRevision) : t('ssh.sshworkspacepanechrome.9d473d', undefined, '进入分屏专注模式', this.i18nRevision), false,
          (): void => { this.onToggleFocus(); })
      }
      if (this.canMerge) {
        Divider().strokeWidth(0.5).color(this.chrome.divider).width('100%')
        this.MenuAction(t('ssh.sshworkspacepanechrome.b84b33', undefined, '合并并关闭当前分屏', this.i18nRevision), t('ssh.sshworkspacepanechrome.b84b33', undefined, '合并并关闭当前分屏', this.i18nRevision), true,
          (): void => { this.onMerge(); })
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 4, bottom: 4 })
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.chrome.raised)
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.scale({ x: 0.88, y: 0.88 }).combine(TransitionEffect.OPACITY)
        .animation({ duration: AppMotion.duration(180), curve: Curve.FastOutSlowIn }),
      TransitionEffect.scale({ x: 0.88, y: 0.88 }).combine(TransitionEffect.OPACITY)
        .animation({ duration: AppMotion.duration(130), curve: Curve.FastOutSlowIn })
    ))
  }

  build() {
    Row() {
      Row({ space: 8 }) {
        Column().width(3).height(18).borderRadius(2)
          .backgroundColor(this.active ? this.chrome.accent : this.chrome.text3)
        Column({ space: 1 }) {
          Text(this.title.length > 0 ? this.title : 'SSH')
            .fontSize(AppType.caption.size)
            .fontWeight(this.active ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.active ? this.chrome.text : this.chrome.text2)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!this.compact && this.status.length > 0) {
            Row({ space: 6 }) {
              Text(this.status)
                .fontSize(AppType.caption.size).fontColor(this.chrome.text3).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.focused) {
                Text(t('ssh.sshworkspacepanechrome.745191', undefined, '专注', this.i18nRevision))
                  .fontSize(AppType.caption.size).fontColor(this.chrome.accent)
                  .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                  .borderRadius(AppRadius.sm).backgroundColor(this.chrome.selected)
              }
            }
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }
      .layoutWeight(1)
      .height(this.barHeight())
      .onClick((): void => { this.onActivate(); })
      .onHover((hover: boolean): void => { this.hoverTitle = hover; })
      // A double click zooms the pane or brings the others back, as on a desktop title bar.
      .gesture(TapGesture({ count: 2 }).onAction((): void => {
        if (this.canMerge || this.focused) { this.onToggleFocus(); }
      }))
      .bindContextMenu(this.PaneContextMenu(), ResponseType.RightClick, {
        onWillAppear: (): void => { this.sessionInputOwner.appeared('SshWorkspacePaneChrome:ContextMenu' + this.actionMenuInstance); },
        onDisappear: (): void => { this.sessionInputOwner.disappeared('SshWorkspacePaneChrome:ContextMenu' + this.actionMenuInstance); }
      })

      if (this.hasPaneActions()) {
        Button() {
          Text('⋯').fontSize(18).fontColor(this.chrome.text)
        }
        .width(this.dense ? 32 : 48).height(this.dense ? 32 : 48).padding(0)
        .borderRadius(AppRadius.sm)
        .backgroundColor(this.actionMenuVisible ? this.chrome.selected :
          this.hoverMore ? this.chrome.hover : Color.Transparent)
        .onHover((hover: boolean): void => { this.hoverMore = hover; })
        .bindTips(t('ssh.ui.pane_actions_tip', undefined, '分屏操作', this.i18nRevision), SSH_TIP_TIMING)
        .bindPopup(this.actionMenuVisible, {
          builder: this.PaneActionMenu(),
          placement: Placement.BottomRight,
          enableArrow: true,
          popupColor: this.chrome.raised,
          width: 224,
          onStateChange: (event: Object): void => {
            const inputState: Record<string, boolean> = event as Record<string, boolean>;
            this.sessionInputOwner.visible('SshWorkspacePaneChrome:Popup:actionMenuVisible' + this.actionMenuInstance, inputState['isVisible']);
            const state: Record<string, boolean> = event as Record<string, boolean>;
            if (!state['isVisible']) { this.actionMenuVisible = false; }
          }
        })
        .onClick((): void => {
          animateTo({ duration: AppMotion.duration(160), curve: Curve.FastOutSlowIn }, (): void => {
            this.actionMenuVisible = !this.actionMenuVisible;
          });
        })
        .accessibilityText(t('ssh.sshworkspacepanechrome.7075e2', undefined, '打开当前分屏的操作菜单', this.i18nRevision))
      }
    }
    .width('100%')
    .height(this.barHeight())
    .padding({ left: 10, right: 4 })
    .backgroundColor(this.active ? this.chrome.raised : this.hoverTitle ? this.chrome.hover : this.chrome.bar)
    .animation(AppMotion.ease(AppMotion.instant))
    .border({ width: { bottom: 0.5 }, color: this.chrome.divider })
  }
}
