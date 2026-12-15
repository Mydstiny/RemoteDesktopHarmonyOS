import { describe, it, expect } from '@ohos/hypium';
import {
  RUSTDESK_QUALITY_BEST,
  isRustDeskMaxImageQuality,
  nextRustDeskImageQuality,
  normalizeRustDeskImageQuality,
  rustDeskCustomQualityPercent,
  rustDeskCustomQualityValue,
  rustDeskEffectiveImageQuality,
  rustDeskImageQualityLabel,
  rustDeskMaxImageQuality,
  rustDeskQualityBitrateRatio,
  rustDeskQualityRequestedFps
} from '../main/ets/services/RustDeskImageQualityPolicy';

export default function rustDeskImageQualityPolicyTest() {
  describe('RustDeskImageQualityPolicy', (): void => {
    it('stores custom quality as the official percent << 8', 0, (): void => {
      expect(rustDeskCustomQualityValue(50)).assertEqual(50 * 256);
      expect(rustDeskCustomQualityValue(5)).assertEqual(10 * 256);
      expect(rustDeskCustomQualityValue(9999)).assertEqual(2000 * 256);
      expect(rustDeskCustomQualityPercent(2)).assertEqual(0);
      expect(rustDeskCustomQualityPercent(300 * 256)).assertEqual(300);
      expect(normalizeRustDeskImageQuality(7)).assertEqual(1);
      expect(normalizeRustDeskImageQuality(300 * 256)).assertEqual(300 * 256);
    });
    it('keeps custom above 100% and above 30 FPS behind 更高画质', 0, (): void => {
      expect(rustDeskEffectiveImageQuality(500 * 256, false)).assertEqual(100 * 256);
      expect(rustDeskEffectiveImageQuality(500 * 256, true)).assertEqual(500 * 256);
      expect(rustDeskEffectiveImageQuality(RUSTDESK_QUALITY_BEST, false)).assertEqual(RUSTDESK_QUALITY_BEST);
      expect(rustDeskQualityRequestedFps(50 * 256, 60, false)).assertEqual(30);
      expect(rustDeskQualityRequestedFps(50 * 256, 60, true)).assertEqual(60);
      expect(rustDeskQualityRequestedFps(1, 60, false)).assertEqual(60);
    });
    it('最高画质 is custom 2000% with 更高画质 on, about 40x the base bitrate', 0, (): void => {
      expect(isRustDeskMaxImageQuality(rustDeskMaxImageQuality(), true)).assertTrue();
      expect(isRustDeskMaxImageQuality(rustDeskMaxImageQuality(), false)).assertFalse();
      expect(rustDeskQualityBitrateRatio(rustDeskMaxImageQuality())).assertEqual(40);
      expect(rustDeskQualityBitrateRatio(RUSTDESK_QUALITY_BEST)).assertEqual(1.5);
      expect(rustDeskImageQualityLabel(rustDeskMaxImageQuality(), true)).assertEqual('最高画质');
      expect(rustDeskImageQualityLabel(300 * 256, true)).assertEqual('自定义 300%');
      expect(rustDeskImageQualityLabel(300 * 256, false)).assertEqual('自定义 100%');
      expect(nextRustDeskImageQuality(RUSTDESK_QUALITY_BEST, true)).assertEqual(rustDeskMaxImageQuality());
      expect(nextRustDeskImageQuality(rustDeskMaxImageQuality(), true)).assertEqual(0);
    });
  });
}
