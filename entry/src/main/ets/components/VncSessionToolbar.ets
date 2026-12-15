import { appUiButtonFill, appUiButtonText } from '../common/AppUiColorPolicy';
import { SessionRailScroll } from './SessionRailScroll';
import { SessionRail, SessionRailItem } from './session/SessionRail';
import { curves } from '@kit.ArkUI';
import { OverlayPlacement, emptyOverlayPlacement } from '../services/RemoteOverlayViewportPolicy';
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
} from '../services/RemoteSessionTopBarPolicy';
import {
  VncToolbarPrimaryActionId,
  vncToolbarPrimaryActionIds
} from '../services/VncSessionUiPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { SESSION_TOOLBAR_BUTTONS_KEY, arrangeSessionToolbarItems } from '../services/SessionToolbarSettings';

export interface VncSessionToolbarActions {
  onExpand: () => void;
  onCollapse: () => void;
  onToggleKeyboard: () => void;
  /** 屏幕避让: whether a keyboard moves the picture. */
  onToggleScreenAvoidance: () => void;
  onCycleControlMode: () => void;
  /** 键盘 apart from the pointer: 自动 → 虚拟 → 实体. */
  onCycleKeyboardIntent: () => void;
  /** 滚轮: the session's wheel direction and speed. */
  onOpenWheel: () => void;
  onOpenShortcuts: () => void;
  onOpenDisplays: () => void;
  onCycleDisplayScale: () => void;
  onTogglePortraitDisplay: () => void;
  onResetCanvas: () => void;
  onToggleDiagnostics: () => void;
  /** The session panel (display, sound, status). */
  onOpenMac: () => void;
  onDisconnect: () => void;
  /** Pro 截屏. */
  onScreenshot: () => void;
  onCollapsedPointerMove: (x: number, y: number) => void;
}

export interface VncSessionToolbarPlacementActions {
  onDrag: (offsetX: number, offsetY: number) => void;
}

@Component
export struct VncSessionToolbar {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** 会话工具栏 › 按钮: which rail buttons show and in what order. */
  @StorageProp(SESSION_TOOLBAR_BUTTONS_KEY) toolbarButtons: string = '';
  @Prop deviceClass: 'pc' | 'pad' | 'phone' = 'pc';
  @Prop viewOnly: boolean = false;
  /** How accessibility texts name the session. */
  @Prop sessionWord: string = 'VNC';
  @Prop macCentreOpen: boolean = false;
  /** The capsule rail with the panel (every VNC session on a Pad or phone), instead of the old button rail. */
  @Prop sessionRail: boolean = false;
  /** 'good' | 'warn' | 'bad' | 'quiet': the dot on the rail's panel button. */
  @Prop macQualityTone: string = 'quiet';
  @Prop keyboardOpen: boolean = false;
  @Prop screenAvoidance: boolean = true;
  @Prop shortcutsOpen: boolean = false;
  @Prop controlModeLabel: string = t('vnc.vncsessiontoolbar.d19ab1', undefined, '触控板');
  @Prop keyboardIntentLabel: string = t('vnc.vncsessiontoolbar.f1e339', undefined, '键盘 自动');
  @Prop displayScaleLabel: string = t('vnc.vncsessiontoolbar.a4fe59', undefined, '适应');
  @Prop displayCount: number = 0;
  @Prop displayLabel: string = t('vnc.vncsessiontoolbar.c68cb7', undefined, '屏幕');
  @Prop portraitDisplayEnabled: boolean = false;
  @Prop portraitDisplayActive: boolean = false;
  @Prop diagnosticsEnabled: boolean = false;
  /** Pro 截屏: its button sits before 性能. */
  @Prop screenshotVisible: boolean = false;
  @Prop canvasResetAvailable: boolean = false;
  @Prop collapsed: boolean = false;
  @Prop viewportWidth: number = 0;
  @Prop placement: OverlayPlacement = emptyOverlayPlacement('vnc-toolbar');
  @State private railSwipeX: number = 0;
  placementActions: VncSessionToolbarPlacementActions = {
    onDrag: (_offsetX: number, _offsetY: number): void => {}
  };
  actions: VncSessionToolbarActions = {
    onExpand: (): void => {},
    onCollapse: (): void => {},
    onToggleKeyboard: (): void => {},
    onToggleScreenAvoidance: (): void => {},
    onCycleControlMode: (): void => {},
    onCycleKeyboardIntent: (): void => {},
    onOpenWheel: (): void => {},
    onOpenShortcuts: (): void => {},
    onOpenDisplays: (): void => {},
    onCycleDisplayScale: (): void => {},
    onTogglePortraitDisplay: (): void => {},
    onResetCanvas: (): void => {},
    onToggleDiagnostics: (): void => {},
    onOpenMac: (): void => {},
    onDisconnect: (): void => {},
    onScreenshot: (): void => {},
    onCollapsedPointerMove: (_x: number, _y: number): void => {}
  };

  @Builder
  private actionButton(icon: Resource, label: string, active: boolean,
    action: () => void, danger: boolean = false, longAction: () => void = action) {
    Button() {
      Column() {
        SymbolGlyph(icon).fontSize(17).fontColor([Color.White])
        Text(label).fontSize(8).fontColor('#FFFFFF').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
      }.justifyContent(FlexAlign.Center)
    }
    .width(56)
    .height(44)
    .padding(0).borderRadius(9)
    .backgroundColor(danger ? '#D93B3B' : (active ? '#168C78' : this.accentColor))
    .focusable(false).focusOnTouch(false)
    .accessibilityText(label)
    .onClick(action)
    .gesture(LongPressGesture({ duration: 500 }).onAction((): void => { longAction(); }))
  }

  @Builder
  private primaryActionButton(actionId: VncToolbarPrimaryActionId) {
    if (actionId === 'keyboard') {
      this.actionButton($r('sys.symbol.keyboard'), this.keyboardOpen ? t('vnc.vncsessiontoolbar.0d1173', undefined, '收键盘', this.i18nRevision) : t('vnc.vncsessiontoolbar.e2766f', undefined, '键盘', this.i18nRevision),
        this.keyboardOpen, (): void => { this.actions.onToggleKeyboard(); })
    } else if (actionId === 'avoidance') {
      this.actionButton($r('sys.symbol.arrow_up_to_line'), this.screenAvoidance ? t('vnc.vncsessiontoolbar.bb2e58', undefined, '避让 开', this.i18nRevision) : t('vnc.vncsessiontoolbar.50c81c', undefined, '避让 关', this.i18nRevision),
        this.screenAvoidance, (): void => { this.actions.onToggleScreenAvoidance(); })
    } else if (actionId === 'controlMode') {
      this.actionButton($r('sys.symbol.arrow_up_left'), this.controlModeLabel, false,
        (): void => { this.actions.onCycleControlMode(); })
    } else if (actionId === 'keyboardIntent') {
      this.actionButton($r('sys.symbol.keyboard'), this.keyboardIntentLabel, false,
        (): void => { this.actions.onCycleKeyboardIntent(); })
    } else if (actionId === 'wheel') {
      this.actionButton($r('sys.symbol.mouse'), t('vnc.vncsessiontoolbar.06de74', undefined, '滚轮', this.i18nRevision), false,
        (): void => { this.actions.onOpenWheel(); })
    } else if (actionId === 'shortcuts') {
      this.actionButton($r('sys.symbol.bolt_fill'), this.shortcutsOpen ? t('vnc.vncsessiontoolbar.55c706', undefined, '收组合键', this.i18nRevision) : t('vnc.vncsessiontoolbar.e86638', undefined, '组合键', this.i18nRevision),
        this.shortcutsOpen,
        (): void => { this.actions.onOpenShortcuts(); })
    } else if (actionId === 'display') {
      this.actionButton($r('sys.symbol.display'), this.displayLabel, false,
        (): void => { this.actions.onOpenDisplays(); })
    } else if (actionId === 'displayScale') {
      this.actionButton($r('sys.symbol.desktop_fill'), this.displayScaleLabel, false,
        (): void => { this.actions.onCycleDisplayScale(); })
    } else if (actionId === 'portrait') {
      this.actionButton($r('sys.symbol.rectangle_rotate'),
        t('vnc.vncsessiontoolbar.3837a3', undefined, '竖屏显示', this.i18nRevision), this.portraitDisplayActive,
        (): void => { this.actions.onTogglePortraitDisplay(); })
    } else if (actionId === 'diagnostics') {
      this.actionButton($r('sys.symbol.list_bullet'), t('vnc.vncsessiontoolbar.cb1df6', undefined, '性能', this.i18nRevision), this.diagnosticsEnabled,
        (): void => { this.actions.onToggleDiagnostics(); })
    } else if (actionId === 'screenshot') {
      this.actionButton($r('sys.symbol.camera_fill'), t('vnc.vncsessiontoolbar.9bed17', undefined, '截屏', this.i18nRevision), false,
        (): void => { this.actions.onScreenshot(); })
    } else {
      this.actionButton($r('sys.symbol.xmark'), t('vnc.vncsessiontoolbar.28fb7c', undefined, '断开', this.i18nRevision), false,
        (): void => { this.actions.onDisconnect(); }, true)
    }
  }

  @Builder
  private primaryActionButtonWithReset(actionId: VncToolbarPrimaryActionId) {
    if (actionId === 'disconnect') {
      this.actionButton($r('sys.symbol.display'), t('vnc.vncsessiontoolbar.52a5c3', undefined, '复位', this.i18nRevision), this.canvasResetAvailable,
        (): void => { this.actions.onResetCanvas(); })
    }
    this.primaryActionButton(actionId)
  }

  private primaryActionRenderKey(actionId: VncToolbarPrimaryActionId): string {
    return actionId + '|' + this.displayCount.toString() + '|' + this.displayLabel + '|' +
      (this.keyboardOpen ? '1' : '0') + '|' +
      (this.shortcutsOpen ? '1' : '0') + '|' + (this.diagnosticsEnabled ? '1' : '0') + '|' +
      (this.canvasResetAvailable ? '1' : '0') + '|' + this.controlModeLabel + '|' +
      this.displayScaleLabel + '|' + (this.portraitDisplayEnabled ? '1' : '0') + '|' +
      (this.portraitDisplayActive ? '1' : '0') + '|' + (this.screenAvoidance ? '1' : '0') + '|' +
      (this.macCentreOpen ? '1' : '0') + '|' + this.keyboardIntentLabel;
  }

  @Builder
  private primaryActionButtons(vertical: boolean) {
    if (vertical) {
      Column({ space: 5 }) {
        ForEach(vncToolbarPrimaryActionIds(this.displayCount, this.portraitDisplayEnabled,
          this.screenshotVisible),
          (actionId: VncToolbarPrimaryActionId): void => {
            this.primaryActionButtonWithReset(actionId)
          }, (actionId: VncToolbarPrimaryActionId): string =>
            this.primaryActionRenderKey(actionId))
      }
    } else {
      Row({ space: 5 }) {
        ForEach(vncToolbarPrimaryActionIds(this.displayCount, this.portraitDisplayEnabled,
          this.screenshotVisible),
          (actionId: VncToolbarPrimaryActionId): void => {
            this.primaryActionButtonWithReset(actionId)
          }, (actionId: VncToolbarPrimaryActionId): string =>
            this.primaryActionRenderKey(actionId))
      }
    }
  }

  private mobileRailHeight(fallback: number): number {
    return this.placement.railRect.height > 0 ? this.placement.railRect.height : fallback;
  }

  /** The placed handle's full width: anything narrower leaves the strip short of the edge it was placed against. */
  private mobileHandleWidth(): number {
    return this.placement.railRect.width > 0 ? this.placement.railRect.width : REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH;
  }

  /** Every button (56vp, 5vp apart, 6vp padding, 复位 always before 断开) in one row; narrower only with the window. */
  private pcExpandedToolbarWidth(): number {
    const count: number = vncToolbarPrimaryActionIds(
      this.displayCount, this.portraitDisplayEnabled, this.screenshotVisible).length + 1;
    const content: number = count * 56 + (count - 1) * 5 + 12;
    const available: number = Number.isFinite(this.viewportWidth) && this.viewportWidth > 0 ?
      Math.max(1, this.viewportWidth - 24) : content;
    return Math.min(content, available);
  }

  private resetRailSwipe(): void {
    animateTo({ duration: 220, curve: curves.responsiveSpringMotion() }, (): void => {
      this.railSwipeX = 0;
    });
  }

  private updateRailSwipe(event: GestureEvent): void {
    if (this.placement.side !== 'right' ||
        Math.abs(event.offsetX) < Math.abs(event.offsetY)) { return; }
    this.railSwipeX = remoteSessionRailDragOffset(event.offsetX);
  }

  private finishRailSwipe(event: GestureEvent): void {
    const verticalDominant: boolean = Math.abs(event.offsetY) > Math.abs(event.offsetX);
    const collapse: boolean = this.placement.side === 'right' &&
      remoteSessionRailShouldCollapse(event.offsetX, event.velocityX, event.offsetY);
    this.resetRailSwipe();
    if (verticalDominant) { return; }
    if (collapse) {
      animateTo({ duration: 180, curve: curves.responsiveSpringMotion() }, (): void => {
        this.actions.onCollapse();
      });
      return;
    }
    this.placementActions.onDrag(event.offsetX, event.offsetY);
  }

  private closeActiveKeyboardSurface(): boolean {
    if (this.keyboardOpen) {
      this.actions.onToggleKeyboard();
      return true;
    }
    if (this.shortcutsOpen) {
      this.actions.onOpenShortcuts();
      return true;
    }
    return false;
  }

  @Builder
  private mobileCollapsedRail() {
    Stack() {
      Row() {
        SymbolGlyph(this.placement.side === 'left' ?
          $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_left'))
          .fontSize(15).fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
      }
      .width(REMOTE_SESSION_COLLAPSED_RAIL_WIDTH)
      .height(this.mobileRailHeight(REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT))
      .justifyContent(FlexAlign.Center)
      .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .borderRadius(this.placement.side === 'left' ?
        { topLeft: 0, topRight: 10, bottomLeft: 0, bottomRight: 10 } :
        { topLeft: 10, topRight: 0, bottomLeft: 10, bottomRight: 0 })
      .shadow({ radius: 6, color: 'rgba(0,0,0,0.14)',
        offsetX: this.placement.side === 'left' ? 1 : -1 })
      .position({
        x: this.placement.side === 'left' ? 0 :
          this.mobileHandleWidth() - REMOTE_SESSION_COLLAPSED_RAIL_WIDTH,
        y: 0
      })
    }
    .width(this.mobileHandleWidth())
    .height(this.mobileRailHeight(REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT))
    .focusable(false).focusOnTouch(false)
    .position({ x: this.placement.railRect.x, y: this.placement.railRect.y })
    .gesture(PanGesture({ fingers: 1, distance: 5 })
      .onActionEnd((event: GestureEvent): void => {
        this.placementActions.onDrag(event.offsetX, event.offsetY);
      }))
    .accessibilityText((this.keyboardOpen || this.shortcutsOpen) ? t('vnc.vncsessiontoolbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) :
      (t('vnc.vncsessiontoolbar.e6b5f9', undefined, '展开 ', this.i18nRevision) + this.sessionWord + (this.viewOnly ? t('vnc.vncsessiontoolbar.02a038', undefined, ' 只读会话工具栏', this.i18nRevision) : t('vnc.vncsessiontoolbar.23ba76', undefined, ' 会话工具栏', this.i18nRevision))))
    .onClick((): void => {
      if (this.closeActiveKeyboardSurface()) { return; }
      this.actions.onExpand();
    })
  }

  @Builder
  private mobileExpandedRail() {
    Column({ space: 5 }) {
      Stack() {
        Row() {
          SymbolGlyph(this.placement.side === 'left' ?
            $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
            .fontSize(16).fontColor(['#444444'])
        }
        .width(56).height(30)
        .justifyContent(FlexAlign.Center)
        .backgroundColor('rgba(255,255,255,0.92)')
        .borderRadius(7)
        .position({ x: 0, y: 7 })
      }
      .width('100%').height(44)
      .focusable(false).focusOnTouch(false)
      .accessibilityText(t('vnc.vncsessiontoolbar.2a712e', undefined, '收起 ', this.i18nRevision) + this.sessionWord + t('vnc.vncsessiontoolbar.23ba76', undefined, ' 会话工具栏', this.i18nRevision))
      .onClick((): void => { this.actions.onCollapse(); })
      Column() {
        SessionRailScroll({}) {
          Column({ space: 5 }) {
            if (this.viewOnly) {
              Row() {
                SymbolGlyph($r('sys.symbol.eye')).fontSize(13).fontColor(['#444444'])
                Text(t('vnc.vncsessiontoolbar.ffc1d0', undefined, '只读', this.i18nRevision)).fontSize(10).fontColor('#444444').margin({ left: 4 })
              }
              .height(24).width('100%').justifyContent(FlexAlign.Center)
            }
            this.primaryActionButtons(true)
          }
        }
      }
      .width('100%').layoutWeight(1)
    }
    .width(this.placement.railRect.width > 0 ? this.placement.railRect.width : 68)
    .height(this.mobileRailHeight(350))
    .padding(6)
    .borderRadius(this.placement.side === 'left' ?
      { topLeft: 0, bottomLeft: 0, topRight: 10, bottomRight: 10 } :
      { topLeft: 10, bottomLeft: 10, topRight: 0, bottomRight: 0 })
    .backgroundColor('rgba(255,255,255,0.94)')
    .shadow({ radius: 10, color: 'rgba(0,0,0,0.24)',
      offsetX: this.placement.side === 'left' ? 2 : -2 })
    .position({ x: this.placement.railRect.x, y: this.placement.railRect.y })
    .translate({ x: this.railSwipeX })
    .parallelGesture(PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 5 })
      .onActionUpdate((event: GestureEvent): void => { this.updateRailSwipe(event); })
      .onActionEnd((event: GestureEvent): void => {
        this.finishRailSwipe(event);
      })
      .onActionCancel((): void => { this.resetRailSwipe(); }))
  }

  // ---- The session rail on a Pad or phone: the shared glass rail; everything else is in the panel or a menu. ----

  private macToneColor(): string {
    return this.macQualityTone === 'good' ? '#30A46C' : (this.macQualityTone === 'warn' ? '#E5A000' :
      (this.macQualityTone === 'bad' ? '#E5484D' : '#8B93A7'));
  }

  private railItems(): Array<SessionRailItem> {
    const items: Array<SessionRailItem> = [{
      id: 'panel', label: this.viewOnly ? t('vnc.vncsessiontoolbar.b5cc99', undefined, '仅观看', this.i18nRevision) : t('vnc.vncsessiontoolbar.35cad0', undefined, '面板', this.i18nRevision), symbol: $r('sys.symbol.slider_horizontal_2'),
      danger: false, dotColor: this.macToneColor()
    }];
    if (!this.viewOnly) {
      // Neither acts at a tap: each opens its own small menu (the keyboards and 组合键; the three ways to point).
      items.push({
        id: 'keyboard', label: t('vnc.vncsessiontoolbar.e2766f', undefined, '键盘', this.i18nRevision), symbol: $r('sys.symbol.keyboard'), danger: false,
        dotColor: this.keyboardOpen || this.shortcutsOpen ? this.accentColor : ''
      });
      items.push({
        id: 'control', label: this.controlModeLabel, symbol: $r('sys.symbol.arrow_up_left'), danger: false,
        dotColor: ''
      });
    }
    items.push({ id: 'disconnect', label: t('vnc.vncsessiontoolbar.28fb7c', undefined, '断开', this.i18nRevision), symbol: $r('sys.symbol.xmark_circle_fill'), danger: true,
      dotColor: '' });
    return arrangeSessionToolbarItems<SessionRailItem>('vnc', 'rail', items, this.toolbarButtons);
  }

  private runRailItem(id: string): void {
    if (id === 'panel') {
      this.actions.onOpenMac();
    } else if (id === 'keyboard') {
      this.actions.onToggleKeyboard();
    } else if (id === 'control') {
      this.actions.onCycleControlMode();
    } else if (id === 'disconnect') {
      this.actions.onDisconnect();
    }
  }

  @Builder
  private pcCollapsedToolbar() {
    Stack() {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(15)
          .fontColor([REMOTE_SESSION_COLLAPSED_RAIL_ICON])
      }
      .width(REMOTE_SESSION_COLLAPSED_TOP_WIDTH)
      .height(REMOTE_SESSION_COLLAPSED_TOP_HEIGHT)
      .justifyContent(FlexAlign.Center)
      .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 10, bottomRight: 10 })
      .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .shadow({ radius: 6, color: 'rgba(0,0,0,0.14)', offsetY: 1 })
      .position({ x: 0, y: 0 })
    }
    .width(REMOTE_SESSION_COLLAPSED_TOP_WIDTH)
    .height(REMOTE_SESSION_COLLAPSED_TOP_TOUCH_HEIGHT)
    .focusable(false).focusOnTouch(false)
    .position({ x: '50%', y: 0 }).markAnchor({ x: '50%', y: 0 })
    .onMouse((event: MouseEvent): void => {
      if (event.action !== MouseAction.Move && event.action !== MouseAction.Hover) {
        return;
      }
      const left: number = Math.max(0,
        (this.viewportWidth - REMOTE_SESSION_COLLAPSED_TOP_WIDTH) / 2);
      this.actions.onCollapsedPointerMove(left + (event.x as number), event.y as number);
    })
    .accessibilityText((this.keyboardOpen || this.shortcutsOpen) ? t('vnc.vncsessiontoolbar.07f976', undefined, '关闭键盘界面', this.i18nRevision) :
      (t('vnc.vncsessiontoolbar.e6b5f9', undefined, '展开 ', this.i18nRevision) + this.sessionWord + (this.viewOnly ? t('vnc.vncsessiontoolbar.02a038', undefined, ' 只读会话工具栏', this.i18nRevision) : t('vnc.vncsessiontoolbar.23ba76', undefined, ' 会话工具栏', this.i18nRevision))))
    .onClick((): void => {
      if (this.closeActiveKeyboardSurface()) { return; }
      this.actions.onExpand();
    })
  }

  @Builder
  private pcExpandedToolbar() {
    Column() {
      if (this.viewOnly) {
        Row() {
          SymbolGlyph($r('sys.symbol.eye')).fontSize(13).fontColor(['#FFFFFF'])
          Text(t('vnc.vncsessiontoolbar.ffc1d0', undefined, '只读', this.i18nRevision)).fontSize(10).fontColor('#FFFFFF').margin({ left: 5 })
        }
        .height(24).padding({ left: 10, right: 10 })
        .borderRadius({ topLeft: 9, topRight: 9, bottomLeft: 0, bottomRight: 0 })
        .backgroundColor('rgba(20,24,32,0.84)')
      }
      Scroll() {
        Row({ space: 5 }) {
          this.primaryActionButtons(false)
        }
        .padding(6)
        .borderRadius(this.viewOnly ?
          { topLeft: 0, topRight: 0, bottomLeft: 10, bottomRight: 10 } : 10)
        .backgroundColor('rgba(255,255,255,0.94)')
        .shadow({ radius: 8, color: 'rgba(0,0,0,0.24)', offsetY: 2 })
      }
      .width(this.pcExpandedToolbarWidth())
      .height(68)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_up')).fontSize(16).fontColor(['#444444'])
      }
      .width(56).height(28).justifyContent(FlexAlign.Center)
      .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 8, bottomRight: 8 })
      .backgroundColor(REMOTE_SESSION_COLLAPSED_RAIL_BACKGROUND)
      .backdropBlur(16)
      .border({ width: 0.5, color: REMOTE_SESSION_COLLAPSED_RAIL_BORDER })
      .accessibilityText(t('vnc.vncsessiontoolbar.2a712e', undefined, '收起 ', this.i18nRevision) + this.sessionWord + t('vnc.vncsessiontoolbar.23ba76', undefined, ' 会话工具栏', this.i18nRevision))
      .focusable(false).focusOnTouch(false)
      .onClick((): void => { this.actions.onCollapse(); })
    }
    .position({ x: '50%', y: 0 })
    .markAnchor({ x: '50%', y: 0 })
  }

  build() {
    Stack() {
      if (this.deviceClass !== 'pc' && this.sessionRail) {
        SessionRail({
          items: this.railItems(),
          collapsed: this.collapsed,
          side: this.placement.side,
          // The page times 自动收起 for VNC, since it also re-places the rail.
          autoCollapse: false,
          railX: this.placement.railRect.x,
          railY: this.placement.railRect.y,
          railWidth: this.collapsed ? this.mobileHandleWidth() :
            (this.placement.railRect.width > 0 ? this.placement.railRect.width : 68),
          railHeight: this.mobileRailHeight(this.collapsed ? REMOTE_SESSION_COLLAPSED_RAIL_HEIGHT : 350),
          sessionWord: this.sessionWord,
          onItem: (id: string): void => { this.runRailItem(id); },
          onExpand: (): void => {
            if (!this.closeActiveKeyboardSurface()) { this.actions.onExpand(); }
          },
          onCollapse: (): void => { this.actions.onCollapse(); },
          onDrag: (offsetX: number, offsetY: number): void => { this.placementActions.onDrag(offsetX, offsetY); }
        })
      } else if (this.deviceClass !== 'pc') {
        if (this.collapsed) {
          this.mobileCollapsedRail()
        } else {
          this.mobileExpandedRail()
        }
      } else if (this.collapsed) {
        this.pcCollapsedToolbar()
      } else {
        this.pcExpandedToolbar()
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
