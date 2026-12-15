import { describe, it, expect } from '@ohos/hypium';
import {
  micRedirectSupported,
  micRedirectWanted,
  micSwitchDetail,
  micSwitchOn,
  rustDeskVoiceCallOn,
  rustDeskVoiceMenuLabel,
  rustDeskVoiceStateMessage,
  VOICE_ACTIVE,
  VOICE_ENDED_BY_PEER,
  VOICE_FAILED,
  VOICE_IDLE,
  VOICE_REJECTED,
  VOICE_REQUESTING
} from '../../../main/ets/services/MicrophoneRedirect';

export default function microphoneRedirectTest(): void {
  describe('MicrophoneRedirect', (): void => {
    it('only_rdp_and_rustdesk_take_the_microphone', 0, (): void => {
      expect(micRedirectSupported('rdp')).assertTrue();
      expect(micRedirectSupported('rustdesk')).assertTrue();
      expect(micRedirectSupported('vnc')).assertFalse();
      expect(micRedirectSupported('ssh')).assertFalse();
      expect(micRedirectSupported('moonlight')).assertFalse();
    });

    it('a_connection_follows_its_own_protocol_preference', 0, (): void => {
      expect(micRedirectWanted('rdp', true, false)).assertTrue();
      expect(micRedirectWanted('rdp', false, true)).assertFalse();
      expect(micRedirectWanted('rustdesk', false, true)).assertTrue();
      expect(micRedirectWanted('vnc', true, true)).assertFalse();
    });

    it('the_switch_shows_live_mute_or_the_saved_preference', 0, (): void => {
      expect(micSwitchOn(true, false, false)).assertTrue();
      expect(micSwitchOn(true, true, true)).assertFalse();
      expect(micSwitchOn(false, false, true)).assertTrue();
      expect(micSwitchOn(false, false, false)).assertFalse();
    });

    it('the_detail_names_the_state', 0, (): void => {
      expect(micSwitchDetail('rdp', true, true, false, true).startsWith('已静音')).assertTrue();
      expect(micSwitchDetail('rdp', true, false, true, true).includes('暂时不可用')).assertTrue();
      expect(micSwitchDetail('rustdesk', true, false, false, true).includes('语音对讲')).assertTrue();
      expect(micSwitchDetail('rdp', false, false, false, true)).assertEqual('已开启，下次连接时生效');
    });

    it('the_voice_call_menu_follows_the_call_state', 0, (): void => {
      expect(rustDeskVoiceCallOn(VOICE_IDLE)).assertFalse();
      expect(rustDeskVoiceCallOn(VOICE_REQUESTING)).assertTrue();
      expect(rustDeskVoiceCallOn(VOICE_ACTIVE)).assertTrue();
      expect(rustDeskVoiceCallOn(VOICE_REJECTED)).assertFalse();
      expect(rustDeskVoiceMenuLabel(VOICE_REQUESTING).includes('等待对方接听')).assertTrue();
      expect(rustDeskVoiceMenuLabel(VOICE_ACTIVE).includes('通话中')).assertTrue();
      expect(rustDeskVoiceMenuLabel(VOICE_IDLE)).assertEqual('语音对讲');
    });

    it('the_voice_call_toast_names_how_the_call_ended', 0, (): void => {
      expect(rustDeskVoiceStateMessage(VOICE_REJECTED).includes('拒绝')).assertTrue();
      expect(rustDeskVoiceStateMessage(VOICE_ENDED_BY_PEER).includes('结束')).assertTrue();
      expect(rustDeskVoiceStateMessage(VOICE_FAILED).includes('没有接通')).assertTrue();
      expect(rustDeskVoiceStateMessage(VOICE_REQUESTING)).assertEqual('');
    });
  });
}
