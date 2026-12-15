import { curves } from '@kit.ArkUI';
import { Palette, buildDark, buildLight } from './Theme';

/**
 * The light frosted glass every in-session surface is made of: the rail, the session panel, and the panels, menus
 * and sheets the protocols open from them. One set of ink, card and glass values keeps them looking like one
 * product whichever protocol is running.
 */
export const SESSION_INK: string = '#1C1C1E';
export const SESSION_INK2: string = 'rgba(38,40,46,0.66)';
export const SESSION_INK3: string = 'rgba(38,40,46,0.46)';
export const SESSION_CARD: string = 'rgba(255,255,255,0.62)';
export const SESSION_HAIRLINE: string = 'rgba(38,40,46,0.08)';
export const SESSION_TRACK: string = 'rgba(38,40,46,0.08)';
export const SESSION_DANGER: string = '#E5484D';
export const SESSION_GOOD: string = '#30A46C';
export const SESSION_WARN: string = '#E5A000';
/** What a bindSheet is filled with, over BlurStyle.COMPONENT_THICK: the sheet cannot take a background effect. */
export const SESSION_SHEET_FILL: string = 'rgba(244,246,250,0.82)';

/** A panel beside the picture. */
export const SESSION_GLASS_EFFECT: BackgroundEffectOptions = {
  radius: 60, saturation: 1.9, brightness: 1.06, color: 'rgba(244,246,250,0.72)'
};
/** A small menu over the picture: a little more white, since it has less area to read as glass. */
export const SESSION_MENU_EFFECT: BackgroundEffectOptions = {
  radius: 60, saturation: 1.9, brightness: 1.06, color: 'rgba(255,255,255,0.64)'
};
/** The drawn sheen: bright at the top edge, clear through the middle, a faint return at the bottom. */
export const SESSION_GLASS_SHEEN: LinearGradientOptions = {
  angle: 180, colors: [['#99FFFFFF', 0], ['#26FFFFFF', 0.14], ['#00FFFFFF', 0.5], ['#26FFFFFF', 1]]
};
export const SESSION_GLASS_RIM: BorderOptions = {
  width: 1,
  color: {
    top: 'rgba(255,255,255,0.98)', left: 'rgba(255,255,255,0.80)',
    right: 'rgba(255,255,255,0.80)', bottom: 'rgba(255,255,255,0.66)'
  }
};
export const SESSION_GLASS_SHADOW: ShadowOptions = { radius: 36, color: 'rgba(0,0,0,0.22)', offsetY: 12 };
export const SESSION_MENU_SHADOW: ShadowOptions = { radius: 24, color: 'rgba(0,0,0,0.20)', offsetY: 8 };

/**
 * Every value a session surface draws with, for one colour mode. Surfaces ask for it with the app's current theme
 * (AppStorage 'currentTheme', which follows the system unless the user fixed it in 设置), so the rail, the PC session
 * bar and every panel turn dark and light together.
 */
export interface SessionGlassTone {
  dark: boolean;
  ink: string;
  ink2: string;
  ink3: string;
  /** Small print straight on the glass: a shade stronger than ink3. */
  soft: string;
  faint: string;
  card: string;
  hairline: string;
  track: string;
  /** A barely-there fill for an unselected chip. */
  subtle: string;
  /** A key cap or a raised chip on the glass, and the same while pressed. */
  key: string;
  keyPressed: string;
  /** The selected cell of a segmented control. */
  chipOn: string;
  danger: string;
  dangerInk: string;
  good: string;
  warn: string;
  sheetFill: string;
  /** The PC session bar while it is the window's title bar. */
  barFill: string;
  /** What the rail and menus tint their blur with (rgb only; the surface picks the alpha). */
  glassRgb: string;
  effect: BackgroundEffectOptions;
  menuEffect: BackgroundEffectOptions;
  sheen: LinearGradientOptions;
  rim: BorderOptions;
  shadow: ShadowOptions;
  menuShadow: ShadowOptions;
}

const LIGHT_TONE: SessionGlassTone = {
  dark: false,
  ink: SESSION_INK, ink2: SESSION_INK2, ink3: SESSION_INK3, soft: 'rgba(38,40,46,0.56)', faint: 'rgba(38,40,46,0.30)',
  card: SESSION_CARD, hairline: SESSION_HAIRLINE, track: SESSION_TRACK, subtle: 'rgba(38,40,46,0.05)',
  key: 'rgba(255,255,255,0.70)', keyPressed: 'rgba(38,40,46,0.16)', chipOn: '#FFFFFF',
  danger: SESSION_DANGER, dangerInk: '#C4343A', good: SESSION_GOOD, warn: SESSION_WARN,
  sheetFill: SESSION_SHEET_FILL, barFill: 'rgba(246,247,250,0.94)', glassRgb: '255,255,255',
  effect: SESSION_GLASS_EFFECT, menuEffect: SESSION_MENU_EFFECT, sheen: SESSION_GLASS_SHEEN, rim: SESSION_GLASS_RIM,
  shadow: SESSION_GLASS_SHADOW, menuShadow: SESSION_MENU_SHADOW
};

const DARK_TONE: SessionGlassTone = {
  dark: true,
  ink: '#F2F3F5', ink2: 'rgba(235,238,245,0.70)', ink3: 'rgba(235,238,245,0.48)', soft: 'rgba(235,238,245,0.58)',
  faint: 'rgba(235,238,245,0.30)',
  card: 'rgba(255,255,255,0.08)', hairline: 'rgba(255,255,255,0.10)', track: 'rgba(255,255,255,0.10)',
  subtle: 'rgba(255,255,255,0.05)',
  key: 'rgba(255,255,255,0.11)', keyPressed: 'rgba(255,255,255,0.22)', chipOn: 'rgba(255,255,255,0.22)',
  danger: '#FF6369', dangerInk: '#FF8A8E', good: '#3DD68C', warn: '#FFB224',
  sheetFill: 'rgba(28,30,36,0.84)', barFill: 'rgba(30,32,38,0.94)', glassRgb: '28,30,36',
  effect: { radius: 60, saturation: 1.6, brightness: 0.86, color: 'rgba(24,26,32,0.68)' },
  menuEffect: { radius: 60, saturation: 1.6, brightness: 0.86, color: 'rgba(30,32,38,0.72)' },
  sheen: { angle: 180, colors: [['#2EFFFFFF', 0], ['#0DFFFFFF', 0.14], ['#00FFFFFF', 0.5], ['#0AFFFFFF', 1]] },
  rim: {
    width: 1,
    color: {
      top: 'rgba(255,255,255,0.30)', left: 'rgba(255,255,255,0.16)',
      right: 'rgba(255,255,255,0.16)', bottom: 'rgba(255,255,255,0.10)'
    }
  },
  shadow: { radius: 36, color: 'rgba(0,0,0,0.46)', offsetY: 12 },
  menuShadow: { radius: 24, color: 'rgba(0,0,0,0.42)', offsetY: 8 }
};

export function sessionGlass(dark: boolean): SessionGlassTone {
  return dark ? DARK_TONE : LIGHT_TONE;
}

/** The app palette's fields, filled for the session glass, so a panel written against Palette needs no rewrite. */
export function sessionGlassPalette(accent: string, dark: boolean = false): Palette {
  const tone: SessionGlassTone = sessionGlass(dark);
  const palette: Palette = dark ? buildDark(accent) : buildLight(accent);
  palette.text = tone.ink;
  palette.text2 = tone.ink2;
  palette.text3 = tone.soft;
  palette.card = tone.card;
  palette.cardBorder = 'rgba(255,255,255,0.0)';
  palette.surface = tone.track;
  palette.divider = tone.hairline;
  palette.sheetBg = tone.sheetFill;
  palette.floatBg = dark ? 'rgba(28,30,36,0.92)' : 'rgba(244,246,250,0.90)';
  palette.floatBorder = dark ? 'rgba(255,255,255,0.16)' : 'rgba(255,255,255,0.90)';
  palette.searchBg = tone.track;
  palette.searchBorder = tone.hairline;
  palette.danger = tone.danger;
  palette.success = tone.good;
  palette.fabShadow = dark ? 'rgba(0,0,0,0.46)' : 'rgba(0,0,0,0.22)';
  return palette;
}

/**
 * How a session panel or menu arrives and leaves: it fades, and slides `dx`/`dy` vp from the side it hangs on with a
 * little spring, the same motion as the session panel beside the rail.
 */
export function sessionPanelTransition(dx: number, dy: number = 0): TransitionEffect {
  return TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut })
    .combine(TransitionEffect.translate({ x: dx, y: dy }).animation({ curve: curves.springMotion(0.42, 0.8) }))
    .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }).animation({ curve: curves.springMotion(0.42, 0.8) }));
}

/**
 * The fullscreen session bar grows out of the top-edge handle and shrinks back into it: it starts as a sliver at the
 * top centre, as wide as the handle, and springs open. Paired with `sessionEdgeHandleTransition`.
 */
export function sessionBarFromHandleTransition(): TransitionEffect {
  return TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut })
    .combine(TransitionEffect.scale({ x: 0.1, y: 0.25, centerX: '50%', centerY: 0 })
      .animation({ curve: curves.springMotion(0.4, 0.84) }));
}

/** The handle stretches out into the bar as it fades, and draws back in as the bar shrinks into it. */
export function sessionEdgeHandleTransition(): TransitionEffect {
  return TransitionEffect.OPACITY.animation({ duration: 140, curve: Curve.EaseOut })
    .combine(TransitionEffect.scale({ x: 3.2, y: 1, centerX: '50%', centerY: 0 })
      .animation({ curve: curves.springMotion(0.4, 0.84) }));
}
