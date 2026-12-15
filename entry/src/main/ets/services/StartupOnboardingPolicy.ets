/**
 * StartupOnboardingPolicy.ets — Timing and layout policy for RemoteDesktop's First Install and Post-Update
 * startup experience.
 *
 * The opening itself is a pre-rendered video (rawfile/startup/intro_*.mp4) made by tools/startup-intro-film:
 * drawing it live on the phone cost the render service a full-canvas layer per additive op and froze the
 * compositor. The app only plays it and fires its own beats on the video's clock: the sky crossfade, the
 * version badge, the haptic score and the card reveal. INTRO_BEATS mirrors the film's BEATS (film.js), and
 * scripts/tests/test_startup_onboarding_policy.cjs checks the two agree.
 *
 * Intentionally free of @kit.* imports so host Node tests and ohosTest unit tests verify every invariant directly.
 */

export type StartupIntroVariant = 'first_install' | 'release_notes';

/** The first-install opening is written in one of two words, picked at random each time it plays. */

export type StartupHapticCue =
  'hello_write' | 'glide' | 'rd_draw' | 'settle' | 'trace' | 'ignite' | 'zoom' | 'card_land';

export interface StartupGlassCardLayout {
  /** Whether the card sits anchored near the bottom (Phone) vs centered (Pad/PC). */
  anchoredBottom: boolean;
  /** Outer horizontal padding in vp. */
  horizontalMargin: number;
  /** Open sky reserved above the floating card on Phone (in vp). */
  topSkyReserve: number;
  /** Floating gap above the bottom safe area on Phone (in vp). */
  bottomFloatMargin: number;
  /** Maximum card width in vp. */
  maxWidth: number;
  /** Corner radius of the floating glass card in vp. */
  cornerRadius: number;
}

export interface StartupPreviewRequest {
  variant: StartupIntroVariant;
}

/** The film's beats the app acts on, in ms from the first video frame. */
export interface StartupIntroBeats {
  /** The still sky starts to fade in over the zoom-through's wash of light. */
  skyStartMs: number;
  /** The sky is fully in. */
  skyEndMs: number;
  /** The guide card starts to rise. */
  cardRevealMs: number;
  /** The video's last frame. */
  totalMs: number;
  /** Version badge fade in / out (release_notes only; both 0 for first_install). */
  badgeInMs: number;
  badgeOutMs: number;
}

/** What the app layers over the video at a moment of it. */
export interface StartupIntroOverlay {
  skyOpacity: number;
  versionBadgeOpacity: number;
  cardRevealed: boolean;
  introCompleted: boolean;
}

export const STARTUP_PREVIEW_PARAM_KEY: string = 'previewStartupMode';

/**
 * Release gate for the new startup onboarding opening, sky backdrop, floating glass showcase cards, phone
 * startup haptics, and Settings replay triggers. Strictly Debug-only unless `releaseOpen` is explicitly opened.
 */
export function isStartupOnboardingExperienceEnabled(debugBuild: boolean, releaseOpen: boolean): boolean {
  return debugBuild || releaseOpen;
}

const FIRST_INSTALL_BEATS: StartupIntroBeats = {
  skyStartMs: 6850, skyEndMs: 7250, cardRevealMs: 7000, totalMs: 7300, badgeInMs: 0, badgeOutMs: 0
};
const RELEASE_NOTES_BEATS: StartupIntroBeats = {
  skyStartMs: 3850, skyEndMs: 4250, cardRevealMs: 4000, totalMs: 4300, badgeInMs: 1350, badgeOutMs: 2600
};

export const FIRST_INSTALL_INTRO_TOTAL_MS: number = FIRST_INSTALL_BEATS.totalMs;
export const RELEASE_NOTES_INTRO_TOTAL_MS: number = RELEASE_NOTES_BEATS.totalMs;
export const FIRST_INSTALL_CARD_REVEAL_MS: number = FIRST_INSTALL_BEATS.cardRevealMs;
export const RELEASE_NOTES_CARD_REVEAL_MS: number = RELEASE_NOTES_BEATS.cardRevealMs;

/** If the video has not started this long after the page asked for it, the intro is skipped to the card. */
export const STARTUP_VIDEO_START_TIMEOUT_MS: number = 1800;

export function introBeats(variant: StartupIntroVariant): StartupIntroBeats {
  return variant === 'first_install' ? FIRST_INSTALL_BEATS : RELEASE_NOTES_BEATS;
}

export function introDurationMs(variant: StartupIntroVariant): number {
  return introBeats(variant).totalMs;
}

export function introCardRevealMs(variant: StartupIntroVariant): number {
  return introBeats(variant).cardRevealMs;
}

export function clamp01(value: number): number {
  if (!Number.isFinite(value)) { return 0; }
  return Math.max(0, Math.min(1, value));
}

function smoothRange(value: number, start: number, end: number): number {
  if (end <= start) { return value >= end ? 1 : 0; }
  return clamp01((value - start) / (end - start));
}

function easeInOutSine(t: number): number {
  return (1 - Math.cos(Math.PI * clamp01(t))) * 0.5;
}

/**
 * The layers the app puts over the video at `elapsedMs` of it. Under reduced motion there is no video:
 * the sky and the card are there at once.
 */
export function introOverlayAt(variant: StartupIntroVariant, elapsedMs: number, reducedMotion: boolean): StartupIntroOverlay {
  const beats: StartupIntroBeats = introBeats(variant);
  if (reducedMotion) {
    return { skyOpacity: 1, versionBadgeOpacity: 0, cardRevealed: true, introCompleted: true };
  }
  const ms: number = Math.max(0, Number.isFinite(elapsedMs) ? elapsedMs : 0);
  let badge: number = 0;
  if (beats.badgeOutMs > beats.badgeInMs) {
    badge = easeInOutSine(smoothRange(ms, beats.badgeInMs, beats.badgeInMs + 340)) *
      (1 - easeInOutSine(smoothRange(ms, beats.badgeOutMs - 420, beats.badgeOutMs)));
  }
  return {
    skyOpacity: easeInOutSine(smoothRange(ms, beats.skyStartMs, beats.skyEndMs)),
    versionBadgeOpacity: clamp01(badge),
    cardRevealed: ms >= beats.cardRevealMs,
    introCompleted: ms >= beats.totalMs
  };
}

/** The rawfile path of the intro video for a variant and window shape. The first install opens with "hello" only. */
export function introVideoRawfile(variant: StartupIntroVariant, landscape: boolean): string {
  const shape: string = landscape ? 'landscape' : 'portrait';
  return variant === 'first_install' ? `startup/intro_first_install_hello_${shape}.mp4` : `startup/intro_release_notes_${shape}.mp4`;
}

/**
 * Lowest point of the lit RD, glow included, while the update's version line shows (1.35 s to the swell's end at
 * 3.10 s), as a fraction of the film's height. Measured on the rendered films: landscape 0.652, portrait 0.605.
 */
export const INTRO_RD_BOTTOM_LANDSCAPE: number = 0.66;
export const INTRO_RD_BOTTOM_PORTRAIT: number = 0.61;
const INTRO_FILM_ASPECT_LANDSCAPE: number = 2560 / 1600;
const INTRO_FILM_ASPECT_PORTRAIT: number = 1320 / 2848;
/** Clear space between RD's glow and the version line, in vp. */
export const INTRO_BADGE_GAP_VP: number = 14;

/**
 * Top of the update's version line in a `width` x `height` area (vp): just under RD's lowest point as the film shows
 * there. The film is scaled to cover the area (ImageFit.Cover), so a fixed percentage of the area put the line under
 * RD on the PC's landscape window, where the film is cropped top and bottom (2026-12-09).
 */
export function introBadgeTop(width: number, height: number, landscape: boolean): number {
  if (!(width > 0) || !(height > 0)) { return 0; }
  const aspect: number = landscape ? INTRO_FILM_ASPECT_LANDSCAPE : INTRO_FILM_ASPECT_PORTRAIT;
  const bottom: number = landscape ? INTRO_RD_BOTTOM_LANDSCAPE : INTRO_RD_BOTTOM_PORTRAIT;
  // Cover: the film is as large as needed to fill both sides; its height on screen and the part cropped above.
  const filmHeight: number = Math.max(height, width / aspect);
  const cropTop: number = (filmHeight - height) / 2;
  return filmHeight * bottom - cropTop + INTRO_BADGE_GAP_VP;
}

/** The rawfile path of the still sky behind the guide cards. */
export function introSkyRawfile(dark: boolean, landscape: boolean): string {
  return `startup/sky_${dark ? 'dark' : 'light'}_${landscape ? 'landscape' : 'portrait'}.jpg`;
}

/**
 * How long GuidePage waits for its sheet to show before it falls back to drawing the content in the page.
 * While the opening intro still holds the card back, the wait also covers the rest of the intro up to the card
 * reveal; otherwise a slow first frame made the fallback card land over the running intro (phone twin,
 * 2026-12-09). Once the card is revealed, or with the intro off or for the Pro sheet, it is just `baseMs`.
 */
export function introContentDeadlineMs(
  experienceEnabled: boolean,
  cardRevealed: boolean,
  proStage: boolean,
  variant: StartupIntroVariant,
  baseMs: number
): number {
  if (!experienceEnabled || cardRevealed || proStage) {
    return baseMs;
  }
  return baseMs + introCardRevealMs(variant) + STARTUP_VIDEO_START_TIMEOUT_MS;
}

interface HapticScheduleEntry {
  atMs: number;
  cue: StartupHapticCue;
}

/**
 * Each cue lands on a visible move of the film (film.js BEATS); the holds between moves are silent. The card lands
 * about 0.25 s into its rise, when its spring has done most of the travel (and before the film's last frame).
 */
const FIRST_INSTALL_HAPTIC_SCORE: HapticScheduleEntry[] = [
  { atMs: 250, cue: 'hello_write' },
  { atMs: 2400, cue: 'glide' },
  { atMs: 2950, cue: 'rd_draw' },
  { atMs: 4100, cue: 'settle' },
  { atMs: 4450, cue: 'trace' },
  { atMs: 5080, cue: 'ignite' },
  { atMs: 5950, cue: 'zoom' },
  { atMs: FIRST_INSTALL_BEATS.cardRevealMs + 250, cue: 'card_land' }
];

const RELEASE_NOTES_HAPTIC_SCORE: HapticScheduleEntry[] = [
  { atMs: 150, cue: 'rd_draw' },
  { atMs: 1350, cue: 'settle' },
  { atMs: 1600, cue: 'trace' },
  { atMs: 2180, cue: 'ignite' },
  { atMs: 2950, cue: 'zoom' },
  { atMs: RELEASE_NOTES_BEATS.cardRevealMs + 250, cue: 'card_land' }
];

/**
 * Returns every haptic cue whose scheduled timestamp falls in `(prevMs, currMs]`.
 * Strictly monotonic and idempotent across ticks; returns [] under reduced motion.
 */
export function startupHapticCuesBetween(
  variant: StartupIntroVariant,
  prevMs: number,
  currMs: number,
  reducedMotion: boolean
): StartupHapticCue[] {
  if (reducedMotion || currMs <= prevMs) { return []; }
  const score: HapticScheduleEntry[] =
    variant === 'first_install' ? FIRST_INSTALL_HAPTIC_SCORE : RELEASE_NOTES_HAPTIC_SCORE;
  const fired: StartupHapticCue[] = [];
  for (let i = 0; i < score.length; i++) {
    const entry: HapticScheduleEntry = score[i];
    if (entry.atMs > prevMs && entry.atMs <= currMs) {
      fired.push(entry.cue);
    }
  }
  return fired;
}

/** Share of a phone's height left as open sky above the floating card, and its cap in vp. */
export const STARTUP_PHONE_SKY_RATIO: number = 0.24;
export const STARTUP_PHONE_SKY_MAX_VP: number = 220;

/**
 * Floating glass card geometry for Phone, Pad, and PC. On Phone (`sm`), leaves about a fifth of the screen as
 * open sky above the card; on Pad/PC, centers a generous floating glass panel.
 */
export function startupGlassCardLayout(
  breakpoint: string,
  viewportHeight: number,
  topSafeVp: number,
  bottomSafeVp: number
): StartupGlassCardLayout {
  const safeH: number = Number.isFinite(viewportHeight) && viewportHeight > 200 ? viewportHeight : 800;
  const topInset: number = Math.max(0, Number.isFinite(topSafeVp) ? topSafeVp : 0);
  const bottomInset: number = Math.max(0, Number.isFinite(bottomSafeVp) ? bottomSafeVp : 0);

  if (breakpoint === 'sm') {
    // Open sky above the card, as in the reference (about a quarter of the screen). The phone's card carries
    // title, line and points only (no picture since 2026-12-09), so a whole page still fits below it.
    const skyReserve: number = Math.round(Math.max(topInset + 56, Math.min(STARTUP_PHONE_SKY_MAX_VP, safeH * STARTUP_PHONE_SKY_RATIO)));
    return {
      anchoredBottom: true,
      horizontalMargin: 10,
      topSkyReserve: skyReserve,
      bottomFloatMargin: Math.max(10, bottomInset + 6),
      maxWidth: 460,
      cornerRadius: 38
    };
  }
  const wideMax: number = breakpoint === 'xl' ? 680 : 620;
  return {
    anchoredBottom: false,
    horizontalMargin: 28,
    topSkyReserve: Math.max(24, topInset + 16),
    bottomFloatMargin: Math.max(24, bottomInset + 16),
    maxWidth: wideMax,
    cornerRadius: 34
  };
}

/**
 * Parses an optional router params object into a validated preview replay request.
 */
export function resolveStartupPreviewParams(raw: Object | undefined): StartupPreviewRequest | null {
  if (raw === undefined || raw === null) { return null; }
  const record: Record<string, Object> = raw as Record<string, Object>;
  const value: Object | undefined = record[STARTUP_PREVIEW_PARAM_KEY];
  if (value === 'first_install') {
    return { variant: 'first_install' };
  }
  if (value === 'release_notes') {
    return { variant: 'release_notes' };
  }
  return null;
}
