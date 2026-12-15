/**
 * Theme.ets v5 — 全局主题色系统 + HarmonyOS Sans 粗体 + Pantone 色系预设
 */
import { curves } from '@kit.ArkUI';
import { appUiAccentFillOnDark, appUiOnAccentText, appUiTint } from './AppUiColorPolicy';
import { twinScaleDuration, twinScaleSpringResponse } from './TwinClock';
import {
  HALO_COLOR_DARK_KEY,
  HALO_COLOR_LEGACY_KEY,
  HALO_COLOR_LIGHT_KEY,
  resolveStoredHaloColorForTheme
} from '../services/HaloColorPolicy';
import {
  SSH_DEFAULT_TERMINAL_FONT_SIZE,
  SSH_DEFAULT_TERMINAL_FOREGROUND_COLOR,
  SSH_LEGACY_FONT_SIZE_KEY,
  SSH_LEGACY_FOREGROUND_COLOR_KEY,
  SSH_TERMINAL_FONT_SIZE_KEY,
  SSH_TERMINAL_FOREGROUND_COLOR_KEY
} from '../services/SshSettingsPolicy';

// ==================== 主题色预设 ====================
export interface ColorPreset {
  name: string;
  hex: string;
  pantone: string;
}
export const COLOR_PRESETS: ColorPreset[] = [
  // ===== 原始饱和色系 (12色) =====
  { name: 'HarmonyOS Blue', hex: '#007DFF', pantone: 'PMS 285 C' },
  { name: 'Scarlet', hex: '#FF3B30', pantone: 'PMS 185 C' },
  { name: 'Emerald', hex: '#34C759', pantone: 'PMS 354 C' },
  { name: 'Amethyst', hex: '#AF52DE', pantone: 'PMS 265 C' },
  { name: 'Tangerine', hex: '#FF9500', pantone: 'PMS 144 C' },
  { name: 'Midnight', hex: '#1C1C3A', pantone: 'PMS 276 C' },
  { name: 'Teal', hex: '#5AC8FA', pantone: 'PMS 298 C' },
  { name: 'Rose Gold', hex: '#E8A5B0', pantone: 'PMS 495 C' },
  { name: 'Graphite', hex: '#6E6E73', pantone: 'PMS 424 C' },
  { name: 'Sunflower', hex: '#FFD60A', pantone: 'PMS 012 C' },
  { name: 'Coral', hex: '#FF6B6B', pantone: 'PMS 178 C' },
  { name: 'Mint', hex: '#00C7BE', pantone: 'PMS 326 C' },
  // ===== 原始低饱和度色系 (8色) =====
  { name: 'Sage Green', hex: '#9CAF88', pantone: 'PMS 577 C' },
  { name: 'Dusty Rose', hex: '#C4A4A4', pantone: 'PMS 5005 C' },
  { name: 'Sky Blue', hex: '#A8C8E8', pantone: 'PMS 543 C' },
  { name: 'Lavender', hex: '#B8B0D0', pantone: 'PMS 528 C' },
  { name: 'Warm Sand', hex: '#D4C5B9', pantone: 'PMS 4745 C' },
  { name: 'Soft Peach', hex: '#F0D0C0', pantone: 'PMS 489 C' },
  { name: 'Pale Lilac', hex: '#D8C8E8', pantone: 'PMS 2635 C' },
  { name: 'Sea Foam', hex: '#B0D8C8', pantone: 'PMS 564 C' },
  // ===== 白色 + 浅色系 =====
  { name: 'Pure White', hex: '#FFFFFF', pantone: 'White' },
  { name: 'Soft Gray', hex: '#F0F0F0', pantone: 'PMS Cool Gray 1' },
  { name: 'Warm White', hex: '#FAFAF5', pantone: 'Warm White' },
  { name: 'Cream', hex: '#FFF8F0', pantone: 'Cream' },
  { name: 'Ice Blue', hex: '#F0F5FA', pantone: 'Ice Blue' },
  { name: 'Lavender Mist', hex: '#F5F0F8', pantone: 'Lavender Mist' },
  { name: 'Mint White', hex: '#F0F8F5', pantone: 'Mint White' },
  { name: 'Peach Cream', hex: '#FFF5F0', pantone: 'Peach Cream' },
  // ===== 降饱和度版本 (12+8 色, ~50% 降饱和) =====
  { name: 'Blue (Muted)', hex: '#6699CC', pantone: 'PMS 285 C 50%' },
  { name: 'Scarlet (Muted)', hex: '#CC7A75', pantone: 'PMS 185 C 50%' },
  { name: 'Emerald (Muted)', hex: '#7AAA80', pantone: 'PMS 354 C 50%' },
  { name: 'Amethyst (Muted)', hex: '#9E82BE', pantone: 'PMS 265 C 50%' },
  { name: 'Tangerine (Muted)', hex: '#CC994D', pantone: 'PMS 144 C 50%' },
  { name: 'Midnight (Muted)', hex: '#4A4A5E', pantone: 'PMS 276 C 50%' },
  { name: 'Teal (Muted)', hex: '#8EC4E6', pantone: 'PMS 298 C 50%' },
  { name: 'Rose Gold (Muted)', hex: '#CFB6BC', pantone: 'PMS 495 C 50%' },
  { name: 'Graphite (Muted)', hex: '#96969A', pantone: 'PMS 424 C 50%' },
  { name: 'Sunflower (Muted)', hex: '#CCC05E', pantone: 'PMS 012 C 50%' },
  { name: 'Coral (Muted)', hex: '#CC8E8E', pantone: 'PMS 178 C 50%' },
  { name: 'Mint (Muted)', hex: '#5EADA8', pantone: 'PMS 326 C 50%' },
  { name: 'Sage (Muted)', hex: '#AAB59E', pantone: 'PMS 577 C 50%' },
  { name: 'Dusty (Muted)', hex: '#BFB0B0', pantone: 'PMS 5005 C 50%' },
  { name: 'Sky (Muted)', hex: '#B0C2D6', pantone: 'PMS 543 C 50%' },
  { name: 'Lavender (Muted)', hex: '#BAB4C6', pantone: 'PMS 528 C 50%' },
  { name: 'Sand (Muted)', hex: '#C8C0BA', pantone: 'PMS 4745 C 50%' },
  { name: 'Peach (Muted)', hex: '#D8C8C0', pantone: 'PMS 489 C 50%' },
  { name: 'Lilac (Muted)', hex: '#CFC9D8', pantone: 'PMS 2635 C 50%' },
  { name: 'Foam (Muted)', hex: '#B4CDC4', pantone: 'PMS 564 C 50%' },
];

// ==================== Palette 接口 ====================
export interface Palette {
  bg: string; card: string; sheetBg: string; cardBorder: string; surface: string; divider: string;
  text: string; text2: string; text3: string;
  searchBg: string; searchBorder: string;
  floatBg: string; floatBorder: string;
  primary: string; success: string; danger: string; editColor: string;
  fabGlow: string; fabShadow: string;
  tabGradientMask: string; tabGradientMaskDark: string;
  tabLightColor: string;
  lockOverlay: string; lockCardBg: string;
  terminalBg: string; terminalBar: string; terminalGreen: string; terminalFg: string;
  // ---- Semantic roles (AppTokens 层) ----
  /** Caution text and icons; `editColor` stays for the edit affordance it was made for. */
  warning: string; info: string;
  /** Text and icons on a `primary` fill: white, or black on a light accent (Sunflower, Pure White…). */
  onPrimary: string;
  /** Tinted backgrounds behind a status: selected rows, badges, banners. */
  primarySoft: string; successSoft: string; warningSoft: string; dangerSoft: string; infoSoft: string;
  /** The dim layer behind a dialog or sheet. */
  scrim: string;
  /** Separators and outlines one step quieter than `cardBorder`. */
  hairline: string;
  /** Overlays laid on a control while it is pressed or under the pointer. */
  pressedOverlay: string; hoverOverlay: string;
  /** Keyboard focus outline. */
  focusRing: string;
  /** Text and icons of a control that cannot be used right now. */
  disabledText: string;
}

// ==================== 壁纸亮度检测 ====================
/** 计算 hex 颜色的相对亮度 (0~255) */
export function colorLuminance(hex: string): number {
  const r: number = parseInt(hex.substring(1, 3), 16);
  const g: number = parseInt(hex.substring(3, 5), 16);
  const b: number = parseInt(hex.substring(5, 7), 16);
  return 0.299 * r + 0.587 * g + 0.114 * b;
}
/** 壁纸是否为深色 (亮度 < 128) */
export function isWallpaperDark(): boolean {
  const c: string = AppStorage.get<string>('wallpaperColor') ?? '#1A1A2E';
  return colorLuminance(c) < 128;
}

// ==================== 获取当前主题色 ====================
export function getAccentColor(): string {
  return AppStorage.get<string>('accentColor') ?? '#007DFF';
}
export function getTerminalFgColor(): string {
  return AppStorage.get<string>(SSH_TERMINAL_FOREGROUND_COLOR_KEY) ??
    AppStorage.get<string>(SSH_LEGACY_FOREGROUND_COLOR_KEY) ?? SSH_DEFAULT_TERMINAL_FOREGROUND_COLOR;
}
export function getTerminalFontSize(): number {
  return AppStorage.get<number>(SSH_TERMINAL_FONT_SIZE_KEY) ??
    AppStorage.get<number>(SSH_LEGACY_FONT_SIZE_KEY) ?? SSH_DEFAULT_TERMINAL_FONT_SIZE;
}
export function getAccentAlpha(alpha: number): string {
  const hex: string = getAccentColor();
  const r: number = parseInt(hex.substring(1, 3), 16);
  const g: number = parseInt(hex.substring(3, 5), 16);
  const b: number = parseInt(hex.substring(5, 7), 16);
  return `rgba(${r},${g},${b},${alpha})`;
}

export function getHaloColorForTheme(theme: string): string {
  const lightHalo: string = AppStorage.get<string>(HALO_COLOR_LIGHT_KEY) ?? '';
  const darkHalo: string = AppStorage.get<string>(HALO_COLOR_DARK_KEY) ?? '';
  const legacyHalo: string = AppStorage.get<string>(HALO_COLOR_LEGACY_KEY) ?? '';
  return resolveStoredHaloColorForTheme(theme, lightHalo, darkHalo, legacyHalo);
}

// ==================== 深色/浅色调色板 ====================
export function buildDark(accent: string): Palette {
  const halo: string = getHaloColorForTheme('dark');
  return {
    bg:'#000000', card:'rgba(255,255,255,0.08)', sheetBg:'#1C1C1F', cardBorder:'rgba(255,255,255,0.10)',
    surface:'rgba(255,255,255,0.12)', divider:'rgba(255,255,255,0.10)',
    // text_primary: #E6E6E6 非纯白, 避免 21:1 极端对比度 (深色背景上 ≈ 16:1 舒适)
    text:'#E6E6E6', text2:'rgba(230,230,230,0.75)', text3:'rgba(230,230,230,0.50)',
    // searchBg 提亮至 0.10 保证可交互控件 ≥ 2.2:1 对比度
    searchBg:'rgba(255,255,255,0.10)', searchBorder:'rgba(255,255,255,0.14)',
    floatBg:'rgba(10,10,14,0.94)', floatBorder:'rgba(255,255,255,0.12)',
    // danger 提亮为 #FF8A80 (dark/color.json 对应值), 避免 #FF6B6B 在深色上刺眼
    // A navy or deep purple accent is lifted to 3:1 on the dark surfaces; others stay the accent itself.
    primary:appUiAccentFillOnDark(accent), success:'#66DD7A', danger:'#FF8A80', editColor:'#FFB366',
    fabGlow: appUiTint(accent, '59'), fabShadow:'rgba(0,0,0,0.40)',
    tabGradientMask:'#00FFFFFF', tabGradientMaskDark:'#AA000000',
    tabLightColor:halo,
    lockOverlay:'rgba(0,0,0,0.72)', lockCardBg:'rgba(20,20,24,0.96)',
    // SSH 终端专用色
    terminalBg:'#0D0D0D', terminalBar:'#1A1A1E', terminalGreen:'#33FF33',
    terminalFg: getTerminalFgColor(),
    warning:'#FFC24D', info:'#6CB8FF',
    onPrimary: appUiOnAccentText(accent),
    primarySoft: appUiTint(accent, '33'), successSoft:'rgba(102,221,122,0.18)',
    warningSoft:'rgba(255,194,77,0.18)', dangerSoft:'rgba(255,138,128,0.18)', infoSoft:'rgba(108,184,255,0.18)',
    scrim:'rgba(0,0,0,0.56)', hairline:'rgba(255,255,255,0.08)',
    pressedOverlay:'rgba(255,255,255,0.10)', hoverOverlay:'rgba(255,255,255,0.05)',
    focusRing: appUiTint(accent, 'B3'), disabledText:'rgba(230,230,230,0.32)'
  };
}
/** 纯浅色模式 (不检查壁纸) */
export function buildLight(accent: string): Palette {
  const halo: string = getHaloColorForTheme('light');
  return {
    bg:'#FFFFFF', card:'#FFFFFF', sheetBg:'#FFFFFF', cardBorder:'rgba(0,0,0,0.06)',
    surface:'#F2F3F5', divider:'rgba(0,0,0,0.06)',
    // text3 0.45 ≈ 3.3:1 on white (WCAG 1.4.11 UI minimum); 0.30 was 2.3:1 and unreadable at 11–12fp
    text:'#1C1C1C', text2:'rgba(0,0,0,0.55)', text3:'rgba(0,0,0,0.45)',
    searchBg:'#F2F3F5', searchBorder:'rgba(0,0,0,0.08)',
    floatBg:'rgba(255,255,255,0.94)', floatBorder:'rgba(0,0,0,0.08)',
    primary:accent, success:'#51CF66', danger:'#FF5C5C', editColor:'#FF9500',
    fabGlow: appUiTint(accent, '40'), fabShadow:'rgba(0,0,0,0.12)',
    tabGradientMask:'#00FFFFFF', tabGradientMaskDark:'#99FFFFFF',
    tabLightColor:halo,
    lockOverlay:'rgba(0,0,0,0.20)', lockCardBg:'rgba(255,255,255,0.97)',
    // SSH 终端专用色 (浅色模式下终端仍用深色背景)
    terminalBg:'#0D0D0D', terminalBar:'#1A1A1E', terminalGreen:'#33FF33',
    terminalFg: getTerminalFgColor(),
    warning:'#C27400', info:'#1677E0',
    onPrimary: appUiOnAccentText(accent),
    primarySoft: appUiTint(accent, '1F'), successSoft:'rgba(81,207,102,0.14)',
    warningSoft:'rgba(255,149,0,0.14)', dangerSoft:'rgba(255,92,92,0.12)', infoSoft:'rgba(22,119,224,0.12)',
    scrim:'rgba(0,0,0,0.32)', hairline:'rgba(0,0,0,0.05)',
    pressedOverlay:'rgba(0,0,0,0.06)', hoverOverlay:'rgba(0,0,0,0.03)',
    focusRing: appUiTint(accent, 'B3'), disabledText:'rgba(0,0,0,0.26)'
  };
}

/** 自适应浅色模式 (根据壁纸亮度自动切换文字色) — 仅在有壁纸的页面使用 */
export function buildAdaptive(accent: string): Palette {
  const darkBg: boolean = isWallpaperDark();
  if (!darkBg) { return buildLight(accent); }
  return buildDark(accent);
}

export const DARK: Palette = buildDark('#007DFF');
export const LIGHT: Palette = buildLight('#007DFF');

/** 从 AppStorage 获取当前光晕色 */
export function getHaloColor(): string {
  const theme: string = AppStorage.get<string>('currentTheme') ?? 'light';
  return getHaloColorForTheme(theme);
}

export function currentPalette(): Palette {
  return themePalette(AppStorage.get<string>('currentTheme') ?? 'dark', getAccentColor());
}

// ==================== 调色板缓存 ====================
let cachedPaletteKey: string = '';
let cachedPaletteValue: Palette | undefined = undefined;
let cachedOtherKey: string = '';
let cachedOtherValue: Palette | undefined = undefined;

/** The key a palette depends on: theme, accent, and the two stored colours buildDark/buildLight read. */
export function themePaletteKey(theme: string, accent: string, halo: string, terminalFg: string): string {
  return (theme === 'light' ? 'light' : 'dark') + '|' + accent + '|' + halo + '|' + terminalFg;
}

/**
 * The palette for a theme ('light', anything else is dark) and accent, shared instead of rebuilt on every `pal()`
 * call. It keeps the last two palettes, so a page that draws both a light and a dark surface still hits the cache.
 * The returned object is shared: never write to it. Use buildDark/buildLight for a palette to modify.
 */
export function themePalette(theme: string, accent: string): Palette {
  const light: boolean = theme === 'light';
  const key: string = themePaletteKey(theme, accent, getHaloColorForTheme(light ? 'light' : 'dark'), getTerminalFgColor());
  if (cachedPaletteValue !== undefined && key === cachedPaletteKey) { return cachedPaletteValue; }
  if (cachedOtherValue !== undefined && key === cachedOtherKey) {
    const hit: Palette = cachedOtherValue;
    cachedOtherKey = cachedPaletteKey;
    cachedOtherValue = cachedPaletteValue;
    cachedPaletteKey = key;
    cachedPaletteValue = hit;
    return hit;
  }
  const built: Palette = light ? buildLight(accent) : buildDark(accent);
  cachedOtherKey = cachedPaletteKey;
  cachedOtherValue = cachedPaletteValue;
  cachedPaletteKey = key;
  cachedPaletteValue = built;
  return built;
}

// ==================== 尺寸系统 (加大加粗) ====================
export interface SpacingMap { xs: number; sm: number; md: number; lg: number; xl: number; xxl: number }
export interface RadiusMap { xs: number; sm: number; md: number; lg: number; xl: number; xxl: number; full: number }
export interface FontMap { caption: number; body: number; bodyLarge: number; subtitle: number; title: number; headline: number; display: number }
export interface LayoutMap { navHeight: number; statusBarH: number; bottomSafe: number; cardMinH: number }

export class AppTheme {
  static readonly fontFamily: string = 'HarmonyOS Sans';
  static readonly spacing: SpacingMap = { xs: 4, sm: 8, md: 12, lg: 16, xl: 20, xxl: 32 };
  static readonly radius: RadiusMap = { xs: 4, sm: 8, md: 12, lg: 16, xl: 20, xxl: 24, full: 100 };
  // 字体加大 + 粗体
  static readonly fontSize: FontMap = { caption: 12, body: 15, bodyLarge: 17, subtitle: 19, title: 24, headline: 30, display: 34 };
  static readonly layout: LayoutMap = { navHeight: 56, statusBarH: 44, bottomSafe: 72, cardMinH: 160 };
  // 按钮高度 token
  static readonly btnSm: number = 36;
  static readonly btnMd: number = 44;
  static readonly btnLg: number = 56;
  // Loading spinner 尺寸 token
  static readonly spinnerSm: number = 20;
  static readonly spinnerMd: number = 32;
  static readonly spinnerLg: number = 40;
}

// ==================== 动效 ====================
/** AppStorage key: true while the system's 减少动画 (accessibility animation reduction) is on. */
export const APP_REDUCE_MOTION_KEY: string = 'appSystemReduceMotion';

/** A duration under reduced motion: 0, so the change lands at once instead of animating. */
export function reducedMotionDuration(ms: number, reduced: boolean): number {
  return reduced ? 0 : Math.max(0, ms);
}

/**
 * The motion scale. Durations:
 * - instant 100: press feedback, a colour change
 * - quick 180: a toggle, a chip, a small state change, fading something out
 * - standard 250: expand/collapse, content swap, fading something in
 * - emphasized 350: a sheet or panel arriving
 * - long 500: a large surface or a hero moment
 * Springs: `springStandard` is the app's usual feel (0.42/0.86, already used in 40+ places).
 * Everything that animates should go through `duration()` / `ease()` / `spring()` / `loopAllowed()`, so the system's
 * 减少动画 setting stops it.
 */
export class AppMotion {
  /** @deprecated use instant/standard/long. Kept for existing callers. */
  static readonly fast: number = 100;
  /** @deprecated use standard. */
  static readonly normal: number = 300;
  /** @deprecated use long. */
  static readonly slow: number = 500;

  static readonly instant: number = 100;
  static readonly quick: number = 180;
  static readonly standard: number = 250;
  static readonly emphasized: number = 350;
  static readonly long: number = 500;
  /** Delay between two items of a list that enter one after another. */
  static readonly staggerStep: number = 30;

  /** Moves within the screen. */
  static readonly easeStandard: Curve = Curve.FastOutSlowIn;
  /** Things arriving: fast start, soft landing. */
  static readonly easeEnter: Curve = Curve.LinearOutSlowIn;
  /** Things leaving. */
  static readonly easeExit: Curve = Curve.FastOutLinearIn;

  static springSnappy(): ICurve { return AppMotion.springOf(0.32, 0.86); }
  static springStandard(): ICurve { return AppMotion.springOf(0.42, 0.86); }
  /** Floating panels and menus: a little give at the end. */
  static springPanel(): ICurve { return AppMotion.springOf(0.42, 0.8); }
  static springGentle(): ICurve { return AppMotion.springOf(0.5, 0.82); }
  /** A spring by (response, damping fraction); Debug TwinClock slow motion stretches the response. */
  static springOf(response: number, damping: number): ICurve {
    return curves.springMotion(twinScaleSpringResponse(response), damping);
  }

  static staggerDelay(index: number): number {
    return AppMotion.reduced() ? 0 : twinScaleDuration(index * AppMotion.staggerStep + 100);
  }

  /** True while the system asks for reduced motion. */
  static reduced(): boolean { return AppStorage.get<boolean>(APP_REDUCE_MOTION_KEY) === true; }

  /** A duration, or 0 under reduced motion. */
  static duration(ms: number): number { return twinScaleDuration(reducedMotionDuration(ms, AppMotion.reduced())); }
  /** A delay, stretched by Debug TwinClock slow motion like every duration. */
  static delay(ms: number): number { return AppMotion.reduced() ? 0 : twinScaleDuration(ms); }

  /** animateTo/.animation parameters for a timed change. */
  static ease(ms: number, curve: Curve = AppMotion.easeStandard): AnimateParam {
    return { duration: AppMotion.duration(ms), curve: curve };
  }

  /** animateTo/.animation parameters for a spring; under reduced motion the change lands at once. */
  static spring(curve: ICurve = AppMotion.springStandard()): AnimateParam {
    return AppMotion.reduced() ? { duration: 0, curve: Curve.Linear } : { curve: curve };
  }

  /** Whether a looping decoration (shimmer, breathing glow, rays) may run. */
  static loopAllowed(): boolean { return !AppMotion.reduced(); }

  /** A dialog or popover: fades and grows from 0.94. */
  static fadeScaleTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(AppMotion.quick), curve: AppMotion.easeEnter })
      .combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }).animation({ curve: AppMotion.springPanel() }));
  }

  /** A panel coming up from the bottom edge by `distance` vp. */
  static slideUpTransition(distance: number = 24): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(AppMotion.quick), curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ y: distance }).animation({ curve: AppMotion.springStandard() }));
  }

  /** Content swapping in place. */
  static fadeTransition(): TransitionEffect {
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(AppMotion.standard), curve: AppMotion.easeStandard });
  }
}

export class AppConfig {
  static getColor(): string { return getAccentColor(); }
  static getColorWithAlpha(alpha: number): string { return getAccentAlpha(alpha); }
  static readonly fontFamily: string = 'HarmonyOS Sans';
}
