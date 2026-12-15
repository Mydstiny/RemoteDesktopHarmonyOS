import { AppMotion } from '../../common/Theme';
import { AppElevationLevel, appElevation } from '../../common/AppTokens';

/**
 * How a button answers a press: like a drop of liquid glass it swells a little, its rim lights up and it lifts off the
 * page, then settles without ringing. The resting button only carries a thin lit lip. Shared by AppButton,
 * AppIconButton, AppChip and the home group strip, so every button feels the same as the sliding segments and switches.
 */

/** Wide controls swell mostly in height, so two buttons in a row never touch. */
export function liquidPressScale(pressed: boolean, round: boolean = false): ScaleOptions {
  if (!pressed || AppMotion.reduced()) { return { x: 1, y: 1 }; }
  return round ? { x: 1.1, y: 1.1 } : { x: 1.025, y: 1.07 };
}

/** The rim: bright while pressed. */
export function liquidRimColor(pressed: boolean, dark: boolean): string {
  if (!pressed) { return 'rgba(255,255,255,0)'; }
  return dark ? 'rgba(255,255,255,0.5)' : 'rgba(255,255,255,0.95)';
}

export function liquidPressShadow(pressed: boolean, dark: boolean): ShadowOptions {
  return appElevation(pressed ? AppElevationLevel.MID : AppElevationLevel.NONE, dark);
}

/** Light let into pressed glass. */
export function liquidPressLight(pressed: boolean): number { return pressed ? 1.08 : 1; }

export function liquidPressMotion(): AnimateParam { return AppMotion.spring(AppMotion.springSnappy()); }
