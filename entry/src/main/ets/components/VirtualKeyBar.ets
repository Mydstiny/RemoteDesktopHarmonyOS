/**
 * VirtualKeyBar.ets — 终端虚拟键盘条（两行）
 *
 * 第一行横向滚动：Esc Tab Ctrl Alt ⇧ Home End，其后是符号、常用控制键和 F1–F12。
 * 第二行固定：方向键、翻页、回车。
 *
 * 修饰键状态由父组件持有。oneShot 时点一下只作用于下一个键，连点两下锁定；否则点一下锁定。
 * 方向键、翻页键、Del 和回车长按连发。
 */
import { LengthMetrics } from '@kit.ArkUI';
import { vibrator } from '@kit.SensorServiceKit';
import { AppMotion } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiOnAccentText } from '../common/AppUiColorPolicy';
import { nextTerminalKeyBarModifier, TerminalKeyBarModifierMode } from '../services/SshTerminalInputPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** What a key of the bar sends; a modifier key sends nothing. */
interface TerminalBarKey {
  label: string;
  seq: string;
  modifier: string;
  repeat: boolean;
}

function barKey(label: string, seq: string, repeat: boolean = false): TerminalBarKey {
  return { label, seq, modifier: '', repeat };
}

function barModifier(label: string, modifier: string): TerminalBarKey {
  return { label, seq: '', modifier, repeat: false };
}

const TOP_KEYS: TerminalBarKey[] = [
  barKey('Esc', '\x1b'), barKey('Tab', '\t'),
  barModifier('Ctrl', 'ctrl'), barModifier('Alt', 'alt'), barModifier('⇧', 'shift'),
  barKey('Home', '\x1b[H'), barKey('End', '\x1b[F'),
  barKey('|', '|'), barKey('/', '/'), barKey('-', '-'), barKey('~', '~'), barKey('_', '_'), barKey('*', '*'),
  barKey('&', '&'), barKey('$', '$'), barKey('"', '"'), barKey('\'', '\''), barKey('`', '`'), barKey('\\', '\\'),
  barKey('^C', '\x03'), barKey('^D', '\x04'), barKey('^Z', '\x1a'), barKey('^L', '\x0c'), barKey('^R', '\x12'),
  barKey('Ins', '\x1b[2~'), barKey('Del', '\x1b[3~', true),
  barKey('F1', '\x1bOP'), barKey('F2', '\x1bOQ'), barKey('F3', '\x1bOR'), barKey('F4', '\x1bOS'),
  barKey('F5', '\x1b[15~'), barKey('F6', '\x1b[17~'), barKey('F7', '\x1b[18~'), barKey('F8', '\x1b[19~'),
  barKey('F9', '\x1b[20~'), barKey('F10', '\x1b[21~'), barKey('F11', '\x1b[23~'), barKey('F12', '\x1b[24~')
];

const BOTTOM_KEYS: TerminalBarKey[] = [
  barKey('←', '\x1b[D', true), barKey('↓', '\x1b[B', true), barKey('↑', '\x1b[A', true), barKey('→', '\x1b[C', true),
  barKey('PgUp', '\x1b[5~', true), barKey('PgDn', '\x1b[6~', true), barKey('↵', '\r', true)
];

const KEY_HEIGHT: number = 36;
const KEY_GAP: number = 6;
const ROW_HEIGHT: number = 42;
/** Half a key stays in view at the end of the first row, so it is plain that the row scrolls. */
const NARROW_KEYS_IN_VIEW: number = 7.5;
const WIDE_KEY_WIDTH: number = 52;
const REPEAT_DELAY_MS: number = 320;
const REPEAT_INTERVAL_MS: number = 60;
const DOUBLE_TAP_MS: number = 360;

@Component
export struct VirtualKeyBar {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  /** 修饰键状态 — 由父组件 (SshTerminal) 持有, VirtualKeyBar 仅 UI 翻转 */
  @Link ctrlActive: boolean;
  @Link altActive: boolean;
  @Link shiftActive: boolean;

  /** 发送终端序列 (特殊键 + 字符) */
  onKey: (seq: string) => void = (_s: string): void => {};
  /** 修饰键切换后回调父组件, 用于移动端恢复隐藏输入框焦点 */
  onModifierTap: () => void = (): void => {};
  onModifierLock: (modifier: string) => void = (_modifier: string): void => {};
  onModifierUnlock: (modifier: string) => void = (_modifier: string): void => {};
  /** A tap arms the modifier for one key and a double tap locks it; the page then answers onModifierMode. */
  @Prop oneShot: boolean = false;
  /** Which of the active modifiers are locked, as a comma-separated list (oneShot only). */
  @Prop lockedModifiers: string = '';
  onModifierMode: (modifier: string, mode: TerminalKeyBarModifierMode) => void =
    (_modifier: string, _mode: TerminalKeyBarModifierMode): void => {};
  /** The page's software keyboard; without onToggleKeyboard the bar has no keyboard key. */
  @Prop keyboardShown: boolean = false;
  onToggleKeyboard?: () => void;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  // The terminal frame's colours; empty values keep the built-in dark bar.
  @Prop skinBar: string = '';
  @Prop skinKey: string = '';
  @Prop skinKeyText: string = '';
  @Prop skinAccent: string = '';
  @Prop skinDivider: string = '';

  /** 键盘栏总高 (vp) — 两行各 42 + 上下 padding(4+6) = 94; 父级用于布局占位与栅格行数计算 */
  public static readonly TOTAL_H: number = 94;
  @State pressedKey: string = '';
  @State private topKeyWidth: number = WIDE_KEY_WIDTH;
  private repeatTimer: number = -1;
  private lastModifier: string = '';
  private lastModifierAt: number = 0;

  aboutToDisappear(): void { this.stopRepeat(); }

  /** Screen-reader names of the key labels (symbols read as their key). */
  private static spokenName(label: string): string {
    if (label === '⇧') { return 'Shift'; }
    if (label === '↑') { return t('common.virtualkeybar.20a2a8', undefined, '上方向键'); }
    if (label === '↓') { return t('common.virtualkeybar.2c8765', undefined, '下方向键'); }
    if (label === '←') { return t('common.virtualkeybar.bd761c', undefined, '左方向键'); }
    if (label === '→') { return t('common.virtualkeybar.98e24e', undefined, '右方向键'); }
    if (label === '↵') { return t('common.virtualkeybar.67d8ad', undefined, '回车'); }
    if (label === 'PgUp') { return t('common.virtualkeybar.2d991b', undefined, '向上翻页'); }
    if (label === 'PgDn') { return t('common.virtualkeybar.004281', undefined, '向下翻页'); }
    if (label.length === 2 && label.charAt(0) === '^') { return 'Ctrl+' + label.charAt(1); }
    return label;
  }

  private accessibleName(key: TerminalBarKey): string {
    const name: string = VirtualKeyBar.spokenName(key.label);
    const mode: TerminalKeyBarModifierMode = this.modifierMode(key.modifier);
    if (mode === 'locked') { return name + t('common.virtualkeybar.5ba0ef', undefined, '，已锁定', this.i18nRevision); }
    return mode === 'once' ? name + t('ssh.keybar.once', undefined, '，只作用于下一个键', this.i18nRevision) : name;
  }

  private feedback(): void {
    try {
      vibrator.startVibration(
        { type: 'preset', effectId: 'haptic.effect.soft', count: 1, intensity: 60 },
        { usage: 'touch' }
      );
    } catch (_e) { /* 设备不支持/无权限静默 */ }
  }

  private pressKey(key: TerminalBarKey): void {
    this.pressedKey = key.label;
    this.feedback();
    this.onKey(key.seq);
    setTimeout((): void => {
      if (this.pressedKey === key.label && this.repeatTimer === -1) { this.pressedKey = ''; }
    }, 120);
  }

  private startRepeat(key: TerminalBarKey): void {
    this.stopRepeat();
    this.pressKey(key);
    this.repeatTimer = setInterval((): void => { this.onKey(key.seq); }, REPEAT_INTERVAL_MS);
  }

  private stopRepeat(): void {
    if (this.repeatTimer === -1) { return; }
    clearInterval(this.repeatTimer);
    this.repeatTimer = -1;
    this.pressedKey = '';
  }

  private modifierActive(modifier: string): boolean {
    if (modifier === 'ctrl') { return this.ctrlActive; }
    if (modifier === 'alt') { return this.altActive; }
    return modifier === 'shift' && this.shiftActive;
  }

  private modifierMode(modifier: string): TerminalKeyBarModifierMode {
    if (!this.modifierActive(modifier)) { return 'off'; }
    return !this.oneShot || this.lockedModifiers.split(',').indexOf(modifier) >= 0 ? 'locked' : 'once';
  }

  private tapModifier(modifier: string): void {
    this.feedback();
    if (this.oneShot) {
      const now: number = Date.now();
      const again: boolean = this.lastModifier === modifier && now - this.lastModifierAt < DOUBLE_TAP_MS;
      this.lastModifier = modifier;
      this.lastModifierAt = now;
      this.onModifierMode(modifier, nextTerminalKeyBarModifier(this.modifierMode(modifier), again));
    } else if (this.modifierActive(modifier)) {
      this.onModifierUnlock(modifier);
    } else {
      this.onModifierLock(modifier);
    }
    this.onModifierTap();
  }

  private tapKey(key: TerminalBarKey): void {
    if (key.modifier.length > 0) { this.tapModifier(key.modifier); }
    else { this.pressKey(key); }
  }

  private accent(): string { return this.skinAccent.length > 0 ? this.skinAccent : this.accentColor; }

  /** ArkUI colors are #AARRGGBB: the alpha goes in front, not after the RGB digits. */
  private accentTint(alpha: string): string {
    const base: string = this.accent();
    return /^#[0-9A-Fa-f]{6}$/.test(base) ? '#' + alpha + base.substring(1) : base;
  }

  private keyText(): string { return this.skinKeyText.length > 0 ? this.skinKeyText : '#F2F4F7'; }

  private isPressed(label: string): boolean { return this.pressedKey === label; }

  private solidKey(key: TerminalBarKey): boolean {
    return key.label === '↵' || this.modifierMode(key.modifier) === 'locked';
  }

  private keyBackground(key: TerminalBarKey): string {
    if (this.solidKey(key)) { return this.accent(); }
    if (this.modifierMode(key.modifier) === 'once' || this.isPressed(key.label)) { return this.accentTint('3D'); }
    return this.skinKey.length > 0 ? this.skinKey : 'rgba(255,255,255,0.10)';
  }

  private keyForeground(key: TerminalBarKey): string {
    return this.solidKey(key) ? appUiOnAccentText(this.accent()) : this.keyText();
  }

  private keyBorder(key: TerminalBarKey): string {
    return this.modifierMode(key.modifier) === 'once' ? this.accent() : 'rgba(0,0,0,0)';
  }

  @Builder
  private Key(key: TerminalBarKey) {
    Text(key.label).fontSize(key.label.length > 1 ? AppType.caption.size + 1 : AppType.callout.size)
      .fontColor(this.keyForeground(key))
      .fontWeight(this.modifierMode(key.modifier) === 'off' ? AppWeight.regular : AppWeight.semibold)
      .maxFontScale(AppType.denseMaxFontScale).maxLines(1)
      .width('100%').height(KEY_HEIGHT)
      .textAlign(TextAlign.Center)
      .borderRadius(AppRadius.md)
      .backgroundColor(this.keyBackground(key))
      .border({ width: AppStroke.thin, color: this.keyBorder(key) })
      .scale({ x: this.isPressed(key.label) ? 0.94 : 1, y: this.isPressed(key.label) ? 0.94 : 1 })
      .animation(AppMotion.ease(AppMotion.instant))
      .responseRegion({ x: -KEY_GAP / 2, y: -(ROW_HEIGHT - KEY_HEIGHT) / 2, width: '115%', height: ROW_HEIGHT })
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ repeat: false, duration: key.repeat ? REPEAT_DELAY_MS : 600000 })
            .onAction((): void => { this.startRepeat(key); })
            .onActionEnd((): void => { this.stopRepeat(); })
            .onActionCancel((): void => { this.stopRepeat(); }),
          TapGesture({ count: 1 }).onAction((): void => { this.tapKey(key); })
        )
      )
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(this.accessibleName(key))
  }

  @Builder
  private KeyboardKey() {
    Stack() {
      SymbolGlyph($r('sys.symbol.keyboard'))
        .fontSize(AppSize.iconMd).fontColor([this.keyText()]).accessibilityLevel('no')
    }
    .width(WIDE_KEY_WIDTH).height(KEY_HEIGHT).borderRadius(AppRadius.md)
    .backgroundColor(this.keyboardShown ? this.accentTint('3D') :
      this.skinKey.length > 0 ? this.skinKey : 'rgba(255,255,255,0.10)')
    .responseRegion({ x: 0, y: -(ROW_HEIGHT - KEY_HEIGHT) / 2, width: '100%', height: ROW_HEIGHT })
    .gesture(TapGesture({ count: 1 }).onAction((): void => {
      this.feedback();
      if (this.onToggleKeyboard !== undefined) { this.onToggleKeyboard(); }
    }))
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(this.keyboardShown ? t('ssh.keybar.hide_keyboard', undefined, '收起软键盘', this.i18nRevision) :
      t('ssh.keybar.show_keyboard', undefined, '打开软键盘', this.i18nRevision))
  }

  build() {
    Column() {
      Column() {
        Row({ space: KEY_GAP }) {
        Scroll() {
          Row({ space: KEY_GAP }) {
            ForEach(TOP_KEYS, (key: TerminalBarKey): void => {
              Column() { this.Key(key) }.width(this.topKeyWidth)
            }, (key: TerminalBarKey): string => key.label)
          }
          .height(ROW_HEIGHT).alignItems(VerticalAlign.Center)
        }
        .layoutWeight(1).height(ROW_HEIGHT)
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .align(Alignment.Start)
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(AppSpace.xl) })
        .onAreaChange((_o: Area, n: Area): void => {
          const width: number = n.width as number;
          this.topKeyWidth = width >= 600 ? WIDE_KEY_WIDTH :
            Math.max(40, (width - KEY_GAP * Math.floor(NARROW_KEYS_IN_VIEW)) / NARROW_KEYS_IN_VIEW);
        })
          if (this.onToggleKeyboard !== undefined) { this.KeyboardKey() }
        }.width('100%').height(ROW_HEIGHT).alignItems(VerticalAlign.Center)

        Row({ space: KEY_GAP }) {
          ForEach(BOTTOM_KEYS, (key: TerminalBarKey): void => {
            Column() { this.Key(key) }.layoutWeight(1)
          }, (key: TerminalBarKey): string => key.label)
        }
        .width('100%').height(ROW_HEIGHT).alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ maxWidth: 960 })
      .padding({ left: AppSpace.md, right: AppSpace.md, top: 4, bottom: 6 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(this.skinBar.length > 0 ? this.skinBar : '#11151C')
    .border({
      width: { top: AppStroke.hairline },
      color: this.skinDivider.length > 0 ? this.skinDivider : 'rgba(255,255,255,0.10)'
    })
  }
}
