/**
 * StartupOnboardingHaptics.ets — Phone linear-motor haptic choreographer for
 * RemoteDesktop's First Install & Post-Update startup experience.
 *
 * Uses HarmonyOS @ohos.vibrator VibratorPatternBuilder (API 18+ HD linear motor)
 * with graceful VibratePreset fallback, and stays completely silent on PC/2in1,
 * devices without a vibrator, or whenever system reduced-motion is enabled.
 */
import vibrator from '@ohos.vibrator';
import { AppMotion } from '../common/Theme';
import { StartupHapticCue, StartupIntroVariant } from './StartupOnboardingPolicy';
import { startupOnboardingExperienceEnabled } from './StartupOnboardingGate';

interface VibratorCap {
  probed: boolean;
  hasVibrator: boolean;
  hdSupported: boolean;
}

/**
 * A continuous event's curve needs at least 4 points (the vibrator service answers 401 otherwise, which left every
 * continuous cue silent on the phone); each curve here ends with a point at the event's own duration.
 */
class StartupOnboardingHapticsImpl {
  private cap: VibratorCap = { probed: false, hasVibrator: false, hdSupported: false };

  private probe(): VibratorCap {
    if (this.cap.probed) { return this.cap; }
    this.cap.probed = true;
    try {
      const infos: vibrator.VibratorInfo[] = vibrator.getVibratorInfoSync();
      if (infos && infos.length > 0) {
        this.cap.hasVibrator = true;
        for (let i = 0; i < infos.length; i++) {
          if (infos[i].isHdHapticSupported) {
            this.cap.hdSupported = true;
            break;
          }
        }
      }
    } catch (_e) {
      this.cap.hasVibrator = false;
      this.cap.hdSupported = false;
    }
    return this.cap;
  }

  private canFire(): boolean {
    if (!startupOnboardingExperienceEnabled()) { return false; }
    if (AppMotion.reduced()) { return false; }
    if (AppStorage.get<boolean>('isDesktopDevice') === true) { return false; }
    return this.probe().hasVibrator;
  }

  /**
   * A short tap. On the phone (SGT-AL10) a pattern transient event without a curve is rejected by the vibrator
   * service ("size of curve point is out of bounds, size:0"), so taps use the system preset effects instead.
   */
  private fireTransient(intensity: number, _frequency: number, effectId: string): void {
    if (!this.canFire()) { return; }
    try {
      if (!vibrator.isSupportEffectSync(effectId)) { return; }
      vibrator.startVibration(
        { type: 'preset', effectId: effectId, count: 1, intensity: Math.max(20, Math.min(100, intensity)) },
        { id: 0, usage: 'touch' }
      ).catch((): void => {});
    } catch (_e) { /* silent on unsupported hardware */ }
  }

  private fireContinuous(
    durationMs: number,
    intensity: number,
    frequency: number,
    points: vibrator.VibratorCurvePoint[] | undefined,
    fallbackEffect: string
  ): void {
    if (!this.canFire()) { return; }
    try {
      if (this.cap.hdSupported) {
        const builder: vibrator.VibratorPatternBuilder = new vibrator.VibratorPatternBuilder();
        const param: vibrator.ContinuousParam = points !== undefined
          ? { intensity, frequency, points }
          : { intensity, frequency };
        builder.addContinuousEvent(0, durationMs, param);
        vibrator.startVibration(
          { type: 'pattern', pattern: builder.build() },
          { id: 0, usage: 'touch' }
        ).catch((): void => {});
      } else {
        vibrator.startVibration(
          { type: 'preset', effectId: fallbackEffect, count: 1, intensity: Math.max(20, intensity) },
          { id: 0, usage: 'touch' }
        ).catch((): void => {});
      }
    } catch (_e) { /* silent on unsupported hardware */ }
  }

  /**
   * One cue of the startup score, each on a visible move of the film (StartupOnboardingPolicy's haptic score).
   * Light like Apple's taptics: the hold beats are silence. The pen and brush curves are derived from the film's
   * own paths by tools/startup-intro-film/scripts/haptic_curves.mjs (16 points, intensity gain 0..1).
   */
  playCue(cue: StartupHapticCue, variant: StartupIntroVariant): void {
    if (!this.canFire()) { return; }
    if (cue === 'hello_write') {
      const times: number[] = [0, 123, 247, 370, 493, 617, 740, 863, 987, 1110, 1233, 1357, 1480, 1603, 1727, 1850];
      // Pen pressure along 'hello': heavier on each downstroke (h, e, l, l, o and the tail), light on the loops.
      const gains: number[] = [0.35, 0.35, 1, 1, 0.8, 0.35, 0.91, 0.35, 1, 0.35, 0.97, 1, 0.35, 0.71, 0.35, 0.35];
      this.fireContinuous(1850, 24, 36, this.curve(times, gains), 'haptic.effect.soft');
      return;
    }
    if (cue === 'glide') {
      // The pen leaves 'hello' and the camera glides to RD: one soft low swell, like air.
      this.fireContinuous(880, 18, 24, this.curve([0, 220, 440, 660, 880], [0.2, 0.7, 1, 0.6, 0.15]), 'haptic.effect.soft');
      return;
    }
    if (cue === 'rd_draw') {
      // The brush reveals RD: pressure follows the brush's width along the ribbon (heaviest on R's arch and D's bowl).
      const ms: number = variant === 'first_install' ? 1050 : 1100;
      const times: number[] = [];
      for (let i = 0; i < 16; i++) { times.push(Math.round(ms * i / 15)); }
      // The first install's R is picked up from the ligature at speed, so its pressure rises sooner.
      const gains: number[] = variant === 'first_install'
        ? [0.35, 0.46, 0.59, 0.76, 0.93, 0.95, 0.78, 0.61, 0.61, 0.88, 0.99, 0.98, 0.86, 0.7, 0.59, 0.5]
        : [0.35, 0.37, 0.45, 0.57, 0.75, 0.95, 0.89, 0.61, 0.61, 0.95, 0.99, 0.85, 0.68, 0.58, 0.52, 0.5];
      this.fireContinuous(ms, 30, 50, this.curve(times, gains), 'haptic.effect.soft');
      return;
    }
    if (cue === 'settle') {
      // RD locks into place: one crisp detent.
      this.fireTransient(46, 70, 'haptic.effect.sharp');
      return;
    }
    if (cue === 'trace') {
      // A glow runs RD's stroke from its first point to its last: a light, travelling hum, easing in and out with it.
      const ms: number = variant === 'first_install' ? 700 : 650;
      this.fireContinuous(ms, 22, 70, this.curve([0, Math.round(ms * 0.2), Math.round(ms * 0.5), Math.round(ms * 0.8), ms],
        [0.15, 0.45, 0.6, 0.45, 0.2], [0, 10, 20, 10, 0]), 'haptic.effect.soft');
      return;
    }
    if (cue === 'ignite') {
      // The whole logo lights to its edge (crest 240 ms in), then the glow settles into its slow flow.
      const ms: number = 760;
      this.fireContinuous(ms, 36, 60, this.curve([0, 120, 240, 300, 500, ms],
        [0.25, 0.7, 1, 0.6, 0.25, 0.08], [-10, 10, 30, 15, -5, -15]), 'haptic.effect.soft');
      return;
    }
    if (cue === 'zoom') {
      // The push into the camera: a crescendo, rising in strength and pitch, cut as the sky takes over.
      const ms: number = 1200;
      const times: number[] = [];
      const gains: number[] = [];
      const pitch: number[] = [];
      for (let i = 0; i < 8; i++) {
        const x: number = i / 7;
        times.push(Math.round(ms * x));
        gains.push(Math.round((0.15 + 0.85 * Math.pow(x, 1.8)) * 100) / 100);
        pitch.push(Math.round(-20 + 45 * x));
      }
      this.fireContinuous(ms, 48, 40, this.curve(times, gains, pitch), 'haptic.effect.sharp');
      return;
    }
    if (cue === 'card_land') {
      // The glass card settles: a warm, soft landing.
      this.fireTransient(52, 36, 'haptic.effect.soft');
    }
  }

  /** Curve points for a continuous event (4..16 points; the vibrator service rejects fewer). */
  private curve(times: number[], gains: number[], pitch?: number[]): vibrator.VibratorCurvePoint[] {
    const points: vibrator.VibratorCurvePoint[] = [];
    for (let i = 0; i < times.length; i++) {
      points.push({ time: times[i], intensity: gains[i], frequency: pitch !== undefined ? pitch[i] : 0 });
    }
    return points;
  }

  /** Crisp micro detent for pills, tabs, and expandable rows inside the glass card. */
  playCardTap(): void {
    this.fireTransient(34, 86, 'haptic.effect.soft');
  }

  /** Gentle pulse when morphing between onboarding slides or entering Pro stage. */
  playStepMorph(): void {
    this.fireTransient(40, 52, 'haptic.effect.soft');
  }

  /** Soft settling tap on dismiss / finish. */
  playDismiss(): void {
    this.fireTransient(42, 42, 'haptic.effect.soft');
  }

  /** Stops any active continuous intro vibration immediately (e.g. on skip or page exit). */
  stop(): void {
    if (!this.cap.hasVibrator) { return; }
    try {
      vibrator.stopVibration().catch((): void => {});
    } catch (_e) { /* silent */ }
  }
}

export const startupOnboardingHaptics: StartupOnboardingHapticsImpl = new StartupOnboardingHapticsImpl();
