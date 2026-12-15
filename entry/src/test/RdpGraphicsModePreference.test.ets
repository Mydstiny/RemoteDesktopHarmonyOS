import { describe, expect, it } from '@ohos/hypium';
import {
  RDP_GRAPHICS_MODES,
  normalizeRdpGraphicsMode,
  rdpGraphicsModeDetail,
  rdpGraphicsModeForConnect,
  rdpGraphicsModeLabel
} from '../main/ets/services/RdpGraphicsModePreference';

export default function rdpGraphicsModePreferenceTest(): void {
  describe('RdpGraphicsModePreference', (): void => {
    it('keeps_the_mode_set_closed_and_reads_unknown_values_as_auto', 0, (): void => {
      expect(RDP_GRAPHICS_MODES.join(',')).assertEqual('auto,classic,compat');
      expect(normalizeRdpGraphicsMode('classic')).assertEqual('classic');
      expect(normalizeRdpGraphicsMode('compat')).assertEqual('compat');
      expect(normalizeRdpGraphicsMode('auto')).assertEqual('auto');
      expect(normalizeRdpGraphicsMode('')).assertEqual('auto');
      expect(normalizeRdpGraphicsMode('gfx')).assertEqual('auto');
      expect(normalizeRdpGraphicsMode('Classic')).assertEqual('auto');
      expect(normalizeRdpGraphicsMode('remotefx')).assertEqual('auto');
    });

    it('connects_with_auto_unless_the_experiment_is_enabled', 0, (): void => {
      expect(rdpGraphicsModeForConnect('classic', false)).assertEqual('auto');
      expect(rdpGraphicsModeForConnect('compat', false)).assertEqual('auto');
      expect(rdpGraphicsModeForConnect('classic', true)).assertEqual('classic');
      expect(rdpGraphicsModeForConnect('compat', true)).assertEqual('compat');
      expect(rdpGraphicsModeForConnect('auto', true)).assertEqual('auto');
    });

    it('names_the_modes_without_an_enable_remotefx_switch', 0, (): void => {
      expect(rdpGraphicsModeLabel('auto')).assertEqual('自动（推荐）');
      expect(rdpGraphicsModeLabel('classic')).assertEqual('经典 RemoteFX');
      expect(rdpGraphicsModeLabel('compat')).assertEqual('兼容');
      expect(rdpGraphicsModeDetail('auto')).assertEqual('由服务器选择最合适的编码。');
      expect(rdpGraphicsModeDetail('classic')).assertEqual('用于较老的服务器。');
      expect(rdpGraphicsModeDetail('compat')).assertEqual('画面异常或连不上时使用，流畅度可能下降。');
      for (let index: number = 0; index < RDP_GRAPHICS_MODES.length; index++) {
        expect(rdpGraphicsModeLabel(RDP_GRAPHICS_MODES[index]).includes('开启')).assertFalse();
      }
    });
  });
}
