import { describe, it, expect } from '@ohos/hypium';
import {
  normalizeRdpPortraitOptions,
  RDP_PORTRAIT_MAX_ATTEMPTS,
  rdpPortraitActiveNow,
  rdpPortraitAutoScale,
  rdpPortraitConnectSize,
  RdpPortraitLayoutState,
  rdpPortraitLayoutStep,
  rdpPortraitMayRecover,
  rdpPortraitOrientationChoice,
  rdpPortraitOutcome,
  rdpPortraitReconnectWorthOffering,
  rdpPortraitRefusalMayPass,
  rdpPortraitSizeMatches,
  rdpPortraitSurfaceUpright,
  rdpPortraitTopInsetVp,
  resolveRdpPortraitFit
} from '../main/ets/services/RdpPortraitDisplayPolicy';
import { resolveRdpScaleOnlyLayout, rdpRemoteUiScaleSummary } from '../main/ets/services/RdpAdaptiveDisplayPolicy';

function state(portraitActive: boolean, fill: boolean, surfacePortrait: boolean, desktopPortrait: boolean,
  unavailable: boolean = false): RdpPortraitLayoutState {
  return { portraitActive, fill, surfacePortrait, desktopPortrait, unavailable };
}

export default function rdpPortraitDisplayPolicyTest(): void {
  describe('RdpPortraitDisplayPolicy', (): void => {
    it('keeps_the_known_picture_for_existing_portrait_users', 0, (): void => {
      expect(resolveRdpPortraitFit('', true)).assertEqual('fit');
      expect(resolveRdpPortraitFit('', false)).assertEqual('fill');
      expect(resolveRdpPortraitFit('fill', true)).assertEqual('fill');
      expect(resolveRdpPortraitFit('fit', false)).assertEqual('fit');
      expect(resolveRdpPortraitFit('damaged', false)).assertEqual('fill');
    });

    it('drops_a_hidden_rotation_choice_when_the_row_is_off', 0, (): void => {
      expect(normalizeRdpPortraitOptions({ fit: 'fit', followRotation: true }, false).followRotation).assertFalse();
      expect(normalizeRdpPortraitOptions({ fit: 'fit', followRotation: true }, true).followRotation).assertTrue();
      expect(normalizeRdpPortraitOptions({ fit: 'fit', followRotation: true }, false).fit).assertEqual('fit');
      expect(rdpPortraitOrientationChoice('portrait', true)).assertEqual('follow');
      expect(rdpPortraitOrientationChoice('portrait', false)).assertEqual('portrait');
      expect(rdpPortraitOrientationChoice('default', false)).assertEqual('default');
    });

    it('lets_the_window_decide_only_while_following', 0, (): void => {
      expect(rdpPortraitActiveNow(true, false, true)).assertTrue();
      expect(rdpPortraitActiveNow(true, true, false)).assertFalse();
      expect(rdpPortraitActiveNow(false, true, false)).assertTrue();
      expect(rdpPortraitActiveNow(false, false, true)).assertFalse();
    });

    it('asks_for_portrait_only_once_the_window_is_upright', 0, (): void => {
      expect(rdpPortraitLayoutStep(state(true, true, false, false))).assertEqual('none');
      expect(rdpPortraitLayoutStep(state(true, true, true, false))).assertEqual('portrait');
      expect(rdpPortraitLayoutStep(state(true, true, true, true))).assertEqual('portrait');
    });

    it('restores_landscape_after_the_window_turned_or_when_fit_is_chosen', 0, (): void => {
      expect(rdpPortraitLayoutStep(state(false, true, true, true))).assertEqual('none');
      expect(rdpPortraitLayoutStep(state(false, true, false, true))).assertEqual('restore');
      expect(rdpPortraitLayoutStep(state(true, false, true, true))).assertEqual('restore');
      expect(rdpPortraitLayoutStep(state(false, true, false, false))).assertEqual('none');
      expect(rdpPortraitLayoutStep(state(true, false, true, false))).assertEqual('none');
      expect(rdpPortraitLayoutStep(state(true, true, true, false, true))).assertEqual('none');
      expect(rdpPortraitLayoutStep(state(false, true, false, true, true))).assertEqual('none');
    });

    it('connects_in_portrait_even_before_the_window_turned', 0, (): void => {
      const turned = rdpPortraitConnectSize(true, true, 2720, 1260);
      expect(turned === null ? 0 : turned.width).assertEqual(1260);
      expect(turned === null ? 0 : turned.height).assertEqual(2720);
      expect(rdpPortraitConnectSize(false, true, 1260, 2720) === null).assertTrue();
      expect(rdpPortraitConnectSize(true, false, 1260, 2720) === null).assertTrue();
      expect(rdpPortraitConnectSize(true, true, 1, 1) === null).assertTrue();
      expect(rdpPortraitConnectSize(true, true, Number.NaN, 2720) === null).assertTrue();
    });

    it('keeps_about_600_effective_pixels_across', 0, (): void => {
      expect(rdpPortraitAutoScale(1260)).assertEqual(210);
      expect(rdpPortraitAutoScale(1080)).assertEqual(180);
      expect(rdpPortraitAutoScale(720)).assertEqual(120);
      expect(rdpPortraitAutoScale(400)).assertEqual(100);
      expect(rdpPortraitAutoScale(2200)).assertEqual(250);
      expect(rdpPortraitAutoScale(0)).assertEqual(100);
    });

    it('does_not_resize_for_a_thin_bar', 0, (): void => {
      expect(rdpPortraitSizeMatches(1260, 2600, 1260, 2606)).assertTrue();
      expect(rdpPortraitSizeMatches(1260, 2600, 1260, 2720)).assertFalse();
      expect(rdpPortraitSizeMatches(2720, 1260, 1260, 2720)).assertFalse();
    });

    it('retries_only_refusals_that_can_pass', 0, (): void => {
      expect(rdpPortraitRefusalMayPass('not_ready', 1)).assertTrue();
      expect(rdpPortraitRefusalMayPass('not_ready', RDP_PORTRAIT_MAX_ATTEMPTS)).assertFalse();
      expect(rdpPortraitRefusalMayPass('disabled', 1)).assertFalse();
      expect(rdpPortraitRefusalMayPass('server_caps_exceeded', 1)).assertFalse();
    });

    it('reads_how_an_accepted_request_ended', 0, (): void => {
      expect(rdpPortraitOutcome(false, true, false, 'queued')).assertEqual('pending');
      expect(rdpPortraitOutcome(false, false, true, 'sent')).assertEqual('pending');
      expect(rdpPortraitOutcome(false, false, false, 'applied')).assertEqual('applied');
      expect(rdpPortraitOutcome(false, false, false, 'server_adjusted')).assertEqual('adjusted');
      expect(rdpPortraitOutcome(true, false, false, 'apply_timeout')).assertEqual('failed');
      expect(rdpPortraitOutcome(false, false, false, 'server_caps_exceeded')).assertEqual('failed');
    });

    it('tells_a_lost_channel_from_a_refusal', 0, (): void => {
      expect(rdpPortraitOutcome(false, false, false, 'channel_disconnected')).assertEqual('lost');
      expect(rdpPortraitOutcome(false, false, false, 'session_closed')).assertEqual('lost');
      expect(rdpPortraitMayRecover('not_ready', true, false)).assertTrue();
      expect(rdpPortraitMayRecover('apply_timeout', true, true)).assertFalse();
      expect(rdpPortraitMayRecover('server_caps_exceeded', true, false)).assertFalse();
      expect(rdpPortraitReconnectWorthOffering('portrait', true)).assertFalse();
      expect(rdpPortraitReconnectWorthOffering('portrait', false)).assertTrue();
      expect(rdpPortraitReconnectWorthOffering('restore', false)).assertFalse();
      expect(rdpPortraitReconnectWorthOffering('restore', true)).assertTrue();
    });

    it('keeps_an_almost_square_window_from_turning_over_its_own_margin', 0, (): void => {
      expect(rdpPortraitSurfaceUpright(1000, 1050, 0)).assertTrue();
      expect(rdpPortraitSurfaceUpright(1000, 920, 130)).assertTrue();
      expect(rdpPortraitSurfaceUpright(1000, 920, 0)).assertFalse();
    });

    it('leaves_room_for_the_camera_only_above_an_upright_desktop', 0, (): void => {
      expect(rdpPortraitTopInsetVp(true, true, 37.2)).assertEqual(38);
      expect(rdpPortraitTopInsetVp(true, false, 37.2)).assertEqual(0);
      expect(rdpPortraitTopInsetVp(false, true, 37.2)).assertEqual(0);
      expect(rdpPortraitTopInsetVp(true, true, 400)).assertEqual(0);
    });

    it('scales_a_portrait_desktop_without_turning_it', 0, (): void => {
      expect(resolveRdpScaleOnlyLayout(1260, 2600, 225, 180).orientation).assertEqual(90);
      expect(resolveRdpScaleOnlyLayout(2600, 1260, 225, 180).orientation).assertEqual(0);
      expect(rdpRemoteUiScaleSummary('180', 'preset', 180, 210, 180).indexOf('270%') >= 0).assertTrue();
    });
  });
}
