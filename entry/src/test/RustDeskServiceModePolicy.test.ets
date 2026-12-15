import { describe, it, expect } from '@ohos/hypium';
import {
  isRustDeskServiceModeConfirmed,
  isRustDeskServiceModeUnavailable,
  normalizeRustDeskPeerSasState,
  RUSTDESK_PEER_INSTALLED_NO,
  RUSTDESK_PEER_INSTALLED_UNKNOWN,
  RUSTDESK_PEER_INSTALLED_YES,
  rustDeskCtrlAltDelPrompt,
  rustDeskCtrlAltDelSentToast,
  rustDeskPeerInstalledState
} from '../main/ets/services/RustDeskServiceModePolicy';

export default function rustDeskServiceModePolicyTest() {
  describe('RustDeskServiceModePolicy', (): void => {
    it('reads the tri-state installed field and treats legacy false as unknown', 0, (): void => {
      expect(rustDeskPeerInstalledState(1, true)).assertEqual(RUSTDESK_PEER_INSTALLED_YES);
      expect(rustDeskPeerInstalledState(2, false)).assertEqual(RUSTDESK_PEER_INSTALLED_NO);
      expect(rustDeskPeerInstalledState(0, false)).assertEqual(RUSTDESK_PEER_INSTALLED_UNKNOWN);
      expect(rustDeskPeerInstalledState(undefined, false)).assertEqual(RUSTDESK_PEER_INSTALLED_UNKNOWN);
      expect(rustDeskPeerInstalledState(undefined, undefined)).assertEqual(RUSTDESK_PEER_INSTALLED_UNKNOWN);
      expect(rustDeskPeerInstalledState(undefined, true)).assertEqual(RUSTDESK_PEER_INSTALLED_YES);
      expect(rustDeskPeerInstalledState(7, true)).assertEqual(RUSTDESK_PEER_INSTALLED_UNKNOWN);
      expect(normalizeRustDeskPeerSasState(2)).assertEqual(2);
      expect(normalizeRustDeskPeerSasState(9)).assertEqual(0);
      expect(normalizeRustDeskPeerSasState(undefined)).assertEqual(0);
    });
    it('warns only for a Windows peer that explicitly is not installed and not SYSTEM', 0, (): void => {
      expect(isRustDeskServiceModeUnavailable('windows', RUSTDESK_PEER_INSTALLED_NO, 2)).assertTrue();
      expect(isRustDeskServiceModeUnavailable('windows', RUSTDESK_PEER_INSTALLED_NO, 0)).assertTrue();
      // The reported false positive: installed service, sas_enabled=false while unlocked.
      expect(isRustDeskServiceModeUnavailable('windows', RUSTDESK_PEER_INSTALLED_YES, 2)).assertFalse();
      // Missing is_installed key (unknown) never warns.
      expect(isRustDeskServiceModeUnavailable('windows', RUSTDESK_PEER_INSTALLED_UNKNOWN, 2)).assertFalse();
      expect(isRustDeskServiceModeUnavailable('windows', RUSTDESK_PEER_INSTALLED_NO, 1)).assertFalse();
      expect(isRustDeskServiceModeUnavailable('macos', RUSTDESK_PEER_INSTALLED_NO, 2)).assertFalse();
      expect(isRustDeskServiceModeConfirmed(RUSTDESK_PEER_INSTALLED_YES, 2)).assertTrue();
      expect(isRustDeskServiceModeConfirmed(RUSTDESK_PEER_INSTALLED_UNKNOWN, 1)).assertTrue();
      expect(isRustDeskServiceModeConfirmed(RUSTDESK_PEER_INSTALLED_UNKNOWN, 2)).assertFalse();
    });
    it('tailors the Ctrl+Alt+Del dialog to what the peer reported', 0, (): void => {
      const installed: string = rustDeskCtrlAltDelPrompt('windows', RUSTDESK_PEER_INSTALLED_YES, 2);
      expect(installed.indexOf('未安装') < 0).assertTrue();
      expect(installed.indexOf('需以服务方式运行') < 0).assertTrue();
      const portable: string = rustDeskCtrlAltDelPrompt('windows', RUSTDESK_PEER_INSTALLED_NO, 2);
      expect(portable.indexOf('未安装为服务') >= 0).assertTrue();
      const unknown: string = rustDeskCtrlAltDelPrompt('windows', RUSTDESK_PEER_INSTALLED_UNKNOWN, 0);
      expect(unknown.indexOf('需以服务方式运行') >= 0).assertTrue();
      expect(rustDeskCtrlAltDelSentToast('windows', RUSTDESK_PEER_INSTALLED_YES, 2))
        .assertEqual('已发送 Ctrl+Alt+Del 安全请求');
      expect(rustDeskCtrlAltDelSentToast('windows', RUSTDESK_PEER_INSTALLED_UNKNOWN, 0).indexOf('若无效') >= 0)
        .assertTrue();
      expect(rustDeskCtrlAltDelSentToast('windows', RUSTDESK_PEER_INSTALLED_NO, 2).indexOf('若无效') >= 0)
        .assertTrue();
    });
  });
}
