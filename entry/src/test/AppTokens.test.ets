import { describe, it, expect } from '@ohos/hypium';
import { AppElevationLevel, AppRadius, AppSpace, AppType, appElevation } from '../main/ets/common/AppTokens';
import { buildDark, buildLight, reducedMotionDuration, themePalette, themePaletteKey } from '../main/ets/common/Theme';

export default function appTokensTest(): void {
  describe('AppTokens', (): void => {
    it('keeps_readable_text_at_12fp_or_more', 0, (): void => {
      expect(AppType.caption.size).assertEqual(12);
      expect(AppType.body.size >= AppType.caption.size).assertTrue();
      expect(AppType.body.lineHeight > AppType.body.size).assertTrue();
    });

    it('steps_radius_and_spacing_upward', 0, (): void => {
      expect(AppRadius.sm < AppRadius.md && AppRadius.md < AppRadius.lg && AppRadius.lg < AppRadius.xl).assertTrue();
      expect(AppSpace.xs < AppSpace.md && AppSpace.md < AppSpace.lg && AppSpace.lg < AppSpace.xl).assertTrue();
    });

    it('has_no_shadow_at_level_none', 0, (): void => {
      expect(appElevation(AppElevationLevel.NONE, true).radius).assertEqual(0);
      expect(appElevation(AppElevationLevel.HIGH, false).radius > appElevation(AppElevationLevel.LOW, false).radius)
        .assertTrue();
    });
  });

  describe('AppMotion reduced motion', (): void => {
    it('drops_durations_to_zero_when_reduced', 0, (): void => {
      expect(reducedMotionDuration(250, true)).assertEqual(0);
      expect(reducedMotionDuration(250, false)).assertEqual(250);
      expect(reducedMotionDuration(-5, false)).assertEqual(0);
    });
  });

  describe('themePalette', (): void => {
    it('treats_anything_but_light_as_dark_in_the_key', 0, (): void => {
      expect(themePaletteKey('dark', '#007DFF', 'h', 'f')).assertEqual(themePaletteKey('system', '#007DFF', 'h', 'f'));
      expect(themePaletteKey('light', '#007DFF', 'h', 'f') === themePaletteKey('dark', '#007DFF', 'h', 'f'))
        .assertFalse();
    });

    it('returns_the_same_palette_as_a_fresh_build', 0, (): void => {
      expect(themePalette('light', '#007DFF').text3).assertEqual(buildLight('#007DFF').text3);
      expect(themePalette('dark', '#34C759').primary).assertEqual(buildDark('#34C759').primary);
    });

    it('shares_one_palette_between_calls_and_keeps_two_themes', 0, (): void => {
      const light = themePalette('light', '#007DFF');
      const dark = themePalette('dark', '#007DFF');
      expect(themePalette('light', '#007DFF') === light).assertTrue();
      expect(themePalette('dark', '#007DFF') === dark).assertTrue();
    });

    it('puts_black_text_on_a_light_accent', 0, (): void => {
      expect(buildLight('#FFD60A').onPrimary).assertEqual('#000000');
      expect(buildLight('#007DFF').onPrimary).assertEqual('#FFFFFF');
    });
  });
}
