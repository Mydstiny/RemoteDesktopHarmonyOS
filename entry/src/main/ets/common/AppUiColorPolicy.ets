/** Accent presets and the app color picker use opaque #RRGGBB values. */
export function appUiButtonFill(accent: string): string {
  return /^#[a-fA-F0-9]{6}$/.test(accent) ? accent : '#007DFF';
}
function linearChannel(value: number): number {
  const channel = value / 255;
  return channel <= 0.04045 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4);
}
function rgbLuminance(red: number, green: number, blue: number): number {
  return 0.2126 * linearChannel(red) + 0.7152 * linearChannel(green) + 0.0722 * linearChannel(blue);
}

function relativeLuminance(fill: string): number {
  return rgbLuminance(parseInt(fill.substring(1, 3), 16), parseInt(fill.substring(3, 5), 16), parseInt(fill.substring(5, 7), 16));
}
/** Choose the more legible of black and white without changing the saved accent.
 * Formula: W3C WCAG 2.2 relative luminance and contrast ratio. */
export function appUiButtonText(accent: string): string {
  const luminance = relativeLuminance(appUiButtonFill(accent));
  return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05) ? '#000000' : '#FFFFFF';
}
/** Text on an accent fill in the settings: white, as it always was, unless white falls below 3:1 on a light
 * accent (yellow, light green, pastel pink…); then black. The default #007DFF keeps white (3.9:1). */
export function appUiOnAccentText(accent: string): string {
  const luminance = relativeLuminance(appUiButtonFill(accent));
  return 1.05 / (luminance + 0.05) >= 3 ? '#FFFFFF' : '#000000';
}

/**
 * The softer second line on an accent fill: the call site's own light tint over white text (unchanged on the default
 * blue), a dark grey over black text.
 */
export function accentSecondaryText(accent: string, whiteTint: string = '#EAF3FF'): string {
  return appUiOnAccentText(accent) === '#FFFFFF' ? whiteTint : '#3D3D3D';
}

/**
 * A translucent tint of a colour, with the alpha as two hex digits. ArkUI reads eight hex digits as #AARRGGBB, so
 * appending the alpha (colour + '18') gives a different colour: mint turns yellow, the default blue turns invisible,
 * and a theme rgba() such as text2 stops being a colour at all. An rgba() keeps its own opacity times this alpha.
 * Anything else comes back unchanged.
 */
export function appUiTint(color: string, alpha: string): string {
  if (!/^[0-9a-fA-F]{2}$/.test(alpha)) { return color; }
  if (/^#[0-9a-fA-F]{6}$/.test(color)) { return '#' + alpha + color.substring(1); }
  const rgb: RegExpMatchArray | null = color.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$/i);
  if (rgb === null) { return color; }
  const own: number = rgb[4] === undefined ? 1 : parseFloat(rgb[4]);
  const combined: number = Math.round(own * parseInt(alpha, 16) / 255 * 1000) / 1000;
  return 'rgba(' + rgb[1] + ',' + rgb[2] + ',' + rgb[3] + ',' + combined.toString() + ')';
}

/**
 * Accent-coloured text or an icon on a surface: the accent while it reads there, otherwise the fallback. The fallback
 * is the theme's own text colour for that surface, so its lightness tells which surface it is: on a light one this is
 * the accent whenever white would read on it (unchanged since before dark mode was considered); on a dark one a dark
 * accent (navy, deep purple) is lifted to 4.5:1 instead of drawn almost invisible, and a pale accent still gives the
 * fallback as it always did.
 */
export function appUiAccentTextOnSurface(accent: string, fallback: string): string {
  if (appUiOnAccentText(accent) !== '#FFFFFF') { return fallback; }
  return appUiSurfaceIsDark(fallback) ? appUiAccentInkOnDark(accent) : accent;
}

/** The dark surfaces accent text sits on (cards and sheets, #1C1C1E), for appUiAccentTextOnDark. */
const DARK_TEXT_SURFACE: string = '#1C1C1E';

/** Text on a dark surface needs 4.5:1, a control's state colour (a switch that is on, a chosen mark) 3:1 (WCAG 2.2). */
const DARK_TEXT_RATIO: number = 4.5;
const DARK_GRAPHIC_RATIO: number = 3;

function contrastOnDark(fill: string): number {
  return (relativeLuminance(fill) + 0.05) / (relativeLuminance(DARK_TEXT_SURFACE) + 0.05);
}

/**
 * Whether a theme text colour (#RRGGBB or rgba()) belongs to a dark surface: light text means a dark surface. A colour
 * it cannot read counts as light, the behaviour before this existed.
 */
export function appUiSurfaceIsDark(surfaceText: string): boolean {
  const rgba: LayerRgba | undefined = layerRgba(surfaceText);
  if (rgba === undefined) { return false; }
  return 0.2126 * linearChannel(rgba.r) + 0.7152 * linearChannel(rgba.g) + 0.0722 * linearChannel(rgba.b) > 0.4;
}

function hexByte(value: number): string {
  const clamped: number = Math.max(0, Math.min(255, Math.round(value)));
  return (clamped < 16 ? '0' : '') + clamped.toString(16).toUpperCase();
}

/** The same hue and saturation at HSL lightness `l` (0–1). */
function withLightness(fill: string, l: number): string {
  const r: number = parseInt(fill.substring(1, 3), 16) / 255;
  const g: number = parseInt(fill.substring(3, 5), 16) / 255;
  const b: number = parseInt(fill.substring(5, 7), 16) / 255;
  const max: number = Math.max(r, g, b);
  const min: number = Math.min(r, g, b);
  const light: number = (max + min) / 2;
  const delta: number = max - min;
  let h: number = 0;
  let s: number = 0;
  if (delta > 0) {
    s = delta / (1 - Math.abs(2 * light - 1));
    if (max === r) {
      h = ((g - b) / delta) % 6;
    } else if (max === g) {
      h = (b - r) / delta + 2;
    } else {
      h = (r - g) / delta + 4;
    }
    h = h * 60;
    if (h < 0) { h += 360; }
  }
  const c: number = (1 - Math.abs(2 * l - 1)) * s;
  const x: number = c * (1 - Math.abs((h / 60) % 2 - 1));
  const m: number = l - c / 2;
  let rgb: number[] = [c, 0, x];
  if (h < 60) {
    rgb = [c, x, 0];
  } else if (h < 120) {
    rgb = [x, c, 0];
  } else if (h < 180) {
    rgb = [0, c, x];
  } else if (h < 240) {
    rgb = [0, x, c];
  } else if (h < 300) {
    rgb = [x, 0, c];
  }
  return '#' + hexByte((rgb[0] + m) * 255) + hexByte((rgb[1] + m) * 255) + hexByte((rgb[2] + m) * 255);
}

/**
 * The accent made legible on a dark surface: unchanged from 3:1 (the default #007DFF and every mid or light preset),
 * otherwise the same hue raised in lightness until it reaches `ratio`. Only accents that would all but vanish change.
 */
function liftOnDark(accent: string, ratio: number): string {
  if (!/^#[0-9a-fA-F]{6}$/.test(accent)) { return accent; }
  const fill: string = accent;
  if (contrastOnDark(fill) >= DARK_GRAPHIC_RATIO) { return fill; }
  for (let step = 1; step <= 50; step++) {
    const lifted: string = withLightness(fill, step / 50);
    if (contrastOnDark(lifted) >= ratio) { return lifted; }
  }
  return '#FFFFFF';
}

/** Accent text or an icon on a dark surface: the accent from 3:1, a dark accent lifted to 4.5:1. */
export function appUiAccentInkOnDark(accent: string): string {
  return liftOnDark(accent, DARK_TEXT_RATIO);
}

/** An accent fill that marks a state on a dark surface (a switch that is on, a chosen tab): the accent from 3:1. */
export function appUiAccentFillOnDark(accent: string): string {
  return liftOnDark(accent, DARK_GRAPHIC_RATIO);
}

/**
 * Accent text or an icon where the theme text colour is `surfaceText`: the accent itself on a light surface, as before,
 * and on a dark one lifted to 4.5:1 when it would not read there.
 */
export function appUiAccentInk(accent: string, surfaceText: string): string {
  return appUiSurfaceIsDark(surfaceText) ? appUiAccentInkOnDark(accent) : accent;
}

/**
 * The colour of a switch that is on, on the surface whose theme text colour is `surfaceText`: the accent fill on a
 * light surface as before; on a dark one a navy or deep purple accent lifted to 3:1 so on and off can be told apart.
 */
export function appUiSwitchOnColor(accent: string, surfaceText: string): string {
  return appUiSurfaceIsDark(surfaceText) ? appUiAccentFillOnDark(appUiButtonFill(accent)) : appUiButtonFill(accent);
}

/**
 * Accent-coloured text on a dark surface: the accent while it reaches 3:1 there (the default #007DFF does), otherwise
 * the fallback. A navy or deep purple accent would all but vanish on a dark card.
 */
export function appUiAccentTextOnDark(accent: string, fallback: string): string {
  const own: number = relativeLuminance(appUiButtonFill(accent));
  return (own + 0.05) / (relativeLuminance(DARK_TEXT_SURFACE) + 0.05) >= 3 ? accent : fallback;
}

interface LayerRgba { r: number; g: number; b: number; a: number; }

function layerRgba(color: string): LayerRgba | undefined {
  if (/^#[0-9a-fA-F]{6}$/.test(color)) {
    return { r: parseInt(color.substring(1, 3), 16), g: parseInt(color.substring(3, 5), 16),
      b: parseInt(color.substring(5, 7), 16), a: 1 };
  }
  if (/^#[0-9a-fA-F]{8}$/.test(color)) {
    return { r: parseInt(color.substring(3, 5), 16), g: parseInt(color.substring(5, 7), 16),
      b: parseInt(color.substring(7, 9), 16), a: parseInt(color.substring(1, 3), 16) / 255 };
  }
  const rgb: RegExpMatchArray | null = color.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$/i);
  if (rgb === null) { return undefined; }
  return { r: parseInt(rgb[1]), g: parseInt(rgb[2]), b: parseInt(rgb[3]),
    a: rgb[4] === undefined ? 1 : parseFloat(rgb[4]) };
}

/**
 * A hover or press overlay laid over a fill, as one colour: the fill stays visible under the theme's translucent
 * hoverOverlay / pressedOverlay instead of being replaced by it, so a chosen card still looks chosen while pointed at.
 * Colours it cannot read (a resource, a name) leave the fill unchanged.
 */
export function appUiLayer(base: string, overlay: string): string {
  const under: LayerRgba | undefined = layerRgba(base);
  const over: LayerRgba | undefined = layerRgba(overlay);
  if (under === undefined || over === undefined) { return base; }
  const alpha: number = over.a + under.a * (1 - over.a);
  if (alpha <= 0) { return 'rgba(0,0,0,0)'; }
  const mix = (top: number, bottom: number): number =>
    Math.round((top * over.a + bottom * under.a * (1 - over.a)) / alpha);
  return 'rgba(' + mix(over.r, under.r).toString() + ',' + mix(over.g, under.g).toString() + ',' +
    mix(over.b, under.b).toString() + ',' + (Math.round(alpha * 1000) / 1000).toString() + ')';
}

function layerOnOpaque(under: LayerRgba, over: LayerRgba): LayerRgba {
  return { r: over.r * over.a + under.r * (1 - over.a),
    g: over.g * over.a + under.g * (1 - over.a),
    b: over.b * over.a + under.b * (1 - over.a), a: 1 };
}

/** Foreground contrast over an opaque surface and its layers, ordered from bottom to top. */
export function appUiContrastRatio(ink: string, surface: string, layers: string[] = []): number {
  const base = layerRgba(surface);
  const foreground = layerRgba(ink);
  if (base === undefined || base.a !== 1 || foreground === undefined) { return 1; }
  let background: LayerRgba = base;
  for (const color of layers) {
    const layer = layerRgba(color);
    if (layer === undefined) { return 1; }
    background = layerOnOpaque(background, layer);
  }
  const visible = layerOnOpaque(background, foreground);
  const back = rgbLuminance(background.r, background.g, background.b);
  const front = rgbLuminance(visible.r, visible.g, visible.b);
  return (Math.max(back, front) + 0.05) / (Math.min(back, front) + 0.05);
}
