import { t } from './i18n/I18nService';
/**
 * RustDesk image quality as the official clients offer it. The stored value is one number:
 * - 0 速度优先, 1 平衡, 2 画质优先: the peer's Low / Balanced / Best tiers (0.5x / 0.67x / 1.5x its base bitrate);
 * - custom: `percent << 8`, exactly the `custom_image_quality` the official clients send. The peer turns a percent
 *   into a bitrate ratio of percent x 2 / 100: 50% = 1x, 100% = 2x, 2000% = 40x, its ceiling (1080p ≈ 83 Mbps).
 *
 * Above 100% (and above 30 FPS in custom mode) is behind the 「更高画质」 switch, off by default on every server.
 * 最高画质 is one tap: the switch on and custom 2000%.
 */

export const RUSTDESK_QUALITY_LOW: number = 0;
export const RUSTDESK_QUALITY_BALANCED: number = 1;
export const RUSTDESK_QUALITY_BEST: number = 2;
export const RUSTDESK_CUSTOM_QUALITY_MIN_PERCENT: number = 10;
/** Highest custom percent with 「更高画质」 off. */
export const RUSTDESK_CUSTOM_QUALITY_STANDARD_MAX_PERCENT: number = 100;
/** The peer's ceiling (40x its base bitrate). */
export const RUSTDESK_CUSTOM_QUALITY_MAX_PERCENT: number = 2000;
/** Custom mode without 「更高画质」 keeps the official 30 FPS cap. */
export const RUSTDESK_CUSTOM_STANDARD_FPS_CAP: number = 30;
/** Preference key of the 「更高画质」 switch. */
export const RUSTDESK_QUALITY_MORE_KEY: string = 'rustdeskQualityMoreEnabled';

/** Custom percents offered without and with 「更高画质」. */
export const RUSTDESK_CUSTOM_QUALITY_STANDARD_CHOICES: number[] = [25, 50, 75, 100];
export const RUSTDESK_CUSTOM_QUALITY_MORE_CHOICES: number[] = [200, 500, 1000, 2000];

function clampPercent(percent: number): number {
  const value: number = Number.isFinite(percent) ? Math.round(percent) : 50;
  return Math.max(RUSTDESK_CUSTOM_QUALITY_MIN_PERCENT, Math.min(RUSTDESK_CUSTOM_QUALITY_MAX_PERCENT, value));
}

/** The stored value of a custom percent (official `custom_image_quality`). */
export function rustDeskCustomQualityValue(percent: number): number {
  return clampPercent(percent) * 256;
}

/** The custom percent of a stored value, or 0 for a tier or an invalid value. */
export function rustDeskCustomQualityPercent(quality: number): number {
  if (!Number.isSafeInteger(quality) || quality < 256 || quality % 256 !== 0) { return 0; }
  const percent: number = quality / 256;
  return percent >= RUSTDESK_CUSTOM_QUALITY_MIN_PERCENT && percent <= RUSTDESK_CUSTOM_QUALITY_MAX_PERCENT ?
    percent : 0;
}

export function isRustDeskCustomQuality(quality: number): boolean {
  return rustDeskCustomQualityPercent(quality) > 0;
}

/** A tier or a valid custom value; anything else is 平衡. */
export function normalizeRustDeskImageQuality(quality: number): number {
  if (quality === RUSTDESK_QUALITY_LOW || quality === RUSTDESK_QUALITY_BALANCED ||
    quality === RUSTDESK_QUALITY_BEST || isRustDeskCustomQuality(quality)) {
    return quality;
  }
  return RUSTDESK_QUALITY_BALANCED;
}

/**
 * What is sent: without 「更高画质」 a custom percent above 100% falls back to 100% (the switch was turned off after
 * picking a higher one); tiers are sent as they are.
 */
export function rustDeskEffectiveImageQuality(quality: number, moreEnabled: boolean): number {
  const normalized: number = normalizeRustDeskImageQuality(quality);
  const percent: number = rustDeskCustomQualityPercent(normalized);
  if (percent > RUSTDESK_CUSTOM_QUALITY_STANDARD_MAX_PERCENT && !moreEnabled) {
    return rustDeskCustomQualityValue(RUSTDESK_CUSTOM_QUALITY_STANDARD_MAX_PERCENT);
  }
  return normalized;
}

export function rustDeskMaxImageQuality(): number {
  return rustDeskCustomQualityValue(RUSTDESK_CUSTOM_QUALITY_MAX_PERCENT);
}

/** 最高画质 is on: custom 2000% with 「更高画质」 on. */
export function isRustDeskMaxImageQuality(quality: number, moreEnabled: boolean): boolean {
  return moreEnabled && rustDeskCustomQualityPercent(quality) === RUSTDESK_CUSTOM_QUALITY_MAX_PERCENT;
}

/** The peer's bitrate ratio for a value (its base bitrate times this). */
export function rustDeskQualityBitrateRatio(quality: number): number {
  const percent: number = rustDeskCustomQualityPercent(quality);
  if (percent > 0) { return percent * 2 / 100; }
  if (quality === RUSTDESK_QUALITY_LOW) { return 0.5; }
  if (quality === RUSTDESK_QUALITY_BEST) { return 1.5; }
  return 0.67;
}

/** Short label: 速度优先 / 平衡 / 画质优先 / 自定义 300% / 最高画质. */
export function rustDeskImageQualityLabel(quality: number, moreEnabled: boolean = true): string {
  const effective: number = rustDeskEffectiveImageQuality(quality, moreEnabled);
  if (isRustDeskMaxImageQuality(effective, moreEnabled)) { return t('rustdesk.rustdeskdiagnosticshud.3c3e73', undefined, '最高画质'); }
  const percent: number = rustDeskCustomQualityPercent(effective);
  if (percent > 0) { return t('rustdesk.rustdeskdiagnosticshud.beeef1', undefined, '自定义 ') + percent.toString() + '%'; }
  if (effective === RUSTDESK_QUALITY_LOW) { return t('rustdesk.rustdeskimagequalitypolicy.63ceee', undefined, '速度优先'); }
  if (effective === RUSTDESK_QUALITY_BEST) { return t('rustdesk.rustdeskdiagnosticshud.c2686b', undefined, '画质优先'); }
  return t('rustdesk.rustdeskdiagnosticshud.d86368', undefined, '平衡');
}

/** One line under the quality choices: what the value asks of the peer's encoder. */
export function rustDeskImageQualityDetail(quality: number, moreEnabled: boolean): string {
  const effective: number = rustDeskEffectiveImageQuality(quality, moreEnabled);
  const ratio: number = rustDeskQualityBitrateRatio(effective);
  const ratioText: string = ratio >= 10 ? Math.round(ratio).toString() : (Math.round(ratio * 100) / 100).toString();
  return t('rustdesk.rustdeskimagequalitypolicy.99b689', undefined, '远端编码码率约为基准的 ') + ratioText + t('rustdesk.rustdeskimagequalitypolicy.d723b3', undefined, ' 倍（1080p 基准约 2 Mbps），实际还会随网络自适应下调');
}

/**
 * The frame-rate choice sent with a value: custom without 「更高画质」 keeps the official 30 FPS cap; 0 (auto) and
 * the tiers pass through (the native layer pins 画质优先 to 30).
 */
export function rustDeskQualityRequestedFps(quality: number, fps: number, moreEnabled: boolean): number {
  if (isRustDeskCustomQuality(rustDeskEffectiveImageQuality(quality, moreEnabled)) && !moreEnabled &&
    fps > RUSTDESK_CUSTOM_STANDARD_FPS_CAP) {
    return RUSTDESK_CUSTOM_STANDARD_FPS_CAP;
  }
  return fps;
}

/** The next value of the session's quality shortcut: 速度优先 → 平衡 → 画质优先 → 最高画质 → 速度优先. */
export function nextRustDeskImageQuality(quality: number, moreEnabled: boolean): number {
  const effective: number = rustDeskEffectiveImageQuality(quality, moreEnabled);
  if (isRustDeskCustomQuality(effective)) { return RUSTDESK_QUALITY_LOW; }
  if (effective === RUSTDESK_QUALITY_BEST) { return rustDeskMaxImageQuality(); }
  return effective + 1;
}
