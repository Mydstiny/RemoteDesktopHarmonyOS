/**
 * AppTokens — the one scale every page draws from: type, spacing, corner radius, control sizes, strokes, elevation
 * and toast durations. Colours stay in the theme palette (Theme.ets) and motion in AppMotion; this file holds only
 * the numbers, so it has no AppStorage, account or entitlement dependency.
 *
 * The values follow what the app already uses most (12/13/14/16/18 type, 8/10/12/16/20 radius, a 4vp grid), so a page
 * moves onto a token without a visible jump. Odd one-off values (9, 11, 15, 17, 19, 21 radius; 3/7/11/13 padding) map
 * to the nearest step.
 */

/** One step of the type scale: font size and the line height that goes with it, both in fp. */
export interface AppTypeStep {
  size: number;
  lineHeight: number;
}

/**
 * Type scale. 12fp is the smallest text a reader is meant to read; `micro` is only for badges and counters inside a
 * pill, never for a sentence.
 */
export class AppType {
  /** Badge counts, tags inside a pill. Not for body text. */
  static readonly micro: AppTypeStep = { size: 10, lineHeight: 14 };
  /** Captions, helper text under a field, timestamps. The floor for readable text. */
  static readonly caption: AppTypeStep = { size: 12, lineHeight: 16 };
  /** Secondary row text, chips, small buttons. */
  static readonly footnote: AppTypeStep = { size: 13, lineHeight: 18 };
  /** Default body text, list rows, inputs. */
  static readonly body: AppTypeStep = { size: 14, lineHeight: 20 };
  /** Prominent body: primary row titles, buttons. */
  static readonly callout: AppTypeStep = { size: 16, lineHeight: 22 };
  /** Section and card titles. */
  static readonly headline: AppTypeStep = { size: 18, lineHeight: 24 };
  /** Sheet and dialog titles. */
  static readonly title3: AppTypeStep = { size: 20, lineHeight: 26 };
  /** Page titles. */
  static readonly title2: AppTypeStep = { size: 24, lineHeight: 30 };
  /** Large page header, empty-state hero. */
  static readonly title1: AppTypeStep = { size: 28, lineHeight: 34 };
  /** Big numbers: codes, counters, prices. */
  static readonly display: AppTypeStep = { size: 34, lineHeight: 40 };

  /** Largest system font scale a dense control row (chips, toolbars, tabs) follows before it would overflow. */
  static readonly denseMaxFontScale: number = 1.3;
  /** Largest system font scale ordinary text follows. */
  static readonly maxFontScale: number = 1.75;
}

/** Font weights, so a page says what a text is rather than which number it happens to use. */
export class AppWeight {
  static readonly regular: number = 400;
  static readonly medium: number = 500;
  static readonly semibold: number = 600;
  static readonly bold: number = 700;
}

/** Spacing on a 4vp grid, with 2 and 6 for tight inline gaps. */
export class AppSpace {
  static readonly xxs: number = 2;
  static readonly xs: number = 4;
  static readonly sm: number = 6;
  static readonly md: number = 8;
  static readonly lg: number = 12;
  static readonly xl: number = 16;
  static readonly xxl: number = 20;
  static readonly xxxl: number = 24;
  static readonly huge: number = 32;

  /** Inner padding of a sheet or page body. */
  static readonly sheetPadding: number = 20;
  /** Inner padding of a card. */
  static readonly cardPadding: number = 16;
  /** Gap between two sections of a settings list. */
  static readonly sectionGap: number = 16;
  /** Gap between rows inside one group. */
  static readonly rowGap: number = 8;
}

/** Corner radius. Nested surfaces step down one level: a 16 card holds 12 controls, a 12 control holds 8 chips. */
export class AppRadius {
  static readonly xs: number = 4;
  static readonly sm: number = 8;
  /** Buttons, inputs, list-row highlights. */
  static readonly md: number = 10;
  static readonly lg: number = 12;
  /** Cards. */
  static readonly xl: number = 16;
  /** Sheets, dialogs, floating panels. */
  static readonly xxl: number = 20;
  static readonly xxxl: number = 24;
  /** Pills and round buttons. */
  static readonly full: number = 999;
}

/** Control and icon sizes in vp. */
export class AppSize {
  /** Smallest tap target for anything touchable (WCAG 2.5.5 / HarmonyOS design guide). */
  static readonly minTouchTarget: number = 44;
  /** PC/2in1 with a pointer may go down to this for dense toolbars. */
  static readonly minPointerTarget: number = 32;

  static readonly controlSm: number = 32;
  static readonly controlMd: number = 40;
  static readonly controlLg: number = 48;
  /** The full-width primary action at the bottom of a sheet. */
  static readonly controlXl: number = 52;

  static readonly iconXs: number = 14;
  static readonly iconSm: number = 16;
  static readonly iconMd: number = 20;
  static readonly iconLg: number = 24;
  static readonly iconXl: number = 32;

  static readonly spinnerSm: number = 20;
  static readonly spinnerMd: number = 32;
  static readonly spinnerLg: number = 40;

  static readonly settingsRowMinHeight: number = 56;
  static readonly sheetHeaderMinHeight: number = 64;
}

/** Border widths. 0.5 reads as a hairline on high-density screens; use `thin` on anything that must stay visible. */
export class AppStroke {
  static readonly hairline: number = 0.5;
  static readonly thin: number = 1;
  static readonly focus: number = 2;
}

/** How high a surface floats. Each level has a light and a dark shadow; dark mode shadows are darker and wider. */
export enum AppElevationLevel {
  NONE = 0,
  /** Cards resting on the page. */
  LOW = 1,
  /** Floating bars, menus, popovers. */
  MID = 2,
  /** Dialogs and the panels above everything. */
  HIGH = 3
}

export function appElevation(level: AppElevationLevel, dark: boolean): ShadowOptions {
  switch (level) {
    case AppElevationLevel.LOW:
      return dark ? { radius: 12, color: 'rgba(0,0,0,0.36)', offsetX: 0, offsetY: 4 } :
        { radius: 12, color: 'rgba(0,0,0,0.06)', offsetX: 0, offsetY: 2 };
    case AppElevationLevel.MID:
      return dark ? { radius: 24, color: 'rgba(0,0,0,0.42)', offsetX: 0, offsetY: 8 } :
        { radius: 24, color: 'rgba(0,0,0,0.10)', offsetX: 0, offsetY: 6 };
    case AppElevationLevel.HIGH:
      return dark ? { radius: 36, color: 'rgba(0,0,0,0.48)', offsetX: 0, offsetY: 12 } :
        { radius: 36, color: 'rgba(0,0,0,0.16)', offsetX: 0, offsetY: 10 };
    default:
      return { radius: 0, color: 'rgba(0,0,0,0)', offsetX: 0, offsetY: 0 };
  }
}

/** How long a toast stays, by what it says. */
export class AppToastDuration {
  /** A short confirmation: 已复制, 已保存. */
  static readonly short: number = 1500;
  /** A normal notice. */
  static readonly normal: number = 2000;
  /** A failure or anything with a reason to read. */
  static readonly long: number = 3000;
}
