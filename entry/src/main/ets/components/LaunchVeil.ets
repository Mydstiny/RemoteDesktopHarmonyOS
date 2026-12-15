import { AppMotion } from '../common/Theme';

const LAUNCH_VEIL_PENDING_KEY: string = 'launchVeilPending';

/** Under 「减少动态效果」 the hand-off is a plain cross-fade. */
const REDUCED_FADE_MS: number = 150;

/** When the home content starts to rise in, measured from the moment the veil starts to leave. */
export const LAUNCH_VEIL_CONTENT_DELAY_MS: number = 120;
/** The home content starts slightly small and grows to full size as the mark clears. */
export const LAUNCH_VEIL_CONTENT_START_SCALE: number = 0.96;
/** If the home page never reports ready (a load that throws early), the veil still leaves. */
export const LAUNCH_VEIL_FALLBACK_MS: number = 1500;
/** Ready means the first host data is in; wait a couple of frames so the cards have laid out. */
export const LAUNCH_VEIL_SETTLE_MS: number = 48;

/** What stands over the pages as the app opens (StartupVeil) goes on standing over the home page. */
export function markLaunchVeilPending(): void {
  AppStorage.setOrCreate<boolean>(LAUNCH_VEIL_PENDING_KEY, true);
}

/** One-shot: true only for the home page created under it. */
export function takeLaunchVeilPending(): boolean {
  const pending: boolean = AppStorage.get<boolean>(LAUNCH_VEIL_PENDING_KEY) === true;
  if (pending) {
    AppStorage.setOrCreate<boolean>(LAUNCH_VEIL_PENDING_KEY, false);
  }
  return pending;
}

/** How the home content animates in once the veil starts to leave. */
export function launchVeilContentAnimation(): AnimateParam {
  if (AppMotion.reduced()) {
    return { duration: REDUCED_FADE_MS, curve: Curve.Linear };
  }
  return { delay: LAUNCH_VEIL_CONTENT_DELAY_MS, curve: AppMotion.springStandard() };
}
