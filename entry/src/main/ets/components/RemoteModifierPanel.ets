import { appUiOnAccentText, appUiTint } from '../common/AppUiColorPolicy';
import { SessionGlassTone, sessionGlass } from '../common/SessionGlass';
import { RemoteSessionInputOwner } from '../services/RemoteSessionInputOwner';
/**
 * RemoteModifierPanel.ets — 统一组合键、修饰键与功能键面板
 *
 * 面板只能由会话贴边栏/工具栏唤起。仅面板实体区域拦截命中，面板外
 * 的远端画布保持可操作；标题栏承担拖动手柄，位置由会话页约束并持久化。
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  normalizeRemoteShortcutPlatform,
  RemoteShortcutCategory,
  RemoteShortcutPlatform,
  RemoteShortcutPreset,
  remoteShortcutCategories,
  remoteShortcutCategoryLabel,
  remoteShortcutPresetRenderKey,
  remoteShortcutPresets,
  REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY,
  REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY,
  REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY
} from '../services/RemoteKeyboardSettingsPolicy';
import { RemoteKeyboardSettingsService } from '../services/RemoteKeyboardSettingsService';
import { remoteModifierPanelWidth } from '../services/RemoteFloatingPanelPlacementPolicy';
import { remoteSoftModifierTapNext } from '../services/RemoteSoftKeyboardInputPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { sessionEdgeFade } from '../common/SessionEdgeFade';

const TAG = 'ModifierPanel';
const DOMAIN = 0x0014;
const DRAG_COMMIT_THRESHOLD = 3;

@Component
export struct RemoteModifierPanel {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @Prop visible: boolean = false;
  /** VNC can mount the panel invisibly for one layout pass before revealing it. */
  @Prop prepareOnly: boolean = false;
  @Prop shortcutVisible: boolean = false;
  @Prop attachSide: string = 'right';
  @Prop ctrlLatch: string = 'off';
  @Prop altLatch: string = 'off';
  @Prop shiftLatch: string = 'off';
  @Prop winLatch: string = 'off';
  @Prop fnLayer: boolean = false;
  @Prop panelX: number = 8;
  @Prop panelY: number = 70;
  @Prop shortcutX: number = 8;
  @Prop shortcutY: number = 200;
  /** Parent-derived safe height after toolbars, avoid areas and IME. */
  @Prop maxPanelHeight: number = 480;
  /** Phone edge rails can use the same full-canvas size as Moonlight. */
  @Prop roomyPhoneLayout: boolean = false;
  /** Optional session-surface emphasis; empty keeps the global accent. */
  @Prop emphasisColor: string = '';
  /** Optional per-session platform; empty keeps the persisted global choice. */
  @Prop shortcutPlatformOverride: string = '';
  /** The remote system is known (Mac 高性能): no Windows/macOS switch. */
  @Prop shortcutPlatformFixed: boolean = false;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageLink(REMOTE_KEYBOARD_SHORTCUT_PLATFORM_KEY) shortcutPlatformMode: string = 'windows';
  @StorageLink(REMOTE_KEYBOARD_FUNCTION_KEYS_VISIBLE_KEY) functionKeysVisible: boolean = true;
  @StorageLink(REMOTE_KEYBOARD_CLOSE_AFTER_SHORTCUT_KEY) closeAfterShortcut: boolean = false;

  onClose: () => void = (): void => {};
  onCloseShortcut: () => void = (): void => {};
  onToggleModifier: (mod: string) => void = (_mod: string): void => {};
  onLockModifier: (mod: string) => void = (_mod: string): void => {};
  onToggleFnLayer: () => void = (): void => {};
  /** 功能键点击回调 (Esc/Tab/Del/Enter/F1-F12 等) */
  onKeyTap: (keyCode: number, label: string) => void = (_kc: number, _lb: string): void => {};
  /** 快捷键点击回调 — keyCodes: [modifier, ..., key] → 全部 down → 逆序 up */
  onShortcutTap: (keyCodes: number[], label: string) => void = (_keys: number[], _label: string): void => {};
  /** 主面板拖动结束, 上报父组件持久状态 */
  onPanelPositionChange: (x: number, y: number) => void = (_x: number, _y: number): void => {};
  /** 快捷键面板拖动结束, 上报父组件持久状态 */
  onShortcutPositionChange: (x: number, y: number) => void = (_x: number, _y: number): void => {};
  /** 上报主面板真实布局尺寸，避免父组件按 Fn 状态猜测高度。 */
  onPanelSizeChange: (width: number, height: number) => void =
    (_width: number, _height: number): void => {};
  /** 上报快捷键面板真实布局尺寸。 */
  onShortcutSizeChange: (width: number, height: number) => void =
    (_width: number, _height: number): void => {};
  onShortcutPlatformChange: (platform: RemoteShortcutPlatform) => void =
    (_platform: RemoteShortcutPlatform): void => {};

  @State private panelDragOffsetX: number = 0;
  @State private panelDragOffsetY: number = 0;
  @State private shortcutDragOffsetX: number = 0;
  @State private shortcutDragOffsetY: number = 0;
  @State private panelDragMoved: boolean = false;
  @State private shortcutDragMoved: boolean = false;
  @State private pressedKeyId: string = '';
  @State private panelSection: string = 'shortcuts';
  @State private shortcutCategory: RemoteShortcutCategory = 'editing';
  @State private viewportWidth: number = 360;
  @State private viewportHeight: number = 640;
  private suppressModTapName: string = '';
  private lastModTapAtMs: Map<string, number> = new Map<string, number>();
  private suppressModTapUntilMs: number = 0;

  // ============================================================
  // 内部状态辅助
  // ============================================================

  private getModLatch(mod: string): string {
    if (mod === 'ctrl') {
      return this.ctrlLatch;
    }
    if (mod === 'alt') {
      return this.altLatch;
    }
    if (mod === 'shift') {
      return this.shiftLatch;
    }
    if (mod === 'win') {
      return this.winLatch;
    }
    return 'off';
  }

  private isModActive(mod: string): boolean {
    return this.getModLatch(mod) !== 'off';
  }

  private isModLocked(mod: string): boolean {
    return this.getModLatch(mod) === 'locked';
  }

  private modLabel(mod: string): string {
    if (mod === 'ctrl') {
      return this.shortcutPlatform() === 'macos' ? 'Control' : 'Ctrl';
    }
    if (mod === 'alt') {
      return this.shortcutPlatform() === 'macos' ? 'Option' : 'Alt';
    }
    if (mod === 'shift') {
      return '⇧';
    }
    return this.shortcutPlatform() === 'macos' ? 'Cmd' : 'Win';
  }

  private shortcutPlatform(): RemoteShortcutPlatform {
    return normalizeRemoteShortcutPlatform(
      this.shortcutPlatformOverride.trim().length > 0 ?
        this.shortcutPlatformOverride : this.shortcutPlatformMode);
  }

  private shortcutPlatformLabel(): string {
    return this.shortcutPlatform() === 'macos' ? 'macOS' : 'Windows';
  }

  private selectShortcutPlatform(platform: RemoteShortcutPlatform): void {
    if (this.shortcutPlatformOverride.trim().length > 0) {
      this.onShortcutPlatformChange(platform);
    } else {
      this.shortcutPlatformMode = platform;
      RemoteKeyboardSettingsService.getInstance().saveShortcutPlatform(platform, getContext(this));
    }
    // 首先回到通用编辑键，避免 macOS 桌面分类中合法的
    // Control 组合被误解为平台没有切换。
    this.shortcutCategory = 'editing';
  }

  private visibleShortcutPresets(): Array<RemoteShortcutPreset> {
    return remoteShortcutPresets(this.shortcutPlatform(), this.shortcutCategory);
  }

  private closeUnifiedPanel(): void {
    if (this.visible || this.prepareOnly) { this.onClose(); }
    if (this.shortcutVisible) { this.onCloseShortcut(); }
  }

  private finishShortcutAction(): void {
    if (this.closeAfterShortcut) { this.closeUnifiedPanel(); }
  }

  private panelEffectiveX(): number {
    return this.panelX + this.panelDragOffsetX;
  }

  private panelEffectiveY(): number {
    return this.panelY + this.panelDragOffsetY;
  }

  private shortcutEffectiveX(): number {
    return this.shortcutX + this.shortcutDragOffsetX;
  }

  private shortcutEffectiveY(): number {
    return this.shortcutY + this.shortcutDragOffsetY;
  }

  private updateDragMoved(shortcut: boolean, offsetX: number, offsetY: number): void {
    if (Math.sqrt(offsetX * offsetX + offsetY * offsetY) < DRAG_COMMIT_THRESHOLD) {
      return;
    }
    if (shortcut) {
      this.shortcutDragMoved = true;
    } else {
      this.panelDragMoved = true;
    }
  }

  private finishPanelDrag(shortcut: boolean): void {
    if (shortcut) {
      const x: number = this.shortcutEffectiveX();
      const y: number = this.shortcutEffectiveY();
      const moved: boolean = this.shortcutDragMoved;
      this.shortcutDragMoved = false;
      this.shortcutDragOffsetX = 0;
      this.shortcutDragOffsetY = 0;
      if (moved) {
        this.onShortcutPositionChange(x, y);
      }
      return;
    }
    const x: number = this.panelEffectiveX();
    const y: number = this.panelEffectiveY();
    const moved: boolean = this.panelDragMoved;
    this.panelDragMoved = false;
    this.panelDragOffsetX = 0;
    this.panelDragOffsetY = 0;
    if (moved) {
      this.onPanelPositionChange(x, y);
    }
  }

  private cancelPanelDrag(shortcut: boolean): void {
    if (shortcut) {
      this.shortcutDragMoved = false;
      this.shortcutDragOffsetX = 0;
      this.shortcutDragOffsetY = 0;
      return;
    }
    this.panelDragMoved = false;
    this.panelDragOffsetX = 0;
    this.panelDragOffsetY = 0;
  }

  private isPressed(id: string): boolean {
    return this.pressedKeyId === id;
  }

  private updatePressedKey(id: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.pressedKeyId = id;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.pressedKeyId === id) {
        this.pressedKeyId = '';
      }
    }
  }

  private keyBgFor(id: string, base: string): string {
    return this.isPressed(id) ? this.gt().keyPressed : base;
  }

  private keyBorderFor(id: string, base: string): string {
    return this.isPressed(id) ? this.gt().keyPressed : base;
  }

  private suppressNextModTap(mod: string): void {
    this.suppressModTapName = mod;
    this.suppressModTapUntilMs = Date.now() + 650;
  }

  private shouldSuppressModTap(mod: string): boolean {
    return this.suppressModTapName === mod && Date.now() < this.suppressModTapUntilMs;
  }

  private shortcutPresetRows(): Array<Array<RemoteShortcutPreset>> {
    const items: Array<RemoteShortcutPreset> = this.visibleShortcutPresets();
    const rows: Array<Array<RemoteShortcutPreset>> = [];
    for (let index: number = 0; index < items.length; index += 2) {
      rows.push(items.slice(index, Math.min(index + 2, items.length)));
    }
    return rows;
  }

  // ============================================================
  // 样式：和会话侧栏、面板相同的浅色玻璃，键帽是玻璃上的白色小卡片。
  // ============================================================

  /** Text on the accent fill: white, or dark ink when the user's accent is a pale one. */
  private onActive(): string { return appUiOnAccentText(this.activeColor()); }

  private activeColor(): string {
    return this.emphasisColor.trim().length > 0 ? this.emphasisColor : this.accentColor;
  }

  private keyBg(): string {
    return this.gt().key;
  }

  private keyBorder(): string {
    return this.gt().hairline;
  }

  private modOnceBg(): string {
    return appUiTint(this.activeColor(), 'CC');
  }

  private modOnceBorder(): string {
    return this.activeColor();
  }

  private modLockedBg(): string {
    return this.activeColor();
  }

  private modLockedBorder(): string {
    return appUiTint(this.activeColor(), 'CC');
  }

  private fnActiveBg(): string {
    return 'rgba(48,164,108,0.18)';
  }

  private fnActiveBorder(): string {
    return 'rgba(48,164,108,0.50)';
  }

  private dangerBg(): string {
    return 'rgba(229,72,77,0.12)';
  }

  private dangerBorder(): string {
    return 'rgba(229,72,77,0.34)';
  }

  private panelWidth(): number {
    return remoteModifierPanelWidth(this.breakpoint, this.viewportWidth,
      this.roomyPhoneLayout);
  }

  private panelHeight(): number {
    const availableHeight: number = Number.isFinite(this.maxPanelHeight) ?
      Math.max(1, this.maxPanelHeight) : 480;
    return Math.max(1, Math.min(480, this.viewportHeight - 16, availableHeight));
  }

  // ============================================================
  // @Builder 构建器 — 直接读 @Prop 避免参数缓存陷阱
  // ============================================================

  /** 修饰键按钮 (Ctrl/Alt/Shift/Win) — once/locked 双态 */
  @Builder
  ModKey(mod: string) {
    Stack() {
      Text(this.modLabel(mod))
        .fontSize(12)
        .fontColor(this.isModActive(mod) ? this.onActive() : this.gt().ink)
        .fontWeight(this.isModActive(mod) ? FontWeight.Bold : FontWeight.Normal)
        .height(34)
        .width('100%')
        .textAlign(TextAlign.Center)
        .borderRadius(10)
        .backgroundColor(this.keyBgFor('mod-' + mod, this.isModLocked(mod) ? this.modLockedBg() :
          (this.isModActive(mod) ? this.modOnceBg() : this.keyBg())))
        .border({
          width: this.isModActive(mod) ? 2 : 0.5,
          color: this.keyBorderFor('mod-' + mod, this.isModLocked(mod) ? this.modLockedBorder() :
            (this.isModActive(mod) ? this.modOnceBorder() : this.keyBorder()))
        })
        .shadow({
          radius: this.isPressed('mod-' + mod) ? 20 : (this.isModLocked(mod) ? 18 : (this.isModActive(mod) ? 14 : 6)),
          color: this.isPressed('mod-' + mod) ? 'rgba(0,0,0,0.16)' :
            (this.isModLocked(mod) ? appUiTint(this.activeColor(), '66') :
              (this.isModActive(mod) ? appUiTint(this.activeColor(), '44') : 'rgba(0,0,0,0.08)')),
          offsetY: 1
        })
      if (this.isModLocked(mod)) {
        Text(t('common.remotemodifierpanel.a9e2a2', undefined, '锁', this.i18nRevision))
          .fontSize(7)
          .fontColor('rgba(255,255,255,0.8)')
          .fontWeight(FontWeight.Bold)
          .position({ x: '75%', y: 3 })
      }
    }
    .height(34)
    .layoutWeight(1)
    .margin({ left: 3, right: 3 })
    .scale({ x: this.isPressed('mod-' + mod) ? 0.96 : 1, y: this.isPressed('mod-' + mod) ? 0.96 : 1 })
    .animation({ duration: 80, curve: Curve.EaseOut })
    .onTouch((event: TouchEvent): void => {
      this.updatePressedKey('mod-' + mod, event);
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500 })
          .onAction((): void => {
            hilog.info(DOMAIN, TAG, 'mod long-press → lock: ' + mod);
            this.suppressNextModTap(mod);
            this.sessionInputOwner.runAction((): void => { this.onLockModifier(mod); });
          }),
        TapGesture({ count: 1 })
          .onAction((): void => {
            if (this.shouldSuppressModTap(mod)) {
              hilog.info(DOMAIN, TAG, 'mod tap suppressed after long-press: ' + mod);
              return;
            }
            hilog.info(DOMAIN, TAG, 'mod tap: ' + mod);
            const now: number = Date.now();
            // A second tap right after the one that latched it once keeps it down (双击常驻).
            if (remoteSoftModifierTapNext(this.getModLatch(mod), this.lastModTapAtMs.get(mod) ?? 0, now) === 'locked') {
              this.lastModTapAtMs.delete(mod);
              this.sessionInputOwner.runAction((): void => { this.onLockModifier(mod); });
              return;
            }
            if (this.getModLatch(mod) === 'off') { this.lastModTapAtMs.set(mod, now); }
            else { this.lastModTapAtMs.delete(mod); }
            this.sessionInputOwner.runAction((): void => { this.onToggleModifier(mod); });
          })
      )
    )
  }

  /** Fn 层切换按钮 */
  @Builder
  FnKey() {
    Text('Fn')
      .fontSize(11)
      .fontColor(this.fnLayer ? this.gt().good : this.gt().ink)
      .fontWeight(this.fnLayer ? FontWeight.Bold : FontWeight.Normal)
      .height(34)
      .width(38)
      .textAlign(TextAlign.Center)
      .borderRadius(10)
      .backgroundColor(this.keyBgFor('fn', this.fnLayer ? this.fnActiveBg() : this.keyBg()))
      .border({
        width: this.fnLayer ? 2 : 0.5,
        color: this.keyBorderFor('fn', this.fnLayer ? this.fnActiveBorder() : this.keyBorder())
      })
      .margin({ left: 3, right: 3 })
      .scale({ x: this.isPressed('fn') ? 0.96 : 1, y: this.isPressed('fn') ? 0.96 : 1 })
      .animation({ duration: 80, curve: Curve.EaseOut })
      .onTouch((event: TouchEvent): void => {
        this.updatePressedKey('fn', event);
      })
      .gesture(TapGesture({ count: 1 })
        .onAction((): void => {
          hilog.info(DOMAIN, TAG, 'fn toggle');
          this.onToggleFnLayer();
        }))
  }

  /** 普通动作键 (Esc/Tab/Del/Enter/F1-F12 等) — keyCode=0 时置灰禁用 */
  @Builder
  ActionKey(label: string, keyCode: number) {
    Text(label)
      .fontSize(12)
      .fontColor(keyCode > 0 ? this.gt().ink : this.gt().faint)
      .height(34).layoutWeight(1)
      .textAlign(TextAlign.Center)
      .borderRadius(10)
      .backgroundColor(keyCode > 0 ? this.keyBgFor('key-' + label, this.keyBg()) : this.gt().subtle)
      .border({ width: 0.5, color: keyCode > 0 ? this.keyBorderFor('key-' + label, this.keyBorder()) : this.gt().hairline })
      .margin({ left: 3, right: 3 })
      .scale({ x: this.isPressed('key-' + label) ? 0.96 : 1, y: this.isPressed('key-' + label) ? 0.96 : 1 })
      .animation({ duration: 80, curve: Curve.EaseOut })
      .enabled(keyCode > 0)
      .onTouch((event: TouchEvent): void => {
        if (keyCode > 0) {
          this.updatePressedKey('key-' + label, event);
        }
      })
      .gesture(TapGesture({ count: 1 })
        .onAction((): void => {
          if (keyCode > 0) {
            hilog.info(DOMAIN, TAG, 'action key tap: ' + label);
            this.sessionInputOwner.runAction((): void => { this.onKeyTap(keyCode, label); });
          }
        }))
  }

  /** Enter 键 (强调色) */
  @Builder
  EnterKey() {
    Text('Enter')
      .fontSize(12)
      .fontColor(this.onActive())
      .fontWeight(FontWeight.Medium)
      .height(34).layoutWeight(1)
      .textAlign(TextAlign.Center)
      .borderRadius(10)
      .backgroundColor(this.keyBgFor('key-Enter', this.activeColor()))
      .border({ width: 1, color: this.keyBorderFor('key-Enter', this.activeColor()) })
      .margin({ left: 3, right: 3 })
      .scale({ x: this.isPressed('key-Enter') ? 0.96 : 1, y: this.isPressed('key-Enter') ? 0.96 : 1 })
      .animation({ duration: 80, curve: Curve.EaseOut })
      .onTouch((event: TouchEvent): void => {
        this.updatePressedKey('key-Enter', event);
      })
      .gesture(TapGesture({ count: 1 })
        .onAction((): void => {
          this.sessionInputOwner.runAction((): void => { this.onKeyTap(2054, 'Enter'); });
        }))
  }

  /** 快捷键按钮 (ShortcutSheet 用) — keyCodes 用于 onShortcutTap 回调 */
  @Builder
  ShortcutBtn(label: string, keyCodes: number[]) {
    Text(label)
      .fontSize(11)
      .fontColor(this.gt().ink)
      .fontWeight(FontWeight.Medium)
      .height(34)
      .width('100%')
      .textAlign(TextAlign.Center)
      .borderRadius(10)
      .backgroundColor(this.keyBgFor('shortcut-' + label, this.gt().key))
      .border({ width: 0.5, color: this.keyBorderFor('shortcut-' + label, this.gt().hairline) })
      .scale({ x: this.isPressed('shortcut-' + label) ? 0.96 : 1, y: this.isPressed('shortcut-' + label) ? 0.96 : 1 })
      .animation({ duration: 80, curve: Curve.EaseOut })
      .onTouch((event: TouchEvent): void => {
        this.updatePressedKey('shortcut-' + label, event);
      })
      .gesture(TapGesture({ count: 1 })
        .onAction((): void => {
          hilog.info(DOMAIN, TAG, 'shortcut tap: ' + label);
          this.sessionInputOwner.runAction((): void => { this.onShortcutTap(keyCodes.slice(0), label); });
          this.finishShortcutAction();
        }))
  }

  @Builder
  PresetShortcutBtn(item: RemoteShortcutPreset) {
    Button() {
      Column({ space: 2 }) {
        Text(item.label)
          .fontSize(11).fontWeight(FontWeight.Medium)
          .fontColor(item.dangerous ? this.gt().dangerInk : this.gt().ink)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.chord)
          .fontSize(9)
          .fontColor(item.dangerous ? this.gt().dangerInk : this.gt().ink2)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').justifyContent(FlexAlign.Center)
    }
    .height(46).width('100%').padding({ left: 4, right: 4 })
    .borderRadius(10)
    .backgroundColor(item.dangerous ? this.dangerBg() : this.keyBg())
    .border({ width: item.dangerous ? 1 : 0.5,
      color: item.dangerous ? this.dangerBorder() : this.keyBorder() })
    .accessibilityText(item.label + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + item.chord)
    .onClick((): void => {
      this.sessionInputOwner.runAction((): void => { this.onShortcutTap(item.keyCodes.slice(0), item.chord); });
      this.finishShortcutAction();
    })
  }

  @Builder
  PlatformChoice(platform: RemoteShortcutPlatform, label: string) {
    Button(label)
      .height(34).layoutWeight(1).fontSize(11)
      .fontColor(this.shortcutPlatform() === platform ? this.onActive() : this.gt().ink2)
      .backgroundColor(this.shortcutPlatform() === platform ?
        this.activeColor() : this.gt().subtle)
      .borderRadius(9)
      .onClick((): void => { this.selectShortcutPlatform(platform); })
      .accessibilityText(t('common.remotemodifierpanel.994f9c', undefined, '切换到 ', this.i18nRevision) + label + t('common.remotemodifierpanel.628ad6', undefined, ' 快捷键', this.i18nRevision))
  }

  @Builder
  SectionChoice(section: string, label: string) {
    Text(label)
      .height(32).layoutWeight(1).fontSize(10).textAlign(TextAlign.Center)
      .fontColor(this.panelSection === section ? this.onActive() : this.gt().ink2)
      .fontWeight(this.panelSection === section ? FontWeight.Bold : FontWeight.Normal)
      .borderRadius(9)
      .backgroundColor(this.panelSection === section ?
        this.activeColor() : this.gt().subtle)
      .onClick((): void => {
        if (section !== 'functions' || this.functionKeysVisible) {
          this.panelSection = section;
        }
      })
      .opacity(section === 'functions' && !this.functionKeysVisible ? 0.38 : 1)
      .accessibilityText(section === 'functions' && !this.functionKeysVisible ?
        t('common.remotemodifierpanel.6c0d2b', undefined, '功能键页已在设置中隐藏', this.i18nRevision) : label)
  }

  @Builder
  ShortcutCategoryChoice(category: RemoteShortcutCategory) {
    Text(remoteShortcutCategoryLabel(category))
      .fontSize(9).fontColor(this.shortcutCategory === category ? this.onActive() : this.gt().ink2)
      .height(28).padding({ left: 10, right: 10 }).textAlign(TextAlign.Center)
      .borderRadius(8)
      .backgroundColor(this.shortcutCategory === category ?
        this.activeColor() : this.gt().subtle)
      .onClick((): void => { this.shortcutCategory = category; })
  }

  /** Ctrl+Alt+Del 危险动作按钮 */
  @Builder
  DangerShortcut() {
    Text('Ctrl + Alt + Del')
      .fontSize(11)
      .fontColor(this.gt().dangerInk)
      .fontWeight(FontWeight.Bold)
      .height(34)
      .width('100%')
      .textAlign(TextAlign.Center)
      .borderRadius(10)
      .backgroundColor(this.keyBgFor('shortcut-CtrlAltDel', this.dangerBg()))
      .border({ width: 1, color: this.keyBorderFor('shortcut-CtrlAltDel', this.dangerBorder()) })
      .scale({ x: this.isPressed('shortcut-CtrlAltDel') ? 0.96 : 1, y: this.isPressed('shortcut-CtrlAltDel') ? 0.96 : 1 })
      .animation({ duration: 80, curve: Curve.EaseOut })
      .onTouch((event: TouchEvent): void => {
        this.updatePressedKey('shortcut-CtrlAltDel', event);
      })
      .gesture(TapGesture({ count: 1 })
        .onAction((): void => {
          hilog.info(DOMAIN, TAG, 'danger shortcut: Ctrl+Alt+Del');
          // Ctrl+Alt+Del = 2072, 2045, 2071
          this.sessionInputOwner.runAction((): void => { this.onShortcutTap([2072, 2045, 2071], 'Ctrl+Alt+Del'); });
          this.finishShortcutAction();
        }))
  }

  @Builder
  PanelDragArea(label: string, shortcut: boolean) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor(this.gt().ink)
        .fontWeight(FontWeight.Medium)
      Blank()
      Text('⋮⋮')
        .fontSize(12)
        .fontColor(this.gt().soft)
    }
    .height(44)
    .layoutWeight(1)
    .padding({ left: 6, right: 8 })
    .accessibilityText(label + t('common.remotemodifierpanel.5827f0', undefined, '，按住并拖动可移动面板', this.i18nRevision))
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .priorityGesture(
      PanGesture({ direction: PanDirection.All, fingers: 1, distance: 3 })
        .onActionStart((_event: GestureEvent): void => {
          if (shortcut) {
            this.shortcutDragMoved = false;
            this.shortcutDragOffsetX = 0;
            this.shortcutDragOffsetY = 0;
          } else {
            this.panelDragMoved = false;
            this.panelDragOffsetX = 0;
            this.panelDragOffsetY = 0;
          }
        })
        .onActionUpdate((event: GestureEvent): void => {
          if (shortcut) {
            this.shortcutDragOffsetX = event.offsetX;
            this.shortcutDragOffsetY = event.offsetY;
          } else {
            this.panelDragOffsetX = event.offsetX;
            this.panelDragOffsetY = event.offsetY;
          }
          this.updateDragMoved(shortcut, event.offsetX, event.offsetY);
        })
        .onActionEnd((_event: GestureEvent): void => { this.finishPanelDrag(shortcut); })
        .onActionCancel((): void => { this.cancelPanelDrag(shortcut); })
    )
  }

  // ============================================================
  // Fn 层键码 (HarmonyOS keyCode)
  // ============================================================
  private static readonly KEY_F1 = 2090;
  private static readonly KEY_F2 = 2091;
  private static readonly KEY_F3 = 2092;
  private static readonly KEY_F4 = 2093;
  private static readonly KEY_F5 = 2094;
  private static readonly KEY_F6 = 2095;
  private static readonly KEY_F7 = 2096;
  private static readonly KEY_F8 = 2097;
  private static readonly KEY_F9 = 2098;
  private static readonly KEY_F10 = 2099;
  private static readonly KEY_F11 = 2100;
  private static readonly KEY_F12 = 2101;
  private static readonly KEY_F13 = 2816;
  private static readonly KEY_F14 = 2817;
  private static readonly KEY_F15 = 2818;
  private static readonly KEY_F16 = 2819;
  private static readonly KEY_F17 = 2820;
  private static readonly KEY_F18 = 2821;
  private static readonly KEY_F19 = 2822;
  private static readonly KEY_F20 = 2823;
  private static readonly KEY_F21 = 2824;
  private static readonly KEY_F22 = 2825;
  private static readonly KEY_F23 = 2826;
  private static readonly KEY_F24 = 2827;
  private static readonly KEY_HOME = 2081;
  private static readonly KEY_END = 2082;
  private static readonly KEY_PAGE_UP = 2068;
  private static readonly KEY_PAGE_DOWN = 2069;
  private static readonly KEY_ESC = 2070;
  private static readonly KEY_TAB = 2049;
  private static readonly KEY_BACKSPACE = 2055;
  private static readonly KEY_FORWARD_DELETE = 2071;
  private static readonly KEY_ENTER = 2054;
  private static readonly KEY_SPACE = 2050;
  private static readonly KEY_UP = 2012;
  private static readonly KEY_DOWN = 2013;
  private static readonly KEY_LEFT = 2014;
  private static readonly KEY_RIGHT = 2015;
  private static readonly KEY_MENU = 2067;
  private static readonly KEY_CAPS_LOCK = 2074;
  private static readonly KEY_SCROLL_LOCK = 2075;
  private static readonly KEY_SYSRQ = 2079;
  private static readonly KEY_BREAK = 2080;
  private static readonly KEY_INSERT = 2083;

  @Builder
  ShortcutLibrary() {
    Column() {
      if (!this.shortcutPlatformFixed) {
        Row({ space: 6 }) {
          this.PlatformChoice('windows', 'Windows · Ctrl')
          this.PlatformChoice('macos', 'macOS · Cmd')
        }.width('100%').margin({ bottom: 7 })
      }
      Scroll() {
        Row({ space: 5 }) {
          ForEach(remoteShortcutCategories(), (category: RemoteShortcutCategory): void => {
            this.ShortcutCategoryChoice(category)
          }, (category: RemoteShortcutCategory): string => category)
        }
      }
      .width('100%').height(30).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .margin({ bottom: 7 })
      Column({ space: 6 }) {
        ForEach(this.shortcutPresetRows(), (row: Array<RemoteShortcutPreset>): void => {
          Row({ space: 6 }) {
            ForEach(row, (item: RemoteShortcutPreset): void => {
              Column() { this.PresetShortcutBtn(item) }.layoutWeight(1)
            }, (item: RemoteShortcutPreset): string =>
              remoteShortcutPresetRenderKey(this.shortcutPlatform(), item))
            if (row.length < 2) { Blank().height(46).layoutWeight(1) }
          }.width('100%')
        })
      }.width('100%')
    }.width('100%')
  }

  @Builder
  FunctionKeyLibrary() {
    Column({ space: 5 }) {
        Row() {
          this.ActionKey('F1', RemoteModifierPanel.KEY_F1)
          this.ActionKey('F2', RemoteModifierPanel.KEY_F2)
          this.ActionKey('F3', RemoteModifierPanel.KEY_F3)
          this.ActionKey('F4', RemoteModifierPanel.KEY_F4)
        }.width('100%')
        Row() {
          this.ActionKey('F5', RemoteModifierPanel.KEY_F5)
          this.ActionKey('F6', RemoteModifierPanel.KEY_F6)
          this.ActionKey('F7', RemoteModifierPanel.KEY_F7)
          this.ActionKey('F8', RemoteModifierPanel.KEY_F8)
        }.width('100%')
        Row() {
          this.ActionKey('F9', RemoteModifierPanel.KEY_F9)
          this.ActionKey('F10', RemoteModifierPanel.KEY_F10)
          this.ActionKey('F11', RemoteModifierPanel.KEY_F11)
          this.ActionKey('F12', RemoteModifierPanel.KEY_F12)
        }.width('100%')
        Row() {
          this.ActionKey('F13', RemoteModifierPanel.KEY_F13)
          this.ActionKey('F14', RemoteModifierPanel.KEY_F14)
          this.ActionKey('F15', RemoteModifierPanel.KEY_F15)
          this.ActionKey('F16', RemoteModifierPanel.KEY_F16)
        }.width('100%')
        Row() {
          this.ActionKey('F17', RemoteModifierPanel.KEY_F17)
          this.ActionKey('F18', RemoteModifierPanel.KEY_F18)
          this.ActionKey('F19', RemoteModifierPanel.KEY_F19)
          this.ActionKey('F20', RemoteModifierPanel.KEY_F20)
        }.width('100%')
        if (this.shortcutPlatform() === 'windows') {
          Row() {
            this.ActionKey('F21', RemoteModifierPanel.KEY_F21)
            this.ActionKey('F22', RemoteModifierPanel.KEY_F22)
            this.ActionKey('F23', RemoteModifierPanel.KEY_F23)
            this.ActionKey('F24', RemoteModifierPanel.KEY_F24)
          }.width('100%')
        }
        Row() {
          this.ActionKey('Home', RemoteModifierPanel.KEY_HOME)
          this.ActionKey('End', RemoteModifierPanel.KEY_END)
          this.ActionKey('PgUp', RemoteModifierPanel.KEY_PAGE_UP)
          this.ActionKey('PgDn', RemoteModifierPanel.KEY_PAGE_DOWN)
        }.width('100%')
        Row() {
          this.ActionKey('Ins', RemoteModifierPanel.KEY_INSERT)
          this.ActionKey('Del', RemoteModifierPanel.KEY_FORWARD_DELETE)
          this.ActionKey('PrtSc', RemoteModifierPanel.KEY_SYSRQ)
          this.ActionKey('Pause', RemoteModifierPanel.KEY_BREAK)
        }.width('100%')
        Row() {
          this.ActionKey(t('common.remotemodifierpanel.2ee245', undefined, '⌫ 退格', this.i18nRevision), RemoteModifierPanel.KEY_BACKSPACE)
          this.ActionKey('Space', RemoteModifierPanel.KEY_SPACE)
          this.ActionKey('Caps', RemoteModifierPanel.KEY_CAPS_LOCK)
          this.ActionKey('Scroll', RemoteModifierPanel.KEY_SCROLL_LOCK)
        }.width('100%')
        Row() {
          this.ActionKey('Menu', RemoteModifierPanel.KEY_MENU)
          this.ActionKey('', 0)
          this.ActionKey('', 0)
          this.ActionKey('', 0)
        }.width('100%')
    }.width('100%')
  }

  @Builder
  DirectionKeyLibrary() {
    Column({ space: 6 }) {
      Row() {
        this.ActionKey('', 0)
        this.ActionKey('↑', RemoteModifierPanel.KEY_UP)
        this.ActionKey('', 0)
      }.width('100%')
      Row() {
        this.ActionKey('←', RemoteModifierPanel.KEY_LEFT)
        this.ActionKey('↓', RemoteModifierPanel.KEY_DOWN)
        this.ActionKey('→', RemoteModifierPanel.KEY_RIGHT)
      }.width('100%')
    }.width('100%').padding({ top: 8, bottom: 8 })
  }

  build() {
    Column() {
      if (this.visible || this.prepareOnly || this.shortcutVisible) {
        Column() {
          Row() {
            this.PanelDragArea(t('common.remotemodifierpanel.cdb784', undefined, '组合键与功能键', this.i18nRevision), this.shortcutVisible && !this.visible)
            Button() {
              SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2])
            }
            .width(30).height(30).padding(0).borderRadius(15).margin({ left: 7, right: 3 })
            .backgroundColor(this.gt().track)
            .onClick((): void => { this.closeUnifiedPanel(); })
            .accessibilityText(t('common.remotemodifierpanel.beb66a', undefined, '关闭组合键与功能键面板', this.i18nRevision))
          }.width('100%').margin({ bottom: 4 })

          Scroll() {
            Column() {
              Row() {
                if (this.shortcutPlatform() === 'macos') {
                  this.ModKey('win')
                  this.ModKey('alt')
                  this.ModKey('shift')
                  this.ModKey('ctrl')
                } else {
                  this.ModKey('ctrl')
                  this.ModKey('alt')
                  this.ModKey('shift')
                  this.ModKey('win')
                }
                this.FnKey()
              }.width('100%').justifyContent(FlexAlign.SpaceEvenly)

              Row() {
                this.ActionKey('Esc', RemoteModifierPanel.KEY_ESC)
                this.ActionKey('Tab', RemoteModifierPanel.KEY_TAB)
                this.ActionKey(t('common.remotemodifierpanel.2ee245', undefined, '⌫ 退格', this.i18nRevision), RemoteModifierPanel.KEY_BACKSPACE)
                this.EnterKey()
              }.width('100%').justifyContent(FlexAlign.SpaceEvenly).margin({ top: 6 })

              Row({ space: 5 }) {
                this.SectionChoice('shortcuts', t('common.remotemodifierpanel.31e331', undefined, '快捷键', this.i18nRevision))
                this.SectionChoice('functions', t('common.remotemodifierpanel.4e5202', undefined, '功能键', this.i18nRevision))
                this.SectionChoice('directions', t('common.remotemodifierpanel.092aaa', undefined, '方向键', this.i18nRevision))
              }.width('100%').margin({ top: 9, bottom: 8 })

              if (this.panelSection === 'functions' && this.functionKeysVisible) {
                this.FunctionKeyLibrary()
              } else if (this.panelSection === 'directions') {
                this.DirectionKeyLibrary()
              } else {
                this.ShortcutLibrary()
              }
            }.width('100%').padding({ bottom: 14 })
          }
          .width('100%').layoutWeight(1).scrollable(ScrollDirection.Vertical).fadingEdge(true, sessionEdgeFade())
          .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
        }
        .width(this.panelWidth()).height(this.panelHeight()).padding(10).borderRadius(22)
        .backgroundEffect(this.gt().effect)
        .linearGradient(this.gt().sheen)
        .border(this.gt().rim)
        .shadow(this.gt().shadow)
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({
          x: this.attachSide === 'right' ? 48 : -48, y: 0
        })).animation({ duration: 180, curve: Curve.EaseOut }))
        .position({
          x: this.shortcutVisible && !this.visible ? this.shortcutEffectiveX() : this.panelEffectiveX(),
          y: this.shortcutVisible && !this.visible ? this.shortcutEffectiveY() : this.panelEffectiveY()
        })
        .opacity(this.prepareOnly ? 0 : 1)
        .hitTestBehavior(this.prepareOnly ? HitTestMode.None : HitTestMode.BLOCK_HIERARCHY)
        .onAreaChange((_old: Area, next: Area): void => {
          const width: number = next.width as number;
          const height: number = next.height as number;
          if (Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0) {
            if (this.shortcutVisible && !this.visible) {
              this.onShortcutSizeChange(width, height);
            } else {
              this.onPanelSizeChange(width, height);
            }
          }
        })
      }
    }
    .width('100%').height('100%')
    .backgroundColor(Color.Transparent)
    // 根容器只负责定位，不占用面板外的命中区域；面板自身仍使用
    // BLOCK_HIERARCHY，保证其下方连接画面不会收到触控。
    .hitTestBehavior((this.visible || this.shortcutVisible) && !this.prepareOnly ?
      HitTestMode.Transparent : HitTestMode.None)
    .onAreaChange((_old: Area, next: Area): void => {
      const width: number = next.width as number;
      const height: number = next.height as number;
      if (Number.isFinite(width) && width > 0 &&
        Math.abs(width - this.viewportWidth) >= 1) {
        this.viewportWidth = width;
      }
      if (Number.isFinite(height) && height > 0 &&
        Math.abs(height - this.viewportHeight) >= 1) {
        this.viewportHeight = height;
      }
    })
  }
}
