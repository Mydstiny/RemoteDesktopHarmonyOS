/** Terminal colours the chrome is derived from. */
export interface SshSkinTerminalColors {
  background: string;
  foreground: string;
  cursor: string;
  selection: string;
  /** 16 ANSI colors: black, red, green, yellow, blue, magenta, cyan, white, then the bright ones. */
  palette: string[];
}

export interface SshSkinChromeColors {
  bar: string;
  barText: string;
  barTextDim: string;
  chip: string;
  keyBar: string;
  key: string;
  keyText: string;
  accent: string;
  divider: string;
  sheet: string;
}

function channel(hex: string, index: number): number { return parseInt(hex.substring(1 + index * 2, 3 + index * 2), 16); }

function toHex(value: number): string {
  const clamped: number = Math.max(0, Math.min(255, Math.round(value)));
  return (clamped < 16 ? '0' : '') + clamped.toString(16).toUpperCase();
}

/** Linear mix of two #RRGGBB colors; amount 0 keeps `from`, 1 gives `to`. */
export function sshSkinMix(from: string, to: string, amount: number): string {
  let result: string = '#';
  for (let index: number = 0; index < 3; index++) {
    result += toHex(channel(from, index) + (channel(to, index) - channel(from, index)) * amount);
  }
  return result;
}

/** #AARRGGBB with the given opacity (ArkUI color format). */
export function sshSkinAlpha(hex: string, opacity: number): string {
  return '#' + toHex(opacity * 255) + hex.substring(1).toUpperCase();
}

export function sshSkinLuminance(hex: string): number {
  return (0.299 * channel(hex, 0) + 0.587 * channel(hex, 1) + 0.114 * channel(hex, 2)) / 255;
}

function relative(hex: string): number {
  const linear = (value: number): number => {
    const c: number = value / 255;
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * linear(channel(hex, 0)) + 0.7152 * linear(channel(hex, 1)) + 0.0722 * linear(channel(hex, 2));
}

/** WCAG contrast ratio between two colors (1-21). */
export function sshSkinContrast(a: string, b: string): number {
  const la: number = relative(a);
  const lb: number = relative(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

/**
 * Text for bars and keys: a near-neutral color lightly tinted by the terminal foreground,
 * falling back to pure white/black when it would not reach 4.5:1 against the surface.
 */
export function sshSkinReadableText(surface: string, tint: string): string {
  const dark: boolean = sshSkinLuminance(surface) < 0.5;
  const tinted: string = sshSkinMix(dark ? '#F2F4F7' : '#1F2328', tint, 0.14);
  return sshSkinContrast(tinted, surface) >= 4.5 ? tinted : (dark ? '#FFFFFF' : '#000000');
}

export function sshSkinAutoChrome(terminal: SshSkinTerminalColors, accent: string): SshSkinChromeColors {
  const dark: boolean = sshSkinLuminance(terminal.background) < 0.5;
  const lift: string = dark ? '#FFFFFF' : '#000000';
  const bar: string = sshSkinMix(terminal.background, lift, dark ? 0.07 : 0.05);
  const keyBar: string = sshSkinMix(terminal.background, lift, dark ? 0.05 : 0.035);
  const barText: string = sshSkinReadableText(bar, terminal.foreground);
  return {
    bar,
    barText,
    barTextDim: sshSkinAlpha(barText, 0.7),
    chip: sshSkinAlpha(barText, dark ? 0.12 : 0.08),
    keyBar,
    key: sshSkinAlpha(barText, dark ? 0.12 : 0.08),
    keyText: sshSkinReadableText(keyBar, terminal.foreground),
    accent,
    divider: sshSkinAlpha(terminal.foreground, 0.12),
    sheet: sshSkinMix(terminal.background, lift, dark ? 0.09 : 0.02)
  };
}

/**
 * Colours of everything that frames the terminal (header, tabs, side bar, details, status bar, pane bars, floating
 * buttons). They come from the terminal's own colours or its skin, so the frame and the canvas read as one surface
 * whether the terminal is dark or light; sheets and menus above it follow the app theme instead.
 */
export interface SshChromeTokens {
  dark: boolean;
  /** Bars and panels. */
  bar: string;
  /** An opaque step above the bar: floating buttons, the active tab. */
  raised: string;
  /** Translucent fills on a bar. */
  chip: string;
  hover: string;
  pressed: string;
  selected: string;
  text: string;
  text2: string;
  text3: string;
  divider: string;
  /** The accent, lifted until it reads on the bar. */
  accent: string;
  success: string;
  warning: string;
  danger: string;
}

const MIN_ACCENT_CONTRAST: number = 3;

/** An accent too close to the bar (navy on black, yellow on white) moves towards the bar's text until it reads. */
export function sshReadableAccent(accent: string, bar: string, text: string): string {
  if (!/^#[0-9A-Fa-f]{6}$/.test(accent)) { return text; }
  let color: string = accent;
  for (let step: number = 1; step <= 10; step++) {
    if (sshSkinContrast(color, bar) >= MIN_ACCENT_CONTRAST) { return color; }
    color = sshSkinMix(accent, text, step / 10);
  }
  return text;
}

export function resolveSshChrome(chrome: SshSkinChromeColors, accent: string): SshChromeTokens {
  const dark: boolean = sshSkinLuminance(chrome.bar) < 0.5;
  const readable: string = sshReadableAccent(accent, chrome.bar, chrome.barText);
  return {
    dark,
    bar: chrome.bar,
    raised: sshSkinMix(chrome.bar, dark ? '#FFFFFF' : '#000000', dark ? 0.09 : 0.05),
    chip: sshSkinAlpha(chrome.barText, dark ? 0.10 : 0.06),
    hover: sshSkinAlpha(chrome.barText, dark ? 0.08 : 0.05),
    pressed: sshSkinAlpha(chrome.barText, dark ? 0.18 : 0.12),
    selected: sshSkinAlpha(readable, dark ? 0.24 : 0.14),
    text: chrome.barText,
    text2: sshSkinAlpha(chrome.barText, 0.72),
    text3: sshSkinAlpha(chrome.barText, 0.5),
    divider: sshSkinAlpha(chrome.barText, dark ? 0.12 : 0.10),
    accent: readable,
    success: dark ? '#4CD964' : '#1F9D45',
    warning: dark ? '#FFC24D' : '#B26A00',
    danger: dark ? '#FF8A80' : '#D6333B'
  };
}

/** Before the page has resolved its terminal: the classic dark frame. */
export function defaultSshChrome(): SshChromeTokens {
  return resolveSshChrome({
    bar: '#1B1B1B', barText: '#E6E6E6', barTextDim: '#B3E6E6E6', chip: '#1FE6E6E6', keyBar: '#171717', key: '#1FE6E6E6',
    keyText: '#E6E6E6', accent: '#6CB8FF', divider: '#1FE6E6E6', sheet: '#1C1C1F'
  }, '#6CB8FF');
}
