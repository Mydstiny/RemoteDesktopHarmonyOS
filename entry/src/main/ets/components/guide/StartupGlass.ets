/**
 * StartupGlass.ets — The startup guide's glass card and how it arrives, shared by the first-install card and the
 * update / Pro sheets, aligned with the reference recording:
 * - glass: a wide backdrop blur with a little extra saturation, so the sky's colour tints the card while its
 *   shapes melt away; about half white; a hairline rim brightest along the top edge.
 * - arrival: the card rises from below the screen on a critically damped spring (no bounce, long settle) and its
 *   content pulls from a heavy blur into focus over about a second.
 */
import { curves } from '@kit.ArkUI';
import { AppMotion } from '../../common/Theme';
import { twinScaleDuration, twinScaleSpringResponse } from '../../common/TwinClock';

/** Blur (vp) the content starts from as the card rises. */
export const STARTUP_CONTENT_FOCUS_BLUR: number = 22;
/** Rise distance (vp) for a sheet the system already slides in: the card settles the last stretch itself. */
export const STARTUP_SHEET_CARD_RISE: number = 220;

export function startupGlassEffect(dark: boolean, pro: boolean): BackgroundEffectOptions {
  // Light enough that the sky's own light shows through (the reference's card is tinted by what is behind it).
  const color: string = dark ? (pro ? '#80111938' : '#6614182E') : (pro ? '#85F3F6FF' : '#75FFFFFF');
  return { radius: 72, saturation: dark ? 1.6 : 1.8, brightness: dark ? 1.0 : 1.04, color: color };
}

/** A hairline rim: brightest on top, as light from above catches the glass edge. */
export function startupGlassRim(dark: boolean): EdgeColors {
  return dark
    ? { top: '#66BFD9FF', left: '#33A2C4FF', right: '#33A2C4FF', bottom: '#2299BBEE' }
    : { top: '#F2FFFFFF', left: '#A6FFFFFF', right: '#A6FFFFFF', bottom: '#80FFFFFF' };
}

/** The card's rise: critically damped (ζ ≈ 1), response ≈ 0.57 s, so it decelerates into place without a bounce. */
export function startupCardRise(): AnimateParam {
  if (AppMotion.reduced()) { return { duration: 0 }; }
  // interpolatingSpring(v0, mass, stiffness, damping): response 2π/√k, ζ = c / (2√k).
  const stiffness: number = Math.pow(2 * Math.PI / twinScaleSpringResponse(0.57), 2);
  return { curve: curves.interpolatingSpring(0, 1, stiffness, 2 * Math.sqrt(stiffness)) };
}

/** The content's focus pull, a beat after the card starts to rise. */
export function startupContentFocus(): AnimateParam {
  if (AppMotion.reduced()) { return { duration: 0 }; }
  return { duration: twinScaleDuration(1000), delay: twinScaleDuration(120), curve: curves.cubicBezierCurve(0.22, 1, 0.36, 1) };
}
