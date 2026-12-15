import { describe, it, expect } from '@ohos/hypium';
import { appUiTint } from '../main/ets/common/AppUiColorPolicy';

export default function appUiColorPolicyTest(): void {
  describe('appUiTint', (): void => {
    it('puts_the_alpha_in_front_of_a_hex_colour', 0, (): void => {
      expect(appUiTint('#007DFF', '18')).assertEqual('#18007DFF');
      expect(appUiTint('#ff5c5c', '44')).assertEqual('#44ff5c5c');
    });

    it('multiplies_the_opacity_of_an_rgba_colour', 0, (): void => {
      // 0x33 is 0.2 of full opacity.
      expect(appUiTint('rgba(0,0,0,0.5)', '33')).assertEqual('rgba(0,0,0,0.1)');
      expect(appUiTint('rgba( 230, 230, 230, 0.75 )', 'FF')).assertEqual('rgba(230,230,230,0.75)');
      expect(appUiTint('rgb(10,20,30)', '33')).assertEqual('rgba(10,20,30,0.2)');
    });

    it('never_produces_a_string_with_an_appended_alpha', 0, (): void => {
      const theme: string[] = ['#007DFF', '#FF8A80', 'rgba(230,230,230,0.50)', 'rgba(0,0,0,0.55)'];
      theme.forEach((color: string): void => {
        expect(appUiTint(color, '16') === color + '16').assertFalse();
      });
    });

    it('leaves_a_colour_it_cannot_tint_alone', 0, (): void => {
      expect(appUiTint('#18007DFF', '44')).assertEqual('#18007DFF');
      expect(appUiTint('#FFF', '44')).assertEqual('#FFF');
      expect(appUiTint('red', '44')).assertEqual('red');
      expect(appUiTint('', '44')).assertEqual('');
    });

    it('ignores_an_alpha_that_is_not_two_hex_digits', 0, (): void => {
      expect(appUiTint('#007DFF', '1')).assertEqual('#007DFF');
      expect(appUiTint('#007DFF', 'GG')).assertEqual('#007DFF');
      expect(appUiTint('rgba(0,0,0,0.5)', '')).assertEqual('rgba(0,0,0,0.5)');
    });
  });
}
