import { SessionRailScroll } from '../SessionRailScroll';
import { curves } from '@kit.ArkUI';
import { Palette, themePalette } from '../../common/Theme';
import {
  MoonlightToolbarLayout,
  moonlightToolbarAutoHideDelayMs,
  moonlightToolbarLayout,
  sessionToolbarPcWidth
} from '../../services/MoonlightUiPolicy';
import {
  REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND,
  REMOTE_SESSION_COLLAPSED_RAIL_BORDER,
  REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT,
  REMOTE_SESSION_COLLAPSED_RAIL_ICON,
  REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH,
  REMOTE_SESSION_COLLAPSED_RAIL_WIDTH,
  REMOTE_SESSION_COLLAPSED_TOP_HEIGHT,
  REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT,
  REMOTE_SESSION_COLLAPSED_TOP_WIDTH,
  remoteSessionRailDragOffset,
  remoteSessionRailShouldCollapse
} from '../../services/RemoteSessionTopBarPolicy';
import {
  RDP_SESSION_CONTROL_ACCENT,
  RDP_SESSION_CONTROL_ACCENT_SOFT,
  rdpToolbarFoldsForShortcuts
} from '../../services/RdpSessionSidebarPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** 'keyboard' opens the keyboard used last, 'keyboardPanel' (long press) the 键盘 panel; 'closeKeyboard' (folded handle) closes the IME or the soft keyboard. */
export type RdpToolbarAction = 'control' | 'fileTransfer' | 'keyboard' | 'keyboardPanel' | 'closeKeyboard' | 'shortcuts' |
  'ctrlAltDel' | 'resetCanvas' | 'refresh' | 'diagnostics' | 'portrait' | 'disconnect' | 'screenshot' |
  'monitor';

interface RdpToolbarItem {
  action: RdpToolbarAction;
  label: string;
  dangerous: boolean;
}

@Component
export struct RdpSessionToolbar {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') @Watch('onLayoutChange') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @StorageProp('isPadDevice') isPadDevice: boolean = false;
  @Prop @Watch('onMenuStateChange') keyboardOpen: boolean = false;
  @Prop @Watch('onMenuStateChange') softKeyboardOpen: boolean = false;
  /** The 键盘 panel (system keyboard / Windows keyboard / settings) is up. */
  @Prop @Watch('onMenuStateChange') keyboardCenterOpen: boolean = false;
  @Prop @Watch('onMenuStateChange') shortcutsOpen: boolean = false;
  @Prop @Watch('onMenuStateChange') controlCenterOpen: boolean = false;
  @Prop diagnosticsVisible: boolean = false;
  @Prop canvasResetAvailable: boolean = false;
  @Prop qualityLabel: string = t('rdp.rdpcontrolcenter.bd1ab1', undefined, '实时');
  @Prop qualityColor: string = RDP_SESSION_CONTROL_ACCENT;
  @Prop portraitDisplayEnabled: boolean = false;
  @Prop portraitDisplayActive: boolean = false;
  /** Pro 截屏: its button sits right before 刷新. */
  @Prop screenshotVisible: boolean = false;
  /** Pro 多显示器: the monitor in view ('全部屏幕', '屏幕 1', …); '' hides the switch. A tap shows the next one. */
  @Prop monitorLabel: string = '';
  @Prop @Watch('onAvailableHeightChange') availableHeight: number = 640;
  /** The session window's width (vp); 0 while unknown. */
  @Prop viewportWidth: number = 0;
  @State private expanded: boolean = false;
  @State private pinned: boolean = false;
  @State private railSwipeX: number = 0;
  private hideTimer: number = -1;
  /** shortcutsOpen as last seen, so only its opening folds the rail. */
  private shortcutsWereOpen: boolean = false;
  /** softKeyboardOpen as last seen: opening the Windows keyboard folds the rail too. */
  private softKeyboardWasOpen: boolean = false;
  onAction: (action: RdpToolbarAction) => void = (_action: RdpToolbarAction): void => {};

  private pal(): Palette { return themePalette('dark', this.accentColor); }

  private layout(): MoonlightToolbarLayout {
    return moonlightToolbarLayout(this.isDesktopDevice, this.breakpoint, this.isPadDevice);
  }

  private items(): Array<RdpToolbarItem> {
    const items: Array<RdpToolbarItem> = [
      { action: 'control', label: t('rdp.rdpsessiontoolbar.171067', undefined, 'RDP 控制', this.i18nRevision), dangerous: false },
      { action: 'fileTransfer', label: t('rdp.remotedesktop.49deaf', undefined, '文件', this.i18nRevision), dangerous: false },
      { action: 'keyboard', label: t('rdp.rdpcontrolcenter.e2766f', undefined, '键盘', this.i18nRevision), dangerous: false },
      { action: 'shortcuts', label: t('rdp.remotedesktop.e86638', undefined, '组合键', this.i18nRevision), dangerous: false },
      { action: 'ctrlAltDel', label: t('rdp.remotedesktop.7f7249', undefined, 'Ctrl+Alt+Del', this.i18nRevision), dangerous: false },
      { action: 'refresh', label: t('rdp.rdpsecuritykeyprompt.38108e', undefined, '刷新', this.i18nRevision), dangerous: false },
      { action: 'diagnostics', label: t('rdp.remotedesktop.cb1df6', undefined, '性能', this.i18nRevision), dangerous: false },
      { action: 'disconnect', label: t('rdp.rdpsessiontoolbar.28fb7c', undefined, '断开', this.i18nRevision), dangerous: true }
    ];
    if (this.monitorLabel !== '') {
      items.splice(1, 0, { action: 'monitor', label: this.monitorLabel, dangerous: false });
    }
    if (this.screenshotVisible) {
      const refresh: number = items.findIndex((item: RdpToolbarItem): boolean => item.action === 'refresh');
      items.splice(refresh, 0, { action: 'screenshot', label: t('rdp.rdpcontrolcenter.9bed17', undefined, '截屏', this.i18nRevision), dangerous: false });
    }
    if (this.portraitDisplayEnabled) {
      items.splice(items.length - 1, 0, {
        action: 'portrait', label: t('rdp.rdpcontrolcenter.3837a3', undefined, '竖屏显示', this.i18nRevision), dangerous: false
      });
    }
    if (this.canvasResetAvailable) {
      items.splice(1, 0, { action: 'resetCanvas', label: t('rdp.rdpsessiontoolbar.52a5c3', undefined, '复位', this.i18nRevision), dangerous: false });
    }
    return items;
  }

  private railItems(): Array<RdpToolbarItem> {
    return this.items().filter((item: RdpToolbarItem): boolean => item.action !== 'disconnect');
  }

  private disconnectItem(): RdpToolbarItem {
    return { action: 'disconnect', label: t('rdp.rdpsessiontoolbar.28fb7c', undefined, '断开', this.i18nRevision), dangerous: true };
  }

  private icon(action: RdpToolbarAction): Resource {
    if (action === 'control') { return $r('sys.symbol.display'); }
    if (action === 'fileTransfer') { return $r('sys.symbol.folder'); }
    if (action === 'resetCanvas') { return $r('sys.symbol.display'); }
    if (action === 'keyboard' || action === 'shortcuts') { return $r('sys.symbol.keyboard'); }
    if (action === 'ctrlAltDel') { return $r('sys.symbol.exclamationmark_triangle'); }
    if (action === 'refresh') { return $r('sys.symbol.bolt_fill'); }
    if (action === 'diagnostics') { return $r('sys.symbol.info_circle'); }
    if (action === 'portrait') { return $r('sys.symbol.rectangle_rotate'); }
    if (action === 'screenshot') { return $r('sys.symbol.camera_fill'); }
    if (action === 'monitor') { return $r('sys.symbol.rectangle_on_rectangle'); }
    return $r('sys.symbol.xmark_circle_fill');
  }

  private active(action: RdpToolbarAction): boolean {
    if (action === 'control') { return this.controlCenterOpen; }
    if (action === 'keyboard') { return this.keyboardOpen || this.softKeyboardOpen || this.keyboardCenterOpen; }
    if (action === 'shortcuts') { return this.shortcutsOpen; }
    if (action === 'resetCanvas') { return this.canvasResetAvailable; }
    if (action === 'portrait') { return this.portraitDisplayActive; }
    return action === 'diagnostics' && this.diagnosticsVisible;
  }

  private clearTimer(): void {
    if (this.hideTimer >= 0) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
  }

  private scheduleHide(): void {
    this.clearTimer();
    const delay: number = moonlightToolbarAutoHideDelayMs(
      this.layout(), this.pinned,
      this.controlCenterOpen || this.shortcutsOpen || this.keyboardOpen || this.softKeyboardOpen ||
        this.keyboardCenterOpen);
    if (!this.expanded || delay <= 0) { return; }
    this.hideTimer = setTimeout((): void => {
      if (!this.pinned && !this.controlCenterOpen && !this.shortcutsOpen && !this.keyboardOpen &&
        !this.softKeyboardOpen && !this.keyboardCenterOpen) {
        this.expanded = false;
      }
      this.clearTimer();
    }, delay);
  }

  private onLayoutChange(): void { this.scheduleHide(); }

  private onMenuStateChange(): void {
    const shortcutsJustOpened: boolean = (this.shortcutsOpen && !this.shortcutsWereOpen) ||
      (this.softKeyboardOpen && !this.softKeyboardWasOpen);
    this.shortcutsWereOpen = this.shortcutsOpen;
    this.softKeyboardWasOpen = this.softKeyboardOpen;
    // The rail is drawn above the floating 组合键 panels: fold it so nothing of them is hidden behind it.
    if (rdpToolbarFoldsForShortcuts(shortcutsJustOpened, this.expanded)) {
      this.clearTimer();
      this.railSwipeX = 0;
      animateTo({ duration: 180, curve: curves.responsiveSpringMotion() }, (): void => {
        this.expanded = false;
      });
      return;
    }
    this.scheduleHide();
  }

  private onAvailableHeightChange(): void {
    if (this.layout().edgeRail && this.availableHeight < 194) {
      this.clearTimer();
      this.expanded = false;
      this.railSwipeX = 0;
    }
  }

  private canExpand(): boolean {
    return !this.layout().edgeRail || this.availableHeight >= 194;
  }

  private collapsedRailHeight(): number {
    const safeAvailable: number = Number.isFinite(this.availableHeight) ? this.availableHeight :
      REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT;
    return Math.max(1, Math.min(REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT, safeAvailable));
  }

  private railScrollMaxHeight(layout: MoonlightToolbarLayout): number {
    return Math.max(1, this.availableHeight - 116);
  }

  private invoke(action: RdpToolbarAction): void {
    this.onAction(action);
    this.scheduleHide();
  }

  /** A long press: on 键盘, its panel; on any other, the same as a tap. */
  private longPress(action: RdpToolbarAction): void {
    if (action === 'keyboard') { this.invoke('keyboardPanel'); return; }
    this.invoke(action);
  }

  private closeActiveKeyboardSurface(): boolean {
    if (this.keyboardOpen || this.softKeyboardOpen) {
      this.invoke('closeKeyboard');
      return true;
    }
    if (this.shortcutsOpen) {
      this.invoke('shortcuts');
      return true;
    }
    return false;
  }

  private updateRailSwipe(event: GestureEvent): void {
    if (Math.abs(event.offsetX) < Math.abs(event.offsetY)) { return; }
    this.railSwipeX = remoteSessionRailDragOffset(event.offsetX);
  }

  private resetRailSwipe(): void {
    animateTo({ duration: 220, curve: curves.responsiveSpringMotion() }, (): void => {
      this.railSwipeX = 0;
    });
  }

  private finishRailSwipe(event: GestureEvent): void {
    const collapse: boolean = remoteSessionRailShouldCollapse(
      event.offsetX, event.velocityX, event.offsetY);
    this.resetRailSwipe();
    if (!collapse) { return; }
    this.clearTimer();
    animateTo({ duration: 180, curve: curves.responsiveSpringMotion() }, (): void => {
      this.expanded = false;
    });
  }

  aboutToAppear(): void {
    this.shortcutsWereOpen = this.shortcutsOpen;
    this.scheduleHide(); }

  aboutToDisappear(): void { this.clearTimer(); }

  @Builder private toolItem(item: RdpToolbarItem, layout: MoonlightToolbarLayout) {
    Button() {
      Column({ space: 2 }) {
        SymbolGlyph(this.icon(item.action)).fontSize(20)
          .fontColor([item.dangerous ? this.pal().danger :
            (this.active(item.action) ? RDP_SESSION_CONTROL_ACCENT : this.pal().text)])
        Text(item.label).fontSize(9)
          .fontColor(item.dangerous ? this.pal().danger :
            (this.active(item.action) ? RDP_SESSION_CONTROL_ACCENT : this.pal().text))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width(layout.edgeRail ? layout.iconSize + 18 : 52)
    .height(layout.edgeRail ? 44 : 50)
    .padding(0).borderRadius(14)
    // ArkUI reads eight hex digits as #AARRGGBB, so appending an alpha to the theme's red gave an opaque olive.
    .backgroundColor(item.dangerous ? 'rgba(255,138,128,0.13)' :
      (this.active(item.action) ? RDP_SESSION_CONTROL_ACCENT_SOFT : this.pal().surface))
    .focusable(false).focusOnTouch(false)
    .onClick((): void => { this.invoke(item.action); })
    .gesture(LongPressGesture({ duration: 500 }).onAction((): void => { this.longPress(item.action); }))
    .accessibilityText(item.label + (this.active(item.action) ? t('rdp.rdpsessiontoolbar.a9e128', undefined, '，已打开', this.i18nRevision) : ''))
  }

  @Builder private collapseItem(layout: MoonlightToolbarLayout) {
    Button() {
      SymbolGlyph(layout.edgeRail ? $r('sys.symbol.arrow_right') : $r('sys.symbol.chevron_up'))
        .fontSize(17).fontColor([this.pal().text])
    }.width(layout.edgeRail ? layout.iconSize + 18 : 44)
      .height(layout.edgeRail ? 44 : 50).padding(0).borderRadius(14)
      .backgroundColor(this.pal().surface)
      .focusable(false).focusOnTouch(false)
      .onClick((): void => { this.clearTimer(); this.expanded = false; })
      .accessibilityText(t('rdp.rdpsessiontoolbar.5b90f3', undefined, '收起 RDP 会话工具栏', this.i18nRevision))
  }

  @Builder private pinItem(layout: MoonlightToolbarLayout) {
    Button() {
      SymbolGlyph(this.pinned ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin'))
        .fontSize(17).fontColor([this.pinned ? RDP_SESSION_CONTROL_ACCENT : this.pal().text])
    }.width(44).height(50).padding(0).borderRadius(14)
      .backgroundColor(this.pal().surface)
      .focusable(false).focusOnTouch(false)
      .onClick((): void => { this.pinned = !this.pinned; this.scheduleHide(); })
      .accessibilityText(this.pinned ? t('rdp.rdpsessiontoolbar.119677', undefined, '取消固定 RDP 工具栏', this.i18nRevision) : t('rdp.rdpsessiontoolbar.99e667', undefined, '固定 RDP 工具栏', this.i18nRevision))
  }

  @Builder private collapsedHandle(layout: MoonlightToolbarLayout) {
    if (layout.edgeRail) {
      Stack() {
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(15)
            .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
        }
        .width(REMOTE_SESSION_COLLAPSED_RAIL_WIDTH)
        .height(this.collapsedRailHeight())
        .justifyContent(FlexAlign.Center)
        .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
        .backdropBlur(16)
        .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
        .borderRadius({ topLeft: 10, bottomLeft: 10, topRight: 0, bottomRight: 0 })
        .position({ x: REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH -
          REMOTE_SESSION_COLLAPSED_RAIL_WIDTH, y: 0 })
      }
      .width(REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH)
      .height(this.collapsedRailHeight())
      .focusable(false).focusOnTouch(false)
      .onClick((): void => {
        if (this.closeActiveKeyboardSurface()) { return; }
        if (this.canExpand()) { this.expanded = true; this.scheduleHide(); }
      })
      .accessibilityText((this.keyboardOpen || this.softKeyboardOpen || this.shortcutsOpen) ? t('rdp.rdpsessiontoolbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) :
        t('rdp.rdpsessiontoolbar.expand_rail_a11y', [{ key: 'status', value: this.qualityLabel }], '展开 RDP 会话工具栏，性能状态：{status}', this.i18nRevision))
    } else {
      Stack() {
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(15)
            .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
        }
        .width(REMOTE_SESSION_COLLAPSED_TOP_WIDTH)
        .height(REMOTE_SESSION_COLLAPSED_TOP_HEIGHT)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
        .backdropBlur(16)
        .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
        .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 10, bottomRight: 10 })
        .shadow({ radius: 6, color: 'rgba(0,0,0,0.14)', offsetY: 1 })
        .position({ x: 0, y: 0 })
      }
      .width(REMOTE_SESSION_COLLAPSED_TOP_WIDTH)
      .height(REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT)
      .focusable(false).focusOnTouch(false)
      .onClick((): void => {
        if (this.closeActiveKeyboardSurface()) { return; }
        this.expanded = true;
        this.scheduleHide();
      })
      .accessibilityText((this.keyboardOpen || this.softKeyboardOpen || this.shortcutsOpen) ? t('rdp.rdpsessiontoolbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) :
        t('rdp.rdpsessiontoolbar.expand_topbar_a11y', [{ key: 'status', value: this.qualityLabel }], '展开 RDP 会话顶栏，性能状态：{status}', this.i18nRevision))
    }
  }

  @Builder private expandedTools(layout: MoonlightToolbarLayout) {
    if (layout.edgeRail) {
      Column({ space: layout.itemGap }) {
        Column() {
          SessionRailScroll({ arrowColor: this.pal().text2,
            maxHeight: this.railScrollMaxHeight(layout) }) {
            Column({ space: layout.itemGap }) {
              ForEach(this.railItems(), (item: RdpToolbarItem): void => {
                this.toolItem(item, layout);
              }, (item: RdpToolbarItem): string => item.action)
            }
          }
        }.width(layout.iconSize + 18)
        this.toolItem(this.disconnectItem(), layout)
        this.collapseItem(layout)
      }
      .padding(7).backgroundColor(this.pal().floatBg).backdropBlur(18)
      .borderRadius({ topLeft: 18, bottomLeft: 18, topRight: 0, bottomRight: 0 })
      .border({ width: 1, color: this.pal().floatBorder })
      .shadow({ radius: 18, color: this.pal().fabShadow, offsetY: 5 })
      .translate({ x: this.railSwipeX })
      .parallelGesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 5 })
        .onActionUpdate((event: GestureEvent): void => { this.updateRailSwipe(event); })
        .onActionEnd((event: GestureEvent): void => { this.finishRailSwipe(event); })
        .onActionCancel((): void => { this.resetRailSwipe(); }))
    } else {
      Scroll() {
        Row({ space: layout.itemGap }) {
          ForEach(this.items(), (item: RdpToolbarItem): void => {
            this.toolItem(item, layout);
          }, (item: RdpToolbarItem): string => item.action)
          if (layout.autoHideMs > 0) { this.pinItem(layout) } else { this.collapseItem(layout) }
        }
        .padding(8).backgroundColor(this.pal().floatBg).backdropBlur(18).borderRadius(18)
        .border({ width: 1, color: this.pal().floatBorder })
        .shadow({ radius: 18, color: this.pal().fabShadow, offsetY: 5 })
      }.width(sessionToolbarPcWidth(this.items().length, 52, layout.itemGap, 44, this.viewportWidth)).height(68)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
    }
  }

  build() {
    Stack() {
      if (this.expanded) { this.expandedTools(this.layout()) } else { this.collapsedHandle(this.layout()) }
    }
    // Children remain interactive while the concrete rail/toolbar bounds
    // fence the remote XComponent and its full-screen input overlay.
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }
}
