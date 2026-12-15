import { describe, it, expect } from '@ohos/hypium';
import {
  defaultRemoteDisplayProfile,
  isRdpDeviceScalePercent,
  migrateLegacyRdpDisplayProfile,
  normalizeRdpDesktopScalePercent,
  normalizeRemoteDisplayGeometry,
  resolveRdpScaleProfile,
  rdpResolutionSelection,
  rdpDesktopScaleSelection,
  validateRemoteDisplayGeometry
} from '../main/ets/services/RemoteDisplayProfilePolicy';
import { resolveRdpAdaptiveDisplay } from '../main/ets/services/RdpAdaptiveDisplayPolicy';

export default function remoteDisplayProfilePolicyTest(): void {
  describe('RemoteDisplayProfilePolicy', (): void => {
    it('keeps_remote_geometry_separate_from_local_or_rdp_scale', 0, (): void => {
      const profile = defaultRemoteDisplayProfile('host-1', 'rdp', 'p1', 10);
      expect(profile.resolution.mode).assertEqual('auto');
      expect(profile.rdpScale.desktopPercent).assertEqual(100);
      expect(profile.localViewMode).assertEqual('fit');
    });

    it('accepts_even_custom_geometry_and_rejects_odd_width', 0, (): void => {
      expect(validateRemoteDisplayGeometry(3440, 1440).accepted).assertTrue();
      expect(validateRemoteDisplayGeometry(3441, 1440).accepted).assertFalse();
      expect(validateRemoteDisplayGeometry(3441, 1440).width).assertEqual(3440);
      expect(validateRemoteDisplayGeometry(199, 900).accepted).assertFalse();
      expect(validateRemoteDisplayGeometry(9000, 900).accepted).assertFalse();
    });

    it('normalizes_only_the_local_input_when_a_draft_is_out_of_range', 0, (): void => {
      const normalized = normalizeRemoteDisplayGeometry(3441, 901);
      expect(normalized.width).assertEqual(3440);
      expect(normalized.height).assertEqual(901);
      expect(normalized.accepted).assertTrue();
    });

    it('allows_rdp_desktop_scale_100_to_500_but_keeps_device_scale_fixed', 0, (): void => {
      expect(normalizeRdpDesktopScalePercent(125)).assertEqual(125);
      expect(normalizeRdpDesktopScalePercent(501)).assertEqual(500);
      expect(normalizeRdpDesktopScalePercent(99)).assertEqual(100);
      expect(isRdpDeviceScalePercent(140)).assertTrue();
      expect(isRdpDeviceScalePercent(125)).assertFalse();
      const scale = resolveRdpScaleProfile('custom', 175, 'fixed', 140);
      expect(scale.desktopPercent).assertEqual(175);
      expect(scale.devicePercent).assertEqual(140);
    });

    it('uses_split_rdp_scale_fields_for_the_adaptive_handshake', 0, (): void => {
      const resolved = resolveRdpAdaptiveDisplay({
        surfaceWidthPx: 1920, surfaceHeightPx: 1200, densityPixels: 2,
        densityDpi: 320, uiScalePreference: 'auto', dpiScaleSupported: true,
        desktopScalePercent: 125, deviceScalePercent: 140
      });
      expect(resolved.desktopScaleFactor).assertEqual(125);
      expect(resolved.deviceScaleFactor).assertEqual(140);
      expect(resolved.usesDpiScale).assertTrue();
    });

    it('migrates_released_rdp_fields_without_creating_a_custom_request', 0, (): void => {
      const profile = migrateLegacyRdpDisplayProfile('host-1', '1920x1080', 1, '140', 'pc');
      expect(profile.schemaVersion).assertEqual(1);
      expect(profile.resolution.mode).assertEqual('preset');
      expect(profile.resolution.width).assertEqual(1920);
      expect(profile.rdpScale.desktopPercent).assertEqual(140);
      expect(profile.rdpScale.devicePercent).assertEqual(140);
    });

    it('shows_only_supported_presets_from_older_profiles', 0, (): void => {
      expect(rdpResolutionSelection('custom')).assertEqual('auto');
      expect(rdpResolutionSelection('1920x1080')).assertEqual('1920x1080');
      expect(rdpDesktopScaleSelection('custom', 125)).assertEqual('auto');
      expect(rdpDesktopScaleSelection('preset', 150)).assertEqual('auto');
      expect(rdpDesktopScaleSelection('preset', 140)).assertEqual('140');
      expect(rdpDesktopScaleSelection('custom', 180)).assertEqual('180');
      expect(rdpDesktopScaleSelection('auto', 100)).assertEqual('auto');
    });
  });
}
