/**
 * RemoteWindowsKeyboard.ets — 模拟实体键盘的软键盘（Windows / Mac；RDP / RustDesk）
 *
 * 键位来自 RemoteSoftKeyboardLayout；修饰键锁存与组合键面板共用页面状态，本组件
 * 只上报手势结果。普通键跟手按下/抬起，按住 0.5s 后连发；Fn 只在本机切换键码。
 * 面板用 BLOCK_HIERARCHY：点按键盘的手指不会落到下面的远端画布。
 * 手机固定贴底；Pad/PC 可浮动、缩放。
 * 浮动、缩放与画面上移等设置在设置卡片里修改，本组件随设置修订号重新读取。
 */
import { appUiTint } from '../common/AppUiColorPolicy';
import { RemoteKeyboardBall } from './RemoteKeyboardBall';
import { vibrator } from '@kit.SensorServiceKit';
import { RemoteSessionInputOwner } from '../services/RemoteSessionInputOwner';
import {
  normalizeRemoteSoftKeyboardDeviceClass,
  normalizeRemoteSoftKeyboardFamily,
  normalizeRemoteSoftKeyboardScale,
  REMOTE_SOFT_KEYBOARD_CHROME_HEIGHT,
  REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY,
  REMOTE_SOFT_KEYBOARD_SIDE_PADDING,
  RemoteSoftKeyDef,
  RemoteSoftKeyLegend,
  RemoteSoftKeyboardDeviceClass,
  RemoteSoftKeyboardFamily,
  RemoteSoftKeyboardLayout,
  RemoteSoftKeyboardLayoutId,
  RemoteSoftKeyboardMetrics,
  remoteSoftKeyboardFamilyLabel,
  remoteSoftKeyboardFloatingAllowed,
  remoteSoftKeyboardFloatingKey,
  remoteSoftKeyboardLayout,
  remoteSoftKeyboardLayoutKey,
  remoteSoftKeyboardLayoutLabel,
  remoteSoftKeyboardRequestedLayout,
  remoteSoftKeyboardScaleKey,
  remoteSoftKeyCode,
  resolveRemoteSoftKeyboardMetrics,
  resolveRemoteSoftKeyLegend,
  shortLabelFor
} from '../services/RemoteSoftKeyboardLayout';
import {
  DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE,
  normalizeRemoteSoftModifierTapMode,
  REMOTE_SOFT_KEY_LONG_PRESS_MS,
  REMOTE_SOFT_KEY_REPEAT_DELAY_MS,
  REMOTE_SOFT_KEY_REPEAT_INTERVAL_MS,
  REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY,
  RemoteSoftLatch,
  RemoteSoftLongPressAction,
  RemoteSoftModifierRelease,
  RemoteSoftModifierTapMode,
  RemoteSoftModifierTracker
} from '../services/RemoteSoftKeyboardInputPolicy';
import { RemoteKeyboardSettingsService } from '../services/RemoteKeyboardSettingsService';
import { AppToastKind, appToast } from './ui/AppFeedback';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const FLOATING_MARGIN: number = 8;

@Component
export struct RemoteWindowsKeyboard {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @Prop ctrlLatch: string = 'off';
  @Prop altLatch: string = 'off';
  @Prop shiftLatch: string = 'off';
  @Prop winLatch: string = 'off';
  /** 'windows' | 'mac' */
  @Prop @Watch('onFamilyChange') family: string = 'windows';
  /** 'phone' | 'pad' | 'pc' */
  @Prop deviceClass: string = 'phone';
  @Prop viewportWidth: number = 360;
  @Prop viewportHeight: number = 640;
  /** Width kept free at the right edge for a session rail handle (docked only). */
  @Prop rightInset: number = 0;
  /** System navigation area under the keyboard. */
  @Prop bottomInset: number = 0;
  /** A Windows keyboard on a macOS peer: Win/Alt legends read Cmd/Opt. */
  @Prop macLabels: boolean = false;
  @Prop shortcutsOpen: boolean = false;
  /** Caps Lock is on: the Caps Lock key lights up, like the LED on a real keyboard. */
  @Prop capsLockOn: boolean = false;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp(REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY) @Watch('reloadSettings') settingsRevision: number = 0;

  onModifierLatch: (modifier: string, latch: string) => void = (_m: string, _l: string): void => {};
  onKeyDown: (keyCode: number) => void = (_k: number): void => {};
  onKeyRepeat: (keyCode: number) => void = (_k: number): void => {};
  onKeyUp: (keyCode: number) => void = (_k: number): void => {};
  /** A light tap on a modifier: press that key alone once (Shift 中/英, Win 开始菜单…). */
  onSendModifierTap: (modifier: string) => void = (_m: string): void => {};
  onClose: () => void = (): void => {};
  onOpenShortcuts: () => void = (): void => {};
  onOpenTextInput: () => void = (): void => {};
  onOpenSettings: () => void = (): void => {};
  /** Height the docked keyboard covers at the bottom (vp); 0 while floating. */
  onDockedHeightChange: (height: number) => void = (_h: number): void => {};

  @State private fnLatch: string = 'off';
  @State private pressed: Array<string> = [];
  @State private storedLayout: string = '65f';
  @State private floating: boolean = false;
  @State private keyboardScale: number = 1;
  @State private modifierTapMode: RemoteSoftModifierTapMode = DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE;
  @State private floatX: number = -1;
  @State private floatY: number = -1;
  @State private dragX: number = 0;
  @State private dragY: number = 0;
  @State private bubbleKeyId: string = '';
  /** 收起：键盘变成可拖动的悬浮球，轻点恢复。 */
  @State private collapsed: boolean = false;
  @State private ballX: number = -1;
  @State private ballY: number = -1;

  private tracker: RemoteSoftModifierTracker = new RemoteSoftModifierTracker();
  private keyDownCodes: Map<string, number> = new Map<string, number>();
  private repeatTimers: Map<string, number> = new Map<string, number>();
  private longPressTimers: Map<string, number> = new Map<string, number>();
  private cachedLayout: RemoteSoftKeyboardLayout | null = null;
  private cachedMetricsKey: string = '';
  private cachedMetrics: RemoteSoftKeyboardMetrics | null = null;
  private lastReportedDockedHeight: number = -1;
  private fnBeforePress: string = 'off';

  aboutToAppear(): void {
    this.reloadSettings();
  }

  aboutToDisappear(): void {
    this.releaseEverything();
    this.onDockedHeightChange(0);
  }

  private reloadSettings(): void {
    const deviceClass: RemoteSoftKeyboardDeviceClass = this.cls();
    this.storedLayout = AppStorage.get<string>(remoteSoftKeyboardLayoutKey(deviceClass, this.fam())) ?? '';
    const floating: boolean = remoteSoftKeyboardFloatingAllowed(deviceClass) &&
      (AppStorage.get<boolean>(remoteSoftKeyboardFloatingKey(deviceClass)) ?? false);
    if (floating !== this.floating) {
      this.floating = floating;
      this.floatX = -1;
      this.floatY = -1;
      this.lastReportedDockedHeight = floating ? 0 : -1;
      if (floating) { this.onDockedHeightChange(0); }
    }
    this.keyboardScale = normalizeRemoteSoftKeyboardScale(
      AppStorage.get<number>(remoteSoftKeyboardScaleKey(deviceClass)) ?? 1);
    this.modifierTapMode = normalizeRemoteSoftModifierTapMode(
      AppStorage.get<string>(REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY));
    this.tracker.setTapMode(this.modifierTapMode);
  }

  private onFamilyChange(): void {
    this.releaseEverything();
    this.fnLatch = 'off';
    this.reloadSettings();
  }

  // ============================================================
  // 状态
  // ============================================================

  private cls(): RemoteSoftKeyboardDeviceClass {
    return normalizeRemoteSoftKeyboardDeviceClass(this.deviceClass);
  }

  private fam(): RemoteSoftKeyboardFamily {
    return normalizeRemoteSoftKeyboardFamily(this.family);
  }

  private requestedLayout(): RemoteSoftKeyboardLayoutId {
    return remoteSoftKeyboardRequestedLayout(this.storedLayout, this.fam());
  }

  private isFloating(): boolean {
    return this.floating && remoteSoftKeyboardFloatingAllowed(this.cls());
  }

  private availableWidth(): number {
    const viewport: number = Math.max(1, this.viewportWidth);
    if (this.isFloating()) {
      const maxFloating: number = Math.max(1, viewport - FLOATING_MARGIN * 2);
      // Keep narrow 30% floating widths usable on split-screen Pads / small PC windows so header controls never clip.
      return Math.min(maxFloating, Math.max(248, maxFloating * this.keyboardScale));
    }
    return Math.max(1, viewport - Math.max(0, this.rightInset));
  }

  private metrics(): RemoteSoftKeyboardMetrics {
    const key: string = this.requestedLayout() + '|' + Math.round(this.availableWidth()).toString() + '|' +
      Math.round(this.viewportWidth).toString() + '|' + Math.round(this.viewportHeight).toString() + '|' + this.cls();
    if (this.cachedMetrics === null || key !== this.cachedMetricsKey) {
      this.cachedMetricsKey = key;
      this.cachedMetrics = resolveRemoteSoftKeyboardMetrics(this.requestedLayout(), this.availableWidth(),
        this.viewportWidth, this.viewportHeight, this.cls());
    }
    return this.cachedMetrics;
  }

  private layout(): RemoteSoftKeyboardLayout {
    const id: RemoteSoftKeyboardLayoutId = this.metrics().layoutId;
    if (this.cachedLayout === null || this.cachedLayout.id !== id) {
      this.cachedLayout = remoteSoftKeyboardLayout(id);
    }
    return this.cachedLayout;
  }

  private latchOf(modifier: string): string {
    if (modifier === 'ctrl') { return this.ctrlLatch; }
    if (modifier === 'alt') { return this.altLatch; }
    if (modifier === 'shift') { return this.shiftLatch; }
    if (modifier === 'win') { return this.winLatch; }
    if (modifier === 'fn') { return this.fnLatch; }
    return 'off';
  }

  private applyLatch(modifier: string, latch: RemoteSoftLatch): void {
    if (modifier === 'fn') {
      this.fnLatch = latch;
      return;
    }
    this.sessionInputOwner.runAction((): void => { this.onModifierLatch(modifier, latch); });
  }

  private isPressed(id: string): boolean {
    return this.pressed.indexOf(id) >= 0;
  }

  private markPressed(id: string, down: boolean): void {
    const index: number = this.pressed.indexOf(id);
    if (down && index < 0) {
      this.pressed = this.pressed.concat([id]);
    } else if (!down && index >= 0) {
      const next: Array<string> = this.pressed.slice();
      next.splice(index, 1);
      this.pressed = next;
    }
  }

  private feedback(): void {
    try {
      vibrator.startVibration({ type: 'preset', effectId: 'haptic.effect.soft', count: 1, intensity: 50 },
        { usage: 'touch' });
    } catch (_error) { /* 设备不支持/无权限静默 */ }
  }

  // ============================================================
  // 普通键：跟手按下/抬起，按住连发
  // ============================================================

  private normalDown(key: RemoteSoftKeyDef): void {
    if (this.keyDownCodes.has(key.id)) { return; }
    this.tracker.noteChord();
    const code: number = remoteSoftKeyCode(key, this.fnLatch !== 'off');
    if (code <= 0) { return; }
    this.keyDownCodes.set(key.id, code);
    this.markPressed(key.id, true);
    if (this.cls() === 'phone') { this.bubbleKeyId = key.id; }
    this.feedback();
    this.sessionInputOwner.runAction((): void => { this.onKeyDown(code); });
    if (this.fnLatch === 'once') { this.fnLatch = 'off'; }
    if (key.repeatable) {
      const delay: number = setTimeout((): void => {
        if (!this.keyDownCodes.has(key.id)) { return; }
        const interval: number = setInterval((): void => {
          if (!this.keyDownCodes.has(key.id)) { this.stopRepeat(key.id); return; }
          this.sessionInputOwner.runAction((): void => { this.onKeyRepeat(code); });
        }, REMOTE_SOFT_KEY_REPEAT_INTERVAL_MS);
        this.repeatTimers.set(key.id, interval);
      }, REMOTE_SOFT_KEY_REPEAT_DELAY_MS);
      this.repeatTimers.set(key.id, delay);
    }
  }

  private normalUp(key: RemoteSoftKeyDef): void {
    this.stopRepeat(key.id);
    if (this.bubbleKeyId === key.id) { this.bubbleKeyId = ''; }
    this.markPressed(key.id, false);
    const code: number | undefined = this.keyDownCodes.get(key.id);
    if (code === undefined) { return; }
    this.keyDownCodes.delete(key.id);
    // A release is cleanup: it must reach the page even while an overlay holds input.
    this.onKeyUp(code);
  }

  private stopRepeat(id: string): void {
    const timer: number | undefined = this.repeatTimers.get(id);
    if (timer !== undefined) {
      clearTimeout(timer);
      clearInterval(timer);
      this.repeatTimers.delete(id);
    }
  }

  // ============================================================
  // 修饰键：默认单击锁一次（可切轻点发单键）、长按常驻锁定、按住组合
  // ============================================================

  private modifierDown(key: RemoteSoftKeyDef): void {
    if (this.tracker.pressed(key.modifier)) {
      // A prior TouchType.Up was missed by the system; clear the stale press so tapping can always unlock.
      const staleTimer: number | undefined = this.longPressTimers.get(key.modifier);
      if (staleTimer !== undefined) {
        clearTimeout(staleTimer);
        this.longPressTimers.delete(key.modifier);
      }
      this.tracker.cancel(key.modifier);
      if (this.latchOf(key.modifier) === 'held') {
        this.markPressed(key.id, false);
        this.applyLatch(key.modifier, 'off');
        return;
      }
    }
    this.markPressed(key.id, true);
    this.feedback();
    if (key.modifier === 'fn') { this.fnBeforePress = this.fnLatch; }
    const shown: RemoteSoftLatch = this.tracker.begin(key.modifier, this.latchOf(key.modifier), Date.now());
    this.applyLatch(key.modifier, shown);
    const timer: number = setTimeout((): void => {
      this.longPressTimers.delete(key.modifier);
      const action: RemoteSoftLongPressAction = this.tracker.longPress(key.modifier);
      if (action === 'lock') {
        this.feedback();
        this.applyLatch(key.modifier, 'locked');
      }
    }, REMOTE_SOFT_KEY_LONG_PRESS_MS);
    this.longPressTimers.set(key.modifier, timer);
  }

  private modifierUp(key: RemoteSoftKeyDef, cancelled: boolean): void {
    this.markPressed(key.id, false);
    const timer: number | undefined = this.longPressTimers.get(key.modifier);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.longPressTimers.delete(key.modifier);
    }
    if (!this.tracker.pressed(key.modifier)) { return; }
    if (cancelled) {
      this.applyLatch(key.modifier, this.tracker.cancel(key.modifier));
      return;
    }
    const release: RemoteSoftModifierRelease = this.tracker.end(key.modifier, Date.now());
    if (!release.tap) {
      this.applyLatch(key.modifier, release.latch);
      return;
    }
    if (key.modifier === 'fn') {
      // Fn is local: a tap switches the Fn layer on for the next key, or off again.
      this.fnLatch = this.fnBeforePress === 'once' ? 'off' : 'once';
      return;
    }
    this.applyLatch(key.modifier, 'off');
    const modifier: string = key.modifier;
    this.sessionInputOwner.runAction((): void => { this.onSendModifierTap(modifier); });
  }

  private handleTouch(key: RemoteSoftKeyDef, event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      if (key.modifier === '') { this.normalDown(key); } else { this.modifierDown(key); }
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (key.modifier === '') { this.normalUp(key); } else { this.modifierUp(key, event.type === TouchType.Cancel); }
    }
    event.stopPropagation();
  }

  /** Lift every finger: keys up, held modifiers back to where they were, timers stopped. */
  private releaseEverything(): void {
    const layout: RemoteSoftKeyboardLayout | null = this.cachedLayout;
    if (layout !== null) {
      for (const key of layout.keys) {
        if (key.modifier === '') {
          if (this.keyDownCodes.has(key.id)) { this.normalUp(key); }
        } else if (this.tracker.pressed(key.modifier)) {
          this.modifierUp(key, true);
        }
      }
    }
    this.keyDownCodes.forEach((code: number): void => { this.onKeyUp(code); });
    this.keyDownCodes.clear();
    this.repeatTimers.forEach((timer: number): void => { clearTimeout(timer); clearInterval(timer); });
    this.repeatTimers.clear();
    this.longPressTimers.forEach((timer: number): void => { clearTimeout(timer); });
    this.longPressTimers.clear();
    this.tracker.clear();
    this.pressed = [];
    this.bubbleKeyId = '';
  }

  // ============================================================
  // 配列与浮动位置
  // ============================================================

  private panelWidth(): number {
    return this.metrics().width + REMOTE_SOFT_KEYBOARD_SIDE_PADDING * 2;
  }

  private panelHeight(): number {
    return this.metrics().height + REMOTE_SOFT_KEYBOARD_CHROME_HEIGHT;
  }

  private clampFloatX(x: number): number {
    return Math.max(FLOATING_MARGIN, Math.min(x, this.viewportWidth - this.panelWidth() - FLOATING_MARGIN));
  }

  private clampFloatY(y: number): number {
    return Math.max(FLOATING_MARGIN, Math.min(y,
      this.viewportHeight - this.bottomInset - this.panelHeight() - FLOATING_MARGIN));
  }

  private floatingX(): number {
    const base: number = this.floatX >= 0 ? this.floatX : (this.viewportWidth - this.panelWidth()) / 2;
    return this.clampFloatX(base + this.dragX);
  }

  private floatingY(): number {
    const base: number = this.floatY >= 0 ? this.floatY :
      this.viewportHeight - this.bottomInset - this.panelHeight() - 24;
    return this.clampFloatY(base + this.dragY);
  }

  private collapse(): void {
    this.releaseEverything();
    // Release any locked/once modifiers before collapsing to the floating ball so a forgotten Shift
    // never stays held down on the remote host while the keyboard is hidden.
    const modifiers: Array<string> = ['ctrl', 'alt', 'shift', 'win'];
    for (const mod of modifiers) {
      if (this.latchOf(mod) !== 'off') { this.applyLatch(mod, 'off'); }
    }
    this.fnLatch = 'off';
    this.collapsed = true;
    this.lastReportedDockedHeight = 0;
    this.onDockedHeightChange(0);
  }

  private expand(): void {
    this.collapsed = false;
    this.lastReportedDockedHeight = -1;
  }

  private reportDockedHeight(height: number): void {
    if (this.collapsed) { return; }
    const docked: number = this.isFloating() ? 0 : Math.max(0, height + this.bottomInset);
    if (Math.abs(docked - this.lastReportedDockedHeight) < 0.5) { return; }
    this.lastReportedDockedHeight = docked;
    this.onDockedHeightChange(docked);
  }

  // ============================================================
  // 外观
  // ============================================================

  private keyLabel(key: RemoteSoftKeyDef): string {
    if (this.fnLatch !== 'off' && key.fnLabel.length > 0) { return key.fnLabel; }
    if (this.macLabels && this.fam() === 'windows') {
      if (key.modifier === 'win') { return 'Cmd'; }
      if (key.modifier === 'alt') { return 'Opt'; }
    }
    return key.label;
  }

  private keyShortLabel(key: RemoteSoftKeyDef): string {
    return this.fnLatch !== 'off' && key.fnLabel.length > 0 ? shortLabelFor(key.fnLabel) : key.shortLabel;
  }

  private keyShiftLabel(key: RemoteSoftKeyDef): string {
    return this.fnLatch !== 'off' && key.fnLabel.length > 0 ? '' : key.shiftLabel;
  }

  private keyWidth(key: RemoteSoftKeyDef): number {
    return Math.max(1, key.w * this.metrics().unitW - 3);
  }

  private keyHeight(key: RemoteSoftKeyDef): number {
    return Math.max(1, key.h * this.metrics().unitH - 3);
  }

  private legend(key: RemoteSoftKeyDef): RemoteSoftKeyLegend {
    return resolveRemoteSoftKeyLegend(this.keyLabel(key), this.keyShortLabel(key), this.keyShiftLabel(key),
      this.keyWidth(key), this.keyHeight(key), this.metrics().unitW, this.metrics().unitH);
  }

  private isCapsKey(key: RemoteSoftKeyDef): boolean {
    return key.id === 'CapsLock';
  }

  private keyBackground(key: RemoteSoftKeyDef): string {
    if (this.isCapsKey(key) && this.capsLockOn && !this.isPressed(key.id)) { return appUiTint(this.accentColor, '66'); }
    const latch: string = key.modifier === '' ? 'off' : this.latchOf(key.modifier);
    if (latch === 'locked') { return this.accentColor; }
    if (latch === 'held') { return appUiTint(this.accentColor, 'AA'); }
    if (latch === 'once') { return appUiTint(this.accentColor, '66'); }
    if (this.isPressed(key.id)) { return 'rgba(255,255,255,0.30)'; }
    return key.modifier === '' && key.w <= 1.01 && key.h <= 1.01 ? 'rgba(255,255,255,0.11)' : 'rgba(255,255,255,0.07)';
  }

  private bubbleKey(): RemoteSoftKeyDef | null {
    if (this.bubbleKeyId.length === 0 || this.cachedLayout === null) { return null; }
    return this.cachedLayout.keys.find((key: RemoteSoftKeyDef): boolean => key.id === this.bubbleKeyId) ?? null;
  }

  private keyAccessibility(key: RemoteSoftKeyDef): string {
    if (this.isCapsKey(key)) { return key.label + (this.capsLockOn ? t('settings.remotewindowskeyboard.642070', undefined, '，大写已锁定', this.i18nRevision) : t('settings.remotewindowskeyboard.6f74bc', undefined, '，大写未锁定', this.i18nRevision)); }
    if (key.modifier === '') { return key.label; }
    const latch: string = this.latchOf(key.modifier);
    const state: string = latch === 'locked' ? t('settings.remotewindowskeyboard.411e8e', undefined, '已常驻', this.i18nRevision) :
      (latch === 'once' ? t('settings.remotewindowskeyboard.521c6e', undefined, '已锁一次', this.i18nRevision) : (latch === 'off' ? t('settings.remotewindowskeyboard.7e6ba5', undefined, '未按下', this.i18nRevision) : t('settings.remotewindowskeyboard.0f60c9', undefined, '已按下', this.i18nRevision)));
    const hint: string = this.modifierTapMode === 'latchOnce' ? t('settings.remotewindowskeyboard.1037ca', undefined, '单击锁一次，长按常驻锁定', this.i18nRevision) : t('settings.remotewindowskeyboard.d769c0', undefined, '轻点发送一次，长按锁定', this.i18nRevision);
    return key.label + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + state + t('common.punct.stop_sep', undefined, '。', this.i18nRevision) + hint;
  }

  private compactHeader(): boolean {
    return this.isFloating() && this.panelWidth() < 360;
  }

  private ultraCompactHeader(): boolean {
    return this.isFloating() && this.panelWidth() < 300;
  }

  private title(): string {
    const metrics: RemoteSoftKeyboardMetrics = this.metrics();
    if (this.ultraCompactHeader()) { return remoteSoftKeyboardLayoutLabel(metrics.layoutId); }
    if (metrics.fellBack) { return t('settings.remotewindowskeyboard.cdbc41', undefined, '窗口较窄，暂用 ', this.i18nRevision) + remoteSoftKeyboardLayoutLabel(metrics.layoutId); }
    return remoteSoftKeyboardFamilyLabel(this.fam()) + ' · ' + remoteSoftKeyboardLayoutLabel(metrics.layoutId);
  }

  @Builder
  KeyCap(key: RemoteSoftKeyDef) {
    Stack({ alignContent: Alignment.Center }) {
      if (this.legend(key).showShift) {
        Column() {
          Text(this.keyShiftLabel(key)).fontSize(this.legend(key).shiftFontSize)
            .fontColor('rgba(255,255,255,0.55)').maxLines(1).textOverflow({ overflow: TextOverflow.Clip })
            .width('100%').textAlign(TextAlign.Center)
          Text(this.legend(key).text).fontSize(this.legend(key).fontSize).fontColor('#F2F4F7')
            .maxFontSize(this.legend(key).fontSize).minFontSize(5)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Clip })
            .width('100%').textAlign(TextAlign.Center)
        }.width('100%').justifyContent(FlexAlign.Center)
      } else {
        Text(this.legend(key).text).fontSize(this.legend(key).fontSize)
          .maxFontSize(this.legend(key).fontSize).minFontSize(5)
          .fontColor('#F2F4F7').fontWeight(key.modifier !== '' && this.latchOf(key.modifier) !== 'off' ?
            FontWeight.Bold : FontWeight.Normal)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Clip })
          .width('100%').textAlign(TextAlign.Center)
      }
      if (key.fnLabel.length > 0 && this.fnLatch === 'off' && this.metrics().unitW >= 34 && key.h >= 1) {
        Text(key.fnLabel).fontSize(Math.max(7, this.legend(key).fontSize * 0.55))
          .fontColor('rgba(140,200,255,0.75)').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .position({ x: 3, y: this.keyHeight(key) - 3 - this.legend(key).fontSize * 0.8 })
      }
      if (key.modifier !== '' && this.latchOf(key.modifier) === 'locked') {
        Row().width(5).height(5).borderRadius(2.5).backgroundColor('#FFFFFF')
          .position({ x: this.keyWidth(key) - 8, y: 3 })
      }
      if (this.isCapsKey(key)) {
        // The Caps Lock light: green while on, a dim dot while off.
        Row().width(6).height(6).borderRadius(3)
          .backgroundColor(this.capsLockOn ? '#4CD964' : 'rgba(255,255,255,0.22)')
          .shadow(this.capsLockOn ? { radius: 4, color: '#994CD964' } : { radius: 0, color: Color.Transparent })
          .position({ x: 5, y: 4 })
      }
    }
    .width(this.keyWidth(key))
    .height(this.keyHeight(key))
    .clip(true)
    .position({ x: key.x * this.metrics().unitW + 1.5, y: key.y * this.metrics().unitH + 1.5 })
    .borderRadius(Math.min(8, this.metrics().unitW * 0.16))
    .backgroundColor(this.keyBackground(key))
    .border({ width: 0.5, color: 'rgba(255,255,255,0.14)' })
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .onTouch((event: TouchEvent): void => { this.handleTouch(key, event); })
    .accessibilityText(this.keyAccessibility(key))
  }

  @Builder
  HeaderButton(label: string, active: boolean, action: () => void) {
    Text(label)
      .fontSize(this.compactHeader() ? 11 : 12).maxFontScale(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .fontColor(active ? '#FFFFFF' : 'rgba(255,255,255,0.78)')
      .fontWeight(active ? FontWeight.Bold : FontWeight.Normal)
      .height(this.compactHeader() ? 26 : 30)
      .padding({ left: this.compactHeader() ? 6 : 9, right: this.compactHeader() ? 6 : 9 })
      .borderRadius(this.compactHeader() ? 7 : 9)
      .backgroundColor(active ? appUiTint(this.accentColor, '88') : 'rgba(255,255,255,0.08)')
      .onClick((): void => { action(); })
  }

  @Builder
  Header() {
    Row({ space: this.compactHeader() ? 3 : 5 }) {
      Row({ space: 4 }) {
        if (this.ultraCompactHeader()) {
          SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(12).fontColor(['rgba(255,255,255,0.62)'])
        }
        Text(this.title())
          .fontSize(this.compactHeader() ? 11 : 12).maxFontScale(1).fontColor('rgba(255,255,255,0.62)').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }
      .layoutWeight(1)
      .constraintSize({ minWidth: 28 })
      .height(34)
      .alignItems(VerticalAlign.Center)
      .gesture(PanGesture({ distance: 3 })
        .onActionUpdate((event: GestureEvent): void => {
          if (!this.isFloating()) { return; }
          this.dragX = event.offsetX;
          this.dragY = event.offsetY;
        })
        .onActionEnd((): void => {
          if (!this.isFloating()) { return; }
          this.floatX = this.floatingX();
          this.floatY = this.floatingY();
          this.dragX = 0;
          this.dragY = 0;
        }))
      Button() {
        SymbolGlyph($r('sys.symbol.gearshape_fill')).fontSize(this.compactHeader() ? 13 : 15)
          .fontColor(['rgba(255,255,255,0.85)'])
      }
      .width(this.compactHeader() ? 26 : 34).height(this.compactHeader() ? 26 : 30).padding(0)
      .borderRadius(this.compactHeader() ? 7 : 9)
      .backgroundColor('rgba(255,255,255,0.08)')
      .onClick((): void => { this.onOpenSettings(); })
      .accessibilityText(remoteSoftKeyboardFamilyLabel(this.fam()) + ' ' + t('settings.section.default', undefined, '设置', this.i18nRevision))
      this.HeaderButton(this.ultraCompactHeader() ? t('settings.remotewindowskeyboard.09fd05', undefined, '组合', this.i18nRevision) : t('settings.remotewindowskeyboard.e86638', undefined, '组合键', this.i18nRevision), this.shortcutsOpen,
        (): void => { this.onOpenShortcuts(); })
      this.HeaderButton(this.ultraCompactHeader() ? t('settings.remotewindowskeyboard.1d56b2', undefined, '文', this.i18nRevision) : t('settings.remotewindowskeyboard.f4d3da', undefined, '文字', this.i18nRevision), false,
        (): void => { this.onOpenTextInput(); })
      Button() {
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(this.compactHeader() ? 13 : 15).fontColor(['#FFFFFF'])
      }
      .width(this.compactHeader() ? 26 : 34).height(this.compactHeader() ? 26 : 30).padding(0)
      .borderRadius(this.compactHeader() ? 7 : 9)
      .backgroundColor('rgba(255,255,255,0.08)')
      .onClick((): void => { this.collapse(); })
      .accessibilityText(t('settings.remotewindowskeyboard.4578fb', undefined, '收起为悬浮球', this.i18nRevision))
      Button() {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(this.compactHeader() ? 14 : 16).fontColor(['#FFFFFF'])
      }
      .width(this.compactHeader() ? 26 : 34).height(this.compactHeader() ? 26 : 30).padding(0)
      .borderRadius(this.compactHeader() ? 7 : 9)
      .backgroundColor('rgba(255,255,255,0.08)')
      .onClick((): void => { this.onClose(); })
      .accessibilityText(t('settings.remotewindowskeyboard.5d5815', undefined, '收起', this.i18nRevision) + ' ' + remoteSoftKeyboardFamilyLabel(this.fam()))
    }
    .width('100%').height(REMOTE_SOFT_KEYBOARD_CHROME_HEIGHT - 8)
    .padding({ left: this.compactHeader() ? 2 : 4, right: 2 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  KeyArea() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(this.layout().keys, (key: RemoteSoftKeyDef): void => {
        this.KeyCap(key)
      }, (key: RemoteSoftKeyDef): string => this.layout().id + ':' + key.id + ':' +
        Math.round(this.metrics().unitW * 10).toString() + ':' + Math.round(this.metrics().unitH * 10).toString())
      if (this.bubbleKey() !== null) {
        Text(this.keyLabel(this.bubbleKey() as RemoteSoftKeyDef))
          .fontSize(22).fontColor('#FFFFFF').textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(Math.max(44, (this.bubbleKey() as RemoteSoftKeyDef).w * this.metrics().unitW + 8)).height(46)
          .borderRadius(10).backgroundColor('rgba(60,64,72,0.98)')
          .shadow({ radius: 8, color: 'rgba(0,0,0,0.4)', offsetY: 2 })
          .position({
            x: Math.max(0, Math.min(this.metrics().width - 44,
              (this.bubbleKey() as RemoteSoftKeyDef).x * this.metrics().unitW - 4)),
            y: Math.max(-48, (this.bubbleKey() as RemoteSoftKeyDef).y * this.metrics().unitH - 50)
          })
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width(this.metrics().width).height(this.metrics().height)
  }

  @Builder
  Panel() {
    Column() {
      this.Header()
      Row() {
        this.KeyArea()
      }.width('100%').justifyContent(FlexAlign.Center)
    }
    .width(this.isFloating() ? this.panelWidth() : Math.max(1, this.viewportWidth - Math.max(0, this.rightInset)))
    .padding({ left: REMOTE_SOFT_KEYBOARD_SIDE_PADDING, right: REMOTE_SOFT_KEYBOARD_SIDE_PADDING, top: 4,
      bottom: this.isFloating() ? 6 : 4 + this.bottomInset })
    .backgroundColor('rgba(18,21,27,0.95)')
    .borderRadius({ topLeft: 14, topRight: 14, bottomLeft: this.isFloating() ? 14 : 0,
      bottomRight: this.isFloating() ? 14 : 0 })
    .border({ width: 0.5, color: 'rgba(255,255,255,0.12)' })
    .shadow({ radius: 16, color: 'rgba(0,0,0,0.4)', offsetY: -2 })
    // Plain Block only stops this panel's siblings; the remote input layer lies under the page-level
    // container, so the whole hierarchy below must be blocked or a key tap also clicks the remote.
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    .onTouch((event: TouchEvent): void => { event.stopPropagation(); })
    .onAreaChange((_old: Area, next: Area): void => {
      const height: number = next.height as number;
      if (Number.isFinite(height) && height > 0) { this.reportDockedHeight(height - this.bottomInset); }
    })
  }

  build() {
    Column() {
      if (this.collapsed) {
        Stack({ alignContent: Alignment.TopStart }) {
          RemoteKeyboardBall({
            ballX: this.ballX,
            ballY: this.ballY,
            viewportWidth: this.viewportWidth,
            viewportHeight: this.viewportHeight,
            bottomInset: this.bottomInset,
            label: t('settings.remotewindowskeyboard.b0e248', undefined, '展开', this.i18nRevision) + ' ' + remoteSoftKeyboardFamilyLabel(this.fam()),
            longPressEnabled: false,
            onTap: (): void => { this.expand(); },
            onMoved: (x: number, y: number): void => { this.ballX = x; this.ballY = y; }
          })
        }.width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
      } else if (this.isFloating()) {
        Stack({ alignContent: Alignment.TopStart }) {
          Column() {
            this.Panel()
          }.position({ x: this.floatingX(), y: this.floatingY() })
        }.width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)
      } else {
        Blank().layoutWeight(1).hitTestBehavior(HitTestMode.None)
        this.Panel()
      }
    }
    .width('100%').height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
