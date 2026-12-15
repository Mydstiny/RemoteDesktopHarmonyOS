import { describe, it, expect } from '@ohos/hypium';
import {
  FIRST_INSTALL_CARD_REVEAL_MS,
  FIRST_INSTALL_INTRO_TOTAL_MS,
  introBeats,
  introOverlayAt,
  introSkyRawfile,
  introVideoRawfile,
  isStartupOnboardingExperienceEnabled,
  RELEASE_NOTES_CARD_REVEAL_MS,
  RELEASE_NOTES_INTRO_TOTAL_MS,
  resolveStartupPreviewParams,
  startupGlassCardLayout,
  StartupHapticCue,
  startupHapticCuesBetween,
  StartupIntroOverlay
} from '../main/ets/services/StartupOnboardingPolicy';

export default function startupOnboardingPolicyTest(): void {
  describe('StartupOnboardingPolicy', (): void => {
    it('first_install_overlay_follows_the_film', 0, (): void => {
      const start: StartupIntroOverlay = introOverlayAt('first_install', 0, false);
      expect(start.skyOpacity).assertEqual(0);
      expect(start.cardRevealed).assertFalse();

      const reveal: StartupIntroOverlay = introOverlayAt('first_install', FIRST_INSTALL_CARD_REVEAL_MS, false);
      expect(reveal.cardRevealed).assertTrue();
      expect(reveal.skyOpacity > 0).assertTrue();

      const done: StartupIntroOverlay = introOverlayAt('first_install', FIRST_INSTALL_INTRO_TOTAL_MS, false);
      expect(done.introCompleted).assertTrue();
      expect(done.skyOpacity).assertEqual(1);
      expect(introBeats('first_install').skyStartMs < FIRST_INSTALL_CARD_REVEAL_MS).assertTrue();
    });

    it('release_notes_overlay_shows_badge_then_card', 0, (): void => {
      expect(introOverlayAt('release_notes', 1900, false).versionBadgeOpacity > 0.9).assertTrue();
      expect(introOverlayAt('release_notes', RELEASE_NOTES_CARD_REVEAL_MS, false).cardRevealed).assertTrue();
      expect(introOverlayAt('release_notes', RELEASE_NOTES_INTRO_TOTAL_MS, false).introCompleted).assertTrue();
    });

    it('reduced_motion_lands_on_the_card', 0, (): void => {
      const reduced: StartupIntroOverlay = introOverlayAt('first_install', 0, true);
      expect(reduced.cardRevealed).assertTrue();
      expect(reduced.skyOpacity).assertEqual(1);
      expect(startupHapticCuesBetween('first_install', -1, 10000, true).length).assertEqual(0);
    });

    it('haptic_score_and_assets', 0, (): void => {
      const fresh: StartupHapticCue[] = startupHapticCuesBetween('first_install', -1, 10000, false);
      expect(fresh.length).assertEqual(8);
      expect(fresh[fresh.length - 1]).assertEqual('card_land');
      expect(startupHapticCuesBetween('release_notes', -1, 10000, false).length).assertEqual(6);
      expect(introVideoRawfile('release_notes', true)).assertEqual('startup/intro_release_notes_landscape.mp4');
      expect(introSkyRawfile(true, false)).assertEqual('startup/sky_dark_portrait.jpg');
    });

    it('layout_preview_and_gate', 0, (): void => {
      const phone = startupGlassCardLayout('sm', 844, 44, 28);
      expect(phone.anchoredBottom).assertTrue();
      expect(phone.topSkyReserve >= 100).assertTrue();
      const pc = startupGlassCardLayout('xl', 900, 0, 0);
      expect(pc.anchoredBottom).assertFalse();
      expect(pc.maxWidth).assertEqual(680);

      const p1 = resolveStartupPreviewParams({ 'previewStartupMode': 'first_install' } as Record<string, Object>);
      expect(p1 !== null && p1.variant === 'first_install').assertTrue();
      const p2 = resolveStartupPreviewParams({ 'previewStartupMode': 'invalid' } as Record<string, Object>);
      expect(p2 === null).assertTrue();

      expect(isStartupOnboardingExperienceEnabled(false, false)).assertFalse();
      expect(isStartupOnboardingExperienceEnabled(true, false)).assertTrue();
    });
  });
}
