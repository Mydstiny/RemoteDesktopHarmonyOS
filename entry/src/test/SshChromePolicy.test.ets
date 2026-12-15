import { describe, expect, it } from '@ohos/hypium';
import {
  defaultSshChrome,
  sshSkinAutoChrome,
  sshSkinContrast,
  resolveSshChrome,
  SshChromeTokens,
  sshReadableAccent
} from '../main/ets/services/ssh/workspace/SshChromePolicy';

function chromeOf(background: string, foreground: string, accent: string): SshChromeTokens {
  return resolveSshChrome(sshSkinAutoChrome({
    background, foreground, cursor: foreground, selection: foreground, palette: []
  }, accent), accent);
}

export default function sshChromePolicyTest(): void {
  describe('SshChromePolicy', (): void => {
    it('follows_the_terminal_background', 0, (): void => {
      expect(chromeOf('#0D0D0D', '#E6E6E6', '#007DFF').dark).assertTrue();
      expect(chromeOf('#FFFFFF', '#1F2328', '#007DFF').dark).assertFalse();
    });

    it('text_and_accent_read_on_the_bar', 0, (): void => {
      const backgrounds: string[] = ['#0D0D0D', '#1E1E2E', '#FFFFFF', '#FDF6E3'];
      const accents: string[] = ['#007DFF', '#00104A', '#FFF176'];
      for (let b: number = 0; b < backgrounds.length; b++) {
        for (let a: number = 0; a < accents.length; a++) {
          const chrome: SshChromeTokens = chromeOf(backgrounds[b], b < 2 ? '#E6E6E6' : '#1F2328', accents[a]);
          expect(sshSkinContrast(chrome.text, chrome.bar) >= 4.5).assertTrue();
          expect(sshSkinContrast(chrome.accent, chrome.bar) >= 3).assertTrue();
        }
      }
    });

    it('an_invalid_accent_falls_back_to_the_text', 0, (): void => {
      expect(sshReadableAccent('not a colour', '#000000', '#FFFFFF')).assertEqual('#FFFFFF');
    });

    it('components_have_a_default', 0, (): void => {
      expect(defaultSshChrome().bar.length).assertEqual(7);
    });
  });
}
